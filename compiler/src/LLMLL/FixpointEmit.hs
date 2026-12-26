{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE PatternSynonyms #-}
{-# LANGUAGE ViewPatterns #-}
-- |
-- Module      : LLMLL.FixpointEmit
-- Description : Walk LLMLL typed AST → .fq constraint file + ConstraintTable.
--
-- D4: Decoupled verification backend.
--
-- Coverage: QF linear integer arithmetic only.
--   - Integer params / return types
--   - Linear pre/post predicates (+, -, =, <, <=, >=, >)
--   - Simple letrec termination measures (single-variable or constant)
--   - TSumType sort declarations
--
-- Non-linear sites (HProofRequired holes from D3) are skipped — the compiler
-- already flagged them; the verifier simply omits them from the .fq output.
--
-- FAITHFULNESS INVARIANT (v0.3, updated v0.8.0):
-- This module's output is trusted by --contracts=unproven. If emitFixpoint
-- reports SAFE for a contract, the runtime assertion for that contract must
-- be semantically redundant for all well-typed inputs. Any extension to
-- exprToPred must preserve this invariant: never translate a contract to a
-- weaker .fq constraint that the solver accepts trivially.
--
-- BODY-VC (v0.8.0):
-- When EmitOptions.emitBodyVCs is True, function bodies in the supported
-- QF-LIA fragment are translated to verification conditions via bodyToPredM.
-- Body VCs prove: P ∧ (result = ⟦body⟧) ⟹ Q (postcondition faithfulness).
-- Functions outside the fragment fall back to contract-only verification.
--
-- COMPOSITIONAL VERIFICATION (v0.9.0, COMP-0 Rev 2):
-- When a function f calls a contracted function g, the emitter uses
-- assume-guarantee reasoning: f must PROVE g's precondition (obligation)
-- and may ASSUME g's postcondition (hypothesis). Recursive functions'
-- own body VCs are excluded; callers may use assume-guarantee against
-- recursive functions' contracts with trust degradation via evidenceMeet.

--
-- NAME-RESOLVE-1 A2: the emitter reads builtin NODES
-- --------------------------------------------------
-- Inside this module a builtin is an 'EPrim' node ("LLMLL.Resolve"), and an
-- 'EApp' or 'EVar' is a user name. The other modules still build and read the
-- form the parsers write, so every export below that reads an expression, a
-- contract, statements or a module cache resolves its input, and every export
-- that returns one returns the parsers' form ('legacyExpr'). An internal
-- function on resolved trees that has an exported twin carries the suffix @R@.
-- Where the names in scope come from:
--
--   scope source              | exports
--   --------------------------|------------------------------------------------
--   the statement itself      | emitFixpoint, emitFixpointWith,
--   ('resolveProgram')        | emitFixpointWithCache, buildContractEnv,
--                             | buildContractEnvWith, seedImportedContracts,
--                             | cacheAwareContractEnv, buildKeyEnv
--   parameters (and @result@) | contractArrGuardsBlock, contractSigGuardsBlock,
--                             | boolMapClauseUnsafe, bodyRefusalLabels (and the
--                             | callee set)
--   'SortEnv' and 'ContractEnv' | bodyToPredFrom, bodyToPredFromR,
--   keys                      | bodyToPredFromRS
--   the predicate's binder    | paramRefinementPieces, payloadRefinement
--   (the alias map)           |
--   none: only application    | exprToPred, exprToPredWD, assumedPostWD,
--   heads are resolved        | measureToPred, sigmaAutoPred, wdSiteText,
--   ('resolveApplied')        | exprHasVarProduct, exprHasVarDiv, bitExact,
--                             | contractMentionsArrOp, exprMentionsArrOp,
--                             | refusedConstructs, extractQualifiers,
--                             | aNormalizeBody, isPureIfArm, measureArgVars,
--                             | markIntBuiltins, bodyHasOverflowArith,
--                             | mapRetChain
--   not needed: reads no      | augmentContractPre, augmentContractPost (they
--   builtin name, or reads    | join given clauses), cacheAwareAliasMap,
--   both forms alike          | exprToSExpr, alphaCanonExpr, renderCallSite,
--                             | renameVar, resolveAllRefinements, hasHole,
--                             | exprBinders, localBinderNames, fnArgMayStop,
--                             | scopedContractEnv, markCtorRefs,
--                             | markBodyCtorRefs, markTailArrLeaves,
--                             | resolveQualCtors, desugarCtorValues,
--                             | desugarCtorValuesA, isConstructorDependent
--
-- 'augmentContractPreR' is exported in the resolved form, for unit tests only.

module LLMLL.FixpointEmit
  ( -- * Top-level emitter
    emitFixpoint
  , emitFixpointWith
  , emitFixpointWithCache         -- xmod-ag: cross-module assume-guarantee body-VC
    -- * Configuration
  , EmitOptions(..)
  , defaultEmitOptions
    -- * Result
  , EmitResult(..)
  , DetPending(..)                -- IMAGE-LIB-1: one recorded determinacy VC
  , buildDeterminacyFile          -- IMAGE-LIB-1: the determinacy .fq, apart from the main file
  , determinacyResultNames        -- IMAGE-LIB-1: its two result binders
  , exactPostsOf                  -- IMAGE-LIB-1: the fail-closed reading of its solver answer
  , FallbackCause(..)
  , renderFallbackCause
  , BuiltinAxiom(..)              -- TRUST-AXIOM: one sealed-builtin axiom a function's evidence rests on
  , sealedAxiomBuiltins           -- TRUST-AXIOM: the builtins whose assumed post is an axiom
  , abstractedBuiltins            -- ABSTRACTION-VERDICT-1 clause 1: partially reflected builtins
  , boolMapClauseUnsafe           -- B5-ADV-RESIDUE-1 item 3 (aoc-sound1 D5): the bool leg of mapClauseBlocked
  , exactSealedBuiltins           -- CALL-RESULT-MARK-1 (C6): the sealed builtins with an exact reflection
  , bytesCallNames                -- BYTES-UNSIZED-1: the step-3 byte operations the ANF pass hoists
  , containerCallNames            -- AoC B5 (D5): the container builtins the ANF pass hoists
  , exactBitBuiltins              -- BITWISE-1: the names with an exact reflection
  , paramRefinementPieces         -- LAMBDA-BYTES-LEN-1: the trust report's implicit pre reads this list (TrustReport.implicitParamPre)
  , BitExact(..), bitExact, bitExactTerm  -- BITWISE-1: the exact-form recognizer (unit tests)
  , injectRangeFactsLabeled       -- TRUST-AXIOM family C: facts plus the families they belong to
  , envMeasureTerms               -- BUILTIN-PRE-LET-1: measure terms of the env binders a constraint reads
  , arrayTheorySyms               -- FQ-FREEVAR-GUARD-1: the solver's interpreted symbols
  , selfEqReft                    -- FQ-NAME-COLLIDE-1: { v : s | v = t } without capture
  , hasHole                       -- FALLBACK-CENSUS-1: shared hole walker (defined in Syntax)
  , refusedConstructs             -- FALLBACK-CENSUS-1: per-clause refusal labels
  , sigmaAutoPred                 -- MUL-VAR-1 Rev 3b: the contract channel minus products
  , exprHasVarProduct             -- MUL-VAR-1 Rev 3b: a product of two non-constant terms
  , exprHasVarDiv                 -- DIV-VAR-1: a division by a divisor that is not ground
  , exactDivBuiltins              -- DIV-VAR-1: the exact division arms (unit tests)
  , measureToPred                 -- MUL-VAR-1, DIV-VAR-1: what a measure may hold (unit tests)
  , assumedPostWD                 -- DIV-VAR-1 F1: a callee post as a caller assumes it (unit tests)
  , productPass, ProductPass(..)  -- DIV-WD-REFUTE-LOST-1: the product pass and its refute-only copies (unit tests)
  , firstGroundDivisorBelow1      -- DIV-WD-REFUTE-LOST-1: the fallback text's constant divisor
  , extractQualifiers             -- DIV-VAR-1: a division gives no qualifier (unit tests)
  , bodyRefusalLabels             -- SHELL-FALLBACK-SILENT-1: per-body refusal labels
  , aNormalizeBody                -- AND-GUARD-PRE-1: unit tests read the lowering
  , measureArgVars                -- AoC B4 DECREASES-IF-GUARD-1 (unit tests)
  , isPureIfArm                   -- AoC B4 R2 (PATH-CAP-TERM-1): the one purity predicate (unit tests)
  , joinPureIf                    -- AoC B4 R2: the join of a pure let-bound if (unit tests)
  , anfCallNames                  -- AoC B4 R2: the call set aNormalizeBody and isPureIfArm share
  , arrTypeRelevant               -- AoC B4 MAP-IF-1 (D8): the gate's type leg, shared with the classifier mirrors
  , markTailArrLeaves             -- AoC B4 MAP-IF-1 (D9 (a)): the tail-leaf marker (unit tests)
  , classifyResultArms            -- SHELL-FALLBACK-SILENT-1: re-export, defined in Syntax
  , classifyNArmAdtArms           -- SHELL-FALLBACK-SILENT-1: re-export, defined in Syntax
  , evalClosedFQ                  -- POST-SELF-EQ-1: the closed and reflexive goal decider (unit tests)
  , foldClosedFQ                  -- DECREASES-LIT-COMPONENT-1: the descent goal folder (unit tests)
    -- * Alias map (v0.8.0)
  , AliasMap
  , buildAliasMap
  , isIntLike
    -- * Body-VC types (exported for testing)
  , BodyVC(..)
  , PreObl(..)   -- BYTES-TABULATE-1: the extra call-site obligations of a CallVC
  , LetBinding(..)
  , FlatPath
  , SortEnv
    -- * Compositional verification (v0.9.0)
  , ContractEnv
  , buildContractEnv
  , buildContractEnvWith         -- xmod-ag: explicit-alias-map variant
  , seedImportedContracts        -- xmod-ag: dual-keyed imported ContractEnv
  , cacheAwareAliasMap           -- xmod-cg-brief: merged local-wins alias map
  , cacheAwareContractEnv        -- xmod-cg-brief: entry ∪ imported ContractEnv
  , augmentContractPost          -- DEF-RET Unit 2: return-refinement → effective post
  , augmentContractPre           -- HASH-PRE-ASYM: the effective pre enters the evidence key
  , KeyEnv(..)                   -- HASH-PRE-ASYM: the emitter's per-program inputs, shared with the key
  , buildKeyEnv
  , buildSortEnv                 -- v0.10 (Language Team Correction 1)
  , applySubst
  , isConstructorDependent
  , collectCallPreObligations
    -- * Surface-expression rendering (OBLIG-D4: one definition, two consumers)
  , exprToSExpr
  , alphaCanonExpr
  , renderCallSite
    -- * Body-VC engine (exported for testing)
  , bodyToPredFrom
  , bodyToPredFromR
  , bodyToPredFromRS              -- SCRUT-UNLINKED-REFUTE-1: the MatchCtx entry point (unit tests)
  , flattenBodyVC
  , flattenBodyVCTagged          -- CALL-RESULT-MARK-1: the same paths, with guard and post atoms apart
  , collectLenDefs               -- ABSTRACTION-LEN-EXACT-1: each exact-length call result with its lemma
  , pathBranchSides              -- COMP-3b-general: structural branch provenance (localization)
  , collectBranchBinders         -- COMP-3b-general: match-binder tree-walk
  , collectCallSites             -- COMP-4 (b): call sites for payload-subtyping
  , collectBuiltinAxioms         -- TRUST-AXIOM: sealed-builtin axioms from the emitted BodyVC
  , collectCallBinders           -- ABSTRACTION-VERDICT-1: call-result binders and their callees
  , CallBinder(..)               -- CALLEE-POST-UNASSUMED-1: one call-result binder with both marks' inputs
  , addCongruence                -- CALL-CONGRUENCE-1: Ackermann facts over same-key call pairs
  , conjoinAll
  , congruenceFact
  , CongKey
  , payloadRefinement            -- COMP-4 (b): payload type → (bindingVar, pred)
  , payloadArms                  -- COMP-4 (b): payload types per arm key (n-arm sums)
  , admissibleDatatype           -- COMP-4 (a): acyclic-closure admissibility
  , sortableComponent            -- PAIR-RET-2: pair-component faithful-sortability
  , pairParamSorts               -- PAIR-GUARD-PROJ-1: pair params at their Pair2 sort
  , sccMembership                -- DESCENT-SCC-1: each cyclic function's own SCC
  , bytesParamSorts              -- BYTES-UNSIZED-1: byte params at the array sort (guards)
  , markIntBuiltins, exprBinders -- MINMAX-GUARD-1: the hole report marks guards as the verifier does
  , resultReturnUnsafe           -- COMP-4-RESULT: non-admissible Result-return firewall
  , typeToSortA                  -- COMP-4 (a): alias-aware sort (FQData for payload sums)
  , typeSorts                    -- CTOR-FIELD-SORT-1: a sum's data declaration
  , fieldSort                    -- CTOR-FIELD-SORT-1: a constructor field's declared sort
  , buildCtorSums                -- CTOR-FIELD-SORT-1: the mirror check reads the field map
  , typeToSort                   -- JSON-1: the opaque-carrier lowering test
  , scopedContractEnv            -- FN-SHADOW-1: per-function contract environment
  , localBinderNames             -- FN-SHADOW-1: binders that shadow top-level names
  , countPathsBounded
    -- * Contract translation (exported for testing)
  , exprToPred
    -- * CLAUSE-WELLDEF-1: the one clause walk and the one partial-precondition table
  , exprToPredWD
  , isWdClause                   -- CLAUSE-WELLDEF-1: re-exported from LLMLL.DiagnosticFQ
  , wdSiteText
  , wdGoalInContext              -- EXAMPLES-VERIFY-REGRESS-1
  , WDObl(..)
  , PartialOp(..)
  , partialPre
  , bytesSetSpec                 -- the bytes-set row of the table (unit tests)
  , mapRetChain, MapRetTree(..), MapRetStep(..)  -- the map-return presence step (unit tests)
  , lowerPatternLets             -- LET-PAT-HANG-1: pair patterns as projections (unit tests)
  , resolveKnownResult           -- SCRUT-RESULT-LET-1: a match on a known ok/err (unit tests)
    -- * Refinement resolution (exported for the refine feasibility gate, LLMLL.Feasibility)
  , resolveAllRefinements
  , resolveAliasTy
  , renameVar
    -- * STRLIT (exported for testing): literal interning + Stage-2 code-point length
  , strlitConst
  , strlitLen
    -- * LEVER-A3: classifier–emitter coherence (the §6.1 arbiter, shared with
    -- ObligationMining/ObligationAssembly so classification cannot drift from
    -- what this emitter actually reflects)
  , contractArrGuardsBlock
  , contractSigGuardsBlock
  , contractMentionsArrOp
  , exprMentionsArrOp
    -- * COMP-3b-general Phase 1 (exported for testing)
  , desugarCtorValues
  , desugarCtorValuesA
  , buildCtorTagMap
  , buildCtorSiblings
    -- * LAMBDA-MATCH-1 (AoC B5 step 9 adversary F4): the function-argument allow-list (exported for testing)
  , fnArgMayStop
    -- * UPPER-BINDER-VERIFY-1 (D8): constructor references (exported for testing)
  , markCtorRefs
  , markBodyCtorRefs
    -- * NAME-RESOLVE-1 A2: the joined clause in its resolved form (exported for testing)
  , augmentContractPreR
    -- * XMOD-CTOR-POST-1 (D5): qualified constructor values (exported for testing)
  , qualCtorMap
  , resolveQualCtors
    -- * INT-1 (v0.10.8): overflow taint scan
  , bodyHasOverflowArith
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import LLMLL.Builtin (Builtin(..), builtinSpelling, retiredSpellings, spellingsOf)  -- NAME-RESOLVE-1 A0, A1
import Data.IORef
import Data.Maybe (fromMaybe, mapMaybe, isJust, isNothing, catMaybes, listToMaybe)
import Data.List (nub, nubBy, partition, foldl', sortOn)
import Data.Function (on)
import Control.Monad (forM_, forM, when, unless)
import Control.Monad.State.Strict (State, evalState, get, put, MonadState)
import Control.Monad.Reader (ReaderT, runReaderT, ask, local, lift)
import Control.Applicative ((<|>))
import Data.Char (isDigit, isUpper, ord)
import Data.Bits ((.&.))
import Numeric (showHex)
import Data.Graph (stronglyConnComp, SCC(..))
import Data.Functor.Identity (Identity(..))

import LLMLL.Syntax
import LLMLL.Resolve (Resolved(..), resolveProgram, resolveExprIn, resolveApplied, assertResolved)
-- ADMIT-SHARED: the shared alias normalization + type-admissibility predicates.
-- Re-exported below (AliasMap, buildAliasMap, isIntLike, resolveAliasTy) so this
-- module's existing consumers are source-compatible.
import LLMLL.TypeAdmissibility
import LLMLL.FixpointIR
import LLMLL.ContainerLength (LemmaKind(..), LemmaRow(..), LemmaBuilder(..), lookupContainerLemma)
import LLMLL.Contracts (clauseGuardedOps)
import qualified LLMLL.ProductNF as PNF
import qualified LLMLL.ProductFacts as PF
import LLMLL.ProductFacts (hasProduct, hasVarDiv)
import LLMLL.DiagnosticFQ (ConstraintOrigin(..), ConstraintTable, isWdClause, FQVerifyResult(..))
import LLMLL.AbstractionCone (ConeRec(..), emptyConeRec, coneHits, payloadConeHits, PostFlows, valueSymbols, atomsOf, exactLengthBuiltins, lengthHeads, clause1SeedUFs, clause1SeedOwner)
import LLMLL.Diagnostic (Diagnostic(..), mkWarning, mkError, mkBodyFallbackWarning, mkDecreasesUndischarged, mkBodyFallbackProduct, ProductWhy(..))
import LLMLL.HoleAnalysis (buildCallGraph, tabulateGensScoped)
import LLMLL.GuardClassifier (classifyGuardM, lookupPredOp, lookupArithOp, constArithTerm, intBuiltinTag, reflectCompare, isReflectedCompare, reflectMinMaxAbs, projTerm)
-- RESP-FACT-1: the control-tag fact plan (refinement entries per requesting
-- def, premise sites, warnings). Pure; the checker already raised every error.
import LLMLL.RespFact (analyzeRespFacts, respFactPlanOrEmpty, RespFactPlan(..), PremiseSite(..), PremiseCase(..), RespFact(..), FactCategory(..), factCategoryName)

-- ---------------------------------------------------------------------------
-- Configuration (v0.8.0)
-- ---------------------------------------------------------------------------

-- | Options controlling what the emitter generates.
data EmitOptions = EmitOptions
  { emitBodyVCs :: Bool   -- ^ Emit body-faithful verification conditions
  , emitBodyVCTargets :: Maybe [Name]
      -- ^ R8 (incremental patch re-verify): when @Just names@, emit body-VC
      -- constraints ONLY for these functions. All functions' contracts are still
      -- registered (assume-guarantee context), so a targeted function's body-VC is
      -- byte-identical to the whole-module emission — only the untargeted functions'
      -- body-VCs are omitted. @Nothing@ (the default) = every function. Sound for a
      -- patch because a patch fills one function's body hole: contracts never change
      -- (contract-position holes are excluded from checkout, 'HoleAnalysis') and VCs
      -- are assume-guarantee modular ('FixpointEmit' has no cross-function body
      -- coupling), so only the patched function's body-VC differs.
  , emitProvedCallees :: Set.Set Name
      -- ^ DIV-POST-WD-EVIDENCE-1: the imported functions (qualified) whose post
      -- is proved, from the staleness-gated sidecars
      -- ('LLMLL.ProgramGraph.importProvedFns'). A caller assumes @d >= 1@ from
      -- a division in the post of a function in this set, and only @d /= 0@
      -- from any other callee ('assumedPostWD'). Empty by default, which is
      -- conservative.
  , emitDeterminacy :: Bool
      -- ^ IMAGE-LIB-1 (image-library-proposal Rev 4b, Part D): also build the
      -- determinacy VC of each body-faithful function, @pre ∧ post(r1) ∧
      -- post(r2) ⟹ r1 = r2@, into 'erDeterminacy'. It never enters
      -- 'erFQFile': the main .fq is the same with the flag on or off.
  } deriving (Show, Eq)

defaultEmitOptions :: EmitOptions
defaultEmitOptions = EmitOptions { emitBodyVCs = False, emitBodyVCTargets = Nothing, emitProvedCallees = Set.empty, emitDeterminacy = False }

-- | R8: is this function targeted for body-VC emission? @Nothing@ targets = all.
bodyVCTargeted :: EmitOptions -> Name -> Bool
bodyVCTargeted opts nm = case emitBodyVCTargets opts of
  Nothing    -> True
  Just names -> nm `elem` names

-- ---------------------------------------------------------------------------
-- Result
-- ---------------------------------------------------------------------------

-- | FALLBACK-REASON-CONST-1: why a function's body-VC was not emitted. One
-- constructor per decision that calls 'addBodyFallback'. The two 4096-path
-- caps share 'FallbackPathCap'; a whole-contract refusal is attributed to the
-- clause that caused it, or to 'FallbackContractSig' when a signature-level
-- guard refused it. The set is closed on purpose: a histogram over runs
-- needs buckets that do not drift. 'renderFallbackCause' is the wire form
-- ('fallback_reason' in the proof artifact, 'body_fallback_causes' in
-- 'verify --json').
data FallbackCause
  = FallbackContractPost   -- ^ the post clause left the fragment
  | FallbackContractPre    -- ^ the pre clause left the fragment
  | FallbackContractSig    -- ^ a signature-level guard refused the contract (CLASSIFY-MEASURE's three type-level guards)
  | FallbackBody           -- ^ no body-VC and no map-return tree: the body is outside QF-LIA
  | FallbackPathCap        -- ^ more than 4096 paths, either counter (§6.1)
  | FallbackMixedMapTail   -- ^ a map-returning body with a tail the split encoding cannot pin (§6.1)
  -- FALLBACK-CENSUS-1 (triage item i): an unfilled hole is not a body that left
  -- the fragment. Both used to report 'FallbackBody', so the first census read
  -- 245 scaffolds as fallbacks. The hole is decided first at all three sites a
  -- hole body can reach.
  | FallbackHole           -- ^ the body is (or contains) an unfilled hole: nothing is written to prove
  -- FALLBACK-CENSUS-1: a function with no post has no proof goal, so the body
  -- VC is not emitted. This used to report 'FallbackContractPost', a post that
  -- does not exist leaving a fragment it never entered. The census excludes
  -- these from the ratio's denominator, so the label must distinguish them.
  | FallbackNoPost         -- ^ no post clause (after DEF-RET return-refinement folding): no goal to prove
  -- MAP-RET-POST-1: the post reflects `result` through the split map encoding
  -- (result$has / result$val) on a path where the result binder is emitted
  -- SCALAR, so the components name nothing. The two decisions read different
  -- inputs: the post reflects off this function's own declared return type,
  -- while the binder follows the call-result marker's sort. Where they
  -- disagree the constraint carries a free variable and liquid-fixpoint
  -- answers `Crash` instead of a verdict. §5.3.3's exact-reflection rule says
  -- the residue routes to the fallback channel WHOLE; this cause is that
  -- route.
  | FallbackUnboundMapResult -- ^ the post reads `result` as a split map, but the result binder is scalar
  -- FQ-FREEVAR-GUARD-1: the general form of the defect above. A constraint names
  -- a symbol its own `conEnv` does not declare, so liquid-fixpoint answers
  -- `Crash` instead of a verdict. 'FallbackUnboundMapResult' is the one member
  -- caught at its own emission site; this cause is the boundary check that
  -- catches the rest, and it names no single mechanism because it is decided
  -- over the assembled file rather than over one translator's inputs.
  | FallbackUnboundSymbols -- ^ an emitted constraint names a symbol its environment lacks
  -- ABSTRACTION-VERDICT-1 (byte-io-proposal Rev 2, Part 0, clause 2): the
  -- solver answered UNSAFE, but every failing constraint of the function holds
  -- two or more call results of one callee in its environment. The VC gives
  -- each call a fresh result and no congruence, so the counterexample may need
  -- two equal calls to disagree, which no pure function does. The function is
  -- not reported refuted; it falls back and its post is assumed. Decided after
  -- the solver ran ('LLMLL.AbstractionVerdict'), never by the emitter. The
  -- callee rides 'erFallbackConstructs' as @abstraction:app:<callee>@, so this
  -- bucket stays one closed string.
  | FallbackAbstraction    -- ^ UNSAFE only through two or more unrelated calls to one callee
  -- CALLEE-POST-UNASSUMED-1 (post-conj-split professor review P1, P8): the
  -- solver answered UNSAFE, but every failing constraint of the function holds
  -- the result of a call whose callee post exists and was NOT assumed at that
  -- call (outside the fragment, or dropped by a call-site sort guard). The
  -- verifier dropped an authored hypothesis, so the counterexample may need a
  -- fact from that post and is not a disproof. Decided after the solver, on
  -- the same path as 'FallbackAbstraction'. The callee rides
  -- 'erFallbackConstructs' as @post-unassumed:app:<callee>@.
  | FallbackCalleePostUnassumed -- ^ UNSAFE only through calls whose callee post was not assumed
  | FallbackClauseWelldefUnproved -- ^ CLAUSE-WELLDEF-1: only a definedness obligation failed, and only over marked hypotheses
  -- FQ-NAME-COLLIDE-1: an emitted constraint holds two names the solver reads
  -- as one symbol ('fqNameCollisions'), so a SAFE answer may rest on two
  -- program values being identified. Decided over the assembled file, beside
  -- 'FallbackUnboundSymbols', and it takes the cause when both fire.
  | FallbackNameCollision  -- ^ an emitted constraint names two values with one solver symbol
  -- BYTES-TABULATE-1 (image-library-proposal Part B, "The generator is a
  -- callee"): the function's VC was answered, but it tabulates over a
  -- generator that is not body-faithful and verified (an imported one whose
  -- gated evidence is not fully verified, or a local one that fell back, was
  -- refuted, ill-defined or moved itself). T2 and T3 rest on the generator's
  -- contract and the buffer's content is the generator's, so the caller is not
  -- reported verified. Decided after the solver ('LLMLL.AbstractionVerdict',
  -- 'applyTabulateGenVerdict'); the construct is @tabulate-gen:<g>@.
  | FallbackTabulateGenUnverified -- ^ tabulates over a generator that is not verified
  deriving (Show, Eq, Ord, Enum, Bounded)

renderFallbackCause :: FallbackCause -> Text
renderFallbackCause FallbackContractPost = "contract-post-outside-fragment"
renderFallbackCause FallbackContractPre  = "contract-pre-outside-fragment"
renderFallbackCause FallbackContractSig  = "contract-signature-outside-fragment"
renderFallbackCause FallbackBody         = "body-outside-fragment"
renderFallbackCause FallbackPathCap      = "path-cap-exceeded"
renderFallbackCause FallbackMixedMapTail = "mixed-map-tail"
renderFallbackCause FallbackHole         = "unfilled-hole"
renderFallbackCause FallbackNoPost       = "no-post"
renderFallbackCause FallbackUnboundMapResult = "map-result-components-unbound"
renderFallbackCause FallbackUnboundSymbols   = "constraint-symbols-unbound"
renderFallbackCause FallbackAbstraction      = "abstraction-unsafe"
renderFallbackCause FallbackCalleePostUnassumed = "callee-post-unassumed"
renderFallbackCause FallbackClauseWelldefUnproved = "clause-welldef-unproved"
renderFallbackCause FallbackNameCollision = "fq-name-collision"
renderFallbackCause FallbackTabulateGenUnverified = "tabulate-gen-unverified"

-- | LEVER-A1: the array-theory operation symbols are INTERPRETED by the solver
-- (native map theory). Declaring them as UF constants would shadow the theory,
-- so the measure sweep excludes them, the same way it excludes datatype
-- constructors.
--
-- FQ-FREEVAR-GUARD-1 reads the same set for the opposite reason: these symbols
-- appear in constraints and no `constant` line declares them, so a scope check
-- that does not know them reports every map operation as a free symbol. Measured
-- on the tracked corpus: without this set the check flags 112 constraints across
-- 39 files, all of them verified today. This was a `let` binding inside the
-- emitter; it is top-level so that the check and the sweep read ONE definition,
-- and so that a test can read the same one rather than restating it.
--
-- The pin is `liquid-fixpoint-0.9.6.3.1` (scripts/fixpoint.stack.yaml). The
-- solver interprets more symbols than these three (the Set_ family, Map_union,
-- and others); this set lists what the emitter can actually produce, so a symbol
-- outside it cannot reach a constraint.
arrayTheorySyms :: Set.Set Text
arrayTheorySyms = Set.fromList ["Map_select", "Map_store", "Map_default"]

data EmitResult = EmitResult
  { erFQFile            :: FQFile           -- ^ the assembled .fq data structure
  , erFQText            :: Text             -- ^ .fq text ready to write to disk
  , erConstraintTable   :: ConstraintTable  -- ^ ID → origin (for DiagnosticFQ)
  , erSkipped           :: [Text]           -- ^ names of skipped non-linear functions
  , erBodyFaithfulFns   :: [Text]           -- ^ v0.8.0: functions with successful body VCs
  , erBodyFallback      :: [Text]           -- ^ v0.8.0: functions that fell back
  , erBodyFallbackCauses :: [(Text, FallbackCause)] -- ^ FALLBACK-REASON-CONST-1: the same functions, same order, each with the decision that sent it there
  , erFallbackConstructs :: [(Text, [Text])]      -- ^ FALLBACK-CENSUS-1: for a contract-side fallback, the constructs that refused it (empty for every other cause)
  , erDiagnostics       :: [Diagnostic]     -- ^ v0.8.0: path-limit warnings, etc.
  , erEmittedPre        :: [Text]           -- ^ v0.8.0: functions whose pre emitted a constraint
  , erEmittedPost       :: [Text]           -- ^ v0.8.0: functions whose post emitted a constraint
  , erCallPreFns        :: [Text]           -- ^ v0.9.0: functions that emitted call-pre obligations
  , erOverflowTaintedFns :: [Text]          -- ^ INT-1 (v0.10.8): body-faithful fns whose body uses unbounded-Int arithmetic
  , erMeasuredFns        :: [Text]          -- ^ REC-DESCENT: def-shells with a translatable k=1 decreases measure (the descent-discharge candidate set; on SAFE + whole-SCC-measured ⇒ termination-verified)
  , erBuiltinAxioms      :: [(Text, [BuiltinAxiom])] -- ^ TRUST-AXIOM: per function, the sealed-builtin axioms its body VC assumed
  , erGroundFactFamilies :: [(Text, [Text])]  -- ^ TRUST-AXIOM family C: per function, the ground-fact families its constraints assumed
  , erAbstracted         :: Map FQConstraintId Name
    -- ^ ABSTRACTION-VERDICT-1: each kept constraint that carries the
    -- abstraction mark, mapped to the first qualifying callee by name. Clause
    -- 2: the environment holds two or more distinct call results of one
    -- callee. Clause 1 (CALL-RESULT-MARK-1, byte-io-proposal Rev 2b): the
    -- environment holds a result of an 'abstractedBuiltins' callee AND the
    -- cone of influence of the partial results reaches the goal or a path atom
    -- ('LLMLL.AbstractionCone'). Metadata only: the .fq does not change.
    -- 'LLMLL.AbstractionVerdict' reads it after the solver ran.
  , erConeRecs           :: Map FQConstraintId ConeRec
    -- ^ CALL-RESULT-MARK-1 (condition C1): what each body-post, call-pre and
    -- descent site recorded about the constraint it built (call-post atoms,
    -- guard and pre atoms, let binders, injected atoms, parameters). A
    -- constraint with no entry keeps the whole-environment clause-1 mark.
  , erPostUnassumed      :: Map FQConstraintId Name
    -- ^ CALLEE-POST-UNASSUMED-1: each emitted constraint whose environment
    -- holds the result of a call whose callee post exists and was not assumed
    -- at that call ('cvPostUnassumed'), mapped to that callee (the first by
    -- name). Metadata only: the .fq does not change.
    -- 'LLMLL.AbstractionVerdict' reads it after the solver ran.
  , erPayloadUnassumed   :: Map FQConstraintId Text
    -- ^ PAYLOAD-FACT-DROP-1: each kept constraint whose goal or path depends on
    -- a match payload whose declared type has a refinement the verifier does not
    -- assume ('LetSeed'), mapped to the parameter or callee the payload comes
    -- from (the first by name). The refinement itself is in no constraint: the
    -- place that makes the value does not check it. Metadata only: the .fq does
    -- not change. 'LLMLL.AbstractionVerdict' reads it after the solver ran.
  , erProductMarked      :: Set.Set FQConstraintId
    -- ^ MUL-VAR-1: each kept constraint that names a monomial symbol
    -- (@mul##k@) in an environment refinement, its @lhs@ or its @rhs@. An
    -- UNSAFE answer on it may rest on the product abstraction, so it is not a
    -- disproof until the native recheck ('LLMLL.ProductRecheck') validates a
    -- model. Read by 'LLMLL.AbstractionVerdict'.
  , erMonoTable          :: Map FQConstraintId (Map Text PNF.Mono)
    -- ^ MUL-VAR-1: per rewritten constraint, each monomial symbol and the
    -- monomial it stands for. The recheck expands the symbol from it.
  , erProductLhs         :: Map FQConstraintId FQPred
    -- ^ MUL-VAR-1: per rewritten constraint, its @lhs@ predicate without the
    -- product facts (every other ground-fact family kept). The recheck
    -- queries this, because under an interpreted @*@ the facts are theorems.
  , erProductPairs       :: Map FQConstraintId Int
    -- ^ MUL-VAR-1: the pair count of each kept constraint over the pair limit
    -- ('PNF.maxPairs'), whose monotonicity and congruence facts were not
    -- added. 'W-BODY-FALLBACK' names it.
  , erMeasuredRecursive  :: [(Text, Int)]
    -- ^ ABSTRACTION-VERDICT-1: the self-recursive def-shells that declare a
    -- measure, with their statement index. A function the verdict layer moves
    -- to the fallback outcome gets the W-DECREASES-UNDISCHARGED warning the
    -- emitter gives every other fallback of such a function (DECREASES-LEN-1).
  , erTabulateGens       :: Map Name [(Name, Maybe Bool)]
    -- ^ BYTES-TABULATE-1: per entry function, the generators its body passes
    -- to bytes-tabulate (scoped, from the source body, so a superset of the
    -- call sites the VC translated). 'Nothing' marks a generator defined in
    -- the entry module, whose verdict is known only after the solver; @Just
    -- ok@ marks an imported one, @ok@ being 'erFullyVerifiedAdmissible' on its
    -- staleness-gated post evidence (False when it cannot be resolved).
    -- 'LLMLL.AbstractionVerdict.applyTabulateGenVerdict' reads it.
  , erDivDefs            :: Map FQConstraintId PNF.Poly
    -- ^ DIV-VAR-1: each definedness constraint of a division by a divisor that
    -- is not ground (tag @call-pre:/@ or @call-pre:mod@, or a @wd-*@ tag with
    -- the goal @d >= 1@), mapped to the normal form of @d@. Read before the
    -- product pass, so a constraint whose goal the normal form proved is here
    -- too. 'LLMLL.ProductRecheck' assumes @d >= 1@ in a recheck of the same
    -- function only for a divisor with a constraint here that the solver did
    -- not report UNSAFE.
  , erRefuteOnlyIds      :: Set.Set FQConstraintId
    -- ^ DIV-WD-REFUTE-LOST-1: the refute-only call-pre constraints in the
    -- file ('ppRefuteOnly'). Each is a refused call-pre cut down to the
    -- conjunct prefix before its first refused conjunct. Its function is in
    -- the fallback set. An UNSAFE answer on one refutes the function
    -- ('LLMLL.AbstractionVerdict'); a SAFE answer proves nothing.
  , erDeterminacy        :: Maybe (FQFile, Map FQConstraintId Name)
    -- ^ IMAGE-LIB-1: under 'emitDeterminacy', a separate .fq holding one
    -- determinacy constraint per body-faithful function whose return sorts as
    -- int or bool, each mapped to its function. Built from the same
    -- translated pre and post as the body-post constraint, with two fresh
    -- result binders, and passed through 'productPass' on its own. A
    -- function with no constraint here has no exact post. 'Nothing' when the
    -- flag is off. Read by 'exactPostsOf' after the solver ran.
  } deriving (Show)

-- ---------------------------------------------------------------------------
-- TRUST-AXIOM: sealed-builtin axiom disclosure
-- ---------------------------------------------------------------------------

-- | TRUST-AXIOM: one sealed-builtin axiom that a function's body VC ASSUMED.
--
-- A builtin 'CallVC' carries its 'cvPostAssumption' at ASSUME polarity. No
-- solver discharges it and no contract establishes it. It is valid because
-- codegen emits the operation the predicate describes, so it rides the
-- @codegen_semantics_version@ stamp (LLMLL.md §3.5) instead of a proof.
--
-- The category is the SAME class 'LLMLL.RespFact.FactCodegen' already names:
-- that constructor's comment cites @bytes-set@'s length-preservation fact by
-- name. This record extends that disclosure to the bytes and map builtins,
-- which reach the solver on no channel of the trust report today.
--
-- THIS IS DISCLOSURE, NOT A TIER CHANGE. No verdict moves and no function
-- leaves @--strict-verified-core@ admission. See
-- docs/design/trust-axiom-implementation-plan.md §(d) for why an axiom taint
-- would empty the array class instead of disclosing it.
data BuiltinAxiom = BuiltinAxiom
  { baDef       :: Name   -- ^ the function whose evidence rests on the axiom
  , baBuiltin   :: Name   -- ^ the sealed builtin ("bytes-set", "bytes-zero", …)
  , baPredicate :: Text   -- ^ the rendered assumed post
  , baCategory  :: Text   -- ^ derived from 'factCategoryName', never a literal
  , baStamp     :: Text   -- ^ the stamp the axiom rides
  , baConjuncts :: [(Text, Text)]
    -- ^ TRUST-AXIOM (professor finding 4): the assumed post SPLIT, one entry
    -- per conjunct as @(tag, rendered predicate)@ with tag @"reflection"@ or
    -- @"lemma"@. 'baPredicate' stays the whole merged post, so no reader of
    -- the older field breaks; this field is what lets a reader tell the
    -- conjunct that DEFINES the encoding from the one that asserts a theorem
    -- about the operation. Carried from the emitting arm through
    -- 'cvPostParts', never recovered from the rendered string.
  } deriving (Show, Eq)

-- | TRUST-AXIOM: the builtins whose 'cvPostAssumption' is an axiom rather than
-- a discharged contract. These are the sealed builtin 'CallVC' arms of
-- 'bodyToPredM': the four array arms, since CHAR-CODE-1 the two character
-- arms, since BYTES-UNSIZED-1 the seven step-3 byte arms (thirteen), and since
-- BYTES-TABULATE-1 bytes-tabulate (fourteen), and since AoC B5
-- (LIST-LEN-AXIOM-1) the nine list arms (twenty-three), the three Result arms
-- (LIST-TAIL-MATCH-1, twenty-six) and the seven string arms
-- (STRING-RESULT-FRAG-1, thirty-three). The exact bit forms are NOT here ('exactBitBuiltins'): each result is the
-- arithmetic term itself, which assumes nothing about the operation. A user
-- function's 'CallVC' is NOT here: its post is the callee's own contract,
-- discharged by the callee's body VC under assume-guarantee (LLMLL.md §5.3.4).
--
-- ONE SITE, deliberately. The collector and the emitting arms must not hold
-- separate opinions about membership; 'LLMLL.TypeAdmissibility' exists because
-- a mirrored gate drifted once already.
sealedAxiomBuiltins :: Set.Set Name
sealedAxiomBuiltins = Set.fromList
  [ "bytes-get", "bytes-set", "bytes-zero", "map-get"
  , "string-code-at", "string-from-code"
  -- BYTES-UNSIZED-1 (byte-io-proposal Part 4): the step-3 arms. bytes-widen is
  -- exact; the other six, bytes-make among them since BYTES-MAKE-ALIAS-1, are
  -- partial ('abstractedBuiltins').
  , "bytes-make", "bytes-widen", "bytes-slice", "bytes-concat", "bytes-concat-many"
  , "bytes-to-list", "bytes-from-string"
  -- BYTES-TABULATE-1: a length lemma on a fresh term, no reflection; partial.
  , "bytes-tabulate"
  -- AoC B5, LIST-LEN-AXIOM-1: the nine list arms. A length lemma (list-filter:
  -- two bounds) on a fresh term, no reflection; partial.
  , "list-empty", "list-prepend", "list-append", "list-reverse", "list-sort"
  , "list-sort-by", "list-map", "list-filter", "range"
  -- AoC B5, LIST-TAIL-MATCH-1: the three Result arms (a direct match
  -- scrutinee only). Two guarded length lemmas; the payload content is not
  -- reflected; partial.
  , "list-tail", "list-head", "list-nth"
  -- AoC B5, STRING-RESULT-FRAG-1: the seven string arms. A length lemma
  -- (string-trim, int-to-string: bounds) on a fresh term, no reflection;
  -- partial.
  , "string-concat", "string-slice", "string-char-at", "string-lower", "string-upper"
  , "string-trim", "int-to-string" ]

-- | ABSTRACTION-VERDICT-1, clause 1 of docs/design/byte-io-proposal.md Rev 2
-- (Part 0): the builtins whose result the VC reflects only PARTIALLY, so an UNSAFE
-- answer that rests on one may be a model no implementation realizes. CHAR-CODE-1
-- fills it: @string-code-at@ is the @strCode@ UF with a range fact, and
-- @string-from-code@ is a fresh string with a length fact. 'abstracted' marks a
-- constraint whose environment holds such a result, with no call count. Clause 2
-- (two calls to one callee) is the other half of 'erAbstracted'.
abstractedBuiltins :: Set.Set Name
abstractedBuiltins = Set.fromList
  [ "string-code-at", "string-from-code"
  -- BYTES-UNSIZED-1: a length fact only; the content is unknown.
  -- BYTES-MAKE-ALIAS-1: bytes-make joins. Its content reflection
  -- @r = Map_default(v)@ named one term for every make with fill v, whatever
  -- its length, so two makes of different lengths forced @bytesLen@ to two
  -- values and every post was proved (v0.40.0). It now states the length only.
  , "bytes-make"
  , "bytes-slice", "bytes-concat", "bytes-concat-many", "bytes-to-list", "bytes-from-string"
  -- BYTES-TABULATE-1: the length only; the content (the generator's values)
  -- is not reflected.
  , "bytes-tabulate"
  -- AoC B5, LIST-LEN-AXIOM-1: the length only (list-filter: a bound); the
  -- elements are not reflected.
  , "list-empty", "list-prepend", "list-append", "list-reverse", "list-sort"
  , "list-sort-by", "list-map", "list-filter", "range"
  -- AoC B5, LIST-TAIL-MATCH-1: the arm lemmas state lengths only; the
  -- payloads (and the unnamed result binder) are seeds.
  , "list-tail", "list-head", "list-nth"
  -- AoC B5, STRING-RESULT-FRAG-1: the length only (string-trim,
  -- int-to-string: bounds); the characters are not reflected.
  , "string-concat", "string-slice", "string-char-at", "string-lower", "string-upper"
  , "string-trim", "int-to-string" ]

-- | CALL-RESULT-MARK-1 (byte-io-proposal Rev 2b item 10, condition C6): the
-- sealed builtins whose result an exact reflection pins: a read (@bytes-get@,
-- @map-get@), a store (@bytes-set@), the constant array (@bytes-zero@) and the
-- identity (@bytes-widen@). 'sealedAxiomBuiltins' is the disjoint union of this
-- set and 'abstractedBuiltins'; an hspec test (CR-C1) holds that, so a new
-- sealed arm fails CI until someone classifies it. The audit is in the header
-- of 'LLMLL.AbstractionCone'.
exactSealedBuiltins :: Set.Set Name
exactSealedBuiltins = Set.fromList
  [ "bytes-get", "map-get", "bytes-set", "bytes-zero", "bytes-widen" ]

-- | BITWISE-1: the names whose 'CallVC' arm reflects an exact form. Two such
-- calls in one constraint are two arithmetic terms, so clause 2 of the verdict
-- rule does not read them ('cbAbstractable'), and they are not axioms
-- ('sealedAxiomBuiltins'). One site. @bit-or@, @bit-xor@ and every inexact form
-- have no arm: the caller falls back.
exactBitBuiltins :: Set.Set Name
exactBitBuiltins = Set.fromList ["bit-and", "bit-shl", "bit-shr"]

-- | DIV-VAR-1: the names whose 'CallVC' arm reflects a division by a divisor
-- that is not ground. The result is equated to the arithmetic term, so two
-- such calls in one constraint are two terms, not two unknown results:
-- 'cbAbstractable' excludes them as it excludes 'exactBitBuiltins', and
-- neither name is a sealed axiom.
exactDivBuiltins :: Set.Set Name
exactDivBuiltins = Set.fromList ["/", "mod"]

-- | BITWISE-1 / CHAR-CODE-1: the builtins the ANF pass hoists, so a guard use
-- carries its call-pre as @bytes-get@ does (D2). Only these names change: the
-- pass fires on occurrence, so a program without them keeps its @.fq@ bytes. A
-- hoisted inexact form reaches 'bodyToPredM', has no arm, and the caller falls
-- back.
bitCharCallNames :: Set.Set Name
bitCharCallNames = Set.fromList
  [ "bit-and", "bit-or", "bit-xor", "bit-shl", "bit-shr"
  , "string-code-at", "string-from-code" ]

-- | BYTES-UNSIZED-1: the step-3 byte operations the ANF pass hoists, so each
-- argument is a variable when its arm reads it and each call-pre rides the
-- 'CallVC' channel. With @bytes-get@ and @bytes-set@ (already hoisted) these are
-- eleven of the twelve names. @bytes-length@ is NOT here (Rev 2a item 1): it has
-- no call-pre, and a hoist would change the @.fq@ text of every file naming it.
-- @bytes-from-list@ and @bytes-to-string@ have no arm; a hoisted one reaches the
-- catch-all and the caller falls back with @app:<name>@.
bytesCallNames :: Set.Set Name
bytesCallNames = Set.fromList
  [ "bytes-make", "bytes-slice", "bytes-concat", "bytes-concat-many"
  , "bytes-from-list", "bytes-to-list", "bytes-widen"
  , "bytes-from-string", "bytes-to-string"
  -- BYTES-TABULATE-1 step 1: hoisted, with no arm yet, so a caller falls back
  -- with app:bytes-tabulate.
  , "bytes-tabulate" ]

-- | AoC B5 (plan D5): the container builtins the ANF pass hoists, so a nested
-- call such as @(list-length (list-prepend 1 xs))@ or a call argument
-- @(f (list-prepend i acc))@ reaches its 'bodyToPredM' arm as a `let` right
-- side. The list half (LIST-LEN-AXIOM-1) and the string half
-- (STRING-RESULT-FRAG-1). The three @Result@ builtins (@list-tail@,
-- @list-head@, @list-nth@) are not here. 'bytesCallNames' is unchanged.
containerCallNames :: Set.Set Name
containerCallNames = listContainerCallNames `Set.union` stringContainerCallNames

-- | AoC B5, STRING-RESULT-FRAG-1: the string builtins with a length-lemma arm.
-- @string-trim@ and @int-to-string@ carry bounds only.
stringContainerCallNames :: Set.Set Name
stringContainerCallNames = Set.fromList
  [ "string-concat", "string-slice", "string-char-at", "string-lower", "string-upper"
  , "string-trim", "int-to-string" ]

-- | How a string arm reads each surface argument (plan D6): a string through
-- 'strArgTerm' (a variable or a literal), an int as any 'SimpleVC' int term.
data StrArgKind = SAStr | SAInt
  deriving (Show, Eq)

strArgKinds :: Name -> Maybe [StrArgKind]
strArgKinds f = case f of
  "string-concat"  -> Just [SAStr, SAStr]
  "string-slice"   -> Just [SAStr, SAInt, SAInt]
  "string-char-at" -> Just [SAStr, SAInt]
  "string-lower"   -> Just [SAStr]
  "string-upper"   -> Just [SAStr]
  "string-trim"    -> Just [SAStr]
  "int-to-string"  -> Just [SAInt]
  _                -> Nothing

-- | AoC B5, LIST-LEN-AXIOM-1: the list builtins with a length-lemma arm.
listContainerCallNames :: Set.Set Name
listContainerCallNames = Set.fromList
  [ "list-empty", "list-prepend", "list-append", "list-reverse", "list-sort"
  , "list-sort-by", "list-map", "list-filter", "range" ]

-- | AoC B5, LIST-TAIL-MATCH-1 (plan D7): the Result builtins. Each has a
-- 'CallVC' only as the direct scrutinee of a two-arm Success/Error match,
-- never standalone, and is not hoisted by the ANF pass.
resultArmBuiltins :: Set.Set Name
resultArmBuiltins = Set.fromList ["list-tail", "list-head", "list-nth"]

-- | How a list arm reads each surface argument (plan D6).
data ListArgKind = LAList | LAInt | LAElem | LAFn
  deriving (Show, Eq)

listArgKinds :: Name -> Maybe [ListArgKind]
listArgKinds f = case f of
  "list-empty"   -> Just []
  "list-prepend" -> Just [LAElem, LAList]
  "list-append"  -> Just [LAList, LAElem]
  "list-reverse" -> Just [LAList]
  "list-sort"    -> Just [LAList]
  "list-sort-by" -> Just [LAList, LAFn]
  "list-map"     -> Just [LAList, LAFn]
  "list-filter"  -> Just [LAList, LAFn]
  "range"        -> Just [LAInt, LAInt]
  _              -> Nothing

-- | BITWISE-1: a bit application with an exact reflection. The field is the
-- operand the solver still sees and the numeral the form divides or multiplies
-- by.
data BitExact
  = BitShl Expr Integer   -- ^ @(bit-shl e c)@ is @e * 2^c@; the field is @2^c@
  | BitShr Expr Integer   -- ^ @(bit-shr e c)@ is @e div 2^c@; the field is @2^c@
  | BitMask Expr Integer  -- ^ @(bit-and e m)@, @m = 2^w - 1@, is @e mod 2^w@; the field is @2^w@
  deriving (Show, Eq)

-- | BITWISE-1 (byte-io-proposal Part 5): the one recognizer of the exact forms,
-- shared by the body arm and the clause arm. It tests values AFTER folding
-- ('groundInt'), so a let-bound constant is not ground. A shift bound keeps a
-- numeral of @c@ bits out of the @.fq@ file. @m >= 0@ is required: the test
-- @m .&. (m + 1) == 0@ alone accepts -1, and @x .&. (-1) = x@, which is no
-- @x mod 2^w@. A mask needs no size bound: the emitted numeral is one more than
-- the literal the program wrote. 'Nothing' for every other form.
bitExactR :: Name -> [Expr] -> Maybe BitExact
bitExactR "bit-shl" [e, c] | Just k <- groundIntR c, shiftOk k = Just (BitShl e (2 ^ k))
bitExactR "bit-shr" [e, c] | Just k <- groundIntR c, shiftOk k = Just (BitShr e (2 ^ k))
bitExactR "bit-and" [a, b]
  | Just m <- groundIntR b, isMask m = Just (BitMask a (m + 1))
  | Just m <- groundIntR a, isMask m = Just (BitMask b (m + 1))
bitExactR _ _ = Nothing

shiftOk :: Integer -> Bool
shiftOk k = k >= 0 && k <= 4096

isMask :: Integer -> Bool
isMask m = m >= 0 && m .&. (m + 1) == 0

-- | The operand of an exact form.
bitExactOperand :: BitExact -> Expr
bitExactOperand (BitShl e _)  = e
bitExactOperand (BitShr e _)  = e
bitExactOperand (BitMask e _) = e

-- | The reflection of an exact form over its translated operand. Each equals the
-- runtime value for every integer operand (Part 5, P3).
bitExactTerm :: BitExact -> FQPred -> FQPred
bitExactTerm (BitShl _ n)  p = FQBinArith FQMul p (FQLit n)
bitExactTerm (BitShr _ n)  p = FQBinArith FQDiv p (FQLit n)
bitExactTerm (BitMask _ n) p = FQBinArith FQMod p (FQLit n)

-- | TRUST-AXIOM: the function a constraint belongs to. 'conTag' carries
-- @[name, clause]@ at every emission site, so the head is the function name.
-- An untagged constraint is attributed to the empty name and filtered out.
fnTagOf :: FQConstraint -> Text
fnTagOf c = case conTag c of { (n:_) -> n; [] -> "" }

-- ---------------------------------------------------------------------------
-- Body-VC types (v0.8.0)
-- ---------------------------------------------------------------------------

-- | Sort environment: maps variable names to their FQ sorts.
-- Used by bodyToPredM to reject non-int vars in the QF-LIA fragment.
type SortEnv = Map Name FQSort

-- | A body verification condition tree.
data BodyVC
  = SimpleVC [LetBinding] FQPred
    -- ^ A straight-line sequence of let-bindings followed by a result predicate
  | BranchVC FQPred [(Name, FQSort, FQPred)] BodyVC BodyVC
    -- ^ A two-way branch: guard; binders INTRODUCED at this node (the synthetic
    --   match guard + arm payloads for a Result elimination, each later declared
    --   at trivial refinement FQTrue by 'collectBranchBinders'; empty @[]@ for an
    --   if-then-else or a hoisted branch); then-VC; else-VC.
  | CallVC                               -- ^ v0.9.0: Compositional call site
    { cvCallee         :: Name           -- ^ callee function name
    , cvArgs           :: [FQPred]       -- ^ translated argument predicates
    , cvArgExprs       :: [Expr]
      -- ^ OBLIG-D4: the SURFACE argument expressions of this call, kept
      -- alongside their translation. 'cvArgs' is already lowered (and
      -- alpha-renamed), so it cannot be rendered back into a form the
      -- report layer can match against the source body. The obligation id's
      -- site discriminator is this vector, so it has to survive translation.
      -- Empty for the builtin arms (bytes-get/set/zero, map-get): those carry
      -- no user-visible call-pre site.
    , cvPreObligation  :: Maybe FQPred   -- ^ callee pre after substitution (PROVE polarity)
    , cvPostAssumption :: Maybe FQPred   -- ^ callee post after substitution (ASSUME polarity)
    , cvPostParts      :: [(Text, FQPred)]
      -- ^ TRUST-AXIOM (professor finding 4): 'cvPostAssumption' SPLIT into the
      -- parts the emitting arm built it from, each tagged with what it is.
      -- @"reflection"@ DEFINES the builtin's encoding in the theory
      -- (@r = Map_store(b,i,v)@); @"lemma"@ is a substantive fact ABOUT the
      -- operation that the encoding does not give you
      -- (@bytesLen(r) = bytesLen(b)@). A reader of the merged predicate cannot
      -- tell the definition from the theorem, and the theorem is the half that
      -- can be wrong.
      --
      -- TAGGED WHERE IT IS BUILT, never recovered from the assembled predicate.
      -- The four sealed-builtin arms of 'bodyToPredM' know which conjunct is
      -- which because they write them separately; a later walk over an
      -- @FQAnd@ would be guessing from shape. Empty for a user-function call:
      -- its post is the callee's own contract, discharged by the callee's body
      -- VC, not an axiom (LLMLL.md §5.3.4).
      --
      -- INVARIANT the arms keep: @conjoinAll (map snd cvPostParts) == post@
      -- whenever the list is non-empty.
    , cvResultVar      :: Name           -- ^ fresh result variable (_call_g_N)
    , cvResultSort     :: FQSort         -- ^ sort of the result
    , cvContinuation   :: BodyVC         -- ^ rest of the body after the call
    , cvCongKey        :: Maybe CongKey
      -- ^ CALL-CONGRUENCE-1 (docs/design/ffi-determinism-proposal.md Part 3):
      -- the callee's alpha-renamed binder and parameter sorts when this call
      -- takes part in congruence, or Nothing. Just only for a user or function-parameter
      -- callee whose parameter and return types are all int, bool or string
      -- (R2). Two calls pair only when their keys are equal (R3), so a
      -- shadowed parameter name never pairs with the parameter.
    , cvPostUnassumed  :: Bool
      -- ^ CALLEE-POST-UNASSUMED-1: True when the callee's contract HAS a
      -- post and the post was NOT assumed at this call (outside the
      -- fragment, or dropped by a call-site sort guard). Set once, where the
      -- user-call arm of 'bodyToPredM' builds the node, BEFORE
      -- 'addCongruence' runs: a congruence fact can later fill
      -- 'cvPostAssumption', so @isNothing cvPostAssumption@ is not this flag.
      -- Every rebuild ('graftLeaves', the scrutinee rebuild,
      -- 'addCongruence', 'prependLB', 'setCallVCContinuation') must pass it
      -- through, never reset it. A future drop site added after the node is
      -- built must set it too. False for the sealed builtins and for a callee
      -- with no post (no authored hypothesis was dropped).
    , cvPreParts       :: [PreObl]
      -- ^ BYTES-TABULATE-1: PROVE-polarity obligations of this call beyond
      -- 'cvPreObligation', each its own constraint (so a failure names which
      -- one) with constants declared in that constraint's environment only.
      -- Empty for every arm but bytes-tabulate (T2 and T3). Like
      -- 'cvPostUnassumed', every rebuild must pass it through: a lost part is
      -- a lost proof obligation.
    }
  deriving (Show, Eq)

-- | BYTES-TABULATE-1 (image-library-proposal Part B, "Obligations at a call
-- site"): one extra call-site obligation. Its clause tag is
-- @call-pre:<callee>:<poTag>@, so 'classifyClause' and every @call-pre:@
-- reader keep working. 'poBinders' are fresh constants, declared at @true@ in
-- this constraint's environment and nowhere else: they never enter a prior-call
-- context, a body-post environment or a later constraint, so the index occurs
-- in no hypothesis but its range and the clause (the ∀-introduction condition).
data PreObl = PreObl
  { poTag     :: Text               -- ^ e.g. @gen-pre:<g>@ (T2), @byte-range:<g>@ (T3)
  , poBinders :: [(Name, FQSort)]   -- ^ fresh constants, universally read
  , poPred    :: FQPred             -- ^ the goal (PROVE polarity)
  } deriving (Show, Eq)

-- | CALL-CONGRUENCE-1: a call's congruence key, the callee's alpha-renamed
-- binder and the sort of each parameter (int, bool or string only).
type CongKey = (Name, [FQSort])

-- | A single let-binding in the body VC.
--
-- SCRUT-UNLINKED-REFUTE-1: 'LetFact' is a path-local fact binder. Its
-- refinement IS 'lbRhs' (@{ v : bool | rhs }@), where a 'LetBinding' is the
-- equality @v = rhs@. It carries facts true of every run that name binders in
-- scope only on its own path (the is$ tester facts of a match), so it rides
-- the path's let list instead of a branch binder, which every constraint env
-- of the function declares. Read every binder through 'lbReft'.
data LetBinding
  = LetBinding
  { lbName :: Text     -- ^ Alpha-renamed variable name
  , lbSort :: FQSort   -- ^ Sort of the binding
  , lbRhs  :: FQPred   -- ^ RHS predicate (what the variable equals)
  }
  | LetFact
  { lbName :: Text     -- ^ fresh binder name
  , lbSort :: FQSort   -- ^ always 'FQBool'
  , lbRhs  :: FQPred   -- ^ the fact the binder's refinement asserts
  }
  -- | PAYLOAD-FACT-DROP-1: a note, never a binder. The payload binder '_lbSeed'
  -- was declared at a type with a refinement the verifier does not assume. The
  -- driver takes every note out ('splitSeeds') before it reads the tree.
  | LetSeed
  { lbName :: Text     -- ^ always 'seedMark'
  , lbSort :: FQSort   -- ^ always 'FQBool'
  , lbRhs  :: FQPred   -- ^ always 'FQTrue'
  , _lbSeed :: Name    -- ^ the payload's solver name
  , _lbDecl :: DeclTy  -- ^ its declared type and where the value comes from
  } deriving (Show, Eq)

-- | PAYLOAD-FACT-DROP-1: the declared type of a value, with the parameter or the
-- callee it comes from. A pair the body builds has one entry per component.
data DeclTy
  = DeclTy Type Name
  | DeclPair (Maybe DeclTy) (Maybe DeclTy)
  deriving (Show, Eq)

-- | The refinement a let binder is declared with: @v = rhs@ for a
-- 'LetBinding', the fact itself for a 'LetFact' (bound name kept clear of the
-- fact's own names, as 'selfEqReft' does).
lbReft :: LetBinding -> FQReft
lbReft (LetBinding _ srt t) = selfEqReft srt t
lbReft (LetSeed _ srt t _ _) = FQReft "v" srt t
lbReft (LetFact _ srt t) =
  let named = predSymbols t
      w = head [ c | c <- "v" : [ "v" <> T.pack (show i) | i <- [0 :: Int ..] ]
                   , not (c `Set.member` named) ]
  in FQReft w srt t

-- | A flattened path through the body-VC tree:
-- (path guard conjunction, accumulated let-bindings, result predicate)
type FlatPath = (FQPred, [LetBinding], FQPred)

-- ---------------------------------------------------------------------------
-- Compositional verification types (v0.9.0 COMP-1)
-- ---------------------------------------------------------------------------

-- | Contract environment: maps function names to their parameter lists,
-- contracts, and optional return type annotations.
-- Return type is needed for EMatch sort derivation (COMP-0 §5.3, Issue 5).
type ContractEnv = Map Name ([(Name, Type)], Contract, Maybe Type)

-- | Build a ContractEnv from top-level statements (alias map derived from the
-- same statements). Preserved as the single-file entry point.
buildContractEnv :: [Statement] -> ContractEnv
buildContractEnv stmts = buildContractEnvWith (buildAliasMap stmts) stmts

-- | xmod-ag: build a ContractEnv against an EXPLICIT alias map. A caller passes
-- the cache-aware merged map (entry ∪ imported STypeDefs, local-wins) so an
-- imported contract's nullary-ctor VALUES get the SAME int tags the entry body
-- uses (professor review: a split entry/import tag map is the cross-module
-- unsoundness — one merged map makes tags coherent by construction, and
-- buildCtorTagMap's "unambiguous only" guard fail-closes any residual clash).
-- Body is the original buildContractEnv; only 'am' is now a parameter.
--
-- The clauses keep the tags of 'joinClauses', which the emitter's walks read.
-- The exported twin 'buildContractEnvWith' takes them off for the checkout
-- brief and the obligation report, which render the clauses.
buildContractEnvWithR :: AliasMap -> [Statement] -> ContractEnv
buildContractEnvWithR am stmts = Map.fromList $ mapMaybe go stmts
  where
    -- NIW (v0.12, F-NIW-1): fold refinement-aliased param predicates into each
    -- contract's effective precondition, so call-pre obligations prove them at
    -- call sites (intro-side).
    -- DEF-RET Unit 2: fold the return refinement into the EXPORTED post (the
    -- caller-assumable guarantee, consumed via assume-guarantee), the dual of
    -- the param-refinement pre fold. Unconditional/syntactic; verdict-gating is
    -- the downstream trust closure (refutedClosure / asserted-floor meet).
    ctorDs = desugarCtorValuesA am  -- ENUM-MATCH-EXHAUST-1: real enum constructor sets
    -- COMP-3c / COMP-3b-general (cenv-desugar fix): desugar nullary-enum
    -- constructors in the STORED contract, not just at the definition site
    -- (emitFnConstraints, ~:415-419). The ContractEnv is consumed by CALLERS via
    -- assume-guarantee (CallVC); without this, a caller of a function whose contract
    -- uses nullary-enum constructors pulls them RAW into its .fq → liquid-fixpoint
    -- "Constraint with free vars" crash. The per-function bound-set (params)
    -- preserves shadowing, exactly as the definition-site desugar does.
    dsContract params c =
      let ds = ctorDs (Set.fromList (map fst params))
      in c { contractPre = ds <$> contractPre c, contractPost = ds <$> contractPost c }
    aug params mRet c = dsContract params (augmentContractR am params mRet c)
    -- R1 (bool-ret-synth): the ContractEnv third slot is the return type that CallVC's
    -- 'calleeRetSort' (~:2984) uses to sort a callee's opaque call-result binder. An
    -- annotation-less, post-less function with a syntactically boolean body (e.g. a
    -- predicate '(and (>= x 0) ...)') otherwise defaults that binder to FQInt, while an
    -- 'if'-guard consuming it elaborates '&&' at Bool — the sort mismatch that crashed
    -- liquid-fixpoint (regression of the BOOL-FRAG migration, v0.14.14). Synthesise
    -- 'Just TBool' for exactly that case so the binder sorts FQBool. Scoped to no-post so
    -- 'aug' (augmentContractPost) is a no-op and still sees the declared 'mRet' — the
    -- only value that changes is the third slot 'calleeRetSort' reads.
    synthRet mRet contract body
      | Nothing <- mRet, Nothing <- contractPost contract, bodyIsBoolean body = Just TBool
      | otherwise                                                             = mRet
    go (SDefLogic name params mRet contract body) = Just (name, (params, aug params mRet contract, synthRet mRet contract body))
    go (SLetrec name params mRet contract _dec body) = Just (name, (params, aug params mRet contract, synthRet mRet contract body))
    -- LT-INV (v0.11)
    go (SDef      name params mRet contract body) = Just (name, (params, aug params mRet contract, synthRet mRet contract body))
    -- GENERICS-1: a generic source never enters the VC env. The
    -- specialization pass rewrites every call to a copy; a call it missed
    -- then falls back as an unknown callee instead of being read at the
    -- source's type parameters, which 'typeToSort' would sort as int.
    go (SDefShell _ _ _ _ _ _ (_ : _)) = Nothing
    go (SDefShell name params mRet contract body _dec _) = Just (name, (params, aug params mRet contract, synthRet mRet contract body))
    -- v0.12.1: def-invariant registers in the VC env identically to SDefLogic.
    go (SDefInvariant name params mRet contract body) = Just (name, (params, aug params mRet contract, synthRet mRet contract body))
    go _ = Nothing

-- | R1 (bool-ret-synth): True when an expression is syntactically boolean-valued.
-- Reuses 'exprToPred' (the QF-LIA reflector, which reads both call forms) for leaf
-- op-classification and reads its FQPred result head; recurses through the control
-- forms 'exprToPred' rejects (EIf/ELet/EMatch). Conservative under-approximation:
-- any non-boolean-headed or unclassifiable leaf (a bare call, a variable, an int
-- literal, arithmetic) yields False, so it never mis-sorts an int result as Bool.
bodyIsBoolean :: Expr -> Bool
bodyIsBoolean (EIf _ t e)     = bodyIsBoolean t && bodyIsBoolean e
bodyIsBoolean (ELet _ b)      = bodyIsBoolean b
bodyIsBoolean (EMatch _ arms) = not (null arms) && all (bodyIsBoolean . snd) arms
bodyIsBoolean e               = maybe False isBoolHead (exprToPredR e)

-- | The FQPred result heads that denote a boolean-valued expression. Comparisons
-- (FQBinPred) and the logical connectives are boolean; FQVar/FQLit/FQBinArith/FQApp
-- (arithmetic terms and opaque/uninterpreted applications) are not.
isBoolHead :: FQPred -> Bool
isBoolHead FQTrue          = True
isBoolHead FQFalse         = True
isBoolHead (FQBinPred _ _ _) = True
isBoolHead (FQAnd _)       = True
isBoolHead (FQOr _)        = True
isBoolHead (FQNot _)       = True
isBoolHead _               = False

-- | REC-DESCENT: name → (param names, termination measure TUPLE) for every
-- 'def-shell' that declares a non-empty 'decreases' clause. A k=1 tuple discharges
-- via the scalar '<'; a k>1 tuple discharges lexicographically (v0.14.27). k=0
-- (absent) is excluded — a plain unmeasured recursive fn stays
-- 'termination_unverified'. The param names let the descent emitter substitute the
-- call arguments into the callee's measure ('eᵍ[a/params_g]'), exactly as the
-- call-pre obligation substitutes the callee's precondition.
buildMeasureMap :: [Statement] -> Map Name ([Name], [Expr])
buildMeasureMap stmts = Map.fromList
  [ (n, (map fst params, dec))
  | SDefShell n params _ _ _ dec _ <- stmts, not (null dec) ]

-- | xmod-ag: build the imported half of a cross-module ContractEnv. For each
-- cached module, re-derive its contracts from its own statements THROUGH the
-- merged alias map 'am' (so nullary-ctor tags match the entry body), then key
-- each contract BOTH bare ('double') and fully-qualified ('lib.double') to
-- match either call-site form (opened import vs qualified access). 'Map.unions'
-- is left-biased across modules; a genuine bare-name clash across two imports
-- resolves arbitrarily but stays sound — the qualified key is always exact, and
-- the caller only ever looks up the name the type checker resolved.
--
-- Supersedes the dead v0.10 'buildContractEnvWithImports', which unioned RAW,
-- bare-only 'meContracts' (never desugared, never qualified) and was never
-- called.
-- FQ-RESULT-SORT-1 stage (b): this path REBUILDS the imported ContractEnv from
-- 'meStatements' rather than reading 'meContracts', so the raw optional annotation
-- used to be the only return-type signal available cross-module: a call to an
-- imported unannotated non-int-returning callee sorted its call-result binder at
-- FQInt. Override the third slot from the imported module's own recorded tau_ret
-- ('meRetTypes', populated by the loader's typecheck) before dual-keying, so both
-- the bare and qualified entries carry it.
seedImportedContractsR :: AliasMap -> ModuleCache -> ContractEnv
seedImportedContractsR am cache =
  Map.unions
    [ let bare0     = buildContractEnvWithR am (meStatements menv)
          bare      = Map.mapWithKey
                        (\n (ps, c, mr) -> (ps, c, effRet (meRetTypes menv) n mr))
                        bare0
          prefix    = T.intercalate "." (mePath menv) <> "."
          qualified = Map.mapKeys (prefix <>) bare
      in Map.union bare qualified
    | menv <- Map.elems cache ]

-- | xmod-ag: cache-aware alias map. Local (entry) STypeDefs win over imported
-- ones (Map.union left-bias), matching TypeCheck.seedAliases, so buildCtorTagMap
-- assigns nullary-ctor tags that agree with the type checker's nominal-by-name
-- resolution. Empty cache ⇒ buildAliasMap stmts, unchanged.
cacheAwareAliasMap :: [Statement] -> ModuleCache -> AliasMap
cacheAwareAliasMap stmts cache =
  Map.union (buildAliasMap stmts)
            (Map.unions [ meAliasMap menv | menv <- Map.elems cache ])

-- | Cache-aware ContractEnv: entry contracts (shadowing) ∪ imported contracts
-- (dual-keyed, desugared against the merged alias map). The single recipe
-- shared by the verify path ('emitFixpointWithCache') and the checkout brief's
-- consumed_guarantees channel (XMOD-CG-BRIEF), so both consume the same
-- contract set. Empty cache ⇒ buildContractEnvWith aliases stmts.
cacheAwareContractEnvR :: AliasMap -> [Statement] -> ModuleCache -> ContractEnv
cacheAwareContractEnvR aliases stmts cache =
  Map.union (buildContractEnvWithR aliases stmts)
            (seedImportedContractsR aliases cache)

-- ---------------------------------------------------------------------------
-- Built-in qualifier safety net
-- ---------------------------------------------------------------------------

builtinQualifiers :: [FQQualifier]
builtinQualifiers =
  [ FQQualifier "True"  [("v", FQInt)]                       FQTrue
  , FQQualifier "GEZ"   [("v", FQInt)]                       (FQBinPred FQGe (FQVar "v") (FQLit 0))
  , FQQualifier "GTZ"   [("v", FQInt)]                       (FQBinPred FQGt (FQVar "v") (FQLit 0))
  , FQQualifier "EqZ"   [("v", FQInt)]                       (FQBinPred FQEq (FQVar "v") (FQLit 0))
  , FQQualifier "Eq"    [("v", FQInt), ("w", FQInt)]         (FQBinPred FQEq (FQVar "v") (FQVar "w"))
  , FQQualifier "GE"    [("v", FQInt), ("w", FQInt)]         (FQBinPred FQGe (FQVar "v") (FQVar "w"))
  , FQQualifier "GT"    [("v", FQInt), ("w", FQInt)]         (FQBinPred FQGt (FQVar "v") (FQVar "w"))
  ]

-- ---------------------------------------------------------------------------
-- Top-level emitter
-- ---------------------------------------------------------------------------

-- | Walk a list of top-level statements and emit a .fq constraint file.
-- The function is pure in terms of result, but uses IORef internally for
-- the sequential constraint-ID counter and ConstraintTable accumulator.
-- | Emit constraints using default options (no body VCs).
emitFixpoint :: FilePath -> [Statement] -> IO EmitResult
emitFixpoint = emitFixpointWith defaultEmitOptions

-- | Emit constraints with explicit options (single-file: empty module cache).
-- FQ-RESULT-SORT-1: the no-cache wrapper passes an EMPTY tau_ret map, so every
-- unannotated definition reaching it keeps the pre-change FQInt default. That is
-- today's behavior, not a regression, but it is also not the fix: the three synthetic
-- callers (weakness-check, CDP candidate, diverge-fill) run their own typecheck and
-- must supply their own map. Wiring those is stage (b); see
-- docs/design/finding-fq-result-sort-default.md "Affected surface".
emitFixpointWith :: EmitOptions -> FilePath -> [Statement] -> IO EmitResult
emitFixpointWith opts srcFile = emitFixpointWithCache opts srcFile Map.empty Map.empty

-- | xmod-ag: emit constraints with an explicit module cache, so a caller of an
-- IMPORTED contracted function verifies body-faithful (assume-guarantee against
-- the imported contract) instead of falling back to contract-only. Empty cache
-- ⇒ identical to the single-file path ⇒ byte-identical .fq (every union below
-- degenerates to the identity).
-- | FQ-RESULT-SORT-1: the effective return type tau_ret(f) = mRet |> tau_body.
-- A declared annotation always wins; absent one, the checker's synthesized body type
-- is used. Substituting at the 'emitFnConstraints' boundary (rather than editing each
-- of the five 'maybe FQInt sortA1 mRet' sites and the two admissibility guards
-- separately) is deliberate: every consumer inside reads the same 'mRet', so one
-- substitution fixes the sort derivation AND makes 'sigPairUnsafe' /
-- 'resultReturnUnsafe' evaluate against the real return type instead of failing open
-- on 'Nothing' (GUARD-EFFECTIVE). Sound for the two non-sort consumers as well:
-- 'augmentContractPost' folds only refinement ALIASES, which are annotation-only and
-- never synthesized, and 'bytesLenOf' can only match a declared 'bytes[n]' since
-- 'bytes-zero' already requires a declared return (LEVER-A0).
-- A synthesized 'TVar "?"' still lowers to FQInt here, i.e. today's behavior; the
-- HOLE-RET guard that routes it to a fallback is stage (c), not this change.
effRet :: Map Name Type -> Name -> Maybe Type -> Maybe Type
effRet _        _    r@(Just _) = r
effRet retTypes name Nothing    = Map.lookup name retTypes

-- | HASH-PRE-ASYM: the per-program inputs of 'emitFnConstraints', built once.
-- 'emitFixpointWithCache' takes its inputs from here, and 'LLMLL.EvidenceKey'
-- builds a function's evidence key from the same value, so the key cannot read
-- a different contract, alias or measure than the VC did
-- (docs/design/hash-pre-asym-proposal.md Rev 3, §3.2). A new emitter input
-- belongs here, and then in the key's projection.
data KeyEnv = KeyEnv
  { keAliases        :: AliasMap
    -- ^ entry ∪ imported aliases, local wins ('cacheAwareAliasMap')
  , keCenv           :: ContractEnv
    -- ^ cache-aware contracts with the third slot from 'effRet', NOT yet marked
    -- for MINMAX-FRAG-1 (the mark is translation, which the epoch covers).
    -- Its clauses keep the tags of 'joinClauses' (a head bound by its own
    -- piece, a captured min, max or abs); every other program's clauses are as
    -- read.
  , keMeasureMap     :: Map Name ([Name], [Expr])
    -- ^ entry-module measures, as the emitter reads them
  , keCalleeMeasures :: Map Name ([Name], [Expr])
    -- ^ entry ∪ imported measures, imported ones dual-keyed like 'cenv'
  , keRespRefs       :: Map Name (Map Name (Name, Expr))
    -- ^ RESP-FACT-1 refinements seeded per requesting def
  , keCallGraph      :: Map Name [Name]
    -- ^ entry-module call graph ('buildCallGraph'), for recursion groups
  }

buildKeyEnvR :: ModuleCache -> Map Name Type -> [Statement] -> KeyEnv
buildKeyEnvR cache retTypes stmts =
  let aliases = cacheAwareAliasMap stmts cache
      cenv0   = cacheAwareContractEnvR aliases stmts cache
      respPlan = respPlanR aliases stmts
      importedMeasures = Map.unions
        [ let bare = buildMeasureMap (meStatements m)
              prefix = T.intercalate "." (mePath m) <> "."
          in Map.union bare (Map.mapKeys (prefix <>) bare)
        | m <- Map.elems cache ]
  in KeyEnv
       { keAliases        = aliases
       , keCenv           = Map.mapWithKey (\n (ps, c, mr) -> (ps, c, effRet retTypes n mr)) cenv0
       , keMeasureMap     = buildMeasureMap stmts
       , keCalleeMeasures = Map.union (buildMeasureMap stmts) importedMeasures
       , keRespRefs       = Map.map Map.fromList (rpRefEnvs respPlan)
       , keCallGraph      = buildCallGraph (legacyProgram stmts)
       }

emitFixpointWithCache :: EmitOptions -> FilePath -> ModuleCache -> Map Name Type -> [Statement] -> IO EmitResult
emitFixpointWithCache opts0 srcFile cache0 retTypes0 stmts0 = do
  -- NAME-RESOLVE-1 A2: everything below reads resolved trees.
  let cache    = resolveCache cache0
      retTypes = resolveTypes retTypes0
      stmts    = unResolved (resolveProgram stmts0)
  let ke = buildKeyEnvR cache retTypes stmts
      aliases = keAliases ke
  -- DIV-POST-WD-EVIDENCE-1 (adversary C1): 'emitProvedCallees' holds qualified
  -- import names as bare text, and an entry statement may carry the same text
  -- (a local `def-shell cq.cq` beside `(import cq)`). Entry contracts shadow
  -- imports in the ContractEnv, so such a call resolves to the LOCAL function,
  -- whose post is not proved. Drop every name the entry module defines, so
  -- membership holds only for a call that resolves to the cached import. Both
  -- readers (the user-call arm and the bytes-tabulate arm) see this set.
  let opts = opts0 { emitProvedCallees =
                       emitProvedCallees opts0
                         `Set.difference` Map.keysSet (buildContractEnvWithR aliases stmts) }
  -- xmod-ag: the DATATYPE-DECL scan (only) widens to imported statements, so an
  -- assumed imported post mentioning a Pair2/Result constructor has its decl in
  -- the .fq. Per-function VC emission below stays entry-only — imported bodies
  -- are never re-verified (assume-guarantee is against the contract).
  let dataScanStmts = stmts ++ concatMap meStatements (Map.elems cache)
  -- xmod-ag: seed the body-VC ContractEnv with imported contracts (dual-keyed,
  -- desugared against the merged alias map). Entry contracts shadow imports.
  -- FQ-RESULT-SORT-1: the ContractEnv's third slot is the callee return type that
  -- 'calleeRetSort' uses to sort a call-result binder (_bv_call_<f>_N). Fixing only
  -- the definition-site 'result' binder is not enough: a call to an unannotated
  -- non-int-returning callee (including a SELF-recursive call) still emitted that
  -- binder at FQInt, so the body VC equated a bool 'result' with an int call result
  -- and liquid-fixpoint refused it. Override the slot with tau_ret here rather than
  -- threading a parameter through 'buildContractEnvWith', which is also consumed by
  -- the checkout-brief path (xmod-cg-brief) and must keep its signature.
  -- 'retTypes' is ENTRY-module only, so an imported callee keeps its declared mRet
  -- and today's behavior; carrying tau_ret across 'meContracts' is stage (b).
  -- 'synthRet' is deliberately left in place: it is the fallback for ContractEnv
  -- builders that receive no tau_ret, and retiring it here would regress the R1
  -- bool-ret-synth fix (v0.14.14) on those paths.
  -- MINMAX-FRAG-1 residue: mark `min`, `max` and `abs` in each stored contract, so
  -- a caller assumes or proves it as the callee's own VC does. The shadow set is
  -- the callee's params plus every top-level name of the entry module and every
  -- loaded module (the cache is transitive): a superset of the callee's scope, so a
  -- scoping mistake can only cost a proof. 'cacheAwareContractEnv' stays unmarked,
  -- because the checkout brief renders it.
  -- HASH-PRE-ASYM: 'keCenv' already carries 'effRet'; only the mark is added here.
  -- UPPER-BINDER-VERIFY-1 (D8): each stored contract is marked for constructor
  -- references with the CALLEE's parameters bound, before any call site
  -- substitutes arguments for them; each measure with its own function's
  -- parameters (the descent loop reads a callee's measure from this map too).
  let ctorSet = aliasCtorNames aliases
      cenv0 = keCenv ke
      cenv = Map.map
               (\(ps, c, mr) ->
                  ( ps
                  , assertContract "a callee clause" (Set.fromList (map fst ps) `Set.union` Map.keysSet cenv0) $
                    markContractIntBuiltins (Set.fromList (map fst ps) `Set.union` Map.keysSet cenv0)
                      (markContractCtorRefs ctorSet (Set.fromList (map fst ps)) c)
                  , mr ))
               cenv0
      measureMap = Map.map (\(ps, es) -> (ps, map (assertResolved "a decreases measure" (Set.fromList ps `Set.union` Map.keysSet cenv0)
                                                           . markCtorRefs ctorSet (Set.fromList ps)) es))
                           (keMeasureMap ke)   -- REC-DESCENT: name → (params, k=1 measure)
      callGraph = keCallGraph ke
      sccs = stronglyConnComp
        [(name, name, deps) | (name, deps) <- Map.toList callGraph]
      recursiveNames = Set.fromList $ concatMap getRecursive sccs
        where
          getRecursive (AcyclicSCC _) = []
          getRecursive (CyclicSCC ns) = ns
      -- DESCENT-SCC-1: each function's OWN cycle. The descent loop owes an
      -- obligation only at a call inside the caller's cycle (LLMLL.md §5.3.3,
      -- Termination row); 'recursiveNames' (every cyclic function of the file)
      -- also caught a call to a measured function in another cycle.
      sccOf = sccMembership sccs
      ownScc n = Map.findWithDefault Set.empty n sccOf
  -- RESP-FACT-1: the control-tag fact plan. The checker has already turned every
  -- failure into a hard error before verify reaches here, so a Left (reachable
  -- only through a checker-less caller such as a unit test) is read as "no plan":
  -- no refinement, no premise, no warning. Entry-module statements only, as the
  -- entry-module rule requires (§5.2); 'aliases' already merges builtinAliases.
  let respPlan = respPlanR aliases stmts
      respRefs = Map.map (Map.map (\(xb, p) -> (xb, assertResolved "a respond fact" (Set.singleton xb)
                                                             (markCtorRefs ctorSet (Set.singleton xb) p))))
                         (keRespRefs ke)
  ctrRef    <- newIORef (0 :: Int)  -- constraint ID counter
  bindRef   <- newIORef (0 :: Int)  -- binder ID counter
  tableRef  <- newIORef (Map.empty :: ConstraintTable)
  skippedRef<- newIORef ([] :: [Text])
  bindsRef  <- newIORef ([] :: [FQBind])
  -- BUILTIN-PRE-LET-1: the same binders keyed by id, for 'envMeasureTerms'.
  bindMapRef <- newIORef (Map.empty :: Map.Map FQBindId FQBind)
  constsRef <- newIORef ([] :: [FQConstraint])
  qualsRef  <- newIORef builtinQualifiers
  dataRef   <- newIORef ([] :: [FQDataDecl])
  -- v0.8.0: body-VC global alpha-renaming counter (E08: shared across functions)
  bodyCounterRef <- newIORef (0 :: Int)
  bodyFaithfulRef <- newIORef ([] :: [Text])
  bodyFallbackRef <- newIORef ([] :: [(Text, FallbackCause)])
  fallbackConstructsRef <- newIORef ([] :: [(Text, [Text])])  -- FALLBACK-CENSUS-1
  diagsRef <- newIORef ([] :: [Diagnostic])
  emittedPreRef <- newIORef ([] :: [Text])
  emittedPostRef <- newIORef ([] :: [Text])
  callPreRef <- newIORef ([] :: [Text])  -- v0.9.0: functions with call-pre obligations
  overflowTaintedRef <- newIORef ([] :: [Text])  -- INT-1: body-faithful fns with unbounded-Int arithmetic
  builtinAxiomsRef <- newIORef ([] :: [(Text, [BuiltinAxiom])])  -- TRUST-AXIOM: per-fn sealed-builtin axioms
  groundFactsRef <- newIORef ([] :: [(Text, [Text])])  -- TRUST-AXIOM family C: per-fn ground-fact families
  bytesArrsRef <- newIORef (Map.empty :: Map Text (Set.Set Text))  -- ARR-RANGE-NAME: per-fn bytes evidence set
  callBindersRef <- newIORef (Map.empty :: Map Text (Map Name CallBinder))  -- ABSTRACTION-VERDICT-1, CALLEE-POST-UNASSUMED-1: per-fn binder → call
  payloadSeedsRef <- newIORef (Map.empty :: Map Text (Map Name Name, PostFlows))  -- PAYLOAD-FACT-DROP-1: per-fn payload binder → source, and what each call post defines
  coneRecsRef <- newIORef (Map.empty :: Map FQConstraintId ConeRec)  -- CALL-RESULT-MARK-1: per-constraint cone records
  detRef <- newIORef ([] :: [DetPending])  -- IMAGE-LIB-1: determinacy VCs, assembled apart from the main file

  let freshCid = do
        n <- readIORef ctrRef
        modifyIORef' ctrRef (+1)
        return n

  let freshBid = do
        n <- readIORef bindRef
        modifyIORef' bindRef (+1)
        return n

  let addBind b   = do
        modifyIORef' bindsRef (++ [b])
        modifyIORef' bindMapRef (Map.insert (bindId b) b)
  -- NIW (v0.12): inject ground measure range facts (m t >= 0) per occurring
  -- measure-term at the single point all constraints flow through. No-op when a
  -- constraint contains no FQApp, so measure-free .fq output is byte-identical.
  -- STRLIT: injectStrLitDistinct conjoins pairwise string-literal distinctness and
  -- injectStrLitLen (Stage 2) pins each literal's code-point length, both composed
  -- with the measure/byte range facts at the single choke point. The string
  -- facts are pure and constraint-derived; byte-inert without string literals.
  -- The byte-range family reads one piece of per-function state, the bytes
  -- evidence set (ARR-RANGE-NAME).
  -- TRUST-AXIOM family C: the SAME call that injects the ground facts reports
  -- which families it injected, keyed by the constraint's function tag. The
  -- bool-value family is injected upstream (per function, 'boolValArrs' is not
  -- in scope here), so its labels are recorded at that wrapper instead.
  let addConst c  = do
        -- ARR-RANGE-NAME: the byte-range family reads the function's bytes
        -- evidence set, registered by 'emitFnConstraints' before its first
        -- constraint. An untagged or unregistered constraint gets the empty set.
        bam <- readIORef bytesArrsRef
        let bytesArrs = Map.findWithDefault Set.empty (fnTagOf c) bam
        -- BUILTIN-PRE-LET-1: a measure term that sits in an env binder the
        -- constraint reads (`n = bytesLen b` behind a goal `n >= 0`) gets its
        -- ground fact too, exactly as if the goal named it.
        bmap <- readIORef bindMapRef
        let extra = envMeasureTerms bmap c
            (c', labels) = injectRangeFactsLabeledWith extra bytesArrs c
            -- STRLIT-LET-FACT-1: a string literal that sits in an env binder
            -- the constraint reads (a let-bound or lifted literal, `bind _bv_s
            -- : {v:Str | v = strlit_…}`) gets its length and distinctness facts
            -- too, read from the same reached binders as 'envMeasureTerms'.
            envLits = [ n | FQApp n [] <- extra, "strlit_" `T.isPrefixOf` n ]
            cFinal = injectStrLitLen envLits (injectStrLitDistinct envLits c')
        unless (null labels) $
          modifyIORef' groundFactsRef (++ [(fnTagOf c, labels)])
        -- CALL-RESULT-MARK-1 (Rev 2b item 2.3): a ground fact counts as a
        -- recorded fact only when it was injected HERE, after all three
        -- injectors ran. Only a constraint whose site wrote a record gets it.
        let before   = atomsOf (reftPred (conLhs c))
            injected = [ a | a <- atomsOf (reftPred (conLhs cFinal)), a `notElem` before ]
        modifyIORef' coneRecsRef (Map.adjust (\r -> r { crInjected = injected }) (conId c))
        modifyIORef' constsRef (++ [cFinal])
  let addQuals qs = modifyIORef' qualsRef (++ qs)
  let addData  d  = modifyIORef' dataRef  (++ [d])
  let addSkip  n  = modifyIORef' skippedRef (++ [n])
  let addOrigin cid orig = modifyIORef' tableRef (Map.insert cid orig)
  let addBodyFaithful n = modifyIORef' bodyFaithfulRef (++ [n])
  -- FALLBACK-CENSUS-1: the third argument is the refusal's constructs, empty
  -- for every cause that is not decided over a contract clause.
  let addBodyFallback n c cons = do
        modifyIORef' bodyFallbackRef (++ [(n, c)])
        unless (null cons) $ modifyIORef' fallbackConstructsRef (++ [(n, cons)])
  let addDiag d = modifyIORef' diagsRef (++ [d])
  let addEmittedPre n = modifyIORef' emittedPreRef (++ [n])
  let addEmittedPost n = modifyIORef' emittedPostRef (++ [n])
  let addCallPre n = modifyIORef' callPreRef (++ [n])  -- v0.9.0
  let addOverflowTainted n = modifyIORef' overflowTaintedRef (++ [n])  -- INT-1
  -- TRUST-AXIOM: an axiom-free function records nothing, so a bytes-free and
  -- map-free module keeps an empty list and emits no disclosure key.
  let addBuiltinAxioms n axs =
        unless (null axs) $ modifyIORef' builtinAxiomsRef (++ [(n, axs)])
  -- ABSTRACTION-VERDICT-1, CALLEE-POST-UNASSUMED-1: the call-result binders
  -- of one function's emitted body VC, each with its call ('CallBinder').
  let addCallBinders n cbs =
        unless (null cbs) $ modifyIORef' callBindersRef
          (Map.insertWith Map.union n (Map.fromList cbs))
  -- PAYLOAD-FACT-DROP-1: the payload binders of one function with a declared
  -- refinement nothing assumes, each with the name its value comes from; and
  -- what each call post of the body defines ('callPostFlows').
  let addPayloadSeeds n sds = modifyIORef' payloadSeedsRef (Map.insert n sds)
  -- TRUST-AXIOM family C: the per-function recorder the bool-value wrapper uses.
  let addGroundFacts n fams =
        unless (null fams) $ modifyIORef' groundFactsRef (++ [(n, fams)])
  -- ARR-RANGE-NAME: the per-function set of array names whose bytes-ness comes
  -- from a declared or resolved type ('bytesArrsOfVC'). 'addConst' reads it.
  let addBytesArrs n s = modifyIORef' bytesArrsRef (Map.insertWith Set.union n s)
  -- CALL-RESULT-MARK-1 (condition C1): the site that builds a constraint
  -- records, by position, what it put there. Written BEFORE 'addConst', which
  -- adds the injected atoms to the same entry.
  let addConeRec cid r = modifyIORef' coneRecsRef (Map.insert cid r)
  -- IMAGE-LIB-1: a determinacy VC is recorded here and built at assembly,
  -- with binder and constraint ids of its own file. It never calls
  -- 'freshBid', 'freshCid' or 'addConst', so the main file is unchanged.
  let addDet d = when (emitDeterminacy opts) $ modifyIORef' detRef (++ [d])

  -- PAIR-RET: emit the polymorphic product datatype `data Pair2 2 = [ | pair2 {...} ]`
  -- exactly once, only when the module actually uses pairs — so a pair-free module's
  -- .fq stays byte-identical (the NIW byte-inert convention). The single parametric
  -- decl serves every (Pair2 s0 s1) applied sort; no per-sort-pair dedup is needed.
  -- CTOR-FIELD-SORT-1: the entry module's sums, and their declarations,
  -- computed before the Pair2/Result checks so a field sort that names Result
  -- gets the Result declaration ('fieldSort'). Emitted in source order below.
  -- XMOD-CTOR-POST-1 (AoC B2b, D3): the imported sums the entry reaches are
  -- declared exactly as local ones. 'declaredSums' is the set every field-sort
  -- reader ('typeSorts', 'fieldSort', 'buildCtorSums') sees, and, since
  -- SCRUT-IMPORTED-TAG-1, the two match gates too ('localData' and the
  -- MatchCtx 'buildCtorData': tester facts, moved links, SEEDED-ALIAS).
  let localSums = Set.fromList [ n | STypeDef n (TSumType _) <- stmts ]
      importedSums = reachedImportedSums aliases cache stmts
      declaredSums = localSums `Set.union` Set.fromList (map fst importedSums)
      localDecls = [ typeSorts aliases declaredSums name body | STypeDef name body <- stmts ]
      importedDecls = concat [ typeSorts aliases declaredSums name body | (name, body) <- importedSums ]
      fieldsNameResult = or [ sortNamesResult s | ds <- localDecls ++ [importedDecls], FQDataDecl _ _ cs <- ds
                                                , (_, ss) <- cs, s <- ss ]
  when (moduleUsesPairs aliases dataScanStmts) $
    addData (FQDataDecl "Pair2" 2 [("pair2", [FQTyVar 0, FQTyVar 1])])

  -- COMP-4-RESULT: emit the polymorphic Result datatype once, only when the module
  -- CONSTRUCTS a Result (a `-> Result` admissible return or `(ok e)`/`(err e)` in a
  -- body/contract) — an eliminate-only module (Result param, scalar return, e.g.
  -- `settle`) never sorts a Result value (skolem path) and stays byte-identical.
  when (moduleConstructsResult aliases dataScanStmts || fieldsNameResult) $
    addData (FQDataDecl "Result" 2 [("ok", [FQTyVar 0]), ("err", [FQTyVar 1])])

  -- XMOD-CTOR-POST-1: the reached imported sums, in module-path then statement
  -- order, before the entry's own. A file that reaches none adds nothing.
  forM_ importedDecls addData

  -- Process each statement
  -- XMOD-CTOR-POST-1 (D5): a definition's contract and body reach translation
  -- with each qualified constructor value `m.C` of an imported sum resolved to
  -- `C` ('resolveQualStmt'); a file that names none is unchanged.
  let qualCtors = qualCtorMap cache
  forM_ (zip [0..] (map (resolveQualStmt qualCtors) stmts)) $ \(idx, stmt) ->
    case stmt of
      STypeDef name body ->
        -- Emit ADT sorts for TSumType members
        forM_ (typeSorts aliases declaredSums name body) addData

      SDefLogic name params mRet contract body ->
        emitFnConstraints opts srcFile freshCid freshBid addBind addConst
          addQuals addSkip addOrigin addBodyFaithful addBodyFallback addDiag
          addEmittedPre addEmittedPost addCallPre addOverflowTainted addBuiltinAxioms addCallBinders addPayloadSeeds addGroundFacts addBytesArrs addConeRec addDet bodyCounterRef aliases localSums declaredSums cenv (ownScc name) measureMap respRefs
          name params (effRet retTypes name mRet) contract (Just body) Nothing idx

      SLetrec name params mRet contract dec body -> do
        emitFnConstraints opts srcFile freshCid freshBid addBind addConst
          addQuals addSkip addOrigin addBodyFaithful addBodyFallback addDiag
          addEmittedPre addEmittedPost addCallPre addOverflowTainted addBuiltinAxioms addCallBinders addPayloadSeeds addGroundFacts addBytesArrs addConeRec addDet bodyCounterRef aliases localSums declaredSums cenv (ownScc name) measureMap respRefs
          name params (effRet retTypes name mRet) contract Nothing (Just dec) idx
        -- STRICT-LETREC-1: a letrec gets no body VC ('mBody' is Nothing above),
        -- so it is never body-faithful. It used to reach neither
        -- 'erBodyFaithfulFns' nor 'erBodyFallback', and '--strict-verified-core'
        -- (which reads the fallback list) passed a program of letrecs. It is
        -- recorded here once, whichever branch 'emitFnConstraints' took. The
        -- body decides the cause only (hole, then no post, then body); it is
        -- not emitted, so the .fq is unchanged. No construct label: the census
        -- counts construct labels, and a letrec refused no construct. The
        -- post test reads the contract with the return refinement folded in,
        -- as the body-VC path does.
        let effR       = effRet retTypes name mRet
            contractLr = augmentContractR aliases params effR contract
            causeLr | hasHole body                         = FallbackHole
                    | isNothing (contractPost contractLr)  = FallbackNoPost
                    | otherwise                            = FallbackBody
        when (emitBodyVCs opts && bodyVCTargeted opts name) $
          addBodyFallback name causeLr []

      -- LT-INV (v0.11): SDef and SDefShell emit constraints identically to SDefLogic.
      SDef name params mRet contract body ->
        emitFnConstraints opts srcFile freshCid freshBid addBind addConst
          addQuals addSkip addOrigin addBodyFaithful addBodyFallback addDiag
          addEmittedPre addEmittedPost addCallPre addOverflowTainted addBuiltinAxioms addCallBinders addPayloadSeeds addGroundFacts addBytesArrs addConeRec addDet bodyCounterRef aliases localSums declaredSums cenv (ownScc name) measureMap respRefs
          name params (effRet retTypes name mRet) contract (Just body) Nothing idx

      -- REC-DESCENT (v0.14.25): a def-shell's k=1 measure is threaded as 'mDec'
      -- for well-foundedness (e ≥ 0), reusing the letrec constraint path; the
      -- per-call-site strict descent is emitted from 'measureMap' in the body
      -- block. k>1 (lexicographic) is accepted but not discharged (W-DECREASES-LEX);
      -- a measure on a non-recursive def-shell is unused (W-DECREASES-UNUSED).
      -- GENERICS-1: a generic source never reaches the emitter; the
      -- specialization pass replaces it with its copies first. Reaching here
      -- is a compiler defect, refused rather than emitted with its type
      -- parameters mis-sorted as int ('typeToSort').
      SDefShell name _ _ _ _ _ tps@(_ : _) ->
        error $ "internal error (GENERICS-1): the generic def-shell '" <> T.unpack name
          <> "' :type-params " <> show (map fst tps)
          <> " reached the verifier unspecialized"
      SDefShell name params mRet contract body dec _ -> do
        -- REC-DESCENT lexicographic (k≥1): the FULL measure tuple is threaded via
        -- 'measureMap' and drives BOTH well-foundedness (≥0 per component) and the
        -- per-call-site lexicographic descent. 'mDec' is now letrec-only (Nothing here).
        when (not (null dec) && Set.notMember name recursiveNames) $
          addDiag $ mkWarning Nothing $ "W-DECREASES-UNUSED: '" <> name
            <> "' declares a decreases measure but is not self-recursive; no descent obligation is emitted."
        emitFnConstraints opts srcFile freshCid freshBid addBind addConst
          addQuals addSkip addOrigin addBodyFaithful addBodyFallback addDiag
          addEmittedPre addEmittedPost addCallPre addOverflowTainted addBuiltinAxioms addCallBinders addPayloadSeeds addGroundFacts addBytesArrs addConeRec addDet bodyCounterRef aliases localSums declaredSums cenv (ownScc name) measureMap respRefs
          name params (effRet retTypes name mRet) contract (Just body) Nothing idx

      -- v0.12.1: def-invariant emits constraints identically to SDefLogic.
      SDefInvariant name params mRet contract body ->
        emitFnConstraints opts srcFile freshCid freshBid addBind addConst
          addQuals addSkip addOrigin addBodyFaithful addBodyFallback addDiag
          addEmittedPre addEmittedPost addCallPre addOverflowTainted addBuiltinAxioms addCallBinders addPayloadSeeds addGroundFacts addBytesArrs addConeRec addDet bodyCounterRef aliases localSums declaredSums cenv (ownScc name) measureMap respRefs
          name params (effRet retTypes name mRet) contract (Just body) Nothing idx

      _ -> pure ()

  -- RESP-FACT-1 (§9, "the program-determined premise at an issuing site"): one
  -- `call-pre:<builtin>` constraint per premise site whose issuing argument is a
  -- SCALAR PARAMETER of the issuing def:   pre(def) ⇒ fact[v := param].
  -- No path guard (sound and incomplete: a branch-chosen code must be lifted
  -- into a parameter with a pre). A literal argument was folded at check and
  -- emits nothing. The pre is dropped to `true` when it mentions a non-scalar
  -- parameter, which makes the goal STRONGER, never weaker, and keeps every
  -- referenced symbol declared (only the scalar params are bound here).
  forM_ (rpPremises respPlan) $ \ps -> case psCase ps of
    PremiseFolded _ -> pure ()
    PremiseParam d _ p ->
      forM_ [ (i, params, c) | (i, s) <- zip [0 :: Int ..] stmts
                             , Just (n, params, _, c, _) <- [normalizeDefStmt s], n == d ]
            $ \(di, params, contract) -> do
        let fact      = psFact ps
            -- UPPER-BINDER-VERIFY-1 (D8): marked with the def's parameters.
            dsE       = markCtorRefs ctorSet (Set.fromList (map fst params))
                          . desugarCtorValuesA aliases (Set.fromList (map fst params))
            scalarPs  = [ (n, t) | (n, t) <- params, isScalarLike aliases t ]
            preUsable e = not (any (\(n, t) -> not (isScalarLike aliases t) && exprMentionsVar n e) params)
            mPre = case contractPre (augmentContractR aliases params Nothing contract) of
                     Just pre | preUsable pre -> exprToPredR (openIntHeads (dsE pre))
                     _                        -> Nothing
        case exprToPredR (dsE (renameVar (rfBinder fact) p (rfPredicate fact))) of
          Nothing -> pure ()
          Just factPred -> do
            paramBinds <- mapM (emitParamBind aliases freshBid addBind) scalarPs
            cid <- freshCid
            let cpTag = "call-pre:" <> psBuiltin ps
                lhs   = FQReft "v" FQInt (fromMaybe FQTrue mPre)
                rhs   = FQReft "v" FQInt factPred
            addConst (FQConstraint cid (map bindId paramBinds) lhs rhs [d, cpTag])
            addCallPre d
            addOrigin cid (ConstraintOrigin d cpTag ("/statements/" <> T.pack (show di) <> "/body") srcFile Nothing)
  -- RESP-FACT-1: the checker prints these on `check`; verify prints only
  -- checker ERRORS, so the emitter surfaces the same warnings on its own path.
  forM_ (rpWarnings respPlan) (addDiag . mkWarning Nothing)

  -- Assemble result
  dataDecs  <- readIORef dataRef
  quals     <- readIORef qualsRef
  binds0    <- readIORef bindsRef
  consts0   <- readIORef constsRef
  table     <- readIORef tableRef
  skipped   <- readIORef skippedRef
  bfaithful <- readIORef bodyFaithfulRef
  bfallback <- readIORef bodyFallbackRef
  fbConstructs <- readIORef fallbackConstructsRef
  diags     <- readIORef diagsRef
  emPre     <- readIORef emittedPreRef
  emPost    <- readIORef emittedPostRef
  callPre   <- readIORef callPreRef
  ovTainted <- readIORef overflowTaintedRef
  builtinAxioms <- readIORef builtinAxiomsRef  -- TRUST-AXIOM
  callBinders <- readIORef callBindersRef      -- ABSTRACTION-VERDICT-1
  payloadSeeds <- readIORef payloadSeedsRef    -- PAYLOAD-FACT-DROP-1
  coneRecs    <- readIORef coneRecsRef         -- CALL-RESULT-MARK-1
  groundFacts0 <- readIORef groundFactsRef     -- TRUST-AXIOM family C
  dets      <- readIORef detRef                -- IMAGE-LIB-1
  nextBid   <- readIORef bindRef
  -- MUL-VAR-1: the product pass, over the whole file, before the FREEVAR and
  -- name-collision guards below, so both see the monomial binders. A
  -- constraint with no product of two non-constant terms is returned as it
  -- came, so a product-free file prints byte-identical .fq.
  -- DIV-WD-REFUTE-LOST-1: the call-pre constraints, which may keep a
  -- refute-only copy when a limit refuses them.
  let callPreIds = Map.keysSet (Map.filter (("call-pre:" `T.isPrefixOf`) . coClause) table)
      pp      = productPass callPreIds (Map.keysSet table) (Map.fromList [ (bindId b, b) | b <- binds0 ]) nextBid consts0
      binds   = binds0 ++ ppBinds pp
      consts  = ppConstraints pp
      groundFacts = groundFacts0 ++ [ (n, ["product-facts"]) | n <- ppFactFns pp ]
                                 ++ [ (n, ["division-facts"]) | n <- ppDivFactFns pp ]
  -- NIW (v0.12): declare a UF constant for each measure symbol actually used in
  -- any constraint or binder. None used → empty section → byte-identical .fq.
  let ctorNames = Set.fromList $ concat
        [ fqCtorSym c : ("is$" <> fqCtorSym c)
            : [ fqCtorSym c <> "_" <> T.pack (show i) | i <- [0 .. length flds - 1] ]
        | d <- dataDecs, (c, flds) <- ddCtors d ]
      -- COMP-4 (a): datatype constructors are declared via `data`, not as UF
      -- constants — exclude them from the measure-symbol sweep (else a spurious
      -- `constant full : ...` collides with the FQData constructor). PAIR-RET: also
      -- exclude the per-constructor *selectors* (`<ctor>_<i>`, the field names) — a
      -- pair projection `(pair2_0 r)` applies a datatype selector in goal position, so
      -- the selector symbol now appears in the sweep where COMP-4 (match-skolem
      -- elimination) never surfaced it.
      -- CDP deep-dive Rev 5 (routed finding): the sweep used to miss measures
      -- referenced ONLY by an auto-synthesized qualifier (extractQualifiers)
      -- and nowhere in a constraint or binder — e.g. a post-condition
      -- referencing 'list-length' on a function whose body-VC fell back, so
      -- no constraint ever mentions 'listLen'. The qualifier still does, and
      -- liquid-fixpoint crashes ("Qualifier with free vars") on the
      -- undeclared symbol. Scanning 'quals' too closes the gap; 'quals'
      -- includes 'builtinQualifiers' (pure int comparisons, no measure
      -- symbols), so this is a no-op for programs that don't hit the gap.
      allAppNames = Set.unions $
           [ Set.union (appNames (reftPred (conLhs c))) (appNames (reftPred (conRhs c)))
           | c <- consts ]
        ++ [ appNames (reftPred (bindReft b)) | b <- binds ]
        ++ [ appNames (qualBody q) | q <- quals ]
      -- STRLIT: interned string-literal constants are NULLARY Str constants, not
      -- [Str]->int measure UFs — declare them separately and exclude them from the
      -- measure sweep (else measureConstant's default mis-declares them as unary
      -- functions and the solver sort-mismatches).
      strLitNames  = Set.filter ("strlit_" `T.isPrefixOf`) allAppNames
      strLitConsts = [ FQConstant n [] FQStr | n <- Set.toList strLitNames ]
      usedMeasures = allAppNames Set.\\ ctorNames Set.\\ arrayTheorySyms Set.\\ strLitNames
      measureConsts = map measureConstant (Set.toList usedMeasures)
  -- FQ-FREEVAR-GUARD-1. The check sits HERE, and not at `addConst`, for a reason
  -- the row that filed this work stated the other way round. `addConst` does see
  -- a constraint after the three injections, but it cannot see the bind table
  -- (a separate IORef) and it cannot see `strLitConsts`, which is computed above
  -- out of every constraint collected. A check at `addConst` would not yet know
  -- which `strlit_` names get declared, and would report them free. This is the
  -- first point at which the whole file exists.
  --
  -- A flagged constraint routes its OWNING FUNCTION to the fallback channel
  -- WHOLE, per LLMLL.md §5.3.3's exact-reflection rule and on the
  -- MAP-RET-POST-1 precedent. Whole includes the function's call-pre
  -- constraints: a body-fallback function emits none today, so keeping one here
  -- would invent a shape no other path produces.
  let fqFile0    = FQFile (measureConsts ++ strLitConsts) dataDecs quals binds consts
      freeCons   = fqFreeSymbols arrayTheorySyms fqFile0
      ownerOf c  = coFunction <$> Map.lookup (conId c) table
      freeByFn   = Map.fromListWith Set.union
                     [ (coFunction o, Set.fromList syms)
                     | (cid, syms) <- freeCons
                     , Just o <- [Map.lookup cid table] ]
      -- FQ-NAME-COLLIDE-1: the same routing for a constraint whose names reach
      -- the solver as one symbol. Here the solver need not crash: it can answer
      -- SAFE over two values it reads as one, so the function's VC is withdrawn
      -- and its post is assumed, never proved. When both guards flag one
      -- function, the collision takes the cause.
      collCons   = fqNameCollisions fqFile0
      collByFn   = Map.fromListWith Set.union
                     [ (coFunction o, Set.fromList syms)
                     | (cid, syms) <- collCons
                     , Just o <- [Map.lookup cid table] ]
      collRouted0 = Map.keysSet collByFn
      -- FQ-CTOR-SYM-COLLIDE-1 (plan D5, operator amendment S3). Two
      -- constructor, tester or selector names that 'fqCtorSym' prints as one
      -- symbol stop the solver ("already declared", "ambiguous constant") or
      -- let it read two values as one. The datatypes that hold them
      -- ('ctorColls'), closed under "a declaration with a field of such a
      -- type", are dropped from the file with every bind, constant and
      -- qualifier that names them. Every function with a constraint whose
      -- closure names one is routed whole, as 'collRouted' is; an
      -- unattributed one is an error for the file. A file with no collision
      -- takes the identity path and prints byte-identical .fq.
      ctorColls  = fqCtorSymCollisions dataDecs
      dtouch     = dataTouch dataDecs (Set.fromList [ cssType s | (_, ss) <- ctorColls, s <- ss ])
      dropping   = not (Set.null (dtTypes dtouch))
      bindMap0   = Map.fromList [ (bindId b, b) | b <- binds ]
      touchedOf c = if dropping then constraintTouchedTypes dtouch bindMap0 c else Set.empty
      dcollCons  = [ (c, ts) | c <- consts, let ts = touchedOf c, not (Set.null ts) ]
      dcollIds   = Set.fromList [ conId c | (c, _) <- dcollCons ]
      dcollByFn  = Map.fromListWith Set.union
                     [ (coFunction o, ts)
                     | (c, ts) <- dcollCons
                     , Just o <- [Map.lookup (conId c) table] ]
      dcollOrphans = [ (conId c, ts) | (c, ts) <- dcollCons
                     , isNothing (Map.lookup (conId c) table) ]
      collRouted = collRouted0 `Set.union` Map.keysSet dcollByFn
      -- ADT-CARRIER-COLLAPSE-1 firewall ('carrierCollapsedCtors'). A
      -- constraint whose closure (its two refinements and its environment
      -- binders) applies a constructor or selector whose declared field sort
      -- is collapsed routes its owning function whole, as the guards above do.
      -- The cause is 'FallbackBody' with the construct @ctor-carrier-collapse@,
      -- the construction-side twin of @match-payload-sort@: a designed
      -- refusal, where v0.46.1 closed this path only through the FREEVAR guard
      -- on an unprinted nullary constructor. A file that builds no collapsed
      -- constructor takes the identity path and prints byte-identical .fq.
      collapseSyms = Set.fromList $ concat
        [ fqCtorSym c : [ fqCtorSym c <> "_" <> T.pack (show i) | i <- [0 .. k - 1] ]
        | (c, k) <- carrierCollapsedCtors aliases declaredSums
                      ([ (n, b) | STypeDef n b <- stmts ] ++ importedSums) ]
      predCollapse p = Set.intersection collapseSyms (appNames p)
      bindCollapse b = predCollapse (reftPred (bindReft b))
      collapseCons
        | Set.null collapseSyms = []
        | otherwise =
            [ (c, syms)
            | c <- consts
            , let syms = Set.unions
                    ( predCollapse (reftPred (conLhs c))
                    : predCollapse (reftPred (conRhs c))
                    : [ bindCollapse b | i <- conEnv c, Just b <- [Map.lookup i bindMap0] ] )
            , not (Set.null syms) ]
      collapseByFn = Map.fromListWith Set.union
                       [ (coFunction o, syms)
                       | (c, syms) <- collapseCons
                       , Just o <- [Map.lookup (conId c) table] ]
      collapseRouted = Map.keysSet collapseByFn Set.\\ collRouted
      -- MUL-VAR-1: a constraint over a limit of "Limits" refuses whole. Its
      -- owning function is withdrawn on the same route, with the refusal's
      -- construct (nonlinear:*), as a product was refused before this row.
      prodByFn   = Map.fromListWith (++)
                     [ (coFunction o, [(coClause o, r, c)])
                     | (c, r) <- ppRefused pp
                     , Just o <- [Map.lookup (conId c) table] ]
      prodRouted = Map.keysSet prodByFn
      -- MUL-VAR-1 (finding 4): a product in the pre rides in the lhs of a
      -- post or body constraint, so the refused constraint alone cannot tell a
      -- pre from a body. The source can: a function whose pre holds a product
      -- of two non-constant terms and whose body holds none.
      preProductFns = Set.fromList
        [ n | st <- stmts, Just (n, _, _, c, b) <- [normalizeDefStmt st]
            , isJust (contractPre c >>= firstNonLinear)
            , isNothing (firstNonLinear b) ]
      -- DIV-VAR-1: a division by a divisor that is not ground counts as a
      -- product does.
      firstNonLinear e0 = let e = readerExpr e0 in firstNonConstProduct e <|> firstVarDivision e
      -- PAYLOAD-INTRO-PATH-BLIND (AoC B2b step 9 run 5): a payload obligation
      -- whose argument is not a forwarded parameter is undecidable at its
      -- emission site, so its owning function is withdrawn whole (fallback,
      -- construct payload-sub) rather than refuted.
      blindRouted = Set.fromList
        [ coFunction o | c <- consts, Just o <- [Map.lookup (conId c) table]
                       , "payload-sub-blind:" `T.isPrefixOf` coClause o ]
        Set.\\ (collRouted `Set.union` collapseRouted)
      routed     = Map.keysSet freeByFn `Set.union` collRouted `Set.union` prodRouted
                     `Set.union` collapseRouted `Set.union` blindRouted
      -- A flagged constraint with no origin cannot be attributed to a function,
      -- so it is KEPT and the solver still refuses the file. That is exactly the
      -- behaviour this guard replaces, narrowed to the one case it cannot
      -- decide, and it is now reported instead of reaching the user as a crash.
      orphans    = [ (cid, syms) | (cid, syms) <- freeCons
                   , isNothing (Map.lookup cid table) ]
      -- FQ-NAME-COLLIDE-1: an unattributed collision has no function to route,
      -- and the solver may answer SAFE on it, so it is an ERROR for the file
      -- ('verify' exits 1 and writes no sidecar).
      collOrphans = [ (cid, syms) | (cid, syms) <- collCons
                    , isNothing (Map.lookup cid table) ]
      -- DIV-WD-REFUTE-LOST-1: a refute-only call-pre copy stays when its
      -- function is routed by the product pass alone. A function the FREEVAR
      -- or name-collision guard routed keeps none: its constraints may name
      -- an undeclared symbol, or two values as one.
      refuteOnly = Set.fromList
        [ cid | cid <- ppRefuteOnly pp
              , Just o <- [Map.lookup cid table]
              , not (coFunction o `Set.member` Map.keysSet freeByFn)
              , not (coFunction o `Set.member` collRouted)
              , not (coFunction o `Set.member` collapseRouted) ]
      keptCons   = [ c | c <- consts
                   , not (conId c `Set.member` dcollIds)
                   , conId c `Set.member` refuteOnly
                     || maybe True (not . (`Set.member` routed)) (ownerOf c) ]
      -- FQ-CTOR-SYM-COLLIDE-1: 'fqDropData' is the identity when nothing collides.
      -- ADT-CARRIER-COLLAPSE-1: a bind or qualifier that names a collapsed
      -- constructor is dropped too, unless a kept constraint still holds the
      -- bind (an unattributed one, which the solver then refuses as before).
      keptEnv    = Set.fromList (concatMap conEnv keptCons)
      dropCollapse f
        | Set.null collapseSyms = f
        | otherwise = f
            { fqBinds      = [ b | b <- fqBinds f
                                 , Set.null (bindCollapse b) || bindId b `Set.member` keptEnv ]
            , fqQualifiers = [ q | q <- fqQualifiers f, Set.null (predCollapse (qualBody q)) ] }
      fqFile     = fqDropTheoryOrphans (dropCollapse (fqDropData dtouch fqFile0 { fqConstraints = keptCons }))
      bfaithful' = [ n | n <- bfaithful, not (n `Set.member` routed) ]
      bfallback' = bfallback
                ++ [ (n, if n `Set.member` collRouted then FallbackNameCollision
                         else if n `Set.member` collapseRouted then FallbackBody
                         else if n `Set.member` blindRouted && not (Map.member n freeByFn)
                                 && not (Map.member n prodByFn) then FallbackBody
                         else maybe FallbackUnboundSymbols (productRefusalCause (n `Set.member` preProductFns)) (Map.lookup n prodByFn))
                   | n <- Set.toList routed, n `notElem` map fst bfallback ]
      -- MUL-VAR-1: the construct of a product refusal, for a function this
      -- route moved (one already in fallback keeps its own).
      prodConstructs =
        [ (n, nub [ PNF.refConstruct r | (_, r, _) <- rs ])
        | (n, rs) <- Map.toList prodByFn
        , n `notElem` map fst bfallback, not (n `Set.member` collRouted)
        , not (n `Set.member` collapseRouted) ]
      -- ADT-CARRIER-COLLAPSE-1: the firewall's construct, for a function this
      -- route moved (one already in fallback keeps its own).
      collapseConstructs =
        [ (n, ["ctor-carrier-collapse"])
        | n <- Set.toList collapseRouted, n `notElem` map fst bfallback ]
        ++
        [ (n, ["payload-sub"])
        | n <- Set.toList blindRouted, n `notElem` map fst bfallback
        , not (Map.member n freeByFn), not (Map.member n prodByFn) ]
      -- DECREASES-LEN-1 (DX): the guard's warnings carry a code in the JSON
      -- diagnostic, as W-BODY-FALLBACK does, so an agent can key on them.
      freeVarDiag t = (mkWarning Nothing t) { diagCode = Just "W-FQ-FREEVAR" }
      guardDiags =
           [ freeVarDiag $ "W-FQ-FREEVAR: '" <> n
               <> "' emitted a constraint naming " <> T.intercalate ", " (Set.toList syms)
               <> ", which the constraint's own environment does not declare."
               <> " Its body VC is withdrawn and its post is assumed."
           | (n, syms) <- Map.toList freeByFn ]
        ++ [ freeVarDiag $ "W-FQ-FREEVAR: constraint " <> T.pack (show cid)
               <> " names " <> T.intercalate ", " syms
               <> ", which its own environment does not declare, and no origin"
               <> " attributes the constraint to a function."
           | (cid, syms) <- orphans ]
        -- FQ-RESERVED-NAME-1: a clash with a function of the solver has one name,
        -- so its text differs. Code and kind are the same.
        ++ [ (mkWarning Nothing $ "W-FQ-NAME-COLLIDE: '" <> n
               <> "' emitted a constraint that names " <> T.intercalate ", " (map quoteName (Set.toList thy))
               <> ", which the solver defines itself."
               <> " Its body VC is withdrawn and its post is assumed."
               <> " Give the parameter or binder another name.")
               { diagCode = Just "W-FQ-NAME-COLLIDE", diagKind = Just "fq-name-collision" }
           | (n, syms) <- Map.toList collByFn
           , let thy = Set.filter (isFQTheoryName . sanitizeFQId) syms, not (Set.null thy) ]
        ++ [ (mkWarning Nothing $ "W-FQ-NAME-COLLIDE: '" <> n
               <> "' emitted a constraint in which " <> T.intercalate ", " (map quoteName (Set.toList syms))
               <> " reach the solver as one symbol, so it could identify two values."
               <> " Its body VC is withdrawn and its post is assumed."
               <> " Rename the parameter or binder so that no two names differ only in"
               <> " '-', '?', '.' or '_', and none spells an internal name"
               <> " (result, v, _bv_*, strlit_*, ctor_*).")
               { diagCode = Just "W-FQ-NAME-COLLIDE", diagKind = Just "fq-name-collision" }
           | (n, syms0) <- Map.toList collByFn
           , let syms = Set.filter (not . isFQTheoryName . sanitizeFQId) syms0
           , not (Set.null syms) ]
        ++ [ (mkError Nothing $ "fq-name-collision: constraint " <> T.pack (show cid)
               <> " holds " <> T.intercalate ", " (map quoteName syms)
               <> ", which reach the solver as one symbol, and no origin attributes"
               <> " the constraint to a function. The file cannot be verified.")
               { diagKind = Just "fq-name-collision" }
           | (cid, syms) <- collOrphans ]
        -- FQ-CTOR-SYM-COLLIDE-1: one warning per function routed for a
        -- dropped datatype, naming the types and the source spellings.
        ++ [ (mkWarning Nothing $ "W-FQ-NAME-COLLIDE: '" <> n
               <> "' uses " <> typesText tys <> ", which the solver file cannot declare: "
               <> collText tys
               <> ". Its body VC is withdrawn and its post is assumed."
               <> " Rename one so that no two constructor or field names differ only in"
               <> " case, '-' or '_'.")
               { diagCode = Just "W-FQ-NAME-COLLIDE", diagKind = Just "fq-name-collision" }
           | (n, tys) <- Map.toList dcollByFn ]
        ++ [ (mkError Nothing $ "fq-name-collision: constraint " <> T.pack (show cid)
               <> " uses " <> typesText tys <> ", which the solver file cannot declare ("
               <> collText tys <> "), and no origin attributes the constraint to a"
               <> " function. The file cannot be verified.")
               { diagKind = Just "fq-name-collision" }
           | (cid, tys) <- dcollOrphans ]
        -- ADT-CARRIER-COLLAPSE-1: one W-BODY-FALLBACK per function the
        -- firewall moved, naming the construct as a translator refusal does.
        ++ [ mkBodyFallbackWarning n (renderFallbackCause FallbackBody) cs []
           | (n, cs) <- collapseConstructs ]
        -- MUL-VAR-1 ("Messages"): a function a limit refused gets the
        -- W-BODY-FALLBACK product text, pointed at its first refused
        -- constraint. Before, the route was silent.
        -- DIV-WD-REFUTE-LOST-1: a constant divisor below 1 is named; the
        -- constraint is not over a limit.
        ++ [ mkBodyFallbackProduct n (PNF.refConstruct r) (Just (coJsonPtr o))
               (maybe ProductOverLimit ProductGroundDivisor (firstGroundDivisorBelow1 c))
           | (n, rs) <- Map.toList prodByFn
           , (_, r, c) : _ <- [sortOn (\(_, _, x) -> conId x) rs]
           , n `notElem` map fst bfallback, not (n `Set.member` collRouted)
           , Just o <- [Map.lookup (conId c) table] ]
        ++ [ (mkWarning Nothing $ "W-FQ-PRODUCT-ORPHAN: constraint " <> T.pack (show cid)
               <> " holds a product over a limit (" <> PNF.refWhy r
               <> "), and no origin attributes it to a function. Its goal is set to false.")
               { diagCode = Just "W-FQ-PRODUCT-ORPHAN" }
           | (cid, r) <- ppOrphans pp ]
      quoteName t = "'" <> t <> "'"
      -- FQ-CTOR-SYM-COLLIDE-1: message parts. A type that is dropped only
      -- because a field names a colliding type is reported with every
      -- collision, since it holds one of them.
      typesText tys = (if Set.size tys == 1 then "type " else "types ")
                      <> T.intercalate ", " (Set.toList tys)
      collText tys =
        let shown = [ (img, ss) | (img, ss) <- ctorColls
                                , not ("is$" `T.isPrefixOf` img) ]
            mine  = [ x | x@(_, ss) <- shown, any ((`Set.member` tys) . cssType) ss ]
        in T.intercalate "; "
             [ T.intercalate " and " (map srcText ss)
                 <> " reach the solver as one symbol (" <> img <> ")"
             | (img, ss) <- if null mine then shown else mine ]
      srcText s = case cssRole s of
        CtorSymField i -> "field " <> T.pack (show i) <> " of " <> quoteName (cssCtor s)
                          <> " (type " <> cssType s <> ")"
        -- XMOD-CTOR-POST-1 (D4): two datatype names that print alike.
        CtorSymTypeName -> "type " <> quoteName (cssType s)
        -- SORT-NAME-CAPTURE: a user type printed as a reserved sort name.
        CtorSymReserved -> "the solver sort " <> cssType s
        _              -> "constructor " <> quoteName (cssCtor s) <> " (type " <> cssType s <> ")"
      -- DECREASES-LEN-1: descent is emitted inside the body VC only, so a
      -- self-recursive def-shell that declares a measure and ends in the
      -- fallback set (any cause, including the FREEVAR routing just above) had
      -- its measure dropped with nothing naming the clause. Say so, fail-closed:
      -- the function stays termination_unverified (descentDischargedFns reads
      -- the body-faithful set).
      measuredIdx = Map.fromList
        [ (n, i) | (i, SDefShell n _ _ _ _ dec _) <- zip [0 :: Int ..] stmts, not (null dec) ]
      undischargedDiags =
        [ mkDecreasesUndischarged n (renderFallbackCause cause) i
        | (n, cause) <- bfallback'
        , n `Set.member` recursiveNames
        , Just i <- [Map.lookup n measuredIdx] ]
      -- ABSTRACTION-VERDICT-1 (byte-io-proposal Rev 2, Part 0, clause 2). A
      -- constraint is marked when its environment holds two or more DISTINCT
      -- call results of one callee. The VC gives every call a fresh result and
      -- no congruence, so an UNSAFE answer on such a constraint may be a model
      -- no pure function realizes. Computed over the KEPT constraints, after
      -- the FREEVAR routing above. The environment is already path-precise
      -- (each flattened path binds exactly the calls on it), so for clause 2
      -- the whole env is the coarse form the design allows.
      -- Binders map to callees through the emitted BodyVC
      -- ('collectCallBinders'), never by parsing names; a map-returning call's
      -- $has/$val components count as the one call they belong to.
      -- Clause 1 (CHAR-CODE-1; CALL-RESULT-MARK-1, Rev 2b item 2): an
      -- environment that holds a result of an 'abstractedBuiltins' callee
      -- runs the cone of influence ('LLMLL.AbstractionCone'). The seeds are
      -- every such result in the environment; the constraint is marked when
      -- the cone reaches its goal or a path atom, or when its site wrote no
      -- record ('erConeRecs'; fail-closed). Then each clause-1 callee in the
      -- environment qualifies, with no call count. Such a callee is a sealed
      -- builtin, so it enters through its name and not through 'cbAbstractable'.
      -- The attribution stays the first qualifying callee by name.
      bindNames = Map.fromList [ (bindId b, bindName b) | b <- binds ]
      bindById  = Map.fromList [ (bindId b, b) | b <- binds ]
      keptIds   = Set.fromList (map conId keptCons)
      -- AoC B5 (plan D8b, user decision 7): the seed-by-name trigger. A kept
      -- constraint whose lhs, rhs or an environment refinement names a
      -- 'clause1SeedUFs' symbol as an application head also enters clause 1,
      -- through the symbol's owning builtin ('clause1SeedOwner'), with no
      -- call binder needed (a clause `llmllStrCat` term in a function whose
      -- body is `0`). The owner is in 'abstractedBuiltins', so it qualifies
      -- exactly when the cone hits, which a seed symbol in the goal or a path
      -- atom does. It can only add marks.
      seedOwnersOf c =
        let heads = Set.unions
              ( seedAppHeads (reftPred (conLhs c)) : seedAppHeads (reftPred (conRhs c))
              : [ seedAppHeads (reftPred (bindReft b))
                | bid <- conEnv c, Just b <- [Map.lookup bid bindById] ] )
        in [ o | u <- Set.toAscList clause1SeedUFs, u `Set.member` heads
               , Just o <- [Map.lookup u clause1SeedOwner] ]
      abstracted = Map.fromList
        [ (conId c, callee)
        | c <- keptCons
        , Just owner <- [ownerOf c]
        , let bmap = Map.findWithDefault Map.empty owner callBinders
              perCallee = Map.fromListWith Set.union $
                [ (cal, Set.singleton root)
                | bid <- conEnv c
                , Just nm <- [Map.lookup bid bindNames]
                , Just b <- [Map.lookup nm bmap]
                , cbAbstractable b || builtinBinder b
                , let (cal, root) = ((cbCallee b, builtinBinder b), cbRoot b) ]
                ++ [ ((o, True), Set.empty) | o <- seedOwnersOf c ]
              -- the seed binders: every clause-1 result in this environment
              -- (B5-ADV-RESIDUE-1 item 4: keyed on the binding, 'builtinBinder',
              -- so a parameter named like a builtin is no seed)
              seeds = Set.fromList
                [ nm
                | bid <- conEnv c
                , Just nm <- [Map.lookup bid bindNames]
                , Just b <- [Map.lookup nm bmap]
                , builtinBinder b ]
              coneHit = coneHits bindById (Map.lookup (conId c) coneRecs) seeds c
              -- keyed by (callee, is a real builtin): a call through a
              -- parameter named like a builtin takes the two-call rule, as
              -- the same call through @f@ does
              qualifies (_, isB) roots
                | isB       = coneHit
                | otherwise = Set.size roots >= 2
        , (callee, _) : _ <- [ [ (cal, roots) | ((cal, isB), roots) <- Map.toAscList perCallee
                                              , qualifies (cal, isB) roots ] ] ]
      -- CALLEE-POST-UNASSUMED-1 (post-conj-split professor review P1, P8). A
      -- constraint is marked when its environment holds the result of a call
      -- whose callee post exists and was not assumed at that call
      -- ('cvPostUnassumed'). The verifier dropped an authored hypothesis, so
      -- an UNSAFE answer on it is a may-counterexample, not a disproof. The
      -- whole (path-precise) environment, as 'abstracted' above, not the cone
      -- of influence: the stated cost is that a wrong caller of such a callee
      -- falls back too. The first marking callee by name is kept.
      postUnassumed = Map.fromList
        [ (conId c, callee)
        | c <- keptCons
        , Just owner <- [ownerOf c]
        , Just bmap <- [Map.lookup owner callBinders]
        , Just callee <- [ Set.lookupMin (Set.fromList
                             [ cbCallee b
                             | bid <- conEnv c
                             , Just nm <- [Map.lookup bid bindNames]
                             , Just b <- [Map.lookup nm bmap]
                             , cbUnassumed b ]) ] ]
      -- PAYLOAD-FACT-DROP-1: a constraint is marked when a payload binder of its
      -- own environment, whose declared refinement nothing assumes, reaches its
      -- goal or a path atom ('payloadConeHits'). Read on the constraint as the site
      -- built it, before the product pass: the pass rewrites the recorded atoms
      -- and adds facts over the factors, which join nothing new.
      payloadUnassumed = Map.fromList
        [ (conId c1, src)
        | c1 <- keptCons
        , Just owner <- [ownerOf c1]
        , Just (seedMap, posts) <- [Map.lookup owner payloadSeeds]
        , let c = Map.findWithDefault c1 (conId c1) built
              here = [ (src, Set.singleton nm)
                     | bid <- conEnv c, Just nm <- [Map.lookup bid bindNames]
                     , Just src <- [Map.lookup nm seedMap] ]
              hit = payloadConeHits bindById (Map.lookup (conId c) coneRecs) posts
        , (src, _) : _ <- [ filter (\(_, sds) -> hit sds c)
                              (Map.toAscList (Map.fromListWith Set.union here)) ] ]
      built = Map.fromList [ (conId c, c) | c <- consts0 ]
  return EmitResult
    { erFQFile            = fqFile
    , erFQText            = emitFQFile fqFile
    , erConstraintTable   = table
    , erSkipped           = skipped
    , erBodyFaithfulFns   = bfaithful'
    , erBodyFallback      = map fst bfallback'
    , erBodyFallbackCauses = bfallback'
    , erFallbackConstructs = fbConstructs ++ prodConstructs ++ collapseConstructs
    , erDiagnostics       = diags ++ guardDiags ++ undischargedDiags
    -- A routed function emitted nothing that survived, so it must leave these
    -- four lists too. `erCallPreFns` prints "call-pre obligations: <fn>", and
    -- leaving a routed function there claims an obligation the .fq no longer
    -- carries. `erOverflowTaintedFns` is defined over body-faithful functions,
    -- which a routed function is no longer.
    , erEmittedPre        = filter (not . (`Set.member` routed)) emPre
    , erEmittedPost       = filter (not . (`Set.member` routed)) emPost
    , erCallPreFns        = filter (not . (`Set.member` routed)) callPre
    , erOverflowTaintedFns = filter (not . (`Set.member` routed)) ovTainted
    , erMeasuredFns        = [ n | (n, (_, es)) <- Map.toList measureMap, all (isJust . measureToPredR) es ]
    -- TRUST-AXIOM: a routed function's body VC is withdrawn, so the axioms it
    -- assumed are no longer assumed by anything. Drop it, for the same reason
    -- `erCallPreFns` drops it above.
    , erBuiltinAxioms      = filter (not . (`Set.member` routed) . fst) builtinAxioms
    -- TRUST-AXIOM family C: collapse per-constraint rows to one set per
    -- function. The same family fires on many constraints of one body.
    , erGroundFactFamilies =
        [ (n, fams)
        | n <- nub (map fst groundFacts)
        , not (T.null n), not (n `Set.member` routed)
        , let fams = nub (concat [ fs | (m, fs) <- groundFacts, m == n ]) ]
    , erAbstracted         = abstracted
    , erConeRecs           = Map.restrictKeys coneRecs keptIds
    , erPostUnassumed      = postUnassumed
    , erPayloadUnassumed   = payloadUnassumed
    , erProductMarked      = Set.fromList
        [ conId c
        | c <- keptCons
        , let envPreds = [ reftPred (bindReft b) | i <- conEnv c, Just b <- [Map.lookup i bindById] ]
              syms = Set.unions (map predSymbols (reftPred (conLhs c) : reftPred (conRhs c) : envPreds))
        , any (\s -> any (`T.isPrefixOf` s) [PNF.mulSymPrefix, PNF.divSymPrefix, PNF.modSymPrefix]) (Set.toList syms) ]
    , erMonoTable          = Map.restrictKeys (ppMonoTable pp) keptIds
    , erProductLhs         = Map.restrictKeys (ppBaseLhs pp) keptIds
    , erProductPairs       = Map.restrictKeys (ppPairs pp) keptIds
    , erMeasuredRecursive  =
        [ (n, i) | (n, i) <- Map.toList measuredIdx, n `Set.member` recursiveNames ]
    , erTabulateGens       = tabulateGensOf cache stmts
    , erDivDefs            = divDefsOf consts0
    , erRefuteOnlyIds      = refuteOnly
      -- IMAGE-LIB-1: a function the guards above routed is not body-faithful,
      -- so its determinacy VC is dropped with it.
    , erDeterminacy        =
        if emitDeterminacy opts
          -- FQ-CTOR-SYM-COLLIDE-1: from the file with the colliding
          -- datatypes dropped. A function they touch is routed, so it is not
          -- body-faithful and has no VC here; a VC whose environment still
          -- names a dropped bind is left out, fail-closed.
          then if not dropping
            then Just (buildDeterminacyFile fqFile0 binds0 nextBid (Set.fromList bfaithful') dets)
            else
              let detFile  = fqDropData dtouch fqFile0
                  keptBids = Set.fromList (map bindId (fqBinds detFile))
                  detBinds = [ b | b <- binds0, bindId b `Set.member` keptBids ]
                  dets'    = [ d | d <- dets, all (`Set.member` keptBids) (dpEnv d) ]
              in Just (buildDeterminacyFile detFile detBinds nextBid (Set.fromList bfaithful') dets')
          else Nothing
    }

-- | IMAGE-LIB-1: one determinacy VC recorded at the body-post site.
data DetPending = DetPending
  { dpName :: Name          -- ^ the function
  , dpEnv  :: [FQBindId]    -- ^ the parameter environment of its body-post constraints
  , dpSort :: FQSort        -- ^ the result sort (int or bool)
  , dpPre  :: Maybe FQPred  -- ^ the translated pre, as in the body-post lhs
  , dpPost :: FQPred        -- ^ the translated post, as in the body-post rhs
  , dpStmt :: Int           -- ^ statement index
  } deriving (Show)

-- | IMAGE-LIB-1: the two result binders of a determinacy VC. The @$@ keeps
-- them out of the source name space; 'fqNameCollisions' is still run on the
-- file, so a parameter that prints as the same symbol drops the VC.
determinacyResultNames :: (Text, Text)
determinacyResultNames = ("result$det1", "result$det2")

-- | IMAGE-LIB-1 (Part D, "Exact posts"): the determinacy file,
--
-- > pre(x) ∧ post(x, r1) ∧ post(x, r2) ⟹ r1 = r2
--
-- one constraint per body-faithful function, with ids of its own (0, 1, …)
-- and two fresh result binders numbered after the main file's binders. The
-- environment is the parameter environment of the function's body-post
-- constraints, so the binder facts are the same; the main file's binders it
-- names are copied in. Then 'productPass' runs on these constraints alone,
-- as it ran on the main ones, so a product or a division in the post prints
-- as the same @mul##k@ or @div##k@ at both result binders. A constraint the
-- pass refuses, or one that names a symbol it does not declare or that
-- collides with another, is dropped: its function's post is not exact.
buildDeterminacyFile :: FQFile -> [FQBind] -> FQBindId -> Set.Set Name -> [DetPending]
                     -> (FQFile, Map FQConstraintId Name)
buildDeterminacyFile mainFile mainBinds next0 faithful dets =
  let kept = [ d | d <- dets, dpName d `Set.member` faithful ]
      (n1, n2) = determinacyResultNames
      one (k, d) =
        let b1 = next0 + 2 * k
            b2 = b1 + 1
            at r = applySubst (Map.singleton "result" (FQVar r)) (dpPost d)
            lhs = conjoinAll (maybeToList (dpPre d) ++ [at n1, at n2])
            rhs = FQBinPred FQEq (FQVar n1) (FQVar n2)
        in ( [ FQBind b1 n1 (FQReft "v" (dpSort d) FQTrue)
             , FQBind b2 n2 (FQReft "v" (dpSort d) FQTrue) ]
           -- The bound variable is @result@, as in the body-post constraint:
           -- the language reserves it, so it shadows no parameter (a
           -- parameter may be named @v@).
           , FQConstraint k (dpEnv d ++ [b1, b2])
               (FQReft "result" (dpSort d) lhs) (FQReft "result" (dpSort d) rhs)
               [dpName d, "determinacy"] )
      built     = map one (zip [0 ..] kept)
      resBinds  = concatMap fst built
      cons0     = map snd built
      owners0   = Map.fromList [ (conId c, dpName d) | (c, d) <- zip cons0 kept ]
      usedIds   = Set.fromList (concatMap conEnv cons0)
      envBinds  = [ b | b <- mainBinds, bindId b `Set.member` usedIds ]
      allBinds0 = envBinds ++ resBinds
      next1     = next0 + length resBinds
      pp        = productPass Set.empty (Map.keysSet owners0)
                    (Map.fromList [ (bindId b, b) | b <- allBinds0 ]) next1 cons0
      refused   = Set.fromList [ conId c | (c, _) <- ppRefused pp ]
      cons1     = [ c | c <- ppConstraints pp, not (conId c `Set.member` refused) ]
      file0     = FQFile (fqConstants mainFile) (fqDataDecls mainFile) []
                         (allBinds0 ++ ppBinds pp) cons1
      bad       = Set.fromList (map fst (fqFreeSymbols arrayTheorySyms file0)
                                ++ map fst (fqNameCollisions file0))
      file      = fqDropTheoryOrphans file0 { fqConstraints = [ c | c <- cons1, not (conId c `Set.member` bad) ] }
      -- A constraint whose goal the normal form proved is gone from the
      -- file and stays in the map: its VC holds. A refused or dropped one
      -- leaves both.
      owners    = Map.withoutKeys owners0 (refused `Set.union` bad)
  in (file, owners)

-- | IMAGE-LIB-1: the exact-post answer for each candidate function, read
-- fail-closed from the determinacy run. A function is exact only when it has
-- a determinacy VC and the run checked every constraint and did not report
-- that one: 'FQSafe', or 'FQUnsafe' with a non-empty list of ids that all
-- belong to the file. No run ('Nothing'), an error, a resource limit, an
-- empty or foreign id list, or no VC give 'False'.
exactPostsOf :: [Name] -> Map FQConstraintId Name -> Maybe FQVerifyResult -> Map Name Bool
exactPostsOf candidates owners mResult =
  Map.fromList [ (n, n `Set.member` exact) | n <- candidates ]
  where
    exact = case mResult of
      Just FQSafe -> Set.fromList (Map.elems owners)
      Just (FQUnsafe ids@(_ : _))
        | all (`Map.member` owners) ids ->
            Set.fromList (Map.elems owners)
              `Set.difference` Set.fromList [ n | (cid, n) <- Map.toList owners, cid `elem` ids ]
      _ -> Set.empty

-- | DIV-VAR-1 ('erDivDefs'): the divisor of each definedness constraint of a
-- division. Only 'partialPre' @PDivVar@ gives a goal of the form @d >= 1@ under
-- one of these tags.
divDefsOf :: [FQConstraint] -> Map FQConstraintId PNF.Poly
divDefsOf cs = Map.fromList
  [ (conId c, p)
  | c <- cs
  , any isDivTag (conTag c)
  , FQBinPred FQGe d (FQLit 1) <- [reftPred (conRhs c)]
  , Right p <- [PNF.toPoly d] ]
  where
    isDivTag t = isWdClause t || t `elem` [ "call-pre:" <> op | op <- Set.toList exactDivBuiltins ]

-- | BYTES-TABULATE-1 ('erTabulateGens'): each entry function's generators.
-- A generator defined in the entry module is marked 'Nothing'; its verdict is
-- decided after the solver. An imported one is marked by its gated post
-- evidence ('erFullyVerifiedAdmissible'), resolved as 'seedImportedContracts'
-- keys it (qualified by module path, or bare); every module that resolves the
-- name must hold verified evidence, and a name no module resolves is False.
tabulateGensOf :: ModuleCache -> [Statement] -> Map Name [(Name, Maybe Bool)]
tabulateGensOf cache stmts = Map.fromList
  [ (nm, [ (g, status g) | g <- nub gs ])
  | Just (nm, ps, body) <- map fnOf stmts
  , let gs = tabulateGensScoped (map fst ps) (legacyExpr body)
  , not (null gs) ]
  where
    fnOf st = case st of
      SDefLogic n ps _ _ b       -> Just (n, ps, b)
      SLetrec n ps _ _ _ b       -> Just (n, ps, b)
      SDef n ps _ _ b            -> Just (n, ps, b)
      SDefShell n ps _ _ b _ _   -> Just (n, ps, b)
      SDefInvariant n ps _ _ b   -> Just (n, ps, b)
      _                          -> Nothing
    localDefs = Set.fromList [ n | Just (n, _, _) <- map fnOf stmts ]
    status g
      | g `Set.member` localDefs = Nothing
      | otherwise = Just (case [ cs | menv <- Map.elems cache, Just cs <- [lookupIn menv g] ] of
                            []  -> False
                            css -> all (erFullyVerifiedAdmissible . csPost) css)
    lookupIn menv g =
      let prefix = T.intercalate "." (mePath menv) <> "."
      in Map.lookup (fromMaybe g (T.stripPrefix prefix g)) (meContractStatus menv)

-- ---------------------------------------------------------------------------
-- Per-function constraint emission
-- ---------------------------------------------------------------------------

emitFnConstraints
  :: EmitOptions
  -> FilePath
  -> IO FQConstraintId    -- fresh constraint ID
  -> IO FQBindId          -- fresh binder ID
  -> (FQBind       -> IO ())
  -> (FQConstraint -> IO ())
  -> ([FQQualifier] -> IO ())
  -> (Text -> IO ())       -- record skipped function
  -> (FQConstraintId -> ConstraintOrigin -> IO ())
  -> (Text -> IO ())       -- record body-faithful function
  -> (Text -> FallbackCause -> [Text] -> IO ())  -- record body-fallback function, with its cause (FALLBACK-REASON-CONST-1) and the refusing constructs (FALLBACK-CENSUS-1)
  -> (Diagnostic -> IO ()) -- emit diagnostics
  -> (Text -> IO ())       -- v0.8.0: record emitted pre clause
  -> (Text -> IO ())       -- v0.8.0: record emitted post clause
  -> (Text -> IO ())       -- v0.9.0: record call-pre obligation
  -> (Text -> IO ())       -- INT-1: record overflow-tainted function
  -> (Text -> [BuiltinAxiom] -> IO ())  -- TRUST-AXIOM: record the sealed-builtin axioms this body VC assumed
  -> (Text -> [(Name, CallBinder)] -> IO ())  -- ABSTRACTION-VERDICT-1: record the call-result binders
  -> (Text -> (Map Name Name, PostFlows) -> IO ())    -- PAYLOAD-FACT-DROP-1: record the payload binders with an unassumed refinement
  -> (Text -> [Text] -> IO ())          -- TRUST-AXIOM family C: record the ground-fact families
  -> (Text -> Set.Set Text -> IO ())   -- ARR-RANGE-NAME: record the bytes-typed array names
  -> (FQConstraintId -> ConeRec -> IO ())  -- CALL-RESULT-MARK-1: record a constraint's cone data
  -> (DetPending -> IO ())                 -- IMAGE-LIB-1: record a determinacy VC (built at assembly)
  -> IORef Int             -- body-VC alpha-renaming counter
  -> AliasMap              -- v0.8.0: type alias map for isIntLike
  -> Set.Set Name          -- the ENTRY module's sums (unread since SCRUT-IMPORTED-TAG-1)
  -> Set.Set Name          -- CTOR-FIELD-SORT-1, XMOD-CTOR-POST-1: the sums this file's .fq declares ('fieldSort')
  -> ContractEnv           -- v0.9.0: contract environment for compositional VC
  -> Set.Set Name          -- DESCENT-SCC-1: the caller's own SCC (empty when acyclic)
  -> Map Name ([Name], [Expr]) -- REC-DESCENT: name → (params, measure tuple)
  -> Map Name RefEnv       -- RESP-FACT-1: per-def Response arm-binder refinements (§5.3)
  -> Name
  -> [(Name, Type)]
  -> Maybe Type
  -> Contract
  -> Maybe Expr            -- Just body = function body (Nothing for letrec)
  -> Maybe Expr            -- Just dec = letrec :decreases OR def-shell k=1 measure (well-foundedness)
  -> Int                   -- statement index (for JSON Pointer)
  -> IO ()
emitFnConstraints opts srcFile freshCid freshBid addBind addConst0 addQuals
    addSkip addOrigin addBodyFaithful addBodyFallback addDiag
    addEmittedPre addEmittedPost addCallPre addOverflowTainted addBuiltinAxioms addCallBinders addPayloadSeeds addGroundFacts addBytesArrs addConeRec addDet bodyCounterRef aliases _localSums declaredSums cenvAll sccSet measureMap respRefs
    name params mRet contract0 mBody mDec stmtIdx = do

  -- FN-SHADOW-1 (fn-param-uf-1-proposal R1): a parameter or local binder
  -- shadows a top-level function of the same name. Every reader of a call head
  -- in this function's emission (the EApp clause of 'bodyToPredM', the ANF
  -- hoist set, 'arrGateActive', the carrier/sum argument scans, the
  -- Result-scrutinee and bytes-call sorts) consults this function's contract
  -- environment, so a name the function binds is removed from it here.
  -- Without this a call through a parameter `pick` assumed the top-level
  -- `pick`'s post (a false SAFE; the built program calls the parameter).
  -- Removing a name for the WHOLE function is a sound over-approximation: a
  -- top-level call in a scope the binder does not reach loses its contract
  -- and falls back. Callers still see this function's own entry in
  -- 'cenvAll'.
  --
  -- FN-PARAM-UF-1 (R2): a FUNCTION-TYPED parameter is added back as a callee
  -- with its own signature and an EMPTY contract, so a call through it is
  -- emitted exactly as a call to an uncontracted named function: a fresh,
  -- unconstrained result binder at the return type's sort, hoisted by ANF,
  -- with payload-subtyping as for any callee, and no pre or post. Nothing is
  -- assumed about the function value, so the VC holds for every value bound
  -- to the parameter. Only parameters: a let-, match- or lambda-bound
  -- function value stays outside the fragment.
  let cenv = Map.union (fnParamCallees aliases params) (scopedContractEnv cenvAll params mBody)
  -- DIV-POST-WD-EVIDENCE-1 (adversary C1): a function-typed parameter re-added
  -- above shadows a proved import of the same name, so it leaves the
  -- proved-callee set too; a call through it assumes only @d /= 0@.
  -- Belt-and-braces, unreachable today: a proved import is always qualified
  -- (@m.f@) and AST-NAME-DOT-1 refuses a dotted parameter name, so no
  -- parameter can carry a proved callee's name; and 'fnParamCallees'
  -- contracts carry no post, so 'assumedPostWD' is never reached through one.
  -- Kept so a later change to either rule cannot make a parameter inherit a
  -- proved post.
      provedCallees = emitProvedCallees opts
                        `Set.difference` Map.keysSet (fnParamCallees aliases params)

  -- NIW (v0.12, F-NIW-1): fold refinement-aliased param predicates into this
  -- function's own effective precondition, so the body VC assumes them
  -- (elim-side). The intro-side (callers prove them) is handled via the
  -- augmented cenv in buildContractEnv.
  -- DEF-RET Unit 2: dually, fold a refinement-aliased RETURN into the effective
  -- postcondition, so the body VC PROVES it (introduction, §3.4.1). A non-Σ_auto
  -- return refinement makes the augmented post untranslatable → existing
  -- mPostPred=Nothing fallback (the §3.4.5 firewall) — no special guard needed.
  -- COMP-3b-general (Phase 1): desugar nullary-constructor values to int tags in
  -- the contract (and, below, the body) before translation, so an idiomatic enum
  -- function reduces to the int-tag QF-LIA form the verifier already discharges.
  let contractAug = augmentContractR aliases params mRet contract0
      dsExpr      = desugarCtorValuesA aliases (Set.fromList (map fst params))
      -- MATCH-WIDEN STRETCH (v0.14.12): a scrutinee-constructor clause `(= sig Continue)`
      -- over a two-arm PAYLOAD-bearing sum param rewrites to `(= sig$tag k)` (k = the
      -- constructor's declaration-order tag), discharging against the seeded free int
      -- tag the match's BranchVC declares — instead of leaving the opaque sum unsorted
      -- (FLOOR fallback). Scoped to NON-all-nullary two-arm sums: all-nullary enums are
      -- already lowered by desugarCtorValues/buildCtorTagMap, and the existing corpus
      -- has no mixed-sum `=Ctor` post, so this is a no-op there (equivalence preserved).
      -- Only params ACTUALLY MATCHED in the body qualify: a matched scrutinee's
      -- <v>$tag is declared by the match's BranchVC, so the desugared `<v>$tag=k` is
      -- well-sorted. A param referenced via `=Ctor` but never matched keeps its bare
      -- form → the FLOOR guard falls back to contract-only (no free-var crash).
      -- SCRUT-RESULT-LET-1: the body as the translator reads it. A match on a
      -- known `ok p` reads the parameter `p` itself, so the scans below, which
      -- decide what is declared for a parameter and how its payload is linked
      -- to its value, must see `p` there. 'mBody' itself for a body that builds
      -- no `ok` or `err`.
      mScan       = resolvedForScan <$> mBody
      matchedVs   = maybe Set.empty matchedScrutVars mScan
      scrutTagMap = Map.fromList
        [ (v, declOrderTags ctors)
        | (v, t) <- params
        , v `Set.member` matchedVs
        , TSumType ctors <- [resolveAliasTy aliases t]
        , length ctors >= 2    -- MATCH-WIDEN-2: n-ary (was ==2); mixed sums only (any payload)
        , any (isJust . snd) ctors ]
      -- UPPER-BINDER-VERIFY-1 (D8): constructor references are marked last,
      -- with this function's parameters bound; 'desugarScrutCtor' still reads
      -- the bare `(= v Ctor)` form it rewrites.
      ctorSet     = aliasCtorNames aliases
      paramSet    = Set.fromList (map fst params)
      dsAll e     = markCtorRefs ctorSet paramSet (desugarScrutCtor scrutTagMap (dsExpr e))
      -- The body form ('markBodyCtorRefs'): what 'bodyToPredM' reads.
      markBody b  = markBodyCtorRefs ctorSet paramSet (dsExpr b)
      contractM   = contractAug { contractPre  = dsAll <$> contractPre contractAug
                                , contractPost = dsAll <$> contractPost contractAug }
      contractQ   = contractM { contractPre  = openIntHeads <$> contractPre contractM
                              , contractPost = openIntHeads <$> contractPost contractM }
      -- MINMAX-FRAG-1 residue: mark `min`, `max` and `abs` in the contract with the
      -- name set the body uses, so a contract call is proved as a body call is.
      -- Qualifiers read 'contractQ', unmarked, so the qualifier set is unchanged.
      nameScope   = paramSet `Set.union` Map.keysSet cenv
      contract    = assertContract ("a clause of " <> name) nameScope $
                    markContractIntBuiltins nameScope contractM

  -- Only handle integer-typed parameters (linear arithmetic fragment)
  let intParams = [ (n, t) | (n, t) <- params, isScalarLike aliases t ]
  -- LEVER-A1: the per-function activation gate (§5). When on, bytes[n] params
  -- join the binder set at the array sort (family-1 fact in the binder reft),
  -- and the result sort of a bytes return is the array sort. When off — a
  -- function that neither mentions an array-class op, nor calls an
  -- array-op-contracted callee, nor (MAP-IF-1, AoC B4 D8) has an
  -- array-encodable map or bytes parameter or return type — arrParams and
  -- mapParams are empty and sortA1 coincides with typeToSortA: byte-identical
  -- .fq. A map- or bytes-typed function is now always gated on.
  -- LEVER-A2: the gate's mention set widens to the map ops, and admissible
  -- map[int,int] params split into the two-array encoding (m$has / m$val,
  -- proposal §5 Rev 1.1: presence is an int-0/1 array). A map param at any
  -- other key/value sort is NOT split — the reflection cases require split
  -- binders (mapPairTermsB roots on them), so obligations over it fall back.
  let arrGate = arrGateActive cenv contract mBody || arrTypeRelevant aliases params mRet
      arrParams = if arrGate
                    then [ (n, t) | (n, t) <- params, isBytesTy aliases t ]
                    else []
      mapParams = if arrGate
                    then [ (n, t) | (n, t) <- params, mapArrEncodableTy aliases t ]
                    else []
      -- LEVER-A2.2: the $val arrays of this function's bool-valued maps (params
      -- + result). Each occurring Map_select on one carries the ground value-
      -- range fact 0 ≤ v ≤ 1 (injectBoolValRangeFacts, wrapped into addConst
      -- below) — the byte-range discipline at the value sort, making the {0,1}
      -- encoding exact. Empty off-gate and for int-valued maps → byte-identical.
      boolValArrs = if arrGate
                      then Set.fromList
                             [ n <> "$val"
                             | (n, t) <- params ++ [ ("result", rt) | Just rt <- [mRet] ]
                             , boolValuedMapTy aliases t ]
                      else Set.empty
      addConst c = do
        -- TRUST-AXIOM family C: the bool-value range fact is assumed too.
        let (c', labels) = injectBoolValRangeFactsLabeled boolValArrs c
        unless (null labels) $ addGroundFacts (fnTagOf c) labels
        addConst0 c'
      -- BYTES-UNSIZED-1: the unsized `bytes` takes the array sort too.
      sortA1 t
        | arrGate, isBytesTy aliases t = byteArraySort
        | otherwise                    = typeToSortA aliases t
  -- ARR-RANGE-NAME: the seed of the bytes evidence set is every param and the
  -- result whose declared (or RET-RESOLVE-resolved) type is bytes[n]. It is
  -- registered before this function's first constraint; the body walk below
  -- extends it before any body constraint is added.
  let bytesSeed = Set.fromList
        [ n | (n, t) <- params ++ [ ("result", rt) | Just rt <- [mRet] ]
            , isBytesTy aliases t ]
  addBytesArrs name bytesSeed
  -- NIW (v0.12): non-int params used as measure arguments get an opaque carrier
  -- binder so (strLen s) / (listLen xs) resolve to an in-scope symbol. Scoped to
  -- genuinely-used measure args (scan of contract + body) so measure-free
  -- functions emit byte-identical .fq.
  let measureVars = Set.unions
        [ maybe Set.empty measureArgVarsR (contractPre contract)
        , maybe Set.empty measureArgVarsR (contractPost contract)
        , maybe Set.empty measureArgVarsR mScan
        -- DECREASES-LEN-1: the (decreases …) measure is scanned too. A
        -- `(list-length xs)` / `(string-length s)` measure whose argument the
        -- contract and body never name otherwise left `xs` unbound, so the
        -- well-foundedness constraint named a free symbol, FQ-FREEVAR-GUARD-1
        -- withdrew the whole function, and a measure that does not decrease was
        -- never refuted. A def-shell's tuple comes from 'measureMap'; a
        -- letrec's single measure from 'mDec'.
        , Set.unions (map measureArgVarsR
            (maybe [] snd (Map.lookup name measureMap) ++ maybeToList mDec))
        -- F-NIW-2: carrier vars passed as arguments to a measure-refined callee
        -- param need binding too, so the emitted call-pre obligation references
        -- an in-scope symbol (intro-side).
        , maybe Set.empty (collectCallArgCarrierVars aliases cenv) mScan
        -- STRLIT: string params compared against a string literal now reflect and
        -- need an in-scope FQStr carrier binder. STRLIT-BODY-1: the BODY is
        -- scanned too. The body side did NOT already bind a plain string param:
        -- 'bodyToPredM' reflects a var only through a body-SortEnv entry, and
        -- 'strParamKeys' below seeded none for an `=` operand, so `(= s "ok")`
        -- as the body's own computation fell back whole.
        , maybe Set.empty strEqOperandVars (contractPre contract)
        , maybe Set.empty strEqOperandVars (contractPost contract)
        , maybe Set.empty strEqOperandVars mScan
        -- A2.2-string (residue lift): string params used as map-put VALUES need
        -- the FQStr carrier binder too — in contracts AND in the body (the body
        -- VC references the param name through the shared param binders).
        , maybe Set.empty mapPutValVars (contractPre contract)
        , maybe Set.empty mapPutValVars (contractPost contract)
        , maybe Set.empty mapPutValVars mScan
        -- A2.2-string (keys): string params used as map KEYS need the carrier too.
        , maybe Set.empty mapKeyVars (contractPre contract)
        , maybe Set.empty mapKeyVars (contractPost contract)
        , maybe Set.empty mapKeyVars mScan
        -- STR-PAYLOAD-CTOR-1: string params used as a constructor argument,
        -- `(Named s)` or `(ok s)`, need the carrier too. Without it the reflected
        -- constructor term names an undeclared `s` and FQ-FREEVAR-GUARD-1
        -- withdraws the body VC. STRING params only: a `list` param is a
        -- measure sort too, and seeding it would open construction through a
        -- recursive list carrier (ACR-4, `build-list.llmll`), a §5.3.3 decision
        -- this row does not make.
        , Set.filter isStrParam $ Set.unions
            [ maybe Set.empty ctorArgVars (contractPre contract)
            , maybe Set.empty ctorArgVars (contractPost contract)
            -- UPPER-BINDER-VERIFY-1: over the body the reflection reads.
            , maybe Set.empty (ctorArgVars . markBody) mScan
            -- TAIL-VAR-1: a string param returned as a result leaf, `s` or
            -- `(if c s "x")`, needs the carrier too, for the same reason.
            , maybe Set.empty tailVars mScan
            -- CALL-CONGRUENCE-1: a string param passed to a callee the body
            -- calls twice or more is named by the congruence fact
            -- ('addCongruence'), so it needs the carrier too. Without it
            -- FQ-FREEVAR-GUARD-1 withdraws a body that verified before.
            , maybe Set.empty (congStrArgVars cenv) mScan ] ]
      isStrParam n = any (\(p, t) -> p == n && isStrLike aliases t) params
      measureParams = [ (n, t) | (n, t) <- params
                      , n `Set.member` measureVars
                      , isMeasureSort aliases t
                      , not (isIntLike aliases t) ]
      -- PAIR-PROJ-LET-1: a pair param joins the binder set at its applied
      -- product sort. Before this, 'isScalarLike' (int-like OR bool-like)
      -- admitted no pair, so a body that projected a pair param emitted
      -- `(pair2_1 s)` with nothing declaring `s`: liquid-fixpoint answered
      -- "Constraint with free vars [s]" and exited 1, and since
      -- FQ-FREEVAR-GUARD-1 the owning function routes to fallback instead.
      -- The sort was never the obstacle. 'typeToSortA' is total on TPair and
      -- the RESULT binder has emitted the same applied sort since PAIR-RET.
      --
      -- 'sortableComponent' is the filter, and it is the same arbiter
      -- 'sigPairUnsafe' already applies to the signature: a component that
      -- cannot be sorted faithfully (a non-admissible or recursive payload
      -- sum) would make the binder sort disagree with the reflected term,
      -- which is the sort-error crash class rather than the free-symbol one.
      -- Such a function still falls back whole, through the unchanged
      -- 'contractSigGuardsBlock'.
      pairParams = [ (n, t) | (n, t) <- params
                   , TPair a b <- [resolveAliasTy aliases t]
                   , sortableComponent aliases a
                   , sortableComponent aliases b ]
      -- SUM-VALUE-1: a payload-sum param with an admissible native datatype
      -- sort, named by a contract clause or returned as a body leaf. Only
      -- these get a value binder, so a function that matches on the param
      -- once keeps its .fq byte-identical. A param passed to a callee whose
      -- contract names that argument needs one too ('sumCallArgVars'), and so
      -- does a param matched twice ('rematchedSumParams', below).
      -- CALLEE-DATA-SORT-1: the datatype return sort of each contracted callee.
      -- PAIR-ALIAS-PARAM-1: a callee returning a pair alias takes the Pair2
      -- sort too; the alias-unaware 'calleeRetSort' fallback made it int.
      calleeSorts = Map.fromList $
                      [ (f, s) | (f, (_, _, Just rt)) <- Map.toList cenv
                               , Just s <- [sumValueSort aliases rt] ]
                   ++ [ (f, typeToSortA aliases rt) | (f, (_, _, Just rt)) <- Map.toList cenv
                      , TPair a b <- [resolveAliasTy aliases rt]
                      , sortableComponent aliases a
                      , sortableComponent aliases b ]
      --
      -- SCRUT-SEEDED-ALIAS-1: a payload-sum param that two or more matches
      -- scrutinize (directly or through a let alias chain) needs one too.
      -- Without a value binder both matches discriminate the one tag binder
      -- but their payload binders are two unrelated skolems, so the second
      -- match cannot learn that its payload equals the first's. With it, each
      -- match links its payload to the one value (tag = k => v = C_k p), and
      -- constructor injectivity makes the payloads equal. Only a datatype
      -- this module's .fq declares is admitted (the ADV-1 'declaredData'
      -- test): a local sum or a reached imported one ('declaredSums',
      -- SCRUT-IMPORTED-TAG-1). A sum the .fq does not declare has no data
      -- line, so its constructor would be swept up as a constant and the
      -- solver would stop on a sort error. A param matched at most once
      -- keeps its .fq byte-identical.
      localData = declaredData (buildCtorData aliases declaredSums)
      declaredHereSort (FQData d) = d `Set.member` localData
      declaredHereSort _          = False
      rematched = maybe Set.empty rematchedSumParams mScan
      sumValParams = [ (n, s) | (n, t) <- params
                     , Just s <- [sumValueSort aliases t]
                     , any (maybe False (exprMentionsVar n))
                           [contractPre contract, contractPost contract]
                       || n `Set.member` maybe Set.empty
                            (\b -> tailVars b `Set.union` sumCallArgVars cenv b) mScan
                       || (n `Set.member` rematched && declaredHereSort s) ]
      -- SCRUT-RESULT-LET-1: a parameter whose payload one run can read in two or
      -- more matches, at least one of them through a resolved `ok` or `err`,
      -- when nothing links the payload binders to one value: every Result
      -- parameter, and a payload sum with no value binder. The second match
      -- would read an unrelated payload and refute correct code, so the body
      -- falls back ('viaRereads'). A Result inside a parameter's payload has no
      -- value binder either.
      rereads = maybe Set.empty (viaRereads . resolvedViaScan) mBody
      unlinkedRematch = or
        [ case resolveAliasTy aliases t of
            TResult _ _ -> True
            TSumType cs -> any (isJust . snd) cs && n `notElem` map fst sumValParams
            _           -> False
        | (n, t) <- params, n `Set.member` rereads ]
        || any isPayloadPath rereads
  -- v0.8.0: Fix dead early-exit — check condition and exit early if nothing to verify.
  let hasContract = isJust (contractPre contract) || isJust (contractPost contract)
      hasIntParams = not (null intParams)
  -- Only proceed if there are int params or contracts to verify
  if not hasIntParams && not hasContract
    -- CORE-GATE-LAMBDA-SKIP-1: a function with no int-sorted parameter and no
    -- contract emits nothing, but it still falls back as no-post (or hole).
    -- It used to reach neither 'erBodyFaithfulFns' nor 'erBodyFallback', so
    -- '--strict-verified-core' (which reads the fallback list) passed it
    -- silently. The cause is this int-parameter test, not lambda use. No
    -- binder, constraint or diagnostic is added, so the .fq is unchanged. A
    -- letrec ('mBody' Nothing) is skipped here: STRICT-LETREC-1 records it as
    -- a fallback at its 'SLetrec' call site, once, on both branches.
    then when (emitBodyVCs opts && bodyVCTargeted opts name) $ forM_ mBody $ \b ->
           addBodyFallback name (if hasHole b then FallbackHole else FallbackNoPost) []
    else do

    -- Emit binders for int params plus any measure-argument carrier params (NIW)
    -- plus, under the LEVER-A1 gate, bytes[n] params at the array sort, plus
    -- (PAIR-PROJ-LET-1) any sortable pair param at its applied product sort.
    paramBinds <- mapM (emitParamBind aliases freshBid addBind)
                       (intParams ++ measureParams ++ arrParams ++ pairParams)
    -- LEVER-A2: each gated map[int,int] param splits into its two component
    -- binders (m$has at int-0/1, m$val at the value array), both unconstrained
    -- (FQTrue) — a symbolic map is an arbitrary pair of arrays; the encoding's
    -- semantics live in how the ops read/write the pair, not in binder facts.
    -- A2.2-string: the $val binder threads the value-array sort (Str for a
    -- string-valued map, else the int-element mapArraySort); $has is always
    -- int-0/1. This is the param-side of the single sort-threading seam.
    mapCompBinds <- fmap concat $ forM mapParams $ \(n, t) ->
      forM [("$has", mapHasArraySort aliases t), ("$val", mapValArraySort aliases t)] $ \(sfx, srt) -> do
        bid <- freshBid
        let b = FQBind bid (n <> sfx) (FQReft "v" srt FQTrue)
        addBind b
        return b
    -- SUM-VALUE-1: a payload-sum param a clause names as a value, or the body
    -- returns as a leaf, or (SCRUT-SEEDED-ALIAS-1) two matches scrutinize,
    -- binds at its native datatype sort. Unconstrained: the
    -- opaque-sum match elimination links it to each arm (tag = k ⇒ v = Cₖ pₖ).
    sumValBinds <- forM sumValParams $ \(n, s) -> do
      bid <- freshBid
      let b = FQBind bid n (FQReft "v" s FQTrue)
      addBind b
      return b
    let envIds = map bindId paramBinds ++ map bindId mapCompBinds ++ map bindId sumValBinds
    -- CALL-RESULT-MARK-1 (Rev 2b item 2.5): the parameters are frozen in the
    -- clause-1 cone, in emitted form.
        coneParams = Set.unions (map (predSymbols . FQVar)
                       (map fst params ++ map bindName (paramBinds ++ mapCompBinds ++ sumValBinds)))

    -- Emit qualifiers extracted from pre/post
    -- BOOL-FRAG (v0.14.15): qualifier params must carry their REAL sort. A bool
    -- var emitted as `int` makes `(not b)` an ill-sorted `not` over int, which
    -- crashes liquid-fixpoint ("free vars [not]"); and/or survive by coercion but
    -- not does not. Sort result + params from the signature; others default int.
    let qualSortMap = Map.fromList $
          ("result", maybe FQInt sortA1 mRet)
          : [ (pn, sortA1 pt) | (pn, pt) <- params ]
        preQuals  = maybe [] (extractQualifiersR qualSortMap "pre"  name) (contractPre contractQ)
        postQuals = maybe [] (extractQualifiersR qualSortMap "post" name) (contractPost contractQ)
    addQuals (preQuals ++ postQuals)

    -- Emit standalone pre-condition constraint (legacy, non-body-VC mode only)
    -- v0.8.0: When body VCs are active, standalone pre/post constraints are
    -- suppressed. Body VCs encode the correct proof obligation:
    --   P ∧ (result = ⟦body⟧) ⟹ Q
    -- Standalone constraints (lhs true, rhs P) are not sound proof obligations.
    unless (emitBodyVCs opts) $ case contractPre contract of
      Nothing  -> pure ()
      Just pre ->
        case exprToPredR pre of
          Nothing   -> addSkip name  -- non-linear: skip with note
          Just pred -> do
            cid  <- freshCid
            let lhs = FQReft "v" FQInt FQTrue   -- no lhs restriction
                rhs = FQReft "v" FQInt pred
                c   = FQConstraint cid envIds lhs rhs [name, "pre"]
            addConst c
            addEmittedPre name  -- v0.8.0: track that this pre actually emitted
            let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/pre"
            addOrigin cid (ConstraintOrigin name "pre" ptr srcFile Nothing)

    -- Emit standalone post-condition constraint (legacy, non-body-VC mode only)
    -- PAIR-RET-2: a non-sortable pair component would mis-sort the result binder
    -- here too; skip rather than emit a crash-inducing constraint.
    unless (emitBodyVCs opts || sigPairUnsafe aliases params mRet || resultReturnUnsafe aliases mRet) $ case contractPost contract of
      Nothing   -> pure ()
      Just post ->
        case exprToPredR post of
          Nothing   -> addSkip name
          Just pred -> do
            cid    <- freshCid
            -- 'result' binder: type inferred from return annotation
            let retSort = maybe FQInt sortA1 mRet
            rbid   <- freshBid
            let resultBind = FQBind rbid "result" (FQReft "v" retSort FQTrue)
            addBind resultBind
            let lhs = FQReft "result" retSort FQTrue
                rhs = FQReft "result" retSort pred
                c   = FQConstraint cid (envIds ++ [rbid]) lhs rhs [name, "post"]
            addConst c
            addEmittedPost name  -- v0.8.0: track that this post actually emitted
            let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/post"
            addOrigin cid (ConstraintOrigin name "post" ptr srcFile Nothing)

    -- Emit well-foundedness constraints: pre ⟹ eᵢ ≥ 0, ONE PER measure component.
    -- REC-DESCENT lexicographic: a def-shell's FULL tuple comes from 'measureMap'
    -- (a ≥0 floor per component, so the lexicographic order on ℕᵏ is well-founded —
    -- professor ruling (a)); a letrec's single :decreases still comes from 'mDec'.
    -- The measure is a TERM (decPred), not a predicate — the constraint proves the
    -- value is a natural number, well-founding the < order the descent uses. k=1 is
    -- unchanged (a single ≥0, same constraint-id order → byte-identical .fq).
    let wfMeasures = case Map.lookup name measureMap of
                       Just (_, decs) -> decs             -- def-shell: full tuple
                       -- letrec: single measure (UPPER-BINDER-VERIFY-1: marked
                       -- with the parameters, as 'measureMap' is)
                       Nothing        -> maybe [] (pure . markCtorRefs ctorSet paramSet) mDec
        mWfPre = contractPre contract >>= exprToPredR
    forM_ wfMeasures $ \decE ->
      case measureToPredR decE of
        Nothing      -> addSkip name  -- untranslatable component: skip (SCC stays partial)
        -- DECREASES-LIT-COMPONENT-1 (D10): a closed component is decided
        -- here. A true floor (a literal @0 >= 0@) emits no constraint:
        -- liquid-fixpoint simplifies it to @true@ and stops ("RHS without
        -- single conjunct"). A false floor keeps the constraint, rhs
        -- @false@, same origin, so it is refuted with the same message.
        Just decPred | evalClosedFQ (FQBinPred FQGe decPred (FQLit 0)) == Just True -> pure ()
        Just decPred -> do
          cid  <- freshCid
          let wfGoal = FQBinPred FQGe decPred (FQLit 0)
              lhs = FQReft "v" FQInt (fromMaybe FQTrue mWfPre)
              rhs = FQReft "v" FQInt (if evalClosedFQ wfGoal == Just False then FQFalse else wfGoal)
              c   = FQConstraint cid envIds lhs rhs [name, "decreases"]
          addConst c
          let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/decreases"
          addOrigin cid (ConstraintOrigin name "decreases" ptr srcFile Nothing)

    -- v0.8.0: Emit body-faithful verification conditions
    -- Body VCs prove: P ∧ (result = ⟦body⟧) ⟹ Q
    when (emitBodyVCs opts && bodyVCTargeted opts name) $ case mBody of
      Nothing -> pure ()  -- letrec: no body VC (recursive, excluded from BODY-VC-0); its fallback is recorded at the 'SLetrec' call site (STRICT-LETREC-1)
      Just body -> do
        -- Fallback policy (§0.7): require translatable post. If pre exists, it must
        -- also be translatable, otherwise fallback conservatively.
        -- DEF-RET Unit 2: `contract` here already has the return refinement folded
        -- into its post (augmentContractPost above), so a refinement-aliased return
        -- is proven as part of the post goal. A non-Σ_auto return refinement makes
        -- this post untranslatable → mPostPred=Nothing → fallback (§3.4.5 firewall),
        -- exactly the Unit-1 conservative behavior, now via the existing path.
        -- CLASSIFY-MEASURE: the three ungated type-level guards (PAIR-RET-2
        -- non-sortable pair component, COMP-4-RESULT non-admissible Result
        -- payload, MATCH-WIDEN bare opaque-sum param mention — each would
        -- crash or mis-sort liquid-fixpoint) are composed in
        -- 'contractSigGuardsBlock', which the classifier shares — one arbiter,
        -- no drift (§6.1).
        -- FALLBACK-REASON-CONST-1: the whole-contract refusals, each attributed
        -- to the clause that caused it. These are the SAME guards, in the SAME
        -- order, that decide 'mPostPred' below; only the label is new, so the
        -- Nothing/Just outcome and the emitted .fq are unchanged. Before this,
        -- a refusal reached through the PRE (a whole-array = in the pre, or a
        -- blocked map clause in the pre) was reported as a post failure.
        -- FALLBACK-CENSUS-1: each guard leg also names the construct class that
        -- refused the clause. A guard refusal is NOT visible to
        -- 'refusedConstructs' (the clause itself translates; the guard refuses
        -- it for a typing reason), so the label comes from the leg, not the walk.
        let postCause
              -- CLASSIFY-MEASURE: signature-level guards (non-sortable pair
              -- component, non-admissible Result payload, bare opaque-sum
              -- param) are neither clause's fault.
              | contractSigGuardsBlockR aliases params mRet contract = Just (FallbackContractSig, ["guard:signature"])
              -- LEVER-A1 (review F1): whole-structure = / /= over a bytes
              -- operand is unconditionally out-of-fragment → contract-only
              -- fallback (never reflected to array equality; §7 row 4).
              -- LEVER-A2: same rule for map operands (wholeArrEqClause
              -- covers both bytes-ish and map-ish operands).
              | arrGate && wholeArrEqClause aliases params mRet (contractPost contract) = Just (FallbackContractPost, ["guard:whole-structure-eq"])
              | arrGate && wholeArrEqClause aliases params mRet (contractPre contract)  = Just (FallbackContractPre, ["guard:whole-structure-eq"])
              -- LEVER-A2: a map-op-bearing clause whose map-typed
              -- params/result are not all admissible map[int,int], or
              -- whose map-put value args are not int-in-context, would
              -- reflect against binders that don't exist (or at the
              -- wrong element sort) — free-var/ill-sort crash, not a
              -- fallback. Route the whole contract to fallback instead
              -- (§6.1: never a partial reflection). Attributed to the post
              -- when the post mentions a map op, else to the pre.
              | (exprMentionsMapOpM (contractPost contract)
                  || exprMentionsMapOpM (contractPre contract))
                && mapClauseBlocked aliases params mRet
                     (contractPost contract) (contractPre contract)
                  = Just ( if exprMentionsMapOpM (contractPost contract)
                             then FallbackContractPost else FallbackContractPre
                         , ["guard:map-clause"] )
              | otherwise = Nothing
            mPostPred | Just _ <- postCause = Nothing
                      | otherwise           = contractPost contract >>= exprToPredR
            mPrePred  = case contractPre contract of
                          Nothing  -> Just Nothing       -- no pre is fine
                          Just pre -> case exprToPredR pre of
                                        Nothing -> Nothing    -- pre exists but untranslatable → fallback
                                        Just p  -> Just (Just p)
        -- FALLBACK-CENSUS-1: an unfilled hole and an absent post are decided
        -- BEFORE the clause causes. Both used to arrive here as a contract-post
        -- refusal, which is what made the first two hand censuses wrong in the
        -- same direction. Neither decision changes the Nothing/Just outcome
        -- above, so the emitted .fq is unchanged.
        -- FALLBACK-ATTRIB-1: a contract cause raises W-BODY-FALLBACK, as a body
        -- cause does. It was recorded in the trust report and said nowhere in
        -- the text output. A hole or an absent post still raises nothing.
        let holeBody = hasHole body
            noPost   = isNothing (contractPost contract)
            contractFallback c cons = do
              addBodyFallback name c cons
              addDiag (mkBodyFallbackWarning name (renderFallbackCause c) cons [])
        case (mPostPred, mPrePred) of
          (Nothing, _)
            | holeBody  -> addBodyFallback name FallbackHole []
            | noPost    -> addBodyFallback name FallbackNoPost []
            | otherwise -> case postCause of
                Just (c, cons) -> contractFallback c cons  -- a whole-contract refusal, attributed above
                Nothing        -> contractFallback FallbackContractPost  -- an untranslatable post → fallback
                                    (maybe [] refusedConstructsR (contractPost contract))
          (_, Nothing)
            | holeBody  -> addBodyFallback name FallbackHole []
            | otherwise -> contractFallback FallbackContractPre  -- untranslatable pre → fallback
                             (maybe [] refusedConstructsR (contractPre contract))
          (Just postPred, Just mPre) -> do
            -- CLAUSE-WELLDEF-1 (clause-welldef-proposal.md Rev 3 §4.2): this
            -- arm is the emission gate (N1). A function here gets one `wd-pre`
            -- constraint per partial-op occurrence in its effective pre, and,
            -- on each path of a body VC, one `wd-post` constraint per
            -- occurrence in its effective post. A hole body emits none (§4.2
            -- lists a hole among the functions with no WD constraint).
            -- 'emitWd' adds one obligation `H ∧ C ⟹ π_f`. A closed goal
            -- follows the RESP-FACT-1 rule: true is not emitted (liquid-
            -- fixpoint rejects a `true` RHS), false is emitted as `false`.
            let wdPtr k = "/statements/" <> T.pack (show stmtIdx) <> "/" <> k
                emitWd tag envs hyps o = case evalClosedFQ (woGoal o) of
                  Just True -> pure ()
                  -- EXAMPLES-VERIFY-REGRESS-1: a goal that is already a
                  -- conjunct of its hypotheses or context (the guarded
                  -- `(and (map-has m k) ... (map-get m k))` shape) is a
                  -- propositional tautology; emitting it made blur.llmll's
                  -- .fq 800x larger and the solver run out of memory.
                  _ | wdGoalInContext (hyps ++ woCtx o) (woGoal o) -> pure ()
                  closed -> do
                    wcid <- freshCid
                    let goal = if closed == Just False then FQFalse else woGoal o
                        wc   = FQConstraint wcid envs
                                 (FQReft "v" FQInt (conjoinAll (hyps ++ woCtx o)))
                                 (FQReft "v" FQInt goal) [name, tag]
                    addConst wc
                    addOrigin wcid (ConstraintOrigin name tag
                                     (wdPtr (if tag == "wd-pre" then "pre" else "post"))
                                     srcFile (Just (wdSiteTextR o)))
                -- The walk reads the same clause forms 'mPre' and 'postPred'
                -- were translated from, so its terms are theirs.
                wdObls mc = maybe [] snd (mc >>= exprToPredWDR [])
                wdPostObls = if hasHole body then [] else wdObls (contractPost contract)
                -- `wd-pre`'s hypotheses: the parameter facts only (§4.2), i.e.
                -- the folded parameter refinements through the same desugaring
                -- and marking as the effective pre, plus the binder facts the
                -- parameter environment carries. The pre itself is not assumed;
                -- its earlier conjuncts enter through the walk's context.
                wdPreHyps = maybeToList
                  (paramRefinementPre aliases params
                     >>= exprToPredR . markIntBuiltinsR (Set.fromList (map fst params)
                                                        `Set.union` Map.keysSet cenv)
                                    . dsAll)
            unless (hasHole body) $
              forM_ (wdObls (contractPre contract)) (emitWd "wd-pre" envIds wdPreHyps)
            -- Build SortEnv from int-typed parameters
            -- COMP-3b-general: desugar enum match + ctor values. UPPER-BINDER-VERIFY-1
            -- (D8): then mark constructor references ('markBodyCtorRefs').
            let body' = assertResolved ("the body of " <> name) nameScope (markBody body)
            -- COMP-3b-general (opaque-sum elimination): a Result-typed *variable*
            -- scrutinee (param or let-bound) is opaque to the int-only SortEnv, so
            -- the generic EMatch path cannot resolve its arm payload sorts. Seed the
            -- SortEnv with derived payload-sort keys ("<v>$ok"/"<v>$err"; '$' is not
            -- a legal source identifier char, so these cannot collide) for every
            -- Result-typed param; the EMatch case reads them to build the branch at
            -- ANY nesting depth (not just top level). The match guard and arm
            -- payloads are declared by 'collectBranchBinders' over the whole VC tree
            -- (generalizing the former single-shot extraResultBinds). This subsumes
            -- the former top-level-only flat-Result special-case.
            let sortEnv0 = buildSortEnv aliases params
                resultKeys =
                  [ kv
                  | (v, t) <- params
                  , TResult okT errT <- [resolveAliasTy aliases t]
                  , kv <- [ (v <> "$ok",  typeToSort okT)
                          , (v <> "$err", typeToSort errT) ] ]
                -- COMP-4 (d-elim): per-constructor payload-sort keys for an
                -- admissible two-arm USER sum-type param, so the generic EMatch
                -- path can opaque-sum-eliminate a match on it (same skolem-branch
                -- as Result). Seeded ONLY when both payloads are QF-LIA scalars
                -- (admissiblePayload); a sum/recursive payload is not seeded → the
                -- match falls back (firewall, design §5). Param-scoped, matching
                -- the Result seeding above.
                -- MATCH-WIDEN (v0.14.12): seed the payload-sort key for EACH
                -- payload-bearing constructor of a two-arm sum. A nullary constructor
                -- (Nothing payload) contributes no key (the mixed-arm case); a
                -- non-admissible (recursive) payload contributes no key → the match
                -- falls back (firewall). Both-payload sums seed both keys as before.
                adtKeys =
                  [ (v <> "$" <> c, typeToSort pt)
                  | (v, t) <- params
                  , TSumType ctors <- [resolveAliasTy aliases t]
                  , length ctors >= 2    -- MATCH-WIDEN-2: n-ary
                  , (c, Just pt) <- ctors
                  , admissiblePayload aliases pt ]
                -- MATCH-WIDEN STRETCH (S0): seed a free int TAG per two-arm sum param
                -- (Result or user ADT). The discrimination guard switches from the free
                -- boolean to (= v$tag k) in S1/S2; a post referencing the scrutinee's
                -- constructor desugars to (= v$tag k) in S3. Free int, QF-LIA — no testers.
                tagKeys =
                  [ (v <> "$tag", FQInt)
                  | (v, t) <- params
                  , case resolveAliasTy aliases t of
                      TResult _ _    -> True
                      TSumType ctors -> length ctors >= 2    -- MATCH-WIDEN-2: n-ary
                      _              -> False ]
                -- LEVER-A2: component-sort keys for each gated admissible
                -- map[int,int] param — the '$'-suffix discipline of the Result
                -- keys above. Their presence in the SortEnv is ALSO the body
                -- channel's admissibility witness: mapPairTermsB roots only on
                -- variables whose "$has" key is here.
                -- A2.2-string: string-valued map params join the body-channel
                -- SortEnv too, with the $val key at the Str array sort — the
                -- body-side of the sort-threading seam, so mapPairTermsB can root
                -- on them and the map-get result sort recovers Str from here.
                mapKeys =
                  [ kv
                  | arrGate
                  , (v, t) <- params
                  , mapArrEncodableTy aliases t
                  , kv <- [ (v <> "$has", mapHasArraySort aliases t)
                          , (v <> "$val", mapValArraySort aliases t) ] ]
                -- A2.2-string (residue lift): string params used as map-put
                -- VALUES join the body-channel SortEnv at FQStr, so strValTerm's
                -- var leg resolves them. Scoped to actual put-value occurrences
                -- (byte-inert otherwise, the NIW convention).
                -- STRLIT-BODY-1: an `=`/`!=` operand joins on the same terms,
                -- so a string param compared in the body reflects as a Str var
                -- and the literal's interned constant meets it.
                -- STR-PAYLOAD-CTOR-1: a constructor argument joins too.
                strParamKeys =
                  [ (v, FQStr)
                  | (v, t) <- params
                  , isStrLike aliases t
                  , v `Set.member` maybe Set.empty
                      (\b -> mapPutValVars b `Set.union` mapKeyVars b
                               `Set.union` strEqOperandVars b
                               `Set.union` ctorArgVars (markBody b)
                               `Set.union` tailVars b) mScan ]
                sortEnv = foldr (uncurry Map.insert) sortEnv0 (resultKeys ++ adtKeys ++ tagKeys ++ mapKeys ++ strParamKeys ++ sumValParams)
                -- COMP-4 (b): parallel refinement env — each refined-payload
                -- Result/two-arm-ADT param payload's declared refinement, keyed
                -- identically to the sort keys. Unrefined payloads contribute
                -- nothing (FQTrue skolem, the d-elim behavior).
                resultRefs =
                  [ (key, ref)
                  | (v, t) <- params
                  , TResult okT errT <- [resolveAliasTy aliases t]
                  , (key, pt) <- [ (v <> "$ok", okT), (v <> "$err", errT) ]
                  , Just ref <- [payloadRefinementR aliases pt] ]
                adtRefs =
                  [ (v <> "$" <> c, ref)
                  | (v, t) <- params
                  , TSumType ctors <- [resolveAliasTy aliases t]
                  , length ctors >= 2    -- MATCH-WIDEN-2: n-ary
                  , (c, Just pt) <- ctors
                  , admissiblePayload aliases pt
                  , Just ref <- [payloadRefinementR aliases pt] ]
                -- RESP-FACT-1 (§5.3): a requesting def whose tag is bound and
                -- whose tag and Response parameters are delivered gets the
                -- declared fact on each delivered Response arm binder, keyed
                -- <x>$<Arm> exactly like 'adtRefs'. 'bindArm' declares the arm
                -- payload at that refinement. Left-biased: the fact wins over a
                -- declared payload refinement of the same key (Response arms
                -- carry none, so no key collides today). Empty for every def
                -- outside a requesting module → byte-identical .fq.
                refEnv = Map.union (Map.findWithDefault Map.empty name respRefs)
                                   (Map.fromList (resultRefs ++ adtRefs))
                -- AoC B2c (CALLRES-MATCH-PAYLOAD-1, route (a)): the declared
                -- payload refinement of each refined arm of a callee's RETURN
                -- type, for every callee that passes D3 R1-R3 (in cenv, not a
                -- function-typed parameter, a post), keyed 'callRetRefKey'.
                -- That is the trust a call result gets at a call site: the
                -- callee's own body VC obliges the refinement at each return
                -- leaf (PAYLOAD-RETURN-CHECK-1), so the fact is exactly as
                -- trusted as the callee's post. Only the body translator sees
                -- these keys ('bodyRefEnv'). The ELet call-binding clause
                -- re-keys them under the call's result binder, and the match
                -- clauses read them for that scrutinee's payload binders,
                -- guarded by the arm's tag (only inside the arm).
                callRetRefs =
                  [ (callRetRefKey c k, ref)
                  | (c, (_, ct, Just rt)) <- Map.toList cenv
                  , c `Set.notMember` Map.keysSet (fnParamCallees aliases params)  -- R1
                  , isJust (contractPost ct)                                         -- R3
                  , (k, payT) <- payloadArms aliases rt
                  , case resolveAliasTy aliases rt of
                      TSumType _ -> admissiblePayload aliases payT
                      _          -> True
                  , Just ref <- [payloadRefinementR aliases payT] ]
                bodyRefEnv = Map.union refEnv (Map.fromList callRetRefs)
            -- LEVER-A2: a gated function RETURNING an admissible map[int,int]
            -- takes a dedicated emission: the body's component pair is PINNED
            -- to fresh result$has/result$val env binders on the constraint LHS
            -- (the A1 resultLenFact lesson: the constraint reft var `result`
            -- shadows a same-named env binder, but the $-suffixed component
            -- names are unshadowed), and the reflected post reads them via
            -- mapPairTermsC's `result` root.
            -- LEVER-A2.1: the accepted shape widens from "pure map term" to a
            -- STRAIGHT-LINE let-chain over map-gets and scalar defs ending in a
            -- pure map term — the read-modify-write class. The body is
            -- ANF-normalized first (hoisting embedded map-gets into lets, the
            -- same hoist set as the generic path), then 'mapRetChain' peels the
            -- spine: each map-get contributes a PROVE presence obligation
            -- (tag "call-pre:map-get") and an exact pin (v = value-select) on
            -- its binder; each scalar let pins its definition. Branches,
            -- embedded contracted calls, and shadowing → Nothing → contract-only
            -- fallback, whole (§6.1). Generic translation is SKIPPED for the
            -- dedicated path (mBodyVC forced Nothing) so the case below stays
            -- three-way at the original structure.
            seedD <- readIORef bodyCounterRef
            let anfNames = anfCallNames cenv
                (bodyD, seedD') = evalState
                  (do r <- aNormalizeBodyR anfNames (expandMapLets (Map.keysSet cenv) (resolveKnownResult (lowerPatternLets body')))
                      c <- get
                      return (r, c))
                  seedD
                -- A2.2-string residue lift: the dedicated map-returning path
                -- widens from map[int,int] to string-valued maps too — the
                -- chain translation (mapPairTermsB) is already value-sort-aware
                -- via the SortEnv, so a string RMW chain peels identically.
                mMapRetPair
                  | arrGate
                  , not unlinkedRematch
                  , Just rt <- mRet
                  , mapArrEncodableTy aliases rt
                  -- AoC B5 (MAP-PUT-LET-1, D13 (b)): a contracted call is one
                  -- step of the chain; a callee in this function's own cycle is
                  -- refused (this path emits no descent).
                  = mapRetChainC cenv provedCallees (Set.insert name sccSet)
                                (if mapStrValuedTy aliases rt then FQStr else FQInt)
                                sortEnv bodyD
                  | otherwise = Nothing
            -- Commit the ANF counter only when the dedicated path is taken —
            -- otherwise the generic path re-reads the untouched ref
            -- (byte-inertness for everything else).
            when (isJust mMapRetPair) (writeIORef bodyCounterRef seedD')
            -- Translate body (generic path; Result-var matches handled within).
            -- FACT-AG-LEN Stage 2: reify the declared bytes[n] length into a
            -- whole-body (bytes-zero) first — 'bodyToPredM' gets no 'mRet', so the
            -- constructor axiom's length arrives as a literal argument instead
            -- (see 'reifyBytesZeroLen'). Identity on every other body.
            seed <- readIORef bodyCounterRef
            let (newSeed, mBodyVC0) =
                  if isJust mMapRetPair || unlinkedRematch
                    then (seed, Nothing)
                    else bodyToPredFromRSC seed sortEnv bodyRefEnv scrutTagMap calleeSorts (buildCtorSums aliases declaredSums, Map.union (pairParamSorts aliases params) (bytesParamSorts arrParams), buildDeclTags aliases, buildCtorData aliases declaredSums) provedCallees
                           ((buildCallCtorEqCtx aliases params scrutTagMap)
                             { cceEnumArity    = buildCallEnumArity aliases cenv
                             , cceAliases      = aliases
                             , cceDecls        = Map.fromList [ (p, DeclTy t p) | (p, t) <- params ]
                             , cceResultUnread = maybe True (not . exprMentionsVar "result") (contractPost contract) })  -- spelling-ok: the post binder, not a builtin call
                           cenv sccSet
                           -- MAP-IF-1 (AoC B4, D9 (a) / D10): the split map
                           -- parameters and the bytes parameters, each marked
                           -- only at a tail leaf.
                           (markTailArrLeaves (Set.fromList (map fst mapParams ++ map fst arrParams))
                             (markIntBuiltinsR (Set.fromList (map fst params) `Set.union` Map.keysSet cenv)
                                              (reifyBytesZeroLen mRet body')))
            writeIORef bodyCounterRef newSeed
            -- CALL-CONGRUENCE-1: the facts go in once, here, so every reader
            -- of the tree below (paths, call-pre, descent, binder map) agrees.
            let (paySeeds, mBodyVC1) = case splitSeeds <$> mBodyVC0 of
                  Just (sds, vc) -> (sds, Just vc)
                  Nothing        -> (Map.empty, Nothing)
                mBodyVC = fmap addCongruence mBodyVC1
            unless (Map.null paySeeds) $ addPayloadSeeds name (paySeeds, maybe [] callPostFlows mBodyVC1)
            forM_ mBodyVC $ \bvc ->
              addBytesArrs name (bytesArrsOfVC aliases cenv bytesSeed bvc)
            case (mMapRetPair, mBodyVC) of
              (Just tree, _) -> do
                -- F-011.3: flatten the guarded map-return tree; each leaf is one
                -- component-pin constraint with its path guard conjoined onto the
                -- LHS and its arm tag from provenance. A branch-free body is a
                -- single Nothing-provenance leaf with empty guards — byte-identical
                -- to the pre-F-011.3 straight-line emission (binder/constraint
                -- counters advance in the same order). Preserve the 4096-path cap
                -- (§6.1): a pathological branch fan-out falls back whole rather
                -- than emitting past the cap.
                let leaves = flattenMapRetTree tree
                    isMRGet MRGet{} = True
                    -- AoC B5 (D13 (b)): a call step with a pre owes it too.
                    isMRGet (MRCall _ _ (Just _) _ _ _) = True
                    isMRGet _       = False
                if length (take 4097 leaves) > 4096
                  then do
                    addBodyFallback name FallbackPathCap []
                    addDiag $ mkWarning Nothing $
                      "body VC for '" <> name <> "' exceeded 4096 path limit — "
                      <> "falling back to contract-only verification"
                  else do
                  -- Record the call-pre marker once per function (any leaf with a
                  -- chain get emits a presence obligation); 'addCallPre' appends,
                  -- so keep it out of the per-leaf loop to avoid duplicate entries.
                  when (any (\(steps, _, _, _) -> any isMRGet steps) leaves)
                       (addCallPre name)
                  forM_ leaves $ \(steps, guards, (hT, vT), prov) -> do
                    -- LEVER-A2.1: chain-step binders — pins ride the binder
                    -- refinement (the F-NIW-4b discipline), so both the presence
                    -- obligations and the final constraint see them via the env.
                    stepBindIdss <- forM steps $ \st -> do
                      bid <- freshBid
                      case st of
                        -- A2.2-string: the get-step binder carries the chain's value
                        -- sort (Str for a string-map read) so the pin is well-sorted.
                        MRGet v _ sel vSort -> do
                          addBind (FQBind bid v (selfEqReft vSort sel))
                          return [bid]
                        MRDef v t -> do
                          addBind (FQBind bid v (selfEqReft FQInt t))
                          return [bid]
                        -- AoC B5 (D13 (b)): the call result's fresh components,
                        -- unconstrained; the callee post is a hypothesis of the
                        -- obligations after this step and of the final constraint.
                        MRCall v _ _ _ ms _ -> do
                          addBind (FQBind bid (v <> "$has") (FQReft "v" (markerHasSort ms) FQTrue))
                          vbid <- freshBid
                          addBind (FQBind vbid (v <> "$val") (FQReft "v" (markerValSort ms) FQTrue))
                          return [bid, vbid]
                    let stepBindIds = concat stepBindIdss
                    -- A2.2-string: result$val threads the return type's value-array
                    -- sort ((Map_t int Str) for a string-valued map return).
                    rhbid <- freshBid
                    addBind (FQBind rhbid "result$has"
                              (FQReft "v" (maybe mapArraySort (mapHasArraySort aliases) mRet) FQTrue))
                    rvbid <- freshBid
                    addBind (FQBind rvbid "result$val"
                              (FQReft "v" (maybe mapArraySort (mapValArraySort aliases) mRet) FQTrue))
                    -- LEVER-A2.1: PROVE-polarity presence obligation per chain get.
                    -- F-011.3: the path guard gates each obligation — a shared get
                    -- ahead of a branch is proven under g and under ¬g (jointly
                    -- unconditional); an arm-local get only under its arm's guard.
                    -- AoC B5 (D13 (b)): a call step's pre is proved the same
                    -- way, tag "call-pre:<callee>". Each obligation assumes the
                    -- posts of the call steps BEFORE it only, in chain order.
                    let stepPosts = [ [ q | MRCall _ _ _ (Just q) _ _ <- take i steps ]
                                    | i <- [0 .. length steps] ]
                        allPosts  = last stepPosts
                        getObls = [ o | (st, prior) <- zip steps stepPosts
                                      , o <- case st of
                                          MRGet _ pres _ _ -> [(pres, "call-pre:map-get", prior, Nothing)]
                                          MRCall _ f (Just q) _ _ as ->
                                            [ (q, "call-pre:" <> f, prior
                                              , if null as then Nothing else Just (renderCallSite params as)) ]
                                          _ -> [] ]
                    forM_ getObls $ \(pres, otag, prior, oSite) -> do
                      ocid <- freshCid
                      let olhs = FQReft "v" FQInt (conjoinAll (maybe [] (:[]) mPre ++ guards ++ prior))
                          orhs = FQReft "v" FQInt pres
                          oc = FQConstraint ocid (envIds ++ stepBindIds) olhs orhs
                                 [name, otag]
                      addConst oc
                      let optr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
                      addOrigin ocid (ConstraintOrigin name otag optr srcFile oSite)
                    cid <- freshCid
                    -- F-011.3: the else-arm's `result$has = m$has ∧ result$val = m$val`
                    -- for a returned param map is the body-VC aliasing of `result`
                    -- to ⟦body⟧ (component-pin discipline), NOT a surface `(= result m)`
                    -- of two independently-built maps — so it does not trip the
                    -- whole-structure-`=` firewall (contract channel only). Same
                    -- discipline MAP-RET-CALL already ships for call tails.
                    let pins = [ FQBinPred FQEq (FQVar "result$has") hT
                               , FQBinPred FQEq (FQVar "result$val") vT ]
                        lhsPred = conjoinAll (maybe [] (:[]) mPre ++ guards ++ allPosts ++ pins)
                        lhs = FQReft "result" FQInt lhsPred
                        rhs = FQReft "result" FQInt postPred
                        tag = case prov of
                                Nothing    -> "body-post"
                                Just True  -> "body-post-then"
                                Just False -> "body-post-else"
                        c = FQConstraint cid (envIds ++ stepBindIds ++ [rhbid, rvbid]) lhs rhs [name, tag]
                    -- POST-TRUE-1: see the generic path below.
                    unless (evalClosedFQ postPred == Just True) $ do
                      addConst c
                      let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
                      addOrigin cid (ConstraintOrigin name tag ptr srcFile Nothing)
                    -- CLAUSE-WELLDEF-1: the post's definedness on this leaf,
                    -- with the truth constraint's environment and hypotheses.
                    forM_ wdPostObls $
                      emitWd "wd-post" (envIds ++ stepBindIds ++ [rhbid, rvbid]) [lhsPred]
                  addBodyFaithful name
              -- FALLBACK-CENSUS-1: a hole body reaches here when its post
              -- translates. It is a scaffold, not a body outside the fragment.
              (Nothing, Nothing)
                | hasHole body -> addBodyFallback name FallbackHole []
                -- SHELL-FALLBACK-SILENT-1: the body is outside the QF-LIA
                -- fragment. Record WHAT refused it, and say so. Reaching here
                -- means a post exists: 'FallbackNoPost' is decided earlier, so
                -- this warning cannot fire on a function with no proof goal.
                | otherwise -> do
                    let labels = bodyRefusalLabelsR aliases params (Map.keysSet cenv) body
                        -- only from arm sets binding actually repairs, so the
                        -- message's repair sentence is true when it is printed
                        wildCtors = concatMap wildcardPayloadCtors
                                      (filter repairableWildcardArms (matchArmSets body))
                    addBodyFallback name FallbackBody labels
                    addDiag (mkBodyFallbackWarning name (renderFallbackCause FallbackBody)
                                                   labels wildCtors)
              (Nothing, Just bvc) -> do
                -- Path count check (bounded)
                let pathCount = countPathsBounded 4097 bvc  -- stop at 4097
                if pathCount > 4096
                  then do
                    -- >4096: fallback, not error
                    addBodyFallback name FallbackPathCap []
                    addDiag $ mkWarning Nothing $
                      "body VC for '" <> name <> "' exceeded 4096 path limit — "
                      <> "falling back to contract-only verification"
                  -- LEVER-A2.1 sort guard: an INT-returning function whose body
                  -- tail is an array-sorted call result (a map-returning body
                  -- the dedicated mapRetChain path could not pin — a branch or
                  -- embedded call — that fell through with retSort defaulting to
                  -- FQInt) would emit an ill-sorted `result = rVar`. Route it to
                  -- fallback (§6.1). Gated on FQInt so a bytes/map return (whose
                  -- retSort IS the array sort, equating cleanly) is unaffected —
                  -- byteArraySort and mapArraySort are the same FQArr FQInt FQInt,
                  -- so the sort alone cannot distinguish them; the retSort gate
                  -- does.
                  -- MAP-RET-CALL (A4 finding F-2): a map-returning function whose
                  -- every path tail IS a map-returning call result no longer falls
                  -- back — the whole-map `result = rVar` the split encoding cannot
                  -- express becomes the COMPONENT pins result$has = rVar$has ∧
                  -- result$val = rVar$val (the mapRetChain terminal discipline,
                  -- extended to call tails). The callee's post is already on the
                  -- path, component-substituted (resultCompSubst), and rVar's
                  -- components are declared (compLBs) — only the final equation
                  -- was missing. MAP-IF-1 (AoC B4, D9): a split map PARAMETER
                  -- leaf ('markTailArrLeaves') beside a call leaf pins too, each
                  -- leaf to its own components under its own path guard. A
                  -- scalar leaf, or a map leaf the split encoding refuses, still
                  -- falls back whole (refuse-not-pad, §6.1).
                  else if maybe FQInt sortA1 mRet == FQInt && arrayResultPath sortEnv bvc
                          && not (arrGate && maybe False (mapArrEncodableTy aliases) mRet
                                  && all (pinnableTail sortEnv) (flattenBodyVC bvc))
                    then do
                      addBodyFallback name FallbackMixedMapTail []
                      -- FALLBACK-ATTRIB-1: every assumed post is said.
                      addDiag (mkBodyFallbackWarning name
                                 (renderFallbackCause FallbackMixedMapTail) [] [])
                  -- PAYLOAD-FACT-UNREAD (NAME-RESOLVE-1 step 6, Amendment 10): a
                  -- match took a payload whose declared refinement has no
                  -- reading here. A true post could need that fact, so the body
                  -- VC would refute a correct function: whole fallback instead.
                  else if readsUnreadPayload bvc
                    then do
                      addBodyFallback name FallbackBody ["payload-sub"]
                      addDiag (mkBodyFallbackWarning name
                                 (renderFallbackCause FallbackBody) ["payload-sub"] [])
                    else do
                    -- Warn at 257-4096
                    when (pathCount > 256) $
                      addDiag $ mkWarning Nothing $
                        "body VC for '" <> name <> "' has "
                        <> T.pack (show pathCount) <> " paths (high path count may slow solver)"
                    -- Flatten and emit constraints
                    -- CALL-RESULT-MARK-1: the tagged walk gives the same paths
                    -- ('flattenBodyVC' is its projection) and, per path, the
                    -- guard atoms and the call-post atoms, kept apart (C1).
                    let taggedPaths = flattenBodyVCTagged bvc
                        -- ABSTRACTION-LEN-EXACT-1: the length lemmas of the
                        -- body's exact-length calls; each counts for a
                        -- constraint only when it is one of its call-post facts.
                        coneLenDefs = collectLenDefs bvc
                        provs = pathBranchSides bvc  -- structural then/else provenance, positionally aligned with paths
                        retSort = maybe FQInt sortA1 mRet
                        -- FACT-AG-LEN (Stage 3): the family-1 fact for a gated
                        -- bytes[n] RETURN used to ride this constraint's LHS
                        -- (@resultLenFact@), i.e. as an ASSUMPTION about the body's
                        -- own result, with nothing discharging it. It is now
                        -- contributed to the effective POSTCONDITION by
                        -- 'bytesLenRetPost', so it lands in 'rhs' below as a proof
                        -- GOAL and callers assume it via assume-guarantee.
                        --
                        -- The shadowing note the old comment carried does not apply
                        -- to the post: 'rhs' is @FQReft "result" retSort postPred@,
                        -- whose bound variable IS @result@, which is where every
                        -- hand-written post already lives. Only a BINDER-level fact
                        -- was invisible under the shadow.
                    -- COMP-3b-general: declare every match-introduced binder across
                    -- the WHOLE VC tree (synthetic guard + arm payloads, at their
                    -- ok/err sort) so the per-arm body-VC constraints have no free
                    -- vars. Trivial refinement FQTrue = an arbitrary value of the
                    -- sort = the universal per-arm hypothesis. 'collectBranchBinders'
                    -- is the SOLE emitter of these binders (no double-declaration);
                    -- empty for a branch-free body. ARM-CALL-FREEVAR-1: the body-post,
                    -- call-pre and descent constraints all declare them, so a call
                    -- inside a match arm on a payload sum is checked (its path guard
                    -- names the arm's tag and payload binders).
                    extraBindIds <- mapM (\(vn, vs, vp) -> do
                      ebid <- freshBid
                      addBind (FQBind ebid vn (FQReft "v" vs vp))
                      return ebid) (collectBranchBinders bvc)
                    -- SCRUT-DEAD-ARM-PRE-1: the names 'extraBindIds' declares. Every
                    -- call-pre and descent environment declares them (above), so a
                    -- let fact that names one (a match's '_bv_tagfact_N' tester
                    -- fact on its tag binder) is in scope there too.
                    let branchNames = [ vn | (vn, _, _) <- collectBranchBinders bvc ]
                    -- MAP-RET-CALL (F-2): in map-ret mode (map-returning fn whose
                    -- tails are call results — the 1034 guard admitted it), the
                    -- result is pinned COMPONENT-wise; a bare `result` binder is
                    -- neither needed nor meaningful (mapRetChain's convention:
                    -- the constraint reft var "result" at FQInt is unused).
                    let mapRetMode = maybe FQInt sortA1 mRet == FQInt && arrayResultPath sortEnv bvc
                    -- MAP-RET-POST-1: the post may read `result` through the
                    -- split map components only when this path emits them.
                    -- 'mapRetMode' is exactly that decision, and it follows the
                    -- call-result marker's sort ('arrayResultPath' →
                    -- 'isMapArrRetSort'). The post, by contrast, reflects off
                    -- this function's own declared return type. The two
                    -- disagree when a callee's map return carries an
                    -- UNRESOLVED KEY: an unannotated `(map-empty)`-rooted body
                    -- resolves tau_ret to `map[k$1,int]`, which
                    -- 'syntEncodableMapTy' (:2027) refuses because it
                    -- enumerates concrete keys only, so 'calleeRetSort' (:3510)
                    -- falls through 'typeToSort' (no TMap clause) to FQInt and
                    -- the marker is never split. A concrete `-> map[int,int]`
                    -- on the caller still reflects the post as a map read, and
                    -- the constraint then carries `Map_select result$val` with
                    -- no binder for it.
                    --
                    -- Route to fallback rather than emit the missing binders.
                    -- The key sort is genuinely undetermined here, so a binder
                    -- would have to GUESS between (Map_t int int) and
                    -- (Map_t Str int), and the post would then be discharged
                    -- against an encoding nothing in the program chose. Falling
                    -- back keeps the post on the assumption channel at tier
                    -- `asserted`, which is what the adjacent shapes already do.
                    let unboundMapResult = not mapRetMode && mentionsResultComponents postPred
                    -- PAYLOAD-RETURN-CHECK-1 (AoC B2c, plan D1/D5): a sum or
                    -- Result return with a refined payload arm owes that
                    -- refinement at each return leaf, under the leaf's path
                    -- and the pre. One plan per path, in 'taggedPaths' order,
                    -- decided before any constraint of the function is
                    -- emitted: a leaf the classifier cannot place sends the
                    -- whole function to fallback (construct payload-return),
                    -- never to a refutation. A function whose return type has
                    -- no refined payload arm owes nothing (byte-identical .fq).
                    let retPayloadTy = case mRet of
                          Just rt | any (isJust . payloadRefinementR aliases . snd)
                                        (payloadArms aliases rt) -> Just rt
                          _ -> Nothing
                        rpCalls = callResultCallees bvc
                        rpLets  = letAliasRhs bvc
                        rpRoot  = aliasRoot (Set.fromList (map fst params)) rpCalls rpLets
                        returnPayloadPlans = case retPayloadTy of
                          Nothing -> map (const (Just [])) taggedPaths
                          Just rt ->
                            [ classifyReturnLeaf aliases rt rpRoot
                                (payloadSourceReflexive aliases params cenv
                                   (Map.keysSet (fnParamCallees aliases params))
                                   rpCalls rpLets (rt, Just))
                                resultPred
                            | ((_, _, resultPred), _, _) <- taggedPaths ]
                        returnPayloadUnplaced = any isNothing returnPayloadPlans
                    -- IMAGE-LIB-1 (Part D, "Exact posts"): the determinacy VC,
                    -- once per function, from the same 'mPre' and 'postPred'
                    -- as the per-path constraints below and the same parameter
                    -- environment. It holds no body. Only an int or bool
                    -- result: a bytes, map, pair or sum result has no
                    -- constraint, so its post is not exact (fail-closed). A
                    -- closed-true post emits no body-post constraint and is
                    -- not exact either.
                    unless (mapRetMode || unboundMapResult || returnPayloadUnplaced
                            || retSort `notElem` [FQInt, FQBool]
                            || evalClosedFQ postPred == Just True) $
                      addDet DetPending
                        { dpName = name, dpEnv = envIds, dpSort = retSort
                        , dpPre = mPre, dpPost = postPred, dpStmt = stmtIdx }
                    unless (unboundMapResult || returnPayloadUnplaced) $ forM_ (zip3 provs taggedPaths returnPayloadPlans) $ \(prov, ((guard, lbs, resultPred), guardAtoms, postAtoms), rpPlan) -> do
                      -- Emit binders for each let-binding in this path
                      lbBindIds <- mapM (\lb -> do
                        bid <- freshBid
                        let b = FQBind bid (lbName lb) (lbReft lb)
                        addBind b
                        return bid) lbs
                      -- Emit result binder(s): the scalar result, or (map-ret
                      -- mode) the split result$has/result$val components at the
                      -- return type's array sorts.
                      resultBindIds <- if mapRetMode
                        then do
                          rh <- freshBid
                          addBind (FQBind rh "result$has"
                                    (FQReft "v" (maybe mapArraySort (mapHasArraySort aliases) mRet) FQTrue))
                          rv <- freshBid
                          addBind (FQBind rv "result$val"
                                    (FQReft "v" (maybe mapArraySort (mapValArraySort aliases) mRet) FQTrue))
                          return [rh, rv]
                        else do
                          rbid <- freshBid
                          addBind (FQBind rbid "result" (FQReft "v" retSort FQTrue))
                          return [rbid]
                      -- Build LHS: guard ∧ pre ∧ (result = body-result), where the
                      -- map-ret equation is the component pin pair.
                      let resultEqs = case resultPred of
                            FQVar v | mapRetMode ->
                              [ FQBinPred FQEq (FQVar "result$has") (FQVar (v <> "$has"))
                              , FQBinPred FQEq (FQVar "result$val") (FQVar (v <> "$val")) ]
                            _ -> [FQBinPred FQEq (FQVar "result") resultPred]
                          resultDom = case mRet of
                            Just rt | not mapRetMode
                                    , d@(FQAnd _) <- enumTagDomain aliases "result" rt -> [d]
                            _ -> []
                          lhsPred  = conjoinAll $ [guard | guard /= FQTrue]
                                                ++ maybe [] (:[]) mPre
                                                ++ resultEqs
                                                ++ resultDom
                          lhs = FQReft "result" retSort lhsPred
                          rhs = FQReft "result" retSort postPred
                      -- Determine tag from structural branch provenance (the
                      -- outermost branch side this path descends from), not a
                      -- path-index midpoint — the midpoint mislabeled the refuted
                      -- arm under unbalanced nesting (unequal then/else path counts).
                      let tag = case prov of
                                  Nothing    -> "body-post"
                                  Just True  -> "body-post-then"
                                  Just False -> "body-post-else"
                      cid <- freshCid
                      let allEnvIds = envIds ++ extraBindIds ++ lbBindIds ++ resultBindIds
                          c = FQConstraint cid allEnvIds lhs rhs [name, tag]
                      -- CALL-RESULT-MARK-1 (C1): this constraint's facts are the
                      -- call posts on its path and its own let binders; the
                      -- branch guards and the pre are path atoms. AoC B5
                      -- (amendment 3, part (i)): the plain `result = e`
                      -- equation is a definition fact; the map-return pin
                      -- pair and the enum domain atom stay path atoms.
                      addConeRec cid emptyConeRec
                        { crFacts    = postAtoms
                        , crGuards   = guardAtoms ++ maybe [] atomsOf mPre
                        , crLetBinds = Set.fromList lbBindIds
                        , crParams   = coneParams
                        , crLenDefs  = coneLenDefs
                        , crResultDef = if mapRetMode then Nothing else Just resultPred }
                      -- POST-TRUE-1: a post that is closed and true, `(post true)`
                      -- or `(post (>= 0 0))`, has nothing to prove, and
                      -- liquid-fixpoint's sanitizer rejects a `true` RHS ("RHS
                      -- without single conjunct"). The call-pre obligations above
                      -- are still emitted. Same rule as RESP-FACT-1's call-pre case.
                      -- POST-SELF-EQ-1: a reflexive post, `(= k k)`, is decided too.
                      unless (evalClosedFQ postPred == Just True) $ do
                        addConst c
                        let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
                        addOrigin cid (ConstraintOrigin name tag ptr srcFile Nothing)
                      -- PAYLOAD-RETURN-CHECK-1 (plan D2): one constraint per
                      -- refined constructor leaf, beside the post (never
                      -- conjoined to it) and emitted even when the post is
                      -- closed-true. Its lhs is this path's guard, the pre and
                      -- the payload equation, with no `result` equation (S2).
                      -- The value variable is the reserved `_bv_payload`,
                      -- never `v`: guard, pre and payload are over source
                      -- parameter names, and a parameter named `v` would be
                      -- captured (B1). Same environment and cone record as the
                      -- body-post constraint of this path.
                      forM_ (fromMaybe [] rpPlan) $ \(rpCtor, psort, rpE, pFQ) -> do
                        rcid <- freshCid
                        let rpTag = "return-payload:" <> rpCtor
                            rpLhs = conjoinAll $ [guard | guard /= FQTrue]
                                               ++ maybe [] (:[]) mPre
                                               ++ [FQBinPred FQEq (FQVar "_bv_payload") rpE]
                            rc = FQConstraint rcid allEnvIds
                                   (FQReft "_bv_payload" psort rpLhs)
                                   (FQReft "_bv_payload" psort pFQ)
                                   [name, rpTag]
                        addConeRec rcid emptyConeRec
                          { crFacts    = postAtoms
                          , crGuards   = guardAtoms ++ maybe [] atomsOf mPre
                          , crLetBinds = Set.fromList lbBindIds
                          , crParams   = coneParams
                          , crLenDefs  = coneLenDefs }
                        addConst rc
                        let rptr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
                        addOrigin rcid (ConstraintOrigin name rpTag rptr srcFile Nothing)
                      -- CLAUSE-WELLDEF-1: the post's definedness on this path,
                      -- with the truth constraint's environment and hypotheses.
                      forM_ wdPostObls $ emitWd "wd-post" allEnvIds [lhsPred]
                    -- Mark as body-faithful, unless MAP-RET-POST-1's reflection
                    -- scope check refused the post above.
                    if unboundMapResult
                      then do
                        addBodyFallback name FallbackUnboundMapResult []
                        -- FALLBACK-ATTRIB-1: every assumed post is said.
                        addDiag (mkBodyFallbackWarning name
                                   (renderFallbackCause FallbackUnboundMapResult) [] [])
                      -- PAYLOAD-RETURN-CHECK-1 (plan D5): a return leaf the
                      -- classifier could not place.
                      else if returnPayloadUnplaced
                      then do
                        addBodyFallback name FallbackBody ["payload-return"]
                        addDiag (mkBodyFallbackWarning name
                                   (renderFallbackCause FallbackBody) ["payload-return"] [])
                      else addBodyFaithful name

                    -- INT-1 (v0.10.8): tagged body-faithful fns whose body used
                    -- LLMLL-level integer arithmetic over non-literal operands.
                    -- LT-INT (v0.11): trigger set is empty — `int` is now Integer
                    -- at codegen, so no `int` arithmetic can overflow at runtime.
                    -- The walker `bodyHasOverflowArith` and the `erOverflowTainted`
                    -- field are preserved across the module surface; INT-3 re-arms
                    -- the trigger when the `machine-int` primitive lands (gated by
                    -- callee/operand type-awareness, not by the syntactic walker).
                    -- See docs/design/int-2-boundary-shims.md §4.
                    -- when (bodyHasOverflowArith body) (addOverflowTainted name)

                    -- v0.9.0: Emit call-pre obligations for any CallVC nodes
                    -- Each obligation is a separate constraint proving the callee's
                    -- precondition is satisfied at the call site.
                    let callObligations = collectCallPreObligations bvc
                    unless (null callObligations) $ do
                      addCallPre name
                      forM_ (zip [0::Int ..] callObligations) $ \(cpIdx, (callee, prePred0, pathGuard, ctxCalls, pathLbs, cpArgEs, cpBinders)) ->
                       -- RESP-FACT-1 (§16 item 7, cell c38; §8 item 21): a callee
                       -- precondition that is CLOSED after argument substitution and
                       -- constructor lowering — `(= p Ran)` at `(h Ran x)` becomes
                       -- `(1 = 1)` — is decided here. Closed-true: nothing to prove,
                       -- and liquid-fixpoint's sanitizer rejects a `true` RHS ("RHS
                       -- without single conjunct"), so the constraint is not emitted.
                       -- Closed-false (`(0 = 1)` from a literal tag that violates the
                       -- pre): KEPT, as `false`, so the refutation stands. Open: as
                       -- before. Only a closed predicate changes; the corpus has none
                       -- that reaches a verdict today (the closed-true case crashed).
                       -- POST-SELF-EQ-1: a reflexive pre, `(>= y y)`, is decided too.
                       let mClosed = evalClosedFQ prePred0
                           prePred = if mClosed == Just False then FQFalse else prePred0
                       in unless (mClosed == Just True) $ do
                        -- F-NIW-4: declare the prior-call result vars on this path so
                        -- a precondition referencing one is not a free variable; their
                        -- assumed posts join the LHS hypothesis (assume-guarantee).
                        -- LEVER-A2.1: a map-returning prior call also declares its
                        -- split components (rv$has/rv$val) — the assumed post and a
                        -- later map-op obligation root on them.
                        -- A2.2-string: string-map returns (strMapArraySort marker)
                        -- split too; $val carries the marker's value sort.
                        let ctxDecls = concat
                              [ (rv, rs) : [ (rv <> "$has", markerHasSort rs)
                                           | isMapArrRetSort rs ]
                                        ++ [ (rv <> "$val", markerValSort rs)
                                           | isMapArrRetSort rs ]
                              | (rv, rs, _) <- ctxCalls ]
                        ctxBindIds <- mapM (\(dv, ds) -> do
                          bid <- freshBid
                          addBind (FQBind bid dv (FQReft "v" ds FQTrue))
                          return bid) ctxDecls
                        -- F-NIW-4b: declare the in-scope let-bound non-call values on
                        -- this path with their defining equality, so a precondition
                        -- referencing one is provable. Filtered to the subset whose RHS
                        -- is in scope (params ∪ prior results ∪ branch binders ∪
                        -- earlier lbs). SCRUT-DEAD-ARM-PRE-1: a match's tag and
                        -- payload binders are declared in this environment
                        -- (ARM-CALL-FREEVAR-1, 'extraBindIds'), so a let fact naming
                        -- one (the match's tester fact) is admitted; without it a
                        -- call in a dead arm was refuted.
                        let priorRVars = [ rv | (rv, _, _) <- ctxCalls ]
                            -- REC-BOOL-LET-1: every binder the env declares,
                            -- the split map components and sum values too, so a
                            -- let over `m$has` (a map-has result) is in scope.
                            scope0     = Set.fromList (map bindName (paramBinds ++ mapCompBinds ++ sumValBinds) ++ priorRVars ++ branchNames)
                            usableLbs  = inScopeLbs scope0 (nub pathLbs)
                        lbCtxBindIds <- mapM (\lb -> do
                          bid <- freshBid
                          addBind (FQBind bid (lbName lb) (lbReft lb))
                          return bid) usableLbs
                        -- BYTES-TABULATE-1: the obligation's own constants (the
                        -- index and value of T2 and T3), declared at true in this
                        -- constraint's environment only.
                        poBindIds <- mapM (\(dv, ds) -> do
                          bid <- freshBid
                          addBind (FQBind bid dv (FQReft "v" ds FQTrue))
                          return bid) cpBinders
                        cid <- freshCid
                        let cpTag = "call-pre:" <> callee
                            ctxPosts = [ post | (_, _, post) <- ctxCalls, post /= FQTrue ]
                            -- LHS: path guard ∧ caller pre ∧ prior-call assumed posts
                            lhsPred = conjoinAll $ [pathGuard | pathGuard /= FQTrue]
                                                 ++ maybe [] (:[]) mPre
                                                 ++ ctxPosts
                            lhs = FQReft "v" FQInt lhsPred
                            -- RHS: callee's precondition (PROVE polarity — caller must prove this)
                            rhs = FQReft "v" FQInt prePred
                            c = FQConstraint cid (envIds ++ extraBindIds ++ ctxBindIds ++ lbCtxBindIds ++ poBindIds) lhs rhs [name, cpTag]
                        -- CALL-RESULT-MARK-1 (C1): the walk already keeps the
                        -- path guard apart from the prior calls' posts.
                        addConeRec cid emptyConeRec
                          { crFacts    = concatMap atomsOf ctxPosts
                          , crGuards   = atomsOf pathGuard ++ maybe [] atomsOf mPre
                          , crLetBinds = Set.fromList lbCtxBindIds
                          , crParams   = coneParams
                          , crLenDefs  = coneLenDefs }
                        addConst c
                        -- OBLIG-D4: the pointer stays on the enclosing BODY —
                        -- oblig-0-spec §3.2 treats `origin` as separate mutable
                        -- metadata, and the id is the key. The call-level
                        -- discriminator rides 'coSite' instead: the call's
                        -- alpha-normalized surface argument vector, which names
                        -- the call without naming a position in the body.
                        --
                        -- NO ARGUMENT VECTOR, NO SITE. This walk also yields the
                        -- BUILTIN call-pre nodes (bytes-get, bytes-set, map-get),
                        -- which carry no surface arguments, and a nullary callee
                        -- carries none either. An empty vector is the same token
                        -- at every call, so it discriminates nothing; emitting it
                        -- would only lengthen the id. Those obligations keep the
                        -- original un-sited id and stay indistinguishable from a
                        -- sibling — a real residual limit, not a silent one.
                        let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
                            mSite | null cpArgEs = Nothing
                                  | otherwise    = Just (renderCallSite params cpArgEs)
                        addOrigin cid (ConstraintOrigin name cpTag ptr srcFile mSite)

                    -- REC-DESCENT (v0.14.25): strict-descent obligations. For each
                    -- intra-cycle call f→g (g in f's OWN SCC, DESCENT-SCC-1) where BOTH f and g declare a k=1 measure,
                    -- emit  pathGuard ∧ preᶠ ∧ ctxPosts ⟹ eᵍ[a/params_g] < eᶠ
                    -- (tag "descent"). Common ℕ order (< floored by the ≥0
                    -- well-foundedness constraint) — sound for different-measure
                    -- mutual recursion (Floyd ranking; professor Q2). A callee with
                    -- no measure, or an untranslatable measure, emits no descent
                    -- constraint (the SCC stays termination_unverified; §3.4.5).
                    -- REC-DESCENT lexicographic (k≥1): the caller's FULL tuple. Every
                    -- component must translate (any untranslatable → no descent, the
                    -- SCC stays termination_unverified; §3.4.5 firewall).
                    case Map.lookup name measureMap of
                      Nothing -> pure ()   -- f declares no measure
                      Just (_fParams, fMeasEs) -> case traverse measureToPredR fMeasEs of
                        Nothing ->           -- some caller measure component untranslatable
                          addDiag $ mkWarning Nothing $ "decreases measure of '" <> name
                            <> "' has a non-linear-arithmetic component; no descent obligation emitted "
                            <> "(the function stays termination_unverified)."
                        Just fMeasPreds ->
                          forM_ (collectDescentSites bvc) $ \(callee, cArgs, pathGuard, ctxCalls, pathLbs) ->
                            when (Set.member callee sccSet) $
                              case Map.lookup callee measureMap of
                                Nothing -> pure ()   -- callee unmeasured → SCC not fully-declared; stays partial
                                Just (gParams, gMeasEs) -> case traverse measureToPredR gMeasEs of
                                  Nothing -> pure ()  -- callee component untranslatable → skip (stays partial)
                                  Just gMeasPreds
                                    -- EQUAL-LENGTH GATE (professor ruling (b)): a
                                    -- lexicographic '<' between tuples of DIFFERENT arity is
                                    -- undefined; refuse cleanly (SCC stays partial). NEVER
                                    -- prefix-compare/truncate — that is the one unsound move.
                                    | length gMeasPreds /= length fMeasPreds -> pure ()
                                    -- DECREASES-LIT-COMPONENT-1 (D10): a descent
                                    -- whose closed comparisons fold to true is
                                    -- discharged here (liquid-fixpoint rejects a
                                    -- goal it simplifies to true).
                                    | foldClosedFQ (lexLess (map (applySubst (Map.fromList (zip gParams cArgs))) gMeasPreds) fMeasPreds) == FQTrue
                                      -> pure ()
                                    | otherwise -> do
                                    let subst       = Map.fromList (zip gParams cArgs)
                                        gMeasSubsts = map (applySubst subst) gMeasPreds
                                        priorRVars  = [ rv | (rv, _, _) <- ctxCalls ]
                                        -- REC-BOOL-LET-1: as at the call-pre site.
                                        -- SCRUT-DEAD-ARM-PRE-1: branch binders too.
                                        scope0      = Set.fromList (map bindName (paramBinds ++ mapCompBinds ++ sumValBinds) ++ priorRVars ++ branchNames)
                                        usableLbs   = inScopeLbs scope0 (nub pathLbs)
                                    -- LEVER-A2.1: expand map-returning prior-call
                                    -- results into their split components (mirrors
                                    -- the call-pre emission above).
                                    -- A2.2-string: mirrors the call-pre ctxDecls widening.
                                    let dCtxDecls = concat
                                          [ (rv, rs) : [ (rv <> "$has", markerHasSort rs)
                                                       | isMapArrRetSort rs ]
                                                    ++ [ (rv <> "$val", markerValSort rs)
                                                       | isMapArrRetSort rs ]
                                          | (rv, rs, _) <- ctxCalls ]
                                    ctxBindIds <- mapM (\(dv, ds) -> do
                                      bid <- freshBid
                                      addBind (FQBind bid dv (FQReft "v" ds FQTrue))
                                      return bid) dCtxDecls
                                    lbCtxBindIds <- mapM (\lb -> do
                                      bid <- freshBid
                                      addBind (FQBind bid (lbName lb) (lbReft lb))
                                      return bid) usableLbs
                                    dcid <- freshCid
                                    let ctxPosts = [ post | (_, _, post) <- ctxCalls, post /= FQTrue ]
                                        lhsPred = conjoinAll $ [pathGuard | pathGuard /= FQTrue]
                                                             ++ maybe [] (:[]) mPre
                                                             ++ ctxPosts
                                        lhs = FQReft "v" FQInt lhsPred
                                        -- callee tuple <_lex caller tuple (k=1 → bare '<').
                                        -- DECREASES-LIT-COMPONENT-1: closed comparisons
                                        -- folded; a closed-false descent is rhs false.
                                        rhs = FQReft "v" FQInt (foldClosedFQ (lexLess gMeasSubsts fMeasPreds))
                                        dc  = FQConstraint dcid (envIds ++ extraBindIds ++ ctxBindIds ++ lbCtxBindIds) lhs rhs [name, "descent"]
                                    -- CALL-RESULT-MARK-1 (C1): as at the call-pre site.
                                    addConeRec dcid emptyConeRec
                                      { crFacts    = concatMap atomsOf ctxPosts
                                      , crGuards   = atomsOf pathGuard ++ maybe [] atomsOf mPre
                                      , crLetBinds = Set.fromList lbCtxBindIds
                                      , crParams   = coneParams
                                      , crLenDefs  = coneLenDefs }
                                    addConst dc
                                    let dptr = "/statements/" <> T.pack (show stmtIdx) <> "/decreases"
                                    addOrigin dcid (ConstraintOrigin name "descent" dptr srcFile Nothing)

                    -- COMP-4 (b) intro-side: payload-subtyping obligations. For
                    -- each call passing an arg to a refined-payload Result/ADT
                    -- param, emit ∀v. p_arg(v) ⟹ p_param(v) as a standalone
                    -- refinement-subtyping constraint (Vazou ICFP14; liquid-
                    -- fixpoint's native operation). Syntactic-reflexivity fast-
                    -- path: NO constraint when the arg's payload refinement equals
                    -- the param's, both read in the caller's scope ('calleeRefAt';
                    -- the param-forwarding case). A forwarded-param
                    -- arg sources p_arg from its declared type or refEnv. AoC B2c
                    -- (plan D3/D6): a call result (directly, or through let
                    -- aliases) is reflexive too when its callee is in cenv, is not
                    -- a function-typed parameter (R1), declares the identical
                    -- payload refinement on its return type (R2) and has a post
                    -- (R3), because PAYLOAD-RETURN-CHECK-1 obliges that return in
                    -- the callee's own body VC: the fact is exactly as trusted as
                    -- the callee's post (refuted → depends-on-refuted, fallback or
                    -- unproved import → strict failure). Any other arg (a
                    -- constructor literal, a let-bound constructor, an aliased
                    -- parameter, a no-post callee) has no payload fact → the
                    -- payload-sub-blind route sends the caller to fallback (sound).
                    -- The declaration-driven obligation makes the elim-side
                    -- assumption (Stage 1b) sound.
                    -- TRUST-AXIOM: record the sealed-builtin axioms this body
                    -- VC assumed. This runs on the same 'bvc' the constraints
                    -- were emitted from, so the disclosure cannot disagree with
                    -- what reached the solver.
                    addBuiltinAxioms name (collectBuiltinAxioms name bvc)
                    -- ABSTRACTION-VERDICT-1: the same tree, for the same
                    -- reason: the binder map cannot disagree with the .fq.
                    -- B5-ADV-RESIDUE-1 item 4: the owner's function-typed
                    -- parameters, so a call through one is not read as a builtin.
                    let rpFnParams = Map.keysSet (fnParamCallees aliases params)
                    addCallBinders name (collectCallBindersIn rpFnParams bvc)

                    -- AoC B2c (plan D6): the D3 maps, built once per function
                    -- (rpCalls/rpLets/rpRoot above), and the R1 exclusion.
                    forM_ (collectCallSites bvc) $ \(callee, callArgs) ->
                      case Map.lookup callee cenv of
                        Nothing -> return ()
                        Just (calleeParams, _, _) ->
                          forM_ (zip calleeParams callArgs) $ \((_, pt), argPred) ->
                            forM_ (payloadArms aliases pt) $ \(armKey, payT) ->
                              case payloadRefinementR aliases payT of
                                Nothing -> return ()
                                Just refP -> do
                                  -- PAYLOAD-INTRO-PATH-BLIND (step 9 run 5): a forwarded
                                  -- parameter's payload refinement is read from its
                                  -- DECLARED type (refEnv has no key for an inadmissible
                                  -- arm), then from refEnv.
                                  let declRef a = do
                                        ta <- lookup a params
                                        pt' <- lookup armKey (payloadArms aliases ta)
                                        payloadRefinementR aliases pt'
                                      mArgRef = case argPred of
                                        FQVar a -> declRef a <|> Map.lookup (a <> armKey) refEnv
                                        _       -> Nothing
                                      -- PAYLOAD-REFL-DEPENDENT: the callee's
                                      -- refinement as it reads at THIS call. One that
                                      -- names a callee parameter is compared only
                                      -- after the call's arguments replace the
                                      -- parameters, never as written. The type of a
                                      -- function-typed parameter's own argument is
                                      -- written in the caller's scope already.
                                      atParam
                                        | callee `Set.member` rpFnParams = Just
                                        | otherwise = calleeRefAt (Set.fromList (map fst params)) cenv callee callArgs
                                      mParamRef = atParam refP
                                      reflexiveParam = fromMaybe False (sameRef <$> mArgRef <*> mParamRef)
                                      -- AoC B2c (plan D6): a CALL result, directly or through
                                      -- let aliases, whose callee passes D3 R1-R3 against the
                                      -- callee parameter's type. Only a CALL root: a let alias
                                      -- of a parameter, a constructor literal or a let-bound
                                      -- constructor stays blind, as on v0.47.0.
                                      reflexiveCall = case argPred of
                                        FQVar a | RootCall _ _ <- rpRoot a ->
                                          payloadSourceReflexive aliases params cenv
                                            rpFnParams rpCalls rpLets (pt, atParam) a
                                        _ -> False
                                      reflexive = reflexiveParam || reflexiveCall
                                      -- This constraint sees neither the body's path, its
                                      -- match arms nor its pre, so a non-reflexive obligation
                                      -- is not decidable here: an argument that is not a
                                      -- forwarded parameter has no payload fact at all, and a
                                      -- forwarded one may be passed only under a guard (step 9
                                      -- run 6 F1: Result[Nat, _] passed to Result[Pos, _] under
                                      -- (if (> x 0) ...)). The clause tag routes the caller to
                                      -- fallback (payload-sub), never to a refutation.
                                      blind = True
                                  unless reflexive $ do
                                    let psort    = typeToSort (resolveAliasTy aliases payT)
                                        -- no reading at this call: nothing shows it
                                        pParamFQ = case mParamRef of
                                          Just (xbP, pP) -> fromMaybe FQFalse (exprToPredR (renameVar xbP "v" pP))
                                          Nothing        -> FQFalse
                                        pArgFQ   = case mArgRef of
                                          Just (xbA, pA) -> fromMaybe FQTrue (exprToPredR (renameVar xbA "v" pA))
                                          Nothing        -> FQTrue
                                        subTag   = (if blind then "payload-sub-blind:" else "payload-sub:") <> callee
                                    scid <- freshCid
                                    let sc = FQConstraint scid envIds (FQReft "v" psort pArgFQ) (FQReft "v" psort pParamFQ) [name, subTag]
                                    addConst sc
                                    let sptr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
                                    addOrigin scid (ConstraintOrigin name subTag sptr srcFile Nothing)

-- NIW (v0.12): alias-aware so a refinement-aliased param (e.g. `w : Word`)
-- gets its carrier sort (Str/Lst) rather than the typeToSort default (int).
emitParamBind :: AliasMap -> IO FQBindId -> (FQBind -> IO ()) -> (Name, Type) -> IO FQBind
emitParamBind aliases freshBid addBind (n, t) = do
  bid <- freshBid
  -- LEVER-A1: a bytes[n] param (reachable ONLY via the gated arrParams list —
  -- bytes is neither scalar-like nor a measure sort, so an ungated function
  -- never sends one here) binds at the array sort.
  --
  -- FACT-AG-LEN (Stage 1): the binder carries NO length fact. `bytesLen(v) = n`
  -- used to ride here (in a @bytesLenReft@ helper, deleted at Stage 3), which put
  -- it in every VC antecedent with nothing discharging it (SAFE-ARG). It is now
  -- contributed to the effective PRECONDITION by 'bytesLenParamPre', so callers
  -- prove it and the body assumes it, exactly as for a hand-written `pre`. The
  -- SORT stays 'byteArraySort':
  -- dropping the whole clause would fall through to typeToSort's conservative
  -- FQInt default and emit ill-sorted `bytesLen` applications.
  -- MATCH-TERM-EQ-1: a pure nullary enum is int-tag encoded to its declaration
  -- index (buildCtorTagMap, @zip [0..] ctors@), so its values occupy 0..n-1.
  -- The binder used to carry FQTrue, which left the scrutinee an unconstrained
  -- int; the LAST match arm's guard is the negation of its siblings and so could
  -- not pin it, and a post relating result to the scrutinee VARIABLE was refuted
  -- on a correct body. The domain is a TYPE fact, not a caller obligation (the
  -- checker rejects an int at an enum position, and rejects a constructor name
  -- shared across type definitions), which is what distinguishes it from the
  -- bytes[n] length that SAFE-ARG moved out of this reft. It enters as an
  -- environment ANTECEDENT, so it can only weaken an obligation, never
  -- strengthen one. SCRUT-CALL-ENUM-1 (AoC B2b, D9b): a CALL result of an
  -- enum carries the same domain, conjoined with the callee post at the
  -- user-call arm ('cceEnumArity'), assumed or not.
  let -- PAIR-PROJ-LET-1: a pair takes the ALIAS-AWARE sort, and every other
      -- type keeps 'typeToSort'. 'typeToSort' collapses an admissible
      -- payload-sum component to int, so an `(int, Box)` param would bind at
      -- `(Pair2 int int)` while the RESULT binder ('sortA1') and 'qualSortMap'
      -- (both alias-aware) carry `(Pair2 int Box)`. Two sorts for one type in
      -- one file is the "Elaborate fails on v == pair2_1 s" crash, which is a
      -- different class from the free-symbol one this row began in. Keeping
      -- the other types on 'typeToSort' is what makes the emitted .fq
      -- byte-identical for every function that has no pair param.
      paramSort ty = case ty of
        TPair _ _ -> typeToSortA aliases ty
        _         -> typeToSort ty
      reft
        | isBytesTy aliases t = FQReft "v" byteArraySort FQTrue
        | otherwise           = FQReft "v" (paramSort (resolveAliasTy aliases t))
                                  (enumTagDomain aliases "v" t)
      b = FQBind bid n reft
  addBind b
  return b

-- MATCH-TERM-EQ-1: the tag domain @0 <= x <= n-1@ of a pure nullary enum over
-- the variable @x@, and @true@ for every other type. Shared by the param binder
-- ('emitParamBind') and the body-post constraint's LHS. @result@ needs it when
-- the body does not pin it to a constructor tag: a call to a verified function
-- binds @result@ to a call-site variable that carries only the callee's post, so
-- a post naming every constructor was refuted on a correct body. The fact goes
-- in the LHS and not on the @result@ env binder, because the LHS value variable
-- is also named @result@ and shadows that binder (measured: a domain on the
-- binder alone left the refutation in place).
enumTagDomain :: AliasMap -> T.Text -> Type -> FQPred
enumTagDomain aliases x t = case nullaryEnumArity aliases t of
  Nothing -> FQTrue
  Just n  -> FQAnd [ FQBinPred FQGe (FQVar x) (FQLit 0)
                   , FQBinPred FQLe (FQVar x) (FQLit (fromIntegral n - 1)) ]

-- MATCH-WIDEN (v0.14.12): does a contract clause reference a sum-typed PARAMETER by
-- its bare name? An opaque sum has no value sort in the current encoding (only its arm
-- payloads are seeded via the "<v>$<Ctor>" keys), so a clause like a post
-- `(= sig Continue)` over a scrutinee `sig : Step` would leave `sig` free/unsorted and
-- CRASH liquid-fixpoint ("Constraint with free vars [sig]"). Detect it and fall back to
-- contract-only, matching the 'sigPairUnsafe' / 'resultReturnUnsafe' precedent. Fires
-- only when a sum param is named directly (a post over `result`, or a discharge post
-- that only reads the arm bodies, does not fire).
clauseOverOpaqueSumParam :: AliasMap -> [(Name, Type)] -> Maybe Expr -> Bool
clauseOverOpaqueSumParam _  _      Nothing       = False
clauseOverOpaqueSumParam am params (Just clause) =
  any (\(v, t) -> isSumTy (resolveAliasTy am t)
                  && isNothing (sumValueSort am t)
                  && exprMentionsVar v clause) params
  where
    -- SUM-VALUE-1: a param with a native datatype sort is not opaque any more.
    -- It gets a value binder ('sumValParams'), so a clause naming it is
    -- well-sorted. A non-admissible (recursive) payload sum stays blocked.
    -- ENUM-EQ-FALLBACK: an all-nullary enum param is NOT opaque — it is
    -- int-tag-desugared (isIntLike/desugarCtorValues, COMP-3b-general) and lives
    -- in the sort env as FQInt, so a clause naming it is well-sorted. Firing on
    -- it forced contract-only fallback and silently lost refutation
    -- (v0.14.12–v0.14.31). Only a payload-bearing sum is value-opaque.
    isSumTy (TSumType ctors) = any (isJust . snd) ctors
    isSumTy _                = False

-- | SUM-VALUE-1: the value sort of a payload-sum param, when it has one: a
-- user sum whose alias-aware sort is its native datatype (admissible, with a
-- real payload), or a Result whose payloads are admissible ('resultReturnUnsafe'
-- is the same test the Result return already passes). The Result datatype is
-- declared with the `ok`/`err` constructors and `ok_0`/`err_0` selectors.
sumValueSort :: AliasMap -> Type -> Maybe FQSort
sumValueSort am t = case typeToSortA am t of
  s@(FQData _)                                             -> Just s
  s@(FQDataApp "Result" _) | not (resultReturnUnsafe am (Just t)) -> Just s
  _                                                        -> Nothing

-- | Local free-mention check (TypeCheck.exprContainsVar is not imported here).
exprMentionsVar :: Name -> Expr -> Bool
exprMentionsVar target = go
  where
    go (EVar n)      = n == target
    go (EApp _ as)   = any go as
    go (EPrim _ _ as)    = any go as
    go (EIf c t e)   = go c || go t || go e
    go (ELet bs b)   = any (\(_, _, e) -> go e) bs || go b
    go (EMatch e cs) = go e || any (go . snd) cs
    go (EPair a b)   = go a || go b
    go (ELambda _ b) = go b
    go _             = False

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- ADMIT-SHARED: 'AliasMap', 'buildAliasMap', 'resolveAliasTy', 'isIntLike',
-- 'isBoolLike', 'isStrLike', 'isScalarLike', 'bytesLenOf' and 'boolValuedMapTy'
-- now live in 'LLMLL.TypeAdmissibility', a leaf module the type checker imports
-- too, so the checker's admission guard and this module's fact-injection gates
-- are the SAME functions rather than mirrored ones (CR-01 was their
-- disagreement). They are re-exported from here, so existing consumers
-- (RefineReuse, ObligationAssembly, ObligationMining) are unchanged.
--
-- The moved definitions gained a per-traversal cycle guard. This module's
-- previous 'resolveAliasTy' would diverge on a non-contractive alias and was
-- shielded only by 'check' failing before 'verify' ran; the checker now calls
-- the same function, so the guard is required rather than defensive.

-- ---------------------------------------------------------------------------
-- LEVER-A1/A2: bytes[n] + map[int,int] static discharge
-- (data-scope-lever-a-arrays-proposal.md, Rev 1.1). The array class activates
-- PER FUNCTION (the §5 activation gate) so every function outside the gate
-- emits byte-identical .fq. A2 reflects map[int,int] via the two-array
-- encoding (m$has int-0/1 presence + m$val values); string/bool-VALUED maps
-- and cross-call map assume-guarantee are deferred (fall back whole, §6.1 —
-- never a partial reflection).
-- ---------------------------------------------------------------------------

-- | The reflected bytes-op family (stage A1). NOT the map ops.
-- BYTES-UNSIZED-1: the nine step-3 operations join, so a function that names
-- one turns the gate on; a function that names none keeps its gate state.
bytesOpNames :: [Name]
bytesOpNames = ["bytes-length", "bytes-get", "bytes-set", "bytes-zero"
               , "bytes-make", "bytes-slice", "bytes-concat", "bytes-concat-many"
               , "bytes-from-list", "bytes-to-list", "bytes-widen"
               , "bytes-from-string", "bytes-to-string"
               , "bytes-tabulate"]  -- BYTES-TABULATE-1

-- | The reflected map-op family (stage A2).
mapOpNames :: [Name]
mapOpNames = ["map-has", "map-get", "map-put", "map-empty"]

-- | The bytes[n] lowering: int-indexed, int-element SMT array (elements are
-- byte values 0–255; the range is a ground fact per read, injectRangeFacts).
byteArraySort :: FQSort
byteArraySort = FQArr FQInt FQInt

-- FACT-AG-LEN (Stage 3): @bytesLenReft@ lived here — the family-1 length as a
-- BINDER refinement, @bytesLen(v) = n@ on a @bytes[n]@ param. Stage 1 dropped the
-- predicate from 'emitParamBind' and kept only the sort, leaving the function
-- unreferenced; Stage 3 deletes it along with the rest of the family-1 binder
-- machinery. The length now travels the refinement channel end to end: the pre
-- for a param ('bytesLenParamPre'), the post for a return ('bytesLenRetPost'),
-- and the constructor axiom for @(bytes-zero)@ ('reifyBytesZeroLen').

-- | FACT-AG-LEN Stage 2: reify the declared @bytes[n]@ return length into a
-- whole-body @(bytes-zero)@ before body translation, so the constructor's length
-- axiom can be emitted without threading 'mRet' through 'bodyToPredM'\'s
-- forty-odd clauses (it receives neither an 'AliasMap' nor an 'mRet').
--
-- The match is HEAD-SYNTACTIC on @TBytes n@, deliberately NOT through
-- 'bytesLenOf'. The checker's determining-context rule matches @retTy\@(TBytes _)@
-- with no alias expansion -- the LEVER-A0 arms in 'checkStatement' for @SDef@ and
-- @SDefShell@, both @(Just retTy\@(TBytes _), EApp "bytes-zero" [])@ -- and codegen
-- matches the same way, in @emitExpr@'s @(Just (TBytes n), EApp "bytes-zero" [])@
-- arm. Grep @bytes-zero@ in TypeCheck.hs and CodegenHs.hs; this comment used to
-- cite line numbers and they drifted (resp-fact-proposal.md §16 item 6).
-- Four readers of one annotation, one match shape;
-- chasing aliases here would let the emitter admit a construct the checker
-- rejects (an aliased @-> Key@ return over @(type Key bytes[32])@ is a type error
-- today, proposal edge case 9).
--
-- Deliberately mirrors 'LLMLL.Contracts.buildFuncEnv'\'s @reifyBytesLen@
-- ('Contracts.hs:375-378'), which performs the same rewrite for the TEST-path
-- symbolic evaluator. Two reifications, one match shape, different consumers
-- (test-path evaluator vs. body-VC emitter) — keep them in step.
reifyBytesZeroLen :: Maybe Type -> Expr -> Expr
reifyBytesZeroLen (Just (TBytes n)) (BCall BBytesZero []) =
  BCall BBytesZero [ELit (LitInt (toInteger n))]
reifyBytesZeroLen _ b = b

-- | Does an expression mention any op in the given family (any nesting)?
exprMentionsOpIn :: [Name] -> Expr -> Bool
exprMentionsOpIn ops = go
  where
    go (BNamed f args) = f `elem` ops || any go args
    go (EApp _ args)  = any go args
    go (EPrim _ _ args)  = any go args
    go (EIf c t e)    = go c || go t || go e
    go (ELet bs b)    = any (\(_, _, r) -> go r) bs || go b
    go (EMatch s as)  = go s || any (go . snd) as
    go (ELambda _ b)  = go b
    go (EDo steps)    = any (\(DoStep _ e _) -> go e) steps
    go (EPair a b)    = go a || go b
    go (EAwait e)     = go e
    go _              = False

exprMentionsBytesOp :: Expr -> Bool
exprMentionsBytesOp = exprMentionsOpIn bytesOpNames

exprMentionsMapOp :: Expr -> Bool
exprMentionsMapOp = exprMentionsOpIn mapOpNames

exprMentionsMapOpM :: Maybe Expr -> Bool
exprMentionsMapOpM = maybe False exprMentionsMapOp

-- | Any array-class op (bytes or map) — the LEVER-A2 gate's mention set.
exprMentionsArrOpR :: Expr -> Bool
exprMentionsArrOpR = exprMentionsOpIn (bytesOpNames ++ mapOpNames)

contractMentionsBytesOp :: Contract -> Bool
contractMentionsBytesOp c =
     maybe False exprMentionsBytesOp (contractPre c)
  || maybe False exprMentionsBytesOp (contractPost c)

contractMentionsMapOp :: Contract -> Bool
contractMentionsMapOp c =
     exprMentionsMapOpM (contractPre c)
  || exprMentionsMapOpM (contractPost c)

contractMentionsArrOpR :: Contract -> Bool
contractMentionsArrOpR c = contractMentionsBytesOp c || contractMentionsMapOp c

-- | LEVER-A3: the classifier-side composition of the SAME two array guards the
-- contract channel runs before reflecting (the mPostPred chain above): True
-- when the emitter would force contract-only fallback for array reasons —
-- whole-structure = / /= over an array operand (review F1), or a map-op clause
-- over inadmissible map types / non-int put values (the A2 crash-class guard).
-- Exported so ObligationMining/ObligationAssembly classify with the emitter's
-- own predicates instead of a drift-prone reimplementation (§6.1: the
-- classifier's job is deciding exact-reflectability per obligation).
contractArrGuardsBlockR :: AliasMap -> [(Name, Type)] -> Maybe Type -> Contract -> Bool
contractArrGuardsBlockR am params mRet c =
     wholeArrEqClause am params mRet (contractPost c)
  || wholeArrEqClause am params mRet (contractPre c)
  || (contractMentionsMapOp c
      && mapClauseBlocked am params mRet (contractPost c) (contractPre c))

-- | CLASSIFY-MEASURE: the UNGATED type-level legs of the contract channel's
-- fallback decision — the exact guards 'mPostPred' runs before reflecting,
-- independent of the array activation gate: a non-sortable pair component
-- ('sigPairUnsafe'), a non-admissible Result payload ('resultReturnUnsafe'),
-- or a clause naming a payload-bearing sum param bare
-- ('clauseOverOpaqueSumParam'). 'mPostPred' composes THIS function, so the
-- classifier and the emitter cannot drift: classification calls the same
-- arbiter the emitter falls back on. (The gated array legs stay separate in
-- 'contractArrGuardsBlock' because the emitter applies them only under
-- 'arrGateActive'.)
contractSigGuardsBlockR :: AliasMap -> [(Name, Type)] -> Maybe Type -> Contract -> Bool
contractSigGuardsBlockR am params mRet c =
     sigPairUnsafe am params mRet
  || resultReturnUnsafe am mRet
  || clauseOverOpaqueSumParam am params (contractPost c)
  || clauseOverOpaqueSumParam am params (contractPre c)
  || clauseMatchUnsafe am params mRet (contractPost c)
  || clauseMatchUnsafe am params mRet (contractPre c)

-- | MATCH-POST-1: a clause `match` reflects only when every scrutinee is
-- `result` or a param whose value binder has a native datatype sort
-- ('sumValueSort'). Any other scrutinee (an int-tag enum, a Result, a nested
-- payload variable, a non-variable) would give the constructor-equality test a
-- wrong or missing sort, so the contract falls back whole.
clauseMatchUnsafe :: AliasMap -> [(Name, Type)] -> Maybe Type -> Maybe Expr -> Bool
clauseMatchUnsafe _  _      _    Nothing       = False
clauseMatchUnsafe am params mRet (Just clause) = any (not . okScrut) (scruts clause)
  where
    okScrut (EVar "result") = maybe False (isJust . sumValueSort am) mRet
    okScrut (EVar v)        = maybe False (isJust . sumValueSort am) (lookup v params)
    okScrut _               = False
    scruts e = case e of
      EMatch s arms -> s : scruts s ++ concatMap (scruts . snd) arms
      BCall BIsOk as -> as ++ concatMap scruts as
      EApp _ as     -> concatMap scruts as
      EPrim _ _ as      -> concatMap scruts as
      EIf a b d     -> concatMap scruts [a, b, d]
      ELet bs b     -> scruts b ++ concat [ scruts r | (_, _, r) <- bs ]
      EPair a b     -> scruts a ++ scruts b
      _             -> []

-- | The §5 activation gate. On when the function's own contract or body
-- mentions an array-class op (bytes or, since A2, map), or its body calls a
-- contracted callee whose contract does (the callee's pre/post is translated
-- at the call site, so the CALLER's VC carries the reflected terms and needs
-- the array binders). Off — nothing changes. MAP-IF-1 (AoC B4, D8): the
-- emitter also turns the gate on from the signature ('arrTypeRelevant'), so
-- "off" no longer covers every map- or bytes-typed function; the three gate
-- legs above stay this function's, the type leg is ORed in at the call site.
arrGateActive :: ContractEnv -> Contract -> Maybe Expr -> Bool
arrGateActive cenv contract mBody =
     contractMentionsArrOpR contract
  || maybe False exprMentionsArrOpR mBody
  || maybe False calleeCarries mBody
  where
    calleeCarries e = any calleeHit (Set.toList (calledNames e))
    calleeHit f = case Map.lookup f cenv of
      Just (_, c, _) -> contractMentionsArrOpR c
      Nothing        -> False
    calledNames :: Expr -> Set.Set Name
    calledNames (EApp f args)  = Set.insert f (Set.unions (map calledNames args))
    calledNames (EPrim _ _ args)  = Set.unions (map calledNames args)
    calledNames (EIf c t e)    = Set.unions [calledNames c, calledNames t, calledNames e]
    calledNames (ELet bs b)    = Set.unions (calledNames b : [ calledNames r | (_, _, r) <- bs ])
    calledNames (EMatch s as)  = Set.unions (calledNames s : map (calledNames . snd) as)
    calledNames (ELambda _ b)  = calledNames b
    calledNames (EDo steps)    = Set.unions [ calledNames e | DoStep _ e _ <- steps ]
    calledNames (EPair a b)    = Set.union (calledNames a) (calledNames b)
    calledNames (EAwait e)     = calledNames e
    calledNames _              = Set.empty

-- | MAP-IF-1 (AoC B4, D8): the type leg of the array activation gate. True
-- when any parameter type or the return type is an array-encodable map or a
-- bytes value, so a map- or bytes-typed function gets the array encoding from
-- its signature even when no array op occurs. One predicate, read by the
-- emitter's gate and by both classifier mirrors (ObligationAssembly
-- 'classifyContractFragmentTyped', ObligationMining 'clauseStrength').
arrTypeRelevant :: AliasMap -> [(Name, Type)] -> Maybe Type -> Bool
arrTypeRelevant am params mRet =
  any rel (map snd params ++ maybe [] (:[]) mRet)
  where rel t = mapArrEncodableTy am t || isBytesTy am t

-- | LEVER-A1 (review F1), extended by A2: a contract clause applying = / /= to
-- an array-valued operand (bytes OR map). Whole-structure equality is
-- UNCONDITIONALLY out-of-fragment in v1: the encoding carries junk outside
-- [0,n) / at absent keys, so representational array equality diverges from the
-- observational `=` of LLMLL.md §11.1 — reflecting it risks a spurious
-- refutation of an observationally true post (a §5.3.4 claim-accuracy break).
-- Routes the function to contract-only fallback.
wholeArrEqClause :: AliasMap -> [(Name, Type)] -> Maybe Type -> Maybe Expr -> Bool
wholeArrEqClause _ _ _ Nothing = False
wholeArrEqClause am params mRet (Just e0) = go e0
  where
    bytesVars = Set.fromList $ [ n | (n, t) <- params, isBytesTy am t ]
                            ++ [ "result" | Just t <- [mRet], isBytesTy am t ]
    mapVars = Set.fromList $ [ n | (n, t) <- params, isMapTy am t ]
                          ++ [ "result" | Just t <- [mRet], isMapTy am t ]
    go (BCall b [l, r])
      | isEqNeq b     = arrish l || arrish r || go l || go r
    go (EApp _ args)  = any go args
    go (EPrim _ _ args)  = any go args
    go (EIf c t e)    = go c || go t || go e
    go (ELet bs b)    = any (\(_, _, r) -> go r) bs || go b
    go (EMatch s as)  = go s || any (go . snd) as
    go _              = False
    arrish (EVar v)              = v `Set.member` bytesVars || v `Set.member` mapVars
    arrish (BCall BBytesSet _)  = True
    arrish (BCall BBytesZero _) = True
    arrish (BCall BMapPut _)    = True
    arrish (BCall BMapEmpty _)  = True
    arrish _                     = False

-- | Any map[k,v] type (alias-resolved), admissible or not.
isMapTy :: AliasMap -> Type -> Bool
isMapTy am t = case resolveAliasTy am t of
  TMap _ _ -> True
  _        -> False

-- | LEVER-A2 admissibility: the strictly-int map class map[int,int]. Retained
-- for the int-only call sites (measure carriers etc.); the array-encoding
-- admission sites use 'mapArrEncodableTy' (which also admits bool values).
mapIntIntTy :: AliasMap -> Type -> Bool
mapIntIntTy am t = case resolveAliasTy am t of
  TMap kt vt -> isIntLike am kt && isIntLike am vt
  _          -> False

-- | LEVER-A2.2 admissibility: the maps the two-array encoding accepts — int
-- keys, and a SCALAR value (int OR bool). A bool value rides the same int-0/1
-- array as presence: 'true'/'false' lower to 1/0 (literal-bridge), and each
-- occurring bool VALUE read carries the ground range fact 0 ≤ v ≤ 1
-- ('injectRangeFacts', the byte-range discipline at the value sort) so the
-- ℤ-encoding is exact on {0,1} — closing the disequality-in-hypothesis spurious
-- refute (professor review, 2026-07-13). String-valued maps stay out.
mapArrEncodableTy :: AliasMap -> Type -> Bool
mapArrEncodableTy am t = case resolveAliasTy am t of
  -- A2.2-string (keys): string KEYS join int keys — the array theory is
  -- polymorphic in the key sort, literal keys reflect via STRLIT (interned
  -- constants + ground distinctness makes literal-keyed reasoning exact;
  -- literal/var key pairs get no fact — a genuine model, arrays §87(iii)).
  TMap kt vt -> (isIntLike am kt || isStrLike am kt)
                  && (isScalarLike am vt || isStrLike am vt)
  _          -> False

-- | A2.2-string (keys): a map whose keys are string (any admissible value).
-- Drives the $has/$val array KEY dimension.
mapStrKeyedTy :: AliasMap -> Type -> Bool
mapStrKeyedTy am t = case resolveAliasTy am t of
  TMap kt _ -> isStrLike am kt
  _         -> False

-- | A2.2-string (keys): the $has (presence) component-array sort — int-0/1
-- values over the map's key sort.
mapHasArraySort :: AliasMap -> Type -> FQSort
mapHasArraySort am t
  | mapStrKeyedTy am t = FQArr FQStr FQInt
  | otherwise          = mapArraySort

-- | A2.2-string: a map whose keys are int and values are string. Unlike the
-- bool 0/1 bridge, a string value needs a GENUINE Str element sort — the $val
-- array is (Map_t int Str), so a map-get is a Str-EUF term comparable to the
-- interned strlit_ constants (STRLIT). Drives the $val sort ('mapValArraySort')
-- and the Stage-1 firewall on string-VALUED map RETURNS (deferred).
mapStrValuedTy :: AliasMap -> Type -> Bool
mapStrValuedTy am t = case resolveAliasTy am t of
  -- A2.2-string (keys): value-only — the key dimension is tracked separately
  -- (mapStrKeyedTy), so string-keyed-string-valued maps classify in both.
  TMap _ vt -> isStrLike am vt
  _         -> False

-- | A2.2-string: the $val component-array sort for a map type — (Map_t int Str)
-- for a string-valued map, else the uniform int-element 'mapArraySort' (int
-- values and the bool-0/1 bridge). The $has array is always 'mapArraySort'
-- (presence is int-0/1). This is the single sort-threading seam: every $val
-- binder site consults it, so a Str value array declares consistently and a
-- Map_select over it is Str-sorted.
mapValArraySort :: AliasMap -> Type -> FQSort
mapValArraySort am t = case (mapStrKeyedTy am t, mapStrValuedTy am t) of
  (False, False) -> mapArraySort            -- int keys, int/bool values (legacy FQMapArr)
  (False, True)  -> strMapArraySort         -- int keys, string values
  (True,  False) -> FQArr FQStr FQInt       -- string keys, int/bool values
  (True,  True)  -> FQArr FQStr FQStr       -- string keys, string values

-- | A2.2-string (residue lift): the string-map marker/component sort. Mirrors
-- the int-map convention where the whole-map RETURN marker equals the component
-- sort ('mapArraySort' = FQMapArr): a string-valued map return is marked
-- @FQArr FQInt FQStr@ — distinct from FQMapArr (int/bool maps) and from
-- byteArraySort (FQArr FQInt FQInt) — and its $val component carries the same
-- sort. Every marker-dispatch site widens via 'isMapArrRetSort'.
strMapArraySort :: FQSort
strMapArraySort = FQArr FQInt FQStr

-- | A2.2-string (residue lift): is this sort a map-return marker (int/bool map
-- OR string-valued map)? The widened guard for every `== mapArraySort` return-
-- dispatch site; bytes returns (byteArraySort) remain excluded.
isMapArrRetSort :: FQSort -> Bool
isMapArrRetSort s =
     s == mapArraySort            -- int keys, int/bool values (FQMapArr)
  || s == strMapArraySort         -- int keys, string values
  || s == FQArr FQStr FQInt       -- string keys, int/bool values
  || s == FQArr FQStr FQStr       -- string keys, string values

-- | A2.2-string (residue lift): the $val component sort a map-return marker
-- implies (marker = $val sort, the established convention).
markerValSort :: FQSort -> FQSort
markerValSort s = if isMapArrRetSort s then s else mapArraySort

-- | A2.2-string (keys): the $has component sort a map-return marker implies —
-- int-0/1 presence over the marker's KEY sort.
markerHasSort :: FQSort -> FQSort
markerHasSort (FQArr FQStr _) = FQArr FQStr FQInt
markerHasSort _               = mapArraySort

-- | LEVER-A2.2: the SYNTACTIC array-encodable map check used in 'bodyToPredM',
-- which has no AliasMap (the PAIR-RET-2 precedent): a literal @map[int,int]@ or
-- @map[int,bool]@ callee return / param. An alias-hidden map return keeps FQInt
-- and its post components stay unsubstituted → conservatively not assumed.
syntEncodableMapTy :: Type -> Bool
syntEncodableMapTy (TMap TInt TInt)       = True
syntEncodableMapTy (TMap TInt TBool)      = True
syntEncodableMapTy (TMap TInt TString)    = True  -- A2.2-string residue lift
syntEncodableMapTy (TMap TString TInt)    = True  -- A2.2-string keys
syntEncodableMapTy (TMap TString TBool)   = True  -- A2.2-string keys
syntEncodableMapTy (TMap TString TString) = True  -- A2.2-string keys
syntEncodableMapTy _                      = False

-- | A2.2-string (residue lift): the return-marker sort of a syntactic map type
-- (the 'syntEncodableMapTy' class) — the Str marker for a string-valued map,
-- 'mapArraySort' otherwise. Used where a callee's literal return type drives
-- the marker (no AliasMap, the PAIR-RET-2 precedent).
syntMapRetSort :: Type -> FQSort
syntMapRetSort (TMap TInt TString)    = strMapArraySort
syntMapRetSort (TMap TString TInt)    = FQArr FQStr FQInt   -- A2.2-string keys
syntMapRetSort (TMap TString TBool)   = FQArr FQStr FQInt   -- A2.2-string keys
syntMapRetSort (TMap TString TString) = FQArr FQStr FQStr   -- A2.2-string keys
syntMapRetSort _                      = mapArraySort

-- | The component-array sort of the two-array map encoding (int keys, int-0/1
-- presence / int values). One sort for both components in the v1 class.
mapArraySort :: FQSort
mapArraySort = FQMapArr

-- | LEVER-A2 crash-class guard for map-op-bearing contract clauses. Blocks (→
-- whole-contract fallback) when a reflection would reference binders that were
-- never split or produce ill-sorted FQ:
--   (a) some map-typed param or the map return is not array-encodable
--       (map[int,{int,bool}]) — a string-valued or non-int-keyed map;
--   (b) some map-put VALUE argument is neither an int/bool literal nor an
--       int-like param (a bool VAR value falls back — deferred);
--   (c) LEVER-A2.2: a bool-valued map-get used in a boolean position other than
--       a direct =/ /= comparison — an int Map_select in a not/and/or/if/bare
--       slot is ill-sorted (contract clauses only see params/result, so these
--       syntactic checks are complete for the contract channel).
mapClauseBlocked :: AliasMap -> [(Name, Type)] -> Maybe Type -> Maybe Expr -> Maybe Expr -> Bool
mapClauseBlocked am params mRet mPost mPre =
     any (\(_, t) -> isMapTy am t && not (mapArrEncodableTy am t)) paramsAndRet
  -- A2.2-string residue lift: string-valued map RETURNS are now admitted — the
  -- result$val binder, mapRetChain, and the callee-return marker sites all
  -- thread the Str value sort (strMapArraySort marker).
  || badPutValue mPost || badPutValue mPre
  || boolMapClauseUnsafeR am params mRet mPost
  || boolMapClauseUnsafeR am params mRet mPre
  where
    paramsAndRet = params ++ [ ("result", t) | Just t <- [mRet] ]
    intParamSet  = Set.fromList [ n | (n, t) <- params, isIntLike am t ]
    strParamSet  = Set.fromList [ n | (n, t) <- params, isStrLike am t ]
    badPutValue Nothing   = False
    badPutValue (Just e0) = go e0
      where
        -- A2.2-string (map-empty lift): a string-PARAM value on an EMPTY-rooted
        -- chain in a contract clause is blocked — the type-blind contract
        -- channel cannot infer the element sort from a var, so the store would
        -- be ill-sorted against the int default. Literal values reveal the sort
        -- (mapPairTermsC infers) and var values on var-rooted maps are fine
        -- (the $val binder carries the sort).
        go (BCall BMapPut [mE, kE, vE])
          | emptyRooted mE, EVar v <- vE, v `Set.member` strParamSet = True
          where emptyRooted e = case e of
                  BCall BMapEmpty []          -> True
                  BCall BMapPut (mE' : _)     -> emptyRooted mE'
                  _                            -> False
        go (BCall BMapPut [mE, kE, vE]) = not (okVal vE) || go mE || go kE || go vE
        go (EApp _ args)  = any go args
        go (EPrim _ _ args)  = any go args
        go (EIf c t e)    = go c || go t || go e
        go (ELet bs b)    = any (\(_, _, r) -> go r) bs || go b
        go (EMatch s as)  = go s || any (go . snd) as
        go _              = False
        okVal (ELit (LitInt _))    = True
        okVal (ELit (LitBool _))   = True   -- LEVER-A2.2: bridged 0/1 (boolValLit)
        okVal (ELit (LitString _)) = True   -- A2.2-string: reflects via strlitConst
        okVal (EVar v)             = v `Set.member` intParamSet || v `Set.member` strParamSet
        okVal (BCall b [l, r])
          | b `elem` [BAdd, BSub] = okVal l && okVal r
        okVal _                  = False

-- | LEVER-A2.2 bool leg of 'mapClauseBlocked', factored out for the call-site
-- refusal (B5-ADV-RESIDUE-1 item 3, aoc-sound1 D5). True when the clause reads
-- a bool-valued map (a parameter or the result of type map[_, bool]) in a
-- position where its int Map_select would be ill-sorted. 'mapClauseBlocked'
-- calls it for pre and post (unchanged behaviour); the user-call arm, the
-- bytes-tabulate arm and 'mapRetChainC' call it on a CALLEE's clause with the
-- callee's own parameters, so the caller falls back instead of a solver error.
boolMapClauseUnsafeR :: AliasMap -> [(Name, Type)] -> Maybe Type -> Maybe Expr -> Bool
boolMapClauseUnsafeR am params mRet = boolMapUnsafe
  where
    paramsAndRet = params ++ [ ("result", t) | Just t <- [mRet] ]
    boolMapVars  = Set.fromList [ n | (n, t) <- paramsAndRet, boolValuedMapTy am t ]
    -- LEVER-A2.2: a bool-valued map-get reflects to an int Map_select. That int
    -- term is well-sorted ONLY when it meets another INT-reflecting term across
    -- =/ /= — a bridged bool literal (→ FQLit 0/1) or another bool-map-get (→
    -- another select). Any other position — bare, under a boolean connective, an
    -- if-condition, or =/ /= against a bool VARIABLE (int-select vs bool-var is
    -- ill-sorted) — is blocked → whole-contract fallback. The admitted shapes
    -- (get-vs-literal, get-vs-get) stay live; get-vs-var falls back (deferred).
    boolMapUnsafe Nothing  = False
    boolMapUnsafe (Just e) = walk e
    walk e
      | isBoolMapGet e = True   -- a bool-map-get in a non-eq (boolean) position
      | otherwise = case e of
          BCall b [l, r]
            | isEqNeq b, isBoolMapGet l || isBoolMapGet r
                -> not (intReflecting l && intReflecting r)
            | isEqNeq b
                -> walk l || walk r
          EApp _ args  -> any walk args
          EPrim _ _ args -> any walk args
          EIf c t el   -> walk c || walk t || walk el
          ELet bs b    -> any (\(_, _, r) -> walk r) bs || walk b
          EMatch s as  -> walk s || any (walk . snd) as
          _            -> False
    -- reflects to an int term across =/ /= : a bool-map-get or a bool literal.
    intReflecting x = isBoolMapGet x || isBoolLitE x
    isBoolLitE (ELit (LitBool _)) = True
    isBoolLitE _                  = False
    isBoolMapGet (BCall BMapGet (mE : _)) = rootBoolMap mE
    isBoolMapGet _                         = False
    rootBoolMap (EVar v)                = v `Set.member` boolMapVars
    rootBoolMap (BCall BMapPut (m:_))  = rootBoolMap m
    rootBoolMap _                       = False

-- | LEVER-A2, contract channel: translate a map-typed CONTRACT subterm to its
-- component pair ⟨has-term, val-term⟩. Roots are variables (params/result —
-- their split binders are guaranteed by the gate + mapClauseBlocked), map-put
-- chains, and map-empty. Anything else → Nothing → the enclosing clause falls
-- back (§6.1). Presence stores write the int tag 1; map-empty is the all-absent
-- pair of const arrays (probe p4/p5b).
-- | LEVER-A2.2 literal-bridge: a bool literal at a map VALUE position lowers to
-- its int-0/1 tag (@true@→1, @false@→0) so it stores well-sorted into the
-- int-element @$val@ array. Only literals bridge; a bool VAR value returns
-- Nothing → the enclosing op falls back (an @ite@-bridge for bool vars is
-- deferred). The typechecker's homogeneous value typing guarantees a bool
-- literal here implies a bool-valued map (the @map-get@/@map-put@ signatures in
-- TypeCheck.hs's @builtinEnv@, homogeneous in the value type), so this is
-- context-free and sound.
boolValLit :: Expr -> Maybe FQPred
boolValLit (ELit (LitBool True))  = Just (FQLit 1)
boolValLit (ELit (LitBool False)) = Just (FQLit 0)
boolValLit _                      = Nothing

-- STRLIT: 'strlitConst' / 'strlitLen' moved to FixpointIR (re-exported here) so
-- the guard channel (GuardClassifier) can intern literals without an import cycle.

-- | LEVER-A2.2: the int-0/1 tag of a bool literal (true→1, false→0).
boolTag :: Bool -> Integer
boolTag b = if b then 1 else 0

-- | LEVER-A2.2: is the expression a @map-get@ application (either surface form)?
-- Used to spot the bool-value get-comparison bridge in 'exprToPred'.
isMapGetHead :: Expr -> Bool
isMapGetHead (BCall BMapGet _) = True
isMapGetHead _                  = False

-- A2.2-string (map-empty lift): the value-array default ELEMENT for an element
-- sort — the empty-string constant for Str (semantically inert: the presence
-- obligation guards absent reads), 0 otherwise. Map_default is polymorphic in
-- liquid-fixpoint (func(2, [@(1); (Map_t @(0) @(1))])) — the element argument
-- alone determines the array type, so this is the entire Str-array story.
defaultElemFor :: FQSort -> FQPred
defaultElemFor FQStr = FQApp (strlitConst "") []
defaultElemFor _     = FQLit 0

-- A2.2-string (map-empty lift): is this expression literally (map-empty)?
-- A DIRECT get/has on it is degenerate (always-absent read) and its int-default
-- encoding meets Str terms ill-sorted → those shapes route to fallback whole.
isMapEmptyE :: Expr -> Bool
isMapEmptyE (BCall BMapEmpty []) = True
isMapEmptyE _                     = False

-- A2.2-string (map-empty lift): the element sort is now INFERRED from the put
-- VALUE (a strlit value ⟹ a Str value array) and threaded down to the
-- map-empty leaf, so `(map-put (map-empty) k "x")` emits a Str-defaulted value
-- array instead of the int default that crashed the elaborator ("Cannot unify
-- Str with int"). Var-valued puts reveal nothing here (the contract channel is
-- type-blind) — a string-PARAM value on an empty-rooted chain is blocked at the
-- clause level (badPutValue) instead.
--
-- CLAUSE-WELLDEF-1: this was 'mapPairTermsC'. It now also returns the
-- definedness obligations of each @map-put@ key and value ('map-put' is
-- strict, so the run time evaluates them), walked by 'exprToPredWD' under the
-- given context. Its only caller is that walk, so the pair translation exists
-- once; the comments elsewhere that say 'mapPairTermsC' mean this function.
mapPairTermsCWD :: [FQPred] -> Expr -> Maybe (FQPred, FQPred, [WDObl])
mapPairTermsCWD c = goC FQInt
  where
    goC _  (EVar m) = Just (FQVar (m <> "$has"), FQVar (m <> "$val"), [])
    goC es (BCall BMapPut [mE, kE, vE]) = do
      (k, ok) <- exprToPredWDR c kE
      (v, ov) <- case boolValLit vE of { Just x -> Just (x, []); Nothing -> exprToPredWDR c vE }
      let es' = case v of
                  FQApp n [] | "strlit_" `T.isPrefixOf` n -> FQStr
                  _                                       -> es
      (h, vl, om) <- goC es' mE
      pure ( FQApp "Map_store" [h, k, FQLit 1]
           , FQApp "Map_store" [vl, k, v]
           , om ++ ok ++ ov )
    goC es (BCall BMapEmpty []) =
      Just (FQApp "Map_default" [FQLit 0], FQApp "Map_default" [defaultElemFor es], [])
    goC _ _ = Nothing

-- | LEVER-A2, body channel: the same pair translation with the body's renaming
-- env + SortEnv discipline. A variable root must have SPLIT binders in scope
-- (its "$has" key is in the SortEnv — seeded only for gated admissible
-- map[int,int] params), and map-put value/key args must be int-in-context
-- (literal, int-sorted var, or +/- arith over those) — a string-typed value
-- var would otherwise store an ill-sorted (or free) symbol into an int-element
-- array. Failure → Nothing → the enclosing op falls back (§6.1).
mapPairTermsB :: Map Name Name -> SortEnv -> Expr -> Maybe (FQPred, FQPred)
mapPairTermsB = mapPairTermsBWith FQInt

-- | A2.2-string (map-empty lift): the es-taking variant — the CONTEXT's element
-- sort seeds the inference (mapRetChain passes the return type's, so a bare
-- `(map-empty)` tail on a string-map return emits the Str default instead of
-- the elaborator-crashing int one).
mapPairTermsBWith :: FQSort -> Map Name Name -> SortEnv -> Expr -> Maybe (FQPred, FQPred)
mapPairTermsBWith es0 env se = go es0
  where
    go _ (EVar m) =
      let m' = fromMaybe m (Map.lookup m env)
      in if Map.member (m' <> "$has") se
           then Just (FQVar (m' <> "$has"), FQVar (m' <> "$val"))
           else Nothing
    -- A2.2-string (map-empty lift): the put VALUE translates FIRST — a Str value
    -- (strlit literal, or a Str-carrier var in the SortEnv) fixes the element
    -- sort, threaded down so a map-empty leaf gets a Str-defaulted value array:
    -- `(map-put (map-empty) k "x")` and `(map-put (map-empty) k s)` now verify
    -- (previously: fallback; and the int default crashed the elaborator when it
    -- met a Str term). Var roots ignore the element sort (their $val binder
    -- carries its own); the typechecker's homogeneous value typing makes the
    -- value-first inference sound (a Str value on an int-valued map is a prior
    -- type error).
    go es (BCall BMapPut [mE, kE, vE]) = do
      k <- mapKeyTerm env se kE
      (v, es') <- case boolValLit vE of
        Just x  -> Just (x, es)
        Nothing -> case strValTerm env se vE of
          Just s  -> Just (s, FQStr)
          Nothing -> (\x -> (x, es)) <$> scalarIntTerm env se vE
      (h, vl) <- go es' mE
      pure ( FQApp "Map_store" [h, k, FQLit 1]
           , FQApp "Map_store" [vl, k, v] )
    go es (BCall BMapEmpty []) =
      Just (FQApp "Map_default" [FQLit 0], FQApp "Map_default" [defaultElemFor es])
    go _ _ = Nothing

-- | AoC B5 (MAP-PUT-LET-1, D13 (a); TABULATE-MAP-ARG-1, D14): a map ARGUMENT
-- that is not a variable, as its component pair. Only a pure map term is
-- admitted: a @map-put@ / @map-empty@ chain rooted at a split map variable or
-- at @(map-empty)@, translated by 'mapPairTermsBWith' (value classes int, bool
-- and string, as there). Its keys and values must be call-free: after
-- A-normalization a call in an operand is a variable bound to the call's
-- result (@_bv_call_*@ under the renaming env), and any such operand refuses
-- the term, so a key or value from a user call stays out. The element sort
-- seeds the @map-empty@ leaf for a string-valued parameter.
pureMapArgPair :: FQSort -> Map Name Name -> SortEnv -> Expr -> Maybe (FQPred, FQPred)
pureMapArgPair es env se e
  | isChain e, all callFreeOp (operands e) = mapPairTermsBWith es env se e
  | otherwise = Nothing
  where
    isChain x = case x of
      BCall BMapPut [mE, _, _] -> isChain mE || isVar mE
      BCall BMapEmpty []       -> True
      _                         -> False
    isVar x = case x of { EVar _ -> True; _ -> False }
    operands x = case x of
      BCall BMapPut [mE, kE, vE] -> kE : vE : operands mE
      _                           -> []
    callFreeOp x = case x of
      EVar v    -> not ("_bv_call_" `T.isPrefixOf` fromMaybe v (Map.lookup v env))
      EApp _ as -> all callFreeOp as
      EPrim _ _ as  -> all callFreeOp as
      ELit _    -> True
      _         -> False

-- | AoC B5 (D13, D14): the element sort a map parameter's @map-empty@ leaf
-- takes (the 'mapPairTermsBWith' seed): Str for a string-valued map.
mapParamElemSort :: Type -> FQSort
mapParamElemSort (TMap _ TString) = FQStr
mapParamElemSort _                = FQInt

-- | An int-in-context scalar term for map-op key/value positions (body
-- channel): int literal, int-sorted in-scope variable, or +/- arithmetic over
-- those. Deliberately narrow — contracted calls are ANF-hoisted into lets
-- before this runs, so a variable is the general case.
scalarIntTerm :: Map Name Name -> SortEnv -> Expr -> Maybe FQPred
scalarIntTerm env se = go
  where
    go (ELit (LitInt n)) = Just (FQLit n)
    go (EVar v) =
      let v' = fromMaybe v (Map.lookup v env)
      in case Map.lookup v' se of
           Just FQInt -> Just (FQVar v')
           _          -> Nothing
    go (BCall b [l, r])
      | b `elem` [BAdd, BSub], Just bop <- lookupArithOp (builtinSpelling b)
      = FQBinArith bop <$> go l <*> go r
    go _ = Nothing

-- | A2.2-string: does this value-array term have a Str element sort — a $val
-- binder declared (Map_t int Str), through any Map_store chain? Recovered from
-- the SortEnv, so the body channel needs no AliasMap. A Map_default-rooted array
-- (map-empty) is int-sorted, so a string put onto an empty map is NOT Str-rooted
-- and correctly falls back (Stage-1 defers string map-empty construction).
strValArrTerm :: SortEnv -> FQPred -> Bool
strValArrTerm se (FQVar n) = case Map.lookup n se of
  Just (FQArr _ FQStr) -> True
  _                    -> False
strValArrTerm se (FQApp "Map_store" (a:_)) = strValArrTerm se a
-- A2.2-string (map-empty lift): a Str-DEFAULTED empty root (the type-directed
-- default is self-identifying) — so a get over an empty-rooted string chain
-- sorts its result var Str.
strValArrTerm _  (FQApp "Map_default" [FQApp n []])
  | "strlit_" `T.isPrefixOf` n = True
strValArrTerm _  _ = False

-- | A2.2-string: the element (range) sort a map-get yields from a value array —
-- Str for a (Map_t int Str) $val, else int. Sorts the fresh map-get result
-- binder to match the Map_select (replacing the FQInt hardwire at the map-get
-- CallVC), so a string-valued get is well-sorted end to end.
mapSelValSort :: SortEnv -> FQPred -> FQSort
mapSelValSort se vl = if strValArrTerm se vl then FQStr else FQInt

-- | A2.2-string: extract a map-put value as a Str-sorted term — a string literal
-- (interned via 'strlitConst', reflecting exactly as STRLIT does elsewhere) or a
-- Str-carrier param in scope. Used ONLY when the target value array is Str
-- ('strValArrTerm'), so an int-element array put is unaffected and a string put
-- onto a map-empty (int default) is rejected → fallback.
strValTerm :: Map Name Name -> SortEnv -> Expr -> Maybe FQPred
strValTerm env se e = case e of
  ELit (LitString s) -> Just (FQApp (strlitConst s) [])
  EVar v -> let v' = fromMaybe v (Map.lookup v env)
            in case Map.lookup v' se of
                 Just FQStr -> Just (FQVar v')
                 _          -> Nothing
  _ -> Nothing

-- | A2.2-string (keys): a SELF-SORTING map key term — int-in-context
-- ('scalarIntTerm': literal / int var / +,- arith) or a Str term (strlit
-- literal / Str-carrier var). The key term itself is unambiguous (an int var
-- key on a string-keyed map is a prior type error), and the array theory is
-- polymorphic in the key sort, so no key-sort threading is needed — the
-- Map_select/Map_store application unifies against the \$has/\$val binder sorts.
mapKeyTerm :: Map Name Name -> SortEnv -> Expr -> Maybe FQPred
mapKeyTerm env se kE = case scalarIntTerm env se kE of
  Just k  -> Just k
  Nothing -> strValTerm env se kE

-- | LEVER-A2.1: one peeled step of a straight-line map-returning body chain.
data MapRetStep
  = MRGet Name FQPred FQPred FQSort  -- ^ bound var, presence pred (PROVE), value select (pin), value sort (A2.2-string: Str for a string-map read, else int)
  | MRDef Name FQPred                 -- ^ bound var, defining scalar term (pin)
  | MRCall Name Name (Maybe FQPred) (Maybe FQPred) FQSort [Expr]
    -- ^ AoC B5 (MAP-PUT-LET-1, D13 (b)): bound var, contracted callee, its
    --   substituted pre (PROVE on the chain's path), its substituted post
    --   (ASSUMED from this step on, over the bound var's fresh components),
    --   the callee's map-return marker sort, and the surface arguments.

-- | F-011.3: a guarded tree of map-return leaves. A 'Leaf' carries the
-- straight-line steps peeled on its path (each 'MRGet' its presence obligation
-- and pin, each 'MRDef' its scalar pin) plus the terminal component pair; a
-- 'Branch' carries the reflected guard and its two arms. Reflecting an @if@
-- through the array-valued result is sound and stays in QF_AUFLIA (same
-- fragment as the straight-line map path): each leaf becomes one component-pin
-- constraint with the path guard conjoined onto its LHS and the arm tag taken
-- from provenance (§6.1 exact-reflection; a branch-free body is a single Leaf,
-- byte-identical to the pre-F-011.3 straight-line emission).
data MapRetTree
  = Leaf [MapRetStep] (FQPred, FQPred)
  | Branch FQPred MapRetTree MapRetTree

-- | LEVER-A2.1 (read-modify-write class): peel a straight-line, ANF'd,
-- let-expanded map-returning body — a spine of lets whose RHSs are map-gets
-- or scalar int terms, terminating in a pure map term. Each map-get step
-- carries its presence obligation and exact pin; each scalar step its
-- defining pin. Anything else — branches, contracted calls, shadowing a name
-- already in the SortEnv, non-scalar lets — is Nothing → the whole body falls
-- back (§6.1: never a partial reflection).
-- A2.2-string (map-empty lift): the chain takes the RETURN type's element sort,
-- passed to the terminal translation — a bare `(map-empty)` (or an empty-rooted
-- put chain whose value doesn't reveal the sort) on a string-map return then
-- emits the Str-defaulted value array (the hz1 elaborator-crash fix).
mapRetChain :: FQSort -> SortEnv -> Expr -> Maybe MapRetTree
mapRetChain esRet se = mapRetChainC Map.empty Set.empty Set.empty esRet se . resolveApplied

-- | AoC B5 (MAP-PUT-LET-1, D13 (b)): 'mapRetChain' with the contract env. A
-- @let@ whose right side calls a contracted callee returning an
-- array-encodable map is one step ('MRCall'): the callee's pre is proved on
-- the chain's path, and its post is assumed over fresh components bound to
-- the let binder, from that step on. Arguments are int or string scalar
-- terms, or a map as its component pair (a split variable or a pure map
-- term). Refused, so the whole body falls back: a callee in the @blocked@ set
-- (the function's own cycle: this path emits no descent), a function-typed or
-- other parameter, a pre or post that does not translate or names a callee
-- symbol with no caller-side term, or one with a datatype term.
mapRetChainC :: ContractEnv -> Set.Set Name -> Set.Set Name -> FQSort -> SortEnv -> Expr -> Maybe MapRetTree
mapRetChainC cenv proved blocked esRet se0 = go se0
  where
    go se (ELet [(PVar v, _, rhs0)] body)
      | Map.member v se = Nothing            -- shadowing → fall back whole
      | EApp f argEs <- rhs0
      , Just (ps, ct, Just rt) <- Map.lookup f cenv = do
          guardM (f `Set.notMember` blocked && syntEncodableMapTy rt
                  && length ps == length argEs
                  && Map.notMember (v <> "$has") se && Map.notMember (v <> "$val") se)
          -- B5-ADV-RESIDUE-1 item 3 (aoc-sound1 D5): a callee pre or post that
          -- reads a map[_, bool] value as a bool would translate to an
          -- ill-sorted int Map_select (a solver error); refuse the step so the
          -- body falls back.
          guardM (not (boolMapClauseUnsafeR Map.empty ps (Just rt) (contractPre ct))
                  && not (boolMapClauseUnsafeR Map.empty ps (Just rt) (contractPost ct)))
          argSubs <- mapM (callArg se) (zip ps argEs)
          let subst    = Map.fromList (concat argSubs)
              ms       = syntMapRetSort rt
              resSubst = Map.fromList [ ("result$has", FQVar (v <> "$has"))
                                      , ("result$val", FQVar (v <> "$val")) ]
              ok keys p = not (predHasDataTerm p)
                          && all (`Map.member` keys) (predVars p)
          mPre <- case contractPre ct of
            Nothing -> Just Nothing
            Just pe -> do
              p <- exprToPredR pe
              guardM (ok subst p)
              Just (Just (applySubst subst p))
          mPost <- case contractPost ct of
            Nothing -> Just Nothing
            Just pe -> do
              p <- assumedPostWDR (f `Set.member` proved) pe
              let postKeys = Map.union resSubst subst
              guardM (ok postKeys p)
              Just (Just (applySubst postKeys p))
          let se' = Map.insert (v <> "$has") (markerHasSort ms)
                      (Map.insert (v <> "$val") (markerValSort ms) se)
          sub <- go se' body
          pure (prependStep (MRCall v f mPre mPost ms argEs) sub)
      | otherwise =
          case rhs0 of
            BCall BMapGet [mE, kE] -> do
              (h, vl) <- mapPairTermsB Map.empty se mE
              k <- mapKeyTerm Map.empty se kE
              -- A2.2-string: the bound var carries the value array's element
              -- sort (Str for a string-map read), so a later step can use it as
              -- a put VALUE (strValTerm's se lookup) and the binder is well-
              -- sorted against the Str Map_select pin.
              -- CLAUSE-WELLDEF-1: the presence step reads the one table.
              let pres  = partialPre (PMapGet h k)
                  sel   = FQApp "Map_select" [vl, k]
                  vSort = mapSelValSort se vl
              sub <- go (Map.insert v vSort se) body
              pure (prependStep (MRGet v pres sel vSort) sub)
            rhs -> do
              t <- scalarIntTerm Map.empty se rhs
              sub <- go (Map.insert v FQInt se) body
              pure (prependStep (MRDef v t) sub)
    -- F-011.3: reflect an `if` through the array-valued result. The body is
    -- ANF'd before this runs, so a guard's `map-get` operands are hoisted to
    -- seeded lets ahead of the branch — the guard is var-operand, so the
    -- existing var-operand classifier ('guardToPredM'/'classifyGuardM', whose
    -- State counter is inert for guards) suffices. An un-reflectable guard, or
    -- an un-reflectable arm, → Nothing → whole-body fallback (§6.1: never a
    -- partial reflection). Terminal arms accept a param-map root and a pure
    -- map-put/map-empty chain (both exact reflections via 'mapPairTermsBWith').
    go se (EIf c t e) = do
      g  <- evalState (guardToPredM Map.empty se c) 0
      tt <- go se t
      et <- go se e
      pure (Branch g tt et)
    go se (ELet (b:bs@(_:_)) body) = go se (ELet [b] (ELet bs body))
    go se (ELet [] body)     = go se body
    -- LET-PAT-HANG-1: a pattern 'lowerPatternLets' kept. Not translated.
    go _  (ELet [_] _)       = Nothing
    go se e                  = Leaf [] <$> mapPairTermsBWith esRet Map.empty se e
    guardM b = if b then Just () else Nothing
    -- AoC B5 (D13 (b)): one argument of a call step, as the substitution
    -- entries of its callee parameter.
    callArg se ((p, t), a)
      | syntEncodableMapTy t = do
          (h, vl) <- case a of
            EVar _ -> mapPairTermsB Map.empty se a
            _      -> pureMapArgPair (mapParamElemSort t) Map.empty se a
          Just [ (p <> "$has", h), (p <> "$val", vl) ]
      | otherwise = case t of
          TInt    -> (\x -> [(p, x)]) <$> scalarIntTerm Map.empty se a
          TString -> (\x -> [(p, x)]) <$> strValTerm Map.empty se a
          _       -> Nothing
    -- Push a peeled step down to every leaf it dominates (shared lets ahead of a
    -- branch land in both arms; each leaf then emits its own binder — safe, the
    -- generic per-path emission duplicates path binders the same way).
    prependStep :: MapRetStep -> MapRetTree -> MapRetTree
    prependStep st (Leaf steps term) = Leaf (st : steps) term
    prependStep st (Branch g l r)    = Branch g (prependStep st l) (prependStep st r)

-- | F-011.3: flatten a 'MapRetTree' to one entry per leaf —
-- @(path steps, accumulated guard predicates, terminal component pair,
-- outermost-branch provenance)@. Guards accumulate top-down (@¬g@ on the else
-- arm); provenance is the OUTERMOST branch side (@Nothing@ for a branch-free
-- tree), mirroring 'pathBranchSides' so a refuted arm localizes structurally
-- (@body-post-then@/@body-post-else@) rather than by a path-index midpoint.
flattenMapRetTree :: MapRetTree -> [([MapRetStep], [FQPred], (FQPred, FQPred), Maybe Bool)]
flattenMapRetTree = go [] Nothing
  where
    go accG prov (Leaf steps term) = [(steps, accG, term, prov)]
    go accG prov (Branch g l r)    =
         go (accG ++ [g])       (setProv True  prov) l
      ++ go (accG ++ [FQNot g]) (setProv False prov) r
    setProv side Nothing = Just side
    setProv _    p       = p

-- | LET-PAT-HANG-1: rewrite each pair pattern of a @let@ to projections, before
-- any pass that reads a @let@ one variable at a time. The binding
-- @[(pair p q) e]@ becomes @[t e] [p (first t)] [q (second t)]@, recursively,
-- and @[_ e]@ becomes @[t e]@. @t@ is a fresh name in the reserved @_bv_@ space
-- (BV-NAME-RESERVE-1: no user binder has that spelling), numbered in traversal
-- order, so @e@ is evaluated and its obligations are owed once, and no binder
-- of the pattern can capture a name in @e@. The new bindings stay in the same
-- @let@, which is sequential, so every scope is unchanged.
--
-- A pattern that can fail to match (a constructor or a literal anywhere in it)
-- is kept whole, and so is one that binds a name twice ('projectablePattern').
-- The translators refuse a kept pattern. A body with nothing to rewrite is
-- returned unchanged.
lowerPatternLets :: Expr -> Expr
lowerPatternLets e0 = evalState (go e0) (0 :: Int)
  where
    go :: Expr -> State Int Expr
    go e = case e of
      ELet bs b    -> ELet . concat <$> mapM bind bs <*> go b
      EApp f as    -> EApp f <$> mapM go as
      EPrim p s as -> EPrim p s <$> mapM go as
      EIf c t f    -> EIf <$> go c <*> go t <*> go f
      EMatch s as  -> EMatch <$> go s <*> mapM (\(p, b) -> (,) p <$> go b) as
      EPair a b    -> EPair <$> go a <*> go b
      EAwait a     -> EAwait <$> go a
      ELambda ps b -> ELambda ps <$> go b
      EDo steps    -> EDo <$> mapM (\(DoStep n x d) -> (\x' -> DoStep n x' d) <$> go x) steps
      ELit _       -> pure e
      EVar _       -> pure e
      EHole _      -> pure e
    bind (p, mt, rhs) = do
      rhs' <- go rhs
      if projectablePattern p then project p mt rhs' else pure [(p, mt, rhs')]
    project p mt rhs = case p of
      PConstructor "pair" [a, b] -> do  -- spelling-ok: a pattern constructor, not a call
        t  <- fresh
        as <- project a Nothing (BCall BFirst [EVar t])
        bs <- project b Nothing (BCall BSecond [EVar t])
        pure ((PVar t, mt, rhs) : as ++ bs)
      PWildcard -> (\t -> [(PVar t, mt, rhs)]) <$> fresh
      _         -> pure [(p, mt, rhs)]
    fresh = do { n <- get; put (n + 1); pure (T.snoc (patTmpPrefix <> T.pack (show n)) '_') }

-- | LET-PAT-HANG-1: the names 'lowerPatternLets' gives the values it splits,
-- @_bv_pat_<n>_@. The last underscore keeps them apart from 'freshName', which
-- calls a user's own @pat@ @_bv_pat_<n>@ (as for 'resTmpPrefix').
patTmpPrefix :: Text
patTmpPrefix = "_bv_pat_"

-- | LET-PAT-HANG-1: a pattern built only from pairs, variables and @_@, each
-- variable once. It always matches, so it is a list of projections.
projectablePattern :: Pattern -> Bool
projectablePattern p0 = maybe False distinct (names p0)
  where
    names p = case p of
      PVar x                     -> Just [x]
      PWildcard                  -> Just []
      PConstructor "pair" [a, b] -> (++) <$> names a <*> names b  -- spelling-ok: a pattern constructor, not a call
      _                          -> Nothing
    distinct xs = length xs == Set.size (Set.fromList xs)

-- | LET-PAT-HANG-1: a @let@ binding whose pattern 'lowerPatternLets' keeps.
keptPattern :: (Pattern, Maybe Type, Expr) -> Bool
keptPattern (p, _, _) = not (projectablePattern p)

-- | SCRUT-RESULT-LET-1: resolve a @match@ on a value that is known to be @ok@
-- or @err@. Runs after 'lowerPatternLets' and before 'expandMapLets'.
--
-- @(let [[r (ok e)]] B)@ becomes @(let [[t e] [r (ok t)]] B)@ with a fresh @t@
-- ('resTmpPrefix'). In @B@, where @r@ is not rebound,
-- @(match r ((Success a) S) ((Error x) T))@ becomes @(let [[a t]] S)@, and
-- @err@ is the mirror. An alias @[q r]@ is followed, and so is a payload that is
-- itself an @ok@ or @err@. A direct @(match (ok e) ..)@ is the same without @r@.
--
-- Sound because the language is strict and pure: the arm that is not taken never
-- runs, and @e@ is still bound once, where @ok@ was, so its obligations are owed
-- once and no later binder can capture a name in it (BV-NAME-RESERVE-1: no user
-- binder has the spelling of @t@).
--
-- A binding of @r@ or of a variable or a literal is dropped when nothing reads
-- it. It owes nothing, and an alias of a Result parameter has no sort to bind.
--
-- A match is left as it is when it is not the two-arm form with both payloads
-- named ('classifyResultArms'), and when the arm that is not taken holds a hole:
-- a body with a hole is a scaffold, and it must not count as proved. A body with
-- no @ok@ or @err@ is returned unchanged.
resolveKnownResult :: Expr -> Expr
resolveKnownResult e0
  | buildsResult e0 = evalState (go Map.empty e0) (0 :: Int)
  | otherwise       = e0
  where
    -- known: a name in scope -> @(Just side, t)@ when it holds @(side t)@, or
    -- @(Nothing, t)@ when it is the payload @t@ itself. @t@ is a 'resTmpPrefix'
    -- name, bound once, so an entry is right wherever its key is in scope.
    go :: Map Name (Maybe Builtin, Name) -> Expr -> State Int Expr
    go known e = case e of
      ELet bs b     -> do
        (known', bss) <- binds known bs
        mkLet (concat bss) <$> go known' b
      EMatch s arms -> do
        s0 <- go known s
        -- A payload is matched under its own name, which the env alias of
        -- 'bodyToPredM' takes to the value.
        let s' = case s0 of
              EVar r | Just (Nothing, t) <- Map.lookup r known -> EVar t
              _                                                -> s0
            isKnown = case s' of
              EVar r         -> Map.member r known
              BCall side [_] -> side `elem` [BOk, BErr]
              _              -> False
        case classifyResultArms arms of
          -- A first arm that is a variable always runs: it is @(let [[w s]] b)@.
          _ | (w@(PVar _), b) : rest <- arms, isKnown, not (any (hasHole . snd) rest) -> do
                (known', bs) <- bind known False (w, Nothing, s')
                mkLet bs <$> go known' b
          Just (sv, sB, ev, eB) -> case s' of
            EVar r | Just (Just side, t) <- Map.lookup r known
                   , (v, b, dead) <- takeArm side (sv, sB) (ev, eB), not (hasHole dead) ->
              arm known [] v t b
            BCall side [p] | side `elem` [BOk, BErr]
                           , (v, b, dead) <- takeArm side (sv, sB) (ev, eB), not (hasHole dead) -> do
              t <- fresh
              (known', pre) <- bind known True (PVar t, Nothing, p)
              arm known' pre v t b
            _ -> EMatch s' <$> mapM (goArm known) arms
          Nothing -> EMatch s' <$> mapM (goArm known) arms
      EApp f as     -> EApp f <$> mapM (go known) as
      EPrim p s as  -> EPrim p s <$> mapM (go known) as
      EIf c t f     -> EIf <$> go known c <*> go known t <*> go known f
      EPair a b     -> EPair <$> go known a <*> go known b
      EAwait a      -> EAwait <$> go known a
      ELambda ps b  -> ELambda ps <$> go (foldr (Map.delete . fst) known ps) b
      EDo steps     ->
        let known' = foldr Map.delete known (mapMaybe dsName steps)
        in EDo <$> mapM (\(DoStep n x d) -> (\x' -> DoStep n x' d) <$> go known' x) steps
      ELit _        -> pure e
      EVar _        -> pure e
      EHole _       -> pure e
    goArm known (p, b) = (,) p <$> go (without p known) b
    without p known = Map.withoutKeys known (exprBinders (EMatch (ELit LitUnit) [(p, ELit LitUnit)]))
    -- (payload binder, the arm that runs, the arm that does not)
    takeArm side (sv, sB) (ev, eB)
      | side == BOk = (sv, sB, eB)
      | otherwise   = (ev, eB, sB)
    arm known pre v t b = do
      (known', bs) <- bind known True (PVar v, Nothing, EVar t)
      mkLet (pre ++ bs) <$> go known' b
    binds known []                    = pure (known, [])
    binds known ((p, mt, rhs) : rest) = do
      rhs'          <- go known rhs
      (known', bs)  <- bind known False (p, mt, rhs')
      (known'', bss) <- binds known' rest
      pure (known'', bs : bss)
    -- One binding whose right side is already resolved. Each result is paired
    -- with: may it be dropped when nothing reads it? @ours@: this pass made the
    -- binding, of a payload or of an arm's binder.
    --
    -- A resolved match can leave a @let@ on the right side, which the translator
    -- does not take there: @[p (let [[y e]] b)]@ becomes @[y' e] [p b']@ with a
    -- fresh @y'@. The order of evaluation is the same, and no later binder or
    -- read can meet @y'@. Not done when a read of @y@ cannot be renamed.
    bind known ours (p, mt, ELet ((PVar y, yt, e) : rest) b) = do
      y' <- if any (`T.isPrefixOf` y) [resTmpPrefix, patTmpPrefix] then pure y else fresh
      let inner = if null rest then b else ELet rest b
          inner' = if y' == y then inner else substVar y (EVar y') inner
      if y' /= y && readsVar y inner'
        then pure (without p known, [(False, (p, mt, ELet ((PVar y, yt, e) : rest) b))])
        else do
          (_, bs)       <- bind Map.empty False (PVar y', yt, e)
          (known', bs') <- bind known ours (p, mt, inner')
          pure (known', bs ++ bs')
    bind known ours (p, mt, rhs) = case (p, rhs) of
      (PVar x, BCall side [e]) | side `elem` [BOk, BErr] -> do
        t <- fresh
        (known', bs) <- bind known True (PVar t, Nothing, e)
        pure (Map.insert x (Just side, t) known', bs ++ [(True, (p, mt, prim side [EVar t]))])
      (PVar x, EVar r) | Just k@(side, t) <- Map.lookup r known ->
        pure (Map.insert x k known, [(True, (p, mt, maybe (EVar t) (const rhs) side))])
      (PVar x, _) | ours ->
        pure (Map.insert x (Nothing, x) known, [(atom rhs, (p, mt, rhs))])
      _ -> pure (without p known, [(atom rhs, (p, mt, rhs))])
    atom (EVar _) = True
    atom (ELit _) = True
    atom _        = False
    mkLet bs b = case foldr keep ([], b) bs of
      ([], b')  -> b'
      (bs', b') -> ELet bs' b'
    keep (droppable, bd@(p, _, _)) (rest, b)
      | droppable, PVar x <- p, not (readsVar x (ELet rest b)) = (rest, b)
      | otherwise                                             = (bd : rest, b)
    fresh = do { n <- get; put (n + 1); pure (T.snoc (resTmpPrefix <> T.pack (show n)) '_') }

-- | SCRUT-RESULT-LET-1: the names 'resolveKnownResult' gives payloads,
-- @_bv_res_<n>_@. The last underscore keeps them apart from 'freshName', which
-- calls a user's own @res@ @_bv_res_<n>@: a name that is both a source name and
-- a solver name makes a match lose the link to its scrutinee.
resTmpPrefix :: Text
resTmpPrefix = "_bv_res_"

-- | SCRUT-RESULT-LET-1: a body as 'bodyToPredM' reads it, for the scans that
-- look for a parameter by its source name. 'resolveKnownResult' runs, and then
-- each name-to-name binding it made is replaced by the name it stands for, as
-- the renaming env does in the translator. A binder that would capture such a
-- name is renamed, so a match on a shadow is never counted for the parameter.
-- For scans only: the result is not translated.
resolvedForScan :: Expr -> Expr
resolvedForScan = resolvedScanWith id

-- | SCRUT-RESULT-LET-1: 'resolvedForScan', but a name that is read as the
-- payload of a resolved @ok@ or @err@ carries 'viaMark'.
resolvedViaScan :: Expr -> Expr
resolvedViaScan = resolvedScanWith (\n -> if viaMark `T.isPrefixOf` n then n else viaMark <> n)

-- | SCRUT-RESULT-LET-1: BV-NAME-RESERVE-1 keeps it out of every source binder.
viaMark :: Text
viaMark = "_bv_via_"

resolvedScanWith :: (Name -> Name) -> Expr -> Expr
resolvedScanWith payload e0
  | buildsResult e0 = go Map.empty (resolveKnownResult (lowerPatternLets e0))
  | otherwise       = e0
  where
    look env v = Map.findWithDefault v v env
    go env e = case e of
      EVar v        -> EVar (look env v)
      ELet bs b     -> goLet env [] bs b
      EMatch s arms -> EMatch (go env s)
                         [ (p', go env' b) | (p, b) <- arms, let (env', p') = enter env p ]
      EApp f as     -> EApp (look env f) (map (go env) as)
      EPrim p s as  -> EPrim p s (map (go env) as)
      EIf c t f     -> EIf (go env c) (go env t) (go env f)
      EPair a b     -> EPair (go env a) (go env b)
      EAwait a      -> EAwait (go env a)
      ELambda ps b  ->
        let env' = foldl (\m (x, _) -> fst (name m x)) env ps
        in ELambda [ (look env' x, t) | (x, t) <- ps ] (go env' b)
      EDo steps     -> EDo (goSteps env steps)
      ELit _        -> e
      EHole _       -> e
    goLet env acc [] b = case acc of
      [] -> go env b
      _  -> ELet (reverse acc) (go env b)
    goLet env acc ((p, mt, rhs) : bs) b = case (p, rhs) of
      (PVar v, EVar c) | any (resTmpPrefix `T.isPrefixOf`) [v, c] ->
        goLet (Map.insert v (payload (look env c)) env) acc bs b
      _ -> let (env', p') = enter env p
           in goLet env' ((p', mt, go env rhs) : acc) bs b
    goSteps _ [] = []
    goSteps env (DoStep n x d : ss) =
      let (env', n') = maybe (env, Nothing) (fmap Just . name env) n
      in DoStep n' (go env x) d : goSteps env' ss
    enter env p = case p of
      PVar x            -> PVar <$> name env x
      PConstructor c ps -> let (env', rev) = foldl (\(m, acc) q -> (: acc) <$> enter m q) (env, []) ps
                           in (env', PConstructor c (reverse rev))
      _                 -> (env, p)
    name env x
      | x `elem` Map.elems env || (viaMark <> x) `elem` Map.elems env = let x' = "_bv_shadow_" <> x in (Map.insert x x' env, x')
      | otherwise              = (Map.delete x env, x)

-- | SCRUT-RESULT-LET-1: does the expression build an @ok@ or @err@ anywhere?
buildsResult :: Expr -> Bool
buildsResult e = case e of
  BCall b [_] | b `elem` [BOk, BErr] -> True
  _                                  -> any buildsResult (subExprs e)

-- | SCRUT-RESULT-LET-1: does the expression read the variable @x@ of the scope
-- around it? A read under a binder of the same name does not count. An
-- application head counts, and so does every mention in a @do@ block.
readsVar :: Name -> Expr -> Bool
readsVar x = go
  where
    go e = case e of
      EVar v               -> v == x
      EApp f as            -> f == x || any go as
      ELet [] b            -> go b
      ELet ((p, _, r) : bs) b -> go r || (not (binds p) && go (ELet bs b))
      EMatch s arms        -> go s || any (\(p, b) -> not (binds p) && go b) arms
      ELambda ps b         -> x `notElem` map fst ps && go b
      _                    -> any go (subExprs e)
    binds p = case p of
      PVar v            -> v == x
      PConstructor _ ps -> any binds ps
      _                 -> False

-- | LEVER-A2 (§5.1, the pipeline shape): substitute PURE map-typed
-- let-bindings into their bodies BEFORE ANF/translation, reducing the
-- let-bound pipeline `(let [(m2 (map-put m k v))] (map-get m2 k))` to the
-- composite form the reflection cases handle. Substitution is §6.1-exact: the
-- ops are pure functional updates, so duplication preserves meaning. Guarded:
-- only RHSs whose head chain is map-put/map-empty and which mention NO
-- contracted-callee name are expanded (a call inside a duplicated RHS would
-- duplicate its call obligations); anything else stays a normal let (and the
-- enclosing map op then falls back — sound). Shadowing respected: substitution
-- stops where the name is rebound.
--
-- MAP-LET-CAPTURE-1: a term that names a variable which the body binds again (a
-- @let@, a pattern, a @match@ arm or a lambda parameter) is not expanded either.
-- The substitution would carry the outer variable under the inner binder of the
-- same name, and the term would read the wrong value: a false proof. A binder of
-- @v@ itself is no danger, because 'substVar' stops there; so the pipeline that
-- reuses one name, @(let [(m (map-put m 1 2)) (m (map-put m 3 4))] ..)@, still
-- expands.
expandMapLets :: Set.Set Name -> Expr -> Expr
expandMapLets callNames e0
  -- Byte-inertness: a map-op-free body returns the ORIGINAL expression object
  -- untouched. `go` rebuilds the tree (and desugars multi-binding lets), which
  -- is translation-equivalent but shifts ANF fresh-variable numbering — a
  -- .fq-text diff the F7 sweep rightly rejects for the pre-existing corpus.
  | not (exprMentionsMapOp e0) = e0
  | otherwise                  = go e0
  where
    go :: Expr -> Expr
    go (ELet [(PVar v, mt, rhs)] body)
      | isPureMapTerm rhs'
      , not (any (`exprMentionsVar` rhs') (Set.delete v (exprBinders body)))
                           = go (substVar v rhs' body)
      | otherwise          = ELet [(PVar v, mt, rhs')] (go body)
      where rhs' = go rhs
    go (ELet (b:bs@(_:_)) body) = go (ELet [b] (ELet bs body))
    go (ELet [] body)     = go body
    -- LET-PAT-HANG-1: a pattern 'lowerPatternLets' kept stays as it is.
    go (ELet [(p, mt, rhs)] body) = ELet [(p, mt, go rhs)] (go body)
    -- F-011.3 (if-floating): push a single `if` out of a strict, pure, callFree
    -- argument of map-put/bytes-set/+/-, reducing the conditional-stored-value
    -- case to the map-valued-if case before mapRetChain runs. §6.1-exact: these
    -- ops are strict and pure in every argument, so
    -- `(f … (if c a b) …)` ≡ `(if c (f … a …) (f … b …))`; the existing callFree
    -- guard (over ALL args, so the duplicated operands carry no contracted call)
    -- prevents duplicating a call's obligations. One `if` per rewrite; the outer
    -- `go`/recursion floats any remaining ones. Byte-inert for map-op-free bodies
    -- (the enclosing gate returns them untouched before `go` ever runs).
    go (EPrim p s@(PrimSrc FormApp _) args)
      | PSource b <- p, b `elem` [BMapPut, BBytesSet, BAdd, BSub]
      , all callFree args
      , (pre, EIf c t e : post) <- break isIfE args
      = go (EIf c (EPrim p s (pre ++ t : post)) (EPrim p s (pre ++ e : post)))
    go (EApp f args)      = EApp f (map go args)
    go (EPrim p s args)   = EPrim p s (map go args)
    go (EIf c t e)        = EIf (go c) (go t) (go e)
    go (EMatch s as)      = EMatch (go s) [ (p, go b) | (p, b) <- as ]
    go (ELambda ps b)     = ELambda ps (go b)
    go (EPair a b)        = EPair (go a) (go b)
    go (EAwait e)         = EAwait (go e)
    go e                  = e
    isPureMapTerm (BCall BMapPut [mE, kE, vE]) =
      (isPureMapTerm mE || isVarE mE) && callFree kE && callFree vE && callFree mE
    isPureMapTerm (BCall BMapEmpty []) = True
    isPureMapTerm _ = False
    isVarE (EVar _) = True
    isVarE _        = False
    isIfE (EIf{}) = True
    isIfE _       = False
    callFree = not . mentionsCallName
    mentionsCallName (EApp f args) = f `Set.member` callNames || any mentionsCallName args
    mentionsCallName (EPrim _ _ args)  = any mentionsCallName args
    mentionsCallName (EIf c t e)   = any mentionsCallName [c, t, e]
    mentionsCallName (ELet bs b)   = any (\(_, _, r) -> mentionsCallName r) bs || mentionsCallName b
    mentionsCallName (EMatch s as) = mentionsCallName s || any (mentionsCallName . snd) as
    mentionsCallName (EPair a b)   = mentionsCallName a || mentionsCallName b
    mentionsCallName (EAwait e)    = mentionsCallName e
    mentionsCallName _             = False
-- | Substitution that stops where @v@ is rebound. The caller makes sure that no
-- binder can capture a name of @r@.
substVar :: Name -> Expr -> Expr -> Expr
substVar v r = sub
  where
    sub e@(EVar x) | x == v = r
                   | otherwise = e
    sub (EApp f args) = EApp f (map sub args)
    sub (EPrim p s args) = EPrim p s (map sub args)
    sub (EIf c t e)   = EIf (sub c) (sub t) (sub e)
    sub el@(ELet [(PVar x, mt, rhs)] body)
      | x == v    = ELet [(PVar x, mt, sub rhs)] body   -- v rebound: RHS still sees outer v
      | otherwise = ELet [(PVar x, mt, sub rhs)] (sub body)
    sub (ELet (b:bs@(_:_)) body) = sub (ELet [b] (ELet bs body))
    sub (ELet [] body) = sub body
    -- LET-PAT-HANG-1: a kept pattern; v rebound by it stops the body.
    sub (ELet [(p, mt, rhs)] body) =
      ELet [(p, mt, sub rhs)] (if v `Set.member` patVars p then body else sub body)
    sub (EMatch s as) = EMatch (sub s)
      [ (p, if v `Set.member` patVars p then b else sub b) | (p, b) <- as ]
    sub (ELambda ps b)
      | v `elem` map fst ps = ELambda ps b
      | otherwise           = ELambda ps (sub b)
    sub (EPair a b) = EPair (sub a) (sub b)
    sub (EAwait e)  = EAwait (sub e)
    sub e = e
    patVars (PVar x)            = Set.singleton x
    patVars (PConstructor _ ps) = Set.unions (map patVars ps)
    patVars _                   = Set.empty

-- | LEVER-A1: does a contract clause apply a bytes op to @result@? Used by the
-- call-site post-assumption guard (an ill-sorted reflected term over an
-- int-sorted result var would crash the solver rather than fall back).
bytesOpOnResult :: Maybe Expr -> Bool
bytesOpOnResult Nothing   = False
bytesOpOnResult (Just e0) = go e0
  where
    go (BNamed f args)
      | f `elem` bytesOpNames = any (exprMentionsVar "result") args || any go args
    go (EApp _ args)     = any go args
    go (EPrim _ _ args)  = any go args
    go (EIf c t e)   = go c || go t || go e
    go (ELet bs b)   = any (\(_, _, r) -> go r) bs || go b
    go (EMatch s as) = go s || any (go . snd) as
    go _             = False

-- | PAIR-RET: does the module use pairs anywhere a Pair2 sort/term would be emitted?
-- Checks each def-form's signature for a (transitive) pair type AND walks its contract
-- and body for `EPair` / `(first _)` / `(second _)`. The body walk catches a pair that
-- is constructed-and-consumed entirely inside a body (int signature, no surface pair) —
-- which would otherwise emit `pair2`/`pair2_*` terms against an undeclared sort.
moduleUsesPairs :: AliasMap -> [Statement] -> Bool
moduleUsesPairs am = any stmtUsesPairs
  where
    stmtUsesPairs s = case sigOf s of
      Nothing -> False
      Just (params, mRet, contract, mBody) ->
           any (typeHasPair . snd) params
        || maybe False typeHasPair mRet
        || any exprUsesPair ([ p | Just p <- [contractPre contract] ]
                          ++ [ p | Just p <- [contractPost contract] ])
        || maybe False exprUsesPair mBody
    sigOf s = case s of
      SDefLogic _ p r c b     -> Just (p, r, c, Just b)
      SDef _ p r c b          -> Just (p, r, c, Just b)
      SDefShell _ p r c b _ _     -> Just (p, r, c, Just b)
      SDefInvariant _ p r c b -> Just (p, r, c, Just b)
      SLetrec _ p r c _ b     -> Just (p, r, c, Just b)
      _                       -> Nothing
    typeHasPair t = case resolveAliasTy am t of
      TPair{}     -> True
      TList t'    -> typeHasPair t'
      TResult a b -> typeHasPair a || typeHasPair b
      TPromise t' -> typeHasPair t'
      _           -> False
    exprUsesPair = go
      where
        go (EPair _ _)            = True
        go (BCall b _) | b `elem` [BFirst, BSecond] = True
        go (EApp _ args)          = any go args
        go (EPrim _ _ args)       = any go args
        go (EIf c t e)            = go c || go t || go e
        -- LET-PAT-HANG-1: 'lowerPatternLets' turns a pair pattern into projections.
        go (ELet bs body)         = any (\(p, _, rhs) -> isPairPat p || go rhs) bs || go body
        go (EMatch scr arms)      = go scr || any (go . snd) arms
        go (ELambda _ body)       = go body
        go (EDo steps)            = any (\(DoStep _ e _) -> go e) steps
        go (EAwait e)             = go e
        go _                      = False
        isPairPat (PConstructor "pair" _) = True  -- spelling-ok: a pattern constructor, not a call
        isPairPat _                       = False

-- | COMP-4-RESULT: does the module CONSTRUCT a Result (so a Result FQData term/sort is
-- emitted)? True for a `-> Result` return (its binder gets the FQData sort) or a body/
-- contract that applies `ok`/`err`. False for an eliminate-only module (Result param,
-- scalar return — opaque skolem path), keeping its .fq byte-identical. Match PATTERNS
-- `(ok x)` are not walked (only arm bodies), so `settle`-shaped elimination is excluded.
moduleConstructsResult :: AliasMap -> [Statement] -> Bool
moduleConstructsResult am = any stmtConstructs
  where
    stmtConstructs s = case sigOf s of
      Nothing -> False
      Just (params, mRet, contract, mBody) ->
           maybe False isResult mRet
        || any exprConstructs clauses
        || maybe False exprConstructs mBody
        -- SUM-VALUE-1 / MATCH-POST-1: a Result VALUE is sorted too when a Result
        -- param gets a value binder (named by a clause, returned as a leaf, or
        -- passed straight to a call) or a clause tests one (`is-ok`, a
        -- Success/Error match). An eliminate-only module still emits nothing.
        || any (\(n, t) -> isResult t && valued n mBody) params
        || any resultTest clauses
        where
          clauses = [ p | Just p <- [contractPre contract, contractPost contract] ]
          valued n mb = any (exprMentionsVar n) clauses
                     || n `Set.member` maybe Set.empty (\b -> tailVars b `Set.union` directArgVars b) mb
    directArgVars e = case e of
      EApp _ as     -> appArgs as
      EPrim _ (PrimSrc FormApp _) as -> appArgs as
      EPrim _ _ as      -> Set.unions (map directArgVars as)
      EIf a b c     -> Set.unions (map directArgVars [a, b, c])
      ELet bs b     -> Set.unions (directArgVars b : [ directArgVars r | (_, _, r) <- bs ])
      EMatch x arms -> Set.unions (directArgVars x : map (directArgVars . snd) arms)
      EPair a b     -> Set.union (directArgVars a) (directArgVars b)
      _             -> Set.empty
    appArgs as = Set.fromList [ v | EVar v <- as ] `Set.union` Set.unions (map directArgVars as)
    resultTest e = case e of
      BCall BIsOk _ -> True
      EApp _ as      -> any resultTest as
      EPrim _ _ as       -> any resultTest as
      EIf a b c      -> any resultTest [a, b, c]
      EMatch x arms  -> resultTest x || any (resultTest . snd) arms
                        || any (\(pat, _) -> case pat of
                                 PConstructor c _ -> c `elem` ["Success", "Error"]
                                 _                -> False) arms
      _              -> False
    sigOf s = case s of
      SDefLogic _ p r c b     -> Just (p, r, c, Just b)
      SDef _ p r c b          -> Just (p, r, c, Just b)
      SDefShell _ p r c b _ _     -> Just (p, r, c, Just b)
      SDefInvariant _ p r c b -> Just (p, r, c, Just b)
      SLetrec _ p r c _ b     -> Just (p, r, c, Just b)
      _                       -> Nothing
    isResult t = case resolveAliasTy am t of TResult{} -> True; _ -> False
    exprConstructs = go
      where
        go (BCall b _) | b `elem` [BOk, BErr] = True
        go (EApp _ args)     = any go args
        go (EPrim _ _ args)  = any go args
        go (EIf c t e)       = go c || go t || go e
        go (ELet bs body)    = any (\(_, _, rhs) -> go rhs) bs || go body
        go (EMatch scr arms) = go scr || any (go . snd) arms
        go (ELambda _ body)  = go body
        go (EDo steps)       = any (\(DoStep _ e _) -> go e) steps
        go (EPair a b)       = go a || go b
        go (EAwait e)        = go e
        go _                 = False

typeToSort :: Type -> FQSort
typeToSort TInt    = FQInt
typeToSort TBool   = FQBool
typeToSort TString = FQStr            -- NIW: opaque carrier for string measures
typeToSort (TList _) = FQList         -- NIW: opaque carrier for list measures
-- JSON-1: without this clause TCustom "Json" falls through to the `_ -> FQInt`
-- default below and a Json binder is declared at sort int. Nothing can exploit
-- that today (the type checker rejects int predicates over Json, and JSON-NOEQ
-- rejects equality), but a binder whose declared sort disagrees with its type is
-- a trap for the next arm that reflects a json-* name.
typeToSort (TCustom "Json") = FQJson
-- FLOAT-LIT-1 (D3): float lowered to FQInt through the default below. The
-- fallback firewall kept that from mattering (no float binder is declared and
-- a used float payload falls back), but the declared sort disagreed with the
-- type, the trap JSON-1 names above.
typeToSort TFloat = FQFloat
typeToSort (TDependent _ base _) = typeToSort base
-- PAIR-RET: a pair lowers to the parametric product sort `(Pair2 s0 s1)`, recursively
-- (nested pairs nest the applied sort — spike-confirmed). This is unconditional so the
-- binder sort always agrees with exprToPred's (sort-blind) selector emission; the
-- discharging *scope* is QF-LIA-scalar components (int/bool/string-measure), enforced
-- per-operator by exprToPred — a non-scalar projection used outside Σ_auto falls back.
typeToSort (TPair a b) = FQDataApp "Pair2" [typeToSort a, typeToSort b]
-- BYTES-UNSIZED-1 (byte-io-proposal P6, D6): both byte types are the byte array.
-- A `bytes[n]` constructor field used to be declared `int` through the default.
typeToSort (TBytes _) = byteArraySort
typeToSort TBytesU    = byteArraySort
typeToSort _     = FQInt  -- conservative default

-- | COMP-4 (a): alias-aware sort. An admissible sum lowers to its native FQData
-- sort so constructor/selector terms type-check; everything else (int-tag enum,
-- refinement alias, base type) falls through to 'typeToSort' unchanged.
typeToSortA :: AliasMap -> Type -> FQSort
typeToSortA am t = case t of
  -- PAIR-RET-2: alias-AWARE pair lowering — a component is mapped through
  -- typeToSortA (not the alias-unaware typeToSort), so an admissible sum component
  -- `(int, Box)` lowers to `(Pair2 int Box)` instead of collapsing Box to int.
  -- (The non-admissible case is firewalled by sigPairUnsafe before emission.)
  TPair a b -> FQDataApp "Pair2" [typeToSortA am a, typeToSortA am b]
  -- COMP-4-RESULT: a constructed Result lowers to the native polymorphic datatype
  -- `(Result a b)` so `(ok e)`/`(err e)` reflect (closing the COMP-4 (a) drift —
  -- ok/err are lowercase builtins the uppercase-ctor guard misses). The non-admissible
  -- payload case is firewalled by resultReturnUnsafe before emission; opaque/received
  -- Results (param scrutinees) stay on the skolem path (disjoint binders).
  TResult a b -> FQDataApp "Result" [typeToSortA am a, typeToSortA am b]
  TCustom n | Just (TSumType ctors) <- Map.lookup n am
            , admissibleDatatype am (TSumType ctors)
            , hasRealPayload ctors -> FQData n
  -- a resolved (anonymous) TSumType return: reverse-lookup its decl name
  TSumType ctors
    | admissibleDatatype am t
    , hasRealPayload ctors
    , (n:_) <- [ nm | (nm, TSumType c) <- Map.toList am, c == ctors ] -> FQData n
  -- PAIR-ALIAS-PARAM-1: an alias (refined or not) whose expansion is a pair
  -- takes the pair's applied sort. It fell to typeToSort's FQInt default, so a
  -- `-> Pt` result binder was int while its body built a Pair2 term (a solver
  -- crash), and a `Pt` param missed 'pairParamSorts'.
  _ | TPair a b <- resolveAliasTy am t -> FQDataApp "Pair2" [typeToSortA am a, typeToSortA am b]
  _ -> typeToSort t
  where
    -- A pure nullary enum (all unit/empty payloads) is int-tag-desugared
    -- (COMP-3c) → keep FQInt; only a sum with a real payload field uses the
    -- native FQData sort. Mirrors typeSorts' fieldsOf (unit is not a field).
    hasRealPayload cs = any realField cs
    realField (_, Just pt) = resolveAliasTy am pt /= TUnit
    realField (_, Nothing) = False

-- | PAIR-RET-2: is a pair component faithfully representable as an FQSort that
-- AGREES with its reflected term? Scalars (int/bool/string carrier), lists (Lst
-- carrier), nested pairs, nullary enums (int-tag, COMP-3c), and admissible payload
-- sums (FQData) are. A `Result` or a recursive/non-admissible payload sum is NOT:
-- typeToSortA collapses it to FQInt while construction reflects an FQData term, a
-- sort mismatch that crashes liquid-fixpoint. A non-sortable component routes the
-- whole function to erBodyFallback (the §5.3.3 firewall) instead of emitting the
-- crash-inducing constraint.
-- | PAIR-GUARD-PROJ-1: each pair parameter whose components are sortable, at
-- its alias-aware Pair2 sort. The body channel's guards and the hole report's
-- path conditions read the same map, so a guard over a pair classifies alike.
-- | DESCENT-SCC-1: map each member of a cyclic SCC to the members of that
-- SCC. A function in no cycle has no entry. The descent loop reads the
-- caller's entry, so a call to a function in another cycle owes no descent.
sccMembership :: [SCC Name] -> Map.Map Name (Set.Set Name)
sccMembership sccs = Map.fromList
  [ (n, members) | CyclicSCC ns <- sccs, let members = Set.fromList ns, n <- ns ]

pairParamSorts :: AliasMap -> [(Name, Type)] -> Map.Map Name FQSort
pairParamSorts aliases params = Map.fromList
  [ (n, typeToSortA aliases t) | (n, t) <- params
  , TPair a b <- [resolveAliasTy aliases t]
  , sortableComponent aliases a
  , sortableComponent aliases b ]

-- | BYTES-UNSIZED-1 (Rev 2a item 1): the byte-array params of a function, at
-- 'byteArraySort', for the guard channel's @bytes-length@ arm. The emitter
-- passes the GATED list ('arrParams'), the params it binds at the array sort,
-- so a guard reflects @bytesLen(x)@ only over a declared array binder. Joined to
-- the pair map the guard reads ('pairParamSorts'); the other readers of that
-- map match only a @Pair2@ sort, so an array entry reaches no one else.
-- 'LLMLL.ObligationAssembly' passes every byte param, as it does the pair
-- params, so a path condition classifies as the verifier's guard does.
bytesParamSorts :: [(Name, Type)] -> Map.Map Name FQSort
bytesParamSorts ps = Map.fromList [ (n, byteArraySort) | (n, _) <- ps ]

sortableComponent :: AliasMap -> Type -> Bool
sortableComponent am t0 = case resolveAliasTy am t0 of
  TInt        -> True
  TBool       -> True
  TString     -> True
  TList _     -> True
  TPair a b   -> sortableComponent am a && sortableComponent am b
  TResult a b -> sortableComponent am a && sortableComponent am b  -- v0.13.14: Result is a native datatype (COMP-4-RESULT) → a pair-of-Result component is sortable iff its payloads are
  s@(TSumType ctors)
    | any realField ctors -> admissibleDatatype am s     -- payload sum → FQData iff acyclic
    | otherwise           -> True                         -- nullary enum → int-tag (COMP-3c)
  _           -> False
  where realField (_, Just pt) = resolveAliasTy am pt /= TUnit
        realField (_, Nothing) = False

-- | PAIR-RET-2: does any pair in the signature carry a non-sortable component?
-- If so the body-faithful path would mis-sort the binder; force a clean fallback.
sigPairUnsafe :: AliasMap -> [(Name, Type)] -> Maybe Type -> Bool
sigPairUnsafe am params mRet =
  any (pairUnsafe . snd) params || maybe False pairUnsafe mRet
  where pairUnsafe t = case resolveAliasTy am t of
          TPair a b -> not (sortableComponent am a && sortableComponent am b)
          _         -> False

-- | COMP-4-RESULT: a `-> Result` RETURN whose ok/err payload is non-admissible
-- would mis-sort the constructor term and crash the solver; force a clean fallback.
-- Return-ONLY: a Result PARAM is opaque (the skolem path), never sorted as a Result, so
-- it is unaffected (no regression to the existing d-elim / COMP-3b elimination of Result
-- params). Admissible payloads (v0.13.14) = any acyclic composition of scalar
-- (int/bool/string), an acyclic sum (FQData / int-tag enum), a pair, or a nested Result.
-- A `list` carrier or a recursive sum stays firewalled (the deliberate final boundary).
resultReturnUnsafe :: AliasMap -> Maybe Type -> Bool
resultReturnUnsafe am mRet = case resolveAliasTy am <$> mRet of
  Just (TResult a b) -> not (payloadOK a && payloadOK b)
  _                  -> False
  where
    payloadOK t = case resolveAliasTy am t of
      TInt           -> True
      TBool          -> True
      TString        -> True
      TPair a b      -> payloadOK a && payloadOK b           -- v0.13.14: composed (int,int) payload
      TResult a b    -> payloadOK a && payloadOK b           -- v0.13.14: nested Result payload
      s@(TSumType _) -> admissibleDatatype am s
      _              -> False                                -- list carrier / recursive → firewall (final boundary)

-- | PAIR-RET-2: a SYNTACTIC (alias-free) conservative variant for the call-VC path
-- (`bodyToPredM` has no AliasMap). True if the return is a pair with any component
-- that is not obviously sortable (scalar / list / nested-scalar-pair). A
-- TCustom/TSumType/TResult component is treated as possibly-unsafe — conservative
-- (a nullary-enum component is gated too, a harmless completeness loss); the
-- precise alias-aware check is 'sigPairUnsafe'.
syntacticUnsafePairRet :: Maybe Type -> Bool
syntacticUnsafePairRet = maybe False go
  where
    go (TPair a b) = not (scalarish a && scalarish b)
    go _           = False
    scalarish TInt               = True
    scalarish TBool              = True
    scalarish TString            = True
    scalarish (TList _)          = True
    scalarish (TPair a b)        = scalarish a && scalarish b
    scalarish (TDependent _ b _) = scalarish b
    scalarish _                  = False

-- | COMP-4 (d-elim): a two-arm-ADT payload is admissible to opaque-sum
-- elimination iff its sort is a QF-LIA-representable scalar (int / bool /
-- string-measure carrier). A payload that is itself a sum/Result/list/etc. type
-- is NOT admissible — it would need the datatype theory of COMP-4 (a) /
-- construction reasoning — so the match falls back via the §5.3.3 firewall.
-- (Enum-tag and list payloads are deliberate follow-ups, not this slice.)
admissiblePayload :: AliasMap -> Type -> Bool
admissiblePayload am t = case resolveAliasTy am t of
  TInt    -> True
  TBool   -> True
  TString -> True
  _       -> False

-- | COMP-4 (a) §5: a sum type is admissible for the native FQData path iff its
-- reachable type-closure is ACYCLIC (transitive-closure acyclicity, Rev 3) — a
-- recursive datatype (Tree = Node Tree Tree) is EXCLUDED so z3's datatype theory
-- stays decidable. Conservative: a payload that is neither a base type nor an
-- acyclically-reachable sum is treated as a non-sum leaf.
admissibleDatatype :: AliasMap -> Type -> Bool
admissibleDatatype am = go Set.empty
  where
    go seen t = case sumOf t of
      Nothing -> True   -- base / non-sum payload: a leaf, fine
      Just (nm, ctors)
        | nm `Set.member` seen -> False                       -- cycle → inadmissible
        | otherwise -> all (go (Set.insert nm seen)) [ pt | (_, Just pt) <- ctors ]
    sumOf t = case t of
      TSumType ctors -> Just ("", ctors)
      TCustom n      -> case Map.lookup n am of
                          Just (TSumType ctors) -> Just (n, ctors)
                          Just other            -> sumOf other
                          Nothing               -> Nothing
      _              -> Nothing

-- | CTOR-FIELD-SORT-1: the second argument is the set of sums this file
-- declares ('fieldSort'), so a field sort never names an undeclared datatype.
typeSorts :: AliasMap -> Set.Set Name -> Name -> Type -> [FQDataDecl]
typeSorts am localSums name owner@(TSumType ctors)
  | admissibleDatatype am owner =
      [FQDataDecl name 0 [ (c, fieldsOf mp) | (c, mp) <- ctors ]]
  | otherwise =
      [FQDataDecl name 0 [ (c, []) | (c, _) <- ctors ]]
  where
    -- A `unit` payload is the nullary-enum marker (COMP-3c `(| Red unit)`), not a
    -- real field — it must contribute no field, so an int-tag enum stays `{ }`.
    fieldsOf (Just pt) | resolveAliasTy am pt /= TUnit = [fieldSort am localSums owner pt]
    fieldsOf _                                         = []
typeSorts _ _ _ _ = []

-- | CTOR-FIELD-SORT-1: the declared sort of a constructor field of type @pt@
-- in the sum @owner@. It is the sort a term of that type gets everywhere else
-- ('typeToSortA': a payload sum is its 'FQData', a pair or a 'Result' its
-- applied sort), so building or projecting the constructor type-checks in the
-- solver. The alias-unaware 'typeToSort' declared such a field @int@, and every
-- term that built one crashed liquid-fixpoint.
--
-- Two cases keep today's 'typeToSort':
--
--   * the owner reaches recursion ('reachesRecursion'). A sum recursive through
--     a pair or 'Result' carrier keeps its collapsed field sorts on purpose:
--     ADT-CARRIER-COLLAPSE-1 pins them as unreachable (ModuleSpec ACR-5 to
--     ACR-10), and the precise sort would put a recursive datatype into the
--     @.fq@, which 'admissibleDatatype' forbids;
--   * the sort names a user datatype that this file does not declare (the
--     set passed in: the entry module's sums and the imported sums the entry
--     reaches, 'reachedImportedSums'). Any other imported sum has no @data@
--     declaration in this file's .fq.
--
-- 'typeSorts' and 'buildCtorSums' both call this, so the declaration and the
-- match translator's field map cannot disagree.
fieldSort :: AliasMap -> Set.Set Name -> Type -> Type -> FQSort
fieldSort am declared owner pt
  | reachesRecursion am owner = typeToSort pt
  | all (`Set.member` declared) (dataNames precise) = precise
  | otherwise = typeToSort pt
  where
    precise = typeToSortA am pt
    dataNames s = case s of
      FQData n -> [n]
      FQDataApp n ss | n `elem` ["Pair2", "Result"] -> concatMap dataNames ss
                     | otherwise                    -> n : concatMap dataNames ss
      FQArr a b -> dataNames a ++ dataNames b
      _ -> []

-- | CTOR-FIELD-SORT-1: does any emitted field sort name the 'Result' datatype?
-- Then its declaration is emitted even when no function constructs a 'Result'.
sortNamesResult :: FQSort -> Bool
sortNamesResult s = case s of
  FQDataApp "Result" _ -> True
  FQDataApp _ ss       -> any sortNamesResult ss
  FQArr a b            -> sortNamesResult a || sortNamesResult b
  _                    -> False

maybeToList :: Maybe a -> [a]
maybeToList Nothing  = []
maybeToList (Just x) = [x]

-- ---------------------------------------------------------------------------
-- COMP-3b-general (Phase 1): nullary-enum constructor-value desugaring
-- ---------------------------------------------------------------------------

-- | Tag table for nullary-enum constructors: each constructor of an in-scope
-- nullary 'TSumType' maps to its declaration index (its int tag). Only names
-- that are UNAMBIGUOUS across all in-scope enums are kept — a name that is a
-- constructor of more than one enum is excluded, so the desugar leaves it as a
-- variable (→ unbound symbol → 'asserted' fallback, sound, never mis-tagged).
buildCtorTagMap :: AliasMap -> Map Name Int
buildCtorTagMap am =
  let perEnum = [ (c, i)
                | t <- Map.elems am
                , TSumType ctors <- [t]
                , all (\(_, mp) -> case mp of Nothing -> True; Just _ -> False) ctors
                , (i, (c, _)) <- zip [0 ..] ctors ]
      grouped = Map.fromListWith (++) [ (c, [i]) | (c, i) <- perEnum ]
  in Map.fromList [ (c, i) | (c, [i]) <- Map.toList grouped ]  -- unambiguous only

-- | MATCH-DEAD-PAYLOAD: does a type reach a named type that reaches itself,
-- through ANY constructor (pairs, lists, maps, Result and function types
-- included)? 'admissibleDatatype' treats a carrier as a leaf, so a `Tree`
-- recursive only through `list[Tree]` passes it; this check does not. A
-- sealed opaque type (`Json`) has no body and holds no user type, so it is a
-- leaf. Any other unknown named type counts as recursive, which keeps the
-- firewall closed.
reachesRecursion :: AliasMap -> Type -> Bool
reachesRecursion am = go Set.empty
  where
    go path t = case t of
      TCustom n
        | n `elem` opaqueSealedNames -> False
        | n `Set.member` path -> True
        | otherwise -> maybe True (go (Set.insert n path)) (Map.lookup n am)
      TSumType cs       -> any (go path) [ pt | (_, Just pt) <- cs ]
      TList a           -> go path a
      TMap a b          -> go path a || go path b
      TResult a b       -> go path a || go path b
      TPair a b         -> go path a || go path b
      TFn as r          -> any (go path) (r : as)
      TPromise a        -> go path a
      TDependent _ a _  -> go path a
      _                 -> False

-- | ADT-CARRIER-COLLAPSE-1 firewall (AoC B2b step 3, operator amendment "step 3
-- block"): the constructors, with their declared field count, whose declared
-- fields in this file's .fq are not the sort a term of their payload gets.
-- 'fieldSort' keeps the alias-unaware 'typeToSort' for an owner that reaches
-- recursion, so a sum recursive through a TRANSPARENT carrier (`(int, Tree)`,
-- `Result[Tree, string]`) declares `(Pair2 int int)` or `int` where a built
-- term carries `Tree`; a sum 'admissibleDatatype' refuses declares no field at
-- all. Building such a constructor stops the solver ("Cannot unify int with
-- Tree"), so a constraint that names one routes its function to fallback
-- (see the assembly in 'emitFixpointWithCache'). An OPAQUE carrier (`list[Tree]`
-- declares @Lst@, the term's own sort) and a nullary constructor are never in
-- the set. The sums are the ones this file declares (local and reached
-- imported, 'declaredSums').
carrierCollapsedCtors :: AliasMap -> Set.Set Name -> [(Name, Type)] -> [(Name, Int)]
carrierCollapsedCtors am declared sums =
  [ (c, length flds)
  | (name, owner@(TSumType ctors)) <- sums
  , reachesRecursion am owner
  , FQDataDecl _ _ dcs <- typeSorts am declared name owner
  , (c, Just pt) <- ctors
  , resolveAliasTy am pt /= TUnit
  , Just flds <- [lookup c dcs]
  , flds /= [typeToSortA am pt] ]

-- | MATCH-SCRUT-BIND: the 'CtorSums' map. Every sum with at least two
-- constructors and at least one payload (all-nullary enums are lowered to int
-- tags by 'desugarCtorValues' first). A payload sort is recorded only when
-- 'admissiblePayload' holds, the same test the driver's 'adtKeys' applies. A
-- constructor declared by two distinct sums is left out.
--
-- CTOR-FIELD-SORT-1: the third component is 'fieldSort', the same function
-- 'typeSorts' declares the fields with; the set is the sums this file's .fq
-- declares (local or reached imported, XMOD-CTOR-POST-1).
buildCtorSums :: AliasMap -> Set.Set Name -> CtorSums
buildCtorSums am localSums =
  let sums    = nub [ ctors | TSumType ctors <- Map.elems am
                            , length ctors >= 2, any (isJust . snd) ctors ]
      shapeOf ctors =
        ( Map.fromList (zip (map fst ctors) [0 ..])
        , Map.fromList [ (c, typeToSort pt) | (c, Just pt) <- ctors, admissiblePayload am pt ]
        , if admissibleDatatype am (TSumType ctors) && not (reachesRecursion am (TSumType ctors))
            then Just (Map.fromList [ (c, fieldSort am localSums (TSumType ctors) pt)
                                    | (c, Just pt) <- ctors
                                    , resolveAliasTy am pt /= TUnit ])
            else Nothing )
      grouped = Map.fromListWith (++) [ (c, [shapeOf ctors]) | ctors <- sums, (c, _) <- ctors ]
  in Map.fromList [ (c, sh) | (c, [sh]) <- Map.toList grouped ]

-- | Scope-aware desugar that lowers nullary-constructor VALUES and nullary-enum
-- matches to the int-tag QF-LIA form the existing VC machinery already verifies:
--   (a) a value-position @EVar n@ that resolves to a nullary constructor (n in
--       the tag table, not shadowed by a local binding) → @ELit (LitInt tag)@;
--   (b) an @EMatch@ on a variable whose arms are all nullary constructors (or a
--       catch-all) → a right-nested @EIf@ on @(= scrut tag_i)@;
--   (c) SCRUT-CALL-ENUM-1 (AoC B2b, D9a): an @EMatch@ on any OTHER expression
--       (a call such as @(classify b)@) whose arms are nullary constructors of
--       the tag table or @_@, with at least one constructor arm, → the
--       @let@-bound form (b) already verifies:
--       @(let [[s scr]] <chain of (b) on s>)@. @s@ is a fresh name in the
--       reserved @_bv_@ space (BV-NAME-RESERVE-1: no user binder has that
--       spelling), numbered per lowered match in traversal order. Left as a
--       match, the arm guards read a tag variable that nothing linked to the
--       call value, so a callee post pinning the value never reached them.
--       A match with a 'PVar' catch-all arm is NOT lowered this way: (b)'s
--       chain drops a 'PVar' arm's binding, which is wrong for a binder that
--       shadows an outer name, so this path does not extend it.
-- Result matches (Success/Error, payload-bearing) are untouched — their
-- constructors are not in the tag table — and flow to the existing COMP-3 path.
-- The bound-set makes a @let@/param sharing a constructor's name win (it stays a
-- variable). Payload-bearing constructors and payload-projecting posts are left
-- alone (→ 'asserted'), keeping the QF-LIA boundary intact (no datatype theory).
--
-- ENUM-MATCH-EXHAUST-1 / LAMBDA-ENUM-1 (AoC B5 step 9, operator amendment 11):
-- a match is lowered by (b) or (c) only when its arms COVER the enum: a
-- catch-all arm, or every constructor of each arm constructor's enum named
-- by an arm. The chain's last arm is the bare else, which assumes coverage;
-- 'TypeCheck.checkExhaustive' does not establish it when the scrutinee's type
-- is unknown (a call to a @def@ with no return annotation, or a let-bound
-- value of one), and codegen then emits a run-time @non-exhaustive match@.
-- An incomplete match stays a match ('buildOpaqueSumBranchN' refuses it too),
-- so the function falls back.
--
-- This form has only the tag table, so it takes every tagged constructor as
-- the enum (sound: a match judged covering names every constructor of its
-- real enum). The emitter calls 'desugarCtorValuesA', which reads the real
-- constructor sets from the AliasMap.
desugarCtorValues :: Map Name Int -> Set.Set Name -> Expr -> Expr
desugarCtorValues tags = desugarCtorValuesCov (Map.map (const (Map.keysSet tags)) tags) tags

-- | 'desugarCtorValues' with each enum's own constructor set
-- ('buildCtorSiblings'), as the emitter uses it.
desugarCtorValuesA :: AliasMap -> Set.Set Name -> Expr -> Expr
desugarCtorValuesA am = desugarCtorValuesCov (buildCtorSiblings am) (buildCtorTagMap am)

-- | ENUM-MATCH-EXHAUST-1: constructor → every constructor of its all-nullary
-- enum. The domain is 'buildCtorTagMap''s (a constructor of two enums is left
-- out, so a match naming it is never lowered).
buildCtorSiblings :: AliasMap -> Map Name (Set.Set Name)
buildCtorSiblings am =
  let perEnum = [ (c, Set.fromList (map fst ctors))
                | t <- Map.elems am
                , TSumType ctors <- [t]
                , all (\(_, mp) -> case mp of Nothing -> True; Just _ -> False) ctors
                , (c, _) <- ctors ]
      grouped = Map.fromListWith (++) [ (c, [s]) | (c, s) <- perEnum ]
  in Map.fromList [ (c, s) | (c, [s]) <- Map.toList grouped ]

desugarCtorValuesCov :: Map Name (Set.Set Name) -> Map Name Int -> Set.Set Name -> Expr -> Expr
desugarCtorValuesCov sibs tags bound0 e0 = evalState (go bound0 e0) (0 :: Int)
  where
    tagLit c = ELit (LitInt (toInteger (tags Map.! c)))

    go :: Set.Set Name -> Expr -> State Int Expr
    go bound e = case e of
      EVar n
        | n `Map.member` tags && not (n `Set.member` bound) -> pure (tagLit n)
        | otherwise                                         -> pure e
      ELit _      -> pure e
      EHole _     -> pure e
      EPrim pOp pSrc as   -> EPrim pOp pSrc <$> mapM (go bound) as
      -- RESP-FACT-1 (§11 item 1, cell c23): a PARENTHESIZED nullary constructor
      -- `(Serve)` is the value `Serve` — the checker already η-identifies the two
      -- (TypeCheck COMP-4 rule) — so it lowers to the same int tag. Left intact it
      -- reached the solver as an application of an undeclared symbol and crashed
      -- liquid-fixpoint ("The sort Phase is not numeric"). Same bound-set rule as
      -- the EVar row: a let/param sharing the name wins.
      EApp f []
        | f `Map.member` tags && not (f `Set.member` bound) -> pure (tagLit f)
      EApp f as   -> EApp f <$> mapM (go bound) as
      EPair a b   -> EPair <$> go bound a <*> go bound b
      EAwait a    -> EAwait <$> go bound a
      EIf c t el  -> EIf <$> go bound c <*> go bound t <*> go bound el
      ELambda ps body ->
        ELambda ps <$> go (foldr (Set.insert . fst) bound ps) body
      ELet binds body -> do
        let bound' = foldr Set.insert bound (concatMap (\(p,_,_) -> patVars p) binds)
        binds' <- mapM (\(p, mt, rhs) -> (\r -> (p, mt, r)) <$> go bound' rhs) binds
        ELet binds' <$> go bound' body
      EDo steps   -> EDo <$> mapM (\(DoStep mn se dsc) -> (\se' -> DoStep mn se' dsc) <$> go bound se) steps
      EMatch scr arms
        | EVar _ <- scr, not (null arms), all (rewritableArm . fst) arms, coversEnum arms
          -> do scr' <- go bound scr
                buildChain scr' bound arms
        -- (c) SCRUT-CALL-ENUM-1: a non-variable scrutinee of a nullary enum.
        | not (null arms), all (callArm . fst) arms, any (isCtorArm . fst) arms, coversEnum arms
          -> do scr' <- go bound scr
                n <- get
                put (n + 1)
                let s = "_bv_scrut_" <> T.pack (show n)
                ELet [(PVar s, Nothing, scr')] <$> buildChain (EVar s) (Set.insert s bound) arms
        | otherwise
          -> EMatch <$> go bound scr
               <*> mapM (\(p, b) -> (\b' -> (p, b')) <$> go (foldr Set.insert bound (patVars p)) b) arms

    rewritableArm (PConstructor c []) = c `Map.member` tags
    rewritableArm (PVar _)            = True
    rewritableArm PWildcard           = True
    rewritableArm _                   = False

    -- (c): a nullary constructor of the tag table or @_@ (no 'PVar').
    callArm (PConstructor c []) = c `Map.member` tags
    callArm PWildcard           = True
    callArm _                   = False

    isCtorArm (PConstructor _ []) = True
    isCtorArm _                   = False

    -- ENUM-MATCH-EXHAUST-1: a catch-all arm, or every arm constructor's enum
    -- named in full by the arms. A constructor with no sibling entry never covers.
    coversEnum arms =
      let ps      = map fst arms
          named   = Set.fromList [ c | PConstructor c [] <- ps ]
          isCatch p = case p of { PVar _ -> True; PWildcard -> True; _ -> False }
      in any isCatch ps
         || all (\c -> maybe False (`Set.isSubsetOf` named) (Map.lookup c sibs)) (Set.toList named)

    -- Right-nested EIf. The LAST arm is the bare else; 'coversEnum' holds, so
    -- it covers the remaining constructor (the type checker's exhaustiveness
    -- check does not run on a scrutinee of unknown type); a PVar/PWildcard arm
    -- is a catch-all and becomes the else, ignoring later arms.
    buildChain scr' bound [(p, b)]        = catchAll scr' bound p b
    buildChain scr' bound ((p, b) : rest) = case p of
      PConstructor c [] -> EIf (primOp BEq [scr', tagLit c]) <$> go bound b <*> buildChain scr' bound rest
      _                 -> catchAll scr' bound p b
    buildChain _    _     []              = pure (ELit LitUnit)  -- unreachable (arms non-empty)

    -- ARM-BINDER-SHADOW (AoC B2b step 7, adversary F1): a 'PVar' catch-all arm
    -- binder scopes over its arm body and denotes the scrutinee value there,
    -- whatever outer name (parameter, let) it shadows. Dropping the binding read
    -- the outer name instead (a false verified). The binder is bound to the
    -- scrutinee by a let around the arm body; an unused binder (or one that is
    -- the scrutinee variable itself) needs no let, so that output is unchanged.
    catchAll scr' bound (PVar x) b
      | scr' /= EVar x, armBinderMayMention x b
      = (\b' -> ELet [(PVar x, Nothing, scr')] b') <$> go (Set.insert x bound) b
      | otherwise = go (Set.insert x bound) b
    catchAll _ bound _ b = go bound b

    patVars (PVar n)            = [n]
    patVars (PConstructor _ ps) = concatMap patVars ps
    patVars _                   = []

-- | MATCH-WIDEN STRETCH (v0.14.12): rewrite a scrutinee-constructor equality
-- `(= v Ctor)` / `(= Ctor v)` — where @v@ is a two-arm payload-bearing sum param and
-- @Ctor@ one of its constructors — to the int-tag form `(= v$tag k)`. This lets a post
-- that references the matched value's constructor discharge against the seeded free int
-- tag the match's BranchVC declares. Any other occurrence of @v@ is untouched (it keeps
-- the FLOOR fallback). Keyed on the scrutinee-tag map (non-all-nullary two-arm sums).
desugarScrutCtor :: Map Name (Map Name Int) -> Expr -> Expr
desugarScrutCtor stm = go
  where
    tagEq v k = primOp BEq [EVar (v <> "$tag"), ELit (LitInt (toInteger k))]
    go e = case e of
      EPrim _ (PrimSrc FormOp "=") [EVar a, EVar b]
        | Just ct <- Map.lookup a stm, Just k <- Map.lookup b ct -> tagEq a k
        | Just ct <- Map.lookup b stm, Just k <- Map.lookup a ct -> tagEq b k
      EPrim pOp pSrc as   -> EPrim pOp pSrc (map go as)
      EApp f as   -> EApp f (map go as)
      EIf c t el  -> EIf (go c) (go t) (go el)
      ELet bs b   -> ELet [ (p, mt, go r) | (p, mt, r) <- bs ] (go b)
      EPair a b   -> EPair (go a) (go b)
      EAwait a    -> EAwait (go a)
      _           -> e

-- | CALLEE-POST-CTOR-EQ-1 (AoC B2b, D1, narrowed by review B1): the call-site
-- twin of 'desugarScrutCtor', applied to a callee's POST only (never its pre,
-- review B3). The post is the stored, constructor-marked one ('markCtorRefs'),
-- so a bare nullary constructor @C@ reads @EApp C []@ there, and a constructor
-- literal argument in the caller's marked body reads @EApp C' es@.
--
-- An atom @(= p C)@ / @(= C p)@, where @p@ is a callee parameter and @C@ a
-- NULLARY constructor of a sum with a payload ('cceNullary'), becomes:
--
--   (a) @true@/@false@ (@C' == C@) when @p@'s argument is a constructor
--       literal @C'@ or @(C' e…)@ of that sum, @C'@ not a caller parameter or
--       binder ('is$C(C' …)' evaluated);
--   (b) @(= q$tag k)@ when @p@'s argument is a PARAMETER @q@ of the caller
--       that @env@ does not rename and that the caller's function-level
--       'scrutTagMap' holds ('cceTags'), with @k@ the tag of @C@ there.
--
-- Anything else is unchanged, so the data term keeps the post unassumed
-- ('predHasDataTerm'): a @let@ binder (even matched), a call result, an
-- unmatched or shadowed parameter, and every equality with a payload
-- constructor term @(= p (C e…))@ (review B1: deciding it by the
-- constructor name would assume more than the callee guarantees).
desugarCallCtorEq :: CallCtorEqCtx -> Map Name Name -> [(Name, Type)] -> [Expr] -> Expr -> Expr
desugarCallCtorEq cc env calleeParams args = go (Map.fromList (zip (map fst calleeParams) args))
  where
    nullaryC (EApp c []) | Just tags <- Map.lookup c (cceNullary cc) = Just (c, tags)
    nullaryC _ = Nothing
    callerBound n = n `Set.member` cceParams cc || n `Map.member` env
    rewrite live p (c, tags) = case Map.lookup p live of
      -- (a) a constructor literal of the same sum.
      Just (EApp c' _)
        | Map.member c' tags, not (callerBound c') -> Just (ELit (LitBool (c' == c)))
      -- (b) a matched, unrenamed parameter of the caller.
      Just (EVar q)
        | q `Set.member` cceParams cc
        , maybe True (== q) (Map.lookup q env)
        , Just qt <- Map.lookup q (cceTags cc)
        , Just k  <- Map.lookup c qt
        -> Just (primOp BEq [EVar (q <> "$tag"), ELit (LitInt (toInteger k))])
      _ -> Nothing
    go live e = case e of
      EPrim _ (PrimSrc FormOp "=") [EVar a, b]
        | Just ct <- nullaryC b, Just r <- rewrite live a ct -> r
      EPrim _ (PrimSrc FormOp "=") [a, EVar b]
        | Just ct <- nullaryC a, Just r <- rewrite live b ct -> r
      EPrim pOp pSrc as   -> EPrim pOp pSrc (map (go live) as)
      EApp f as   -> EApp f (map (go live) as)
      EIf c t el  -> EIf (go live c) (go live t) (go live el)
      -- Sequential: a binder shadows a callee parameter from there on.
      ELet bs b   ->
        let step (lv, acc) (p, mt, r) = (foldr Map.delete lv (patBinders p), (p, mt, go lv r) : acc)
            (live', rbs) = foldl' step (live, []) bs
        in ELet (reverse rbs) (go live' b)
      EPair a b   -> EPair (go live a) (go live b)
      EAwait a    -> EAwait (go live a)
      _           -> e
    patBinders (PVar n)            = [n]
    patBinders (PConstructor _ ps) = concatMap patBinders ps
    patBinders _                   = []

-- | MATCH-WIDEN STRETCH: the set of variables that appear as a `match` scrutinee
-- anywhere in a body (`(match (EVar v) …)`). Used to gate the scrutinee-constructor
-- desugar to params whose `$tag` the body actually declares (via the match BranchVC).
matchedScrutVars :: Expr -> Set.Set Name
matchedScrutVars e = case e of
  EMatch (EVar v) arms -> Set.insert v (Set.unions (map (matchedScrutVars . snd) arms))
  EMatch scr arms      -> Set.unions (matchedScrutVars scr : map (matchedScrutVars . snd) arms)
  EPrim _ _ as             -> Set.unions (map matchedScrutVars as)
  EApp _ as            -> Set.unions (map matchedScrutVars as)
  EIf c t el           -> Set.unions [matchedScrutVars c, matchedScrutVars t, matchedScrutVars el]
  ELet bs b            -> Set.unions (matchedScrutVars b : map (\(_, _, r) -> matchedScrutVars r) bs)
  EPair a b            -> Set.union (matchedScrutVars a) (matchedScrutVars b)
  EAwait a             -> matchedScrutVars a
  _                    -> Set.empty

-- | INT-1 (v0.10.8): True when an expression tree contains LLMLL-level
-- integer arithmetic over operands that are not all integer literals whose
-- folded value fits 'Int64'. The check is purely syntactic — it does not
-- consult refinement predicates that might witness bounds. This is the
-- conservative-honest discharge of the Int64 overflow gap documented at
-- 'LLMLL.md §5.3.5'; the principled clearance paths are (i) ?proof-required
-- + Leanstral, (ii) post-v0.11 INT-2 unbounded 'int', or (iii) post-freeze
-- INT-3 'machine-int' under QF-BV.
--
-- The arithmetic operators recognised are the LLMLL surface forms emitted by
-- a builtin node in either call form: '+', '-', '*', '/', 'mod'.
-- Predicate, boolean, list, and string operators are not arithmetic and do
-- not taint. Literal folding clears only the simplest case (a constant value
-- inside Int64 range); any non-literal operand taints the surrounding op.
bodyHasOverflowArithR :: Expr -> Bool
bodyHasOverflowArithR = go
  where
    arithOps :: [Name]
    arithOps = map builtinSpelling [BAdd, BSub, BMul, BDiv, BMod]

    -- All operands are integer literals whose computed value fits Int64.
    -- Used to clear the taint for compile-time constant expressions like
    -- (+ 40 2). The arithmetic itself is performed on Haskell Integer and
    -- the result is range-checked; out-of-range constants taint, matching
    -- the semantic claim "arithmetic that may overflow at Haskell level."
    allLitsInBounds :: [Expr] -> Bool
    allLitsInBounds es =
      let lits = traverse litValue es
      in case lits of
           Just vs -> all (\v -> v >= toInteger (minBound :: Int)
                              && v <= toInteger (maxBound :: Int)) vs
           Nothing -> False

    litValue :: Expr -> Maybe Integer
    litValue (ELit (LitInt n)) = Just n
    litValue _                 = Nothing

    isArith :: Name -> Bool
    isArith op = op `elem` arithOps

    go :: Expr -> Bool
    go (BNamed op args) | isArith op = not (allLitsInBounds args) || any go args
    go (EPrim _ _ args) = any go args
    go (EApp _ args)    = any go args
    go (ELit _)         = False
    go (EVar _)         = False
    go (EHole _)        = False
    go (EIf c t e)      = go c || go t || go e
    go (ELet bindings body) = any (\(_, _, rhs) -> go rhs) bindings || go body
    go (EMatch scr arms) = go scr || any (go . snd) arms
    go (ELambda _ body) = go body
    go (EDo steps)      = any (\(DoStep _ e _) -> go e) steps
    go (EPair l r)      = go l || go r
    go (EAwait e)       = go e

-- | LAMBDA-BODY-OBLIG-1 (AoC B5 step 3, operator amendment 5), LAMBDA-HOLE-1
-- (amendment 6), LAMBDA-MATCH-1 (amendment 10): True when a function argument
-- of a list arm may stop at run time. The list arm never translates a function
-- argument, so nothing in it is checked; the arm falls back instead.
--
-- An ALLOW-LIST of total constructs (amendment 10), not a deny-list: the
-- deny-list missed a partial builtin's call-pre (amendment 5), a hole
-- (amendment 6) and a non-exhaustive literal match (amendment 10), one twin at
-- a time. A construct is total when it is
--
--   * a literal, or a variable that does not name a partial builtin
--     ('LLMLL.Contracts.clauseGuardedOps', the one list of builtins with a
--     runtime pre; a builtin passed as a value counts, and so does a local
--     binder that shadows one of these names);
--   * an application or operator whose head is not such a builtin, over total
--     arguments (a user callee keeps its disclosed call-pre edge,
--     FN-PARAM-UF-1);
--   * an @if@, a pair or a lambda over total parts;
--   * a @let@ whose patterns are irrefutable (a name, @_@, a pair of them)
--     and whose right sides and body are total;
--   * a @match@ over a total scrutinee with total arm bodies whose arms cover
--     every value syntactically: a catch-all arm (a name or @_@), Success and
--     Error arms with irrefutable payloads, or both bool literals.
--
-- Anything else stops the argument from being total: a hole (it compiles to a
-- run-time error), a @do@ or @await@, a literal or nested pattern with no
-- catch-all, a user sum match with no catch-all (its coverage rests on the
-- scrutinee's type, which this syntactic walk does not see), and any construct
-- added later.
fnArgMayStop :: Expr -> Bool
fnArgMayStop = not . total
  where
    partial n = n `elem` clauseGuardedOps
    total (ELit _)      = True
    total (EVar v)      = not (partial v)
    total (EApp f as)   = not (partial f) && all total as
    total (EPrim _ s as) = not (partial (psSpelling s)) && all total as
    total (EIf c t e)   = total c && total t && total e
    total (EPair a b)   = total a && total b
    total (ELambda _ b) = total b
    total (ELet bs b)   = all (\(p, _, r) -> irrefutable p && total r) bs && total b
    total (EMatch s as) = total s && covers (map fst as) && all (total . snd) as
    total _             = False
    irrefutable (PVar _)                    = True
    irrefutable PWildcard                   = True
    irrefutable (PConstructor "pair" [a, b]) = irrefutable a && irrefutable b
    irrefutable _                           = False
    catchAll (PVar _)  = True
    catchAll PWildcard = True
    catchAll _         = False
    ctorArm c (PConstructor c' [p]) = c == c' && irrefutable p
    ctorArm _ _                     = False
    covers ps =
         any catchAll ps
      || (all (\p -> ctorArm "Success" p || ctorArm "Error" p) ps
          && any (ctorArm "Success") ps && any (ctorArm "Error") ps)
      || (all (`elem` [PLiteral (LitBool True), PLiteral (LitBool False)]) ps
          && PLiteral (LitBool True) `elem` ps && PLiteral (LitBool False) `elem` ps)

-- | CLAUSE-WELLDEF-1 (clause-welldef-proposal.md Rev 3 §4.1): one application
-- of a partial builtin, over its reflected arguments.
data PartialOp
  = PMapGet FQPred FQPred            -- ^ has-array, key
  | PBytesGet FQPred FQPred          -- ^ bytes, index
  | PBytesSet FQPred FQPred FQPred   -- ^ bytes, index, value
  | PBitNonNeg FQPred                -- ^ BITWISE-1: the operand of an exact form
  | PStringCodeAt FQPred FQPred      -- ^ CHAR-CODE-1: string, index (body only, D4)
  | PStringFromCode FQPred           -- ^ CHAR-CODE-1: code (body only, D4)
  | PBytesMake FQPred FQPred         -- ^ BYTES-UNSIZED-1: length, value (body only)
  | PBytesSlice FQPred FQPred FQPred -- ^ BYTES-UNSIZED-1: bytes, start, end (body only)
  | PBytesTabulate FQPred            -- ^ BYTES-TABULATE-1: length (body only); T1
  | PDivVar FQPred                   -- ^ DIV-VAR-1: the divisor, when it is not ground
  deriving (Show, Eq)

-- | CLAUSE-WELLDEF-1: the ONE table of partial-builtin preconditions π_f.
-- The body arms ('bodyToPredM' on @map-get@ and @bytes-get@, the presence step
-- of 'mapRetChain') and the clause walk 'exprToPredWD' all read it, so a
-- clause obligation cannot drift from the body's call-pre (the
-- 'sealedAxiomBuiltins' single-site discipline). @bytes-set@ delegates to
-- 'bytesSetSpec', which already is that single source for its builtin; its
-- pre does not mention the result, so the placeholder result is never read.
partialPre :: PartialOp -> FQPred
partialPre (PMapGet h k) = FQBinPred FQEq (FQApp "Map_select" [h, k]) (FQLit 1)
partialPre (PBytesGet b i) =
  FQAnd [ FQBinPred FQLe (FQLit 0) i
        , FQBinPred FQLt i (FQApp "bytesLen" [b]) ]
partialPre (PBytesSet b i v) = fst (bytesSetSpec b i v (FQVar "wd$unused"))
-- The ground operand of an exact form (the shift count, the mask) needs no
-- obligation: 'bitExact' has already required it to be non-negative.
partialPre (PBitNonNeg e) = FQBinPred FQGe e (FQLit 0)
partialPre (PStringCodeAt s i) =
  FQAnd [ FQBinPred FQGe i (FQLit 0)
        , FQBinPred FQLt i (FQApp "strLen" [s]) ]
partialPre (PStringFromCode c) =
  FQAnd [ FQBinPred FQGe c (FQLit 0)
        , FQBinPred FQLe c (FQLit 1114111)
        , FQOr [ FQBinPred FQLt c (FQLit 55296), FQBinPred FQGt c (FQLit 57343) ] ]
-- BYTES-UNSIZED-1 (step-3 plan, contract plan): the literal pres of the two
-- partial constructors, as the runtime bodies in 'LLMLL.RuntimePure' test them.
partialPre (PBytesMake n v) =
  FQAnd [ FQBinPred FQGe n (FQLit 0)
        , FQBinPred FQGe v (FQLit 0)
        , FQBinPred FQLe v (FQLit 255) ]
partialPre (PBytesSlice b st en) =
  FQAnd [ FQBinPred FQGe st (FQLit 0)
        , FQBinPred FQLe st en
        , FQBinPred FQLe en (FQApp "bytesLen" [b]) ]
-- BYTES-TABULATE-1 (image-library-proposal Part B): T1, the length guard of
-- the runtime body ('LLMLL.RuntimePure.bytes_tabulate'). T2 and T3 are the
-- arm's 'cvPreParts'.
partialPre (PBytesTabulate n) = FQBinPred FQGe n (FQLit 0)
-- DIV-VAR-1 (image-library-proposal Part C): on a positive divisor Haskell
-- `div`/`mod` and the solver's agree, and neither stops.
partialPre (PDivVar d) = FQBinPred FQGe d (FQLit 1)

-- | CLAUSE-WELLDEF-1: one definedness obligation of a clause, @C ⟹ π_f@.
data WDObl = WDObl
  { woCtx  :: [FQPred]   -- ^ C: formulas true where the program evaluates the op
  , woGoal :: FQPred     -- ^ π_f over the reflected arguments
  , woOp   :: Expr       -- ^ the source sub-term, for the message and the site
  } deriving (Show, Eq)

-- | CLAUSE-WELLDEF-1: the obligation's site text, @<op> needs <π_f>@ in
-- surface syntax, e.g. @(map-get result 3) needs (map-has result 3)@. It is
-- the constraint origin's site, so two occurrences get distinct obligation ids
-- and the diagnostic names the missing guard.
wdSiteTextR :: WDObl -> Text
wdSiteTextR o = exprToSExpr (woOp o) <> " needs " <> exprToSExpr (surfacePre (woOp o))
  where
    lit n = ELit (LitInt n)
    inBounds b i = [BCall BLe [lit 0, i], BCall BLt [i, BCall BBytesLength [b]]]
    surfacePre e = case e of
      BCall BMapGet   [m, k]    -> BCall BMapHas [m, k]
      BCall BBytesGet [b, i]    -> BCall BAnd (inBounds b i)
      BCall BBytesSet [b, i, v] -> BCall BAnd (inBounds b i ++ [BCall BLe [lit 0, v], BCall BLe [v, lit 255]])
      BNamed op args | Just f <- bitExactR op args -> BCall BGe [bitExactOperand f, lit 0]
      BNamed op [_, d] | op `Set.member` exactDivBuiltins -> BCall BGe [d, lit 1]
      _                          -> e

-- | Convert a linear arithmetic LLMLL Expr to a FQPred.
-- Returns Nothing for non-linear or unsupported expressions (→ skip/proof-required).
--
-- CLAUSE-WELLDEF-1: derived from the one clause walk 'exprToPredWD'. The pair
-- is lazy, so a caller here never forces the obligation list.
exprToPredR :: Expr -> Maybe FQPred
exprToPredR = fmap fst . exprToPredWDR []

-- | CLAUSE-WELLDEF-1 (A2S-13), EXAMPLES-VERIFY-REGRESS-1: a callee post as a
-- caller assumes it, with its non-tautological definedness facts @C ⟹ π@.
-- Factored out of the user-call arm of 'bodyToPredM' unchanged, so the
-- bytes-tabulate arm assumes a generator's post exactly as a call does.
--
-- DIV-POST-WD-EVIDENCE-1: the 'Bool' says the callee's post is proved
-- ('emitProvedCallees'). Its own wd-post obligation then proved @d >= 1@
-- under its pre, which the caller proves at the call, so the obligation's
-- goal is kept. For any other callee only @d /= 0@ is assumed.
assumedPostWDR :: Bool -> Expr -> Maybe FQPred
assumedPostWDR calleeProved e = do
  (p, obls0) <- exprToPredWDR [] e
  let obls = filter (\o -> not (wdGoalInContext (woCtx o) (woGoal o))) obls0
      wdFact o = case woCtx o of
        [] -> assumedGoal o
        cs -> FQOr [FQNot (conjoinAll cs), assumedGoal o]
  pure (if null obls then p else conjoinAll (p : map wdFact obls))
  where
    -- DIV-VAR-1 (adversary F1, 2026-11-29): a post that evaluated to true
    -- shows its divisions did not stop, which is only @d /= 0@. The clause's
    -- run-time check runs at a negative divisor, so the obligation's
    -- @d >= 1@ is not a fact the caller may assume.
    assumedGoal o = case (woOp o, woGoal o) of
      (BNamed op [_, _], FQBinPred FQGe d (FQLit 1))
        | not calleeProved
        , op `Set.member` exactDivBuiltins -> FQBinPred FQNeq d (FQLit 0)
      _ -> woGoal o

-- | MUL-VAR-1 (design edge case 16): a decreases measure with a product of
-- two non-constant terms stays refused. Descent is proved over exact terms,
-- and the product pass does not reach the measure's constraints. DIV-VAR-1: a
-- division by a divisor that is not ground stays refused for the same reason,
-- and a measure has no definedness obligation of its own.
measureToPredR :: Expr -> Maybe FQPred
measureToPredR e = case exprToPredR e of
  Just p | not (hasProduct p), not (hasVarDiv p) -> Just p
  _                                              -> Nothing

-- | MUL-VAR-1 Rev 3b (amendment 1): @Σ_auto@ does not widen. The contract
-- channel translates a product of two non-constant terms, but the consumers
-- that classify a clause as auto-dischargeable (contract-fragment labels,
-- suggestion strength, refine reuse) keep the v0.38.1 answer: a clause holding
-- such a product is outside. A constant-linear `*` ('constArithTerm') is
-- admitted exactly as before. DIV-VAR-1: a division by a divisor that is not
-- ground keeps its v0.42.0 answer too.
sigmaAutoPredR :: Expr -> Maybe FQPred
sigmaAutoPredR e
  | exprHasVarProductR e || exprHasVarDivR e = Nothing
  | otherwise           = exprToPredR e

-- | Whether an expression holds a `*` node that 'constArithTerm' does not
-- admit, i.e. a product of two non-constant terms.
exprHasVarProductR :: Expr -> Bool
exprHasVarProductR e = here || any exprHasVarProductR (subExprs e)
  where
    here = case e of
      BCall BMul args@[_, _] -> refusedMul args
      _                    -> False
    refusedMul args = isNothing (constArithR (\_ -> Identity (Just FQTrue)) BMul args)

-- | DIV-VAR-1: whether an expression holds a `/` or `mod` node whose divisor
-- is not ground.
exprHasVarDivR :: Expr -> Bool
exprHasVarDivR = isJust . firstVarDivision . readerExpr

-- | DIV-VAR-1: is this node a `/` or `mod` by a divisor that is not ground?
isVarDivNode :: Name -> [Expr] -> Bool
isVarDivNode op args
  | op `Set.member` exactDivBuiltins, [_, d] <- args = isNothing (groundIntR d)
  | otherwise = False

-- | DIV-VAR-1: the term of such a node.
varDivTerm :: Name -> FQPred -> FQPred -> FQPred
varDivTerm op = FQBinArith (if op == builtinSpelling BDiv then FQDiv else FQMod)

-- | CLAUSE-WELLDEF-1 (§4.1.1, W7): the one clause traversal. It returns the
-- term that 'exprToPred' always returned and, beside it, the definedness
-- obligations @WD(C, e)@ of every partial builtin the term applies. A new
-- admitted form therefore cannot get a term without its obligation rule.
-- The context never changes the term or whether the clause translates.
exprToPredWDR :: [FQPred] -> Expr -> Maybe (FQPred, [WDObl])
-- UPPER-BINDER-VERIFY-1 (D8): every EVar is a variable. A bare nullary
-- constructor of a mixed/payload sum (MATCH-WIDEN Slice 1) reaches here as
-- @EApp c []@, which 'markCtorRefs' writes for a constructor name that no
-- binder in scope shadows, and the constructor clause below prints it as the
-- FQData nullary term. All-nullary-enum constructors are int tags already
-- ('desugarCtorValues'). A name's spelling decides nothing.
exprToPredWDR _ (EVar v) = Just (FQVar v, [])
exprToPredWDR _ (ELit (LitInt n)) = Just (FQLit n, [])
exprToPredWDR _ (ELit (LitBool True))  = Just (FQTrue, [])
exprToPredWDR _ (ELit (LitBool False)) = Just (FQFalse, [])
-- STRLIT (Stage 1): a string literal reflects to a content-interned nullary Str
-- constant. SOUND ONLY paired with injectStrLitDistinct, which conjoins pairwise
-- `/=` over occurring literal constants — the flip alone is UNSAFE-unsound (a model
-- identifying "a"="b" spuriously refutes; §6.1 F2). Term-vs-term string equality
-- already reflected; this closes the literal gap.
exprToPredWDR _ (ELit (LitString s)) = Just (FQApp (strlitConst s) [], [])
-- MINMAX-FRAG-1 residue: a contract call 'markIntBuiltins' marked as the builtin
-- reflects as the same `if` term a body call does. Only the internal name matches,
-- so an unmarked `min` (a user function, parameter or binder) still falls back.
exprToPredWDR c (EApp op args)
  | Just b <- T.stripPrefix intBuiltinTag op = do
      (ps, os) <- wdArgs c args
      t <- reflectIntBuiltin b ps
      pure (t, os)
-- | LEVER-A2.2 get-comparison bridge (well-sortedness): a bool-valued
-- @(map-get m k)@ compared against a bool literal reflects the value select
-- against the int-0/1 tag — @FQEq (Map_select …) (FQLit 0/1)@ — never the
-- ill-sorted @FQEq (Map_select …) FQTrue@. Either operand order. Sound and
-- context-free: the homogeneous @=@ typing (@("=", TFn [TVar "a", TVar "a"]
-- TBool)@ in TypeCheck.hs's @builtinEnv@) means a bool
-- literal opposite a map-get forces the map bool-valued. The value-range fact
-- (injectBoolValRangeFacts) supplies @0 ≤ v ≤ 1@ so a @/=@ here is exact, not a
-- ℤ over-approximation (professor review 2026-07-13). Must precede the generic
-- @=@/@/=@ clauses below. WD: the bridge changes the comparison term only; the
-- inner map-get keeps its obligation.
exprToPredWDR c (BCall op [l, r])
  | isEqNeq op, isMapGetHead l, ELit (LitBool b) <- r
      = (\(s, os) -> (FQBinPred (relOf op) s (FQLit (boolTag b)), os)) <$> exprToPredWDR c l
  | isEqNeq op, ELit (LitBool b) <- l, isMapGetHead r
      = (\(s, os) -> (FQBinPred (relOf op) (FQLit (boolTag b)) s, os)) <$> exprToPredWDR c r
  where
    relOf o  = if o == BNeq then FQNeq else FQEq
exprToPredWDR c (BCall op [l, r])
  | op == BGe = bin (FQBinPred FQGe)
  | op == BGt = bin (FQBinPred FQGt)
  | op == BLe = bin (FQBinPred FQLe)
  | op == BLt = bin (FQBinPred FQLt)
  | op == BEq = bin (FQBinPred FQEq)
  | op == BNeq = bin (FQBinPred FQNeq)
  | op == BAdd = bin (FQBinArith FQAdd)
  | op == BSub = bin (FQBinArith FQSub)
  -- SIGMA-CONST-ARITH-1: an admitted constant-linear `*`, `/` or `mod` (a ground
  -- term, a numeral coefficient, or a numeral divisor > 0) reflects; every
  -- other form refuses on the next line, with its label unchanged. WD: the
  -- divisor is a positive constant, so the arm adds no obligation; the
  -- dividend's own obligations ride the writer-shaped @tr@.
  | Just m <- constArithR tr op [l, r] = let (os, mp) = m in (\p -> (p, os)) <$> mp
  -- MUL-VAR-1: a product of two non-constant terms reflects as written. It
  -- never reaches the solver as `*`: 'productPass' rewrites the constraint
  -- into its normal form. `*` is total, so the arm adds no obligation.
  | op == BMul = bin (FQBinArith FQMul)
  -- DIV-VAR-1: `/` and `mod` by a divisor that is not ground reflect as
  -- written; 'productPass' rewrites the constraint. WD: the operands'
  -- obligations, then `d >= 1` in this context.
  | isVarDivNode (builtinSpelling op) [l, r] = do
      (a, oa) <- exprToPredWDR c l
      (b, ob) <- exprToPredWDR c r
      pure (varDivTerm (builtinSpelling op) a b, oa ++ ob ++ [WDObl c (partialPre (PDivVar b)) (BCall op [l, r])])
  -- non-linear ops: reject
  | op `elem` [BMul, BDiv, BMod] = Nothing
  where
    bin f = do
      (a, oa) <- exprToPredWDR c l
      (b, ob) <- exprToPredWDR c r
      pure (f a b, oa ++ ob)
    tr e = case exprToPredWDR c e of
      Just (p, os) -> (os, Just p)
      Nothing      -> ([], Nothing)
-- WD: an `and` operand is evaluated only when the earlier ones held, an `or`
-- operand only when they failed. The arm maps a list, so the walk folds left
-- to right.
exprToPredWDR c (BCall BAnd args) = (\(ps, os) -> (FQAnd ps, os)) <$> wdSeq id c args
exprToPredWDR c (BCall BOr  args) = (\(ps, os) -> (FQOr  ps, os)) <$> wdSeq FQNot c args
exprToPredWDR c (BCall BNot [a])  = wd1 c a FQNot
-- IMPL-SUGAR: (=> p q) and (<=> p q) are pure sugar. Desugar here (VC-emission
-- only) to the or/not/and forms; the resulting FQ is byte-identical to writing
-- the expansion by hand. The AST retains =>/<=> (round-trip + schema).
-- WD: `=>` reuses the `or` rule, which walks q under ¬¬⟦p⟧. `<=>` must not:
-- the generated `==` on Bool evaluates both operands, so each is walked on the
-- source form under the incoming context, and the obligations of the
-- desugared walk are discarded. Both lists are lazy, so 'exprToPred' pays for
-- one walk only.
exprToPredWDR c (BCall BImplies  [p, q]) = exprToPredWDR c (BCall BOr [BCall BNot [p], q])
exprToPredWDR c (BCall BIff [p, q]) = do
  (t, _) <- exprToPredWDR c
              (BCall BAnd [BCall BOr [BCall BNot [p], q], BCall BOr [BCall BNot [q], p]])
  pure (t, maybe [] snd (exprToPredWDR c p) ++ maybe [] snd (exprToPredWDR c q))
-- NIW (v0.12): measure-class applications → uninterpreted-function terms.
-- The argument is a WF base term (REF-META-3 M3); exprToPred (EVar v) = FQVar v
-- carries it through unconditionally. Range facts (m t >= 0) are injected
-- centrally at addConst, not here. Only string-length / list-length are admitted.
exprToPredWDR c (BCall BStringLength [a]) = wd1 c a (\x -> FQApp "strLen"  [x])
exprToPredWDR c (BCall BListLength   [a]) = wd1 c a (\x -> FQApp "listLen" [x])
-- AoC B5 (edge case 6; professor consult, condition 2): a binary
-- `string-concat` reflects onto the uninterpreted symbol `llmllStrCat`, the
-- same symbol the body arm's reflection part names. Total, so no obligation;
-- the operands' own obligations ride along. Its length lemma reaches a
-- constraint through the clause injector ('injectRangeFactsLabeledWith',
-- family string-concat-length). A refutation resting on the symbol is marked
-- by clause 1 ('clause1SeedUFs'). No other builtin gets a clause arm here;
-- `string-concat-many` (three or more arguments) stays outside the fragment.
exprToPredWDR c (BCall BStringConcat [a, b]) =
  (\(ps, os) -> (FQApp "llmllStrCat" ps, os)) <$> wdSeq id c [a, b]
-- PAIR-RET: pair projections reflect to the native Pair2 selector terms, a pair
-- construction to the constructor. The product is the single-constructor restriction
-- of the COMP-4 datatype class (§5.3.3): the valid tester makes selectors total and
-- fully determined, so selector-in-goal is sound with no under-specified region
-- (professor adjudication). Symbols are namespaced (`pair2`) to avoid collision with a
-- user sum whose `Pair` constructor COMP-4 lowercases to `pair`.
exprToPredWDR c (BCall BFirst  [a]) = wd1 c a (\x -> FQApp "pair2_0" [x])
exprToPredWDR c (BCall BSecond [a]) = wd1 c a (\x -> FQApp "pair2_1" [x])
exprToPredWDR c (EPair a b)         = (\(ps, os) -> (FQApp "pair2" ps, os)) <$> wdArgs c [a, b]
-- LEVER-A1 (proposal §4): the bytes-op family reflects into the array theory —
-- bytes-length to the bytesLen UF (grounded per binder by the family-1 binder
-- fact), bytes-get/bytes-set to the interpreted select/store. Exact reflections
-- (§6.1). The MAP ops are deliberately ABSENT (stage A2): a contract mentioning
-- one falls to the catch-all below → contract-only fallback, per the
-- exact-reflection rule. These cases fire only when the ops occur, so every
-- op-free contract translates byte-identically.
-- WD: bytes-get and bytes-set are partial; each adds π_f after its operands'.
exprToPredWDR c (BCall BBytesLength [b]) = wd1 c b (\x -> FQApp "bytesLen" [x])
exprToPredWDR c e@(BCall BBytesGet [b, i]) = do
  (x, ob) <- exprToPredWDR c b
  (y, oi) <- exprToPredWDR c i
  pure (FQApp "Map_select" [x, y], ob ++ oi ++ [WDObl c (partialPre (PBytesGet x y)) e])
exprToPredWDR c e@(BCall BBytesSet [b, i, v]) = do
  (x, ob) <- exprToPredWDR c b
  (y, oi) <- exprToPredWDR c i
  (z, ov) <- exprToPredWDR c v
  pure (FQApp "Map_store" [x, y, z], ob ++ oi ++ ov ++ [WDObl c (partialPre (PBytesSet x y z)) e])
-- BITWISE-1: the exact forms ('bitExact'), each with a WD obligation over its
-- operand. Every other bit form, and both character builtins (D4), reach the
-- catch-all: the clause falls back with its `app:<name>` label.
exprToPredWDR c e@(BNamed op args)
  | Just form <- bitExactR op args = do
      (x, ox) <- exprToPredWDR c (bitExactOperand form)
      pure (bitExactTerm form x, ox ++ [WDObl c (partialPre (PBitNonNeg x)) e])
-- LEVER-A2 (proposal §4): the map ops reflect via the two-array encoding —
-- presence is the int-0/1 array (Rev 1.1), so `(map-has m k)` is the equation
-- `Map_select(m$has, k) = 1` and `(map-get m k)` reads the value array. The
-- map argument threads as a component PAIR (mapPairTermsC): variable roots
-- resolve to the split binders (guaranteed in scope by the activation gate +
-- mapClauseBlocked), map-put chains to paired stores, map-empty to const
-- arrays. A bare map-put/map-empty NOT under map-has/map-get (e.g. a
-- whole-structure equality) has no standalone case → falls back (review F1).
-- A2.2-string (map-empty lift): a DIRECT get/has on (map-empty) is degenerate
-- (an always-absent read) and its int-default encoding meets Str contexts
-- ill-sorted (elaborator crash) — route to fallback. Put-chains over map-empty
-- stay admitted (element sort inferred from the put value).
-- WD: map-has is total; map-get adds π_map-get over the has-array of the same
-- pair. Both walk the map argument's put keys and values ('mapPairTermsCWD').
exprToPredWDR _ (BCall BMapHas [mE, _]) | isMapEmptyE mE = Nothing
exprToPredWDR _ (BCall BMapGet [mE, _]) | isMapEmptyE mE = Nothing
exprToPredWDR c (BCall BMapHas [mE, kE]) = do
  (h, _, om) <- mapPairTermsCWD c mE
  (k, ok) <- exprToPredWDR c kE
  pure (FQBinPred FQEq (FQApp "Map_select" [h, k]) (FQLit 1), om ++ ok)
exprToPredWDR c e@(BCall BMapGet [mE, kE]) = do
  (h, vl, om) <- mapPairTermsCWD c mE
  (k, ok) <- exprToPredWDR c kE
  pure (FQApp "Map_select" [vl, k], om ++ ok ++ [WDObl c (partialPre (PMapGet h k)) e])
-- COMP-4-RESULT: the Result builtins `ok`/`err` are lowercase, so the uppercase-ctor
-- clause below misses them; reflect them explicitly into the native `Result` datatype
-- constructor terms (closes the COMP-4 (a) drift for the Result builtin).
exprToPredWDR c (BCall BOk  [e]) = wd1 c e (\x -> FQApp "ok"  [x])
exprToPredWDR c (BCall BErr [e]) = wd1 c e (\x -> FQApp "err" [x])
-- COMP-4 (a): a constructor application (uppercase head) in a contract reflects
-- into the native FQData constructor term — so a post `result = Rejected reason`
-- discharges by constructor equality.
exprToPredWDR c (EApp ctor args)
  | isUpperCtorHead ctor = (\(ps, os) -> (FQApp (fqCtorSym ctor) ps, os)) <$> wdArgs c args
-- MATCH-POST-1: `(is-ok x)` is the Success test of the match encoding below,
-- `x = ok (ok_0 x)`. The argument must be a Result-sorted variable;
-- 'clauseMatchUnsafe' refuses the clause otherwise.
exprToPredWDR _ (BCall BIsOk [EVar x]) =
  Just (FQBinPred FQEq (FQVar x) (FQApp "ok" [FQApp "ok_0" [FQVar x]]), [])
-- MATCH-POST-1: a `match` on a variable in a contract clause reflects as a
-- conjunction of first-match implications, one per arm. The arm test is
-- constructor equality over the datatype's own selectors,
-- `x = Cₖ (Cₖ_0 x) …`, so no tester symbol is needed; a payload variable
-- becomes its selector term. A wildcard or variable arm takes what the earlier
-- arms leave.
--
-- This function has no types, and a callee post reaches it at every call site,
-- so it refuses the shapes whose scrutinee cannot be a native datatype: a match
-- with no payload pattern (an all-nullary enum is int-tag encoded, and `x = ctor`
-- would be ill-sorted). The Result patterns `Success`/`Error` name the declared
-- `ok`/`err` constructors. A recursive sum's constructor does NOT stay an
-- unbound symbol: its data declaration is fieldless ('typeSorts'), so applying
-- it to an argument is an arity error in the solver, and an undeclared
-- `ctor_*` symbol is declared by 'measureConstant' at its default sort.
-- FQ-FREEVAR-GUARD-1 withdraws neither (CTOR-FIELD-SORT-1 finding F1).
--
-- WD: arm i is walked under C ∧ test_i ∧ ⋀_{j<i} ¬test_j. The body is walked
-- under an empty context and its obligations take the arm's selector
-- substitution, as its term does; the outer C is prepended unsubstituted, so a
-- payload name never captures an outer variable.
--
-- Every arm must be bool (D4 of AoC S1, B5-ADV-RESIDUE-1 item 2): the
-- encoding above is a conjunction of implications, so it is only a
-- predicate when each arm term is one. An int, string or other value arm
-- would put a non-bool term in an `||` and the solver rejects the whole
-- file. Each arm's term is read before the selector substitution by
-- 'clauseMatchArmSort'; the match translates only when every arm is decided
-- bool or an undecided variable and at least one arm is decided (the
-- 'clauseIfSort' rule). Otherwise it refuses: the clause falls back per
-- function with `match`.
exprToPredWDR c (EMatch (EVar x) arms@(_:_))
  | any payloadPat (map fst arms)
  = do (ps, os, ds) <- go [] arms
       if or ds then Just (FQAnd ps, os) else Nothing
  where
    payloadPat (PConstructor _ (_:_)) = True
    payloadPat _                      = False
    ctorSym "Success" = "ok"
    ctorSym "Error"   = "err"
    ctorSym k         = fqCtorSym k
    armObl sub armCtx (WDObl ctx g op) =
      WDObl (c ++ armCtx ++ map (applySubst sub) ctx) (applySubst sub g) op
    go _ [] = Just ([], [], [])
    go prior ((pat, body) : rest) = case pat of
      PConstructor k ps | all isBinderPat ps -> do
        let sym  = ctorSym k
            sels = [ FQApp (sym <> "_" <> T.pack (show i)) [FQVar x]
                   | i <- [0 .. length ps - 1] ]
            test = FQBinPred FQEq (FQVar x) (FQApp sym sels)
            sub  = Map.fromList [ (v, s) | (PVar v, s) <- zip ps sels ]
        (p0, o) <- exprToPredWDR [] body
        d <- clauseMatchArmSort p0
        let p = applySubst sub p0
        (ts, os, ds) <- go (prior ++ [test]) rest
        pure ( FQOr (FQNot test : prior ++ [p]) : ts
             , map (armObl sub (test : map FQNot prior)) o ++ os
             , d : ds )
      PWildcard -> do
        (p, o) <- exprToPredWDR [] body
        d <- clauseMatchArmSort p
        Just ([FQOr (prior ++ [p])], map (armObl Map.empty (map FQNot prior)) o, [d])
      PVar v -> do
        let sub = Map.singleton v (FQVar x)
        (p0, o) <- exprToPredWDR [] body
        d <- clauseMatchArmSort p0
        Just ([FQOr (prior ++ [applySubst sub p0])], map (armObl sub (map FQNot prior)) o, [d])
      _ -> Nothing
    isBinderPat (PVar _)  = True
    isBinderPat PWildcard = True
    isBinderPat _         = False
-- CONTRACT-IF-1 (AoC B4, plan D7): an `if` in a clause, at int or bool only.
-- WD (CLAUSE-WELLDEF-1, the 'wdSeq' discipline): the guard is evaluated under
-- the incoming context C, the then arm only when the guard held (C ++ [G]),
-- the else arm only when it failed (C ++ [¬G]). So each arm's definedness
-- obligation is owed under its own branch condition and the guard's under C.
-- The sort is read from the arm terms (this walk has no sort env): see
-- 'clauseIfSort'. An int `if` is 'FQIte'; a bool `if` is
-- @(¬G ∨ A) ∧ (G ∨ B)@, the implication form of 'assumedPostWD' and
-- BYTES-TABULATE, never 'FQImplies' (the predicate walkers 'appNames',
-- 'collectApps' and 'predHasDataTerm' do not enter it) and never 'FQIte' at
-- bool. Any other sort refuses, so the clause falls back with `if`.
exprToPredWDR c (EIf g a b) = do
  (gt, og) <- exprToPredWDR c g
  (at, oa) <- exprToPredWDR (c ++ [gt]) a
  (bt, ob) <- exprToPredWDR (c ++ [FQNot gt]) b
  s <- clauseIfSort at bt
  let t = case s of
        ClauseIfInt  -> FQIte gt at bt
        ClauseIfBool -> FQAnd [FQOr [FQNot gt, at], FQOr [gt, bt]]
  pure (t, og ++ oa ++ ob)
-- A builtin used as a value prints as the variable of its name, as the source
-- wrote it.
exprToPredWDR _ (EPrim _ (PrimSrc FormVar v) _) = Just (FQVar v, [])
exprToPredWDR _ _ = Nothing  -- lambda, let, etc. → not in QF linear arith

-- | CONTRACT-IF-1 (plan D7): the sort of a clause `if`, read from its arm
-- terms only. An arm is decided int when it is a literal, an arithmetic term,
-- a length measure or an 'FQIte' ('FQIte' is int-only, so a marked
-- @(max a b)@ arm is int); decided bool when it is a truth constant, a
-- comparison, a negation, a conjunction or a disjunction; undecided when it is
-- a bare variable. Any other arm term refuses. The `if` translates when at
-- least one arm is decided and the decided arms agree: the type checker gives
-- an undecided variable arm the same type. Two variable arms refuse.
data ClauseIfSort = ClauseIfInt | ClauseIfBool deriving (Eq, Show)

clauseIfSort :: FQPred -> FQPred -> Maybe ClauseIfSort
clauseIfSort a b = case (armSort a, armSort b) of
  (Just (Just s), Just (Just s')) | s == s' -> Just s
  (Just (Just s), Just Nothing)             -> Just s
  (Just Nothing,  Just (Just s))            -> Just s
  _                                         -> Nothing
  where
    -- Nothing: refuses; Just Nothing: undecided; Just (Just s): decided.
    armSort p = case p of
      FQLit _                    -> Just (Just ClauseIfInt)
      FQBinArith{}               -> Just (Just ClauseIfInt)
      FQIte{}                    -> Just (Just ClauseIfInt)
      FQApp f [_] | f `elem` ["strLen", "listLen", "bytesLen"]
                                 -> Just (Just ClauseIfInt)
      FQTrue                     -> Just (Just ClauseIfBool)
      FQFalse                    -> Just (Just ClauseIfBool)
      FQBinPred{}                -> Just (Just ClauseIfBool)
      FQNot _                    -> Just (Just ClauseIfBool)
      FQAnd _                    -> Just (Just ClauseIfBool)
      FQOr _                     -> Just (Just ClauseIfBool)
      FQVar _                    -> Just Nothing
      _                          -> Nothing

-- | B5-ADV-RESIDUE-1 item 2 (AoC S1, plan D4): the sort of one clause
-- `match` arm term, read before the selector substitution. @Just True@:
-- decided bool (a truth constant, a comparison, a negation, a conjunction or
-- a disjunction: the 'isBoolHead' set). @Just False@: undecided (a bare
-- variable, which the type checker gives the arms' common type). @Nothing@:
-- refuses. 'FQLit', 'FQBinArith' and 'FQIte' are int; an 'FQApp' is a
-- measure (`strLen`), a string operation (`strConcat`), a constructor or an
-- uninterpreted value, none of them bool in this encoding, so it refuses
-- too. `is-ok` and `map-has` translate to 'FQBinPred', so they stay decided.
clauseMatchArmSort :: FQPred -> Maybe Bool
clauseMatchArmSort p = case p of
  FQVar _ -> Just False
  _ | isBoolHead p -> Just True
    | otherwise    -> Nothing

-- | CLAUSE-WELLDEF-1: walk a list of operands under one context (a total
-- application: the union of the operands' obligations).
wdArgs :: [FQPred] -> [Expr] -> Maybe ([FQPred], [WDObl])
wdArgs c es = do
  rs <- mapM (exprToPredWDR c) es
  pure (map fst rs, concatMap snd rs)

-- | CLAUSE-WELLDEF-1: a total unary application.
-- | EXAMPLES-VERIFY-REGRESS-1: whether every conjunct of a definedness goal
-- is syntactically one of the conjuncts of the given facts (after flattening
-- `and` and removing double negation, which the `=>` and `or` walk adds).
-- Then @facts ⟹ goal@ holds propositionally, so the obligation needs no
-- solver call. Syntactic only: a goal entailed in any other way is emitted.
wdGoalInContext :: [FQPred] -> FQPred -> Bool
wdGoalInContext facts goal = all (`elem` known) (conjunctsOf goal)
  where
    known = concatMap conjunctsOf facts
    conjunctsOf p = case p of
      FQAnd ps         -> concatMap conjunctsOf ps
      FQNot (FQNot q)  -> conjunctsOf q
      FQTrue           -> []
      _                -> [p]

wd1 :: [FQPred] -> Expr -> (FQPred -> FQPred) -> Maybe (FQPred, [WDObl])
wd1 c a f = (\(x, os) -> (f x, os)) <$> exprToPredWDR c a

-- | CLAUSE-WELLDEF-1: the short-circuit fold of `and` (@id@) and `or`
-- (@FQNot@): each operand is walked under the context grown by the earlier
-- operands' terms, mapped by the given function.
wdSeq :: (FQPred -> FQPred) -> [FQPred] -> [Expr] -> Maybe ([FQPred], [WDObl])
wdSeq _ _ [] = Just ([], [])
wdSeq f c (a : as) = do
  (p, o) <- exprToPredWDR c a
  (ps, os) <- wdSeq f (c ++ [f p]) as
  pure (p : ps, o ++ os)

-- ---------------------------------------------------------------------------
-- FALLBACK-CENSUS-1: what refused a clause, and whether a body is a scaffold
-- ---------------------------------------------------------------------------

-- SHELL-FALLBACK-SILENT-1: 'hasHole' moved to LLMLL.Syntax and is re-exported
-- above. Its own note already said the emitter and the report must share ONE
-- walker; the checker's W-MATCH-WILDCARD-PAYLOAD is the third consumer, and it
-- suppresses on a scaffold for the same reason this module reports
-- 'FallbackHole' rather than 'FallbackBody' for one.

-- | FALLBACK-CENSUS-1 (triage item ii): the constructs that refused a contract
-- clause.
--
-- Over the 17 hole-free example programs that fall back, 51 of 61 entries were
-- the post leaving the fragment, so "contract-post-outside-fragment" is the
-- biggest bucket and says nothing about WHICH vocabulary is missing. This walk
-- reports the MINIMAL refusing sub-terms: a node whose own translation fails
-- while every child translates is the refusal, and the walk does not descend
-- past it. A clause that translates reports nothing.
--
-- The labels are a closed vocabulary over the clause vocabulary, so a histogram
-- over runs has buckets that do not drift, on the same reasoning as
-- 'FallbackCause'. A guard refusal is invisible here (the clause translates and
-- a typing guard refuses it), so those labels are attached at the guard leg
-- instead.
refusedConstructsR :: Expr -> [Text]
refusedConstructsR e
  | isJust (exprToPredR e) = []
  | otherwise = case concatMap refusedConstructsR (subExprs e) of
      [] -> [constructLabel e]
      rs -> nubOrd rs
  where
    nubOrd = Set.toAscList . Set.fromList

-- | The immediate sub-expressions of an expression.
subExprs :: Expr -> [Expr]
subExprs (EApp _ args)    = args
subExprs (EPrim _ _ args)     = args
subExprs (EIf c t e)      = [c, t, e]
subExprs (ELet bs body)   = [ e | (_, _, e) <- bs ] ++ [body]
subExprs (EMatch s arms)  = s : map snd arms
subExprs (EPair a b)      = [a, b]
subExprs (EAwait e)       = [e]
subExprs (ELambda _ body) = [body]
subExprs (EDo steps)      = map dsExpr steps
subExprs (ELit _)         = []
subExprs (EVar _)         = []
subExprs (EHole _)        = []

-- | The census label for one refusing node. Nonlinear operators are named
-- individually because they are the class 'LLMLL.md' §5.3.3 excludes by name;
-- every other application is named by its callee, which is what a reader needs
-- to decide whether the vocabulary is worth widening.
constructLabel :: Expr -> Text
constructLabel (EApp op args)
  | Just h <- T.stripPrefix boundHeadTag op = appLabel h args  -- UPPER-BINDER-VERIFY-1
  | otherwise                               = appLabel op args
constructLabel (EPrim _ (PrimSrc FormVar v) _)      = constructLabel (EVar v)
constructLabel (EPrim _ (PrimSrc _ op) args)        = appLabel op args
constructLabel (EIf _ _ _)     = "if"
constructLabel (ELet bs _)
  | any keptPattern bs         = "let-pattern"  -- LET-PAT-HANG-1
  | otherwise                  = "let"
constructLabel (EMatch _ _)    = "match"
constructLabel (EPair _ _)     = "pair"
constructLabel (EAwait _)      = "await"
constructLabel (ELambda _ _)   = "lambda"
constructLabel (EDo _)         = "do"
constructLabel (EHole _)       = "hole"
constructLabel (EVar _)        = "var"
constructLabel (ELit (LitFloat _))  = "lit:float"
constructLabel (ELit (LitUnit))     = "lit:unit"
constructLabel (ELit _)             = "lit"

-- | SHELL-FALLBACK-SILENT-1: what refused a BODY, as a closed label set.
--
-- 'refusedConstructs' can walk the contract side because 'exprToPred' is pure,
-- seedless, and a clause binds only @result@ and the parameters. The body side
-- is not like that: 'bodyToPredFromR' threads a seed counter, a SortEnv, a
-- RefEnv and a ScrutTags map, and @let@ and @match@ introduce binders. Re-running
-- the translator on a sub-expression would report a spurious refusal on every arm
-- body that mentions its own payload binder, because that binder is not in a
-- standalone SortEnv. So this walk does NOT re-enter the translator.
--
-- It answers three bounded questions instead, from the alias map and the
-- parameter list the emitter already holds, and falls through to
-- 'constructLabel' for everything else.
--
-- This APPROXIMATES the translator's refusal and can name a construct that is
-- not the one 'bodyToPredM' refused. Two properties bound that: it runs only
-- after a real refusal, so it never invents one; and its labels are closed, so
-- the census histogram in scripts/fallback_census.py keeps stable buckets. The
-- exact alternative is a reason at each of 'bodyToPredM''s Nothing returns,
-- which is about forty clauses and is not worth it for the measured population.
--
-- FALLBACK-ATTRIB-1: with no match label, the label is the innermost term that
-- refused ('innerRefusals'), not the root. A root `if` or `let` was named for a
-- body whose only refusal was a `*` in one branch. The root label stays as the
-- last resort, so the walk never drops a refusal.
bodyRefusalLabelsR :: AliasMap -> [(Name, Type)] -> Set.Set Name -> Expr -> [Text]
bodyRefusalLabelsR aliases params callees body =
  case concatMap matchLabels (matchSites body) of
    [] -> case innerRefusals callees
                 (markIntBuiltinsR (Set.fromList (map fst params) `Set.union` callees) body) of
            []   -> [constructLabel body]
            lbls -> Set.toAscList (Set.fromList lbls)
    lbls -> Set.toAscList (Set.fromList lbls)
  where
    -- Does THIS match's scrutinee carry a payload the fragment cannot admit?
    -- Scoped to the scrutinee, not to the whole parameter list, so a function
    -- with one admissible match and one inadmissible match labels each correctly.
    -- Seeding is param-scoped ('adtKeys'), so a match on a let-bound sum is not
    -- seeded either; that case reports 'match-arm-shape' rather than claiming a
    -- payload sort is at fault.
    inadmissibleScrutinee (EVar v) =
      or [ not (admissiblePayload aliases pt)
         | (p, t) <- params, p == v
         , TSumType ctors <- [resolveAliasTy aliases t]
         , (_, Just pt) <- ctors ]
    inadmissibleScrutinee _ = False
    -- The wildcard label is gated on REPAIRABILITY, the same predicate the
    -- checker's W-MATCH-WILDCARD-PAYLOAD uses. A match that holds a wildcard
    -- payload AND something else the fragment refuses (a multi-payload arm, say)
    -- is not repaired by binding, so it is arm-shape and must not be labelled as
    -- though one edit fixed it.
    matchLabels (scr, arms)
      | repairableWildcardArms arms      = ["match-wildcard-payload"]
      | isJust (classifyResultArms arms) = []
      | Just (ctorArms, _) <- classifyNArmAdtArms arms
      , not (null ctorArms) =
          [ "match-payload-sort" | inadmissibleScrutinee scr ]
      | otherwise = ["match-arm-shape"]

-- | FALLBACK-ATTRIB-1: the innermost terms of a body that 'exprToPred' refuses.
-- In a tail position (the body, a branch, a `let` binding or body, an arm, a
-- pair component), `if`, `let`, `match` and `pair` are walked through, because
-- 'bodyToPredM' admits them there and 'exprToPred' does not. In an argument
-- position `let`, `match` and `pair` are not; an `if` is walked through there
-- too, since 'aNormalizeBody' lifts it to a fresh `let` (IF-ARG-1, AoC B4 R1),
-- so `(+ (if c 1 2) 3)` names nothing and its root label is the last resort. A call that
-- 'bodyToPredM' admits and 'exprToPred' refuses is walked through anywhere: a
-- callee of the contract environment (which holds the function-typed
-- parameters, FN-PARAM-UF-1) and a builtin 'markIntBuiltins' marked, `compare`
-- included. Any other refused node is labelled by its innermost refused
-- children, and by itself when it refuses without them.
innerRefusals :: Set.Set Name -> Expr -> [Text]
innerRefusals callees = tailR
  where
    tailR e = case e of
      EIf c t f      -> argR c ++ tailR t ++ tailR f
      -- LET-PAT-HANG-1: a kept pattern refuses the `let` by itself.
      ELet bs b      -> [ constructLabel e | any keptPattern bs ]
                        ++ concatMap tailR ([ x | (_, _, x) <- bs ] ++ [b])
      EMatch sc arms -> argR sc ++ concatMap (tailR . snd) arms
      EPair a b      -> tailR a ++ tailR b
      _              -> argR e
    argR e = case e of
      -- IF-ARG-1 (AoC B4 R1): an `if` in argument position is lifted to a
      -- fresh `let`, so it is walked like a tail `if` and is not itself named.
      EIf c t f -> argR c ++ tailR t ++ tailR f
      EApp f as | admitted f -> concatMap argR as
      _ | isJust (exprToPredR e) -> []
        | otherwise ->
            let rs = concatMap argR (subExprs e)
                silent = null rs && not (any holdsArgIf (subExprs e))
            in [ constructLabel e | silent || isNothing (exprToPredR (plugArgs e)) ] ++ rs
    -- A node is named beside its refused arguments when it still refuses with
    -- each of them replaced by a variable: `(unwrap-or (ok (if c a b)) 0)`
    -- names only `unwrap-or`, since the lifted `if` is a variable after R1
    -- (IF-ARG-1), and `(ok (if c a b))` alone names nothing. An argument that
    -- holds an argument-position `if` refuses 'exprToPred' without a label of
    -- its own, so it does not by itself name its parent.
    plugArgs e = case e of
      EApp f as -> EApp f (map plug as)
      EPrim p s as -> EPrim p s (map plug as)
      _         -> e
    plug a = case a of
      EIf{} -> EVar "fat$arg"
      _ | isJust (exprToPredR a) -> a
        | otherwise             -> EVar "fat$arg"
    holdsArgIf a = case a of
      EIf{}     -> True
      EApp _ as -> any holdsArgIf as
      EPrim _ _ as -> any holdsArgIf as
      EPair x y -> holdsArgIf x || holdsArgIf y
      _         -> False
    admitted f = f `Set.member` callees || intBuiltinTag `T.isPrefixOf` f
                 || isReflectedCompare f

-- | Label an application node. 'map-has' and 'map-get' on '(map-empty)' are
-- refused by 'exprToPred' with their children translating, so they surface
-- here under their own names rather than as a bare callee.
appLabel :: Name -> [Expr] -> Text
appLabel op args
  | op `elem` nonlinearOps            = "nonlinear:" <> op
  | Just o <- T.stripPrefix shadowedDivTag op = "nonlinear:" <> o
  | op `elem` map builtinSpelling [BMapHas, BMapGet]
  , (m:_) <- args, isMapEmptyE m      = "map-empty-operand:" <> op
  | otherwise                         = "app:" <> op
  where nonlinearOps = map builtinSpelling [BMul, BDiv, BMod]

-- | Extract qualifiers from an expression (auto-synthesis from pre/post).
-- Each atomic comparison at the top level becomes a qualifier template.
extractQualifiersR :: Map Text FQSort -> Text -> Name -> Expr -> [FQQualifier]
extractQualifiersR sortMap clause fnName expr =
  case exprToPredR expr of
    Nothing   -> []  -- non-linear, no qualifiers
    Just pred
      -- COMP-4 (a): a post referencing a datatype constructor (a non-measure
      -- FQApp) cannot become a qualifier — the ctor would be a free symbol
      -- ("Qualifier with free vars"). Qualifiers are optional inference hints;
      -- skipping is sound (the constraint still checks the post).
      -- LEVER-A2.1 disposition (the CLASSIFY-MEASURE watch-item): array-class
      -- preds (Map_select/Map_store/Map_default/bytesLen) are DELIBERATELY
      -- caught by this same guard — LLMLL's body VCs are fully path-enumerated
      -- (no kvars), so qualifiers only feed wf-constraint inference, and an
      -- array qualifier would carry theory symbols into exactly the
      -- free-symbol crash this guard exists to prevent. All A1/A2 cruxes
      -- discharge without array qualifiers; correct as-is, no change.
      | not (Set.null (appNames pred `Set.difference` Set.fromList ["strLen", "listLen"])) -> []
      -- MUL-VAR-1: a qualifier is a hint for kvar inference, and no emitted
      -- constraint holds a kvar. A clause with a product of two non-constant
      -- terms gives none, as before products translated, so no `*` of two
      -- variables reaches the solver through a qualifier.
      -- DIV-VAR-1: the same for a division by a divisor that is not ground.
      | hasProduct pred || hasVarDiv pred -> []
      | otherwise -> atomicQualifiers sortMap fnName clause pred

-- BOOL-FRAG (v0.14.15): sortMap carries each var's real FQSort (result + params);
-- a var absent from it defaults to FQInt (unchanged behavior for int-only preds).
atomicQualifiers :: Map Text FQSort -> Name -> Text -> FQPred -> [FQQualifier]
atomicQualifiers sortMap fn clause pred =
  case pred of
    FQBinPred op l r ->
      let vars = nubT (predVars l ++ predVars r)
          params = map (\v -> (v, Map.findWithDefault FQInt v sortMap)) ("v" : vars)
          qname  = "Q_" <> fn <> "_" <> clause <> "_" <> T.pack (show (hashPred pred))
      in [FQQualifier qname params pred]
    FQAnd ps -> concatMap (atomicQualifiers sortMap fn clause) ps
    FQOr  ps -> concatMap (atomicQualifiers sortMap fn clause) ps
    _ -> []

predVars :: FQPred -> [Text]
predVars (FQVar v)            = [v]
predVars (FQLit _)            = []
predVars FQTrue               = []
predVars FQFalse              = []
predVars (FQBinPred _ l r)   = predVars l ++ predVars r
predVars (FQBinArith _ l r)  = predVars l ++ predVars r
predVars (FQAnd ps)           = concatMap predVars ps
predVars (FQOr  ps)           = concatMap predVars ps
predVars (FQNot p)            = predVars p
predVars (FQKVar _ args)      = concatMap predVars args
predVars (FQApp _ args)       = concatMap predVars args  -- NIW: measure args carry the free vars
predVars (FQIte c a b)        = concatMap predVars [c, a, b]
predVars (FQImplies a b)      = predVars a ++ predVars b

-- | MAP-RET-POST-1: does this predicate read `result` through the split map
-- encoding? 'mapPairTermsC' rewrites a map-rooted contract term into the
-- component pair @result$has@ / @result$val@, and it does so UNCONDITIONALLY
-- for a variable root (:2204), where its body-channel sibling 'mapPairTermsB'
-- (:2238) first checks that the components are in scope. The contract channel
-- therefore names binders the emitter may never declare. This predicate is the
-- scope check the contract channel lacks, applied at the one site that knows
-- the answer: the generic body-VC path, after 'mapRetMode' has decided whether
-- the result binder is split or scalar.
--
-- Matched on the `result` root ONLY. A component rooted at a parameter is a
-- different question: parameter components are declared from the declared
-- parameter type, which is concrete by construction, so they cannot go
-- unbound by this mechanism.
mentionsResultComponents :: FQPred -> Bool
mentionsResultComponents p =
  any (`elem` ["result$has", "result$val"]) (predVars p)

nubT :: [Text] -> [Text]
nubT [] = []
nubT (x:xs) = x : nubT (filter (/= x) xs)

-- Simple hash for unique qualifier names (not cryptographic)
hashPred :: FQPred -> Int
hashPred = T.length . T.pack . show

-- ---------------------------------------------------------------------------
-- Body-VC translation engine (v0.8.0 BODY-VC-1, extended v0.9.0 COMP-1)
-- ---------------------------------------------------------------------------

-- | Pure entry point: translates a function body to a BodyVC tree.
-- Takes a seed counter value and a sort environment (built from int params).
-- Returns (updatedCounter, Maybe BodyVC). Nothing = unsupported expression.
--
-- v0.9.0: accepts ContractEnv and SCC set for compositional verification.
-- Pass Map.empty / Set.empty for leaf functions (backward compat).
-- | COMP-4 (b): the elimination-side refinement env. Keyed by the same
-- "<scrutinee>$<arm>" derived keys as the sort env; the value is the matched
-- arm payload's declared refinement as (bindingVar, pred). Read-only, seeded
-- once by the driver (bodyToPredFromR); threaded as a Reader context so the
-- bodyToPredM equations and their recursive calls are untouched.
type RefEnv = Map Name (Name, Expr)

-- | MATCH-WIDEN STRETCH (v0.14.12): scrutinee → (constructor → declaration-order tag).
-- Threaded so the int-tag discrimination guard uses a constructor's DECLARATION tag
-- (agreeing with the post's `=Ctor` desugar) rather than its arm position — otherwise a
-- match that reorders its arms false-refutes a scrutinee-constructor post.
type ScrutTags = Map Name (Map Name Int)

-- | CALLEE-DATA-SORT-1: callee name → the alias-aware sort of its return, for a
-- callee returning an admissible user sum (FQData) or an admissible Result.
-- 'bodyToPredM' has no AliasMap, and the alias-unaware 'typeToSort' sorts both
-- as int, so a caller bound the call result at int and a callee post naming a
-- constructor, `result = (Big n)`, crashed liquid-fixpoint ("The sort T is not
-- numeric"). The driver computes the map once from the AliasMap.
type CalleeSorts = Map Name FQSort

-- | MATCH-SCRUT-BIND: constructor → its sum's shape: the declaration-order
-- tags, the payload sort of each constructor whose payload is admissible, and
-- each constructor's declared datatype FIELD sort (as 'typeSorts' emits it).
-- The field map is EMPTY for a sum that reaches a recursive type by any path,
-- carriers included ('reachesRecursion'): an unused payload there keeps the
-- §5.3.3 firewall (ACR-3, ACR-8, ACR-9). A match whose scrutinee is not a
-- parameter has no driver-seeded keys; the translator reads the sum's shape
-- from its arm constructors instead. Unambiguous names only.
type CtorSums = Map Name (Map Name Int, Map Name FQSort, Maybe (Map Name FQSort))

-- | MATCH-SCRUT-BIND: what a match on a non-parameter scrutinee reads. The
-- constructor shapes, and the applied sort of each pair parameter the driver
-- DECLARES ('pairParams'). A declared pair can carry contract facts, so a
-- projection of it is bound to its term. The pair sorts are kept out of the
-- body SortEnv so no existing VC changes.
--
-- SCRUT-UNSEEDED-TAG-1: the third component is 'DeclTags', the declaration-order
-- tags of every sum, for a match on a scrutinee with no ScrutTags entry.
--
-- SCRUT-UNLINKED-REFUTE-1: the fourth component is 'CtorData', the datatype a
-- constructor term is sorted at when a @let@ binds it.
type MatchCtx = (CtorSums, SortEnv, DeclTags, CtorData)

-- | SCRUT-UNSEEDED-TAG-1: constructor → the declaration-order tag map of its
-- sum, for EVERY sum type with at least two constructors (all-nullary enums
-- included), as 'buildDeclTags' builds it from the AliasMap. Unlike 'CtorSums'
-- (payload sums only, which other code relies on), it carries only the tags.
-- A constructor declared by two distinct sums is left out.
type DeclTags = Map Name (Map Name Int)

-- | The declaration-order tags of a sum's constructor list: the map ScrutTags
-- gives a sum parameter ('scrutTagMap') and 'buildDeclTags' gives every sum.
declOrderTags :: [(Name, a)] -> Map Name Int
declOrderTags ctors = Map.fromList (zip (map fst ctors) [0 ..])

-- | SCRUT-UNSEEDED-TAG-1: the 'DeclTags' table.
buildDeclTags :: AliasMap -> DeclTags
buildDeclTags am =
  let sums    = nub [ ctors | TSumType ctors <- Map.elems am, length ctors >= 2 ]
      grouped = Map.fromListWith (++) [ (c, [declOrderTags ctors]) | ctors <- sums, (c, _) <- ctors ]
  in Map.fromList [ (c, tags) | (c, [tags]) <- Map.toList grouped ]

-- | SCRUT-UNLINKED-REFUTE-1: source constructor → the name of the datatype
-- its @data@ declaration prints, for every sum this file declares (the
-- @declaredSums@: the local ones and the reached imported ones, all declared
-- in this file's .fq; SCRUT-IMPORTED-TAG-1, plan D2). A @let@ binder
-- whose RHS is a constructor term is sorted at that datatype, so the match
-- elimination can link its tag to it with the @is$@ testers. An alias of a sum
-- (@(type Ct Bt)@) declares no datatype; its constructors are the sum's, so
-- they map to the sum's own name. An imported sum this file does not reach
-- (and so does not declare) is left out.
--
-- ADV-1: the table is read off the declarations 'typeSorts' prints, so its
-- datatype names ('declaredData') are exactly the @data@ declarations of the
-- emitted .fq. The is$ testers of a datatype outside it would be swept up as
-- measure constants and crash the solver.
type CtorData = Map Name Text

-- | SCRUT-UNLINKED-REFUTE-1: the 'CtorData' table.
buildCtorData :: AliasMap -> Set.Set Name -> CtorData
buildCtorData am localSums =
  Map.fromList [ (c, ddName d) | n <- Set.toList localSums
                               , Just body <- [Map.lookup n am]
                               , d <- typeSorts am localSums n body
                               , (c, _) <- ddCtors d ]

-- | XMOD-CTOR-POST-1 (AoC B2b, plan D3/Q4): the imported sums an entry module
-- REACHES, which its @.fq@ declares exactly as a local sum. Without a @data@
-- line an imported constructor term had no sort, and the solver stopped.
--
-- R0 is the sums declared (@STypeDef n (TSumType _)@) in a cached module and
-- not in the entry, for which one of these holds:
--
--   1. its name, bare or as @<path>.n@, occurs in a type of an entry statement
--      (parameter, return, @let@ or lambda annotation, entry type or alias
--      body, @for-all@ binding), resolved through the alias map;
--   2. one of its constructors, bare or qualified, occurs in an expression or a
--      pattern of an entry statement;
--   3. it occurs (through the alias map) in the parameter or return type of an
--      imported function that an entry statement calls, or one of its
--      constructors occurs in that function's contract.
--
-- R is R0 closed under "a constructor field of a sum in R names an imported
-- sum". Only reached sums are declared, so an unrelated imported sum cannot
-- bring a name collision into a file that never uses it. The result is in
-- ascending module-path order, then each module's statement order; one entry
-- per name, with the body the alias map holds (the body every other reader
-- sees).
reachedImportedSums :: AliasMap -> ModuleCache -> [Statement] -> [(Name, Type)]
reachedImportedSums am cache stmts =
  [ c | c@(n, _) <- candidates, n `Set.member` closed ]
  where
    mods = sortOn mePath (Map.elems cache)
    prefixOf m = T.intercalate "." (mePath m)
    modPrefixes = Set.fromList (map prefixOf mods)
    entryTypes = Set.fromList [ n | STypeDef n _ <- stmts ]
    entryFns = Set.fromList (mapMaybe defName' stmts)
    candidates = nubBy ((==) `on` fst)
      [ (n, body) | m <- mods, STypeDef n (TSumType _) <- meStatements m
                  , n `Set.notMember` entryTypes
                  , Just body@(TSumType _) <- [Map.lookup n am] ]
    candSet = Set.fromList (map fst candidates)
    ctorSums = Map.fromListWith Set.union
      [ (c, Set.singleton n) | (n, TSumType cs) <- candidates, (c, _) <- cs ]
    -- `lib2.Bt` / `lib2.Mu` name `Bt` / `Mu` when `lib2` is a cached module.
    unqual x = case T.breakOnEnd "." x of
      (pre, base) | not (T.null pre), not (T.null base)
                  , T.dropEnd 1 pre `Set.member` modPrefixes -> base
      _ -> x
    -- Rule 1 and 3: the candidate sums a type names, through aliases.
    sumsOfType :: Set.Set Name -> Type -> Set.Set Name
    sumsOfType seen t = case t of
      TCustom raw ->
        let n = if Map.member raw am then raw else unqual raw
        in if n `Set.member` seen then Set.empty
           else if n `Set.member` candSet then Set.singleton n
           else maybe Set.empty (sumsOfType (Set.insert n seen)) (Map.lookup n am)
      TList a          -> sumsOfType seen a
      TMap a b         -> sumsOfType seen a `Set.union` sumsOfType seen b
      TResult a b      -> sumsOfType seen a `Set.union` sumsOfType seen b
      TPair a b        -> sumsOfType seen a `Set.union` sumsOfType seen b
      TFn as r         -> Set.unions (map (sumsOfType seen) (r : as))
      TPromise a       -> sumsOfType seen a
      TDependent _ a _ -> sumsOfType seen a
      TSumType cs      -> Set.unions [ sumsOfType seen pt | (_, Just pt) <- cs ]
      _                -> Set.empty
    -- Every sub-expression of an expression, itself included.
    universe e = e : concatMap universe (subExprs e)
    exprTypes e = concat
      [ case x of
          ELet bs _     -> [ ty | (_, Just ty, _) <- bs ]
          ELambda ps _  -> map snd ps
          _             -> []
      | x <- universe e ]
    patCtors p = case p of
      PConstructor c ps -> unqual c : concatMap patCtors ps
      _                 -> []
    -- Rule 2: the candidate sums whose constructors an expression names.
    ctorRefs e = Set.unions
      [ Map.findWithDefault Set.empty (unqual c) ctorSums
      | c <- concat
          [ case x of
              EVar v       -> [v]
              EApp f _     -> [f]
              EMatch _ as  -> concatMap (patCtors . fst) as
              ELet bs _    -> concat [ patCtors p | (p, _, _) <- bs ]
              _            -> []
          | x <- universe e ] ]
    calls e = [ f | EApp f _ <- universe e ]
    defName' st = case st of
      SLetrec n _ _ _ _ _ -> Just n
      _ -> fmap (\(n, _, _, _, _) -> n) (normalizeDefStmt st)
    -- A definition's parameter types, return type, clause and body expressions.
    defParts st = case st of
      SLetrec _ ps r c d b -> Just (map snd ps, r, clauses c, d : [b])
      SDefShell _ ps r c b ds _ -> Just (map snd ps, r, clauses c, b : ds)
      _ -> fmap (\(_, ps, r, c, b) -> (map snd ps, r, clauses c, [b])) (normalizeDefStmt st)
    clauses c = catMaybes [contractPre c, contractPost c]
    stmtTypes st = case st of
      STypeDef _ b -> [b]
      SCheck p -> map snd (propBindings p) ++ exprTypes (propBody p)
      SDefInterface _ fns laws ->
        map snd fns ++ concat [ map snd (propBindings p) ++ exprTypes (propBody p) | p <- laws ]
      _ -> case defParts st of
             Just (pts, r, cs, es) -> pts ++ maybeToList r ++ concatMap exprTypes (cs ++ es)
             Nothing -> []
    stmtExprs st = case st of
      SCheck p -> [propBody p]
      SDefInterface _ _ laws -> map propBody laws
      SExpr e -> [e]
      _ -> maybe [] (\(_, _, cs, es) -> cs ++ es) (defParts st)
    entryExprs = concatMap stmtExprs stmts
    -- Rule 3: an imported definition an entry call names, bare (an opened
    -- import, when the entry defines no such name) or qualified.
    calledHeads = Set.fromList (concatMap calls entryExprs)
    importedCallees =
      [ st | m <- mods, st <- meStatements m, Just n <- [defName' st]
           , (n `Set.member` calledHeads && n `Set.notMember` entryFns)
             || ((prefixOf m <> "." <> n) `Set.member` calledHeads) ]
    rule1 = Set.unions (map (sumsOfType Set.empty) (concatMap stmtTypes stmts))
    rule2 = Set.unions (map ctorRefs entryExprs)
    rule3 = Set.unions
      [ Set.unions (map (sumsOfType Set.empty) (pts ++ maybeToList r))
          `Set.union` Set.unions (map ctorRefs cs)
      | st <- importedCallees, Just (pts, r, cs, _) <- [defParts st] ]
    r0 = Set.unions [rule1, rule2, rule3]
    -- Close under constructor fields.
    closed = go r0 (Set.toList r0)
    go acc [] = acc
    go acc (n : rest) =
      let new = case Map.lookup n am of
                  Just body -> sumsOfType Set.empty body `Set.difference` acc
                  Nothing   -> Set.empty
      in go (acc `Set.union` new) (Set.toList new ++ rest)

-- | ADV-1: the datatypes the emitted .fq declares with a @data@ declaration
-- of arity 0 (the sorts 'FQData' names), as 'CtorData' records them.
declaredData :: CtorData -> Set.Set Text
declaredData = Set.fromList . Map.elems

-- | The read-only context of the body translator.
--
-- DIV-POST-WD-EVIDENCE-1: the fifth component is the set of proved callees
-- ('emitProvedCallees'), read by 'assumedPostWD'.
--
-- CALLEE-POST-CTOR-EQ-1 (AoC B2b, D1): the sixth component is the caller's
-- 'CallCtorEqCtx', read by 'desugarCallCtorEq' at a user-call site.
type BodyCtx = (RefEnv, ScrutTags, CalleeSorts, MatchCtx, Set.Set Name, CallCtorEqCtx)

-- | CALLEE-POST-CTOR-EQ-1 (D1): what the call-site rewrite of a callee post
-- needs from the CALLER, fixed for the whole body.
--
--   * 'cceParams': the caller's parameter names.
--   * 'cceTags': the caller's FUNCTION-LEVEL 'ScrutTags' (the parameters the
--     body matches; 'scrutTagMap'). The BodyCtx 'ScrutTags' grows with every
--     matched binder ('local' in the n-ary match arm), so it is not used: a
--     matched @let@ binder must stay unassumed (review B2).
--   * 'cceNullary': each NULLARY constructor of a sum with at least two
--     constructors and at least one payload, mapped to its sum's
--     declaration-order tags. A constructor declared by two distinct sums is
--     left out.
--   * 'cceEnumArity' (SCRUT-CALL-ENUM-1, AoC B2b D9b): each callee whose
--     return type is an all-nullary enum (through aliases), mapped to the
--     enum's arity n. Its call-result binder gets the tag domain
--     @0 <= v <= n-1@. The body translator has no AliasMap, so the arity is
--     computed here, where the driver has one ('buildCallEnumArity').
data CallCtorEqCtx = CallCtorEqCtx
  { cceParams    :: Set.Set Name
  , cceTags      :: ScrutTags
  , cceNullary   :: Map Name (Map Name Int)
  , cceEnumArity :: Map Name Int
    -- DECREASES-IF-GUARD-1 guard half (AoC B4, operator decision (b)): the
    -- string and list parameters at their carrier sort (Str / Lst). Read by
    -- the guard channel only ('lengthGuardSorts'), never by the body sort env,
    -- so a string param used only in a length guard frees no other read.
  , cceGuardSorts :: SortEnv
    -- AoC B5 (LIST-TAIL-MATCH-1, plan D7): each parameter declared
    -- @list[int]@, @list[bool]@ or @list[string]@, at its element sort. The
    -- element payload of a @list-head@ / @list-nth@ match over such a
    -- parameter is declared at this sort; over any other list only an unused
    -- payload is admitted.
  , cceListElemSorts :: SortEnv
    -- SCRUT-RESULT-LET-1: the function's own post does not name @result@. Then
    -- a body that returns a let-bound `ok` or `err` keeps its body VC.
  , cceResultUnread :: Bool
    -- PAYLOAD-FACT-DROP-1: the declared type of each solver name in scope that
    -- has a known one (a parameter, a call result, a match payload, an alias or
    -- a projection of these), and the aliases to read it with.
  , cceAliases :: AliasMap
  , cceDecls   :: Map Name DeclTy
  }

-- | No rewrite: every caller without the context ('bodyToPredFromRS').
emptyCallCtorEqCtx :: CallCtorEqCtx
emptyCallCtorEqCtx = CallCtorEqCtx Set.empty Map.empty Map.empty Map.empty Map.empty Map.empty False Map.empty Map.empty

-- | CALLEE-POST-CTOR-EQ-1: the 'CallCtorEqCtx' of a function with these
-- parameters and this function-level 'scrutTagMap'.
buildCallCtorEqCtx :: AliasMap -> [(Name, Type)] -> ScrutTags -> CallCtorEqCtx
buildCallCtorEqCtx am params stm =
  let sums    = nub [ ctors | TSumType ctors <- Map.elems am
                            , length ctors >= 2, any (isJust . snd) ctors ]
      grouped = Map.fromListWith (++)
                  [ (c, [(isNothing mp, declOrderTags ctors)]) | ctors <- sums, (c, mp) <- ctors ]
  in CallCtorEqCtx
       { cceParams  = Set.fromList (map fst params)
       , cceTags    = stm
       , cceNullary = Map.fromList [ (c, tags) | (c, [(True, tags)]) <- Map.toList grouped ]
       , cceEnumArity = Map.empty
       , cceGuardSorts = lengthCarrierSorts am params
       , cceListElemSorts = listElemSorts am params
       , cceResultUnread = False
       , cceAliases = am
       , cceDecls = Map.empty }

-- | AoC B5 (plan D7): the element sort of each @list[int]@, @list[bool]@ or
-- @list[string]@ parameter, for 'cceListElemSorts'.
listElemSorts :: AliasMap -> [(Name, Type)] -> SortEnv
listElemSorts am ps = Map.fromList
  [ (n, s) | (n, t) <- ps
  , TList e <- [resolveAliasTy am t]
  , Just s <- [elemSort (resolveAliasTy am e)] ]
  where
    elemSort TInt    = Just FQInt
    elemSort TBool   = Just FQBool
    elemSort TString = Just FQStr
    elemSort _       = Nothing

-- | DECREASES-IF-GUARD-1 guard half (AoC B4): the string and list parameters
-- of a function at their carrier sort, for 'cceGuardSorts'.
lengthCarrierSorts :: AliasMap -> [(Name, Type)] -> SortEnv
lengthCarrierSorts am ps = Map.fromList
  [ (n, s) | (n, t) <- ps
  , let s = typeToSort (resolveAliasTy am t)
  , s == FQStr || s == FQList ]

-- | DECREASES-IF-GUARD-1 guard half (AoC B4): the part of 'cceGuardSorts' a
-- guard may read: only a parameter that is the bare argument of a
-- @string-length@, @list-length@ or @string-empty?@ in this guard and that no
-- let has rebound ('env'). Joined to the guard's sort env after @se@ and the
-- pair map, so an entry already there wins.
lengthGuardSorts :: CallCtorEqCtx -> Map Name Name -> Expr -> SortEnv
lengthGuardSorts cc env g =
  Map.restrictKeys (cceGuardSorts cc)
    (Set.filter (`Map.notMember` env) (lenArgs g))
  where
    lenArgs e = case e of
      BCall b [EVar v] | b `elem` [BStringLength, BListLength, BStringEmptyP]
                      -> Set.singleton v
      EApp _ as  -> Set.unions (map lenArgs as)
      EPrim _ _ as   -> Set.unions (map lenArgs as)
      EIf c a b  -> Set.unions (map lenArgs [c, a, b])
      _          -> Set.empty

-- | SCRUT-CALL-ENUM-1 (D9b): the arity of each contracted callee that returns
-- an all-nullary enum, read through aliases ('nullaryEnumArity'). Keyed as the
-- contract environment is, so a qualified callee (@col2.pick@) is found under
-- the name the call site looks up.
buildCallEnumArity :: AliasMap -> ContractEnv -> Map Name Int
buildCallEnumArity am cenv =
  Map.fromList [ (f, n) | (f, (_, _, Just rt)) <- Map.toList cenv
                        , Just n <- [nullaryEnumArity am rt] ]

bodyToPredFrom :: Int -> SortEnv -> ContractEnv -> Set.Set Name -> Expr -> (Int, Maybe BodyVC)
bodyToPredFrom seed sortEnv cenv sccSet expr =
  bodyToPredFromR seed sortEnv Map.empty Map.empty cenv sccSet expr

-- | COMP-4 (b): bodyToPredFrom with an explicit elimination-side RefEnv (and, MATCH-WIDEN
-- STRETCH, a ScrutTags map). The driver seeds RefEnv from refined-payload params and
-- ScrutTags from two-arm payload sums; existing callers use 'bodyToPredFrom' (both empty).
bodyToPredFromR :: Int -> SortEnv -> RefEnv -> ScrutTags -> ContractEnv -> Set.Set Name -> Expr -> (Int, Maybe BodyVC)
bodyToPredFromR seed sortEnv refEnv scrutTags =
  bodyToPredFromRS seed sortEnv refEnv scrutTags Map.empty (Map.empty, Map.empty, Map.empty, Map.empty) Set.empty

-- | CALLEE-DATA-SORT-1: 'bodyToPredFromR' with the callee return-sort map.
-- DIV-POST-WD-EVIDENCE-1: and the proved-callee set ('emitProvedCallees').
bodyToPredFromRS :: Int -> SortEnv -> RefEnv -> ScrutTags -> CalleeSorts -> MatchCtx -> Set.Set Name -> ContractEnv -> Set.Set Name -> Expr -> (Int, Maybe BodyVC)
bodyToPredFromRS seed sortEnv refEnv scrutTags calleeSorts matchCtx proved cenv sccSet expr =
  let scope      = Map.keysSet sortEnv `Set.union` Map.keysSet cenv
      (n, mVC)   = bodyToPredFromRSC seed sortEnv (Map.map resolveRef refEnv) scrutTags calleeSorts
                     matchCtx proved emptyCallCtorEqCtx (Map.map resolveSig cenv) sccSet
                     (resolveExprIn scope expr)
  in (n, legacyVC <$> mVC)

-- | CALLEE-POST-CTOR-EQ-1: 'bodyToPredFromRS' with the caller's 'CallCtorEqCtx'.
bodyToPredFromRSC :: Int -> SortEnv -> RefEnv -> ScrutTags -> CalleeSorts -> MatchCtx -> Set.Set Name -> CallCtorEqCtx -> ContractEnv -> Set.Set Name -> Expr -> (Int, Maybe BodyVC)
bodyToPredFromRSC seed sortEnv refEnv scrutTags calleeSorts matchCtx proved callCtorEq cenv sccSet expr =
  -- LEVER-A1: bytes-get/bytes-set join the ANF hoist set so a nested occurrence
  -- (argument/operator position) lifts into a let and threads its CallVC
  -- (pre obligation + exact-pinning post). Hoisting only fires on occurrence —
  -- byte-inert for every op-free body.
  -- LEVER-A2: map-get joins the hoist set (its presence pre needs the CallVC
  -- channel); map-put/map-empty deliberately do NOT (they stay inline so
  -- expandMapLets/mapPairTermsB thread them as component pairs). expandMapLets
  -- runs FIRST: pure map-typed lets substitute into their bodies, reducing the
  -- §5.1 pipeline shape to the composite form. Inert for map-let-free bodies.
  let callNames = anfCallNames cenv
      (result, finalCounter) = runStateFrom seed $ do
        expr' <- aNormalizeBodyR callNames (expandMapLets (Map.keysSet cenv) (resolveKnownResult (lowerPatternLets expr)))
        runReaderT (bodyToPredM Map.empty sortEnv cenv sccSet expr') (refEnv, scrutTags, calleeSorts, matchCtx, proved, callCtorEq)
  in (finalCounter, result)
  where
    -- Run a State Int computation with a given starting value.
    -- Returns (result, finalState).
    runStateFrom :: Int -> State Int a -> (a, Int)
    runStateFrom s action =
      let go = do { r <- action; c <- get; return (r, c) }
      in evalState go s

-- | Fresh name generator for alpha-renaming.
-- | FQ-NAME-COLLIDE-1: the refinement @{ v : s | v = t }@ that pins a binder
-- to its defining term. When @t@ names @v@ itself (a parameter called @v@), the
-- bound variable would capture it: @{ v : int | v = (v + 1) }@ is false and
-- makes the whole environment false, and @{ v : int | v = v }@ says nothing.
-- So the bound variable is @v@ unless @t@ names it, and otherwise the first of
-- @v0@, @v1@, ... that @t@ does not name. The text is unchanged whenever no
-- capture was present.
selfEqReft :: FQSort -> FQPred -> FQReft
selfEqReft srt t = FQReft w srt (FQBinPred FQEq (FQVar w) t)
  where
    -- 'predSymbols' returns printed names, and every candidate is printed as
    -- itself, so this compares what the solver reads. The list is infinite and
    -- 'named' finite, so a candidate always exists.
    named = predSymbols t
    w = case [ c | c <- "v" : [ "v" <> T.pack (show i) | i <- [0 :: Int ..] ]
                 , not (c `Set.member` named) ] of
          (c : _) -> c
          []      -> "v"

freshName :: MonadState Int m => Name -> m Text
freshName base = do
  n <- get
  put (n + 1)
  return ("_bv_" <> base <> "_" <> T.pack (show n))

-- | FN-SHADOW-1: the contract environment one function's emission reads.
-- Every name the function binds (its parameters, and each let, match-payload,
-- lambda and do binder in its body) is removed, because inside the function
-- such a name denotes the binder, not the top-level function.
scopedContractEnv :: ContractEnv -> [(Name, Type)] -> Maybe Expr -> ContractEnv
scopedContractEnv cenv params mBody =
  foldr Map.delete cenv
    (map fst params ++ maybe [] (Set.toList . localBinderNames) mBody)

-- | FN-PARAM-UF-1 (R2): the opaque callee entry of each function-typed
-- parameter: its parameter types (named @p$1 .. p$n@, never mentioned by a
-- clause), an empty contract, and its return type.
fnParamCallees :: AliasMap -> [(Name, Type)] -> ContractEnv
fnParamCallees aliases params = Map.fromList
  [ (p, ( [ (p <> "$" <> T.pack (show i), t) | (i, t) <- zip [1 :: Int ..] ts ]
        , Contract Nothing Nothing Nothing Nothing Nothing [] []
        , Just r ))
  | (p, pt) <- params
  , TFn ts r <- [resolveAliasTy aliases pt] ]

-- | FN-SHADOW-1: every name bound anywhere inside an expression by a let, a
-- match pattern, a lambda parameter or a do step.
localBinderNames :: Expr -> Set.Set Name
localBinderNames = go
  where
    go e = case e of
      ELet bs body  -> Set.unions (go body : [ Set.union (patVars p) (go r) | (p, _, r) <- bs ])
      EMatch sc arms -> Set.unions (go sc : [ Set.union (patVars p) (go a) | (p, a) <- arms ])
      ELambda ps b  -> Set.union (Set.fromList (map fst ps)) (go b)
      EDo steps     -> Set.unions [ Set.union (maybe Set.empty Set.singleton (dsName st)) (go (dsExpr st)) | st <- steps ]
      EApp _ as     -> Set.unions (map go as)
      EPrim _ _ as      -> Set.unions (map go as)
      EIf a b c     -> Set.unions (map go [a, b, c])
      EPair a b     -> Set.union (go a) (go b)
      EAwait a      -> go a
      _             -> Set.empty
    patVars p = case p of
      PVar v            -> Set.singleton v
      PConstructor _ ps -> Set.unions (map patVars ps)
      _                 -> Set.empty

-- | The call set 'aNormalizeBody' hoists: the contracted callees, the sealed
-- builtins whose pre rides a 'CallVC', and the bit, char and bytes calls.
-- AoC B4 R2: 'isPureIfArm' reads the same set, so the two never disagree on
-- what a call is.
anfCallNames :: ContractEnv -> Set.Set Name
anfCallNames cenv =
  Map.keysSet cenv `Set.union` anfBuiltinNames

-- | The builtin part of 'anfCallNames'. A builtin node is a call by this set
-- alone; a user head by the contract environment.
anfBuiltinNames :: Set.Set Name
anfBuiltinNames =
  Set.fromList (map builtinSpelling [BBytesGet, BBytesSet, BMapGet])
    `Set.union` bitCharCallNames `Set.union` bytesCallNames
    `Set.union` containerCallNames  -- AoC B5 (plan D5)

-- | AoC B4 R2 (PATH-CAP-TERM-1, if-term-proposal D1): may this part of a
-- let-bound `if` (its condition or an arm, after A-normalization) be joined
-- into one term? A syntactic whitelist: a variable, an int or bool literal,
-- the linear arithmetic, comparison and boolean operators over pure operands,
-- a `*` with a numeral coefficient, a length on a variable, and a marked
-- `min`/`max`/`abs` over pure operands. Everything else is not pure: a name
-- in the call set, `/` and `mod` (even by a constant), a map, bytes or string
-- access, a product of two variables, a `let`, `if`, `match`, lambda, pair,
-- string literal or constructor. Its translation therefore has no binding, no
-- obligation and no fact that a path would have to guard. The one predicate:
-- R2 and its unit tests both call it.
isPureIfArmR :: Set.Set Name -> Expr -> Bool
isPureIfArmR calls = go
  where
    go e = case e of
      ELit (LitInt _)       -> True
      ELit (LitBool _)      -> True
      EApp f as
        | f `Set.member` calls -> False
        | Just b <- T.stripPrefix intBuiltinTag f
        , b `elem` intBuiltinNames -> not (null as) && all go as
        | otherwise            -> False
      BCall b as            -> app b as
      VarLike _             -> True
      _                     -> False
    app b as
      | builtinSpelling b `Set.member` anfBuiltinNames
      , builtinSpelling b `Set.member` calls = False
      | b `elem` pureOps     = not (null as) && all go as
      | b == BMul            = isJust (constArithR (\_ -> Identity (Just FQTrue)) b as)
                                 && all go as
      | b `elem` [BStringLength, BListLength, BBytesLength]
      , [EVar _] <- as       = True
      | otherwise            = False
    pureOps = [ BAdd, BSub, BEq, BNeq, BLt, BLe, BGt, BGe, BNot, BAnd, BOr, BImplies ]

-- | AoC B4 R2 (if-term-proposal D16): the one term a pure let-bound `if`
-- denotes, with its sort, from the translated condition and arms. Only for
-- two arms with no binding ('SimpleVC' with an empty list), both at int or
-- both at bool by 'leafSort' over the current sort env ('predSortOf' would
-- call a bool variable int). At int the term is an @ite@. At bool it is
-- @((not c) || a) && (c || b)@: never an 'FQIte' at bool and never
-- 'FQImplies', which 'appNames', 'collectApps' and 'predHasDataTerm' do not
-- enter (the BYTES-TABULATE / 'assumedPostWD' implication form). Anything else
-- is 'Nothing', and the caller keeps the path split.
joinPureIf :: SortEnv -> FQPred -> BodyVC -> BodyVC -> Maybe (FQPred, FQSort)
joinPureIf se c (SimpleVC [] a) (SimpleVC [] b) =
  case (leafSort se a, leafSort se b) of
    (Just FQInt,  Just FQInt)  -> Just (FQIte c a b, FQInt)
    (Just FQBool, Just FQBool) -> Just (FQAnd [FQOr [FQNot c, a], FQOr [c, b]], FQBool)
    _                          -> Nothing
joinPureIf _ _ _ _ = Nothing

-- | A-normalization for the body-VC path. Lift user-function CALLS out of
-- argument / operator / pair-component / if-condition / match-scrutinee
-- positions into fresh @let@ bindings, so every call has an enclosing 'ELet'
-- for the emitter to thread its 'CallVC' continuation. Without this, a nested
-- call @(f (g x))@ hits 'bodyToPredM'\'s @translateCallArg@, which accepts only
-- a 'SimpleVC' argument and rejects the @(g x)@ 'CallVC' — falling the whole
-- call back to @asserted@. Calls in TAIL position (if-branches, let-body, the
-- final expr) and in let-rhs are left in place; the emitter already handles
-- those.
--
-- Identity on any expression with no call in argument position, so it never
-- perturbs a function that already verified body-faithfully. Uses the shared
-- alpha-renaming counter (runs before 'bodyToPredM', which continues it).
--
-- AND-GUARD-PRE-1: `and`, `or` and `=>` evaluate a later operand only when the
-- earlier ones do not decide the result (CodegenHs 'esLazyOps'). Hoisting a
-- call out of a later operand put it above the branch, so its pre was required
-- and its post assumed on the path that never calls it. When a later operand
-- holds a call this pass would hoist, the operator is first lowered to the
-- nested `if` it means ('lowerGuard' in an `if` guard, 'lowerValue'
-- elsewhere). A short-circuit operator without such a call is left as it was.
--
-- DIV-VAR-1: a `/` or `mod` by a divisor that is not ground is hoisted as a
-- call is, so its `d >= 1` is owed where it is evaluated. Each node decides
-- for itself ('isVarDivNode'): a constant divisor is never hoisted.
--
-- IF-ARG-1 (AoC B4 R1): an `if` in argument or operand position is lifted to
-- a fresh `let` whose right side is the whole `if` in tail form, so an `if`
-- reaches 'bodyToPredM' only at a tail position or as a `let` right side, and
-- the existing path split translates it. The lift never atomizes an arm (risk
-- 1a: hoisting a call out of an arm would owe its pre, and assume its post, on
-- the path that does not take that arm), and it never enters an 'ELambda': a
-- lambda body is opaque, and an `if` lifted out of it would name the lambda's
-- own parameter outside its binder. A short-circuit operator whose later
-- operand holds an `if` is lowered to nested `if`s first ('hoists').
aNormalizeBodyR :: Set.Set Name -> Expr -> State Int Expr
aNormalizeBodyR calls = normTail
  where
    isCall f = f `Set.member` calls
    -- a builtin node the pass hoists: a call of 'anfBuiltinNames', or a
    -- division by a divisor that is not ground
    isBuiltinCall f as = (f `Set.member` anfBuiltinNames && isCall f) || isVarDivNode f as

    -- AND-GUARD-PRE-1: would 'atomize' hoist a call out of this expression?
    hoists :: Expr -> Bool
    hoists e = case e of
      EApp f _ | isCall f -> True
      BNamed f as | isBuiltinCall f as -> True
      EApp _ args -> any hoists args
      EPrim _ _ args -> any hoists args
      EPair a b   -> hoists a || hoists b
      -- IF-ARG-1 (AoC B4 R1): an `if` in argument position is lifted, so a
      -- short-circuit operator whose later operand holds one is lowered first.
      EIf{}       -> True
      _           -> False

    -- A builtin node in operator or application form; both are read.
    opView :: Expr -> Maybe (Builtin, [Expr])
    opView = callOf

    -- NAME-RESOLVE-1 A1: the operator node of the short-circuit join @op@
    -- (@and@ or @or@, the only names 'shortCircuit' passes).
    andOrNode :: Builtin -> [Expr] -> Expr
    andOrNode = primOp

    notOf :: Expr -> Maybe Expr
    notOf e = case opView e of
      Just (BNot, [c]) -> Just c
      _                 -> Nothing

    -- A short-circuit operator, binary, whose later operand holds a hoisted
    -- call. An n-ary `and`/`or` is read right-nested.
    shortCircuit :: Expr -> Maybe (Builtin, Expr, Expr)
    shortCircuit e = case opView e of
      Just (op, a : rest@(_ : _))
        | op `elem` [BAnd, BOr], any hoists rest ->
            Just (op, a, case rest of { [x] -> x; _ -> andOrNode op rest })
      Just (BImplies, [a, b]) | hoists b -> Just (BImplies, a, b)
      _ -> Nothing

    -- Guard form: @(if c t e)@ with @c@ lowered to nested ifs.
    lowerGuard :: Expr -> Expr -> Expr -> Maybe Expr
    lowerGuard c t e
      | Just c' <- notOf c = lowerGuard c' e t
      | otherwise = case shortCircuit c of
          Just (BAnd, a, b) -> Just (EIf a (EIf b t e) e)
          Just (BOr,  a, b) -> Just (EIf a t (EIf b t e))
          Just (BImplies,  a, b) -> Just (EIf a (EIf b t e) t)
          _                  -> Nothing

    -- Value form: a bool-valued short-circuit expression as an `if`; a `not`
    -- over one is pushed inward.
    lowerValue :: Expr -> Maybe Expr
    lowerValue c
      | Just c' <- notOf c, Just c'' <- notOf c' = lowerValue c''
      | Just c' <- notOf c = case shortCircuit c' of
          Just (BAnd, a, b) -> Just (EIf a (primOp BNot [b]) true_)
          Just (BOr,  a, b) -> Just (EIf a false_ (primOp BNot [b]))
          Just (BImplies,  a, b) -> Just (EIf a (primOp BNot [b]) false_)
          _                  -> Nothing
      | otherwise = case shortCircuit c of
          Just (BAnd, a, b) -> Just (EIf a b false_)
          Just (BOr,  a, b) -> Just (EIf a true_ b)
          Just (BImplies,  a, b) -> Just (EIf a b true_)
          _                  -> Nothing

    true_  = ELit (LitBool True)
    false_ = ELit (LitBool False)

    -- Tail context: a call at the head is fine; hoist calls from sub-positions.
    normTail :: Expr -> State Int Expr
    normTail e = case e of
      _ | Just e' <- lowerValue e -> normTail e'
      EApp f args     -> do { (bs, as) <- atomizeArgs args; pure (wrapLets bs (EApp f as)) }
      EPrim p s args  -> do { (bs, as) <- atomizeArgs args; pure (wrapLets bs (EPrim p s as)) }
      EPair a b       -> do { (bs, as) <- atomizeArgs [a, b]; pure (wrapLets bs (mkPair as)) }
      EIf c t f
        | Just e' <- lowerGuard c t f -> normTail e'
        | otherwise -> do
        (bs, c') <- atomize c
        t' <- normTail t
        f' <- normTail f
        pure (wrapLets bs (EIf c' t' f'))
      EMatch s arms   -> do
        (bs, s') <- atomize s
        arms' <- mapM (\(p, rhs) -> (,) p <$> normTail rhs) arms
        pure (wrapLets bs (EMatch s' arms'))
      ELet binds body -> do
        binds' <- mapM (\(p, mt, rhs) -> (\r -> (p, mt, r)) <$> normTail rhs) binds
        body'  <- normTail body
        pure (ELet binds' body')
      _               -> pure e

    -- Atom context: must become atomic; a call here is hoisted to a fresh let.
    atomize :: Expr -> State Int ([(Pattern, Maybe Type, Expr)], Expr)
    atomize e = case e of
      -- AND-GUARD-PRE-1: a lowered short-circuit operator in argument position
      -- is bound to a fresh let, so no `if` lands in argument position.
      _ | Just e' <- lowerValue e -> do
        rhs <- normTail e'
        t <- freshName "anf"
        pure ([(PVar t, Nothing, rhs)], EVar t)
      -- IF-ARG-1 (AoC B4 R1): an `if` in argument position is bound to a fresh
      -- let. The whole `if` goes through 'normTail', so its condition is
      -- atomized and each arm is normalized in tail context; an arm is never
      -- atomized, so a call in an arm stays under its own branch.
      EIf{} -> do
        rhs <- normTail e
        t <- freshName "anf"
        pure ([(PVar t, Nothing, rhs)], EVar t)
      EApp f args | isCall f -> do
        (bs, as) <- atomizeArgs args
        t <- freshName "anf"
        pure (bs ++ [(PVar t, Nothing, EApp f as)], EVar t)
      EPrim p s args | BNamed f _ <- e, isBuiltinCall f args -> do
        (bs, as) <- atomizeArgs args
        t <- freshName "anf"
        pure (bs ++ [(PVar t, Nothing, EPrim p s as)], EVar t)
      EApp op args -> do { (bs, as) <- atomizeArgs args; pure (bs, EApp op as) }
      EPrim p s args -> do { (bs, as) <- atomizeArgs args; pure (bs, EPrim p s as) }
      EPair a b    -> do { (bs, as) <- atomizeArgs [a, b]; pure (bs, mkPair as) }
      _            -> pure ([], e)

    atomizeArgs :: [Expr] -> State Int ([(Pattern, Maybe Type, Expr)], [Expr])
    atomizeArgs xs = do
      rs <- mapM atomize xs
      pure (concatMap fst rs, map snd rs)

    mkPair [a, b] = EPair a b
    mkPair _      = error "aNormalizeBodyR: pair arity"

    -- Nested single-binding lets → unambiguous sequential (let*) scoping.
    wrapLets :: [(Pattern, Maybe Type, Expr)] -> Expr -> Expr
    wrapLets []     e = e
    wrapLets (b:bs) e = ELet [b] (wrapLets bs e)

-- | BYTES-SET-CLAUSE-LEN-1: the precondition and the assumed parts of
-- @(bytes-set b i v)@ with result @r@, as @(pre, parts)@. The pre is what the
-- run time checks before it writes ('bytes_set' in CodegenHs calls 'error'
-- otherwise). The parts are TWO, and they are not the same kind of claim: the
-- "reflection" DEFINES the write in the array theory; the "lemma" — store
-- preserves length — is a theorem about it that the theory does not give you
-- and that a reader has to accept on the codegen stamp.
--
-- ONE SOURCE for both sides. The body arm assumes the parts after it proves
-- the pre; 'injectRangeFactsLabeled' gives a clause term the guarded lemma
-- @pre ⟹ lemma@ (family @bytes-set-length@). Both read this function, so the
-- clause fact cannot drift from the body lemma.
bytesSetSpec :: FQPred -> FQPred -> FQPred -> FQPred -> (FQPred, [(Text, FQPred)])
bytesSetSpec bP iP vP r =
  ( FQAnd [ FQBinPred FQLe (FQLit 0) iP
          , FQBinPred FQLt iP (FQApp "bytesLen" [bP])
          , FQBinPred FQLe (FQLit 0) vP
          , FQBinPred FQLe vP (FQLit 255) ]
  , [ ("reflection", FQBinPred FQEq r (FQApp "Map_store" [bP, iP, vP]))
    , ("lemma",      FQBinPred FQEq (FQApp "bytesLen" [r]) (FQApp "bytesLen" [bP])) ] )

-- | CHAR-CODE-1: the string argument of @string-code-at@, as @string-length@
-- reads a measure argument: a variable under the renaming env, or a literal. A
-- variable the sort env holds at another sort is refused: a let-bound string is
-- recorded at the default sort ('predSortOf'), and the caller falls back rather
-- than write an ill-sorted @strCode@ term.
strArgTerm :: Map Name Name -> SortEnv -> Expr -> Maybe FQPred
strArgTerm _ _ (ELit (LitString s)) = Just (FQApp (strlitConst s) [])
strArgTerm env se (EVar v) =
  let rn = fromMaybe v (Map.lookup v env)
  in case Map.lookup rn se of
       Nothing    -> Just (FQVar rn)
       Just FQStr -> Just (FQVar rn)
       Just _     -> Nothing
strArgTerm _ _ _ = Nothing

-- | Core body-to-predicate translation. Handles all operators directly
-- (NOT delegating to exprToPred) to preserve the alpha-renaming environment.
--
-- exprToPred does not consult the renaming env — it translates EVar v as
-- FQVar v using the original name. If a let-bound variable (renamed to
-- _bv_x_0) appears inside an operator expression and we delegate to
-- exprToPred, the .fq output will reference the un-renamed name, which
-- the solver cannot resolve.
--
-- v0.9.0: Extended with ContractEnv and SCC set for compositional verification.
-- When encountering EApp to a contracted user function, uses assume-guarantee
-- reasoning (COMP-0 §2). SCC set excludes recursive functions' own body VCs
-- but allows callers to use assume-guarantee (Issue 4 relaxation).
bodyToPredM :: Map Name Name  -- ^ renaming env
            -> SortEnv        -- ^ sort env
            -> ContractEnv    -- ^ v0.9.0: contract lookup
            -> Set.Set Name   -- ^ v0.9.0: recursive SCC set (for own-body exclusion)
            -> Expr
            -> ReaderT BodyCtx (State Int) (Maybe BodyVC)

-- Literals
bodyToPredM _ _ _ _ (ELit (LitInt n)) = return (Just (SimpleVC [] (FQLit n)))
bodyToPredM _ _ _ _ (ELit (LitBool True))  = return (Just (SimpleVC [] FQTrue))
bodyToPredM _ _ _ _ (ELit (LitBool False)) = return (Just (SimpleVC [] FQFalse))
-- STRLIT (body-channel flip): a string literal as a body/branch LEAF reflects to
-- its interned nullary Str constant — `(if (map-has m k) (map-get m k) "none")`
-- now discharges body-faithfully (the string-returning defensive-read shape).
bodyToPredM _ _ _ _ (ELit (LitString s)) =
  return (Just (SimpleVC [] (FQApp (strlitConst s) [])))

-- UPPER-BINDER-VERIFY-1 (D8): every EVar is a variable, looked up in the
-- renaming env (a let or pattern binder) and the sort env (a parameter). A bare
-- nullary constructor of a mixed/payload sum (MATCH-WIDEN Slice 1, NOT
-- int-tag-desugared, since buildCtorTagMap excludes non-all-nullary sums) arrives
-- as @EApp c []@ from 'markBodyCtorRefs' and takes the constructor arm below.

-- Variables: look up renamed name, check sort env
bodyToPredM env sortEnv _ _ (EVar v) = do
  (_, _, _, (_, pairSorts, _, _), _, _) <- ask
  let renamed = fromMaybe v (Map.lookup v env)
  case Map.lookup renamed sortEnv of
       Just FQInt  -> return (Just (SimpleVC [] (FQVar renamed)))
       Just FQBool -> return (Just (SimpleVC [] (FQVar renamed)))  -- BOOL-FRAG: bare bool var body
       -- STRLIT (body-channel flip): a Str-sorted var — an ANF-hoisted string
       -- map-get result (CallVC-seeded at mapSelValSort) or a seeded put-value
       -- param — reflects, so `(= t "active")` as a bool RESULT leaf and a
       -- Str-var body/leaf are body-faithful. Sort-safe: the typechecker
       -- confines a string term to string positions, and every equation it can
       -- appear in meets another Str-sorted term (strlit constant, Str var, or
       -- Str Map_select).
       Just FQStr  -> return (Just (SimpleVC [] (FQVar renamed)))
       -- SUM-VALUE-1: a payload-sum param seeded at its datatype sort
       -- ('sumValParams') is a declared value, so returning it reflects.
       Just (FQData _) -> return (Just (SimpleVC [] (FQVar renamed)))
       Just (FQDataApp "Result" _) -> return (Just (SimpleVC [] (FQVar renamed)))
       -- GENERIC-COMPARE-PAIR-1: a pair parameter is declared at its applied
       -- Pair2 sort (PAIR-PROJ-LET-1's 'pairParams', the same list the
       -- reader's pairSorts holds, built alias-aware as the RESULT binder is),
       -- so returning it reflects: `(if (<= (compare x y) 0) x y)` at a pair.
       Nothing
         | Just (FQDataApp "Pair2" _) <- Map.lookup renamed pairSorts
         -> return (Just (SimpleVC [] (FQVar renamed)))
       -- MAP-IF-1 (AoC B4, D9 (a)): a split map parameter at a TAIL leaf,
       -- marked by 'markTailArrLeaves'. Its bare name is never declared (only
       -- v$has / v$val are), so the leaf is valid only where map-return mode
       -- pins its components ('pinnableTail', the result-pin emission). An
       -- unmarked occurrence takes the cases above and refuses, as before.
       Nothing
         | Just v' <- T.stripSuffix "$tail" renamed
         , Map.notMember v' env
         , isSplitMapName sortEnv v'
         -> return (Just (SimpleVC [] (FQVar v')))
       -- MAP-IF-1 bytes (AoC B4, D10): a bytes PARAMETER at a marked tail leaf.
       -- The reader's pair-sort slot holds the gated bytes params at
       -- 'byteArraySort' (and the pair params at Pair2), so the test is on
       -- the sort, not membership. The generic body-post equates `result`
       -- with it at the byte-array sort; bytesLen follows by congruence. An
       -- unmarked occurrence (an operand, as in `(= b o)`) and any other
       -- array-sorted name (a map marker, a let or call result) do not
       -- reach this case.
       Nothing
         | Just v' <- T.stripSuffix "$tail" renamed
         , Map.notMember v' env
         , Map.lookup v' pairSorts == Just byteArraySort
         -> return (Just (SimpleVC [] (FQVar v')))
       _           -> return Nothing  -- non-scalar or unknown sort → fallback

-- v0.9.0: User-defined function call with contract (COMP-0 §2, §3)
-- Issue 4 resolution: SCC guard REMOVED. Callers of recursive functions
-- may use assume-guarantee against the recursive function's contract.
-- A recursive function's OWN body VC is emitted and discharged too: the cycle
-- is verified by the mutual-recursion assume-guarantee rule (each member assumes
-- its callees' posts, proves its own body) — sound at PARTIAL correctness
-- (termination unverified; R7). See LLMLL.md §0.1 / §4.3.
bodyToPredM env se cenv _sccSet (EApp fname args)
  | fname `Map.member` cenv
  -- BOUND-HEAD-COLLIDE: a head 'markCtorRefsIn' renamed is a local binder,
  -- never a global callee (defence in depth; the JSON front end refuses '%').
  , not (boundHeadTag `T.isPrefixOf` fname)
  = do
    -- Translate arguments. F-NIW-2: a bare-variable argument translates to its
    -- FQVar regardless of sort — the type checker guarantees its uses in the
    -- callee contract are sort-consistent, and this lets a carrier (string/list)
    -- argument reach the call-pre substitution so a measure-refined param's
    -- obligation is emitted instead of forcing whole-call fallback. Non-variable
    -- arguments still route through bodyToPredM (int/QF-LIA only).
    let translateCallArg (VarLike v) =
          return (Just (FQVar (fromMaybe v (Map.lookup v env))))
        translateCallArg a = do
          mvc <- bodyToPredM env se cenv _sccSet a
          return $ case mvc of Just (SimpleVC [] p) -> Just p; _ -> Nothing
        -- FN-PARAM-UF-1 (R3): an argument in a FUNCTION-TYPED parameter
        -- position is not translated (a variable, a named function and a
        -- lambda are all accepted). No translated clause of the callee can
        -- mention that parameter, so the argument needs no term; the slot
        -- holds a placeholder that the substitution never reads, and
        -- 'fnPosNames' below makes any clause that did mention it fall back.
        calleeParamTys = case Map.lookup fname cenv of
          Just (ps, _, _) -> map snd ps
          Nothing         -> []
        isFnTy t = case t of { TFn _ _ -> True; _ -> False }
        -- AoC B5 (MAP-PUT-LET-1, D13 (a)): a pure map term at a map
        -- parameter passes as its component pair ('mapCompSubst' below). The
        -- slot holds a placeholder that the substitution never reads, and
        -- 'mapTermPos' makes a clause that names the bare parameter fall back.
        mapTermPair (a, mt) = case (a, mt) of
          (EVar _, _) -> Nothing
          (_, Just t) | syntEncodableMapTy t -> pureMapArgPair (mapParamElemSort t) env se a
          _ -> Nothing
        translateArgAt (a, mt) = case mt of
          Just t | isFnTy t -> return (Just FQTrue)
          _ | isJust (mapTermPair (a, mt)) -> return (Just FQTrue)
          _                 -> translateCallArg a
    mArgPredsList <- mapM translateArgAt (zip args (map Just calleeParamTys ++ repeat Nothing))
    let mArgPreds = sequence mArgPredsList
    case mArgPreds of
      Nothing -> return Nothing  -- argument translation failed
      Just argPreds -> do
        (_, _, calleeSorts, _, provedCallees, callCtorEq) <- ask
        let (params, contract, mRetType) = cenv Map.! fname
            paramNames = map fst params
            -- LEVER-A1: a callee returning bytes[n] whose contract mentions a
            -- bytes op sorts its result var at the array sort (its post's
            -- reflected terms mention the result). A bytes return WITHOUT
            -- bytes ops in the contract kept today's FQInt — byte-inertness
            -- for the opaque-carrier corpus (the crypto call chains).
            --
            -- FACT-AG-LEN Stage 3: that second population is now EMPTY, and the
            -- guard on the TBytes arm is dead. 'contract' here is the callee's
            -- STORED contract out of 'cenv', which 'emitFixpointWithCache''s
            -- 'aug' (~:259) augments, so every bytes[n] return carries
            -- @bytes-length@ in its post and 'contractMentionsBytesOp' is
            -- unconditionally True on that arm. Named rather than removed (D2
            -- dead-guard discipline, docs/UPDATE-PROTOCOL.md): deleting the
            -- guard would couple this dispatch to the augmentation staying
            -- unconditional, which is a stronger assumption than it needs.
            --
            -- What the guard used to cost, measured at Stage 2: a gated caller of
            -- a CONTRACT-FREE bytes-returning callee bound the call result at
            -- FQInt and then applied @bytesLen@ to it, which CRASHED
            -- liquid-fixpoint with "The sort (Map_t int int) is not numeric"
            -- rather than returning a verdict. Stage 3 closes that class as a
            -- side effect of exporting the length.
            -- LEVER-A2.1: a callee returning a LITERAL map[int,int] whose
            -- contract mentions a map op sorts its result var at the array
            -- sort too — the marker the ELet CallVC case reads to seed the
            -- result's split component binders (r$has/r$val). Syntactic
            -- literal check only (bodyToPredM has no AliasMap — the
            -- PAIR-RET-2 precedent); an alias-hidden map return keeps FQInt
            -- and its post components stay unsubstituted → not assumed.
            calleeRetSort = case mRetType of
              Just (TBytes _) | contractMentionsBytesOp contract -> byteArraySort
              Just t | syntEncodableMapTy t, contractMentionsMapOp contract -> syntMapRetSort t
              -- CALLEE-DATA-SORT-1: an admissible sum or Result return takes
              -- its datatype sort, so a constructor term in the callee post is
              -- well-sorted against the call result.
              _ | Just s <- Map.lookup fname calleeSorts -> s
              _ -> maybe FQInt typeToSort mRetType
        -- Build substitution: callee params → translated args.
        -- LEVER-A2.1 (cross-call map assume-guarantee): a map-op-bearing callee
        -- contract reflects COMPONENT-rooted names (p$has/p$val via
        -- mapPairTermsC), which the plain param→arg substitution cannot
        -- rewrite. For each literal map[int,int] param whose raw ARG pair-
        -- translates in the caller (mapPairTermsB — requires the caller's own
        -- split binders, i.e. the caller is gated), extend the substitution
        -- with the component keys. A map param whose arg does NOT translate
        -- leaves its components unsubstituted; the leftover check below then
        -- forces pre-fallback / post-non-assumption exactly as before.
        let mapCompSubst = Map.fromList $ concat
              [ [ (p <> "$has", h), (p <> "$val", vl) ]
              | ((p, pt), aE) <- zip params args, syntEncodableMapTy pt
              , Just (h, vl) <- [case aE of
                                   EVar _ -> mapPairTermsB env se aE
                                   _      -> mapTermPair (aE, Just pt)] ]
            -- AoC B5 (D13 (a)): the map parameters given a pure map term.
            mapTermPos = Set.fromList
              [ p | ((p, pt), aE) <- zip params args, isJust (mapTermPair (aE, Just pt)) ]
            -- Component names a reflected callee clause could root that MUST
            -- have a substitution entry for the clause to be caller-meaningful.
            -- Checked on the PRE-substitution predicate (whose every var is
            -- callee-scope) against the substitution's key set — checking the
            -- substituted OUTPUT would false-positive when a caller arg shares
            -- its name with the callee param (`(read1 m k)` with param `m`:
            -- the correctly-substituted caller `m$has` is textually identical
            -- to the callee leftover).
            calleeCompNames = Set.fromList $ concat
              [ [ p <> "$has", p <> "$val" ]
              | p <- "result" : paramNames ]
            -- FN-PARAM-UF-1 (R3): the callee's function-typed parameters. A
            -- clause that mentions one has no caller-side term for it.
            fnPosNames = Set.fromList [ q | (q, qt) <- params, isFnTy qt ]
            uncoveredComps extraKeys p =
              any (\v -> (v `Set.member` calleeCompNames
                          && not (v `Map.member` mapCompSubst)
                          && not (v `Set.member` extraKeys))
                       || v `Set.member` fnPosNames
                       || v `Set.member` mapTermPos)
                  (predVars p)
        let subst = Map.union mapCompSubst
                      (Map.fromList [ (q, a) | (q, a) <- zip paramNames argPreds
                                             , not (q `Set.member` fnPosNames)
                                             , not (q `Set.member` mapTermPos) ])
        -- Issue 1 resolution: three-way pre distinction (soundness-critical)
        --   callee has no pre        → no obligation, assumption valid
        --   callee has pre, translates → obligation emitted
        --   callee has pre, fails     → ENTIRE CALL FALLS BACK
        -- LEVER-A2.1: cross-call assume-guarantee over MAP-op-bearing callee
        -- contracts is LIVE — component substitution above rewrites p$has/p$val
        -- to the caller's translated components. The leftover check preserves
        -- the three-way soundness discipline: a reflected pre still rooting an
        -- unsubstituted component (ungated caller, alias-hidden map param,
        -- untranslatable map arg) forces WHOLE-call fallback — never an
        -- unproven obligation, never a free variable in the .fq.
        let mPreResult = case contractPre contract of
              Nothing  -> Just Nothing
              -- B5-ADV-RESIDUE-1 item 3 (aoc-sound1 D5): a callee pre that
              -- reads a map[_, bool] value as a bool translates to an
              -- ill-sorted int Map_select (a solver error) → fallback. An
              -- alias-typed map parameter is refused before this arm
              -- (guard:map-clause), so the empty AliasMap suffices. The post
              -- is not tested here: an unsafe post is not assumed (M15).
              Just pre | boolMapClauseUnsafeR Map.empty params mRetType (Just pre) -> Nothing
              Just pre -> case exprToPredR pre of
                            Nothing -> Nothing       -- untranslatable pre → fallback
                            Just p  ->
                              if uncoveredComps Set.empty p
                                then Nothing         -- uncovered map component → fallback
                                else Just (Just (applySubst subst p))
        case mPreResult of
          Nothing -> return Nothing  -- soundness: cannot assume post without verifying pre
          Just mPrePred -> do
            -- Translate post (Nothing = no post → no assumption).
            -- PAIR-RET-2: bodyToPredM has no AliasMap, so use a syntactic, conservative
            -- guard — if the callee returns a pair with any non-scalar/non-list/
            -- non-nested-scalar-pair component, do NOT assume its post (it could
            -- mis-sort `pair2_i` against the alias-unaware retSort and crash the
            -- solver). The callee itself already fell back when emitted.
            let mPostPred | syntacticUnsafePairRet mRetType = Nothing
                          -- LEVER-A1: a callee post applying a bytes op to `result`
                          -- when the result var is NOT array-sorted (a non-TBytes or
                          -- alias-hidden return) would emit an ill-sorted Map_*/bytesLen
                          -- term over an int var and crash the solver — do not assume
                          -- the post (sound weakening; the call still proves its pre).
                          | bytesOpOnResult (contractPost contract)
                            && calleeRetSort /= byteArraySort = Nothing
                          -- CALLEE-DATA-SORT-1: a post whose reflection applies a
                          -- datatype constructor or selector, when the call result
                          -- did not get a datatype sort (an imported sum the local
                          -- AliasMap cannot resolve, or a non-admissible Result):
                          -- equating it with an int binder crashes the solver, so
                          -- the post is not assumed (sound weakening).
                          | not (isDataSort calleeRetSort)
                          , Just pp <- postE >>= exprToPredR
                          , predHasDataTerm pp              = Nothing
                          | otherwise                       = postE >>= postWithWD
                -- CALLEE-POST-CTOR-EQ-1 (AoC B2b, D1): the callee POST with each
                -- equality between a payload-sum parameter and a bare nullary
                -- constructor decided (a constructor-literal argument) or turned
                -- into the caller's tag test (a matched caller parameter). The
                -- pre is not rewritten (review B3).
                postE = desugarCallCtorEq callCtorEq env params args <$> contractPost contract
                -- CLAUSE-WELLDEF-1 (A2S-13): where the callee post is assumed,
                -- its definedness conditions are assumed too, each as
                -- @C ⟹ π@ with its short-circuit context C (never the bare
                -- goal). The caller already assumes the post evaluated to true,
                -- and a post that evaluated to true was defined, so its WD
                -- conditions held on that run: the facts rest on the same
                -- assume-guarantee basis as the post (the callee's own wd-post
                -- proves them), and add no new trust. They are π facts
                -- (map-has, bounds), never reads, so H gains no partial read.
                -- A post that does not translate gives nothing here; the
                -- post-unassumed mark covers it.
                -- EXAMPLES-VERIFY-REGRESS-1: a fact whose goal is already a
                -- conjunct of its own context is the tautology C ⟹ π with π
                -- in C; it adds nothing, and blur.llmll assumed 135 of them.
                -- BYTES-TABULATE-1: one definition, shared with the
                -- bytes-tabulate arm's T3 hypothesis ('assumedPostWD').
                -- DIV-POST-WD-EVIDENCE-1: @fname@ is the qualified name, the
                -- form 'emitProvedCallees' holds.
                postWithWD = assumedPostWDR (fname `Set.member` provedCallees)
            -- Fresh result variable
            resultVar <- freshName ("call_" <> fname)
            -- LEVER-A2.1: a map-returning callee's post roots result$has/
            -- result$val — substitute them to the fresh result var's split
            -- components (declared by the ELet CallVC seed via the
            -- mapArraySort marker). Guarded on the marker: without it the
            -- components would be free vars, so the leftover check below
            -- drops the assumption (sound weakening) instead.
            -- A2.2-string: string-map returns (strMapArraySort marker) substitute
            -- their components identically — the substitution is name-driven.
            let resultCompSubst
                  | isMapArrRetSort calleeRetSort = Map.fromList
                      [ ("result$has", FQVar (resultVar <> "$has"))
                      , ("result$val", FQVar (resultVar <> "$val")) ]
                  | otherwise = Map.empty
                postSubst = Map.union resultCompSubst
                              (Map.insert "result" (FQVar resultVar) subst)
                mPostSubst = do
                  p <- mPostPred
                  if uncoveredComps (Map.keysSet resultCompSubst) p
                    then Nothing                    -- uncovered component → not assumed
                    else Just (applySubst postSubst p)
                retSort = calleeRetSort
                -- CALL-CONGRUENCE-1 (R2): the sort rule reads the DECLARED
                -- LLMLL types, not the FQ sorts, because 'typeToSort' maps
                -- several types to FQInt. Only int, bool and string have
                -- run-time equality that model equality matches; float is out
                -- on both sides. An alias-hidden type is out too: this arm has
                -- no AliasMap (the PAIR-RET-2 precedent). (R3): the key is the
                -- callee's alpha-renamed binder, not the surface name.
                congSort t = case t of
                  TInt    -> Just FQInt
                  TBool   -> Just FQBool
                  TString -> Just FQStr
                  _       -> Nothing
                congKey = do
                  pSorts <- mapM (congSort . snd) params
                  _      <- mRetType >>= congSort
                  pure (fromMaybe fname (Map.lookup fname env), pSorts)
                -- SCRUT-CALL-ENUM-1 (AoC B2b, D9b): a callee returning an
                -- all-nullary enum of arity n binds a result in @0..n-1@
                -- (its int-tag encoding, MATCH-TERM-EQ-1). This is a TYPE
                -- fact, as on a parameter binder ('emitParamBind'), not a
                -- callee guarantee, so it is conjoined whether or not the post
                -- is assumed: without it a match on the call value could not
                -- exclude a tag past the last constructor, and the last arm
                -- (the negation of its siblings) was live there. It enters
                -- wherever the assumed post does (the body paths, the
                -- call-pre walk, the descent walk), as an antecedent only.
                -- 'cvPostUnassumed' still reads 'mPostSubst'.
                mPostWithDomain = case Map.lookup fname (cceEnumArity callCtorEq) of
                  Just n | n >= 1 ->
                    let dom = FQAnd [ FQBinPred FQGe (FQVar resultVar) (FQLit 0)
                                    , FQBinPred FQLe (FQVar resultVar) (FQLit (fromIntegral n - 1)) ]
                    in Just (maybe dom (\p -> conjoinAll [p, dom]) mPostSubst)
                  _ -> mPostSubst
            -- Issue 3 resolution: return CallVC directly (Option A)
            -- The enclosing ELet case fills the real continuation.
            return $ Just $ CallVC
              { cvCallee         = fname
              , cvArgs           = argPreds
              , cvArgExprs       = args
              , cvPreObligation  = mPrePred
              , cvPostAssumption = mPostWithDomain
              -- A user call's post is the callee's CONTRACT, discharged by the
              -- callee's own body VC. It is not an axiom, so it has no tagged
              -- parts and never reaches 'collectBuiltinAxioms'.
              , cvPostParts      = []
              , cvResultVar      = resultVar
              , cvResultSort     = retSort
              , cvContinuation   = SimpleVC [] (FQVar resultVar)
              , cvCongKey        = congKey
              -- CALLEE-POST-UNASSUMED-1: every drop site above (the PAIR-RET-2
              -- guard, the LEVER-A1 bytes guard, the CALLEE-DATA-SORT-1 guard,
              -- an untranslatable post, an uncovered map component) leaves
              -- 'mPostSubst' Nothing. Read here, before 'addCongruence' can
              -- fill 'cvPostAssumption' with a congruence fact.
              , cvPostUnassumed  = isJust (contractPost contract) && isNothing mPostSubst
              , cvPreParts       = []   -- BYTES-TABULATE-1: the bytes-tabulate arm only
              }

-- MINMAX-FRAG-1: `min`, `max` and `abs` reflect as their `if` definitions, as an
-- int-valued if-then-else TERM rather than a branch split, so a call in argument
-- position (`(+ 1 (min a b))`) stays in the fragment. The runtime binds each to the
-- Prelude function on `Integer` (`llmll_min = min` in CodegenHs), whose definition
-- is exactly this `if`, so the term equals the value the built program computes.
-- The clause matches only the internal names 'markIntBuiltins' writes, so it never
-- reads a user function, parameter or local binder named `min` as the builtin.
bodyToPredM env se cenv sccSet (EApp op args)
  | Just b <- T.stripPrefix intBuiltinTag op = do
      mvcs <- mapM (bodyToPredM env se cenv sccSet) args
      return $ case sequence mvcs of
        Just vcs | Just ps <- mapM simpleTerm vcs -> SimpleVC [] <$> reflectIntBuiltin b ps
        _ -> Nothing
  where simpleTerm (SimpleVC [] p) = Just p
        simpleTerm _               = Nothing

-- Binary arithmetic operators (+, -)
bodyToPredM env se cenv sccSet (BNamed op [l, r])
  | Just binOp <- lookupArithOp op = do
      lvc <- bodyToPredM env se cenv sccSet l
      rvc <- bodyToPredM env se cenv sccSet r
      case (lvc, rvc) of
        (Just (SimpleVC [] lp), Just (SimpleVC [] rp)) ->
          return . Just $ SimpleVC [] (FQBinArith binOp lp rp)
        _ -> return Nothing

-- Binary comparison operators (>=, >, <=, <, =, /=, plus Unicode)
bodyToPredM env se cenv sccSet (BNamed op [l, r])
  | Just binOp <- lookupPredOp op = do
      lvc <- bodyToPredM env se cenv sccSet l
      rvc <- bodyToPredM env se cenv sccSet r
      case (lvc, rvc) of
        (Just (SimpleVC [] lp), Just (SimpleVC [] rp)) ->
          return . Just $ SimpleVC [] (FQBinPred binOp lp rp)
        _ -> return Nothing

-- SIGMA-CONST-ARITH-1: an admitted constant-linear `*`, `/` or `mod`, through
-- the same rule as 'exprToPred' and 'classifyGuardM' ('constArithTerm'). The
-- non-constant operand must translate to a simple term, as for `+` and `-`.
--
-- aoc-sound1 step 9 (F8-PARAM-MOD, the body twin of SHADOW-MOD-1): a name the
-- function binds is not the builtin here either, exactly as in the DIV-VAR-1
-- arm below. A function-typed parameter @mod@ applied as @(mod x 5)@ runs the
-- parameter; v0.49.0 read it as the builtin @x mod 5@ (a false ✅). It now
-- reaches the non-linear refusal below and the function falls back.
bodyToPredM env se cenv sccSet (BCall b args)
  | Just m <- constArithR simpleOperand b args = fmap (SimpleVC []) <$> m
  where
    simpleOperand e = do
      vc <- bodyToPredM env se cenv sccSet e
      return $ case vc of
        Just (SimpleVC [] p) -> Just p
        _                    -> Nothing

-- MUL-VAR-1: a product of two non-constant terms, each a simple term, as for
-- `+` and `-`. 'productPass' rewrites the constraint into its normal form.
bodyToPredM env se cenv sccSet (BCall BMul [l, r]) = do
  lvc <- bodyToPredM env se cenv sccSet l
  rvc <- bodyToPredM env se cenv sccSet r
  case (lvc, rvc) of
    (Just (SimpleVC [] lp), Just (SimpleVC [] rp)) ->
      return . Just $ SimpleVC [] (FQBinArith FQMul lp rp)
    _ -> return Nothing

-- DIV-VAR-1: `/` and `mod` by a divisor that is not ground, on the BITWISE-1
-- pattern: `d >= 1` is PROVE-polarity (tag "call-pre:/" or "call-pre:mod") and
-- the fresh result is EQUATED to the term, which 'productPass' prints as one
-- symbol. A name the function binds is not the builtin: a let-bound name is in
-- 'env', a function-typed parameter in the contract environment.
bodyToPredM env se cenv sccSet (BNamed op [eE, dE])
  | isVarDivNode op [eE, dE] = do
      evc <- bodyToPredM env se cenv sccSet eE
      dvc <- bodyToPredM env se cenv sccSet dE
      case (evc, dvc) of
        (Just (SimpleVC [] eP), Just (SimpleVC [] dP)) -> do
          r <- freshName (if op == builtinSpelling BDiv then "call_div" else "call_mod")
          let parts = [("reflection", FQBinPred FQEq (FQVar r) (varDivTerm op eP dP))]
          return . Just $ CallVC
            { cvCallee         = op
            , cvArgs           = [eP, dP]
            , cvArgExprs       = []
            , cvPreObligation  = Just (partialPre (PDivVar dP))
            , cvPostAssumption = Just (conjoinAll (map snd parts))
            , cvPostParts      = parts
            , cvResultVar      = r
            , cvResultSort     = FQInt
            , cvContinuation   = SimpleVC [] (FQVar r)
            , cvCongKey        = Nothing
            , cvPostUnassumed  = False
            , cvPreParts       = []
            }
        _ -> return Nothing

-- Non-linear operators: reject
bodyToPredM _ _ _ _ (BCall b [_, _])
  | b `elem` [BMul, BDiv, BMod] = return Nothing

-- Logical operators: not, and, or
bodyToPredM env se cenv sccSet (BCall BNot [a]) = do
  avc <- bodyToPredM env se cenv sccSet a
  case avc of
    Just (SimpleVC [] p) -> return . Just $ SimpleVC [] (FQNot p)
    _ -> return Nothing

bodyToPredM env se cenv sccSet (BCall BAnd args) = do
  avcs <- mapM (bodyToPredM env se cenv sccSet) args
  let preds = [p | Just (SimpleVC [] p) <- avcs]
  if length preds == length args
    then return . Just $ SimpleVC [] (FQAnd preds)
    else return Nothing

bodyToPredM env se cenv sccSet (BCall BOr args) = do
  avcs <- mapM (bodyToPredM env se cenv sccSet) args
  let preds = [p | Just (SimpleVC [] p) <- avcs]
  if length preds == length args
    then return . Just $ SimpleVC [] (FQOr preds)
    else return Nothing

-- IMPL-SUGAR: (=> p q) / (<=> p q) desugar to or/not/and (byte-identical .fq).
bodyToPredM env se cenv sccSet (BCall BImplies [p, q]) =
  bodyToPredM env se cenv sccSet (BCall BOr [BCall BNot [p], q])
bodyToPredM env se cenv sccSet (BCall BIff [p, q]) =
  bodyToPredM env se cenv sccSet
    (BCall BAnd [BCall BOr [BCall BNot [p], q], BCall BOr [BCall BNot [q], p]])

-- NIW (v0.12): measure-class application in a body → uninterpreted-function term.
-- The argument is a bare base-typed binding (Phase 1, REF-META-3 M3); we translate
-- it directly to an FQVar under the renaming env rather than recursing through
-- bodyToPredM (whose EVar case admits only int-sorted vars). Nested/non-var args
-- fall through to the catch-all (→ body fallback), which is sound.
bodyToPredM env _ _ _ (BCall BStringLength [EVar v]) =
  return . Just $ SimpleVC [] (FQApp "strLen"  [FQVar (fromMaybe v (Map.lookup v env))])
bodyToPredM env _ _ _ (BCall BListLength   [EVar v]) =
  return . Just $ SimpleVC [] (FQApp "listLen" [FQVar (fromMaybe v (Map.lookup v env))])

-- LEVER-A1: the reflected bytes-op family in body position (proposal §4).
-- `bytes-length` mirrors the measure clauses above (EVar argument only —
-- aNormalizeBody hoists bytes-set out of argument position, so the argument is
-- always a variable post-ANF; anything else → catch-all → fallback, sound).
bodyToPredM env _ _ _ (BCall BBytesLength [EVar v]) =
  return . Just $ SimpleVC [] (FQApp "bytesLen" [FQVar (fromMaybe v (Map.lookup v env))])

-- `bytes-get b i` → an EXACT-PINNING CallVC (§6.1): the fresh result var is
-- EQUATED to the interpreted `Map_select` term in the assumed post, so all
-- downstream reasoning sees the theory term itself — never an opaque skolem
-- (a skolem is sound for SAFE but licenses spurious refutation). The
-- index-in-bounds pre rides the existing call-pre machinery (PROVE polarity,
-- path-guarded, tag "call-pre:bytes-get"); the byte-range fact is injected per
-- occurring select term (injectRangeFacts, family 2).
bodyToPredM env se cenv sccSet (BCall BBytesGet [EVar b, iE]) = do
  let bP = FQVar (fromMaybe b (Map.lookup b env))
  mIvc <- bodyToPredM env se cenv sccSet iE
  case mIvc of
    Just (SimpleVC [] iP) -> do
      r <- freshName "call_bytes_get"
      -- CLAUSE-WELLDEF-1: the index-in-bounds pre reads the one table.
      let pre  = partialPre (PBytesGet bP iP)
          -- One part, and it is the REFLECTION: the read IS the array select.
          -- No lemma rides here — the byte-range fact a reader might expect is
          -- injected per select term by 'injectRangeFacts' (family 2), not
          -- assumed at this call.
          parts = [("reflection", FQBinPred FQEq (FQVar r) (FQApp "Map_select" [bP, iP]))]
          -- 'conjoinAll' of a one-element list is that element, and of a
          -- two-element list is the same 'FQAnd' the arms wrote by hand, so
          -- routing the post through the parts changes no emitted constraint.
          post = conjoinAll (map snd parts)
      return . Just $ CallVC "bytes-get" [bP, iP] [] (Just pre) (Just post) parts
                             r FQInt (SimpleVC [] (FQVar r)) Nothing False []
    _ -> return Nothing

-- `bytes-set b i v` → the same exact-pinning shape at the array sort. The
-- assumed post carries the store equality AND the length-preservation fact
-- `bytesLen(r) = bytesLen(b)` (semantically valid — store preserves length —
-- and needed so a subsequent read of the result can discharge its bound).
bodyToPredM env se cenv sccSet (BCall BBytesSet [EVar b, iE, vE]) = do
  let bP = FQVar (fromMaybe b (Map.lookup b env))
  mIvc <- bodyToPredM env se cenv sccSet iE
  mVvc <- bodyToPredM env se cenv sccSet vE
  case (mIvc, mVvc) of
    (Just (SimpleVC [] iP), Just (SimpleVC [] vP)) -> do
      r <- freshName "call_bytes_set"
      -- BYTES-SET-CLAUSE-LEN-1: the pre and the parts come from 'bytesSetSpec',
      -- the one source the clause-side `bytes-set-length` fact also reads.
      let (pre, parts) = bytesSetSpec bP iP vP (FQVar r)
          post = conjoinAll (map snd parts)
      return . Just $ CallVC "bytes-set" [bP, iP, vP] [] (Just pre) (Just post) parts
                             r byteArraySort (SimpleVC [] (FQVar r)) Nothing False []
    _ -> return Nothing

-- FACT-AG-LEN Stage 2 — `(bytes-zero)` at a declared `-> bytes[n]` return: the
-- CONSTRUCTOR AXIOM. The reified form carries the length as a literal argument
-- ('reifyBytesZeroLen', applied at the body' seam before translation), so the
-- assumed post is `r = Map_default(0) ∧ bytesLen(r) = n`. Without the second
-- conjunct the length is not derivable at all: `Map_default(0)` is a total
-- function in the array theory and carries no length, so `bytesLen` applied to it
-- is uninterpreted (measured: deleting 'resultLenFact' with no axiom flips
-- `zeros8` SAFE → REFUTED).
--
-- A 'CallVC' with cvPreObligation = Nothing and cvPostAssumption = Just p IS an
-- axiom: an ASSUME-polarity fact with no PROVE side. `bytes-set` above is the
-- shipped precedent for the shape. 'SimpleVC' cannot carry it — its first field
-- is [LetBinding], which yields only `r = rhs` and has no seam for a
-- free-standing fact.
--
-- The axiom's VALIDITY is a TRUST-channel dependency, not a contract discharge:
-- it holds because codegen reads the same annotation to emit an n-length zero
-- value (@emitExpr@'s @(Just (TBytes n), EApp "bytes-zero" [])@ arm; grep
-- @bytes-zero@ in CodegenHs.hs), so it rides the codegen_semantics_version stamp
-- (§3.5). Same category as `bytes-set`'s length-preservation fact above. There is
-- no laundering path into it: the checker restricts `(bytes-zero)` to the whole
-- body of a def with a literal `-> bytes[n]` return — the LEVER-A0
-- "determining context" arms in 'checkStatement' for SDef and SDefShell
-- (`(Just retTy@(TBytes _), EApp "bytes-zero" [])`) and the polymorphic-builtin
-- note on 'inferExpr' (grep "bytes-zero" in TypeCheck.hs; the line numbers this
-- comment used to cite had drifted, resp-fact-proposal.md §16 item 6).
bodyToPredM _ _ _ _ (BCall BBytesZero [ELit (LitInt n)]) = do
  r <- freshName "call_bytes_zero"
  let -- Same split as `bytes-set`: the constant-zero array is the REFLECTION,
      -- the length is the LEMMA the annotation and codegen jointly license.
      parts = [ ("reflection", FQBinPred FQEq (FQVar r) (FQApp "Map_default" [FQLit 0]))
              , ("lemma",      FQBinPred FQEq (FQApp "bytesLen" [FQVar r]) (FQLit n)) ]
      post = conjoinAll (map snd parts)
  return . Just $ CallVC "bytes-zero" [] [] Nothing (Just post) parts
                         r byteArraySort (SimpleVC [] (FQVar r)) Nothing False []

-- Un-reified `(bytes-zero)` → the bare const array (probe p4). Dead on the
-- PRODUCTION path: 'bodyToPredFromR' has exactly one production caller (the
-- body' seam in 'emitFnConstraints'), which always reifies first. It stays live
-- through 'bodyToPredFrom', the exported test entry point, which takes no 'mRet'
-- and so cannot reify — 'compiler/test/Spec.hs' calls it directly ~30 times.
-- Keep it: without the fall-through that caller crashes on a pattern-match
-- failure rather than falling back. No length fact is available on this path.
-- (D2 dead-guard discipline, 'docs/UPDATE-PROTOCOL.md' — the population keeping
-- it live is named here. Note the fact-ag proposal Rev 3 called 'bodyToPredFrom'
-- a production caller; it is not, it is test-only.)
bodyToPredM _ _ _ _ (BCall BBytesZero []) =
  return . Just $ SimpleVC [] (FQApp "Map_default" [FQLit 0])

-- LEVER-A2: `map-has m k` in body position (bool atom — a bool body result or,
-- via GuardClassifier's twin case, an if-condition). Pure translation, no
-- obligation: presence testing is total.
-- A2.2-string (map-empty lift): direct get/has on (map-empty) → fallback (the
-- degenerate always-absent read; its int default meets Str contexts ill-sorted).
bodyToPredM _ _ _ _ (BCall BMapHas [mE, _]) | isMapEmptyE mE = return Nothing
bodyToPredM _ _ _ _ (BCall BMapGet [mE, _]) | isMapEmptyE mE = return Nothing
bodyToPredM env se _ _ (BCall BMapHas [mE, kE]) =
  return $ do
    (h, _) <- mapPairTermsB env se mE
    k <- mapKeyTerm env se kE
    pure (SimpleVC [] (FQBinPred FQEq (FQApp "Map_select" [h, k]) (FQLit 1)))

-- LEVER-A2: `map-get m k` → an EXACT-PINNING CallVC (§6.1), the map twin of
-- bytes-get: the key-presence pre `Map_select(m$has,k) = 1` is a PROVE-polarity
-- call-site obligation (tag "call-pre:map-get"), and the fresh result is
-- EQUATED to the value-array select — never an opaque skolem. The map argument
-- may be a composite (map-put chain / map-empty — the let-expanded pipeline
-- shape); read-over-write then discharges the presence pre for the stored key.
bodyToPredM env se _ _ (BCall BMapGet [mE, kE]) =
  case (mapPairTermsB env se mE, mapKeyTerm env se kE) of
    (Just (h, vl), Just k) -> do
      r <- freshName "call_map_get"
      -- A2.2-string: the result sort is the value array's element sort — Str for
      -- a (Map_t int Str) $val, else int (mapSelValSort, recovered from the
      -- SortEnv) — so a string-valued map-get is well-sorted, not an FQInt-vs-Str
      -- mismatch against the Str Map_select.
      -- CLAUSE-WELLDEF-1: the presence pre reads the one table.
      let pre  = partialPre (PMapGet h k)
          -- One part, the REFLECTION: the lookup IS the value-array select.
          -- The presence side is a PROVE-polarity pre, not an assumption.
          parts = [("reflection", FQBinPred FQEq (FQVar r) (FQApp "Map_select" [vl, k]))]
          post = conjoinAll (map snd parts)
      return . Just $ CallVC "map-get" [h, vl, k] [] (Just pre) (Just post) parts
                             r (mapSelValSort se vl) (SimpleVC [] (FQVar r)) Nothing False []
    _ -> return Nothing

-- BITWISE-1: an exact form ('bitExact') in the `bytes-get` shape. The operand's
-- pre is PROVE-polarity (tag "call-pre:<name>") and the fresh result is EQUATED
-- to the arithmetic term. A name the function binds with a let is not the
-- builtin ('env'); a function-typed parameter took the user-call arm above.
-- Every other bit form has no arm and the caller falls back.
bodyToPredM env se cenv sccSet (BNamed op args)
  | Just form <- bitExactR op args = do
      mEvc <- bodyToPredM env se cenv sccSet (bitExactOperand form)
      case mEvc of
        Just (SimpleVC [] p) -> do
          r <- freshName ("call_" <> T.replace "-" "_" op)
          let pre   = partialPre (PBitNonNeg p)
              parts = [("reflection", FQBinPred FQEq (FQVar r) (bitExactTerm form p))]
              post  = conjoinAll (map snd parts)
          return . Just $ CallVC op [p] [] (Just pre) (Just post) parts
                                 r FQInt (SimpleVC [] (FQVar r)) Nothing False []
        _ -> return Nothing

-- CHAR-CODE-1: `string-code-at s i` as the `strCode` UF with its range fact. A UF,
-- so two equal calls agree by congruence. The fact leaves the value partly
-- unknown, so an UNSAFE answer resting on it is not a disproof
-- ('abstractedBuiltins'). The range has no surrogate hole: a string can hold one
-- from argv or a directory listing (Part 3, P11).
bodyToPredM env se cenv sccSet (BCall BStringCodeAt [sE, iE])
  | Just sP <- strArgTerm env se sE = do
      mIvc <- bodyToPredM env se cenv sccSet iE
      case mIvc of
        Just (SimpleVC [] iP) -> do
          r <- freshName "call_string_code_at"
          let pre   = partialPre (PStringCodeAt sP iP)
              parts = [ ("reflection", FQBinPred FQEq (FQVar r) (FQApp "strCode" [sP, iP]))
                      , ("lemma",      FQBinPred FQGe (FQVar r) (FQLit 0))
                      , ("lemma",      FQBinPred FQLe (FQVar r) (FQLit 1114111)) ]
              post  = conjoinAll (map snd parts)
          return . Just $ CallVC "string-code-at" [sP, iP] [] (Just pre) (Just post) parts
                                 r FQInt (SimpleVC [] (FQVar r)) Nothing False []
        _ -> return Nothing

-- CHAR-CODE-1: `string-from-code c` as a fresh string of length one.
bodyToPredM env se cenv sccSet (BCall BStringFromCode [cE]) = do
      mCvc <- bodyToPredM env se cenv sccSet cE
      case mCvc of
        Just (SimpleVC [] cP) -> do
          r <- freshName "call_string_from_code"
          let pre   = partialPre (PStringFromCode cP)
              parts = [("lemma", FQBinPred FQEq (FQApp "strLen" [FQVar r]) (FQLit 1))]
              post  = conjoinAll (map snd parts)
          return . Just $ CallVC "string-from-code" [cP] [] (Just pre) (Just post) parts
                                 r FQStr (SimpleVC [] (FQVar r)) Nothing False []
        _ -> return Nothing

-- AoC B5, LIST-LEN-AXIOM-1 (container-length-proposal Rev 1; plan D4, D6): the
-- list builtins of 'listContainerCallNames', each on the `string-from-code`
-- pattern. A fresh result per call, no pre (all are total), and an assumed
-- post that is the row builder's parts from 'LLMLL.ContainerLength' (the one
-- lemma table the parity check also reads): an exact @"lemma"@ equation
-- @listLen(r) = rhs@, or (list-filter) @"bound"@ parts that the cone never
-- reads as a length definition. No content fact and no reflection part, so
-- each name is in 'abstractedBuiltins'.
--
-- Arguments (D6): a list argument is a variable (after ANF); an int argument
-- (range) any 'SimpleVC' int term; an element (list-prepend, list-append) a
-- variable or any 'SimpleVC' term, passed to the builder, which reads no
-- element; a function argument (list-map,
-- list-filter, list-sort-by) a variable or a lambda, never translated and with
-- no obligation, so a function value keeps its call-pre edge
-- (FN-PARAM-UF-1). A user callee inside a lambda keeps that edge too, but a
-- partial builtin there has no edge and no obligation, so a function
-- argument that names one (LAMBDA-BODY-OBLIG-1), or that holds anything
-- else that may stop ('fnArgMayStop', LAMBDA-MATCH-1), is 'Nothing'. Anything else is 'Nothing': the caller falls back.
bodyToPredM env se cenv sccSet (BNamed f aEs)
  | f `Set.member` listContainerCallNames
  , Just (LemmaRow _ _ (Plain build)) <- lookupContainerLemma f
  , Just kinds <- listArgKinds f
  , length kinds == length aEs = do
      let argTerm (LAList, EVar v) = return (Just [FQVar (fromMaybe v (Map.lookup v env))])
          argTerm (LAList, _)      = return Nothing
          argTerm (LAFn, a@(VarLike _))
            | fnArgMayStop a = return Nothing
            | otherwise                = return (Just [])
          argTerm (LAFn, a@ELambda{})
            | fnArgMayStop a = return Nothing
            | otherwise                = return (Just [])
          argTerm (LAFn, _)        = return Nothing
          argTerm (LAInt, a)       = do
            mvc <- bodyToPredM env se cenv sccSet a
            return $ case mvc of Just (SimpleVC [] p) -> Just [p]; _ -> Nothing
          argTerm (LAElem, VarLike v) = return (Just [FQVar (fromMaybe v (Map.lookup v env))])
          argTerm (LAElem, a)      = do
            mvc <- bodyToPredM env se cenv sccSet a
            return $ case mvc of Just (SimpleVC [] p) -> Just [p]; _ -> Nothing
      mAs <- mapM argTerm (zip kinds aEs)
      case concat <$> sequence mAs of
        Just aPs -> do
          r <- freshName ("call_" <> T.replace "-" "_" f)
          let parts = build (FQVar r) aPs
              post  = conjoinAll (map snd parts)
          if null parts
            then return Nothing
            else return . Just $ CallVC f aPs [] Nothing (Just post) parts
                                        r FQList (SimpleVC [] (FQVar r)) Nothing False []
        Nothing -> return Nothing

-- AoC B5, STRING-RESULT-FRAG-1 (container-length-proposal Rev 1; plan D4,
-- D6): the string builtins of 'stringContainerCallNames', each on the
-- `string-from-code` pattern. A fresh result per call (CALL-RESULT-MARK-1),
-- no pre (all are total), and an assumed post that is the row builder's parts
-- from 'LLMLL.ContainerLength': an exact @"lemma"@ equation @strLen(r) = rhs@,
-- or (string-trim, int-to-string) @"bound"@ parts that the cone never reads as
-- a length definition. No content fact and no reflection part, so each name is
-- in 'abstractedBuiltins'. A string argument is what 'strArgTerm' accepts (a
-- variable or a literal; after ANF a nested call is a variable); an int
-- argument any 'SimpleVC' int term. Anything else is 'Nothing': the caller
-- falls back.
bodyToPredM env se cenv sccSet (BNamed f aEs)
  | f `Set.member` stringContainerCallNames
  , Just (LemmaRow _ _ (Plain build)) <- lookupContainerLemma f
  , Just kinds <- strArgKinds f
  , length kinds == length aEs = do
      let argTerm (SAStr, a) = return (strArgTerm env se a)
          argTerm (SAInt, a) = do
            mvc <- bodyToPredM env se cenv sccSet a
            return $ case mvc of Just (SimpleVC [] p) -> Just p; _ -> Nothing
      mAs <- mapM argTerm (zip kinds aEs)
      case sequence mAs of
        Just aPs -> do
          r <- freshName ("call_" <> T.replace "-" "_" f)
          -- AoC B5 (edge case 6): `string-concat` also reflects onto the
          -- uninterpreted symbol `llmllStrCat`, before its length lemma, on
          -- the `string-code-at` pattern. The result stays fresh.
          let lemmas = build (FQVar r) aPs
              reflection = case (f, aPs) of
                ("string-concat", [aP, bP]) | not (null lemmas) ->
                  [("reflection", FQBinPred FQEq (FQVar r) (FQApp "llmllStrCat" [aP, bP]))]
                _ -> []
              parts = reflection ++ lemmas
              post  = conjoinAll (map snd parts)
          if null parts
            then return Nothing
            else return . Just $ CallVC f aPs [] Nothing (Just post) parts
                                        r FQStr (SimpleVC [] (FQVar r)) Nothing False []
        Nothing -> return Nothing

-- BYTES-UNSIZED-1 (byte-io-proposal Part 4; step-3 plan, contract plan). The
-- step-3 operations in the `bytes-get` shape: a fresh result, a PROVE-polarity
-- pre where the operation is partial (tag "call-pre:<name>"), and an assumed
-- post split into reflection and lemma parts. After ANF every byte argument
-- is a variable. Each arm is a sealed axiom ('sealedAxiomBuiltins');
-- bytes-widen is exact, the other six state a length only and are
-- 'abstractedBuiltins', so an UNSAFE answer resting on one falls back
-- (`abstraction:app:<name>`). bytes-from-list and bytes-to-string have no arm.

-- `bytes-make n v`: a fresh array with its length (partial). BYTES-MAKE-ALIAS-1:
-- NO content reflection. The byte sort is the array with the separate UF
-- `bytesLen`, so the array alone does not determine the length. The v0.40.0
-- reflection `r = Map_default(v)` made every make with fill v the SAME term, and
-- congruence on `bytesLen` then forced `bytesLen = 3` and `bytesLen = 5` at once
-- for `(bytes-make 3 0)` and `(bytes-make 5 0)`: inconsistent hypotheses, so
-- any post was proved. A fresh result per call never shares a term with another
-- make, so the length lemma stays consistent; the content is unknown, which is
-- why the name is in 'abstractedBuiltins'.
bodyToPredM env se cenv sccSet (BCall BBytesMake [nE, vE]) = do
      mN <- bodyToPredM env se cenv sccSet nE
      mV <- bodyToPredM env se cenv sccSet vE
      case (mN, mV) of
        (Just (SimpleVC [] nP), Just (SimpleVC [] vP)) -> do
          r <- freshName "call_bytes_make"
          let pre   = partialPre (PBytesMake nP vP)
              parts = [ ("lemma", FQBinPred FQEq (FQApp "bytesLen" [FQVar r]) nP) ]
              post  = conjoinAll (map snd parts)
          return . Just $ CallVC "bytes-make" [nP, vP] [] (Just pre) (Just post) parts
                                 r byteArraySort (SimpleVC [] (FQVar r)) Nothing False []
        _ -> return Nothing

-- BYTES-TABULATE-1 (image-library-proposal Part B, "Obligations at a call site"
-- and "Fact for the caller"). `(bytes-tabulate n g a1 … ak)` over a generator
-- `g` in the ContractEnv whose post exists. A fresh index ι and value v are
-- local to the obligations; with R = 0 ≤ ι < n:
--
--   T1  n ≥ 0                                     ('cvPreObligation', the table)
--   T2  R ⟹ pre_g(a, ι)                          (only when g has a pre)
--   T3  R ∧ pre_g(a, ι) ∧ post_g(a, ι, v) ⟹ 0 ≤ v ≤ 255
--
-- T2 and T3 are 'cvPreParts', each its own constraint with ι (and v) declared
-- in it alone. The caller assumes only L, @bytesLen(r) = n@, on a result @r@
-- fresh for this AST occurrence, never keyed on text or on (g, args): two
-- tabulates never share a term (BYTES-MAKE-ALIAS-1), and no content fact is
-- emitted (design Rev 3, P2), so the name is in 'abstractedBuiltins'.
--
-- Soundness of the generator edge (step 2) rests on this arm: 'unprovedEdges'
-- drops the generator slot because T2 proves g's pre. So every condition below
-- that cannot be met returns Nothing and the WHOLE caller falls back: an
-- argument that does not translate, a generator parameter of a sort the arm
-- does not admit (int, bool, string, bytes: plan finding 9; and, from AoC B5
-- TABULATE-MAP-ARG-1, an array-encodable map as its component pair), a pre or
-- post outside the fragment, or one that applies a datatype term. Never an
-- obligation dropped (the three-way rule of the user-call arm).
bodyToPredM env se cenv sccSet (BCall BBytesTabulate (nE : EVar g : aEs))
  | Map.notMember g env
  , Just (gParams, gContract, gRet) <- Map.lookup g cenv
  , Just gPostE <- contractPost gContract
  , length gParams == length aEs + 1
  , all (tabulateParamOk . snd) gParams = do
      mN <- bodyToPredM env se cenv sccSet nE
      (_, _, _, _, provedCallees, _) <- ask
      let translateArg (VarLike v) = return (Just (FQVar (fromMaybe v (Map.lookup v env))))
          translateArg a = do
            mvc <- bodyToPredM env se cenv sccSet a
            return $ case mvc of Just (SimpleVC [] p) -> Just p; _ -> Nothing
          -- AoC B5 (TABULATE-MAP-ARG-1, D14): a map argument (a split
          -- variable or a pure map term) passes as its component pair; its
          -- slot holds a placeholder the substitution never reads.
          mapArgPair t a = case a of
            EVar _ -> mapPairTermsB env se a
            _      -> pureMapArgPair (mapParamElemSort t) env se a
          translateArgAt (a, t)
            | syntEncodableMapTy t = return (FQTrue <$ mapArgPair t a)
            | otherwise            = translateArg a
      mAs <- mapM translateArgAt (zip aEs (map snd gParams))
      case (mN, sequence mAs) of
        (Just (SimpleVC [] nP), Just aPs) -> do
          idx <- freshName "tab_idx"
          val <- freshName "tab_val"
          r   <- freshName "call_bytes_tabulate"
          let mapPos  = Set.fromList [ p | (p, t) <- gParams, syntEncodableMapTy t ]
              mapComp = Map.fromList $ concat
                [ [ (p <> "$has", h), (p <> "$val", vl) ]
                | ((p, t), a) <- zip gParams aEs, syntEncodableMapTy t
                , Just (h, vl) <- [mapArgPair t a] ]
              -- A clause of g that names a map parameter bare, or one of its
              -- components without a substitution, has no caller-side term:
              -- the call is refused (the three-way rule of the user-call arm).
              compNames = Set.fromList [ p <> sfx | p <- Set.toList mapPos, sfx <- ["$has", "$val"] ]
              covered p = not (any (\v -> v `Set.member` mapPos
                                          || (v `Set.member` compNames && Map.notMember v mapComp))
                                   (predVars p))
              subst     = Map.union mapComp
                            (Map.fromList [ (q, a) | (q, a) <- zip (map fst gParams) (aPs ++ [FQVar idx])
                                                   , q `Set.notMember` mapPos ])
              postSubst = Map.insert "result" (FQVar val) subst
              noData p  = not (predHasDataTerm p) && covered p
              -- B5-ADV-RESIDUE-1 item 3 (aoc-sound1 D5): a pre or post of g
              -- that reads a map[_, bool] value as a bool would translate to
              -- an ill-sorted int Map_select (a solver error): refuse the call.
              gBoolMapUnsafe = boolMapClauseUnsafeR Map.empty gParams gRet (contractPre gContract)
                            || boolMapClauseUnsafeR Map.empty gParams gRet (Just gPostE)
              -- Nothing: refuse the call. Just Nothing: g has no pre.
              mPreG | gBoolMapUnsafe = Nothing
                    | otherwise = case contractPre gContract of
                        Nothing -> Just Nothing
                        Just pe -> case exprToPredR pe of
                                     Just p | noData p -> Just (Just (applySubst subst p))
                                     _                 -> Nothing
              mPostG | gBoolMapUnsafe = Nothing
                     | otherwise = case assumedPostWDR (g `Set.member` provedCallees) gPostE of
                         Just p | noData p -> Just (applySubst postSubst p)
                         _                 -> Nothing
          case (mPreG, mPostG) of
            (Just preG, Just postG) -> do
              let iV    = FQVar idx
                  vV    = FQVar val
                  range = FQAnd [ FQBinPred FQLe (FQLit 0) iV, FQBinPred FQLt iV nP ]
                  t1    = partialPre (PBytesTabulate nP)
                  -- `A ⟹ B` as @¬A ∨ B@, the form 'assumedPostWD' uses: every
                  -- predicate walker (the range-fact collector, the measure
                  -- and free-symbol sweeps) reads 'FQOr' and 'FQNot', while
                  -- 'FQImplies' is built only for a product fact and the
                  -- range-fact collector does not enter it.
                  implies a b = FQOr [FQNot a, b]
                  t2    = [ PreObl ("gen-pre:" <> g) [(idx, FQInt)] (implies range p) | Just p <- [preG] ]
                  t3    = PreObl ("byte-range:" <> g) [(idx, FQInt), (val, FQInt)]
                            (implies (conjoinAll (range : maybe [] (: []) preG ++ [postG]))
                                     (FQAnd [ FQBinPred FQLe (FQLit 0) vV, FQBinPred FQLe vV (FQLit 255) ]))
                  parts = [ ("lemma", FQBinPred FQEq (FQApp "bytesLen" [FQVar r]) nP) ]
                  post  = conjoinAll (map snd parts)
              return . Just $ CallVC "bytes-tabulate" [nP] [] (Just t1) (Just post) parts
                                     r byteArraySort (SimpleVC [] (FQVar r)) Nothing False (t2 ++ [t3])
            _ -> return Nothing
        _ -> return Nothing
  where
    tabulateParamOk t = case t of
      TInt     -> True
      TBool    -> True
      TString  -> True
      TBytes _ -> True
      TBytesU  -> True
      -- AoC B5 (TABULATE-MAP-ARG-1, D14): an array-encodable map.
      _        -> syntEncodableMapTy t

-- `bytes-widen b`: the identity on the array (exact, no lemma). The sized
-- length is not restated, so a widened value has a length only where `b` has
-- one (FACT-AG-LEN, P2).
bodyToPredM env _ _ _ (BCall BBytesWiden [EVar b]) = do
      let bP = FQVar (fromMaybe b (Map.lookup b env))
      r <- freshName "call_bytes_widen"
      let parts = [("reflection", FQBinPred FQEq (FQVar r) bP)]
          post  = conjoinAll (map snd parts)
      return . Just $ CallVC "bytes-widen" [bP] [] Nothing (Just post) parts
                             r byteArraySort (SimpleVC [] (FQVar r)) Nothing False []

-- `bytes-slice b s e`: the range pre, and the length of the slice (partial).
bodyToPredM env se cenv sccSet (BCall BBytesSlice [EVar b, sE, eE]) = do
      let bP = FQVar (fromMaybe b (Map.lookup b env))
      mS <- bodyToPredM env se cenv sccSet sE
      mE <- bodyToPredM env se cenv sccSet eE
      case (mS, mE) of
        (Just (SimpleVC [] sP), Just (SimpleVC [] eP)) -> do
          r <- freshName "call_bytes_slice"
          let pre   = partialPre (PBytesSlice bP sP eP)
              parts = [("lemma", FQBinPred FQEq (FQApp "bytesLen" [FQVar r]) (FQBinArith FQSub eP sP))]
              post  = conjoinAll (map snd parts)
          return . Just $ CallVC "bytes-slice" [bP, sP, eP] [] (Just pre) (Just post) parts
                                 r byteArraySort (SimpleVC [] (FQVar r)) Nothing False []
        _ -> return Nothing

-- `bytes-concat a b`: the sum of the lengths (partial).
bodyToPredM env _ _ _ (BCall BBytesConcat [EVar a, EVar b]) = do
      let aP = FQVar (fromMaybe a (Map.lookup a env))
          bP = FQVar (fromMaybe b (Map.lookup b env))
      r <- freshName "call_bytes_concat"
      let parts = [("lemma", FQBinPred FQEq (FQApp "bytesLen" [FQVar r])
                                         (FQBinArith FQAdd (FQApp "bytesLen" [aP]) (FQApp "bytesLen" [bP])))]
          post  = conjoinAll (map snd parts)
      return . Just $ CallVC "bytes-concat" [aP, bP] [] Nothing (Just post) parts
                             r byteArraySort (SimpleVC [] (FQVar r)) Nothing False []

-- `bytes-concat-many xs`: a length, and nothing more (partial). The list is
-- not read, so it needs no binder.
bodyToPredM env _ _ _ (BCall BBytesConcatMany [EVar _]) = do
      r <- freshName "call_bytes_concat_many"
      let parts = [("lemma", FQBinPred FQGe (FQApp "bytesLen" [FQVar r]) (FQLit 0))]
          post  = conjoinAll (map snd parts)
      return . Just $ CallVC "bytes-concat-many" [] [] Nothing (Just post) parts
                             r byteArraySort (SimpleVC [] (FQVar r)) Nothing False []

-- `bytes-to-list b`: a list of the same length (partial).
bodyToPredM env _ _ _ (BCall BBytesToList [EVar b]) = do
      let bP = FQVar (fromMaybe b (Map.lookup b env))
      r <- freshName "call_bytes_to_list"
      let parts = [("lemma", FQBinPred FQEq (FQApp "listLen" [FQVar r]) (FQApp "bytesLen" [bP]))]
          post  = conjoinAll (map snd parts)
      return . Just $ CallVC "bytes-to-list" [bP] [] Nothing (Just post) parts
                             r FQList (SimpleVC [] (FQVar r)) Nothing False []

-- `bytes-from-string s`: one to four bytes per character (partial). `4 * strLen(s)`
-- is a constant multiplier (SIGMA-CONST-ARITH-1).
bodyToPredM env se _ _ (BCall BBytesFromString [sE])
  | Just sP <- strArgTerm env se sE = do
      r <- freshName "call_bytes_from_string"
      let lenR  = FQApp "bytesLen" [FQVar r]
          lenS  = FQApp "strLen" [sP]
          parts = [ ("lemma", FQBinPred FQLe lenS lenR)
                  , ("lemma", FQBinPred FQLe lenR (FQBinArith FQMul (FQLit 4) lenS)) ]
          post  = conjoinAll (map snd parts)
      return . Just $ CallVC "bytes-from-string" [sP] [] Nothing (Just post) parts
                             r byteArraySort (SimpleVC [] (FQVar r)) Nothing False []

-- EIf: branch into guard + then-VC + else-VC
bodyToPredM env se cenv sccSet (EIf guard thenE elseE) = do
  -- GENERIC-COMPARE-PAIR-1: a pair parameter's sort is in the reader's
  -- pairSorts, not in se. The guard sees both, so a reflected compare can take
  -- a pair operand. classifyGuardM's EVar rule admits only int, bool and Str,
  -- so no other guard reads the added entries.
  -- DECREASES-IF-GUARD-1 (AoC B4): a string or list param named by a length
  -- guard is seen at its carrier sort by the guard only ('lengthGuardSorts').
  (_, _, _, (_, pairSorts, _, _), _, cceG) <- ask
  mGuard <- lift (guardToPredM env (Map.unions [se, pairSorts, lengthGuardSorts cceG env guard]) guard)
  case mGuard of
    Nothing -> return Nothing
    Just gp -> do
      mthen <- bodyToPredM env se cenv sccSet thenE
      melse <- bodyToPredM env se cenv sccSet elseE
      case (mthen, melse) of
        (Just tvc, Just evc) -> return (Just (BranchVC gp [] tvc evc))
        _                    -> return Nothing

-- MATCH-SCRUT-BIND (L1): `(let [(k c)] … (match k …))` where `c` is a sum
-- parameter with a seeded tag and no value binder. `k` becomes an alias of `c`,
-- so a match on `k` reads the parameter's own tag and payload keys. Only when
-- the body matches on `k`; any other let keeps its LetBinding.
bodyToPredM env se cenv sccSet (ELet [(PVar v, _mType, EVar c)] body)
  | let c' = fromMaybe c (Map.lookup c env)
  , Map.member (c' <> "$tag") se
  , Map.notMember c' se
  , v `Set.member` matchedScrutVars body
  = bodyToPredM (Map.insert v c' env) se cenv sccSet body

-- SCRUT-RESULT-LET-1: a binding 'resolveKnownResult' made whose right side is a
-- name: the payload @[t v]@ of @(ok v)@, or an arm's own binder @[a t]@. The new
-- name IS the old one, so it is entered in the renaming env and nothing is
-- bound. A 'LetBinding' would need the value's sort, which this function does
-- not know for a string, bytes, list or map parameter. The env holds solver
-- names, which are unique, so a later binder cannot capture it.
bodyToPredM env se cenv sccSet (ELet [(PVar v, _, EVar c)] body)
  | any (resTmpPrefix `T.isPrefixOf`) [v, c]
  = bodyToPredM (Map.insert v (fromMaybe c (Map.lookup c env)) env) se cenv sccSet body

-- LET-PAT-HANG-1: a projection of a split value whose sort is known and is not
-- a pair. `check` accepts a pair pattern on such a value; the term would be
-- ill-sorted and stop the solver, so the body falls back.
bodyToPredM env se _ _ (ELet [(PVar _, _, BCall b [EVar t])] _)
  | b `elem` [BFirst, BSecond]
  , patTmpPrefix `T.isPrefixOf` t
  , Just s <- Map.lookup (fromMaybe t (Map.lookup t env)) se
  , notPair s = return Nothing
  where
    notPair (FQDataApp "Pair2" _) = False
    notPair _                     = True

-- ELet with single PVar binding: alpha-rename, emit LetBinding, recurse
bodyToPredM env se cenv sccSet (ELet [(PVar v, _mType, rhs)] body) = do
  -- AoC B4 R2 (PATH-CAP-TERM-1): a let-bound `if` whose condition and arms
  -- are all pure ('isPureIfArm', over the call set 'aNormalizeBody' got) and
  -- whose arms are both int or both bool is ONE binding, the term
  -- 'joinPureIf' builds, not two paths. It continues in the
  -- @SimpleVC [] rhsPred@ branch below with the join's sort, so the sort rules
  -- and B2c's alias refs keep applying. Otherwise the counter is restored and
  -- the path split runs as before (R1), byte for byte.
  mJoin <- case rhs of
    EIf c a b | all (isPureIfArmR (anfCallNames cenv)) [c, a, b] -> do
      seed <- lift get
      (_, _, _, (_, pairSortsJ, _, _), _, cceJ) <- ask
      mG <- lift (guardToPredM env (Map.unions [se, pairSortsJ, lengthGuardSorts cceJ env c]) c)
      mA <- bodyToPredM env se cenv sccSet a
      mB <- bodyToPredM env se cenv sccSet b
      case (mG, mA, mB) of
        (Just g, Just av, Just bv) | Just j <- joinPureIf se g av bv -> return (Just j)
        _ -> do { lift (put seed); return Nothing }
    _ -> return Nothing
  -- Translate the RHS
  mRhsVC <- case mJoin of
    Just (joined, _) -> return (Just (SimpleVC [] joined))
    Nothing          -> bodyToPredM env se cenv sccSet rhs
  -- MATCH-WIDEN-2 / LET-CALL-CONT-1: graft the let body at each leaf of a
  -- non-simple RHS VC. At each leaf, bind `v` to that leaf's result and
  -- translate `body` FRESH — fresh skolems per path, because
  -- 'collectBranchBinders' does not dedup, so grafting a shared body-'BranchVC'
  -- would double-declare its binders. The RHS guards, payload binders and call
  -- nodes are preserved; only the leaf continuation changes. The leaf binder's
  -- sort comes from 'leafSort' over the sort env extended with everything the
  -- path above the leaf declares (let binders, branch binders, call results);
  -- an undecided sort, or any leaf whose body fails to translate, is a whole
  -- fallback (Applicative Maybe short-circuit).
  -- PAYLOAD-FACT-DROP-1 (P2): the walk also carries the payload refinements of
  -- the call results above the leaf, through the path's let aliases to the
  -- grafted binder ('callAlias', the rule a plain alias has below). So a match on
  -- @(if b (mk cap) (mk cap))@ reads what a match on @(mk cap)@ reads. Each leaf
  -- has its own walk: it takes the refinements of the call on its own path only.
  -- One with no reading is carried too, and marks the match (PAYLOAD-FACT-UNREAD).
  -- The declared types ('cceDecls') take the same way.
  (refG, _, _, _, _, cceGr) <- ask
  let graftLeaves = graftFrom refG (cceDecls cceGr)
      graftFrom reAcc deAcc seAcc (SimpleVC lbs result) =
        let seP = foldr (\lb m -> Map.insert (lbName lb) (lbSort lb) m) seAcc lbs
        in case leafSort seP result of
             Nothing  -> return Nothing
             Just srt -> do
               rn <- freshName v
               let env'' = Map.insert v rn env
                   se''  = Map.insert rn srt se
                   lb    = LetBinding rn srt result
                   reP   = foldl (\re l -> Map.union (callAlias l re) re) reAcc (lbs ++ [lb])
                   deP   = foldl (\de l -> declareLB (cceAliases cceGr) l de) deAcc (lbs ++ [lb])
                   declRn = Map.lookup rn deP
               mb <- local (\(re, a, b, c, d, e) -> (Map.union re (callAlias lb reP), a, b, c, d, withDecl rn declRn e))
                           (bodyToPredM env'' se'' cenv sccSet body)
               return (prependLBs (lbs ++ [lb]) <$> mb)
      graftFrom reAcc deAcc seAcc (BranchVC g bs t e) = do
        let seB = foldr (\(n, s, _) m -> Map.insert n s m) seAcc bs
        mt <- graftFrom reAcc deAcc seB t
        me <- graftFrom reAcc deAcc seB e
        return (BranchVC g bs <$> mt <*> me)
      graftFrom reAcc deAcc seAcc (CallVC cal cargs cargEs mPre mPost pParts rVar rSort cont ck pu pp) = do
        let seC = Map.insert rVar rSort seAcc
            reC = Map.union (callResultRefs (calleeRefAt (Map.keysSet env) cenv cal cargs) refG cal rVar) reAcc
            deC = maybe deAcc (\d -> Map.insert rVar d deAcc) (callDecl cenv cal)
        mc <- graftFrom reC deC seC cont
        return ((\k -> CallVC cal cargs cargEs mPre mPost pParts rVar rSort k ck pu pp) <$> mc)
  case mRhsVC of
    Nothing -> return Nothing
    -- MAP-IF-1 (AoC B4, D9 (d)): the second leak guard. A split map
    -- parameter's bare name is undeclared, so it must never be bound to a let
    -- binder (the tail restriction of 'markTailArrLeaves' is the first guard:
    -- a right side is never marked).
    Just (SimpleVC [] (FQVar sv)) | isSplitMapName se sv -> return Nothing
    Just (SimpleVC [] rhsPred) -> do
      -- PAIR-LET-SORT-1: a `first`/`second` RHS is sorted at its projected
      -- component ('projTerm', the guard channel's reading), so a binder whose
      -- value is itself a pair is `Pair2 …`, not `int`. Every other RHS keeps
      -- 'predSortOf'.
      (_, _, _, (_, pairSortsL, _, ctorData), _, _) <- ask
      let projSort = case rhs of
            BCall b [_] | b `elem` [BFirst, BSecond]
              -> snd <$> projTerm env (Map.union se pairSortsL) (readerExpr rhs)
            -- PAIR-LET-LIT-1: a pair literal or a pair-sorted variable is
            -- sorted at its Pair2 sort too ('leafSort' reads both).
            _ -> case leafSort (Map.union se pairSortsL) rhsPred of
                   Just s@(FQDataApp "Pair2" _) -> Just s
                   _                            -> Nothing
          -- SCRUT-UNLINKED-REFUTE-1: a constructor term is sorted at its
          -- declared datatype ('CtorData'), and a variable whose sort is a
          -- datatype at that sort. 'predSortOf' made both int, so the binder
          -- had no value a match could link its tag to, and a constructor
          -- term at int crashed the solver.
          dataSort = case rhsPred of
            FQApp f _ | (d : _) <- [ d' | (c, d') <- Map.toList ctorData, fqCtorSym c == f ]
              -> Just (FQData d)
            FQVar x -> case Map.lookup x se of
              Just s@(FQData _)    -> Just s
              Just s@(FQDataApp _ _) -> Just s
              _                    -> Nothing
            _ -> Nothing
          -- STRLIT-LET-FACT-1 (F3): a string-literal RHS is sorted at Str, as
          -- 'leafSort' sorts it on the branch path. 'predSortOf' made it int,
          -- and the solver rejected `{v:int | v = strlit_…}`.
          strSort = case rhsPred of
            FQApp n [] | "strlit_" `T.isPrefixOf` n -> Just FQStr
            _ -> Nothing
      -- Alpha-rename the bound variable
      renamed <- freshName v
      let env'  = Map.insert v renamed env
          -- AoC B4 R2: a joined `if` takes the sort 'joinPureIf' decided.
          sort  = case mJoin of
            Just (_, joinSort) -> joinSort
            Nothing -> fromMaybe (predSortOf rhsPred) (projSort <|> dataSort <|> strSort)
          se'   = Map.insert renamed sort se
          lb    = LetBinding renamed sort rhsPred
      -- AoC B2c (CALLRES-MATCH-PAYLOAD-1): a let alias of a path-local
      -- binder (the `_bv_` space, BV-NAME-RESERVE-1: never a parameter) is
      -- the same value, so it carries the same call-result payload
      -- refinements. Only call-result keys live under a `_bv_` root, so a
      -- parameter alias gains no fact here (unchanged), only the mark of one
      -- with no reading.
      (refL, _, _, _, _, cceL) <- ask
      let aliasRefs = callAlias lb refL
          declL     = declOf (cceAliases cceL) (cceDecls cceL) rhsPred
      -- Recurse on body with updated env
      mBodyVC <- local (\(re, a, b, c, d, e) -> (Map.union aliasRefs re, a, b, c, d, withDecl renamed declL e))
                       (bodyToPredM env' se' cenv sccSet body)
      case mBodyVC of
        Nothing -> return Nothing
        -- SCRUT-RESULT-LET-1: an `ok` or `err` term has no sort here (the other
        -- payload's type is not known), and at int it stops the solver. When a
        -- predicate of the body names the binder, the body falls back. Otherwise
        -- the binding is left out: the solver does not need it. A leaf that
        -- returns the binder holds the term itself, as a direct `(ok e)` does,
        -- and it is admitted when the post does not name `result`.
        Just bvc | FQApp f [_] <- rhsPred, f `elem` map builtinSpelling [BOk, BErr] -> do
          (_, _, _, _, _, cceR) <- ask
          let bvc'  = mapLeafResults (applySubst (Map.singleton renamed rhsPred)) bvc
              reads vc = sanitizeFQId renamed `Set.member` vcSymbols vc
          return (if reads (if cceResultUnread cceR then bvc' else bvc) then Nothing else Just bvc')
        Just (SimpleVC lbs resultP) ->
          return (Just (SimpleVC (lb : lbs) resultP))
        Just (BranchVC gp bs tvc evc) ->
          -- Prepend this binding to both branches
          return (Just (BranchVC gp bs (prependLB lb tvc) (prependLB lb evc)))
        -- v0.9.0: SimpleVC RHS but body produces CallVC — prepend binding
        Just cvc@(CallVC {}) ->
          return (Just (prependLB lb cvc))
    -- v0.9.0: RHS is a CallVC — thread the body as the continuation (Issue 3).
    -- F-NIW-4: alias the let variable directly to the call's result var (rVar),
    -- which the CallVC continuation binds with the callee's post. Minting a fresh
    -- name here left the let var unbound (never equated to rVar) — a free variable
    -- in every constraint that referenced it (the withdraw-twice / banking_ledger
    -- crash, masked pre-F-NIW-3 by liquid-fixpoint's hyphen mis-lex).
    -- LET-CALL-CONT-1: the alias is sound ONLY when the RHS is the bare call,
    -- i.e. its continuation is the identity @SimpleVC [] (FQVar rVar)@ every call
    -- arm returns. A RHS that continues after the call — @(+ 1 (f y))@, which
    -- 'aNormalizeBody' turns into @(let [(_anf (f y))] (+ 1 _anf))@, or a
    -- user-written nested let — has a non-identity continuation; aliasing `v` to
    -- rVar there dropped the continuation and bound `v` to the bare call result
    -- (a false SAFE). Those RHS shapes take the leaf-graft path below.
    Just (CallVC cal callArgs callArgEs mPre mPost postParts rVar rSort cont ck pu pp)
      | isIdentityCont rVar cont -> do
      -- LEVER-A2.1: a map-returning callee (rSort == mapArraySort, the
      -- cross-call marker) binds its result as a SPLIT component pair — seed
      -- rVar$has/rVar$val so subsequent map ops over the let-bound name root
      -- through mapPairTermsB (env renames v → rVar; its "$has" lookup then
      -- hits these keys). The component binders themselves are declared at
      -- flatten/compile time via collectCallResultComps.
      -- A2.2-string: string-map returns (strMapArraySort marker) seed their
      -- components too, $val at the marker's value sort — so a downstream
      -- map-get over the let-bound string map is Str-sorted end to end.
      let env' = Map.insert v rVar env
          se0  = Map.insert rVar rSort se
          se'  = if isMapArrRetSort rSort
                   then Map.insert (rVar <> "$has") (markerHasSort rSort)
                          (Map.insert (rVar <> "$val") (markerValSort rSort) se0)
                   else se0
      -- AoC B2c (CALLRES-MATCH-PAYLOAD-1, route (a)): the call result
      -- carries its callee's declared return-payload refinements when the
      -- callee passes D3 R1-R3 (the driver stored them only for such a
      -- callee). Keyed under rVar, they are read only by a match on this
      -- value, for each arm's payload binder, guarded by that arm's tag.
      (refE, _, _, _, _, _) <- ask
      let seeded = callResultRefs (calleeRefAt (Map.keysSet env) cenv cal callArgs) refE cal rVar
      mBodyVC <- local (\(re, a, b, c, d, e) -> (Map.union seeded re, a, b, c, d, withDecl rVar (callDecl cenv cal) e))
                       (bodyToPredM env' se' cenv sccSet body)
      case mBodyVC of
        Nothing -> return Nothing
        Just bvc -> return $ Just $ CallVC cal callArgs callArgEs mPre mPost postParts rVar rSort bvc ck pu pp
    -- LET-CALL-CONT-1: a call RHS with a non-identity continuation — the call
    -- node stays in place and the let body is grafted at each leaf of its
    -- continuation, each leaf binding `v` to what the RHS actually evaluates to.
    Just cvc@(CallVC {}) -> graftLeaves se cvc
    -- RHS is a branch (EIf in let RHS) — hoist via flattening.
    -- Single-path degenerate branches are handled; multi-path is grafted.
    Just bvc@(BranchVC _ _ _ _) -> do
      renamed <- freshName v
      let paths = flattenBodyVC bvc
      case paths of
        -- Degenerate single-path: the branch always takes one path
        [(_, pathLBs, pathResult)]
          | Just srt <- leafSort (foldr (\lb m -> Map.insert (lbName lb) (lbSort lb) m) se pathLBs) pathResult -> do
          let env' = Map.insert v renamed env
              se'  = Map.insert renamed srt se
              lb   = LetBinding renamed srt pathResult
          mBodyVC <- bodyToPredM env' se' cenv sccSet body
          case mBodyVC of
            Nothing -> return Nothing
            Just (SimpleVC lbs resultP) ->
              return (Just (SimpleVC (pathLBs ++ [lb] ++ lbs) resultP))
            Just (BranchVC gp bs tvc evc) ->
              return (Just (BranchVC gp bs
                (prependLBs (pathLBs ++ [lb]) tvc)
                (prependLBs (pathLBs ++ [lb]) evc)))
          | otherwise -> return Nothing
        -- Multi-path (MATCH-WIDEN-2, §S4 sequential matches): thread the branch
        -- into the body instead of falling back, via 'graftLeaves' above. When
        -- `body` is itself a match this nests naturally (two sequential matches).
        _ -> graftLeaves se bvc
    _ -> return Nothing

-- ELet with multiple bindings: desugar to nested single-binding ELets
bodyToPredM env se cenv sccSet (ELet (b:bs@(_:_)) body) =
  bodyToPredM env se cenv sccSet (ELet [b] (ELet bs body))

-- LET-PAT-HANG-1: one binding whose pattern 'lowerPatternLets' kept (a
-- constructor or a literal in it). Not translated: the body falls back, with
-- the construct @let-pattern@.
bodyToPredM _ _ _ _ (ELet [_] _) = return Nothing

-- ELet with no bindings (degenerate): just translate the body
bodyToPredM env se cenv sccSet (ELet [] body) = bodyToPredM env se cenv sccSet body

-- v0.9.0 COMP-3: EMatch on Result (two-path encoding)
-- Handles: (match scrutinee ((Success s) bodyS) ((Error e) bodyE))
-- Produces: BranchVC (FQVar "_match_success_N") bodyS_VC bodyE_VC
-- Falls back on:
--   - Non-two-arm matches (general ADT → future)
--   - Constructors other than Success/Error
--   - Scrutinee translation failure
--   - Constructor-dependent postconditions (Issue 2)
--   - Unannotated return types on scrutinee calls
-- COMP-3b-general (opaque-sum elimination): a Result-typed VARIABLE scrutinee
-- (param or let-bound), detected by the derived "<v>$ok"/"<v>$err" payload-sort
-- keys the driver/ELet seeded into the SortEnv. The variable's value is opaque
-- (it is not in the value SortEnv), so we do NOT translate the scrutinee; we
-- case-split on a fresh free guard and bind each arm's payload at its declared
-- sort. Guard + payloads ride the BranchVC binder field for 'collectBranchBinders'
-- to declare (FQTrue skolems). Subsumes the former top-level flat-Result
-- special-case; fires at any nesting depth.
-- SCRUT-SHADOW-TAG-1: the raw keys "<v>$ok"/"<v>$err", "<v>$<Ctor>" and
-- "<v>$tag" are seeded only under PARAMETER names, and a parameter is never in
-- the renaming env (it starts empty). A parameter name that IS in the env has
-- been shadowed by a let (or an arm payload), and its raw keys are the outer
-- parameter's. Reading them made an inner match on the shadowing binding reuse
-- the parameter's tag, so the inner live arm's guard was false and its VCs
-- vacuous. Such a name falls through to the MATCH-SCRUT-BIND clause, which
-- resolves it through the env. A name in the env with no seeded keys (a compiler
-- ANF temp `_bv_anf_N` bound to a call result, a fresh let name) is not a
-- shadowed parameter ('shadowedParam') and keeps the n-ary clause below, which
-- keys it on its env-resolved binder and takes its tags from the declaration
-- (SCRUT-UNSEEDED-TAG-1): its tag is a skolem linked to nothing, constrained
-- only by the range fact. That is sound only with the declaration's range and
-- arm tags and a skolem of its own; with every tag defaulted to 0 a wildcard
-- arm's guard was false, and with the raw name two nested lets shared one tag,
-- so in both cases an arm's VCs were vacuous.
--
-- SCRUT-RESULT-LET-1: a payload that is a Result parameter, @(ok c)@, is matched
-- as that parameter. An env value is never shadowed; @c@ must not be a key,
-- because its raw "$ok" and "$err" keys are read by source name.
bodyToPredM env se cenv sccSet (EMatch (EVar t) arms)
  | resTmpPrefix `T.isPrefixOf` t
  , Just c <- Map.lookup t env
  , Map.notMember c env
  , Map.member (c <> "$ok") se
  = bodyToPredM env se cenv sccSet (EMatch (EVar c) arms)

bodyToPredM env se cenv sccSet (EMatch (EVar r) arms)
  | not (shadowedParam env se r)
  , Just (sV, sB, eV, eB) <- classifyResultArms arms
  , Just okSort  <- Map.lookup (r <> "$ok")  se
  , Just errSort <- Map.lookup (r <> "$err") se
  = do (refEnv, _, _, _, _, _) <- ask
       -- Result: arm1 = Success = tag 0 (Result posts are not tag-desugared, so arm order suffices).
       buildOpaqueSumBranch env se cenv sccSet r 0
         (Just (sV, okSort,  Map.lookup (r <> "$ok")  refEnv), sB)
         (Just (eV, errSort, Map.lookup (r <> "$err") refEnv), eB)

-- COMP-4 (d-elim): the same opaque-sum elimination for an arbitrary admissible
-- two-arm USER sum type, detected by per-constructor "<v>$<Ctor>" payload-sort
-- keys the driver seeded for the scrutinee variable. Ctor-agnostic generalization
-- of the Result clause above (which keeps its "$ok"/"$err" key scheme). A match
-- whose scrutinee var was not seeded (non-admissible/recursive payload) does not
-- match here and falls through to the generic path → fallback.
-- COMP-4 (d-elim) + MATCH-WIDEN (v0.14.12, mixed arms): a two-arm user-sum match
-- where each arm is a single-payload OR nullary constructor. A payload arm requires
-- its "<v>$<Ctor>" sort key to be seeded (admissible payload); a nullary arm needs
-- no key and binds no payload. A payload arm whose key is absent (non-admissible /
-- recursive payload) fails 'armOk' → falls through to the generic path → fallback.
-- MATCH-WIDEN-2: n-arm (≥2) user-sum match. Each constructor arm discriminates on
-- its declaration-order tag `<r>$tag = k`; the arms compose as a right-nested
-- BranchVC chain (first-match ¬prior), n=2 being byte-identical to the prior
-- binary encoding. A payload arm requires its `<r>$<Ctor>` sort key (admissible
-- payload); an arm whose key is absent (non-admissible/recursive) → whole match
-- falls back. With no wildcard, the arms must name every constructor
-- (ENUM-MATCH-EXHAUST-1, checked in buildOpaqueSumBranchN).
-- SCRUT-SHADOW-TAG-1: not for a shadowed parameter (see the Result clause
-- above); that scrutinee takes MATCH-SCRUT-BIND below.
bodyToPredM env se cenv sccSet (EMatch (EVar r) arms)
  | not (shadowedParam env se r)
  , Just (ctorArms, mWild) <- classifyNArmAdtArms arms
  , not (null ctorArms)
  , all (\(c, mv, _) -> armOk c mv) ctorArms
  = do (refEnv, stm, _, (_, _, declTags, _), _, _) <- ask
       -- The scrutinee's declaration-order tag map gives each arm's tag and the
       -- constructor count n (for the tag range fact `tag ∈ {0..n-1}`).
       -- SCRUT-UNSEEDED-TAG-1: a seeded parameter takes it from ScrutTags. A
       -- scrutinee with no ScrutTags entry (a let value, a call result or its ANF
       -- temp, an L1 alias) takes it from the type declaration ('DeclTags',
       -- every sum, all-nullary enums included): the first arm constructor's
       -- sum, which must declare every arm constructor. The old defaults (every
       -- tag 0, n = the number of constructor arms) pinned `tag = 0` under a
       -- wildcard, so the wildcard arm's guard was false and its VCs vacuous. A
       -- tag is never defaulted: when no map covers every arm constructor (an
       -- unknown, ambiguous or qualified constructor, constructors of two sums),
       -- the match is not translated here and falls back.
       let ctors    = [ c | (c, _, _) <- ctorArms ]
           fromDecl = case ctors of
             c0 : _ -> Map.lookup c0 declTags
             []     -> Nothing
       -- SCRUT-UNLINKED-REFUTE-1: the map is passed whole, so a scrutinee
       -- with a datatype-sorted value binder gets the is$ tester facts that
       -- link its tag to the value. Any other unseeded scrutinee (an enum or
       -- alias-sum call result, sorted int) keeps the range-only tag.
       case (Map.lookup r' stm <|> fromDecl, bindWildArm se arms (Just r) r' mWild) of
         (Just tags, Just mWild') | all (`Map.member` tags) ctors ->
           let armTuples = [ (tags Map.! c, armPayload refEnv c mv, b) | (c, mv, b) <- ctorArms ]
           in buildOpaqueSumBranchN env se cenv sccSet r' tags armTuples mWild'
         _ -> return Nothing
  where
    -- SCRUT-UNSEEDED-TAG-1: a rebound name (a let value, an ANF temp, an L1
    -- alias) is keyed on its env-resolved binder, as MATCH-SCRUT-BIND does: the
    -- scrutinee, its `$tag` skolem, its payload keys and any value link. Keyed
    -- on the raw source name, two nested `let [[y …]]` shared one `y$tag`, so
    -- the inner arm's guard contradicted the outer path and its VCs were
    -- vacuous. A parameter is not in the env and keeps its own name.
    r' = fromMaybe r (Map.lookup r env)
    armOk _ Nothing  = True                           -- nullary arm: always fine
    armOk c (Just _) = Map.member (r' <> "$" <> c) se  -- payload arm: must be seeded
    armPayload _      _ Nothing  = Nothing
    armPayload refEnv c (Just v) =
      (\s -> (v, s, Map.lookup (r' <> "$" <> c) refEnv)) <$> Map.lookup (r' <> "$" <> c) se

-- MATCH-SCRUT-BIND / MATCH-DEAD-PAYLOAD: a user-sum match the clause above does
-- not take. (a) A variable scrutinee whose keys are not under its source name
-- (a `let` alias of a sum parameter, a let-bound call result at a datatype
-- sort), or a parameter with an arm whose payload is not admissible. (b) A pair
-- projection `(first v)` / `(second v)` of a DECLARED pair, which gets a fresh
-- binder equal to its term. A projection is never left free: a pair param the
-- driver does not declare fails 'sortableComponent', and the signature guard
-- then sends the whole function to fallback, so no free-tag case is reachable
-- (measured: `[s: (R, Ctl)]` with a recursive R). The sum's
-- shape comes from the arm constructors ('CtorSums'). A payload arm whose
-- variable the arm does not use needs no admissible sort key (MATCH-DEAD-PAYLOAD).
-- A linked match still links that arm, through a skolem at the field sort:
-- dropping the link would lose the arm's constructor equality and could refute
-- a correct body.
bodyToPredM env se cenv sccSet (EMatch scr arms)
  | isNothing (classifyResultArms arms)
  , Just (ctorArms@((c0, _, _) : _), mWild) <- classifyNArmAdtArms arms
  , Just target <- scrutTarget scr
  = do (_, stm, _, (csums, pairSorts, _, _), _, _) <- ask
       case Map.lookup c0 csums of
         Just (tags, pays, fields) | all (\(c, _, _) -> Map.member c tags) ctorArms ->
           case target of
             Left r'
               | Map.member r' stm || Map.member (r' <> "$tag") se || isDataSort (Map.lookup r' se)
               , Just mWild' <- bindWildArm se arms (scrutSrc scr) r' mWild
               -> sumArms r' (Map.union se (payKeys r' pays)) tags fields ctorArms mWild'
               | otherwise -> return Nothing
             Right (v', sel) ->
               let pick s0 s1 = if sel == (0 :: Int) then s0 else s1
               in case Map.lookup v' pairSorts <|> Map.lookup v' se of
                 Just (FQDataApp "Pair2" [s0, s1])
                   | s@(FQData _) <- pick s0 s1 -> do
                   sHat <- freshName "_scrut"
                   let lb  = LetBinding sHat s (FQApp (pick "pair2_0" "pair2_1") [FQVar v'])
                       se' = Map.insert sHat s (Map.union se (payKeys sHat pays))
                   case bindWildArm se' arms Nothing sHat mWild of
                     Just mWild' -> fmap (prependLB lb) <$>
                       local (\(re, a, b, c, d, e) ->
                                (re, a, b, c, d, withDecl sHat (declOf (cceAliases e) (cceDecls e) (lbRhs lb)) e))
                             (sumArms sHat se' tags fields ctorArms mWild')
                     Nothing     -> return Nothing
                 _ -> return Nothing
         _ -> return Nothing
  where
    resolve n = fromMaybe n (Map.lookup n env)
    scrutTarget (EVar r)                 = Just (Left (resolve r))
    scrutTarget (BCall BFirst  [EVar v]) = Just (Right (resolve v, 0))
    scrutTarget (BCall BSecond [EVar v]) = Just (Right (resolve v, 1))
    scrutTarget _                        = Nothing
    scrutSrc (EVar r) = Just r
    scrutSrc _        = Nothing
    isDataSort (Just (FQData _)) = True
    isDataSort _                 = False
    payKeys r pays = Map.fromList [ (r <> "$" <> c, s) | (c, s) <- Map.toList pays ]
    -- An unused payload binds nothing when the scrutinee is unlinked. When it is
    -- linked, the arm's link `tag = k ⇒ r = Cₖ p` needs `p`, so the payload
    -- binds as an unconstrained skolem at the datatype's own field sort. A sum
    -- that reaches recursion (fields = Nothing) takes neither path.
    sumArms r se' tags fields ctorArms mWild = do
      (refEnv, _, _, _, _, _) <- ask
      let linked = isDataSort (Map.lookup r se')
          key c  = r <> "$" <> c
          dead v b = not (payloadUsed v b)
          armOk (_, Nothing, _) = True
          armOk (c, Just v, b)  = Map.member (key c) se'
                                  || (dead v b && maybe False (\fs -> not linked || Map.member c fs) fields)
          payload c (Just v) b
            | Just s <- Map.lookup (key c) se' = Just (v, s, Map.lookup (key c) refEnv)
            | linked, dead v b, Just s <- fields >>= Map.lookup c = Just (v, s, Nothing)
          payload _ _ _ = Nothing
      if all armOk ctorArms
        then local (\(a, m, b, d, pv, cc) -> (a, Map.insert r tags m, b, d, pv, cc)) $
               buildOpaqueSumBranchN env se' cenv sccSet r tags
                 [ (Map.findWithDefault 0 c tags, payload c mv b, b) | (c, mv, b) <- ctorArms ] mWild
        else return Nothing
    -- Conservative: an await or a do block counts as a use.
    payloadUsed v b = exprMentionsVar v b || opaque b
    opaque (EAwait _)     = True
    opaque (EDo _)        = True
    opaque (EApp _ as)    = any opaque as
    opaque (EPrim _ _ as)     = any opaque as
    opaque (EIf c t e)    = any opaque [c, t, e]
    opaque (ELet bs b)    = any (\(_, _, e) -> opaque e) bs || opaque b
    opaque (EMatch e cs)  = opaque e || any (opaque . snd) cs
    opaque (EPair a b)    = opaque a || opaque b
    opaque (ELambda _ b)  = opaque b
    opaque _              = False

bodyToPredM env se cenv sccSet (EMatch scrutinee arms)
  -- Must be exactly 2 arms with Success and Error constructors
  | Just (successVar, successBody, errorVar, errorBody) <- classifyResultArms arms
  = do
    (_, _, _, _, _, cceB5) <- ask
    -- AoC B5, LIST-TAIL-MATCH-1 (plan D7): a DIRECT scrutinee that is one of
    -- the three Result builtins (list-tail, list-head, list-nth) has no
    -- scrutinee VC of its own. Its 'CallVC' is built below, after the match
    -- guard is fresh, because both of its post parts name the guard. A list
    -- argument is a variable; list-nth's index any 'SimpleVC' int term.
    -- Anything else, a let-bound scrutinee among them, falls back as before.
    let listArgB5 v = FQVar (fromMaybe v (Map.lookup v env))
        elemOfB5 v | Map.notMember v env = Map.lookup v (cceListElemSorts cceB5)
                   | otherwise           = Nothing
    mScrut <- case scrutinee of
      BNamed f aEs | f `Set.member` resultArmBuiltins ->
        case (f, aEs) of
          ("list-nth", [EVar v, iE]) -> do
            mi <- bodyToPredM env se cenv sccSet iE
            return $ case mi of
              Just (SimpleVC [] iP) -> Just (Left (f, [listArgB5 v, iP], elemOfB5 v))
              _                     -> Nothing
          (_, [EVar v]) | f /= "list-nth" -> return (Just (Left (f, [listArgB5 v], elemOfB5 v)))
          _ -> return Nothing
      _ -> fmap Right <$> bodyToPredM env se cenv sccSet scrutinee
    case mScrut of
      Nothing -> return Nothing
      -- D7: an element payload over a list whose element sort is unknown is
      -- admitted only when the arm does not read it.
      Just (Left (f, _, Nothing))
        | f /= "list-tail", exprMentionsVar successVar successBody -> return Nothing
      Just scrut -> do
        -- AoC B5: a Result builtin has no scrutinee VC; @true@ links nothing
        -- (no 'linkVar', no B2c payload refinement: 'callRef' is 'Nothing').
        let scrutVC = either (const (SimpleVC [] FQTrue)) id scrut
        -- Determine the ok/err sorts from the scrutinee's type
        -- For EVar: look up in sort env (conservative: assume FQInt)
        -- For CallVC: use the callee's return type from ContractEnv
        -- AoC B5 (D7): list-tail's payload is a list; list-head's and
        -- list-nth's the parameter's element sort (or, unused, int); the
        -- Error payload a string.
        let (okSort, errSort) = case scrut of
              Left (f, _, mElem) ->
                (if f == "list-tail" then FQList else fromMaybe FQInt mElem, FQStr)
              _ -> case scrutinee of
               EApp fname _ | fname `Map.member` cenv ->
                let (_, _, mRetType) = cenv Map.! fname
                in case mRetType of
                     Just (TResult okT errT) -> (typeToSort okT, typeToSort errT)
                     _                       -> (FQInt, FQInt)
               -- SUM-VALUE-1: a variable with the Result datatype sort (a
               -- hoisted call result) carries its payload sorts.
               _ | Just (FQDataApp "Result" [a, b]) <- scrutResultSort -> (a, b)
               _ -> (FQInt, FQInt)  -- fallback: assume int payloads
            scrutResultSort = case scrutVC of
              SimpleVC [] (FQVar rv) -> Map.lookup rv se
              _                      -> Nothing

        -- Generate fresh names for payload variables and match guard
        successRenamed <- freshName successVar
        errorRenamed   <- freshName errorVar
        guardVar       <- freshName "_match_success"

        -- PAYLOAD-FACT-DROP-1: the scrutinee's declared type gives each payload's.
        let scrDecl = case scrutVC of
              CallVC { cvCallee = c } -> callDecl cenv c
              SimpleVC _ t            -> declOf (cceAliases cceB5) (cceDecls cceB5) t
              _                       -> Nothing
            okDecl  = payloadDecl (cceAliases cceB5) scrDecl "$ok"
            errDecl = payloadDecl (cceAliases cceB5) scrDecl "$err"
            declaring n d = local (\(re, a, b, c, dd, e) -> (re, a, b, c, dd, withDecl n d e))

        -- Success branch: bind payload variable, translate body
        let envS = Map.insert successVar successRenamed env
            seS  = Map.insert successRenamed okSort se
        mSuccessVC <- declaring successRenamed okDecl (bodyToPredM envS seS cenv sccSet successBody)

        -- Error branch: bind payload variable, translate body
        let envE = Map.insert errorVar errorRenamed env
            seE  = Map.insert errorRenamed errSort se
        mErrorVC <- declaring errorRenamed errDecl (bodyToPredM envE seE cenv sccSet errorBody)

        (refC, _, _, _, _, _) <- ask
        case (mSuccessVC, mErrorVC) of
          (Just svc, Just evc) -> do
            -- For CallVC scrutinee: thread as let-binding + branch
            -- For SimpleVC scrutinee: just branch with synthetic guard
            -- SUM-VALUE-1: when the scrutinee is a call whose result has the
            -- Result datatype sort (CALLEE-DATA-SORT-1), link the free guard to
            -- it: guard ⇒ r = ok s, ¬guard ⇒ r = err e. The callee's assumed
            -- post then decides the arm. Otherwise the binders stay FQTrue.
            let linkTo rv =
                    ( FQOr [ FQNot (FQVar guardVar)
                           , FQBinPred FQEq (FQVar rv) (FQApp "ok" [FQVar successRenamed]) ]
                    , FQOr [ FQVar guardVar
                           , FQBinPred FQEq (FQVar rv) (FQApp "err" [FQVar errorRenamed]) ] )
                linkVar = case scrutVC of
                  CallVC { cvResultVar = rv, cvResultSort = FQDataApp "Result" _ } -> Just rv
                  SimpleVC [] (FQVar rv) | Just (FQDataApp "Result" _) <- scrutResultSort -> Just rv
                  _ -> Nothing
                armLinks = maybe (FQTrue, FQTrue) linkTo linkVar
                -- SCRUT-IF-FREEVAR-1: the result binder is path-local (a call
                -- result or a let binder: the `_bv_` prefix, BV-NAME-RESERVE-1),
                -- while the guard and payload binders are declared in every
                -- constraint env ('collectBranchBinders'). The links ride a
                -- 'LetFact' on the match's own path instead, inside the call's
                -- continuation, where the result binder is declared.
                pathLocal = maybe False ("_bv_" `T.isPrefixOf`) linkVar
                onBinders = if pathLocal then (FQTrue, FQTrue) else armLinks
                -- AoC B2c (CALLRES-MATCH-PAYLOAD-1, route (a)): a CALL-result
                -- scrutinee (the bare call, or a path-local binder the ELet
                -- clause keyed) of a callee that passes D3 R1-R3 gives each
                -- payload binder the declared refinement of its arm, ONLY
                -- inside that arm: `¬guard ∨ p_ok(s)`, `guard ∨ p_err(e)`.
                -- A parameter scrutinee is not read here (no `_bv_` root).
                -- The facts ride the match's own path-local 'LetFact' (after
                -- the call, never the payload binders, which every constraint
                -- env of the function declares): on a binder, two uninhabited
                -- arms would make every env false, the call's own pre
                -- obligation included.
                callRef k = case scrutVC of
                  CallVC { cvCallee = c, cvArgs = as, cvResultVar = rv } ->
                    Map.lookup (rv <> k) (callResultRefs (calleeRefAt (Map.keysSet env) cenv c as) refC c rv)
                  SimpleVC [] (FQVar rv) | "_bv_" `T.isPrefixOf` rv ->
                    Map.lookup (rv <> k) refC
                  _ -> Nothing
                armRef k bnd inArm = case callRef k >>= \(xb, p) -> exprToPredR (renameVar xb bnd p) of
                  Just p | p /= FQTrue -> FQOr [inArm, p]
                  _                    -> FQTrue
                okRef  = armRef "$ok"  successRenamed (FQNot (FQVar guardVar))
                errRef = armRef "$err" errorRenamed   (FQVar guardVar)
                refFacts = [ p | p <- [okRef, errRef], p /= FQTrue ]
                unread   = any (refUnread . callRef) ["$ok", "$err"]
                matchBinders = [(guardVar, FQBool, FQTrue), (successRenamed, okSort, fst onBinders), (errorRenamed, errSort, snd onBinders)]
                factConj = (if pathLocal then [fst armLinks, snd armLinks] else []) ++ refFacts
            mFactName <- if pathLocal || not (null refFacts) then Just <$> freshName "tagfact" else return Nothing
            let withFact vc = maybe vc (\fn -> prependLB (LetFact fn FQBool (FQAnd factConj)) vc) mFactName
                seeds = [ sd | (n, d, k) <- [(successRenamed, okDecl, "$ok"), (errorRenamed, errDecl, "$err")]
                             , Just sd <- [payloadSeed (cceAliases cceB5) n d (isJust (callRef k))] ]
                branch = prependLBs seeds (markUnread unread (withFact (BranchVC (FQVar guardVar) matchBinders svc evc)))
            case scrut of
             -- AoC B5, LIST-TAIL-MATCH-1 (plan D7): the builtin's 'CallVC',
             -- with the branch as its continuation. No pre (each is total).
             -- Its post is the lemma table's two guarded parts, Success then
             -- Error, each read only under its own arm's guard. The result
             -- binder is at int, never the Result datatype sort (D7 (a)):
             -- no part names it, so it carries no fact and links no arm.
             Left (f, aPs, _) -> do
              rv <- freshName ("call_" <> T.replace "-" "_" f)
              let parts = case lookupContainerLemma f of
                    Just (LemmaRow _ ArmPair (Arms build)) ->
                      build (FQVar guardVar) (FQVar successRenamed) aPs
                    _ -> []
              if length parts /= 2
                then return Nothing
                else return . Just $
                  CallVC f aPs [] Nothing (Just (conjoinAll (map snd parts))) parts
                         rv FQInt branch Nothing False []
             Right _ -> case scrutVC of
              SimpleVC [] _scrutPred ->
                return (Just branch)
              CallVC { cvResultVar = rv, cvContinuation = k } | isIdentityCont rv k ->
                -- The scrutinee is a function call — wrap the branch as CallVC continuation
                -- The CallVC result is the match scrutinee; branch discriminates its constructor
                -- LET-CALL-CONT-1: only a BARE call (identity continuation);
                -- a scrutinee that continues after the call falls through.
                return (Just (setCallVCContinuation scrutVC branch))
              _ ->
                -- Scrutinee produced a complex VC (branch, etc.) — fallback
                return Nothing
          _ -> return Nothing

-- Everything else: match, app (user-defined without contract), lambda, etc. → fallback
-- COMP-4 (a): a constructor application (uppercase head; not a cenv callee or a
-- builtin op, which are lowercase) — e.g. (Rejected reason) — reflects into the
-- native FQData constructor term `(ctor args)`. The strict-core gate admits only
-- admissible-sum constructors, so a ctor reaching a body-faithful VC is declared
-- (typeSorts real arities); the field name is the selector. The ctor symbol is
-- routed through `fqCtorSym` to agree with emitCtor's declaration symbol.
bodyToPredM env se cenv sccSet (EApp ctor args)
  | isUpperCtorHead ctor = do
      let tr (VarLike v) = return (Just (FQVar (fromMaybe v (Map.lookup v env))))
          tr a        = do mv <- bodyToPredM env se cenv sccSet a
                           return $ case mv of Just (SimpleVC [] p) -> Just p; _ -> Nothing
      margs <- mapM tr args
      return $ (\fas -> SimpleVC [] (FQApp (fqCtorSym ctor) fas)) <$> sequence margs

-- COMP-4-RESULT: the lowercase Result builtins `ok`/`err` constructed in a body reflect
-- to the native Result constructor term (the uppercase clause above misses them).
bodyToPredM env se cenv sccSet (BCall b [a])
  | b `elem` [BOk, BErr] = do
      let tr (VarLike v) = return (Just (FQVar (fromMaybe v (Map.lookup v env))))
          tr e        = do mv <- bodyToPredM env se cenv sccSet e
                           return $ case mv of Just (SimpleVC [] p) -> Just p; _ -> Nothing
      ma <- tr a
      return $ (\p -> SimpleVC [] (FQApp (builtinSpelling b) [p])) <$> ma

-- PAIR-RET: a pair construction in a body reflects to the Pair2 constructor term so a
-- function returning `(pair a b)` is body-faithful for a projection post. Mirrors the
-- COMP-4 (a) constructor clause above (the `tr` helper handles EVar specially and
-- recurses for compound operands).
bodyToPredM env se cenv sccSet (EPair a b) = do
  let tr (VarLike v) = return (Just (FQVar (fromMaybe v (Map.lookup v env))))
      tr e        = do mv <- bodyToPredM env se cenv sccSet e
                       return $ case mv of Just (SimpleVC [] p) -> Just p; _ -> Nothing
  pa <- tr a
  pb <- tr b
  return $ (\x y -> SimpleVC [] (FQApp "pair2" [x, y])) <$> pa <*> pb
-- PAIR-RET: a body that *is* a projection (`(first p)` / `(second p)` over a pair var).
-- PAIR-NEST-PROJ-1: a `first`/`second` chain over a pair-sorted variable, at any
-- depth, reflects to the composed selectors. 'projTerm' reads each step's
-- component off the applied `Pair2 s0 s1`, so a projection of a non-pair is
-- refused. The one-level form over a variable whose sort is not known here
-- keeps its PAIR-RET translation unchanged.
bodyToPredM env se _ _ e@(BCall sel [a])
  | sel `elem` [BFirst, BSecond] = do
      (_, _, _, (_, pairSorts, _, _), _, _) <- ask
      return $ case (projTerm env (Map.union se pairSorts) (readerExpr e), a) of
        (Just (t, _), _) -> Just (SimpleVC [] t)
        (Nothing, EVar v) ->
          Just (SimpleVC [] (FQApp (if sel == BFirst then "pair2_0" else "pair2_1")
                                   [FQVar (fromMaybe v (Map.lookup v env))]))
        _ -> Nothing

bodyToPredM _ _ _ _ _ = return Nothing

-- | SCRUT-SHADOW-TAG-1: @r@ is a sum parameter's name that a binding inside the
-- body has shadowed: it is in the renaming env, and the driver seeded raw keys
-- under it. The driver seeds "<v>$tag" for every sum parameter with two or more
-- constructors (Result included) and "<v>$ok" for every Result parameter. The
-- ScrutTags map ('stm') holds only a subset of the "$tag"-seeded parameters
-- (plus names 'sumArms' resolved, which are never a rebound source name), so
-- testing it as well would add nothing; the check stays pure and the two raw
-- clauses keep it as a guard, so a shadowed parameter falls through.
shadowedParam :: Map Name Name -> SortEnv -> Name -> Bool
shadowedParam env se r =
  Map.member r env && (Map.member (r <> "$tag") se || Map.member (r <> "$ok") se)

-- | COMP-3b-general / COMP-4 (d-elim): build the opaque-sum elimination
-- skolem-branch for a two-arm match on an opaque (param/let-bound) variable
-- scrutinee. Each arm's payload binds as an FQTrue skolem at its declared sort;
-- the synthetic free guard + the two payloads ride the BranchVC binder field for
-- 'collectBranchBinders' to declare. The scrutinee value is opaque (absent from
-- the value SortEnv), so it is never translated — the case-split is on the fresh
-- guard, and exhaustiveness/distinctness are discharged structurally (the
-- type-checker's two-arm coverage + the boolean guard), staying in QF-LIA.
buildOpaqueSumBranch
  :: Map Name Name -> SortEnv -> ContractEnv -> Set.Set Name
  -> Name                                               -- ^ MATCH-WIDEN STRETCH: scrutinee var (tag discrimination)
  -> Int                                                -- ^ arm-1 constructor's declaration-order tag
  -> (Maybe (Name, FQSort, Maybe (Name, Expr)), Expr)   -- ^ arm 1: optional (payload var, sort, refinement), body
  -> (Maybe (Name, FQSort, Maybe (Name, Expr)), Expr)   -- ^ arm 2
  -> ReaderT BodyCtx (State Int) (Maybe BodyVC)
-- MATCH-WIDEN (v0.14.12): each arm's payload is OPTIONAL. A nullary arm of a mixed
-- sum (Nothing) binds no payload and contributes no skolem binder; a single-payload
-- arm (Just …) is the d-elim behavior unchanged. First-match is the boolean guard
-- (arm 1 = guard-true, arm 2 = guard-false = ¬arm1), unchanged.
buildOpaqueSumBranch env se cenv sccSet scrutVar tag1 (mp1, b1) (mp2, b2) = do
  -- MATCH-WIDEN STRETCH (v0.14.12): discriminate arms on a free int TAG equality
  -- `(= <scrut>$tag 0)` (arm1) / `¬` (arm2, via flattenBodyVC's FQNot), instead of a
  -- fresh unconstrained boolean. CONSERVATIVE EXTENSION: on existing matches the arm
  -- bodies never mention the tag, so `svc under (tag=0)` ≡ `svc unconditional` — same
  -- discharge and refutation. It becomes load-bearing only for a post that references
  -- the scrutinee's constructor (desugared to `<scrut>$tag=k` in S3). The range fact
  -- `tag ∈ {0,1}` keeps the else-arm `¬(tag=0)` ≡ `tag=1`. Stays QF-LIA (no testers).
  let tagVar = scrutVar <> "$tag"
      guardP = FQBinPred FQEq (FQVar tagVar) (FQLit (toInteger tag1))
      rangeF = FQOr [ FQBinPred FQEq (FQVar tagVar) (FQLit 0)
                    , FQBinPred FQEq (FQVar tagVar) (FQLit 1) ]
      -- SUM-VALUE-1: the Result arm link, as in 'buildOpaqueSumBranchN'. The
      -- only caller is the Result clause, whose arm 1 is Success (`ok`, tag 0)
      -- and arm 2 is Error (`err`, tag 1). Only when the scrutinee has a
      -- declared Result value binder; otherwise the .fq is unchanged.
      linked = case Map.lookup scrutVar se of
        Just (FQDataApp "Result" _) -> tag1 == 0
        _                           -> False
      -- SCRUT-IF-FREEVAR-1: as in 'buildOpaqueSumBranchN', a link that names a
      -- path-local value binder (a let binder or a call result: the `_bv_`
      -- prefix, BV-NAME-RESERVE-1) leaves the payload binders, which every
      -- constraint env declares, and rides a 'LetFact' on the match's own
      -- path. A function-wide (parameter) value binder keeps it on the binder.
      pathLocal = "_bv_" `T.isPrefixOf` scrutVar
      linkPred k ctor r = FQOr [ FQNot (FQBinPred FQEq (FQVar tagVar) (FQLit k))
                               , FQBinPred FQEq (FQVar scrutVar) (FQApp ctor [payloadTerm k ctor r]) ]
      -- SCRUT-RESULT-LET-1: a payload binder whose declared sort is not the
      -- field's cannot stand in the link: the term is ill-sorted and stops the
      -- solver for the whole file. The selector can, `tag = k => v = ok (ok_0 v)`:
      -- it is true of every run and still ties the value to its tag.
      payloadTerm k ctor r
        | k `elem` illSorted = FQApp (ctor <> "_0") [FQVar scrutVar]
        | otherwise          = FQVar r
      -- The arms (0 is Success) whose payload binder is not at the field's sort.
      illSorted = case Map.lookup scrutVar se of
        Just (FQDataApp "Result" fs) | linked -> [ k | (k, Just (_, s, _), f) <- zip3 [0, 1] [mp1, mp2] fs, s /= f ]
        _                                     -> []
      -- Such a binder is tied to nothing, so an arm that reads it could refute
      -- correct code, or name it in an ill-sorted term. The match is refused.
      readsIllSorted = or [ readsVar v b | (k, Just (v, _, _), b) <- zip3 [0, 1] [mp1, mp2] [b1, b2], k `elem` illSorted ]
      -- PAYLOAD-REFINE-GUARD-1: as in 'buildOpaqueSumBranchN', a payload's
      -- declared refinement holds only on its own arm, `tag /= k ∨ p`.
      guardRef k bs = [ (r, s, if p == FQTrue then p
                                 else FQOr [ FQNot (FQBinPred FQEq (FQVar tagVar) (FQLit (toInteger k))), p ])
                      | (r, s, p) <- bs ]
      link k ctor bs = [ (r, s, if not linked || pathLocal then p else
                           let l = linkPred k ctor r
                           in if p == FQTrue then l else FQAnd [p, l])
                       | (r, s, p) <- bs ]
      movedLinks k ctor bs = [ linkPred k ctor r | linked, pathLocal, (r, _, _) <- bs ]
  -- PAYLOAD-FACT-DROP-1: the declared type of each arm's payload.
  (_, _, _, _, _, cceS) <- ask
  let armDecl k = payloadDecl (cceAliases cceS) (Map.lookup scrutVar (cceDecls cceS)) (if k == tag1 then "$ok" else "$err")
      inArm k bs = local (\(re, a, b, c, d, e) -> (re, a, b, c, d, foldr (\(r, _, _) -> withDecl r (armDecl k)) e bs))
      seedsOf k mp bs = [ sd | (Just (_, _, mref), (r, _, _)) <- zip [mp] bs
                             , Just sd <- [payloadSeed (cceAliases cceS) r (armDecl k) (isJust mref)] ]
  if readsIllSorted then return Nothing else do
    (env1, se1, binders1a) <- bindArm mp1
    let binders1 = link 0 "ok" (guardRef tag1 binders1a)
    mvc1 <- inArm tag1 binders1a (bodyToPredM env1 se1 cenv sccSet b1)
    (env2, se2, binders2a) <- bindArm mp2
    let binders2 = link 1 "err" (guardRef (1 - tag1) binders2a)
    mvc2 <- inArm (1 - tag1) binders2a (bodyToPredM env2 se2 cenv sccSet b2)
    -- The fresh name is taken after both arms are translated, as in the N builder.
    let factConj = movedLinks 0 "ok" binders1a ++ movedLinks 1 "err" binders2a
    mFactName <- if null factConj then return Nothing else Just <$> freshName "tagfact"
    let withFact vc = maybe vc (\fn -> prependLB (LetFact fn FQBool (FQAnd factConj)) vc) mFactName
    return $ case (mvc1, mvc2) of
      (Just vc1, Just vc2) ->
        Just (prependLBs (seedsOf tag1 mp1 binders1a ++ seedsOf (1 - tag1) mp2 binders2a)
               (markUnread unread (withFact (BranchVC guardP
                       ((tagVar, FQInt, rangeF) : binders1 ++ binders2)
                       vc1 vc2))))
      _ -> Nothing
  where
    unread = or [ refUnread mref | Just (_, _, mref) <- [mp1, mp2] ]
    -- COMP-4 (b): declare a payload at its DECLARED refinement (sound because the
    -- intro-side obligation makes every caller prove it); Nothing → FQTrue skolem
    -- (d-elim). A nullary arm binds nothing and declares no skolem. The caller
    -- guards the refinement by the arm's tag ('guardRef', PAYLOAD-REFINE-GUARD-1).
    -- A refinement with no reading binds FQTrue too, and marks the tree ('unread').
    bindArm Nothing = return (env, se, [])
    bindArm (Just (v, s, mref)) = do
      r <- freshName v
      let armPred = case mref of
            Nothing      -> FQTrue
            Just (xb, p) -> fromMaybe FQTrue (exprToPredR (renameVar xb r p))
      return (Map.insert v r env, Map.insert r s se, [(r, s, armPred)])

-- | MATCH-WIDEN-2: n-way generalization of 'buildOpaqueSumBranch'. Builds a
-- right-nested 'BranchVC' chain discriminating each constructor arm on its
-- declaration-order tag `<v>$tag = kᵢ`, with the final arm (or an explicit
-- wildcard) as the terminal `¬prior` else. The tag range fact `tag ∈ {0..n-1}`
-- and every arm's payload skolem binder ride the OUTERMOST branch's binder field
-- (declared by 'collectBranchBinders'); inner branches carry none. At n=2 with no
-- wildcard this is byte-identical to 'buildOpaqueSumBranch' (one BranchVC, the
-- tag binder + both payload binders, then=arm1, else=arm2). With no wildcard,
-- the arms must name every constructor (checked below, ENUM-MATCH-EXHAUST-1),
-- so the terminal else soundly covers the remaining constructor. Any arm body outside the fragment (Nothing)
-- → whole match falls back. Stays QF-LIA (no datatype testers).
-- | ARM-BINDER-SHADOW (AoC B2b step 7, adversary F1, site (b)): a final
-- 'PVar' catch-all arm binder scopes over its arm body and denotes the
-- scrutinee value there, whatever outer name it shadows. 'classifyNArmAdtArms'
-- returns the wildcard body without its binder, so the body read the outer
-- name (a parameter or a let: a false refutation or a false verified). The
-- binder is bound to the scrutinee's value binder by a @let@ around the body,
-- which the ELet clauses translate (a fresh binder equal to the value, or the
-- MATCH-SCRUT-BIND alias of a seeded parameter; no sort, whole fallback).
--   * 'Just' the body unchanged: no 'PVar' tail, the binder is not mentioned,
--     or it is the scrutinee variable itself (the same value).
--   * 'Nothing' (the match falls back): the value binder is int-sorted (an enum
--     or alias-sum call result). Its tag is a skolem linked to nothing, so the
--     binder would be a value no arm guard agrees with. Before, such a binder
--     was a free variable (fallback) or read the outer name.
bindWildArm :: SortEnv -> [(Pattern, Expr)] -> Maybe Name -> Name -> Maybe Expr -> Maybe (Maybe Expr)
bindWildArm se arms mSrc scrVar mWild = case (mWild, reverse arms) of
  (Just b, (PVar x, _) : _)
    | Just x == mSrc || not (armBinderMayMention x b) -> Just mWild
    | Just s <- Map.lookup scrVar se, not (dataSorted s) -> Nothing
    | otherwise -> Just (Just (ELet [(PVar x, Nothing, EVar scrVar)] b))
  _ -> Just mWild
  where
    dataSorted (FQData _)      = True
    dataSorted (FQDataApp _ _) = True
    dataSorted _               = False

-- | Conservative mention test for an arm binder: any form it does not inspect
-- counts as a use (so a binding is never dropped by mistake).
armBinderMayMention :: Name -> Expr -> Bool
armBinderMayMention x = m
  where
    m (EVar n)      = n == x
    m (ELit _)      = False
    m (EHole _)     = False
    m (EApp f as)   = f == x || any m as
    m (EPrim _ _ as)    = any m as
    m (EIf c t e)   = m c || m t || m e
    m (ELet bs b)   = any (\(_, _, r) -> m r) bs || m b
    m (EMatch s cs) = m s || any (m . snd) cs
    m (EPair a b)   = m a || m b
    m (ELambda _ b) = m b
    m _             = True

buildOpaqueSumBranchN
  :: Map Name Name -> SortEnv -> ContractEnv -> Set.Set Name
  -> Name                                                    -- ^ scrutinee var (tag discrimination)
  -> Map Name Int                                            -- ^ constructor → declaration tag (range fact, testers)
  -> [(Int, Maybe (Name, FQSort, Maybe (Name, Expr)), Expr)] -- ^ constructor arms: (tag, optional payload, body)
  -> Maybe Expr                                              -- ^ optional wildcard-tail body (terminal else)
  -> ReaderT BodyCtx (State Int) (Maybe BodyVC)
-- ENUM-MATCH-EXHAUST-1 (AoC B5 step 9, operator amendment 11): with no
-- wildcard tail, the last arm is the terminal else, which is sound only when
-- the arms name every constructor of the sum. 'TypeCheck.checkExhaustive' does
-- not establish that when the scrutinee's type is unknown (a call to a @def@
-- with no return annotation, or a let-bound value of one), and codegen then
-- emits a run-time @non-exhaustive match@. Such a match is not translated; the
-- function falls back.
buildOpaqueSumBranchN _ _ _ _ _ tags arms Nothing
  | not (Set.fromList (Map.elems tags) `Set.isSubsetOf` Set.fromList [ t | (t, _, _) <- arms ])
  = return Nothing
buildOpaqueSumBranchN env se cenv sccSet scrutVar tags arms mWild = do
  let nCtors  = Map.size tags
      tagVar  = scrutVar <> "$tag"
      rangeF  = FQOr [ FQBinPred FQEq (FQVar tagVar) (FQLit (toInteger i)) | i <- [0 .. nCtors - 1] ]
      tagEq t = FQBinPred FQEq (FQVar tagVar) (FQLit (toInteger t))
  -- SUM-VALUE-1: when the scrutinee also has a declared value binder (its
  -- datatype sort is in the SortEnv), link each arm to it: `tag = k ⇒ v = Cₖ p`.
  -- The link is true of every run, so it is sound as a hypothesis, and it is
  -- guarded by the tag, so two arms never assert contradictory values.
  -- Where the link rides depends on where the value binder is declared:
  --   * a function-wide value binder (a seeded parameter: 'sumValBinds') is
  --     declared in every constraint env, so a payload arm carries the link on
  --     its payload binder and a nullary arm on the tag binder (unchanged);
  --   * SCRUT-IF-FREEVAR-1: a path-local value binder (a let binder or a call
  --     result) is declared only on its own path, while the tag and payload
  --     binders are declared in every env ('collectBranchBinders'). A link on
  --     them named the value binder in the envs of the other paths
  --     (W-FQ-FREEVAR, VC withdrawn). So the links ride the match's own
  --     'LetFact' (the `_bv_tagfact_N` binder, beside the tester facts), which
  --     sits on the path where the value binder is declared.
  -- Path-local is tested by the `_bv_` prefix: every function-wide binder is
  -- named after a source parameter, and BV-NAME-RESERVE-1 makes both parsers
  -- refuse `_bv_` in a source binder, so only emitter-made (let, call result,
  -- payload) binders carry it.
  -- Without a value binder nothing changes (byte-identical .fq).
  -- SCRUT-RESULT-LET-1: @scrutVar@ is a solver name: every caller resolves the
  -- source name through the env first. So the link is about the value that is
  -- matched even when the body rebinds that spelling, as in
  -- @(match (ok b) ((Success a) (let [[b ..]] (match a ..))) ..)@. A test for
  -- @scrutVar@ among the env's source names here refuted that correct body.
  (_, stm, _, (_, _, _, ctorData), _, cceN) <- ask
  let linked = case Map.lookup scrutVar se of
        Just (FQData _) -> True
        _               -> False
      pathLocal = "_bv_" `T.isPrefixOf` scrutVar
      -- ADV-1 (as for the tester facts below): only a sum this .fq declares
      -- has constructor symbols that sort, so only its links move. That is a
      -- local sum or a reached imported one (SCRUT-IMPORTED-TAG-1, plan D2:
      -- 'declaredSums'). A sum without a @data@ line keeps its links where
      -- they were (on the binders, W-FQ-FREEVAR off the path). A declared
      -- sum that a collision drops (FQ-CTOR-SYM-COLLIDE-1) is still in this
      -- table, but every constraint naming its symbols, the testers and
      -- links here included, routes its function whole ('dataTouch').
      moveLinks = pathLocal && declaredHere
      -- ADV-1: the testers exist only for a datatype the .fq declares, local
      -- or reached imported. A value of a sum outside it is datatype-sorted
      -- but has no @data@ declaration here, so it keeps the range-only tag.
      declaredHere = case Map.lookup scrutVar se of
        Just (FQData d) -> d `Set.member` declaredData ctorData
        _               -> False
      ctorOf t = listToMaybe [ c | Just m <- [Map.lookup scrutVar stm]
                                 , (c, k) <- Map.toList m, k == t ]
      armLink t args = case ctorOf t of
        Just c | linked -> Just (FQOr [ FQNot (tagEq t)
                                      , FQBinPred FQEq (FQVar scrutVar)
                                                       (FQApp (fqCtorSym c) args) ])
        _               -> Nothing
      nullaryLinks = [ l | (t, Nothing, _) <- arms, Just l <- [armLink t []] ]
      -- SCRUT-UNLINKED-REFUTE-1: with a value binder, the tag is DEFINED by
      -- it: `(tag = k) <=> is$Cₖ(v)` for every constructor of the sum, written
      -- as two implications. k is the declaration tag the arm guards use (one
      -- map feeds both), so the fact is true of every run. Without it the tag
      -- of a let-bound value was a skolem linked to nothing, and a wildcard arm
      -- no run reaches was checked as live (a false refutation). The facts are
      -- one 'LetFact' prepended to the match's own VC, never the tag binder:
      -- the tag binder is declared in every constraint env of the function,
      -- the value binder only on its own path (W-FQ-FREEVAR otherwise). The
      -- path-local arm links (SCRUT-IF-FREEVAR-1, above) join them there.
      tester c  = FQApp ("is$" <> fqCtorSym c) [FQVar scrutVar]
      testerFacts
        | linked && declaredHere =
            concat [ [ FQOr [FQNot (tagEq k), tester c]
                     , FQOr [tagEq k, FQNot (tester c)] ]
                   | (c, k) <- Map.toList tags ]
        | otherwise = []
      -- The tag binder keeps the range fact; a nullary link stays on it only
      -- for a function-wide value binder.
      tagFact = if null nullaryLinks || moveLinks then rangeF else FQAnd (rangeF : nullaryLinks)
  -- Bind then translate each arm in source order (preserves the freshName counter
  -- order, so n=2 output is byte-identical to the binary builder).
  -- PAYLOAD-REFINE-GUARD-1: every arm's payload binder is declared in every
  -- constraint env of the function ('collectBranchBinders'), so its declared
  -- refinement is guarded by the arm's tag, `tag /= k ∨ p`, as the SUM-VALUE-1
  -- link is. Unguarded, an empty payload type on one constructor (`(and (> v 5)
  -- (< v 3))`, `(> v v)`) made every env false and every constraint vacuous. On
  -- its own arm the path guard gives `tag = k`, so the refinement is still usable.
  -- SCRUT-IF-FREEVAR-1: for a path-local value binder the payload link leaves
  -- the payload binder (which keeps its guarded refinement) and is returned
  -- for the match's LetFact instead.
  armResults <- forM arms $ \(tag, mp, b) -> do
    (env', se', bindersA) <- bindArm mp
    -- PAYLOAD-FACT-DROP-1: the declared type of this arm's payload.
    let armDecl = listToMaybe [ d | (c, k) <- Map.toList tags, k == tag
                                  , Just d <- [payloadDecl (cceAliases cceN) (Map.lookup scrutVar (cceDecls cceN)) ("$" <> c)] ]
        inArm   = local (\(re, a, m, c, d, e) -> (re, a, m, c, d, foldr (\(r, _, _) -> withDecl r armDecl) e bindersA))
        seeds   = [ sd | (Just (_, _, mref), (r, _, _)) <- zip [mp] bindersA
                       , Just sd <- [payloadSeed (cceAliases cceN) r armDecl (isJust mref)] ]
    let guardRef p = if p == FQTrue then p else FQOr [ FQNot (tagEq tag), p ]
        -- AoC B2c (CALLRES-MATCH-PAYLOAD-1, route (a)): a path-local
        -- scrutinee's payload refinement can only be a call result's (the
        -- ELet call-binding clause is the one place that keys a `_bv_` root),
        -- so it rides the match's own 'LetFact', tag-guarded, after the call.
        -- On the binder, which every constraint env declares, two uninhabited
        -- arms would make every env false, the call's own pre included.
        -- Before B2c no `_bv_` root had a refinement: unchanged elsewhere.
        binders0   = if pathLocal then [ (r, s, FQTrue) | (r, s, _) <- bindersA ] else bindersA
        movedRefs  = [ guardRef p | pathLocal, (_, _, p) <- bindersA, p /= FQTrue ]
        binders = [ (r, s, maybe (guardRef p)
                                 (\l -> if p == FQTrue then l else FQAnd [guardRef p, l])
                                 (if moveLinks then Nothing else armLink tag [FQVar r]))
                  | (r, s, p) <- binders0 ]
        movedLinks = [ l | moveLinks, (r, _, _) <- binders0, Just l <- [armLink tag [FQVar r]] ]
    mvc <- inArm (bodyToPredM env' se' cenv sccSet b)
    return ((tag, binders, movedLinks ++ movedRefs, mvc), seeds)
  let armVCs = map fst armResults
  mWildVC <- traverse (bodyToPredM env se cenv sccSet) mWild
  let movedNullary = if moveLinks then nullaryLinks else []
      factConj     = testerFacts ++ movedNullary ++ concat [ ls | (_, _, ls, _) <- armVCs ]
  mFactName <- if null factConj then return Nothing else Just <$> freshName "tagfact"
  let withFact vc = prependLBs (concatMap snd armResults) $ markUnread unread $
        maybe vc (\fn -> prependLB (LetFact fn FQBool (FQAnd factConj)) vc) mFactName
  let allArmVCs = sequence [ mvc | (_, _, _, mvc) <- armVCs ]
      wildOk    = case mWild of
                    Nothing -> Just Nothing
                    Just _  -> case mWildVC of Just (Just vc) -> Just (Just vc); _ -> Nothing
  case (allArmVCs, wildOk) of
    (Just vcs, Just mwvc) ->
      let tagged     = zip3 [ t | (t, _, _, _) <- armVCs ] [ bs | (_, bs, _, _) <- armVCs ] vcs
          allBinders = concat [ bs | (_, bs, _, _) <- armVCs ]
          (branchArms, terminalVC) = case mwvc of
            Just wvc -> (tagged, wvc)                              -- wildcard = terminal else
            Nothing  -> (init tagged, (\(_, _, vc) -> vc) (last tagged))  -- last arm = terminal else
          branchTags = [ t | (t, _, _) <- branchArms ]
      in case branchArms of
           [] -> return (Just (withFact terminalVC))  -- degenerate: wildcard-only match
           -- Soundness: the chain's tag guards must be DISTINCT, else a later arm's
           -- `¬prior ∧ tag=kᵢ` collapses to false (vacuous, never checked). Non-distinct
           -- tags mean the scrutinee's ScrutTags were not seeded (e.g. an int-valued
           -- enum reaching here unseeded, or a bodyToPredFrom unit call) → fall back.
           -- n=2 has a single branch guard, so this never trips it (byte-identity).
           _ | length (nub branchTags) /= length branchTags -> return Nothing
           ((tag1, _, vc1) : rest) ->
             let inner = foldr (\(tag, _, vc) acc -> BranchVC (tagEq tag) [] vc acc) terminalVC rest
             in return (Just (withFact (BranchVC (tagEq tag1)
                                       ((tagVar, FQInt, tagFact) : allBinders)
                                       vc1 inner)))
    _ -> return Nothing
  where
    -- PAYLOAD-FACT-UNREAD: an arm's declared refinement has no reading.
    unread = or [ refUnread mref | (_, Just (_, _, mref), _) <- arms ]
    bindArm Nothing = return (env, se, [])
    bindArm (Just (v, s, mref)) = do
      r <- freshName v
      let armPred = case mref of
            Nothing      -> FQTrue
            Just (xb, p) -> fromMaybe FQTrue (exprToPredR (renameVar xb r p))
      return (Map.insert v r env, Map.insert r s se, [(r, s, armPred)])

-- ---------------------------------------------------------------------------
-- Guard translation (v0.8.0, v0.10: extracted to GuardClassifier.hs)
-- ---------------------------------------------------------------------------

-- | Translates guard expressions to FQPred. Delegates to the shared
-- classifyGuardM core in GuardClassifier.hs (v0.10 drift mitigation,
-- spec §4.2.4). Behavioral equivalent of the pre-extraction guardToPredM.
guardToPredM :: Map Name Name -> SortEnv -> Expr -> State Int (Maybe FQPred)
guardToPredM env se = classifyGuardM env se . readerExpr

-- ---------------------------------------------------------------------------
-- Flattening and path counting (v0.8.0)
-- ---------------------------------------------------------------------------

-- | Flatten a BodyVC tree into a list of paths.
-- Each path is (guard, let-bindings, result predicate).
-- For SimpleVC, the guard is FQTrue (unconditional).
-- For BranchVC, each branch produces paths with guard conjunction.
flattenBodyVC :: BodyVC -> [FlatPath]
flattenBodyVC = map (\(p, _, _) -> p) . flattenBodyVCTagged

-- | CALL-RESULT-MARK-1 (byte-io-proposal Rev 2b item 2.3, condition C1): the
-- same paths as 'flattenBodyVC', which is its projection, so the two cannot
-- disagree and the .fq text cannot change. Each path also carries, apart, the
-- atoms of its branch guards and the atoms of the call posts on it.
-- 'flattenBodyVC' merges the two into one path guard, and the clause-1 cone
-- must tell a recorded fact (a post) from a path atom (a guard).
flattenBodyVCTagged :: BodyVC -> [(FlatPath, [FQPred], [FQPred])]
flattenBodyVCTagged (SimpleVC lbs result) = [((FQTrue, lbs, result), [], [])]
flattenBodyVCTagged (BranchVC guard _ thenVC elseVC) =
  let thenPaths = [ ((conjoin guard g, lbs, r), atomsOf guard ++ gs, ps)
                  | ((g, lbs, r), gs, ps) <- flattenBodyVCTagged thenVC ]
      elsePaths = [ ((conjoin (FQNot guard) g, lbs, r), atomsOf (FQNot guard) ++ gs, ps)
                  | ((g, lbs, r), gs, ps) <- flattenBodyVCTagged elseVC ]
  in thenPaths ++ elsePaths
-- v0.9.0: Flatten a CallVC by threading postcondition as guard and
-- result variable as let-binding into the continuation paths.
-- The precondition obligation is emitted separately during constraint
-- emission — it is NOT folded into the body-post constraint.
flattenBodyVCTagged (CallVC _callee _args _argEs _mPre mPost _pParts resultVar resultSort cont _ _ _) =
  let contPaths = flattenBodyVCTagged cont
      -- Add result variable as a let-binding and postcondition as guard
      resultLB = LetBinding resultVar resultSort (FQVar resultVar)
      -- LEVER-A2.1: a map-returning callee's result is a SPLIT component pair;
      -- declare the components (self-eq declaration, the resultLB pattern) so
      -- the assumed post and downstream map ops that root on them are bound.
      -- A2.2-string: string-map returns split too; $val at the marker's value sort.
      compLBs = [ LetBinding (resultVar <> sfx) srt (FQVar (resultVar <> sfx))
                | isMapArrRetSort resultSort
                , (sfx, srt) <- [ ("$has", markerHasSort resultSort)
                                , ("$val", markerValSort resultSort) ] ]
  in [ ( ( conjoinAll [guard, fromMaybe FQTrue mPost]
         , resultLB : compLBs ++ lbs
         , resultPred )
       , gs
       , maybe [] atomsOf mPost ++ ps )
     | ((guard, lbs, resultPred), gs, ps) <- contPaths
     ]

-- | LEVER-A2.1: does any flattened path RETURN an array-sorted let-bound var
-- (a map-returning call's result)? The generic body-post constraint equates
-- `result` (int reft) against the path result — ill-sorted for an array var,
-- so the caller routes to fallback instead (§6.1).
-- MAP-IF-1 (AoC B4, D9 (b)): a path whose result is a split map parameter
-- (the 'markTailArrLeaves' leaf, 'isSplitMapName' over the function's sort
-- env) counts too, so the decision below and 'pinnableTail' stay one.
arrayResultPath :: SortEnv -> BodyVC -> Bool
arrayResultPath se bvc = any (arrTail se) (flattenBodyVC bvc)

-- | MAP-RET-CALL (A4 F-2): is this flattened path's tail a map-returning
-- CALL-RESULT var (a marker-sorted LetBinding on the path)? Every path must be
-- for the component-pinned tail-call emission. MAP-IF-1 (AoC B4, D9 (b)): a
-- split map parameter tail (declared only as v$has / v$val) is pinnable too,
-- so a parameter leaf beside a call leaf pins each leaf to its own
-- components. A scalar tail, or a map leaf whose type 'mapArrEncodableTy'
-- refuses (it has no split binders), still routes the function to fallback.
pinnableTail :: SortEnv -> (FQPred, [LetBinding], FQPred) -> Bool
pinnableTail = arrTail

-- | The shared leaf test of 'arrayResultPath' and 'pinnableTail'.
arrTail :: SortEnv -> (FQPred, [LetBinding], FQPred) -> Bool
arrTail se (_, lbs, rp) = case rp of
  FQVar v -> any (\lb -> lbName lb == v && isMapArrRetSort (lbSort lb)) lbs
             || isSplitMapName se v
  _       -> False

-- | MAP-IF-1 (AoC B4, D9): a split map parameter — declared only through its
-- components @v$has@ / @v$val@, never under its bare name.
isSplitMapName :: SortEnv -> Name -> Bool
isSplitMapName se v =
     Map.notMember v se
  && Map.member (v <> "$has") se
  && Map.member (v <> "$val") se

-- | Per-path outermost-branch provenance, in the SAME order as 'flattenBodyVC'.
-- For each flattened path: @Just True@ if it descends from the then-subtree of
-- the outermost 'BranchVC', @Just False@ from the else-subtree, @Nothing@ if the
-- tree has no branch (unconditional). Used to localize a refuted arm structurally
-- rather than by a path-index midpoint, which mislabels under unbalanced nesting
-- (unequal then/else path counts). Mirrors 'flattenBodyVC's recursion so the two
-- lists align positionally.
pathBranchSides :: BodyVC -> [Maybe Bool]
pathBranchSides (SimpleVC _ _)             = [Nothing]
pathBranchSides (BranchVC _ _ thenVC elseVC) =
  [Just True  | _ <- flattenBodyVC thenVC] ++
  [Just False | _ <- flattenBodyVC elseVC]
pathBranchSides (CallVC _ _ _ _ _ _ _ _ cont _ _ _)  = pathBranchSides cont

-- | Count paths in a BodyVC tree with an upper bound.
-- Stops counting once the limit is exceeded (avoids state explosion).
countPathsBounded :: Int -> BodyVC -> Int
countPathsBounded limit = go
  where
    go (SimpleVC _ _) = 1
    go (BranchVC _ _ tvc evc) =
      let tc = go tvc
      in if tc >= limit then tc
         else let ec = go evc
              in min limit (tc + ec)
    go (CallVC _ _ _ _ _ _ _ _ cont _ _ _) = go cont  -- v0.9.0: paths determined by continuation

-- | v0.9.0: Collect all call-pre obligations from a BodyVC tree.
-- Returns (calleeName, preconditionPred, pathGuard) for each CallVC
-- that has a non-Nothing precondition obligation.
-- Path guards are accumulated through BranchVC nodes.
-- F-NIW-4: each obligation carries its path's prior-call context — the result var,
-- sort, and assumed post of every CallVC on the path before it. A later call whose
-- precondition references an earlier call's result (e.g. withdraw-twice's
-- `(withdraw after-first second)`) is then provable under the earlier call's
-- assumed post (assume-guarantee; the trust meet over those callees is taken
-- downstream by TrustReport over the syntactic call graph). Without this context
-- the result var is a free variable in the param-scoped call-pre constraint.
-- | COMP-4 (b) intro-side: every (callee, translated-args) call site in the VC
-- tree, for emitting per-call payload-subtyping obligations. Path-independent
-- (the subtyping is a static fact about the arg/param types, not a runtime
-- obligation), so guards/context are not collected.
collectCallSites :: BodyVC -> [(Name, [FQPred])]
collectCallSites (SimpleVC _ _)               = []
collectCallSites (BranchVC _ _ t e)           = collectCallSites t ++ collectCallSites e
collectCallSites (CallVC c args _ _ _ _ _ _ cont _ _ _) = (c, args) : collectCallSites cont

-- ---------------------------------------------------------------------------
-- PAYLOAD-RETURN-CHECK-1 (AoC B2c, plan Rev 4 D3/D5): a sum or Result return
-- owes its declared payload refinement at each return leaf.
-- ---------------------------------------------------------------------------

-- | Every call-result binder of the tree, mapped to its callee. Binder names
-- are fresh and unique across the tree, so one whole-tree map is sound.
-- | AoC B2c (CALLRES-MATCH-PAYLOAD-1): the RefEnv key of a callee's declared
-- return-payload refinement for arm key @k@ (@$ok@, @$err@, @$<Ctor>@). The
-- @\@ret:@ prefix cannot spell a source binder or an emitter binder, so no
-- parameter or scrutinee key ever reads it by accident.
callRetRefKey :: Name -> Text -> Name
callRetRefKey callee k = "@ret:" <> callee <> k

-- | The @$<arm>@-keyed RefEnv entries stored under the root @r@, re-keyed by
-- their arm suffix. A key continues past @r@ only with @$@, so the root
-- @_bv_call_f_1@ does not pick up @_bv_call_f_10$C@.
refsUnder :: Name -> RefEnv -> [(Text, (Name, Expr))]
refsUnder r re =
  [ (k, ref) | (key, ref) <- Map.toList re
             , Just k <- [T.stripPrefix r key], "$" `T.isPrefixOf` k ]

-- | AoC B2c (CALLRES-MATCH-PAYLOAD-1): the payload refinements a call result
-- bound to @rv@ carries, from its callee's 'callRetRefKey' entries (present
-- only for a callee that passes D3 R1-R3), keyed under @rv@ as the match
-- clauses read a scrutinee's keys.
--
-- Each refinement is instantiated at the call ('calleeRefAt', the first
-- argument) before the caller reads it. One that cannot be is kept as
-- 'unreadRef', never dropped, so a match that takes the payload falls back
-- (PAYLOAD-FACT-UNREAD). A let alias copies it with the other keys.
callResultRefs :: ((Name, Expr) -> Maybe (Name, Expr)) -> RefEnv -> Name -> Name -> RefEnv
callResultRefs atCall re callee rv =
  Map.fromList [ (rv <> k, fromMaybe unreadRef (atCall ref))
               | (k, ref) <- refsUnder ("@ret:" <> callee) re ]

-- ---------------------------------------------------------------------------
-- PAYLOAD-FACT-UNREAD (NAME-RESOLVE-1 step 6, Amendment 10)
--
-- A declared payload refinement can lack a reading in two ways: the predicate
-- is outside the fragment (@(< (abs s) 4)@), or it names a callee parameter
-- whose argument is an expression ('instantiateRef' gives 'Nothing'). A match
-- used to bind such a payload with no fact and stay body-faithful, so a correct
-- function that needs the fact was REFUTED. The match now marks its tree, and
-- the driver sends the owning function to fallback (construct payload-sub).
-- ---------------------------------------------------------------------------

-- | A refinement known to exist, with no reading at this call. A hole is
-- outside 'exprToPredR' by construction, so 'refUnread' holds of it.
unreadRef :: (Name, Expr)
unreadRef = (payloadBinder, EHole (HNamed "payload%unread"))

-- | A payload has a declared refinement and the solver cannot be given it.
refUnread :: Maybe (Name, Expr) -> Bool
refUnread = maybe False (isNothing . exprToPredR . snd)

-- | The entries with no reading.
unreadRefs :: RefEnv -> RefEnv
unreadRefs = Map.filter (refUnread . Just)

-- | The unread payload refinements a let alias @x = y@ passes on to @x@.
unreadAlias :: LetBinding -> RefEnv -> RefEnv
unreadAlias lb re = case lb of
  LetBinding x _ (FQVar y) -> unreadRefs (Map.fromList [ (x <> k, ref) | (k, ref) <- refsUnder y re ])
  _                        -> Map.empty

-- | The payload refinements a let alias passes on. An alias of a path-local
-- binder (the @_bv_@ space, BV-NAME-RESERVE-1: never a parameter) is the same
-- value, so it takes all of them: only a call result has keys there. An alias of
-- a parameter takes only the unread ones, and assumes nothing.
callAlias :: LetBinding -> RefEnv -> RefEnv
callAlias lb re = case lb of
  LetBinding x _ (FQVar y)
    | "_bv_" `T.isPrefixOf` y -> Map.fromList [ (x <> k, ref) | (k, ref) <- refsUnder y re ]
  _                           -> unreadAlias lb re

-- ---------------------------------------------------------------------------
-- PAYLOAD-FACT-DROP-1 (P3, P4): a declared refinement that is not assumed
--
-- Two kinds of payload refinement reach no constraint. The callee has no post,
-- so nothing proves what it returns; or the refinement is below the top of the
-- payload type (in a pair, a list or a nested sum), where the place that makes
-- the value does not check it (PAIR-REFINE-ENTRY-1). To assume either could
-- prove a false post. The match leaves a 'LetSeed' note per such payload
-- instead, and a failed proof that depends on it is not a disproof.
-- ---------------------------------------------------------------------------

-- | The name of every 'LetSeed'. No user or 'freshName' binder holds @%@.
seedMark :: Name
seedMark = "_bv_payload%seed"

-- | The declared type of a term: a known name, a projection, or a built pair.
declOf :: AliasMap -> Map Name DeclTy -> FQPred -> Maybe DeclTy
declOf am de t = case t of
  FQVar x               -> Map.lookup x de
  FQApp "pair2"   [a, b] -> Just (DeclPair (declOf am de a) (declOf am de b))
  FQApp "pair2_0" [a]    -> comps a >>= fst
  FQApp "pair2_1" [a]    -> comps a >>= snd
  -- both sides have one LLMLL type; keep the one whose alias holds a refinement
  FQIte _ a b            -> case declOf am de a of
    Just d@(DeclTy ty _) | refinedBelowTop am ty -> Just d
    da                                           -> declOf am de b <|> da
  _                      -> Nothing
  where
    comps a = case declOf am de a of
      Just (DeclPair x y) -> Just (x, y)
      Just (DeclTy ty src) | TPair x y <- resolveAliasTy am ty
                          -> Just (Just (DeclTy x src), Just (DeclTy y src))
      _                   -> Nothing

-- | The declared type of a call's result.
callDecl :: ContractEnv -> Name -> Maybe DeclTy
callDecl cenv c = case Map.lookup c cenv of
  Just (_, _, Just rt) -> Just (DeclTy rt c)
  _                    -> Nothing

-- | The declared type of the payload under an arm key ('payloadArms').
payloadDecl :: AliasMap -> Maybe DeclTy -> Text -> Maybe DeclTy
payloadDecl am md key = case md of
  Just (DeclTy t src) -> (`DeclTy` src) <$> lookup key (payloadArms am t)
  _                   -> Nothing

withDecl :: Name -> Maybe DeclTy -> CallCtorEqCtx -> CallCtorEqCtx
withDecl n md cc = maybe cc (\d -> cc { cceDecls = Map.insert n d (cceDecls cc) }) md

-- | What one entry of a path's let list adds to the declared types.
declareLB :: AliasMap -> LetBinding -> Map Name DeclTy -> Map Name DeclTy
declareLB am lb de = case lb of
  LetSeed _ _ _ n d  -> Map.insert n d de
  LetBinding x _ rhs -> maybe de (\d -> Map.insert x d de) (declOf am de rhs)
  LetFact {}         -> de

-- | The note for a payload binder, when its declared type has a refinement that
-- is not assumed. The last argument: the match has the refinement at the top.
payloadSeed :: AliasMap -> Name -> Maybe DeclTy -> Bool -> Maybe LetBinding
payloadSeed am n md topAssumed = case md of
  Just d@(DeclTy t _)
    | (not topAssumed && isJust (payloadRefinementR am t)) || refinedBelowTop am t
    -> Just (LetSeed seedMark FQBool FQTrue n d)
  _ -> Nothing

-- | Does a type hold a refinement below its top: in a pair, a list, a map, or a
-- payload of a sum?
refinedBelowTop :: AliasMap -> Type -> Bool
refinedBelowTop am t0 = anyPart Set.empty (resolveAliasTy am t0)
  where
    anyPart seen t = case t of
      TList a      -> refined seen a
      TMap k v     -> refined seen k || refined seen v
      TResult a b  -> refined seen a || refined seen b
      TPair a b    -> refined seen a || refined seen b
      TPromise a   -> refined seen a
      TSumType cs  -> or [ refined seen a | (_, Just a) <- cs ]
      _            -> False
    refined seen t = case t of
      TDependent {}               -> True
      TCustom n | n `Set.member` seen -> False
                | otherwise       -> maybe False (refined (Set.insert n seen)) (Map.lookup n am)
      _                           -> anyPart seen t

-- | Take the 'LetSeed' notes out of a tree: each payload binder with the
-- parameter or callee its value comes from, and the tree without them.
splitSeeds :: BodyVC -> (Map Name Name, BodyVC)
splitSeeds vc = case vc of
  SimpleVC lbs r ->
    ( Map.fromList [ (n, src) | LetSeed _ _ _ n (DeclTy _ src) <- lbs ]
    , SimpleVC [ lb | lb <- lbs, not (isSeed lb) ] r )
  BranchVC g bs t e ->
    let (st, t') = splitSeeds t
        (se, e') = splitSeeds e
    in (Map.union st se, BranchVC g bs t' e')
  CallVC { cvContinuation = k } ->
    let (sk, k') = splitSeeds k in (sk, vc { cvContinuation = k' })
  where
    isSeed LetSeed {} = True
    isSeed _          = False

-- | What each call-post atom of a body defines ('PostFlows'). The tree is the
-- one before 'addCongruence': an atom of a call's own post defines the names
-- that are not in the call's arguments. A congruence fact between two calls
-- relates their results, so each result depends on its own arguments.
callPostFlows :: BodyVC -> PostFlows
callPostFlows vc0 = own ++ [ (a, congruent a) | a <- nub (concatMap (atoms . snd) (calls (addCongruence vc0))), a `notElem` map fst own ]
  where
    own = [ (a, [ ([a], names) | not (Set.null names) ])
          | (args, p) <- calls0, a <- atoms p
          , let names = valueSymbols a `Set.difference` Set.unions (map valueSymbols args) ]
    calls0 = [ (args, p) | ((args, _), p) <- calls vc0 ]
    congruent a = [ (args, Set.singleton r) | ((args, rv), _) <- calls vc0
                                            , r <- Set.toList (valueSymbols (FQVar rv)), r `Set.member` valueSymbols a ]
    atoms = maybe [] atomsOf
    calls vc = case vc of
      SimpleVC {}        -> []
      BranchVC _ _ t e   -> calls t ++ calls e
      CallVC { cvArgs = args, cvResultVar = rv, cvPostAssumption = p, cvContinuation = k }
                         -> ((args, rv), p) : calls k

-- | The marker's binder name. Never emitted: the driver withdraws the body VC
-- first. No user or 'freshName' binder holds @%@.
unreadMark :: Name
unreadMark = "_bv_payload%unread"

-- | Mark a match's tree when it took a payload whose refinement is unread.
markUnread :: Bool -> BodyVC -> BodyVC
markUnread unread vc
  | unread    = prependLB (LetFact unreadMark FQBool FQTrue) vc
  | otherwise = vc

-- | Does a match anywhere in the tree take a payload with an unread refinement?
readsUnreadPayload :: BodyVC -> Bool
readsUnreadPayload (SimpleVC lbs _)     = any ((== unreadMark) . lbName) lbs
readsUnreadPayload (BranchVC _ _ t e)   = readsUnreadPayload t || readsUnreadPayload e
readsUnreadPayload vc@(CallVC {})       = readsUnreadPayload (cvContinuation vc)

-- ---------------------------------------------------------------------------
-- PAYLOAD-REFL-DEPENDENT (NAME-RESOLVE-1 step 6, Amendment 8 F2)
--
-- A payload refinement may name a parameter of the function whose signature it
-- is written in: @r: Result[(where [s: int] (< s cap)), string]@. That @cap@ is
-- the callee's, so the text means nothing in the caller until the call's
-- arguments replace the callee's parameters. The caller used to compare it, and
-- to assume it for a call's result, as written: a false proof whenever the
-- caller had a @cap@ of its own. Every reader of ANOTHER function's payload
-- refinement now goes through 'calleeRefAt'.
-- ---------------------------------------------------------------------------

-- | The binder an instantiated or compared refinement is written over. No user
-- name holds @%@, so it cannot capture a parameter (one named @v@, say).
payloadBinder :: Name
payloadBinder = "payload%"

-- | A refinement of a callee's signature, read at a call with these arguments.
-- Closed (it names its own binder and nothing else): as written. Otherwise the
-- callee's parameters are replaced by the arguments, when each one it names is
-- given a variable or an integer literal and the predicate binds nothing
-- itself. @Nothing@ for any other: the caller neither assumes it nor counts it
-- as shown.
--
-- The first argument is the names in scope in the caller, for a predicate that
-- applies a function: under a binder of that name the application would be read
-- as a call through the binder, so it is not closed.
instantiateRef :: Set.Set Name -> [(Name, FQPred)] -> (Name, Expr) -> Maybe (Name, Expr)
instantiateRef callerNames actuals ref@(xb, p)
  | headsOpen     = Nothing
  | null openVars = Just ref
  | bindsNames p  = Nothing
  | otherwise     = do
      sub <- traverse (\x -> (,) x <$> (lookup x actuals >>= atom)) openVars
      Just (payloadBinder, substVars (Map.fromList ((xb, EVar payloadBinder) : sub)) p)
  where
    (vars, heads) = freeNames p
    openVars  = nub [ x | x <- vars, x /= xb ]
    headsOpen = any (\h -> h `Set.member` callerNames || isJust (lookup h actuals)
                           || boundHeadTag `T.isPrefixOf` h) heads
    atom (FQVar a) = Just (EVar a)
    atom (FQLit n) = Just (ELit (LitInt n))
    atom _         = Nothing

-- | 'instantiateRef' for a callee of the contract environment. A callee with no
-- entry gives nothing.
calleeRefAt :: Set.Set Name -> ContractEnv -> Name -> [FQPred] -> (Name, Expr) -> Maybe (Name, Expr)
calleeRefAt callerNames cenv callee args ref = do
  (ps, _, _) <- Map.lookup callee cenv
  instantiateRef callerNames (zip (map fst ps) args) ref

-- | Two refinements read in ONE scope are the same predicate up to the binder.
sameRef :: (Name, Expr) -> (Name, Expr) -> Bool
sameRef (xA, pA) (xT, pT) = renameVar xA payloadBinder pA == renameVar xT payloadBinder pT

-- | The free names of an expression: those used as a value and those applied.
-- A builtin is a node, so it is neither.
freeNames :: Expr -> ([Name], [Name])
freeNames = go Set.empty
  where
    go bd e = case e of
      EVar v         -> ([ v | v `Set.notMember` bd ], [])
      EApp f as      -> ([], [ f | f `Set.notMember` bd ]) <> foldMap (go bd) as
      EPrim _ _ as   -> foldMap (go bd) as
      EIf a b c      -> foldMap (go bd) [a, b, c]
      EPair a b      -> go bd a <> go bd b
      EAwait a       -> go bd a
      ELambda ps b   -> go (foldr (Set.insert . fst) bd ps) b
      ELet bs b      -> goLet bd bs b
      EMatch x arms  -> go bd x <> foldMap (\(q, a) -> go (bindPat q bd) a) arms
      EDo steps      -> goDo bd steps
      _              -> mempty
    goLet bd [] b                  = go bd b
    goLet bd ((q, _, x) : rest) b  = go bd x <> goLet (bindPat q bd) rest b
    goDo _ []                      = mempty
    goDo bd (st : rest)            = go bd (dsExpr st) <> goDo (maybe bd (`Set.insert` bd) (dsName st)) rest
    bindPat q bd = case q of
      PVar x            -> Set.insert x bd
      PConstructor _ qs -> foldr bindPat bd qs
      _                 -> bd

-- | Does the expression hold a form that binds names, or a hole? 'substVars'
-- does not go under one.
bindsNames :: Expr -> Bool
bindsNames e = case e of
  EVar _       -> False
  ELit _       -> False
  EApp _ as    -> any bindsNames as
  EPrim _ _ as -> any bindsNames as
  EIf a b c    -> any bindsNames [a, b, c]
  EPair a b    -> bindsNames a || bindsNames b
  EAwait a     -> bindsNames a
  _            -> True

-- | Simultaneous substitution for value uses, in an expression that binds
-- nothing ('bindsNames').
substVars :: Map Name Expr -> Expr -> Expr
substVars sub = go
  where
    go e = case e of
      EVar v       -> Map.findWithDefault e v sub
      EApp f as    -> EApp f (map go as)
      EPrim p s as -> EPrim p s (map go as)
      EIf a b c    -> EIf (go a) (go b) (go c)
      EPair a b    -> EPair (go a) (go b)
      EAwait a     -> EAwait (go a)
      _            -> e

callResultCallees :: BodyVC -> Map Name (Name, [FQPred])
callResultCallees (SimpleVC _ _)     = Map.empty
callResultCallees (BranchVC _ _ t e) = Map.union (callResultCallees t) (callResultCallees e)
callResultCallees (CallVC c as _ _ _ _ rv _ cont _ _ _) = Map.insert rv (c, as) (callResultCallees cont)

-- | Every let binder of the tree ('LetBinding' only, never a 'LetFact'),
-- mapped to its right-hand side.
letAliasRhs :: BodyVC -> Map Name FQPred
letAliasRhs bvc = Map.fromList
  [ (lbName lb, lbRhs lb)
  | ((_, lbs, _), _, _) <- flattenBodyVCTagged bvc
  , lb@LetBinding{} <- lbs ]

-- | Where a value's alias chain ends (D3).
data AliasRoot
  = RootParam Name    -- ^ a parameter of the current function
  | RootCall Name [FQPred]  -- ^ the result of a call to this callee, with its arguments
  | RootCtor FQPred   -- ^ a let binder bound to a constructor term
  | RootNone          -- ^ anything else
  deriving (Show, Eq)

-- | D3 root resolution: a call-result binder is a CALL root, a parameter a
-- PARAM root, a let alias @x = y@ continues at @y@ (visited set; a self-equal
-- binder stops), a let binder bound to an application is a CTOR root.
aliasRoot :: Set.Set Name -> Map Name (Name, [FQPred]) -> Map Name FQPred -> Name -> AliasRoot
aliasRoot paramSet calls lets = go Set.empty
  where
    go seen x
      | Just (c, as) <- Map.lookup x calls = RootCall c as
      | x `Set.member` paramSet       = RootParam x
      | x `Set.member` seen           = RootNone
      | otherwise = case Map.lookup x lets of
          Just (FQVar y) | y /= x -> go (Set.insert x seen) y
          Just t@(FQApp _ _)      -> RootCtor t
          _                       -> RootNone

-- | Does a value of type @src@ carry, for every refined payload arm of
-- @target@, the identical refinement (the v0.47.0 intro-loop comparison)? Each
-- side comes with the reading of its refinements in the caller's scope
-- ('calleeRefAt', or 'Just' for a type of the caller's own signature). A
-- refinement with no such reading is not carried.
payloadArmsCarried :: AliasMap -> (Type, (Name, Expr) -> Maybe (Name, Expr))
                   -> (Type, (Name, Expr) -> Maybe (Name, Expr)) -> Bool
payloadArmsCarried aliases (target, atTarget) (src, atSrc) = all carried
  [ (k, r) | (k, payT) <- payloadArms aliases target
           , Just r <- [payloadRefinementR aliases payT] ]
  where
    carried (k, refT) = fromMaybe False $ do
      refA <- lookup k (payloadArms aliases src) >>= payloadRefinementR aliases >>= atSrc
      sameRef refA <$> atTarget refT

-- | D3: is the value named @x@ (resolved to its alias root) known to carry the
-- payload refinements of @target@ already? A PARAM root by its declared type;
-- a CALL root only for a callee in @cenv@ (R1: not a function-typed
-- parameter) whose declared return type carries the same refinements (R2)
-- and whose contract has a post (R3), so the callee's own body VC obliged its
-- return (PAYLOAD-RETURN-CHECK-1). Every other root is not reflexive.
-- @target@ comes with its reading in the caller's scope ('payloadArmsCarried').
payloadSourceReflexive
  :: AliasMap -> [(Name, Type)] -> ContractEnv -> Set.Set Name
  -> Map Name (Name, [FQPred]) -> Map Name FQPred
  -> (Type, (Name, Expr) -> Maybe (Name, Expr)) -> Name -> Bool
payloadSourceReflexive aliases params cenv fnParamNames calls lets target x =
  case aliasRoot callerNames calls lets x of
    RootParam p -> maybe False (\t -> payloadArmsCarried aliases target (t, Just)) (lookup p params)
    RootCall c as
      | c `Set.member` fnParamNames -> False                      -- R1
      | Just (_, ct, Just rt) <- Map.lookup c cenv
      , isJust (contractPost ct)                                   -- R3
      -> payloadArmsCarried aliases target (rt, calleeRefAt callerNames cenv c as)  -- R2
      | otherwise -> False
    _ -> False
  where callerNames = Set.fromList (map fst params)

-- | D5: what one return leaf owes. @Nothing@ = unplaced (the function falls
-- back, construct @payload-return@); @Just []@ = nothing owed; otherwise one
-- @(C, payload sort, payload term e, p_C over _bv_payload)@ per refined
-- constructor leaf. Constructor symbols are compared after 'fqCtorSym' (and
-- Success/Error → ok/err), so a symbol this table does not know is unplaced,
-- never a silent pass.
classifyReturnLeaf
  :: AliasMap -> Type -> (Name -> AliasRoot) -> (Name -> Bool) -> FQPred
  -> Maybe [(Text, FQSort, FQPred, FQPred)]
classifyReturnLeaf aliases rt rootOf reflexive leaf = case leaf of
  FQApp sym args -> ctorLeaf sym args
  FQVar x -> case rootOf x of
    RootCtor (FQApp sym args) -> ctorLeaf sym args
    RootParam _ | reflexive x -> Just []
    RootCall _ _ | reflexive x -> Just []
    _ -> Nothing
  _ -> Nothing
  where
    normSym "Success" = "ok"
    normSym "Error"   = "err"
    normSym s         = fqCtorSym s
    ctorTable = case resolveAliasTy aliases rt of
      TResult okT errT -> [ ("ok", ("ok", Just okT)), ("err", ("err", Just errT)) ]
      TSumType cs      -> [ (fqCtorSym c, (c, mpt)) | (c, mpt) <- cs ]
      _                -> []
    ctorLeaf sym args = case lookup (normSym sym) ctorTable of
      Nothing -> Nothing
      Just (_, Nothing)
        | null args -> Just []
        | otherwise -> Nothing
      Just (c, Just payT) -> case payloadRefinementR aliases payT of
        Nothing -> Just []
        Just (xb, p)
          | not (admissiblePayload aliases payT) -> Nothing
          | [e] <- args
          , Just pFQ <- exprToPredR (renameVar xb "_bv_payload" p)
          -> Just [(c, typeToSort (resolveAliasTy aliases payT), e, pFQ)]
          | otherwise -> Nothing

-- | TRUST-AXIOM: the sealed-builtin axioms this body VC assumed.
--
-- READ THE EMITTED TREE, NOT THE SOURCE BODY. A @CallVC "bytes-zero"@ node is
-- in this tree ONLY because the @bytes-zero@ arm of 'bodyToPredM' built it.
-- Delete that arm's axiom conjunct and the node's post changes with it, so the
-- disclosure changes with it. A second walk of the source would not be coupled
-- that way, and it would have to mirror the activation gate 'bodyToPredFromR'
-- applies through its @callNames@ set. This walk inherits that gate for free.
--
-- The traversal is 'collectCallSites' with a membership filter, so a new
-- builtin 'CallVC' arm is disclosed by adding its name to
-- 'sealedAxiomBuiltins' and nothing else.
--
-- A builtin arm with no assumed post yields no row. None exists today; the
-- 'Nothing' case is not dead, because 'CallVC' admits it by construction.
-- TRUST-AXIOM D4: ONE ROW PER BUILTIN, not per occurrence. A three-read body
-- otherwise yields three rows differing only in an index literal, all asserting
-- that `bytes-get` reflects to `Map_select`. What a reader needs is the SET of
-- sealed builtins the evidence rests on, which 'sealedAxiomBuiltins' bounds at
-- thirteen. The first occurrence supplies the representative predicate.
collectBuiltinAxioms :: Name -> BodyVC -> [BuiltinAxiom]
collectBuiltinAxioms defName = nubBy ((==) `on` baBuiltin) . go
  where
    go (SimpleVC _ _)     = []
    go (BranchVC _ _ t e) = go t ++ go e
    go (CallVC c _ _ _ mPost pParts rVar _ cont _ _ _)
      | Set.member c sealedAxiomBuiltins
      , Just post <- mPost = row c (subst c rVar cont (post : map snd pParts)) post pParts : go cont
      | otherwise          = go cont
    -- AoC sound1, B5-ADV-RESIDUE-1 item 5 (plan D7): the list-head, list-nth
    -- and list-tail rows read the Result-elimination's own binders, the match
    -- guard and the arm payloads. Their emitted names are freshName's
    -- (@_bv__match_success_2@, @_bv_t_1_0@), so the row prints the guard as
    -- @(is-ok result)@ and each payload by its source name. The strip rule
    -- drops the @_bv_@ prefix and ONLY the last @_<digits>@ (the counter): a
    -- source name @t_1@ is emitted @_bv_t_1_0@ and prints @t_1@. Text only;
    -- the .fq and the solver never see this map.
    --
    -- DISC-NAME-CAPTURE-1 (step 3 adversary F1): stripping the counter undoes
    -- the alpha-renaming that kept the payload apart from every other name in
    -- the row. A payload whose source name (as printed, i.e. sanitized)
    -- equals another free name of the rendered post or of a part (the list
    -- argument, a parameter), @result@ (the call's Result here), or the other
    -- payload's printed name keeps its emitted @_bv_@ name, which is fresh and
    -- so distinct by construction. Otherwise @(Success xs)@ over
    -- @(list-tail xs)@ would print @(listLen xs) = ((listLen xs) - 1)@.
    subst c rVar cont preds =
      Map.fromList ((rVar, FQVar "result") : armNames c rVar cont preds)
    armNames c rVar (BranchVC _ ((gName, _, _) : (sB, _, _) : (eB, _, _) : _) _ _) preds
      | Set.member c resultArmBuiltins =
          let mapped = Set.fromList [rVar, gName, sB, eB]
              others = Set.fromList
                         [ printed v | p <- preds, v <- predVars p
                                          , not (Set.member v mapped) ]
              taken0 = Set.insert "result" others
              pick (taken, acc) b =
                let src = sourceName b
                    out = if Set.member (printed src) taken then b else src
                in (Set.insert (printed out) taken, (b, FQVar out) : acc)
              (_, payloads) = foldl pick (taken0, []) [sB, eB]
          in (gName, FQApp "is-ok" [FQVar "result"]) : reverse payloads
    armNames _ _ _ _ = []
    printed v = emitDisclosure (FQVar v)
    sourceName b = case T.stripPrefix "_bv_" b of
      Nothing   -> b
      Just rest ->
        let (stem, sfx) = T.breakOnEnd "_" rest
        in if not (T.null sfx) && T.all isDigit sfx && T.length stem > 1
             then T.dropEnd 1 stem
             else rest
    -- Render the call's result binder as @result@. The emitted name is the
    -- alpha-renaming counter's (@_bv_call_bytes_zero_0@), which is an artifact
    -- of emission order and tells a reader nothing. 'AssumedFact' rows already
    -- render a clean binder, so the two disclosures read alike.
    row c sub post pParts = BuiltinAxiom
      { baDef       = defName
      , baBuiltin   = c
      , baPredicate = render post
      , baCategory  = factCategoryName FactCodegen
      , baStamp     = "codegen_semantics_version"
      -- The SAME binder rewrite and the SAME renderer as 'baPredicate', applied
      -- per part, so a conjunct reads exactly as it does inside the merged
      -- predicate. The tags came off the emitting arm ('cvPostParts'); nothing
      -- here inspects the shape of the assembled post.
      , baConjuncts = [ (tag, render p) | (tag, p) <- pParts ]
      }
      -- FQ-ARITH-FLAT-1: 'emitDisclosure', not 'emitPred'. The .fq printer
      -- drops a comparison's own pair inside a chain; the disclosure keeps it,
      -- so its text does not move with the solver's printing. 'baPredicate'
      -- renders the WHOLE post and is never rebuilt by joining the conjunct
      -- texts: a post can hold a fact that no part carries ('addCongruence'
      -- conjoins the Ackermann fact into it), and the disclosure must not drop it.
      -- The .fq printer sanitizes a symbol (@is-ok@ prints @is_ok@), so the
      -- guard's source spelling is restored on the rendered text. Only the
      -- guard mapping above writes @(is_ok result)@: the lemma parts never name
      -- the call's result binder (it is at int and carries no fact), and their
      -- other terms are the list and index arguments, never a Bool test.
      where render = T.replace "(is_ok result)" "(is-ok result)" . emitDisclosure . applySubst sub

-- | CALL-CONGRUENCE-1 (docs/design/ffi-determinism-proposal.md Part 3): add
-- the Ackermann fact @(args_i = args_j) => (r_i = r_j)@ (professor P18) for
-- each pair of calls with one congruence key on one path. The fact is
-- conjoined into the LATER call's assumed post, so every consumer of
-- 'cvPostAssumption' (the flattened body-post paths, the call-site
-- precondition walk and the descent walk) reads it with no change. It
-- relates two call results that exist, so it is sound under partial
-- correctness and strict evaluation, given a deterministic callee (D9).
addCongruence :: BodyVC -> BodyVC
addCongruence = go []
  where
    go _ vc@(SimpleVC _ _) = vc
    go prior (BranchVC g bs t e) = BranchVC g bs (go prior t) (go prior e)
    go prior (CallVC c args argEs mPre mPost pParts rv rs cont ck pu pp) =
      let facts = case ck of
            Nothing -> []
            Just k  -> [ congruenceFact (snd k) args pArgs rv pRv
                       | (k', pArgs, pRv) <- prior, k' == k
                       , length pArgs == length args ]
          mPost' | null facts = mPost
                 | otherwise  = Just (conjoinAll (maybe [] pure mPost ++ facts))
          prior' = maybe prior (\k -> prior ++ [(k, args, rv)]) ck
      in CallVC c args argEs mPre mPost' pParts rv rs (go prior' cont) ck pu pp

-- | CALL-CONGRUENCE-1: @not (a1 = b1 && ...) || r = r'@. A bool argument is
-- compared by its iff encoding, because an argument term may be a predicate.
congruenceFact :: [FQSort] -> [FQPred] -> [FQPred] -> Name -> Name -> FQPred
congruenceFact sorts as bs r r' =
  let argEq srt a b
        | srt == FQBool = FQOr [FQAnd [a, b], FQAnd [FQNot a, FQNot b]]
        | otherwise     = FQBinPred FQEq a b
      resEq = FQBinPred FQEq (FQVar r) (FQVar r')
      -- A syntactically equal pair is trivially equal: dropping it keeps the
      -- fact free of names the constraint may not declare.
  in case [ argEq srt a b | (srt, a, b) <- zip3 sorts as bs, a /= b ] of
       []  -> resEq
       eqs -> FQOr [FQNot (conjoinAll eqs), resEq]

-- | One call-result binder of the emitted tree. ABSTRACTION-VERDICT-1 and
-- CALLEE-POST-UNASSUMED-1 read the same walk, each through its own flag.
data CallBinder = CallBinder
  { cbCallee       :: Name
    -- ^ the callee as the call wrote it
  , cbRoot         :: Name
    -- ^ the call result this binder belongs to (itself, or @rv@ for a
    -- map-returning call's @rv$has@ / @rv$val@ component)
  , cbAbstractable :: Bool
    -- ^ ABSTRACTION-VERDICT-1: not a sealed builtin and no congruence key
  , cbUnassumed    :: Bool
    -- ^ CALLEE-POST-UNASSUMED-1: the node's 'cvPostUnassumed'
  , cbLocalFn      :: Bool
    -- ^ B5-ADV-RESIDUE-1 item 4: the callee is a function-typed parameter of
    -- the owner (FN-PARAM-UF-1), so its name says nothing about a builtin
  } deriving (Show, Eq)

-- | Every call-result binder of the emitted tree, keyed by binder. A
-- map-returning call's split components (@rv$has@, @rv$val@) are listed with
-- their call result @rv@, so they count as one call.
--
-- ABSTRACTION-VERDICT-1 ('cbAbstractable'): the sealed builtins are excluded,
-- because their result is pinned by an exact reflection
-- ('sealedAxiomBuiltins'), so two reads of one array agree in the theory
-- already; a call with a congruence key is excluded too (CALL-CONGRUENCE-1:
-- it has a fact for every earlier same-key call on its path). So is an exact
-- bit form ('exactBitBuiltins'), whose result is an arithmetic term. That arm
-- writes parts and a call through a parameter of the same name does not, so the
-- parameter stays abstractable. DIV-VAR-1: a division result is the arithmetic
-- term too ('exactDivBuiltins').
--
-- CALLEE-POST-UNASSUMED-1 ('cbUnassumed'): every call, congruence-keyed or
-- not, carries its node's flag. The sealed builtins always assume their
-- reflection, so the flag is False there by construction.
--
-- Reads the emitted tree, as 'collectBuiltinAxioms' does, so it inherits every
-- activation gate of 'bodyToPredM'.
--
-- B5-ADV-RESIDUE-1 item 4: a call through one of the owner's function-typed
-- parameters (@locals@, the keys of 'fnParamCallees') is not a builtin call,
-- whatever the parameter is spelled: a parameter named @list-reverse@ holds
-- any function. Such a binder is abstractable exactly as the same call
-- through @f@ is, and 'cbLocalFn' keeps the name tests of the ABSTRACTION
-- verdict ('builtinBinder') from reading it as the builtin.
collectCallBinders :: BodyVC -> [(Name, CallBinder)]
collectCallBinders = collectCallBindersIn Set.empty

collectCallBindersIn :: Set.Set Name -> BodyVC -> [(Name, CallBinder)]
collectCallBindersIn _ (SimpleVC _ _)     = []
collectCallBindersIn locals (BranchVC _ _ t e) =
  collectCallBindersIn locals t ++ collectCallBindersIn locals e
collectCallBindersIn locals (CallVC c _ _ _ _ parts rv rs cont ck pu _) =
  [ (b, cb) | b <- rv : [ rv <> sfx | isMapArrRetSort rs, sfx <- ["$has", "$val"] ] ]
    ++ payloadSeeds
    ++ collectCallBindersIn locals cont
  where
    isLocal = Set.member c locals
    -- AoC B5, LIST-TAIL-MATCH-1 (plan D7 "Seeds"): the payload binders of a
    -- Result builtin's match belong to the call, so each is a clause-1 seed
    -- ('abstractedBuiltins'): a refutation that reads a payload's content
    -- falls back, @abstraction:app:<name>@.
    payloadSeeds = case cont of
      BranchVC _ [_, (sB, _, _), (eB, _, _)] _ _
        | Set.member c resultArmBuiltins -> [(sB, cb), (eB, cb)]
      _ -> []
    exactBit = Set.member c (exactBitBuiltins `Set.union` exactDivBuiltins) && not (null parts)
    cb = CallBinder
      { cbCallee       = c
      , cbRoot         = rv
      , cbAbstractable = isNothing ck
                         && (isLocal || (not (Set.member c sealedAxiomBuiltins) && not exactBit))
      , cbUnassumed    = pu
      , cbLocalFn      = isLocal
      }

-- | B5-ADV-RESIDUE-1 item 4: the binder is the result of a real
-- 'abstractedBuiltins' call, not of a call through a function-typed parameter
-- that happens to carry the builtin's name ('cbLocalFn').
builtinBinder :: CallBinder -> Bool
builtinBinder b = not (cbLocalFn b) && Set.member (cbCallee b) abstractedBuiltins

-- | ABSTRACTION-LEN-EXACT-1 (byte-io-proposal Rev 2b item 7): each call of
-- an 'exactLengthBuiltins' arm in the emitted tree, as its result variable and
-- the @"lemma"@ part of the arm that states the result's exact length
-- (@bytesLen(r) = e - s@ for a slice). Read from 'cvPostParts', where the arm
-- tagged it, never from the merged post. The cone counts an entry for a
-- constraint only when the atom is one of that constraint's call-post facts,
-- so the call is on its path (condition C1).
collectLenDefs :: BodyVC -> Map Name FQPred
collectLenDefs (SimpleVC _ _)     = Map.empty
collectLenDefs (BranchVC _ _ t e) = Map.union (collectLenDefs t) (collectLenDefs e)
collectLenDefs (CallVC c _ _ _ _ parts rv _ cont _ _ _) =
  Map.union here (collectLenDefs cont)
  where
    here = Map.fromList $
      [ (rv, a)
      | Set.member c exactLengthBuiltins
      , ("lemma", a@(FQBinPred FQEq (FQApp h [FQVar r]) _)) <- parts
      , r == rv, Set.member h lengthHeads ]
      -- AoC B5 (plan D7a): list-tail's Success part, guarded by the match
      -- tag, keyed by the payload binder its equation defines. The cone
      -- reads only that equation's length as the payload's length symbol;
      -- the whole part stays a recorded fact ('LLMLL.AbstractionCone').
      ++ [ (t, a)
         | c == "list-tail", Set.member c exactLengthBuiltins
         , ("lemma", a@(FQOr [FQNot (FQVar _), FQAnd cs])) <- parts
         , FQBinPred FQEq (FQApp "listLen" [FQVar t]) _ <- cs ]

-- OBLIG-D4: each obligation also carries the call's SURFACE argument vector,
-- which names the call site (two calls to one callee from one body are
-- otherwise indistinguishable in the origin table).
--
-- BYTES-TABULATE-1: each 'cvPreParts' entry is one more obligation, its callee
-- slot @<callee>:<poTag>@ (so its clause tag is @call-pre:<callee>:<poTag>@)
-- and its last component the constants its constraint environment declares.
-- Every other obligation declares none.
collectCallPreObligations :: BodyVC -> [(Name, FQPred, FQPred, [(Text, FQSort, FQPred)], [LetBinding], [Expr], [(Name, FQSort)])]
collectCallPreObligations = go FQTrue []
  where
    go _guard _calls (SimpleVC _ _) = []
    go guard calls (BranchVC g _ thenVC elseVC) =
      go (conjoin guard g) calls thenVC ++ go (conjoin guard (FQNot g)) calls elseVC
    go guard calls (CallVC callee _args argEs mPre mPost _pParts rVar rSort cont _ _ preParts) =
      let preObligs = (case mPre of
            -- F-NIW-4b: attach the path's let-bindings (which prependLB has pushed
            -- into the leaf of `cont`) so a precondition referencing a let-bound
            -- non-call value (e.g. `(g y)` where `y = x+1`) can be proved under
            -- that value's defining equality. The emission filters them to the
            -- subset in scope at the call.
            Just prePred -> [(callee, prePred, guard, calls, subtreeLbs cont, argEs, [])]
            Nothing      -> [])
            ++ [ (callee <> ":" <> poTag po, poPred po, guard, calls, subtreeLbs cont, argEs, poBinders po)
               | po <- preParts ]
          -- subsequent obligations may assume this call's post over its result var
          calls' = calls ++ [(rVar, rSort, fromMaybe FQTrue mPost)]
          contObligs = go guard calls' cont
      in preObligs ++ contObligs

-- | REC-DESCENT (v0.14.25): like 'collectCallPreObligations', but yields the
-- callee's translated ARGUMENTS (not its precondition) for EVERY 'CallVC' node,
-- so the descent emitter can substitute them into the callee's measure. Same
-- path-guard / prior-call-context threading as the call-pre walk.
collectDescentSites :: BodyVC -> [(Name, [FQPred], FQPred, [(Text, FQSort, FQPred)], [LetBinding])]
collectDescentSites = go FQTrue []
  where
    go _guard _calls (SimpleVC _ _) = []
    go guard calls (BranchVC g _ thenVC elseVC) =
      go (conjoin guard g) calls thenVC ++ go (conjoin guard (FQNot g)) calls elseVC
    go guard calls (CallVC callee args _argEs _mPre mPost _pParts rVar rSort cont _ _ _) =
      let here    = [(callee, args, guard, calls, subtreeLbs cont)]
          calls'  = calls ++ [(rVar, rSort, fromMaybe FQTrue mPost)]
      in here ++ go guard calls' cont

-- ---------------------------------------------------------------------------
-- Surface-expression rendering (OBLIG-D4)
-- ---------------------------------------------------------------------------
--
-- 'exprToSExpr' and 'alphaCanonExpr' used to live in LLMLL.ObligationAssembly,
-- which imports this module. The call-site NAME an obligation id is keyed on is
-- minted here, at emission, and read back there, at assembly — so both ends must
-- render the same bytes from the same 'Expr'. One definition, at the lower end
-- of the import edge, is the only way to keep them from drifting apart.
-- ObligationAssembly re-exports both.

-- | Render an expression as an s-expression.
exprToSExpr :: Expr -> Text
exprToSExpr (EVar v)             = v
exprToSExpr (ELit (LitInt n))    = T.pack (show n)
exprToSExpr (ELit (LitFloat f))  = T.pack (show f)
exprToSExpr (ELit (LitBool b))   = if b then "true" else "false"
exprToSExpr (ELit (LitString s)) = "\"" <> s <> "\""
exprToSExpr (EApp op args)       = "(" <> op <> " " <> T.intercalate " " (map exprToSExpr args) <> ")"
exprToSExpr (EPrim _ (PrimSrc FormVar v) _) = v
exprToSExpr (EPrim _ (PrimSrc _ op) args)  = exprToSExpr (EApp op args)
exprToSExpr (EHole (HNamed n))   = "?" <> n
exprToSExpr (EHole _)            = "?_"
exprToSExpr e                    = T.pack (show e)

-- | Alpha-canonicalize an expression using a substitution map.
alphaCanonExpr :: Map Name Name -> Expr -> Expr
alphaCanonExpr subst (EVar v)       = EVar (Map.findWithDefault v v subst)
alphaCanonExpr subst (EApp op args) = EApp op (map (alphaCanonExpr subst) args)
alphaCanonExpr subst (EPrim p s args) = EPrim p s (map (alphaCanonExpr subst) args)
alphaCanonExpr _     e              = e  -- literals, holes unchanged

-- | OBLIG-D4: the site discriminator of a call, as one token.
--
-- The enclosing function's parameters are alpha-normalized to @$p0, $p1, ...@
-- in declaration order — the SAME normalization the obligation fingerprint
-- applies — so renaming a parameter does not move the site. Everything else
-- (let-bound names, literals, nested applications) renders as written. The
-- result is wrapped in parentheses so the whole vector is one token and an
-- empty argument list still renders as @()@ rather than the empty string.
renderCallSite :: [(Name, Type)] -> [Expr] -> Text
renderCallSite params args =
  let paramSubst = Map.fromList $ zip (map fst params) ["$p" <> T.pack (show i) | i <- [0::Int ..]]
  in "(" <> T.intercalate " " (map (exprToSExpr . alphaCanonExpr paramSubst) args) <> ")"

-- | F-NIW-4b: all let-bindings reachable in a BodyVC. `prependLB` parks
-- let-bindings at the leaf SimpleVC of a CallVC continuation, so a call-pre
-- obligation's path lbs are gathered from its continuation subtree.
subtreeLbs :: BodyVC -> [LetBinding]
subtreeLbs (SimpleVC lbs _)          = lbs
subtreeLbs (BranchVC _ _ t e)        = subtreeLbs t ++ subtreeLbs e
subtreeLbs (CallVC _ _ _ _ _ _ _ _ cont _ _ _) = subtreeLbs cont

-- | COMP-3b-general: every match-introduced binder (synthetic guard + arm
-- payloads) carried in a 'BranchVC' binder field across the whole VC tree, so the
-- driver can declare them all at trivial refinement FQTrue. This is the SOLE
-- emitter of these binders — it generalizes the former single-shot
-- @extraResultBinds@ from one top-level match to arbitrarily-nested matches.
-- Soundness (professor confirm gate, Q1): each binder is 'freshName'-unique
-- (globally distinct, well-formed flat context) and a payload symbol only occurs
-- in its own arm's path predicates, so a flat FQTrue declaration is vacuous on any
-- constraint where it does not occur — the validity-preserving weakening lemma.
collectBranchBinders :: BodyVC -> [(Name, FQSort, FQPred)]
collectBranchBinders (SimpleVC _ _)            = []
collectBranchBinders (BranchVC _ bs t e)       = bs ++ collectBranchBinders t ++ collectBranchBinders e
collectBranchBinders (CallVC _ _ _ _ _ _ _ _ cont _ _ _) = collectBranchBinders cont

-- | F-NIW-4b: the subset of candidate let-bindings whose RHS free variables are
-- all already in scope (params ∪ prior-call results ∪ already-included lbs),
-- to a fixpoint and in dependency order. Out-of-scope lbs (e.g. bound after the
-- call) are excluded — admitting them would re-introduce free variables. Sound:
-- an lb is a let-definition equality, a tautology in context.
-- SCRUT-DEAD-ARM-PRE-1: the call-pre and descent callers put the match branch
-- binders (tag and payload) in the scope: they are declared in every environment
-- (ARM-CALL-FREEVAR-1), so a let fact that names one is in scope.
inScopeLbs :: Set.Set Text -> [LetBinding] -> [LetBinding]
inScopeLbs scope lbs0 =
  let (ok, rest) = partition (\lb -> all (`Set.member` scope) (predVars (lbRhs lb))) lbs0
  in if null ok
       then []
       else ok ++ inScopeLbs (foldr (Set.insert . lbName) scope ok) rest

-- ---------------------------------------------------------------------------
-- Predicate helpers (v0.8.0)
-- ---------------------------------------------------------------------------

-- | Conjoin two predicates, simplifying FQTrue identity.
conjoin :: FQPred -> FQPred -> FQPred
conjoin FQTrue q     = q
conjoin p      FQTrue = p
conjoin p      q      = FQAnd [p, q]

-- | Conjoin a list of predicates.
conjoinAll :: [FQPred] -> FQPred
conjoinAll = foldr conjoin FQTrue

-- | RESP-FACT-1: decide a CLOSED predicate (no variable, k-var or application
-- leaf) over int literals. @Nothing@ for an open predicate. Used to fold a
-- closed call-pre RHS (true → not emitted; false → emitted as @false@).
--
-- POST-SELF-EQ-1: a comparison of two structurally equal terms is decided too
-- (@=@, @>=@, @<=@ true; @!=@, @>@, @<@ false), open or not, because every
-- .fq term is a total function of its symbols. liquid-fixpoint simplifies the
-- same goal to @true@ and rejects it ("RHS without single conjunct"). The
-- definedness of the terms is not decided here; 'emitWd' checks it.
evalClosedFQ :: FQPred -> Maybe Bool
evalClosedFQ p = case p of
  FQTrue          -> Just True
  FQFalse         -> Just False
  FQAnd ps        -> and <$> mapM evalClosedFQ ps
  FQOr ps         -> or  <$> mapM evalClosedFQ ps
  FQNot q         -> not <$> evalClosedFQ q
  FQBinPred op a b
    | a == b, op `elem` [FQEq, FQGe, FQLe] -> Just True
    | a == b, op `elem` [FQNeq, FQGt, FQLt] -> Just False
  FQBinPred op a b -> do
    x <- closedInt a
    y <- closedInt b
    case op of
      FQGe  -> Just (x >= y)
      FQGt  -> Just (x > y)
      FQLe  -> Just (x <= y)
      FQLt  -> Just (x < y)
      FQEq  -> Just (x == y)
      FQNeq -> Just (x /= y)
      _     -> Nothing
  _ -> Nothing
  where
    closedInt (FQLit n) = Just n
    closedInt (FQBinArith op a b) = do
      x <- closedInt a
      y <- closedInt b
      case op of
        FQAdd -> Just (x + y)
        FQSub -> Just (x - y)
        _     -> Nothing
    closedInt _ = Nothing

-- | DECREASES-LIT-COMPONENT-1 (D10): fold the CLOSED comparisons of a goal
-- (both sides integer literals, @+@/@-@ only) to @true@/@false@ and absorb
-- them: a true conjunct and a false disjunct are dropped, a false conjunct
-- makes its conjunction false, a true disjunct makes its disjunction true; an
-- empty conjunction is true and an empty disjunction false. An open atom is
-- left as it is (@x < x@ stays: only literal comparisons are decided here),
-- and a predicate with no closed atom is returned unchanged, so a descent
-- with no closed measure component prints byte-identically.
foldClosedFQ :: FQPred -> FQPred
foldClosedFQ p = case p of
  FQAnd ps ->
    let qs = map foldClosedFQ ps
    in if FQFalse `elem` qs then FQFalse
       else if qs == ps then p
       else case filter (/= FQTrue) qs of
              []  -> FQTrue
              [q] -> q
              rs  -> FQAnd rs
  FQOr ps ->
    let qs = map foldClosedFQ ps
    in if FQTrue `elem` qs then FQTrue
       else if qs == ps then p
       else case filter (/= FQFalse) qs of
              []  -> FQFalse
              [q] -> q
              rs  -> FQOr rs
  FQNot q -> case foldClosedFQ q of
    FQTrue  -> FQFalse
    FQFalse -> FQTrue
    q'      -> FQNot q'
  FQBinPred _ a b
    | closedT a, closedT b -> case evalClosedFQ p of
        Just True  -> FQTrue
        Just False -> FQFalse
        Nothing    -> p
  _ -> p
  where
    closedT (FQLit _) = True
    closedT (FQBinArith op a b) = op `elem` [FQAdd, FQSub] && closedT a && closedT b
    closedT _ = False

-- | Lexicographic strict-less predicate: gs <_lex fs (callee tuple strictly below
-- caller tuple). REC-DESCENT lexicographic (k>1). k=1 collapses to a bare '<' so a
-- k=1 descent '.fq' is byte-identical to the pre-lexicographic encoding; k>1 is the
-- QF-LIA disjunction ⋁ᵢ (g₀=f₀ ∧ … ∧ g_{i-1}=f_{i-1} ∧ gᵢ<fᵢ), each atom linear.
-- Precondition: length gs == length fs (the caller enforces the equal-length gate;
-- a lexicographic order over differing arities is undefined — professor ruling (b)).
lexLess :: [FQPred] -> [FQPred] -> FQPred
lexLess [g] [f] = FQBinPred FQLt g f
lexLess gs  fs  = FQOr [ mkTerm i | i <- [0 .. length gs - 1] ]
  where
    mkTerm i = let eqs = [ FQBinPred FQEq (gs !! j) (fs !! j) | j <- [0 .. i - 1] ]
                   lt  = FQBinPred FQLt (gs !! i) (fs !! i)
               in if null eqs then lt else FQAnd (eqs ++ [lt])

-- ---------------------------------------------------------------------------
-- NIW (v0.12): measure-class emission helpers (REF-META-2 §4 / REF-META-3 §4.2)
-- ---------------------------------------------------------------------------

-- | Variables appearing as the argument of a measure application
-- (string-length / list-length) anywhere in an expression. Drives which non-int
-- params need an opaque carrier binder, preserving byte-identical .fq output for
-- measure-free functions.
-- | STRLIT (Stage 1): variables appearing as a direct operand of an @=@/@!=@
-- comparison. After the 'exprToPred' @LitString@ flip, a string param compared
-- against a string literal reflects (@s = strlit_…@), so it must be an in-scope
-- @FQStr@ carrier binder or the solver rejects a free var. Collected into
-- 'measureVars'; the 'measureParams' 'isMeasureSort' gate then binds only the
-- string/list ones (int operands are already bound via 'intParams'; list operands
-- get a harmless unused carrier).
-- | A2.2-string (residue lift): vars in map-put VALUE position. A string param
-- used as a put value ((map-put m k s)) needs an FQStr carrier binder (via
-- 'measureVars', filtered by 'isMeasureSort' — an int var collected here is
-- filtered out and harmless) AND a body-channel SortEnv entry so 'strValTerm'
-- resolves it. Type-blind, like 'strEqOperandVars'.
-- | A2.2-string (keys): vars in map-op KEY position (get/has/put). A string
-- param used as a key needs the FQStr carrier binder + body-SortEnv entry,
-- exactly like a put value ('mapPutValVars'); int vars collected here are
-- filtered out downstream (isMeasureSort / isStrLike gates).
mapKeyVars :: Expr -> Set.Set Name
mapKeyVars e = case e of
  BCall BMapPut [mE, kE, vE] -> Set.unions [kVar kE, mapKeyVars mE, mapKeyVars kE, mapKeyVars vE]
  BCall BMapGet [mE, kE]     -> Set.unions [kVar kE, mapKeyVars mE, mapKeyVars kE]
  BCall BMapHas [mE, kE]     -> Set.unions [kVar kE, mapKeyVars mE, mapKeyVars kE]
  EApp _ args   -> Set.unions (map mapKeyVars args)
  EPrim _ _ args    -> Set.unions (map mapKeyVars args)
  EIf a b c     -> Set.unions (map mapKeyVars [a, b, c])
  ELet bs body  -> Set.unions (mapKeyVars body : [mapKeyVars r | (_, _, r) <- bs])
  EMatch s arms -> Set.unions (mapKeyVars s : map (mapKeyVars . snd) arms)
  EPair a b     -> Set.union (mapKeyVars a) (mapKeyVars b)
  _             -> Set.empty
  where
    kVar (EVar v) = Set.singleton v
    kVar _        = Set.empty

mapPutValVars :: Expr -> Set.Set Name
mapPutValVars e = case e of
  BCall BMapPut [mE, kE, vE] ->
    Set.unions [valVar vE, mapPutValVars mE, mapPutValVars kE, mapPutValVars vE]
  EApp _ args   -> Set.unions (map mapPutValVars args)
  EPrim _ _ args    -> Set.unions (map mapPutValVars args)
  EIf a b c     -> Set.unions (map mapPutValVars [a, b, c])
  ELet bs body  -> Set.unions (mapPutValVars body : [mapPutValVars r | (_, _, r) <- bs])
  EMatch s arms -> Set.unions (mapPutValVars s : map (mapPutValVars . snd) arms)
  EPair a b     -> Set.union (mapPutValVars a) (mapPutValVars b)
  _             -> Set.empty
  where
    valVar (EVar v) = Set.singleton v
    valVar _        = Set.empty

-- | The head rule 'exprToPred' and 'bodyToPredM' use for a user constructor
-- application: an uppercase head. Shared so the STR-PAYLOAD-CTOR-1 walker
-- below declares exactly the binders the reflection names.
--
-- UPPER-BINDER-VERIFY-1 (D8): the printers see only 'markCtorRefs' output, in
-- which an uppercase head bound in scope carries 'boundHeadTag' (lowercase
-- first), so an uppercase head here is a constructor, or a top-level function
-- that is not a callee of the clause or body (a body call to it takes the
-- callee arm first).
isUpperCtorHead :: Text -> Bool
isUpperCtorHead h = not (T.null h) && isUpper (T.head h)

-- | A reflected constructor head: a user constructor or the lowercase Result
-- builtins `ok`/`err`, which 'exprToPred' reflects by their own clauses.
isReflectedCtorHead :: Text -> Bool
isReflectedCtorHead h = h == "ok" || h == "err" || isUpperCtorHead h

-- | STR-PAYLOAD-CTOR-1: variables that occur as a direct argument of a
-- constructor application, at any depth. `(Named s)` and `(ok (Named s))`
-- both name `s`. The caller filters by sort, so an int payload such as
-- `(Anon n)` adds no binder and its .fq stays byte-identical.
ctorArgVars :: Expr -> Set.Set Name
ctorArgVars e = case e of
  AnyCall h args | isReflectedCtorHead h ->
    Set.unions (Set.fromList [v | EVar v <- args] : map ctorArgVars args)
  EApp _ args   -> Set.unions (map ctorArgVars args)
  EPrim _ _ args    -> Set.unions (map ctorArgVars args)
  EIf a b c     -> Set.unions (map ctorArgVars [a, b, c])
  ELet bs body  -> Set.unions (ctorArgVars body : [ctorArgVars r | (_, _, r) <- bs])
  EMatch s arms -> Set.unions (ctorArgVars s : map (ctorArgVars . snd) arms)
  EPair a b     -> Set.union (ctorArgVars a) (ctorArgVars b)
  ELambda _ b   -> ctorArgVars b
  EAwait a      -> ctorArgVars a
  EDo steps     -> Set.unions [ctorArgVars x | DoStep _ x _ <- steps]
  _             -> Set.empty

-- | CALLEE-DATA-SORT-1: a datatype sort (user sum or polymorphic datatype).
isDataSort :: FQSort -> Bool
isDataSort (FQData _)      = True
isDataSort (FQDataApp _ _) = True
isDataSort _               = False

-- | CALLEE-DATA-SORT-1: does a reflected clause apply a user-sum or Result
-- constructor or selector? Those terms need a datatype-sorted operand.
predHasDataTerm :: FQPred -> Bool
predHasDataTerm p = case p of
  FQApp f as        -> dataSym f || any predHasDataTerm as
  FQBinPred _ a b   -> predHasDataTerm a || predHasDataTerm b
  FQBinArith _ a b  -> predHasDataTerm a || predHasDataTerm b
  FQAnd ps          -> any predHasDataTerm ps
  FQOr ps           -> any predHasDataTerm ps
  FQNot q           -> predHasDataTerm q
  FQIte c a b       -> any predHasDataTerm [c, a, b]
  _                 -> False
  where
    dataSym f = "ctor_" `T.isPrefixOf` f || f `elem` ["ok", "err", "ok_0", "err_0"]

-- | TAIL-VAR-1: variables that are a result leaf of the body: the whole body,
-- an `if` branch, a `let` body or a `match` arm. `s` in `(if c s "x")` is one;
-- `s` in `(string-length s)` is not. The caller filters by sort, so an int or
-- bool leaf, which the base SortEnv already holds, adds nothing.
tailVars :: Expr -> Set.Set Name
tailVars e = case e of
  EVar v        -> Set.singleton v
  EIf _ t f     -> Set.union (tailVars t) (tailVars f)
  ELet _ body   -> tailVars body
  EMatch _ arms -> Set.unions (map (tailVars . snd) arms)
  _             -> Set.empty

-- | SCRUT-SEEDED-ALIAS-1: the free variables of a body that two or more
-- @match@ expressions scrutinize. A scrutinee counts for a free variable @n@
-- when it is @EVar n@ with @n@ unbound at that point, or @EVar y@ where @y@
-- is a let alias chain of that free @n@ (@(let [[y n]] …)@, @(let [[z y]] …)@).
-- Only the outermost (free) binding of a name counts: a @let@ binder, a match
-- pattern variable, a lambda parameter or a do-step name that rebinds @n@ or
-- an alias hides it for its scope, so a match on the shadow is not counted.
-- @let@ bindings are walked in order, each right side in the scope of the
-- earlier ones. The caller intersects the result with its payload-sum params.
rematchedSumParams :: Expr -> Set.Set Name
rematchedSumParams body =
  Map.keysSet (Map.filter (>= (2 :: Int)) (Map.fromListWith (+) [ (n, 1) | n <- go Map.empty body ]))
  where
    -- env: a locally bound name maps to the free root it aliases, or to
    -- Nothing when it is not an alias of a free variable (a shadow).
    root env v = Map.findWithDefault (Just v) v env
    shadow env vs = foldr (\v -> Map.insert v Nothing) env vs
    go :: Map.Map Name (Maybe Name) -> Expr -> [Name]
    go env e = case e of
      EMatch s arms ->
        let here = case s of
                     EVar v | Just n <- root env v -> [n]
                     _                             -> []
        in here ++ go env s ++ concat [ go (shadow env (patVars p)) a | (p, a) <- arms ]
      ELet bs b ->
        let step (acc, env') (p, _, r) =
              let found = go env' r
                  env'' = case (p, r) of
                    (PVar y, EVar x) -> Map.insert y (root env' x) env'
                    _                -> shadow env' (patVars p)
              in (acc ++ found, env'')
            (fs, envB) = foldl step ([], env) bs
        in fs ++ go envB b
      EApp _ as   -> concatMap (go env) as
      EPrim _ _ as    -> concatMap (go env) as
      EIf c t f   -> concatMap (go env) [c, t, f]
      EPair a b   -> go env a ++ go env b
      ELambda ps b -> go (shadow env (map fst ps)) b
      EAwait a    -> go env a
      EDo steps   ->
        let step (acc, env') st =
              ( acc ++ go env' (dsExpr st)
              , maybe env' (\v -> shadow env' [v]) (dsName st) )
        in fst (foldl step ([], env) steps)
      _           -> []
    patVars p = case p of
      PVar v            -> [v]
      PConstructor _ ps -> concatMap patVars ps
      _                 -> []

-- | SCRUT-RESULT-LET-1: a 'viaRereads' name of a payload, not of a parameter.
isPayloadPath :: Name -> Bool
isPayloadPath = T.any (== '\t')

-- | SCRUT-RESULT-LET-1: over a 'resolvedViaScan' body, the free variables whose
-- payload one run can read in two or more matches, at least one of them through
-- a resolved @ok@ or @err@ (a 'viaMark' name). Matches in two branches of an
-- @if@ or in two arms never run together, so they do not add up. A match counts
-- when an arm reads a variable of a constructor pattern. A @let@ of a name and a
-- variable arm, @(match r (w ..))@, are aliases. The payload of a constructor
-- @C@ of @r@ is one value however often it is bound, named @r@, tab, @C@; it is
-- counted when it is matched as a Result, because a payload that is a user sum
-- is refused by the translator, and whether or not the match reads its own
-- payload, because the tag of a nested Result is not linked either. Any other binder is a shadow.
viaRereads :: Expr -> Set.Set Name
viaRereads = Map.keysSet . Map.filter (\(_, v) -> maybe False (>= 2) v) . go Map.empty
  where
    -- For each variable: the most reads on one path that has no read through
    -- @ok@ or @err@, and on one that has ('Nothing': there is no such path).
    andThen = Map.unionWith $ \(p1, v1) (p2, v2) ->
      (p1 + p2, maximum [ (+ p2) <$> v1, (p1 +) <$> v2, (+) <$> v1 <*> v2 ])
    orElse a b = Map.unionWith (\(p1, v1) (p2, v2) -> (max p1 p2, max v1 v2)) a b
    root env v = case T.stripPrefix viaMark v of
      Just v' -> via <$> root env v'
      Nothing -> Map.findWithDefault (Just v) v env
    via n = if viaMark `T.isPrefixOf` n then n else viaMark <> n
    bindTo env p mr = case p of
      PVar x            -> Map.insert x mr env
      PConstructor c [q@(PVar _)] -> bindTo env q ((<> T.cons '\t' c) <$> mr)
      PConstructor _ ps -> foldl (\m q -> bindTo m q Nothing) env ps
      _                 -> env
    nameOf env e = case e of
      EVar v -> root env v
      _      -> Nothing
    allOf env = foldr (andThen . go env) Map.empty
    go :: Map.Map Name (Maybe Name) -> Expr -> Map.Map Name (Int, Maybe Int)
    go env e = case e of
      EMatch s arms ->
        let r    = nameOf env s
            here = case r of
              Just n | any (if isPayloadPath n then resultArm else reads) arms -> case T.stripPrefix viaMark n of
                Just n' -> Map.singleton n' (0, Just 1)
                Nothing -> Map.singleton n (1, Nothing)
              _                       -> Map.empty
        in here `andThen` go env s
             `andThen` foldr (orElse . (\(p, b) -> go (bindTo env p r) b)) Map.empty arms
      ELet bs b     ->
        let step (acc, env') (p, _, x) = (acc `andThen` go env' x, bindTo env' p (nameOf env' x))
            (found, envB) = foldl step (Map.empty, env) bs
        in found `andThen` go envB b
      EIf c t f     -> go env c `andThen` (go env t `orElse` go env f)
      EApp _ as     -> allOf env as
      EPrim _ _ as  -> allOf env as
      EPair a b     -> allOf env [a, b]
      ELambda ps b  -> go (foldl (\m (x, _) -> Map.insert x Nothing m) env ps) b
      EAwait a      -> go env a
      EDo steps     ->
        let step (acc, env') (DoStep n x _) =
              (acc `andThen` go env' x, maybe env' (\v -> Map.insert v Nothing env') n)
        in fst (foldl step (Map.empty, env) steps)
      _             -> Map.empty
    resultArm (p, _) = case p of
      PConstructor c _ -> c `elem` ["Success", "Error"]  -- spelling-ok: pattern constructors, not calls
      _                -> False
    reads (p, b) = case p of
      PConstructor _ _ -> any (`readsVar` b) (Set.toList (exprBinders (ELet [(p, Nothing, ELit LitUnit)] (ELit LitUnit))))
      _                -> False

strEqOperandVars :: Expr -> Set.Set Name
strEqOperandVars e = case e of
  BCall b [l, r] | isEqNeq b ->
    Set.unions [operandVar l, operandVar r, strEqOperandVars l, strEqOperandVars r]
  EApp _ args   -> Set.unions (map strEqOperandVars args)
  EPrim _ _ args    -> Set.unions (map strEqOperandVars args)
  EIf a b c     -> Set.unions (map strEqOperandVars [a, b, c])
  ELet bs body  -> Set.unions (strEqOperandVars body : [strEqOperandVars r | (_, _, r) <- bs])
  EMatch s arms -> Set.unions (strEqOperandVars s : map (strEqOperandVars . snd) arms)
  EPair a b     -> Set.union (strEqOperandVars a) (strEqOperandVars b)
  ELambda _ b   -> strEqOperandVars b
  EAwait a      -> strEqOperandVars a
  EDo steps     -> Set.unions [strEqOperandVars x | DoStep _ x _ <- steps]
  _             -> Set.empty
  where
    operandVar (EVar v) = Set.singleton v
    operandVar _        = Set.empty

measureArgVarsR :: Expr -> Set.Set Name
measureArgVarsR e = case e of
  BCall BStringLength [EVar v] -> Set.singleton v
  BCall BListLength   [EVar v] -> Set.singleton v
  -- DECREASES-IF-GUARD-1 (AoC B4): the `strLen(s) = 0` guard of string-empty?.
  BCall BStringEmptyP [EVar v] -> Set.singleton v
  -- CHAR-CODE-1: the string argument of the `strCode` term and of its `strLen` pre.
  BCall BStringCodeAt [EVar v, i] -> Set.insert v (measureArgVarsR i)
  -- BYTES-UNSIZED-1: the string argument of the `strLen` lemma of bytes-from-string.
  BCall BBytesFromString [EVar v] -> Set.singleton v
  -- AoC B5, LIST-LEN-AXIOM-1: the list argument of a list arm's `listLen`
  -- lemma (plan D6: a variable).
  BNamed f args
    | Just ks <- listArgKinds f, length ks == length args ->
        Set.unions ([ Set.singleton v | (LAList, EVar v) <- zip ks args ]
                    ++ map measureArgVarsR args)
  -- AoC B5, STRING-RESULT-FRAG-1: the string argument of a string arm's
  -- `strLen` lemma (plan D6: a variable or a literal).
  BNamed f args
    | Just ks <- strArgKinds f, length ks == length args ->
        Set.unions ([ Set.singleton v | (SAStr, EVar v) <- zip ks args ]
                    ++ map measureArgVarsR args)
  EApp _ args   -> Set.unions (map measureArgVarsR args)
  EPrim _ _ args    -> Set.unions (map measureArgVarsR args)
  EIf a b c     -> Set.unions (map measureArgVarsR [a, b, c])
  ELet bs body  -> Set.unions (measureArgVarsR body : [measureArgVarsR r | (_, _, r) <- bs])
  -- AoC B5, LIST-TAIL-MATCH-1: the list argument of a Result builtin that is
  -- a direct match scrutinee, named by its arm lemmas' `listLen` (plan D7).
  EMatch s@(BNamed f (EVar v : _)) arms
    | f `Set.member` resultArmBuiltins ->
        Set.unions (Set.singleton v : measureArgVarsR s : map (measureArgVarsR . snd) arms)
  EMatch s arms -> Set.unions (measureArgVarsR s : map (measureArgVarsR . snd) arms)
  EPair a b     -> Set.union (measureArgVarsR a) (measureArgVarsR b)
  ELambda _ b   -> measureArgVarsR b
  EAwait a      -> measureArgVarsR a
  EDo steps     -> Set.unions [measureArgVarsR x | DoStep _ x _ <- steps]
  _             -> Set.empty

-- | True when a type resolves (through aliases / refinements) to a measure
-- carrier sort (string or list).
isMeasureSort :: AliasMap -> Type -> Bool
isMeasureSort _  TString            = True
isMeasureSort _  (TList _)          = True
isMeasureSort am (TDependent _ b _) = isMeasureSort am b
isMeasureSort am (TCustom n)        = maybe False (isMeasureSort am) (Map.lookup n am)
isMeasureSort _  _                  = False

-- | REF-META-2 §4 emission side-condition: for every measure-term m(t) in a
-- constraint, conjoin the ground range fact (m t) >= 0 into the LHS as a
-- hypothesis — the local-theory-extension instantiation, ground facts per
-- occurring term (never a quantified axiom). Byte-inert when no FQApp is present.
-- TRUST-AXIOM family C: the ground facts below are ASSUMED, exactly like the
-- sealed-builtin posts. `bytesLen(b) >= 0` holds because codegen emits a
-- non-negative length; `0 <= select(b,i) <= 255` holds because codegen emits
-- bytes. Neither is discharged. They ride 'codegen_semantics_version' too.
--
-- The labels come from the SAME discrimination that emits the facts, so a
-- disclosure cannot claim a family the emitter did not add. A second walk that
-- re-detected them would be a mirrored gate, and 'LLMLL.TypeAdmissibility'
-- exists because a mirrored gate drifted once already.
--
-- ARR-RANGE-NAME: the first argument is the function's bytes evidence set
-- ('bytesArrsOfVC'). The byte-range family goes only on a select whose array
-- roots in that set, so the decision rests on a declared or resolved type and
-- never on how a generated name is spelled.
injectRangeFacts :: Set.Set Text -> FQConstraint -> FQConstraint
injectRangeFacts bytesArrs = fst . injectRangeFactsLabeled bytesArrs

injectRangeFactsLabeled :: Set.Set Text -> FQConstraint -> (FQConstraint, [Text])
injectRangeFactsLabeled = injectRangeFactsLabeledWith []

-- | BUILTIN-PRE-LET-1: the measure terms in the refinements of the env
-- binders a constraint reads, closed over the binders those refinements read.
-- A term that names its binder's own value variable is skipped: it would
-- name the constraint's value variable instead. The facts these terms get are
-- the ground instances 'injectRangeFactsLabeled' already assumes (TRUST-AXIOM
-- family C); a binder the constraint does not read adds none.
envMeasureTerms :: Map.Map FQBindId FQBind -> FQConstraint -> [FQPred]
envMeasureTerms bmap c =
  let envBs  = mapMaybe (`Map.lookup` bmap) (conEnv c)
      byName = Map.fromListWith (++) [ (bindName b, [b]) | b <- envBs ]
      start  = predVars (reftPred (conLhs c)) ++ predVars (reftPred (conRhs c))
      ownVars b = filter (/= reftVar (bindReft b)) (predVars (reftPred (bindReft b)))
      reach seen [] = seen
      reach seen (n : ns)
        | n `Set.member` seen = reach seen ns
        | otherwise = case Map.lookup n byName of
            Nothing -> reach seen ns
            Just bs -> reach (Set.insert n seen) (ns ++ concatMap ownVars bs)
      reached = reach Set.empty start
  in nub [ a | n <- Set.toList reached, b <- Map.findWithDefault [] n byName
             , a <- collectApps (reftPred (bindReft b))
             , reftVar (bindReft b) `notElem` predVars a
             -- ADV-1: nor a term naming the constraint's own value variables;
             -- a parameter called `v` would be read as the lhs value there.
             , all (`notElem` predVars a) [reftVar (conLhs c), reftVar (conRhs c)] ]

injectRangeFactsLabeledWith :: [FQPred] -> Set.Set Text -> FQConstraint -> (FQConstraint, [Text])
injectRangeFactsLabeledWith extra bytesArrs c =
  let apps    = nub (collectApps (reftPred (conLhs c)) ++ collectApps (reftPred (conRhs c)) ++ extra)
      -- 'nub': two store chains that share a link give that link one fact.
      -- Byte-inert elsewhere, since distinct terms give distinct facts.
      labeled = nub (concatMap factsFor apps)
      facts   = map snd labeled
      -- LEVER-A1/A2 fact synthesis per head symbol. Array-VALUED terms
      -- (Map_store / Map_default) get NO facts — `(Map_store …) >= 0` is
      -- ill-sorted over the array sort. A2 resolves the A1 landmine: a
      -- Map_select term carries the byte-range family-2 facts `0 ≤ t ≤ 255`
      -- ONLY when its array argument is BYTES-ROOTED: a variable in the bytes
      -- evidence set, or a Map_store chain over one. A map component read is
      -- an unconstrained int and must get NO range fact (a phantom 0..255 on a
      -- map value would be an unsound assumption). Missing a fact only loses
      -- completeness; adding a wrong one breaks refutation exactness (§6.1),
      -- so the discriminator defaults to no-facts. ARR-RANGE-NAME: it used to
      -- default to facts, on any root whose name lacked a $has / $val suffix.
      --
      -- MEASURE-NONNEG-1: the `t >= 0` fact goes ONLY on a genuine length
      -- measure ('nonNegMeasures'). It used to go on every other FQApp, which
      -- put `(pair2_0 result) >= 0` on a datatype SELECTOR: a pair whose first
      -- field is -1 then had a false hypothesis, and a false post verified
      -- vacuously. On a constructor term (`ok …`, a user ctor) the fact was
      -- datatype-sorted, so it asserted nothing, but it was still disclosed.
      -- The allowlist is closed on purpose: a new head gets no fact until
      -- someone shows the fact holds for it.
      -- BYTES-SET-CLAUSE-LEN-1: a length read of a store gets, besides its
      -- measure-nonneg fact, the store's length lemma GUARDED by the store's
      -- pre, both from 'bytesSetSpec' (the body arm's single source). One fact
      -- per store link of a nested chain. After ANF a body never applies
      -- `bytesLen` to a store, so only a clause term reaches this case. No
      -- bytes-root test: `bytesLen` is emitted only over a type-checked bytes
      -- value, and no other encoding shares the head.
      factsFor a@(FQApp "bytesLen" [s@(FQApp "Map_store" _)]) =
        ("measure-nonneg", FQBinPred FQGe a (FQLit 0)) : storeLenFacts s
      -- AoC B5 (edge case 6; user decision 5, BSL-9 case (b)): a clause
      -- `llmllStrCat(x, y)` term gets the body arm's length lemma with
      -- r := the term, guarded by the arm's pre (`true`), from the same
      -- 'LLMLL.ContainerLength' builder. One fact per occurrence. The term is
      -- Str-valued, so it gets no measure-nonneg fact.
      factsFor a@(FQApp "llmllStrCat" [x, y]) =
        [ ("string-concat-length", FQOr [FQNot FQTrue, lem])
        | Just (LemmaRow _ _ (Plain build)) <- [lookupContainerLemma "string-concat"]
        , ("lemma", lem) <- build a [x, y] ]
      factsFor a@(FQApp f args)
        | f `elem` nonNegMeasures = [ ("measure-nonneg", FQBinPred FQGe a (FQLit 0)) ]
        | f == "Map_select" = case args of
            (arr : _) | bytesRootedArr arr ->
              [ ("byte-range", FQBinPred FQGe a (FQLit 0))
              , ("byte-range", FQBinPred FQLe a (FQLit 255)) ]
            _ -> []
      -- Every other head gets no fact: `strlit_…` (a nullary Str constant),
      -- `Map_store` / `Map_default` (array-sorted), datatype constructors and
      -- selectors, and anything not yet named.
      factsFor _ = []
      bytesRootedArr (FQVar n) = n `Set.member` bytesArrs
      bytesRootedArr (FQApp "Map_store" (arr : _)) = bytesRootedArr arr
      bytesRootedArr _ = False
      storeLenFacts s@(FQApp "Map_store" [arr, i, v]) =
        let (pre, parts) = bytesSetSpec arr i v s
        in [ ("bytes-set-length", FQOr [FQNot pre, lem]) | ("lemma", lem) <- parts ]
           ++ storeLenFacts arr
      storeLenFacts _ = []
  in ( if null facts
         then c
         else c { conLhs = (conLhs c) { reftPred = foldr conjoin (reftPred (conLhs c)) facts } }
     , nub (map fst labeled) )

-- | ARR-RANGE-NAME: extend a function's bytes evidence set (seeded with its
-- bytes-typed params and result) over a translated body VC. A name joins the
-- set from a type, never from its spelling: a 'CallVC' result joins when the
-- call is a builtin with a byte-array result (bytes-set, bytes-zero and, since
-- BYTES-UNSIZED-1, the six step-3 array results) or a callee whose declared
-- return is @bytes[n]@ or @bytes@; a let binder joins when its right-hand side roots (through any
-- Map_store chain) in a name already in the set.
bytesArrsOfVC :: AliasMap -> ContractEnv -> Set.Set Text -> BodyVC -> Set.Set Text
bytesArrsOfVC aliases cenv = go
  where
    go s (SimpleVC lbs _) = foldl letStep s lbs
    go s (BranchVC _ _ t e) = go s t `Set.union` go s e
    go s cv@CallVC{} =
      let s' = if bytesCall (cvCallee cv) then Set.insert (cvResultVar cv) s else s
      in go s' (cvContinuation cv)
    letStep s lb = if rootedIn s (lbRhs lb) then Set.insert (lbName lb) s else s
    -- BYTES-UNSIZED-1: every builtin whose result is a byte array, and a
    -- callee whose declared return is either byte type.
    bytesCall f
      | f `elem` ["bytes-set", "bytes-zero", "bytes-make", "bytes-slice", "bytes-concat"
                 , "bytes-concat-many", "bytes-from-string", "bytes-widen"
                 , "bytes-tabulate"] = True
      | Just (_, _, Just rt) <- Map.lookup f cenv = isBytesTy aliases rt
      | otherwise = False
    rootedIn s (FQVar n) = n `Set.member` s
    rootedIn s (FQApp "Map_store" (a : _)) = rootedIn s a
    rootedIn _ _ = False

-- | MEASURE-NONNEG-1: the length measures that 'exprToPred' / 'bodyToPredM'
-- emit and 'measureConstant' declares. Each one is a length, so `m(t) >= 0`
-- holds at runtime; these are the only heads the `measure-nonneg` family covers.
nonNegMeasures :: [Text]
nonNegMeasures = ["strLen", "listLen", "bytesLen"]

-- | LEVER-A2.2: conjoin the ground value-range fact @0 ≤ v ≤ 1@ for each
-- occurring bool-map VALUE read — a @Map_select@ whose array roots (through any
-- @Map_store@ chain) in a bool-valued map's @$val@ array (the @boolValArrs@ set,
-- scoped per function). This is the byte-range family-2 discipline
-- ('injectRangeFacts') at the value sort: it supplies the @value ∈ {0,1}@
-- invariant the ℤ-encoding lacks, making the encoding exact on occurring keys
-- and closing the disequality-in-hypothesis spurious refute (professor review,
-- 2026-07-13). The fact pins the read RESULT, not a key, so it is sound under
-- key aliasing. Byte-inert when @boolValArrs@ is empty (off-gate / int-valued
-- maps) or no such select occurs — collected from both lhs and rhs so a value
-- read occurring only in the goal (post) still lands its fact in the lhs.
injectBoolValRangeFacts :: Set.Set Text -> FQConstraint -> FQConstraint
injectBoolValRangeFacts bva = fst . injectBoolValRangeFactsLabeled bva

-- TRUST-AXIOM family C: the @{0,1}@ value-range fact, labelled at its own
-- discrimination site for the same reason as 'injectRangeFactsLabeled'.
injectBoolValRangeFactsLabeled :: Set.Set Text -> FQConstraint -> (FQConstraint, [Text])
injectBoolValRangeFactsLabeled bva c
  | Set.null bva = (c, [])
  | otherwise =
      let apps    = nub (collectApps (reftPred (conLhs c)) ++ collectApps (reftPred (conRhs c)))
          labeled = concatMap factsFor apps
          facts   = map snd labeled
          factsFor a@(FQApp "Map_select" (arr : _))
            | boolValRooted arr = [ ("bool-value-range", FQBinPred FQGe a (FQLit 0))
                                  , ("bool-value-range", FQBinPred FQLe a (FQLit 1)) ]
          factsFor _ = []
          boolValRooted (FQVar n)                     = n `Set.member` bva
          boolValRooted (FQApp "Map_store" (arr : _)) = boolValRooted arr
          boolValRooted _                             = False
      in ( if null facts
             then c
             else c { conLhs = (conLhs c) { reftPred = foldr conjoin (reftPred (conLhs c)) facts } }
         , nub (map fst labeled) )

-- | STRLIT (Stage 1): conjoin ground pairwise-distinctness @c_i /= c_j@ for every
-- unordered pair of DISTINCT occurring string-literal constants (nullary
-- @FQApp "strlit_…" []@), collected from LHS ∪ RHS. Mirrors 'injectRangeFacts''s
-- per-occurrence ground discipline and is the MANDATORY companion to the
-- 'exprToPred' @LitString@ flip: without it, a model identifying two literals
-- spuriously refutes a valid post (§6.1 F2). Literal/variable and literal/term
-- pairs get no fact by construction — only @strlit_@ constants are paired.
-- Byte-inert when fewer than two distinct literals occur (deterministic order via
-- 'Set.toAscList'), so string-literal-free @.fq@ is byte-identical.
--
-- STRLIT-LET-FACT-1: @envLits@ adds the literals in the env binders the
-- constraint reads. Each fact is a true ground disequation, so the extra names
-- can only close a refutation. With no extra name the output is the base's.
injectStrLitDistinct :: [Text] -> FQConstraint -> FQConstraint
injectStrLitDistinct envLits c =
  let apps  = collectApps (reftPred (conLhs c)) ++ collectApps (reftPred (conRhs c))
      names = Set.toAscList (Set.fromList
                ([ n | FQApp n [] <- apps, "strlit_" `T.isPrefixOf` n ] ++ envLits))
      facts = [ FQBinPred FQNeq (FQApp a []) (FQApp b [])
              | (a, rest) <- pairsTail names, b <- rest ]
  in if null facts
       then c
       else c { conLhs = (conLhs c) { reftPred = foldr conjoin (reftPred (conLhs c)) facts } }
  where
    pairsTail []     = []
    pairsTail (x:xs) = (x, xs) : pairsTail xs

-- | STRLIT (Stage 2): pin the CODE-POINT length of every occurring string-literal
-- constant — conjoin the ground fact @strLen(strlit_s) = |s|@, one per DISTINCT
-- literal, collected from LHS ∪ RHS. Composes with the @string-length@ → @strLen@
-- reflection ('exprToPred') so length-consistency reasoning discharges: under
-- @pre (= s "GET")@, the goal @(= (string-length s) 5)@ REFUTES because congruence
-- gives @strLen s = strLen strlit_GET = 3 /= 5@, and the twin @… 3@ VERIFIES. |s|
-- is recovered exactly from the interned name ('strlitLen'), so it is the runtime
-- code-point count. SOUND: each fact is a true, mutually-consistent ground
-- equation (@strLen@ is uninterpreted; 'strlitConst' injectivity gives each
-- constant exactly one length), so it only strengthens the hypothesis — it can
-- close a spurious refute, never open one, and never contradicts (no vacuous SAFE).
-- The extra @strLen@ application makes the sweep declare @strLen : (Str) -> int@
-- (measureConstant default) even when the program has no @string-length@ call.
-- Byte-inert without string literals; mirrors 'injectStrLitDistinct''s occurring-set
-- discipline. Idempotent w.r.t. 'injectStrLitDistinct' order: neither introduces a
-- new @strlit_@ name the other must pair.
--
-- STRLIT-LET-FACT-1: @envLits@ as in 'injectStrLitDistinct'.
injectStrLitLen :: [Text] -> FQConstraint -> FQConstraint
injectStrLitLen envLits c =
  let apps  = collectApps (reftPred (conLhs c)) ++ collectApps (reftPred (conRhs c))
      names = Set.toAscList (Set.fromList
                ([ n | FQApp n [] <- apps, "strlit_" `T.isPrefixOf` n ] ++ envLits))
      facts = [ FQBinPred FQEq (FQApp "strLen" [FQApp n []]) (FQLit (strlitLen n))
              | n <- names ]
  in if null facts
       then c
       else c { conLhs = (conLhs c) { reftPred = foldr conjoin (reftPred (conLhs c)) facts } }

-- | Measure-application subterms of a predicate.
collectApps :: FQPred -> [FQPred]
collectApps p = case p of
  FQApp _ args     -> p : concatMap collectApps args
  FQBinPred _ l r  -> collectApps l ++ collectApps r
  FQBinArith _ l r -> collectApps l ++ collectApps r
  FQAnd ps         -> concatMap collectApps ps
  FQOr  ps         -> concatMap collectApps ps
  FQNot q          -> collectApps q
  FQKVar _ args    -> concatMap collectApps args
  FQIte c a b      -> concatMap collectApps [c, a, b]
  _                -> []

-- | AoC B5 (plan D8b): every application head of a predicate, under any
-- connective ('FQImplies' included), for the seed-by-name trigger.
seedAppHeads :: FQPred -> Set.Set Text
seedAppHeads p = case p of
  FQApp f args     -> Set.insert f (Set.unions (map seedAppHeads args))
  FQBinPred _ l r  -> Set.union (seedAppHeads l) (seedAppHeads r)
  FQBinArith _ l r -> Set.union (seedAppHeads l) (seedAppHeads r)
  FQAnd ps         -> Set.unions (map seedAppHeads ps)
  FQOr  ps         -> Set.unions (map seedAppHeads ps)
  FQNot q          -> seedAppHeads q
  FQKVar _ args    -> Set.unions (map seedAppHeads args)
  FQIte c a b      -> Set.unions (map seedAppHeads [c, a, b])
  FQImplies a b    -> Set.union (seedAppHeads a) (seedAppHeads b)
  _                -> Set.empty

-- | Head symbol names of the measure applications in a predicate.
appNames :: FQPred -> Set.Set Text
appNames p = case p of
  FQApp f args     -> Set.insert f (Set.unions (map appNames args))
  FQBinPred _ l r  -> Set.union (appNames l) (appNames r)
  FQBinArith _ l r -> Set.union (appNames l) (appNames r)
  FQAnd ps         -> Set.unions (map appNames ps)
  FQOr  ps         -> Set.unions (map appNames ps)
  FQNot q          -> appNames q
  FQKVar _ args    -> Set.unions (map appNames args)
  FQIte c a b      -> Set.unions (map appNames [c, a, b])
  _                -> Set.empty

-- | UF constant declaration for a measure symbol.
measureConstant :: Text -> FQConstant
measureConstant "listLen"  = FQConstant "listLen"  [FQList] FQInt
-- LEVER-A1: the family-1 length UF over the byte-array sort (declared only when
-- used). It is grounded per OCCURRENCE, from three sources after FACT-AG-LEN,
-- and from no declaration directly: a parameter's length arrives in the
-- effective PRECONDITION (Stage 1, 'bytesLenParamPre' — no longer a binder
-- refinement); `(bytes-zero)`'s arrives from the constructor axiom (Stage 2,
-- 'bodyToPredM'); a `bytes[n]` RETURN's arrives in the effective POSTCONDITION
-- (Stage 3, 'bytesLenRetPost'), where the body VC proves it as a goal and
-- callers assume it via assume-guarantee. The former LHS assumption
-- ('resultLenFact') and binder refinement ('bytesLenReft') are both deleted.
measureConstant "bytesLen" = FQConstant "bytesLen" [FQArr FQInt FQInt] FQInt
-- CHAR-CODE-1: declared only when used, like the others.
measureConstant "strCode"  = FQConstant "strCode"  [FQStr, FQInt] FQInt
-- AoC B5 (edge case 6; professor consult F3): the uninterpreted concatenation
-- symbol a binary `string-concat` reflects onto, in a body and in a clause.
-- Str-valued, so it is not in 'nonNegMeasures'. LLMLL's own name, so the
-- solver never reads it as the SMT string theory's concatenation.
measureConstant "llmllStrCat" = FQConstant "llmllStrCat" [FQStr, FQStr] FQStr
measureConstant n         = FQConstant n          [FQStr]  FQInt  -- strLen + default

-- | F-NIW-1: collect every refinement predicate along a (possibly aliased) type's
-- chain, with its binding variable. Stacked aliases (e.g. NonEmptyWord over Word,
-- §3.4.4 conjunction-at-introduction) contribute all their predicates; each is
-- α-identified to the single param witness by the caller (REF-META-3 review F3).
resolveAllRefinements :: AliasMap -> Type -> [(Name, Expr)]
resolveAllRefinements am t = case t of
  TDependent x base p -> (x, p) : resolveAllRefinements am base
  TCustom n           -> maybe [] (resolveAllRefinements am) (Map.lookup n am)
  _                   -> []

-- | COMP-4 (b): a payload type's declared refinement as (bindingVar, pred),
-- or Nothing for a base/unrefined payload. Conjoins multiply-refined aliases,
-- renamed to a common binding var. Reuses resolveAllRefinements, which already
-- descends a refinement-aliased payload type (PositiveInt → n>0); the Result/
-- TSumType wrapper is peeled by the caller (the driver works per payload arm).
payloadRefinementR :: AliasMap -> Type -> Maybe (Name, Expr)
-- UPPER-BINDER-VERIFY-1 (D8): the predicate is marked for constructor
-- references with its binder bound, so every reader (the refinement env, the
-- payload-subtyping obligation) prints a constructor as one and the binder as
-- the variable its 'renameVar' turns into.
payloadRefinementR am t = case resolveAllRefinements am t of
  []             -> Nothing
  -- aoc-sound1 step 13 (ADV12-IMPLICIT-CAPTURE): each alias's predicate is
  -- marked in its OWN scope (its own binder) and only then renamed and joined,
  -- so the join's @and@ is written after the marking and no binder holds it.
  -- The result is final: no reader marks it again.
  ps@((x0, _):_) -> Just (x0, foldr1 (\a b -> BCall BAnd [a, b])
                                [ renameVar x x0 (markCtorRefs (aliasCtorNames am) (Set.singleton x) p)
                                | (x, p) <- ps ])

-- | COMP-4 (b): the per-arm payload TYPES of a two-arm sum type, each tagged
-- with the "$<arm>" key suffix the driver/refEnv key by. Result → $ok/$err; a
-- two-arm user ADT → $<Ctor>. Empty for a non-sum type. Mirrors the driver's
-- resultKeys/adtKeys arm scheme so the intro-side keys align with the elim-side.
--
-- PAYLOAD-INTRO-ARITY (AoC B2b step 9 adversary F2): every payload arm of an
-- n-arm sum, with nullary arms beside it, exactly the arms the elim side
-- ('adtKeys': n >= 2, admissible payload) seeds and the match clauses read a
-- refinement for. This used to cover only two-arm sums whose both arms carry a
-- payload, so a match on @(| B Pos) (| E)@ assumed @p > 0@ while no call site
-- was obliged to show it (a false proof).
payloadArms :: AliasMap -> Type -> [(Text, Type)]
payloadArms am t = case resolveAliasTy am t of
  TResult okT errT -> [("$ok", okT), ("$err", errT)]
  TSumType cs | length cs >= 2 ->
    [ ("$" <> c, pt) | (c, Just pt) <- cs ]
  _                -> []

-- | Rename a free variable in an expression (the refinement binding var → the
-- param name). Refinement predicates are first-order and closed over the single
-- binding var (REF-META-3 W-FirstOrder / W-Closed), so naive capture-free
-- substitution is sound — no inner binder shadows the binding var.
renameVar :: Name -> Name -> Expr -> Expr
renameVar from to = go
  where
    go (EVar v)        = EVar (if v == from then to else v)
    go (EApp f as)     = EApp f (map go as)
    go (EPrim p s as)  = EPrim p s (map go as)
    go (EIf a b c)     = EIf (go a) (go b) (go c)
    go (ELet bs bd)    = ELet [(bn, bt, go r) | (bn, bt, r) <- bs] (go bd)
    go (EMatch s arms) = EMatch (go s) [(pat, go bdy) | (pat, bdy) <- arms]
    go (EPair a b)     = EPair (go a) (go b)
    go (ELambda ps bd) = ELambda ps (go bd)
    go (EAwait a)      = EAwait (go a)
    go e               = e

-- | FACT-AG-LEN (Stage 1): the length equality a @bytes[n]@ param contributes to
-- its function's effective PRECONDITION, instantiated at the param name.
--
-- Before this, the fact @bytesLen(v) = n@ was asserted unconditionally as the
-- param BINDER's refinement ('bytesLenReft', 'emitParamBind'), so it entered
-- every VC antecedent with no obligation discharging it — the SAFE-ARG class
-- (docs/design/fact-ag-proposal.md; docs/design/finding-arg-position-false-safe.md).
-- Routing it through the pre makes it EARNED: §5.3.4's call rule proves it at
-- each call site (PROVE polarity, via the augmented 'ContractEnv' that
-- 'buildContractEnvWith' already builds) and assumes it inside the callee.
--
-- Deliberately NOT folded into 'resolveAllRefinements', which has three other
-- consumers that must not see it: 'payloadRefinement' (COMPONENT positions, a
-- deliberate exclusion), "LLMLL.Feasibility" (a separate SMT lowering for the
-- no-miracle gate), and 'collectCallArgCarrierVars' (measure-carrier binding).
-- The fourth, 'returnRefinementPieces', now DOES carry a length, but it gets it
-- from its own 'bytesLenRetPost' at Stage 3, not from 'resolveAllRefinements':
-- keeping the two halves separate is what let the stages land in order (Stage 3
-- before Stage 2 refutes every @bytes-zero@ body) and keeps the other three
-- consumers untouched.
--
-- Alias-chasing for free: 'bytesLenOf' resolves through 'resolveAliasTy', so
-- @(type Key bytes[32])@ elaborates identically to @bytes[32]@ (the A1 property
-- at the head position).
bytesLenParamPre :: AliasMap -> (Name, Type) -> [Expr]
bytesLenParamPre am (n, t) = case bytesLenOf am t of
  Just len -> [ BCall BEq [ BCall BBytesLength [EVar n]
                         , ELit (LitInt (toInteger len)) ] ]
  Nothing  -> []

-- | aoc-sound1 step 13 (ADV12-IMPLICIT-CAPTURE), NAME-RESOLVE-1 A2: the ONE
-- way an implicit clause (a refined parameter or return, a @bytes[n]@ length)
-- is joined with the written one and with the others. Each piece carries the
-- names of its own scope: the written clause the function's parameters, a
-- refinement its binder, a length clause nothing.
--
-- The joining @and@ and every builtin head of a piece is a builtin node
-- ('prim', or resolved in the piece's own scope), so no binder of the joined
-- clause's scope can capture it. What is left to mark is:
--
--   * an 'EApp' head bound by the piece's OWN scope: a call through that
--     binder. It takes 'boundHeadTag', because the joined clause is later read
--     in the scope of the parameters as a whole.
--   * a @min@, @max@ or @abs@ node whose name the joined clause's scope (the
--     parameters, or a binder inside another piece) also binds. It takes its
--     'intBuiltinTag' name here, because the whole-body shadow test of
--     'markIntBuiltinsR' would refuse it.
--
-- Both tags hold `%`, which no user name can. An export takes them off again
-- ('readingForm').
joinClauses :: Set.Set Name -> [(Set.Set Name, Expr)] -> Maybe Expr
joinClauses params pieces = case zipWith piece [0 :: Int ..] pieces of
  [] -> Nothing
  es -> Just (foldr1 (\a b -> prim BAnd [a, b]) es)
  where
    binders = [ exprBinders e | (_, e) <- pieces ]
    piece i (own, e) =
      markPieceHeads (Set.unions (params : [ b | (j, b) <- zip [0 ..] binders, j /= i ])) own e

-- | The marking of one piece ('joinClauses'): @captured@ is the scope the
-- other pieces and the parameters add, @bound0@ the piece's own.
markPieceHeads :: Set.Set Name -> Set.Set Name -> Expr -> Expr
markPieceHeads captured = go
  where
    go bound e = case e of
      EApp f as      -> EApp (if f `Set.member` bound then boundHeadTag <> f else f) (map (go bound) as)
      BNamed f as | f `elem` intBuiltinNames, f `Set.member` captured
                     -> EApp (intBuiltinTag <> f) (map (go bound) as)
      EPrim pOp pSrc as       -> EPrim pOp pSrc (map (go bound) as)
      EPair a b      -> EPair (go bound a) (go bound b)
      EAwait a       -> EAwait (go bound a)
      EIf c t f      -> EIf (go bound c) (go bound t) (go bound f)
      ELambda ps b   -> ELambda ps (go (Set.union (Set.fromList (map fst ps)) bound) b)
      -- 'let' is sequential
      ELet bs b      ->
        let step (bd, acc) (p, mt, rhs) = (Set.union (patNames p) bd, (p, mt, go bd rhs) : acc)
            (bd', rbs) = foldl' step (bound, []) bs
        in ELet (reverse rbs) (go bd' b)
      EMatch s arms  -> EMatch (go bound s) [ (p, go (Set.union (patNames p) bound) x) | (p, x) <- arms ]
      EDo steps      ->
        let step (bd, acc) st = ( maybe bd (`Set.insert` bd) (dsName st)
                                , st { dsExpr = go bd (dsExpr st) } : acc )
            (_, rsteps) = foldl' step (bound, []) steps
        in EDo (reverse rsteps)
      _              -> e
    patNames (PVar x)            = Set.singleton x
    patNames (PConstructor _ ps) = Set.unions (map patNames ps)
    patNames _                   = Set.empty

-- | F-NIW-1: the conjoined refinement predicate contributed by refinement-aliased
-- params, each instantiated at the param name (p[param/x]). Nothing if no param
-- is refinement-typed. This becomes part of the function's effective precondition,
-- so the existing pre machinery discharges it both ways: assumed in the body VC
-- (elim) and proven at call sites via call-pre obligations (intro).
--
-- FACT-AG-LEN (Stage 1): @bytes[n]@ params contribute their length equality here
-- too ('bytesLenParamPre'). Emitting @bytes-length@ into the pre also
-- SELF-ACTIVATES the LEVER-A1 gate, because 'arrGateActive' reads the AUGMENTED
-- contract and @"bytes-length"@ is in 'bytesOpNames' — so the param binds at
-- 'byteArraySort' and the predicate is well-sorted, with no change to
-- 'typeToSort' or to the gate.
paramRefinementPre :: AliasMap -> [(Name, Type)] -> Maybe Expr
paramRefinementPre am params =
  joinClauses (Set.fromList (map fst params)) (paramRefinementPiecesR am params)

-- | The pieces of 'paramRefinementPre', each with its own scope: a
-- refinement's is its binder (here already renamed to the parameter @n@; its
-- heads are read in the scope of the binder @x@), a length clause's is empty.
paramRefinementPiecesR :: AliasMap -> [(Name, Type)] -> [(Set.Set Name, Expr)]
paramRefinementPiecesR am params =
  [ (Set.singleton x, renameVar x n p) | (n, t) <- params, (x, p) <- resolveAllRefinements am t ]
    ++ [ (Set.empty, e) | q <- params, e <- bytesLenParamPre am q ]

-- | Fold param refinements into a contract's precondition, in the resolved
-- form with the tags of 'joinClauses'. The written clause is one more piece, in the scope of the parameters. It is
-- joined LAST, to the already joined implicit pieces, so the shape stays
-- @(and <written> <implicit>)@.
augmentContractPreR :: AliasMap -> [(Name, Type)] -> Contract -> Contract
augmentContractPreR am params c =
  c { contractPre = foldClause (Set.fromList (map fst params)) (contractPre c)
                               (paramRefinementPiecesR am params) }

-- | aoc-sound1 step 13: a written clause and the implicit pieces beside it.
-- The pre and the post folds share it.
foldClause :: Set.Set Name -> Maybe Expr -> [(Set.Set Name, Expr)] -> Maybe Expr
foldClause _      written []       = written
foldClause params written implicit =
  joinClauses params ([ (params, w) | Just w <- [written] ] ++ implicit)

-- | Both folds over one contract, as the emitter and its contract env read it.
augmentContractR :: AliasMap -> [(Name, Type)] -> Maybe Type -> Contract -> Contract
augmentContractR am params mRet =
  augmentContractPostR (Set.fromList (map fst params)) am mRet . augmentContractPreR am params

-- | FACT-AG-LEN (Stage 3): the length equality a @bytes[n]@ RETURN contributes
-- to its function's effective POSTCONDITION, instantiated at @result@. The
-- guarantee-side dual of 'bytesLenParamPre', and the last of the three stages.
--
-- Before this, the fact @bytesLen(result) = n@ was asserted on the body VC's
-- constraint LHS (@resultLenFact@), i.e. as an ASSUMPTION about the body's own
-- result, with nothing discharging it. Moving it into the post makes the body VC
-- PROVE it (introduction, §3.4.1) and lets callers ASSUME it through the
-- existing assume-guarantee step (LLMLL.md §5.3.4). That is what makes the bytes
-- algebra compose across a function boundary: Stage 2's constructor axiom is
-- intraprocedural, and the length is parametric in @n@, so it needs an export
-- channel to cross a call (docs/design/fact-ag-proposal.md, criterion clause ii).
--
-- Deliberately NOT folded into 'resolveAllRefinements', for the same reason
-- Stage 1's parameter half is not: see the note on 'bytesLenParamPre' for the
-- four other consumers that must not see it.
--
-- Alias-chasing for free via 'bytesLenOf', as at Stage 1: @(type Key bytes[32])@
-- at a return position elaborates identically to @bytes[32]@.
--
-- Ungated, like 'bytesLenParamPre'. It does not need 'arrGateActive' because it
-- SELF-ACTIVATES it: @"bytes-length"@ is in 'bytesOpNames', 'arrGateActive' reads
-- the augmented contract, and the gate's mention test is monotone, so a
-- @bytes[n]@ return can only turn the gate on. The result binder therefore sorts
-- at 'byteArraySort' via 'sortA1' and the predicate is well-sorted.
bytesLenRetPost :: AliasMap -> Type -> [Expr]
bytesLenRetPost am t = case bytesLenOf am t of
  Just len -> [ BCall BEq [ BCall BBytesLength [EVar "result"]
                         , ELit (LitInt (toInteger len)) ] ]
  Nothing  -> []

-- | DEF-RET Unit 2: the conjoined refinement predicate contributed by a
-- refinement-aliased RETURN type, instantiated at @result@ (p[result/x]).
-- Nothing if the return is unannotated or base-typed. The guarantee-side dual
-- of 'paramRefinementPre': folded into the function's effective POSTcondition,
-- so the existing post machinery discharges it both ways — proven in the body
-- VC (introduction, §3.4.1) and assumed at call sites via assume-guarantee
-- (elimination). Folds UNCONDITIONALLY (syntactic, pre-verdict, like a hand-
-- written @post@ clause); verdict-gating (asserted floor / refuted exclusion)
-- is the existing trust-closure machinery, not this fold.
--
-- FACT-AG-LEN (Stage 3): @bytes[n]@ returns contribute their length equality
-- here too ('bytesLenRetPost'), exactly as params contribute theirs to
-- 'paramRefinementPre'.
returnRefinementPieces :: AliasMap -> Maybe Type -> [(Set.Set Name, Expr)]
returnRefinementPieces am mRet = case mRet of
  Nothing -> []
  Just t  -> [ (Set.singleton x, renameVar x "result" p) | (x, p) <- resolveAllRefinements am t ]
               ++ [ (Set.empty, e) | e <- bytesLenRetPost am t ]

-- | Fold the return refinement into a contract's postcondition (DEF-RET Unit
-- 2), in the resolved form. @params@: the function's parameters, the scope the
-- joined post is marked in.
augmentContractPostR :: Set.Set Name -> AliasMap -> Maybe Type -> Contract -> Contract
augmentContractPostR params am mRet c =
  c { contractPost = foldClause params (contractPost c) (returnRefinementPieces am mRet) }

-- | F-NIW-2: bare-variable arguments passed to a measure-refined callee param,
-- anywhere in an expression. These caller vars need carrier binders so the
-- intro-side call-pre obligation (the callee's refinement, substituted) refers
-- to an in-scope symbol. Gated on the callee param being refinement-typed AND
-- carrier-sorted, so measure-free callees contribute nothing (byte-identity).
-- | SUM-VALUE-1: variables passed directly as the argument of a contracted
-- callee whose pre or post names that formal. A payload-sum param passed there
-- needs a value binder in the caller: the callee clause is instantiated with the
-- argument, and without a binder FQ-FREEVAR-GUARD-1 would withdraw the caller's
-- VC, so the callee's pre would go unchecked at this call.
sumCallArgVars :: ContractEnv -> Expr -> Set.Set Name
sumCallArgVars cenv = go
  where
    go e = case e of
      EApp f args ->
        let here = case Map.lookup f cenv of
              Just (ps, c, _) ->
                Set.fromList
                  [ v
                  | (EVar v, (p, _)) <- zip args ps
                  , any (maybe False (exprMentionsVar p)) [contractPre c, contractPost c] ]
              Nothing -> Set.empty
        in Set.union here (Set.unions (map go args))
      EPrim _ _ args    -> Set.unions (map go args)
      EIf a b c     -> Set.unions (map go [a, b, c])
      ELet bs body  -> Set.unions (go body : [go r | (_, _, r) <- bs])
      EMatch s arms -> Set.unions (go s : map (go . snd) arms)
      EPair a b     -> Set.union (go a) (go b)
      ELambda _ b   -> go b
      EAwait a      -> go a
      EDo steps     -> Set.unions [go x | DoStep _ x _ <- steps]
      _             -> Set.empty

collectCallArgCarrierVars :: AliasMap -> ContractEnv -> Expr -> Set.Set Name
collectCallArgCarrierVars am cenv = go
  where
    go e = case e of
      EApp f args ->
        let here = case Map.lookup f cenv of
              Just (ps, _, _) ->
                Set.fromList
                  [ v
                  | (EVar v, (_, t)) <- zip args ps
                  , not (null (resolveAllRefinements am t))
                  , isMeasureSort am t ]
              Nothing -> Set.empty
        in Set.union here (Set.unions (map go args))
      EPrim _ _ args    -> Set.unions (map go args)
      EIf a b c     -> Set.unions (map go [a, b, c])
      ELet bs body  -> Set.unions (go body : [go r | (_, _, r) <- bs])
      EMatch s arms -> Set.unions (go s : map (go . snd) arms)
      EPair a b     -> Set.union (go a) (go b)
      ELambda _ b   -> go b
      EAwait a      -> go a
      EDo steps     -> Set.unions [go x | DoStep _ x _ <- steps]
      _             -> Set.empty

-- | CALL-CONGRUENCE-1: the variables passed directly, at a string-typed
-- parameter position, to a contract-environment callee that the expression
-- calls two or more times. Only such calls can receive a congruence fact.
congStrArgVars :: ContractEnv -> Expr -> Set.Set Name
congStrArgVars cenv e0 =
  Set.fromList
    [ v
    | (f, args) <- calls
    , Map.findWithDefault (0 :: Int) f counts >= 2
    , Just (ps, _, _) <- [Map.lookup f cenv]
    , (EVar v, (_, TString)) <- zip args ps ]
  where
    calls  = go e0
    counts = Map.fromListWith (+) [ (f, 1) | (f, _) <- calls ]
    go e = case e of
      EApp f args ->
        [ (f, args) | Map.member f cenv ] ++ concatMap go args
      EPrim _ _ args    -> concatMap go args
      EIf a b c     -> concatMap go [a, b, c]
      ELet bs body  -> go body ++ concat [ go r | (_, _, r) <- bs ]
      EMatch sc arms -> go sc ++ concatMap (go . snd) arms
      EPair a b     -> go a ++ go b
      ELambda _ b   -> go b
      EAwait a      -> go a
      EDo steps     -> concat [ go x | DoStep _ x _ <- steps ]
      _             -> []

-- | Prepend a let-binding to a BodyVC.
prependLB :: LetBinding -> BodyVC -> BodyVC
prependLB lb (SimpleVC lbs r) = SimpleVC (lb : lbs) r
prependLB lb (BranchVC g bs t e) = BranchVC g bs (prependLB lb t) (prependLB lb e)
prependLB lb (CallVC cal args argEs mPre mPost pParts rVar rSort cont ck pu pp) =
  CallVC cal args argEs mPre mPost pParts rVar rSort (prependLB lb cont) ck pu pp  -- v0.9.0

prependLBs :: [LetBinding] -> BodyVC -> BodyVC
prependLBs lbs bvc = foldr prependLB bvc lbs

-- SHELL-FALLBACK-SILENT-1: 'classifyResultArms' and 'classifyNArmAdtArms' moved
-- to LLMLL.Syntax, so the checker's W-MATCH-WILDCARD-PAYLOAD decides arm
-- admissibility with the same function this module refuses bodies with. They are
-- re-exported above; every call site here is unchanged.

-- | v0.9.0 COMP-3: Replace the continuation of a CallVC.
-- Used for EMatch-over-call: the match's BranchVC becomes the call's continuation.
-- LET-CALL-CONT-1: replacing a continuation is sound only when the old one is
-- the identity (the CallVC is a bare call); otherwise the old continuation is
-- real computation and dropping it would mis-state the scrutinee. On a
-- mismatch the input is returned unchanged; the caller checks
-- 'isIdentityCont' first and falls back.
setCallVCContinuation :: BodyVC -> BodyVC -> BodyVC
setCallVCContinuation (CallVC cal args argEs mPre mPost pParts rVar rSort cont ck pu pp) newCont
  | isIdentityCont rVar cont =
  CallVC cal args argEs mPre mPost pParts rVar rSort newCont ck pu pp
setCallVCContinuation bvc _newCont = bvc  -- no-op for non-CallVC (shouldn't happen)

-- | SCRUT-RESULT-LET-1: rewrite the result term of every leaf.
mapLeafResults :: (FQPred -> FQPred) -> BodyVC -> BodyVC
mapLeafResults f vc = case vc of
  SimpleVC lbs r    -> SimpleVC lbs (f r)
  BranchVC g bs t e -> BranchVC g bs (mapLeafResults f t) (mapLeafResults f e)
  CallVC {}         -> vc { cvContinuation = mapLeafResults f (cvContinuation vc) }

-- | SCRUT-RESULT-LET-1: every symbol a predicate of a body VC names, in emitted
-- form ('predSymbols'). The argument list of a call ('cvArgs') is not read: it
-- reaches the solver only through the callee's pre and post, which are.
vcSymbols :: BodyVC -> Set.Set Text
vcSymbols vc = case vc of
  SimpleVC lbs r      -> Set.unions (predSymbols r : map (predSymbols . lbRhs) lbs)
  BranchVC g bs t e   -> Set.unions (predSymbols g : [ predSymbols p | (_, _, p) <- bs ] ++ [vcSymbols t, vcSymbols e])
  CallVC { cvPreObligation = mPre, cvPostAssumption = mPost, cvPostParts = parts
         , cvContinuation = k, cvPreParts = pos } ->
    Set.unions (vcSymbols k : map predSymbols (catMaybes [mPre, mPost] ++ map snd parts ++ map poPred pos))

-- | LET-CALL-CONT-1: is this CallVC continuation the identity — no let
-- bindings, result = the call's own result var? Every call arm of
-- 'bodyToPredM' returns exactly this shape; anything else means the RHS
-- continues after the call.
isIdentityCont :: Name -> BodyVC -> Bool
isIdentityCont rVar (SimpleVC [] (FQVar x)) = x == rVar
isIdentityCont _ _ = False

-- | LET-CALL-CONT-1: the sort of a let-RHS leaf result, for the leaf-graft
-- binder. The sort env must already hold everything the path above the leaf
-- declares. 'Nothing' when undecided (the caller falls back) — never a guess,
-- since a wrong sort is a solver crash. A map-return marker sort is
-- undecided here: its $has/$val components are only seeded on the alias path.
leafSort :: SortEnv -> FQPred -> Maybe FQSort
leafSort se p = case p of
  FQTrue            -> Just FQBool
  FQFalse           -> Just FQBool
  FQNot _           -> Just FQBool
  FQAnd _           -> Just FQBool
  FQOr _            -> Just FQBool
  FQBinPred _ _ _   -> Just FQBool
  FQLit _           -> Just FQInt
  FQBinArith _ _ _  -> Just FQInt
  FQVar x           -> case Map.lookup x se of
                         Just s | not (isMapArrRetSort s) -> Just s
                         _ -> Nothing
  FQIte _ a b       -> leafSort se a <|> leafSort se b
  FQApp f _ | f `elem` ["bytesLen", "listLen", "strLen"] -> Just FQInt
  FQApp "Map_select" [arr, _] -> Just (mapSelValSort se arr)
  FQApp n [] | "strlit_" `T.isPrefixOf` n -> Just FQStr
  -- PAIR-LET-SORT-1: a selector's sort is its argument's Pair2 component.
  FQApp "pair2_0" [q] | Just (FQDataApp "Pair2" [s0, _]) <- leafSort se q -> Just s0
  FQApp "pair2_1" [q] | Just (FQDataApp "Pair2" [_, s1]) <- leafSort se q -> Just s1
  -- PAIR-LET-LIT-1: a pair literal is sorted at both of its components.
  FQApp "pair2" [a, b] | Just sa <- leafSort se a, Just sb <- leafSort se b -> Just (FQDataApp "Pair2" [sa, sb])
  _                 -> Nothing

-- | Infer the FQSort of a predicate result.
-- In BODY-VC-0, we only support int-typed results.
predSortOf :: FQPred -> FQSort
predSortOf (FQLit _)         = FQInt
predSortOf (FQVar _)         = FQInt  -- in BODY-VC-0, all vars in SortEnv are FQInt
predSortOf (FQBinArith _ _ _) = FQInt
predSortOf (FQBinPred _ _ _) = FQBool  -- comparisons return bool
predSortOf FQTrue            = FQBool
predSortOf FQFalse           = FQBool
predSortOf (FQNot _)         = FQBool
predSortOf (FQAnd _)         = FQBool
predSortOf (FQOr _)          = FQBool
predSortOf (FQKVar _ _)      = FQInt  -- fallback
predSortOf (FQApp _ _)       = FQInt  -- NIW: measures are integer-valued
predSortOf (FQIte _ a _)     = predSortOf a  -- MINMAX-FRAG-1: int-valued branches
predSortOf (FQImplies _ _)   = FQBool  -- MUL-VAR-1: a product fact

-- | Build a SortEnv from function parameters (int-typed only for BODY-VC-0).
-- v0.8.0: uses isIntLike with alias map to resolve type aliases.
buildSortEnv :: AliasMap -> [(Name, Type)] -> SortEnv
buildSortEnv aliases params = Map.fromList
  [ (n, typeToSort t) | (n, t) <- params, isScalarLike aliases t ]

-- ---------------------------------------------------------------------------
-- Operator lookup tables (v0.8.0, v0.10: moved to GuardClassifier.hs)
-- ---------------------------------------------------------------------------
-- lookupArithOp and lookupPredOp are now imported from LLMLL.GuardClassifier.
-- Internal uses in this module (exprToPred, bodyToPredM) go through the import.

-- ---------------------------------------------------------------------------
-- NAME-RESOLVE-1 A2: views of a builtin node
-- ---------------------------------------------------------------------------

-- | A call of a builtin, in operator or application form ('callOf'). As an
-- expression it builds the application form ('prim').
pattern BCall :: Builtin -> [Expr] -> Expr
pattern BCall b as <- (callOf -> Just (b, as))
  where BCall b as = prim b as

-- | 'BCall' with the builtin's name, for the tables keyed by name.
pattern BNamed :: Name -> [Expr] -> Expr
pattern BNamed f as <- (builtinCallNamed -> Just (f, as))

builtinCallNamed :: Expr -> Maybe (Name, [Expr])
builtinCallNamed e = (\(b, as) -> (builtinSpelling b, as)) <$> callOf e

-- | An application by name, of a user name or of a builtin.
pattern AnyCall :: Name -> [Expr] -> Expr
pattern AnyCall f as <- (anyCallNamed -> Just (f, as))

anyCallNamed :: Expr -> Maybe (Name, [Expr])
anyCallNamed (EApp f as) = Just (f, as)
anyCallNamed e           = builtinCallNamed e

-- | A name in value position: a variable, or a builtin used as a value
-- (@(list-map string-length xs)@), which prints as the variable of its name.
pattern VarLike :: Name -> Expr
pattern VarLike v <- (valueName -> Just v)

valueName :: Expr -> Maybe Name
valueName (EVar v)                          = Just v
valueName (EPrim _ (PrimSrc FormVar v) _)   = Just v
valueName _                                 = Nothing

isEqNeq :: Builtin -> Bool
isEqNeq b = b `elem` [BEq, BNeq]

-- | The int builtins that reflect by definition ('markIntBuiltinsR').
intBuiltinNames :: [Name]
intBuiltinNames = map builtinSpelling [BMin, BMax, BAbs]

-- | Undo 'intBuiltinTag' on @min@, @max@ and @abs@: the readers of a clause
-- before 'markIntBuiltinsR' see the builtin node.
openIntHeads :: Expr -> Expr
openIntHeads = mapHeads $ \f as -> case T.stripPrefix intBuiltinTag f of
  Just b | Just p <- lookup b [ (builtinSpelling k, k) | k <- [BMin, BMax, BAbs] ] -> prim p as
  _ -> EApp f as

-- | Rebuild every 'EApp' node, bottom up.
mapHeads :: (Name -> [Expr] -> Expr) -> Expr -> Expr
mapHeads h = go
  where
    go e = case e of
      EApp f as      -> h f (map go as)
      EPrim p s as   -> EPrim p s (map go as)
      EPair a b      -> EPair (go a) (go b)
      EAwait a       -> EAwait (go a)
      EIf c t f      -> EIf (go c) (go t) (go f)
      ELambda ps b   -> ELambda ps (go b)
      ELet bs b      -> ELet [ (p, mt, go x) | (p, mt, x) <- bs ] (go b)
      EMatch s arms  -> EMatch (go s) [ (p, go x) | (p, x) <- arms ]
      EDo steps      -> EDo [ st { dsExpr = go (dsExpr st) } | st <- steps ]
      _              -> e

-- ---------------------------------------------------------------------------
-- NAME-RESOLVE-1 A2: the readers that still take the parsers' form
-- ---------------------------------------------------------------------------

-- | The input of a reader that finds a builtin by its spelling
-- ("LLMLL.GuardClassifier", 'groundInt', 'constArithTerm', 'firstVarDivision').
-- A user name that such a reader would take for a builtin (a parameter @mod@,
-- a function @rem@) is renamed with 'boundHeadTag' first, so only the builtin
-- nodes are read as builtins.
readerExpr :: Expr -> Expr
readerExpr = legacyExpr . mapHeads (\f as -> EApp (if f `Set.member` spelledBuiltins then boundHeadTag <> f else f) as)

-- | Every name a spelling reader may read as a builtin.
spelledBuiltins :: Set.Set Name
spelledBuiltins = spellingsOf (Set.fromList [minBound .. maxBound]) `Set.union` Set.fromList retiredSpellings

groundIntR :: Expr -> Maybe Integer
groundIntR = groundInt . readerExpr

-- | 'constArithTerm' over resolved operands. It reads an operand only for its
-- ground value, and translates at most the other operand, so each operand is
-- handed over as its literal or as a marker, and the translation gets the
-- resolved operand back.
constArithR :: Monad m => (Expr -> m (Maybe FQPred)) -> Builtin -> [Expr] -> Maybe (m (Maybe FQPred))
constArithR tr b args = constArithTerm (tr . original) (builtinSpelling b) (map fst marked)
  where
    marked = [ (maybe (EVar ("arg$" <> T.pack (show i))) (ELit . LitInt) (groundIntR a), a)
             | (i, a) <- zip [0 :: Int ..] args ]
    original x = fromMaybe x (lookup x marked)

-- | 'analyzeRespFacts' with its facts resolved: a fact's predicate is over its
-- one binder.
respPlanR :: AliasMap -> [Statement] -> RespFactPlan
respPlanR aliases stmts =
  plan { rpRefEnvs  = Map.map (map (fmap resolveRef)) (rpRefEnvs plan)
       , rpPremises = [ ps { psFact = resolveFact (psFact ps) } | ps <- rpPremises plan ] }
  where
    plan = respFactPlanOrEmpty (analyzeRespFacts (Map.map legacyTy aliases) (legacyProgram stmts))
    resolveFact f = f { rfPredicate = snd (resolveRef (rfBinder f, rfPredicate f)) }

-- ---------------------------------------------------------------------------
-- NAME-RESOLVE-1 A2: the module boundary
-- ---------------------------------------------------------------------------

-- | A signature as a statement, so its contract and types are walked with the
-- parameters (and @result@) in scope.
viaSig :: ([Statement] -> [Statement]) -> ([(Name, Type)], Contract, Maybe Type)
       -> ([(Name, Type)], Contract, Maybe Type)
viaSig f sig@(ps, c, mr) = case f [SDefInvariant "" ps mr c (ELit LitUnit)] of
  [SDefInvariant _ ps' mr' c' _] -> (ps', c', mr')
  _                              -> sig

resolveSig, legacySig :: ([(Name, Type)], Contract, Maybe Type) -> ([(Name, Type)], Contract, Maybe Type)
resolveSig = viaSig (unResolved . resolveProgram)
legacySig  = viaSig legacyProgram

resolveContractFor :: [(Name, Type)] -> Contract -> Contract
resolveContractFor ps c = let (_, c', _) = resolveSig (ps, c, Nothing) in c'

legacyContract :: Contract -> Contract
legacyContract c = let (_, c', _) = legacySig ([], c, Nothing) in c'

-- | A contract as an export returns it: the parsers' form, without the tags
-- 'joinClauses' writes for the emitter's own walks.
readingForm :: Contract -> Contract
readingForm c = legacyContract c { contractPre  = plain <$> contractPre c
                                 , contractPost = plain <$> contractPost c }
  where plain = mapHeads (\f as -> EApp (fromMaybe f (T.stripPrefix boundHeadTag f)) as) . openIntHeads

-- | 'assertResolved' on both clauses; a post also binds @result@.
assertContract :: Text -> Set.Set Name -> Contract -> Contract
assertContract site scope c =
  c { contractPre  = assertResolved site scope <$> contractPre c
    , contractPost = assertResolved site (Set.insert "result" scope) <$> contractPost c }

readingEnv :: ContractEnv -> ContractEnv
readingEnv = Map.map (\sig -> let (ps, c, mr) = legacySig sig in (ps, readingForm c, mr))

-- | A type's predicates, as an alias declaration's.
resolveTy, legacyTy :: Type -> Type
resolveTy = viaAlias (unResolved . resolveProgram)
legacyTy  = viaAlias legacyProgram

viaAlias :: ([Statement] -> [Statement]) -> Type -> Type
viaAlias f t = case f [STypeDef "" t] of
  [STypeDef _ t'] -> t'
  _               -> t

resolveTypes :: Map Name Type -> Map Name Type
resolveTypes = Map.map resolveTy

-- | A refinement: a binder and its predicate.
resolveRef, legacyRef :: (Name, Expr) -> (Name, Expr)
resolveRef (x, p) = (x, resolveExprIn (Set.singleton x) p)
legacyRef  (x, p) = (x, legacyExpr p)

-- | Every field of the cache the emitter reads, resolved per module.
resolveCache :: ModuleCache -> ModuleCache
resolveCache = Map.map $ \m -> m
  { meStatements = unResolved (resolveProgram (meStatements m))
  , meAliasMap   = resolveTypes (meAliasMap m)
  , meRetTypes   = resolveTypes (meRetTypes m) }

legacyObl :: WDObl -> WDObl
legacyObl o = o { woOp = legacyExpr (woOp o) }

legacyVC :: BodyVC -> BodyVC
legacyVC vc = case vc of
  SimpleVC{}       -> vc
  BranchVC g b t e -> BranchVC g b (legacyVC t) (legacyVC e)
  CallVC{}         -> vc { cvArgExprs = map legacyExpr (cvArgExprs vc)
                         , cvContinuation = legacyVC (cvContinuation vc) }

exprToPred :: Expr -> Maybe FQPred
exprToPred = exprToPredR . resolveApplied

exprToPredWD :: [FQPred] -> Expr -> Maybe (FQPred, [WDObl])
exprToPredWD c = fmap (fmap (map legacyObl)) . exprToPredWDR c . resolveApplied

wdSiteText :: WDObl -> Text
wdSiteText o = wdSiteTextR o { woOp = resolveApplied (woOp o) }

assumedPostWD :: Bool -> Expr -> Maybe FQPred
assumedPostWD proved = assumedPostWDR proved . resolveApplied

measureToPred :: Expr -> Maybe FQPred
measureToPred = measureToPredR . resolveApplied

sigmaAutoPred :: Expr -> Maybe FQPred
sigmaAutoPred = sigmaAutoPredR . resolveApplied

exprHasVarProduct :: Expr -> Bool
exprHasVarProduct = exprHasVarProductR . resolveApplied

exprHasVarDiv :: Expr -> Bool
exprHasVarDiv = exprHasVarDivR . resolveApplied

bitExact :: Name -> [Expr] -> Maybe BitExact
bitExact op args = legacyForm <$> bitExactR op (map resolveApplied args)
  where legacyForm f = case f of
          BitShl e n  -> BitShl (legacyExpr e) n
          BitShr e n  -> BitShr (legacyExpr e) n
          BitMask e n -> BitMask (legacyExpr e) n

exprMentionsArrOp :: Expr -> Bool
exprMentionsArrOp = exprMentionsArrOpR . resolveApplied

contractMentionsArrOp :: Contract -> Bool
contractMentionsArrOp c =
  any exprMentionsArrOp (catMaybes [contractPre c, contractPost c])

contractArrGuardsBlock :: AliasMap -> [(Name, Type)] -> Maybe Type -> Contract -> Bool
contractArrGuardsBlock am params mRet = contractArrGuardsBlockR am params mRet . resolveContractFor params

contractSigGuardsBlock :: AliasMap -> [(Name, Type)] -> Maybe Type -> Contract -> Bool
contractSigGuardsBlock am params mRet = contractSigGuardsBlockR am params mRet . resolveContractFor params

boolMapClauseUnsafe :: AliasMap -> [(Name, Type)] -> Maybe Type -> Maybe Expr -> Bool
boolMapClauseUnsafe am params mRet =
  boolMapClauseUnsafeR am params mRet . fmap (resolveExprIn (Set.fromList ("result" : map fst params)))

refusedConstructs :: Expr -> [Text]
refusedConstructs = refusedConstructsR . resolveApplied

extractQualifiers :: Map Text FQSort -> Text -> Name -> Expr -> [FQQualifier]
extractQualifiers sortMap clause fnName = extractQualifiersR sortMap clause fnName . resolveApplied

bodyRefusalLabels :: AliasMap -> [(Name, Type)] -> Set.Set Name -> Expr -> [Text]
bodyRefusalLabels aliases params callees =
  bodyRefusalLabelsR aliases params callees
    . resolveExprIn (Set.fromList (map fst params) `Set.union` callees)

aNormalizeBody :: Set.Set Name -> Expr -> State Int Expr
aNormalizeBody calls = fmap legacyExpr . aNormalizeBodyR calls . resolveApplied

isPureIfArm :: Set.Set Name -> Expr -> Bool
isPureIfArm calls = isPureIfArmR calls . resolveApplied

measureArgVars :: Expr -> Set.Set Name
measureArgVars = measureArgVarsR . resolveApplied

markIntBuiltins :: Set.Set Name -> Expr -> Expr
markIntBuiltins declared = legacyExpr . markIntBuiltinsR declared . resolveApplied

bodyHasOverflowArith :: Expr -> Bool
bodyHasOverflowArith = bodyHasOverflowArithR . resolveApplied

payloadRefinement :: AliasMap -> Type -> Maybe (Name, Expr)
payloadRefinement am t = legacyRef <$> payloadRefinementR (resolveTypes am) (resolveTy t)

paramRefinementPieces :: AliasMap -> [(Name, Type)] -> [(Set.Set Name, Expr)]
paramRefinementPieces am params = map (fmap legacyExpr) (paramRefinementPiecesR am params)

-- | Fold param refinements into a contract's precondition (for reading).
augmentContractPre :: AliasMap -> [(Name, Type)] -> Contract -> Contract
augmentContractPre am params = readingForm . augmentContractPreR am params

-- | Fold the return refinement into a contract's postcondition (DEF-RET Unit
-- 2; for reading).
augmentContractPost :: AliasMap -> Maybe Type -> Contract -> Contract
augmentContractPost am mRet = readingForm . augmentContractPostR Set.empty am mRet

buildContractEnvWith :: AliasMap -> [Statement] -> ContractEnv
buildContractEnvWith am = readingEnv . buildContractEnvWithR (resolveTypes am) . unResolved . resolveProgram

seedImportedContracts :: AliasMap -> ModuleCache -> ContractEnv
seedImportedContracts am = readingEnv . seedImportedContractsR (resolveTypes am) . resolveCache

cacheAwareContractEnv :: AliasMap -> [Statement] -> ModuleCache -> ContractEnv
cacheAwareContractEnv am stmts cache =
  readingEnv (cacheAwareContractEnvR (resolveTypes am) (unResolved (resolveProgram stmts)) (resolveCache cache))

-- | The clauses keep the tags of 'joinClauses': the evidence key is taken over
-- what the emitter reads.
buildKeyEnv :: ModuleCache -> Map Name Type -> [Statement] -> KeyEnv
buildKeyEnv cache retTypes stmts =
  ke { keAliases        = Map.map legacyTy (keAliases ke)
     , keCenv           = Map.map legacySig (keCenv ke)
     , keMeasureMap     = Map.map (fmap (map legacyExpr)) (keMeasureMap ke)
     , keCalleeMeasures = Map.map (fmap (map legacyExpr)) (keCalleeMeasures ke)
     , keRespRefs       = Map.map (Map.map legacyRef) (keRespRefs ke) }
  where ke = buildKeyEnvR (resolveCache cache) (resolveTypes retTypes) (unResolved (resolveProgram stmts))

-- ---------------------------------------------------------------------------
-- Compositional verification helpers (v0.9.0 COMP-1)
-- ---------------------------------------------------------------------------

-- MINMAX-FRAG-1: the prefix of the internal name a reflected builtin call
-- takes ('intBuiltinTag'). GENERIC-COMPARE-1: it moved to LLMLL.GuardClassifier, so the
-- guard channel matches the same tag the body channel writes.

-- | MINMAX-FRAG-1: rename each application of `min`, `max` or `abs` to its
-- 'intBuiltinTag' name when the name means the builtin. It does not when the
-- function binds it anywhere (a parameter, a `let`, `match`, lambda or `do`
-- binder) or a top-level function of the program or its imports has it (the
-- first argument carries both). The test is whole-body rather than
-- scope-exact: a binder anywhere keeps every occurrence on the old path, which
-- falls back, so a scoping mistake can only cost a proof.
markIntBuiltinsR :: Set.Set Name -> Expr -> Expr
markIntBuiltinsR declared body = go body
  where
    shadowed = declared `Set.union` exprBinders body
    go e = case e of
      BNamed f as | f `elem` intBuiltinNames, f `Set.notMember` shadowed
                         -> EApp (intBuiltinTag <> f) (map go as)
      -- GENERIC-COMPARE-1: the compare%<shape> names are written only by
      -- the specialization pass, and `%` cannot appear in a user name, so no
      -- binder can shadow them.
      EApp f as | isReflectedCompare f -> EApp (intBuiltinTag <> f) (map go as)
      EApp f as          -> EApp f (map go as)
      EPrim p s as       -> EPrim p s (map go as)
      ELet bs b          -> ELet [ (p, t, go x) | (p, t, x) <- bs ] (go b)
      EIf c t f          -> EIf (go c) (go t) (go f)
      EMatch sc arms     -> EMatch (go sc) [ (p, go x) | (p, x) <- arms ]
      EPair a b          -> EPair (go a) (go b)
      EAwait x           -> EAwait (go x)
      ELambda ps x       -> ELambda ps (go x)
      EDo steps          -> EDo [ st { dsExpr = go (dsExpr st) } | st <- steps ]
      _                  -> e

-- | MINMAX-FRAG-1 residue: 'markIntBuiltins' over both clauses of a contract.
-- Each clause is its own scope, so each is tested against its own binders.
markContractIntBuiltins :: Set.Set Name -> Contract -> Contract
markContractIntBuiltins declared c =
  c { contractPre  = clause <$> contractPre c
    , contractPost = clause <$> contractPost c }
  where clause = markIntBuiltinsR declared . markShadowedDiv declared

-- | DIV-VAR-1: the prefix of a clause call that is not the builtin division,
-- because the function declares its name. The clause walk ('exprToPredWD') has
-- no scope, so the renamed call refuses there, with the label it had.
shadowedDivTag :: Text
shadowedDivTag = "shadowed-div%"

-- | DIV-VAR-1: rename each two-argument `mod` to its 'shadowedDivTag' name
-- when a declared name shadows `mod`. Read as the builtin, it would prove a
-- claim about the function value. The divisor does not matter: a ground
-- divisor read as the builtin was a false proof too (SHADOW-MOD-1, v0.42.0:
-- @(post (>= (mod x 2) 0))@ over a parameter @mod@ verified).
markShadowedDiv :: Set.Set Name -> Expr -> Expr
markShadowedDiv declared
  | Set.null (Set.intersection exactDivBuiltins declared) = id
  | otherwise = go
  where
    shadow f as = f `Set.member` declared && f `Set.member` exactDivBuiltins && length as == 2
    go e = case e of
      EApp f as | shadow f as -> EApp (shadowedDivTag <> f) (map go as)
                | otherwise   -> EApp f (map go as)
      EPrim pOp pSrc as                -> EPrim pOp pSrc (map go as)
      EIf c t f               -> EIf (go c) (go t) (go f)
      ELet bs b               -> ELet [ (p, t, go x) | (p, t, x) <- bs ] (go b)
      EMatch s arms           -> EMatch (go s) [ (p, go x) | (p, x) <- arms ]
      EPair a b               -> EPair (go a) (go b)
      _                       -> e

-- | MAP-IF-1 (AoC B4, D9 (a); review S1): mark each TAIL occurrence of a name
-- in @arrNames@ (the split map parameters) as @EVar (v <> "$tail")@. Tail
-- positions are the body itself, both arms of a tail `if` (never its guard),
-- the body of a tail `let` (never a right side) and each arm of a tail
-- `match` (never the scrutinee). Nothing else is visited: no call argument,
-- operator operand or lambda body. A name a `let` or `match` pattern binds is
-- shadowed below that binder and is never marked. `$` cannot occur in a
-- source name, so the marker cannot collide. Only the marked name takes the
-- split-map leaf case of 'bodyToPredM' 'EVar'; every other occurrence of the
-- parameter is translated as before. Applied only to the 'bodyToPredFromRSC'
-- input, never to 'bodyRefusalLabels' or 'mapRetChain'.
markTailArrLeaves :: Set.Set Name -> Expr -> Expr
markTailArrLeaves arrNames = go arrNames
  where
    go live e
      | Set.null live = e
      | otherwise = case e of
          EVar v | v `Set.member` live -> EVar (v <> "$tail")
          EIf c t f      -> EIf c (go live t) (go live f)
          ELet bs b      -> ELet bs (go (live `Set.difference` Set.unions [ patNames p | (p, _, _) <- bs ]) b)
          EMatch sc arms -> EMatch sc [ (p, go (live `Set.difference` patNames p) x) | (p, x) <- arms ]
          _              -> e
    patNames (PVar x)            = Set.singleton x
    patNames (PConstructor _ ps) = Set.unions (map patNames ps)
    patNames _                   = Set.empty

-- | MINMAX-FRAG-1: every name an expression binds, at any depth.
exprBinders :: Expr -> Set.Set Name
exprBinders e = case e of
  ELet bs b      -> Set.unions (exprBinders b : [ patNames p `Set.union` exprBinders x | (p, _, x) <- bs ])
  EMatch sc arms -> Set.unions (exprBinders sc : [ patNames p `Set.union` exprBinders x | (p, x) <- arms ])
  ELambda ps x   -> Set.fromList (map fst ps) `Set.union` exprBinders x
  EDo steps      -> Set.unions [ maybe Set.empty Set.singleton (dsName st) `Set.union` exprBinders (dsExpr st) | st <- steps ]
  EApp _ as      -> Set.unions (map exprBinders as)
  EPrim _ _ as       -> Set.unions (map exprBinders as)
  EIf c t f      -> Set.unions (map exprBinders [c, t, f])
  EPair a b      -> exprBinders a `Set.union` exprBinders b
  EAwait x       -> exprBinders x
  _              -> Set.empty
  where
    patNames (PVar x)            = Set.singleton x
    patNames (PConstructor _ ps) = Set.unions (map patNames ps)
    patNames _                   = Set.empty

-- | UPPER-BINDER-VERIFY-1 (D8; operator amendment S2): the one scoped pre-pass
-- that decides which names are constructors. A reference @EVar c@ whose name
-- is a constructor (@ctors@, the alias map's constructor names) and is not
-- bound in scope becomes @EApp c []@, which the printers already print as
-- the constructor symbol @ctor_c@, so the @.fq@ is byte-identical wherever no
-- binder takes a constructor's name. Every 'EVar' left is a variable, and
-- 'exprToPredWD' and 'bodyToPredM' print it as one. Before this, both
-- printers read every uppercase 'EVar' as a constructor: a parameter @L@
-- printed as the global constant @ctor_l@, a call site's substitution missed
-- it, and the caller's own pre "proved" the callee's (a false SAFE).
--
-- @bound@ is the owning function's parameters where a contract, measure or
-- refinement enters translation (the callee's parameters at a call site, the
-- refinement binder for a refinement), and the walk adds every @let@,
-- @match@, lambda and @do@ binder it passes. An uppercase APPLICATION head
-- that is bound in scope is a function value, not a constructor; it is
-- renamed with 'boundHeadTag', so the constructor clause no longer reads it
-- and the clause refuses as a call through a variable does.
--
-- B5-ADV-RESIDUE-1 item 4 (clause twin, plan D6 b): in a clause EVERY bound
-- application head is renamed, lowercase too. A parameter
-- @bytes-length: (fn [bytes] -> int)@ applied in a post is a call through a
-- variable, not the builtin of that name, so the clause refuses
-- (@app:bytes-length@, 'constructLabel') as @(f b)@ does, instead of being
-- translated as the builtin's reflection.
markCtorRefs :: Set.Set Name -> Set.Set Name -> Expr -> Expr
markCtorRefs ctors bound = markCtorRefsIn True ctors bound bound

-- | 'markCtorRefs' for a function body: the parameters are variables, but a
-- parameter applied as a head keeps its name, because a function-typed
-- parameter is a callee there ('fnParamCallees', FN-PARAM-UF-1). Local
-- binders applied as heads are renamed as in a clause.
--
-- aoc-sound1 step 8 (F1, B5-ADV-RESIDUE-1 item 4, local-binder twin): EVERY
-- application head bound by a @let@, @match@ payload, lambda or @do@ binder is
-- renamed, lowercase too (@tagAll@ True). A local @string-length@ of function
-- type is a call through a variable, not the builtin of that spelling (nor a
-- global function of that spelling), so its reflection is never assumed and
-- the ABSTRACTION name tests never read it as the builtin. Parameters are not
-- in @heads@ (the last argument is empty), so a function-typed parameter keeps
-- its name and stays an uninterpreted callee ('fnParamCallees', step 4).
--
-- NAME-RESOLVE-1 A2: a parameter spelled like a builtin operator (@not@,
-- @and@, @mod@, ...) needs no exception any more. An application of it is an
-- 'EApp', which only the callee arm of 'bodyToPredM' reads; the operator is a
-- builtin node, which no binder captures.
markBodyCtorRefs :: Set.Set Name -> Set.Set Name -> Expr -> Expr
markBodyCtorRefs ctors params =
  markCtorRefsIn True ctors params Set.empty

-- | UPPER-BINDER-VERIFY-1: the prefix of an uppercase application head that
-- names a binder in scope. `%` cannot appear in a user name.
boundHeadTag :: Text
boundHeadTag = "bound-head%"

-- | The walk behind 'markCtorRefs' and 'markBodyCtorRefs'. @tagAll@: rename
-- every bound application head, not only an uppercase one. Both callers pass
-- True since aoc-sound1 step 8 (F1); False keeps the uppercase-only rule.
markCtorRefsIn :: Bool -> Set.Set Name -> Set.Set Name -> Set.Set Name -> Expr -> Expr
markCtorRefsIn tagAll ctors = go
  where
    go bound heads e = case e of
      EVar v | isCtorRef ctors bound v -> EApp v []
      EApp f as      -> EApp (headOf heads f) (map (go bound heads) as)
      EPrim p s as   -> EPrim p s (map (go bound heads) as)
      EPair a b      -> EPair (go bound heads a) (go bound heads b)
      EAwait a       -> EAwait (go bound heads a)
      EIf c t f      -> EIf (go bound heads c) (go bound heads t) (go bound heads f)
      ELambda ps b   -> let ns = Set.fromList (map fst ps)
                        in ELambda ps (go (Set.union ns bound) (Set.union ns heads) b)
      -- Sequential: a binding's right-hand side sees the binders before it.
      ELet bs b      ->
        let step (bd, hd, acc) (p, mt, rhs) =
              let ns = patNameSet p
              in (Set.union ns bd, Set.union ns hd, (p, mt, go bd hd rhs) : acc)
            (bd', hd', rbs) = foldl' step (bound, heads, []) bs
        in ELet (reverse rbs) (go bd' hd' b)
      EMatch s arms  -> EMatch (go bound heads s)
                          [ (p, go (Set.union ns bound) (Set.union ns heads) x)
                          | (p, x) <- arms, let ns = patNameSet p ]
      EDo steps      ->
        let step (bd, hd, acc) st =
              let st' = st { dsExpr = go bd hd (dsExpr st) }
                  ns  = maybe Set.empty Set.singleton (dsName st)
              in (Set.union ns bd, Set.union ns hd, st' : acc)
            (_, _, rsteps) = foldl' step (bound, heads, []) steps
        in EDo (reverse rsteps)
      _              -> e
    headOf heads f
      | f `Set.member` heads, tagAll || isUpperCtorHead f = boundHeadTag <> f
      | otherwise                                         = f
    patNameSet (PVar x)            = Set.singleton x
    patNameSet (PConstructor _ ps) = Set.unions (map patNameSet ps)
    patNameSet _                   = Set.empty

-- | XMOD-CTOR-POST-1 (AoC B2b, D5): the qualified spelling @m.C@ of each
-- constructor @C@ of a sum declared in a cached module @m@ (its own
-- 'meStatements'), mapped to @C@. A qualified name that is not a constructor
-- of that module is not a key, so it is never rewritten.
qualCtorMap :: ModuleCache -> Map Name Name
qualCtorMap cache = Map.fromList
  [ (T.intercalate "." (mePath m) <> "." <> c, c)
  | m <- Map.elems cache
  , STypeDef _ (TSumType cs) <- meStatements m
  , (c, _) <- cs ]

-- | XMOD-CTOR-POST-1 (D5): a qualified constructor value @m.C@ (an 'EVar' or
-- an 'EApp' head) of an imported sum becomes @C@, so the later passes
-- ('desugarCtorValues', 'markCtorRefs') read it as the bare constructor the
-- importer's @.fq@ declares (step 3). @qmap@ is 'qualCtorMap'. @bound@ is the
-- owning function's parameters; the walk adds every @let@, @match@, lambda
-- and @do@ binder it passes, and a qualified name whose bare @C@ is bound in
-- scope is left as is (fail-safe, as before). Patterns are not rewritten
-- (QUAL-CTOR-PAT-1).
resolveQualCtors :: Map Name Name -> Set.Set Name -> Expr -> Expr
resolveQualCtors qmap
  | Map.null qmap = \_ e -> e
  | otherwise     = go
  where
    res bound q = case Map.lookup q qmap of
      Just c | c `Set.notMember` bound -> c
      _                                -> q
    go bound e = case e of
      EVar v         -> EVar (res bound v)
      EApp f as      -> EApp (res bound f) (map (go bound) as)
      EPrim pOp pSrc as       -> EPrim pOp pSrc (map (go bound) as)
      EPair a b      -> EPair (go bound a) (go bound b)
      EAwait a       -> EAwait (go bound a)
      EIf c t f      -> EIf (go bound c) (go bound t) (go bound f)
      ELambda ps b   -> ELambda ps (go (Set.union (Set.fromList (map fst ps)) bound) b)
      -- Sequential: a binding's right-hand side sees the binders before it.
      ELet bs b      ->
        let step (bd, acc) (p, mt, rhs) = (Set.union (patNames p) bd, (p, mt, go bd rhs) : acc)
            (bd', rbs) = foldl' step (bound, []) bs
        in ELet (reverse rbs) (go bd' b)
      EMatch s arms  -> EMatch (go bound s)
                          [ (p, go (Set.union (patNames p) bound) x) | (p, x) <- arms ]
      EDo steps      ->
        let step (bd, acc) st =
              ( maybe bd (`Set.insert` bd) (dsName st)
              , st { dsExpr = go bd (dsExpr st) } : acc )
            (_, rsteps) = foldl' step (bound, []) steps
        in EDo (reverse rsteps)
      _              -> e
    patNames (PVar x)            = Set.singleton x
    patNames (PConstructor _ ps) = Set.unions (map patNames ps)
    patNames _                   = Set.empty

-- | 'resolveQualCtors' over a definition's contract and body, with its
-- parameters bound. Measures and every other statement are unchanged.
resolveQualStmt :: Map Name Name -> Statement -> Statement
resolveQualStmt qmap st
  | Map.null qmap = st
  | otherwise = case st of
      SDefLogic n ps r c b      -> SDefLogic n ps r (rc ps c) (rb ps b)
      SLetrec n ps r c d b      -> SLetrec n ps r (rc ps c) d b
      SDef n ps r c b           -> SDef n ps r (rc ps c) (rb ps b)
      SDefShell n ps r c b d tp -> SDefShell n ps r (rc ps c) (rb ps b) d tp
      SDefInvariant n ps r c b  -> SDefInvariant n ps r (rc ps c) (rb ps b)
      _                         -> st
  where
    bnd ps = Set.fromList (map fst ps)
    rb ps = resolveQualCtors qmap (bnd ps)
    rc ps c = c { contractPre  = rb ps <$> contractPre c
                , contractPost = rb ps <$> contractPost c }

-- | 'markCtorRefs' over both clauses of a contract, with @bound@ the owning
-- function's parameters.
markContractCtorRefs :: Set.Set Name -> Set.Set Name -> Contract -> Contract
markContractCtorRefs ctors bound c =
  c { contractPre  = markCtorRefs ctors bound <$> contractPre c
    , contractPost = markCtorRefs ctors bound <$> contractPost c }

-- | MINMAX-FRAG-1: the `if` definition of an int builtin over translated operands.
-- MINMAX-GUARD-1: the min/max/abs terms live in LLMLL.GuardClassifier
-- ('reflectMinMaxAbs'), which the guard channel also reads.
reflectIntBuiltin :: Name -> [FQPred] -> Maybe FQPred
reflectIntBuiltin b ps
  | Just t <- reflectMinMaxAbs b ps = Just t
-- GENERIC-COMPARE-1: `compare` at int and at bool, after specialization. The
-- terms live in LLMLL.GuardClassifier.reflectCompare, which the guard channel
-- also reads, so the body and guard unfoldings cannot drift.
reflectIntBuiltin b ps
  | isReflectedCompare b = reflectCompare b ps
reflectIntBuiltin _ _          = Nothing

-- ---------------------------------------------------------------------------
-- MUL-VAR-1: the product pass
-- ---------------------------------------------------------------------------

-- | What the product pass did to the file (design "Normal form", "Fact set",
-- "Printing" and "The mark").
data ProductPass = ProductPass
  { ppConstraints :: [FQConstraint]
    -- ^ every constraint in its first order: rewritten, or as it came (no
    -- product, or refused), with a constraint whose goal reduced to @true@
    -- removed (its clause is proved by the normal form)
  , ppBinds       :: [FQBind]
    -- ^ the binders the pass added: a @true@ copy of each environment binder
    -- whose refinement moved into an @lhs@, and the @mul##k@ binders
  , ppRefused     :: [(FQConstraint, PNF.Refusal)]
    -- ^ constraints with an origin that a limit refused, as they came
  , ppOrphans     :: [(FQConstraintId, PNF.Refusal)]
    -- ^ refused constraints with no origin. Each is replaced by @true@ ⟹
    -- @false@, so the solver answers UNSAFE on it and nothing is proved
  , ppMonoTable   :: Map FQConstraintId (Map Text PNF.Mono)
  , ppBaseLhs     :: Map FQConstraintId FQPred
  , ppFactFns     :: [Text]
    -- ^ the function tag of each rewritten constraint that received a fact
    -- of a product family
  , ppDivFactFns  :: [Text]
    -- ^ DIV-VAR-1: the function tag of each rewritten constraint that received
    -- a fact of the families D0, G and D4
  , ppPairs       :: Map FQConstraintId Int
    -- ^ the pair count of each rewritten constraint over the pair limit
    -- ('PNF.maxPairs'), whose F4, F5 and F10 facts were omitted
  , ppRefuteOnly  :: [FQConstraintId]
    -- ^ DIV-WD-REFUTE-LOST-1: each refused call-pre constraint that kept a
    -- refute-only copy. The copy is in 'ppConstraints' under the same id, its
    -- goal cut to the conjunct prefix before the first conjunct with a
    -- product or a refused division; the original is in 'ppRefused'. The run
    -- time evaluates the callee pre's @and@ left to right, so a false prefix
    -- conjunct stops the call before the division runs: an UNSAFE answer on
    -- the copy is a refutation. A SAFE answer proves nothing.
  }

-- | One constraint, rewritten.
data ProductRewrite = ProductRewrite
  { rwMoved :: [FQBindId]          -- ^ environment binders whose refinement moved into the lhs
  , rwNames :: [(Text, PNF.Mono)]
    -- ^ each monomial symbol in symbol order, then each division symbol with
    -- its one-atom monomial (DIV-VAR-1)
  , rwLhs   :: FQPred              -- ^ the lhs with the product facts
  , rwBase  :: FQPred              -- ^ the lhs without them
  , rwRhs   :: FQPred
  , rwFacts :: Int
  , rwDivFacts :: Int              -- ^ DIV-VAR-1: the facts of D0, G and D4 among them
  , rwCappedPairs :: Maybe Int
    -- ^ the pair count, when it is over the pair limit
  }

-- | MUL-VAR-1: rewrite each constraint that holds a product of two
-- non-constant terms, or (DIV-VAR-1) a division by a divisor that is not
-- ground, in an environment refinement, its @lhs@ or its @rhs@.
--
-- * Each predicate that holds a product is printed in normal form: each
--   relation as @positive terms op negated negative terms@, sums flat, each
--   monomial of degree 2 or more as one symbol @mul##k@. A predicate with no
--   product is kept as it came.
-- * An environment refinement that holds a product moves into the @lhs@ (with
--   the binder's own name for its bound variable), and the constraint's
--   environment gets a @true@ copy of that binder. A binder is shared by many
--   constraints, and each constraint numbers its monomials itself.
-- * The fact set ('PF.productFacts') is appended to the @lhs@, sorted by its
--   printed text. Each @mul##k@ gets a binder with refinement @true@; @k@
--   follows the sorted order of every monomial of degree 2 or more in the
--   constraint and its facts. A monomial that occurs only inside a division
--   prints nowhere, so it gets no symbol.
-- * DIV-VAR-1: each division pair @(e, d)@ prints as @div##k@ and @mod##k@,
--   @k@ the pair's index in the sorted pair set, each a binder at @true@. No
--   @e / d@ with a divisor that is not a literal reaches the solver.
-- * A goal that reduces to @true@ removes the constraint; a conjunct of the
--   goal that reduces to @true@ is dropped; a goal that reduces to @false@ is
--   sent as @false@.
-- * A refusal (a limit of "Limits") leaves the constraint as it came and
--   reports it, so the caller routes its function to the fallback channel.
--
-- DIV-WD-REFUTE-LOST-1: a refused constraint in the first set (the call-pre
-- constraints) whose goal has a non-empty conjunct prefix before its first
-- conjunct with a product or a refused division ('refutePrefix') keeps a
-- refute-only copy with that prefix as its goal, when the pass accepts the
-- copy. The copy goes through the pass under the same id in place of the
-- original, and its id is in 'ppRefuteOnly'. The original is reported in
-- 'ppRefused', so its function is still routed.
productPass :: Set.Set FQConstraintId -> Set.Set FQConstraintId -> Map FQBindId FQBind -> FQBindId -> [FQConstraint] -> ProductPass
productPass callPres withOrigin bmap next0 cs0 = go next0 Map.empty cs0 (ProductPass [] [] [] [] Map.empty Map.empty [] [] Map.empty [])
  where
    -- the copy is kept only when the pass takes it: a refusal in its
    -- hypotheses refuses it too, so no dropped hypothesis can refute; a goal
    -- the normal form proved has nothing left to refute
    acceptable Nothing                = True
    acceptable (Just (Right (Just _))) = True
    acceptable _                      = False
    go _ _ [] acc = acc
      { ppConstraints = reverse (ppConstraints acc)
      , ppBinds       = reverse (ppBinds acc)
      , ppRefused     = reverse (ppRefused acc)
      , ppOrphans     = reverse (ppOrphans acc)
      , ppFactFns     = reverse (ppFactFns acc)
      , ppDivFactFns  = reverse (ppDivFactFns acc)
      , ppRefuteOnly  = reverse (ppRefuteOnly acc) }
    go next copies (c : rest) acc = case productRewrite bmap c of
      Nothing -> go next copies rest acc { ppConstraints = c : ppConstraints acc }
      Just (Left r)
        | conId c `Set.member` withOrigin
        , conId c `Set.member` callPres
        , Just c' <- refutePrefix c
        , acceptable (productRewrite bmap c') ->
            go next copies (c' : rest) acc { ppRefused = (c, r) : ppRefused acc
                                           , ppRefuteOnly = conId c : ppRefuteOnly acc }
        | conId c `Set.member` withOrigin ->
            go next copies rest acc { ppConstraints = c : ppConstraints acc
                                    , ppRefused = (c, r) : ppRefused acc }
        | otherwise ->
            let c' = c { conLhs = (conLhs c) { reftPred = FQTrue }
                       , conRhs = (conRhs c) { reftPred = FQFalse } }
            in go next copies rest acc { ppConstraints = c' : ppConstraints acc
                                       , ppOrphans = (conId c, r) : ppOrphans acc }
      Just (Right Nothing) -> go next copies rest acc
      Just (Right (Just rw)) ->
        let -- a true copy of each moved binder, once per binder
            (next1, copies1, copyBinds) = foldl' copyOf (next, copies, []) (rwMoved rw)
            copyOf (n, cm, bs) i
              | Map.member i cm = (n, cm, bs)
              | Just b <- Map.lookup i bmap =
                  (n + 1, Map.insert i n cm, FQBind n (bindName b) ((bindReft b) { reftPred = FQTrue }) : bs)
              | otherwise = (n, cm, bs)
            mulIds = [ next1 + k | k <- [0 .. length (rwNames rw) - 1] ]
            mulBinds = [ FQBind i nmk (FQReft "v" FQInt FQTrue) | (i, (nmk, _)) <- zip mulIds (rwNames rw) ]
            env' = [ if i `elem` rwMoved rw then Map.findWithDefault i i copies1 else i | i <- conEnv c ] ++ mulIds
            c' = c { conEnv = env'
                   , conLhs = (conLhs c) { reftPred = rwLhs rw }
                   , conRhs = (conRhs c) { reftPred = rwRhs rw } }
        in go (next1 + length mulIds) copies1 rest acc
             { ppConstraints = c' : ppConstraints acc
             , ppBinds = reverse mulBinds ++ copyBinds ++ ppBinds acc
             , ppMonoTable = Map.insert (conId c) (Map.fromList (rwNames rw)) (ppMonoTable acc)
             , ppBaseLhs = Map.insert (conId c) (rwBase rw) (ppBaseLhs acc)
             , ppFactFns = [ fnTagOf c | rwFacts rw > rwDivFacts rw ] ++ ppFactFns acc
             , ppDivFactFns = [ fnTagOf c | rwDivFacts rw > 0 ] ++ ppDivFactFns acc
             , ppPairs = maybe id (Map.insert (conId c)) (rwCappedPairs rw) (ppPairs acc) }

-- | MUL-VAR-1: the cause of a function withdrawn because a limit refused one
-- of its constraints, read as a refusal was read before products translated:
-- a refused @pre@ constraint is a pre outside the fragment, a refused
-- constraint whose goal holds the product is a post outside the fragment, a
-- refused constraint of a function whose pre holds a product and whose body
-- holds none is a pre outside the fragment (the pre rides in its @lhs@), and
-- any other is a body outside the fragment.
productRefusalCause :: Bool -> [(Text, PNF.Refusal, FQConstraint)] -> FallbackCause
productRefusalCause preOnly rs
  | any (\(cl, _, _) -> cl `elem` ["pre", "wd-pre"]) rs = FallbackContractPre
  | any (\(_, _, c) -> nonLin (reftPred (conRhs c))) rs = FallbackContractPost
  -- finding 4: the product rides in the lhs from the pre, not the body
  | preOnly = FallbackContractPre
  | otherwise = FallbackBody
  where nonLin p = hasProduct p || hasVarDiv p

-- | DIV-WD-REFUTE-LOST-1 ("Prefix rule"): the constraint with its goal cut to
-- the conjuncts before the first one that holds a product or a refused
-- division, in source order (the goal's @and@ flattened left to right, as the
-- run time evaluates it). 'Nothing' when that prefix is empty. The
-- hypotheses are unchanged.
refutePrefix :: FQConstraint -> Maybe FQConstraint
refutePrefix c = case filter (not . trivial) (takeWhile linear (flat (reftPred (conRhs c)))) of
  [] -> Nothing
  ps -> Just c { conRhs = (conRhs c) { reftPred = conjoinAll ps } }
  where
    flat (FQAnd qs) = concatMap flat qs
    flat p          = [p]
    linear q = not (hasProduct q || hasVarDiv q)
    -- adversary ADV-2: a conjunct that is true on its face (@true@, a
    -- comparison of two ground terms that holds, or of a term with itself
    -- under @>=@, @<=@ or @=@) cannot be falsified, and liquid-fixpoint
    -- rejects a goal it simplifies to true ("RHS without single conjunct"),
    -- which stopped the whole file. Such a conjunct is dropped; a prefix of
    -- only such conjuncts keeps no copy.
    trivial q = trivTrue q == Just True
    trivTrue q = case q of
      FQTrue  -> Just True
      FQFalse -> Just False
      FQBinPred op l r
        | l == r, op `elem` [FQGe, FQLe, FQEq] -> Just True
        | PNF.isGroundSyntax l, PNF.isGroundSyntax r
        , Just a <- PNF.groundValue l, Just b <- PNF.groundValue r -> cmp op a b
      FQAnd qs -> and <$> mapM trivTrue qs
      FQOr qs
        | any ((== Just True) . trivTrue) qs -> Just True
        | otherwise -> or <$> mapM trivTrue qs
      FQNot p  -> not <$> trivTrue p
      FQImplies a b
        | trivTrue b == Just True -> Just True
        | otherwise -> (\x y -> not x || y) <$> trivTrue a <*> trivTrue b
      _ -> Nothing
    cmp op a b = case op of
      FQGe  -> Just (a >= b)
      FQGt  -> Just (a > b)
      FQLe  -> Just (a <= b)
      FQLt  -> Just (a < b)
      FQEq  -> Just (a == b)
      FQNeq -> Just (a /= b)
      _     -> Nothing

-- | DIV-WD-REFUTE-LOST-1: the first constant divisor below 1 in a
-- constraint's goal, then its @lhs@, in source order. The product pass
-- refuses such a division ('hasVarDiv'), and the fallback text names it.
firstGroundDivisorBelow1 :: FQConstraint -> Maybe Integer
firstGroundDivisorBelow1 c = listToMaybe (concatMap divs [reftPred (conRhs c), reftPred (conLhs c)])
  where
    divs p = case p of
      FQBinArith op l r
        | op `elem` [FQDiv, FQMod], PNF.isGroundSyntax r
        , Just k <- PNF.groundValue r, k < 1 -> k : divs l ++ divs r
      FQBinArith _ l r  -> divs l ++ divs r
      FQBinPred _ l r   -> divs l ++ divs r
      FQAnd ps          -> concatMap divs ps
      FQOr ps           -> concatMap divs ps
      FQNot q           -> divs q
      FQApp _ as        -> concatMap divs as
      FQKVar _ as       -> concatMap divs as
      FQIte a b d       -> concatMap divs [a, b, d]
      FQImplies a b     -> divs a ++ divs b
      _                 -> []

-- | One constraint through the product pass. 'Nothing': it holds no product
-- and no division by a divisor that is not ground.
-- @Right Nothing@: its goal reduced to @true@.
productRewrite :: Map FQBindId FQBind -> FQConstraint -> Maybe (Either PNF.Refusal (Maybe ProductRewrite))
productRewrite bmap c
  | not anyProd = Nothing
  | otherwise = Just $ do
      fr <- PF.productFacts hyps goal
      (_, polys1) <- nfAll (const Nothing)
      let monos = Set.filter ((>= 2) . PNF.monoDegree) (PNF.monosPrinted polys1)
                    `Set.union` PF.factMonos (PF.frFacts fr)
          mulNames = PF.monoNames monos
          divNames = PF.divAtomNames (PF.frDivPairList fr)
          names = mulNames `Map.union` divNames
          nm m  = FQVar <$> Map.lookup m names
      ((lhs', moved', rhs'), _) <- nfAll nm
      let facts = PF.renderFacts names (PF.frFacts fr)
          base  = conjoinFlat (lhs' : moved')
          full  = conjoinFlat (lhs' : moved' ++ facts)
          goal' = simplifyGoal rhs'
      when (hasProduct full || hasProduct goal') $
        Left (PNF.Refusal "nonlinear:*" "a product the normal form did not print as a symbol")
      when (rawDiv full || rawDiv goal') $
        Left (PNF.Refusal "nonlinear:/" "a division the normal form did not print as a symbol")
      pure $ if goal' == FQTrue then Nothing else Just ProductRewrite
        { rwMoved = map bindId prodEnv
        , rwNames = [ (t, m) | ns <- [mulNames, divNames], (m, t) <- Map.toList ns ]
        , rwLhs   = full
        , rwBase  = base
        , rwRhs   = goal'
        , rwFacts = length facts
        , rwDivFacts = PF.frDivFacts fr
        , rwCappedPairs = if PF.frCapped fr then Just (PF.frPairs fr) else Nothing }
  where
    envBs   = [ b | i <- conEnv c, Just b <- [Map.lookup i bmap] ]
    hypOf b = let r = bindReft b
              in if reftVar r == bindName b then reftPred r
                 else applySubst (Map.singleton (reftVar r) (FQVar (bindName b))) (reftPred r)
    nonLin p = hasProduct p || hasVarDiv p
    prodEnv = [ b | b <- envBs, nonLin (reftPred (bindReft b)) ]
    lhsP    = reftPred (conLhs c)
    goal    = reftPred (conRhs c)
    anyProd = not (null prodEnv) || nonLin lhsP || nonLin goal
    -- DIV-VAR-1: a division by anything but a positive literal
    rawDiv p = case p of
      FQBinArith op _ d | op `elem` [FQDiv, FQMod], not (posLit d) -> True
      FQBinArith _ a b  -> rawDiv a || rawDiv b
      FQBinPred _ a b   -> rawDiv a || rawDiv b
      FQAnd ps          -> any rawDiv ps
      FQOr ps           -> any rawDiv ps
      FQNot q           -> rawDiv q
      FQKVar _ as       -> any rawDiv as
      FQApp _ as        -> any rawDiv as
      FQIte a b d       -> any rawDiv [a, b, d]
      FQImplies a b     -> rawDiv a || rawDiv b
      _                 -> False
    posLit (FQLit k) = k > 0
    posLit _         = False
    hyps    = [ hypOf b | b <- envBs, reftPred (bindReft b) /= FQTrue ] ++ PF.flatConjuncts [lhsP]
    nfAll nm = do
      (l, a) <- nfPred nm lhsP
      ms     <- mapM (nfPred nm . hypOf) prodEnv
      (r, b) <- nfPred nm goal
      pure ((l, map fst ms, r), a ++ concatMap snd ms ++ b)

-- | A flat conjunction, with @true@ conjuncts dropped.
conjoinFlat :: [FQPred] -> FQPred
conjoinFlat ps = case filter (/= FQTrue) (concatMap spl ps) of
  []  -> FQTrue
  [q] -> q
  qs  -> FQAnd qs
  where spl (FQAnd xs) = concatMap spl xs
        spl p          = [p]

-- | A goal after normal form (design "Normal form", 5 and 6): a conjunct that
-- reduced to @true@ is dropped, and one that reduced to @false@ makes the goal
-- @false@.
simplifyGoal :: FQPred -> FQPred
simplifyGoal p = case p of
  FQAnd _ -> let qs = filter (/= FQTrue) (spl p)
             in if FQFalse `elem` qs then FQFalse else conjoinFlat qs
  _       -> p
  where spl (FQAnd xs) = concatMap spl xs
        spl q          = [q]

-- | A predicate in normal form, with the polynomials it printed. A predicate
-- with no product and no division by a divisor that is not ground is returned
-- as it came.
nfPred :: (PNF.Mono -> Maybe FQPred) -> FQPred -> Either PNF.Refusal (FQPred, [PNF.Poly])
nfPred nm p
  | not (hasProduct p), not (hasVarDiv p) = Right (p, [])
  | otherwise = case p of
      FQBinPred op l r
        | Just o <- nfRelOp op, not (nfPredShaped l), not (nfPredShaped r) -> do
            lp <- PNF.toPoly l
            rp <- PNF.toPoly r
            let q = PNF.psub lp rp
            Right (PNF.relPred nm o q, [q])
        | otherwise -> do
            (a, x) <- side l
            (b, y) <- side r
            Right (FQBinPred op a b, x ++ y)
      FQAnd ps -> (\xs -> (FQAnd (map fst xs), concatMap snd xs)) <$> mapM (nfPred nm) ps
      FQOr ps  -> (\xs -> (FQOr (map fst xs), concatMap snd xs)) <$> mapM (nfPred nm) ps
      FQNot q  -> (\(a, x) -> (FQNot a, x)) <$> nfPred nm q
      FQImplies a b -> do
        (a', x) <- nfPred nm a
        (b', y) <- nfPred nm b
        Right (FQImplies a' b', x ++ y)
      FQApp f as -> (\xs -> (FQApp f (map fst xs), concatMap snd xs)) <$> mapM side as
      FQIte c a b -> do
        (c', x) <- nfPred nm c
        (a', y) <- side a
        (b', z) <- side b
        Right (FQIte c' a' b', x ++ y ++ z)
      FQKVar _ _ -> Left (PNF.Refusal "nonlinear:*" "a product inside a kvar argument")
      _ -> nfTerm nm p
  where
    side t | nfPredShaped t = nfPred nm t
           | otherwise      = nfTerm nm t

-- | An integer term in normal form.
nfTerm :: (PNF.Mono -> Maybe FQPred) -> FQPred -> Either PNF.Refusal (FQPred, [PNF.Poly])
nfTerm nm t
  | not (hasProduct t), not (hasVarDiv t) = Right (t, [])
  | otherwise = do
      q <- PNF.toPoly t
      Right (PNF.polyPred nm q, [q])

nfRelOp :: FQBinOp -> Maybe PNF.RelOp
nfRelOp = \case
  FQLt  -> Just PNF.RLt
  FQLe  -> Just PNF.RLe
  FQGt  -> Just PNF.RGt
  FQGe  -> Just PNF.RGe
  FQEq  -> Just PNF.REq
  FQNeq -> Just PNF.RNe
  _     -> Nothing

-- | A predicate-shaped term, as 'LLMLL.ProductNF' reads one.
nfPredShaped :: FQPred -> Bool
nfPredShaped = \case
  FQBinPred op _ _ -> isJust (nfRelOp op)
  FQNot _   -> True
  FQAnd _   -> True
  FQOr _    -> True
  FQTrue    -> True
  FQFalse   -> True
  FQImplies _ _ -> True
  _         -> False

-- | Capture-free predicate substitution.
-- Replaces free variables in a FQPred according to the substitution map.
-- Variables not in the map are left unchanged.
applySubst :: Map Name FQPred -> FQPred -> FQPred
applySubst subst (FQVar v) = Map.findWithDefault (FQVar v) v subst
applySubst subst (FQBinPred op l r) = FQBinPred op (applySubst subst l) (applySubst subst r)
applySubst subst (FQBinArith op l r) = FQBinArith op (applySubst subst l) (applySubst subst r)
applySubst subst (FQAnd ps) = FQAnd (map (applySubst subst) ps)
applySubst subst (FQOr ps) = FQOr (map (applySubst subst) ps)
applySubst subst (FQNot p) = FQNot (applySubst subst p)
applySubst subst (FQApp f args) = FQApp f (map (applySubst subst) args)  -- NIW: substitute measure args
applySubst subst (FQIte c a b) = FQIte (applySubst subst c) (applySubst subst a) (applySubst subst b)
applySubst subst (FQImplies a b) = FQImplies (applySubst subst a) (applySubst subst b)
applySubst _ p = p  -- FQLit, FQTrue, FQFalse unchanged

-- | Does the postcondition use constructor-dependent reasoning?
-- If the postcondition contains EMatch on "result", the EMatch encoding
-- cannot safely assume the same postcondition on both branches.
-- Full constructor-decomposed postconditions are deferred (COMP-0 §13).
-- Added to TCB (COMP-0 Rev 2, Issue 2).
isConstructorDependent :: Expr -> Bool
isConstructorDependent (EMatch (EVar "result") _) = True
isConstructorDependent (EMatch _ _)                = False
isConstructorDependent (EApp _ args) = any isConstructorDependent args
isConstructorDependent (EPrim _ (PrimSrc FormApp _) args) = any isConstructorDependent args
isConstructorDependent (ELet _ body) = isConstructorDependent body
isConstructorDependent (EIf _ t e)   = isConstructorDependent t || isConstructorDependent e
isConstructorDependent _             = False
