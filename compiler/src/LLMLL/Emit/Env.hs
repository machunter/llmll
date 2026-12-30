{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Env
-- Description : The emitter's argument records, and the types they hold.
--
-- EMITTER-STRUCTURE-1. 'LLMLL.FixpointEmit.emitFnConstraints' reads three
-- records: 'ProgEnv' (one per program), 'Sink' (where its output goes, one per
-- program) and 'FnInput' (one per function). Many fields have the same type,
-- so each record is built and opened by field name, never by position.
--
-- 'LLMLL.FixpointEmit.bodyToPredM' reads two more: 'BodyEnv', the argument it
-- changes at a recursion, and 'BodyCtx', its read-only context, which holds a
-- 'MatchCtx'. The same rule holds for them.
--
-- An obligation family (a module under @LLMLL.Emit.Oblig@) reads 'FnScope',
-- and a family over the body may also read 'BodyScope'.
-- 'LLMLL.FixpointEmit.emitFnConstraints' builds each of them once per
-- function. The same rule holds for them.
--
-- Every field is lazy on purpose. Some values hold assertions
-- ('LLMLL.Resolve.assertResolved') that raise only when they are read; a
-- strict field could raise one for a value the emitter never reads.
--
-- This module does not import "LLMLL.FixpointEmit", which re-exports the types
-- it exported before the move.
module LLMLL.Emit.Env
  ( -- * The arguments of 'LLMLL.FixpointEmit.emitFnConstraints'
    ProgEnv(..)
  , Sink(..)
  , FnInput(..)
    -- * The arguments of an obligation family
  , FnScope(..)
  , BodyScope(..)
    -- * The arguments of 'LLMLL.FixpointEmit.bodyToPredM'
  , BodyEnv(..)
  , BodyCtx(..)
  , MatchCtx(..)
    -- * Types the records hold
  , EmitOptions(..)
  , FallbackCause(..)
  , BuiltinAxiom(..)
  , ContractEnv
  , DetPending(..)
  , RefEnv
  , CallBinder(..)
  , ScrutTags
  , CalleeSorts
  , CtorSums
  , DeclTags
  , CtorData
  , CallCtorEqCtx(..)
  ) where

import Data.IORef (IORef)
import Data.Map.Strict (Map)
import qualified Data.Set as Set
import Data.Text (Text)

import LLMLL.AbstractionCone (ConeRec, PostFlows)
import LLMLL.Diagnostic (Diagnostic)
import LLMLL.DiagnosticFQ (ConstraintOrigin)
import LLMLL.Emit.BodyVC (DeclTy, SortEnv)
import LLMLL.FixpointIR
import LLMLL.Syntax
import LLMLL.TypeAdmissibility (AliasMap)

-- ---------------------------------------------------------------------------
-- The arguments of emitFnConstraints
-- ---------------------------------------------------------------------------

-- | What every function of one program shares. Read only.
data ProgEnv = ProgEnv
  { peOpts         :: EmitOptions
    -- ^ the options after the entry module's own names left
    -- 'emitProvedCallees', not the options the caller passed
  , peSrcFile      :: FilePath
  , peAliases      :: AliasMap              -- ^ v0.8.0: type alias map for isIntLike
  , peDeclaredSums :: Set.Set Name
    -- ^ CTOR-FIELD-SORT-1, XMOD-CTOR-POST-1: the sums this file's .fq declares
    -- ('fieldSort'), the reached imported ones included
  , peContracts    :: ContractEnv
    -- ^ v0.9.0: contract environment for compositional VC, its clauses marked
    -- for the integer builtins and the constructor references
  , peMeasures     :: Map Name ([Name], [Expr])
    -- ^ REC-DESCENT: name → (params, measure tuple), marked for constructor
    -- references
  , peRespRefs     :: Map Name RefEnv
    -- ^ RESP-FACT-1: per-def Response arm-binder refinements (§5.3), marked
    -- for constructor references
  }

-- | Where the emitter's output goes. The fields are the actions (and the one
-- counter reference) themselves, never a value read from them.
data Sink = Sink
  { skFreshCid        :: IO FQConstraintId   -- ^ fresh constraint ID
  , skFreshBid        :: IO FQBindId         -- ^ fresh binder ID
  , skBind            :: FQBind -> IO ()
  , skConst           :: FQConstraint -> IO ()
  , skQuals           :: [FQQualifier] -> IO ()
  , skSkip            :: Text -> IO ()       -- ^ record skipped function
  , skOrigin          :: FQConstraintId -> ConstraintOrigin -> IO ()
  , skBodyFaithful    :: Text -> IO ()       -- ^ record body-faithful function
  , skBodyFallback    :: Text -> FallbackCause -> [Text] -> IO ()
    -- ^ record body-fallback function, with its cause (FALLBACK-REASON-CONST-1)
    -- and the refusing constructs (FALLBACK-CENSUS-1)
  , skDiag            :: Diagnostic -> IO () -- ^ emit diagnostics
  , skEmittedPre      :: Text -> IO ()       -- ^ v0.8.0: record emitted pre clause
  , skEmittedPost     :: Text -> IO ()       -- ^ v0.8.0: record emitted post clause
  , skCallPre         :: Text -> IO ()       -- ^ v0.9.0: record call-pre obligation
  , skOverflowTainted :: Text -> IO ()       -- ^ INT-1: record overflow-tainted function
  , skBuiltinAxioms   :: Text -> [BuiltinAxiom] -> IO ()
    -- ^ TRUST-AXIOM: record the sealed-builtin axioms this body VC assumed
  , skCallBinders     :: Text -> [(Name, CallBinder)] -> IO ()
    -- ^ ABSTRACTION-VERDICT-1: record the call-result binders
  , skPayloadSeeds    :: Text -> (Map Name Name, PostFlows) -> IO ()
    -- ^ PAYLOAD-FACT-DROP-1: record the payload binders with an unassumed
    -- refinement
  , skGroundFacts     :: Text -> [Text] -> IO ()
    -- ^ TRUST-AXIOM family C: record the ground-fact families
  , skBytesArrs       :: Text -> Set.Set Text -> IO ()
    -- ^ ARR-RANGE-NAME: record the bytes-typed array names
  , skConeRec         :: FQConstraintId -> ConeRec -> IO ()
    -- ^ CALL-RESULT-MARK-1: record a constraint's cone data
  , skDet             :: DetPending -> IO ()
    -- ^ IMAGE-LIB-1: record a determinacy VC (built at assembly)
  , skBodyCounter     :: IORef Int           -- ^ body-VC alpha-renaming counter
  }

-- | One function.
data FnInput = FnInput
  { fiName     :: Name
  , fiParams   :: [(Name, Type)]
  , fiRet      :: Maybe Type
    -- ^ the declared return type, or the checker's when none is declared
  , fiContract :: Contract
  , fiBody     :: Maybe Expr   -- ^ the function body ('Nothing' for letrec)
  , fiMeasure  :: Maybe Expr   -- ^ letrec @:decreases@ (well-foundedness); 'Nothing' otherwise
  , fiScc      :: Set.Set Name
    -- ^ DESCENT-SCC-1: the function's own SCC (empty when acyclic)
  , fiStmtIdx  :: Int          -- ^ statement index (for JSON Pointer)
  }

-- ---------------------------------------------------------------------------
-- The arguments of an obligation family
-- ---------------------------------------------------------------------------

-- | What every obligation family reads from its function. A value that only one
-- family needs is an argument of that family, not a field.
data FnScope = FnScope
  { fsSink    :: Sink
    -- ^ the function's own sink: its 'skConst' first adds the range facts of
    -- the bool-valued maps to the constraint. A family takes no other 'Sink'.
  , fsName    :: Name
  , fsStmtIdx :: Int         -- ^ statement index (for JSON Pointer)
  , fsSrcFile :: FilePath
  , fsEnvIds  :: [FQBindId]  -- ^ the parameter environment
  }

-- | What the families over the paths and the calls of a body read besides
-- 'FnScope'.
data BodyScope = BodyScope
  { bsPre        :: Maybe FQPred  -- ^ the translated pre, an assumption
  , bsBranchIds  :: [FQBindId]    -- ^ the match binders of the whole tree
  , bsNames      :: Set.Set Text  -- ^ every name that 'fsEnvIds' and 'bsBranchIds' declare
  , bsConeParams :: Set.Set Text
    -- ^ CALL-RESULT-MARK-1: the parameters in emitted form, for 'crParams'
  , bsLenDefs    :: Map Name FQPred
    -- ^ ABSTRACTION-LEN-EXACT-1: the length lemmas of the body's exact-length
    -- calls, for 'crLenDefs'
  }

-- ---------------------------------------------------------------------------
-- Types the records hold
-- ---------------------------------------------------------------------------

-- | Options controlling what the emitter generates.
data EmitOptions = EmitOptions
  { emitBodyVCs :: Bool   -- ^ Emit body-faithful verification conditions
  , emitBodyVCTargets :: Maybe [Name]
      -- ^ R8 (incremental patch re-verify): when @Just names@, emit body-VC
      -- constraints ONLY for these functions. All functions' contracts are still
      -- registered (assume-guarantee context), so a targeted function's body-VC is
      -- byte-identical to the whole-module emission — only the untargeted functions'
      -- body-VCs are omitted. @Nothing@ (the default) = every function.
      --
      -- The emitter does not decide whether a slice is enough; the caller does.
      -- 'LLMLL.PatchApply' ('LLMLL.PatchApply.patchTargetFns', and
      -- @checkedTargets@ in @reVerify@) passes names only for a fill of a
      -- function's body: the patched function, the copies of the generics, and
      -- the members of a call cycle that the patched function is in, which owe a
      -- descent. Other functions use its contract, which the fill does not
      -- change. It passes @Nothing@ in two cases:
      --
      -- * a fill outside a body, or a patch that is not in one function's body
      --   only. A contract, a type or a measure can hold a hole
      --   ('LLMLL.HoleAnalysis' collects them), and a fill there changes what
      --   other functions owe or may assume;
      -- * a body fill of a function that declares no return type. The fill can
      --   change the type that its callers infer, and so what they owe.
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

-- | Contract environment: maps function names to their parameter lists,
-- contracts, and optional return type annotations.
-- Return type is needed for EMatch sort derivation (COMP-0 §5.3, Issue 5).
type ContractEnv = Map Name ([(Name, Type)], Contract, Maybe Type)

-- | IMAGE-LIB-1: one determinacy VC recorded at the body-post site.
data DetPending = DetPending
  { dpName :: Name          -- ^ the function
  , dpEnv  :: [FQBindId]    -- ^ the parameter environment of its body-post constraints
  , dpSort :: FQSort        -- ^ the result sort (int or bool)
  , dpPre  :: Maybe FQPred  -- ^ the translated pre, as in the body-post lhs
  , dpPost :: FQPred        -- ^ the translated post, as in the body-post rhs
  , dpStmt :: Int           -- ^ statement index
  } deriving (Show)

-- | COMP-4 (b): the elimination-side refinement env. Keyed by the same
-- "<scrutinee>$<arm>" derived keys as the sort env; the value is the matched
-- arm payload's declared refinement as (bindingVar, pred). Read-only, seeded
-- once by the driver (bodyToPredFromR); threaded as a Reader context so the
-- bodyToPredM equations and their recursive calls are untouched.
type RefEnv = Map Name (Name, Expr)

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

-- ---------------------------------------------------------------------------
-- The arguments of the body translator
-- ---------------------------------------------------------------------------

-- | What 'LLMLL.FixpointEmit.bodyToPredM' passes at each recursion. An arm or a
-- @let@ body gets an updated copy; the rest pass it on as it is.
data BodyEnv = BodyEnv
  { beRename    :: Map Name Name   -- ^ renaming env: a let or pattern binder → its solver name
  , beSorts     :: SortEnv         -- ^ sort env
  , beContracts :: ContractEnv     -- ^ v0.9.0: contract lookup
  , beScc       :: Set.Set Name    -- ^ v0.9.0: recursive SCC set (for own-body exclusion).
                                   -- The translator does not read it.
  }

-- | MATCH-SCRUT-BIND: what a match on a non-parameter scrutinee reads.
data MatchCtx = MatchCtx
  { mcCtorSums  :: CtorSums        -- ^ the constructor shapes
  , mcPairSorts :: SortEnv
    -- ^ the applied sort of each pair parameter the driver DECLARES
    -- ('pairParams'). A declared pair can carry contract facts, so a projection
    -- of it is bound to its term. The pair sorts are kept out of the body
    -- SortEnv so no existing VC changes. The gated bytes parameters are here
    -- too, at the byte-array sort (MAP-IF-1).
  , mcDeclTags  :: DeclTags
    -- ^ SCRUT-UNSEEDED-TAG-1: the declaration-order tags of every sum, for a
    -- match on a scrutinee with no ScrutTags entry
  , mcCtorData  :: CtorData
    -- ^ SCRUT-UNLINKED-REFUTE-1: the datatype a constructor term is sorted at
    -- when a @let@ binds it
  }

-- | The read-only context of the body translator.
data BodyCtx = BodyCtx
  { bcRefs        :: RefEnv
  , bcScrutTags   :: ScrutTags
  , bcCalleeSorts :: CalleeSorts
  , bcMatch       :: MatchCtx
  , bcProved      :: Set.Set Name
    -- ^ DIV-POST-WD-EVIDENCE-1: the proved callees ('emitProvedCallees'), read
    -- by 'assumedPostWD'. Not 'beScc', which has the same type.
  , bcCallCtorEq  :: CallCtorEqCtx
    -- ^ CALLEE-POST-CTOR-EQ-1 (AoC B2b, D1): the caller's 'CallCtorEqCtx', read
    -- by 'desugarCallCtorEq' at a user-call site
  }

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

-- | SCRUT-UNSEEDED-TAG-1: constructor → the declaration-order tag map of its
-- sum, for EVERY sum type with at least two constructors (all-nullary enums
-- included), as 'buildDeclTags' builds it from the AliasMap. Unlike 'CtorSums'
-- (payload sums only, which other code relies on), it carries only the tags.
-- A constructor declared by two distinct sums is left out.
type DeclTags = Map Name (Map Name Int)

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
    -- PAYLOAD-FACT-DROP-1: the declared type of each solver name in scope that
    -- has a known one (a parameter, a call result, a match payload, an alias or
    -- a projection of these), and the aliases to read it with.
  , cceAliases :: AliasMap
  , cceDecls   :: Map Name DeclTy
  }
