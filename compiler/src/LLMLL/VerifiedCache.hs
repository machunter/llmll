-- |
-- Module      : LLMLL.VerifiedCache
-- Description : Sidecar .verified.json file I/O for contract verification levels.
--
-- v0.8.1b: Serializes the new EvidenceRecord/DisplayLevel/AssumptionKind model.
-- Written by `llmll verify` and `llmll test`.
-- Read by `llmll build` (for --contracts=unproven) and module imports.
module LLMLL.VerifiedCache
  ( verifiedPath
  , loadVerified
  , saveVerified
  , saveVerifiedWith   -- TRUST-PRE: variant persisting a top-level caller_obligations array
  , saveVerifiedWithAxioms       -- TRUST-AXIOM: plus the per-def sealed-builtin axiom sets
  , demotePositiveRecords        -- HASH-PRE-ASYM S4: a failed run keeps no positive record it contradicted
  , loadBuiltinAxioms            -- TRUST-AXIOM: Nothing = unrecorded, Just = recorded
  , axiomDisclosureVersion       -- TRUST-AXIOM: the unconditional file-level marker
  , reservedAxiomDisclosureKey
  , reservedBuiltinAxiomsKey
  , sidecarNeedsRevalidation
  , checkerSoundnessVersion      -- SAFE-ARG: checker-soundness epoch stamped into every sidecar
  , reservedCheckerSoundnessKey
  , dlToJSON           -- DisplayLevel JSON codec (exposed for tests / round-trip)
  , dlFromJSON
  , erToJSON           -- SRC-CONJ-1: EvidenceRecord codec (exposed for tests / round-trip)
  , erFromJSON
  ) where

import Control.Exception (IOException, throwIO, try)
import Data.Aeson (Value(..), (.=), object)
import qualified Data.Aeson as A
import qualified Data.Aeson.Key as AK
import qualified Data.Aeson.KeyMap as KM
import qualified Data.ByteString as BS
import qualified Data.ByteString.Lazy as BL
import Data.Map.Strict (Map)
import Data.Set (Set)
import qualified Data.Set as Set
import qualified Data.Map.Strict as Map
import Data.List (nub, partition)
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import System.Directory (doesFileExist)
import System.IO (stderr)

import LLMLL.Syntax (ContractStatus(..), DisplayLevel(..), EvidenceRecord(..), PbtWitness(..), AssumptionKind(..), Name)

-- ---------------------------------------------------------------------------
-- Path convention
-- ---------------------------------------------------------------------------

-- | Compute the sidecar path: foo.llmll -> foo.llmll.verified.json
verifiedPath :: FilePath -> FilePath
verifiedPath fp = fp ++ ".verified.json"

-- ---------------------------------------------------------------------------
-- JSON encoding — DisplayLevel
-- ---------------------------------------------------------------------------

dlToJSON :: DisplayLevel -> Value
dlToJSON DLAsserted          = object ["level" .= ("asserted" :: Text)]
-- No run saves this level today: 'reclassifyJointCS' makes it for the trust
-- report only. The arm keeps the writer total and the codec a round trip.
dlToJSON (DLTestedJoint n)   = object ["level" .= ("tested-joint" :: Text), "samples" .= n]
dlToJSON (DLTested n)        = object ["level" .= ("tested" :: Text), "samples" .= n]
dlToJSON (DLVerified p)      = object ["level" .= ("verified" :: Text), "prover" .= p]
dlToJSON (DLVerifiedLean p)  = object ["level" .= ("verified-lean" :: Text), "prover" .= p]

-- | TRUST-CC-1 §7 case 5. A sidecar written before the retirement can carry
-- @"contract-checked"@. The reader must neither fail closed nor silently drop
-- the record, because 'erFromJSON' binds this result and a 'Nothing' discards
-- the whole 'EvidenceRecord' (and with it a legitimate @body_faithful@ claim on
-- the other clause side). The rule: read it as 'DLAsserted' and report one
-- warning naming the retired level.
--
-- Measured before the retirement: 0 of 519 tracked @.verified.json@ files carry
-- the value, so this rule protects out-of-tree artifacts only.
dlFromJSONWarn :: Value -> Maybe (DisplayLevel, [Text])
dlFromJSONWarn (Object o) =
  case KM.lookup "level" o of
    Just (String "asserted") -> Just (DLAsserted, [])
    Just (String "tested")       -> Just (DLTested samples, [])
    Just (String "tested-joint") -> Just (DLTestedJoint samples, [])
    Just (String "contract-checked") ->
      Just ( DLAsserted
           , ["sidecar carries the retired display level 'contract-checked' \
              \(TRUST-CC-1); read as 'asserted'"] )
    Just (String "verified") ->
      let p = case KM.lookup "prover" o of
                Just (String t) -> t
                _               -> ""
      in Just (DLVerified p, [])
    Just (String "verified-lean") ->
      let p = case KM.lookup "prover" o of
                Just (String t) -> t
                _               -> ""
      in Just (DLVerifiedLean p, [])
    _ -> Nothing
  where
    samples = case KM.lookup "samples" o of
      Just (Number s) -> round s
      _               -> 0
dlFromJSONWarn _ = Nothing

-- | Warning-dropping wrapper. Kept so round-trip tests and non-reader callers
-- do not have to thread the warning list.
dlFromJSON :: Value -> Maybe DisplayLevel
dlFromJSON = fmap fst . dlFromJSONWarn

-- ---------------------------------------------------------------------------
-- JSON encoding — EvidenceRecord
-- ---------------------------------------------------------------------------

erToJSON :: EvidenceRecord -> Value
erToJSON er = object $
  ["display_level" .= dlToJSON (erDisplayLevel er)] ++
  ["body_faithful" .= True | erBodyFaithful er] ++
  maybe [] (\s -> ["source" .= s]) (erSource er) ++
  -- OBLIG-PBT-3: emit pbt_witnesses only when non-empty (back-compatible read
  -- against v0.10.4 sidecars that lack the field).
  (if null (erPbtWitnesses er) then [] else ["pbt_witnesses" .= map pwToJSON (erPbtWitnesses er)]) ++
  -- INT-1 (v0.10.8): emit overflow_tainted only when True (additive, omitted
  -- when False to keep older sidecar shape byte-identical for untouched records).
  ["overflow_tainted" .= True | erOverflowTainted er] ++
  -- LT-PPR (v0.11): predicate fields emitted only when present/true (additive).
  maybe [] (\f -> ["predicate_form" .= f]) (erPredicateForm er) ++
  maybe [] (\t -> ["predicate_text" .= t]) (erPredicateText er) ++
  ["runtime_check_emitted" .= True | erRuntimeCheckEmitted er] ++
  -- ADMIT-VERIFIED (Option 2): emit verified_hash only when present (additive,
  -- omitted on records the verifier did not stamp). A reader that does not find
  -- the field defaults to Nothing — which the admission leg treats as
  -- fail-closed (not admissible).
  maybe [] (\h -> ["verified_hash" .= h]) (erVerifiedHash er) ++
  -- REC-DESCENT Phase 3: emit termination_verified only when True (additive,
  -- omitted on non-total records so existing sidecars stay byte-identical).
  ["termination_verified" .= True | erTerminationVerified er] ++
  -- SRC-CONJ-1: per-conjunct :source list (author order, null for an unsourced
  -- conjunct), emitted only when non-empty so 0-or-1-clause records stay
  -- byte-identical. Report metadata only; never consulted by admission.
  (if null (erSources er) then [] else ["sources" .= erSources er])

-- | TRUST-CC-1: warning-carrying reader. 'erFromJSON' is the wrapper.
erFromJSONWarn :: Value -> Maybe (EvidenceRecord, [Text])
erFromJSONWarn (Object o) = do
  dlVal      <- KM.lookup "display_level" o
  (dl, dlWs) <- dlFromJSONWarn dlVal
  let bf = case KM.lookup "body_faithful" o of
             Just (Bool b) -> b
             _             -> False
      src = case KM.lookup "source" o of
              Just (String s) -> Just s
              _               -> Nothing
      -- OBLIG-PBT-3: optional field; v0.10.4-and-earlier sidecars default to [].
      ws  = case KM.lookup "pbt_witnesses" o of
              Just (Array arr) -> [w | v <- foldr (:) [] arr, Just w <- [pwFromJSON v]]
              _                -> []
      -- INT-1 (v0.10.8): optional field; pre-v0.10.8 sidecars default to False.
      -- Reader-side default-false is the additive-back-compat shape; the strict-core
      -- consumer triggers a re-verify when the field is absent on a DLVerified
      -- body-faithful entry (loadVerified is the invalidation site for v0.10.8).
      ot  = case KM.lookup "overflow_tainted" o of
              Just (Bool b) -> b
              _             -> False
      -- LT-PPR (v0.11): optional fields; pre-v0.11 sidecars default to Nothing/False.
      pf  = case KM.lookup "predicate_form" o of
              Just (String s) -> Just s
              _               -> Nothing
      pt  = case KM.lookup "predicate_text" o of
              Just (String s) -> Just s
              _               -> Nothing
      rc  = case KM.lookup "runtime_check_emitted" o of
              Just (Bool b) -> b
              _             -> False
      -- ADMIT-VERIFIED (Option 2): optional field; pre-ADMIT-VERIFIED sidecars
      -- default to Nothing. Absence is preserved (not defaulted to a value):
      -- 'checkCalleeAdmissibility' fails closed on Nothing.
      vh  = case KM.lookup "verified_hash" o of
              Just (String s) -> Just s
              _               -> Nothing
      -- REC-DESCENT Phase 3: optional total-correctness bit; absent on
      -- pre-REC-DESCENT sidecars defaults to False (fail-closed — an old
      -- sidecar is not termination-verified).
      tv  = case KM.lookup "termination_verified" o of
              Just (Bool b) -> b
              _             -> False
      -- SRC-CONJ-1: optional per-conjunct source list; pre-SRC-CONJ-1 sidecars
      -- default to [] (additive back-compat, symmetric with erToJSON's
      -- omit-when-empty).
      srcs = case KM.lookup "sources" o of
               Just (Array arr) -> [ case v of { String s -> Just s; _ -> Nothing }
                                   | v <- foldr (:) [] arr ]
               _                -> []
  Just (EvidenceRecord dl bf src ws ot pf pt rc vh tv srcs, dlWs)
erFromJSONWarn _ = Nothing

erFromJSON :: Value -> Maybe EvidenceRecord
erFromJSON = fmap fst . erFromJSONWarn

-- ---------------------------------------------------------------------------
-- JSON encoding — PbtWitness (OBLIG-PBT-3)
-- ---------------------------------------------------------------------------

pwToJSON :: PbtWitness -> Value
pwToJSON w = object $
  [ "hash"        .= pwHash w
  , "description" .= pwDescription w
  ]
  -- TRUST-REPORT-GATE-1: emitted only when present, so an unkeyed witness keeps
  -- its pre-v0.30.0 shape.
  ++ maybe [] (\k -> ["subject_key" .= k]) (pwSubjectKey w)

pwFromJSON :: Value -> Maybe PbtWitness
pwFromJSON (Object o) =
  let h = case KM.lookup "hash" o of
            Just (String s) -> s
            _               -> ""
      d = case KM.lookup "description" o of
            Just (String s) -> s
            _               -> ""
      -- TRUST-REPORT-GATE-1: optional; absent on every pre-v0.30.0 witness,
      -- which the read check treats as not valid (fail closed).
      k = case KM.lookup "subject_key" o of
            Just (String s) -> Just s
            _               -> Nothing
  in if T.null h then Nothing else Just (PbtWitness h d k)
pwFromJSON _ = Nothing

-- ---------------------------------------------------------------------------
-- JSON encoding — AssumptionKind
-- ---------------------------------------------------------------------------

akToJSON :: AssumptionKind -> Value
akToJSON AKRuntimePrimitive = String "runtime-primitive"
akToJSON AKCompilerBuiltin  = String "compiler-builtin"
akToJSON AKExternalOpaque   = String "external-opaque"

akFromJSON :: Value -> Maybe AssumptionKind
akFromJSON (String "runtime-primitive") = Just AKRuntimePrimitive
akFromJSON (String "compiler-builtin")  = Just AKCompilerBuiltin
akFromJSON (String "external-opaque")   = Just AKExternalOpaque
akFromJSON _ = Nothing

-- ---------------------------------------------------------------------------
-- JSON encoding — ContractStatus
-- ---------------------------------------------------------------------------

csToJSON :: ContractStatus -> Value
csToJSON cs = object $
  maybe [] (\er -> ["pre" .= erToJSON er]) (csPre cs) ++
  maybe [] (\er -> ["post" .= erToJSON er]) (csPost cs) ++
  if null (csAssumptions cs) then [] else ["assumptions" .= map akToJSON (csAssumptions cs)]

-- | TRUST-CC-1: warning-carrying reader. 'csFromJSON' is the wrapper.
csFromJSONWarn :: Value -> Maybe (ContractStatus, [Text])
csFromJSONWarn (Object o) =
  let preW  = KM.lookup "pre" o >>= erFromJSONWarn
      postW = KM.lookup "post" o >>= erFromJSONWarn
      assumptions = case KM.lookup "assumptions" o of
        Just (Array arr) -> concatMap (\v -> maybe [] (:[]) (akFromJSON v)) (foldr (:) [] arr)
        _                -> []
  in Just ( ContractStatus (fst <$> preW) (fst <$> postW) assumptions
          , maybe [] snd preW ++ maybe [] snd postW )
csFromJSONWarn _ = Nothing

csFromJSON :: Value -> Maybe ContractStatus
csFromJSON = fmap fst . csFromJSONWarn

-- ---------------------------------------------------------------------------
-- File I/O
-- ---------------------------------------------------------------------------

-- | Load verified status from sidecar file. Returns empty map if file missing
-- or if the file uses an old/incompatible format.
--
-- VERIFY-RPT-1 (Defect 2): the INT-1 (v0.10.8) field-absence revalidation
-- trigger is disarmed (see 'sidecarNeedsRevalidation'). It over-invalidated
-- every v0.11 verified sidecar — LT-INT (v0.11) emptied the overflow-taint
-- emitter ('FixpointEmit.hs') so the writer legitimately omits
-- 'overflow_tainted' on all verified entries, which the old trigger read as
-- "stale, re-verify" and returned 'Map.empty', so '--trust-report' could never
-- surface 'verified'.
loadVerified :: FilePath -> IO (Map Name ContractStatus)
loadVerified fp = do
  let path = verifiedPath fp
  exists <- doesFileExist path
  if not exists
    then pure Map.empty
    else do
      bs <- BL.readFile path
      case A.decode bs of
        Nothing -> pure Map.empty
        Just (Object top)
          | sidecarNeedsRevalidation top -> pure Map.empty
          | otherwise -> do
              let entries =
                    [ (AK.toText key, csw)
                    | (key, val) <- KM.toList top
                    -- TRUST-PRE: skip the reserved top-level obligation key; it is a
                    -- persisted contract property for the '.verified.json' reader,
                    -- not a per-function ContractStatus. LLMLL itself re-derives the
                    -- axis from the live source on every trust-report build.
                    , AK.toText key /= reservedCallerObligationsKey
                    -- SAFE-ARG: the checker-soundness stamp is a sidecar property,
                    -- not a per-function ContractStatus.
                    , AK.toText key /= reservedCheckerSoundnessKey
                    , Just csw <- [csFromJSONWarn val]
                    ]
              -- TRUST-CC-1 §7 case 5: report a retired display level ONCE per
              -- file, not once per record, and keep every record. Warnings go
              -- to stderr so a '--json' caller's stdout stays parseable.
              mapM_ (\w -> TIO.hPutStrLn stderr ("Warning: " <> T.pack path <> ": " <> w))
                    (nub (concatMap (snd . snd) entries))
              pure (Map.fromList [ (n, cs) | (n, (cs, _)) <- entries ])
        _ -> pure Map.empty

-- | Whether a loaded sidecar must be discarded and re-verified.
--
-- DISARMED (VERIFY-RPT-1, v0.11). Always 'False'. The INT-1 (v0.10.8) trigger
-- invalidated any 'DLVerified' body-faithful entry that lacked the
-- 'overflow_tainted' field (absence read pessimistically as "could be tainted").
-- LT-INT (v0.11) made 'int' codegen unbounded ('Integer') and emptied the taint
-- emitter, so the field is now legitimately absent on every verified entry —
-- the trigger fired on all of them, the load-bearing cause of Defect 2.
--
-- SOUNDNESS SIDE-CONDITION (professor adjudication, VERIFY-RPT-1):
--   'overflow_tainted'-absent ⇒ False is sound IFF the loading binary's codegen
--   semantics are unbounded for every type the record's body ranges over.
-- Discharged by construction in the v0.11 window: all 'int' codegen is 'Integer';
-- already-shipped v0.10.x binaries retain the old invalidate-on-absence in the
-- one cross-binary direction that could otherwise reopen the gap.
--
-- !! TRIP-WIRE for INT-3 / machine-int (docs/design/int-3-machine-int-sketch.md
-- §3.2): 'machine-int' reintroduces bounded (2^64 two's-complement) codegen
-- inside a v0.11+ binary, so loader-version no longer implies runtime semantics
-- and the antecedent above is FALSIFIED. When INT-3 lands, this disarm MUST be
-- replaced by a 'codegen_semantics_version'-keyed check (proposal §3.5) — NOT by
-- restoring the field-absence trigger, and re-arming the FixpointEmit walker
-- alone is insufficient. The pre-disarm logic to port: invalidate when a
-- 'verified' + 'body_faithful=true' entry lacks 'overflow_tainted' AND was
-- produced under bounded-codegen semantics.
-- SAFE-ARG (v0.14.73): the INT-1 disarm above is retained for the
-- 'overflow_tainted' axis; the function is no longer unconditionally False.
-- A sidecar whose 'checker_soundness_version' is ABSENT or differs from this
-- binary's 'checkerSoundnessVersion' is discarded. Absence is the affected-range
-- signal: no sidecar written by v0.14.34..v0.14.72 carries the key, and every
-- verdict in that range may rest on the WILD-ASSUME false SAFE
-- (docs/design/finding-arg-position-false-safe.md).
--
-- This is sound in exactly the way the INT-1 field-absence trigger was NOT.
-- That trigger over-invalidated because the writer LEGITIMATELY omitted
-- 'overflow_tainted' on every verified entry, so absence meant "normal". Here
-- 'saveVerifiedWith' emits the stamp unconditionally, so absence means "written
-- by an older binary" and can never be a normal state going forward.
sidecarNeedsRevalidation :: KM.KeyMap Value -> Bool
sidecarNeedsRevalidation top =
  case KM.lookup (AK.fromText reservedCheckerSoundnessKey) top of
    Just (String v) -> v /= checkerSoundnessVersion
    _               -> True

-- | Save verified status to sidecar file.
saveVerified :: FilePath -> Map Name ContractStatus -> IO ()
saveVerified fp statuses = saveVerifiedWith fp statuses []

-- | TRUST-PRE: reserved top-level key carrying the persisted caller-obligation
-- axis. Skipped by 'loadVerified' (it is a contract property, not a
-- ContractStatus); written by 'saveVerifiedWith'.
reservedCallerObligationsKey :: Text
reservedCallerObligationsKey = "caller_obligations"

-- | SAFE-ARG: the CHECKER-soundness epoch, stamped into every sidecar written
-- by this binary. Deliberately DISTINCT from 'codegen_semantics_version'
-- ('ProofArtifact.codegenSemanticsVersion', which tracks int-vs-machine-int
-- CODEGEN semantics and is INT-3's re-arm discriminator): one string cannot say
-- which of the two axes moved, and spending the codegen stamp here would leave
-- INT-3 without one (finding-arg-position-false-safe.md Rev 1).
--
-- Bumped when a checker defect invalidates verdicts produced by older binaries.
--
-- "2" (RESP-FACT-1): a verdict may now rest on the compiler's fact table
-- ('LLMLL.RespFact.respFactTable') and on the delivery rule, so a sidecar
-- written by a binary without them must not be admitted. One re-verify per
-- tree, the cost the SAFE-ARG precedent already accepted.
--
-- "3" (TRUST-REPORT-GATE-1): a 'tested' record is valid only with a witness
-- that carries its subject's evidence key ('pwSubjectKey'), and a SAFE write
-- now carries such records forward. A sidecar written by an older binary is
-- revalidated on first read; its 'tested' records have no key and demote.
--
-- "4" (FN-SHADOW-1): the verifier, the test evaluator and strict-core
-- admission resolved a call through a parameter or local binder to a
-- top-level function of the same name, so an older sidecar can hold a false
-- `verified` (fn-param-uf-1-proposal S1, S2, S4) or a false `tested` (S3).
-- Every older sidecar is discarded once.
--
-- "5" (LET-CALL-CONT-1, ahead of AND-GUARD-PRE-1): a `let` whose right-hand
-- side continues after a call — @(+ 1 (f y))@, a nested let, an `if` over a
-- call result — bound the variable to the bare call result, so an older
-- sidecar can hold a false `verified`. Every older sidecar is discarded once.
--
-- "6" (AND-GUARD-PRE-1): a call in a later operand of `and`, `or` or `=>` was
-- hoisted above the operator, so its post was assumed on the path that never
-- calls it; under a callee proved only if it terminates, an older sidecar can
-- hold a false `verified`. Every older sidecar is discarded once.
--
-- "7" (CLAUSE-WELLDEF-1): a partial operation in a pre or post (`map-get`,
-- `bytes-get`, `bytes-set`) was translated over the total array encoding with
-- no proof that the program can evaluate it, so an older sidecar can hold a
-- `verified` record for a clause the generated program stops in
-- (clause-welldef-proposal.md Rev 3 §4.8). A stamp of "7" means the
-- definedness obligations were checked. Every older sidecar is discarded once.
--
-- "8" (FQ-NAME-COLLIDE-1): two program names could reach the solver as one
-- symbol (@a-b@ beside @a_b@, a parameter spelled like an internal name, a
-- parameter @v@ captured by a refinement variable), so the solver read two
-- values as one and an older sidecar can hold a false `verified`. A stamp of
-- "8" means such a function's VC was withdrawn. Every older sidecar is
-- discarded once.
--
-- "8" also covers FQ-OUT-SPECIAL-1, which ships in the same release: the
-- solver read the constraints back from a path anyone could name in advance
-- (@--fq-out@, or the default @/tmp/llmll-<base>-<tag>.fq@), so a symlink to
-- @/dev/null@, a FIFO, or a concurrent writer there made it check no
-- constraints and answer Safe. A stamp of "8" also means the solver read a
-- private temp file and reported checking exactly the emitted constraint
-- count. If this fix is ever reverted while "8" stays, raise the epoch to "9".
--
-- "8" stays across BYTES-UNSIZED-1 / BYTES-READ-1 / BYTES-WRITE-1 (BYTE-IO
-- step 3, user decision U4), which add a sixth Response arm, RBytes. No stored
-- `verified` record becomes false. A sidecar proof over a five-arm exhaustive
-- Response match stops passing `check`, so it is not re-admitted. A wildcard
-- arm binds no payload, so a sixth tag reaches it without a new fact. The D6
-- sort change (a byte payload sorts as the byte array) touches only matches
-- that fell back before. If any of these three stops holding, raise to "9".
--
-- "9" (BYTES-MAKE-ALIAS-1): @(bytes-make n v)@ was reflected as
-- @result = Map_default(v)@ with @bytesLen(result) = n@, so two makes with one
-- fill and different lengths were one solver term, @bytesLen@ took two values,
-- the hypotheses were inconsistent and any post was proved; a v0.40.0 sidecar
-- can hold a false `verified`. A stamp of "9" means @bytes-make@ states only
-- its length. Every older sidecar is discarded once.
--
-- "10" (DIV-VAR-1 step 5, adversary F1 to F3): a build of the DIV-VAR-1 branch
-- before b84fc190 assumed a callee post's division as d >= 1 (F1) and passed a
-- ground non-positive divisor or a variable divisor under not, an application
-- or an ite to the solver raw (F2, F3), so a sidecar it wrote can hold a false
-- `verified`. No released build wrote one; the raise discards them anyway.
--
-- "11" (DIV-POST-WD-EVIDENCE-1, user decision 2026-11-30): a caller assumes
-- @d >= 1@ from a division in the post of an imported callee whose post is
-- proved (it assumed only @d /= 0@ under "10"), so a fallback can move to
-- verified or refuted. No "10" sidecar is false; the raise is a policy
-- choice, so every verdict is rechecked under the new assumption once.
--
-- "12" (DESCENT-SCC-1 step 2b, user decision 2026-12-03): a top-level function
-- used as a value is now a call-graph edge. Under "11" a cycle closed only
-- through such an edge (g passing f to a higher-order callee, f calling g) was
-- split into singleton SCCs and discharged as total, and a "11" sidecar can
-- record that false total verdict, so every one is rechecked.
--
-- "13" (SCRUT-SHADOW-TAG-1, PAYLOAD-REFINE-GUARD-1, user decision 2026-12-05,
-- AoC batch 4 adversary F1 and F2): a match on a let-shadowed scrutinee reused
-- the outer binding's tag, and a payload refinement was assumed on every arm,
-- so an empty payload type on one constructor made every hypothesis set false.
-- Either made a body post vacuous, and v0.44.1 to v0.45.0 sidecars ("12") can
-- record that false `verified`, so every one is rechecked.
--
-- "14" (BV-NAME-RESERVE-1, AoC batch 4 adversary round 3, C1): a program
-- binder that spelled an internal verifier name (a parameter @_bv_y_0@)
-- shared the tag skolem of the verifier's own let binder of that name, which
-- made a body post vacuous. Both parsers now refuse such names, and v0.45.1
-- sidecars ("13") can record that false `verified`, so every one is
-- rechecked.
--
-- "15" (AoC B2a, user decision 2026-12-08): a "14" sidecar can record
-- `verified` for a function whose datatype has two constructor or field names
-- that print as one solver symbol (FQ-CTOR-SYM-COLLIDE-1 now withdraws it).
-- It can also miss verdicts the batch now proves: a dead match arm
-- (SCRUT-DEAD-ARM-PRE-1), a re-matched sum parameter (SCRUT-SEEDED-ALIAS-1),
-- a match in one branch (SCRUT-IF-FREEVAR-1). Every one is rechecked.
--
-- "16" (AoC B2b, user decision 2026-12-09, plan D6): a "15" sidecar can record
-- a verdict this batch changes. verified -> refuted: a binder spelled like a
-- constructor was read as the constructor (UPPER-BINDER-VERIFY-1), and a
-- catch-all match-arm binder that shadows a parameter or let name was read as
-- the outer binder. refuted -> verified: an imported sum's tag
-- (SCRUT-IMPORTED-TAG-1) and an enum call scrutinee (SCRUT-CALL-ENUM-1).
-- crash -> verdict: imported constructor posts (XMOD-CTOR-POST-1) and literal
-- decreases components (DECREASES-LIT-COMPONENT-1). unassumed -> verified:
-- qualified constructors and callee-post constructor equalities
-- (CALLEE-POST-CTOR-EQ-1). verified -> fallback: a colliding imported sum.
-- verified -> check error: a binder named like a constructor. Every one is
-- rechecked.
--
-- "17" (AoC B2c, plan D7): a "16" sidecar can record a verdict this batch
-- changes. verified -> refuted: a sum or Result return whose constructor's
-- payload breaks the declared payload refinement (PAYLOAD-RETURN-CHECK-1).
-- verified -> fallback: a return leaf the checker cannot place
-- (payload-return). fallback -> verified: a call result passed on to a
-- refined-payload parameter whose callee declares the same refinement. It is
-- also load-bearing for that call-result rule: an imported library verified
-- with a "16" stamp never had its returns checked, so its call results must
-- not be trusted until it is rechecked. Every one is rechecked.
--
-- "18" (AoC B4: IF-ARG-1, PATH-CAP-TERM-1, CONTRACT-IF-1, MAP-IF-1,
-- DECREASES-IF-GUARD-1): a "17" sidecar was computed by a different
-- translation. fallback -> verified: an `if` in argument position is lifted
-- to a fresh `let` (R1), a let-bound `if` of pure int or bool arms is one
-- joined binding under the path cap (R2), an `if` in a pre or post is
-- translated with per-arm well-definedness, a map or bytes parameter is a
-- return leaf, and string-length, list-length and string-empty? guards are
-- exact. fallback or no-verdict -> refuted: the same rules on wrong programs.
-- contract-outside-fragment -> verified and assumed at the call site: a
-- clause `if` in a callee post. Every one is rechecked.
--
-- "19" (AoC B5: LIST-LEN-AXIOM-1, LIST-TAIL-MATCH-1, STRING-RESULT-FRAG-1,
-- TABULATE-MAP-ARG-1, MAP-PUT-LET-1, edge case 6): a "18" sidecar was computed
-- without the container length lemmas. fallback -> verified: a length post
-- over a list or string builtin result (exact lemmas only; list-filter,
-- string-trim and int-to-string stay bounds), a length fact in one arm of a
-- list-head, list-tail or list-nth match, a string-concat result in a clause
-- (llmllStrCat reflection and its length lemma), a map argument to
-- bytes-tabulate or a user call, and a contracted call let-bound in a map
-- chain. fallback -> refuted: the same rules on wrong programs. Every one is
-- rechecked.
--
-- "20" (AoC S1: REFINED-PARAM-UNCHECKED-1, B5-ADV-RESIDUE-1 items 2-5): a "19"
-- sidecar can carry a false all-proved headline (a refined parameter or
-- payload reached with no check) and lacks the refined caller obligations.
-- verified -> partial when such a call is unchecked; SOLVER ERROR -> fallback
-- for a non-bool clause match or a bool map read at a call site; abstraction
-- fallback -> refuted for a parameter named like a builtin. Every one is
-- rechecked.
-- "21" (LAMBDA-BYTES-LEN-1): a "20" sidecar can carry a false all-proved
-- headline: a bytes[16] reached a bytes[32] parameter through an unannotated
-- lambda parameter or an untyped def-shell parameter, where no length
-- obligation is earned. Such a program is now refused at check; every one is
-- rechecked.
-- "22" (LAMBDA-BYTES-LEN-1 step 3): a "21" sidecar can carry a false all-proved
-- headline for a bytes[16] reaching a bytes[32] parameter in a lambda body
-- (F1-F4), and lacks the length caller obligations. Every one is rechecked.
-- "23" (NAME-RESOLVE-1 release 1): the verifier reads resolved builtin nodes,
-- and every evidence key that prints a type moved. fallback -> verified or
-- refuted: a call to a user function named rem is proved from its contract. A
-- JSON-AST op node outside the schema is refused at load. Every sidecar is
-- rechecked.
-- "24" (VERDICT-FIXES-1, MAP-LET-CAPTURE-1): a "23" sidecar can carry a false
-- proof. A let-bound map term was moved under a later binder that reuses a name
-- the term reads, so a map read saw the wrong value. verified -> fallback for
-- such a body. Every sidecar is rechecked.
-- "25" (SOUNDNESS-2, LAMBDA-USER-CALL-1): a "24" sidecar can carry a false
-- all-proved headline: a function argument of a user call that may stop (a
-- division, a hole or a partial match in a lambda, or unwrap by name) was
-- accepted unread. verified -> fallback for such a caller. Every sidecar is
-- rechecked.
checkerSoundnessVersion :: Text
checkerSoundnessVersion = "25"

-- | SAFE-ARG: reserved top-level sidecar key carrying 'checkerSoundnessVersion'.
reservedCheckerSoundnessKey :: Text
reservedCheckerSoundnessKey = "checker_soundness_version"

-- | TRUST-AXIOM: the epoch of the sealed-builtin axiom disclosure.
--
-- STAMPED UNCONDITIONALLY, and that is the whole point of it. The per-def
-- 'builtin_axioms' map is emitted only when non-empty, so its absence alone is
-- ambiguous: it means either "this function uses no sealed builtin" or "this
-- sidecar predates the disclosure". A reader that cannot tell those apart
-- reports "no axioms" for a function whose axioms are merely unrecorded, which
-- is the silence TRUST-AXIOM exists to close, reintroduced one level down.
--
-- This marker resolves it. Present means the writer recorded the set, so an
-- absent per-def entry means the function genuinely assumed none. Absent means
-- an older binary wrote the file and the set is UNKNOWN.
--
-- This is the 'checkerSoundnessVersion' pattern and deliberately NOT the
-- 'overflow_tainted' pattern. INT-1 read a missing field as "possibly tainted"
-- when the writer legitimately omitted it on normal records, so the trigger
-- fired on every record; see the commentary above 'sidecarNeedsRevalidation'.
-- A marker at FILE level costs one key per file instead of one per record.
axiomDisclosureVersion :: Text
axiomDisclosureVersion = "1"

-- | TRUST-AXIOM: reserved top-level key carrying 'axiomDisclosureVersion'.
reservedAxiomDisclosureKey :: Text
reservedAxiomDisclosureKey = "axiom_disclosure_version"

-- | TRUST-AXIOM: reserved top-level key, def name to sealed-builtin names.
reservedBuiltinAxiomsKey :: Text
reservedBuiltinAxiomsKey = "builtin_axioms"

-- | TRUST-PRE: save verified status PLUS a persisted top-level
-- 'caller_obligations' array. The obligation objects are pre-rendered 'Value's
-- (built with 'TrustReport.callerObligationJson') so this module keeps its lean
-- 'Syntax'-only dependency and the two surfaces share one shape. The array is
-- emitted unconditionally (even when empty) — a 'requires' is a static contract
-- property, so its ABSENCE for a given function is itself information, the
-- deliberate inverse of the non-persisted 'refuted' verdict.
saveVerifiedWith :: FilePath -> Map Name ContractStatus -> [Value] -> IO ()
saveVerifiedWith fp statuses obligations =
  saveVerifiedWithAxioms fp statuses obligations Map.empty >>= either throwIO pure

-- | TRUST-AXIOM: 'saveVerifiedWith' plus the per-def sealed-builtin axiom sets.
--
-- The map is emitted only when non-empty, so a bytes-free and map-free module's
-- sidecar keeps its previous shape apart from the one unconditional marker.
-- 'axiomDisclosureVersion' is what makes that omission readable; see its note.
--
-- SIDECAR-WRITE-FAIL-1: a file that cannot be written is a 'Left', so the
-- commands can still print their results. The two wrappers above throw it.
saveVerifiedWithAxioms
  :: FilePath -> Map Name ContractStatus -> [Value] -> Map Name [Text] -> IO (Either IOException ())
saveVerifiedWithAxioms fp statuses obligations axioms = do
  let path = verifiedPath fp
      pairs = [ AK.fromText k .= csToJSON cs | (k, cs) <- Map.toList statuses ]
      obKey = [ AK.fromText reservedCallerObligationsKey .= obligations ]
      -- SAFE-ARG: stamped UNCONDITIONALLY, which is what makes absence a sound
      -- "written by an older binary" signal in 'sidecarNeedsRevalidation'.
      csKey = [ AK.fromText reservedCheckerSoundnessKey .= checkerSoundnessVersion ]
      -- TRUST-AXIOM: likewise unconditional, for the same reason.
      adKey = [ AK.fromText reservedAxiomDisclosureKey .= axiomDisclosureVersion ]
      axKey = [ AK.fromText reservedBuiltinAxiomsKey
                  .= object [ AK.fromText n .= bs | (n, bs) <- Map.toList axioms ]
              | not (Map.null axioms) ]
  try $ BL.writeFile path (A.encode (object (pairs ++ obKey ++ csKey ++ adKey ++ axKey)))

-- | HASH-PRE-ASYM S4 (docs/design/hash-pre-asym-proposal.md Rev 3): after a
-- @verify@ that did not end SAFE, demote the positive records of the named
-- functions to @asserted@, in place. 'Nothing' names every function: the
-- failure could not be attributed. Every reserved top-level key and every other
-- record is kept as written. A missing or unreadable sidecar is left alone.
-- Returns the functions demoted. SIDECAR-WRITE-FAIL-1: when the file cannot be
-- written, 'Left' has those whose positive record is still in it, then those
-- whose record is not. The file is read again for this, because a write that
-- fails part way (a full disk) leaves a cut file, which holds no record.
--
-- A refuted verdict is still not persisted. What this removes is a positive
-- tier that the same run just contradicted, which an importer would otherwise
-- keep reading (measured on v0.27.1: docs/design/hash-pre-asym-witness.md, F2).
demotePositiveRecords :: FilePath -> Maybe (Set Name) -> IO (Either (IOException, [Name], [Name]) [Name])
demotePositiveRecords fp mFns = do
  let path = verifiedPath fp
  exists <- doesFileExist path
  if not exists then pure (Right []) else do
    bs <- BL.readFile path
    case A.decode bs of
      Just (Object top) -> do
        let reserved = [ reservedCallerObligationsKey, reservedCheckerSoundnessKey
                       , reservedAxiomDisclosureKey, reservedBuiltinAxiomsKey ]
            targeted k = k `notElem` reserved && maybe True (Set.member k) mFns
            positive er = case erDisplayLevel er of
              DLVerified _     -> True
              DLVerifiedLean _ -> True
              _                -> False
            demote er = er { erDisplayLevel = DLAsserted, erBodyFaithful = False
                           , erVerifiedHash = Nothing, erTerminationVerified = False }
            step (acc, hit) (key, val)
              | targeted (AK.toText key)
              , Just (cs, _) <- csFromJSONWarn val
              , any positive [ er | Just er <- [csPre cs, csPost cs] ] =
                  let dm = fmap (\er -> if positive er then demote er else er)
                      cs' = cs { csPre = dm (csPre cs), csPost = dm (csPost cs) }
                  in (KM.insert key (csToJSON cs') acc, AK.toText key : hit)
              | otherwise = (acc, hit)
            demoteAll o = reverse <$> foldl step (o, []) (KM.toList o)
            (top', names) = demoteAll top
        if null names
          then pure (Right [])
          else do
            written <- try (BL.writeFile path (A.encode (Object top')))
            case written of
              Right () -> pure (Right names)
              Left err -> do
                left <- try (BS.readFile path) :: IO (Either IOException BS.ByteString)
                let stillThere = case A.decodeStrict <$> left of
                      Left _                -> names  -- not known: the safe answer
                      Right (Just (Object o)) -> snd (demoteAll o)
                      Right _               -> []
                    (kept, gone) = partition (`elem` stillThere) names
                pure (Left (err, kept, gone))
      _ -> pure (Right [])

-- | TRUST-AXIOM: read the per-def sealed-builtin axiom sets from a sidecar.
--
-- 'Nothing' means the file carries no 'axiom_disclosure_version', so it was
-- written before the disclosure existed and the sets are UNKNOWN. A caller must
-- render that as unrecorded and never as "assumes nothing".
--
-- 'Just m' means the writer recorded them. A def absent from @m@ then genuinely
-- assumed no sealed-builtin axiom.
loadBuiltinAxioms :: FilePath -> IO (Maybe (Map Name [Text]))
loadBuiltinAxioms fp = do
  let path = verifiedPath fp
  exists <- doesFileExist path
  if not exists then pure Nothing else do
    bs <- BL.readFile path
    pure $ case A.decode bs of
      Just (Object o) | Just (String _) <- KM.lookup (AK.fromText reservedAxiomDisclosureKey) o ->
        Just $ case KM.lookup (AK.fromText reservedBuiltinAxiomsKey) o of
          Just (Object m) -> Map.fromList
            [ (AK.toText k, [ s | String s <- foldr (:) [] arr ])
            | (k, Array arr) <- KM.toList m ]
          _ -> Map.empty
      _ -> Nothing
