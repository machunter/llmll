-- |
-- Module      : LLMLL.TrustReport
-- Description : v0.3.2: Trust report — transitive trust closure analysis.
--
-- Produces a per-function trust summary showing verification levels and
-- transitive trust dependencies. Used by @llmll verify --trust-report@.
--
-- The core question answered: "Which proven conclusions depend on asserted
-- assumptions upstream?"
module LLMLL.TrustReport
  ( TrustReport(..)
  , TrustEntry(..)
  , genericNotInstantiatedLabel
  , TrustDependency(..)
  , TrustSummary(..)
  , TierProfile(..)
  , OverAnnotationInfo(..)      -- F-001 (adv-spec-weaken-0): module-level over-annotation JSON surface
  , CallerObligation(..)        -- TRUST-PRE (Part 2): per-function caller-obligation axis
  , callerObligationJson        -- TRUST-PRE: shared JSON shape (report + sidecar persistence)
  , AssumedFact(..)             -- RESP-FACT-1: per-function assumed-fact disclosure row (§12)
  , assumedFactJson             -- RESP-FACT-1: its JSON shape
  , markAssumedFacts            -- RESP-FACT-1: per-entry setter
  , markBodyFallback            -- TRUST-CC-1: per-entry body_fallback marker
  , markBuiltinAxioms           -- TRUST-AXIOM: per-entry sealed-builtin axiom setter
  , markInheritedAxioms         -- TRUST-AXIOM: per-entry transitive-callee axiom setter
  , markGroundFacts             -- TRUST-AXIOM family C: per-entry ground-fact-family setter
  , InheritedAxiom(..)          -- TRUST-AXIOM: one inherited row
  , FfiAssumption(..)           -- FFI-TIER1-1 (D9): one Hackage-assumption row
  , markFfiAssumptions          -- FFI-TIER1-1 (D9): the rows, own and inherited
  , inheritedAxiomJson          -- TRUST-AXIOM: its JSON shape
  , builtinAxiomJson            -- TRUST-AXIOM: its JSON shape
  , trustAssumptionRows         -- TRUST-CH-HOLE-1: the entry's assumptions, kind-discriminated
  , OpenSpecRow(..)             -- DISCLOSE-ROW-1: open [SPEC] row a program's surface touches
  , openSpecRows                -- DISCLOSE-ROW-1: derive them from live statements
  , openSpecRowJson             -- DISCLOSE-ROW-1: its JSON shape
  , renderRequiresPredicate     -- TRUST-PRE: s-expr rendering of a 'requires' predicate
  , buildTrustReport
  , buildTrustReportWithCDP   -- LT-CDP (v0.11): variant carrying the CDP map
  , computeDecompMeet         -- Cascade L3(d) (Rev 8): decomposition-trust meet
  , contractVouched           -- Cascade L3(d) (Rev 8): :source vouched predicate
  , formatTrustReport
  , formatTrustReportWith      -- TRUST-REPORT-GATE-1: plus the discarded-record line
  , formatTrustReportJson
  , formatTrustReportJsonWith  -- TRUST-REPORT-GATE-1: plus 'discarded_records'
  , effectiveLevel     -- v0.10: for obligation trust labels (F9)
  , aggregateTiers     -- v0.10.4: fixed-arity tier-count profile (R6d)
  , aggregateTiersPre  -- OBLIG-PBT-3: per-pre-clause tier-count profile
  , aggregateTiersPost -- OBLIG-PBT-3: per-post-clause tier-count profile
  , liveCheckHashes    -- OBLIG-PBT-3: live property-body SHA set
  , downgradeStaleVerifiedSidecar -- ADMIT-VERIFIED: drop body-faithful evidence on hash drift / absence
  , downgradeStaleVerifiedSidecarIn -- HASH-PRE-ASYM: the same, against the module's own KeyEnv
  , checkCacheEvidence           -- TRUST-GAP-KEY-1: every cached module's evidence, checked once at load
  , carryForwardTested            -- TRUST-REPORT-GATE-1: the tested records a SAFE write keeps
  , downgradeContradictedTiers    -- SIDECAR-ADMIT-1: drop a positive tier THIS RUN contradicts
  , positiveTier                  -- SIDECAR-ADMIT-1: the tier class whose backing is a body-faithful VC
  , computeJointHashes -- OBLIG-PBT-5a: joint witness hash detection
  , markJointPostWitness -- OBLIG-PBT-5a: per-entry joint flag setter
  , markRefuted        -- VERIFY-RPT-1: stamp refuted + depends-on-refuted post-solver
  , markMeasureNotDecreasing  -- REC-DESCENT: stamp measure-not-decreasing post-solver
  , markIllDefined            -- CLAUSE-WELLDEF-1: stamp ill-defined post-solver
  , markExactPosts            -- IMAGE-LIB-1: stamp post_exact post-solver (--determinacy)
  , markDescentDischarged  -- REC-DESCENT Phase 3: drop the mark for descent-discharged SCCs
  , markTerminationAssumed -- HEADLINE-TERM-1: the caller closure of the undischarged cycles
  , sidecarDischargedSet   -- TERM-REPORT-PLAIN: persisted discharge for the render-only path
  , uncheckedCallPres      -- SHELL-CALL-PRE-1 Part 1: calls whose callee pre nothing proved
  , collectDeclaredRequires -- AOC-B1: pre-carrying functions, qualified (ProgramGraph.importUncheckedCallPres)
  , entryHeadlineLevel  -- COVERAGE-TIER: the one per-function tier notion (post-side, met + joint-demoted)
  , refutedClosure     -- VERIFY-RPT-1: refuted ∪ transitive callers (strict-core gate)
  , injectOpenedAliases -- XMOD-CG-BRIEF: bare-alias opened imports in any qualified-keyed map
  , trustReportEmitVersion
  , harnessAssumptions  -- EFFECT-RESP: module-level harness residue disclosure
  ) where

import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as T
import Data.Maybe (mapMaybe, catMaybes, maybeToList, isJust)
import Data.List (nub, sortOn, foldl', find)
import Data.Set (Set)
import qualified Data.Set as Set
import Data.Aeson (object, (.=), Value(..))
import qualified Data.Aeson.KeyMap as KM   -- TRUST-CH-HOLE-1: add a key to an already-rendered row
import Data.Aeson.Text (encodeToLazyText)
import qualified Data.Text.Lazy as TL

import LLMLL.Syntax
import LLMLL.Module (mergeCS)
import LLMLL.PBT (canonicalPropBodyHash)
import LLMLL.BuildScope (closureOf, stripModuleQualifiers)  -- XMOD-PBT-STALE-1
import LLMLL.FixpointEmit (augmentContractPost, buildAliasMap, cacheAwareAliasMap, BuiltinAxiom(..), KeyEnv, buildKeyEnv)  -- DEF-RET Unit 2; RESP-FACT-1 merged aliases; TRUST-AXIOM rows
-- REFINED-PARAM-UNCHECKED-1: a refined parameter or payload type is a declared pre ('implicitParamPre').
import LLMLL.FixpointEmit (AliasMap, resolveAllRefinements, payloadArms, renameVar, paramRefinementPieces)
-- RESP-FACT-1 (§12): the disclosure rows come from the same pure analysis the
-- checker and the emitter run, so the three surfaces cannot drift.
import LLMLL.RespFact (analyzeRespFacts, respFactPlanOrEmpty, RespFactPlan(..), AssumedFact(..))
import LLMLL.CDP (CDPResult(..), CDPWarning(..), cdpWarningLabel, overAnnotationRatio, overAnnotationThreshold, DecompQuality(..), UnvouchedMeet(..), cdpQuality, dqMeet, dqLabel, dqNumScore)
import LLMLL.AstEmit (exprToJson)
-- PARTIAL-FNS-GRAPH-1: 'partial_fns' reads the module-qualified graph, the
-- same one 'termination_assumed_fns' reads ('LLMLL.ProgramGraph').
import LLMLL.CallGraph (qualifiedCallGraph, undischargedCycleMembers, extractRefs, unprovedEdges, defMainRefs)
import LLMLL.HoleAnalysis (extractCallsScoped)
import LLMLL.Ffi (FfiEntry(..), ffiEntriesOf, camelName)
import LLMLL.EvidenceKey (evidenceKeys, moduleKeyEnv)  -- HASH-PRE-ASYM

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------

-- | A single function's trust entry in the report.
data TrustEntry = TrustEntry
  { teName           :: Name                  -- ^ Fully-qualified function name
  , tePre            :: Maybe EvidenceRecord
  , tePost           :: Maybe EvidenceRecord
  , teDeps           :: [TrustDependency]     -- ^ Cross-module calls with their trust levels
  , teDrifts         :: [Text]                -- ^ Epistemic drift warnings
  -- v0.8.1b originally: meet(self pre⊓post, transitive deps). TRUST-PRE
  -- (transitive-callee Position B): now the POST-side effective level —
  -- identical to 'teEffectivePostLevel'. The own pre and the transitive callees'
  -- pres are excluded (they live on the 'caller_obligations' axis); a weak callee
  -- POST is still inherited. Consumed by ObligationAssembly's 'callee_tier' lever
  -- and the 'TrustChannel' tier, both of which want the post-side notion.
  , teEffectiveLevel :: Maybe DisplayLevel

  -- OBLIG-PBT-3: per-clause effective levels — each clause meets its own ER
  -- with the transitive-callee effective level. Nothing iff the clause is
  -- absent in the source contract.
  , teEffectivePreLevel  :: Maybe DisplayLevel
  , teEffectivePostLevel :: Maybe DisplayLevel
  -- OBLIG-PBT-5a (v0.10.7): True iff this entry's post-clause evidence is
  -- DLTested AND every witness hash on it is shared with at least one other
  -- subject's evidence record. When set, the scalar tested-count classifiers
  -- ('computeSummary' / 'aggregateTiers' / 'aggregateTiersPost') demote the
  -- entry from DLTested to DLAsserted so multi-subject lifts via
  -- ':subjects [...]' do not produce N scalar credits from one property body.
  -- The underlying ER is left intact for JSON emit; only the scalar
  -- classification changes.
  , teJointPostWitness   :: Bool
  -- TRUST-PRE (Part 2): the per-function caller-obligation axis. Carries the
  -- 'requires' predicate(s) a caller must establish to invoke this function
  -- soundly. An obligation is present iff THIS function declares the pre, OR it
  -- calls a callee whose pre it neither discharges (SAFE call-pre VC) nor lifts
  -- to its own 'requires' (the second disjunct is non-strict-core-only — see
  -- 'computeCallerObligations'). Sourced from the function's own 'csPre'
  -- contract, NOT the caller-side 'erCallPreFns' dual. Always populated when a
  -- 'requires' exists, on every report path; persisted to '.verified.json' (a
  -- static contract property — it cannot go stale like a solver verdict, the
  -- deliberate inverse of the non-persisted 'refuted' axis).
  , teCallerObligations  :: [CallerObligation]
  -- RESP-FACT-1 (§12): the assumed facts this function's verdict rests on, one
  -- row per (tag, builtin, arm), each naming what discharged its premise
  -- (`folded-literal`, or `call-pre:<issuing def>` — follow that def's own
  -- effective-pre line to see whether the premise was proved or asserted).
  -- Populated from the live source by 'markAssumedFacts' on every report path;
  -- empty for every function outside a requesting module. Additive JSON key
  -- 'assumed_facts', no emit-version change (the 'harness_assumptions' precedent).
  , teAssumedFacts       :: [AssumedFact]
  -- TRUST-AXIOM: the sealed-builtin axioms this function's body VC assumed.
  -- One row per builtin occurrence, carrying the post that reached the solver
  -- at ASSUME polarity. No solver discharged it; it rides
  -- 'codegen_semantics_version'. Populated by 'markBuiltinAxioms' post-emit
  -- (the 'markBodyFallback' precedent); empty for every bytes-free and
  -- map-free function. Additive JSON key 'builtin_axioms', no emit-version
  -- change (the 'harness_assumptions' precedent).
  , teBuiltinAxioms      :: [BuiltinAxiom]
  -- TRUST-AXIOM: the sealed-builtin axioms this function INHERITS from its
  -- transitive callees. A caller's run never emits a callee's body VC, so these
  -- come from the callee's persisted sidecar and never from a re-derivation.
  -- Without them a caller reaches 'verified' while its whole post rests on an
  -- axiom named nowhere in its own report, which is the defect TRUST-AXIOM
  -- exists to close, one level up.
  , teInheritedAxioms    :: [InheritedAxiom]
  -- TRUST-AXIOM family C: the ground-fact families this function's constraints
  -- assumed. `bytesLen(b) >= 0` holds because codegen emits a non-negative
  -- length; `0 <= select(b,i) <= 255` holds because codegen emits bytes. Like
  -- the sealed-builtin posts, no obligation discharges either, and both ride
  -- 'codegen_semantics_version'. Populated by 'markGroundFacts' post-emit.
  , teGroundFacts        :: [Name]
  -- FFI-TIER1-1 (D9): the haskell.* interface functions this function's
  -- verdict assumes total and free of hidden effects at the declared type, its
  -- own calls and those it reaches through its callees, in any module. The
  -- trust LEVEL does not change. Populated by 'markFfiAssumptions' on every
  -- report path. Additive JSON key 'ffi_assumptions', only-when-present, no
  -- 'trust_report_version' change (the 'harness_assumptions' precedent).
  , teFfiAssumptions     :: [FfiAssumption]
  -- GENERICS-1 (verification step 8): set on the entry of a generic def-shell
  -- that no root instantiates, to 'genericNotInstantiatedLabel'. Such a
  -- generic gets no evidence of its own: only its copies (f@[T...]) are
  -- verified, and each is its own entry. Additive JSON key 'generic',
  -- only-when-present, no 'trust_report_version' change. Informational: it
  -- feeds no tier and no admission.
  , teGenericNote        :: Maybe Text
  -- IMAGE-LIB-1 (1.13.0): under @verify --trust-report --determinacy@, on an
  -- entry of the module just verified whose post level is verified: whether
  -- the compiler proved the post's determinacy VC (the post admits exactly one
  -- result on every input in the pre domain). Set by 'markExactPosts' after
  -- the solver; 'Nothing' everywhere else. Informational: it feeds no tier,
  -- no admission, no sidecar and no proof artifact.
  , tePostExact          :: Maybe Bool
  } deriving (Show, Eq)

-- | GENERICS-1 (verification step 8): the label of an uninstantiated generic.
genericNotInstantiatedLabel :: Text
genericNotInstantiatedLabel = "unverified (generic, not instantiated)"

-- | FFI-TIER1-1 (D9): one row. 'faOrigin' is the function that calls the
-- Hackage export directly: the entry itself for its own call, or the callee
-- through which the assumption arrives.
data FfiAssumption = FfiAssumption
  { faOrigin  :: Name
  , faPackage :: Text
  , faExport  :: Text
  } deriving (Show, Eq)

-- | TRUST-AXIOM: one inherited sealed-builtin axiom, or one callee whose
-- axiom set was never recorded.
--
-- 'iaBuiltin' is 'Nothing' exactly when the callee's sidecar predates the
-- disclosure. That case is REPORTED rather than skipped: silence there would
-- claim the callee assumes nothing, when the truth is that nobody wrote it
-- down. See 'LLMLL.VerifiedCache.axiomDisclosureVersion'.
data InheritedAxiom = InheritedAxiom
  { iaOrigin  :: Name         -- ^ the callee the axiom came from
  , iaBuiltin :: Maybe Name   -- ^ the sealed builtin; Nothing = unrecorded
  } deriving (Show, Eq)

-- | TRUST-PRE (Part 2): one caller-precondition obligation carried on a
-- function's 'teCallerObligations' axis. 'coObFn' is the function whose
-- precondition must be established (the function itself for a declared pre, or a
-- callee for an escaped transitive obligation); 'coObRequires' is the rendered
-- 'requires' predicate (an s-expr, e.g. @(>= balance amount)@), not a count or
-- a bare name — the caller needs the predicate to discharge it.
data CallerObligation = CallerObligation
  { coObFn       :: Name   -- ^ Function whose precondition must be established
  , coObRequires :: Text   -- ^ Rendered 'requires' predicate (s-expr surface form)
  } deriving (Show, Eq)

-- | A dependency on another function with its trust level.
data TrustDependency = TrustDependency
  { tdName      :: Name                -- ^ Callee function name (qualified)
  , tdPreLevel  :: Maybe DisplayLevel
  , tdPostLevel :: Maybe DisplayLevel
  } deriving (Show, Eq)

-- | The complete trust report.
data TrustReport = TrustReport
  { trEntries          :: [TrustEntry]
  , trSummary          :: TrustSummary
  , trSuppressions     :: [(Name, Text)]  -- ^ v0.6: (function name, reason) from SWeaknessOk
  -- EFFECT-RESP: module-level assumptions the generated HARNESS carries, which
  -- no per-function tier can express. Distinct from 'trSuppressions': those are
  -- keyed to an SWeaknessOk statement on a named function, and this residue is
  -- attached to no function at all. Populated when the module declares a
  -- console def-main. Empty otherwise, so a library's report is unchanged.
  , trHarnessAssumptions :: [Text]
  , trTierProfile      :: TierProfile     -- ^ v0.10.4: fixed-arity tier-count aggregate (R6d)
  -- OBLIG-PBT-3: parallel per-clause tier-count profiles. Exposes the post-side
  -- empirical evidence directly, sidestepping the per-function meet that pins
  -- 'trTierProfile' to DLAsserted on a contracted function with an unproved
  -- pre clause (proposal §9).
  , trTierProfilePre   :: TierProfile
  , trTierProfilePost  :: TierProfile
  -- OBLIG-PBT-3: per-clause downgrade diagnostics (stale pbt_witnesses).
  , trStaleDowngrades  :: [Text]
  -- OBLIG-PBT-5a (v0.10.7): grouped joint-PBT witness map for emit. Each
  -- entry is a (witness hash, [subject names]) pair where the same
  -- canonical-property-body hash appears on the post-clause evidence of two
  -- or more distinct subjects (a ':subjects [f g …]' lift). Empty when no
  -- such sharing exists; surfaced in the trust-report JSON under the
  -- additive 'joint_pbt_witnesses' key (no 'trust_report_version' bump per
  -- the 2026-05-23 critique-triage routing).
  , trJointWitnesses   :: [(Text, [Name])]
  -- LT-CDP (v0.11): per-function discriminative-power measurement. Map from
  -- the function's (possibly qualified) name to its CDP result. The map is
  -- empty when '--cdp' was not requested; downstream consumers detect this
  -- and emit a single 'WarnNotRequested' entry per function so the JSON
  -- shape stays uniform (proposal §5).
  , trCDP              :: Map Name CDPResult
  -- VERIFY-RPT-1 (Commit 4): body-faithful functions whose body VC the solver
  -- reported UNSAFE (refuted). A verify-time-only status (never persisted to
  -- '.verified.json'); the base 'buildTrustReport' leaves it empty and the
  -- post-solver path populates it via 'markRefuted'. Orthogonal to the
  -- 'DisplayLevel' diamond — refutation is negative evidence, off the
  -- evidence-strength axis (verified-contract-refuted-status-proposal §3.2).
  , trRefutedFns       :: Set Name
  -- REC-PARTIAL-MARK (1.5.0): functions in a cyclic call-graph SCC, i.e.
  -- recursive/mutually-recursive functions whose postconditions hold only at
  -- PARTIAL correctness (termination unverified; REC-BODY-VC increment (a),
  -- docs/design/rec-body-vc-proposal.md §(a)). DERIVED at build time from the
  -- live statements (entry + cached modules) via the call-graph SCC — never
  -- persisted to '.verified.json', so it is present on every report path
  -- including a solver-less render (unlike 'trRefutedFns', which is empty
  -- without a solver). Informational only: like 'trRefutedFns' / overflow-taint
  -- it does NOT feed the trust meet, 'DisplayLevel', or admission. Descent
  -- discharge (REC-BODY-VC (c), REC-DESCENT) will later clear a member.
  , trPartialFns       :: Set Name
  -- HEADLINE-TERM-1 (1.7.0): every contracted function whose proof holds only
  -- if a function it reaches terminates, mapped to that function (its "via").
  -- The reflexive caller closure of the undischarged cycle members over the
  -- qualified whole-program graph ('LLMLL.ProgramGraph'), so it covers a
  -- non-recursive caller and a caller in another module, which 'trPartialFns'
  -- does not. Set by 'markTerminationAssumed'; empty until then. Informational
  -- like 'trPartialFns': it does not feed the meet, the level or admission.
  , trTermAssumed      :: Map Name Name
  -- Cascade Refinement L3(d) (Rev 8, docs/design/cascading-refinement-proposal.md
  -- §194-204): per-function decomposition-trust meet over the function's
  -- UNVOUCHED (:source-absent) transitive-callee subtree. Report-only, like
  -- 'trPartialFns' — does NOT feed the trust meet, 'DisplayLevel', or admission
  -- (§194 normative invariant). Empty without '--cdp'; emitted inside the
  -- per-entry 'discriminative_axis' block, never as a tier field.
  , trDecompMeet       :: Map Name UnvouchedMeet
  -- REC-DESCENT (v0.14.25): functions whose declared 'decreases' measure the
  -- solver disproved — a failing well-foundedness (e ≥ 0) or strict-descent
  -- (eᵍ[a] < eᶠ) constraint. DISTINCT from 'trRefutedFns': refuted = the
  -- postcondition is disproved; measure-not-decreasing = the DECLARED measure
  -- does not decrease (the function may still terminate under another measure).
  -- Verify-time only (empty on a solver-less render), populated post-solver by
  -- 'markMeasureNotDecreasing' from the descent/decreases-clause origins.
  , trMeasureNotDecreasingFns :: Set Name
  -- CLAUSE-WELLDEF-1 (1.11.0): functions with a pre or post the program
  -- cannot evaluate in a reachable state (a complete failing @wd-*@
  -- constraint). Orthogonal to the tier, like 'trRefutedFns'; verify-time
  -- only, populated post-solver by 'markIllDefined'.
  , trIllDefinedFns :: Set Name
  -- F-001 (adv-spec-weaken-0): module-level '(spec-entropy :intentional)'
  -- density, mirroring the text-only diagnostic at Main.hs's CDP branch
  -- ('over-annotation-warning', CDP.hs Risk #3). Computed here (pure
  -- function of 'entryStmts', no solver dependency) so every trust-report
  -- JSON emit carries it regardless of which flag (--cdp, --weakness-check,
  -- --strict-verify) triggered the report — previously this ratio was only
  -- ever printed as a stdout line under 'unless json', so no JSON consumer
  -- could observe it. Never persisted to '.verified.json' (verify-time-only,
  -- like 'trRefutedFns').
  , trOverAnnotation   :: OverAnnotationInfo
  -- TRUST-CC-1: per-function body-fallback marker. The cause is one value of
  -- the 'FALLBACK-REASON-CONST-1' closed vocabulary ('renderFallbackCause');
  -- the labels are the 'SHELL-FALLBACK-SILENT-1' closed body-refusal set
  -- ('bodyRefusalLabels'). This reports the state the retired 'contract-checked'
  -- tier was named after: 'verify' ran, the emitter refused THIS body, and the
  -- post is assumed rather than proved. Without it the tier channel merges that
  -- with "assumed, never examined".
  --
  -- It is NOT a 'DisplayLevel'. Like 'termination_unverified' it is derived at
  -- report-build time, never persisted to '.verified.json', invisible to
  -- 'evidenceMeet' / 'evidenceCovers' / 'isSolverBacked' / the effective level /
  -- 'refutedClosure' / '--strict-verified-core' admission, and informational
  -- only. It is also LOCAL, not transitive: a caller of a fallback function does
  -- NOT carry it. 'NC-024' already floors that caller through the meet over its
  -- transitive callees, and body-faithfulness is a property of ONE body, unlike
  -- termination, which is a property of a whole cycle ('NC-034').
  --
  -- Empty unless the emitter ran in the same invocation. A plain
  -- 'verify --trust-report' exits before the emitter, so it shows no marker;
  -- '--strict-verify' and '--proof-artifact' show it. The absence of the marker
  -- therefore never reads as a claim of proof.
  , trBodyFallback     :: Map Name (Text, [Text])
  -- DISCLOSE-ROW-1: the open '[SPEC]' roadmap rows whose surface THIS program
  -- uses. The trust report already discloses assumed facts per function
  -- ('teAssumedFacts', RESP-FACT-1), so the assumed tier is visible; what was
  -- absent is a line saying that a surface the program WRITES is specified and
  -- not yet enforced. A reader learned that from the roadmap table or not at
  -- all.
  --
  -- DERIVED from the live statements, like 'trPartialFns', so it is present on
  -- every report path including a solver-less render. Disclosure only: it
  -- changes no tier, feeds no meet, and gates no admission.
  , trOpenSpecRows     :: [OpenSpecRow]
  -- MODE-CLI-1 (1.9.0): the module declares a @:mode cli@ def-main. That loop
  -- runs until @:done?@ holds and its termination is not checked. DERIVED from
  -- the entry statements, not persisted. Informational only (settlement
  -- amendment 1): it does not feed 'evidenceMeet', the effective level or
  -- strict-core admission. Emitted as @unbounded_entry_loop@ only when true.
  , trUnboundedEntryLoop :: Bool
  } deriving (Show, Eq)

-- | DISCLOSE-ROW-1: one open '[SPEC]' roadmap row a program's surface touches.
--
-- The mapping source is the 'row'-disposition claims in
-- @scripts/norm-claims/registry.json@, which is where the project already
-- records "this normative sentence is answered by an open roadmap row rather
-- than by a fixture". 'NC-031' is the one such claim today.
data OpenSpecRow = OpenSpecRow
  { osrTag        :: Text  -- ^ the roadmap row tag, e.g. @CAP-1-REAL@
  , osrSurface    :: Text  -- ^ the surface the program writes
  , osrDisclosure :: Text  -- ^ what is specified and not enforced
  } deriving (Show, Eq)

-- | F-001 (adv-spec-weaken-0): module-level over-annotation ratio + the
-- fixed threshold it's compared against (CDP proposal §10 Risk #3).
data OverAnnotationInfo = OverAnnotationInfo
  { oaiRatio     :: Double
  , oaiThreshold :: Double
  , oaiFired     :: Bool
  } deriving (Show, Eq)

data TrustSummary = TrustSummary
  { tsVerified :: Int  -- ^ Functions with body-faithful verified evidence
  -- TRUST-CC-1: 'tsContractChecked' was removed. Nothing produced the tier, so
  -- the count was always 0. The JSON key survives as a literal 0 because
  -- docs/llmll-trust-report.schema.json lists 'contract_checked' in the
  -- REQUIRED array of $defs/TrustSummary; dropping the key would make every
  -- report the compiler writes fail its own published schema.
  , tsTested   :: Int  -- ^ Functions with tested (but not solver-backed) clauses
  , tsTestedJoint :: Int  -- ^ OBLIG-PBT-5b: functions whose post is jointly PBT-tested
  , tsAsserted :: Int  -- ^ Functions with asserted clauses
  , tsNone     :: Int  -- ^ Functions with no contracts
  , tsDrifts   :: Int  -- ^ Total epistemic drift warnings
  } deriving (Show, Eq)

-- | v0.10.4 (R6d): Fixed-arity tier-count profile over the trust report.
--
-- Six independent counts of per-function effective tier classifications. Never
-- reduced to a scalar — the harness composes its own Cred(R) predicate over
-- these fields. Component-wise dominance is the only legitimate ordering, and
-- the components are refused a total order. TRUST-CC-1 retired the
-- contract-checked component; the wire key survives as a literal 0 (see
-- 'TrustSummary').
--
-- The 'tpProved' slot is reserved for a future Lean-discharged tier and is
-- zero by construction in the current emit — no DLProved constructor exists.
data TierProfile = TierProfile
  { tpVerified        :: Int
  , tpProved          :: Int
  , tpTested          :: Int
  , tpTestedJoint     :: Int  -- ^ OBLIG-PBT-5b: jointly PBT-tested tier
  , tpAsserted        :: Int
  , tpNoContract      :: Int
  } deriving (Show, Eq)

-- | Version string for the trust-report JSON emit shape.
-- Independent of the source JSON-AST 'expectedSchemaVersion'; the trust report
-- is emit-only and never re-parsed.
--
-- OBLIG-PBT-3 (1.1.0): parallel 'tier_profile_pre' and 'tier_profile_post'
-- emitted alongside the unchanged scalar 'tier_profile'; existing 'tier_profile'
-- consumers ignore the new fields. No source-AST schema delta.
--
-- LT-CDP (v0.11) (1.2.0): per-function 'discriminative_axis' block carrying
-- the contract-discriminative-power score, candidate counts, and the typed
-- warning enumeration per 'contract-discriminative-power-proposal.md' §5.
-- The block is optional in the schema and populated under '--cdp' or with a
-- single 'WarnNotRequested' marker otherwise.
--
-- VERIFY-RPT-1 (1.3.0): additive 'refuted' per-entry flag, top-level
-- 'refuted_fns', and the 'depends-on-refuted' drift kind. No 'DisplayLevel'
-- change, no 'evidenceMeet'/'evidenceCovers' change; existing consumers ignore
-- the new keys (verified-contract-refuted-status-proposal §6).
--
-- TRUST-PRE (1.4.0): additive per-entry 'caller_obligations' axis (the
-- 'requires' predicate a caller must establish) + the co-located
-- 'carries_caller_obligations' boolean. The tier classifier also stops meeting
-- in 'csPre' (Position B, summary-only) so a precondition no longer floors a
-- function's verified tier — but that is a classification fix, not a JSON-shape
-- change. The new keys are additive; existing 1.3.0 consumers ignore them.
-- Unlike 'refuted', the obligation axis is PERSISTED to '.verified.json' (a
-- static contract property, the safety-polarity inverse of the solver verdict).
--
-- REC-PARTIAL-MARK (1.5.0): additive top-level 'partial_fns' list + per-entry
-- 'termination_unverified' flag (only-on-true). Derived from the call-graph SCC,
-- never persisted; existing 1.4.0 consumers ignore the new keys.
-- HEADLINE-TERM-1 (1.7.0): additive top-level 'termination_assumed_fns' (a list
-- of {name, via}) and per-entry 'termination_assumed' (only-on-true): the
-- caller closure of the undischarged cycles, which 'partial_fns' (cycle members
-- only) does not cover. Existing 1.6.0 consumers ignore the new keys.
-- OBLIG-PBT-5b (1.6.0): additive 'tested_joint' count in the summary and each
-- tier profile, and the 'tested-joint' value of 'post_level'/'pre_level' /
-- 'effective_level' labels for a jointly-tested clause (a real 'DLTestedJoint'
-- lattice tier, below 'tested', above 'asserted'). Existing 1.5.0 consumers that
-- ignore 'tested_joint' still see a coherent shape; a joint clause that they
-- previously read as 'asserted' now reads as the distinct 'tested-joint' label.
-- PARTIAL-FNS-GRAPH-1 (1.8.0): no new field. 'partial_fns' and the per-entry
-- 'termination_unverified' flag change VALUE: a cached member is named
-- qualified (@loop.spin@, not @spin@), same-named functions of two modules are
-- no longer one entry, and recursion through a function value is counted.
-- MODE-CLI-1 (1.9.0): additive top-level 'unbounded_entry_loop' (only-on-true),
-- set when the module declares a @:mode cli@ def-main, whose loop runs until
-- @:done?@ holds with no termination check. Derived, never persisted, and it
-- feeds no tier. 'harness_assumptions' gains three @cli harness@ entries for
-- such a module. Existing 1.8.0 consumers ignore the new key.
-- TRUST-REPORT-GATE-1 (1.10.0): additive top-level 'discarded_records', the
-- names of the sidecar records the read check demoted because their evidence
-- key no longer matches the live source. Emitted only when non-empty, and only
-- by 'llmll trust-report' ('formatTrustReportJsonWith').
-- CLAUSE-WELLDEF-1 (1.11.0): additive per-entry 'ill_defined' (only-on-true)
-- and top-level 'ill_defined_fns' (only when non-empty), and the
-- 'body_fallback' cause @clause-welldef-unproved@.
-- BYTES-TABULATE-1 (1.12.0): no new key. A caller's 'dependencies' now names
-- each 'bytes-tabulate' generator, so a closure or effective level a consumer
-- computes from them changes; and the 'body_fallback' cause
-- @tabulate-gen-unverified@.
-- IMAGE-LIB-1 (1.13.0): additive per-entry 'post_exact' (a boolean, present
-- only under @verify --trust-report --determinacy@, on an entry of the
-- verified module whose post level is verified). @true@ means the compiler
-- proved the post's determinacy VC; @false@ means it did not (not exact, not
-- proved, or the run gave no answer). Never persisted.
-- AoC B5 (1.14.0): no new key. A 'builtin_axioms' conjunct may carry the tag
-- @bound@ (a length bound, never an exact length), beside @reflection@ and
-- @lemma@; the text line of a row with a bound part reads @; bound@ inside
-- its brackets.
trustReportEmitVersion :: Text
trustReportEmitVersion = "1.14.0"

-- | EFFECT-RESP: the harness-level residue a console program carries.
--
-- Nothing types the pairing between the command a step returned and the
-- response the harness supplies. If a step returns @(wasi.fs.read p)@ and the
-- harness supplies @RCode 5@, no type error occurs. Two things bound it and
-- both belong in the report rather than in a design document: exhaustive
-- matching is enforced, so the program must handle the arm it did not expect
-- and the mismatch is a value rather than a crash; and the remainder is a trust
-- assumption on the harness, the same category as TRUST-AXIOM.
--
-- Emitted as an additive top-level array and therefore does NOT bump
-- 'trustReportEmitVersion', on the precedent already recorded for
-- 'joint_pbt_witnesses', 'overflow_tainted_fns' and 'over_annotation': readers
-- ignore unknown keys and the JSON shape grows monotonically.
harnessAssumptions :: [Statement] -> [Text]
harnessAssumptions stmts = consoleEntries ++ cliEntries ++ httpGetEntries
  where
    -- HTTP-GET-1 (docs/design/http-get-1-proposal.md section 7). Conditioned
    -- on a CALL, not on the harness mode: a library module that fetches carries
    -- the residue too. The walker below is local, on the hasHole precedent in
    -- this module; CodegenHs.callsName has the same shape, and this module does
    -- not import CodegenHs. Both are total over Expr, so a new constructor is a
    -- -Wincomplete-patterns failure in both places rather than silent drift.
    httpGetEntries
      | any (any (appliesName "wasi.http.get") . bodiesOf) stmts =
          [ "wasi.http.get (HTTP-GET-1): the generated program performs the \
            \transfer with http-client and http-client-tls, pinned by the LTS \
            \resolver. The server certificate is validated against the host's \
            \system store; on macOS that store is loaded by running `security \
            \find-certificate`. Proxy resolution follows the library's \
            \environment default. Status classification (2xx), redirect \
            \following (10) and the 60-second budget are runtime properties \
            \with no type-level enforcement. Assumed, not proved." ]
      | otherwise = []
    bodiesOf s = case s of
      SDefLogic{}     -> [defLogicBody s]
      SDef{}          -> [defBody s]
      SDefShell{}     -> defShellBody s : defShellDecreases s
      SDefInvariant{} -> [defInvariantBody s]
      SLetrec{}       -> [letrecDecreases s, letrecBody s]
      SExpr e         -> [e]
      SDefMain{}      -> catMaybes [ defMainInit s, Just (defMainStep s)
                                   , defMainDone s, defMainOnDone s
                                   , defMainStatus s ]
      _               -> []
    appliesName n = go
      where
        go e = case e of
          EApp f args     -> f == n || any go args
          EPrim _ _ args      -> any go args
          ELit _          -> False
          EVar v          -> v == n
          ELet binds b    -> any (\(_, _, x) -> go x) binds || go b
          EIf c t f       -> go c || go t || go f
          EMatch scr arms -> go scr || any (go . snd) arms
          EPair a b       -> go a || go b
          EHole _         -> False
          EAwait x        -> go x
          ELambda _ b     -> go b
          EDo steps       -> any (\(DoStep _ x _) -> go x) steps
    consoleEntries
      | any isConsoleMain stmts = effectRespEntries "console harness"
      | otherwise = []
    -- MODE-CLI-1: the cli harness performs commands through the same response
    -- channel, so the same three assumptions hold for it. Omitting them would
    -- make a cli report claim less than the harness assumes. The console bytes
    -- are unchanged; only the prefix differs.
    cliEntries
      | any isCliMain stmts = effectRespEntries "cli harness"
      | otherwise = []
    effectRespEntries prefix =
      [ prefix <> " (EFFECT-RESP RC-1..RC-4): the harness supplies one \
        \Response per performed command, and its arm is not typed against the \
        \command the step returned. A program that receives an unexpected arm \
        \takes that arm rather than failing; exhaustive matching is what bounds \
        \the consequence. Assumed, not proved."
      -- Strengthened per the professor's hazard 5. The arms are SHAPE-classes
      -- admitted by shape non-redundancy, not per-command result types, so one
      -- arm can have several unrelated producers. That is the cost of the
      -- admissibility rule that keeps the arm set small, and it makes a
      -- mispaired response more likely to be silently well-typed than the
      -- sentence above alone suggests.
      , prefix <> " (EFFECT-RESP arm set): Response arms are payload \
        \shape-classes, not per-command result types, so a single arm may have \
        \several unrelated producers (RCode carries an HTTP status, a process \
        \exit code, and a clock reading). A response that is well-typed for the \
        \arm is therefore not evidence that it came from the command the step \
        \issued. Closed by CMD-A, which parameterises Command by its result."
      , prefix <> " (EFFECT-RESP RC-4): done? is evaluated on the state a \
        \step produced, and the command that same step returned is NOT \
        \performed. A final effect must be issued from a non-terminating step."
      ]
    isConsoleMain SDefMain{defMainMode = ModeConsole} = True
    isConsoleMain _ = False

-- | MODE-CLI-1: a @:mode cli@ def-main. Its loop has no stdin to exhaust, so
-- it ends only when @:done?@ holds; the report marks it 'trUnboundedEntryLoop'.
isCliMain :: Statement -> Bool
isCliMain SDefMain{defMainMode = ModeCli} = True
isCliMain _ = False

-- ---------------------------------------------------------------------------
-- Report Building
-- ---------------------------------------------------------------------------

-- | Build a trust report from a module cache, entry-point statements,
-- and an optional sidecar ContractStatus map (from .verified.json).
-- For each function with contracts, identifies:
--   1. Its own verification level (from ContractStatus, upgraded by sidecar)
--   2. Which cross-module functions it calls (from the AST)
--   3. Whether those callees have lower trust levels (epistemic drift)
buildTrustReport :: ModuleCache -> [Statement] -> Map Name ContractStatus -> TrustReport
buildTrustReport cache entryStmts sidecar =
  buildTrustReportWithCDP cache entryStmts sidecar Map.empty

-- | LT-CDP (v0.11): variant that threads the per-function CDP result map
-- into the trust report. When the map is empty, the JSON emit substitutes a
-- 'WarnNotRequested' marker per function so consumers see a uniform shape.
buildTrustReportWithCDP
  :: ModuleCache
  -> [Statement]
  -> Map Name ContractStatus
  -> Map Name CDPResult
  -> TrustReport
buildTrustReportWithCDP cache entryStmts sidecar cdpMap =
  let -- OBLIG-PBT-3: read-side validation. Compute the set of live property-body
      -- hashes (local + cached modules); downgrade any sidecar evidence record
      -- whose pbt_witnesses do not intersect the live set. The downgrade is
      -- strict (DLTested → DLAsserted) and surfaces as a diagnostic.
      liveSet            = liveCheckHashes cache entryStmts
      (sidecar', stales) = downgradeStaleSidecar liveSet sidecar
      -- Collect all contract statuses: qualified names from cache + entry module
      (baseCS, importStales) = collectAllContractStatus cache entryStmts
      -- v0.9.0: merge sidecar evidence (verified, contract-checked, etc.)
      -- into the base contract status map. Sidecar upgrades; base defaults remain
      -- if the sidecar is missing a clause.
      mergedCS    = Map.unionWith mergeCS sidecar' baseCS
      -- XMOD-TIER: resolve the entry module's bare calls to opened imports so a
      -- cross-module caller's callee-meet sees the imported verified evidence
      -- (which is keyed qualified in 'mergedCS'). Entry-module-only; never
      -- overwrites a local bare entry. See 'injectOpenedAliases'.
      allCS0      = injectOpenedAliases entryStmts mergedCS
      -- OBLIG-PBT-5b: reclassify joint-only DLTested POST clauses to DLTestedJoint
      -- BEFORE entries and the transitive meet are built, so the joint tier
      -- propagates to callers via 'enrichEntry' / 'evidenceMeet'. Reclassification
      -- preserves 'erPbtWitnesses', so 'computeJointHashes' is unaffected.
      jointHashes = computeJointHashes allCS0
      allCS       = reclassifyJointCS jointHashes allCS0
      -- Collect all exports from cache for type-checking call resolution
      allExports  = collectAllExports cache
      -- Build entries for every function that has contracts
      entryModule = buildModuleEntries "" entryStmts allCS
      cacheEntries = concatMap (\(path, menv) ->
        buildModuleEntries (T.intercalate "." path <> ".") (meStatements menv) allCS
        ) (Map.toList cache)
      allEntries = entryModule ++ cacheEntries
      -- v0.6.3 (BUG-3): build transitive call graph and reachable set
      callGraph = Map.fromList
        [ (teName e, map tdName (teDeps e)) | e <- allEntries ]
      reachable = transitiveClose callGraph
      -- v0.6.3: recompute drifts and effective levels using transitive deps
      enrichedEntries = map (enrichEntry allCS reachable) allEntries
      -- v0.6: collect weakness-ok suppressions
      suppressions = extractSuppressions entryStmts
      -- OBLIG-PBT-5a/5b: joint-witness groups for the additive JSON emit.
      -- ('jointHashes' is computed above, before reclassification.)
      jointGroups  = buildJointWitnessGroups allCS jointHashes
      -- TRUST-PRE (Part 2): rendered 'requires' per (qualified) function name,
      -- from the LIVE source contracts (so the predicate is available on every
      -- report path, independent of the sidecar). Keyed identically to the
      -- entry names ('buildModuleEntries' prefixing).
      declaredReqs = collectDeclaredRequires cache entryStmts
      -- PARTIAL-FNS-GRAPH-1 + SHELL-CALL-PRE-1: one module-qualified graph for
      -- 'partial_fns' and the caller-obligation lookup.
      progGraph    = qualifiedCallGraph cache entryStmts
      jointMarked  = map (markJointPostWitness jointHashes) enrichedEntries
      -- RESP-FACT-1 (§12): per-function assumed-fact rows, entry module only
      -- (the entry-module rule confines every requesting def there). The
      -- checker has already raised every analysis error, so a Left here reads
      -- as "no rows"; entry names are bare, matching 'buildModuleEntries ""'.
      assumedRows  = rpDisclosures (respFactPlanOrEmpty
                       (analyzeRespFacts (cacheAwareAliasMap entryStmts cache) entryStmts))
      markedEntries = markFfiAssumptions cache entryStmts progGraph
                        (markAssumedFacts assumedRows (markCallerObligations progGraph declaredReqs jointMarked))
      -- Compute summary
      summary = computeSummary markedEntries
      -- v0.10.4 (R6d): tier-count profile over the same enriched entries
      tierProfile = aggregateTiers markedEntries
      -- OBLIG-PBT-3: parallel per-clause aggregates (proposal §9)
      tierProfilePre  = aggregateTiersPre  markedEntries
      tierProfilePost = aggregateTiersPost markedEntries
      -- F-001 (adv-spec-weaken-0): entry-module-only scope, matching the
      -- ratio's sole pre-existing call site (Main.hs's CDP branch, which
      -- also passes entry-module 'stmts' only — not cache-module statements).
      oaiRatio'  = overAnnotationRatio entryStmts
      overAnnotation = OverAnnotationInfo
        { oaiRatio     = oaiRatio'
        , oaiThreshold = overAnnotationThreshold
        , oaiFired     = oaiRatio' > overAnnotationThreshold
        }
      -- REC-PARTIAL-MARK: cyclic-SCC members of the WHOLE-PROGRAM call graph
      -- (entry ∪ cached modules), so an imported recursive callee that appears
      -- in the report is marked too. PARTIAL-FNS-GRAPH-1: the graph is the
      -- module-qualified one, so two modules that each define @go@ stay two
      -- nodes and a cached member is named @m.go@, matching its trust entry;
      -- and a function used as a value (@(list-fold xs acc g)@) is an edge.
      -- Nothing is discharged here: 'markDescentDischarged' subtracts later.
      partialFns = undischargedCycleMembers progGraph Set.empty
      -- Cascade L3(d) (Rev 8): vouched (:source-anchored) function names over the
      -- whole program, and the per-function decomposition-trust meet over each
      -- function's unvouched transitive-callee subtree. Pure fold over 'cdpMap';
      -- 'reachable' and 'partialFns' are already computed above.
      vouchedSet = Set.fromList
        [ n | s <- entryStmts ++ concatMap meStatements (Map.elems cache)
            , Just (n, _, _, c, _) <- [normalizeDefStmt s]
            , contractVouched c ]
      decompMeetMap
        | Map.null cdpMap = Map.empty  -- '--cdp'-gated: no meet without CDP scores
        | otherwise = Map.fromList
            [ (teName e, computeDecompMeet reachable vouchedSet cdpMap partialFns (teName e))
            | e <- markedEntries ]
  in TrustReport
       { trEntries         = markedEntries
       , trSummary         = summary
       , trSuppressions    = suppressions
       , trHarnessAssumptions = harnessAssumptions entryStmts
       , trTierProfile     = tierProfile
       , trTierProfilePre  = tierProfilePre
       , trTierProfilePost = tierProfilePost
       , trStaleDowngrades = nub (stales ++ importStales)
       , trJointWitnesses  = jointGroups
       , trCDP             = cdpMap
       , trRefutedFns      = Set.empty  -- VERIFY-RPT-1: populated by markRefuted post-solver
       , trPartialFns      = partialFns  -- REC-PARTIAL-MARK: derived, present on every path
       , trTermAssumed     = Map.empty   -- HEADLINE-TERM-1: populated by markTerminationAssumed
       , trDecompMeet      = decompMeetMap  -- Cascade L3(d) (Rev 8): decomposition-trust meet
       , trMeasureNotDecreasingFns = Set.empty  -- REC-DESCENT: populated by markMeasureNotDecreasing post-solver
       , trIllDefinedFns   = Set.empty  -- CLAUSE-WELLDEF-1: populated by markIllDefined post-solver
       , trOverAnnotation  = overAnnotation
       , trBodyFallback    = Map.empty  -- TRUST-CC-1: populated by markBodyFallback post-emit
       , trOpenSpecRows    = openSpecRows entryStmts  -- DISCLOSE-ROW-1: derived, every path
       , trUnboundedEntryLoop = any isCliMain entryStmts  -- MODE-CLI-1: derived, not persisted
       }

-- | VERIFY-RPT-1 (Commit 4): refusal set for '--strict-verified-core' conjunct
-- (c). Returns the directly-refuted functions together with every function that
-- transitively calls one (depends-on-refuted). The transitive closure is taken
-- because assume-guarantee composition (LLMLL.md §0.1) makes a caller of a
-- refuted callee unsound — its own SAFE VC rests on a disproved assumption.
refutedClosure :: Set Name -> TrustReport -> Set Name
refutedClosure refuted report =
  let callGraph = Map.fromList [ (teName e, map tdName (teDeps e)) | e <- trEntries report ]
      reachable = transitiveClose callGraph
      callers   = Set.fromList
        [ teName e
        | e <- trEntries report
        , not (Set.null (Set.intersection
                           (Map.findWithDefault Set.empty (teName e) reachable)
                           refuted))
        ]
  in Set.union refuted callers

-- | VERIFY-RPT-1 (Commit 4): stamp a solver-derived refuted set onto a report.
-- Sets 'trRefutedFns' (the directly-refuted functions, driving the per-entry
-- 'refuted' flag and top-level 'refuted_fns' at JSON emit) and appends drift
-- lines: a 'refuted' note on each directly-refuted entry and a
-- 'depends-on-refuted' note on each transitive caller. Verify-time only.
markRefuted :: Set Name -> TrustReport -> TrustReport
markRefuted refuted report =
  let closure   = refutedClosure refuted report
      dependsOn = Set.difference closure refuted
      stamp e
        | Set.member (teName e) refuted =
            e { teDrifts = teDrifts e ++
                  ["refuted: body VC disproved by liquid-fixpoint (solver UNSAFE); implementation contradicts its contract"] }
        | Set.member (teName e) dependsOn =
            e { teDrifts = teDrifts e ++
                  ["depends-on-refuted: transitively calls a refuted function; assume-guarantee proof rests on a disproved postcondition"] }
        | otherwise = e
  in report { trEntries    = map stamp (trEntries report)
            , trRefutedFns = refuted
            }

-- | IMAGE-LIB-1 (image-library-proposal Rev 4b, Part D): stamp 'tePostExact'
-- post-solver. The map holds the functions of the module just verified that
-- the run checked for determinacy ('LLMLL.FixpointEmit.exactPostsOf'). Only
-- an entry whose headline level is verified and that is not refuted gets the
-- key; every other entry, including imported ones, keeps 'Nothing'.
markExactPosts :: Map Name Bool -> TrustReport -> TrustReport
markExactPosts exact report = report { trEntries = map stamp (trEntries report) }
  where
    stamp e
      | Just b <- Map.lookup (teName e) exact
      , isVerifiedLevel (entryHeadlineLevel e)
      , not (Set.member (teName e) (trRefutedFns report))
      = e { tePostExact = Just b }
      | otherwise = e
    isVerifiedLevel (Just (DLVerified _)) = True
    isVerifiedLevel _                     = False

-- | IMAGE-LIB-1: the text summary line, @determinacy: N of M verified posts
-- exact@. Present only when some entry carries 'tePostExact', that is under
-- @--determinacy@ with at least one verified post.
determinacyLines :: TrustReport -> [Text]
determinacyLines report =
  case [ b | e <- trEntries report, Just b <- [tePostExact e] ] of
    [] -> []
    bs -> [ "", "determinacy: " <> T.pack (show (length (filter id bs))) <> " of "
              <> T.pack (show (length bs)) <> " verified posts exact" ]

-- | REC-DESCENT (v0.14.25): stamp measure-not-decreasing functions post-solver.
-- Sets 'trMeasureNotDecreasingFns' and adds a per-entry drift note. Distinct
-- from 'markRefuted': this is a measure verdict, not a postcondition refutation,
-- so it does NOT propagate a 'depends-on' closure (a caller of a
-- measure-unfit function is not itself measure-unfit).
markMeasureNotDecreasing :: Set Name -> TrustReport -> TrustReport
markMeasureNotDecreasing mnd report =
  let stamp e
        | Set.member (teName e) mnd =
            e { teDrifts = teDrifts e ++
                  ["measure-not-decreasing: the declared decreases measure was disproved by liquid-fixpoint (solver UNSAFE on a well-foundedness or strict-descent constraint); termination under this measure does not hold"] }
        | otherwise = e
  in report { trEntries                 = map stamp (trEntries report)
            , trMeasureNotDecreasingFns = mnd
            }

-- | CLAUSE-WELLDEF-1: stamp the ill-defined functions post-solver. Sets
-- 'trIllDefinedFns' and adds a per-entry drift note. Like
-- 'markMeasureNotDecreasing' it adds no depends-on closure: a caller of an
-- ill-defined function assumes its post as an asserted one, and the tier
-- closure already gives the caller that level (clause-welldef-proposal.md
-- Rev 3 §4.4, "Callers").
markIllDefined :: Set Name -> TrustReport -> TrustReport
markIllDefined ill report =
  let stamp e
        | Set.member (teName e) ill =
            e { teDrifts = teDrifts e ++
                  ["ill-defined: a partial operation in its pre or post is not defined where the program evaluates the clause (solver UNSAFE on a wd-pre or wd-post constraint); the clause stops the run there"] }
        | otherwise = e
  in report { trEntries       = map stamp (trEntries report)
            , trIllDefinedFns = ill
            }

-- | REC-DESCENT Phase 3: drop the 'termination_unverified' mark for the
-- descent-discharged (total-correctness) functions. Post-solver, like
-- 'markRefuted' / 'markMeasureNotDecreasing' — discharge is a solver fact.
-- A solver-less '--trust-report' render feeds this from the PERSISTED sidecar
-- instead ('sidecarDischargedSet', TERM-REPORT-PLAIN): the render-only path
-- already trusts staleness-gated sidecar evidence for 'verified' posts, and
-- ignoring the same sidecar's 'termination_verified' made it contradict the
-- strict/CDP paths. Subtracts from 'trPartialFns'; the per-entry
-- 'termination_unverified' flag and the top-level 'partial_fns' list are both
-- projected from that set, so both clear.
-- | HEADLINE-TERM-1: stamp the termination-assumed closure (function -> via),
-- restricted to the report's own entries (contracted functions). The caller
-- computes the closure with 'LLMLL.ProgramGraph'; this module cannot import it
-- (ProgramGraph imports TrustReport).
markTerminationAssumed :: Map Name Name -> TrustReport -> TrustReport
markTerminationAssumed closure report =
  let names = Set.fromList (map teName (trEntries report))
  in report { trTermAssumed = Map.restrictKeys closure names }

markDescentDischarged :: Set Name -> TrustReport -> TrustReport
markDescentDischarged discharged report =
  report { trPartialFns = trPartialFns report `Set.difference` discharged }

-- | TRUST-CC-1: stamp the per-function 'body_fallback' marker from THIS run's
-- emit result. Post-emit, like 'markRefuted' is post-solver.
--
-- The caller passes the already-filtered map. Two causes are suppressed at the
-- call site rather than here, because both mean no proof goal was lost and the
-- marker would misdescribe the function:
--
--   * @no-post@      — there is no postcondition, so nothing was to be proved.
--   * @unfilled-hole@ — the body is a scaffold, so nothing is written to prove.
--
-- Both are 'FallbackCause' constructors, so the filter is exact and needs no
-- heuristic. See docs/design/trust-cc-1-proposal.md §7 cases 2 and 3.
markBodyFallback :: Map Name (Text, [Text]) -> TrustReport -> TrustReport
markBodyFallback marks report = report { trBodyFallback = marks }

-- | DISCLOSE-ROW-1: which open '[SPEC]' rows this program's surface touches.
--
-- One clause per 'row'-disposition claim in @scripts/norm-claims/registry.json@.
-- Add a clause here when a claim moves to that disposition, and delete it when
-- the row closes. Keeping the list short is the point: a disclosure the reader
-- cannot act on is noise, so a row appears only when the program WRITES the
-- surface, never merely because the row is open.
openSpecRows :: [Statement] -> [OpenSpecRow]
openSpecRows stmts = concat
  -- ONE row per open [SPEC] row, not one per occurrence of the surface. A
  -- program with six capability-bearing imports has one CAP-1-REAL gap, and
  -- repeating the line six times buries the other rows.
  [ [ OpenSpecRow
        { osrTag        = "CAP-1-REAL"
        , osrSurface    = "capability clause on an import"
        , osrDisclosure =
            "the clause records the intended verb and target and is NOT enforced; \
            \the checked property is namespace declaration, not least authority"
        }
    | any hasCapability stmts ]
  ]
  where
    hasCapability (SImport imp) = isJust (importCapability imp)
    hasCapability _             = False

-- | DISCLOSE-ROW-1: the JSON shape of one open-row disclosure.
openSpecRowJson :: OpenSpecRow -> Value
openSpecRowJson r = object
  [ "row"        .= osrTag r
  , "surface"    .= osrSurface r
  , "disclosure" .= osrDisclosure r
  ]

-- | TERM-REPORT-PLAIN: the functions whose persisted post evidence is
-- descent-discharged ('erTerminationVerified'). The render-only trust-report
-- path feeds this to 'markDescentDischarged' so a sidecar-recorded total
-- verdict survives a solver-less render. Staleness gating is the caller's
-- job — pass the gated sidecar (Main.hs 'entrySidecar'), never a raw reload.
-- 'measure-not-decreasing' has no analog here: it is a same-run solver
-- verdict, never persisted — solver-path-only, exactly like 'refuted'.
sidecarDischargedSet :: Map Name ContractStatus -> Set Name
sidecarDischargedSet =
  Map.keysSet . Map.filter (maybe False erTerminationVerified . csPost)

-- | OBLIG-PBT-3: collect SHA-256 hashes of every live property body across
-- the entry module and the cached module set. Used by 'buildTrustReport' on
-- read to detect property-body drift / deletion and downgrade stale
-- 'DLTested' entries to 'DLAsserted'. Includes 'SDefInterface' law bodies
-- defensively in anticipation of OBLIG-PBT-4's law-lift admission.
liveCheckHashes :: ModuleCache -> [Statement] -> Set Text
liveCheckHashes cache entryStmts =
  let entryHashes = collect entryStmts
      cacheHashes = Set.unions
        [ collect (meStatements menv) | (_, menv) <- Map.toList cache ]
  in Set.union entryHashes cacheHashes
  where
    collect stmts = Set.fromList $
      [ canonicalPropBodyHash (propBody p) | SCheck p <- stmts ]
      ++
      [ canonicalPropBodyHash (propBody p)
      | SDefInterface _ _ laws <- stmts, p <- laws ]

-- | OBLIG-PBT-3: walk every sidecar ContractStatus and downgrade any
-- 'EvidenceRecord' whose 'erPbtWitnesses' is non-empty but disjoint from the
-- live-hash set. Strict: 'DLTested' → 'DLAsserted'; 'DLVerified' records are
-- not produced by PBT writeback and so their witness lists are empty, so they
-- are unaffected. Returns the
-- downgraded map and a per-clause diagnostic list (qualified-name + cached
-- description).
downgradeStaleSidecar :: Set Text -> Map Name ContractStatus -> (Map Name ContractStatus, [Text])
downgradeStaleSidecar liveSet =
  Map.foldlWithKey' step (Map.empty, [])
  where
    step (mAcc, dAcc) name cs =
      let (cs', ds) = downgradeCS name cs
      in (Map.insert name cs' mAcc, dAcc ++ ds)

    downgradeCS name cs =
      let (mPre,  dPre)  = downgradeER name "pre"  (csPre cs)
          (mPost, dPost) = downgradeER name "post" (csPost cs)
      in (cs { csPre = mPre, csPost = mPost }, dPre ++ dPost)

    downgradeER _    _      Nothing   = (Nothing, [])
    downgradeER name clause (Just er) =
      let ws = erPbtWitnesses er
          live = any (\w -> Set.member (pwHash w) liveSet) ws
      in if null ws || live
           then (Just er, [])
           else let descs = T.intercalate ", " (map (\w -> "\"" <> pwDescription w <> "\"") ws)
                    diag  = name <> "." <> clause <> " was previously tested by property "
                          <> descs <> "; no live property body matches the cached hash. "
                          <> "Evidence downgraded to asserted."
                in (Just (er { erDisplayLevel = DLAsserted, erPbtWitnesses = [], erOverflowTainted = False }), [diag])

-- | ADMIT-VERIFIED (Option 2, §3 seam 3): downgrade any persisted body-faithful
-- 'EvidenceRecord' whose 'erVerifiedHash' does not match the hash recomputed
-- from the *live* def @(body, pre, post)@ + semantics tag. Mirrors the PBT
-- 'downgradeStaleSidecar' precedent: 'DLVerified'/'erBodyFaithful' → 'DLAsserted'
-- with the flag cleared.
--
-- The live hash is keyed by bare def name from the supplied statement list.
-- A record is downgraded when EITHER:
--   (a) 'erVerifiedHash' is 'Nothing' — soundness (iv) fail-closed: a
--       pre-ADMIT-VERIFIED sidecar (no hash) is NOT admissible; OR
--   (b) the live def is present and its recomputed hash differs (body or
--       contract drift, or a semantics-tag bump); OR
--   (c) the def name is absent from the live statements (the function the
--       evidence describes no longer exists / was renamed) — fail closed.
--
-- SIDECAR-ADMIT-1 (v0.23.7): the gate is keyed on the TIER CLAIM, not on the
-- 'erBodyFaithful' flag. The prior condition skipped every record whose flag was
-- unset, so a record claiming 'verified' with @body_faithful@ absent was never
-- hash-checked at all: a hand-edited sidecar rendered @post: verified@ and
-- counted toward @verified:@ in the summary. A record that claims no positive
-- tier still passes through untouched, because it makes no claim this guard can
-- check. The downgrade is keyed off the bare name; callers that hold
-- qualified-keyed sidecars should run this over the live module's own statements
-- where the keys are bare (the entry-file warm-path), which is exactly the
-- same-file admission seam.
downgradeStaleVerifiedSidecar
  :: [Statement]                 -- ^ live statements (source of truth for body+contract)
  -> Map Name ContractStatus     -- ^ persisted sidecar evidence (bare-keyed)
  -> (Map Name ContractStatus, [Text])
-- HASH-PRE-ASYM: the single-module form, for a module with no imports and no
-- unannotated return types (the unit tests). Production sites pass the module's
-- own 'KeyEnv' to 'downgradeStaleVerifiedSidecarIn', so the key they check is the
-- key the write side computed.
downgradeStaleVerifiedSidecar stmts sidecar =
  let (m, ds) = downgradeStaleVerifiedSidecarIn Map.empty (buildKeyEnv Map.empty Map.empty stmts) stmts sidecar
  in (m, map snd ds)

-- | HASH-PRE-ASYM: check each persisted record against the evidence key of its
-- live definition ('LLMLL.EvidenceKey'), computed with the module's own
-- 'KeyEnv'. A record that claims termination is checked against the key that
-- folds its recursion group.
--
-- TRUST-REPORT-GATE-1 (§3.5): a 'tested' record is checked too. It is valid only
-- when one of its witnesses carries the live plain key of the record's function
-- ('pwSubjectKey'). A witness with no key (every pre-v0.30.0 record), a key that
-- differs, or a record whose name has no live definition here demotes the record
-- to 'asserted'. The property-body liveness check ('downgradeStaleSidecar',
-- inside 'buildTrustReport') still runs, so a record must pass both.
--
-- Plan Rev 1 amendment A2: a 'tested' record for an IMPORTED subject is keyed
-- qualified (@lib.sq@, 'PBT.buildQualMap') and stamped with the key its own
-- module's 'KeyEnv' gives ('moduleKeyEnv'). A name that is not a definition of
-- this module is resolved through the module cache the same way, so the check
-- compares the key the write side stamped.
--
-- Each diagnostic is paired with the name of the record it demoted, so a render
-- can list the discarded records ('discarded_records').
downgradeStaleVerifiedSidecarIn
  :: ModuleCache
  -> KeyEnv
  -> [Statement]
  -> Map Name ContractStatus
  -> (Map Name ContractStatus, [(Name, Text)])
downgradeStaleVerifiedSidecarIn cache ke stmts =
  Map.foldlWithKey' step (Map.empty, [])
  where
    -- A2: the live plain key of a tested subject, local first, then qualified
    -- through the module that defines it.
    testedLiveKey name = case Map.lookup name liveHashesPlain of
      Just k  -> Just k
      Nothing -> qualifiedPlainKey cache name
    -- DEF-RET Unit 2: the staleness hash covers the return refinement folded into
    -- the effective post (augmentContractPost), so editing a `-> RetType`
    -- annotation (or redefining the alias predicate) invalidates a stale verified
    -- sidecar. Must match the write-side basis (Main provenCS). Recompute is
    -- same-module (alias map in scope), so the augmented hash is reproducible.
    -- Live evidence key per bare def name ('LLMLL.EvidenceKey'): the record's
    -- own text plus everything its proof read. REC-HASH-FORM (b0)'s form tag and
    -- DEF-RET's augmented post are part of it.
    liveHashesPlain, liveHashesTerm :: Map Name Text
    liveHashesPlain = evidenceKeys ke False stmts
    liveHashesTerm  = evidenceKeys ke True stmts

    step (mAcc, dAcc) name cs =
      let (cs', ds) = downgradeCS name cs
      in (Map.insert name cs' mAcc, dAcc ++ ds)

    downgradeCS name cs =
      let (mPre,  dPre)  = downgradeER name "pre"  (csPre cs)
          (mPost, dPost) = downgradeER name "post" (csPost cs)
      in (cs { csPre = mPre, csPost = mPost }, dPre ++ dPost)

    downgradeER _    _      Nothing   = (Nothing, [])
    downgradeER name clause (Just er)
      -- TRUST-REPORT-GATE-1 (§3.5): a tested record needs a witness stamped with
      -- the live key of its function. Fails closed on an absent key.
      | testedTier (erDisplayLevel er) =
          let live   = testedLiveKey name
              keys   = map pwSubjectKey (erPbtWitnesses er)
              valid  = case live of
                         Just lk -> Just lk `elem` keys
                         Nothing -> False
              reason = case live of
                         Nothing -> "no live definition for this name"
                         Just _ | all (== Nothing) keys -> "no subject_key on its witness (pre-v0.30.0 record)"
                                | otherwise             -> "the tested function or its contract changed since the test"
          in if valid
               then (Just er, [])
               else ( Just ((demoteToAsserted er) { erPbtWitnesses = [] })
                    , [ ( name
                        , name <> "." <> clause
                          <> " was tested, but its evidence key no longer matches ("
                          <> reason <> "). Evidence downgraded to asserted." ) ] )
      -- SIDECAR-ADMIT-1: no positive tier claimed, so there is nothing to check.
      | not (positiveTier (erDisplayLevel er)) = (Just er, [])
      -- SIDECAR-ADMIT-1: a positive tier with the body-faithful flag unset is
      -- downgraded UNCONDITIONALLY, and no hash rescues it. 'erVerifiedHash'
      -- attests that the source has not drifted since the record was written; it
      -- never attests that a proof happened. A forged record can carry a correct
      -- hash recomputed from the live body, so admitting on the hash alone would
      -- admit exactly the record this case exists to refuse.
      | not (erBodyFaithful er) =
          ( Just (demoteToAsserted er)
          , [ ( name
              , name <> "." <> clause
                <> " claimed a positive tier with no body-faithful evidence"
                <> " (body_faithful absent or false). Evidence downgraded to asserted." ) ] )
      | otherwise =
          let live = Map.lookup name
                       (if erTerminationVerified er then liveHashesTerm else liveHashesPlain)
              stale = case (erVerifiedHash er, live) of
                        (Nothing, _)          -> True   -- (a) fail closed on absent hash
                        (_, Nothing)          -> True   -- (c) live def gone
                        (Just h, Just lh)     -> h /= lh -- (b) drift
              reason = case (erVerifiedHash er, live) of
                        (Nothing, _) -> "no persisted verified_hash (pre-ADMIT-VERIFIED sidecar)"
                        (_, Nothing) -> "no live definition for this name"
                        _            -> "body or contract drift since verification"
          in if not stale
               then (Just er, [])
               else let diag = name <> "." <> clause
                          <> " carried body-faithful verified evidence but it is stale ("
                          <> reason <> "). Evidence downgraded to asserted."
                    in ( Just (demoteToAsserted er), [(name, diag)] )

-- | Plan Rev 1 amendment A2: the live plain evidence key of a qualified name
-- (@a.b.f@), computed with the 'KeyEnv' of the cached module that defines it
-- ('moduleKeyEnv'), which is the key 'Main.doTest' stamps for an imported
-- subject. 'Nothing' when no cached module defines the name.
qualifiedPlainKey :: ModuleCache -> Name -> Maybe Text
qualifiedPlainKey cache name = case
  [ k | (path, menv) <- Map.toList cache
      , Just bare <- [T.stripPrefix (T.intercalate "." path <> ".") name]
      , Just k <- [Map.lookup bare (evidenceKeys (moduleKeyEnv cache menv) False (meStatements menv))] ] of
    (k : _) -> Just k
    []      -> Nothing

-- | TRUST-REPORT-GATE-1 (§3.5): is this a 'tested' tier, whose backing is a PBT
-- witness? 'tested-joint' is assigned at report time and never saved, but it is
-- checked the same way if a sidecar ever carries it.
testedTier :: DisplayLevel -> Bool
testedTier (DLTested _)      = True
testedTier (DLTestedJoint _) = True
testedTier _                 = False

-- | TRUST-REPORT-GATE-1 (§3.5): the 'tested' records a SAFE write keeps from the
-- sidecar that was on disk before the run. A record is kept when, and only when,
-- it still describes the live function: a witness carries the live evidence key
-- ('downgradeStaleVerifiedSidecarIn') AND a witness's property body is still
-- live ('downgradeStaleSidecar'). Only the post clause is kept, since PBT
-- write-back stamps nothing else; the caller merges the result under this run's
-- solver records with 'mergeCS', which keeps 'verified' over 'tested' and
-- 'tested' over 'asserted'.
carryForwardTested
  :: ModuleCache -> KeyEnv -> [Statement]
  -> Map Name ContractStatus   -- ^ the pre-run sidecar, raw
  -> Map Name ContractStatus
carryForwardTested cache ke stmts raw =
  let (keyed, _) = downgradeStaleVerifiedSidecarIn cache ke stmts raw
      (live, _)  = downgradeStaleSidecar (liveCheckHashes cache stmts) keyed
  in Map.fromList
       [ (n, ContractStatus { csPre = Nothing, csPost = Just er, csAssumptions = [] })
       | (n, cs) <- Map.toList live
       , Just er <- [csPost cs]
       , testedTier (erDisplayLevel er) ]

-- | SIDECAR-ADMIT-1: is this a POSITIVE tier — one whose only legitimate backing
-- is a discharged body-faithful VC, or a kernel-checked Lean proof?
--
-- 'DLTested' and 'DLTestedJoint' are deliberately NOT positive here, even though
-- 'ProofArtifact.isPositiveTier' counts the coarser @TTested@ as positive. Their
-- backing is 'erPbtWitnesses', which 'buildTrustReport' already downgrades on its
-- own terms ('downgradeStaleSidecar'), and no honest PBT record sets
-- 'erBodyFaithful'. Widening this predicate to them would refuse every one.
positiveTier :: DisplayLevel -> Bool
positiveTier (DLVerified _)     = True
positiveTier (DLVerifiedLean _) = True
positiveTier DLAsserted         = False
positiveTier (DLTested _)       = False
positiveTier (DLTestedJoint _)  = False

-- | SIDECAR-ADMIT-1: clear a clause's evidence back to 'DLAsserted'. Shared by
-- both read-side downgrade passes so a demoted record cannot keep a hash or a
-- body-faithful flag that its level no longer justifies.
demoteToAsserted :: EvidenceRecord -> EvidenceRecord
-- HASH-PRE-ASYM: the termination claim goes with the tier. 'sidecarDischargedSet'
-- reads the flag without looking at the tier, so a demoted record that kept it
-- still took its function out of 'partial_fns'.
demoteToAsserted er = er { erDisplayLevel = DLAsserted
                         , erBodyFaithful = False
                         , erVerifiedHash = Nothing
                         , erTerminationVerified = False }

-- | SIDECAR-ADMIT-1 (v0.23.7): downgrade a persisted positive tier that THIS RUN
-- contradicts, and report each one.
--
-- The contradiction is the same one 'ProofArtifact.mkFnRecord' refuses to mint
-- ('PositiveWithFallback'): a positive tier on a function whose body left the
-- body-faithful fragment on this run. The artifact kernel already treats that
-- state as unrepresentable, and this pass gives the trust report the same rule,
-- so the two channels answer one question one way.
--
-- Applied AFTER 'downgradeStaleVerifiedSidecar' and BEFORE 'buildTrustReport'.
-- The ordering is the reason this is a sidecar pass and not a report pass: the
-- summary, the tier profiles and every effective level are computed inside
-- 'buildTrustReport', so downgrading the evidence first means none of them needs
-- recomputing and none can disagree with the per-clause render.
--
-- The marks are 'Main.bodyFallbackMarks', this run's emit result with 'no-post'
-- and 'unfilled-hole' already filtered out (both mean no proof goal was lost).
-- Keys join bare-to-bare on the entry file, exactly as 'markBodyFallback' joins
-- its marks to 'teName'. A key that does not match leaves the record as it
-- stands, which is the pre-SIDECAR-ADMIT-1 behaviour and never a new refusal.
downgradeContradictedTiers
  :: Map Name (Text, [Text])     -- ^ this run's body-fallback marks, by bare name
  -> Map Name ContractStatus     -- ^ persisted sidecar evidence (bare-keyed)
  -> (Map Name ContractStatus, [Text])
downgradeContradictedTiers marks = Map.foldlWithKey' step (Map.empty, [])
  where
    step (mAcc, dAcc) name cs =
      let (cs', ds) = contradictCS name cs
      in (Map.insert name cs' mAcc, dAcc ++ ds)

    contradictCS name cs = case Map.lookup name marks of
      Nothing            -> (cs, [])
      Just (cause, _cxs) ->
        let (mPre,  dPre)  = clause name "pre"  cause (csPre cs)
            (mPost, dPost) = clause name "post" cause (csPost cs)
        in (cs { csPre = mPre, csPost = mPost }, dPre ++ dPost)

    clause _    _      _     Nothing   = (Nothing, [])
    clause name cl     cause (Just er)
      | not (positiveTier (erDisplayLevel er)) = (Just er, [])
      | otherwise =
          ( Just (demoteToAsserted er)
          , [ name <> "." <> cl
              <> " carried a positive tier that this run contradicts: the body left"
              <> " the body-faithful fragment (" <> cause <> "), so no VC discharged"
              <> " the clause. Evidence downgraded to asserted." ] )

-- | v0.6: Extract weakness-ok suppressions from statements.
-- Deduplicates by name (WO-3 idempotence).
extractSuppressions :: [Statement] -> [(Name, Text)]
extractSuppressions stmts = nubBy' [(n, r) | SWeaknessOk n r <- stmts]
  where nubBy' = nub

-- | Collect contract statuses from all cached modules + entry statements.
--
-- XMOD-TIER (soundness): each cached module's persisted 'meContractStatus' (the
-- module's own '.verified.json', merged at load time in 'Module.loadFromFile')
-- carries body-faithful verified evidence that — for an IMPORTED module —
-- upgrades a cross-module caller's callee-meet tier. That evidence is admitted
-- here ONLY if it is hash-valid against the cached module's LIVE def
-- (body,pre,post)+semantics tag: we run 'downgradeStaleVerifiedSidecar' over each
-- cached module's own bare-keyed status against its own statements before
-- qualifying the keys. This applies the SAME staleness discipline the
-- same-file ADMIT-VERIFIED admission uses (Main.hs seam 6): a stale/absent
-- 'erVerifiedHash' on an imported sidecar is demoted to 'asserted' and cannot
-- upgrade a tier. The entry module's own statuses are NOT revalidated here — the
-- entry sidecar's staleness gate already ran upstream (Main.hs:1108) and is
-- passed in via the 'sidecar' argument to 'buildTrustReport'.
-- | TRUST-GAP-KEY-1: apply the read check to every cached module's own
-- evidence, once, where the cache is loaded. The module loader merges each
-- imported module's @.verified.json@ into 'meContractStatus' as written
-- ('Module.loadModule'); it cannot apply the check itself, because this module
-- imports 'LLMLL.Module'. Before this, the type checker seeded
-- 'tcContractStatus' from that raw map, so the cross-module trust-gap warning
-- read a @tested@ record whose @subject_key@ no longer matched as @tested@, and
-- a @(trust f :level tested)@ declaration silenced it. The check only lowers a
-- record, so applying it again (as 'collectAllContractStatus' and
-- 'ProgramGraph' do) lowers nothing more.
--
-- XMOD-PBT-STALE-1: a @tested@ record whose property is gone is lowered here
-- too, but keeps its dead witnesses. No level rests on them; they let
-- 'collectAllContractStatus' find the record again and name it in
-- 'trStaleDowngrades', and that pass clears them.
checkCacheEvidence :: ModuleCache -> ModuleCache
checkCacheEvidence cache = Map.map check cache
  where
    check menv =
      let (keyed, checked, _) = importedEvidence cache menv
      in menv { meContractStatus = Map.intersectionWith keepWitnesses keyed checked }
    keepWitnesses k c = c { csPre = keep (csPre k) (csPre c), csPost = keep (csPost k) (csPost c) }
    keep k c = (\er er' -> er' { erPbtWitnesses = erPbtWitnesses er }) <$> k <*> c

-- | XMOD-PBT-STALE-1: the two read checks of one cached module's records, in
-- the order the entry file's records pass them: the evidence key
-- ('downgradeStaleVerifiedSidecarIn'), then a live property
-- ('downgradeStaleSidecar'). Answers the records after the first check, the
-- records after both, and the diagnostics of the second.
--
-- The live set is the module's OWN checks and laws, because @llmll test@ writes
-- a module's sidecar from that module's properties only; a copy of a deleted
-- property in the importer keeps nothing alive. The bodies are hashed as @llmll
-- test@ hashes them, with @M.f@ rewritten to @f@ ('PBT.assembleTestStatements'),
-- or a live property that names an import qualified would match no witness.
importedEvidence
  :: ModuleCache -> ModuleEnv
  -> (Map Name ContractStatus, Map Name ContractStatus, [Text])
importedEvidence cache menv =
  let stmts           = meStatements menv
      (keyed, _)      = downgradeStaleVerifiedSidecarIn
                          cache (moduleKeyEnv cache menv) stmts (meContractStatus menv)
      paths           = Map.keysSet (closureOf stmts cache)
      live            = liveCheckHashes Map.empty (stripModuleQualifiers paths stmts)
      (checked, gone) = downgradeStaleSidecar live keyed
  in (keyed, checked, gone)

-- | The statuses, and the diagnostics of the imported records dropped because
-- their property is gone, under the qualified name.
collectAllContractStatus :: ModuleCache -> [Statement] -> (Map Name ContractStatus, [Text])
collectAllContractStatus cache entryStmts =
  let (cacheCS, stales) = Map.foldlWithKey' (\(acc, ds) path menv ->
        let prefix = T.intercalate "." path <> "."
            -- XMOD-TIER: hash-validate this cached module's verified evidence
            -- against its OWN live statements before it can upgrade a tier.
            (_, checked, gone) = importedEvidence cache menv
            qualified = Map.mapKeys (prefix <>) checked
        in (Map.union qualified acc, ds ++ map (prefix <>) gone)) (Map.empty, []) cache
      entryCS = Map.fromList $ mapMaybe extractCS entryStmts
  in (Map.union entryCS cacheCS, stales)
  where
    extractCS (SDefLogic name _ mRet c _)  = mkCS name mRet c
    extractCS (SLetrec name _ mRet c _ _)  = mkCS name mRet c
    -- LT-INV (v0.11)
    extractCS (SDef      name _ mRet c _)  = mkCS name mRet c
    extractCS (SDefShell name _ mRet c _ _ _)  = mkCS name mRet c
    extractCS _                            = Nothing
    -- DEF-RET Unit 2: fold the return refinement into the effective post so a
    -- bare `-> RetType` function (no explicit `post`) gets a csPost slot for the
    -- sidecar's verified evidence to surface. Matches the write-side basis.
    am = buildAliasMap entryStmts
    -- BUG-4 (v0.14.3): mkER now takes the clause's :source provenance
    -- (contractPreSource / contractPostSource) and threads it into
    -- erSource, instead of hard-coding Nothing on every path. The parser
    -- (ParserJSON.hs) already reads pre_source/post_source into Contract,
    -- and the trust-report formatter (formatEntry, the JSON emitter) was
    -- already correctly wired to display erSource when present — this was
    -- the one missing link, present since a v0.11-era commit (3391713),
    -- that silently dropped it before it ever reached either. augmentContractPost
    -- only ever record-updates `contractPost`, so `contractPostSource cAug`
    -- always equals `contractPostSource c` (the return-refinement synthesis
    -- carries no citation of its own to merge in).
    -- SRC-CONJ-1: mkER also threads the per-conjunct sources
    -- (contractPreClauses / contractPostClauses projected to pcSource) into
    -- erSources; empty on 0-or-1-clause sides. augmentContractPost never
    -- touches the clause lists (parse-time-only invariant), so the post list
    -- read off cAug equals the authored one.
    mkCS name mRet c =
      let cAug = augmentContractPost am mRet c
      in if contractPre c /= Nothing || contractPost cAug /= Nothing
           then Just (name, ContractStatus
                  { csPre  = fmap (mkER (contractPreSource c) (map pcSource (contractPreClauses c))) (contractPre c)
                  , csPost = fmap (mkER (contractPostSource cAug) (map pcSource (contractPostClauses cAug))) (contractPost cAug)
                  , csAssumptions = []
                  })
           else Nothing
    -- LT-PPR (v0.11): populate predicate fields when clause is a
    -- predicate-carrying ?proof-required hole; otherwise use defaults.
    mkER :: Maybe Text -> [Maybe Text] -> Expr -> EvidenceRecord
    mkER src srcs (EHole (HProofRequired _ (Just pred))) =
      EvidenceRecord DLAsserted False src [] False
        (Just "runtime")
        (Just (TL.toStrict (encodeToLazyText (exprToJson pred))))
        True
        Nothing
        False
        srcs
    mkER src srcs _ = EvidenceRecord DLAsserted False src [] False Nothing Nothing False Nothing False srcs

-- | XMOD-TIER: inject bare-name aliases into the contract-status map for every
-- name brought into scope by an @(open M)@ in the entry module, mirroring the
-- type-checker's SOpen handling (TypeCheck.hs:893-931, ADMIT-VERIFIED seam 5).
--
-- The entry module calls an opened import by its BARE name (e.g. @(withdraw …)@),
-- but 'collectAllContractStatus' keys the imported function's verified evidence
-- under its QUALIFIED name (@core.withdraw@). 'extractCalls' yields the bare
-- name, so 'mkEntry'/'enrichEntry' look it up bare and miss the qualified
-- verified record — the imported callee dependency is silently dropped, and the
-- caller's post-side callee meet never inherits the verified post. We resolve
-- this here ONLY for the entry module (the sole place bare calls to opened
-- imports occur), keyed off the entry module's own @(open …)@ declarations, with
-- the SAME discipline as the type-checker:
--   * a bare alias is added only when a matching qualified key exists in 'allCS';
--   * the selective @(open M (f g))@ name filter is honored;
--   * an existing BARE entry (the entry module's own local def of the same name)
--     is never overwritten — local evidence shadows the import, matching SOpen.
-- Cache modules are unaffected (they resolve their own deps by their own keys),
-- so the same-module / single-file / no-open paths are byte-identical.
--
-- Polymorphic in the value (pure key manipulation), so the same discipline
-- serves any qualified-keyed per-function map — the contract-status map here
-- and the checkout brief's trust-entry map (XMOD-CG-BRIEF 'callee_tier').
injectOpenedAliases :: [Statement] -> Map Name a -> Map Name a
injectOpenedAliases entryStmts allCS =
  foldl' addOpen allCS [ (openPath, mNames) | SOpen openPath mNames <- entryStmts ]
  where
    addOpen acc (openPath, mNames) =
      let prefix     = T.intercalate "." openPath <> "."
          qualifying = Map.filterWithKey (\k _ -> prefix `T.isPrefixOf` k) acc
          bareCS     = Map.mapKeys (T.drop (T.length prefix)) qualifying
          filtered   = case mNames of
            Nothing -> bareCS
            Just ns -> Map.filterWithKey (\k _ -> k `elem` ns) bareCS
      -- 'insertWith (\_new old -> old)' keeps an existing bare (local) entry —
      -- the local def shadows the import, identical to the SOpen shadow direction.
      in Map.foldlWithKey' (\m k cs -> Map.insertWith (\_new old -> old) k cs m)
                           acc filtered

-- | SHELL-CALL-PRE-1 Part 1: the (caller, callee) pairs where an entry-module
-- function WITHOUT a body VC calls, or passes as a value, a callee that
-- declares a pre, a refined parameter type or a refined payload
-- (REFINED-PARAM-UNCHECKED-1: 'collectDeclaredRequires'), or a sized bytes[n]
-- parameter (LAMBDA-BYTES-LEN-1). Call-site pre
-- obligations come only from a built body VC
-- ('FixpointEmit.collectCallPreObligations'), so nothing proved the callee's
-- pre at these sites; the runtime assertion is the only check. 'faithful' is
-- the emitter's body-faithful list.
--
-- AOC-B1 (SELFCALL-HEADLINE-1): a self-edge is listed like any other. A
-- body-faithful caller's direct self-call is checked by its body VC and is not
-- in 'unprovedEdges', so it stays out; a self-reference in a lambda or as a
-- value, or any self-call from a caller with no body VC, is listed.
-- AOC-B1 (MAIN-CALLPRE-1): @def-main@ has no body VC, so every pre-carrying
-- function it calls or names ('defMainRefs') is listed with the caller
-- @def-main@, a keyword no function can be named. Imported edges are
-- 'ProgramGraph.importUncheckedCallPres'. Order: statement order, then graph
-- order, then the @def-main@ edges.
uncheckedCallPres :: ModuleCache -> [Statement] -> [Name] -> [(Name, Name)]
uncheckedCallPres cache entryStmts faithful =
  [ (f, c)
  | f <- entryFns
  -- FN-PARAM-UF-1 (R5): edges, not callers. A body-faithful caller still
  -- reports the callees its body VC proves nothing for: a function passed as
  -- a value and a call inside a lambda body ('unprovedEdges'). A caller that
  -- fell back reports every edge, as before.
  , c <- if f `elem` faithful
           then Map.findWithDefault [] f unproved
           else Map.findWithDefault [] f graph
  , Map.member c reqs ]
  ++ [ ("def-main", c) | c <- nub (defMainRefs cache entryStmts), Map.member c reqs ]
  where
    graph    = qualifiedCallGraph cache entryStmts
    unproved = unprovedEdges cache entryStmts
    reqs     = collectDeclaredRequires cache entryStmts
    entryFns = nub (mapMaybe fnName entryStmts)
    fnName (SLetrec n _ _ _ _ _) = Just n
    fnName s = (\(n, _, _, _, _) -> n) <$> normalizeDefStmt s

-- | REFINED-PARAM-UNCHECKED-1: the implicit precondition a function's
-- parameter types carry, or Nothing. The body VC assumes these (the emitter's
-- 'augmentContractPre' and its payload refinement env), so they are callee pres
-- exactly as an explicit @pre@ is, and the @call-pre unchecked@ channel and the
-- caller-obligation axis both read them through 'collectDeclaredRequires'.
--
-- Included (plan D1): (a) every refinement on a parameter type's alias chain
-- ('resolveAllRefinements', stacked aliases conjoined), renamed to the parameter;
-- (b) for a parameter of a sum type (@Result@ or a user sum, n arms, nullary arms
-- beside) whose payload type is refined, one
-- @(match p ((C x0) φ) … (_ true))@ over its refined arms.
--
-- (c) The length of a sized @bytes[n]@ parameter is included (half b of
-- LAMBDA-BYTES-LEN-1). It comes from the emitter's own 'paramRefinementPieces'
-- (refinements first, then 'bytesLenParamPre'), so the two cannot drift. A
-- call that no body VC checks (a lambda body, a value, a fallback caller,
-- @def-main@) is then reported as @call-pre unchecked@. The return length
-- ('bytesLenRetPost') stays out: it is disclosed as assumed (stage 3a of
-- docs/design/indexed-types-proposal.md).
--
-- Excluded: pair components and list elements (the body VC does not assume
-- them), and the unsized @bytes@ (it owes nothing).
implicitParamPre :: AliasMap -> [(Name, Type)] -> Maybe Expr
implicitParamPre am params =
  case direct ++ payloads of
    []    -> Nothing
    preds -> Just (foldr1 (\a b -> EApp "and" [a, b]) preds)
  where
    direct = map snd (paramRefinementPieces am params)
    payloads =
      [ EMatch (EVar p) (arms ++ [(PWildcard, ELit (LitBool True))])
      | (p, t) <- params
      , let arms = [ (PConstructor (ctorOf k) [PVar x0], conj x0 refs)
                   | (k, pt) <- payloadArms am t
                   , refs@((x0, _) : _) <- [resolveAllRefinements am pt] ]
      , not (null arms) ]
    conj x0 refs = foldr1 (\a b -> EApp "and" [a, b]) [ renameVar x x0 phi | (x, phi) <- refs ]
    ctorOf "$ok"  = "Success"
    ctorOf "$err" = "Error"
    ctorOf k      = maybe k id (T.stripPrefix "$" k)

-- | TRUST-PRE (Part 2): rendered 'requires' predicate per (qualified) function
-- name, from the live source contracts. Same key convention as
-- 'collectAllContractStatus' / 'buildModuleEntries' so it joins against the
-- entry names. A function contributes iff it declares a pre clause, has a
-- refined parameter, or a parameter with a refined payload
-- (REFINED-PARAM-UNCHECKED-1), or a sized bytes[n] parameter
-- (LAMBDA-BYTES-LEN-1). The text is the effective declared pre: the
-- explicit pre alone (byte-identical to before), the implicit one
-- ('implicitParamPre') alone, or @(and <explicit> <implicit>)@, the order the
-- emitter's 'augmentContractPre' uses. Each statement list resolves aliases
-- with its own cache-aware alias map, so a refinement alias imported into a
-- module resolves there.
collectDeclaredRequires :: ModuleCache -> [Statement] -> Map Name Text
collectDeclaredRequires cache entryStmts =
  let cacheReqs = Map.foldlWithKey' (\acc path menv ->
        let prefix = T.intercalate "." path <> "."
        in Map.union (Map.mapKeys (prefix <>) (fromStmts (meStatements menv))) acc)
        Map.empty cache
      entryReqs = fromStmts entryStmts
  in Map.union entryReqs cacheReqs
  where
    fromStmts stmts =
      let am = cacheAwareAliasMap stmts cache
      in Map.fromList (mapMaybe (declaredReq am) stmts)
    declaredReq am s = case contractOf s of
      Just (name, c) ->
        let implicit = implicitParamPre am (paramsOf s)
            eff = case (contractPre c, implicit) of
                    (Just e, Just i)  -> Just (EApp "and" [e, i])
                    (Just e, Nothing) -> Just e
                    (Nothing, mi)     -> mi
        in fmap (\pre -> (name, renderRequiresPredicate pre)) eff
      Nothing        -> Nothing
    paramsOf (SLetrec _ ps _ _ _ _) = ps
    paramsOf s = maybe [] (\(_, ps, _, _, _) -> ps) (normalizeDefStmt s)
    contractOf (SDefLogic     name _ _ c _) = Just (name, c)
    contractOf (SLetrec       name _ _ c _ _) = Just (name, c)
    contractOf (SDef          name _ _ c _) = Just (name, c)
    contractOf (SDefShell     name _ _ c _ _ _) = Just (name, c)
    contractOf (SDefInvariant name _ _ c _) = Just (name, c)
    contractOf _                            = Nothing

-- | Collect all exports from cached modules.
collectAllExports :: ModuleCache -> Map Name Type
collectAllExports cache = Map.foldlWithKey' (\acc path menv ->
  let prefix = T.intercalate "." path <> "."
      qualified = Map.mapKeys (prefix <>) (meExports menv)
  in Map.union qualified acc) Map.empty cache

-- | Build trust entries for functions in one module.
buildModuleEntries :: Text -> [Statement] -> Map Name ContractStatus -> [TrustEntry]
buildModuleEntries prefix stmts allCS =
  mapMaybe (buildEntry prefix allCS) stmts

buildEntry :: Text -> Map Name ContractStatus -> Statement -> Maybe TrustEntry
buildEntry prefix allCS stmt = case stmt of
  SDefLogic name ps _ contract body ->
    let qname = prefix <> name
    in Just (mkEntry qname (map fst ps) contract body allCS)
  SLetrec name ps _ contract _ body ->
    let qname = prefix <> name
    in Just (mkEntry qname (map fst ps) contract body allCS)
  -- LT-INV (v0.11): SDef and SDefShell contribute to trust report identically.
  SDef      name ps _ contract body ->
    let qname = prefix <> name
    in Just (mkEntry qname (map fst ps) contract body allCS)
  -- GENERICS-1 (verification step 8): a generic source reaches a report only
  -- when nothing instantiates it (the verify and render paths keep exactly
  -- those), or as an imported module's statement. It is labelled when no copy
  -- of it (a key qname@[...]) is in the report's evidence.
  SDefShell name ps _ contract body _ (_ : _) ->
    let qname = prefix <> name
        hasCopy = any ((qname <> "@[") `T.isPrefixOf`) (Map.keys allCS)
        e = mkEntry qname (map fst ps) contract body allCS
    in Just (if hasCopy then e else e { teGenericNote = Just genericNotInstantiatedLabel })
  SDefShell name ps _ contract body _ _ ->
    let qname = prefix <> name
    in Just (mkEntry qname (map fst ps) contract body allCS)
  -- v0.12.1: def-invariant contributes to trust report identically to SDefLogic.
  SDefInvariant name ps _ contract body ->
    let qname = prefix <> name
    in Just (mkEntry qname (map fst ps) contract body allCS)
  _ -> Nothing

mkEntry :: Name -> [Name] -> Contract -> Expr -> Map Name ContractStatus -> TrustEntry
mkEntry qname params contract body allCS =
  let ownCS = Map.findWithDefault (ContractStatus Nothing Nothing []) qname allCS
      -- Find all function calls in the body
      -- FN-SHADOW-1: a call through a parameter or local binder names no
      -- function, so it adds no callee row and no evidence meet.
      callees = nub $ extractCallsScoped params body
      -- Build dependencies for cross-module callees that have contract status
      deps = mapMaybe (\callee ->
        case Map.lookup callee allCS of
          Nothing -> Nothing
          Just cs -> Just (TrustDependency callee
                     (fmap erDisplayLevel (csPre cs))
                     (fmap erDisplayLevel (csPost cs)))
        ) callees
      -- Compute epistemic drift: this function is solver-backed but depends on non-solver-backed
      drifts = computeDrifts qname ownCS deps
  in TrustEntry
       { teName               = qname
       , tePre                = csPre ownCS
       , tePost               = csPost ownCS
       , teDeps               = deps
       , teDrifts             = drifts
       , teEffectiveLevel     = Nothing  -- computed later by enrichEntry
       , teEffectivePreLevel  = Nothing  -- OBLIG-PBT-3: computed by enrichEntry
       , teEffectivePostLevel = Nothing  -- OBLIG-PBT-3: computed by enrichEntry
       , teJointPostWitness   = False    -- OBLIG-PBT-5a: marked by markJointEntries
       , teCallerObligations  = []       -- TRUST-PRE: filled by markCallerObligations
       , teAssumedFacts       = []       -- RESP-FACT-1: filled by markAssumedFacts
       , teBuiltinAxioms      = []       -- TRUST-AXIOM: filled by markBuiltinAxioms post-emit
       , teInheritedAxioms    = []       -- TRUST-AXIOM: filled by markInheritedAxioms post-emit
       , teGroundFacts        = []       -- TRUST-AXIOM family C: filled by markGroundFacts post-emit
       , teFfiAssumptions     = []       -- FFI-TIER1-1 (D9): filled by markFfiAssumptions
       , teGenericNote        = Nothing  -- GENERICS-1: set by 'buildEntry' on a generic source
       , tePostExact          = Nothing  -- IMAGE-LIB-1: set by 'markExactPosts' under --determinacy
       }

-- | FFI-TIER1-1 (D9): stamp each entry with the Hackage functions its verdict
-- assumes. The direct rows come from each module's own source: a function
-- calls, or uses as a value, a name its module's haskell.* interface binds.
-- The inherited rows follow the module-qualified call graph
-- ('qualifiedCallGraph', which also keeps callees that carry no contract), not
-- 'teDeps', which holds only callees with a contract status. Modules come from
-- the cache's parsed statements, so every report path sees the same rows and
-- no sidecar is read: which interface names a function calls is fixed by its
-- source.
markFfiAssumptions :: ModuleCache -> [Statement] -> Map Name [Name] -> [TrustEntry] -> [TrustEntry]
markFfiAssumptions cache entryStmts graph entries = map stamp entries
  where
    direct :: Map Name [FfiAssumption]
    direct = Map.fromList $ concat $
      directFor "" entryStmts
      : [ directFor (T.intercalate "." p <> ".") (meStatements m) | (p, m) <- Map.toList cache ]
    directFor prefix stmts =
      let ffi = Map.fromList [ (feName e, (fePackage e, camelName (feName e))) | e <- ffiEntriesOf stmts ]
      in if Map.null ffi then [] else
         [ (q, rows)
         | (f, ps, body) <- defBodies stmts
         , let q = prefix <> f
               used = nub (extractCallsScoped ps body ++ extractRefs ps body)
               rows = [ FfiAssumption q pkg ex | n <- used, Just (pkg, ex) <- [Map.lookup n ffi] ]
         , not (null rows) ]
    defBodies stmts =
      [ (n, map fst ps, b) | st <- stmts, Just (n, ps, _, _, b) <- [normalizeDefStmt st] ]
      ++ [ (n, map fst ps, b) | SLetrec n ps _ _ _ b <- stmts ]
    reach = transitiveClose graph
    stamp e =
      let n     = teName e
          own   = Map.findWithDefault [] n direct
          via   = concat [ Map.findWithDefault [] c direct
                         | c <- Set.toList (Map.findWithDefault Set.empty n reach), c /= n ]
      in e { teFfiAssumptions = nub (own ++ via) }

-- FN-SHADOW-1: the local 'extractCalls' is gone; call heads come from
-- 'LLMLL.HoleAnalysis.extractCallsScoped', which drops a head bound by a
-- parameter or local binder.

-- | Compute epistemic drift warnings.
-- v0.8.1b: Drift uses isSolverBacked and the transitive reachable set.
computeDrifts :: Name -> ContractStatus -> [TrustDependency] -> [Text]
computeDrifts fname ownCS deps =
  let ownLevel = effectiveLevel ownCS
  in case ownLevel of
       Just vl | isSolverBacked vl ->
         -- Check each dependency: is any callee below solver-backed?
         concatMap (\dep ->
           let calleeLevel = effectiveLevelFromDep dep
           in case calleeLevel of
                Just vl' | isSolverBacked vl' -> []
                Just vl' -> [fname <> " is " <> dlLabel vl <> ", but depends on " <> tdName dep
                           <> " which is " <> dlLabel vl']
                Nothing -> []
           ) deps
       _ -> []  -- Not solver-backed: no drift possible

-- | v0.6.3 (BUG-3): Compute transitive closure of a call graph.
-- Uses fixed-point iteration. Handles cycles safely.
transitiveClose :: Map Name [Name] -> Map Name (Set Name)
transitiveClose graph = fixpoint initial
  where
    initial = Map.map Set.fromList graph
    fixpoint current =
      let next = Map.mapWithKey (\_ reachable ->
            Set.foldl' (\acc callee ->
              case Map.lookup callee current of
                Nothing      -> acc
                Just calleeR -> Set.union acc calleeR
              ) reachable reachable
            ) current
      in if next == current then current else fixpoint next

-- | Cascade L3(d) (Rev 8): a contract is VOUCHED iff it has at least one
-- present clause and every present clause carries a ':source' provenance
-- annotation (LLMLL.md §4.6 — traceability to an originating standard).
-- Unvouched (the meet's scope) = some present clause lacks ':source', or no
-- clause is present. A cooperative-author heuristic, not soundness-grade
-- vouching: a ':source' string is unvalidated free-form metadata, so an
-- adversarial exclusion is caught by R5, not this predicate (Rev-8 threat model).
-- SRC-CONJ-1: a side authored as multiple clauses is vouched iff EVERY
-- conjunct carries its own ':source' (the per-clause reading generalized to
-- the per-conjunct list; before SRC-CONJ-1 the multi-clause combine dropped
-- all sources, making such a contract structurally unvouchable, which was the
-- defect, not the semantics).
contractVouched :: Contract -> Bool
contractVouched c =
  let sideOk mClause scalarSrc cls = case cls of
        [] -> [ isJust scalarSrc | isJust mClause ]
        _  -> map (isJust . pcSource) cls
      present = sideOk (contractPre  c) (contractPreSource  c) (contractPreClauses  c)
             ++ sideOk (contractPost c) (contractPostSource c) (contractPostClauses c)
  in not (null present) && and present

-- | Cascade L3(d) (Rev 8): the decomposition-trust meet for 'fn' over its
-- UNVOUCHED transitive-callee subtree, EXCLUDING 'fn' itself (the anchored
-- root is not part of its own invented decomposition). Vouched members are
-- excluded but named; the measured members' quality is met; abstain/epistemic
-- members are counted unmeasured (never folded); a cyclic-SCC member sets the
-- floor flag WITHOUT collapsing the quality meet (Rev-8 round-3). Pure — no solver.
computeDecompMeet
  :: Map Name (Set Name)  -- ^ transitive-callee closure ('transitiveClose')
  -> Set Name             -- ^ vouched (:source-anchored) function names
  -> Map Name CDPResult   -- ^ per-function CDP results
  -> Set Name             -- ^ partial (cyclic-SCC) members ('trPartialFns')
  -> Name                 -- ^ the function whose decomposition is scored
  -> UnvouchedMeet
computeDecompMeet reachable vouched cdp partial fn =
  let subtree     = Set.delete fn (Map.findWithDefault Set.empty fn reachable)
      (vouchedMs, unvouchedMs) = Set.partition (`Set.member` vouched) subtree
      unvouchedL  = Set.toList unvouchedMs
      classified  = [ (m, q) | m <- unvouchedL, Just q <- [Map.lookup m cdp >>= cdpQuality] ]
      meetPair    = case classified of
                      []     -> Nothing
                      (x:xs) -> Just (foldl weaker x xs)
      weaker a@(_, qa) b@(_, qb) = if dqMeet qa qb == qa then a else b
      floored     = not (Set.null (Set.intersection unvouchedMs partial))
  in UnvouchedMeet
       { umQualityMeet     = fmap snd meetPair
       , umWeakestFn       = fmap fst meetPair
       , umFlooredByCycle  = floored
       , umMeasured        = length classified
       , umUnmeasured      = length unvouchedL - length classified
       , umInScopeTotal    = length unvouchedL
       , umExcludedVouched = Set.size vouchedMs
       , umExcludedFns     = Set.toList vouchedMs
       }

-- | v0.8.1b: Enrich an entry with transitive drift and effective level.
-- OBLIG-PBT-3: also populates per-clause effective levels (pre and post
-- each meet only their own ER with the transitive-callee effective level,
-- not with the sibling clause).
enrichEntry :: Map Name ContractStatus -> Map Name (Set Name) -> TrustEntry -> TrustEntry
enrichEntry allCS reachable entry =
  let qname = teName entry
      ownCS = Map.findWithDefault (ContractStatus Nothing Nothing []) qname allCS
      -- Build TrustDependency for each transitively reachable callee
      transitiveCallees = maybe Set.empty id (Map.lookup qname reachable)
      transitiveDeps = mapMaybe (\callee ->
        case Map.lookup callee allCS of
          Nothing -> Nothing
          Just cs -> Just (TrustDependency callee
                     (fmap erDisplayLevel (csPre cs))
                     (fmap erDisplayLevel (csPost cs)))
        ) (Set.toList transitiveCallees)
      -- Recompute drifts using transitive set
      drifts = computeDrifts qname ownCS transitiveDeps
      -- TRUST-PRE (Position B, transitive-callee fix): the transitive-callee
      -- contribution to a caller's tier is the callee's POST-side level
      -- ('csPost'), NOT its pre-inclusive 'effectiveLevel cs'. A callee's
      -- precondition is the CALLER's call-site obligation, discharged by the
      -- SAFE 'call-pre:' VC (FixpointEmit.hs:617-619) — it is NOT a floor the
      -- caller inherits. Folding 'effectiveLevel cs' (which includes the always-
      -- 'asserted' 'csPre') dragged every caller of a pre-bearing callee down to
      -- 'asserted' even after the caller correctly discharged the pre. We fold
      -- 'csPost' instead so the caller's effective post-tier excludes BOTH its
      -- own pre and its transitive callees' pres (all on the caller_obligations
      -- axis), while STILL inheriting any genuinely weak callee POST (the
      -- invariant: never ignore a weak callee post — refuted/asserted/
      -- contract-checked posts still propagate). Because 'transitiveClose'
      -- flattens the call graph (every transitive callee is in the set) and
      -- 'evidenceMeet' is associative/commutative/idempotent, this fold over the
      -- flattened set equals the recursive post-side meet and is well-defined over
      -- SCCs (a self-edge meets a level with itself: idempotent).
      calleeMinLevel = foldl' minLevel Nothing
        [ fmap erDisplayLevel (csPost cs)
        | callee <- Set.toList transitiveCallees
        , Just cs <- [Map.lookup callee allCS]
        ]
      -- OBLIG-PBT-3: per-clause effective level (proposal §9).
      preLevel  = fmap erDisplayLevel (csPre ownCS)
      postLevel = fmap erDisplayLevel (csPost ownCS)
      effPre  = clauseEff preLevel  calleeMinLevel
      effPost = clauseEff postLevel calleeMinLevel
      -- TRUST-PRE convergence (soundness check 4): 'teEffectiveLevel' is now the
      -- POST-side effective level ('effPost'), identical to 'teEffectivePostLevel'.
      -- Its only two consumers — ObligationAssembly's 'callee_tier' soundness lever
      -- and the 'TrustChannel' tier — both want the callee's post-side tier (a
      -- consumer leans on the callee's POST, not its pre, which is the consumer's
      -- own obligation). Keeping the old pre-inclusive meet here would re-create the
      -- exact inconsistency this fix removes (a verified-post pre-bearing callee
      -- reading 'asserted' to its consumers). There is no remaining consumer of the
      -- pre-inclusive meet, so the two notions converge rather than contradict.
      eff = effPost
  in entry
       { teDrifts             = drifts
       , teEffectiveLevel     = eff
       , teEffectivePreLevel  = effPre
       , teEffectivePostLevel = effPost
       }
  where
    minLevel Nothing b  = b
    minLevel a Nothing  = a
    minLevel (Just a) (Just b) = Just (evidenceMeet a b)

    clauseEff Nothing  _              = Nothing
    clauseEff (Just s) Nothing        = Just s
    clauseEff (Just s) (Just c)       = Just (evidenceMeet s c)

-- | The effective (minimum) display level for a contract status.
effectiveLevel :: ContractStatus -> Maybe DisplayLevel
effectiveLevel cs =
  case (fmap erDisplayLevel (csPre cs), fmap erDisplayLevel (csPost cs)) of
    (Nothing, Nothing) -> Nothing
    (Just a, Nothing)  -> Just a
    (Nothing, Just b)  -> Just b
    (Just a, Just b)   -> Just (evidenceMeet a b)

-- | Effective level from a TrustDependency.
effectiveLevelFromDep :: TrustDependency -> Maybe DisplayLevel
effectiveLevelFromDep dep =
  case (tdPreLevel dep, tdPostLevel dep) of
    (Nothing, Nothing) -> Nothing
    (Just a, Nothing)  -> Just a
    (Nothing, Just b)  -> Just b
    (Just a, Just b)   -> Just (evidenceMeet a b)

-- ---------------------------------------------------------------------------
-- OBLIG-PBT-5a (v0.10.7): joint PBT witness detection
-- ---------------------------------------------------------------------------
--
-- A ':subjects [f g …]' lift writes one EvidenceRecord per declared subject
-- ('PBT.hs:processRun' OBLIG-PBT-4 branch), each sharing the same
-- canonical-property-body hash via 'erPbtWitnesses'. The 2026-05-23 triage
-- (`docs/design/critique-2026-05-23-triage.md` row 8b) calls this
-- joint-evidence over-credit: N subjects each contribute +1 to the scalar
-- 'tested' count from a single property body. v0.10.7 excludes joint-only
-- evidence from the scalar count (demotes DLTested → DLAsserted at classify
-- time) while preserving the raw EvidenceRecord on the entry for JSON emit.
-- The clean fix (OBLIG-PBT-5b) introduces a 'tested-joint' display level
-- and bumps 'trust_report_version'; that is explicitly post-freeze. Until
-- then, the v0.10.7 patch ships under the additive (no version bump)
-- constraint by demoting to an existing slot.

-- | Hash 'h' is joint iff it appears in 'erPbtWitnesses' of post-clause
-- EvidenceRecords belonging to two or more distinct subject names. Pre-
-- clause witnesses do not exist (PBT-Lift is post-only per
-- 'LLMLL.md §4.4.5'), so we only consult 'csPost'.
-- | OBLIG-PBT-5b: reclassify a joint-only 'DLTested' POST clause to
-- 'DLTestedJoint'. "Joint-only" = the clause has PBT witnesses and every one is
-- shared with another subject (in 'jointHashes'); a solo+joint mix keeps
-- 'DLTested' (it earned an independent witness). Applied to the merged
-- ContractStatus map before entries + the transitive meet are built, so the
-- joint tier propagates to callers. Preserves 'erPbtWitnesses', leaving
-- 'computeJointHashes' invariant under it.
reclassifyJointCS :: Set Text -> Map Name ContractStatus -> Map Name ContractStatus
reclassifyJointCS jointHashes = Map.map reclassify
  where
    reclassify cs = cs { csPost = fmap reclassifyER (csPost cs) }
    reclassifyER er = case erDisplayLevel er of
      DLTested n
        | let ws = erPbtWitnesses er
        , not (null ws)
        , all (\w -> Set.member (pwHash w) jointHashes) ws
        -> er { erDisplayLevel = DLTestedJoint n }
      _ -> er

computeJointHashes :: Map Name ContractStatus -> Set Text
computeJointHashes allCS =
  let pairs = Map.foldlWithKey' (\acc name cs ->
                case csPost cs of
                  Just er -> [(pwHash w, name) | w <- erPbtWitnesses er] ++ acc
                  Nothing -> acc) [] allCS
      byHash = Map.fromListWith Set.union [(h, Set.singleton n) | (h, n) <- pairs]
  in Map.keysSet (Map.filter (\subjects -> Set.size subjects >= 2) byHash)

-- | Build the (hash, [subjects]) emit groups for 'trJointWitnesses'. Subjects
-- are sorted for deterministic output.
buildJointWitnessGroups :: Map Name ContractStatus -> Set Text -> [(Text, [Name])]
buildJointWitnessGroups allCS jointHashes =
  let pairs = Map.foldlWithKey' (\acc name cs ->
                case csPost cs of
                  Just er -> [(pwHash w, name)
                             | w <- erPbtWitnesses er
                             , Set.member (pwHash w) jointHashes ] ++ acc
                  Nothing -> acc) [] allCS
      grouped = Map.fromListWith Set.union [(h, Set.singleton n) | (h, n) <- pairs]
  in sortOn fst [(h, Set.toAscList ns) | (h, ns) <- Map.toList grouped]

-- | Mark an entry as joint-post-witness iff its post-clause evidence has
-- non-empty 'erPbtWitnesses' AND every hash on that record is in the
-- joint-hash set. The "every" predicate (not "any") is load-bearing: if a
-- subject is also tested by a solo property, the solo witness's hash is
-- absent from 'jointHashes', so the entry is not demoted. This preserves
-- the +1 credit for subjects that earn it independently of the joint lift.
-- OBLIG-PBT-5b: the joint flag now reads off the reclassified level — a joint-only
-- clause is already 'DLTestedJoint' by the time entries are built (reclassifyJointCS).
-- The 'jointHashes' arg is retained for signature/back-compat but unused.
markJointPostWitness :: Set Text -> TrustEntry -> TrustEntry
markJointPostWitness _ e =
  let isJoint = case fmap erDisplayLevel (tePost e) of
                  Just (DLTestedJoint _) -> True
                  _                      -> False
  in e { teJointPostWitness = isJoint }

-- | Apply the OBLIG-PBT-5a demotion to a classified level. DLTested entries
-- whose 'teJointPostWitness' flag is set classify as DLAsserted instead,
-- so the scalar 'tested' count excludes joint-only credit. All other
-- levels and entries pass through unchanged.
-- OBLIG-PBT-5b: reclassification now happens upstream ('reclassifyJointCS', before
-- the meet), so the effective level is already 'DLTestedJoint' for joint clauses.
-- This is the identity; kept so 'entryHeadlineLevel' and any importers are stable.
demoteJointTested :: TrustEntry -> Maybe DisplayLevel -> Maybe DisplayLevel
demoteJointTested _ lvl = lvl

-- | COVERAGE-TIER: the single per-function tier notion the summary classifies
-- on. TRUST-PRE (Position B): the post-side effective level ('teEffectivePostLevel',
-- already met against transitive callees' posts and excluding 'csPre'), falling
-- back to the own raw post when no effective level was computed, then joint-tested
-- demoted (OBLIG-PBT-5a). This is the value that produces the trust-report
-- 'verified'/'contract-checked'/'tested'/'asserted' summary — 'computeSummary'
-- and the JSON 'effective_level' both go through it, and 'SpecCoverage' consumes
-- it (via Main) so '--spec-coverage' tiers agree with '--trust-report' by
-- construction rather than by a parallel recount.
entryHeadlineLevel :: TrustEntry -> Maybe DisplayLevel
entryHeadlineLevel e = demoteJointTested e $ case teEffectivePostLevel e of
                         Just lvl -> Just lvl
                         Nothing  -> fmap erDisplayLevel (tePost e)

-- ---------------------------------------------------------------------------
-- TRUST-PRE (Part 2): caller-obligation axis
-- ---------------------------------------------------------------------------
--
-- The 'requires' predicate a caller must establish to invoke a function
-- soundly. Sourced from the function's OWN 'csPre' contract (the same 'FQPred'
-- the per-call-site obligation reads in 'FixpointEmit.collectCallPreObligations'
-- — this is the per-FUNCTION-contract dual), NOT the caller-side 'erCallPreFns'.
--
-- An obligation is on F's axis iff:
--   (declares)   F declares the pre as 'requires'; OR
--   (transitive) F calls a callee C whose pre F neither discharges (a SAFE
--                call-pre VC) nor lifts to its own 'requires'.
--
-- SOUNDNESS (TRUST-PRE Rev 3, rule 5): the (transitive) disjunct is reachable
-- ONLY for non-strict-core F. Inside the strict-verified core a body-faithful F
-- emits a PROVE-polarity call-pre VC for every callee pre ('FixpointEmit.hs:617')
-- gated SAFE/UNSAFE by the solver; an undischarged callee pre makes that VC
-- UNSAFE, so F is refuted and never reaches 'verified'. We approximate "F
-- discharged C's pre" by "F is itself verified (body-faithful post)": a verified
-- F necessarily discharged (or assume-guarantee-lifted) every callee pre on its
-- proven paths, so it carries no escaped transitive obligation. A non-verified F
-- (body fell back → no call-pre VC emitted) may carry one — which is exactly the
-- non-strict-core case. If a verified F were ever observed carrying a transitive
-- obligation, that would be a call-pre-VC soundness gap, not a reporting bug.

-- | TRUST-PRE: render a contract predicate to its s-expr surface form
-- (e.g. @(>= balance amount)@). Mirrors the LLMLL surface syntax so the
-- 'requires' a consumer reads matches what the author wrote.
renderRequiresPredicate :: Expr -> Text
renderRequiresPredicate = go
  where
    go (ELit l)            = renderLit l
    go (EVar n)            = n
    go (EPrim _ (PrimSrc FormVar n) _)    = n
    go (EPrim _ (PrimSrc _ op) args)      = sexpr op args
    go (EApp f args)       = sexpr f args
    go (EPair a b)         = "(pair " <> go a <> " " <> go b <> ")"
    go (EIf c t e)         = "(if " <> go c <> " " <> go t <> " " <> go e <> ")"
    go (EAwait e)          = "(await " <> go e <> ")"
    -- REFINED-PARAM-UNCHECKED-1: a refined payload's implicit pre is a match.
    go (EMatch s arms)     = "(match " <> go s <> " "
                               <> T.intercalate " " [ "(" <> pat p <> " " <> go b <> ")" | (p, b) <- arms ]
                               <> ")"
    -- Predicates rarely contain the remaining shapes; fall back to a compact
    -- show so the field is never silently empty for an exotic pre.
    go other               = T.pack (show other)
    sexpr h []   = "(" <> h <> ")"
    sexpr h as   = "(" <> h <> " " <> T.intercalate " " (map go as) <> ")"
    renderLit (LitInt n)    = T.pack (show n)
    renderLit (LitFloat f)  = T.pack (show f)
    renderLit (LitString s) = "\"" <> s <> "\""
    renderLit (LitBool b)   = if b then "true" else "false"
    renderLit LitUnit       = "()"
    pat (PConstructor c []) = "(" <> c <> ")"
    pat (PConstructor c ps) = "(" <> c <> " " <> T.intercalate " " (map pat ps) <> ")"
    pat (PVar v)            = v
    pat PWildcard           = "_"
    pat (PLiteral l)        = renderLit l

-- | TRUST-PRE: shared JSON object for one obligation — used by BOTH the
-- trust-report emit and the '.verified.json' persistence so the two surfaces
-- never drift. Carries the predicate, not a count/name.
callerObligationJson :: CallerObligation -> Value
callerObligationJson o = object
  [ "fn"       .= coObFn o
  , "requires" .= coObRequires o
  ]

-- | TRUST-PRE: populate every entry's 'teCallerObligations'.
--
-- 'declaredReqs' maps each (qualified) function name to the rendered 'requires'
-- of its own pre clause (from the live source contract), a refined parameter
-- type or a refined payload (REFINED-PARAM-UNCHECKED-1: 'collectDeclaredRequires'),
-- or a sized bytes[n] parameter (LAMBDA-BYTES-LEN-1). 'isVerified' is True
-- for a function whose own post is body-faithful 'verified' — the gate for the
-- (transitive) disjunct: a verified F discharged its callee pres, so it carries
-- no escaped obligation (the strict-core backstop, see the note above).
--
-- SHELL-CALL-PRE-1 Part 1: 'graph' is the module-qualified call graph
-- ('LLMLL.CallGraph.qualifiedCallGraph'). A dependency row names an opened
-- callee bare (@tally@), and 'declaredReqs' keys it qualified
-- (@adjudicate.tally@), so the dependency names alone found no obligation for
-- any callee reached through @open@. The graph's resolved callees are added
-- after the dependency names, so a same-module result keeps its order.
markCallerObligations :: Map Name [Name] -> Map Name Text -> [TrustEntry] -> [TrustEntry]
markCallerObligations graph declaredReqs entries = map mark entries
  where
    -- The gate is F's OWN body-faithful verified post — NOT 'teEffectivePostLevel'
    -- (which meets in transitive callees and would drag a verified F down to
    -- 'asserted' merely because a callee is asserted, a call-graph concern, not a
    -- statement about whether F discharged its own call-pre VCs). A body-faithful
    -- verified F necessarily emitted a PROVE-polarity call-pre VC for every callee
    -- pre and the solver returned SAFE; so it carries no escaped obligation.
    isVerified e = case tePost e of
                     Just er -> isVerifiedLevel (erDisplayLevel er) && erBodyFaithful er
                     Nothing -> False
    mark e =
      let -- (declares): F's own pre, if any.
          own = case Map.lookup (teName e) declaredReqs of
                  Just req -> [CallerObligation (teName e) req]
                  Nothing  -> []
          -- (transitive): callee pres F neither discharges nor lifts. Gated to
          -- the non-strict-core case: only a NON-verified F can carry one (a
          -- verified F's call-pre VCs were all SAFE). 'F lifts C's pre to its
          -- own requires' is folded out here — when F declares any pre we treat
          -- its own clause as the lift surface, so we do not also re-list a
          -- callee whose pre F republishes; the conservative inclusion is sound
          -- (an extra honest obligation never under-warns).
          transitive
            | isVerified e = []          -- strict-core / verified: no escaped obligation
            | otherwise =
                [ CallerObligation c req
                | c <- nub (map tdName (teDeps e)
                            ++ Map.findWithDefault [] (teName e) graph)
                , Just req <- [Map.lookup c declaredReqs]
                , c /= teName e
                ]
          combined = own ++ [ o | o <- transitive, coObFn o `notElem` map coObFn own ]
      in e { teCallerObligations = combined }

-- | RESP-FACT-1: attach each disclosure row to the entry it names.
markAssumedFacts :: [AssumedFact] -> [TrustEntry] -> [TrustEntry]
markAssumedFacts rows = map (\e -> e { teAssumedFacts = [ r | r <- rows, afDef r == teName e ] })

-- | TRUST-AXIOM: attach each sealed-builtin axiom row to the entry it names.
--
-- Post-EMIT, not post-solver: the rows come from the body VC the emitter built,
-- so they are known before the solver runs and do not depend on its verdict.
-- This mirrors 'markBodyFallback' exactly, including the seeding of
-- 'teBuiltinAxioms' to the empty list at entry construction.
markBuiltinAxioms :: [(Name, [BuiltinAxiom])] -> TrustReport -> TrustReport
markBuiltinAxioms rows report = report { trEntries = map stamp (trEntries report) }
  where
    stamp e = e { teBuiltinAxioms = concat [ as | (n, as) <- rows, n == teName e ] }

-- | TRUST-AXIOM: attach each transitively-inherited axiom to the entry.
--
-- The map is keyed by callee name and carries 'Nothing' for a callee whose
-- sidecar recorded no axiom set. Built from 'ModuleCache' by the caller, since
-- this module reads no sidecar itself.
--
-- The walk uses 'teDeps', the same dependency edges 'refutedClosure' uses to
-- propagate refutation. The assume-guarantee argument is identical: a caller's
-- evidence rests on its callee's post, so whatever that post rests on, the
-- caller rests on too.
--
-- A function's OWN axioms are not repeated here; 'teBuiltinAxioms' carries
-- those. The two views answer different questions and a reader needs both.
-- | TRUST-AXIOM family C: attach the ground-fact families to the entry.
markGroundFacts :: [(Name, [Name])] -> TrustReport -> TrustReport
markGroundFacts rows report = report { trEntries = map stamp (trEntries report) }
  where
    stamp e = e { teGroundFacts = nub (concat [ fs | (n, fs) <- rows, n == teName e ]) }

markInheritedAxioms :: Map Name (Maybe [Name]) -> TrustReport -> TrustReport
markInheritedAxioms recorded report =
    report { trEntries = map stamp (trEntries report) }
  where
    depsOf n = maybe [] (map tdName . teDeps) (find (\e -> teName e == n) (trEntries report))
    stamp e = e { teInheritedAxioms = nub (concatMap rowsFor (reach [teName e] [])) }
      where
        -- Transitive callees, excluding the function itself.
        reach []     acc = acc
        reach (x:xs) acc =
          let new = [ d | d <- depsOf x, d /= teName e, d `notElem` acc, d `notElem` xs ]
          in reach (xs ++ new) (if x == teName e then acc else acc ++ [x])
    rowsFor callee = case Map.lookup callee recorded of
      Just (Just bs) -> [ InheritedAxiom callee (Just b) | b <- bs ]
      Just Nothing   -> [ InheritedAxiom callee Nothing ]
      Nothing        -> []

-- | TRUST-AXIOM: the JSON shape of one inherited-axiom row.
inheritedAxiomJson :: InheritedAxiom -> Value
inheritedAxiomJson a = object $
  [ "origin" .= iaOrigin a ] ++
  case iaBuiltin a of
    Just b  -> [ "builtin" .= b
               , "category" .= ("codegen-determined" :: Text)
               , "stamp" .= ("codegen_semantics_version" :: Text) ]
    Nothing -> [ "recorded" .= False
               , "note" .= ("callee sidecar predates the axiom disclosure; \
                            \its assumed set is unknown, not empty" :: Text) ]

-- | TRUST-AXIOM: the JSON shape of one sealed-builtin axiom row.
builtinAxiomJson :: BuiltinAxiom -> Value
builtinAxiomJson a = object
  [ "builtin"   .= baBuiltin a
  , "predicate" .= baPredicate a
  , "category"  .= baCategory a
  , "stamp"     .= baStamp a
  -- TRUST-AXIOM (professor finding 4): the same post, split into the parts the
  -- emitting arm built it from. `predicate` stays the merged form — a reader
  -- of the older key sees no change — and this key is what distinguishes the
  -- conjunct that DEFINES the builtin's encoding ("reflection") from the one
  -- that asserts a theorem about it ("lemma"), which is the half that can be
  -- wrong. `bytes-set` is the case that motivated it: one of each.
  , "conjuncts" .= [ object ["tag" .= t, "predicate" .= p] | (t, p) <- baConjuncts a ]
  ]

-- | TRUST-CH-HOLE-1: the assumption rows of one trust entry, as an obligation's
-- trust channel carries them.
--
-- A PROJECTION, NOT AN ANALYSIS. Every row here is already on the entry:
-- 'teBuiltinAxioms' and 'teInheritedAxioms' are what TRUST-AXIOM stamped
-- post-emit, 'teGroundFacts' is family C, 'teFfiAssumptions' is what
-- FFI-TIER1-1 (D9) stamped. This function only flattens the four into one
-- array and marks each row with the family it came from, because a reader
-- that sees them flat cannot otherwise tell a sealed-builtin axiom from an
-- inherited one from a ground-fact family from a Hackage export.
--
-- ONE RENDERER PER ROW. The builtin, inherited and FFI rows go through
-- 'builtinAxiomJson' / 'inheritedAxiomJson' / 'ffiAssumptionJson' — the same
-- functions the trust report's own JSON calls — with the @kind@ key added on
-- top. A second renderer here could disagree with the trust report about a
-- row's fields; this one cannot. In particular the unrecorded case of
-- 'iaBuiltin' (@Nothing@: the callee's sidecar predates the disclosure, so its
-- assumed set is unknown, not empty) survives into the channel exactly as
-- LLMLL.md §13.12 requires.
--
-- FFI-TRUST-OBLIG-1: one kind, @ffi-assumption@, for an own and an inherited
-- Hackage row. The row is the entry's own when its @origin@ is the channel's
-- function, and inherited through that callee otherwise.
--
-- Order: builtin, then inherited, then ground fact, then FFI (last, so an
-- array that carried the first three keeps its prefix); each group keeps the
-- order the entry carries. An entry with none of the four yields @[]@.
trustAssumptionRows :: TrustEntry -> [Value]
trustAssumptionRows e =
     map (withKind "builtin-axiom" . builtinAxiomJson) (teBuiltinAxioms e)
  ++ map (withKind "inherited-axiom" . inheritedAxiomJson) (teInheritedAxioms e)
  ++ map groundFactRow (teGroundFacts e)
  ++ map (withKind "ffi-assumption" . ffiAssumptionJson) (teFfiAssumptions e)
  where
    withKind :: Text -> Value -> Value
    withKind k (Object o) = Object (KM.insert "kind" (String k) o)
    withKind _ v          = v   -- unreachable: every renderer builds an object
    groundFactRow f = object
      [ "kind"   .= ("ground-fact" :: Text)
      , "family" .= f
      ]

-- | RESP-FACT-1: the JSON shape of one assumed-fact row.
-- | FFI-TIER1-1 (D9): one @ffi_assumptions@ row.
ffiAssumptionJson :: FfiAssumption -> Value
ffiAssumptionJson a = object
  [ "origin"  .= faOrigin a
  , "package" .= faPackage a
  , "export"  .= faExport a ]

assumedFactJson :: AssumedFact -> Value
assumedFactJson a = object
  [ "tag"       .= afTag a
  , "builtin"   .= afBuiltin a
  , "arm"       .= afArm a
  , "predicate" .= afPredicate a
  , "category"  .= afCategory a
  , "premise"   .= afPremise a
  ]

-- ---------------------------------------------------------------------------
-- Summary
-- ---------------------------------------------------------------------------

computeSummary :: [TrustEntry] -> TrustSummary
computeSummary entries =
  -- TRUST-PRE (Part 1, Position B summary-only): classify on the POST-side
  -- effective level ('teEffectivePostLevel'), which already excludes 'csPre'
  -- and meets the post against transitive callees. A precondition no longer
  -- floors a function's tier — but a WEAK post is never ignored: when the body
  -- fell back (post 'asserted'/'contract_checked'), 'teEffectivePostLevel' is
  -- that weak level and the function classifies there. The change is strictly
  -- "stop meeting in 'csPre'," never "promote a weak post." TRUST-PRE
  -- (transitive-callee fix) extended this to the CALL GRAPH: 'teEffectivePostLevel'
  -- now meets the post against the transitive callees' POSTS (not their pre-
  -- inclusive 'effectiveLevel'), so a caller that discharged a pre-bearing
  -- callee's pre no longer floors via that callee's pre. 'teEffectiveLevel'
  -- converged onto the same post-side value (its 'callee_tier' / 'TrustChannel'
  -- consumers want the post-side notion); there is no longer a pre-inclusive
  -- whole-function meet anywhere.
  -- OBLIG-PBT-5a: demote joint-only DLTested to DLAsserted at classify time.
  let classify e = entryHeadlineLevel e  -- COVERAGE-TIER: shared per-function tier
      verified = length [e | e <- entries, isVer (classify e)]
      tested   = length [e | e <- entries, isTst (classify e)]
      testedJoint = length [e | e <- entries, isTJ (classify e)]  -- OBLIG-PBT-5b
      asserted = length [e | e <- entries, isAss (classify e)]
      none     = length [e | e <- entries, classify e == Nothing]
      drifts   = sum (map (length . teDrifts) entries)
  in TrustSummary verified tested testedJoint asserted none drifts
  where
    isVer (Just dl) = isVerifiedLevel dl
    isVer _         = False
    isTst (Just DLTested{}) = True
    isTst _                 = False
    isTJ (Just DLTestedJoint{}) = True   -- OBLIG-PBT-5b
    isTJ _                      = False
    isAss (Just DLAsserted) = True
    isAss _                 = False

-- | v0.10.4 (R6d): Aggregate per-function effective tiers into a six-Int profile.
--
-- Classification uses the same path as 'computeSummary' — the POST-side
-- effective level ('teEffectivePostLevel', the post met against the transitive
-- callees' posts), falling back to the local 'csPost' level when enrichment did
-- not populate the field.
--
-- An entry whose effective level is DLAsserted increments 'tpAsserted' and
-- nothing else. TRUST-CC-1 collapsed the lattice to a chain, so no pair is
-- incomparable any more.
--
-- 'tpProved' is zero by construction in the current emit: there is no
-- DLProved constructor in 'DisplayLevel'. The field is reserved for a future
-- Lean-discharged tier.
aggregateTiers :: [TrustEntry] -> TierProfile
aggregateTiers entries =
  -- TRUST-PRE (Position B): classify on the POST-side effective level, identical
  -- to 'computeSummary'. Neither the function's own 'csPre' nor its transitive
  -- callees' pres floor its tier (all on the caller_obligations axis); a weak
  -- post — own or inherited from a callee — is still respected.
  -- OBLIG-PBT-5a: demote joint-only DLTested to DLAsserted before classify.
  let classify e = entryHeadlineLevel e  -- COVERAGE-TIER: shared per-function tier
  in classifyToProfile classify entries

-- | OBLIG-PBT-3: per-pre-clause tier profile. Each entry contributes by
-- its 'teEffectivePreLevel' (pre clause meets transitive-callee effective);
-- absent pre clauses increment 'tpNoContract'. Distinguished from
-- 'aggregateTiers' which meets pre and post per entry — the per-clause
-- split surfaces a 'DLTested' post that would otherwise be hidden behind
-- a 'DLAsserted' pre under the per-function meet (proposal §9, Gap 4).
aggregateTiersPre :: [TrustEntry] -> TierProfile
aggregateTiersPre entries =
  let classify e = case teEffectivePreLevel e of
                     Just lvl -> Just lvl
                     Nothing  -> fmap erDisplayLevel (tePre e)
  in classifyToProfile classify entries

-- | OBLIG-PBT-3: per-post-clause tier profile. Symmetric to
-- 'aggregateTiersPre'. PBT-derived 'DLTested' evidence is structurally
-- post-only (proposal §4 side condition 6); this aggregate is the one the
-- downstream H1-Assurance discriminator should consume.
aggregateTiersPost :: [TrustEntry] -> TierProfile
aggregateTiersPost entries =
  -- OBLIG-PBT-5a: demote joint-only DLTested to DLAsserted before classify.
  -- This is the aggregate the H1-Assurance discriminator consumes; joint
  -- credit must not inflate 'tpTested' here.
  let classify e = entryHeadlineLevel e  -- COVERAGE-TIER: shared per-function tier
  in classifyToProfile classify entries

-- | Shared classification kernel for the three aggregate functions.
-- An entry whose classification is 'DLAsserted' increments 'tpAsserted' and
-- nothing else. TRUST-CC-1 collapsed the lattice to a chain, so there is no
-- longer an incomparable pair to meet at bottom.
classifyToProfile :: (TrustEntry -> Maybe DisplayLevel) -> [TrustEntry] -> TierProfile
classifyToProfile classify entries =
  let verified        = length [e | e <- entries, isVer (classify e)]
      tested          = length [e | e <- entries, isTst (classify e)]
      testedJoint     = length [e | e <- entries, isTJ  (classify e)]  -- OBLIG-PBT-5b
      asserted        = length [e | e <- entries, isAss (classify e)]
      noContract      = length [e | e <- entries, classify e == Nothing]
  in TierProfile
       { tpVerified        = verified
       , tpProved          = 0
       , tpTested          = tested
       , tpTestedJoint     = testedJoint
       , tpAsserted        = asserted
       , tpNoContract      = noContract
       }
  where
    isVer (Just dl) = isVerifiedLevel dl
    isVer _         = False
    isTst (Just DLTested{}) = True
    isTst _                 = False
    isTJ (Just DLTestedJoint{}) = True   -- OBLIG-PBT-5b
    isTJ _                      = False
    isAss (Just DLAsserted) = True
    isAss _                 = False

-- ---------------------------------------------------------------------------
-- Formatting (human-readable)
-- ---------------------------------------------------------------------------

-- | TRUST-REPORT-GATE-1: 'formatTrustReport' plus one line counting the records
-- the read check discarded (key mismatch), when there are any. A reader can then
-- tell "no record" from "a record that no longer matches the source".
formatTrustReportWith :: [Name] -> TrustReport -> Text
formatTrustReportWith discarded report =
  formatTrustReport report
  <> (if null discarded then ""
      else "records discarded (key mismatch): " <> T.pack (show (length discarded))
           <> " (" <> T.intercalate ", " discarded <> ")\n")

formatTrustReport :: TrustReport -> Text
formatTrustReport report =
  let header = "Trust Report"
      separator = T.replicate 60 "─"
      entryLines = concatMap (formatEntry (trBodyFallback report))
                             (sortOn teName (trEntries report))
      suppressionLines = formatSuppressions (trSuppressions report)
      summaryLines = formatSummary (trSummary report)
      staleLines = case trStaleDowngrades report of
                     []  -> []
                     dgs -> "" : "PBT staleness:" : map ("  ⚠ " <>) dgs
      -- OBLIG-PBT-5a: surface joint witnesses in text mode so reviewers can
      -- see which subjects share a property body before scrutinising the
      -- summary's 'tested' delta.
      jointLines = case trJointWitnesses report of
                     []  -> []
                     grs -> "" : "Joint PBT witnesses:" :
                            map (\(h, subs) -> "  ⊗ " <> shortHash h
                                            <> " ⇒ " <> T.intercalate ", " subs) grs
      -- REC-PARTIAL-MARK: surface recursive-cycle members whose posts hold only
      -- at partial correctness (termination unverified), matching the report-level
      -- section style of 'staleLines'/'jointLines' (formatEntry has no report handle).
      partialLines = case Set.toList (trPartialFns report) of
                       []  -> []
                       fns -> "" : "Termination-unverified (recursive, partial correctness):" :
                              map ("  ↻ " <>) (sortOn id fns)
      -- HEADLINE-TERM-1: callers that are not cycle members themselves but
      -- whose proof still assumes a cycle terminates.
      termCallerLines = case [ (n, v) | (n, v) <- Map.toList (trTermAssumed report), n /= v ] of
                          []  -> []
                          nvs -> "" : "Proved only if a called function terminates:" :
                                 map (\(n, v) -> "  ↳ " <> n <> " (via " <> v <> ")") nvs
      -- DISCLOSE-ROW-1: name the open '[SPEC]' rows this program's surface
      -- touches. Section style matches 'partialLines'; the reader learns the
      -- gap here instead of from the roadmap table.
      openRowLines = case trOpenSpecRows report of
                       []  -> []
                       rows -> "" : "Specified but not enforced (open roadmap rows this program touches):" :
                               map (\r -> "  ⚑ " <> osrTag r <> " — " <> osrSurface r
                                        <> ": " <> osrDisclosure r) rows
      -- MODE-CLI-1: one line, only for a module with a cli def-main.
      entryLoopLines
        | trUnboundedEntryLoop report =
            [ "Entry loop: :mode cli runs until :done? holds; its termination is not checked (unbounded_entry_loop)." ]
        | otherwise = []
  in T.unlines ([header] ++ entryLoopLines ++ [separator] ++ entryLines ++ suppressionLines ++ staleLines ++ jointLines ++ partialLines ++ termCallerLines ++ openRowLines ++ [separator] ++ summaryLines ++ determinacyLines report)

-- | Display the leading 12 hex chars after the 'sha256:' prefix; the full
-- hash remains in the JSON emit.
shortHash :: Text -> Text
shortHash h
  | "sha256:" `T.isPrefixOf` h = "sha256:" <> T.take 12 (T.drop 7 h) <> "…"
  | otherwise                  = T.take 16 h <> "…"

formatEntry :: Map Name (Text, [Text]) -> TrustEntry -> [Text]
formatEntry bodyFallback e =
  let preLbl  = maybe "—" (dlLabel . erDisplayLevel) (tePre e)
      postLbl = maybe "—" (dlLabel . erDisplayLevel) (tePost e)
      line1   = "  " <> teName e <> ":"
      -- TRUST-CC-1: the marker sits ON the post, beside the tier it qualifies,
      -- so a reader separates "assumed, the body left the fragment" from
      -- "assumed, never examined" without leaving the line. The cause is
      -- rendered as well as the labels: the cause is the closed
      -- FALLBACK-REASON-CONST-1 vocabulary and is the stabler of the two.
      fallbackNote = case Map.lookup (teName e) bodyFallback of
        Nothing            -> ""
        Just (cause, lbls) ->
          "   [body_fallback: " <> cause
            <> (if null lbls then "" else "; " <> T.intercalate ", " lbls)
            <> "]"
      line2   = "    pre:  " <> preLbl <> "  |  post: " <> postLbl <> fallbackNote
      -- GENERICS-1 (verification step 8): an uninstantiated generic.
      genericLines = maybe [] (\g -> ["    generic: " <> g]) (teGenericNote e)
      sourceLines = catMaybes
        [ (tePre e >>= erSource) >>= \s -> Just ("    source (pre):  " <> s)
        , (tePost e >>= erSource) >>= \s -> Just ("    source (post): " <> s)
        ]
      depLines = map (\d -> "    ↳ calls " <> tdName d <> " (pre: "
                           <> maybe "—" dlLabel (tdPreLevel d)
                           <> ", post: " <> maybe "—" dlLabel (tdPostLevel d) <> ")")
                     (teDeps e)
      driftLines = map ("    ⚠ " <>) (teDrifts e)
      -- RESP-FACT-1 (§12): one line per assumed fact, naming the premise case.
      -- FS-STAT-1: a codegen-determined fact is an AXIOM. Its premise is not
      -- proved anywhere, so the line must say what the verdict rests on. A
      -- program-determined fact names a discharged premise and needs no such
      -- note. Leaving the two indistinguishable is the TRUST-AXIOM failure,
      -- inside the mechanism that first disclosed that class.
      assumedNote a
        | afCategory a == "codegen-determined" =
            " (ASSUMED, not proved: it rides codegen_semantics_version)"
        | otherwise = ""
      assumedLines = map (\a -> "    ≈ assumes " <> afTag a <> " ⇒ " <> afBuiltin a <> "/" <> afArm a
                                <> " " <> afPredicate a <> " [" <> afCategory a
                                <> "; premise: " <> afPremise a <> "]" <> assumedNote a)
                         (teAssumedFacts e)
      -- TRUST-AXIOM: one line per sealed-builtin axiom. The note repeats
      -- 'assumedNote' verbatim, because the two rows disclose the same class
      -- and a reader must not have to learn two phrasings for one fact.
      -- AoC B5 (D10): a row with a "bound" part says so inside the brackets,
      -- so a reader tells a length bound from an exact lemma; the ASSUMED
      -- note stays at the end.
      axiomLines = map (\a -> "    ≈ assumes " <> baBuiltin a <> " " <> baPredicate a
                              <> " [" <> baCategory a <> "; stamp: " <> baStamp a
                              <> boundMark a <> "]"
                              <> " (ASSUMED, not proved: it rides codegen_semantics_version)")
                       (teBuiltinAxioms e)
      boundMark a
        | any ((== "bound") . fst) (baConjuncts a) = "; bound"
        | otherwise                                = ""
      -- TRUST-AXIOM: inherited rows read differently from own rows, so the
      -- verb differs. "inherits" names a dependency the reader must follow to
      -- the origin; "assumes" names one this body took on itself.
      inheritedLines = map renderInherited (teInheritedAxioms e)
      renderInherited a = case iaBuiltin a of
        Just b  -> "    ≈ inherits " <> b <> " via " <> iaOrigin a
                     <> " [codegen-determined; stamp: codegen_semantics_version]"
                     <> " (ASSUMED, not proved: it rides codegen_semantics_version)"
        Nothing -> "    ? inherits from " <> iaOrigin a
                     <> " [axiom set UNRECORDED: that callee's sidecar predates the"
                     <> " disclosure, so its assumed set is unknown, not empty]"
      -- TRUST-AXIOM family C: one line naming the families, not one per fact.
      -- The facts are injected per occurring term, so a per-fact line would
      -- scale with the body while saying the same thing each time.
      groundLine
        | null (teGroundFacts e) = []
        | otherwise =
            [ "    ≈ assumes ground facts [" <> T.intercalate ", " (teGroundFacts e)
                <> "; codegen-determined; stamp: codegen_semantics_version]"
                <> " (ASSUMED, not proved: it rides codegen_semantics_version)" ]
      -- FFI-TRUST-TEXT-1 (D9): one line per Hackage export the verdict rests
      -- on, the rows the JSON renderer emits as @ffi_assumptions@. The verbs
      -- follow the axiom rows: "assumes" for an export this body calls,
      -- "inherits ... via" for one reached through a callee. The @haskell.@
      -- prefix repeats the import spelling, so the export does not read as an
      -- LLMLL module function.
      ffiNote = " (ASSUMED, not proved: a Hackage export, taken as deterministic within one run at the declared type (equal arguments give equal results), total, and with no hidden effects)"
      ffiLines = map renderFfi (teFfiAssumptions e)
      renderFfi a
        | faOrigin a == teName e =
            "    ≈ assumes haskell." <> faPackage a <> " export " <> faExport a <> ffiNote
        | otherwise =
            "    ≈ inherits haskell." <> faPackage a <> " export " <> faExport a
              <> " via " <> faOrigin a <> ffiNote
  in [line1, line2] ++ genericLines ++ sourceLines ++ depLines ++ driftLines ++ assumedLines
       ++ axiomLines ++ inheritedLines ++ groundLine ++ ffiLines

formatSummary :: TrustSummary -> [Text]
formatSummary s =
  [ "Summary:"
  , "  verified:         " <> tshow (tsVerified s)
  , "  tested:           " <> tshow (tsTested s)
  , "  asserted:         " <> tshow (tsAsserted s)
  , "  no contract:      " <> tshow (tsNone s)
  ] ++ if tsDrifts s > 0
       then ["  ⚠ epistemic drifts: " <> tshow (tsDrifts s)]
       else []

-- | v0.6: Format weakness-ok suppressions section.
formatSuppressions :: [(Name, Text)] -> [Text]
formatSuppressions [] = []
formatSuppressions supps =
  ["", "Intentional Underspecification:"]
  ++ map (\(name, reason) -> "  ⊘ " <> name <> " — \"" <> reason <> "\"") supps

-- ---------------------------------------------------------------------------
-- Formatting (JSON)
-- ---------------------------------------------------------------------------

-- | JSON emit for the trust report. Emit-only — no parser ingests this; round-trip
-- is JSON-level (re-decode as 'Value'), not Haskell-level.
--
-- BUG-5 (v0.14.3): was 'T.pack . BLC.unpack . encode' -- 'encode' produces
-- UTF-8 bytes, but 'Data.ByteString.Lazy.Char8.unpack' reinterprets each byte
-- as a Latin-1 codepoint (not a UTF-8 decode), so any multi-byte UTF-8
-- sequence (e.g. '§' -> 0xC2 0xA7) becomes two separate high codepoints in
-- the resulting Text; re-encoding that Text as UTF-8 downstream then
-- double-encodes it into mojibake ('§' -> "Â§"). 'encodeToLazyText' builds
-- Text directly from the aeson 'Value' with no byte-level round-trip, so it
-- cannot suffer this class of corruption.
formatTrustReportJson :: TrustReport -> Text
formatTrustReportJson = formatTrustReportJsonWith []

-- | TRUST-REPORT-GATE-1 (1.10.0): 'formatTrustReportJson' plus the names of the
-- records the read check discarded (key mismatch). The key is emitted only when
-- the list is non-empty, so every other report keeps its shape.
formatTrustReportJsonWith :: [Name] -> TrustReport -> Text
formatTrustReportJsonWith discarded report =
  TL.toStrict . encodeToLazyText $ object $
    [ "trust_report_version" .= trustReportEmitVersion
    , "entries"      .= map entryJson (trEntries report)
    , "summary"      .= summaryJson (trSummary report)
    , "tier_profile"      .= tierProfileJson (trTierProfile     report)
    -- OBLIG-PBT-3 (1.1.0): parallel per-clause aggregates. Existing v1.0.0
    -- consumers ignore unknown keys; new consumers may read either profile.
    , "tier_profile_pre"  .= tierProfileJson (trTierProfilePre  report)
    , "tier_profile_post" .= tierProfileJson (trTierProfilePost report)
    , "suppressions"      .= map suppJson (trSuppressions report)
    , "stale_downgrades"  .= trStaleDowngrades report
    -- OBLIG-PBT-5a (v0.10.7): additive joint-witness emit. No
    -- 'trust_report_version' bump per the 2026-05-23 critique-triage
    -- routing; existing v1.1.0 consumers ignore the new key.
    , "joint_pbt_witnesses" .= map jointWitnessJson (trJointWitnesses report)
    -- INT-1 (v0.10.8): top-level list of body-faithful functions whose verified
    -- evidence carries unbounded-Int arithmetic. Strict-verified-core consumers
    -- refuse these; non-strict consumers see the flag per-entry below.
    -- 'trust_report_version' stays "1.1.0" per the additive-field precedent at
    -- :712 — readers ignore unknown keys, the JSON shape grows monotonically.
    , "overflow_tainted_fns" .= [ teName e
                                | e <- trEntries report
                                , taintedFns e
                                ]
    -- VERIFY-RPT-1 (1.3.0): top-level list of refuted functions (body VC the
    -- solver reported UNSAFE). Verify-time only; empty on a solver-less render.
    , "refuted_fns" .= Set.toList (trRefutedFns report)
    -- REC-DESCENT (v0.14.25): measure-not-decreasing functions (verify-time only).
    , "measure_not_decreasing_fns" .= Set.toList (trMeasureNotDecreasingFns report)
    -- REC-PARTIAL-MARK (1.5.0): recursive-cycle members verified only at partial
    -- correctness (termination unverified). Derived from the call-graph SCC, so
    -- unlike 'refuted_fns' it is populated even on a solver-less render.
    , "partial_fns" .= Set.toList (trPartialFns report)
    -- HEADLINE-TERM-1 (1.7.0): the reflexive caller closure of the undischarged
    -- cycles, each with the function it reaches.
    , "termination_assumed_fns" .= [ object ["name" .= n, "via" .= v]
                                   | (n, v) <- Map.toList (trTermAssumed report) ]
    -- DISCLOSE-ROW-1: open '[SPEC]' roadmap rows this program's surface touches.
    -- Derived from the live statements, so it is present on every report path.
    -- Additive key, no 'trust_report_version' change (the 'partial_fns'
    -- precedent above).
    , "open_spec_rows" .= map openSpecRowJson (trOpenSpecRows report)
    -- F-001 (adv-spec-weaken-0): module-level '(spec-entropy :intentional)'
    -- density + threshold + fired flag. No 'trust_report_version' bump, same
    -- additive-field precedent as 'joint_pbt_witnesses'/'overflow_tainted_fns'
    -- above — existing consumers ignore the new key.
    , "over_annotation" .= overAnnotationJson (trOverAnnotation report)
    -- EFFECT-RESP: module-level harness assumptions. No 'trust_report_version'
    -- bump, same additive-field precedent as the three keys above. Empty (and
    -- so inert) for any module without a console def-main.
    , "harness_assumptions" .= trHarnessAssumptions report
    ] ++
    -- MODE-CLI-1 (1.9.0): only-on-true, so a console or library report keeps
    -- its shape. Informational; it feeds no tier and no admission.
    [ "unbounded_entry_loop" .= True | trUnboundedEntryLoop report ] ++
    -- TRUST-REPORT-GATE-1 (1.10.0): only when non-empty.
    [ "discarded_records" .= discarded | not (null discarded) ] ++
    -- CLAUSE-WELLDEF-1 (1.11.0): only when non-empty, verify-time only.
    [ "ill_defined_fns" .= Set.toList (trIllDefinedFns report) | not (Set.null (trIllDefinedFns report)) ]
  where
    overAnnotationJson oai = object
      [ "ratio"     .= oaiRatio oai
      , "threshold" .= oaiThreshold oai
      , "warning"   .= oaiFired oai
      ]
    -- INT-1: an entry is overflow-tainted at the report level iff any of its
    -- evidence records carries the flag. Today the flag only lives on the
    -- DLVerified body-faithful post (the only site that emits it in Main.hs);
    -- the predicate is written generally so future placements (e.g. pre on a
    -- call-site VC) compose naturally.
    taintedFns e = any erOverflowTainted (maybeERs e)
    maybeERs e   = maybeToList (tePre e) ++ maybeToList (tePost e)
    -- TRUST-PRE: the headline tier = the Position-B post-side level, with the
    -- OBLIG-PBT-5a joint-only demotion applied, identical to 'computeSummary'.
    headlineLevel e = entryHeadlineLevel e  -- COVERAGE-TIER: shared per-function tier
    entryJson e = object $
      [ "name"       .= teName e
      , "pre_level"  .= fmap (dlLabel . erDisplayLevel) (tePre e)
      , "post_level" .= fmap (dlLabel . erDisplayLevel) (tePost e)
      , "dependencies" .= map depJson (teDeps e)
      , "drifts"     .= teDrifts e
      ] ++
      maybe [] (\s -> ["pre_source" .= s]) (tePre e >>= erSource) ++
      maybe [] (\s -> ["post_source" .= s]) (tePost e >>= erSource) ++
      -- SRC-CONJ-1: per-conjunct provenance arrays (author order; null for an
      -- unsourced conjunct), emitted only when the side was authored as
      -- multiple clauses — single-clause entries keep the scalar shape above
      -- byte-identically. RFC-COV-1 indexes against this order.
      (case tePre e of
         Just er | not (null (erSources er)) -> ["pre_sources" .= erSources er]
         _ -> []) ++
      (case tePost e of
         Just er | not (null (erSources er)) -> ["post_sources" .= erSources er]
         _ -> []) ++
      -- TRUST-PRE (Position B): the consumer-facing 'effective_level' HEADLINE is
      -- the post-side tier (same classification the summary counts), so a
      -- pre-bearing post-verified function reads 'verified' here — and so does a
      -- caller that discharged that callee's pre, since the transitive-callee meet
      -- now folds the callee's POST, not its pre-inclusive level. Neither the own
      -- pre nor a transitive callee's pre floors this. (Refutation propagation is
      -- independent: 'refutedClosure' keys on the call graph 'teDeps', not on this
      -- tier, so 'depends-on-refuted' is unaffected by the pre exclusion.)
      maybe [] (\l -> ["effective_level" .= dlLabel l]) (headlineLevel e) ++
      -- OBLIG-PBT-5a: per-entry joint-post flag, emitted only when true.
      [ "joint_pbt_witness" .= True | teJointPostWitness e ] ++
      -- INT-1 (v0.10.8): per-entry overflow-taint flag, emitted only when
      -- True on any clause. Mirrors the joint-witness emit shape (only-on-true)
      -- so unchanged trust-report JSON for non-tainting fns stays byte-identical.
      [ "overflow_tainted" .= True | taintedFns e ] ++
      -- VERIFY-RPT-1 (1.3.0): per-entry refuted flag, emitted only when true,
      -- mirroring the only-on-true shape so non-refuted JSON stays byte-identical.
      [ "refuted" .= True | Set.member (teName e) (trRefutedFns report) ] ++
      -- REC-PARTIAL-MARK (1.5.0): per-entry partial-correctness flag, only-on-true,
      -- mirroring the 'refuted' shape so non-recursive entries stay byte-identical.
      -- Orthogonal to 'refuted'/'overflow_tainted' — a refuted recursive fn shows
      -- both. Informational; does not touch 'effective_level'.
      [ "termination_unverified" .= True | Set.member (teName e) (trPartialFns report) ] ++
      -- GENERICS-1 (verification step 8): only-when-present.
      [ "generic" .= g | Just g <- [teGenericNote e] ] ++
      -- IMAGE-LIB-1 (1.13.0): only-when-present, so a report without
      -- --determinacy keeps its shape.
      [ "post_exact" .= b | Just b <- [tePostExact e] ] ++
      -- HEADLINE-TERM-1 (1.7.0): only-on-true, the same shape.
      [ "termination_assumed" .= True | Map.member (teName e) (trTermAssumed report) ] ++
      -- TRUST-CC-1: per-entry body-fallback marker, only-when-present so an
      -- entry without one stays byte-identical. Orthogonal to the tier: it
      -- never touches 'effective_level'. Absent on a report path that did not
      -- run the emitter, where its absence is not a claim of proof.
      [ "body_fallback" .= object
          [ "cause"     .= cause
          , "constructs" .= lbls
          ]
      | Just (cause, lbls) <- [Map.lookup (teName e) (trBodyFallback report)] ] ++
      [ "measure_not_decreasing" .= True | Set.member (teName e) (trMeasureNotDecreasingFns report) ] ++
      -- CLAUSE-WELLDEF-1 (1.11.0): only-on-true, the same shape.
      [ "ill_defined" .= True | Set.member (teName e) (trIllDefinedFns report) ] ++
      -- TRUST-PRE (1.4.0): per-entry caller-obligation axis. Emission discipline
      -- is the OPPOSITE of 'refuted': present whenever a 'requires' exists, on
      -- EVERY path (solver-less, sidecar-reload), and persisted. The co-located
      -- 'carries_caller_obligations' boolean is the cheapest single-field
      -- self-scoping read — it exposes the conditionality without touching the
      -- 'effective_level' tier (which stays 'verified'). The predicate list sits
      -- one field deeper for the consumer that needs to discharge it.
      [ "carries_caller_obligations" .= not (null (teCallerObligations e)) ] ++
      [ "caller_obligations" .= map callerObligationJson (teCallerObligations e)
      | not (null (teCallerObligations e)) ] ++
      -- RESP-FACT-1 (§12): per-entry assumed-fact rows, only-when-present so a
      -- report outside a requesting module stays byte-identical. Additive; no
      -- 'trust_report_version' change (the 'harness_assumptions' precedent).
      [ "assumed_facts" .= map assumedFactJson (teAssumedFacts e)
      | not (null (teAssumedFacts e)) ] ++
      -- TRUST-AXIOM: per-entry sealed-builtin axiom rows, only-when-present so
      -- a bytes-free and map-free report stays byte-identical. Additive; no
      -- 'trust_report_version' change (the 'harness_assumptions' precedent).
      [ "builtin_axioms" .= map builtinAxiomJson (teBuiltinAxioms e)
      | not (null (teBuiltinAxioms e)) ] ++
      -- TRUST-AXIOM: the transitively-inherited set, only-when-present on the
      -- same rule. Additive; no 'trust_report_version' change.
      [ "inherited_axioms" .= map inheritedAxiomJson (teInheritedAxioms e)
      | not (null (teInheritedAxioms e)) ] ++
      -- TRUST-AXIOM family C: additive, only-when-present, same rule.
      [ "ground_fact_families" .= teGroundFacts e
      | not (null (teGroundFacts e)) ] ++
      -- FFI-TIER1-1 (D9): additive, only-when-present, same rule.
      [ "ffi_assumptions" .= map ffiAssumptionJson (teFfiAssumptions e)
      | not (null (teFfiAssumptions e)) ] ++
      -- LT-CDP (v0.11): per-entry discriminative_axis. Emitted only on
      -- contracted entries; populated from 'trCDP report' when present,
      -- otherwise a single 'not-requested' warning so consumers see a uniform
      -- shape (proposal §5). The block is additive over v1.1.0 — consumers
      -- ignoring 'discriminative_axis' continue to work.
      [ "discriminative_axis" .= cdpAxisJson (Map.lookup (teName e) (trCDP report)) (Map.lookup (teName e) (trDecompMeet report))
      | tePre e /= Nothing || tePost e /= Nothing
      ] ++
      -- LT-PPR (v0.11): predicate enrichment fields — emitted only when a
      -- predicate-carrying ?proof-required clause is present. Additive over
      -- v1.2.0; consumers ignoring these fields continue to work.
      maybe [] (\f -> ["pre_predicate_form" .= f])  (tePre e  >>= erPredicateForm) ++
      maybe [] (\t -> ["pre_predicate_text" .= t])  (tePre e  >>= erPredicateText) ++
      maybe [] (\f -> ["post_predicate_form" .= f]) (tePost e >>= erPredicateForm) ++
      maybe [] (\t -> ["post_predicate_text" .= t]) (tePost e >>= erPredicateText) ++
      [ "pre_runtime_check_emitted"  .= True | maybe False erRuntimeCheckEmitted (tePre e)  ] ++
      [ "post_runtime_check_emitted" .= True | maybe False erRuntimeCheckEmitted (tePost e) ]
    depJson d = object
      [ "name"       .= tdName d
      , "pre_level"  .= fmap dlLabel (tdPreLevel d)
      , "post_level" .= fmap dlLabel (tdPostLevel d)
      ]
    summaryJson s = object
      [ "verified"         .= tsVerified s
      -- TRUST-CC-1: retired tier, required by the published schema. Always 0.
      , "contract_checked" .= (0 :: Int)
      , "tested"           .= tsTested s
      , "tested_joint"     .= tsTestedJoint s   -- OBLIG-PBT-5b (1.6.0)
      , "asserted"         .= tsAsserted s
      , "no_contract"      .= tsNone s
      , "drifts"           .= tsDrifts s
      ]
    -- v0.10.4 (R6d): tier-count aggregate, never scalarized.
    tierProfileJson tp = object
      [ "verified"         .= tpVerified tp
      , "proved"           .= tpProved tp
      -- TRUST-CC-1: retired tier, required by the published schema. Always 0.
      , "contract_checked" .= (0 :: Int)
      , "tested"           .= tpTested tp
      , "tested_joint"     .= tpTestedJoint tp   -- OBLIG-PBT-5b (1.6.0)
      , "asserted"         .= tpAsserted tp
      , "no_contract"      .= tpNoContract tp
      ]
    suppJson (name, reason) = object
      [ "name"   .= name
      , "reason" .= reason
      ]
    -- OBLIG-PBT-5a: emit one object per joint-witness grouping. 'subjects'
    -- lists the names whose post-clause evidence carries this hash; the
    -- order is deterministic (ascending) per 'buildJointWitnessGroups'.
    jointWitnessJson (h, subs) = object
      [ "hash"     .= h
      , "subjects" .= subs
      ]
    -- LT-CDP (v0.11): per-function discriminative_axis JSON block per
    -- proposal §5. 'Nothing' input means '--cdp' was not requested for this
    -- function; the emit substitutes a single 'not-requested' warning so the
    -- shape is uniform and consumers do not need to special-case the absence
    -- of the field. 'Just r' input populates the full block with score,
    -- candidate counts, distinguishing inputs, and typed warnings.
    -- Cascade L3(d) (Rev 8): the 'unvouched_cdp_meet' block nested inside each
    -- per-entry 'discriminative_axis'. Uniform shape (a "none" quality label +
    -- zeroed coverage when '--cdp' was not requested or no meet applies),
    -- matching the block's uniform-shape discipline.
    decompMeetJson mum = object
      [ "meet" .= object
          [ "label" .= maybe ("none" :: Text) dqLabel mq
          , "score" .= (mq >>= dqNumScore) ]
      , "weakest_fn"       .= (mum >>= umWeakestFn)
      , "floored_by_cycle" .= maybe False umFlooredByCycle mum
      , "coverage" .= object
          [ "measured"         .= maybe 0 umMeasured        mum
          , "unmeasured"       .= maybe 0 umUnmeasured      mum
          , "in_scope_total"   .= maybe 0 umInScopeTotal    mum
          , "excluded_vouched" .= maybe 0 umExcludedVouched mum
          , "excluded_fns"     .= maybe [] umExcludedFns    mum ] ]
      where mq = mum >>= umQualityMeet
    cdpAxisJson Nothing mum = object
      [ "score"                      .= Null
      , "basis"                      .= ("not-measured" :: Text)
      , "candidate_count"            .= (0 :: Int)
      , "satisfying_candidate_count" .= (0 :: Int)
      , "distinct_observed_behavior_count" .= (0 :: Int)
      , "excluded_candidate_count"   .= (0 :: Int)
      , "distinguishing_inputs"      .= ([] :: [Text])
      , "spec_entropy_annotation"    .= ("strict" :: Text)
      , "warnings"                   .= [cdpWarningLabel WarnNotRequested]
      -- CDP deep-dive Rev 5 (item 2): additive headline field — the typed
      -- flag/witness a consumer should read first, per the professor's
      -- flag-not-score recommendation; the graded 'score' is advisory.
      , "headline"                   .= cdpWarningLabel WarnNotRequested
      , "unvouched_cdp_meet"         .= decompMeetJson mum
      ]
    cdpAxisJson (Just r) mum = object
      [ "score"                      .= cdpScore r
      , "basis"                      .= ("observational-candidate-set" :: Text)
      , "candidate_count"            .= cdpCandidateCount r
      , "satisfying_candidate_count" .= cdpSatisfyingCount r
      -- CDP deep-dive Rev 5 (item 5): 'candidate_count' narrows post-fix to
      -- mean "type-compatible AND body-VC-translatable"; this field exposes
      -- how many type-compatible candidates were excluded as unreliable, so
      -- cross-version comparison doesn't need to infer the narrowing from
      -- 'basis' alone (which intentionally does not change — Ω's identity
      -- is unchanged, only which members were reliably checkable this run).
      , "excluded_candidate_count"   .= cdpExcludedCandidateCount r
      , "distinct_observed_behavior_count" .= cdpDistinctBehaviorCount r
      , "distinguishing_inputs"      .= cdpDistinguishingInputs r
      , "spec_entropy_annotation"    .= specEntropyLabel (cdpSpecEntropyAnnotation r)
      , "warnings"                   .= map cdpWarningLabel (cdpWarnings r)
      -- CDP deep-dive Rev 5 (item 2): first warning when any fired, else
      -- "measured" for a genuine 1<=s<b loose-contract score with no warning.
      , "headline"                   .= case cdpWarnings r of
                                           (w : _) -> cdpWarningLabel w
                                           []      -> "measured" :: Text
      , "unvouched_cdp_meet"         .= decompMeetJson mum
      ]

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

tshow :: Show a => a -> Text
tshow = T.pack . show
