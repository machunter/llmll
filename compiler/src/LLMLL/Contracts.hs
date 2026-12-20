-- |
-- Module      : LLMLL.Contracts
-- Description : Runtime contract instrumentation for LLMLL def-logic functions.
--
-- Transforms the AST so that `pre` and `post` conditions become
-- runtime assertions. In v0.1, this produces instrumented ASTs where:
--   * Pre-conditions are checked before the function body runs
--   * Post-conditions are checked after the body evaluates with `result` bound
--
-- The instrumented code can be used directly by the interpreter (future)
-- or emitted into the generated Rust (Agent D's scope).
module LLMLL.Contracts
  ( -- * AST Instrumentation
    instrumentContracts
  , instrumentClosure
  , instrumentStatement
  , wrapPre
  , wrapPost
  , guardClause
  , clauseGuardTag
  , clauseGuardedOps

    -- * Contract Modes (v0.3)
  , ContractsMode(..)
  , applyContractsMode

    -- * Contract Checking Helpers
  , ContractViolation(..)
  , evalContract
  , ContractResult(..)

    -- * Symbolic Evaluator (used by PBT)
  , evalExprStatic
  , evalExprStaticWith
  , evalExprStaticWithCtors
  , evalExprPBT
  , Halt(..)
  , Clause(..)
  , Frame(..)
  , EvalMode(..)
  , modeledBuiltins
  , builtinCtorNames
  , FuncEnv
  , FuncDef(..)
  , plainFuncDef
  , buildFuncEnv
  , maxFuel
  , evalOp
  , bytesValE
  , bytesFlat

    -- * Module-Level Analysis
  , analyzeContracts
  , ContractReport(..)
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Maybe (mapMaybe)
import Control.Monad (foldM, zipWithM)
import Data.Set (Set)
import qualified Data.Set as Set
import qualified LLMLL.RuntimePure as RP
import qualified Data.ByteString as BS
import Data.Word (Word8)

import LLMLL.Syntax

-- ---------------------------------------------------------------------------
-- Contract Violation Type
-- ---------------------------------------------------------------------------

-- | A contract violation detected at compile time or runtime.
data ContractViolation = ContractViolation
  { cvFunctionName :: Name
  , cvKind         :: ContractKind
  , cvMessage      :: Text
  } deriving (Show, Eq)

data ContractKind
  = PreViolation   -- ^ precondition not satisfied
  | PostViolation  -- ^ postcondition not satisfied
  deriving (Show, Eq)

data ContractResult
  = Satisfied
  | Violated ContractViolation
  | ContractUnchecked  -- ^ No contract defined
  deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Contract Report
-- ---------------------------------------------------------------------------

-- | Summary of contracts found in a program.
data ContractReport = ContractReport
  { crFunctionsWithContracts    :: Int
  , crFunctionsWithPre          :: Int
  , crFunctionsWithPost         :: Int
  , crFunctionsWithBoth         :: Int
  , crFunctionsWithoutContracts :: Int
  , crContractDetails           :: [(Name, Contract)]
  } deriving (Show, Eq)

-- | Analyze all contracts in a list of statements.
analyzeContracts :: [Statement] -> ContractReport
analyzeContracts stmts =
  let contractDefs = mapMaybe extractContract stmts
      hasPre  = length [() | (_, c) <- contractDefs, contractPre  c /= Nothing]
      hasPost = length [() | (_, c) <- contractDefs, contractPost c /= Nothing]
      hasBoth = length [() | (_, c) <- contractDefs,
                              contractPre c /= Nothing, contractPost c /= Nothing]
      totalFns = length [() | SDefLogic{}     <- stmts]
                + length [() | SDef{}          <- stmts]
                + length [() | SDefShell{}     <- stmts]
                + length [() | SDefInvariant{} <- stmts]
  in ContractReport
    { crFunctionsWithContracts    = length contractDefs
    , crFunctionsWithPre          = hasPre
    , crFunctionsWithPost         = hasPost
    , crFunctionsWithBoth         = hasBoth
    , crFunctionsWithoutContracts = totalFns - length contractDefs
    , crContractDetails           = contractDefs
    }
  where
    extractContract (SDefLogic name _ _ contract _)
      | contractPre contract /= Nothing || contractPost contract /= Nothing
      = Just (name, contract)
    -- LT-INV (v0.11)
    extractContract (SDef      name _ _ contract _)
      | contractPre contract /= Nothing || contractPost contract /= Nothing
      = Just (name, contract)
    extractContract (SDefShell name _ _ contract _ _ _)
      | contractPre contract /= Nothing || contractPost contract /= Nothing
      = Just (name, contract)
    extractContract _ = Nothing

-- ---------------------------------------------------------------------------
-- AST Instrumentation
-- ---------------------------------------------------------------------------

-- | Instrument all def-logic functions with runtime contract checks.
--
-- For a function:
--   (def-logic f [x: int y: int]
--     (pre (>= x 0))
--     (post (>= result 0))
--     body)
--
-- Generates instrumented AST equivalent to:
--   (def-logic f [x: int y: int]
--     (let [_pre_ok (assert-pre f (>= x 0))]
--       (let [result body]
--         (let [_post_ok (assert-post f (>= result 0))]
--           result))))
-- ---------------------------------------------------------------------------
-- Contract Modes (v0.3 Stratified Verification)
-- ---------------------------------------------------------------------------

-- | Controls which runtime assertions survive into generated Haskell.
data ContractsMode
  = ContractsFull      -- ^ All contracts remain as runtime assertions
  | ContractsUnproven  -- ^ Strip assertions for verified contracts only
  | ContractsNone      -- ^ Strip all runtime assertions
  deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- AST Instrumentation
-- ---------------------------------------------------------------------------

-- | Instrument all def-logic/letrec functions with runtime contract checks.
instrumentContracts :: ContractsMode -> Map Name ContractStatus -> [Statement] -> [Statement]
instrumentContracts mode statusMap = map go
  where
    go stmt = instrumentStatement mode (lookupStatus stmt) stmt
    lookupStatus (SDefLogic n _ _ _ _) = Map.findWithDefault defaultCS n statusMap
    lookupStatus (SLetrec n _ _ _ _ _) = Map.findWithDefault defaultCS n statusMap
    -- LT-INV (v0.11)
    lookupStatus (SDef      n _ _ _ _) = Map.findWithDefault defaultCS n statusMap
    lookupStatus (SDefShell n _ _ _ _ _ _) = Map.findWithDefault defaultCS n statusMap
    lookupStatus _                     = defaultCS
    defaultCS = ContractStatus Nothing Nothing []

-- | XMOD-POST-RT-1: instrument every module in the import closure, not
-- just the entry module. The status map is the union of each imported
-- module's 'meContractStatus' (hash-validated by 'checkCacheEvidence' at
-- load); top-level names are unique across the closure (duplicates are a
-- @check@ error), so one bare-keyed map cannot select the wrong record.
-- Each imported module's statements and the entry statements go through
-- the same 'instrumentContracts' call, so an imported function's post is
-- asserted under the same @--contracts@ rule as an entry function's.
instrumentClosure :: ContractsMode -> [ModuleEnv] -> [Statement]
                  -> ([ModuleEnv], [Statement])
instrumentClosure mode envs stmts =
  let statusMap = foldl (\acc menv -> Map.union (meContractStatus menv) acc)
                        Map.empty envs
      instr     = instrumentContracts mode statusMap
  in ( [ menv { meStatements = instr (meStatements menv) } | menv <- envs ]
     , instr stmts )

-- | Instrument a single statement.
instrumentStatement :: ContractsMode -> ContractStatus -> Statement -> Statement
-- None: strip everything
instrumentStatement ContractsNone _ stmt = stmt
-- Full: instrument all contracts (SDefLogic)
instrumentStatement ContractsFull _ (SDefLogic name params mRet contract body) =
  let newBody = wrapWithContracts name params contract body
  in SDefLogic name params mRet noContract newBody
-- Full: instrument all contracts (SLetrec)
instrumentStatement ContractsFull _ (SLetrec name params mRet contract dec body) =
  let newBody = wrapWithContracts name params contract body
  in SLetrec name params mRet noContract dec newBody
-- LT-INV (v0.11): Full instrumentation for SDef and SDefShell.
instrumentStatement ContractsFull _ (SDef name params mRet contract body) =
  let newBody = wrapWithContracts name params contract body
  in SDef name params mRet noContract newBody
instrumentStatement ContractsFull _ (SDefShell name params mRet contract body dec tps) =
  let newBody = wrapWithContracts name params contract body
  in SDefShell name params mRet noContract newBody dec tps
-- Unproven: strip proven contracts, keep unproven (SDefLogic)
instrumentStatement ContractsUnproven cs (SDefLogic name params mRet contract body) =
  let stripped = filterContracts cs contract
      newBody  = wrapWithContracts name params stripped body
  in SDefLogic name params mRet noContract newBody
-- Unproven: strip proven contracts, keep unproven (SLetrec)
instrumentStatement ContractsUnproven cs (SLetrec name params mRet contract dec body) =
  let stripped = filterContracts cs contract
      newBody  = wrapWithContracts name params stripped body
  in SLetrec name params mRet noContract dec newBody
-- LT-INV (v0.11): Unproven instrumentation for SDef and SDefShell.
instrumentStatement ContractsUnproven cs (SDef name params mRet contract body) =
  let stripped = filterContracts cs contract
      newBody  = wrapWithContracts name params stripped body
  in SDef name params mRet noContract newBody
instrumentStatement ContractsUnproven cs (SDefShell name params mRet contract body dec tps) =
  let stripped = filterContracts cs contract
      newBody  = wrapWithContracts name params stripped body
  in SDefShell name params mRet noContract newBody dec tps
-- Everything else: pass through
instrumentStatement _ _ stmt = stmt

-- | Strip proven contract clauses, keep unproven ones.
-- v0.8.1b: Only strip if the evidence record is verified AND body-faithful.
filterContracts :: ContractStatus -> Contract -> Contract
filterContracts cs contract = Contract
  { contractPre = case csPre cs of
      -- v0.8.0: preconditions are never stripped — body VCs prove post, not pre.
      -- A future BODY-VC extension may encode precondition checks into the body,
      -- but for now all proven preconditions remain as runtime assertions.
      _                 -> contractPre contract
  , contractPreSource = contractPreSource contract
  , contractPost = case csPost cs of
      -- v0.8.1b: strip postcondition only when verified AND body-faithful
      Just er | isVerifiedLevel (erDisplayLevel er) && erBodyFaithful er -> Nothing
      _                 -> contractPost contract
  , contractPostSource = contractPostSource contract
  , contractSpecEntropy = contractSpecEntropy contract
  -- SRC-CONJ-1: provenance lists follow their scalar — the pre side is never
  -- stripped so its list rides along; a stripped post drops its list with it
  -- (the "non-empty list implies scalar = fold of list" invariant).
  , contractPreClauses = contractPreClauses contract
  , contractPostClauses = case csPost cs of
      Just er | isVerifiedLevel (erDisplayLevel er) && erBodyFaithful er -> []
      _                 -> contractPostClauses contract
  }

-- | v0.8.1b: Body-faithfulness is tracked via EvidenceRecord.erBodyFaithful
-- on ContractStatus.csPost. Stripping requires isVerifiedLevel && erBodyFaithful.

-- | Empty contract — contracts moved into body as assertions.
noContract :: Contract
noContract = Contract Nothing Nothing Nothing Nothing Nothing [] []

-- | Pre-process statements for codegen: strip contract clauses based on mode.
-- Full: keep all contracts (codegen emits them as runtime assertions).
-- None: clear all contracts (no runtime assertions emitted).
-- Unproven: clear proven contracts, keep unproven ones.
applyContractsMode :: ContractsMode -> Map Name ContractStatus -> [Statement] -> [Statement]
applyContractsMode ContractsFull _ stmts = stmts  -- all contracts survive
applyContractsMode ContractsNone _ stmts = map clearContracts stmts
applyContractsMode ContractsUnproven statusMap stmts = map stripProven stmts
  where
    stripProven (SDefLogic n p r c b) =
      let cs = Map.findWithDefault (ContractStatus Nothing Nothing []) n statusMap
      in SDefLogic n p r (filterContracts cs c) b
    stripProven (SLetrec n p r c d b) =
      let cs = Map.findWithDefault (ContractStatus Nothing Nothing []) n statusMap
      in SLetrec n p r (filterContracts cs c) d b
    -- LT-INV (v0.11)
    stripProven (SDef      n p r c b) =
      let cs = Map.findWithDefault (ContractStatus Nothing Nothing []) n statusMap
      in SDef n p r (filterContracts cs c) b
    stripProven (SDefShell n p r c b dec tps) =
      let cs = Map.findWithDefault (ContractStatus Nothing Nothing []) n statusMap
      in SDefShell n p r (filterContracts cs c) b dec tps
    stripProven s = s

-- | Clear all contract clauses from a statement.
clearContracts :: Statement -> Statement
clearContracts (SDefLogic n p r _ b) = SDefLogic n p r noContract b
clearContracts (SLetrec n p r _ d b) = SLetrec n p r noContract d b
-- LT-INV (v0.11)
clearContracts (SDef      n p r _ b) = SDef n p r noContract b
clearContracts (SDefShell n p r _ b dec tps) = SDefShell n p r noContract b dec tps
clearContracts s = s

-- | Wrap a function body with pre/post contract assertions.
wrapWithContracts :: Name -> [(Name, Type)] -> Contract -> Expr -> Expr
wrapWithContracts funcName params contract body =
  let bound    = Set.fromList (map fst params)
      withPre  = wrapPreIn  bound funcName (contractPre  contract) body
      withPost = wrapPostIn bound funcName (contractPost contract) withPre
  in withPost

-- | Wrap body with pre-condition check.
--
-- BUG (Haskell laziness): a prior version bound the check to an unused
-- `let [_pre_check ...] body` — under call-by-need, a `let` binding that
-- the body never references is never forced, so the assertion was dead
-- code and violations silently passed through. `EIf` is strict in its
-- scrutinee under every codegen backend (`emitExpr` lowers it to a plain
-- Haskell `if`), so gating the body behind the check directly — instead
-- of routing the check through a discarded binding — guarantees the
-- predicate is evaluated whenever the wrapped body is forced at all,
-- with no reliance on `seq`/BangPatterns at the emission site.
-- (if (not pre) (error "pre violated") body)
wrapPre :: Name -> Maybe Expr -> Expr -> Expr
wrapPre = wrapPreIn Set.empty

-- | 'wrapPre' in the scope of the owning function's parameters.
wrapPreIn :: Set.Set Name -> Name -> Maybe Expr -> Expr -> Expr
wrapPreIn _ _ Nothing body = body
-- XMOD-POST-RT-1 (F1): a bare `?proof-required` clause is the spec'd
-- no-op (no runtime assertion); a predicate-carrying one asserts its
-- predicate. Wrapping the hole itself would emit `error "PROOF REQUIRED"`
-- as the guard and crash every call.
wrapPreIn _ _ (Just (EHole (HProofRequired _ Nothing))) body = body
wrapPreIn bound funcName (Just (EHole (HProofRequired _ (Just p)))) body =
  wrapPreIn bound funcName (Just p) body
wrapPreIn bound funcName (Just preExpr) body =
  EIf
    (EOp "not" [guardClauseIn bound ("Precondition of " <> funcName) preExpr])
    (EApp clauseErrorName
      [ELit (LitString ("Precondition violated in " <> funcName))])
    body

-- | Wrap body with post-condition check. `result` is bound first so
-- postExpr may reference it (v0.6 result-binding convention); the check
-- itself is an `if`, not a discarded `let`, for the same reason as
-- wrapPre above.
-- (let [result body] (if (not post) (error "post violated") result))
wrapPost :: Name -> Maybe Expr -> Expr -> Expr
wrapPost = wrapPostIn Set.empty

-- | 'wrapPost' in the scope of the owning function's parameters.
wrapPostIn :: Set.Set Name -> Name -> Maybe Expr -> Expr -> Expr
wrapPostIn _ _ Nothing body = body
-- XMOD-POST-RT-1 (F1): same `?proof-required` cases as 'wrapPre'.
wrapPostIn _ _ (Just (EHole (HProofRequired _ Nothing))) body = body
wrapPostIn bound funcName (Just (EHole (HProofRequired _ (Just p)))) body =
  wrapPostIn bound funcName (Just p) body
wrapPostIn bound funcName (Just postExpr) body =
  ELet
    [ (PVar "result", Nothing, body) ]
    (EIf
      (EOp "not" [guardClauseIn bound ("Postcondition of " <> funcName) postExpr])  -- postExpr can reference 'result'
      (EApp clauseErrorName
        [ELit (LitString ("Postcondition violated in " <> funcName))])
      (EVar "result"))

-- | CLAUSE-WELLDEF-1 (clause-welldef-proposal.md Rev 3 §4.6): inside a
-- clause, a partial operation outside its precondition is a violation of
-- that clause. The run-time check therefore stops with
-- @Precondition of <fn> is undefined: <op> <reason>@ (or @Postcondition@),
-- not with the builtin's own error or a bare 'ArithException'.
--
-- 'guardClause' rewrites each partial builtin in the clause to an internal
-- name, 'clauseGuardTag' plus the builtin, with the context string as the
-- first argument. @%@ cannot appear in an LLMLL identifier (the
-- 'LLMLL.GuardClassifier.intBuiltinTag' precedent), so no user name, binder
-- or callee can carry the tag, and the codegen rename pass (RESERVED-NAME-1)
-- leaves it alone. The Haskell helpers it lowers to take the reserved
-- @llmll_@ prefix ('CodegenHs.emitApp').
--
-- A user call is not rewritten: the callee's own pre check names the
-- callee. @rem@ is not a builtin (a user may define it), so it is not
-- rewritten either. A body is never passed here.
guardClause :: Text -> Expr -> Expr
guardClause = guardClauseIn Set.empty

-- | 'guardClause' in the scope of the owning function's parameters.
--
-- aoc-sound1 step 11 (ADV10B-FIRST-PARAM, clause twin): RESERVED-NAME-1
-- refuses a builtin's name only at the top level; a parameter or a local
-- binder may take it. An application whose head such a binder holds is a
-- call of the binder, so it is not rewritten. The first argument is the
-- owning function's parameters, and the walk adds every binder it passes. An
-- operator node ('EOp') is the builtin whatever binders are in scope.
guardClauseIn :: Set.Set Name -> Text -> Expr -> Expr
guardClauseIn params ctx = go params
  where
    go bound e = case e of
      EApp f as
        | f `elem` clauseGuardedOps
        , f `Set.notMember` bound   -> guarded f (map (go bound) as)
        | otherwise                 -> EApp f (map (go bound) as)
      EOp o as
        | o `elem` clauseGuardedOps -> guarded o (map (go bound) as)
        | otherwise                 -> EOp o (map (go bound) as)
      ELit _          -> e
      EVar _          -> e
      -- Sequential: a binding's right-hand side sees the binders before it.
      ELet bs b       ->
        let step (bd, acc) (p, t, x) = (patNames p <> bd, (p, t, go bd x) : acc)
            (bd', rbs) = foldl step (bound, []) bs
        in ELet (reverse rbs) (go bd' b)
      EIf c t f       -> EIf (go bound c) (go bound t) (go bound f)
      EMatch sc arms  -> EMatch (go bound sc) [ (p, go (patNames p <> bound) x) | (p, x) <- arms ]
      EPair a b       -> EPair (go bound a) (go bound b)
      EHole _         -> e
      EAwait x        -> EAwait (go bound x)
      ELambda ps b    -> ELambda ps (go (Set.fromList (map fst ps) <> bound) b)
      EDo steps       ->
        let step (bd, acc) st = ( maybe bd (`Set.insert` bd) (dsName st)
                                , st { dsExpr = go bd (dsExpr st) } : acc )
            (_, rsteps) = foldl step (bound, []) steps
        in EDo (reverse rsteps)
    patNames p = case p of
      PVar n            -> Set.singleton n
      PConstructor _ ps -> Set.unions (map patNames ps)
      _                 -> Set.empty
    guarded op as = EApp (clauseGuardTag <> op) (ELit (LitString ctx) : as)

-- | aoc-sound1 step 11: the internal name of the error a failed clause check
-- raises. It is not the plain @runtime-error@, because the check is emitted in
-- the scope of the function's parameters and a parameter of that name is
-- called like any other binder ('CodegenHs.buildRenameMap').
clauseErrorName :: Name
clauseErrorName = clauseGuardTag <> "runtime-error"

-- | The prefix of the internal name 'guardClause' gives a guarded builtin.
clauseGuardTag :: Text
clauseGuardTag = "clause%"

-- | The partial builtins a clause check guards (§4.6 scope): the three the
-- verifier reflects (@map-get@, @bytes-get@, @bytes-set@), and @unwrap@,
-- @/@, @mod@ and @%@, which no clause obligation covers. BITWISE-1 / CHAR-CODE-1:
-- the five bit operations and the two character operations, whatever the
-- verifier reflects of them (CLAUSE-WELLDEF-1 §7 risk 6).
clauseGuardedOps :: [Name]
clauseGuardedOps =
  [ "map-get", "bytes-get", "bytes-set", "unwrap", "/", "mod", "%"
  , "bit-and", "bit-or", "bit-xor", "bit-shl", "bit-shr"
  , "string-code-at", "string-from-code"
  -- BYTES-UNSIZED-1: partial (a length or value pre, a range pre), so a clause
  -- check stops with "is undefined" rather than the builtin's own error.
  , "bytes-make", "bytes-slice"
  -- BYTES-TABULATE-1: a length pre and a value range, as bytes-make.
  , "bytes-tabulate" ]

-- ---------------------------------------------------------------------------
-- Compile-time Contract Evaluation (Symbolic)
-- ---------------------------------------------------------------------------

-- | Attempt to statically check a contract expression given known constant values.
-- Returns Satisfied if provable, Violated if refuted, or ContractUnchecked if unknown.
evalContract :: Name -> Contract -> Map Name Expr -> ContractResult
evalContract funcName contract env =
  case contractPre contract of
    Just preExpr ->
      case evalExprStatic env preExpr of
        Just (ELit (LitBool True))  -> checkPost
        Just (ELit (LitBool False)) ->
          Violated $ ContractViolation funcName PreViolation
            "Precondition statically evaluates to false"
        _ -> ContractUnchecked  -- Can't determine statically
    Nothing -> checkPost
  where
    checkPost = case contractPost contract of
      Nothing -> Satisfied
      Just postExpr ->
        case evalExprStatic env postExpr of
          Just (ELit (LitBool True))  -> Satisfied
          Just (ELit (LitBool False)) ->
            Violated $ ContractViolation funcName PostViolation
              "Postcondition statically evaluates to false"
          _ -> ContractUnchecked

-- ---------------------------------------------------------------------------
-- Function Environment for PBT
-- ---------------------------------------------------------------------------

-- | Top-level function environment for static evaluation.
-- Maps function name to its parameters, body and contract clauses.
type FuncEnv = Map Name FuncDef

-- | PBT-CALLEE-PRE-1: a user function as the evaluator sees it. The @pre@ is
-- evaluated at the user-call unfold in 'PBT' mode; the @post@ is carried for
-- Part B and not read yet.
data FuncDef = FuncDef
  { fdParams :: [Name]
  , fdBody   :: Expr
  , fdPre    :: Maybe Expr
  , fdPost   :: Maybe Expr
  } deriving (Show, Eq)

-- | A function with no contract (tests and callers that build a 'FuncEnv'
-- by hand).
plainFuncDef :: [Name] -> Expr -> FuncDef
plainFuncDef ps b = FuncDef ps b Nothing Nothing

-- | Maximum unfolding depth — prevents hangs on recursive def-logic.
--
-- v0.10.5 / OBLIG-PBT-2: raised from 64 → 256. With F-032's complex-type
-- generators producing lists of bounded length 8 and depth-5 nested aliases,
-- a property body that calls @transfer → find-balance → list-fold@ over a
-- realistic Ledger exhausts the prior 64-step budget before reaching a
-- terminal Bool. The 4× bump preserves the non-termination guard on
-- self-recursive def-logic (which would hit any finite cap eventually) while
-- giving real property bodies room to reduce.
maxFuel :: Int
maxFuel = 256

-- | Build a function environment from def-logic statements.
-- Excludes SLetrec (explicitly recursive — would need decreases measure).
buildFuncEnv :: [Statement] -> FuncEnv
buildFuncEnv stmts = Map.fromList
  [ (name, FuncDef (map fst params) (reifyBytesLen mRet body)
                    (contractPre contract) (contractPost contract))
  | stmt <- stmts
  , Just (name, params, mRet, contract, body) <- [normalizeDefStmt stmt]
  ]
  where
    -- Reify the declared bytes[n] length into a whole-body 'bytes-zero' so the
    -- test-path evaluator can decide the 'bytes-get' 0<=i<n precondition and
    -- discard an out-of-bounds read rather than fabricate a byte. §13.12
    -- restricts 'bytes-zero' to a whole def body, so this covers every legal
    -- occurrence; any other form is left untagged and a get on it discards.
    --
    -- TWIN: 'LLMLL.FixpointEmit.reifyBytesZeroLen' does the same rewrite with the
    -- same head-syntactic match, for the body-VC emitter rather than this
    -- evaluator (FACT-AG-LEN Stage 2, the constructor length axiom). Two
    -- reifications, one match shape, different consumers — keep them in step, and
    -- keep both matching the checker's LEVER-A0 determining-context arms in
    -- 'checkStatement' for @SDef@ and @SDefShell@ (no alias expansion); grep
    -- @bytes-zero@ in TypeCheck.hs.
    reifyBytesLen :: Maybe Type -> Expr -> Expr
    reifyBytesLen (Just (TBytes n)) (EApp "bytes-zero" []) =
      EApp "bytes-zero" [ELit (LitInt (toInteger n))]
    reifyBytesLen _ b = b

-- ---------------------------------------------------------------------------
-- Minimal Symbolic Evaluator
-- ---------------------------------------------------------------------------

-- | Symbolically evaluate simple expressions with constant folding.
-- Returns Nothing for expressions that can't be reduced to a literal.
--
-- Backward-compatible wrapper: empty FuncEnv, full fuel.
evalExprStatic :: Map Name Expr -> Expr -> Maybe Expr
evalExprStatic = evalExprStaticWith Map.empty maxFuel

-- | PBT-CALLEE-PRE-1: why a reduction stopped. Only 'Stuck' is produced so
-- far (the step-1 refactor is behaviour-neutral); 'OutOfDomain' and 'Blame'
-- are reserved for the callee-pre semantics of PBT mode.
data Halt
  = Stuck                          -- ^ the term does not reduce (an unmodelled form, a resource cap, a non-literal)
  | OutOfDomain Name               -- ^ a callee's pre is false in the property frame
  | Blame Name Name Clause Text    -- ^ caller, callee, violated clause, sample text
  | OutOfFuel                      -- ^ PBT-FUEL-MSG-1: 'maxFuel' nested unfoldings were reached
  deriving (Show, Eq)

-- | A clause of a callee's contract.
data Clause = Pre | Post
  deriving (Show, Eq)

-- | Where the evaluator stands: the property body itself, or inside the body
-- of the named user function (set at the user-call unfold).
data Frame = PropFrame | InFn Name
  deriving (Show, Eq)

-- | Which entry point is evaluating. Only 'PBT' will evaluate callee pres.
data EvalMode = Legacy | PBT
  deriving (Show, Eq)

-- | 'Maybe' to the evaluator's result: 'Nothing' is 'Stuck'.
orStuck :: Maybe a -> Either Halt a
orStuck = maybe (Left Stuck) Right

-- | The legacy 'Maybe' view of a result: every 'Halt' is 'Nothing'.
haltToMaybe :: Either Halt a -> Maybe a
haltToMaybe = either (const Nothing) Just

-- | PBT-CALLEE-PRE-1: in PBT mode a user callee's pre is decided on the
-- argument values before its body unfolds. A pre that does not reduce to a
-- Bool is Stuck, never assumed; so is one whose own evaluation halted (a pre
-- is never blamed for its own partiality). Every user-call unfold goes
-- through here (the EApp arm and the bytes-tabulate generator).
checkUserPre :: EvalMode -> Frame -> Set Name -> FuncEnv -> Int -> Name -> [Name] -> [Expr]
             -> Map Name Expr -> Maybe Expr -> Either Halt ()
checkUserPre PBT fr cs fe fuel func paramNames argVals paramEnv (Just preE) =
  case evalC PBT fr cs fe (fuel - 1) paramEnv preE of
    Right (ELit (LitBool True))  -> Right ()
    Right (ELit (LitBool False)) ->
      preFail PBT fr func
        (T.intercalate ", " [ p <> " = " <> renderValue v | (p, v) <- zip paramNames argVals ])
    -- PBT-FUEL-MSG-1: the limit reached inside a pre is still the limit.
    Left OutOfFuel               -> Left OutOfFuel
    _                            -> Left Stuck
checkUserPre _ _ _ _ _ _ _ _ _ _ = Right ()

-- | PBT-CALLEE-PRE-1: a precondition of @callee@ evaluated to false on the
-- argument values. In 'Legacy' mode this is 'Stuck', as it always was. In
-- 'PBT' mode the frame decides: written in the property body, the sample is
-- outside the callee's domain (a discard); inside the body of @g@, the run the
-- built program would stop is blamed on @g@ (a failure).
preFail :: EvalMode -> Frame -> Name -> Text -> Either Halt a
preFail Legacy _          _      _    = Left Stuck
preFail PBT    PropFrame  callee _    = Left (OutOfDomain callee)
preFail PBT    (InFn g)   callee args = Left (Blame g callee Pre args)

-- | The argument values of a builtin call, as a failure message shows them.
renderArgs :: [Expr] -> Text
renderArgs = T.intercalate ", " . map renderValue

-- | A reduced value as a failure message shows it (the literal forms match
-- 'LLMLL.PBT.formatExpr').
renderValue :: Expr -> Text
renderValue (ELit (LitInt n))    = T.pack (show n)
renderValue (ELit (LitFloat f))  = T.pack (show f)
renderValue (ELit (LitString t)) = "\"" <> t <> "\""
renderValue (ELit (LitBool b))   = if b then "true" else "false"
renderValue (ELit LitUnit)       = "()"
renderValue (EVar n)             = n
renderValue other                = T.pack (show other)

-- | PBT-CALLEE-PRE-1: the frame a lambda was written in travels with the
-- closure, as the body @(lambda#frame body)@ (property frame) or
-- @(lambda#frame g body)@ (inside @g@). The tag is not an LLMLL identifier
-- (the lexer admits no @#@), so no program name can capture it. Only 'PBT'
-- mode marks a closure, so legacy values keep their shape.
lambdaFrameTag :: Name
lambdaFrameTag = "lambda#frame"

-- The name is a string literal, so the closure substitution never rewrites it.
markLambdaFrame :: Frame -> Expr -> Expr
markLambdaFrame PropFrame b = EApp lambdaFrameTag [b]
markLambdaFrame (InFn g)  b = EApp lambdaFrameTag [ELit (LitString g), b]

-- | The frame stored in a closure body, and the body itself; an unmarked
-- body takes the given frame.
lambdaFrameOf :: Frame -> Expr -> (Frame, Expr)
lambdaFrameOf _ (EApp t [ELit (LitString g), b]) | t == lambdaFrameTag = (InFn g, b)
lambdaFrameOf _ (EApp t [b])                     | t == lambdaFrameTag = (PropFrame, b)
lambdaFrameOf fr b                                                     = (fr, b)

-- | Evaluate with separate function and value environments.
-- Fuel counter prevents non-termination on recursive calls. No constructor
-- set: a user constructor does not reduce (the 'DivergenceCheck' behaviour).
evalExprStaticWith :: FuncEnv -> Int -> Map Name Expr -> Expr -> Maybe Expr
evalExprStaticWith fe fuel env e = haltToMaybe (evalC Legacy PropFrame Set.empty fe fuel env e)

-- | PBT-EVAL-PARITY-1: as 'evalExprStaticWith', with the constructor names in
-- scope. A name in the set is a value: @(Box x)@ reduces to @EApp "Box" [x']@
-- and a bare @Red@ to @EApp "Red" []@, the shape 'matchPattern' matches.
-- 'LLMLL.PBT' passes the module's sum-type constructors plus
-- 'builtinCtorNames'.
evalExprStaticWithCtors :: Set Name -> FuncEnv -> Int -> Map Name Expr -> Expr -> Maybe Expr
evalExprStaticWithCtors cs fe fuel env e = haltToMaybe (evalC Legacy PropFrame cs fe fuel env e)

-- | PBT-CALLEE-PRE-1: the PBT entry point. As 'evalExprStaticWithCtors', in
-- 'PBT' mode from the property frame, with the 'Halt' kept.
evalExprPBT :: Set Name -> FuncEnv -> Int -> Map Name Expr -> Expr -> Either Halt Expr
evalExprPBT = evalC PBT PropFrame

-- | The sealed 'Response' constructors (TypeCheck.hs builtinEnv, EFFECT-RESP).
-- Pure values, so a property may build one and pass it to a step function.
builtinCtorNames :: Set Name
builtinCtorNames = Set.fromList ["RNone", "RText", "RCode", "RErr", "RList", "RBytes"]

evalC :: EvalMode -> Frame -> Set Name -> FuncEnv -> Int -> Map Name Expr -> Expr -> Either Halt Expr

evalC _ _ _cs _fe fuel _env _expr | fuel <= 0 = Left OutOfFuel

evalC _ _ cs _fe _fuel env (EVar name) = case Map.lookup name env of
  Just v -> Right v
  Nothing
    | name `Set.member` cs -> Right (EApp name [])
    | otherwise            -> Left Stuck
evalC _ _ _cs _fe _fuel _   (ELit lit)  = Right (ELit lit)

-- PBT-CALLEE-PRE-1 (adversary F1, F3): in PBT mode and / or / => short-circuit
-- as the built program and LLMLL.md §13.3 do, so a partial call the left
-- operand guards out is never evaluated (and never blamed or discarded).
-- Legacy mode keeps its eager evaluation.
evalC PBT fr cs fe fuel env (EOp op [l, r])
  | op `elem` ["and", "or", "=>"] = do
      lv <- evalC PBT fr cs fe fuel env l
      case (op, lv) of
        ("and", ELit (LitBool False)) -> Right (ELit (LitBool False))
        ("or",  ELit (LitBool True))  -> Right (ELit (LitBool True))
        ("=>",  ELit (LitBool False)) -> Right (ELit (LitBool True))
        (_,     ELit (LitBool _))     -> do
          rv <- evalC PBT fr cs fe fuel env r
          orStuck (evalOp op [lv, rv])
        _                             -> Left Stuck
evalC md fr cs fe fuel env (EOp op args) = do
  argVals <- mapM (evalC md fr cs fe fuel env) args
  case (op, argVals) of
    -- PBT-CALLEE-PRE-1: a zero divisor is the pre of / (evalOp declines it).
    ("/", [ELit (LitInt _), ELit (LitInt 0)]) -> preFail md fr "/" (renderArgs argVals)
    _ -> orStuck (evalOp op argVals)

evalC md fr cs fe fuel env (EIf cond thenE elseE) = do
  condVal <- evalC md fr cs fe fuel env cond
  case condVal of
    ELit (LitBool True)  -> evalC md fr cs fe fuel env thenE
    ELit (LitBool False) -> evalC md fr cs fe fuel env elseE
    _                    -> Left Stuck

evalC md fr cs fe fuel env (ELet bindings body) = do
  env' <- foldM extendEnv env bindings
  evalC md fr cs fe fuel env' body
  where
    extendEnv acc (PVar n, _mTy, expr) = do
      val <- evalC md fr cs fe fuel acc expr
      pure (Map.insert n val acc)
    extendEnv _ _ = Left Stuck  -- non-variable patterns: bail

-- FN-SHADOW-1 (fn-param-uf-1-proposal R1): a call head bound in the
-- environment (a parameter, a let or match binder, a captured closure name)
-- denotes that binder, never the program function of the same name. Such a
-- call does not reduce here, so the sample discards: the evaluator used to
-- run the top-level function and gave a property false `tested` evidence.
--
-- PBT-FN-PARAM-1: a head bound to a closure value (a lambda, with its free
-- variables already captured by the ELambda clause below) is applied to the
-- evaluated arguments. Any other bound value does not reduce.
evalC md fr cs fe fuel env (EApp func args)
  | Just bound <- Map.lookup func env = case bound of
      lam@(ELambda _ _) -> do
        argVals <- mapM (evalC md fr cs fe fuel env) args
        applyLambda md fr cs fe (fuel - 1) lam argVals
      _ -> Left Stuck
-- BYTES-TABULATE-1: the generator slot names a program function, which is not
-- a value here, so it reaches 'evalBuiltinApp' as the name. n and the extra
-- arguments are evaluated in order, as the built program forces them. A
-- generator name bound in the environment is a binder (FN-SHADOW-1): the
-- generic path below evaluates it, and the arm does not reduce.
evalC md fr cs fe fuel env (EApp "bytes-tabulate" (nE : EVar g : aEs))
  | Map.notMember g env = do
      nV  <- evalC md fr cs fe fuel env nE
      aVs <- mapM (evalC md fr cs fe fuel env) aEs
      evalBuiltinApp md fr cs fe fuel "bytes-tabulate" (nV : EVar g : aVs)
evalC md fr cs fe fuel env (EApp func args) = do
  argVals <- mapM (evalC md fr cs fe fuel env) args
  case Map.lookup func fe of
    Just (FuncDef paramNames funcBody mPre _)
      | length paramNames == length argVals -> do
          let paramEnv = Map.fromList (zip paramNames argVals)
          -- PBT-CALLEE-PRE-1: in PBT mode the callee's pre is decided on the
          -- argument values before the body unfolds. A pre that does not
          -- reduce to a Bool is Stuck, never assumed; so is one whose own
          -- evaluation halted (a pre is never blamed for its own partiality).
          checkUserPre md fr cs fe fuel func paramNames argVals paramEnv mPre
          evalC md (InFn func) cs fe (fuel - 1) paramEnv funcBody
      | otherwise -> Left Stuck  -- arity mismatch
    Nothing
      | func `Set.member` cs -> Right (EApp func argVals)
      | otherwise            -> evalBuiltinApp md fr cs fe fuel func argVals

-- Delegate holes: evaluate fallback if present
evalC md fr cs fe fuel env (EHole (HDelegate spec)) =
  case delegateOnFailure spec of
    Just fb -> evalC md fr cs fe fuel env fb
    Nothing -> Left Stuck

evalC _ _ _ _ _ _ (EHole _) = Left Stuck

-- Match expressions
evalC md fr cs fe fuel env (EMatch scrutinee arms) = do
  scrVal <- evalC md fr cs fe fuel env scrutinee
  matchArms md fr cs fe fuel env scrVal arms

-- OBLIG-PBT-2 / F-032: pairs and lambdas are values that need to flow through
-- the evaluator unchanged so higher-order builtins (list-fold, list-map) and
-- pair-destructuring builtins (first, second) can operate on PBT-generated
-- samples. Pairs reduce element-wise; lambdas are first-class values handled
-- by applyLambda when invoked.
evalC md fr cs fe fuel env (EPair a b) = do
  va <- evalC md fr cs fe fuel env a
  vb <- evalC md fr cs fe fuel env b
  pure (EPair va vb)

-- LAMBDA-CLOSURE-1: a lambda is a closure. Its free variables take their
-- values from the environment it is evaluated in, by substitution, so the
-- value carries them. 'applyLambda' evaluates a body in an environment of the
-- parameters alone, and before this a body that read an outer name (the
-- documented (fn [i] (string-char-at s i)) shape) never reduced. A parameter
-- shadows an outer name of the same spelling, so it is removed from the
-- substitution. Environment values are reduced values, closed, and each
-- re-evaluates to itself, so the substitution captures nothing.
-- FN-SHADOW-1: a captured name used as a CALL HEAD cannot be substituted (a
-- head is a name, not a term), so it is re-bound by a let at the top of the
-- body. Applying the closure then finds the head in its environment and
-- resolves it to the captured binder, not to a program function.
evalC md fr0 _ _ _ env (ELambda ps body0) =
  let (fr, body) = lambdaFrameOf fr0 body0
      m     = foldr (Map.delete . fst) env ps
      heads = [ h | h <- Set.toList (freeCallHeads body), Just _ <- [Map.lookup h m] ]
      body' = substValues m body
      wrap  = if null heads then body'
              else ELet [ (PVar h, Nothing, m Map.! h) | h <- heads ] body'
      -- PBT-CALLEE-PRE-1: the closure keeps the frame it was written in.
      -- A closure re-evaluated after substitution keeps its first mark
      -- (read off by 'lambdaFrameOf' above, then put back).
      marked = case md of
        PBT    -> markLambdaFrame fr wrap
        Legacy -> wrap
  in Right (ELambda ps marked)

evalC _ _ _ _ _ _ _ = Left Stuck

-- ---------------------------------------------------------------------------
-- Built-in Function Applications
-- ---------------------------------------------------------------------------

-- | Evaluate built-in function applications.
--
-- OBLIG-PBT-2 / F-032: signature takes FuncEnv + fuel so higher-order builtins
-- (list-fold, list-map) can apply lambdas via 'applyLambda' under the existing
-- fuel discipline. Pair, list, result, and option builtins ground out the
-- §13 core required for PBT to evaluate realistic property bodies.
--
-- Lists are encoded as cons/nil chains, mirroring how @ok@/@err@ encode
-- @Result@ at the AST level (see 'matchPattern' at line 414 — patterns
-- expect EApp ConstructorName).
evalBuiltinApp :: EvalMode -> Frame -> Set Name -> FuncEnv -> Int -> Name -> [Expr] -> Either Halt Expr
-- Result constructors (already canonical to Success/Error tags for match)
-- LAMBDA-CLOSURE-1: Success / Error are also the VALUES ok / err reduce to.
-- A closure's substitution can put one back into a body, where it is
-- evaluated again, so each reduces to itself.
evalBuiltinApp _ _ _ _ _ "Success" [val] = Right (EApp "Success" [val])
evalBuiltinApp _ _ _ _ _ "Error"   [val] = Right (EApp "Error" [val])
evalBuiltinApp _ _ _ _ _ "ok"  [val] = Right (EApp "Success" [val])
evalBuiltinApp _ _ _ _ _ "err" [val] = Right (EApp "Error" [val])
evalBuiltinApp _ _ _ _ _ "is-ok" [EApp "Success" _] = Right (ELit (LitBool True))
evalBuiltinApp _ _ _ _ _ "is-ok" [EApp "Error" _]   = Right (ELit (LitBool False))
evalBuiltinApp _ _ _ _ _ "is-ok" _                  = Left Stuck

-- Pair constructors and destructors
evalBuiltinApp _ _ _ _ _ "pair"   [a, b]      = Right (EPair a b)
evalBuiltinApp _ _ _ _ _ "first"  [EPair a _] = Right a
evalBuiltinApp _ _ _ _ _ "second" [EPair _ b] = Right b
evalBuiltinApp _ _ _ _ _ "first"  _           = Left Stuck
evalBuiltinApp _ _ _ _ _ "second" _           = Left Stuck

-- List constructors (cons/nil are the canonical list shape; downstream
-- builtins pattern-match on EApp "cons" / EApp "nil" exactly as match
-- patterns would under 'matchPattern').
evalBuiltinApp _ _ _ _ _ "cons" [hd, tl] = Right (EApp "cons" [hd, tl])
evalBuiltinApp _ _ _ _ _ "nil"  []       = Right (EApp "nil" [])
-- F-034: 'list-empty' is the nullary alias for 'nil' (TypeCheck.hs:95).
evalBuiltinApp _ _ _ _ _ "list-empty" [] = Right (EApp "nil" [])
-- F-034: 'list-prepend a xs' is the spec-surface name for 'cons a xs'
-- (TypeCheck.hs:97). Distinct from 'list-append', which appends at the tail.
evalBuiltinApp _ _ _ _ _ "list-prepend" [x, list] = Right (EApp "cons" [x, list])

-- List destructors and length.
-- F-034: 'list-head' / 'list-tail' signatures per TypeCheck.hs:100-101 are
-- '[list[a]] -> Result a string' and '[list[a]] -> Result (list[a]) string'.
-- The pre-F-034 clauses returned the raw element / raw tail, which mis-typed
-- the evaluator output relative to the type-checker — any property body
-- pattern-matching '(match (list-head xs) ((Success v) ...) ((Error _) ...))'
-- failed to reduce. Empty-list arms were absent and fell through to Nothing;
-- post-F-034 they return Error-tagged so 'unwrap-or (list-head xs) def' and
-- '(match (list-head xs) ((Success ...) ...) ((Error _) ...))' both reduce.
evalBuiltinApp _ _ _ _ _ "list-head" [EApp "cons" [hd, _]] =
  Right (EApp "Success" [hd])
evalBuiltinApp _ _ _ _ _ "list-head" [EApp "nil"  []]      =
  Right (EApp "Error" [ELit (LitString "list-head: empty list")])
evalBuiltinApp _ _ _ _ _ "list-tail" [EApp "cons" [_, tl]] =
  Right (EApp "Success" [tl])
evalBuiltinApp _ _ _ _ _ "list-tail" [EApp "nil"  []]      =
  Right (EApp "Error" [ELit (LitString "list-tail: empty list")])
evalBuiltinApp _ _ _ _ _ "list-is-empty?" [EApp "nil"  []]      = Right (ELit (LitBool True))
evalBuiltinApp _ _ _ _ _ "list-is-empty?" [EApp "cons" [_, _]]  = Right (ELit (LitBool False))
evalBuiltinApp _ _ _ _ _ "list-length" [list]
  | Just n <- listLengthCons list = Right (ELit (LitInt (toInteger n)))
  | otherwise                     = Left Stuck

-- List append: append element to end (per builtinEnv: list[a] -> a -> list[a])
evalBuiltinApp _ _ _ _ _ "list-append" [list, elt]
  | Just appended <- consAppendElt list elt = Right appended
  | otherwise                               = Left Stuck

-- Higher-order list operations: fold, map, filter invoke a lambda.
evalBuiltinApp md fr cs fe fuel "list-fold"   [list, acc, fn] = foldCons   md fr cs fe fuel list acc fn
evalBuiltinApp md fr cs fe fuel "list-map"    [list, fn]      = mapCons    md fr cs fe fuel list fn
-- F-034: 'list-filter xs (fn [x] body)' keeps cons cells whose predicate
-- reduces to True. Mirrors mapCons' fuel discipline.
evalBuiltinApp md fr cs fe fuel "list-filter" [list, fn]      = filterCons md fr cs fe fuel list fn

-- F-034: 'int-to-string' (TypeCheck.hs:119): canonical decimal, includes
-- sign for negative values. Required by c02 transfer log-entry bodies.
evalBuiltinApp _ _ _ _ _ "int-to-string" [ELit (LitInt n)] =
  Right (ELit (LitString (T.pack (show n))))
evalBuiltinApp _ _ _ _ _ "int-to-string" _ = Left Stuck

-- F-034: 'string-concat-many xs' (TypeCheck.hs:115) concatenates a
-- fully-evaluated cons-chain of string literals. Returns Nothing on
-- non-literal elements or unresolved structure (property body discards,
-- conservative behaviour).
evalBuiltinApp _ _ _ _ _ "string-concat-many" [list]
  | Just s <- stringConcatMany list = Right (ELit (LitString s))
  | otherwise                       = Left Stuck

-- Option-like helpers: unwrap-or extracts Success payload or returns fallback.
evalBuiltinApp _ _ _ _ _ "unwrap-or" [EApp "Success" [v], _]   = Right v
evalBuiltinApp _ _ _ _ _ "unwrap-or" [EApp "Error"   [_], def] = Right def
evalBuiltinApp _ _ _ _ _ "unwrap-or" _                         = Left Stuck
-- 'unwrap' extracts Success payload; Error is irreducible in the static
-- evaluator (no panic value), so the property body discards on Error
-- samples. F-033: 'unwrap' is registered in TypeCheck.hs:128 but had no
-- clause here, so c02-shape bodies dereferencing '(unwrap (balance …))'
-- discarded universally.
evalBuiltinApp _ _ _ _ _ "unwrap" [EApp "Success" [v]] = Right v
-- PBT-CALLEE-PRE-1: unwrap of an Error is a pre failure (the built program
-- panics there), decided by frame.
evalBuiltinApp md fr _ _ _ "unwrap" args@[EApp "Error"   [_]] = preFail md fr "unwrap" (renderArgs args)
evalBuiltinApp _ _ _ _ _ "unwrap" _                    = Left Stuck
-- Some / None / is-some: Option-shaped helpers commonly used by agent emissions.
-- Treat 'some'/'none' as Result-shaped tags (Success payload / Error unit) so
-- pattern-matching and is-ok stay consistent.
evalBuiltinApp _ _ _ _ _ "some" [val] = Right (EApp "Success" [val])
evalBuiltinApp _ _ _ _ _ "none" []    = Right (EApp "Error" [ELit LitUnit])
evalBuiltinApp _ _ _ _ _ "is-some" [EApp "Success" _] = Right (ELit (LitBool True))
evalBuiltinApp _ _ _ _ _ "is-some" [EApp "Error"   _] = Right (ELit (LitBool False))
evalBuiltinApp _ _ _ _ _ "is-some" _                  = Left Stuck

-- F-GATE-8: string-length and string-empty? are registered in TypeCheck.hs:109,118
-- but were absent from the static evaluator. Adding them here allows check blocks
-- that test string-predicate properties to evaluate on literal arguments.
-- Both are constant-folding only: non-literal arguments fall through to Nothing.
evalBuiltinApp _ _ _ _ _ "string-length" [ELit (LitString s)] =
  Right (ELit (LitInt (toInteger (T.length s))))
evalBuiltinApp _ _ _ _ _ "string-length" _ = Left Stuck

evalBuiltinApp _ _ _ _ _ "string-empty?" [ELit (LitString s)] =
  Right (ELit (LitBool (T.null s)))
evalBuiltinApp _ _ _ _ _ "string-empty?" _ = Left Stuck

-- Map operations (test-path static evaluator). Constructors reduce to a
-- normalized store-chain over 'map-empty'; destructors walk it outermost-first
-- (last-writer-wins). 'map-has' is TOTAL — it always reduces to a Bool.
-- 'map-get' is PARTIAL: an absent key (or a 'map-empty' base) returns Nothing,
-- so PBT discards the sample per the 'map-has' precondition (LLMLL.md §13.12).
-- Keys and values are already-reduced literals here (the EApp handler reduces
-- args before dispatch), compared by derived Eq.
evalBuiltinApp _ _ _ _ _ "map-empty" []      = Right (EApp "map-empty" [])
evalBuiltinApp _ _ _ _ _ "map-put" [m, k, v] = Right (EApp "map-put" [m, k, v])
evalBuiltinApp _ _ _ _ _ "map-has" [m, k]    = Right (ELit (LitBool (mapChainHas m k)))
-- PBT-CALLEE-PRE-1: an absent key on a fully known chain is a failed
-- map-has pre; an unresolved base is Stuck.
evalBuiltinApp md fr _ _ _ "map-get" args@[m, k] = case mapChainLookup m k of
  Just v                    -> Right v
  Nothing | mapChainKnown m -> preFail md fr "map-get" (renderArgs args)
          | otherwise       -> Left Stuck

-- Bytes operations (test-path static evaluator). 'bytes-zero' is length-tagged
-- by 'buildFuncEnv'; 'bytes-set' builds an override chain over it. 'bytes-get'
-- is PARTIAL on the 0<=i<n precondition (LLMLL.md §13.12): an out-of-bounds
-- index (or an untagged, length-unknown base) returns Nothing, so PBT discards
-- the sample rather than fabricating a byte. 'bytes-length' reads the tag.
evalBuiltinApp _ _ _ _ _ "bytes-zero" [ELit (LitInt n)] =
  Right (EApp "bytes-zero" [ELit (LitInt n)])
-- BYTES-SET-PBT-PRE-1: 'bytes-set' is PARTIAL on its precondition too
-- (0 <= i < n, 0 <= v <= 255; LLMLL.md §13.12). A sample outside it fails at
-- run time in the built program, so the evaluator discards it (Nothing), as
-- 'bytes-get' does, instead of building a store the program never reaches.
-- An untagged base, whose length is unknown, cannot certify the bound and
-- discards as well. LLMLL.md §5.1 "Precondition-guarded samples".
evalBuiltinApp _ _ _ _ _ "bytes-set" [b, ELit (LitInt i), ELit (LitInt v)]
  | Just n <- bytesChainLen b, i >= 0, i < n, v >= 0, v <= 255 =
      Right (EApp "bytes-set" [b, ELit (LitInt i), ELit (LitInt v)])
-- BYTES-UNSIZED-1 (step 3, S4): on the canonical value 'bytesValTag' (both
-- byte types), the three operations run the runtime's ByteString instance.
-- The pre is decided here first, so a failed one discards (Nothing) and the
-- runtime's error is never raised in the checker.
evalBuiltinApp _ _ _ _ _ "bytes-set" [b, ELit (LitInt i), ELit (LitInt v)]
  | Just bs <- bytesFlat b, i >= 0, i < toInteger (BS.length bs), v >= 0, v <= 255 =
      Right (bytesValE (RP.bytes_set bs i v))
-- PBT-CALLEE-PRE-1: every in-range set on a known length matched above, so a
-- known length here means the index or the byte is outside its pre. An
-- unknown base stays Stuck.
evalBuiltinApp md fr _ _ _ "bytes-set" args@[b, ELit (LitInt _), ELit (LitInt _)]
  | Just _ <- knownBytesLen b = preFail md fr "bytes-set" (renderArgs args)
evalBuiltinApp _ _ _ _ _ "bytes-set" _                  = Left Stuck
evalBuiltinApp _ _ _ _ _ "bytes-length" [b]
  | Just bs <- bytesFlat b = Right (ELit (LitInt (toInteger (RP.bytes_length bs))))
evalBuiltinApp _ _ _ _ _ "bytes-length" [b]             = orStuck (ELit . LitInt <$> bytesChainLen b)
evalBuiltinApp md fr _ _ _ "bytes-get" args@[b, ELit (LitInt i)]
  | Just bs <- bytesFlat b =
      if i >= 0 && i < toInteger (BS.length bs) then Right (ELit (LitInt (RP.bytes_get bs i)))
      else preFail md fr "bytes-get" (renderArgs args)
-- PBT-CALLEE-PRE-1: out of bounds on a known length is a pre failure; an
-- unknown length is Stuck.
evalBuiltinApp md fr _ _ _ "bytes-get" args@[b, ELit (LitInt i)] = case bytesChainGet b i of
  Just v                          -> Right v
  Nothing | Just _ <- bytesChainLen b -> preFail md fr "bytes-get" (renderArgs args)
          | otherwise                 -> Left Stuck
-- BYTES-UNSIZED-1 (step 3, S4): the nine new operations, each answered by its
-- 'LLMLL.RuntimePure' body (PBT-EVAL-PARITY-1). A partial one (bytes-make,
-- bytes-slice) decides its pre first and discards on failure, as bytes-get
-- does. bytes-make and bytes-widen of a length past 'rangeCap' discard, as
-- 'range' does, so the value is never built in the checker's memory. A
-- Result's Error carries the int offset the runtime gives.
evalBuiltinApp _ _ _ _ _ "bytes#" [xs]
  | Just _ <- bytesFlat (EApp bytesValTag [xs]) = Right (EApp bytesValTag [xs])
evalBuiltinApp _ _ _ _ _ "bytes-make" [ELit (LitInt n), ELit (LitInt v)]
  | n >= 0, n <= rangeCap, v >= 0, v <= 255 = Right (bytesValE (RP.bytes_make n v))
-- PBT-CALLEE-PRE-1: a negative length or a fill outside 0..255 fails the pre;
-- a length past 'rangeCap' (a resource cap) falls through to Stuck.
evalBuiltinApp md fr _ _ _ "bytes-make" args@[ELit (LitInt n), ELit (LitInt v)]
  | n < 0 || v < 0 || v > 255 = preFail md fr "bytes-make" (renderArgs args)
-- BYTES-TABULATE-1: each byte is the generator's value at its index, by the
-- evaluator's own user-call step, then the runtime body builds the value. A
-- length past 'rangeCap', a reduction that fails or a value outside 0..255
-- discards the sample (the built program stops there).
evalBuiltinApp md fr cs fe fuel "bytes-tabulate" (ELit (LitInt n) : EVar g : aVs)
  | n >= 0, n <= rangeCap
  , Just (FuncDef ps body gPre _) <- Map.lookup g fe
  , length ps == length aVs + 1 = do
      -- PBT-CALLEE-PRE-1 (adversary F2): each generator call is a user call,
      -- so the generator's pre is decided first, in the caller's frame.
      let genAt i = do
            let argVs = aVs ++ [ELit (LitInt i)]
                penv  = Map.fromList (zip ps argVs)
            checkUserPre md fr cs fe fuel g ps argVs penv gPre
            evalC md (InFn g) cs fe (fuel - 1) penv body
      vs <- mapM genAt [0 .. n - 1]
      ws <- mapM tabByte vs
      let m = Map.fromList (zip [0 ..] ws)
      pure (bytesValE (RP.bytes_tabulate n (m Map.!)))
  where
    -- PBT-CALLEE-PRE-1: an int outside 0..255 fails the value pre; a value
    -- that is not an int is Stuck.
    tabByte (ELit (LitInt v))
      | v >= 0, v <= 255 = Right v
      | otherwise        = preFail md fr "bytes-tabulate"
                             (renderArgs [ELit (LitInt n), EVar g] <> ": byte " <> T.pack (show v))
    tabByte _            = Left Stuck
-- PBT-CALLEE-PRE-1: a negative length fails the pre; past 'rangeCap' is Stuck.
evalBuiltinApp md fr _ _ _ "bytes-tabulate" args@(ELit (LitInt n) : EVar _ : _)
  | n < 0 = preFail md fr "bytes-tabulate" (renderArgs args)
evalBuiltinApp md fr _ _ _ "bytes-slice" args@[b, ELit (LitInt s), ELit (LitInt e)] = do
  bs <- orStuck (bytesFlat b)
  if s >= 0 && s <= e && e <= toInteger (BS.length bs)
    then Right (bytesValE (RP.bytes_slice bs s e))
    else preFail md fr "bytes-slice" (renderArgs args)
evalBuiltinApp _ _ _ _ _ "bytes-concat" [a, b] = orStuck $
  bytesValE <$> (RP.bytes_concat <$> bytesFlat a <*> bytesFlat b)
evalBuiltinApp _ _ _ _ _ "bytes-concat-many" [xs] = orStuck $
  bytesValE . RP.bytes_concat_many <$> (mapM bytesFlat =<< consToList xs)
evalBuiltinApp _ _ _ _ _ "bytes-to-list" [b] = orStuck $
  listE . map (ELit . LitInt) . RP.bytes_to_list <$> bytesFlat b
evalBuiltinApp _ _ _ _ _ "bytes-widen" [b] = orStuck $ bytesValE . RP.bytes_widen <$> bytesWords b
evalBuiltinApp _ _ _ _ _ "bytes-from-list" [xs] = orStuck $ do
  vs <- mapM intLit =<< consToList xs
  pure $ case RP.bytes_from_list vs of
    Left k   -> EApp "Error" [ELit (LitInt k)]
    Right bs -> EApp "Success" [bytesValE bs]
evalBuiltinApp _ _ _ _ _ "bytes-from-string" [s] = orStuck $ bytesValE . RP.bytes_from_string <$> strV s
evalBuiltinApp _ _ _ _ _ "bytes-to-string" [b] = orStuck $ do
  bs <- bytesFlat b
  pure $ case RP.bytes_to_string bs of
    Left k  -> EApp "Error" [ELit (LitInt k)]
    Right s -> EApp "Success" [strE s]

-- PBT-EVAL-PARITY-1. The pure §13 builtins, each answered by the SAME
-- definition the generated program runs ('LLMLL.RuntimePure', pinned to
-- 'LLMLL.CodegenHs.runtimePreamble' by a Spec.hs test). The glue copies the
-- codegen call seam: an int index is narrowed with 'fromIntegral' to 'Int'
-- exactly as the Class A shims in 'CodegenHs.emitApp' narrow it, an
-- 'Either' becomes the Success / Error tags 'matchPattern' reads, and a list
-- is the cons/nil chain. A non-literal argument does not reduce (Nothing).
evalBuiltinApp md fr _ _ _ "mod" args@[ELit (LitInt a), ELit (LitInt b)]
  | b /= 0    = Right (ELit (LitInt (a `mod` b)))
  | otherwise = preFail md fr "mod" (renderArgs args)
evalBuiltinApp _ _ _ _ _ "abs" [ELit (LitInt a)] = Right (ELit (LitInt (RP.llmll_abs a)))
evalBuiltinApp _ _ _ _ _ "min" [ELit (LitInt a), ELit (LitInt b)] = Right (ELit (LitInt (RP.llmll_min a b)))
evalBuiltinApp _ _ _ _ _ "max" [ELit (LitInt a), ELit (LitInt b)] = Right (ELit (LitInt (RP.llmll_max a b)))
evalBuiltinApp _ _ _ _ _ "string-concat" [a, b] = orStuck $
  strE <$> (RP.string_concat <$> strV a <*> strV b)
evalBuiltinApp _ _ _ _ _ "string-contains" [h, n] = orStuck $
  boolE <$> (RP.string_contains <$> strV h <*> strV n)
evalBuiltinApp _ _ _ _ _ "string-slice" [s, f, t] = orStuck $
  strE <$> (RP.string_slice <$> strV s <*> intIx f <*> intIx t)
evalBuiltinApp _ _ _ _ _ "string-char-at" [s, i] = orStuck $
  strE <$> (RP.string_char_at <$> strV s <*> intIx i)
-- CHAR-CODE-1 / BITWISE-1. The runtime raises on a failed pre, so the sample
-- discards there (Nothing), as 'bytes-get' does ("Precondition-guarded samples",
-- LLMLL.md §5.1). A large left shift discards too, as 'range' does past
-- 'rangeCap': the value would be built in the checker's own memory.
evalBuiltinApp md fr _ _ _ "string-code-at" args@[s, ELit (LitInt i)] = do
  sv <- orStuck (strV s)
  case RP.string_char_at sv i of
    "" -> preFail md fr "string-code-at" (renderArgs args)
    _  -> Right (ELit (LitInt (RP.string_code_at sv i)))
evalBuiltinApp md fr _ _ _ "string-from-code" args@[ELit (LitInt c)]
  | c >= 0, c <= 1114111, c < 55296 || c > 57343 = Right (strE (RP.string_from_code c))
  | otherwise = preFail md fr "string-from-code" (renderArgs args)
evalBuiltinApp md fr _ _ _ "bit-and" args@[ELit (LitInt a), ELit (LitInt b)]
  | a >= 0, b >= 0 = Right (ELit (LitInt (RP.bit_and a b)))
  | otherwise      = preFail md fr "bit-and" (renderArgs args)
evalBuiltinApp md fr _ _ _ "bit-or" args@[ELit (LitInt a), ELit (LitInt b)]
  | a >= 0, b >= 0 = Right (ELit (LitInt (RP.bit_or a b)))
  | otherwise      = preFail md fr "bit-or" (renderArgs args)
evalBuiltinApp md fr _ _ _ "bit-xor" args@[ELit (LitInt a), ELit (LitInt b)]
  | a >= 0, b >= 0 = Right (ELit (LitInt (RP.bit_xor a b)))
  | otherwise      = preFail md fr "bit-xor" (renderArgs args)
evalBuiltinApp md fr _ _ _ "bit-shl" args@[ELit (LitInt a), ELit (LitInt k)]
  | a >= 0, k >= 0, k <= rangeCap = Right (ELit (LitInt (RP.bit_shl a k)))
  | a < 0 || k < 0                = preFail md fr "bit-shl" (renderArgs args)
evalBuiltinApp md fr _ _ _ "bit-shr" args@[ELit (LitInt a), ELit (LitInt k)]
  | a >= 0, k >= 0 = Right (ELit (LitInt (RP.bit_shr a k)))
  | otherwise      = preFail md fr "bit-shr" (renderArgs args)
evalBuiltinApp _ _ _ _ _ "string-split" [sep, s] = orStuck $
  strListE <$> (RP.string_split <$> strV sep <*> strV s)
evalBuiltinApp _ _ _ _ _ "string-trim"    [s] = orStuck $ strE . RP.string_trim    <$> strV s
evalBuiltinApp _ _ _ _ _ "string-lower"   [s] = orStuck $ strE . RP.string_lower   <$> strV s
evalBuiltinApp _ _ _ _ _ "string-upper"   [s] = orStuck $ strE . RP.string_upper   <$> strV s
evalBuiltinApp _ _ _ _ _ "path-normalize" [s] = orStuck $ strE . RP.path_normalize <$> strV s
-- STR-ORDER-1.
evalBuiltinApp _ _ _ _ _ "string-compare" [a, b] = orStuck $
  ELit . LitInt <$> (RP.string_compare <$> strV a <*> strV b)
-- GENERIC-COMPARE-1. The runtime's llmll_compare over 'OrdK', whose derived
-- Ord is the generated program's Ord at each type in O (see LIST-SORT-1
-- below). An operand outside O, or not yet a value, does not reduce.
evalBuiltinApp _ _ _ _ _ "compare" [a, b] = orStuck $ do
  ka <- ordKeyOf a
  kb <- ordKeyOf b
  pure (ELit (LitInt (RP.llmll_compare ka kb)))
evalBuiltinApp _ _ _ _ _ "string-to-int" [s] = orStuck $
  eitherE (ELit . LitInt) . RP.string_to_int <$> strV s
evalBuiltinApp _ _ _ _ _ "regex-match" [p, s] = orStuck $
  boolE <$> (RP.regex_match <$> strV p <*> strV s)
evalBuiltinApp _ _ _ _ _ "regex-find" [p, s] = orStuck $
  strListE <$> (RP.regex_find <$> strV p <*> strV s)
evalBuiltinApp _ _ _ _ _ "regex-find-all" [p, s] = orStuck $
  listE . map strListE <$> (RP.regex_find_all <$> strV p <*> strV s)
evalBuiltinApp _ _ _ _ _ "regex-replace-all" [p, s, r] = orStuck $
  strE <$> (RP.regex_replace_all <$> strV p <*> strV s <*> strV r)
evalBuiltinApp _ _ _ _ _ "regex-spans" [p, s] = orStuck $
  listE . map (\(a, b) -> EPair (ELit (LitInt a)) (ELit (LitInt b)))
    <$> (RP.regex_spans <$> strV p <*> strV s)
-- 'range' is capped: a property such as (range 0 (* x 1000000)) would build a
-- chain of millions of cells. Past 'rangeCap' the sample discards.
evalBuiltinApp _ _ _ _ _ "range" [ELit (LitInt a), ELit (LitInt b)]
  | b - a <= rangeCap = Right (listE (map (ELit . LitInt) (RP.range a b)))
evalBuiltinApp _ _ _ _ _ "list-nth" [xs, i] = orStuck $ do
  elts <- consToList xs
  ix   <- intIx i
  pure (eitherE id (RP.list_nth elts ix))
-- 'list_contains' is 'flip elem' over the runtime's derived Eq; here Eq is
-- 'valueEq', which declines (Nothing) where the Expr encoding is not
-- canonical (map / bytes chains, lambdas).
evalBuiltinApp _ _ _ _ _ "list-contains" [xs, x] = orStuck $ do
  elts <- consToList xs
  hits <- mapM (valueEq x) elts
  pure (boolE (or hits))
-- LIST-SORT-1. The order is the runtime's: 'OrdK' derives Ord, which on one
-- constructor is the Ord of Integer, String, Bool and pairs that the generated
-- program's list_sort uses. An element outside O (or not yet a value) does
-- not reduce. list-sort-by applies the key lambda once per element, under
-- mapCons' fuel discipline, and sorts with the runtime's stable sortOn.
evalBuiltinApp _ _ _ _ _ "list-sort" [xs] = orStuck $ do
  ks <- mapM ordKeyOf =<< consToList xs
  pure (listE (map fromOrdK (RP.list_sort ks)))
evalBuiltinApp md fr cs fe fuel "list-sort-by" [xs, fn] = do
  elts <- orStuck (consToList xs)
  keys <- orStuck . consToList =<< mapCons md fr cs fe fuel xs fn
  ks   <- orStuck (mapM ordKeyOf keys)
  pure (listE (map snd (RP.list_sort_by (zip ks elts) fst)))
evalBuiltinApp _ _ _ _ _ "list-reverse" [xs] = orStuck $ listE . RP.list_reverse <$> consToList xs
-- MAP-ITER-1. The store-chain is made canonical (one entry per key, last
-- writer wins) as a Data.Map keyed by 'OrdK', and the runtime's map_keys /
-- map_entries list it. So two maps built in different orders list alike, the
-- extensionality that map = has and that 'valueEq' cannot see on a chain.
evalBuiltinApp _ _ _ _ _ "map-keys" [m] = orStuck $
  listE . map fromOrdK . RP.map_keys <$> mapChainToMap m
evalBuiltinApp _ _ _ _ _ "map-entries" [m] = orStuck $
  listE . map snd . RP.map_entries <$> mapChainToMap m

evalBuiltinApp _ _ _ _ _ _ _ = Left Stuck

-- | PBT-EVAL-PARITY-1: every builtin name 'evalBuiltinApp' and 'evalOp' reduce.
-- The coverage gate in Spec.hs subtracts this set from 'builtinEnv' and
-- requires the remainder to equal a reviewed exclusion list, so a new
-- builtin cannot land unmodeled without a stated reason.
modeledBuiltins :: Set Name
modeledBuiltins = Set.fromList
  [ "+", "-", "*", "/", "mod", "=", "!=", "<", ">", "<=", ">="
  , "and", "or", "not", "=>", "<=>"
  , "pair", "first", "second"
  , "list-empty", "list-append", "list-prepend", "list-contains", "list-length"
  , "list-head", "list-tail", "list-map", "list-filter", "list-fold", "list-nth", "range"
  , "string-length", "string-contains", "string-concat", "string-slice", "string-char-at"
  , "string-split", "string-trim", "string-concat-many", "regex-match", "regex-find"
  , "regex-find-all", "regex-spans", "string-lower", "string-upper", "path-normalize"
  , "string-empty?", "int-to-string", "string-to-int", "abs", "min", "max"
  , "string-compare", "list-sort", "list-sort-by", "list-reverse", "compare"
  , "map-keys", "map-entries", "regex-replace-all"
  , "string-code-at", "string-from-code"
  , "bit-and", "bit-or", "bit-xor", "bit-shl", "bit-shr"
  , "ok", "err", "is-ok", "unwrap", "unwrap-or"
  , "bytes-length", "bytes-get", "bytes-set", "bytes-zero"
  , "bytes-make", "bytes-slice", "bytes-concat", "bytes-concat-many"
  , "bytes-from-list", "bytes-to-list", "bytes-widen"
  , "bytes-from-string", "bytes-to-string"
  , "bytes-tabulate"
  , "map-has", "map-get", "map-put", "map-empty"
  ]

-- | Longest list 'range' builds in the evaluator.
rangeCap :: Integer
rangeCap = 10000

strV :: Expr -> Maybe String
strV (ELit (LitString t)) = Just (T.unpack t)
strV _                    = Nothing

-- | An index argument as the runtime takes it. INT-INDEX-WRAP-1: the identity on
-- the unbounded int, because the runtime definitions ('LLMLL.RuntimePure') now
-- compare the Integer and narrow only inside the collection. It used to copy
-- the codegen seam, 'fromIntegral' to 'Int', and wrap 2^64 to 0 as it did.
intIx :: Expr -> Maybe Integer
intIx (ELit (LitInt n)) = Just n
intIx _                 = Nothing

strE :: String -> Expr
strE = ELit . LitString . T.pack

boolE :: Bool -> Expr
boolE = ELit . LitBool

listE :: [Expr] -> Expr
listE = foldr (\e acc -> EApp "cons" [e, acc]) (EApp "nil" [])

strListE :: [String] -> Expr
strListE = listE . map strE

eitherE :: (a -> Expr) -> Either String a -> Expr
eitherE _ (Left m)  = EApp "Error" [strE m]
eitherE f (Right v) = EApp "Success" [f v]

-- | LIST-SORT-1: a reduced value of a type in the ordered types O.
data OrdK = OKInt Integer | OKStr String | OKBool Bool | OKPair OrdK OrdK
  deriving (Eq, Ord)

ordKeyOf :: Expr -> Maybe OrdK
ordKeyOf (ELit (LitInt n))    = Just (OKInt n)
ordKeyOf (ELit (LitString t)) = Just (OKStr (T.unpack t))
ordKeyOf (ELit (LitBool b))   = Just (OKBool b)
ordKeyOf (EPair a b)          = OKPair <$> ordKeyOf a <*> ordKeyOf b
ordKeyOf _                    = Nothing

fromOrdK :: OrdK -> Expr
fromOrdK (OKInt n)    = ELit (LitInt n)
fromOrdK (OKStr s)    = strE s
fromOrdK (OKBool b)   = boolE b
fromOrdK (OKPair a b) = EPair (fromOrdK a) (fromOrdK b)

consToList :: Expr -> Maybe [Expr]
consToList (EApp "nil"  [])      = Just []
consToList (EApp "cons" [hd, tl]) = (hd :) <$> consToList tl
consToList _                     = Nothing

-- | PBT-EVAL-PARITY-1: structural equality over reduced values, the derived
-- Eq the generated program uses. Declines (Nothing) on a map or bytes chain,
-- whose Expr encoding is not canonical (two insert orders, one map), and on a
-- lambda, which has no Eq.
valueEq :: Expr -> Expr -> Maybe Bool
valueEq (ELit a) (ELit b) = Just (a == b)
valueEq (EPair a1 b1) (EPair a2 b2) = (&&) <$> valueEq a1 a2 <*> valueEq b1 b2
valueEq (EApp c as) (EApp d bs)
  | c `elem` opaque || d `elem` opaque = Nothing
  | c /= d || length as /= length bs   = Just False
  | otherwise                          = and <$> zipWithM valueEq as bs
  where opaque = ["map-put", "map-empty", "bytes-set", "bytes-zero"]
valueEq _ _ = Nothing

-- ---------------------------------------------------------------------------
-- Map Helpers (test-path static evaluator)
-- ---------------------------------------------------------------------------
-- Walk a normalized 'map-put' store-chain over a 'map-empty' base,
-- outermost-first. Structurally decreasing on a finite chain, so no fuel is
-- threaded (the walk applies no lambda). Keys are compared by derived Eq on the
-- reduced literal argVals.

-- | True iff key 'k' is present in the store-chain (presence is
-- order-independent; walk order only matters for last-writer-wins lookup).
mapChainHas :: Expr -> Expr -> Bool
mapChainHas (EApp "map-put" [inner, k', _]) k
  | k' == k   = True
  | otherwise = mapChainHas inner k
mapChainHas _ _ = False

-- | MAP-ITER-1: the chain as a Data.Map from the ordered key to the entry's
-- (key, value) pair expression, so map-keys and map-entries read one
-- structure. Built from the 'map-empty' base
-- outward, so a later 'map-put' overwrites an earlier one. Nothing on a base
-- that is not 'map-empty' (an unresolved map) or a key outside O.
mapChainToMap :: Expr -> Maybe (Map OrdK Expr)
mapChainToMap (EApp "map-empty" []) = Just Map.empty
mapChainToMap (EApp "map-put" [inner, k, v]) = do
  m  <- mapChainToMap inner
  ok <- ordKeyOf k
  pure (Map.insert ok (EPair k v) m)
mapChainToMap _ = Nothing

-- | Value at key 'k', last-writer-wins (outermost 'map-put' first). Nothing on
-- an absent key or the 'map-empty' base — the 'map-has' precondition is
-- violated there, so PBT discards the sample rather than fabricating a value.
-- | PBT-CALLEE-PRE-1: a chain of 'map-put' over 'map-empty', so an absent key
-- is known absent.
mapChainKnown :: Expr -> Bool
mapChainKnown (EApp "map-empty" [])         = True
mapChainKnown (EApp "map-put" [inner, _, _]) = mapChainKnown inner
mapChainKnown _                             = False

mapChainLookup :: Expr -> Expr -> Maybe Expr
mapChainLookup (EApp "map-put" [inner, k', v]) k
  | k' == k   = Just v
  | otherwise = mapChainLookup inner k
mapChainLookup _ _ = Nothing

-- ---------------------------------------------------------------------------
-- Bytes Helpers (test-path static evaluator)
-- ---------------------------------------------------------------------------
-- Walk a 'bytes-set' override chain over a length-tagged 'bytes-zero' base.

-- | Length carried by a bytes normal form: the tagged 'bytes-zero' base, which
-- 'bytes-set' preserves. Nothing if the base is untagged (e.g. a bytes param or
-- an un-reified 'bytes-zero'), so a get on it cannot certify in-bounds.
-- | PBT-CALLEE-PRE-1: the length of either byte form, when it is known.
knownBytesLen :: Expr -> Maybe Integer
knownBytesLen b = case bytesChainLen b of
  Just n  -> Just n
  Nothing -> toInteger . BS.length <$> bytesFlat b

bytesChainLen :: Expr -> Maybe Integer
bytesChainLen (EApp "bytes-zero" [ELit (LitInt n)]) = Just n
bytesChainLen (EApp "bytes-set" [b, _, _])          = bytesChainLen b
bytesChainLen _                                     = Nothing

-- | Byte at index 'i' over the override chain (outermost 'bytes-set' first);
-- the 'bytes-zero' base reads 0. Nothing when 'i' is outside the declared
-- 0<=i<n bound (the 'bytes-get' precondition is violated → PBT discards) or the
-- base length is unknown.
bytesChainGet :: Expr -> Integer -> Maybe Expr
bytesChainGet b i = do
  n <- bytesChainLen b
  if i < 0 || i >= n
    then Nothing
    else Just (ELit (LitInt (bytesWalk b i)))
  where
    bytesWalk (EApp "bytes-set" [base, ELit (LitInt j), ELit (LitInt v)]) idx
      | j == idx  = v
      | otherwise = bytesWalk base idx
    bytesWalk (EApp "bytes-set" [base, _, _]) idx = bytesWalk base idx
    bytesWalk _ _ = 0

-- | BYTES-UNSIZED-1 (step 3, S4): the canonical byte value of the evaluator,
-- for @bytes@ and @bytes[n]@ alike: the tag applied to a cons/nil chain of
-- int literals, each in 0..255. The tag is not an LLMLL identifier (the
-- lexer admits no @#@), so no program function can capture it. The value
-- re-evaluates to itself (the "bytes#" arm of 'evalBuiltinApp'), as a closure
-- substitution requires. 'valueEq' compares two of them structurally, which
-- is the runtime's Eq, because the chain is canonical; it still declines
-- against the 'bytes-zero' override chain, which is not.
bytesValTag :: Name
bytesValTag = "bytes#"

-- | The canonical value of a byte string.
bytesValE :: BS.ByteString -> Expr
bytesValE bs = EApp bytesValTag [listE (map (ELit . LitInt . toInteger) (BS.unpack bs))]

-- | The bytes of a canonical value; Nothing on any other form or on an
-- element outside 0..255.
bytesFlat :: Expr -> Maybe BS.ByteString
bytesFlat (EApp "bytes#" [xs]) = do
  vs <- mapM intLit =<< consToList xs
  if all (\v -> v >= 0 && v <= 255) vs then Just (BS.pack (map fromInteger vs)) else Nothing
bytesFlat _ = Nothing

-- | The bytes of either form: the canonical value, or a 'bytes-zero' override
-- chain of a known length up to 'rangeCap' (bytes-widen of a sized value).
bytesWords :: Expr -> Maybe [Word8]
bytesWords b
  | Just bs <- bytesFlat b = Just (BS.unpack bs)
  | Just n <- bytesChainLen b, n <= rangeCap =
      mapM (\i -> bytesChainGet b i >>= intLit >>= byteOf) [0 .. n - 1]
  | otherwise = Nothing
  where byteOf v = if v >= 0 && v <= 255 then Just (fromInteger v) else Nothing

intLit :: Expr -> Maybe Integer
intLit (ELit (LitInt n)) = Just n
intLit _                 = Nothing

-- ---------------------------------------------------------------------------
-- List Helpers (OBLIG-PBT-2 / F-032)
-- ---------------------------------------------------------------------------
-- These walk the cons/nil AST encoding. Fuel is shared with the static
-- evaluator (see 'evalExprStaticWith'); each step into a lambda application
-- decrements it.

-- | Length of a fully-evaluated cons-chain ending in nil. Returns Nothing if
-- the structure is not a list (e.g., a variable that did not resolve).
listLengthCons :: Expr -> Maybe Int
listLengthCons (EApp "nil"  [])           = Just 0
listLengthCons (EApp "cons" [_, tl])      = succ <$> listLengthCons tl
listLengthCons _                          = Nothing

-- | Append a single element to the end of a cons-chain.
consAppendElt :: Expr -> Expr -> Maybe Expr
consAppendElt (EApp "nil"  [])      elt = Just (EApp "cons" [elt, EApp "nil" []])
consAppendElt (EApp "cons" [hd, tl]) elt = do
  tl' <- consAppendElt tl elt
  pure (EApp "cons" [hd, tl'])
consAppendElt _ _ = Nothing

-- | Fold over a cons-chain: list-fold xs acc (fn [acc, x] body) → final acc.
foldCons :: EvalMode -> Frame -> Set Name -> FuncEnv -> Int -> Expr -> Expr -> Expr -> Either Halt Expr
foldCons _  _  _  _  _    (EApp "nil"  []) acc _  = Right acc
foldCons md fr cs fe fuel (EApp "cons" [hd, tl]) acc fn = do
  acc' <- applyLambda md fr cs fe (fuel - 1) fn [acc, hd]
  foldCons md fr cs fe (fuel - 1) tl acc' fn
foldCons _ _ _ _ _ _ _ _ = Left Stuck

-- | Map over a cons-chain: list-map xs (fn [x] body) → cons-chain of body
-- results, preserving order.
mapCons :: EvalMode -> Frame -> Set Name -> FuncEnv -> Int -> Expr -> Expr -> Either Halt Expr
mapCons _  _  _  _  _    (EApp "nil"  []) _  = Right (EApp "nil" [])
mapCons md fr cs fe fuel (EApp "cons" [hd, tl]) fn = do
  hd' <- applyLambda md fr cs fe (fuel - 1) fn [hd]
  tl' <- mapCons md fr cs fe (fuel - 1) tl fn
  pure (EApp "cons" [hd', tl'])
mapCons _ _ _ _ _ _ _ = Left Stuck

-- | Filter a cons-chain by a predicate lambda: list-filter xs (fn [x] body) →
-- cons-chain of elements for which body reduces to True. Returns Nothing on
-- unresolved structure or if the predicate fails to reduce to a Bool literal
-- (conservative: property body discards). Fuel discipline mirrors mapCons.
filterCons :: EvalMode -> Frame -> Set Name -> FuncEnv -> Int -> Expr -> Expr -> Either Halt Expr
filterCons _  _  _  _  _    (EApp "nil"  []) _  = Right (EApp "nil" [])
filterCons md fr cs fe fuel (EApp "cons" [hd, tl]) fn = do
  predVal <- applyLambda md fr cs fe (fuel - 1) fn [hd]
  tl'     <- filterCons md fr cs fe (fuel - 1) tl fn
  case predVal of
    ELit (LitBool True)  -> pure (EApp "cons" [hd, tl'])
    ELit (LitBool False) -> pure tl'
    _                    -> Left Stuck
filterCons _ _ _ _ _ _ _ = Left Stuck

-- | Concatenate a fully-evaluated cons-chain of LitString literals. Returns
-- Nothing on unresolved structure or non-string elements; the property body
-- then discards on such samples (soundness-preserving).
stringConcatMany :: Expr -> Maybe Text
stringConcatMany (EApp "nil"  [])                       = Just T.empty
stringConcatMany (EApp "cons" [ELit (LitString s), tl]) = (s <>) <$> stringConcatMany tl
stringConcatMany _                                      = Nothing

-- | LAMBDA-CLOSURE-1: replace each free occurrence of a name in the map by its
-- value. Binders shadow: a let binding, a match pattern variable, a lambda
-- parameter and a do-step name each remove their name for the scope they
-- open. A call head is a function name, not a variable, and is left alone.
-- A delegate hole is left alone (its fallback is evaluated where it stands).
-- | FN-SHADOW-1: the call heads of an expression not bound inside it.
freeCallHeads :: Expr -> Set Name
freeCallHeads = go Set.empty
  where
    go bound e = case e of
      EApp f as      -> Set.unions ((if f `Set.member` bound then Set.empty else Set.singleton f) : map (go bound) as)
      EOp _ as       -> Set.unions (map (go bound) as)
      EIf a b c      -> Set.unions (map (go bound) [a, b, c])
      ELet bs body   ->
        let step (bd, acc) (p, _, r) = (Set.union bd (pv p), Set.union acc (go bd r))
            (bd', acc') = foldl step (bound, Set.empty) bs
        in Set.union acc' (go bd' body)
      EMatch sc arms -> Set.unions (go bound sc : [ go (Set.union bound (pv p)) a | (p, a) <- arms ])
      ELambda ps b   -> go (Set.union bound (Set.fromList (map fst ps))) b
      EPair a b      -> Set.union (go bound a) (go bound b)
      EAwait a       -> go bound a
      EDo steps      -> snd (foldl (\(bd, acc) st -> (maybe bd (`Set.insert` bd) (dsName st), Set.union acc (go bd (dsExpr st)))) (bound, Set.empty) steps)
      _              -> Set.empty
    pv p = case p of
      PVar v            -> Set.singleton v
      PConstructor _ ps -> Set.unions (map pv ps)
      _                 -> Set.empty

substValues :: Map Name Expr -> Expr -> Expr
substValues m0 = go m0
  where
    go m e | Map.null m = e
    go m e = case e of
      EVar n          -> Map.findWithDefault e n m
      ELit _          -> e
      ELet bs body    ->
        let step (acc, out) (p, t, x) =
              (foldr Map.delete acc (patternVars p), (p, t, go acc x) : out)
            (m', bs') = foldl step (m, []) bs
        in ELet (reverse bs') (go m' body)
      EIf c t f       -> EIf (go m c) (go m t) (go m f)
      EMatch x arms   -> EMatch (go m x)
                           [ (p, go (foldr Map.delete m (patternVars p)) b) | (p, b) <- arms ]
      EApp f as       -> EApp f (map (go m) as)
      EOp o as        -> EOp o (map (go m) as)
      EPair a b       -> EPair (go m a) (go m b)
      EAwait x        -> EAwait (go m x)
      ELambda ps b    -> ELambda ps (go (foldr (Map.delete . fst) m ps) b)
      EDo steps       ->
        let step (acc, out) st =
              ( maybe acc (`Map.delete` acc) (dsName st)
              , st { dsExpr = go acc (dsExpr st) } : out )
        in EDo (reverse (snd (foldl step (m, []) steps)))
      EHole _         -> e
    patternVars p = case p of
      PVar v            -> [v]
      PConstructor _ ps -> concatMap patternVars ps
      _                 -> []

-- | Apply a lambda to argument values via beta reduction. Fuel-decremented
-- per call so recursive use under higher-order builtins terminates.
applyLambda :: EvalMode -> Frame -> Set Name -> FuncEnv -> Int -> Expr -> [Expr] -> Either Halt Expr
applyLambda md fr cs fe fuel (ELambda params body0) args
  | length params == length args =
      let paramEnv    = Map.fromList (zip (map fst params) args)
          (fr', body) = lambdaFrameOf fr body0
      in evalC md fr' cs fe fuel paramEnv body
  | otherwise = Left Stuck
applyLambda _ _ _ _ _ _ _ = Left Stuck

-- ---------------------------------------------------------------------------
-- Pattern Matching
-- ---------------------------------------------------------------------------

-- | Try to match a scrutinee value against a list of arms.
matchArms :: EvalMode -> Frame -> Set Name -> FuncEnv -> Int -> Map Name Expr -> Expr -> [(Pattern, Expr)] -> Either Halt Expr
matchArms _  _  _  _  _    _   _ [] = Left Stuck
matchArms md fr cs fe fuel env scrVal ((pat, body):rest) =
  case matchPattern scrVal pat of
    Just bindings -> evalC md fr cs fe fuel (Map.union bindings env) body
    Nothing       -> matchArms md fr cs fe fuel env scrVal rest

-- | Try to match a value against a pattern, returning bindings on success.
matchPattern :: Expr -> Pattern -> Maybe (Map Name Expr)
matchPattern _ PWildcard       = Just Map.empty
matchPattern v (PVar name)     = Just (Map.singleton name v)
matchPattern (ELit lit) (PLiteral pLit)
  | lit == pLit = Just Map.empty
  | otherwise   = Nothing
matchPattern (EApp ctorName args) (PConstructor patCtor subPats)
  | ctorName == patCtor && length args == length subPats = do
      bindings <- zipWithM matchPattern args subPats
      pure (Map.unions bindings)
  | ctorName == patCtor = Nothing  -- arity mismatch
matchPattern _ (PConstructor _ _) = Nothing
matchPattern _ _ = Nothing

-- | Evaluate a built-in operator on literal values.
evalOp :: Name -> [Expr] -> Maybe Expr
evalOp "not" [ELit (LitBool b)] = Just (ELit (LitBool (not b)))
evalOp "and" [ELit (LitBool a), ELit (LitBool b)] = Just (ELit (LitBool (a && b)))
evalOp "or"  [ELit (LitBool a), ELit (LitBool b)] = Just (ELit (LitBool (a || b)))
-- IMPL-SUGAR: implication / biconditional constant folding
evalOp "=>"  [ELit (LitBool a), ELit (LitBool b)] = Just (ELit (LitBool (not a || b)))
evalOp "<=>" [ELit (LitBool a), ELit (LitBool b)] = Just (ELit (LitBool (a == b)))
evalOp "="   [ELit (LitInt  a), ELit (LitInt b)]  = Just (ELit (LitBool (a == b)))
evalOp "!="  [ELit (LitInt  a), ELit (LitInt b)]  = Just (ELit (LitBool (a /= b)))
evalOp "="   [ELit (LitBool a), ELit (LitBool b)]  = Just (ELit (LitBool (a == b)))
evalOp "!="  [ELit (LitBool a), ELit (LitBool b)]  = Just (ELit (LitBool (a /= b)))
evalOp "="   [ELit (LitString a), ELit (LitString b)] = Just (ELit (LitBool (a == b)))
evalOp "!="  [ELit (LitString a), ELit (LitString b)] = Just (ELit (LitBool (a /= b)))
evalOp "<"   [ELit (LitInt  a), ELit (LitInt b)]  = Just (ELit (LitBool (a <  b)))
evalOp ">"   [ELit (LitInt  a), ELit (LitInt b)]  = Just (ELit (LitBool (a >  b)))
evalOp "<="  [ELit (LitInt  a), ELit (LitInt b)]  = Just (ELit (LitBool (a <= b)))
evalOp ">="  [ELit (LitInt  a), ELit (LitInt b)]  = Just (ELit (LitBool (a >= b)))
evalOp "+"   [ELit (LitInt  a), ELit (LitInt b)]  = Just (ELit (LitInt  (a +  b)))
evalOp "-"   [ELit (LitInt  a), ELit (LitInt b)]  = Just (ELit (LitInt  (a -  b)))
evalOp "*"   [ELit (LitInt  a), ELit (LitInt b)]  = Just (ELit (LitInt  (a *  b)))
evalOp "/" [ELit (LitInt a), ELit (LitInt b)]
  | b /= 0 = Just (ELit (LitInt (a `div` b)))
-- PBT-EVAL-PARITY-1: = and != on structured values (Result, list, pair,
-- constructor applications), after the literal arms above.
evalOp "="  [a, b] | Just r <- valueEq a b = Just (ELit (LitBool r))
evalOp "!=" [a, b] | Just r <- valueEq a b = Just (ELit (LitBool (not r)))
evalOp _ _ = Nothing
