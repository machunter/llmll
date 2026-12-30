-- |
-- Module      : LLMLL.PatchApply
-- Description : RFC 6902 JSON-Patch application with scope validation and re-verification.
--
-- The LLMLL patch lifecycle:
--   1. Validate token against lock file (auto-expire stale)
--   2. Scope check: every op path is the checkout pointer or below it
--   3. Load source .ast.json as Value
--   4. Apply RFC 6902 ops (replace/add/remove/test)
--   5. Re-parse Value → [Statement] via parseJSONASTValue
--   6. Re-typecheck
--   6.5 Re-verify via emitFixpoint + liquid-fixpoint (if it emits a constraint);
--       no solver or no verdict → PatchVerifyUnavailable, nothing written
--   7. On success: write updated .ast.json, clear lock entry
--
-- Advisory flock held for the entire read→verify→write cycle (§2.3).
module LLMLL.PatchApply
  ( PatchRequest(..)
  , PatchOp(..)
  , PatchResult(..)
  , PatchedFn(..)        -- PATCH-PROOF-1
  , CalleePreUnmet(..)   -- DEMO-COMP (§3.3)
  , calleePreUnmet       -- EMITTER-STRUCTURE-1: exported for testing
  , VerifyUnavailable(..) -- PATCH-FAILOPEN-1: why step 6.5 reached no verdict
  , applyPatch
  , applyPatchWithMode    -- cascading: refine reuses the patch lifecycle with a relaxed scope
  , PatchScopeMode(..)
  , validateRefineScope   -- cascading: the bounded scope-relaxation safety predicate
  , applyOp
  , applyOps
  , validateScope
  , parsePatchRequest
  , parsePatchOp
  , toPatchOpInfos
  , patchTargetFns   -- R8: patched-function re-verify slice, exported for testing
  , notProvedMessage -- ABSTRACTION-VERDICT-1: exported for testing
  -- v0.10: SHA-256 hashing (used by Main.hs for checkout staleness)
  , hashFile
  ) where

import Data.Aeson (Value(..), FromJSON(..), ToJSON(..), withObject, (.:), (.=), object)
import qualified Data.Aeson as A
import qualified Data.Set as Set
import qualified Data.Aeson.KeyMap as KM
import qualified Data.Aeson.Key as K
import qualified Data.Aeson.Types as AT
import qualified Data.ByteString.Lazy as BL
import Data.Text (Text)
import qualified Data.Text as T
import Control.Applicative ((<|>))
import Data.Maybe (fromMaybe, isJust, isNothing)
import GHC.Generics (Generic)

import LLMLL.JsonPointer (resolvePointer, setAtPointer, removeAtPointer, parsePointer)
import LLMLL.Checkout (loadLock, saveLock, expireStale, CheckoutToken(..), CheckoutLock(..))
import LLMLL.ParserJSON (parseJSONASTValue)
import LLMLL.TypeCheck (typeCheckWithCacheRetSites, typeCheckStrictWithCache, emptyEnv, sccOf)
import LLMLL.LoadClosure (loadImportClosure)
import LLMLL.BuildScope (closureOf, resolveQualifiedTypes)
import LLMLL.Diagnostic (Diagnostic(..), DiagnosticReport(..), PatchOpInfo(..), rebaseToPatch)
import LLMLL.Syntax (Statement(..), Contract(..), GrammarMode(..), ModuleCache, GenericSites, Type, normalizeDefStmt, legacyProgram, Expr(..), PrimSrc(..), PrimForm(..), varDivisions)
import LLMLL.ObligationAssembly (exprToSExpr)
import LLMLL.FixpointEmit (emitFixpointWithCache, augmentContractPre, augmentContractPost, cacheAwareAliasMap, EmitOptions(..), defaultEmitOptions, EmitResult(..), FallbackCause(..), renderFallbackCause, abstractedBuiltins, renderCallSite)
import LLMLL.FixpointIR (FQFile(..))
import LLMLL.ProgramGraph (importProvedFns, allUncheckedCallPres, uncheckedCallPresFrom)
import LLMLL.AbstractionVerdict (AbstractionOutcome(..), aoReportCtx, aoCitedResult, nonlinearConstruct, divisionConstruct)
import LLMLL.ProductRecheck (recheckVerdict)
import LLMLL.Specialize (specializeWithRet, unverifiedGenerics)
import LLMLL.TrustReport (collectDeclaredRequires)
import LLMLL.DiagnosticFQ (solveFQText, resourceStopText, fqResultToReportWD, FQVerifyResult(..), ConstraintOrigin(..), ConstraintTable)
import LLMLL.Emit.Tag (CallPreKind(..), callPreKind, callPreSlotOf, callPreContractName)
import qualified Data.Map.Strict as Map
import qualified Data.Vector as V
import Data.List (find, nub)
import Data.Foldable (toList)

import Data.Time.Clock (getCurrentTime)
import System.Directory (doesFileExist, findExecutable)
import qualified Data.Text.IO as TIO
import qualified Crypto.Hash.SHA256 as SHA256
import qualified Data.ByteString as BS
import Data.Word (Word8)
import Numeric (showHex)
import Text.Read (readMaybe)

-- ---------------------------------------------------------------------------
-- Data Types
-- ---------------------------------------------------------------------------

data PatchRequest = PatchRequest
  { prToken :: Text
  , prPatch :: [PatchOp]
  } deriving (Show, Eq, Generic)

data PatchOp
  = PatchReplace Text Value   -- "replace" path value
  | PatchAdd     Text Value   -- "add"     path value
  | PatchRemove  Text         -- "remove"  path
  | PatchTest    Text Value   -- "test"    path expected-value
  deriving (Show, Eq, Generic)

-- | DEMO-COMP (§3.3): optional sub-reason payload on 'PatchVerifyError' when the
-- verify failure is a caller failing to discharge a callee precondition (the
-- 'call-pre:<callee>' constraint), as opposed to a body-post failure. This
-- discriminates the demo's two-channel rejection (type → body-post) into a
-- three-shape rejection (type → body-post → call-site-pre). Carried as an
-- OPTIONAL field on the EXISTING constructor — no new constructor — so existing
-- consumers continue to match 'PatchVerifyError'.
data CalleePreUnmet = CalleePreUnmet
  { cpuCallee          :: Text   -- ^ the callee whose precondition was not met
  , cpuRequiredPre     :: Text   -- ^ the callee precondition (the 'call-pre:' clause tag callee)
  , cpuCallSitePointer :: Text   -- ^ JSON pointer to the failing call site
  } deriving (Show, Eq, Generic)

instance ToJSON CalleePreUnmet where
  toJSON c = object
    [ "callee"            .= cpuCallee c
    , "required_pre"      .= cpuRequiredPre c
    , "call_site_pointer" .= cpuCallSitePointer c
    ]

-- | PATCH-PROOF-1: how the solver treated one patched function on a SAFE
-- re-verify. A SAFE verdict alone does not say the fill was proved: a body
-- outside the decidable fragment falls back, its postcondition is assumed, and
-- the verdict is still SAFE. A live multi-agent fill merged `(min balance
-- amount)` that way and nothing downstream could tell.
data PatchedFn = PatchedFn
  { pfName        :: Text
  , pfBodyFaithful :: Bool     -- ^ the body VC was emitted and discharged
  , pfCause       :: Maybe Text -- ^ the fallback cause, when not body-faithful
  , pfConstructs  :: [Text]     -- ^ the constructs that refused the body, if any
  } deriving (Show, Eq)

instance ToJSON PatchedFn where
  toJSON f = object $
    [ "fn"            .= pfName f
    , "body_faithful" .= pfBodyFaithful f
    ] ++
    [ "fallback_cause" .= c | Just c <- [pfCause f] ] ++
    [ "fallback_constructs" .= pfConstructs f | not (null (pfConstructs f)) ]

data PatchResult
  = PatchSuccess Int [PatchedFn] [(Text, Text)]
    -- ^ number of statements in result; PATCH-PROOF-1 per-function outcome;
    -- PATCH-CALLPRE-DISCLOSE-1: the (caller, callee) pairs where nothing
    -- checked the precondition of the callee.
  | PatchTypeError DiagnosticReport -- type errors from re-typecheck
  | PatchVerifyError DiagnosticReport (Maybe CalleePreUnmet)
    -- ^ SMT verification failed (contracts violated). DEMO-COMP: the optional
    -- 'CalleePreUnmet' payload is 'Just' when the failure is a callee
    -- precondition not discharged, 'Nothing' for a plain body-post violation.
  | PatchApplyError Text           -- structural error, test failure, move/copy rejection
  | PatchAuthError Text            -- invalid/expired/scope-violation
  | PatchNotProved [PatchedFn]
    -- ^ PATCH-PROOF-1, only under `patch --require-proof`: the re-verify was
    -- SAFE but a patched function with a postcondition fell back, so that post
    -- was assumed rather than proved. Not written; the lock is kept for a retry.
  | PatchVerifyUnavailable VerifyUnavailable
    -- ^ PATCH-FAILOPEN-1: the patch has contracts and typechecks, but the SMT
    -- re-verify reached no verdict (no solver on PATH, or the solver failed).
    -- The proof did NOT run, so the file is NOT written and the lock is kept.
  deriving (Show)

-- | PATCH-FAILOPEN-1: why the re-verify of step 6.5 produced no verdict.
data VerifyUnavailable
  = SolverNotFound        -- ^ neither liquid-fixpoint nor fixpoint on PATH
  | SolverFailed Text     -- ^ the solver ran but returned no SAFE/UNSAFE verdict
  deriving (Show, Eq)

instance ToJSON PatchResult where
  toJSON (PatchSuccess n fns unchecked) = object
    [ "result"       .= ("PatchSuccess" :: Text)
    , "statements"   .= n
    -- PATCH-PROOF-1: the patched functions the re-verify covered. Empty when
    -- the module has no contracts, since then nothing was verified; a patched
    -- generic that owes a check no call makes is listed all the same.
    , "verification" .= fns
    -- PATCH-CALLPRE-DISCLOSE-1: the key and shape of `verify --json`, always
    -- present. After a body fill it holds the calls of the checked functions
    -- and of the imported functions they reach; after any other fill, the
    -- list of `verify`.
    , "call_pre_unchecked" .= [ object ["caller" .= f, "callee" .= c] | (f, c) <- unchecked ]
    ]
  toJSON (PatchNotProved fns) = object
    [ "result"       .= ("PatchNotProved" :: Text)
    , "verification" .= fns
    -- The same key a rejection's feedback is read from, so an agent loop that
    -- retries on 'diagnostics' needs nothing new to learn why.
    , "diagnostics"  .= [ object ["message" .= notProvedMessage f] | f <- fns, notProved f ]
    ]
  toJSON (PatchTypeError report) = object
    [ "result"      .= ("PatchTypeError" :: Text)
    , "diagnostics" .= reportDiagnostics report
    ]
  toJSON (PatchVerifyError report mCpu) = object $
    [ "result"      .= ("PatchVerifyError" :: Text)
    , "diagnostics" .= reportDiagnostics report
    ]
    -- DEMO-COMP (§3.3): discriminated sub-reason when a callee precondition is
    -- unmet. Emitted only when present, so a plain body-post PatchVerifyError is
    -- byte-identical to its pre-DEMO-COMP shape.
    ++ case mCpu of
         Just cpu ->
           [ "reason"            .= ("callee-precondition-unmet" :: Text)
           , "callee"            .= cpuCallee cpu
           , "required_pre"      .= cpuRequiredPre cpu
           , "call_site_pointer" .= cpuCallSitePointer cpu
           ]
         Nothing -> []
  toJSON (PatchApplyError msg) = object
    [ "result"  .= ("PatchApplyError" :: Text)
    , "message" .= msg
    ]
  toJSON (PatchAuthError msg) = object
    [ "result"  .= ("PatchAuthError" :: Text)
    , "message" .= msg
    ]
  -- PATCH-FAILOPEN-1: 'message' and not 'reason', because the schema reserves
  -- 'reason' for the DEMO-COMP sub-reason enum on PatchVerifyError.
  toJSON (PatchVerifyUnavailable SolverNotFound) = object
    [ "result"           .= ("PatchVerifyUnavailable" :: Text)
    , "verified"         .= False
    , "solver_available" .= False
    , "message"          .= ("liquid-fixpoint / z3 not found on PATH -- the proof did NOT run; the patch was NOT applied" :: Text)
    ]
  toJSON (PatchVerifyUnavailable (SolverFailed e)) = object
    [ "result"           .= ("PatchVerifyUnavailable" :: Text)
    , "verified"         .= False
    , "solver_available" .= True
    , "message"          .= ("liquid-fixpoint returned no verdict -- the proof did NOT complete; the patch was NOT applied" :: Text)
    , "solver_error"     .= e
    ]

-- ---------------------------------------------------------------------------
-- Parsing
-- ---------------------------------------------------------------------------

parsePatchRequest :: Value -> Either Text PatchRequest
parsePatchRequest val = case AT.parseEither parser val of
  Left err -> Left (T.pack err)
  Right pr -> Right pr
  where
    parser = withObject "PatchRequest" $ \o -> do
      tok   <- o .: "token"
      opArr <- o .: "patch" :: AT.Parser [Value]
      -- Parse each op, collecting errors
      ops <- mapM (\v -> case parsePatchOp v of
                     Left err -> fail (T.unpack err)
                     Right op -> pure op) opArr
      pure PatchRequest { prToken = tok, prPatch = ops }

-- | Parse a single RFC 6902 patch operation.
-- Rejects move/copy with clear error (§3.1).
parsePatchOp :: Value -> Either Text PatchOp
parsePatchOp = \val -> case AT.parseEither parser val of
  Left err -> Left (T.pack err)
  Right op -> Right op
  where
    parser = withObject "PatchOp" $ \o -> do
      opStr <- o .: "op" :: AT.Parser Text
      path  <- o .: "path" :: AT.Parser Text
      case opStr of
        "replace" -> PatchReplace path <$> o .: "value"
        "add"     -> PatchAdd path     <$> o .: "value"
        "remove"  -> pure $ PatchRemove path
        "test"    -> PatchTest path    <$> o .: "value"
        "move"    -> fail "RFC 6902 'move' is not supported in v0.3; use 'remove' + 'add' instead"
        "copy"    -> fail "RFC 6902 'copy' is not supported in v0.3; use 'add' with the source value instead"
        _         -> fail $ "unknown patch op: " ++ T.unpack opStr

-- ---------------------------------------------------------------------------
-- Scope Validation (§2.2)
-- ---------------------------------------------------------------------------

-- | Scope containment check: a checkout token covers the hole and nothing else.
-- Every op path, a @test@ op's too, must be the checkout pointer or below it.
--
-- PATCH-SCOPE-1: a path above the hole was accepted as well, so a token for a
-- body could replace the whole definition with one that has a weaker contract,
-- rewrite another function, or remove both. Agents can read the JSON-AST
-- independently to assert pre-conditions outside the checkout subtree.
--
-- At the hole itself, @add@ and @remove@ are refused when the hole is an array
-- element: they edit the array, not the element. In RFC 6902 an @add@ there
-- inserts beside the hole, and after a @remove@ the next element answers to the
-- hole's path, so a later op in the same patch could rewrite it.
--
-- PATCH-CONTRACT-HOLE-1 (D2): @remove@ is refused at every other hole too: at a
-- whole @pre@ or @post@ it deleted the clause. A fill of @true@ says the same,
-- and stays visible in the source. A JSON @null@ at the hole is refused too: the
-- parser reads a null clause as no clause. A @remove@ below the hole is accepted.
validateScope :: Text -> [PatchOp] -> Either Text ()
validateScope checkoutPtr ops = mapM_ checkOp ops
  where
    checkoutSegs = parsePointer checkoutPtr
    checkOp op
      | not (checkoutSegs `isPrefixOf'` opSegs) =
          Left $ "scope violation: op path " <> opPath
                 <> " is outside checkout scope " <> checkoutPtr
      | opSegs == checkoutSegs, holeInArray, Just verb <- shiftsSiblings op =
          Left $ "scope violation: op '" <> verb <> "' at " <> opPath
                 <> " edits the array that holds the hole, not only the hole; use 'replace'"
      | opSegs == checkoutSegs, PatchRemove{} <- op =
          Left $ "scope violation: op 'remove' at " <> opPath <> " deletes the hole; use 'replace'"
      | opSegs == checkoutSegs, Just Null <- valueOf op =
          Left $ "scope violation: a null at " <> opPath <> " deletes the hole; give an expression"
      | otherwise = Right ()
      where
        opPath = opPathOf op
        opSegs = parsePointer opPath

    -- The same reader as 'LLMLL.JsonPointer' uses for an index, so "00" counts.
    holeInArray = case reverse checkoutSegs of
      (s : _) -> s == "-" || isJust (readMaybe (T.unpack s) :: Maybe Int)  -- spelling-ok: the past-the-end index of a JSON Pointer, not the builtin
      []      -> False

    shiftsSiblings :: PatchOp -> Maybe Text
    shiftsSiblings PatchAdd{}    = Just "add"
    shiftsSiblings PatchRemove{} = Just "remove"
    shiftsSiblings _             = Nothing

    valueOf (PatchReplace _ v) = Just v
    valueOf (PatchAdd _ v)     = Just v
    valueOf _                  = Nothing

    opPathOf (PatchReplace p _) = p
    opPathOf (PatchAdd p _)     = p
    opPathOf (PatchRemove p)    = p
    opPathOf (PatchTest p _)    = p

    isPrefixOf' [] _          = True
    isPrefixOf' _ []          = False
    isPrefixOf' (x:xs) (y:ys) = x == y && isPrefixOf' xs ys

-- ---------------------------------------------------------------------------
-- Cascading refinement: the `refine` scope mode + its safety predicate
-- ---------------------------------------------------------------------------

-- | Scope discipline for a patch-lifecycle apply. 'ScopeNormal' is the existing
-- descendant-or-self containment ('validateScope'). 'ScopeRefine' is the bounded
-- relaxation that lets a fill of hole H additionally SPAWN fresh contracted
-- sub-holes (new top-level defs) that the fill body references — the `refine` op.
data PatchScopeMode = ScopeNormal | ScopeRefine
  deriving (Show, Eq)

-- | The bounded scope-relaxation safety predicate for a `refine` op-set on hole
-- H at @checkoutPtr@, over the current module @astVal@. Admissible iff:
--   (1) exactly one PatchReplace, at H's body (the checkout pointer), and not
--       with a null, which deletes the hole ('validateScope');
--   (2) every other op is a PatchAdd \/statements\/- (additive-only; no
--       replace\/remove of any sibling — never overwrites a verified def);
--   (3) each spawned def has a FRESH name (not already bound — enforced HERE,
--       because re-typecheck does NOT reject a duplicate top-level def);
--   (4) each spawned def is BODY-REFERENCED (called by the fill body);
--   (5) each spawned def's body is a hole (refine spawns frontier holes).
-- See docs/design/cascading-refine-protocol-spike.md §D2.
validateRefineScope :: Text -> [PatchOp] -> Value -> Either Text ()
validateRefineScope checkoutPtr ops astVal = do
  -- (1) exactly one replace, at the checkout hole
  eH <- case [ (p, v) | PatchReplace p v <- ops ] of
          [(p, v)] | p == checkoutPtr, v == Null ->
                       Left $ "refine: a null at " <> p <> " deletes the hole; give an expression"
                   | p == checkoutPtr -> Right v
                   | otherwise -> Left $ "refine: the fill (replace) op must target the checkout hole "
                                         <> checkoutPtr <> " (got " <> p <> ")"
          []       -> Left "refine: expected exactly one replace op (the fill of the refined hole)"
          _        -> Left "refine: expected exactly one replace op (the fill of the refined hole)"
  -- (2) every other op is a PatchAdd /statements/-
  let others = [ op | op <- ops, not (isFill op) ]
      isFill (PatchReplace p _) = p == checkoutPtr
      isFill _                  = False
  addedDefs <- mapM requireStmtAdd others
  -- (3) freshness — spawned names not already bound, and distinct among themselves
  addedNames <- mapM (\d -> maybe (Left "refine: a spawned statement is not a named def/def-shell")
                                  Right (objName d)) addedDefs
  let existing = moduleDefNames astVal
  mapM_ (\n -> if n `elem` existing
                 then Left $ "refine: spawned def '" <> n <> "' shadows an existing definition (freshness)"
                 else Right ()) addedNames
  if length addedNames /= length (nub addedNames)
    then Left "refine: spawned defs have duplicate names"
    else Right ()
  -- (4) body-referenced — each spawned name is called by the fill body
  let refs = collectRefNames eH
  mapM_ (\n -> if n `elem` refs then Right ()
               else Left $ "refine: spawned def '" <> n <> "' is not referenced by the fill body") addedNames
  -- (5) each spawned def's body is a hole
  mapM_ (\d -> if bodyIsHole d then Right ()
               else Left "refine: a spawned def's body must be a hole (?body); fills are `patch`, not `refine`")
        addedDefs
  where
    requireStmtAdd (PatchAdd "/statements/-" v) = Right v
    requireStmtAdd op = Left $ "refine: aside from the fill, every op must be an additive PatchAdd "
                              <> "/statements/- (got " <> opDesc op <> ")"
    opDesc (PatchReplace p _) = "replace " <> p
    opDesc (PatchAdd p _)     = "add " <> p
    opDesc (PatchRemove p)    = "remove " <> p
    opDesc (PatchTest p _)    = "test " <> p

-- | Names of every top-level def in a module JSON-AST Value (the @statements@ array).
moduleDefNames :: Value -> [Text]
moduleDefNames (Object o) = case KM.lookup (K.fromText "statements") o of
  Just (Array arr) -> [ n | s <- toList arr, Just n <- [objName s] ]
  _                -> []
moduleDefNames _ = []

-- | The @name@ field of a def/statement object, if present.
objName :: Value -> Maybe Text
objName (Object o) = case KM.lookup (K.fromText "name") o of
  Just (String s) -> Just s
  _               -> Nothing
objName _ = Nothing

-- | Whether a def object's @body@ is a hole node (@kind@ prefixed "hole").
bodyIsHole :: Value -> Bool
bodyIsHole (Object o) = case KM.lookup (K.fromText "body") o of
  Just (Object b) -> case KM.lookup (K.fromText "kind") b of
    Just (String k) -> "hole" `T.isPrefixOf` k
    _               -> False
  _               -> False
bodyIsHole _ = False

-- | Every identifier referenced (as a call target @fn@ or a @var@ node's @name@)
-- anywhere in an expression JSON-AST Value. Used to check a spawned def is
-- actually called by the fill body.
collectRefNames :: Value -> [Text]
collectRefNames = go
  where
    go (Object o) =
      let hereFn  = case KM.lookup (K.fromText "fn") o of
                      Just (String s) -> [s]
                      _               -> []
          hereVar = case (KM.lookup (K.fromText "kind") o, KM.lookup (K.fromText "name") o) of
                      (Just (String "var"), Just (String s)) -> [s]
                      _                                      -> []
      in hereFn ++ hereVar ++ concatMap go (KM.elems o)
    go (Array a) = concatMap go (toList a)
    go _         = []

-- ---------------------------------------------------------------------------
-- Single Op Application
-- ---------------------------------------------------------------------------

-- | Apply a single patch op to a JSON Value.
applyOp :: PatchOp -> Value -> Either Text Value
applyOp (PatchReplace path newVal) root =
  case resolvePointer path root of
    Nothing -> Left $ "replace: path " <> path <> " does not exist"
    Just _  -> setAtPointer path newVal root
applyOp (PatchAdd path newVal) root
  -- RFC 6902 array-append: a path ending in "/-" appends to the array at the
  -- parent path (used by `refine` to spawn top-level defs: /statements/-).
  | Just parent <- T.stripSuffix "/-" path =
      let parentPtr = if T.null parent then "" else parent
      in case resolvePointer parentPtr root of
           Just (Array a) -> setAtPointer parentPtr (Array (V.snoc a newVal)) root
           Just _         -> Left $ "add: append target " <> path <> " is not an array"
           Nothing        -> Left $ "add: append parent of " <> path <> " does not exist"
  -- For existing paths: set. For new keys in objects: insert.
  | otherwise = setAtPointer path newVal root
applyOp (PatchRemove path) root =
  removeAtPointer path root
applyOp (PatchTest path expected) root =
  case resolvePointer path root of
    Nothing  -> Left $ "test: path " <> path <> " does not exist"
    Just val ->
      if val == expected
        then Right root  -- test passes, value unchanged
        else Left $ "test: value at " <> path <> " does not match expected"

-- | Apply all ops in sequence; short-circuit on first failure.
applyOps :: [PatchOp] -> Value -> Either Text Value
applyOps []     val = Right val
applyOps (o:os) val = case applyOp o val of
  Left err   -> Left err
  Right val' -> applyOps os val'

-- ---------------------------------------------------------------------------
-- Full Lifecycle
-- ---------------------------------------------------------------------------

-- | Full patch lifecycle.
-- 1. Validate token against lock file
-- 2. Scope check
-- 3. Load and patch JSON Value
-- 4. Re-parse and re-typecheck
-- 5. On success: write file, clear lock
applyPatch :: GrammarMode -> FilePath -> PatchRequest -> IO PatchResult
applyPatch = applyPatchWithMode ScopeNormal False

-- | The patch lifecycle, parameterized by scope discipline. 'ScopeNormal' is
-- `patch` (descendant-or-self containment). 'ScopeRefine' is `refine` — the
-- bounded additive relaxation of 'validateRefineScope' that lets a fill spawn
-- fresh contracted sub-holes. Everything else (staleness resync, apply,
-- re-typecheck, assume-guarantee re-verify, write) is shared verbatim.
applyPatchWithMode :: PatchScopeMode -> Bool -> GrammarMode -> FilePath -> PatchRequest -> IO PatchResult
applyPatchWithMode scopeMode requireProof mode fp pr = do
  now <- getCurrentTime

  -- 1. Load and validate lock
  mLock <- loadLock fp
  let lock = maybe (CheckoutLock fp []) id mLock
      cleanLock = expireStale now lock
      matchingTokens = filter (\ct -> ctToken ct == prToken pr) (lockTokens cleanLock)

  case matchingTokens of
    [] -> pure $ PatchAuthError "invalid or expired checkout token"
    (ct:_) -> do
      -- v0.10 OBLIG-1: Staleness validation (between step 1 and step 2)
      -- Compare source/verified hashes against current files.
      -- If ctSourceHash/ctVerifiedHash are Nothing (pre-v0.10 lock file),
      -- skip the check entirely (backward compat, Correction 4).
      staleResult <- checkStaleness fp ct
      case staleResult of
        Just err -> pure $ PatchAuthError err
        Nothing -> do
          -- 2/3. Load the module, then scope-check (mode-dependent — refine's
          -- additive relaxation needs the current def set for the freshness clause).
          raw <- BL.readFile fp
          case A.decode raw of
            Nothing -> pure $ PatchApplyError "cannot parse source file as JSON"
            Just astVal -> do
              let scopeOk = case scopeMode of
                    ScopeNormal -> validateScope (ctPointer ct) (prPatch pr)
                    ScopeRefine -> validateRefineScope (ctPointer ct) (prPatch pr) astVal
              case scopeOk of
                Left err -> pure $ PatchAuthError err
                Right () -> do
                  -- 4. Apply ops
                  case applyOps (prPatch pr) astVal of
                    Left err -> pure $ PatchApplyError err
                    Right patchedVal -> do
                      -- Build patch op info for diagnostic rebasing
                      let opInfos = toPatchOpInfos (prPatch pr)
                          -- The functions a refine adds ('validateRefineScope':
                          -- every op but the fill appends one named definition).
                          addedFns = case scopeMode of
                            ScopeNormal -> []
                            ScopeRefine -> [ n | PatchAdd _ v <- prPatch pr, Just n <- [objName v] ]
                      -- 5. Re-parse patched JSON → statements
                      case parseJSONASTValue mode patchedVal of
                        Left diags -> pure $ PatchTypeError DiagnosticReport
                          { reportPhase       = "patch"
                          , reportSuccess     = False
                          , reportDiagnostics = map (rebaseToPatch opInfos) diags
                          }
                        Right stmts0 -> do
                          -- 6. Re-typecheck against the import closure.
                          -- XMOD-RUN-LOAD-1: this was `typeCheck mode emptyEnv`,
                          -- so a call to an imported `lib.f` was an unknown name
                          -- (a warning) and a fill such as (lib.f "x") reported
                          -- PatchSuccess, which `check` then rejected. The closure
                          -- comes from the patched statements' imports, resolved
                          -- against the file's directory as `check` resolves them.
                          loaded <- loadImportClosure mode fp stmts0
                          let (stmts, report, cache, retTypes, sites) = case loaded of
                                Left diags -> (stmts0, DiagnosticReport
                                  { reportPhase       = "patch"
                                  , reportSuccess     = False
                                  , reportDiagnostics = diags }, Map.empty, Map.empty, Map.empty)
                                Right (ss, c, _) ->
                                  let (r, rts, gs) = typeCheckWithCacheRetSites mode c emptyEnv ss
                                  in (ss, r, c, rts, gs)
                          if reportSuccess report
                            then do
                              -- 6.5 Re-verify via SMT (if there is a constraint).
                              -- R8: a fill of a body is checked for that function
                              -- and its call cycle; any other fill, the whole file.
                              verifyResult <- reVerify fp cache retTypes sites stmts (patchTargetFns (prPatch pr) stmts) addedFns
                                                       (copyNamesBefore mode cache astVal stmts)
                              case verifyResult of
                                -- PATCH-FAILOPEN-1: no verdict is not a pass. Don't
                                -- write, preserve the lock so the same token can retry
                                -- once a solver is available.
                                Left why -> pure $ PatchVerifyUnavailable why
                                Right (Left (unsafeReport, mCpu)) -> do
                                  -- Verification failed: rebase diagnostics, don't write, preserve lock
                                  let rebased = unsafeReport { reportDiagnostics = map (rebaseToPatch opInfos) (reportDiagnostics unsafeReport) }
                                  -- DEMO-COMP (§3.3): 'mCpu' is Just when the failure is a
                                  -- callee precondition unmet (a 'call-pre:' origin among the
                                  -- failed constraints), Nothing for a plain body-post failure.
                                  pure $ PatchVerifyError rebased mCpu
                                Right (Right (verified, unchecked))
                                  -- PATCH-PROOF-1: under --require-proof an assumed
                                  -- post is a refusal. Don't write, keep the lock.
                                  | requireProof && any notProved verified ->
                                      pure $ PatchNotProved verified
                                  | otherwise -> do
                                  -- 7. Write patched JSON and clear lock entry
                                  BL.writeFile fp (A.encode patchedVal)
                                  let remaining = filter (\t -> ctToken t /= prToken pr) (lockTokens cleanLock)
                                      newLock = cleanLock { lockTokens = remaining }
                                  saveLock fp newLock
                                  pure $ PatchSuccess (length stmts) verified unchecked
                            else do
                              -- Type errors: rebase pointers, don't write, preserve lock for retry
                              let rebased = report { reportDiagnostics = map (rebaseToPatch opInfos) (reportDiagnostics report) }
                              pure $ PatchTypeError rebased

-- ---------------------------------------------------------------------------
-- v0.10 OBLIG-1: Staleness Guards
-- ---------------------------------------------------------------------------

-- | Check if the checkout token's source/verified hashes are still current.
-- Returns Nothing if no staleness detected (or no hashes to check — pre-v0.10).
-- Returns Just errorMessage if stale.
checkStaleness :: FilePath -> CheckoutToken -> IO (Maybe Text)
checkStaleness fp ct = do
  -- Source file staleness
  srcResult <- case ctSourceHash ct of
    Nothing -> pure Nothing  -- pre-v0.10 token: skip check
    Just expectedHash -> do
      currentHash <- hashFile fp
      pure $ if currentHash /= expectedHash
        then Just "obligation context is stale — re-checkout required (source file changed)"
        else Nothing
  case srcResult of
    Just err -> pure (Just err)
    Nothing -> do
      -- Verified sidecar staleness
      case ctVerifiedHash ct of
        Nothing -> pure Nothing  -- pre-v0.10 token or no sidecar: skip check
        Just expectedHash -> do
          let verifiedFp = fp ++ ".verified.json"
          exists <- doesFileExist verifiedFp
          if not exists
            then pure $ Just "obligation context is stale — re-checkout required (.verified.json removed)"
            else do
              currentHash <- hashFile verifiedFp
              pure $ if currentHash /= expectedHash
                then Just "obligation context is stale — re-checkout required (.verified.json changed)"
                else Nothing

-- | Compute SHA-256 hash of a file, returning the hex-encoded digest.
hashFile :: FilePath -> IO Text
hashFile path = do
  contents <- BS.readFile path
  let digest = SHA256.hash contents
  pure $ T.pack (concatMap toHex (BS.unpack digest))
  where
    toHex :: Word8 -> String
    toHex w = let s = showHex w "" in if length s == 1 then '0' : s else s

-- ---------------------------------------------------------------------------
-- Patch Op Info Construction
-- ---------------------------------------------------------------------------

-- | Build PatchOpInfo list from patch ops.
-- Only mutation ops (replace/add/remove) get entries; test ops are excluded
-- because they cannot introduce type errors.
toPatchOpInfos :: [PatchOp] -> [PatchOpInfo]
toPatchOpInfos ops = concatMap toInfo (zip [0..] ops)
  where
    toInfo (i, PatchReplace p _) = [PatchOpInfo i p "replace"]
    toInfo (i, PatchAdd p _)     = [PatchOpInfo i p "add"]
    toInfo (i, PatchRemove p)    = [PatchOpInfo i p "remove"]
    toInfo (_, PatchTest _ _)    = []  -- test ops can't introduce errors

-- ---------------------------------------------------------------------------
-- v0.10 BUG-PATCH-VERIFY: SMT Re-Verification
-- ---------------------------------------------------------------------------

-- | Re-verify patched statements via emitFixpoint + liquid-fixpoint.
-- Returns @Right Nothing@ on success (SAFE, or no constraint to check).
-- Returns @Right (Just (report, mCpu))@ on UNSAFE (contract violation detected).
-- Returns @Left why@ when the solver produced no verdict (PATCH-FAILOPEN-1).
--
-- DEMO-COMP (§3.3): the second element of the tuple is 'Just CalleePreUnmet'
-- when one of the failed constraints carries a 'call-pre:<callee>' origin (a
-- caller failing to discharge a callee precondition), 'Nothing' for a plain
-- body-post violation. No new constraint generation — this inspects the origins
-- of constraints already emitted and solved.
--
-- PATCH-FAILOPEN-1: fail closed, as doVerify does. A missing solver
-- ('SolverNotFound') or a solver that returns no verdict ('SolverFailed') is
-- reported as 'PatchVerifyUnavailable'; the patch is never written on
-- typecheck success alone when the emitter gave a constraint.
-- | R8, PATCH-CONTRACT-HOLE-1: the functions that a patch makes the solver
-- check, and the functions that the result reports. 'Nothing' is every function
-- of the file.
--
-- * Every op at or below @/statements/N/body@ of one function: both are that
--   function. Its callers and callees use its contract, not its body. The body
--   still decides two things that others owe, and 'reVerify' widens the check for
--   both: who is in a call cycle, and so owes a descent, and the return type of
--   a function that declares none.
-- * Every op elsewhere in one function: the whole file is checked, and that
--   function is reported. `checkout` accepts a hole in a contract, a type or a
--   measure, and a fill there changes what other functions owe or may assume.
--   The test is for the body, not for a list of contract keys, so a key this
--   code does not know checks too much and not too little.
-- * Anything else is 'Nothing' for both: an unreadable index, a
--   @/statements/-@ add of a `refine`, ops in more than one statement, or a
--   statement that is not a function (a type alias also has a @body@ key).
patchTargetFns :: [PatchOp] -> [Statement] -> (Maybe [Text], Maybe [Text])
patchTargetFns ops stmts =
  case traverse placeOfOp ops of
    Just places@((n, _) : _)
      | all ((== n) . fst) places, n >= 0, n < length stmts
      , Just (nm, _, _, _, _) <- normalizeDefStmt (stmts !! n) ->
          (if all snd places then Just [nm] else Nothing, Just [nm])
    _ -> (Nothing, Nothing)
  where
    -- The statement of an op, and whether the op is in its body.
    placeOfOp op = case parsePointer (opPathOf op) of
      ("statements" : nTok : rest) -> (\n -> (n, take 1 rest == ["body"])) <$> readIndex nTok
      _                            -> Nothing
    opPathOf (PatchReplace p _) = p
    opPathOf (PatchAdd p _)     = p
    opPathOf (PatchRemove p)    = p
    opPathOf (PatchTest p _)    = p
    readIndex t = case reads (T.unpack t) of { [(k, "")] -> Just k; _ -> Nothing }

-- | R8: the pair is 'patchTargetFns': @checkedFns@ slices the re-verify, and
-- @reportedFns@ is what the result names. @Nothing@ is the whole module.
--
-- XMOD-RUN-LOAD-1 amendment A1: the emitter gets the import closure and the
-- checker's return types, as `verify` does ('emitFixpointWithCache'). It ran
-- with neither, so a fill calling a contracted imported function fell back as
-- "outside the fragment" here while `verify` proved the same file SAFE, and
-- `patch --require-proof` refused a fill `verify` proves.
--
-- PATCH-GENERIC-CRASH-1: the emitter reads the SPECIALIZED program, as `verify`
-- does: each generic is replaced by one copy per type a call gives it, and a
-- generic source that reaches the emitter stops it. @srcStmts@ is the program
-- as written. A sliced check also covers every copy, since a body fill can call
-- a generic at a type nothing has checked. The result names the patched
-- function, or each copy of it when it is generic, and a patched generic that
-- owes a check no copy makes ('unverifiedGenerics').
--
-- PATCH-CONTRACT-HOLE-1 (D4): @addedFns@ are the functions a `refine` adds. If
-- one has a contract, a solver must answer also with no constraint. 'refineGate'
-- (Main.hs) finds no weak contract when the solver is missing or gives no
-- verdict, and depends on the refusal here ('SolverNotFound', 'SolverFailed').
--
-- PATCH-CALLPRE-DISCLOSE-1: a pass also gives the calls whose callee pre nothing
-- checked, as `verify` names them. A sliced check gives only those of the
-- patched function, its copies, its call cycle and the copies that the fill
-- creates, so an older unchecked call elsewhere is not blamed on the fill.
--
-- PATCH-CALLPRE-COPY-1: @oldCopies@ are the copies of the file before the fill
-- ('copyNamesBefore'). It is read only by a sliced check of a file with a copy,
-- so no other patch pays for the second type check.
reVerify :: FilePath -> ModuleCache -> Map.Map Text Type -> GenericSites -> [Statement] -> (Maybe [Text], Maybe [Text]) -> [Text] -> [Text]
         -> IO (Either VerifyUnavailable (Either (DiagnosticReport, Maybe CalleePreUnmet) ([PatchedFn], [(Text, Text)])))
reVerify fp cache retTypes0 sites srcStmts (checkedFns, reportedFns) addedFns oldCopies = do
  -- Emit .fq constraints with body-faithful VCs (R8: sliced to checkedTargets)
  -- DIV-POST-WD-EVIDENCE-1: the same proved-callee set as `verify`.
  let emitOpts = defaultEmitOptions { emitBodyVCs = True, emitBodyVCTargets = checkedTargets
                                    , emitProvedCallees = importProvedFns cache }
  emitR0 <- emitFixpointWithCache emitOpts fp cache retTypes stmts
  let emitR = emitR0 { erConstraintTable = Map.map sourceOrigin (erConstraintTable emitR0) }
  let fqText = erFQText emitR
      table  = erConstraintTable emitR
  -- PATCH-CONTRACT-HOLE-1: the emitter decides if there is work for a
  -- solver, not the presence of a written pre or post: a refined type is a
  -- contract too. No constraint is not a proof, so a post that was only
  -- assumed is still reported; a function with no post is not.
  let noConstraint = null (fqConstraints (erFQFile emitR))
      unproved = pure (Right (Right (filter (not . isNoPost) (outcomes emitR) ++ unread, uncheckedIn emitR)))
  if noConstraint && not (any addsContract srcStmts)
    then unproved
    else do
    -- Find liquid-fixpoint binary
    mLF <- do
      a <- findExecutable "liquid-fixpoint"
      case a of
        Just _ -> return a
        Nothing -> findExecutable "fixpoint"
    case mLF of
      Nothing -> pure (Left SolverNotFound)  -- no solver: the proof cannot run
      Just lfBin -> do
        -- FQ-OUT-SPECIAL-1: 'solveFQText' solves a private temp file, not
        -- the shared /tmp/llmll-patch-<base>.fq, and checks the count.
        -- Run solver. VERIFY-RPT-1 (Commit 2): '-q --json' yields resolvable
        -- constraint ids so the PatchVerifyError payload carries source
        -- pointers; fall back to the text scrape if the envelope fails to
        -- parse. Shares 'fqResultToReport', so the Defect-1b fallback
        -- diagnostic applies here too — the payload is never empty on reject.
        -- VERIFY-BUDGET-1: through the guard, so a solver over its memory
        -- or time limit is stopped and the patch is not written.
        (rawResult, _) <- solveFQText lfBin (length (fqConstraints (erFQFile emitR))) fqText []
        -- MUL-VAR-1 ("Four callers"): the native recheck runs here too, so a
        -- fill with an offset bug in a product contract is rejected as
        -- refuted when z3 gives a validated model, not written as a fallback.
        (av, _) <- recheckVerdict emitR rawResult
        let -- VERDICT-UNSTABLE-1: same rule as 'doVerify'. A dead solver
            -- must not reject a patch as if the contract were refuted.
            -- ABSTRACTION-VERDICT-1: the effective verdict, as 'doVerify'
            -- reads it. A patched function whose only failures need two
            -- calls to one callee to disagree is written, and reported
            -- through 'notProved' as a fallback, not rejected as refuted.
            fqResult = aoResult av
            fqReport = fqResultToReportWD fp table (aoReportCtx av) fqResult
        case fqResult of
          FQSafe | noConstraint -> unproved  -- the solver works, and had nothing to prove
          FQSafe          -> pure (Right (Right (outcomes (aoEmit av) ++ unread, uncheckedIn (aoEmit av))))  -- SAFE → proceed with write
          -- CALL-RESULT-MARK-1 (H4): point at a cited (unmarked) failing id.
          FQUnsafe failed -> pure (Right (Left (fqReport, calleePreUnmet stmts table
                               (case aoCitedResult av of { FQUnsafe cited -> cited; _ -> failed }))))
          FQError e       -> pure (Left (SolverFailed e))  -- no verdict: do not write
          FQResourceLimit s -> pure (Left (SolverFailed (resourceStopText s)))  -- VERIFY-BUDGET-1: stopped, no verdict
  where
    (stmts, genStats, copyRets) = specializeWithRet retTypes0 cache sites srcStmts
    retTypes = Map.union copyRets retTypes0

    keptIdx   = [ i | (i, s) <- zip [0 :: Int ..] srcStmts, not (isGeneric s) ]
    copyNames = copyNamesOf srcStmts stmts
    isCopyOf n g = (g <> "@[") `T.isPrefixOf` n

    -- What the solver checks; 'reported' is what the result names. A body fill of
    -- a function with no declared return type can change the type its callers
    -- infer, and so what they owe: the whole file is checked. A body fill can also
    -- close a call cycle, and each member then owes a descent at its calls in the
    -- cycle: the members are checked too, from the graph that the emitter reads.
    checkedTargets
      | any inferredReturn srcStmts = Nothing
      | otherwise                   = (\fs -> fs ++ copyNames ++ concatMap cycleOf fs) <$> checkedFns
    cycleOf f = concat [ toList ns | (n, ns) <- Map.toList cycles, n == f || n `isCopyOf` f ]
    cycles    = sccOf (legacyProgram stmts)
    inferredReturn s = case normalizeDefStmt s of
      Just (n, _, Nothing, _, _) -> maybe False (n `elem`) reportedFns
      _                          -> False

    -- PATCH-CALLPRE-DISCLOSE-1: every copy is in the slice, but a copy of a
    -- generic of this file is listed only when it is the patched function's or
    -- in its cycle, or when the fill creates it (PATCH-CALLPRE-COPY-1).
    -- 'cycleOf' gives the function or its copies, also when they are in no cycle
    -- ('sccOf'). The emit result is the one that 'outcomes' reads, after the
    -- solver, so a function that the abstraction rule moved to the fallbacks
    -- counts as unchecked.
    uncheckedIn er = listed cache stmts (erBodyFaithfulFns er)
    listed = case (checkedTargets, checkedFns) of
      (Just _, Just fs) -> uncheckedCallPresFrom (concatMap cycleOf fs ++ newCopies)
      _                 -> allUncheckedCallPres
    -- By the full name of the copy: a fill can use an old generic at a new type.
    newCopies = filter (`Set.notMember` Set.fromList oldCopies) copyNames

    -- A function with no post has nothing to prove, also when its body has a hole
    -- (the emitter names the hole first). The return refinement is a post.
    outcomes = filter (not . holeWithNoPost) . patchedOutcomes reported
    holeWithNoPost f = pfCause f == Just (renderFallbackCause FallbackHole) && pfName f `elem` noPostFns
    isNoPost f = pfCause f == Just (renderFallbackCause FallbackNoPost)
    noPostFns = [ n | s <- stmts, Just (n, _, mRet, c, _) <- [normalizeDefStmt s], isNothing (effectivePost n mRet c) ]
    effectivePost n mRet c = contractPost (augmentContractPost aliases (mRet <|> Map.lookup n retTypes) c)
    aliases   = cacheAwareAliasMap srcStmts cache

    -- A function that the refine adds, with a contract: a written clause, a refined
    -- parameter or return type, or a `decreases` (a `letrec` always has one).
    addsContract s = case s of
      SLetrec{ letrecName = n } -> n `elem` addedFns
      SDefShell{ defShellName = n, defShellDecreases = (_ : _) } | n `elem` addedFns -> True
      _ | Just (n, ps, mRet, c, _) <- normalizeDefStmt s, n `elem` addedFns ->
            isJust (contractPre (augmentContractPre aliases ps c)) || isJust (effectivePost n mRet c)
      _ -> False

    reported n = maybe True (any (\t -> n == t || n `isCopyOf` t)) reportedFns
    unread = [ PatchedFn n False (Just genericUninstantiated) []
             | n <- unverifiedGenerics cache (collectDeclaredRequires cache srcStmts)
                                       aliases retTypes0 genStats srcStmts
             , reported n ]

    -- The emitter's pointers count the specialized statements. Each is moved to
    -- the statement of the file: a copy's to its generic. The copy of an
    -- imported generic has no statement here, so it points at the body of the
    -- patched function, or at the root when the result reports the whole file.
    sourceOrigin o = o { coJsonPtr = fromMaybe (coJsonPtr o) (sourcePtr (coJsonPtr o)) }
    sourcePtr ptr = do
      (idx, rest) <- T.breakOn "/" <$> T.stripPrefix "/statements/" ptr  -- spelling-ok: a JSON Pointer separator, not the builtin
      place <- readMaybe (T.unpack idx) >>= (`Map.lookup` places)
      pure (maybe importedPtr (\i -> stmtPtr i <> rest) place)
    places = Map.fromList (zip [0 :: Int ..] (map Just keptIdx ++ map genericIdx copyNames))
    genericIdx n = fst <$> find (\(_, s) -> isGeneric s && n `isCopyOf` defShellName s) (zip [0 :: Int ..] srcStmts)
    importedPtr = case [ i | (i, s) <- zip [0 :: Int ..] srcStmts, Just (n, _, _, _, _) <- [normalizeDefStmt s]
                           , Just [t] <- [reportedFns], n == t ] of
      (i : _) -> stmtPtr i <> "/body"
      []      -> "/"  -- spelling-ok: the root of the file as a pointer, not the builtin
    stmtPtr i = "/statements/" <> T.pack (show i)

isGeneric :: Statement -> Bool
isGeneric s = case s of
  SDefShell{ defShellTypeParams = (_ : _) } -> True
  _                                         -> False

-- | The names of the copies in a specialized program, given its source: it is the
-- non-generic statements in source order, then the copies ('specializeWithRet').
copyNamesOf :: [Statement] -> [Statement] -> [Text]
copyNamesOf srcStmts stmts =
  [ defShellName s | s@SDefShell{} <- drop (length (filter (not . isGeneric) srcStmts)) stmts ]

-- | PATCH-CALLPRE-COPY-1: the copies of a document as it was before the fill,
-- from the same passes as the patched one. A fill of a body changes no import, so
-- the cache is the one already loaded.
--
-- A document that `verify` refused before the solver has none: `verify` named no
-- call in it. That is one that does not parse, or one with a type error. The
-- type of a hole is often that error, and the specializer takes an unknown type
-- at @int@, so the copies that it finds there are not ones the file had.
-- `verify` checks in strict mode, where some warnings are errors. A document
-- with only such errors has no copies when the fill removes them (@patched@
-- passes). When @patched@ still has them, they are not about the hole, and the
-- copies are kept: a call elsewhere is then not blamed on the fill.
copyNamesBefore :: GrammarMode -> ModuleCache -> Value -> [Statement] -> [Text]
copyNamesBefore mode cache doc patched = case parseJSONASTValue mode doc of
  Left _ -> []
  Right stmts0
    | not (reportSuccess report)                  -> []
    | not (strictOk srcStmts) && strictOk patched -> []
    | otherwise                                   -> copyNamesOf srcStmts stmts
    where
      srcStmts                  = resolveQualifiedTypes stmts0 (closureOf stmts0 cache)
      (report, retTypes, sites) = typeCheckWithCacheRetSites mode cache emptyEnv srcStmts
      (stmts, _, _)             = specializeWithRet retTypes cache sites srcStmts
      strictOk                  = reportSuccess . typeCheckStrictWithCache mode cache emptyEnv

-- | The @fallback_cause@ of a patched generic that nothing read at a concrete
-- type: the cause name `verify --strict-verified-core` gives it.
genericUninstantiated :: Text
genericUninstantiated = "generic_uninstantiated"

-- | PATCH-PROOF-1: a patched function whose postcondition was assumed, not
-- proved. A function with no postcondition has nothing to prove.
notProved :: PatchedFn -> Bool
notProved f = not (pfBodyFaithful f) && pfCause f /= Just "no-post"

notProvedMessage :: PatchedFn -> Text
notProvedMessage f
  -- MUL-VAR-1 ("Messages"): a product needs no second call, and names no
  -- callee.
  | pfCause f == Just (renderFallbackCause FallbackAbstraction)
  , (c : _) <- pfConstructs f
  , c == nonlinearConstruct =
  "'" <> pfName f <> "' was not proved: a product is in the failing constraint, and native z3 found no counterexample ("
    <> c <> "). Its postcondition was assumed."
  -- DIV-VAR-1 (finding 11): the same for a division, which names no callee
  -- either.
  | pfCause f == Just (renderFallbackCause FallbackAbstraction)
  , (c : _) <- pfConstructs f
  , c == divisionConstruct =
  "'" <> pfName f <> "' was not proved: a division is in the failing constraint, and native z3 found no counterexample ("
    <> c <> "). Its postcondition was assumed."
  -- PAYLOAD-FACT-DROP-1: the construct names where the payload comes from.
  | pfCause f == Just (renderFallbackCause FallbackAbstraction)
  , (c : _) <- pfConstructs f
  , Just g <- T.stripPrefix "payload-fact:" c =
  "'" <> pfName f <> "' was not proved: the counterexample may break a refinement that the type of '"
    <> g <> "' declares inside a payload, which the verifier does not assume (" <> c
    <> "). Its postcondition was assumed."
  -- ABSTRACTION-VERDICT-1: the solver did answer UNSAFE here, so "passed the
  -- solver" would be false; and the construct is a callee, not a construct to
  -- rewrite away.
  | pfCause f == Just (renderFallbackCause FallbackAbstraction)
  , (c : _) <- pfConstructs f
  , let g = fromMaybe c (T.stripPrefix "abstraction:app:" c) =
  if Set.member g abstractedBuiltins
    -- CHAR-CODE-1: a clause 1 mark needs no second call.
    then "'" <> pfName f <> "' was not proved: the verifier knows only part of what '"
           <> g <> "' returns, so the counterexample may be one no run can produce ("
           <> c <> "). Its postcondition was assumed."
    else "'" <> pfName f <> "' was not proved: the counterexample needs two calls to '"
           <> g <> "' to return different values, which the verifier does not rule out ("
           <> c <> "). Its postcondition was assumed."
  -- CALLEE-POST-UNASSUMED-1: the solver answered UNSAFE too, and the construct
  -- names a callee whose post was dropped, not a construct to rewrite away.
  | pfCause f == Just (renderFallbackCause FallbackCalleePostUnassumed)
  , (c : _) <- pfConstructs f
  , let g = fromMaybe c (T.stripPrefix "post-unassumed:app:" c) =
  "'" <> pfName f <> "' was not proved: the solver answered UNSAFE, but the failing constraint uses the result of '"
    <> g <> "', whose post was not assumed at that call (" <> c
    <> "). Its postcondition was assumed."
  -- CLAUSE-WELLDEF-1: the post's truth was proved; only the definedness of a
  -- partial read in a clause was not, over a dropped callee fact.
  | pfCause f == Just (renderFallbackCause FallbackClauseWelldefUnproved)
  , (c : _) <- pfConstructs f =
  "'" <> pfName f <> "' was not proved: its post's truth was proved, but a partial read in a clause was not proved defined ("
    <> c <> "). Its postcondition was assumed and is kept at run time."
notProvedMessage f
  | pfCause f == Just genericUninstantiated =
  "'" <> pfName f <> "' was not proved: it is generic, and a generic is verified once per type a call gives it. "
    <> "No call in this file gives it a type, or a use of it has no known type. "
    <> "Call it once at a concrete type in this file to verify it."
notProvedMessage f =
  "'" <> pfName f <> "' passed the solver but was not proved: "
    <> fromMaybe "fallback" (pfCause f)
    <> (if null (pfConstructs f) then ""
        else " (outside the decidable fragment: " <> T.intercalate ", " (pfConstructs f) <> ")")
    <> ", so its postcondition was assumed. Rewrite the body without those constructs."

-- | PATCH-PROOF-1: the per-function outcome of a SAFE re-verify, for the names
-- that the first argument accepts.
patchedOutcomes :: (Text -> Bool) -> EmitResult -> [PatchedFn]
patchedOutcomes wanted emitR =
  [ PatchedFn n True Nothing [] | n <- erBodyFaithfulFns emitR, wanted n ] ++
  [ PatchedFn n False (Just (renderFallbackCause c))
      (fromMaybe [] (lookup n (erFallbackConstructs emitR)))
  | (n, c) <- erBodyFallbackCauses emitR, wanted n ]

-- | DEMO-COMP (§3.3): inspect the failed constraint origins for a 'call-pre:'
-- tag. Returns the first such origin as a 'CalleePreUnmet' payload (callee name
-- from the 'call-pre:<callee>' clause tag, call-site pointer from 'coJsonPtr',
-- required_pre rendered from the callee's own contract pre in 'stmts').
-- Returns Nothing when no failed constraint is a call-precondition (a plain
-- body-post / pre / post failure), keeping those as a bare 'PatchVerifyError'.
calleePreUnmet :: [Statement] -> ConstraintTable -> [Int] -> Maybe CalleePreUnmet
calleePreUnmet stmts table failedIds =
  case failedCallPres of
    (o, callee) : _ ->
      -- BYTES-TABULATE-1: T2 and T3 carry a ':gen-pre:<g>' or
      -- ':byte-range:<g>' suffix after the builtin's name.
      let preOf = callPreContractName callee
      in Just CalleePreUnmet
           { cpuCallee          = callee
           , cpuRequiredPre     = fromMaybe preOf (maybe (calleePreText preOf) Just (divisorPreText o callee))
           , cpuCallSitePointer = coJsonPtr o
           }
    [] -> Nothing
  where
    failedCallPres = [ (o, slot) | cid <- failedIds, Just o <- [Map.lookup cid table]
                                 , Just slot <- [callPreSlotOf (coClause o)] ]
    -- Render the callee's own precondition (the predicate the caller failed to
    -- discharge). The predicate text is NOT in the failed-id table, so it is
    -- re-derived from the callee's contract — re-derived, not solver-witnessed.
    -- DIV-VAR-1: a `/` or `mod` has no contract. Its condition is @d >= 1@,
    -- printed with the divisor of the failing division: the one whose call
    -- site ('coSite') matches, else the first one with that operator in the
    -- enclosing function's body.
    divisorPreText o slot = case callPreKind slot of
      CalleePre _         -> Nothing
      TabulateLength      -> Nothing
      TabulateGenPre _    -> Nothing
      TabulateByteRange _ -> Nothing
      DivisorAtLeast1 op  ->
          case [ (params, ds) | stmt <- stmts
                              , Just (nm, params, _, _, body) <- [normalizeDefStmt stmt]
                              , nm == coFunction o
                              , let ds = [ (a, d) | x <- varDivisions body, Just (o', [a, d]) <- [opArgs x], o' == op ] ] of
            ((params, ds@(_ : _)) : _) ->
              let site = coSite o
                  hit  = [ d | (a, d) <- ds, Just (renderCallSite params [a, d]) == site ]
              in case hit ++ map snd ds of
                   (d : _) -> Just ("(>= " <> exprToSExpr d <> " 1)")
                   []      -> Nothing
            _ -> Nothing
    opArgs x = case x of
      EPrim _ (PrimSrc FormOp o') as -> Just (o', as)
      EApp o' as -> Just (o', as)
      _          -> Nothing
    calleePreText callee =
      case [ contractPre c | stmt <- stmts
                           , Just (nm, _, _, c, _) <- [normalizeDefStmt stmt]
                           , nm == callee ] of
        (Just pre : _) -> Just (exprToSExpr pre)
        _              -> Nothing
