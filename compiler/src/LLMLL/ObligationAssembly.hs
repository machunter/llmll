-- |
-- Module      : LLMLL.ObligationAssembly
-- Description : v0.10 OBLIG-2: Structured obligation report assembly.
--
-- Assembles obligation reports from existing compiler outputs (hole analysis,
-- verification results, trust reports, constraint tables) per OBLIG-0 spec §2.
-- This module performs no new analysis — it re-exports existing data in the
-- unified obligation report JSON schema.
module LLMLL.ObligationAssembly
  ( -- * Data types
    ObligationKind(..)
  , PathEntry(..)
  , ObligationObj(..)
  , TypeChannel(..)
  , ContractChannel(..)
  , TrustChannel(..)
  , ObligationReport(..)
  , ReportSummary(..)
  , EffectLabel(..)
  , EffectSummary(..)
    -- * Helpers
  , computeEffectSummary
  , primEffect          -- exported for the CAP-PROC label tests: a missing clause
                        -- silently degrades to Unbounded and the summary goes vacuous
  , encodeEff
  , effectLabelText    -- ENV-READ-1: exported so a test can pin the wire string
                       -- of a label independently of encodeEff's sort order
  , exprToSExpr
  , substExpr           -- α-rename a refinement predicate (OBLIG-1 assumptions wire + REFINE-REUSE)
  , deriveBacking
  , classifyGuard
  , collectHoleGuards
  , collectHoleGuardsWith
  , holeGuardMark
  , holeContractBrief
  , classifyContractFragment
  , classifyContractFragmentTyped
  , classifyBodyFragment
  , normalizeForFingerprint
  , siteDigest
  , obligationStatus
  , recursiveNames
  , recursiveSCCs
  , descentDischargedFns
  , patternBindings
  , isTypeCompatible
  , trustLabel
    -- * Assembly
  , assembleReport
  , encodeReport
    -- * DEMO-COMP: compositional trust closure surfacing
  , assembleConsumedGuarantees
  , assembleFunctionLists
  , importedContractedFns   -- XMOD-SCOPE-BRIEF: imported callables under callable names
  , assembleSafePreObligations
  , assembleConstraintObligations   -- OBLIG-CH: the UNSAFE-path assembler
  , ObligationObj(..)
  , collectContractedCalls   -- NAME-RESOLVE-1 A0: pinned against its v0.50.0 literal in Spec.hs (NR-A0-4)
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import LLMLL.Builtin (calleeArmSkipBuiltins, spellingsOf)  -- NAME-RESOLVE-1 A0
import Data.Set (Set)
import Data.Maybe (fromMaybe, isJust, mapMaybe, catMaybes)
import Data.List (foldl', sortOn, sort, nub)
import Data.Aeson (Value(..), object, (.=), encode, ToJSON(..))
import qualified Data.ByteString.Lazy as BL
import qualified Data.ByteString as BS
import qualified Data.Text.Encoding as TE
import Crypto.Hash.SHA256 (hash)
import Numeric (showHex)
import Data.Word (Word8)
import Control.Monad.State.Strict (evalState)
import Data.Graph (stronglyConnComp, SCC(..))

import LLMLL.Syntax
import LLMLL.FixpointIR (FQSort(..))
import LLMLL.TypeAdmissibility (isBytesTy)
import LLMLL.FixpointEmit
  ( EmitResult(..), ContractEnv, SortEnv
  , buildAliasMap, buildSortEnv, buildContractEnv, isIntLike, AliasMap
  , pairParamSorts
  -- BYTES-UNSIZED-1: a bytes-length path condition classifies as the verifier's guard
  , bytesParamSorts
  -- MINMAX-GUARD-1: a hole guard is marked as the verifier marks the body
  , markIntBuiltins, exprBinders
  -- OBLIG-CH: the emitter's own ContractEnv recipe, so a call site the report
  -- instantiates is a call site the solver saw
  , cacheAwareContractEnv
  -- OBLIG-D4: one surface renderer, shared with the emitter, so the call-site
  -- name minted at emission and matched at assembly cannot drift
  , exprToSExpr, alphaCanonExpr, renderCallSite
  -- LEVER-A3 / CLASSIFY-MEASURE: the emitter's own guards, so classification
  -- cannot drift (§6.1)
  , contractArrGuardsBlock, contractSigGuardsBlock
  , contractMentionsArrOp, exprMentionsArrOp
  -- MAP-IF-1 (AoC B4, D8): the gate's type leg
  , arrTypeRelevant
  -- FALLBACK-CENSUS-1: one hole walker, shared with the emitter's FallbackHole
  , hasHole )
import LLMLL.DiagnosticFQ (ConstraintOrigin(..), ConstraintTable, FQVerifyResult(..), isWdClause)
import LLMLL.Emit.Tag (ClauseTag(..), callPreSlotOf)
import LLMLL.TrustReport
  ( TrustReport(..), TrustEntry(..), injectOpenedAliases
  -- TRUST-CH-HOLE-1: the entry's own assumption rows, rendered by the same
  -- functions the trust report's JSON uses
  , trustAssumptionRows )
import LLMLL.HoleAnalysis
  ( HoleReport(..), HoleEntry(..), HoleStatus(..)
  , holeEntries, analyzeHoles, buildCallGraph, enclosingFunc
  , tabulateGensScoped   -- BYTES-TABULATE-1
  , valueRefsScoped )    -- DESCENT-SCC-1 step 2b
import LLMLL.ObligationMining (isQfLia, generateCandidates, CandidateExpr(..))
import LLMLL.TypeCheck (builtinEnv, runSketch, seedCacheEnv, SketchResult(..), SketchHole(..))
import LLMLL.Sketch (inferredTypeLabel)
import LLMLL.InvariantRegistry (defaultPatterns)
import LLMLL.GuardClassifier (classifyGuardM, lookupArithOp, lookupPredOp)

-- ---------------------------------------------------------------------------
-- Data types (spec §2.2–§2.5)
-- ---------------------------------------------------------------------------

-- | Obligation kinds (spec §2.3)
data ObligationKind
  = HoleObligation
  | ContractObligation
  | PreconditionObligation
  | TerminationObligation
  | BranchObligation
  deriving (Show, Eq)

kindLabel :: ObligationKind -> Text
kindLabel HoleObligation          = "hole-obligation"
kindLabel ContractObligation      = "contract-obligation"
kindLabel PreconditionObligation  = "precondition-obligation"
kindLabel TerminationObligation   = "termination-obligation"
kindLabel BranchObligation        = "branch-obligation"

-- | Path condition entry (spec §4.2.1)
data PathEntry = PathEntry
  { peGuard :: Text   -- ^ S-expression of guard
  , peKind  :: Text   -- ^ "qf_lia" | "structural"
  } deriving (Show, Eq)

-- | Type channel (spec §4.1)
data TypeChannel = TypeChannel
  { tcExpectedType :: Text
  , tcPolymorphic  :: Bool
  , tcInScope      :: [Value]  -- ScopeEntry JSON values
  } deriving (Show)

-- | Contract channel (spec §4.2)
data ContractChannel = ContractChannel
  { ccPreconditions   :: [Text]
  , ccPostGoal        :: Maybe Text
  , ccPathCondition   :: [PathEntry]
  , ccPathTruncated   :: Bool
  , ccContractFrag    :: Text
  , ccBodyFrag        :: Text
  , ccBodyFaithful    :: Bool
  } deriving (Show)

-- | Trust channel (spec §4.3)
data TrustChannel = TrustChannel
  { trAssumptions     :: [Value]
  , trEffectiveLevel  :: Text
  , trBodyFaithful    :: Bool
  , trOverflowTainted :: Bool  -- ^ INT-1: body-faithful evidence carries unbounded-Int arithmetic
  } deriving (Show)

-- | Single obligation object (spec §2.2)
data ObligationObj = ObligationObj
  { ooId              :: Text
  , ooOrigin          :: Text
  , ooKind            :: ObligationKind
  , ooBacking         :: Text
  , ooStatus          :: Text
  , ooFunction        :: Text
  , ooTypeChannel     :: Maybe TypeChannel
  , ooContractChannel :: Maybe ContractChannel
  , ooTrustChannel    :: Maybe TrustChannel
  , ooContractedFns       :: [Value]
  , ooAvailableFns        :: [Value]
  , ooSuggestions         :: [Value]
  , ooContractedTruncated :: Bool       -- F5: spec §8.2 truncation signal
  , ooAvailableTruncated  :: Bool       -- F5: spec §8.2 truncation signal
  -- Branch-specific fields (F4: only populated for BranchObligation)
  , ooParentId        :: Maybe Text
  , ooBranchIndex     :: Maybe Int
  , ooConstructor     :: Maybe Text
  , ooBindings        :: [Value]
  -- OBLIG-BRANCH-PC: spec §6.2's other two branch fields. They are TOP-LEVEL
  -- on the branch object, not a contract channel: a branch obligation carries
  -- no channel (spec §2.3), and these two are the whole reason it exists — the
  -- arm's own constructor refinement, and the post it has to reach under it.
  , ooBranchPath      :: [PathEntry]
  , ooBranchPostGoal  :: Maybe Text
  } deriving (Show)

-- | Report summary (spec §2.1)
data ReportSummary = ReportSummary
  { rsTotal      :: Int
  , rsOpen       :: Int
  , rsDischarged :: Int
  , rsDeferred   :: Int
  , rsAsserted   :: Int
  , rsRefuted    :: Int   -- VERIFY-RPT-1 (Commit 4): body-faithful disproved
  , rsMeasureNotDecreasing :: Int  -- REC-DESCENT (v0.14.25): declared measure disproved
  } deriving (Show)

-- | Top-level obligation report (spec §2.1)
data ObligationReport = ObligationReport
  { orSchemaVersion :: Text
  , orSourceFile    :: Text
  , orCrossModule   :: Text
  , orObligations   :: [ObligationObj]
  , orSummary       :: ReportSummary
  , orRefutedFns    :: [Name]   -- VERIFY-RPT-1 (Commit 4): top-level refuted_fns
  , orMeasureNotDecreasingFns :: [Name]  -- REC-DESCENT (v0.14.25): top-level measure_not_decreasing_fns
  , orEffectSummary :: [(Name, EffectSummary)]  -- Bundle B0: per-function authority summary (informational)
  } deriving (Show)

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- 'exprToSExpr' (F4) and 'alphaCanonExpr' now live in LLMLL.FixpointEmit and
-- are re-exported from here unchanged. OBLIG-D4 made the emitter render a call
-- site with them, and the emitter sits below this module, so a single
-- definition has to sit below it too or the two renderings drift.

-- | Derive obligation backing from ConstraintTable (spec §2.4).
deriveBacking :: ConstraintTable -> Name -> ObligationKind -> Text
deriveBacking table fnName kind
  | any (\origin -> coFunction origin == fnName && kind `elem` backs (coClause origin))
        (Map.elems table) = "smt"
  | otherwise             = "guidance"
  where
    -- The obligation kinds that a constraint of this tag backs. A descent, a
    -- definedness and a payload constraint back none.
    backs tag = case tag of
      ClausePre               -> [ContractObligation]
      ClausePost              -> [ContractObligation]
      ClauseBodyPost _        -> [HoleObligation, BranchObligation, ContractObligation]
      ClauseCallPre _         -> [PreconditionObligation]
      ClauseDecreases         -> [TerminationObligation]
      ClauseDescent           -> []
      ClauseWd _              -> []
      ClauseReturnPayload _   -> []
      ClausePayloadSub _      -> []
      ClausePayloadSubBlind _ -> []

-- | Classify a guard expression as a PathEntry (spec §4.2.3).
classifyGuard :: Map Name Name -> SortEnv -> Expr -> PathEntry
classifyGuard = classifyGuardWith id

-- | MINMAX-GUARD-1: classify the guard after 'mark' (the verifier's
-- 'markIntBuiltins'), so a builtin `min` guard the solver reflects is labelled
-- qf_lia; the rendered text stays the guard as written.
classifyGuardWith :: (Expr -> Expr) -> Map Name Name -> SortEnv -> Expr -> PathEntry
classifyGuardWith mark env se guard =
  let mPred = evalState (classifyGuardM env se (mark guard)) 0
  in case mPred of
       Just _  -> PathEntry (exprToSExpr guard) "qf_lia"
       Nothing -> PathEntry (exprToSExpr guard) "structural"

-- | OBLIG-BRANCH-PC: the ONE renderer of a structural match-arm guard.
--
-- Two sites need this guard and they used to format it apart: the hole path
-- condition ('collectHoleGuards') and the branch obligation's own path
-- condition. Spec §4.2.4 already records one drift between two renderings of
-- one guard; this is the same shape of mistake, so both go through here.
--
-- The scrutinee is optional because the two sites name different things. A
-- hole's path prefix is a list of ARMS taken on the way down, where the
-- scrutinee is implied by position, so it renders @(match-C)@ — the form that
-- has shipped since v0.10 and is not changed here. A branch obligation is
-- ABOUT one arm of one match, so it names the term matched as well, per §6.2's
-- @(match-success _call_g_0)@ sample.
matchArmGuard :: Text -> Maybe Text -> PathEntry
matchArmGuard ctor mScrut =
  PathEntry ("(match-" <> ctor <> maybe "" (" " <>) mScrut <> ")") "structural"

-- | Collect path conditions for holes in an expression (spec §4.2.3).
-- F5: Uses total pattern match on bindings (no crash on non-PVar).
collectHoleGuards :: Map Name Name -> SortEnv -> Expr -> [(Name, [PathEntry])]
collectHoleGuards = collectHoleGuardsWith id

-- | MINMAX-GUARD-1: 'collectHoleGuards' with each guard classified after 'mark'
-- ('holeGuardMark').
collectHoleGuardsWith :: (Expr -> Expr) -> Map Name Name -> SortEnv -> Expr -> [(Name, [PathEntry])]
collectHoleGuardsWith mark env0 se0 = go env0 se0 []
  where
    maxPathEntries = 16

    go _   _  acc (EHole (HNamed n)) = [(n, take maxPathEntries acc)]
    go _   _  acc (EHole _)          = [("_anon", take maxPathEntries acc)]
    go env se acc (EIf guard thenE elseE) =
      let entry    = classifyGuardWith mark env se guard
          negEntry = PathEntry ("(not " <> peGuard entry <> ")") (peKind entry)
      in go env se (acc ++ [entry]) thenE
         ++ go env se (acc ++ [negEntry]) elseE
    go env se acc (ELet binds body) =
      let (env', se') = foldl' (\(e, s) binding -> case binding of
            (PVar v, mTy, _rhs) -> case mTy of
              Just ty | isIntLikeSimple ty -> (Map.insert v v e, Map.insert v FQInt s)
              _       -> (Map.insert v v e, s)
            _ -> (e, s)
            ) (env, se) binds
      in concatMap (\(_, _, e) -> go env se acc e) binds
         ++ go env' se' acc body
    go env se acc (EMatch scrut arms) =
      concatMap (\(i, (pat, body)) ->
        let label = case pat of
              PConstructor c _ -> c
              PVar v           -> v
              PWildcard        -> "_"
              PLiteral _       -> "<lit>"
            entry = matchArmGuard label Nothing
        in go env se (acc ++ [entry]) body
      ) (zip [(0::Int)..] arms)
    go env se acc (EApp _ args)    = concatMap (go env se acc) args
    go env se acc (EPrim _ _ args)     = concatMap (go env se acc) args
    go env se acc (EPair a b)      = go env se acc a ++ go env se acc b
    go env se acc (EAwait e)       = go env se acc e
    go env se acc (ELambda _ b)    = go env se acc b
    go env se acc (EDo steps)      = concatMap (\(DoStep _ e _) -> go env se acc e) steps
    go _   _  _   _                = []

    isIntLikeSimple TInt = True
    isIntLikeSimple _    = False

-- | Classify contract fragment (spec §4.2.2). Since LEVER-A3, "qf_lia" reads
-- as "in the auto-discharge fragment Σ_auto" (QF-LIA core + measure + datatype
-- + array classes, LLMLL.md §5.3.3) — the label is kept for schema stability
-- (report-shape only, no schema bump; proposal §10 A3 row). This untyped form
-- applies the structural check only; where the signature is available, use
-- 'classifyContractFragmentTyped', which also applies the emitter's
-- type-level array guards.
classifyContractFragment :: Contract -> Text
classifyContractFragment c
  | contractPre c == Nothing && contractPost c == Nothing = "absent"
  | otherwise =
      let preOk  = maybe True isQfLia (contractPre c)
          postOk = maybe True isQfLia (contractPost c)
      in if preOk && postOk then "qf_lia" else "non_qf_lia"

-- | LEVER-A3: the typed classifier — the §6.1 exact-reflectability decision
-- per obligation. Structure via 'isQfLia' (mirrors exprToPred's cases), then
-- the emitter's own 'contractArrGuardsBlock' re-demotes what the contract
-- channel would refuse to reflect (whole-array `=`, inadmissible map value
-- classes, non-int put values). The guards apply exactly when the emitter's
-- activation gate would be on for this function's own text (contract OR body
-- mentions an array op — the 'arrGateActive' first two legs — or, since
-- MAP-IF-1 (AoC B4, D8), a parameter or the return type is an array-encodable
-- map or bytes ('arrTypeRelevant', the emitter's own type leg): three mirrored
-- legs. The callee-leg is a recorded residual imprecision, rare and
-- conservative-at-emitter).
-- Coherence criterion: an array-bearing contract classifies "qf_lia" iff the
-- emitter reflects it exactly.
classifyContractFragmentTyped :: AliasMap -> [(Name, Type)] -> Maybe Type -> Maybe Expr -> Contract -> Text
classifyContractFragmentTyped am params mRet mBody c
  | classifyContractFragment c /= "qf_lia" = classifyContractFragment c
  -- CLASSIFY-MEASURE: the ungated legs of the emitter's guard chain (pair
  -- sortability, Result-payload admissibility, opaque-sum param mentions) —
  -- 'mPostPred' composes the same 'contractSigGuardsBlock', so this cannot
  -- claim "qf_lia" where the contract channel falls back.
  | contractSigGuardsBlock am params mRet c = "non_qf_lia"
  | arrRelevant && contractArrGuardsBlock am params mRet c = "non_qf_lia"
  | otherwise = "qf_lia"
  where arrRelevant = contractMentionsArrOp c || maybe False exprMentionsArrOp mBody
                      || arrTypeRelevant am params mRet

-- | Classify body fragment (spec §4.2.2).
-- F4: Takes recursive name set for "recursive" classification.
classifyBodyFragment :: Name -> Set Name -> [Text] -> [Text] -> Expr -> Text
classifyBodyFragment fnName recNames faithful fallback body
  | fnName `Set.member` recNames        = "recursive"
  | hasHole body                        = "hole_bearing"
  | fnName `elem` faithful              = "qf_lia"
  | fnName `elem` fallback              = "unsupported"
  | otherwise                           = "unsupported"

-- | Compute recursive function names via SCC (F4).
recursiveNames :: [Statement] -> Set Name
recursiveNames stmts =
  let cg = buildCallGraph stmts
      sccs = stronglyConnComp [(n, n, deps) | (n, deps) <- Map.toList cg]
  in Set.fromList [n | CyclicSCC ns <- sccs, n <- ns]

-- | REC-DESCENT: the cyclic SCC member-lists (each a mutually-recursive group).
-- Used for the whole-SCC descent-discharge gate: an SCC upgrades to total only
-- when EVERY member is measured + body-faithful (professor Q2(i)).
recursiveSCCs :: [Statement] -> [[Name]]
recursiveSCCs stmts =
  let cg = buildCallGraph stmts
      sccs = stronglyConnComp [(n, n, deps) | (n, deps) <- Map.toList cg]
  in [ ns | CyclicSCC ns <- sccs ]

-- | REC-DESCENT Phase 3: the descent-discharged (total-correctness) function set.
-- A cyclic SCC discharges to total ONLY on a SAFE verify AND when every member is
-- measured (a translatable 'decreases' tuple), body-faithful, AND the SCC has
-- UNIFORM measure arity.
--
-- The uniform-arity requirement is LOAD-BEARING for soundness with lexicographic
-- (k>1) descent: a mixed-arity mutual SCC emits NO descent constraints (the per-edge
-- equal-length gate skips every cross-member edge — a lexicographic '<' over
-- differing arities is undefined; professor ruling (b)), so a SAFE verify is VACUOUS
-- for the cycle. Without this check a NON-terminating mixed-arity mutual recursion
-- (aa increases m → bb → aa) discharges to total — a false SAFE at the total tier.
-- Uniform arity ⟹ every intra-SCC edge is same-arity ⟹ every edge emitted (and, on
-- SAFE, passed) its descent constraint ⟹ the discharge is non-vacuous.
--
-- BYTES-TABULATE-1 (image-library-proposal Part B, finding 2 of the plan): a
-- generator passed to bytes-tabulate is a call-graph edge ('buildCallGraph'),
-- but the descent walk emits nothing for it (the call's callee is the builtin,
-- not the generator). An SCC that such an edge closes therefore has an edge
-- with no descent constraint, and the invariant above fails: a non-terminating
-- cycle f →tab g → f with measures n and n + 1 would discharge to total. So an
-- SCC in which some member tabulates over a member of the same SCC is never
-- discharged. It stays termination-assumed, and strict core refuses it.
--
-- DESCENT-SCC-1 step 2b: the same holds for a member passed as a value
-- (@(apply-fn f n)@ inside g, with f calling g): the value edge closes the SCC
-- and carries no descent constraint, so such an SCC is never discharged.
descentDischargedFns
  :: [Statement]   -- ^ entry statements (call graph + per-fn measure arity)
  -> [Name]        -- ^ measured fns ('erMeasuredFns': all tuple components translate)
  -> Set Name      -- ^ body-faithful fns
  -> Bool          -- ^ the verify was SAFE (every emitted constraint passed)
  -> Set Name
descentDischargedFns stmts measured bodyFaithful isSafe
  | not isSafe = Set.empty
  | otherwise  = Set.fromList
      [ n | scc <- recursiveSCCs stmts
          , all (`elem` measured) scc
          , all (`Set.member` bodyFaithful) scc
          , uniformArity scc
          , not (tabulateClosed scc)
          , not (valueClosed scc)
          , n <- scc ]
  where
    -- BYTES-TABULATE-1: the scoped generator edges per function, over the
    -- statement forms 'buildCallGraph' keys.
    tabGens = edgesBy tabulateGensScoped
    -- DESCENT-SCC-1 step 2b: a member used as a VALUE by a member of the same
    -- SCC (passed to a higher-order callee) is an edge 'buildCallGraph' keeps
    -- and the descent walk never sees, exactly like a tabulate generator.
    valRefs = edgesBy valueRefsScoped
    valueClosed scc =
      any (\m -> any (`elem` scc) (Map.findWithDefault [] m valRefs)) scc
    edgesBy sel = Map.fromListWith (++)
      [ (nm, sel (map fst ps) body)
      | st <- stmts
      , Just (nm, ps, body) <- [ case st of
                                   SDefLogic nm' ps' _ _ b       -> Just (nm', ps', b)
                                   SLetrec nm' ps' _ _ _ b       -> Just (nm', ps', b)
                                   SDef nm' ps' _ _ b            -> Just (nm', ps', b)
                                   SDefShell nm' ps' _ _ b _ _   -> Just (nm', ps', b)
                                   SDefInvariant nm' ps' _ _ b   -> Just (nm', ps', b)
                                   _                             -> Nothing ] ]
    tabulateClosed scc =
      any (\m -> any (`elem` scc) (Map.findWithDefault [] m tabGens)) scc
    measureArity nm = case [ length dec | SDefShell nm' _ _ _ _ dec _ <- stmts, nm' == nm ] of
                        (k:_) -> k
                        []    -> 0
    uniformArity scc = case map measureArity scc of
                         []       -> True
                         (a : as) -> all (== a) as

-- ---------------------------------------------------------------------------
-- Bundle B0: per-function effect / authority summary (4th informational channel)
--
-- A sound MAY-over-approximation of the coarse capabilities a function may
-- exercise ("at most S"). 'Unbounded' is the lattice top ⊤ — "may exercise any
-- capability, including outside the catalog" — distinct from the full 6-set;
-- reached at opaque boundaries (?delegate/?scaffold holes, haskell.*/c.* FFI,
-- unrecognized wasi.*). Informational ONLY: computed here and written solely to
-- the report — never feeds the trust meet / EvidenceRecord / verified
-- admissibility. See docs/design/bundle-b0-effect-summary-proposal.md.
-- ---------------------------------------------------------------------------

-- | Closed coarse capability catalog Σ_eff (v0.12).
--
-- CAP-PROC renamed ERandom -> ENonDet. The class is "ambient nondeterministic
-- read granting no outward authority", which covers a PRNG, a clock, and a PID.
-- The rename landed with wasi.clock.monotonic, the label's second producer: at
-- one producer the cost was three source lines and one expected-JSON string
-- with no fixture dependence, and it only grows. wasi.proc.run deliberately
-- takes NO label; see the primEffect note below.
--
-- ENV-READ-1 WIDENED THE CATALOG FROM SIX TO SEVEN, and this comment used to
-- predict the opposite: it read "and later a PID or an environment read",
-- putting an environment read in the ENonDet class. Language-team settled it the
-- other way after a professor round, and the correction is recorded here rather
-- than left as a comment contradicting the code beneath it.
--
-- The reason is that ENonDet cannot separate a clock read from a credential
-- read, and an effect_summary reporting "nondet" for both is exactly the
-- distinction the environment channel exists to make. Note what this does NOT
-- do to the catalog's organising principle: env.read denotes an OPERATION, as
-- fs.read does. Only the MOTIVE for naming it separately comes from what the
-- operation returns. Sigma_eff still names operation occurrence, so the
-- known limits recorded at the wasi.fs.list and wasi.fs.copy clauses below
-- (this catalog cannot express authority amplification or payload shape) are
-- unchanged by the widening.
--
-- BYTES-READ-1 (BYTE-IO Rev 2a item 2, user decision U2): EStdin, the eighth
-- label, text "stdin", for wasi.io.stdin-bytes. Its own label rather than a
-- share of ENonDet, on the EEnvRead precedent: a summary reporting "nondet"
-- cannot separate a clock read from a read that consumes the program's whole
-- input. The PROC-BOUNDARY-1 argv precedent does not apply, because argv can
-- be read any number of times and a stdin read consumes the stream. Last, so
-- the seven existing constructors keep their Enum positions.
data EffectLabel = EStdout | EFsRead | EFsWrite | ENetHttp | ENonDet | ECrypto | EEnvRead | EStdin
  deriving (Eq, Ord, Show, Enum, Bounded)

effectLabelText :: EffectLabel -> Text
effectLabelText EStdout  = "stdout"
effectLabelText EFsRead  = "fs.read"
effectLabelText EFsWrite = "fs.write"
effectLabelText ENetHttp = "net.http"
effectLabelText ENonDet  = "nondet"
effectLabelText ECrypto  = "crypto"
effectLabelText EEnvRead = "env.read"
effectLabelText EStdin   = "stdin"

-- | Authority summary. 'Unbounded' (⊤) is distinct from the full 6-set.
data EffectSummary = Caps (Set EffectLabel) | Unbounded
  deriving (Eq, Show)

bottomEff :: EffectSummary
bottomEff = Caps Set.empty

joinEff :: EffectSummary -> EffectSummary -> EffectSummary
joinEff Unbounded _       = Unbounded
joinEff _ Unbounded       = Unbounded
joinEff (Caps a) (Caps b) = Caps (Set.union a b)

joinEffs :: [EffectSummary] -> EffectSummary
joinEffs = foldl' joinEff bottomEff

-- | Own-effect contribution of a directly-applied name. 'Nothing' = no own
-- effect (pure builtin, or a user function — the latter resolved transitively
-- by the call-graph closure). The effectful-builtin surface is closed
-- (builtinEnv, TypeCheck.hs:132-144,342); FFI / unrecognized wasi.* → ⊤.
primEffect :: Name -> Maybe EffectSummary
primEffect n
  -- BYTES-WRITE-1: wasi.io.stdout-bytes joins the stdout label; it writes to
  -- the same handle as wasi.io.stdout.
  | n == "wasi.io.stdout"   || n == "wasi.io.stderr"
    || n == "wasi.io.stdout-bytes"                     = one EStdout
  | n == "wasi.http.response" || n == "wasi.http.post" = one ENetHttp
  -- HTTP-GET-1. Contacts the network AND writes one file (the fetched body,
  -- renamed onto dest), so it carries both labels on the sha256/copy precedent
  -- below: Set.union rather than a choice. BOUNDED, unlike wasi.proc.run at the
  -- bottom of this function, and the discriminator is who selects the code
  -- that runs. The program supplies two strings and neither selects a program
  -- or an option: the URL goes to http-client's parser and dest never leaves
  -- the runtime. The operation is therefore one HTTP(S) transfer and one file
  -- write, and Caps {ENetHttp, EFsWrite} over-approximates it under
  -- may-semantics. Soundness argument: docs/design/http-get-1-proposal.md
  -- section 6.
  --
  -- THIS CLAUSE MUST STAY ABOVE THE `wasi.` FALLTHROUGH below.
  | n == "wasi.http.get"     = Just (Caps (Set.fromList [ENetHttp, EFsWrite]))
  -- wasi.fs.list shares EFsRead rather than taking a seventh label. Effect
  -- lattices are join-semilattices and coarsening is sound by construction, so
  -- merging enumeration into the read label over-approximates correctly. The
  -- distinction language-team wanted (listing REVEALS paths, reading requires
  -- already knowing one) is authority amplification, a property of value flow
  -- rather than of operation occurrence, and no choice of EffectLabel
  -- granularity can express it: Sigma_eff has no notion of what an operation
  -- returns. Recorded as a known asymmetry; the Response arm set distinguishes
  -- RText from RList while this catalog does not.
  -- FS-EXISTS-1 joins this EXISTING clause. A presence probe reads the
  -- filesystem and grants no authority the read/list pair does not already
  -- grant, so the catalog stays SEVEN-wide. It carries EFsRead ALONE: unlike
  -- wasi.fs.stat below, a kind answer does not change with the clock.
  --
  -- THIS CLAUSE MUST STAY ABOVE THE `wasi.` FALLTHROUGH below.
  -- LIST-KIND-1 joins it too: a kind per entry is a listing plus the same
  -- read the probe above makes, and grants nothing the read/list pair does not.
  -- FS-SIZE-1 joins it as well: a size is one stat of a path, the same read the
  -- probe makes. EFsRead ALONE, as for exists: a size does not change with the
  -- clock.
  -- BYTES-READ-1: wasi.fs.read-bytes joins it as well; it is the same read
  -- as wasi.fs.read, without the decode.
  | n == "wasi.fs.read"     || n == "wasi.fs.list"
    || n == "wasi.fs.exists" || n == "wasi.fs.list-kinds"
    || n == "wasi.fs.size"   || n == "wasi.fs.read-bytes" = one EFsRead
  -- FS-RMDIR-1 joins this EXISTING clause rather than taking an eighth label.
  -- Removing a directory is a filesystem mutation and grants no authority the
  -- write/delete pair does not already grant, so the catalog stays SEVEN-wide.
  --
  -- THIS CLAUSE MUST STAY ABOVE THE `wasi.` FALLTHROUGH below. Under it
  -- wasi.fs.rmdir reports the lattice top and every transitive caller's
  -- effect_summary goes vacuous. The same trap is recorded twice more in this
  -- function, for wasi.proc.args and wasi.env.get; a test pins the negative
  -- (NOT Just Unbounded) rather than the positive alone.
  -- BYTES-WRITE-1: wasi.fs.write-bytes joins it; the same write as
  -- wasi.fs.write, without the encode.
  | n == "wasi.fs.write"    || n == "wasi.fs.delete"
    || n == "wasi.fs.mkdir" || n == "wasi.fs.rmdir"
    || n == "wasi.fs.write-bytes"                      = one EFsWrite
  -- Reads the file AND hashes it, so it carries both labels. Set.union rather
  -- than a choice: coarsening upward on a join-semilattice is sound, dropping
  -- either label is not.
  | n == "wasi.fs.sha256"    = Just (Caps (Set.fromList [EFsRead, ECrypto]))
  -- FS-COPY-1. Reads one path AND writes another, so it carries both labels, on
  -- the sha256 precedent directly above. Set.union rather than a choice, for the
  -- same reason: coarsening upward on the join-semilattice is sound, dropping
  -- either label is not. This grants no authority the existing read/write pair
  -- does not already grant, which is the soundness argument for adding it.
  --
  -- Known limitation, and it is the sha256/list asymmetry again: the label set
  -- cannot distinguish an operation that moves ARBITRARY BYTES from one bounded
  -- by the text channel's UTF-8 domain. Sigma_eff names operation occurrence,
  -- not payload shape, so no granularity of EffectLabel expresses it. Recorded.
  | n == "wasi.fs.copy"      = Just (Caps (Set.fromList [EFsRead, EFsWrite]))
  -- FS-STAT-1. Reads the filesystem AND reads the clock, so it carries both
  -- labels, on the sha256 and copy precedent directly above. Set.union rather
  -- than a choice: coarsening upward on the join-semilattice is sound, dropping
  -- either label is not.
  --
  -- ENonDet is the point of the pair. An age changes between two calls with no
  -- filesystem movement, so this is not a pure read. wasi.clock.monotonic was
  -- the sole ENonDet producer before this name; it is now the second.
  --
  -- THIS CLAUSE MUST STAY ABOVE THE `wasi.` FALLTHROUGH below. Under it
  -- wasi.fs.stat reports the lattice top and every transitive caller's
  -- effect_summary goes vacuous. The trap is recorded three times more in this
  -- function; a test pins the negative (NOT Just Unbounded), not the positive.
  | n == "wasi.fs.stat"      = Just (Caps (Set.fromList [EFsRead, ENonDet]))
  | n == "hmac-sha1"        || n == "sha1"             = one ECrypto
  -- wasi.clock.monotonic is the sole ENonDet producer. NOT bottomEff: for a
  -- name in builtinEnv, 'calleeEff' tests knownPure (:489) BEFORE consulting
  -- primEffect, and bottomEff is the identity of joinEffs, so Just bottomEff is
  -- observationally the Nothing case — whose own doc above reads "pure
  -- builtin". A Command-returning operation that yields a different value per
  -- call is not pure, and LLMLL.md §10a makes determinism the condition for a
  -- replayable module.
  --
  -- R-13: 'random-int' shared this clause until it was removed as undeclared.
  -- It never had a builtinEnv type, so no call to it survived 'verify' in any
  -- mode, and this clause classified an effect no reachable program could have.
  -- Spec.hs CP-8 now pins its absence.
  --
  -- PROC-BOUNDARY-1: wasi.proc.args joins the SAME label rather than taking a
  -- seventh, on the wasi.fs.list/EFsRead precedent directly above. ENonDet's
  -- documented class is "ambient nondeterministic read granting no outward
  -- authority", and argv is exactly that: process-supplied input the program
  -- did not choose, conferring no capability on anything downstream. The
  -- catalog stays SIX-wide. Note this clause must stay ABOVE the `wasi.`
  -- fallthrough at :476 or argv would silently report ⊤ and every caller's
  -- effect_summary would go vacuous.
  | n == "wasi.clock.monotonic" || n == "wasi.proc.args" = one ENonDet
  -- ENV-READ-1. Its OWN label rather than a share of ENonDet, and the catalog
  -- widened to seven to carry it; the reasoning is at the EffectLabel
  -- declaration above.
  --
  -- THIS CLAUSE MUST STAY ABOVE THE `wasi.` FALLTHROUGH below. Under it the name
  -- reports the lattice top and every transitive caller's effect_summary goes
  -- vacuous. PROC-BOUNDARY-1 records the same trap for wasi.proc.args, and a
  -- test pins the negative (NOT Just Unbounded) rather than the positive alone.
  | n == "wasi.env.get"                                = one EEnvRead
  -- BYTES-READ-1: its own label (the EffectLabel note above). THIS CLAUSE
  -- MUST STAY ABOVE THE `wasi.` FALLTHROUGH below, for the reason recorded at
  -- wasi.env.get; a test pins the negative (NOT Just Unbounded).
  | n == "wasi.io.stdin-bytes"                         = one EStdin
  | "haskell." `T.isPrefixOf` n                        = Just Unbounded
  | "c." `T.isPrefixOf` n                              = Just Unbounded
  -- wasi.proc.run REACHES THIS LINE BY DESIGN and must keep reaching it.
  --
  -- A bounded label (an "EProc") would be UNSOUND, not merely imprecise.
  -- EffectSummary is a MAY-over-approximation — Bundle B0 was recast from
  -- must-lower-bound to may after an earlier professor round, and 'ownEffects'
  -- joins both arms of every EIf (:452), so the summary over-approximates from
  -- the first conditional in any program. Under may-semantics `Caps {EProc}`
  -- asserts the function MAY spawn and MAY NOT write files; the child process
  -- certainly may. Only ⊤ is a sound over-approximation of "runs an arbitrary
  -- program".
  --
  -- The rule is already in this module: ownEffects maps opaque delegation to ⊤
  -- at :459 (HDelegate/HScaffold). A spawned process is an opaque delegate that
  -- happens to be an OS process rather than an agent. Giving it a label would
  -- carve out the one delegation form that gets a bound, on no stated principle.
  --
  -- ⊤ here is NOT the vacuous-report problem driver-in-llmll-campaign.md:67 and
  -- the CAP-PROC roadmap row describe. That worry reads driver-spec §15.2 as a
  -- claim about the effect summary; §15.2 (targets/driver-spec.txt:517-528) asks
  -- that effects be REACHED ONLY THROUGH A DECLARATION, which is namespace
  -- membership (checkWasiCapability), and never asks this catalog anything.
  --
  -- A test pins primEffect "wasi.proc.run" == Just Unbounded so a later
  -- refinement cannot silently narrow it.
  --
  -- wasi.proc.exec (PROC-ENV-1) reaches this line for the same reason and is
  -- pinned the same way: it runs an arbitrary program, and a ProcSpec bounds
  -- only where that program's handles and environment point.
  | "wasi." `T.isPrefixOf` n                           = Just Unbounded
  | otherwise                                          = Nothing
  where one x = Just (Caps (Set.singleton x))

-- | A function's OWN effects: a walk of its body collecting primitive-call
-- labels, with ⊤ for opaque (delegate/scaffold) holes. Excludes transitive
-- callee effects (added by 'computeEffectSummary' over the call graph).
ownEffects :: Expr -> EffectSummary
ownEffects = go
  where
    go e = case e of
      EApp f args   -> joinEffs (fromMaybe bottomEff (primEffect f) : map go args)
      EPrim _ (PrimSrc FormVar v) _ -> go (EVar v)
      EPrim _ (PrimSrc _ o) args    -> joinEffs (fromMaybe bottomEff (primEffect o) : map go args)
      ELet bs body  -> joinEffs (go body : [go r | (_, _, r) <- bs])
      EIf a b c     -> joinEffs [go a, go b, go c]
      EMatch s arms -> joinEffs (go s : map (go . snd) arms)
      EPair a b     -> joinEff (go a) (go b)
      EAwait a      -> go a
      ELambda _ b   -> go b
      EDo steps     -> joinEffs [go se | DoStep _ se _ <- steps]
      EHole hk      -> if opaque hk then Unbounded else bottomEff
      _             -> bottomEff
    opaque HDelegate{}        = True
    opaque HDelegateAsync{}   = True
    opaque HDelegatePending{} = True
    opaque HScaffold{}        = True
    opaque _                  = False

-- | Per-function authority summary: own effects joined with the transitive
-- closure over the call graph. Least fixpoint on the finite lattice
-- 2^Σ_eff ∪ {⊤} (monotone; terminates). Name-sorted. Informational (header).
computeEffectSummary :: ModuleCache -> [Statement] -> [(Name, EffectSummary)]
computeEffectSummary cache stmts =
  let importedStmts = concatMap meStatements (Map.elems cache)
      allStmts      = stmts ++ importedStmts
      cg            = buildCallGraph allStmts
      ownMap        = Map.fromList [(n, ownEffects b) | (n, b) <- fnBodies allStmts]
      -- Names whose effect is known without further walking: known builtins
      -- (their capability, if any, is already folded into the caller's
      -- ownEffects via primEffect) and declared data constructors (effect-free).
      knownPure = Map.keysSet builtinEnv `Set.union`
        Set.fromList [ cn | STypeDef _ (TSumType ctors) <- allStmts, (cn, _) <- ctors ]
      -- ∅-iff-fully-walked (professor Hazard 1, language-team-settled): a callee
      -- contributes ∅ ONLY if it is a resolved function (local or imported, in
      -- ownMap), a known builtin/constructor, or a recognized primitive (already
      -- counted in ownEffects). Any OTHER applied name is opaque/unresolved — e.g.
      -- a call into a module not in the cache — and joins ⊤, never silently ∅.
      calleeEff m c
        | Just e <- Map.lookup c m  = e
        | c `Set.member` knownPure  = bottomEff
        | Just _ <- primEffect c    = bottomEff
        | otherwise                 = Unbounded
      step m = Map.mapWithKey
        (\n o -> joinEffs (o : [ calleeEff m c
                               | c <- Map.findWithDefault [] n cg ]))
        ownMap
      fixp m = let m' = step m in if m' == m then m else fixp m'
      -- Report only the local module's functions; the imported defs were folded
      -- in solely to resolve cross-module callees during the fixpoint.
      localNames = Set.fromList (map fst (fnBodies stmts))
  in sortOn fst
       [ (n, e) | (n, e) <- Map.toList (fixp ownMap), n `Set.member` localNames ]
  where
    fnBodies = mapMaybe $ \s -> case s of
      SDef      n _ _ _ b   -> Just (n, b)
      SDefShell n _ _ _ b _ _   -> Just (n, b)
      SDefLogic n _ _ _ b   -> Just (n, b)
      SLetrec   n _ _ _ _ b -> Just (n, b)
      -- v0.12.1
      SDefInvariant n _ _ _ b -> Just (n, b)
      _                     -> Nothing

encodeEffectSummary :: [(Name, EffectSummary)] -> Value
encodeEffectSummary xs =
  toJSON [ object ["function" .= n, "effects" .= encodeEff e] | (n, e) <- xs ]

encodeEff :: EffectSummary -> Value
encodeEff Unbounded   = String "unbounded"
encodeEff (Caps s) = toJSON (sort (map effectLabelText (Set.toList s)))

-- | Obligation ID with alpha-normalization (spec §3).
-- F7: Uses cryptohash-sha256.
--
-- OBLIG-D4: the optional SITE names which of several same-channel obligations
-- of one function this is — a hole's name, or a call's argument vector. It
-- enters the hashed fingerprint AND gets its own 12-hex segment, so the id
-- reads @oblig:<fn>:<channel>:<site>:<fingerprint>@ (spec §3.1's 5-segment
-- form). A raw site is never spliced into the id: an argument vector can be
-- long and can contain @:@, which would break the segment structure.
-- 'Nothing' keeps the original 4-segment id AND the original hash input, so
-- contract and termination obligation ids are unchanged.
-- | Render a site discriminator that is not safe to place in an id segment
-- verbatim (too long, or containing a colon) as a stable 12-hex digest.
-- Rev 10: used by the call-pre callers, whose site is an argument vector.
siteDigest :: Text -> Text
siteDigest s = T.pack . concatMap (\b -> let h = showHex b "" in if length h == 1 then '0':h else h)
                      . BS.unpack . BS.take 6 . hash . TE.encodeUtf8 $ s

normalizeForFingerprint :: Name -> [(Name, Type)] -> Maybe Expr -> Text -> Maybe Text -> Text
normalizeForFingerprint fnName params mPost channel mSite =
  let paramSubst = Map.fromList $ zip (map fst params) ["$p" <> T.pack (show i) | i <- [0::Int ..]]
      normPost = fmap (alphaCanonExpr paramSubst) mPost
      input = T.intercalate ":" $
        [fnName, channel] ++ maybe [] (:[]) mSite ++ [maybe "" exprToSExpr normPost]
      hex n = T.pack . concatMap (\b -> let h = showHex b "" in if length h == 1 then '0':h else h)
                      . BS.unpack . BS.take n . hash . TE.encodeUtf8
  in "oblig:" <> fnName <> ":" <> channel <> ":"
       -- Rev 10 (spec S3.1): the segment is rendered by the CALLER, because the
       -- right rendering is per kind. A hole name is short, colon-free and
       -- readable, so it appears verbatim and spec S2.2's sample shape
       -- ("oblig:withdraw:body:?h3:<fingerprint>") renders literally. An
       -- argument vector is long and may contain a colon, which would break the
       -- segment structure, so a call-pre caller passes 'siteDigest' of it.
       <> maybe "" (<> ":") mSite
       <> hex 6 input

-- | Determine obligation status (spec §2.5).
-- F5: Takes weakness-ok suppression set for "deferred" status.
-- VERIFY-RPT-1 (Commit 4): takes the refuted set (body-faithful functions the
-- solver disproved, per verified-contract-refuted-status-proposal §3.2). A
-- refuted function's obligation reports "refuted" — distinct from "open"
-- (un-discharged / unknown) — and refuted takes precedence over every other
-- status: a disproved implementation is neither merely open nor deferrable.
obligationStatus :: Maybe FQVerifyResult -> Name -> ObligationKind -> ConstraintTable
                 -> Set Name -> Set Name -> Text
obligationStatus mFqResult fnName kind table suppressedSet refutedSet
  | fnName `Set.member` refutedSet    = "refuted"
  | fnName `Set.member` suppressedSet = "deferred"
  | Nothing <- mFqResult              = "open"  -- F8: no solver
  | Just FQSafe <- mFqResult          = "discharged"
  | Just (FQUnsafe failedIds) <- mFqResult =
      let fnFailed = any (\cid -> case Map.lookup cid table of
            Just co -> coFunction co == fnName
            Nothing -> False) failedIds
      in if fnFailed then "open" else "discharged"
  | otherwise = "open"

-- | Check if an expression contains any holes.
-- FALLBACK-CENSUS-1: 'hasHole' moved to 'LLMLL.FixpointEmit' (imported whole
-- above) so the emitter's 'FallbackHole' decision and this module's
-- 'hole_bearing' body label read ONE walker. Two copies would drift and the
-- census reads both surfaces.

-- | isQfLia is now imported from ObligationMining (F5: predicate drift fix).

-- ---------------------------------------------------------------------------
-- Phase 3: Branch obligation helpers (OBLIG-3)
-- ---------------------------------------------------------------------------

-- | Extract variable bindings from a pattern (F2: recursive on PConstructor).
patternBindings :: Pattern -> [(Name, Text)]
patternBindings (PVar v)            = [(v, "match-arm")]
patternBindings (PConstructor _ ps) = concatMap patternBindings ps
patternBindings PWildcard           = []
patternBindings (PLiteral _)        = []

-- | Best-effort type recovery for scrutinee (Q1/b2, F6).
-- Handles EVar (param lookup) and EApp (builtinEnv lookup).
inferScrutineeType :: [(Name, Type)] -> Expr -> Maybe Type
inferScrutineeType params (EVar v) = lookup v params
inferScrutineeType _params (EApp fn _args) =
  case Map.lookup fn builtinEnv of
    Just ty -> Just (returnType ty)
    Nothing -> Nothing
inferScrutineeType _ _ = Nothing

-- | Look up a constructor's payload type from a sum type (R1).
lookupConstructorPayload :: AliasMap -> Type -> Name -> Maybe Type
lookupConstructorPayload aliases scrutTy ctorName =
  case resolveType scrutTy of
    TSumType ctors ->
      lookup ctorName ctors >>= id
    TResult okTy errTy
      | ctorName == "Success" -> Just okTy
      | ctorName == "Error"   -> Just errTy
    _ -> Nothing
  where
    resolveType (TCustom n)        = maybe (TCustom n) resolveType (Map.lookup n aliases)
    resolveType (TDependent _ b _) = resolveType b   -- R2: strip refinement
    resolveType t                  = t

-- | Assemble branch obligations from EMatch in hole-bearing functions (F1).
-- Two-pass: takes hole obligations for parent_id linkage.
-- VERIFY-RPT-1 (Commit 4): 'refutedSet' threaded through the branch path
-- because branch obligations (body-post-then/else) of a refuted body-faithful
-- function must report "refuted" too. This path carries no TrustReport, so the
-- set is passed explicitly from 'assembleReport'.
assembleBranchObligations :: [ObligationObj] -> [Statement] -> ConstraintTable
                          -> Maybe FQVerifyResult -> Set Name -> Set Name -> AliasMap
                          -> [ObligationObj]
assembleBranchObligations holeObls stmts table mFqResult suppressed refutedSet aliases =
  concatMap (branchesForHole stmts table mFqResult suppressed refutedSet aliases) holeObls

branchesForHole :: [Statement] -> ConstraintTable -> Maybe FQVerifyResult
                -> Set Name -> Set Name -> AliasMap -> ObligationObj -> [ObligationObj]
branchesForHole stmts table mFqResult suppressed refutedSet aliases parentObl =
  let fnName = ooFunction parentObl
      (mContract, mParams, mBody) = findFunctionInfo fnName stmts
      params = fromMaybe [] mParams
      contract = fromMaybe emptyContract mContract
  in case mBody of
    Nothing -> []
    Just body -> findMatchBranches fnName params contract parentObl
                   table mFqResult suppressed refutedSet aliases body

findMatchBranches :: Name -> [(Name, Type)] -> Contract -> ObligationObj
                  -> ConstraintTable -> Maybe FQVerifyResult -> Set Name -> Set Name
                  -> AliasMap -> Expr -> [ObligationObj]
findMatchBranches fnName params contract parentObl table mFqResult suppressed refutedSet aliases = go
  where
    go (EMatch scrut arms) =
      let scrutTy = inferScrutineeType params scrut
      in concatMap (\(i, (pat, armBody)) ->
        let ctorName = case pat of
              PConstructor c _ -> c
              PVar v           -> v
              PWildcard        -> "_"
              PLiteral _       -> "<lit>"
            binds = patternBindings pat
            typedBinds = case scrutTy of
              Just sty -> map (\(n, src) ->
                let ty = case pat of
                      PConstructor c _ -> maybe "_" typeLabel
                                           (lookupConstructorPayload aliases sty c)
                      _ -> "_"
                in object ["name" .= n, "type" .= (ty :: Text), "source" .= src]) binds
              Nothing -> map (\(n, src) ->
                object ["name" .= n, "type" .= ("_" :: Text), "source" .= src]) binds
            -- OBLIG-BRANCH-PC: this arm's OWN constructor guard, one entry, and
            -- never the parent's accumulated guard set — the arm's refinement
            -- is the thing the branch obligation is about.
            pathEntry = matchArmGuard ctorName (Just (exprToSExpr scrut))
            status = obligationStatus mFqResult fnName BranchObligation table suppressed refutedSet
            backing = deriveBacking table fnName BranchObligation
            -- OBLIG-D4: no site — the arm index is already in the channel, so
            -- sibling arms never collided.
            oblId = normalizeForFingerprint fnName params (contractPost contract)
                      ("branch-" <> T.pack (show i)) Nothing
        in [ObligationObj
              { ooId              = oblId
              , ooOrigin          = ooOrigin parentObl <> "/arms/" <> T.pack (show i)
              , ooKind            = BranchObligation
              , ooBacking         = backing
              , ooStatus          = status
              , ooFunction        = fnName
              , ooTypeChannel     = Nothing
              , ooContractChannel = Nothing
              , ooTrustChannel    = Nothing
              , ooContractedFns       = []
              , ooAvailableFns        = []
              , ooSuggestions         = []
              , ooContractedTruncated = False
              , ooAvailableTruncated  = False
              , ooParentId        = Just (ooId parentObl)
              , ooBranchIndex     = Just i
              , ooConstructor     = Just ctorName
              , ooBindings        = typedBinds
              , ooBranchPath      = [pathEntry]
              -- The enclosing function's post, rendered by the same
              -- 'exprToSExpr' the parent hole obligation's goal uses, so the
              -- branch and its parent cannot state different goals.
              , ooBranchPostGoal  = fmap exprToSExpr (contractPost contract)
              }] ++ go armBody
        ) (zip [0..] arms)
    go (EIf _ t e)       = go t ++ go e
    go (ELet _ body)     = go body
    go (EApp _ args)     = concatMap go args
    go (EPrim _ _ args)      = concatMap go args
    go (EPair a b)       = go a ++ go b
    go (EAwait e)        = go e
    go (ELambda _ b)     = go b
    go (EDo steps)       = concatMap (\(DoStep _ e _) -> go e) steps
    go _                 = []

-- ---------------------------------------------------------------------------
-- Phase 3: Function lists (spec §8)
-- ---------------------------------------------------------------------------

-- | Type-compatibility with Result-unwrapping (F8, R1, C2).
-- TVar overapproximation acceptable for v0.10 (F2): LLMLL builtins
-- have concrete return types in practice. Spec §8.2 zonking deferred to v0.11.
isTypeCompatible :: AliasMap -> Type -> Type -> Bool
isTypeCompatible _      _ (TVar _)                  = True
isTypeCompatible _      (TVar _) _                  = True
-- GENERICS-1: a rigid type parameter is compatible only with itself.
isTypeCompatible _      (TParam a _) (TParam b _)   = a == b
isTypeCompatible _      (TParam _ _) _              = False
isTypeCompatible _      _ (TParam _ _)              = False
isTypeCompatible aliases expected actual@(TResult ok _) =
  typeLabel expected == typeLabel actual
  || isTypeCompatible aliases expected ok
isTypeCompatible aliases expected (TCustom n) =
  case Map.lookup n aliases of
    Just resolved -> isTypeCompatible aliases expected resolved
    Nothing       -> typeLabel expected == typeLabel (TCustom n)
isTypeCompatible aliases (TCustom n) actual =
  case Map.lookup n aliases of
    Just resolved -> isTypeCompatible aliases resolved actual
    Nothing       -> typeLabel (TCustom n) == typeLabel actual
isTypeCompatible aliases expected (TDependent _ base _) =   -- R1
  isTypeCompatible aliases expected base
isTypeCompatible aliases (TDependent _ base _) actual =      -- R1
  isTypeCompatible aliases base actual
isTypeCompatible _ expected actual = typeLabel expected == typeLabel actual

-- | Trust label for function lists (F9, R3).
--
-- TRUST-PRE (Position B, transitive-callee fix): reads the POST-side effective
-- level ('teEffectivePostLevel'), not the historically pre-inclusive
-- 'teEffectiveLevel'. The 'callee_tier' soundness lever (§5 edge 3) leans on the
-- callee's POST — what the consumer actually depends on — not the callee's own
-- precondition (the consumer's call-site obligation, discharged by a SAFE
-- call-pre VC). So a verified-post pre-bearing callee surfaces 'verified' here,
-- which is correct: the consumer inherits the proven post, and the callee's pre
-- is the consumer's own obligation, tracked on the orthogonal caller_obligations
-- axis. The two fields are equal after the convergence in 'enrichEntry', but we
-- key on the post-side one explicitly to name the intended source.
trustLabel :: Map Name TrustEntry -> Name -> Text
trustLabel trustMap name = case Map.lookup name trustMap of
  Just te -> case teEffectivePostLevel te of
    Just (DLVerified _)       -> "verified"
    Just (DLVerifiedLean _)   -> "verified-lean"
    Just DLAsserted           -> "asserted"
    _                         -> "asserted"
  Nothing -> "builtin"

-- ---------------------------------------------------------------------------
-- DEMO-COMP (§3.1, §5 edge 3): consumed_guarantees channel
--
-- Surfaces the shipped v0.9.0 assume-guarantee accounting: for each contracted
-- callee a function calls, the callee's discharged postcondition is consumed as
-- an available hypothesis. This is NOT a TCB assumption (that channel is
-- 'trAssumptions' / 'ctAssumptions') — it is a *consumed guarantee*, sound iff
-- the callee was itself verified. No new verification logic; the discharge
-- already happened in 'CallVC' (FixpointEmit). This is field-surfacing only.
--
-- SOUNDNESS (§5 edge 3, engineer F1): 'callee_tier' is sourced from the
-- callee's actual 'teEffectiveLevel' (never hardcoded "verified"). A recursive
-- callee's tier is already degraded (its own body VC is excluded by design,
-- FixpointEmit), so reading the real tier keeps the channel honest.
-- Additionally, self / SCC self-edges are filtered via 'recursiveNames' — a
-- function must never list its own post as a consumed guarantee.
-- ---------------------------------------------------------------------------

-- | Assemble the 'consumed_guarantees' channel for a single function.
-- Returns one record per contracted-callee call site in the function body.
--
-- For each call '(callee a1 .. an)' where 'callee' is in the ContractEnv and
-- carries a post, the record carries:
--   * the raw 'guarantee' (callee.post, rendered)
--   * the 'instantiated' up-hypothesis post[ai/xi, result/<call-result>]
--     re-derived by pure Expr-level substitution (engineer F5: re-derived, not
--     solver-witnessed — the discharge claim rests on 'callee_tier', not this
--     string)
--   * 'callee_tier' from teEffectiveLevel (soundness lever)
--   * 'status' = "discharged"
assembleConsumedGuarantees
  :: [Statement] -> ContractEnv -> Map Name TrustEntry -> Set Name -> Name -> [Value]
assembleConsumedGuarantees stmts cenv trustMap recNames fnName =
  case [ body | stmt <- stmts
              , Just (nm, _params, _ret, _c, body) <- [normalizeDefStmt stmt]
              , nm == fnName ] of
    []        -> []
    (body:_)  ->
      [ guaranteeRecord callee args post cparams
      | (callee, args) <- collectContractedCalls cenv body
        -- §5 edge 3: a function must never list its OWN post as a consumed
        -- guarantee. Drop direct self-calls, and any self-edge within an SCC.
      , callee /= fnName
      , not (callee `Set.member` recNames && fnName `Set.member` recNames
             && callee == fnName)
      , Just (cparams, ccontract, _cret) <- [Map.lookup callee cenv]
      , Just post <- [contractPost ccontract]
      ]
  where
    guaranteeRecord callee args post cparams =
      let cparamNames = map fst cparams
          -- Re-derive the instantiated up-hypothesis by pure substitution:
          -- callee params → actual arg Exprs, result → <call-result>.
          subst       = Map.fromList (zip cparamNames args)
          instExpr    = substExpr (Map.insert "result" (EVar "<call-result>") subst) post
          -- callee_tier from the callee's actual effective level (§5 edge 3).
          calleeTier  = trustLabel trustMap callee
      in object
           [ "callee"       .= callee
           , "guarantee"    .= exprToSExpr post
           , "instantiated" .= exprToSExpr instExpr
           , "callee_tier"  .= calleeTier
           , "status"       .= ("discharged" :: Text)
           ]

-- | Pure Expr-level capture-free substitution over the QF-LIA / refinement
-- predicate fragment (vars → Exprs). Mirrors 'applySubst' (FixpointEmit) but at
-- the surface-Expr level so the rendered s-expression matches the demo shape
-- '(= <call-result> (+ x x))' rather than the .fq infix form. Only the predicate
-- fragment occurring in contracts is traversed.
substExpr :: Map Name Expr -> Expr -> Expr
substExpr s (EVar v)          = Map.findWithDefault (EVar v) v s
substExpr s (EApp op args)    = EApp op (map (substExpr s) args)
substExpr s (EPrim p sr args) = EPrim p sr (map (substExpr s) args)
substExpr _ e@(ELit _)        = e
substExpr _ e@(EHole _)       = e
substExpr s (EIf c t e)       = EIf (substExpr s c) (substExpr s t) (substExpr s e)
substExpr _ e                 = e

-- | Collect '(callee a1 .. an)' calls to contracted user functions in a body,
-- using the same callee-admissibility predicate as the emitter (in ContractEnv,
-- not a builtin operator). Returns (callee, argExprs) per call site, in
-- left-to-right textual order (so nested 'double (double x)' yields the outer
-- call first, then the inner — matching call-site obligation ordering).
collectContractedCalls :: ContractEnv -> Expr -> [(Name, [Expr])]
collectContractedCalls cenv = go
  where
    isContractedCall fname =
      fname `Map.member` cenv
        && lookupArithOp fname == Nothing
        && lookupPredOp fname == Nothing
        && fname `Set.notMember` spellingsOf calleeArmSkipBuiltins
    go (EApp fname args)
      | isContractedCall fname = (fname, args) : concatMap go args
      | otherwise              = concatMap go args
    go (EPrim _ _ args)            = concatMap go args
    go (EIf c t e)             = go c ++ go t ++ go e
    go (ELet binds body)      = concatMap (\(_, _, e) -> go e) binds ++ go body
    go (EMatch scrut arms)    = go scrut ++ concatMap (go . snd) arms
    go (EPair a b)            = go a ++ go b
    go (EAwait e)             = go e
    go (ELambda _ body)       = go body
    go (EDo steps)            = concatMap (\(DoStep _ e _) -> go e) steps
    go _                       = []

-- | XMOD-SCOPE-BRIEF: imported contracted functions visible to the entry
-- module, each under the name the entry module calls it by — bare when an
-- '(open ...)' admits it (selective filter honored; a same-named local def
-- shadows the import, which then falls back to its qualified name),
-- qualified otherwise. Only EXPORTED names appear (the type checker admits
-- nothing else), so a brief never suggests a call that cannot type-check —
-- note 'meContracts' itself is unfiltered, hence the 'meExports' membership
-- gate here.
importedContractedFns
  :: [Statement] -> ModuleCache -> [(Name, [(Name, Type)], Maybe Type, Contract)]
importedContractedFns stmts cache =
  [ (displayName, ps, mRet, c)
  | (path, menv) <- Map.toList cache
  , (fname, (ps, c, mRet)) <- Map.toList (meContracts menv)
  , contractPre c /= Nothing || contractPost c /= Nothing
  , fname `Map.member` meExports menv
  , let qualified   = T.intercalate "." path <> "." <> fname
        displayName = if openedBare path fname then fname else qualified
  ]
  where
    localNames = Set.fromList
      [ n | s <- stmts, Just (n, _, _, _, _) <- [normalizeDefStmt s] ]
    opens = [ (p, ns) | SOpen p ns <- stmts ]
    openedBare path fname =
      fname `Set.notMember` localNames
        && any (\(p, ns) -> p == path && maybe True (fname `elem`) ns) opens

-- | Assemble function lists with cap-8 and truncation signals (spec §8.2).
-- Ordering: alphabetical (v0.10). Spec §8.2 zonking priority deferred to v0.11 (F8).
-- XMOD-SCOPE-BRIEF: the contracted list is cache-aware — imported exported
-- contracted functions appear after the same-file ones, under their callable
-- names ('importedContractedFns'); empty cache ⇒ unchanged.
-- OBLIG-VOCAB-GATE: the expected type is 'Maybe' — the return-type
-- compatibility gate applies only when the hole's type is KNOWN. Previously
-- an unknown type defaulted to 'TUnit', which silently emptied the lists
-- (every '-> T'-annotated function and every monomorphic-return builtin
-- failed the unit comparison) — "no callable functions" where the truth was
-- "type unknown". Unknown now means the full (still capped) vocabulary.
assembleFunctionLists :: [Statement] -> ModuleCache -> AliasMap -> Map Name TrustEntry -> Maybe Type
                      -> ([Value], Bool, [Value], Bool)
assembleFunctionLists stmts cache aliases trustMap mExpectedTy =
  let cap = 8
      -- DEMO-COMP fallback, kept per clause: an unannotated declaration
      -- (mRet = Nothing — the common case before DEF-RET's optional
      -- '-> RetType', v0.13.1) is gated and displayed as the hole's expected
      -- type when that is known; with BOTH unknown it passes the gate and
      -- displays "?" (matching the checkout brief's 'feReturn' convention).
      retCompatible mRet = case mExpectedTy of
        Nothing         -> True
        Just expectedTy -> isTypeCompatible aliases expectedTy (fromMaybe expectedTy mRet)
      retLabel mRet = case (mRet, mExpectedTy) of
        (Just r,  _)             -> typeLabel r
        (Nothing, Just expectedTy) -> typeLabel expectedTy
        (Nothing, Nothing)       -> "?" :: Text
      -- Contracted: user functions with contracts and compatible return types (C3: + SLetrec)
      allContracted =
        -- DEMO-COMP (§3.2, engineer F2): the contracted-user vocabulary now
        -- carries pre/post/tier/return_type so an agent sees the contract it
        -- must discharge and may assume. pre is null for a pre-free callee
        -- (e.g. double), so a pre-free callee → zero call-site obligations is
        -- legible from the record alone. tier is the function's own
        -- effective-level trust label (verified / contract-checked / asserted).
        [ object [ "name"        .= fname
                 , "params"      .= map (\(n,t) -> [toJSON n, toJSON (typeLabel t)]) ps
                 , "returns"     .= retLabel mRet
                 , "return_type" .= retLabel mRet   -- alias of returns (§3.2)
                 , "status"      .= trustLabel trustMap fname
                 , "pre"         .= fmap exprToSExpr (contractPre c)
                 , "post"        .= fmap exprToSExpr (contractPost c)
                 , "tier"        .= trustLabel trustMap fname ]
        | stmt <- stmts
        , Just (fname, ps, mRet, c, _) <- [normalizeDefStmt stmt]
        , contractPre c /= Nothing || contractPost c /= Nothing
        , retCompatible mRet
        ]
        ++
        -- XMOD-SCOPE-BRIEF: imported exported contracted functions, same
        -- record shape and gating, named as the entry module calls them.
        [ object [ "name"        .= dname
                 , "params"      .= map (\(n,t) -> [toJSON n, toJSON (typeLabel t)]) ps
                 , "returns"     .= retLabel mRet
                 , "return_type" .= retLabel mRet
                 , "status"      .= trustLabel trustMap dname
                 , "pre"         .= fmap exprToSExpr (contractPre c)
                 , "post"        .= fmap exprToSExpr (contractPost c)
                 , "tier"        .= trustLabel trustMap dname ]
        | (dname, ps, mRet, c) <- importedContractedFns stmts cache
        , retCompatible mRet
        ]
      contracted = take cap allContracted
      contractedT = length allContracted > cap
      -- Available: builtins (non-wasi) with compatible return types (C4: params populated)
      builtins = Map.toList builtinEnv
      allAvailable =
        [ object [ "name"    .= bname
                 , "params"  .= builtinParams bty
                 , "returns" .= typeLabel (returnType bty)
                 , "status"  .= ("builtin" :: Text) ]
        | (bname, bty) <- builtins
        , not ("wasi." `T.isPrefixOf` bname)
        , maybe True (\expectedTy -> isTypeCompatible aliases expectedTy (returnType bty)) mExpectedTy
        ]
      available = take cap allAvailable
      availableT = length allAvailable > cap
  in (contracted, contractedT, available, availableT)

-- | Extract parameter types from a function type for builtin display (C4, F4).
builtinParams :: Type -> [[Value]]
builtinParams (TFn argTys _) =
  zipWith (\i t -> [toJSON ("arg" <> T.pack (show i) :: Text), toJSON (typeLabel t)])
          [1::Int ..] argTys
builtinParams _ = []

-- | Extract return type (last arrow result or self).
returnType :: Type -> Type
returnType (TFn _ r) = r
returnType t         = t

-- | Encode a candidate expression as JSON.
encodeCand :: CandidateExpr -> Value
encodeCand c = object
  [ "expr"     .= ceExpr c
  , "verified" .= ceVerified c
  , "kind"     .= ceKind c ]

-- ---------------------------------------------------------------------------
-- Assembly (spec §2.1)
-- ---------------------------------------------------------------------------

-- | Top-level report assembly.
assembleReport :: FilePath -> [Statement] -> ModuleCache -> EmitResult
               -> Maybe FQVerifyResult -> TrustReport -> Text
assembleReport fp stmts cache emitR mFqResult trustRpt =
  let table      = erConstraintTable emitR
      faithful   = erBodyFaithfulFns emitR
      fallback   = erBodyFallback emitR
      tainted    = erOverflowTaintedFns emitR  -- INT-1: per-fn overflow-taint set
      recNames   = recursiveNames stmts
      suppressed = Set.fromList (map fst (trSuppressions trustRpt))
      -- VERIFY-RPT-1 (Commit 4): the refuted set is whatever 'markRefuted'
      -- stamped onto the trust report upstream (Main.hs); empty when no
      -- body-faithful function was disproved.
      refutedSet = trRefutedFns trustRpt
      holeReport = analyzeHoles stmts

      -- OBLIG-HOLE-TYPE: the obligation report's structural hole type
      -- ('analyzeHoles') reads 'unknown' where the checkout brief's sketch
      -- inference has a concrete type — so a filterable hole was emitting the
      -- full OBLIG-VOCAB-GATE vocabulary instead of its typed subset. Run the
      -- same sketch the brief uses (type-check cost, no solver), keyed by the
      -- hole's RFC-6901 pointer (shPointer, same form as holePointer), and
      -- prefer the sketch type below where the structural type is absent.
      sketchTypeMap = Map.fromList
        [ (shPointer h, t)
        | h <- sketchHoles (runSketch GrammarCoreInversion (seedCacheEnv builtinEnv cache) stmts defaultPatterns)
        , Just t <- [inferredTypeLabel (shStatus h)] ]

      -- Assemble hole obligations (XMOD-SCOPE-BRIEF: cache-aware, so the
      -- per-hole contracted-function vocabulary includes imported callables)
      holeObls = assembleHoleObligations stmts cache table mFqResult trustRpt
                   faithful fallback tainted recNames suppressed sketchTypeMap holeReport

      -- Assemble branch obligations from EMatch (F1: two-pass)
      aliases = buildAliasMap stmts
      -- OBLIG-CH: the SAME ContractEnv the emitter verified against
      -- (cacheAwareContractEnv), so a call site the report instantiates is a
      -- call site the solver actually saw.
      cenv    = cacheAwareContractEnv aliases stmts cache
      branchObls = assembleBranchObligations holeObls stmts table
                     mFqResult suppressed refutedSet aliases

      -- Assemble contract/precondition/termination obligations from UNSAFE
      unsafeObls = case mFqResult of
        Just (FQUnsafe failedIds) ->
          assembleConstraintObligations stmts cenv table mFqResult trustRpt
            faithful fallback tainted recNames suppressed failedIds
        _ -> []

      -- DEMO-COMP (§3.3): surface per-call-site precondition obligations on SAFE
      -- too. These are a report-level read of 'call-pre:' constraints already
      -- solved (status "discharged"); the count rises by the contracted-call-site
      -- count (withdraw-twice → 2, quadruple → 0). Suppressed on UNSAFE because
      -- the failing call-pre obligations are already surfaced by 'unsafeObls'
      -- (assembleConstraintObligations classifies "call-pre:" → PreconditionObligation).
      safePreObls = case mFqResult of
        Just FQSafe -> assembleSafePreObligations stmts cenv table mFqResult trustRpt
                         faithful fallback tainted recNames suppressed
        _           -> []

      allObls = holeObls ++ branchObls ++ unsafeObls ++ safePreObls
      summary = ReportSummary
        { rsTotal      = length allObls
        , rsOpen       = length [o | o <- allObls, ooStatus o == "open"]
        , rsDischarged = length [o | o <- allObls, ooStatus o == "discharged"]
        , rsDeferred   = length [o | o <- allObls, ooStatus o == "deferred"]
        , rsAsserted   = length [o | o <- allObls, ooStatus o == "asserted"]
        , rsRefuted    = length [o | o <- allObls, ooStatus o == "refuted"]
        , rsMeasureNotDecreasing = length [o | o <- allObls, ooStatus o == "measure-not-decreasing"]
        }
      report = ObligationReport
        -- VERIFY-RPT-1 (Commit 4): 0.10.0 -> 0.11.0 (additive: "refuted" status
        -- enum value, top-level refuted_fns, summary refuted count).
        -- Bundle B0: 0.11.0 -> 0.12.0 (additive: per-function effect_summary).
        -- DEMO-COMP: 0.12.0 -> 0.12.1 (additive: contracted_functions.{pre,post,
        -- tier,return_type}, SAFE precondition-obligation entries, consumed_guarantees).
        -- REC-DESCENT: 0.12.1 -> 0.12.2 (additive: "measure-not-decreasing"
        -- status value, top-level measure_not_decreasing_fns, summary count).
        -- OBLIG-D4 / OBLIG-CH: 0.12.2 -> 0.12.3 (additive: a site segment in
        -- the id of a hole and of a per-call-site precondition obligation, and
        -- a contract_channel on contract and precondition obligations).
        -- OBLIG-ASSUME-1 / OBLIG-BRANCH-PC: 0.12.3 -> 0.12.4 (additive: a
        -- populated trust_channel.assumptions with kind-tagged rows and
        -- per-conjunct tags, a trust_channel on contract and precondition
        -- obligations, and path_condition + postcondition_goal on a branch
        -- obligation). The 0.12.3 step was taken BEFORE these keys landed, so
        -- it under-declared the shape a consumer sees.
        -- FFI-TRUST-OBLIG-1: 0.12.4 -> 0.12.5 (additive: a fourth
        -- trust_channel.assumptions kind, "ffi-assumption", carrying the
        -- entry's ffi_assumptions rows {origin, package, export}, own and
        -- inherited, after the builtin, inherited and ground-fact rows).
        { orSchemaVersion = "0.12.5"
        , orSourceFile    = T.pack fp
        , orCrossModule   = if Map.null cache then "single-file" else "supported"
        , orObligations   = allObls
        , orSummary       = summary
        , orRefutedFns    = Set.toList refutedSet
        , orMeasureNotDecreasingFns = Set.toList (trMeasureNotDecreasingFns trustRpt)
        , orEffectSummary = computeEffectSummary cache stmts
        }
  in encodeReport report

-- | MINMAX-GUARD-1: the verifier's builtin marking for a hole guard. The
-- verifier marks the body with the params and its contract env as declared
-- names (FixpointEmit.hs:1668); here every top-level function of the module
-- stands in for the contract env, and every binder of the body is added, so a
-- guard is marked only where the whole-body test would mark it.
holeGuardMark :: [Statement] -> [(Name, Type)] -> Expr -> Expr -> Expr
holeGuardMark stmts params body =
  markIntBuiltins (Set.fromList (map fst params ++ topNames) `Set.union` exprBinders body)
  where topNames = [ n | s <- stmts, Just (n, _, _, _, _) <- [normalizeDefStmt s] ]

-- | Assemble hole obligations from HoleReport.
assembleHoleObligations :: [Statement] -> ModuleCache -> ConstraintTable -> Maybe FQVerifyResult
                        -> TrustReport -> [Text] -> [Text] -> [Text] -> Set Name -> Set Name
                        -> Map Text Text -> HoleReport -> [ObligationObj]
assembleHoleObligations stmts cache table mFqResult trustRpt faithful fallback tainted recNames suppressed sketchTypeMap hr =
  mapMaybe (mkHoleObl stmts cache table mFqResult trustRpt faithful fallback tainted recNames suppressed sketchTypeMap)
           (holeEntries hr)

mkHoleObl :: [Statement] -> ModuleCache -> ConstraintTable -> Maybe FQVerifyResult
          -> TrustReport -> [Text] -> [Text] -> [Text] -> Set Name -> Set Name
          -> Map Text Text -> HoleEntry -> Maybe ObligationObj
mkHoleObl stmts cache table mFqResult trustRpt faithful fallback tainted recNames suppressed sketchTypeMap he = do
  fnName <- enclosingFunc (holePointer he) stmts
  let (mContract, mParams, mBody) = findFunctionInfo fnName stmts
      params   = fromMaybe [] mParams
      contract = fromMaybe emptyContract mContract
      status   = obligationStatus mFqResult fnName HoleObligation table suppressed (trRefutedFns trustRpt)
      backing  = deriveBacking table fnName HoleObligation
      -- OBLIG-D4: the hole's own name is its site, so two holes in one
      -- function no longer share an id (spec §2.2's sample id shape).
      oblId    = normalizeForFingerprint fnName params (contractPost contract) "body"
                   (Just (holeName he))

      -- Type channel
      typeCh = TypeChannel
        { tcExpectedType = maybe (Map.findWithDefault "unknown" (holePointer he) sketchTypeMap)
                                 typeLabel (holeInferredType he)
        , tcPolymorphic  = case holeInferredType he of
            Just (TVar _)     -> True
            -- GENERICS-1: a rigid parameter is one fixed (if unknown) type,
            -- not a placeholder the hole may fill at any type.
            Just (TParam _ _) -> False
            _                 -> False
        , tcInScope      = map paramToScope params
        }

      -- Contract channel
      aliases  = buildAliasMap stmts
      sortEnv  = buildSortEnv aliases params
      -- PAIR-GUARD-PROJ-1: a guard sees the pair params, as the verifier's does.
      body0    = fromMaybe (ELit (LitBool True)) mBody
      guards   = collectHoleGuardsWith (holeGuardMark stmts params body0) Map.empty
                   (Map.unions [sortEnv, pairParamSorts aliases params, bytesParamSorts [ pt | pt@(_, t) <- params, isBytesTy aliases t ]]) body0
      -- F7 fix: holeName has "?" prefix, collectHoleGuards emits without
      hName    = T.dropWhile (== '?') (holeName he)
      myGuards = maybe [] snd $ lookup hName [(n, (n, gs)) | (n, gs) <- guards]
      -- LEVER-A3: the enclosing def's return type for the typed classifier
      -- (the array guards need the full signature).
      mRetTy   = case [ r | stmt <- stmts
                          , Just (n, _, r, _, _) <- [normalizeDefStmt stmt]
                          , n == fnName ] of
                   (r:_) -> r
                   []    -> Nothing
      contractCh = ContractChannel
        { ccPreconditions = maybe [] (\e -> [exprToSExpr e]) (contractPre contract)
        , ccPostGoal      = fmap exprToSExpr (contractPost contract)
        , ccPathCondition = take 16 myGuards
        , ccPathTruncated = length myGuards > 16
        , ccContractFrag  = classifyContractFragmentTyped aliases params mRetTy mBody contract
        , ccBodyFrag      = classifyBodyFragment fnName recNames faithful fallback
                              (fromMaybe (EHole (HNamed "")) mBody)
        , ccBodyFaithful  = fnName `elem` faithful
        }

      -- Trust channel
      trustCh = mkTrustChannel trustRpt faithful tainted fnName

      -- Function lists (§8)
      -- XMOD-SCOPE-BRIEF: bare-alias opened imports so a bare imported
      -- callable's tier resolves to its qualified trust entry, not "builtin".
      trustMap = injectOpenedAliases stmts $
                   Map.fromList [(teName e, e) | e <- trEntries trustRpt]
      -- OBLIG-VOCAB-GATE: pass the hole's inferred type as-is — an unknown
      -- type must NOT gate the vocabulary (it used to default to TUnit).
      (contracted, contractedT, available, availableT) =
        assembleFunctionLists stmts cache aliases trustMap (holeInferredType he)

      -- Repair suggestions (OBLIG-4)
      suggestions = case holeInferredType he of
        Just ty | isIntLike aliases ty ->
          map encodeCand (generateCandidates [n | (n, t) <- params, isIntLike aliases t])
        _ -> []

  Just ObligationObj
    { ooId              = oblId
    , ooOrigin          = holePointer he
    , ooKind            = HoleObligation
    , ooBacking         = backing
    , ooStatus          = status
    , ooFunction        = fnName
    , ooTypeChannel     = Just typeCh
    , ooContractChannel = Just contractCh
    , ooTrustChannel    = Just trustCh
    , ooContractedFns       = contracted
    , ooAvailableFns        = available
    , ooSuggestions         = suggestions
    , ooContractedTruncated = contractedT
    , ooAvailableTruncated  = availableT
    , ooParentId        = Nothing
    , ooBranchIndex     = Nothing
    , ooConstructor     = Nothing
    , ooBindings        = []
    , ooBranchPath      = []
    , ooBranchPostGoal  = Nothing
    }

-- | OBLIG-CH: the contract channel of a NON-hole obligation.
--
-- POLARITY. A contract obligation proves the function's OWN post, so the goal
-- is that post. A precondition obligation proves the CALLEE's pre at one call
-- site, so the goal is that pre, instantiated with this call's actual
-- arguments; 'ccPreconditions' stays the CALLER's own pre, which is what the
-- caller may assume while proving it. Getting these two the wrong way round
-- would report the caller's post as the thing a call site must establish.
--
-- The call site is identified by 'coSite' (the alpha-normalized argument
-- vector the emitter recorded), never by position. When the site does not pick
-- out exactly one call — an ANF-hoisted or desugared argument that no longer
-- renders like the source, a callee outside the ContractEnv ("call-pre:map-get"),
-- an absent site from an older run — the goal is 'Nothing'. An UNINSTANTIATED
-- callee pre names the callee's parameters, which do not exist in the caller's
-- scope, so emitting one would point an agent at variables it cannot bind.
--
-- 'ccPathCondition' is empty by decision, not by omission: both of these are
-- whole-body goals with no guard prefix to report. A termination obligation
-- gets no channel at all (spec §2.3 scopes it to origin/backing/status).
constraintContractChannel
  :: [Statement] -> ContractEnv -> [Text] -> [Text] -> Set Name
  -> ObligationKind -> Name -> ClauseTag -> Maybe Text -> Maybe ContractChannel
constraintContractChannel stmts cenv faithful fallback recNames kind fnName clause mSite
  | kind /= ContractObligation && kind /= PreconditionObligation = Nothing
  | otherwise = Just ContractChannel
      { ccPreconditions = maybe [] (\e -> [exprToSExpr e]) (contractPre contract)
      , ccPostGoal      = postGoal
      , ccPathCondition = []
      , ccPathTruncated = False
      , ccContractFrag  = classifyContractFragmentTyped aliases params mRetTy mBody contract
      , ccBodyFrag      = classifyBodyFragment fnName recNames faithful fallback
                            (fromMaybe (EHole (HNamed "")) mBody)
      , ccBodyFaithful  = fnName `elem` faithful
      }
  where
    (mContract, mParams, mBody) = findFunctionInfo fnName stmts
    params   = fromMaybe [] mParams
    contract = fromMaybe emptyContract mContract
    aliases  = buildAliasMap stmts
    mRetTy   = case [ r | stmt <- stmts
                        , Just (n, _, r, _, _) <- [normalizeDefStmt stmt]
                        , n == fnName ] of
                 (r:_) -> r
                 []    -> Nothing
    postGoal
      | kind == ContractObligation = fmap exprToSExpr (contractPost contract)
      | otherwise                  = instantiatedCalleePre
    instantiatedCalleePre = do
      site <- mSite
      body <- mBody
      callee <- callPreSlotOf clause
      (cparams, ccontract, _) <- Map.lookup callee cenv
      pre <- contractPre ccontract
      case [ args | (c, args) <- collectContractedCalls cenv body
                  , c == callee
                  , renderCallSite params args == site ] of
        [args] -> Just (exprToSExpr
                          (substExpr (Map.fromList (zip (map fst cparams) args)) pre))
        _      -> Nothing   -- ambiguous or unmatched: never guess

-- | Assemble contract/precondition/termination obligations from UNSAFE IDs.
assembleConstraintObligations :: [Statement] -> ContractEnv -> ConstraintTable -> Maybe FQVerifyResult
                              -> TrustReport -> [Text] -> [Text] -> [Text] -> Set Name -> Set Name -> [Int]
                              -> [ObligationObj]
assembleConstraintObligations stmts cenv table mFqResult trustRpt faithful fallback tainted recNames suppressed failedIds =
  mapMaybe mkObl failedIds
  where
    mkObl cid = do
      origin <- Map.lookup cid table
      let fnName  = coFunction origin
          clause  = coClause origin
          kind    = classifyClause clause
          baseStatus = obligationStatus mFqResult fnName kind table suppressed (trRefutedFns trustRpt)
          -- REC-DESCENT (v0.14.25): a failed termination obligation of a
          -- measure-not-decreasing function reports "measure-not-decreasing",
          -- distinct from the generic "open" (and from "refuted" — the declared
          -- measure is disproved, not the postcondition). Scoped to the
          -- TerminationObligation so a measure-failed function's OTHER
          -- obligations keep their own status.
          status
            | kind == TerminationObligation
            , Set.member fnName (trMeasureNotDecreasingFns trustRpt) = "measure-not-decreasing"
            -- CLAUSE-WELLDEF-1: a failed definedness obligation of an
            -- ill-defined function. Scoped to the WD clauses, as the
            -- measure case is scoped to termination.
            | isWdClause clause
            , Set.member fnName (trIllDefinedFns trustRpt) = "ill-defined"
            | otherwise = baseStatus
          backing = deriveBacking table fnName kind
          (mContract, mParams, _) = findFunctionInfo fnName stmts
          params  = fromMaybe [] mParams
          oblId   = normalizeForFingerprint fnName params
                      (mContract >>= contractPost) (clauseChannel clause)
                      (fmap siteDigest (coSite origin))
      Just ObligationObj
        { ooId              = oblId
        , ooOrigin          = coJsonPtr origin
        , ooKind            = kind
        , ooBacking         = backing
        , ooStatus          = status
        , ooFunction        = fnName
        , ooTypeChannel     = Nothing
        , ooContractChannel = constraintContractChannel stmts cenv faithful fallback
                                recNames kind fnName clause (coSite origin)
        -- TRUST-CH-HOLE-1: the same two kinds that carry a contract channel
        -- carry a trust channel. A termination obligation gets neither (spec
        -- §2.3 scopes it to origin/backing/status).
        , ooTrustChannel    = if kind == ContractObligation || kind == PreconditionObligation
                              then Just (mkTrustChannel trustRpt faithful tainted fnName)
                              else Nothing
        , ooContractedFns       = []
        , ooAvailableFns        = []
        , ooSuggestions         = []
        , ooContractedTruncated = False
        , ooAvailableTruncated  = False
        , ooParentId        = Nothing
        , ooBranchIndex     = Nothing
        , ooConstructor     = Nothing
        , ooBindings        = []
        , ooBranchPath      = []
        , ooBranchPostGoal  = Nothing
        }

    classifyClause tag = case tag of
      ClauseCallPre _         -> PreconditionObligation
      -- REC-DESCENT: both "decreases" (well-foundedness) and "descent"
      -- (strict-descent) are termination obligations.
      ClauseDecreases         -> TerminationObligation
      ClauseDescent           -> TerminationObligation
      ClausePre               -> ContractObligation
      ClausePost              -> ContractObligation
      ClauseBodyPost _        -> ContractObligation
      ClauseWd _              -> ContractObligation
      ClauseReturnPayload _   -> ContractObligation
      ClausePayloadSub _      -> ContractObligation
      ClausePayloadSubBlind _ -> ContractObligation

    clauseChannel tag = case tag of
      ClauseCallPre _         -> "call-pre"
      ClauseWd _              -> "welldef"   -- CLAUSE-WELLDEF-1
      ClauseDecreases         -> "termination"
      ClauseDescent           -> "termination"
      ClausePre               -> "contract"
      ClausePost              -> "contract"
      ClauseBodyPost _        -> "contract"
      ClauseReturnPayload _   -> "contract"
      ClausePayloadSub _      -> "contract"
      ClausePayloadSubBlind _ -> "contract"

-- | DEMO-COMP (§3.3): assemble per-call-site PreconditionObligation entries on
-- SAFE. A report-level read of the 'call-pre:<callee>' constraints the solver
-- already discharged: one obligation per origin, carrying the call-site
-- 'coJsonPtr' pointer and the callee name. Status is "discharged" (the solver
-- returned SAFE). No new constraint generation — this re-exports existing
-- solved constraints.
assembleSafePreObligations :: [Statement] -> ContractEnv -> ConstraintTable -> Maybe FQVerifyResult
                           -> TrustReport -> [Text] -> [Text] -> [Text] -> Set Name -> Set Name
                           -> [ObligationObj]
assembleSafePreObligations stmts cenv table mFqResult trustRpt faithful fallback tainted recNames suppressed =
  [ mkPreObl origin callee
  | origin <- Map.elems table
  , Just callee <- [callPreSlotOf (coClause origin)]
  ]
  where
    mkPreObl origin callee =
      let fnName  = coFunction origin
          status  = obligationStatus mFqResult fnName PreconditionObligation
                      table suppressed (trRefutedFns trustRpt)
          backing = deriveBacking table fnName PreconditionObligation
          (mContract, mParams, _) = findFunctionInfo fnName stmts
          params  = fromMaybe [] mParams
          oblId   = normalizeForFingerprint fnName params
                      (mContract >>= contractPost) ("call-pre-" <> callee)
                      (fmap siteDigest (coSite origin))
      in ObligationObj
           { ooId              = oblId
           , ooOrigin          = coJsonPtr origin
           , ooKind            = PreconditionObligation
           , ooBacking         = backing
           , ooStatus          = status
           , ooFunction        = fnName
           , ooTypeChannel     = Nothing
           , ooContractChannel = constraintContractChannel stmts cenv faithful fallback
                                   recNames PreconditionObligation fnName
                                   (coClause origin) (coSite origin)
           -- TRUST-CH-HOLE-1: the CALLER's channel ('coFunction origin'), not
           -- the callee's. The caller is the function whose evidence the reader
           -- is judging at this call site.
           , ooTrustChannel    = Just (mkTrustChannel trustRpt faithful tainted fnName)
           , ooContractedFns       = []
           , ooAvailableFns        = []
           , ooSuggestions         = []
           , ooContractedTruncated = False
           , ooAvailableTruncated  = False
           , ooParentId        = Nothing
           , ooBranchIndex     = Nothing
           , ooConstructor     = Nothing
           , ooBindings        = []
           , ooBranchPath      = []
           , ooBranchPostGoal  = Nothing
           }

-- ---------------------------------------------------------------------------
-- Lookup helpers
-- ---------------------------------------------------------------------------

findFunctionInfo :: Name -> [Statement] -> (Maybe Contract, Maybe [(Name, Type)], Maybe Expr)
findFunctionInfo name stmts = case filter (matchesName name) stmts of
  (SDefLogic _ params _mRet contract body : _) -> (Just contract, Just params, Just body)
  (SLetrec _ params _mRet contract _ body : _) -> (Just contract, Just params, Just body)
  -- LT-INV (v0.11)
  (SDef      _ params _mRet contract body : _) -> (Just contract, Just params, Just body)
  (SDefShell _ params _mRet contract body _ _ : _) -> (Just contract, Just params, Just body)
  -- v0.12.1
  (SDefInvariant _ params _mRet contract body : _) -> (Just contract, Just params, Just body)
  _ -> (Nothing, Nothing, Nothing)
  where
    matchesName n (SDefLogic nm _ _ _ _)    = nm == n
    matchesName n (SLetrec nm _ _ _ _ _)    = nm == n
    -- LT-INV (v0.11)
    matchesName n (SDef      nm _ _ _ _)    = nm == n
    matchesName n (SDefShell nm _ _ _ _ _ _)    = nm == n
    -- v0.12.1
    matchesName n (SDefInvariant nm _ _ _ _) = nm == n
    matchesName _ _                         = False

findTrustEntry :: Name -> TrustReport -> Maybe TrustEntry
findTrustEntry name tr = case filter (\e -> teName e == name) (trEntries tr) of
  (e:_) -> Just e
  []    -> Nothing

-- | TRUST-CH-HOLE-1: the trust channel of one obligation (spec §4.3).
--
-- ONE BUILDER for every kind that carries a channel. A hole, a contract and a
-- precondition obligation all answer the same question — what does this
-- function's evidence rest on — so they must answer it the same way. Three
-- copies of the four fields is how a channel comes to say one thing on one kind
-- and another on the next.
--
-- 'fnName' is ALWAYS the function whose evidence the reader is judging. On a
-- precondition obligation that is the CALLER ('coFunction' of the origin), not
-- the callee: the caller is the one whose body has to establish the callee's
-- pre, and it is the caller's assumptions the reader is being asked to accept.
--
-- TRUST-PRE (Position B): the channel's effective tier is the POST-side level —
-- a precondition is the caller's obligation, off this axis.
mkTrustChannel :: TrustReport -> [Text] -> [Text] -> Name -> TrustChannel
mkTrustChannel trustRpt faithful tainted fnName =
  let mTrust = findTrustEntry fnName trustRpt
  in TrustChannel
       { trAssumptions     = maybe [] trustAssumptionRows mTrust
       , trEffectiveLevel  = maybe "asserted" (dlLabel . fromMaybe DLAsserted . teEffectivePostLevel) mTrust
       , trBodyFaithful    = fnName `elem` faithful
       , trOverflowTainted = fnName `elem` tainted
       }

paramToScope :: (Name, Type) -> Value
paramToScope (n, ty) = object ["name" .= n, "type" .= typeLabel ty, "source" .= ("param" :: Text)]

emptyContract :: Contract
emptyContract = Contract Nothing Nothing Nothing Nothing Nothing [] []

-- | OBLIG-1: per-hole contract brief for @llmll checkout@. Shares the exact
-- primitives 'mkHoleObl' uses (enclosingFunc / findFunctionInfo /
-- collectHoleGuards / exprToSExpr) so the checkout path and the obligation
-- report agree by construction. Given the hole's normalized JSON pointer and
-- its name, returns @(precondition, postcondition-goal, path-condition guard
-- texts)@ for the enclosing function. Pure: no constraint emission, no solver.
holeContractBrief :: [Statement] -> Text -> Text -> (Maybe Text, Maybe Text, [Text])
holeContractBrief stmts pointer holeNm =
  case enclosingFunc pointer stmts of
    Nothing -> (Nothing, Nothing, [])
    Just fnName ->
      let (mContract, mParams, mBody) = findFunctionInfo fnName stmts
          contract = fromMaybe emptyContract mContract
          params   = fromMaybe [] mParams
          aliases  = buildAliasMap stmts
          sortEnv  = buildSortEnv aliases params
          body0    = fromMaybe (ELit (LitBool True)) mBody
          guards   = collectHoleGuardsWith (holeGuardMark stmts params body0) Map.empty
                       (Map.unions [sortEnv, pairParamSorts aliases params, bytesParamSorts [ pt | pt@(_, t) <- params, isBytesTy aliases t ]]) body0
          hName    = T.dropWhile (== '?') holeNm
          myGuards = fromMaybe [] (lookup hName guards)
      in ( fmap exprToSExpr (contractPre contract)
         , fmap exprToSExpr (contractPost contract)
         , map peGuard (take 16 myGuards)
         )

-- ---------------------------------------------------------------------------
-- JSON encoding (spec §2.1)
-- ---------------------------------------------------------------------------

encodeReport :: ObligationReport -> Text
encodeReport r = T.pack . map (toEnum . fromEnum) . BL.unpack . encode $ object
  [ "schema_version" .= orSchemaVersion r
  , "source_file"    .= orSourceFile r
  , "cross_module"   .= orCrossModule r
  , "obligations"    .= map encodeObligation (orObligations r)
  , "summary"        .= encodeSummary (orSummary r)
  , "refuted_fns"    .= orRefutedFns r
  , "measure_not_decreasing_fns" .= orMeasureNotDecreasingFns r
  , "effect_summary" .= encodeEffectSummary (orEffectSummary r)
  ]

encodeObligation :: ObligationObj -> Value
encodeObligation o = object $
  [ "id"       .= ooId o
  , "origin"   .= ooOrigin o
  , "kind"     .= kindLabel (ooKind o)
  , "backing"  .= ooBacking o
  , "status"   .= ooStatus o
  , "function" .= ooFunction o
  ] ++ maybe [] (\tc -> ["type_channel" .= encodeTypeCh tc]) (ooTypeChannel o)
    ++ maybe [] (\cc -> ["contract_channel" .= encodeContractCh cc]) (ooContractChannel o)
    ++ maybe [] (\tr -> ["trust_channel" .= encodeTrustCh tr]) (ooTrustChannel o)
    ++ [ "contracted_functions"           .= ooContractedFns o
       , "contracted_functions_truncated" .= ooContractedTruncated o
       , "available_functions"            .= ooAvailableFns o
       , "available_functions_truncated"  .= ooAvailableTruncated o
       , "suggestions"                    .= ooSuggestions o
       ]
    ++ case ooKind o of
         BranchObligation ->
           [ "parent_id"    .= ooParentId o
           , "branch_index" .= ooBranchIndex o
           , "constructor"  .= ooConstructor o
           , "bindings"     .= ooBindings o
           -- OBLIG-BRANCH-PC: spec §6.2's remaining two fields, top-level on
           -- the branch object (it carries no channel). 'path_condition' uses
           -- the same {guard, kind} row shape as the contract channel's.
           , "path_condition"     .= map encodePathEntry (ooBranchPath o)
           , "postcondition_goal" .= ooBranchPostGoal o
           ]
         _ -> []

-- | One {guard, kind} path-condition row. Shared by the contract channel and
-- the branch object so the two cannot shape a path entry differently.
encodePathEntry :: PathEntry -> Value
encodePathEntry pe = object ["guard" .= peGuard pe, "kind" .= peKind pe]

encodeTypeCh :: TypeChannel -> Value
encodeTypeCh tc = object
  [ "expected_type" .= tcExpectedType tc
  , "polymorphic"   .= tcPolymorphic tc
  , "in_scope"      .= tcInScope tc
  ]

encodeContractCh :: ContractChannel -> Value
encodeContractCh cc = object
  [ "preconditions"         .= ccPreconditions cc
  , "postcondition_goal"    .= ccPostGoal cc
  , "path_condition"        .= map encodePathEntry (ccPathCondition cc)
  , "path_truncated"        .= ccPathTruncated cc
  , "contract_fragment"     .= ccContractFrag cc
  , "body_fragment"         .= ccBodyFrag cc
  , "body_faithful_possible" .= ccBodyFaithful cc
  ]

encodeTrustCh :: TrustChannel -> Value
encodeTrustCh tr = object $
  [ "assumptions"     .= trAssumptions tr
  , "effective_level" .= trEffectiveLevel tr
  , "body_faithful"   .= trBodyFaithful tr
  ]
  -- INT-1 (v0.10.8): emit only when True so non-tainted obligations preserve
  -- their pre-v0.10.8 trust-channel JSON byte-identically.
  ++ [ "overflow_tainted" .= True | trOverflowTainted tr ]

encodeSummary :: ReportSummary -> Value
encodeSummary s = object
  [ "total"      .= rsTotal s
  , "open"       .= rsOpen s
  , "discharged" .= rsDischarged s
  , "deferred"   .= rsDeferred s
  , "asserted"   .= rsAsserted s
  , "refuted"    .= rsRefuted s
  , "measure_not_decreasing" .= rsMeasureNotDecreasing s
  ]
