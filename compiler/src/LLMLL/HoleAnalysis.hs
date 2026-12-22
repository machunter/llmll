-- |
-- Module      : LLMLL.HoleAnalysis
-- Description : Catalog and classify all holes in an LLMLL AST.
--
-- Traverses the full AST to find every hole, classify it by kind,
-- determine if it blocks execution, infer what type it must satisfy,
-- and produce a structured report suitable for displaying to agents
-- or for the build system to reject incomplete modules.
--
-- v0.3.3: Adds structural RFC 6901 pointers, dependency analysis
-- via call-graph walking, and cycle detection via Tarjan's SCC.
module LLMLL.HoleAnalysis
  ( analyzeHoles
  , analyzeHolesModule
  , analyzeHolesWithDeps
  , HoleReport(..)
  , HoleEntry(..)
  , HoleStatus(..)
  , HoleDep(..)
  , totalHoles
  , blockingHoles
  , holeEntries
  , formatHoleReport
  , formatHoleReportSExp
  , formatHoleReportJson
  , holeDensityWarnings
    -- * v0.3.1: complexity classification
  , holeComplexity
  , normalizeComplexity
    -- * v0.9.0: call graph (shared with FixpointEmit for SCC detection)
  , buildCallGraph
  , extractCalls     -- PARTIAL-FNS-GRAPH-1: shared with CallGraph
  , extractCallsScoped -- FN-SHADOW-1: call heads not bound by a parameter or local binder
  , tabulateGenOf      -- BYTES-TABULATE-1: the generator of a bytes-tabulate call
  , tabulateGensScoped -- BYTES-TABULATE-1: the generators a body tabulates over
  , valueRefsScoped    -- DESCENT-SCC-1 step 2b: names a body uses as values
    -- * v0.10: pointer → function name (shared with ObligationAssembly)
  , enclosingFunc
    -- * v0.11 LT-PPR: non-linear arithmetic predicate (shared with TypeCheck)
  , isNonLinear
  , leanWorklistSelects  -- MUL-VAR-1: the Lean worklist reads the outcome
    -- * HOLE-STATUS-SIBLING: body-hole traversal (shared with Checkout, which
    -- classifies a sibling function's fill state from its body's holes)
  , collectHolesExprPath
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Data.Aeson (encode, object, (.=), Value, ToJSON(..))
import qualified Data.ByteString.Lazy.Char8 as BL
import Data.List (nub, sortOn)
import Data.Maybe (mapMaybe)
import Data.Graph (stronglyConnComp, SCC(..))
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Text.Read (readMaybe)

import LLMLL.Syntax
import LLMLL.Diagnostic (Diagnostic, mkWarning)

-- ---------------------------------------------------------------------------
-- Data Types
-- ---------------------------------------------------------------------------

-- | Execution impact of a hole.
data HoleStatus
  = Blocking      -- ^ Stops execution: pending delegate, conflict
  | NonBlocking   -- ^ Informational: named, choose, scaffold (can run partial)
  | AgentTask     -- ^ Needs an agent to fill in: delegate/delegate-async
  deriving (Show, Eq, Ord)

-- | v0.3.3: An annotated dependency edge between holes.
data HoleDep = HoleDep
  { hdPointer :: Text   -- ^ JSON pointer of the hole this depends on
  , hdVia     :: Text   -- ^ Function name that creates the edge
  , hdReason  :: Text   -- ^ "calls-hole-body" (v0.3.3 only)
  } deriving (Show, Eq)

instance ToJSON HoleDep where
  toJSON d = object
    [ "pointer" .= hdPointer d
    , "via"     .= hdVia d
    , "reason"  .= hdReason d
    ]

-- | A single hole found in the AST.
data HoleEntry = HoleEntry
  { holeName        :: Text            -- ^ Human-readable label
  , holeKind        :: HoleKind        -- ^ Raw kind from AST
  , holeContext     :: Text            -- ^ Where it was found (function name, etc.)
  , holePointer     :: Text            -- ^ v0.3.3: RFC 6901 JSON pointer (e.g. "/statements/2/body")
  , holeInferredType :: Maybe Type     -- ^ Type the hole must produce
  , holeAgent       :: Maybe Name      -- ^ Target agent for delegate holes
  , holeStatus      :: HoleStatus      -- ^ Blocking / NonBlocking / AgentTask
  , holeDescription :: Text            -- ^ What the hole is asking for
  , holeComplexity  :: Maybe Text      -- ^ v0.3.1: :simple, :inductive, :unknown (proof-required only)
  , holeDependsOn   :: [HoleDep]       -- ^ v0.3.3: dependency edges (filled by analyzeHolesWithDeps)
  , holeCycleWarn   :: Bool            -- ^ v0.3.3: True if involved in a broken dependency cycle
  } deriving (Show, Eq)

-- | Complete hole report for a module/program.
data HoleReport = HoleReport
  { _holeEntries    :: [HoleEntry]
  , _totalHoles     :: Int
  , _blockingHoles  :: Int
  , _agentTaskHoles :: Int    -- ^ Count of delegate holes
  , _namedHoles     :: Int    -- ^ Count of ?name holes
  } deriving (Show, Eq)

-- Accessor functions (public)
holeEntries :: HoleReport -> [HoleEntry]
holeEntries = _holeEntries

totalHoles :: HoleReport -> Int
totalHoles = _totalHoles

blockingHoles :: HoleReport -> Int
blockingHoles = _blockingHoles

-- ---------------------------------------------------------------------------
-- Entry Points
-- ---------------------------------------------------------------------------

-- | Analyze all holes in a list of top-level statements.
-- v0.3.3: Uses structural index traversal for RFC 6901 pointers.
analyzeHoles :: [Statement] -> HoleReport
analyzeHoles stmts =
  let entries = concat $ zipWith collectHolesStmtIdx [0..] stmts
  in buildReport entries

-- | Analyze all holes in a Module.
analyzeHolesModule :: Module -> HoleReport
analyzeHolesModule m = analyzeHoles (moduleBody m)

-- | v0.3.3: Analyze holes with dependency graph and cycle detection.
-- Only body-level AgentTask/Blocking holes participate in the dependency graph.
-- Contract-position holes and ?proof-required holes are excluded.
analyzeHolesWithDeps :: [Statement] -> HoleReport
analyzeHolesWithDeps stmts =
  let baseEntries = concat $ zipWith collectHolesStmtIdx [0..] stmts
      withDeps    = computeHoleDeps stmts baseEntries
      withCycles  = detectCycles stmts withDeps
  in buildReport withCycles

-- ---------------------------------------------------------------------------
-- Traversal — Statements
-- ---------------------------------------------------------------------------

-- | v0.3.3: Traverse a statement at a known index, producing RFC 6901 pointers.
collectHolesStmtIdx :: Int -> Statement -> [HoleEntry]
collectHolesStmtIdx idx (SDefLogic name _params _ret contract body) =
  let base = "statements/" <> tshow idx
      ctx  = "def-logic " <> name
      bodyHoles = collectHolesExprPath (base <> "/body") ctx body
      preHoles  = maybe [] (collectHolesExprPath (base <> "/pre") (ctx <> " [pre]"))  (contractPre contract)
      postHoles = maybe [] (collectHolesExprPath (base <> "/post") (ctx <> " [post]")) (contractPost contract)
      -- D3: auto-emit proof-required for non-linear pre/post constraints
      nlPreH  = maybe [] (\e -> if isNonLinear e
                  then [classifyHoleP (base <> "/pre") (ctx <> " [pre]") Nothing (HProofRequired "non-linear-contract" Nothing)]
                  else []) (contractPre contract)
      nlPostH = maybe [] (\e -> if isNonLinear e
                  then [classifyHoleP (base <> "/post") (ctx <> " [post]") Nothing (HProofRequired "non-linear-contract" Nothing)]
                  else []) (contractPost contract)
  in bodyHoles ++ preHoles ++ postHoles ++ nlPreH ++ nlPostH

-- v0.12.1: def-invariant collects holes identically to its prior SDefLogic form.
collectHolesStmtIdx idx (SDefInvariant name params ret contract body) =
  collectHolesStmtIdx idx (SDefLogic name params ret contract body)

collectHolesStmtIdx _idx (SDefInterface _ _ _) = []

-- LT-INV (v0.11): SDef and SDefShell collect holes identically to SDefLogic.
collectHolesStmtIdx idx (SDef name _params ret contract body) =
  let base = "statements/" <> tshow idx
      ctx  = "def " <> name
      -- DEF-RET: a bare named-hole body under a declared return type carries that
      -- type (mirrors the checker's Check-Hole-at-return); else local context.
      bodyHoles = case (body, ret) of
                    (EHole hk@(HNamed _), Just t) -> [classifyHoleP (base <> "/body") ctx (Just t) hk]
                    _ -> collectHolesExprPath (base <> "/body") ctx body
      preHoles  = maybe [] (collectHolesExprPath (base <> "/pre") (ctx <> " [pre]"))  (contractPre contract)
      postHoles = maybe [] (collectHolesExprPath (base <> "/post") (ctx <> " [post]")) (contractPost contract)
  in bodyHoles ++ preHoles ++ postHoles

collectHolesStmtIdx idx (SDefShell name _params ret contract body _ _) =
  let base = "statements/" <> tshow idx
      ctx  = "def-shell " <> name
      -- DEF-RET: bare named-hole body under a declared return carries that type.
      bodyHoles = case (body, ret) of
                    (EHole hk@(HNamed _), Just t) -> [classifyHoleP (base <> "/body") ctx (Just t) hk]
                    _ -> collectHolesExprPath (base <> "/body") ctx body
      preHoles  = maybe [] (collectHolesExprPath (base <> "/pre") (ctx <> " [pre]"))  (contractPre contract)
      postHoles = maybe [] (collectHolesExprPath (base <> "/post") (ctx <> " [post]")) (contractPost contract)
  in bodyHoles ++ preHoles ++ postHoles

collectHolesStmtIdx idx (SLetrec name _params _ret contract dec body) =
  let base = "statements/" <> tshow idx
      ctx  = "letrec " <> name
      bodyHoles = collectHolesExprPath (base <> "/body") ctx body
      decHoles  = collectHolesExprPath (base <> "/decreases") (ctx <> " [decreases]") dec
      preHoles  = maybe [] (collectHolesExprPath (base <> "/pre") (ctx <> " [pre]"))  (contractPre contract)
      postHoles = maybe [] (collectHolesExprPath (base <> "/post") (ctx <> " [post]")) (contractPost contract)
      -- D3: complex :decreases
      complexDecH = if not (isSimpleDecreases dec)
                    then [classifyHoleP (base <> "/decreases") (ctx <> " [decreases]") Nothing (HProofRequired "complex-decreases" Nothing)]
                    else []
      -- D3: non-linear contract constraints
      nlPreH  = maybe [] (\e -> if isNonLinear e
                  then [classifyHoleP (base <> "/pre") (ctx <> " [pre]") Nothing (HProofRequired "non-linear-contract" Nothing)]
                  else []) (contractPre contract)
      nlPostH = maybe [] (\e -> if isNonLinear e
                  then [classifyHoleP (base <> "/post") (ctx <> " [post]") Nothing (HProofRequired "non-linear-contract" Nothing)]
                  else []) (contractPost contract)
  in bodyHoles ++ decHoles ++ preHoles ++ postHoles
      ++ complexDecH ++ nlPreH ++ nlPostH

collectHolesStmtIdx idx (STypeDef name body) =
  collectHolesType ("type " <> name) body

collectHolesStmtIdx idx (SCheck prop) =
  let base = "statements/" <> tshow idx
      ctx  = "check: " <> propDescription prop
  in collectHolesExprPath (base <> "/body") ctx (propBody prop)

collectHolesStmtIdx _idx (SImport _)  = []
collectHolesStmtIdx idx  (SExpr expr) =
  collectHolesExprPath ("statements/" <> tshow idx) "expr" expr
collectHolesStmtIdx _idx (SOpen _ _)  = []
collectHolesStmtIdx _idx (SExport _)  = []
collectHolesStmtIdx _idx (STrust _ _) = []
collectHolesStmtIdx _idx (SWeaknessOk _ _) = []

collectHolesStmtIdx idx (SDefMain _ mInit step mDone mOnDone mStatus) =
  let base = "statements/" <> tshow idx
      ctx  = "def-main"
      stepHoles = collectHolesExprPath (base <> "/step") ctx step
      initHoles = maybe [] (collectHolesExprPath (base <> "/init") (ctx <> " [init]")) mInit
      doneHoles = maybe [] (collectHolesExprPath (base <> "/done") (ctx <> " [done?]")) mDone
      onDoneH   = maybe [] (collectHolesExprPath (base <> "/on-done") (ctx <> " [on-done]")) mOnDone
      -- PROC-BOUNDARY-1: :status is a fillable position like the other four.
      -- Omitting it here would make a `?hole` there invisible to checkout, and
      -- an agent could not be handed the exit-status projection to write.
      statusH   = maybe [] (collectHolesExprPath (base <> "/status") (ctx <> " [status]")) mStatus
  in stepHoles ++ initHoles ++ doneHoles ++ onDoneH ++ statusH

-- | Legacy wrapper for backward-compatible callers.
collectHolesStmt :: Text -> Statement -> [HoleEntry]
collectHolesStmt _ctx = collectHolesStmtIdx 0

-- ---------------------------------------------------------------------------
-- Traversal — Expressions
-- ---------------------------------------------------------------------------

-- | v0.3.3: Traverse expressions tracking structural AST path.
collectHolesExprPath :: Text -> Text -> Expr -> [HoleEntry]
collectHolesExprPath path ctx expr = case expr of
  ELit _       -> []
  EVar _       -> []

  ELet bindings body ->
    concat (zipWith (\i (pat, _, e) ->
      collectHolesExprPath (path <> "/bindings/" <> tshow i <> "/value")
                           (ctx <> " let " <> patLabel pat) e
      ) [0..] bindings)
    ++ collectHolesExprPath (path <> "/body") ctx body

  EIf cond t f ->
    collectHolesExprPath (path <> "/cond") ctx cond
    ++ collectHolesExprPath (path <> "/then_branch") (ctx <> " [then]") t
    ++ collectHolesExprPath (path <> "/else_branch") (ctx <> " [else]") f

  EMatch scrut cases ->
    collectHolesExprPath (path <> "/scrutinee") ctx scrut
    ++ concat (zipWith (\i (_, e) ->
      collectHolesExprPath (path <> "/arms/" <> tshow i <> "/body") ctx e
      ) [0..] cases)

  EApp _ args ->
    concat (zipWith (\i a ->
      collectHolesExprPath (path <> "/args/" <> tshow i) ctx a
      ) [0..] args)

  EPrim _ _ args ->
    concat (zipWith (\i a ->
      collectHolesExprPath (path <> "/args/" <> tshow i) ctx a
      ) [0..] args)

  EPair a b ->
    collectHolesExprPath (path <> "/first") (ctx <> " [fst]") a
    ++ collectHolesExprPath (path <> "/second") (ctx <> " [snd]") b

  EHole hk -> [classifyHoleP path ctx Nothing hk]

  EAwait e -> collectHolesExprPath path ctx e

  ELambda _ body -> collectHolesExprPath (path <> "/body") ctx body

  EDo steps ->
    concat (zipWith (\i (DoStep _ e _) ->
      collectHolesExprPath (path <> "/steps/" <> tshow i <> "/expr") ctx e
      ) [0..] steps)

-- | Legacy wrapper for backward-compatible callers.
collectHolesExpr :: Text -> Expr -> [HoleEntry]
collectHolesExpr ctx = collectHolesExprPath "unknown" ctx

-- | PR 4: Extract a label from a pattern for context strings.
patLabel :: Pattern -> Text
patLabel (PVar n) = n
patLabel (PConstructor c _) = "(" <> c <> " ...)"
patLabel PWildcard = "_"
patLabel (PLiteral _) = "<literal>"

-- ---------------------------------------------------------------------------
-- Traversal — Types (for dependent type constraints)
-- ---------------------------------------------------------------------------

collectHolesType :: Text -> Type -> [HoleEntry]
collectHolesType ctx (TDependent _ _ constraintExpr) =
  collectHolesExpr (ctx <> " [constraint]") constraintExpr
collectHolesType ctx (TList inner) =
  collectHolesType ctx inner
collectHolesType ctx (TMap k v) =
  collectHolesType ctx k ++ collectHolesType ctx v
collectHolesType ctx (TResult a b) =
  collectHolesType ctx a ++ collectHolesType ctx b
collectHolesType ctx (TPair a b) =   -- PR 2: pair types may contain dependent parts
  collectHolesType ctx a ++ collectHolesType ctx b
collectHolesType ctx (TPromise a) =
  collectHolesType ctx a
collectHolesType ctx (TSumType ctors) =
  concatMap (\(_, mTy) -> maybe [] (collectHolesType ctx) mTy) ctors
collectHolesType _ _ = []

-- ---------------------------------------------------------------------------
-- D3: Proof-Required Auto-Detection Helpers
-- ---------------------------------------------------------------------------

-- | Returns True if the expression has a 'simple' termination measure
-- (a variable or literal). Simple decreases are trivially handled by LH.
-- Complex expressions need a manual proof witness.
isSimpleDecreases :: Expr -> Bool
isSimpleDecreases (EVar _)  = True
isSimpleDecreases (ELit _)  = True
isSimpleDecreases _         = False

-- | Returns True if the expression contains non-linear arithmetic.
-- Heuristic: any EApp of (* / mod) applied to two non-literal sub-expressions.
-- This is a sufficient (not necessary) condition — false negatives are safe;
-- the worst outcome is a missing proof-required hole (user can add manually).
--
-- SIGMA-CONST-ARITH-1: a `*`, `/` or `mod` node is nonlinear exactly when it is
-- not an admitted constant-linear form ('constArithAdmitted', the predicate the
-- verifier uses), so `(* 8 r)` no longer gets a `non-linear-contract` hole and
-- `(/ x 0)` now does. `rem`, `^` and `**` keep the literal-operand rule.
--
-- MUL-VAR-1 ("Lean worklist"): a `*` is never flagged by itself, for the same
-- reason that `(* 8 r)` stopped being flagged: the emitter now encodes a
-- product of two non-constant terms with the product facts, so a static
-- `non-linear-contract` hole on it would be noise. Its operands are still
-- scanned, so `(* x (/ a b))` stays flagged through the variable divisor.
-- Whether a product fell back is an outcome, not a syntactic fact; the Lean
-- worklist reads it from 'leanWorklistSelects'.
--
-- DIV-VAR-1 (finding 8): a `/` or `mod` by a divisor that is not ground
-- ('groundInt') is not flagged either. The emitter encodes it with the
-- division facts and owes @d >= 1@ where it is evaluated. Its operands are
-- still scanned. A ground divisor that is not an admitted constant-linear
-- form (a divisor <= 0) stays flagged, as do `rem`, `^` and `**`.
isNonLinear :: Expr -> Bool
isNonLinear (EApp op args)
  | op `elem` ["/", "mod"]
  , [_, d] <- args
  , Nothing <- groundInt d       = any isNonLinear args  -- e.g. (/ x y)
  | op `elem` ["/", "mod"]
  , length args == 2
  , not (constArithAdmitted op args) = True  -- e.g. (/ x 0), (mod x -8)
  | op `elem` ["rem", "^", "**"]
  , length args == 2
  , not (all isLit args) = True  -- e.g. (rem n m) where n, m are not both literals
  | otherwise            = any isNonLinear args
  where isLit (ELit _) = True; isLit _ = False
-- Parsers route operators (incl. * and /) to the operator node ('EPrim'
-- 'FormOp'), not EApp; normalize to the EApp logic above so operator-form
-- nonlinearity is flagged too (mirrors FixpointEmit's own operator→EApp
-- normalization, e.g. 'exprToPred'). Over-flagging is sound (:337).
isNonLinear (EPrim _ (PrimSrc FormVar v) _)  = isNonLinear (EVar v)
isNonLinear (EPrim _ (PrimSrc _ op) args)    = isNonLinear (EApp op args)
isNonLinear (ELet _ body)   = isNonLinear body
isNonLinear (EIf c t f)     = isNonLinear c || isNonLinear t || isNonLinear f
isNonLinear (EMatch s arms) = isNonLinear s || any (isNonLinear . snd) arms
isNonLinear _               = False

-- | MUL-VAR-1 ("Lean worklist"): whether a function that fell back goes to
-- the Lean worklist, from its outcome. The first argument is the function's
-- fallback constructs ('erFallbackConstructs'). Selected: a product the
-- verdict rule moved to fallback (@abstraction:nonlinear:*@), a product the
-- emitter refused over a limit (@nonlinear:*@), or a body that holds a
-- remaining nonlinear operator ('isNonLinear': a ground divisor <= 0, @rem@,
-- @^@, @**@). A product that the facts proved is not in the fallback set, so
-- it never reaches this test. DIV-VAR-1 (finding 11): the same for a division,
-- @abstraction:nonlinear:/@ and @nonlinear:/@.
leanWorklistSelects :: [Text] -> Expr -> Bool
leanWorklistSelects constructs body =
  any (`elem` ["abstraction:nonlinear:*", "nonlinear:*", "abstraction:nonlinear:/", "nonlinear:/"]) constructs
  || isNonLinear body

-- ---------------------------------------------------------------------------
-- Hole Classification
-- ---------------------------------------------------------------------------

-- | v0.3.3: Classify a hole with its structural path.
classifyHoleP :: Text -> Text -> Maybe Type -> HoleKind -> HoleEntry
classifyHoleP path ctx mType hk = HoleEntry
  { holeName         = holeKindLabel hk
  , holeKind         = hk
  , holeContext      = ctx
  , holePointer      = "/" <> path
  , holeInferredType = mType
  , holeAgent        = holeAgent' hk
  , holeStatus       = holeStatus' hk
  , holeDescription  = holeDesc hk
  , holeComplexity   = case hk of
      HProofRequired reason _ -> Just (normalizeComplexity reason)
      _                     -> Nothing
  , holeDependsOn    = []     -- filled later by computeHoleDeps
  , holeCycleWarn    = False  -- filled later by detectCycles
  }

-- | Legacy wrapper.
classifyHole :: Text -> Maybe Type -> HoleKind -> HoleEntry
classifyHole = classifyHoleP "unknown"

holeAgent' :: HoleKind -> Maybe Name
holeAgent' (HDelegate spec)      = Just (delegateAgent spec)
holeAgent' (HDelegateAsync spec) = Just (delegateAgent spec)
holeAgent' _                     = Nothing

holeStatus' :: HoleKind -> HoleStatus
holeStatus' HDelegatePending{}    = Blocking
holeStatus' HConflictResolution{} = Blocking
holeStatus' HDelegate{}           = AgentTask
holeStatus' HDelegateAsync{}      = AgentTask
holeStatus' HProofRequired{}      = NonBlocking  -- non-blocking: code runs; LH verifies statically
holeStatus' _                     = NonBlocking

holeKindLabel :: HoleKind -> Text
holeKindLabel (HNamed n)          = "?" <> n
holeKindLabel (HChoose opts)      = "?choose(" <> T.intercalate ", " opts <> ")"
holeKindLabel (HRequestCap cap)   = "?request-cap(" <> cap <> ")"
holeKindLabel (HScaffold spec)    = "?scaffold(" <> scaffoldTemplate spec <> ")"
-- BUG-5 (v0.14.3): delegateAgent already carries its "@" prefix (see
-- Syntax.hs's DelegateSpec doc comment, AstEmit.hs's verbatim JSON
-- emission, and the tools/llmll-orchestra Python side which universally
-- treats the "agent" field as "@name") -- prepending a literal "@" here
-- doubled it: "?delegate @@crypto-agent" instead of "?delegate @crypto-agent".
holeKindLabel (HDelegate spec)    = "?delegate " <> delegateAgent spec
holeKindLabel (HDelegateAsync s)  = "?delegate-async " <> delegateAgent s
holeKindLabel (HDelegatePending t) = "?pending(" <> typeLabel t <> ")"
holeKindLabel HConflictResolution = "?conflict"
holeKindLabel (HProofRequired r _) = "?proof-required(" <> r <> ")"

holeDesc :: HoleKind -> Text
holeDesc (HNamed n)           = "Named implementation hole: " <> n
holeDesc (HChoose opts)       = "Choose one of: " <> T.intercalate ", " opts
holeDesc (HRequestCap cap)    = "Missing capability: " <> cap
holeDesc (HScaffold spec)     = "Scaffold template: " <> scaffoldTemplate spec
holeDesc (HDelegate spec)     = delegateDescription spec
holeDesc (HDelegateAsync spec) = delegateDescription spec <> " (async)"
holeDesc (HDelegatePending t) = "Pending delegate returning " <> typeLabel t
holeDesc HConflictResolution  = "Unresolved merge conflict — manual resolution required"
holeDesc (HProofRequired r _) = "LiquidHaskell proof required [" <> r <> "]: this site cannot be statically verified without LH"

-- ---------------------------------------------------------------------------
-- Report Builder
-- ---------------------------------------------------------------------------

buildReport :: [HoleEntry] -> HoleReport
buildReport entries = HoleReport
  { _holeEntries    = entries
  , _totalHoles     = length entries
  , _blockingHoles  = length (filter ((== Blocking)  . holeStatus) entries)
  , _agentTaskHoles = length (filter ((== AgentTask) . holeStatus) entries)
  , _namedHoles     = length (filter isNamed entries)
  }
  where
    isNamed e = case holeKind e of { HNamed _ -> True; _ -> False }

-- ---------------------------------------------------------------------------
-- Formatting
-- ---------------------------------------------------------------------------

-- | Human-readable hole report.
formatHoleReport :: HoleReport -> Text
formatHoleReport r =
  T.unlines $
    [ "Hole Report: " <> tshow (_totalHoles r) <> " total"
    , "  Blocking:   " <> tshow (_blockingHoles r)
    , "  Agent tasks:" <> tshow (_agentTaskHoles r)
    , "  Named:      " <> tshow (_namedHoles r)
    , ""
    ] ++ map formatEntry (_holeEntries r)
  where
    formatEntry e =
      "[" <> statusLabel (holeStatus e) <> "] "
      <> holeName e
      <> " in " <> holeContext e
      <> " — " <> holeDescription e

    statusLabel Blocking    = "BLOCK"
    statusLabel AgentTask   = "AGENT"
    statusLabel NonBlocking = " INFO"

-- | S-expression hole report (for machine consumption).
formatHoleReportSExp :: HoleReport -> Text
formatHoleReportSExp r =
  "(hole-report"
  <> " :total " <> tshow (_totalHoles r)
  <> " :blocking " <> tshow (_blockingHoles r)
  <> " :agent-tasks " <> tshow (_agentTaskHoles r)
  <> "\n  :holes (" <> T.intercalate "\n           " (map fmtEntry (_holeEntries r)) <> "))"
  where
    fmtEntry e =
      "(hole :name " <> quote (holeName e)
      <> " :context " <> quote (holeContext e)
      <> " :status " <> statusStr (holeStatus e)
      <> maybe "" (\a -> " :agent " <> quote a) (holeAgent e)
      <> " :desc " <> quote (holeDescription e)
      <> ")"

    statusStr Blocking    = "blocking"
    statusStr AgentTask   = "agent-task"
    statusStr NonBlocking = "informational"

    quote t = "\"" <> T.replace "\"" "\\\"" t <> "\""

tshow :: Show a => a -> Text
tshow = T.pack . show

-- ---------------------------------------------------------------------------
-- JSON Output (roadmap-specified shape)
-- ---------------------------------------------------------------------------

-- | Format the hole report as a JSON array.
-- v0.3.3: Uses structural holePointer. When includeDeps is True, emits
-- depends_on edges and cycle_warning per hole.
formatHoleReportJson :: FilePath -> Bool -> HoleReport -> Text
formatHoleReportJson _fp includeDeps report =
  T.pack . BL.unpack . encode $ map entryToJson (_holeEntries report)
  where
    entryToJson e = object $
      [ "kind"          .= holeKindTag (holeKind e)
      , "pointer"       .= holePointer e
      , "message"       .= ("hole: " <> holeName e)
      , "inferred-type" .= fmap typeLabel (holeInferredType e)
      , "module-path"   .= holeContext e
      , "agent"         .= holeAgent e
      , "status"        .= statusStr (holeStatus e)
      ] ++ maybe [] (\c -> ["complexity" .= c]) (holeComplexity e)
        ++ if includeDeps
           then [ "depends_on"    .= holeDependsOn e
                , "cycle_warning" .= holeCycleWarn e
                ]
           else []

    holeKindTag (HNamed _)          = "named"          :: Text
    holeKindTag (HChoose _)         = "choose"
    holeKindTag (HRequestCap _)     = "request-cap"
    holeKindTag (HScaffold _)       = "scaffold"
    holeKindTag (HDelegate _)       = "delegate"
    holeKindTag (HDelegateAsync _)  = "delegate-async"
    holeKindTag (HDelegatePending _)= "delegate-pending"
    holeKindTag HConflictResolution = "conflict"
    holeKindTag (HProofRequired _ _) = "proof-required"

    statusStr Blocking    = "blocking"      :: Text
    statusStr AgentTask   = "agent-task"
    statusStr NonBlocking = "non-blocking"

-- ---------------------------------------------------------------------------
-- Hole Density Validator
-- ---------------------------------------------------------------------------

-- | Post-parse pass: warn when a 'def-logic' body is entirely a single named
-- hole (hole-to-construct ratio = 1.0). This nudges agents toward targeted
-- holes rather than wholesale stubs.
--
-- Per roadmap: threshold is 1.0 (whole body is one named hole).
holeDensityWarnings :: [Statement] -> [Diagnostic]
holeDensityWarnings = concatMap checkStmt
  where
    checkStmt (SDefLogic name _params _ret _contract body) =
      case body of
        EHole (HNamed holeName_) ->
          [mkWarning Nothing $
            "def-logic '" <> name <> "' body is entirely a single named hole (?" <> holeName_ <> "). "
            <> "Prefer targeted holes over wholesale stubs."]
        _ -> []
    -- v0.12.1: def-invariant density-checks identically to its prior SDefLogic form.
    checkStmt (SDefInvariant name params ret contract body) =
      checkStmt (SDefLogic name params ret contract body)
    -- LT-INV (v0.11): same density check for SDef and SDefShell.
    checkStmt (SDef name _params _ret _contract body) =
      case body of
        EHole (HNamed holeName_) ->
          [mkWarning Nothing $
            "def '" <> name <> "' body is entirely a single named hole (?" <> holeName_ <> "). "
            <> "Prefer targeted holes over wholesale stubs."]
        _ -> []
    checkStmt (SDefShell name _params _ret _contract body _ _) =
      case body of
        EHole (HNamed holeName_) ->
          [mkWarning Nothing $
            "def-shell '" <> name <> "' body is entirely a single named hole (?" <> holeName_ <> "). "
            <> "Prefer targeted holes over wholesale stubs."]
        _ -> []
    checkStmt _ = []

-- ---------------------------------------------------------------------------
-- Complexity Classification (v0.3.1)
-- ---------------------------------------------------------------------------

-- | Normalize a proof-required reason to a complexity class.
--   Used by @llmll holes --json@ to guide Leanstral strategy selection.
normalizeComplexity :: Text -> Text
normalizeComplexity reason
  | T.isInfixOf "complex-decreases" reason = ":inductive"
  | T.isInfixOf "inductive" reason         = ":inductive"
  | T.isInfixOf "manual" reason            = ":unknown"
  | T.isInfixOf "non-linear" reason        = ":unknown"
  | otherwise                              = ":simple"

-- ---------------------------------------------------------------------------
-- v0.3.3: Dependency Analysis
-- ---------------------------------------------------------------------------

-- | BYTES-TABULATE-1 (image-library-proposal Part B, "The generator is a
-- callee"): the generator of a @(bytes-tabulate n gen a1 ... ak)@ call. The
-- type checker admits only the bare name of a top-level @def@ in that slot
-- (@tabulate-gen-not-named@ otherwise), so the generator is always an 'EVar'.
-- Passing it is a callee edge with the effect of a direct call, so both call
-- extractors below yield it; every call graph and callee set reads one of them.
tabulateGenOf :: Name -> [Expr] -> Maybe Name
tabulateGenOf "bytes-tabulate" (_ : EVar g : _) = Just g
tabulateGenOf _ _                               = Nothing

-- | Extract all function call names from an expression (recursive walk).
-- BYTES-TABULATE-1: a bytes-tabulate call also yields its generator.
extractCalls :: Expr -> [Name]
extractCalls (EApp name args)   = name : maybe [] pure (tabulateGenOf name args) ++ concatMap extractCalls args
extractCalls (ELit _)           = []
extractCalls (EVar _)           = []
extractCalls (ELet binds body)  = concatMap (\(_, _, e) -> extractCalls e) binds ++ extractCalls body
extractCalls (EIf c t e)        = extractCalls c ++ extractCalls t ++ extractCalls e
extractCalls (EMatch e cases)   = extractCalls e ++ concatMap (\(_, b) -> extractCalls b) cases
extractCalls (EPrim _ _ args)       = concatMap extractCalls args
extractCalls (EPair a b)        = extractCalls a ++ extractCalls b
extractCalls (EHole _)          = []
extractCalls (EAwait e)         = extractCalls e
extractCalls (ELambda _ body)   = extractCalls body
extractCalls (EDo steps)        = concatMap (\(DoStep _ e _) -> extractCalls e) steps

-- | FN-SHADOW-1 (fn-param-uf-1-proposal R1): the call heads of a function body
-- that name a FUNCTION. A head bound by one of the given parameters, or by a
-- let, match, lambda or do binder in scope at the call, is that binder and is
-- dropped. 'extractCalls' keeps such a head and so reads a call through a
-- parameter `pick` as a call to a top-level `pick`: a spurious edge in the
-- termination graph, the call-pre report and the trust report's callee rows.
-- Use this for any reader that resolves a call head to a function.
--
-- BYTES-TABULATE-1: a bytes-tabulate call also yields its generator, unless a
-- binder in scope shadows the generator's name.
extractCallsScoped :: [Name] -> Expr -> [Name]
extractCallsScoped params body = [ f | (f, k) <- scopedCallEdges params body, k /= EdgeValue ]

-- | BYTES-TABULATE-1: the generators a body passes to bytes-tabulate, scoped
-- as 'extractCallsScoped' is. Such an edge emits no descent obligation, so
-- 'ObligationAssembly.descentDischargedFns' never discharges a recursive group
-- that one of these edges closes.
tabulateGensScoped :: [Name] -> Expr -> [Name]
tabulateGensScoped params body = [ g | (g, EdgeTabGen) <- scopedCallEdges params body ]

-- | DESCENT-SCC-1 step 2b: the free names a body uses as VALUES (an 'EVar' not
-- bound by a parameter or local binder), scoped as 'extractCallsScoped' is.
-- A top-level function passed as an argument, as in @(apply-fn f n)@, may be
-- called by the callee, so 'buildCallGraph' keeps it as an edge. Such an edge
-- emits no descent obligation, so 'ObligationAssembly.descentDischargedFns'
-- never discharges a recursive group that one of these edges closes.
valueRefsScoped :: [Name] -> Expr -> [Name]
valueRefsScoped params body = [ v | (v, EdgeValue) <- scopedCallEdges params body ]

-- | The kind of a scoped edge: a call head, a bytes-tabulate generator, or a
-- name used as a value.
data EdgeKind = EdgeCall | EdgeTabGen | EdgeValue
  deriving (Eq, Show)

-- | The scoped edges of a body, each with its 'EdgeKind'.
scopedCallEdges :: [Name] -> Expr -> [(Name, EdgeKind)]
scopedCallEdges params = go (Set.fromList params)
  where
    go bound e = case e of
      EVar v         -> [ (v, EdgeValue) | not (v `Set.member` bound) ]
      EApp f as      -> [ (f, EdgeCall) | not (f `Set.member` bound) ]
                        ++ [ (g, EdgeTabGen) | not (f `Set.member` bound)
                                       , Just g <- [tabulateGenOf f as], not (g `Set.member` bound) ]
                        ++ concatMap (go bound) as
      EPrim _ _ as       -> concatMap (go bound) as
      EIf a b c      -> concatMap (go bound) [a, b, c]
      ELet bs body   ->
        let step (bd, acc) (p, _, r) = (Set.union bd (patVars p), acc ++ go bd r)
            (bd', acc') = foldl step (bound, []) bs
        in acc' ++ go bd' body
      EMatch sc arms -> go bound sc ++ concat [ go (Set.union bound (patVars p)) a | (p, a) <- arms ]
      ELambda ps b   -> go (Set.union bound (Set.fromList (map fst ps))) b
      EPair a b      -> go bound a ++ go bound b
      EAwait a       -> go bound a
      EDo steps      -> snd (foldl (\(bd, acc) (DoStep n x _) -> (maybe bd (`Set.insert` bd) n, acc ++ go bd x)) (bound, []) steps)
      _              -> []
    patVars p = case p of
      PVar v            -> Set.singleton v
      PConstructor _ ps -> Set.unions (map patVars ps)
      _                 -> Set.empty

-- | Build call graph: function name → list of called function names.
-- FN-SHADOW-1: a call through a parameter or local binder is not an edge.
-- DESCENT-SCC-1 step 2b: a top-level function of this graph used as a value
-- (passed to a higher-order callee, stored in a pair) is an edge too, since
-- whoever receives it may call it. Without it, f calling g and g passing f to
-- @apply-fn@ split into two singleton SCCs and the cycle was reported total.
buildCallGraph :: [Statement] -> Map.Map Name [Name]
buildCallGraph stmts = Map.fromList [ (n, nub (calls ++ filter (`Set.member` fnNames) vals))
                                    | (n, calls, vals) <- mapMaybe go stmts ]
  where
    fnNames = Set.fromList [ n | Just (n, _, _) <- map go stmts ]
    edges ps body = (extractCallsScoped (map fst ps) body, valueRefsScoped (map fst ps) body)
    go st = case st of
      SDefLogic name ps _ _ body       -> mk name ps body
      SLetrec name ps _ _ _ body       -> mk name ps body
      -- LT-INV (v0.11)
      SDef      name ps _ _ body       -> mk name ps body
      SDefShell name ps _ _ body _ _   -> mk name ps body
      -- v0.12.1
      SDefInvariant name ps _ _ body   -> mk name ps body
      _                                -> Nothing
    mk name ps body = let (c, v) = edges ps body in Just (name, c, v)

-- | Build map: function name → list of body holes (only AgentTask/Blocking).
-- Contract-position holes and ?proof-required holes are excluded.
buildFuncBodyHoles :: [Statement] -> [HoleEntry] -> Map.Map Name [HoleEntry]
buildFuncBodyHoles stmts entries =
  let qualifying = filter isDepCandidate entries
  in  Map.fromListWith (++) $ mapMaybe (\e -> do
        fname <- enclosingFunc (holePointer e) stmts
        Just (fname, [e])) qualifying
  where
    isDepCandidate e =
      holeStatus e `elem` [AgentTask, Blocking]
      && not (isContractPointer (holePointer e))
    isContractPointer p =
         "/pre" `T.isSuffixOf` p
      || "/post" `T.isSuffixOf` p
      || "/decreases" `T.isSuffixOf` p

-- | Extract the enclosing function name from a pointer.
-- "/statements/2/body/..." → look up statement 2.
enclosingFunc :: Text -> [Statement] -> Maybe Name
enclosingFunc pointer stmts =
  let segs = T.splitOn "/" (T.drop 1 pointer)  -- drop leading /
  in case segs of
    ("statements" : idxStr : _) ->
      case readMaybe (T.unpack idxStr) :: Maybe Int of
        Just idx | idx < length stmts -> stmtName (stmts !! idx)
        _ -> Nothing
    _ -> Nothing
  where
    stmtName (SDefLogic name _ _ _ _)    = Just name
    stmtName (SLetrec name _ _ _ _ _)    = Just name
    -- LT-INV (v0.11)
    stmtName (SDef      name _ _ _ _)    = Just name
    stmtName (SDefShell name _ _ _ _ _ _)    = Just name
    -- v0.12.1
    stmtName (SDefInvariant name _ _ _ _) = Just name
    stmtName _                           = Nothing

-- | Compute dependency edges for all holes.
-- For each body hole H in function F: if F calls G, and G has body holes,
-- then H depends on each of G's holes.
computeHoleDeps :: [Statement] -> [HoleEntry] -> [HoleEntry]
computeHoleDeps stmts entries =
  let callGraph  = buildCallGraph stmts
      funcHoles  = buildFuncBodyHoles stmts entries
  in map (addDeps callGraph funcHoles stmts) entries
  where
    addDeps cg fh ss entry
      | not (isDepCandidate entry) = entry  -- non-candidates keep empty deps
      | otherwise =
        case enclosingFunc (holePointer entry) ss of
          Nothing    -> entry
          Just fname ->
            let callees   = Map.findWithDefault [] fname cg
                depHoles  = concatMap (\callee ->
                  case Map.lookup callee fh of
                    Nothing -> []
                    Just hs -> map (\h -> HoleDep
                      { hdPointer = holePointer h
                      , hdVia     = callee
                      , hdReason  = "calls-hole-body"
                      }) hs
                  ) callees
                -- Don't depend on yourself
                filtered = filter (\d -> hdPointer d /= holePointer entry) depHoles
            in entry { holeDependsOn = nub filtered }

    isDepCandidate e =
      holeStatus e `elem` [AgentTask, Blocking]
      && not (isContractPointer (holePointer e))
    isContractPointer p =
         "/pre" `T.isSuffixOf` p
      || "/post" `T.isSuffixOf` p
      || "/decreases" `T.isSuffixOf` p

-- ---------------------------------------------------------------------------
-- v0.3.3: Cycle Detection (Tarjan's SCC)
-- ---------------------------------------------------------------------------

-- | Detect dependency cycles via SCC analysis.
-- Cycles are broken deterministically by removing the back-edge whose
-- source has the highest statement index.
detectCycles :: [Statement] -> [HoleEntry] -> [HoleEntry]
detectCycles stmts entries =
  let -- Build graph for SCC: (node, key, [dep-keys])
      depEntries = filter (not . null . holeDependsOn) entries
      allPtrs    = Set.fromList $ map holePointer entries
      graphNodes = map (\e ->
        (e, holePointer e, filter (`Set.member` allPtrs) $ map hdPointer (holeDependsOn e))
        ) entries
      sccs = stronglyConnComp graphNodes
      -- Find all pointers involved in cycles
      cyclePtrs = Set.fromList $ concatMap getCycleMembers sccs
      -- For each cycle SCC, break the back-edge from the highest-index member
      brokenEdges = Set.fromList $ concatMap (getEdgesToBreak stmts) sccs
  in map (\e ->
    if holePointer e `Set.member` cyclePtrs
    then e { holeCycleWarn = True
           , holeDependsOn = filter (\d -> (holePointer e, hdPointer d) `Set.notMember` brokenEdges)
                                    (holeDependsOn e)
           }
    else e
    ) entries
  where
    getCycleMembers (AcyclicSCC _) = []
    getCycleMembers (CyclicSCC es) = map holePointer es

    getEdgesToBreak _ (AcyclicSCC _) = []
    getEdgesToBreak ss (CyclicSCC es) =
      let sorted = sortOn (stmtIndex . holePointer) es
          -- The last entry (highest statement index) has its back-edges removed
          lastE  = last sorted
          earlierPtrs = Set.fromList $ map holePointer (init sorted)
      in [(holePointer lastE, hdPointer d)
         | d <- holeDependsOn lastE
         , hdPointer d `Set.member` earlierPtrs
         ]

    stmtIndex :: Text -> Int
    stmtIndex ptr =
      let segs = T.splitOn "/" (T.drop 1 ptr)
      in case segs of
        ("statements" : idxStr : _) ->
          case readMaybe (T.unpack idxStr) :: Maybe Int of
            Just n  -> n
            Nothing -> maxBound
        _ -> maxBound
