-- |
-- Module      : LLMLL.TypeCheck
-- Description : Bidirectional type checker for LLMLL v0.1.
--
-- Implements a simple bidirectional type checker that:
--   * Builds a type environment from top-level definitions
--   * Infers types for expressions bottom-up
--   * Checks types top-down against annotations
--   * Validates pre/post contract expressions are boolean
--   * Reports structured diagnostics for each error
--
-- Dependent types (TDependent) are partially supported: the constraint
-- expression is well-formedness checked but not evaluated at compile time.
module LLMLL.TypeCheck
  ( -- * Entry Points (GrammarMode is always the first argument)
    typeCheck
  , typeCheckModule
  , typeCheckWithCache
  , typeCheckStrict
  , typeCheckStrictWithCache
  , typeCheckStrictWithCacheAndStatus  -- ADMIT-VERIFIED (Option 2, seam 6)
    -- FQ-RESULT-SORT-1: report + tau_ret (effective return type per definition)
  , typeCheckStrictWithCacheAndStatusRet
  , typeCheckWithCacheRet
    -- GENERICS-1: the same checks, plus the generic site table.
  , typeCheckStrictWithCacheSites
  , typeCheckStrictWithCacheAndStatusRetSites
  , typeCheckWithCacheRetSites
    -- RET-RESOLVE: the Kleene pass over the recorded return-type map, and the
    -- two pure helpers it needs. Exported for the RR-*, SC*-*, CYC-* and
    -- KLEENE-* tests, which assert the pass's own output rather than the
    -- emitted constraint bytes.
  , resolveRetTypes
  , sccOf
  , preferConcreteInSCC
  , isBareWildcard
  , runSketch
    -- * Environment
  , TypeEnv
  , builtinEnv
  , spelledNames   -- aoc-sound1 step 12 (ADV11): the names a fn-typed or applied binder may not take
    -- XMOD-CTOR-1: Module.buildModuleEnv needs the same constructor bindings the
    -- local checker installs, so an importer can CONSTRUCT a value of an
    -- imported sum type and not merely match one.
  , collectConstructors
  , emptyEnv
  , seedCacheEnv   -- XMOD-SCOPE-BRIEF: qualified cache exports into a TypeEnv
  , extendEnv
    -- * Results
  , TypeCheckResult(..)
  , SketchResult(..)
  , SketchHole(..)
  , HoleStatus(..)
    -- * v0.3.5: Scope provenance for context-aware checkout (Phase C)
  , ScopeSource(..)
  , ScopeBinding(..)
    -- * v0.4: Invariant pattern registry (re-export)
  , InvariantSuggestion(..)
    -- * v0.5: U-Full internal exports (for direct unit testing)
  , structuralUnify
  , runTC
    -- ADMIT-SHARED: seeded variant, so a direct 'structuralUnify' test over an
    -- ALIASED fact-asserting type exercises a LIVE admissibility guard rather
    -- than one disabled by an empty 'tcAliasMap' (SA-19).
  , runTCWithAliases
    -- ADMIT-SHARED: exported so property A2 (@admits am (expandAlias t) ==
    -- admits am t@) tests the REAL expansion the call sites run, not a
    -- re-statement of it that could drift.
  , expandAlias
  , occursIn
  , TC
  ) where

import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as T
import Data.Maybe (mapMaybe, fromMaybe, isJust, isNothing, listToMaybe, catMaybes, maybeToList)
import Data.List (nub, partition, (\\))
import Data.Char (isDigit)
import qualified Data.Set as Set
import LLMLL.Builtin (retiredSpellings, builtinSpelling)  -- NAME-RESOLVE-1 A0, A1
import Control.Monad (forM_, forM, foldM, foldM_, when, unless, void, join, (>=>))
import LLMLL.InvariantRegistry (InvariantPattern, InvariantSuggestion(..), matchPatterns)
import Control.Monad.State.Strict

import LLMLL.Syntax
import LLMLL.Diagnostic
-- ADMIT-SHARED: the type-admissibility predicate the emitter's fact-injection
-- gates are built from. Importing it here (rather than mirroring it) is what
-- makes CR-01's defect class — checker guarding a narrower set than the emitter
-- asserts for — unrepresentable. Leaf module; no cycle with FixpointEmit, which
-- this module does not import.
import LLMLL.TypeAdmissibility (AliasMap, builtinAliases, sealedTypeNames, wildAssumeRejects, untypedRejects, bytesLenOf, isBytesTy, boolValuedMapTy, jsonTypeName, mentionsJson, noEqWitness, noOrdWitness, noKeyWitness, procSpecTypeName)
import LLMLL.HoleAnalysis (isNonLinear, buildCallGraph, extractCalls)
-- DEF-ADMIT-XMOD-1: the module-qualified graph, shared with the verify headline.
import LLMLL.CallGraph (qualifiedCallGraph, resolveIn, extractRefs, undischargedCycleMembers, callerClosure)
import LLMLL.RespFact (analyzeRespFacts, RespFactPlan(..))
import LLMLL.RegexPattern (validatePattern)
import LLMLL.Ffi (ffiImportErrors, ffiEntriesOf, ffiEntryNames, FfiEntry(..), lowerFfiType, ffiBoundaryMisuse, lowerBoundaryMisuse)
import LLMLL.PBT (canonicalExpr)
import LLMLL.BuildScope (closureOf, checkBuildScope, unresolvedQualifiedTypes, foreignQualifiedRefs, closureDecls, importsOf, longestModulePrefix, Decl(..), Namespace(..))
import Data.Graph (stronglyConnComp, SCC(..))

-- ---------------------------------------------------------------------------
-- Type Environment
-- ---------------------------------------------------------------------------

-- | Maps names to their types.
type TypeEnv = Map Name Type

-- | Built-in operators and stdlib functions, always in scope (LLMLL.md §13).
-- TVar "a" / TVar "b" stand for polymorphic type parameters;
-- compatibleWith (TVar _) _ = True so they unify with anything.
builtinEnv :: TypeEnv
builtinEnv = Map.fromList $
  -- §13.1 Arithmetic operators
  [ ("+",   TFn [TInt, TInt] TInt)
  , ("-",   TFn [TInt, TInt] TInt)
  , ("*",   TFn [TInt, TInt] TInt)
  , ("/",   TFn [TInt, TInt] TInt)
  , ("mod", TFn [TInt, TInt] TInt)
  -- §13.2 Comparison & equality (polymorphic — TVar matches any type)
  , ("=",   TFn [TVar "a", TVar "a"] TBool)
  , ("!=",  TFn [TVar "a", TVar "a"] TBool)
  , ("<",   TFn [TInt, TInt] TBool)
  , (">",   TFn [TInt, TInt] TBool)
  , ("<=",  TFn [TInt, TInt] TBool)
  , (">=",  TFn [TInt, TInt] TBool)
  -- §13.3 Logic
  , ("and", TFn [TBool, TBool] TBool)
  , ("or",  TFn [TBool, TBool] TBool)
  , ("not", TFn [TBool] TBool)
  , ("=>",  TFn [TBool, TBool] TBool)   -- IMPL-SUGAR: implication (bool → bool → bool)
  , ("<=>", TFn [TBool, TBool] TBool)   -- IMPL-SUGAR: biconditional
  -- §13.4 Pair / record
  -- U2-lite (v0.4): first/second retyped to require TPair argument.
  -- Before U-lite, these used TVar "p" (any type) because the checker couldn't
  -- express the pair constraint. With per-call-site substitution, TPair a b works.
  , ("pair",   TFn [TVar "a", TVar "b"] (TPair (TVar "a") (TVar "b")))
  , ("first",  TFn [TPair (TVar "a") (TVar "b")] (TVar "a"))
  , ("second", TFn [TPair (TVar "a") (TVar "b")] (TVar "b"))
  -- §13.5 List operations
  , ("list-empty",    TFn [] (TList (TVar "a")))
  , ("list-append",   TFn [TList (TVar "a"), TVar "a"] (TList (TVar "a")))
  , ("list-prepend",  TFn [TVar "a", TList (TVar "a")] (TList (TVar "a")))
  , ("list-contains", TFn [TList (TVar "a"), TVar "a"] TBool)
  , ("list-length",   TFn [TList (TVar "a")] TInt)
  , ("list-head",     TFn [TList (TVar "a")] (TResult (TVar "a") TString))
  , ("list-tail",     TFn [TList (TVar "a")] (TResult (TList (TVar "a")) TString))
  , ("list-map",      TFn [TList (TVar "a"), TFn [TVar "a"] (TVar "b")] (TList (TVar "b")))
  , ("list-filter",   TFn [TList (TVar "a"), TFn [TVar "a"] TBool] (TList (TVar "a")))
  , ("list-fold",     TFn [TList (TVar "a"), TVar "b", TFn [TVar "b", TVar "a"] (TVar "b")] (TVar "b"))
  , ("list-nth",      TFn [TList (TVar "a"), TInt] (TResult (TVar "a") TString))
  , ("range",         TFn [TInt, TInt] (TList TInt))
  -- LIST-SORT-1 (docs/design/collect-order-1-proposal.md). The sorted type is
  -- in O (int, string, bool, closed under pairs) or the call is the `check`
  -- error order-undefined ('checkOrdDefined'). list-sort-by takes a KEY
  -- function, list first as list-map, and is stable; Haskell's sortBy takes a
  -- comparator. No length axiom (LIST-LEN-AXIOM-1): a caller falls back.
  , ("list-sort",     TFn [TList (TVar "a")] (TList (TVar "a")))
  , ("list-sort-by",  TFn [TList (TVar "a"), TFn [TVar "a"] (TVar "k")] (TList (TVar "a")))
  , ("list-reverse",  TFn [TList (TVar "a")] (TList (TVar "a")))
  -- GENERIC-COMPARE-1 (docs/design/generics-proposal.md). -1, 0 or 1 by the
  -- order on O: numeric at int, false < true at bool, string-compare at
  -- string, lexicographic at a pair. The operand type is in O or the call is
  -- order-undefined ('checkOrdDefined'); at a rigid type parameter it needs
  -- `ord`. The verifier unfolds it at int and bool after specialization
  -- (compare%int, compare%bool); elsewhere a caller falls back.
  , ("compare",       TFn [TVar "a", TVar "a"] TInt)
  -- §13.6 String operations
  , ("string-length",   TFn [TString] TInt)
  , ("string-contains", TFn [TString, TString] TBool)
  , ("string-concat",   TFn [TString, TString] TString)
  , ("string-slice",    TFn [TString, TInt, TInt] TString)
  , ("string-char-at",  TFn [TString, TInt] TString)
  -- CHAR-CODE-1 (docs/design/byte-io-proposal.md Part 3). Each carries a pre.
  , ("string-code-at",  TFn [TString, TInt] TInt)
  , ("string-from-code", TFn [TInt] TString)
  -- BITWISE-1 (Part 5). Non-negative operands; the value comes first in a shift.
  , ("bit-and",         TFn [TInt, TInt] TInt)
  , ("bit-or",          TFn [TInt, TInt] TInt)
  , ("bit-xor",         TFn [TInt, TInt] TInt)
  , ("bit-shl",         TFn [TInt, TInt] TInt)
  , ("bit-shr",         TFn [TInt, TInt] TInt)
  , ("string-split",    TFn [TString, TString] (TList TString))
  , ("string-trim",     TFn [TString] TString)
  , ("string-concat-many", TFn [TList TString] TString)
  , ("regex-match",     TFn [TString, TString] TBool)
  -- REGEX-CAPTURE-1 / REGEX-CASE-1 (docs/design/regex-capture-case-proposal.md).
  -- Pattern first, as regex-match. Outside Sigma_auto: a caller falls back.
  , ("regex-find",      TFn [TString, TString] (TList TString))
  , ("regex-find-all",  TFn [TString, TString] (TList (TList TString)))
  , ("regex-spans",     TFn [TString, TString] (TList (TPair TInt TInt)))
  -- REGEX-REPLACE-1 (docs/design/collect-order-1-proposal.md, settled
  -- decision 1): pattern, subject, replacement. The regex rule (pattern
  -- first, subject second) with the replacement last. The replacement is
  -- literal text, and a computed invalid pattern answers the subject.
  , ("regex-replace-all", TFn [TString, TString, TString] TString)
  , ("string-lower",    TFn [TString] TString)
  , ("string-upper",    TFn [TString] TString)
  -- STR-ORDER-1 (docs/design/collect-order-1-proposal.md). -1, 0 or 1 in
  -- code-point order. `<` stays int-only: a string `<` would hand FixpointEmit
  -- a QF-LIA operator at sort Str. Outside Sigma_auto: a caller falls back.
  , ("string-compare",  TFn [TString, TString] TInt)
  -- PATH-NORM-1 (docs/design/g7-tooling-builtins-proposal.md section 1).
  -- Lexical POSIX normalization, pure and total. It reads no filesystem, so a
  -- symlink before a ".." is not resolved; the spec says so. Not a wasi. name
  -- and not proc-, so a `def` may call it and falls back to asserted, the
  -- string-lower precedent.
  , ("path-normalize",  TFn [TString] TString)
  , ("string-empty?",   TFn [TString] TBool)
  -- §13.7 Numeric utilities
  , ("int-to-string",  TFn [TInt] TString)
  , ("string-to-int",  TFn [TString] (TResult TInt TString))
  , ("abs",            TFn [TInt] TInt)
  , ("min",            TFn [TInt, TInt] TInt)
  , ("max",            TFn [TInt, TInt] TInt)
  -- §13.8 Result helpers
  , ("ok",         TFn [TVar "a"] (TResult (TVar "a") (TVar "e")))
  , ("err",        TFn [TVar "e"] (TResult (TVar "a") (TVar "e")))
  , ("is-ok",      TFn [TResult (TVar "a") (TVar "e")] TBool)
  , ("unwrap",     TFn [TResult (TVar "a") (TVar "e")] (TVar "a"))
  , ("unwrap-or",  TFn [TResult (TVar "a") (TVar "e"), TVar "a"] (TVar "a"))
  -- §13.9 Standard command constructors (require capability imports, but sigs are known)
  , ("wasi.io.stdout",     TFn [TString] (TCustom "Command"))
  , ("wasi.io.stderr",     TFn [TString] (TCustom "Command"))
  , ("wasi.http.response", TFn [TInt, TString] (TCustom "Command"))
  , ("wasi.http.post",     TFn [TString, TString] (TCustom "Command"))
  -- HTTP-GET-1. (wasi.http.get url dest): fetch url and write the body to dest
  -- as BYTES, never decoded; RNone on a 2xx with the COMPLETE body renamed onto
  -- dest, RErr otherwise with dest unchanged. Realized in the generated program
  -- with http-client + http-client-tls, and the body, its imports and the four
  -- package.yaml entries are emitted ONLY for a program that calls it
  -- (CodegenHs.usesHttpGet), so every other program keeps the 33-package
  -- closure. A LITERAL url that does not begin with http:// or https:// is a
  -- type error at the EApp site below (the ENV-READ-1 literal-rule shape).
  -- Design: docs/design/http-get-1-proposal.md.
  , ("wasi.http.get",      TFn [TString, TString] (TCustom "Command"))
  , ("wasi.fs.read",       TFn [TString] (TCustom "Command"))
  , ("wasi.fs.write",      TFn [TString, TString] (TCustom "Command"))
  -- BYTES-READ-1 / BYTES-WRITE-1 (BYTE-IO step 3). The byte channel beside the
  -- UTF-8 text pair above: read-bytes delivers RBytes (never decoded), RErr on
  -- any IO failure; write-bytes overwrites and delivers RNone. The path comes
  -- first, as in wasi.fs.write, and the payload types differ, so a reversed
  -- call is a type error. Both land under the existing wasi.fs capability.
  , ("wasi.fs.read-bytes",  TFn [TString] (TCustom "Command"))
  , ("wasi.fs.write-bytes", TFn [TString, TBytesU] (TCustom "Command"))
  -- Byte stdio, :mode cli only. stdin-bytes is nullary, so it binds as a VALUE
  -- (the wasi.proc.args shape); it delivers all of standard input on RBytes,
  -- and RBytes of length 0 once standard input is consumed. stdout-bytes
  -- writes to the one stdout handle the text writer uses, so the two
  -- interleave in command order. Outside :mode cli both publish RErr at run
  -- time; 'checkByteStdioConsole' refuses the case check can see.
  , ("wasi.io.stdin-bytes",  TCustom "Command")
  , ("wasi.io.stdout-bytes", TFn [TBytesU] (TCustom "Command"))
  , ("wasi.fs.delete",     TFn [TString] (TCustom "Command"))
  -- FS-RMDIR-1. Removes a directory, EMPTY ONLY. Recursive deletion is
  -- deliberately not implemented; see the runtime body in CodegenHs for why.
  -- Idempotent on a missing path, matching wasi.fs.delete's convention, so a
  -- caller clearing scratch state before a run does not have to probe first.
  -- RErr when the directory is NOT EMPTY, and RErr when the path is a FILE:
  -- neither is silently treated as success. Lands under the existing wasi.fs
  -- capability (extractWasiNamespace takes the first two dotted segments) and
  -- joins the existing EFsWrite label, so Sigma_eff stays seven-wide.
  , ("wasi.fs.rmdir",      TFn [TString] (TCustom "Command"))
  -- FS-COPY-1. Byte-faithful copy, delivering RNone. No new Response arm and no
  -- new capability namespace: extractWasiNamespace takes the first two segments,
  -- so this lands under the existing `wasi.fs` capability with exactly the
  -- authority the read/write pair already grants. It exists because the text
  -- channel LOSES bytes that are not valid UTF-8, so read-then-write cannot
  -- express a copy of a binary artifact at all (measured: RErr on byte 0xFF
  -- under UTF-8). Design record: `docs/design/driver-ll-phase4-proposal.md` §8.
  , ("wasi.fs.copy",       TFn [TString, TString] (TCustom "Command"))
  -- CAP-PROC (first operation, pulled forward into EFFECT-RESP's release): a
  -- directory listing. It is here rather than in Phase 2 because it is the sole
  -- producer of the RList arm below, and an arm no command can produce would be
  -- declared surface with no runtime.
  --
  -- CAP-1 does NOT discriminate the capability verb. checkWasiCapability tests
  -- `importPath imp == ns` and never reads importCapability, so this name lands
  -- with exactly the authority wasi.fs.read has today and `(capability list …)`
  -- would parse (Parser.hs pCapKind's CapCustom fallthrough) and be ignored.
  -- Deliberately not faked here; routed as CAP-1-REAL.
  , ("wasi.fs.list",       TFn [TString] (TCustom "Command"))
  -- CAP-PROC Phase 2, four operations. Each has a runtimePreamble body and a
  -- primEffect clause landing ABOVE ObligationAssembly's `wasi.` fallthrough;
  -- without the clause each would silently report ⊤ and every caller's
  -- effect_summary would go vacuous (primEffect is exported for exactly that
  -- regression).
  --
  -- wasi.proc.run is exec/argv, NOT a shell string. The split is what makes the
  -- executable a syntactic constant a reader can enumerate from the module
  -- header; it removes shell metacharacter interpretation as a category. It
  -- BOUNDS NOTHING: the argument vector is unconstrained, and where the granted
  -- program interprets its arguments as instructions the authority delivered
  -- through argv is unbounded. The property is auditability, not authority
  -- bounding, and no capability check is enforced here (CAP-1-REAL).
  -- Parameters: executable, argv, cwd, stdout path, stderr path, timeout secs,
  -- STDIN PATH. The timeout is in the signature because a budget overrun must
  -- be a value (RErr), not a hang.
  --
  -- PROC-STDIN-1. The stdin path sits AFTER the Int, and the placement is a
  -- decision rather than an accident. LLMLL.md:2536 records that the trailing
  -- string parameters all type-check in any permutation. `stdin-path` and
  -- `stdout-path` differ by one character and name opposite directions, so
  -- their transposition is the most probable error a writer makes here. The
  -- Int at position 6 makes exactly that transposition a type error. Grouping
  -- the four paths together would make it type-check instead.
  --
  -- "/dev/null" means no input, which is the spelling refutecrux.llmll already
  -- uses for the two output paths. NO equality rule applies to this path; see
  -- the note in CodegenHs.hs.
  , ("wasi.proc.run",      TFn [TString, TList TString, TString, TString, TString, TInt, TString]
                               (TCustom "Command"))
  -- PROC-BOUNDARY-1 half one: the process argument vector.
  --
  -- Nullary, so it binds as a VALUE (the wasi.clock.monotonic shape below), and
  -- it lands on the EXISTING RList arm rather than a sixth one. CAP-PROC's
  -- admissibility rule states that needing a new arm is the signal EFFECT-RESP's
  -- arm set was wrong; a vector of strings is what RList already carries, so
  -- there is nothing to admit and the Response sum does not move.
  --
  -- Namespace is wasi.proc (extractWasiNamespace takes the first two segments),
  -- so it rides the capability import wasi.proc.run already opens. As with every
  -- other name here, CAP-1 does not discriminate the verb (CAP-1-REAL).
  --
  -- It needs NO grammar and NO def-main change: RC-3 already routes :init's
  -- command into the first response (CodegenHs.hs:1594-1597), so a program that
  -- wants argv issues this as :init's command and matches RList on r0. :init's
  -- arity does not move, so every shipped console program keeps working.
  , ("wasi.proc.args",     TCustom "Command")
  -- Nullary: binds as a VALUE, not a 0-arg function, matching the RNone
  -- convention below and COMP-3b-general's treatment of nullary constructors.
  , ("wasi.clock.monotonic", TCustom "Command")
  , ("wasi.fs.mkdir",      TFn [TString] (TCustom "Command"))
  -- Takes a PATH, not bytes, and hashes inside the sealed builtin. It cannot be
  -- a pure `sha256 : bytes[n] -> ...` on the sha1 precedent: bytes[n] needs a
  -- literal length at the type level and a file's length is not statically
  -- known (effect-response-channel-proposal.md:402-404, the same reason there
  -- is no RBytes arm). Reading via wasi.fs.read first would hash decoded TEXT,
  -- not the file's bytes, and the driver uses this digest as a resume gate.
  , ("wasi.fs.sha256",     TFn [TString] (TCustom "Command"))
  -- FS-STAT-1. The artifact's age in SECONDS, on the RCode arm. A negative
  -- computed age answers RErr and is NOT clamped to zero: clamping reports
  -- MAXIMAL FRESHNESS to a liveness check, so the one input that should make
  -- `liveness.advancing` abstain would become its strongest evidence of
  -- progress. That is SKIP-SILENT-1's class. The clamp was withdrawn by
  -- `fs-capability-trio-proposal.md` Rev 2 section 4.
  --
  -- Carries ENonDet as well as EFsRead, because an age changes with the clock
  -- even when the filesystem does not move. `wasi.fs.exists` below does NOT.
  --
  -- Its RCode payload declares {v : int | v >= 0} in LLMLL.RespFact. The fact
  -- holds because the negative case never reaches the arm, NOT because a clamp
  -- rewrote the value. It is a codegen-faithfulness AXIOM, so it is disclosed
  -- rather than proved; see RespFact's FactCodegen.
  , ("wasi.fs.stat",       TFn [TString] (TCustom "Command"))
  -- FS-EXISTS-1. A three-way presence answer on the RText arm, one of
  -- "absent", "file", "dir", "symlink". SHARES ONE PROBE with wasi.fs.stat
  -- above: the same getModificationTime call answers presence and age.
  --
  -- The kind is RText and NOT RCode. RCode already carries exit statuses,
  -- monotonic nanoseconds and now ages; adding a kind enum would make RCode 0
  -- mean exit success, zero nanoseconds, age zero AND path absent. One meaning
  -- per arm is the benefit and a string comparison is the cost.
  --
  -- `doesFileExist` is the WRONG primitive and Rev 2 killed it: it answers
  -- False for a file that exists and cannot be reached, conflating undecidable
  -- with absent. getModificationTime classified through System.IO.Error gives
  -- the three-way answer using `base` alone, so there is no `unix` dependency
  -- and no POSIX-only restriction.
  --
  -- DISCLOSED, not asserted: this probe answers about a directory the program
  -- cannot enumerate. Under a parent at mode 0111 the probe answers and
  -- wasi.fs.list on that same parent fails, so it is NOT a subset of listing.
  -- Rev 1 claimed the subset relation and running the argument refuted it.
  , ("wasi.fs.exists",     TFn [TString] (TCustom "Command"))
  -- ENV-READ-1. Reads one environment variable. New namespace `wasi.env`;
  -- extractWasiNamespace (:1878) takes the first two segments, so it derives
  -- with no change to that function.
  --
  -- UNARY, and the justification is least privilege, NOT CAP-NULLARY-1. A call
  -- names one variable, so the authority it exercises is one variable. An
  -- earlier revision of the proposal argued from CAP-NULLARY-1 (a nullary
  -- builtin never reaches checkWasiCapability, which fires only from the EApp
  -- case at :2072). That is true and it is the wrong ground: choosing a
  -- builtin's type so a traversal reaches a check is a compiler artifact. This
  -- shape survives a CAP-NULLARY-1 fix.
  --
  -- Delivers RText on a set variable and RErr on an unset one. It NEVER answers
  -- the empty string for absence: a variable can be set AND empty, and RErr is
  -- what separates that state from unset. The precedent is JSON-SCALAR-1, where
  -- a builtin answering "" for absence dropped 50 flags silently and the program
  -- still type-checked and verified.
  --
  -- Three side conditions, all fail-closed. checkStatement (SImport) refuses
  -- :deterministic true on this namespace (:1692). inferExpr refuses a literal
  -- name that is empty or contains "=" (:2072 area). A COMPUTED name keeps the
  -- conflation those two catch; the limit is stated rather than hidden, and
  -- Spec.hs ER-14 pins it.
  , ("wasi.env.get",       TFn [TString] (TCustom "Command"))
  -- LIST-KIND-1 (g7-tooling-builtins-proposal.md section 2). wasi.fs.list with a
  -- kind per entry, on the EXISTING RList arm: "f ", "d ", "l " or "o " and the
  -- name. A new Response arm would break every exhaustive match on Response.
  -- The kind is decided WITHOUT following a symlink, so a dangling link is "l"
  -- and a FIFO is "o" (wasi.fs.exists answers "absent" and "file" there).
  , ("wasi.fs.list-kinds", TFn [TString] (TCustom "Command"))
  -- FS-SIZE-1 (collect-order-1-proposal.md). A regular file's size in BYTES, on
  -- the RCode arm. It FOLLOWS a symlink (getFileStatus, not the lstat that
  -- list-kinds uses), so a link to a file answers the target's size and a
  -- dangling link answers RErr. A target that is not a regular file (a
  -- directory, a FIFO, a device) answers RErr: it is never opened, so a FIFO
  -- cannot block. It needs search permission on the parent only, not read
  -- permission on the file.
  --
  -- Its RCode payload declares {v : int | v >= 0} in LLMLL.RespFact
  -- (codegen-determined). The fact holds because only a regular file's size
  -- reaches the arm, and that is never negative; it is DISCLOSED, not proved.
  , ("wasi.fs.size",       TFn [TString] (TCustom "Command"))
  -- PROC-ENV-1 / PROC-REDIRECT-1 (section 3). The settled env-channel rule
  -- forbids an eighth positional on wasi.proc.run and an ambient wasi.env.set,
  -- so the environment travels in a sealed ProcSpec beside the redirections.
  -- wasi.proc.run is unchanged. Each redirection is set by NAME, so the
  -- stdout/stderr permutation run admits is gone, and the merge is an
  -- operation (proc-stderr-to-stdout) instead of string equality.
  , ("wasi.proc.exec",     TFn [TString, TList TString, TCustom procSpecTypeName]
                               (TCustom "Command"))
  -- The seven ProcSpec builders. Pure: each answers a new value, so strict
  -- immutability holds. All def-shell only, through the proc- prefix in
  -- 'coreExcludedBuiltins', on the json- precedent.
  , ("proc-spec",              TFn [TInt] (TCustom procSpecTypeName))
  , ("proc-cwd",               TFn [TCustom procSpecTypeName, TString] (TCustom procSpecTypeName))
  , ("proc-stdin",             TFn [TCustom procSpecTypeName, TString] (TCustom procSpecTypeName))
  , ("proc-stdout",            TFn [TCustom procSpecTypeName, TString] (TCustom procSpecTypeName))
  , ("proc-stderr",            TFn [TCustom procSpecTypeName, TString] (TCustom procSpecTypeName))
  , ("proc-stderr-to-stdout",  TFn [TCustom procSpecTypeName] (TCustom procSpecTypeName))
  , ("proc-env",               TFn [TCustom procSpecTypeName, TString, TString] (TCustom procSpecTypeName))
  , ("seq-commands",       TFn [TCustom "Command", TCustom "Command"] (TCustom "Command"))
  -- EFFECT-RESP (RC-1): the response channel's four constructors.
  --
  -- Response is COMPILER-SUPPLIED, not program-declared, because the response
  -- alphabet is a function of the COMMAND alphabet and the command alphabet is
  -- sealed in this very list (§13.9 above). A program cannot introduce a
  -- command, so it cannot need an arm; program-declaration would admit dead
  -- arms no command produces and omit arms some command does.
  --
  -- The arms' TYPE (the four-way sum) lives in 'builtinAliases' below, not
  -- here: this map is the VALUE namespace. Both are needed. Without the value
  -- bindings '(RText "x")' is an unknown function; without the alias entry
  -- 'checkExhaustive' cannot see the constructor set and a 'match' missing an
  -- arm passes silently.
  --
  -- Nullary RNone binds as a VALUE rather than a 0-arg function, matching the
  -- COMP-3b-general convention 'collectConstructors' applies to user sum types.
  , ("RNone",              TCustom "Response")
  , ("RText",              TFn [TString] (TCustom "Response"))
  , ("RCode",              TFn [TInt]    (TCustom "Response"))
  , ("RErr",               TFn [TString] (TCustom "Response"))
  -- Fifth arm, settled Rev 5. Sole producer is wasi.fs.list above. A listing is
  -- the one Phase 2 result shape that fails the file-indirection test: it cannot
  -- be persisted and re-read without inventing a delimiter, and a filename may
  -- contain a newline.
  , ("RList",              TFn [TList TString] (TCustom "Response"))
  -- BYTES-READ-1: the sixth arm. Producers are wasi.fs.read-bytes and
  -- wasi.io.stdin-bytes. The payload is the unsized bytes type.
  , ("RBytes",             TFn [TBytesU] (TCustom "Response"))
  -- §13.11 Cryptographic operations (v0.6.1)
  -- Opaque primitives backed by real Haskell crypto in preamble.
  -- Correctness is outside the decidable fragment — classified as Asserted.
  , ("hmac-sha1",          TFn [TBytes 20, TBytes 20] (TBytes 20))
  , ("sha1",               TFn [TBytes 20] (TBytes 20))
  -- §13.12 Bytes / map operations (Lever A stage A0).
  -- Typing is special-cased in inferArrayOp (a bytes[n] length is an Int, not
  -- a type variable, and map keys carry the {int,string} key gate — neither is
  -- expressible as a TVar signature). These entries serve name-membership
  -- (callee admissibility, brief/report vocabulary) and map-empty's fully
  -- generic constructor path. Verification-inert at this stage: none of these
  -- names is reflected by FixpointEmit, so bodies/contracts mentioning them
  -- take today's fallback routing unchanged.
  , ("bytes-length", TFn [TVar "bs"] TInt)
  , ("bytes-get",    TFn [TVar "bs", TInt] TInt)
  , ("bytes-set",    TFn [TVar "bs", TInt, TInt] (TVar "bs"))
  , ("bytes-zero",   TFn [] (TVar "bs"))
  -- BYTES-UNSIZED-1 (byte-io-proposal Rev 2, Part 4): the nine new operations.
  -- bytes-length / bytes-get / bytes-set above also take the unsized `bytes`
  -- (inferArrayOp). bytes-widen is typed in inferArrayOp too, because its
  -- argument is `bytes[n]` for any n, which no signature here can say; its
  -- entry serves name membership only. The other eight type through these
  -- ordinary signatures: they take and give the unsized type only, so a
  -- `bytes[n]` value reaches them through an explicit bytes-widen. bytes-make
  -- takes the length first. bytes-from-list and bytes-to-string answer a
  -- Result: Error carries the index of the first byte out of 0..255, or the
  -- offset of the first invalid UTF-8 sequence.
  , ("bytes-make",        TFn [TInt, TInt] TBytesU)
  , ("bytes-slice",       TFn [TBytesU, TInt, TInt] TBytesU)
  , ("bytes-concat",      TFn [TBytesU, TBytesU] TBytesU)
  , ("bytes-concat-many", TFn [TList TBytesU] TBytesU)
  , ("bytes-from-list",   TFn [TList TInt] (TResult TBytesU TInt))
  , ("bytes-to-list",     TFn [TBytesU] (TList TInt))
  , ("bytes-widen",       TFn [TVar "bs"] TBytesU)
  , ("bytes-from-string", TFn [TString] TBytesU)
  -- BYTES-TABULATE-1 (image-library-proposal Rev 3, Part B): variadic,
  -- (bytes-tabulate n gen a1 ... ak). This nominal signature (no extra
  -- arguments) serves name membership only: admission, reserved names, the
  -- agent spec and the parity gate. inferArrayOp types every call.
  , ("bytes-tabulate",    TFn [TInt, TFn [TInt] TInt] TBytesU)
  , ("bytes-to-string",   TFn [TBytesU] (TResult TString TInt))
  , ("map-has",     TFn [TMap (TVar "k") (TVar "v"), TVar "k"] TBool)
  , ("map-get",      TFn [TMap (TVar "k") (TVar "v"), TVar "k"] (TVar "v"))
  , ("map-put",      TFn [TMap (TVar "k") (TVar "v"), TVar "k", TVar "v"] (TMap (TVar "k") (TVar "v")))
  , ("map-empty",    TFn [] (TMap (TVar "k") (TVar "v")))
  -- MAP-ITER-1 (docs/design/collect-order-1-proposal.md): typed by
  -- inferArrayOp like the three above. Outside mapOpNames, so a body that
  -- calls either falls back whole (never partly reflected).
  , ("map-keys",     TFn [TMap (TVar "k") (TVar "v")] (TList (TVar "k")))
  , ("map-entries",  TFn [TMap (TVar "k") (TVar "v")] (TList (TPair (TVar "k") (TVar "v"))))
  -- §13.13 JSON (JSON-1). Thirteen operations over a SEALED OPAQUE carrier.
  --
  -- 'Json' is TCustom jsonTypeName with NO builtinAliases entry, deliberately:
  -- it has no TSumType body, it never resolves, and it lowers to an opaque FQ
  -- sort exactly as list[a] lowers to Lst (FixpointEmit.hs:2419). No name below
  -- is reflected by FixpointEmit, so a body or contract mentioning one takes
  -- today's fallback routing unchanged -- the bytes/map precedent above.
  --
  -- Every one of these is in 'coreExcludedBuiltins': def-shell only. The reason
  -- is NOT opacity. Measured, a `def` matching a list-carrying datatype arm also
  -- lands at body-fallback (FixpointEmit.hs:2500, "the deliberate final
  -- boundary"), so a matchable seven-constructor Json would produce the same
  -- verdict. What the exclusion buys FOR THIS POPULATION is that the fallback
  -- is explicit at the type-check gate instead of silent at the emitter.
  --
  -- READ THAT AS SCOPED TO json-/wasi., NOT AS A GENERAL PRINCIPLE. It holds
  -- here because the fallback is unconditional for these names: a `def`
  -- touching JSON structure falls back under any encoding. It does NOT
  -- generalize to the rest of 'builtinEnv', and reading it as though it did
  -- produces a finding that does not survive measurement (it was filed once).
  -- At v0.14.82, 37 of builtinEnv's 93 names are outside both json-/wasi. and
  -- FixpointEmit's reflected set, so a `def` calling one falls back with no
  -- check-time diagnostic -- and FIVE of them are in 'trustedPrelude' by
  -- deliberate design: 'list-head', 'list-tail', 'string-concat',
  -- 'int-to-string' and 'pair' each land a caller at body-fallback, measured.
  -- 'trustedPrelude' is a CORE-MEMBERSHIP set, not a body-faithfulness set;
  -- ':778' says so ("no body-faithful VC required"). Admission and
  -- body-faithfulness were never coupled.
  --
  -- What actually gates the fallback is composition, not names. The moment a
  -- fallback `def` is CALLED from another `def`, 'checkCalleeAdmissibility'
  -- rejects the caller at `llmll check`, cold, exit 1, via
  -- 'mkCoreMembershipViolation' (':887'). Only a LEAF that nothing calls is
  -- undiagnosed, and it is in no trust closure by construction;
  -- '--strict-verified-core' covers even that, totally, over all 37 rather
  -- than over a hand-listed few. Do not "fix" the gap by adding list-filter /
  -- list-map / list-fold here: that gates 3 of 37 and implies the other 34 are
  -- covered.
  --
  -- NUMBERS ARE LEXEMES. json-parse stores a number's source text and
  -- json-serialize emits it unchanged, so no float ever enters the surface and
  -- no float-formatting rule is owed. json-get-int is strict on "1.0": it
  -- denotes an integral value but is not an integer lexeme, and silent
  -- narrowing is the worse failure.
  , ("json-parse",      TFn [TString] (TResult (TCustom jsonTypeName) TString))
  , ("json-serialize",  TFn [TCustom jsonTypeName] TString)
  , ("json-get",        TFn [TCustom jsonTypeName, TString]
                            (TResult (TCustom jsonTypeName) TString))
  , ("json-get-string", TFn [TCustom jsonTypeName, TString] (TResult TString TString))
  , ("json-get-int",    TFn [TCustom jsonTypeName, TString] (TResult TInt TString))
  , ("json-get-bool",   TFn [TCustom jsonTypeName, TString] (TResult TBool TString))
  -- Returns the number's SOURCE LEXEME as a string, which is the only
  -- observation of a non-integral number the surface offers. Rev 3 dropped this
  -- on the ground that the ported spine reads no float; that is true of stage E
  -- as a stage and false of Phase 3's acceptance clause, which reproduces
  -- self_test()'s six pinned results and four of them are floats
  -- (rfc_to_implementation.py:1405-1409). Without it the LLMLL driver can
  -- produce the artifact but not check it, and the check falls back to Python.
  --
  -- The lexeme, not a float: comparing against a literal is then STRLIT string
  -- equality, which reflects into Sigma_auto, where float equality does not
  -- (LLMLL.md:289). The acceptance check lands inside the fragment.
  , ("json-get-number", TFn [TCustom jsonTypeName, TString] (TResult TString TString))
  , ("json-array",      TFn [TCustom jsonTypeName]
                            (TResult (TList (TCustom jsonTypeName)) TString))
  -- JSON-SCALAR-1: the projection family, which is the field family MINUS THE
  -- KEY. `json-array` above was its only member for four releases, so an
  -- element of a `json-array` could be iterated but never read: the four
  -- injections had no inverse and `["--strict"]` could only be recovered by
  -- serializing the element and stripping the quotes `json-serialize` renders.
  --
  -- That workaround is not merely verbose, it is WRONG, and measurably: the
  -- emitted `jsonQuote` escapes every character above '~' as \uXXXX
  -- (CodegenHs.hs), so a flag containing a non-ASCII character comes back as
  -- six literal characters. It is also silent -- `(json-get-string x "")` on a
  -- scalar answers `ok ""`, not `err` -- which is how the refute-crux port ran
  -- its entire corpus with every flag dropped and no gate saw it.
  --
  -- Result-valued rather than ""-on-failure for exactly that reason: the whole
  -- cost of the defect was that its failure was indistinguishable from an empty
  -- string. Together with json-array these partition Json's shapes: no input
  -- satisfies two of them.
  , ("json-as-string",  TFn [TCustom jsonTypeName] (TResult TString TString))
  -- Strict on "1.0" on the same ground as json-get-int above, and stated again
  -- here because a reader arriving at the projection family should not have to
  -- infer it: an integral-valued float is not an integer lexeme, and silent
  -- narrowing is the worse failure.
  , ("json-as-int",     TFn [TCustom jsonTypeName] (TResult TInt TString))
  , ("json-as-bool",    TFn [TCustom jsonTypeName] (TResult TBool TString))
  -- The lexeme, mirroring json-get-number, and inside Sigma_auto for the same
  -- reason: a comparison against a literal is STRLIT string equality.
  , ("json-as-number",  TFn [TCustom jsonTypeName] (TResult TString TString))
  -- Nullary: binds as a VALUE, not a 0-arg function, matching wasi.clock.monotonic
  -- and RNone above and COMP-3b-general's treatment of nullary constructors.
  , ("json-object",     TCustom jsonTypeName)
  , ("json-set",        TFn [TCustom jsonTypeName, TString, TCustom jsonTypeName]
                            (TResult (TCustom jsonTypeName) TString))
  -- Four MONOMORPHIC injections rather than one polymorphic `json-of : a -> Json`:
  -- a TVar signature would unify with Command -> Json and Json -> Json.
  , ("json-of-string",  TFn [TString] (TCustom jsonTypeName))
  , ("json-of-int",     TFn [TInt] (TCustom jsonTypeName))
  , ("json-of-bool",    TFn [TBool] (TCustom jsonTypeName))
  , ("json-of-list",    TFn [TList (TCustom jsonTypeName)] (TCustom jsonTypeName))
  ]

emptyEnv :: TypeEnv
emptyEnv = builtinEnv

-- EFFECT-RESP: the TYPE half of the sealed 'Response' (its four-arm 'TSumType'
-- body) lives in 'LLMLL.TypeAdmissibility.builtinAliases', imported above,
-- because 'FixpointEmit' needs the same entry and imports TypeAdmissibility but
-- not this module. It is seeded into 'tcAliasMap' at every 'TCState'
-- construction site below.

-- | Seed a TypeEnv with every cache module's exports under their qualified
-- names ('lib.double'). The statement walk's SOpen handler then adds bare
-- aliases (with 'SrcOpenImport' provenance) for '(open ...)'-ed modules —
-- qualified names must be present FIRST for that injection to find them.
-- Shared by the sketch paths ('typecheck --sketch' and the checkout brief,
-- XMOD-SCOPE-BRIEF) so both see the same cross-module scope.
seedCacheEnv :: TypeEnv -> ModuleCache -> TypeEnv
seedCacheEnv = Map.foldlWithKey' seedOne
  where
    seedOne acc path menv =
      let prefix = T.intercalate "." path <> "."
      in Map.union (Map.mapKeys (prefix <>) (meExports menv)) acc

extendEnv :: Name -> Type -> TypeEnv -> TypeEnv
extendEnv = Map.insert

-- ---------------------------------------------------------------------------
-- Sketch Mode Types (Phase 2c)
-- ---------------------------------------------------------------------------

-- | Status of a named hole after sketch inference.
data HoleStatus
  = HoleTyped Type          -- ^ constraint successfully resolved to a concrete type
  | HoleAmbiguous Type Type -- ^ conflicting constraints (first vs second observed)
  | HoleUnknown             -- ^ no constraint reached this hole
  deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- v0.3.5: Scope provenance for context-aware checkout (Phase C)
-- ---------------------------------------------------------------------------

-- | Classification of where a scope binding originated.
-- The Ord instance gives truncation priority: lower ordinal = higher priority
-- = truncated last. SrcParam < SrcLetBinding < SrcMatchArm < SrcOpenImport.
data ScopeSource
  = SrcParam
  | SrcLetBinding
  | SrcMatchArm
  | SrcOpenImport
  deriving (Show, Eq, Ord)

-- | A binding in the typing environment with its provenance tag.
data ScopeBinding = ScopeBinding
  { sbType   :: Type
  , sbSource :: ScopeSource
  , sbDef    :: Maybe Expr   -- ^ OBLIG-1 v2a: the RHS expr for a let-binding
                             -- ('SrcLetBinding'), for surfacing the definitional
                             -- equality (= y e); 'Nothing' for params/match-arms.
  } deriving (Show, Eq)

-- | A named hole with its inferred status, RFC 6901 JSON Pointer location,
-- and the local typing context (Γ delta) captured at the hole site.
data SketchHole = SketchHole
  { shName    :: Name       -- ^ hole name with \"?\" prefix (e.g. \"?win_message\")
  , shStatus  :: HoleStatus
  , shPointer :: Text       -- ^ RFC 6901 JSON Pointer (e.g. \"/statements/3/body/else\")
  , shEnv     :: Map Name ScopeBinding  -- ^ v0.3.5: Γ delta (tcEnv \\ builtinEnv) with provenance
  , shHyps    :: [Expr]     -- ^ OBLIG-1 v2b: match-scrutinee case hypotheses on the
                            -- hole's path, outermost match first (e.g. @(= s (Ctor x))@).
  } deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Type Checker Monad
-- ---------------------------------------------------------------------------

data TCState = TCState
  { tcEnv          :: TypeEnv
  , tcErrors       :: [Diagnostic]
  , tcAliasMap     :: Map Name Type   -- ^ alias name → structural body (from STypeDef)
  , tcCurrentFn    :: Maybe Name      -- ^ enclosing def-logic/letrec name
  , tcIsLetrec     :: Bool            -- ^ True when inside a letrec (has explicit :decreases)
  -- Sketch mode (Phase 2c --sketch)
  , tcSketchMode   :: Bool            -- ^ True when called from runSketch
  , tcHoles        :: [SketchHole]    -- ^ accumulator (prepend; reversed at runSketch exit)
  , tcPointerStack :: [Text]          -- ^ RFC 6901 pointer segments; [] in check mode (D4)
  -- v0.3: Stratified verification trust-gap tracking
  , tcContractStatus :: Map Name ContractStatus  -- ^ imported function → contract status
  , tcTrusts         :: Map Name DisplayLevel -- ^ acknowledged trust declarations
  -- v0.3.5: Scope provenance tracking (Phase C)
  , tcProvenance     :: Map Name ScopeSource  -- ^ per-binding source classification for checkout context
  -- v0.4: CAP-1 capability enforcement
  , tcModuleStmts    :: [Statement]  -- ^ module's top-level statements, for capability import checks
  -- v0.6.3: strict mode for build/run/verify (BUG-4)
  , tcStrictMode     :: Bool         -- ^ True when unbound vars / unknown fns are hard errors
  -- LT-INV (v0.11): core/shell grammar mode
  , tcGrammarMode    :: GrammarMode  -- ^ active grammar mode, set by the caller
  , tcCoreMode       :: Bool         -- ^ True while type-checking inside a strict-core SDef body
  -- BUG-3 (v0.14.3): monotonic counter for freshening a callee's polymorphic
  -- TVars at each call site (see freshenFnType). Without this, two unrelated
  -- instantiations of the same builtin signature -- or a builtin's TVar and
  -- an unrelated user-inferred TVar that escaped its per-call-site scope
  -- (e.g. an unannotated empty list literal, `TList (TVar "a")`, carried
  -- through the type environment) -- can coincidentally share a bare name
  -- like "a", and structuralUnify's occurs check (occursIn, string-equality
  -- on TVar names) fires a false "infinite type" on the coincidence alone.
  , tcTVarCounter    :: Int
  , tcDefs           :: Map Name Expr  -- ^ OBLIG-1 v2a: let-binding name → RHS,
                                       -- threaded like 'tcProvenance' so a hole's
                                       -- 'shEnv' can carry each let-binding's
                                       -- defining expression (for (= y e)).
  , tcHyps           :: [Expr]         -- ^ OBLIG-1 v2b: match-scrutinee case
                                       -- hypotheses on the current path, innermost
                                       -- first (pushed by 'withHyp' at match-arm
                                       -- entry; snapshot reversed at 'recordHole').
  -- FQ-RESULT-SORT-1: the VERIFICATION-FACING effective return type per definition,
  -- tau_ret(f) = mRet |> bodyType. The type channel already binds 'result' at this
  -- type (the 'fromMaybe bodyType mRet' sites below); the contract channel used to
  -- re-derive it from the annotation alone and default to FQInt, which mis-sorted the
  -- 'result' binder for every unannotated non-int return. Recorded here so the emitter
  -- consumes the checker's answer instead of guessing. Appended at the END of the
  -- record on purpose: the three positional 'TCState' constructions below gain one
  -- trailing argument, which cannot silently swap with an adjacent same-typed field.
  -- NOT read by 'collectTopLevel' or 'Module.toExport' — routing it into the type
  -- environment would make pass 1 of 'checkStatements' depend on pass 2
  -- (docs/design/finding-fq-result-sort-default.md, the withdrawn Rev 1 row 1).
  , tcRetTypes       :: Map Name Type
  -- RET-RESOLVE: the two fields the Kleene pass needs, and BOTH are empty in
  -- every normal check. They are appended at the END for the reason the
  -- comment above 'tcRetTypes' gives: the two positional 'TCState'
  -- constructions gain trailing arguments, which cannot silently swap with an
  -- adjacent same-typed field.
  --
  -- 'tcRetSeed' carries the previous round's resolved return types. Pass 1 of
  -- 'checkStatements' reads it and overrides an unannotated head's 'TVar "?"'
  -- with the resolved type, which is the only way a later round sees an
  -- earlier round's answer: 'collectTopLevel' re-seeds every unannotated head
  -- at 'TVar "?"' on every run.
  --
  -- 'tcRetSCCs' maps each definition to the members of its strongly-connected
  -- component. A NON-EMPTY map is the pass-mode signal, and it is what selects
  -- 'preferConcreteInSCC' over the shipped 'preferConcreteOnSelfCall' at an
  -- 'EIf' join. The type channel never sets it, so the shipped join rule is
  -- untouched for every caller that is not this pass.
  , tcRetSeed        :: Map Name Type
  , tcRetSCCs        :: Map Name (Set.Set Name)
  -- DEF-ADMIT-XMOD-1: each function name this module writes (called or used
  -- as a value) that resolves to a function, mapped to 'Just via' when that
  -- function is proved only if a recursion terminates ('via' is the recursion
  -- it reaches, qualified), else 'Nothing'. Filled only by the cache-aware
  -- entry point; empty elsewhere, which checks nothing extra.
  , tcFnResolve      :: Map Name (Maybe Name)
  -- XMOD-SCOPE: appended at the END for the reason 'tcRetTypes' gives. Both
  -- are filled only by the cache-aware entry point; empty elsewhere, which
  -- checks nothing extra.
  --
  -- 'tcClosureDecls' is every declaration of every module in this module's
  -- build closure, exported or not, with its declaring module (R4 and the R3
  -- export check). An unexported name is visible here for the DIAGNOSTIC and
  -- never for resolution: resolution still reads 'tcEnv' only.
  , tcClosureDecls   :: Map (Namespace, Name) [Decl]
  -- 'tcDirectImports' is the modules this module's own (import ...) statements
  -- name, restricted to the closure (R3: M.f resolves only for a direct import).
  , tcDirectImports  :: Set.Set ModulePath
  -- GENERICS-1: appended at the END for the reason 'tcRetTypes' gives.
  --
  -- 'tcGenericSites' is the site table ('GenericSites'): one entry per generic
  -- call, written by 'inferGenericApp'. The specialization pass reads it
  -- instead of inferring types again (plan F2).
  , tcGenericSites   :: GenericSites
  -- 'tcGenericDecls' maps each generic callee visible here (local names bare,
  -- closure modules' names qualified, opened names bare) to its declared type
  -- parameters, so a site records its type arguments in declared order.
  , tcGenericDecls   :: Map Name [(Name, Maybe TyConstraint)]
  -- MUL-VAR-1 Rev 3a: appended at the END for the reason 'tcRetTypes' gives.
  -- Each closure module's function (qualified, and bare once opened) whose
  -- body or contract holds a product of two non-constant terms or (DIV-VAR-1)
  -- a division by a divisor that is not ground, with the first such term.
  -- Read by 'checkCalleeAdmissibility' only.
  , tcImportedProducts :: Map Name (Text, Expr)
  -- BYTES-TABULATE-1: appended at the END for the reason 'tcRetTypes' gives.
  -- Each function a generator slot may name, mapped to (declared with def,
  -- has an authored post): this module's own definitions bare, the closure's
  -- qualified, and opened ones bare as well. Read by the bytes-tabulate arm of
  -- 'inferArrayOp' only.
  , tcGenKinds :: Map Name (Bool, Bool)
  } deriving (Show)

type TC a = State TCState a

-- | FQ-RESULT-SORT-1: record a definition's effective return type
-- tau_ret(f) = mRet |> bodyType, for the contract channel to consume instead of
-- re-deriving the sort from the optional annotation. Called once per definition arm,
-- immediately after 'bodyType' is bound, so it fires whether or not a contract is
-- present. Safe under the scope helpers: 'withEnv' / 'withTaggedEnv' /
-- 'withFunctionContext' / 'withSegment' each restore only their own named fields,
-- never the whole state, so this write survives block exit.
recordRetType :: Name -> Type -> TC ()
recordRetType n t = modify $ \s -> s { tcRetTypes = Map.insert n t (tcRetTypes s) }

-- | Emit a type error.
tcError :: Text -> TC ()
tcError msg = modify $ \s -> s
  { tcErrors = tcErrors s ++ [mkError Nothing msg] }

-- | Emit a type error carrying a machine-readable 'diagKind'.
--
-- The kind is what a consumer (test, agent, editor) keys off; 'tcError' leaves
-- it Nothing, so an error emitted through it can only be matched on its prose.
tcErrorK :: Text -> Text -> TC ()
tcErrorK kind msg = modify $ \s -> s
  { tcErrors = tcErrors s ++ [(mkError Nothing msg) { diagKind = Just kind }] }

-- | Emit a hole-sensitive type error (holeSensitive = True).
-- Used in unify when at least one type is a hole variable.
tcErrorHS :: Text -> TC ()
tcErrorHS msg = modify $ \s -> s
  { tcErrors = tcErrors s ++ [(mkError Nothing msg) { diagHoleSensitive = True }] }

-- | Emit a structured type-mismatch error with expected/got fields.
-- holeSensitive is set if either type is a hole variable (D3).
-- When typeLabel produces identical strings for structurally different types,
-- the constructor name is appended to disambiguate (e.g. "DelegationError (built-in)").
tcTypeMismatch :: Text -> Type -> Type -> TC ()
tcTypeMismatch ctx expected actual = modify $ \s -> s
  { tcErrors = tcErrors s ++
      [ (mkError Nothing msg)
          { diagKind          = Just "type-mismatch"
          , diagExpected      = Just expLabel
          , diagGot           = Just actLabel
          , diagHoleSensitive = isHoleSensitive expected actual
          } ] }
  where
    expBase = typeLabel expected
    actBase = typeLabel actual
    -- When labels are identical but types differ structurally,
    -- disambiguate with the internal constructor name.
    (expLabel, actLabel)
      | expBase == actBase && expected /= actual
      = (expBase <> " (" <> typeConstructorName expected <> ")"
        ,actBase <> " (" <> typeConstructorName actual   <> ")")
      | otherwise = (expBase, actBase)
    msg = "type mismatch in '" <> ctx <> "': expected " <> expLabel
            <> ", got " <> actLabel

-- | True if a type is a hole variable (TVar with "?" prefix).
isHoleVar :: Type -> Bool
isHoleVar (TVar n) = "?" `T.isPrefixOf` n
isHoleVar _        = False

-- ADMIT-SHARED: the membership predicate this module used to carry
-- (@assumesFact@ \/ @assumesFactMapKey@ \/ @assumesFactBoolValue@) is gone. It was
-- a MIRROR of the emitter's fact-injection gates, and CR-01 was the two copies
-- disagreeing about 'TDependent'. The guard now calls
-- 'LLMLL.TypeAdmissibility.wildAssumeRejects', which is defined over
-- 'LLMLL.TypeAdmissibility.admits' plus
-- 'LLMLL.TypeAdmissibility.bytesLenOf' — the very functions
-- 'LLMLL.FixpointEmit' dispatches on when it decides to assert the fact. Not a
-- mirror: the same functions.
--
-- Three consequences worth stating here, because this is where a future arm gets
-- added:
--
--   * The guard is TOTAL on unnormalized input. It does not require its caller to
--     have run 'expandAlias' first. The call-site expansions below are retained
--     for the OTHER 'compatibleWith' clauses (nominal @TCustom a@ vs
--     @TCustom b@, structural recursion), which still need expanded input; they
--     are no longer what keeps this guard sound.
--
--   * It over-approximates: it ignores the emitter's per-function
--     activation gate ('FixpointEmit.arrGateActive'), which is a function of the
--     callee's BODY. That is deliberate (ADMIT-OVER, see the
--     'LLMLL.TypeAdmissibility' header) — the safe direction is to reject more
--     than the emitter asserts for, and consulting a body-dependent gate would
--     make type acceptance depend on a callee's body.
--
--   * Since FACT-AG-LEN Stage 3 the seams gate on 'wildAssumeRejects' rather than
--     on 'admits' itself. 'admits' is the SOUNDNESS set (types whose fact the
--     emitter injects unearned), now just @map[k,bool]@; 'wildAssumeRejects' adds
--     back the @bytes[n]@ arm for its DIAGNOSTIC value. A new arm that carries an
--     unearned fact belongs in 'admits' and reaches the seams for free; an arm
--     that is only worth a better error message belongs in 'wildAssumeRejects'.

-- | SAFE-ARG: the bare inference wildcard produced by 'collectTopLevel' for an
-- unannotated return, as distinct from two other TVar populations that must NOT
-- be rejected:
--
--   * a NAMED hole — 'inferHole' returns @TVar ("?" <> name)@ — sketch mode;
--   * a POLYMORPHIC builtin variable — @TVar "bs"@ (bytes-set/bytes-zero),
--     @TVar "k"@ \/ @TVar "v"@ (map-empty) — whose absorption is how the calling
--     context determines the component types.
--
-- 'isHoleVar' would fire on named holes, and a catch-all @TVar _@ pattern would
-- reject every @(map-empty)@ at a typed map position (finding Rev 1, edge cases
-- 8 and 9), so neither is usable.
--
-- TRAP: exact equality with @"?"@ is ALSO wrong, and looks right.
-- 'freshenFnType' (BUG-3, v0.14.3, ':1935-1960') alpha-renames every TVar in a
-- callee's signature at each call site as @v <> "$" <> counter@ (':2117'), so an
-- unannotated return arrives at the use site as @TVar "?$0"@, never @TVar "?"@.
-- Measured: with an exact-equality guard the rule was completely dead, and
-- @bad4@ reported @got ?$0@ once the name check was relaxed. Match the bare
-- wildcard and its freshened instances, and nothing else.
isBareWildcard :: Type -> Bool
isBareWildcard (TVar n) = n == "?" || "?$" `T.isPrefixOf` n
isBareWildcard _        = False

-- | SAFE-ARG / WILD-ASSUME (stage 3): the noun phrase naming the fact
-- 'LLMLL.TypeAdmissibility.wildAssumeRejects' refused, used by
-- 'tcWildAssumeError' so the rejection describes what it refused instead of a
-- hardcoded bytes-only wording. The noun is per class, not per call site,
-- because the two arms name different facts.
--
-- FACT-AG-LEN Stage 3 reworded the bytes arm. A @bytes[n]@ value's length is no
-- longer a fact the emitter ASSERTS from the declaration: it is earned, at the
-- call site from the effective pre ('FixpointEmit.bytesLenParamPre') and in the
-- body VC from the effective post ('FixpointEmit.bytesLenRetPost'). What the
-- laundering hop breaks is therefore the PROOF of the length, not a premise, so
-- the noun says "a length to prove". The @map[k,bool]@ arm is unchanged and is
-- still an asserted premise: the @0 \<= select(m$val,k) \<= 1@ range that
-- 'FixpointEmit.injectBoolValRangeFacts' injects from the declared value type, a
-- per-key value RANGE, not a length -- reusing the bytes wording for it would
-- describe the wrong fact. Total: the fallback covers any future arm this
-- function has not been taught yet, rather than making the diagnostic partial.
--
-- ADMIT-SHARED: the arms dispatch on the same two gates 'wildAssumeRejects' is
-- defined over, so a wrapped or aliased type gets its real noun without a
-- 'TDependent' clause of its own — the gates strip and resolve. Previously this
-- function carried a hand-written mirror of that traversal, which is the shape
-- of duplication CR-01 came from.
-- Each arm carries its own verb, because the two facts now reach the solver by
-- different routes: the bytes length is PROVED (an obligation on this position),
-- the map range is ASSERTED (a premise from the declaration). One shared verb
-- would have to be wrong about one of them.
--
-- BYTES-UNSIZED-1: the unsized @bytes@ arm. Such a value declares no length and
-- none is asserted or proved for it ('bytesLenOf' is Nothing), so there is no
-- fact to name: the seam rejects it as a POLICY, kept so the two byte types are
-- refused alike (see 'LLMLL.TypeAdmissibility.wildAssumeRejects'). Before this
-- arm it fell through to the generic "asserts from the declaration" noun, which
-- is false for it. 'tcWildAssumeError' renders this arm with its own sentence,
-- because "carries ..., and inference cannot supply it" would claim a fact.
wildAssumeFactNoun :: AliasMap -> Type -> Text
wildAssumeFactNoun am t
  | isJust (bytesLenOf am t) = "a length the verifier must prove at this position"
  | isUnsizedBytes am t      = "no length: none is declared or asserted"
  | boolValuedMapTy am t     = "a per-key value range that the verifier asserts"
                               <> " from the declaration"
  | otherwise                = "a fact that the verifier asserts from the declaration"

-- | BYTES-UNSIZED-1: alias-resolved test for the unsized @bytes@ (a byte array
-- with no declared length).
isUnsizedBytes :: AliasMap -> Type -> Bool
isUnsizedBytes am t = isBytesTy am t && isNothing (bytesLenOf am t)

-- | SAFE-ARG: structured rejection for WILD-ASSUME. Carries the same
-- @diagKind@\/@diagExpected@\/@diagGot@ triple as 'tcTypeMismatch' so JSON
-- consumers see a normal type mismatch, plus the remedy in the message: the
-- fix is always to annotate the callee's return type. 'diagHoleSensitive' is
-- deliberately left False — this error does not disappear when a hole resolves
-- (the D3 invariant), because there is no hole involved.
-- Two type arguments, deliberately: @labelTy@ is the type as the user wrote it,
-- so the diagnostic keeps the alias name (Fix 1b), while @resolvedTy@ is the
-- form the guard actually ran 'LLMLL.TypeAdmissibility.wildAssumeRejects' on.
-- The noun must come from the resolved form: naming the fact is the whole point
-- of 'wildAssumeFactNoun', and reading it off an unexpanded 'TCustom' used to
-- degrade every aliased rejection to the generic "a fact" fallback (WR-01,
-- phase 01 review). ADMIT-SHARED makes that degradation impossible rather than
-- merely fixed — the noun's gates resolve aliases themselves — but the two
-- arguments stay, because the LABEL must not be resolved.
tcWildAssumeError :: Text -> Type -> Type -> TC ()
tcWildAssumeError ctx labelTy resolvedTy = do
  am <- gets tcAliasMap
  let msg
        | isUnsizedBytes am resolvedTy =
            "type mismatch in '" <> ctx <> "': expected " <> typeLabel labelTy
              <> ", got ? (an unannotated return type). A " <> typeLabel labelTy
              <> " value carries " <> wildAssumeFactNoun am resolvedTy
              <> ", so this rejection is a policy for an unsized byte value,"
              <> " kept so bytes and bytes[n] are refused alike here; annotate the"
              <> " callee's return type."
        | otherwise =
            "type mismatch in '" <> ctx <> "': expected " <> typeLabel labelTy
              <> ", got ? (an unannotated return type). A " <> typeLabel labelTy
              <> " value carries " <> wildAssumeFactNoun am resolvedTy
              <> ", and inference cannot supply it; annotate the"
              <> " callee's return type."
  modify $ \s -> s
    { tcErrors = tcErrors s ++
        [ (mkError Nothing msg)
            { diagKind     = Just "type-mismatch"
            , diagExpected = Just (typeLabel labelTy)
            , diagGot      = Just "?"
            } ] }

-- | LAMBDA-BYTES-LEN-1: the refusal of a value with no declared type (an
-- unannotated parameter, @TCustom "_"@) where a @bytes[n]@ or @map[k,bool]@
-- is expected ('LLMLL.TypeAdmissibility.untypedRejects'). Same kind and
-- diagnostic triple as 'tcWildAssumeError'. Two types, as there: the label
-- (alias name kept) and the resolved type the noun is read from.
tcUntypedParamError :: Text -> Type -> Type -> TC ()
tcUntypedParamError ctx labelTy resolvedTy = do
  am <- gets tcAliasMap
  let lbl = typeLabel labelTy
      msg = "type mismatch in '" <> ctx <> "': expected " <> lbl
              <> ", got a value with no declared type (an unannotated parameter). A "
              <> lbl <> " value carries " <> wildAssumeFactNoun am resolvedTy
              <> ", and inference cannot supply it; annotate the parameter, for example [x: "
              <> lbl <> "]."
  modify $ \s -> s
    { tcErrors = tcErrors s ++
        [ (mkError Nothing msg)
            { diagKind     = Just "type-mismatch"
            , diagExpected = Just lbl
            , diagGot      = Just "_"
            } ] }

-- | RET-BRANCH-PREF Stage 1: at an 'if' join, prefer the CONCRETE branch's type when
-- the other branch is a SELF-RECURSIVE call that synthesized the '?' wildcard.
--
-- 'inferExpr (EIf ...)' otherwise returns 'thenType' unconditionally, so a wildcard
-- then-branch silently wins over a concrete else-branch. In the self-recursive case the
-- wildcard IS the enclosing function's own return type (collectTopLevel registers an
-- unannotated return as 'TVar "?"'), and the concrete branch is DETERMINING it, so
-- preferring the concrete branch is a least-fixpoint step rather than a guess. That is
-- the standard treatment of a recursive binding (Milner 1978; Damas-Milner POPL 1982).
--
-- The self-recursion side condition is what makes this a derivation, and it is NOT
-- cosmetic. Dropping it (proposal Stage 2) would also fire when the wildcard comes from
-- a call to some OTHER unannotated function, where the concrete branch does not
-- determine the callee's return type and preferring it is an unchecked assumption.
-- A wildcard return is idiomatic, not exceptional: 104 unannotated def heads corpus-wide,
-- 72 alongside another unannotated callee. Stage 2 is gated on measurement; see
-- docs/design/ret-branch-pref-proposal.md.
--
-- Conservative by construction: only a bare 'EApp' whose head is the enclosing function
-- matches, so a self-call reached through 'let' or wrapped in an operator declines and
-- the pre-existing behaviour stands.
preferConcreteOnSelfCall
  :: Maybe Name   -- ^ enclosing definition ('tcCurrentFn')
  -> Expr -> Type -- ^ then-branch expression and its synthesized type
  -> Expr -> Type -- ^ else-branch expression and its synthesized type
  -> Type
preferConcreteOnSelfCall mFn thenE thenTy elseE elseTy
  | isSelfCall thenE, isHoleVar thenTy, not (isHoleVar elseTy) = elseTy
  | isSelfCall elseE, isHoleVar elseTy, not (isHoleVar thenTy) = thenTy
  | otherwise                                                  = thenTy
  where
    isSelfCall (EApp f _) = Just f == mFn
    isSelfCall _          = False

-- | RET-RESOLVE SC3': the join preference, widened from the enclosing function
-- to its whole strongly-connected component.
--
-- 'preferConcreteOnSelfCall' above stays exactly as shipped, and this is a
-- SEPARATE function for the reason its own comment gives: widening the shipped
-- one in place would move the type channel's accept set. This variant runs only
-- inside 'resolveRetTypes', whose state is discarded.
--
-- The widening is sound for the same reason the self-call case is. Inside one
-- SCC every member's return type is determined together, so a concrete branch
-- beside a wildcard branch that calls a group member is a least-fixpoint step.
-- Across an SCC boundary it is not: the callee's return type is determined
-- elsewhere and preferring the concrete branch would be an unchecked
-- assumption. That boundary is exactly what 'RBP-2' pins.
preferConcreteInSCC
  :: Set.Set Name -- ^ the enclosing definition's SCC members
  -> Maybe Name   -- ^ enclosing definition ('tcCurrentFn')
  -> Expr -> Type -- ^ then-branch expression and its synthesized type
  -> Expr -> Type -- ^ else-branch expression and its synthesized type
  -> Type
preferConcreteInSCC scc mFn thenE thenTy elseE elseTy
  | isGroupCall thenE, isHoleVar thenTy, not (isHoleVar elseTy) = elseTy
  | isGroupCall elseE, isHoleVar elseTy, not (isHoleVar thenTy) = thenTy
  | otherwise                                                   = thenTy
  where
    -- A self-call is in the group whether or not the call graph recorded it, so
    -- this is a strict widening of the shipped rule and never a narrowing.
    isGroupCall (EApp f _) = Just f == mFn || f `Set.member` scc
    isGroupCall _          = False

-- | RET-RESOLVE: each definition mapped to the members of its
-- strongly-connected component. A definition in no cycle maps to itself.
--
-- Sibling of 'cyclicMembers', which answers a different question: that one
-- returns the names that sit in SOME cycle, and this one returns the membership
-- relation SC3' needs. Both read 'buildCallGraph', so neither adds an import.
sccOf :: [Statement] -> Map Name (Set.Set Name)
sccOf stmts =
  let cg   = buildCallGraph stmts
      sccs = stronglyConnComp [(n, n, deps) | (n, deps) <- Map.toList cg]
  in Map.fromList
       [ (m, members)
       | comp <- sccs
       , let members = case comp of
               CyclicSCC ns -> Set.fromList ns
               AcyclicSCC n -> Set.singleton n
       , m <- Set.toList members ]

-- | RET-RESOLVE: apply one round's resolved return types to a top-level binding.
--
-- SC1 lives here. The seed replaces a return type ONLY when the head carries no
-- annotation, which is the one case where 'collectTopLevel' wrote a bare
-- wildcard, and ONLY with a type that is not itself a wildcard. A declared type
-- is never revised and a named hole is never touched: 'inferHole' returns
-- @TVar ("?" <> name)@, which fails both arms of 'isBareWildcard'.
applyRetSeed :: Map Name Type -> (Name, Type) -> (Name, Type)
applyRetSeed seed b@(n, TFn args ret)
  | isBareWildcard ret
  , Just t <- Map.lookup n seed
  , not (isBareWildcard t) = (n, TFn args t)
  | otherwise              = b
applyRetSeed _ b           = b

-- | RET-RESOLVE: the Kleene fixpoint over the recorded return-type map.
--
-- An unannotated definition records the type its BODY synthesizes
-- ('recordRetType' is called with @fromMaybe bodyType mRet@). When that body
-- calls another unannotated definition, the call synthesizes the callee's
-- wildcard, so the caller records a wildcard too and the emitter lowers it to
-- 'FQInt'. One pass cannot fix that in any statement order, because
-- 'checkStatement' never refines the environment binding for a definition.
-- This iterates instead: each round re-checks the statements with the previous
-- round's answers seeded into pass 1, and each entry can move from wildcard to
-- concrete once.
--
-- Three side conditions, and each one is a test in 'Spec.hs':
--
--   * SC1, in 'applyRetSeed': a concrete entry is never revised.
--   * SC2', here: every accumulator of every round is discarded except the map
--     itself. The caller has already taken its 'DiagnosticReport' from a run
--     that this function cannot reach, so the type channel cannot move.
--   * SC3', in 'preferConcreteInSCC': the join preference widens to the SCC.
--
-- Termination is a flat-lattice argument. Each entry moves at most once, so the
-- iteration is bounded by the candidate count plus one confirming round, and
-- there is no exponential path.
resolveRetTypes
  :: GrammarMode
  -> Bool                       -- ^ strict mode, threaded to each round
  -> TypeEnv
  -> AliasMap
  -> Map Name ContractStatus
  -> Map Name Type              -- ^ qualified cross-module seed, already resolved
  -> [Statement]
  -> Map Name Type              -- ^ the map as one pass recorded it
  -> Map Name Type
resolveRetTypes gm strict env aliases cs xmodSeed stmts m0
  | Map.null candidates = m0    -- nothing to resolve: no extra pass runs at all
  | otherwise           = go (0 :: Int) m0
  where
    candidates = Map.filter isBareWildcard m0
    sccs       = sccOf stmts
    maxRounds  = Map.size candidates + 1
    -- RET-RESOLVE (cross-module): the imported seed belongs in the ENVIRONMENT
    -- and not in 'tcRetSeed'. 'applyRetSeed' only reaches 'collectTopLevel'
    -- results, which are this module's own definitions, so a qualified key such
    -- as "pred.is-big" could never match one. The imported names arrive through
    -- 'seedModule' over 'meExports', and 'Module.toExport' reads the RAW
    -- annotation, so an unannotated imported callee is bound at 'TVar "?"'
    -- there. Overriding the qualified binding here is enough for both call
    -- forms: 'checkStatement (SOpen ...)' derives its bare aliases FROM the
    -- qualified env entries, so the corrected type reaches '(is-big n)' and
    -- '(pred.is-big n)' alike.
    --
    -- This override is scoped to the pass's own rounds. The report run never
    -- sees it, so SC2' holds and an imported function's resolved return type
    -- cannot change what this module accepts.
    envSeeded = Map.foldrWithKey overrideRet env xmodSeed
    overrideRet n t acc = case Map.lookup n acc of
      Just (TFn args ret)
        | isBareWildcard ret
        , not (isBareWildcard t) -> Map.insert n (TFn args t) acc
      _                          -> acc
    go k m
      | k >= maxRounds = m
      | m' == m        = m
      | otherwise      = go (k + 1) m'
      where m' = step m
    step m =
      let seeded  = Map.filter (not . isBareWildcard) m
          (_, st) = runState (checkStatements stmts)
                      (TCState envSeeded [] aliases Nothing False False [] [] cs
                               Map.empty Map.empty [] strict gm False 0
                               Map.empty [] Map.empty seeded sccs Map.empty
                               Map.empty Set.empty Map.empty Map.empty Map.empty Map.empty)
      in Map.mapWithKey (keep (tcRetTypes st)) m
    -- SC1 again, on the read side: a round may only replace a wildcard, and only
    -- with something that is not itself a wildcard. A freshened wildcard
    -- (@?$k@, which 'freshenFnType' produces at a call site) is a wildcard here,
    -- so a chain resolves in the round after its callee does instead of freezing.
    keep synthesized n old
      | not (isBareWildcard old)                                     = old
      | Just new <- Map.lookup n synthesized, not (isBareWildcard new) = new
      | otherwise                                                    = old

-- | True if either type is a hole variable — signals that a unification
-- failure may disappear once the hole resolves (D3).
isHoleSensitive :: Type -> Type -> Bool
isHoleSensitive t1 t2 = isHoleVar t1 || isHoleVar t2

-- | Emit a type warning.
tcWarn :: Text -> TC ()
tcWarn msg = modify $ \s -> s
  { tcErrors = tcErrors s ++ [mkWarning Nothing msg] }

-- | v0.6.3: Emit a warning in permissive mode, or an error in strict mode (BUG-4).
tcWarnOrError :: Text -> TC ()
tcWarnOrError msg = do
  strict <- gets tcStrictMode
  if strict then tcError msg else tcWarn msg

-- | Look up a name in the environment.
tcLookup :: Name -> TC (Maybe Type)
tcLookup name = gets (Map.lookup name . tcEnv)

-- | Insert a binding into the current environment (persistent within this monad run).
tcInsert :: Name -> Type -> TC ()
tcInsert name ty = modify $ \s -> s { tcEnv = Map.insert name ty (tcEnv s) }

-- | Run a computation in an extended environment.
withEnv :: [(Name, Type)] -> TC a -> TC a
withEnv bindings action = do
  old <- gets tcEnv
  modify $ \s -> s { tcEnv = foldr (uncurry Map.insert) old bindings }
  result <- action
  modify $ \s -> s { tcEnv = old }
  pure result

-- | v0.3.5 (Phase C): Run a computation in an extended environment,
-- also recording provenance tags for context-aware checkout.
-- Provenance is scope-restoring: tags pushed here are popped on exit.
withTaggedEnv :: ScopeSource -> [(Name, Type)] -> TC a -> TC a
withTaggedEnv source bindings action = do
  oldEnv <- gets tcEnv
  oldProv <- gets tcProvenance
  oldHyps <- gets tcHyps
  let newProv = foldr (\(n, _) acc -> Map.insert n source acc) oldProv bindings
      -- OBLIG-1 v2b shadow guard: a stacked case hypothesis that mentions a name
      -- rebound here would, at a deeper hole, refer to the NEW binding — drop it
      -- for the duration (conservative: dropping only loses completeness).
      boundNames = map fst bindings
      liveHyps = [ h | h <- oldHyps, not (any (`exprContainsVar` h) boundNames) ]
  modify $ \s -> s
    { tcEnv = foldr (uncurry Map.insert) oldEnv bindings
    , tcProvenance = newProv
    , tcHyps = liveHyps
    }
  result <- action
  modify $ \s -> s { tcEnv = oldEnv, tcProvenance = oldProv, tcHyps = oldHyps }
  pure result

-- | OBLIG-1 v2a: record let-binding name→RHS for the duration of an action (the
-- let body), so a hole inside it captures each binding's defining expression in
-- its 'shEnv'. Saves/restores 'tcDefs' exactly as 'withTaggedEnv' does
-- 'tcProvenance', so a binding's RHS never leaks to a sibling scope.
withDefs :: [(Name, Expr)] -> TC a -> TC a
withDefs defs action = do
  oldDefs <- gets tcDefs
  modify $ \s -> s { tcDefs = foldr (\(n, e) acc -> Map.insert n e acc) oldDefs defs }
  result <- action
  modify $ \s -> s { tcDefs = oldDefs }
  pure result

-- | OBLIG-1 v2b: push a match-scrutinee case hypothesis for the duration of an
-- action (the arm body), so a hole inside it captures the hypothesis in its
-- 'shHyps'. Save/restore like 'withDefs'; identity when there is no renderable
-- hypothesis. Must run INSIDE the arm's 'withTaggedEnv' so the shadow guard
-- (which drops hypotheses mentioning rebound names) never sees the arm's own
-- hypothesis — its binder references are to the arm's fresh bindings.
withHyp :: Maybe Expr -> TC a -> TC a
withHyp Nothing action = action
withHyp (Just h) action = do
  oldHyps <- gets tcHyps
  modify $ \s -> s { tcHyps = h : oldHyps }
  result <- action
  modify $ \s -> s { tcHyps = oldHyps }
  pure result

-- | OBLIG-1 v2b: the renderable case hypothesis for one match arm, or Nothing.
-- Rendering follows the contract-vocabulary conventions the examples already
-- use in posts: a payload arm is a constructor application, @(= s (Ctor x))@;
-- a nullary arm is the bare constructor value, @(= s Ctor)@ (as in
-- @(= sig Continue)@ — nullary ctors appear bare in contract position).
--
-- Sound-but-incomplete by design (the accepted OBLIG-1 bar): only an 'EVar'
-- scrutinee with an all-'PVar' constructor pattern is rendered. A complex
-- scrutinee (call/op — its value has no name at the hole), a wildcard or
-- variable or literal arm, and a nested sub-pattern are all skipped silently.
matchHypothesis :: Expr -> Pattern -> Maybe Expr
matchHypothesis (EVar s) (PConstructor c args) =
  case mapM patVar args of
    Just [] -> Just (EApp "=" [EVar s, EVar c])
    Just ns -> Just (EApp "=" [EVar s, EApp c (map EVar ns)])
    Nothing -> Nothing
  where
    patVar (PVar n) = Just n
    patVar _        = Nothing
matchHypothesis _ _ = Nothing

-- | Run a computation in a function-scope context.
-- Sets tcCurrentFn and tcIsLetrec for the duration of the action,
-- then restores the previous values on exit.  Mirrors withTaggedEnv.
withFunctionContext :: Name -> Bool -> TC a -> TC a
withFunctionContext name isLetrec action = do
  oldFn  <- gets tcCurrentFn
  oldLet <- gets tcIsLetrec
  modify $ \s -> s { tcCurrentFn = Just name, tcIsLetrec = isLetrec }
  result <- action
  modify $ \s -> s { tcCurrentFn = oldFn, tcIsLetrec = oldLet }
  pure result

-- | LT-INV (v0.11): enter strict-core checking scope, restoring on exit.
-- Patterned on withFunctionContext — safe under State-accumulates-errors discipline.
withCoreMode :: TC a -> TC a
withCoreMode action = do
  old <- gets tcCoreMode
  modify $ \s -> s { tcCoreMode = True }
  result <- action
  modify $ \s -> s { tcCoreMode = old }
  pure result

-- | LT-INV (v0.11): prelude functions unconditionally admitted inside SDef bodies.
-- These are pure, well-typed builtins with no side-effects; no body-faithful VC required.
trustedPrelude :: Set.Set Name
trustedPrelude = Set.fromList
  [ "string-length", "string-concat", "list-head", "list-tail"
  , "list-length", "list-is-empty?", "pair", "first", "second"
  , "int-to-string"
  ]
-- R-13: every name above carries a 'builtinEnv' type. 'random-int' sat on this
-- list without one, so a call to it passed core-membership on the strength of
-- the entry alone and was then rejected downstream as an unknown function.
-- Keep that invariant: do not add a name here that builtinEnv does not declare.

-- | CORE-EXCL (JSON-1): builtins that are 'def-shell'-only.
--
-- 'checkCalleeAdmissibility' admitted every 'builtinEnv' member unconditionally,
-- which is why 'LLMLL.md':454's claim that the typechecker enforces @def-shell@
-- for functions that "perform IO via @wasi.*@" was false: measured at v0.14.81,
-- @(def make-read [p: string] (wasi.fs.read p))@ passed @llmll check@.
--
-- Two populations, one mechanism:
--
--   * @json-*@ -- a `def` touching JSON structure lands at body-fallback under
--     ANY encoding (FixpointEmit.hs:2500 firewalls the list carrier), so the
--     exclusion does not lose verification power. It converts a silent emitter-
--     side degradation into an explicit check-time diagnostic.
--
--   * @wasi.*@ -- makes the existing spec sentence true. Blast radius measured
--     across examples\/, scripts\/, tools\/, compiler\/test\/, docs\/: __0 of 303__
--     `def`-form functions mention a @wasi.@ name.
--
-- Membership is by NAME, not by type. A `Json`-typed binder with no operation
-- applied to it stays admissible and stays body-faithful: its sort is opaque,
-- no axiom mentions it, and it cannot affect a VC's satisfiability -- the same
-- reason a @list[a]@ parameter is admissible today. The rule bounds operations,
-- not values. Equality is the one operation that reaches a value without naming
-- it, and JSON-NOEQ ('inferExpr' EOp\/EApp) covers that separately.
coreExcludedBuiltins :: Set.Set Name
coreExcludedBuiltins =
  Set.filter (\n -> "json-" `T.isPrefixOf` n || "wasi." `T.isPrefixOf` n
                    || "proc-" `T.isPrefixOf` n)
             (Map.keysSet builtinEnv)

-- | LT-INV (v0.11): under core mode, verify a callee is body-faithful or trusted-prelude.
-- Emits a CoreMembershipViolation error when neither condition holds.
--
-- ADMIT-VERIFIED (Option 2): a 4th admission leg — a callee carrying a
-- persisted, hash-valid, fully-verified 'EvidenceRecord' in 'tcContractStatus'.
-- The record is admissible only on the FULL conjunction (soundness (ii)):
--   isVerifiedLevel(erDisplayLevel) ∧ erBodyFaithful ∧ ¬erOverflowTainted
--   ∧ erVerifiedHash present (≡ hash-valid, see below) ∧ fragment-pure.
-- This is the same conjunction '--strict-verified-core' enforces; a bare
-- 'erBodyFaithful' would let overflow-tainted / escape-discharged / runtime-
-- fallback verdicts through.
--
-- HASH-VALIDITY (soundness (iii)+(iv)): 'tcContractStatus' is seeded from
-- persisted sidecars (seams 5/6) only AFTER 'downgradeStaleVerifiedSidecar'
-- has run, which clears 'erVerifiedHash' to 'Nothing' (and drops
-- 'erBodyFaithful') on any record whose hash is absent or drifted. So a record
-- here that still carries 'erVerifiedHash = Just _' is hash-valid by
-- construction, and a 'Nothing' hash fails the conjunction below — fail-closed
-- on an unguarded / pre-ADMIT-VERIFIED sidecar.
--
-- FRAGMENT-PURITY: a 'DLVerified True' verdict is stamped only on a
-- body-faithful QF-LIA SAFE result (FixpointEmit body VC); the '¬tainted'
-- conjunct excludes the one unbounded-Int escape. No record reaches this leg
-- with a non-QF-LIA body-faithful claim.
-- | FN-SHADOW-1: is this name bound, at this point, by a parameter, a let, a
-- match payload or a lambda parameter (the 'withTaggedEnv' sources)? An
-- opened import is tagged too, but it names a module function, not a binder.
isLocalBinder :: Name -> TC Bool
isLocalBinder n = do
  prov <- gets tcProvenance
  pure $ case Map.lookup n prov of
    Just SrcParam      -> True
    Just SrcLetBinding -> True
    Just SrcMatchArm   -> True
    _                  -> False

checkCalleeAdmissibility :: Name -> TC ()
checkCalleeAdmissibility func = do
  inCore <- gets tcCoreMode
  when inCore $ do
    csMap <- gets tcContractStatus
    -- ADMIT-VERIFIED (soundness (ii)): the persisted-evidence leg REPLACES the
    -- prior bare-'erBodyFaithful' leg. During the strict-core type-check gate,
    -- everything in 'tcContractStatus' is persisted/validated evidence (imported
    -- modules + the entry-file warm seed); there is no in-pass "fresh" evidence
    -- channel here (verification runs after type-check). A bare 'erBodyFaithful'
    -- test would admit overflow-tainted / escape-discharged / runtime-fallback /
    -- hash-absent verdicts. So we admit ONLY on the full conjunction.
    -- REC-DESCENT Phase 3 (b1): a RECURSIVE callee (a cyclic call-graph SCC
    -- member) is admissible into strict-core ONLY when its persisted post
    -- evidence is descent-discharged ('erTerminationVerified'). This closes the
    -- gap where a verified-but-measureless recursive 'def-shell' callee reached
    -- the total-correctness strict core on partial-correctness evidence, and
    -- delivers the lift: a discharged recursive callee (carrying the bit in its
    -- sidecar) is admitted. Non-recursive callees are unaffected.
    stmts <- gets tcModuleStmts
    -- DEF-ADMIT-XMOD-1: a callee proved only if a recursion terminates counts
    -- as recursive here, wherever the recursion is: in another module, one
    -- call further on ('mid' calling 'spin'), or through a function value.
    viaTA <- gets (join . Map.lookup func . tcFnResolve)
    let recSet = cyclicMembers stmts
        isRec  = func `Set.member` recSet || isJust viaTA
        recTotal mer = erFullyVerifiedAdmissible mer
                       && maybe False erTerminationVerified mer
        persistedVerified = case Map.lookup func csMap of
          Just cs
            | isRec     -> recTotal (csPost cs)
            | otherwise -> erFullyVerifiedAdmissible (csPre cs)
                           || erFullyVerifiedAdmissible (csPost cs)
          Nothing -> False
        -- CORE-EXCL (JSON-1): the exclusion set is consulted BEFORE the
        -- builtinEnv leg, so a def-shell-only builtin is not admitted on the
        -- strength of having a type. Ordering matters: every excluded name is
        -- also a builtinEnv member, so testing membership first would admit
        -- all of them.
        excluded = func `Set.member` coreExcludedBuiltins
        trusted = not excluded
                  && (func `Set.member` trustedPrelude || Map.member func builtinEnv)
    am <- gets tcAliasMap   -- COMP-4 (a): admissible-sum constructors are admissible
    unless (not excluded && (persistedVerified || trusted || isAdmissibleConstructor am func)) $ do
      enclosing <- gets (maybe "<unknown>" id . tcCurrentFn)
      prods <- gets tcImportedProducts
      -- CORE-EXCL gets its OWN diagnostic: the membership message's remedy
      -- ("verify it first") is unreachable for a sealed builtin.
      let localDefs = Set.fromList [ n | st <- stmts, Just (n, _, _, _, _) <- [normalizeDefStmt st] ]
          d | excluded                     = mkCoreExcludedBuiltin enclosing func
            | func `elem` ffiEntryNames stmts = mkCoreFfiCallee enclosing func
            | Set.member func localDefs    = mkCoreMembershipViolationLocal enclosing func isRec
            | Just via <- viaTA            = mkCoreTerminationAssumed enclosing func via
            -- MUL-VAR-1 Rev 3a: verify ran on the imported callee (a sidecar
            -- entry exists and is not admissible), and its body or contract
            -- holds a product of two non-constant terms. Today's "verify it
            -- first" would loop. No JSON pointer addresses a statement of
            -- another module from this file, so the text prints the product.
            | Just _ <- Map.lookup func csMap
            , Just (cl, p) <- Map.lookup func prods = mkCoreMembershipNonlinear enclosing func cl p (renderProductSExpr p)
            | otherwise                    = mkCoreMembershipViolation enclosing func
      modify $ \s -> s { tcErrors = tcErrors s ++ [d] }

-- | MUL-VAR-1 Rev 3a: the S-expression of a product (or, DIV-VAR-1, of a
-- division), for the core-admission
-- text. Arithmetic, variables, literals and applications print as written;
-- any other form prints as @(…)@.
renderProductSExpr :: Expr -> Text
renderProductSExpr = go
  where
    go e = case e of
      EVar v             -> v
      ELit (LitInt n)    -> T.pack (show n)
      ELit (LitBool b)   -> if b then "true" else "false"
      EPrim _ (PrimSrc FormVar v) _ -> v
      EPrim _ (PrimSrc _ op) as     -> app op as
      EApp f as          -> app f as
      EIf c t f          -> app "if" [c, t, f]
      _                  -> "(\x2026)"
    app f as = "(" <> T.unwords (f : map go as) <> ")"

-- | JSON-NOEQ (JSON-1): equality is denied at the sealed @Json@ carrier.
--
-- Three consumers, because @=@ and @!=@ are 'EOp' (Parser.hs:933-935) while
-- @list-contains@ is an ordinary 'EApp':
--
-- >  =  : TFn [TVar "a", TVar "a"] TBool
-- >  != : TFn [TVar "a", TVar "a"] TBool
-- >  list-contains : TFn [TList (TVar "a"), TVar "a"] TBool
--
-- @list-contains@ is the path a review of this design missed, and it is
-- reachable rather than hypothetical: @json-array@ produces exactly the
-- @list[Json]@ it consumes.
--
-- Denied rather than defined, for two reasons. Structural equality on any
-- representation makes representation detail (key order) observable program
-- behaviour, and equality at an opaque carrier silently drops a `def` from
-- body-faithful to fallback with no diagnostic -- measured on @Command@, the
-- nearest existing analogue, controlled against @int@ (faithful) and @string@
-- (fallback). The idiom for a program that needs it is
-- @(= (json-serialize a) (json-serialize b))@, where what is compared is stated.
--
-- Checked against the per-call-site substitution rather than the raw argument
-- types, so @Result[Json, string]@ and @list[Json]@ are caught by the same test
-- that catches a bare @Json@.
jsonEqConsumers :: Set.Set Name
jsonEqConsumers = Set.fromList ["=", "!=", "list-contains"]

checkJsonNoEq :: Name -> Map.Map Name Type -> TC ()
checkJsonNoEq name subst =
  when (name `Set.member` jsonEqConsumers) $ do
    am <- gets tcAliasMap
    when (any (mentionsJson am) (Map.elems subst)) $
      tcErrorK "json-equality-denied" $
        "'" <> name <> "' is not defined at type '" <> jsonTypeName
        <> "': equality on a sealed JSON value would expose member order as "
        <> "observable behaviour. Compare serializations instead: "
        <> "(= (json-serialize a) (json-serialize b))"

-- | CTOR-FN-FIELD-1: equality is undefined at a type that contains a function,
-- @Command@ or @Promise@ (docs/design/equality-capable-types-proposal.md).
-- Generalizes 'checkJsonNoEq' over the same three consumers and the same
-- per-call-site substitution. Before this check, @(= f g)@ on two functions
-- passed @check@ and failed GHC with @No instance for Eq@.
--
-- A substitution that mentions @Json@ is left to 'checkJsonNoEq', so that case
-- keeps its single existing error and message. The two kinds stay separate
-- because @json-equality-denied@ is a shipped message.
checkEqDefined :: Name -> Map.Map Name Type -> TC ()
checkEqDefined name subst =
  when (name `Set.member` jsonEqConsumers) $ do
    am <- gets tcAliasMap
    let tys = Map.elems subst
    unless (any (mentionsJson am) tys) $
      case [ (ty, w) | ty <- tys, Just w <- [noEqWitness am ty] ] of
        []          -> pure ()
        -- GENERICS-1: the missing equality is a type parameter's constraint.
        ((ty, TParam p _):_) -> tcConstraintMissing name ty p TCEq
        ((ty, w):_) ->
          tcErrorK "equality-undefined" $
            "'" <> name <> "' is not defined at type '" <> typeLabel ty
            <> "': it contains " <> describe w
            <> "; functions, Command and Promise values have no equality. "
            <> "Match on the constructor and compare a field that has one."
  where
    describe w = case w of
      TCustom "Command" -> "a Command"
      TPromise _        -> "a Promise (" <> typeLabel w <> ")"
      _                 -> "a function (" <> typeLabel w <> ")"

-- | GENERICS-1: an operation inside a generic definition needs a class that a
-- rigid type parameter's declared constraint does not entail. Reported as
-- @constraint-missing@ rather than @equality-undefined@ / @order-undefined@ /
-- @map-key-undefined@, because the fix is to the declaration, not the call:
-- the message names the parameter and the constraint to declare.
tcConstraintMissing :: Name -> Type -> Name -> TyConstraint -> TC ()
tcConstraintMissing op ty p want =
  tcErrorK "constraint-missing" $
    "'" <> op <> "' needs " <> what want <> " at type '" <> typeLabel ty
    <> "', and type parameter '" <> p <> "' does not declare it; "
    <> "declare it as (" <> p <> " " <> tyConstraintLabel want <> ") in :type-params"
  where
    what TCEq  = "equality"
    what TCOrd = "an order"
    what TCKey = "a map key"

-- | LIST-SORT-1: the sorted type of @list-sort@ (its element type) and of
-- @list-sort-by@ (its key's result type) must be in the ordered types O
-- (docs/design/collect-order-1-proposal.md). Reads the call's FRESHENED
-- parameter types under the call-site substitution, so the test does not
-- depend on the spelling 'freshenFnType' gives a type variable. Before this
-- check, a list of a user sum type passed @check@ and failed GHC with
-- @No instance for Ord@, because codegen derives no Ord.
checkOrdDefined :: Name -> [Type] -> Map.Map Name Type -> TC ()
checkOrdDefined name paramTypes subst =
  case (name, map (applySubst subst) paramTypes) of
    ("list-sort",    TList e : _)         -> refuse "type" e sortHint
    ("list-sort-by", _ : TFn _ k : _)     -> refuse "key type" k keyHint
    -- GENERIC-COMPARE-1: an unresolved operand type passes (AMBIG-TVAR-1),
    -- as every walk accepts a 'TVar'; a rigid parameter needs `ord`.
    ("compare",      a : _)               -> refuse "type" a compareHint
    _                                     -> pure ()
  where
    refuse what ty hint = do
      am <- gets tcAliasMap
      case noOrdWitness am ty of
        Nothing -> pure ()
        -- GENERICS-1: the missing order is a type parameter's constraint.
        Just (TParam p _) -> tcConstraintMissing name ty p TCOrd
        Just w  ->
          tcErrorK "order-undefined" $
            "'" <> name <> "' is not defined at " <> what <> " '" <> typeLabel ty <> "'"
            <> (if w == ty then "" else ": it contains '" <> typeLabel w <> "'")
            <> ". Only int, string, bool and pairs of them are ordered. " <> hint
    sortHint = "Sort by a key in that set: (list-sort-by xs (fn [x: T] key))."
    keyHint  = "Return a key of type int, string, bool or a pair of them, "
               <> "for example (pair (- 0 n) name)."
    compareHint = "Compare a key in that set instead, for example (compare (key x) (key y))."

-- | COMP-4 (a): True iff @func@ is a constructor of an admissible (acyclic-
-- closure) sum type. A recursive datatype (Tree = Node Tree Tree) is excluded so
-- z3's datatype theory stays decidable. Mirrors FixpointEmit.admissibleDatatype
-- — kept local to avoid a TypeCheck→FixpointEmit import; a future refactor shares
-- it via Syntax. Construction of an admissible sum is strict-core-admissible.
isAdmissibleConstructor :: Map.Map Name Type -> Name -> Bool
isAdmissibleConstructor am func =
  or [ go Set.empty (TCustom n)
     | (n, TSumType ctors) <- Map.toList am, func `elem` map fst ctors ]
  where
    go seen t = case sumOf t of
      Nothing -> True
      Just (nm, ctors)
        | nm `Set.member` seen -> False
        | otherwise -> all (go (Set.insert nm seen)) [ pt | (_, Just pt) <- ctors ]
    sumOf t = case t of
      TSumType ctors -> Just ("", ctors)
      TCustom n      -> case Map.lookup n am of
                          Just (TSumType ctors) -> Just (n, ctors)
                          Just other            -> sumOf other
                          Nothing               -> Nothing
      _              -> Nothing

-- 'erFullyVerifiedAdmissible' lives in LLMLL.Syntax (BYTES-TABULATE-1: the
-- emitter reads it for an imported generator).

-- | DEF-ADMIT-XMOD-1: 'tcFnResolve' for one module. The termination-assumed
-- set is the caller closure of the undischarged cycles over the qualified
-- graph, the set the verify headline names; "discharged" reads the
-- staleness-gated evidence already seeded into the contract status (imports
-- qualified, the entry file bare), so an edited body loses its discharge.
fnResolveMap :: ModuleCache -> Map Name ContractStatus -> [Statement] -> Map Name (Maybe Name)
fnResolveMap cache cs stmts =
  Map.fromList
    [ (n, listToMaybe [ v | r <- rs, Just v <- [Map.lookup r closure] ])
    | n <- written, let rs = resolve n, not (null rs) ]
  where
    g        = qualifiedCallGraph cache stmts
    closure  = callerClosure g (undischargedCycleMembers g discharged)
    discharged = Map.keysSet (Map.filter (maybe False total . csPost) cs)
    total er = isVerifiedLevel (erDisplayLevel er) && erTerminationVerified er
    resolve  = resolveIn cache stmts
    written  = nub (concat [ extractCalls b ++ extractRefs (map fst ps) b
                           | s <- stmts, Just (_, ps, _, _, b) <- [normalizeDefStmt s] ])

-- | REC-DESCENT Phase 3: cyclic call-graph SCC members (the recursive
-- functions). Local mirror of 'ObligationAssembly.recursiveNames', kept here to
-- avoid the TypeCheck→ObligationAssembly import cycle (the same pattern
-- 'TrustReport.cyclicSccMembers' uses).
cyclicMembers :: [Statement] -> Set.Set Name
cyclicMembers stmts =
  let cg   = buildCallGraph stmts
      sccs = stronglyConnComp [(n, n, deps) | (n, deps) <- Map.toList cg]
  in Set.fromList [n | CyclicSCC ns <- sccs, n <- ns]

-- | Emit a structured non-exhaustive-match error using the registered diagnostic.
tcEmitNonExhaustive :: Name -> [Name] -> [Name] -> TC ()
tcEmitNonExhaustive typeName missing covered = do
  fn <- gets (maybe "<top>" id . tcCurrentFn)
  modify $ \s -> s
    { tcErrors = tcErrors s ++ [mkNonExhaustiveMatch fn typeName missing covered] }

-- | 'tcEmitNonExhaustive' with a repair appended to the message (BYTES-READ-1).
tcEmitNonExhaustiveRepair :: Name -> [Name] -> [Name] -> Text -> TC ()
tcEmitNonExhaustiveRepair typeName missing covered repair = do
  fn <- gets (maybe "<top>" id . tcCurrentFn)
  let d = mkNonExhaustiveMatch fn typeName missing covered
  modify $ \s -> s { tcErrors = tcErrors s ++ [d { diagMessage = diagMessage d <> repair }] }

-- | The initial 'TCState', shared by the three entry points below.
--
-- Factored out with ADMIT-SHARED for one reason: the alias map is no longer
-- inert at the 'structuralUnify' seam. That seam reads 'tcAliasMap' to decide
-- admissibility, so an entry point that hardcodes 'Map.empty' silently DISABLES
-- the guard for anything it runs. Three positional 19-field constructions each
-- pinning that field to empty is how such a hole stays invisible.
-- EFFECT-RESP: 'builtinAliases' is unioned UNDER the caller's map here rather
-- than at each call site, for the same reason the constructor was factored out
-- in the first place: an entry point that misses the seed silently disables
-- Response exhaustiveness for everything it runs, and that is invisible from
-- the call site.
initialTCState :: GrammarMode -> TypeEnv -> AliasMap -> Bool -> Bool -> TCState
initialTCState gm env am sketch strict =
  TCState env [] (Map.union am builtinAliases) Nothing False sketch [] [] Map.empty Map.empty Map.empty []
          strict gm False 0 Map.empty [] Map.empty Map.empty Map.empty Map.empty
          Map.empty Set.empty Map.empty Map.empty Map.empty Map.empty

-- | Run the type checker monad.
runTC :: GrammarMode -> TypeEnv -> TC a -> (a, [Diagnostic])
runTC gm env = runTCWithAliases gm env Map.empty

-- | Run the type checker monad with a pre-seeded alias environment.
--
-- ADMIT-SHARED: 'runTC' seeds an EMPTY 'tcAliasMap', which is correct for its
-- callers (whole-file entry points populate the map themselves in
-- 'checkStatements') but wrong for a direct 'structuralUnify' unit test over an
-- ALIASED fact-asserting type — @admits Map.empty (TCustom "BoolMap")@ is False,
-- so such a test would exercise a disabled guard and pass vacuously. This
-- project has shipped a dead WILD-ASSUME guard twice (the exact-@TVar "?"@
-- equality that made the first implementation completely dead, and CR-01's
-- narrower-than-the-emitter match); a third variant hiding in the test harness
-- is cheap to foreclose. SA-19 uses this entry point.
runTCWithAliases :: GrammarMode -> TypeEnv -> AliasMap -> TC a -> (a, [Diagnostic])
runTCWithAliases gm env am action =
  let (result, st) = runState action (initialTCState gm env am False False)
  in (result, tcErrors st)

-- | Run the type checker in sketch mode.
runTCSketch :: GrammarMode -> TypeEnv -> TC a -> (a, TCState)
runTCSketch gm env action = runState action (initialTCState gm env Map.empty True False)

-- | v0.3: Emit a trust-gap warning if a contract clause is unproven and
-- not covered by a (trust ...) declaration.
--
-- TRUST-LEVEL-FLOOR-1: a declaration states the evidence level the caller
-- accepted, so it silences the gap only while the checked level @vl@ covers the
-- declared level @tl@ (a floor). Before, the test was @evidenceCovers tl vl@ (a
-- ceiling): a stale @tested@ record demoted to @asserted@ stayed silent under
-- @(trust f :level tested)@, and better evidence than declared warned.
emitTrustGap :: Name -> Map Name DisplayLevel -> Maybe DisplayLevel -> TC ()
emitTrustGap _ _ Nothing = pure ()
emitTrustGap _ _ (Just vl) | isSolverBacked vl = pure ()  -- solver-backed: no gap
emitTrustGap func trusts (Just vl) =
  case Map.lookup func trusts of
    Just tl | evidenceCovers vl tl -> pure ()  -- evidence meets the declared floor
    mDeclared -> do
      ptr <- gets tcPointerStack
      let ptrText = "/" <> T.intercalate "/" (reverse ptr)
          -- 'tested-joint' has no surface level; accepting it means 'asserted'.
          hint = case vl of
            DLTestedJoint _ -> "asserted"
            _               -> dlSurfaceLabel vl
      modify $ \s -> s { tcErrors = tcErrors s ++
        [mkTrustGapDeclaredWarning func (dlSurfaceLabel vl) hint
           (fmap dlSurfaceLabel mDeclared) ptrText] }

-- | Push a path segment onto the pointer stack, run action, then pop (D4).
-- Structurally identical to withEnv: push/run/pop.
-- Safe pop guards against underflow on programming errors.
withSegment :: Text -> TC a -> TC a
withSegment seg action = do
  modify $ \s -> s { tcPointerStack = tcPointerStack s ++ [seg] }
  result <- action
  modify $ \s -> s { tcPointerStack =
    case tcPointerStack s of { [] -> []; xs -> init xs } }
  pure result

-- | Reconstruct the RFC 6901 JSON Pointer from the current segment stack.
currentPointer :: TC Text
currentPointer = do
  stack <- gets tcPointerStack
  pure $ "/" <> T.intercalate "/" stack

-- | Record a named hole with its status and local typing context (sketch mode only).
-- v0.3.5 (Phase C): snapshots the env delta (tcEnv \\ builtinEnv) with provenance
-- at the hole site. This is the complete Γ visible to the agent filling this hole.
recordHole :: Name -> HoleStatus -> TC ()
recordHole name status = do
  sketch <- gets tcSketchMode
  when sketch $ do
    ptr <- currentPointer   -- reads tcPointerStack via currentPointer
    -- v0.3.5 C2: snapshot tcEnv delta with provenance
    env <- gets tcEnv
    prov <- gets tcProvenance
    defs <- gets tcDefs
    hyps <- gets tcHyps
    let delta = Map.difference env builtinEnv
        -- Build ScopeBinding map: join type from env with source from provenance,
        -- and (OBLIG-1 v2a) the let-binding RHS from tcDefs.
        -- Default to SrcLetBinding for bindings without explicit provenance
        -- (e.g. top-level definitions registered in checkStatements).
        scopedDelta = Map.mapWithKey (\k t ->
          ScopeBinding t (Map.findWithDefault SrcLetBinding k prov) (Map.lookup k defs)) delta
    -- OBLIG-1 v2b: tcHyps is innermost-first (a push stack); the brief reads
    -- outermost-first (path order), hence the reverse.
    modify $ \s -> s { tcHoles = SketchHole ("?" <> name) status ptr scopedDelta (reverse hyps) : tcHoles s }

-- | Emit an ambiguous-hole diagnostic to the error accumulator.
emitAmbiguous :: Name -> Type -> Type -> TC ()
emitAmbiguous name t1 t2 = do
  let msg = "conflicting constraints: " <> typeLabel t1 <> " vs " <> typeLabel t2
  modify $ \s -> s { tcErrors = tcErrors s ++
    [(mkError Nothing ("ambiguous-hole \"?" <> name <> "\" — " <> msg))
       { diagKind = Just "ambiguous-hole"
       , diagHole = Just ("?" <> name)
       }] }

-- ---------------------------------------------------------------------------
-- Entry Points
-- ---------------------------------------------------------------------------

-- | Type-check a list of top-level statements.
typeCheck :: GrammarMode -> TypeEnv -> [Statement] -> DiagnosticReport
typeCheck gm env stmts =
  let (_, diags) = runTC gm env (checkStatements stmts)
      hasErrors  = any ((== SevError) . diagSeverity) diags
  in DiagnosticReport
    { reportPhase       = "typecheck"
    , reportDiagnostics = diags
    , reportSuccess     = not hasErrors
    }

-- | Type-check a full Module.
typeCheckModule :: GrammarMode -> TypeEnv -> Module -> DiagnosticReport
typeCheckModule gm env m = typeCheck gm env (moduleBody m)

-- | Type-check with an existing ModuleCache.
-- Seeds the TypeEnv with all qualified names from imported modules before
-- running the standard single-file check. Empty cache = single-file path.
-- v0.3: also seeds tcContractStatus for trust-gap warnings.
typeCheckWithCache :: GrammarMode -> ModuleCache -> TypeEnv -> [Statement] -> DiagnosticReport
typeCheckWithCache gm = typeCheckWithCacheMode gm False

-- | v0.6.3: Strict typecheck — unbound vars and unknown fns are hard errors.
typeCheckStrict :: GrammarMode -> TypeEnv -> [Statement] -> DiagnosticReport
typeCheckStrict gm env stmts =
  let (_, diags) = runTCStrict gm env (checkStatements stmts)
      hasErrors  = any ((== SevError) . diagSeverity) diags
  in DiagnosticReport
    { reportPhase       = "typecheck"
    , reportDiagnostics = diags
    , reportSuccess     = not hasErrors
    }

runTCStrict :: GrammarMode -> TypeEnv -> TC a -> (a, [Diagnostic])
runTCStrict gm env action =
  let (result, st) = runState action (initialTCState gm env Map.empty False True)
  in (result, tcErrors st)

-- | v0.6.3: Strict typecheck with module cache.
typeCheckStrictWithCache :: GrammarMode -> ModuleCache -> TypeEnv -> [Statement] -> DiagnosticReport
typeCheckStrictWithCache gm cache = typeCheckWithCacheMode' gm True cache Map.empty

-- | ADMIT-VERIFIED (Option 2, seam 6): strict typecheck variant that also seeds
-- 'tcContractStatus' with the entry file's OWN persisted (bare-keyed)
-- ContractStatus, so the same-file warm path can admit a strict-core
-- 'def'→'def' call whose callee was verified in a prior pass. The caller MUST
-- pass evidence already validated by 'downgradeStaleVerifiedSidecar' (so an
-- absent/stale hash has been demoted before it reaches the admission leg).
-- The entry seed unions OVER the cache-qualified seed (it is the local file's
-- own bare names; there is no key collision with qualified import keys).
typeCheckStrictWithCacheAndStatus
  :: GrammarMode -> ModuleCache -> Map Name ContractStatus -> TypeEnv -> [Statement] -> DiagnosticReport
typeCheckStrictWithCacheAndStatus gm = typeCheckWithCacheMode' gm True

-- | FQ-RESULT-SORT-1: 'typeCheckStrictWithCacheAndStatus' plus tau_ret. Used by the
-- entry verify path, where the report and the emitter call sit in the same scope.
typeCheckStrictWithCacheAndStatusRet
  :: GrammarMode -> ModuleCache -> Map Name ContractStatus -> TypeEnv -> [Statement]
  -> (DiagnosticReport, Map Name Type)
typeCheckStrictWithCacheAndStatusRet gm = typeCheckWithCacheModeRet' gm True

-- | FQ-RESULT-SORT-1: 'typeCheckWithCache' plus tau_ret, for the module import path.
typeCheckWithCacheRet
  :: GrammarMode -> ModuleCache -> TypeEnv -> [Statement] -> (DiagnosticReport, Map Name Type)
typeCheckWithCacheRet gm cache = typeCheckWithCacheModeRet' gm False cache Map.empty

-- | Internal: shared implementation for typeCheckWith(Strict)Cache(WithMode).
typeCheckWithCacheMode :: GrammarMode -> Bool -> ModuleCache -> TypeEnv -> [Statement] -> DiagnosticReport
typeCheckWithCacheMode gm strict cache = typeCheckWithCacheMode' gm strict cache Map.empty

-- | Internal: as 'typeCheckWithCacheMode', plus an entry-file ContractStatus
-- seed (bare-keyed) unioned into 'tcContractStatus' (ADMIT-VERIFIED seam 6).
typeCheckWithCacheMode'
  :: GrammarMode -> Bool -> ModuleCache -> Map Name ContractStatus -> TypeEnv -> [Statement] -> DiagnosticReport
typeCheckWithCacheMode' gm strict cache entryCS baseEnv stmts =
  fst (typeCheckWithCacheModeRet' gm strict cache entryCS baseEnv stmts)

-- | FQ-RESULT-SORT-1: 'typeCheckWithCacheMode'' plus the recorded effective return
-- types (tau_ret per definition). This is the single shared implementation; the
-- report-only wrapper above discards the map, so all pre-existing callers keep their
-- signatures. Both consumers that need tau_ret route through here: the entry verify
-- path (via 'typeCheckStrictWithCacheAndStatusRet') and the module import path
-- (via 'typeCheckWithCacheRet', called in Module.hs just before the ModuleEnv
-- is built).
typeCheckWithCacheModeRet'
  :: GrammarMode -> Bool -> ModuleCache -> Map Name ContractStatus -> TypeEnv -> [Statement]
  -> (DiagnosticReport, Map Name Type)
typeCheckWithCacheModeRet' gm strict cache entryCS baseEnv stmts =
  let (r, rts, _) = typeCheckWithCacheModeSites' gm strict cache entryCS baseEnv stmts
  in (r, rts)

-- | GENERICS-1: strict typecheck with module cache, plus the generic site
-- table that the specialization pass reads.
typeCheckStrictWithCacheSites
  :: GrammarMode -> ModuleCache -> TypeEnv -> [Statement] -> (DiagnosticReport, GenericSites)
typeCheckStrictWithCacheSites gm cache baseEnv stmts =
  let (r, _, sites) = typeCheckWithCacheModeSites' gm True cache Map.empty baseEnv stmts
  in (r, sites)

-- | GENERICS-1: 'typeCheckStrictWithCacheAndStatusRet' plus the site table,
-- for the verify path, which seeds the entry sidecar, reads tau_ret and hands
-- the site table to the specialization pass from one check.
typeCheckStrictWithCacheAndStatusRetSites
  :: GrammarMode -> ModuleCache -> Map Name ContractStatus -> TypeEnv -> [Statement]
  -> (DiagnosticReport, Map Name Type, GenericSites)
typeCheckStrictWithCacheAndStatusRetSites gm = typeCheckWithCacheModeSites' gm True

-- | GENERICS-1: 'typeCheckWithCacheRet' plus the site table, for the module
-- loader, which stores it in 'meGenericSites'.
typeCheckWithCacheRetSites
  :: GrammarMode -> ModuleCache -> TypeEnv -> [Statement]
  -> (DiagnosticReport, Map Name Type, GenericSites)
typeCheckWithCacheRetSites gm cache = typeCheckWithCacheModeSites' gm False cache Map.empty

-- | GENERICS-1: the single shared implementation, now returning the site
-- table beside the report and tau_ret. The wrappers above drop what their
-- callers do not read, so every pre-existing signature is unchanged.
typeCheckWithCacheModeSites'
  :: GrammarMode -> Bool -> ModuleCache -> Map Name ContractStatus -> TypeEnv -> [Statement]
  -> (DiagnosticReport, Map Name Type, GenericSites)
typeCheckWithCacheModeSites' gm strict cache entryCS baseEnv stmts =
  let -- XMOD-SIB-RESOLVE-1: every seed below reads this module's own build
      -- closure ('cl'), never the whole cache. The loader checks a dependency
      -- against every module loaded SO FAR (Module.loadFromFile), so seeding
      -- from 'cache' let a dependency see a module it never imported whenever
      -- the entry happened to load that module first: its names, its contract
      -- status, its type aliases and its return types. For the entry the cache
      -- IS its closure, so nothing changes there.
      -- Inject qualified names from the closure's modules
      seededEnv = Map.foldlWithKey' seedModule baseEnv cl
      -- v0.3: merge contract status from the closure's modules (qualified names)
      seededCSImports = Map.foldlWithKey' seedStatus Map.empty cl
      -- ADMIT-VERIFIED: the entry file's own bare-keyed evidence wins on a key
      -- clash (it is the live file's verdict).
      seededCS  = Map.union entryCS seededCSImports
      -- XMOD-ALIAS: seed the alias map with imported type aliases (bare-keyed),
      -- so that an imported refinement/dependent alias (e.g. PositiveInt) can be
      -- unfolded to its base type by 'expandAlias' when the importing module does
      -- arithmetic/comparison on a value of that type. Without this, the imported
      -- alias stays an opaque TCustom and '>='/'-' reject it, whereas the same
      -- code in-module type-checks. Type annotations on params are written bare
      -- (regardless of 'open'), so bare keys are the correct form. Local STypeDefs
      -- shadow these in 'checkStatements' (local wins; same direction as 'open').
      -- EFFECT-RESP: 'builtinAliases' goes UNDER the imported ones, so a
      -- cached module can never displace a sealed type. This site does not
      -- route through 'initialTCState', so it needs its own union.
      seededAliases = Map.union (Map.foldl seedAliases Map.empty cl) builtinAliases
      (_, st) = runState (checkStatements stmts)
        (TCState seededEnv [] seededAliases Nothing False False [] [] seededCS Map.empty Map.empty [] strict gm False 0 Map.empty [] Map.empty Map.empty Map.empty
                 (fnResolveMap cl seededCS stmts)
                 (closureDecls cl)
                 (Set.fromList [ p | p <- importsOf stmts, Map.member p cl ])
                 Map.empty
                 (genericDeclsOf cl)
                 (importedProductsOf cl)
                 (genKindsOf cl))
      -- XMOD-SCOPE R1: one declaration for each top-level name in this
      -- module's build closure. The closure is this module's own imports,
      -- transitively ('closureOf'), not the whole cache, so a collision inside
      -- a dependency's closure fails that dependency's load, and a collision
      -- between two branches fails only the module that joins them.
      -- XMOD-SCOPE R2: a qualified type the loader could not resolve, whose
      -- prefix is a module in the closure.
      cl = closureOf stmts cache
      -- XMOD-SIB-RESOLVE-1: a module in the closure that names another closure
      -- module it does not import ('sib.f' in dep, with sib imported only by
      -- the entry). Codegen strips every build module's qualifier, so the
      -- call would link; this is the only place that sees both modules.
      scopeDiags = checkBuildScope stmts cl ++ unresolvedQualifiedTypes stmts cl
                   ++ foreignQualifiedRefs stmts cl
      diags = scopeDiags ++ tcErrors st
      hasErrors = any ((== SevError) . diagSeverity) diags
      -- RET-RESOLVE: the pass runs AFTER the report is taken, and every
      -- accumulator of its own runs is discarded (SC2'). 'diags' comes from the
      -- run on the line above, so the type channel's accept set, its reject set
      -- and its diagnostic list cannot move. That is by construction and not by
      -- inspection, which is why 'PASS-1' asserts it directly.
      resolvedRet = resolveRetTypes gm strict seededEnv seededAliases seededCS
                                    (qualifiedRetSeed cl) stmts (tcRetTypes st)
  in ( DiagnosticReport
         { reportPhase       = "typecheck"
         , reportDiagnostics = diags
         , reportSuccess     = not hasErrors
         }
     , resolvedRet
     , tcGenericSites st
     )
  where
    -- RET-RESOLVE (cross-module): a cached module's 'meRetTypes' is ALREADY
    -- resolved, because the loader typechecks that module through this same
    -- seam. 'seededEnv' carries the module's exports instead, and an export's
    -- return type comes from 'Module.toExport', which reads the raw annotation
    -- and so still holds 'TVar "?"' for an unannotated head. Seeding the
    -- qualified names is what lets a call to 'mod.fn' resolve in the entry
    -- module. Right-biased like 'seedModule' above, for the same reason.
    qualifiedRetSeed = Map.foldlWithKey' seedRet Map.empty
    seedRet acc path menv =
      let prefix = T.intercalate "." path <> "."
      in Map.union (Map.mapKeys (prefix <>) (meRetTypes menv)) acc
    seedModule acc path menv =
      let prefix = T.intercalate "." path <> "."
          qualified = Map.mapKeys (prefix <>) (meExports menv)
      in Map.union qualified acc
    seedStatus acc path menv =
      let prefix = T.intercalate "." path <> "."
          qualified = Map.mapKeys (prefix <>) (meContractStatus menv)
      in Map.union qualified acc
    -- XMOD-ALIAS: imported aliases keyed by their bare name. Left-biased union
    -- over the cache fold makes the first module a colliding name appears in win
    -- (deterministic; same bias as the qualified-name/status seeds above).
    seedAliases acc menv = Map.union (meAliasMap menv) acc

-- | MUL-VAR-1 Rev 3a: each function of a closure module whose body or
-- contract holds a product of two non-constant terms ('firstNonConstProduct',
-- the emitter's test), under its qualified name (the key 'seedStatus' gives
-- its contract status), with the first such product: body first, then pre,
-- then post. DIV-VAR-1 (N1): a `/` or `mod` by a divisor that is not ground
-- ('firstVarDivision') is named the same way; in one clause a product is
-- named before a division. DIV-WD-REFUTE-LOST-1 (adversary L2): with the
-- clause that holds it, @body@, @pre@ or @post@.
importedProductsOf :: ModuleCache -> Map Name (Text, Expr)
importedProductsOf cl = Map.fromList
  [ (T.intercalate "." path <> "." <> n, p)
  | (path, menv) <- Map.toList cl
  , st <- meStatements menv
  , Just (n, _, _, c, b) <- [normalizeDefStmt st]
  , Just p <- [listToMaybe (mapMaybe firstNonLinear
                 (("body", b) : catMaybesL [("pre", contractPre c), ("post", contractPost c)]))] ]
  where
    catMaybesL xs = [ (k, x) | (k, Just x) <- xs ]
    firstNonLinear (k, e) = (,) k <$> maybe (firstVarDivision e) Just (firstNonConstProduct e)

-- | BYTES-TABULATE-1: every definition of a closure module, under its
-- qualified name, with (declared with def, has an authored post): what the
-- generator slot of bytes-tabulate asks of a name.
genKindsOf :: ModuleCache -> Map Name (Bool, Bool)
genKindsOf cl = Map.fromList
  [ (T.intercalate "." path <> "." <> n, k)
  | (path, menv) <- Map.toList cl
  , st <- meStatements menv
  , Just (n, k) <- [genKindOf st] ]

-- | BYTES-TABULATE-1: a definition's name with (declared with def, has an
-- authored post). A refinement-typed return alone is not a post.
genKindOf :: Statement -> Maybe (Name, (Bool, Bool))
genKindOf st = case normalizeDefStmt st of
  Just (n, _, _, c, _) -> Just (n, (isDefForm, isJust (contractPost c)))
  Nothing              -> Nothing
  where
    isDefForm = case st of
      SDef{}      -> True
      SDefLogic{} -> True
      _           -> False

-- | GENERICS-1: the declared type parameters of every generic def-shell in a
-- closure, under its qualified name (the key 'seedModule' gives its type).
genericDeclsOf :: ModuleCache -> Map Name [(Name, Maybe TyConstraint)]
genericDeclsOf cl = Map.fromList
  [ (T.intercalate "." path <> "." <> n, tps)
  | (path, menv) <- Map.toList cl
  , SDefShell{defShellName = n, defShellTypeParams = tps} <- meStatements menv
  , not (null tps) ]

-- ---------------------------------------------------------------------------
-- Statement Checking
-- ---------------------------------------------------------------------------

-- | Build top-level environment from definitions, then check each statement.
checkStatements :: [Statement] -> TC ()
checkStatements rawStmts = do
  -- FFI-CONV-1 (E20): a boundary type outside a haskell.* interface entry,
  -- reported on the source statements.
  -- FFI-E20-CASCADE-1: the rest of the check runs on a copy with each misused
  -- boundary type lowered to its LLMLL type, so E20 is the only error the
  -- misuse causes (no follow-on type-mismatch from an opaque TCustom). The
  -- lowering is the identity on a program with no E20.
  forM_ (ffiBoundaryMisuse rawStmts) $ \n ->
    tcErrorK "ffi-type-unsupported" $
      "unknown type '" <> n <> "': boundary types are valid only inside a haskell.* interface entry"
  let stmts = lowerBoundaryMisuse rawStmts
  -- First pass: collect all top-level function and type names
  -- RET-RESOLVE: 'collectTopLevel' seeds every unannotated head at 'TVar "?"'
  -- on every run, so a later round of the Kleene pass cannot see an earlier
  -- round's answer unless it is applied here. 'tcRetSeed' is EMPTY in every
  -- normal check, which makes 'applyRetSeed' the identity there.
  retSeed <- gets tcRetSeed
  let topLevel  = map (applyRetSeed retSeed) (mapMaybe collectTopLevel stmts)
      aliasMap  = Map.fromList [(n, body) | STypeDef n body <- stmts]
      -- v0.3: collect trust declarations into tcTrusts
      trustMap  = Map.fromList [(trustTarget s, trustLevel s) | s@STrust{} <- stmts]
  -- Populate alias map so expandAlias can resolve TCustom aliases in unify.
  -- XMOD-ALIAS: union the current-module aliases OVER any imported aliases that
  -- 'typeCheckWithCacheMode'' pre-seeded into 'tcAliasMap' (local STypeDefs
  -- shadow imports; same direction as 'open'). The single-file path seeds an
  -- empty 'tcAliasMap', so this is a no-op union there.
  -- v0.4 CAP-1: store top-level statements for capability checks in inferExpr
  modify $ \s -> s { tcAliasMap = Map.union aliasMap (tcAliasMap s), tcTrusts = Map.union trustMap (tcTrusts s), tcModuleStmts = stmts }
  -- BYTES-TABULATE-1: this module's own definitions, bare-keyed, over the
  -- qualified closure seed (local wins, as for 'tcGenericDecls').
  modify $ \s -> s { tcGenKinds = Map.union
      (Map.fromList (mapMaybe genKindOf stmts)) (tcGenKinds s) }
  -- GENERICS-1: this module's own generic definitions, bare-keyed, over the
  -- qualified closure seed.
  modify $ \s -> s { tcGenericDecls = Map.union
      (Map.fromList [ (n, tps) | SDefShell{defShellName = n, defShellTypeParams = tps} <- stmts
                               , not (null tps) ])
      (tcGenericDecls s) }
  -- Fix 3: detect type alias cycles and emit diagnostics.
  -- Self-reference inside TSumType payloads is legitimate recursive-ADT structure,
  -- not an alias cycle (e.g. (type Tree (| Leaf unit | Node Tree)) is valid).
  --
  -- ADMIT-SHARED: this stays a separate traversal from
  -- 'LLMLL.TypeAdmissibility.normalizeTy', deliberately. It computes the SET OF
  -- NAMES participating in a cycle (a normalizer computes no such set), and its
  -- TSumType policy is the OPPOSITE of the normalizer's: payloads are excluded
  -- here because a recursive ADT is legitimate, and included there because
  -- property A1 must hold at component positions. Both policies are right for
  -- their purpose; merging them would either red-line the recursive-ADT case
  -- below or open an A1 hole at sum-payload positions.
  let collectCustomNames :: Type -> Set.Set Name
      collectCustomNames ty = case ty of
        TCustom n        -> Set.singleton n
        TList a          -> collectCustomNames a
        TMap k v         -> collectCustomNames k <> collectCustomNames v
        TResult a b      -> collectCustomNames a <> collectCustomNames b
        TPair a b        -> collectCustomNames a <> collectCustomNames b
        TPromise a       -> collectCustomNames a
        TFn args ret     -> foldMap collectCustomNames args <> collectCustomNames ret
        TSumType _       -> Set.empty   -- self-reference in constructor payloads is recursion, not a cycle
        TDependent _ b _ -> collectCustomNames b
        _                -> Set.empty
      aliasGraph = Map.map collectCustomNames aliasMap
      -- DFS: returns all names participating in any cycle
      detectCycles :: Set.Set Name
      detectCycles =
        let reachable start = go' Set.empty start
              where
                go' :: Set.Set Name -> Name -> Set.Set Name
                go' visited n
                  | n `Set.member` visited = Set.singleton n
                  | otherwise = case Map.lookup n aliasGraph of
                      Nothing   -> Set.empty
                      Just deps -> foldMap (go' (Set.insert n visited))
                                           (Set.toList (deps `Set.intersection` Map.keysSet aliasMap))
        in foldMap reachable (Map.keys aliasMap)
      cyclicNames = Set.toAscList detectCycles
  forM_ cyclicNames $ \n ->
    tcError $ "type alias cycle involving '" <> n <> "'"
  -- DUP-DEF-1: a top-level name is bound once per module (LLMLL.md §1.1).
  -- 'withEnv' folds with foldr, so the FIRST definition wins the environment
  -- and every later one is shadowed silently; CodegenHs emits all of them and
  -- GHC reports "Multiple declarations"; 'emitMainHs' keeps the first def-main
  -- and drops the rest. Until this pass, only GHC enforced the sentence, at
  -- build, and `check` said OK. The error is unconditional: a warning would
  -- leave `verify` and its sidecar green on a program `build` rejects.
  -- XMOD-SCOPE (proposal F6): the constructor pass below is unconditional too.
  -- An earlier comment here said a duplicate constructor still builds; it does
  -- not (GHC reports "Multiple declarations", measured as case t19).
  checkDuplicateTopLevel stmts
  checkByteStdioConsole stmts
  -- UPPER-BINDER-VERIFY-1 (QU1): a value binder may not take the name of a
  -- constructor in scope. Runs after 'tcAliasMap' holds the import closure.
  checkBinderNames stmts
  -- aoc-sound1 step 12 (ADV11): a function-typed or applied binder may not
  -- take a builtin's name. The inferred half (let, match payload and do
  -- binders) is 'checkInferredBinders', called where their types are known.
  checkBuiltinBinders stmts
  withEnv topLevel $ do
    -- Register ADT constructors as callable functions (LLMLL.md §3.3).
    let ctorBindings = collectConstructors stmts
    -- Phase 1: intra-module constructor name duplicates.
    let ctorNames = map fst ctorBindings
        dupes = ctorNames \\ nub ctorNames
    -- XMOD-SCOPE E12: an error in both modes, as DUP-DEF-1 made a duplicate
    -- binding (docs/design/xmod-scope-implementation-plan.md).
    forM_ (nub dupes) $ \dupName ->
      tcErrorK "duplicate-definition" $ "duplicate constructor name '" <> dupName
                      <> "' within or across type definitions; first definition wins"
    -- XMOD-CTOR-2 / RESULT-CTOR-COLLIDE / RESERVED-NAME-1: a user sum type
    -- may not declare a constructor named Success, Error, True or False.
    --
    -- The four names are reserved by design because they are LLMLL's own
    -- constructors, not because of any Haskell name. LLMLL has no qualified
    -- constructors, so a user `Error` would make the `(Error e)` pattern
    -- ambiguous in the source: it could name Result's constructor or the
    -- user's. The name-keyed sites in codegen (CodegenHs.rewriteCtor rewrites
    -- Success/Error to Right/Left, because Result[t,e] is emitted as
    -- Either e t) and in the verifier rely on this guard holding.
    -- RESULT-CTOR-RRW closed by design on 2026-10-13.
    --
    -- True and False are bool's match patterns (`(match b ((True) 1) ((False)
    -- 0))`, with exhaustiveness enforced in 'checkExhaustive'), so a user
    -- `True` is ambiguous in the same way. Every other constructor name that
    -- collides with a Haskell name is renamed at codegen
    -- (CodegenHs.buildRenameMap, RESERVED-NAME-1) and is not reserved here.
    forM_ (nub (map fst ctorBindings)) $ \ctorName ->
      if ctorName `elem` (["Success", "Error"] :: [Name])
        then tcErrorK "reserved-constructor-name" $
          "constructor '" <> ctorName <> "' is reserved: Success and Error are "
          <> "the constructors of Result[t,e]; rename it (for example "
          <> "'Errored' or 'Succeeded')"
        else when (ctorName `elem` (["True", "False"] :: [Name])) $
          tcErrorK "reserved-constructor-name" $
            "constructor '" <> ctorName <> "' is reserved: True and False are "
            <> "the constructors of bool; rename it"
    -- RESERVED-NAME-1: a constructor may not take a builtin's name either
    -- (the Response constructors RNone, RText, RCode, RErr, RList, RBytes are builtin
    -- keys). Before this, plain check only warned (Phase 2 below) and the
    -- strict checker in `llmll build` then rejected the same program, so check
    -- and build disagreed. Same rule and kind as the top-level form in
    -- 'checkDuplicateTopLevel'.
    let builtinCtors = [ c | c <- nub (map fst ctorBindings), Map.member c builtinEnv ]
    forM_ builtinCtors $ \ctorName ->
      tcErrorK "builtin-redefinition" $
        "'" <> ctorName <> "' is a builtin and cannot be used as a constructor "
        <> "name; rename it."
    -- Phase 2: constructor/function collisions (value namespace only).
    -- Skip TCustom entries (type names, interface names) — separate namespace.
    -- A builtin name was already reported above, so it is not reported twice.
    forM_ (filter (`notElem` builtinCtors) (nub (map fst ctorBindings))) $ \ctorName -> do
      mExisting <- tcLookup ctorName
      case mExisting of
        Just (TCustom _) -> pure ()  -- type/interface name, not value — skip
        Just existingType ->
          tcWarnOrError $ "constructor '" <> ctorName <> "' shadows existing binding of type "
                          <> typeLabel existingType
        Nothing -> pure ()
    withEnv ctorBindings $ do
      -- Second pass: check each statement with its RFC 6901 pointer context.
      -- Each segment is one RFC 6901 token: "statements" and "N" are separate.
      forM_ (zip [0 :: Int ..] stmts) $ \(i, stmt) ->
        withSegment "statements" $ withSegment (tshow i) (checkStatement stmt)
      -- GENERICS-1 rule 2: read off the complete site table.
      checkPolymorphicRecursion stmts
      -- RESP-FACT-1 (resp-fact-proposal.md §5.1 to §5.3): the control-tag fact
      -- analyses, run once per module over the merged alias map (local ∪ imported
      -- ∪ builtin, so a tag type an importer merely opens is seen and refused by
      -- the entry-module rule). Inert when the module holds no fact request.
      -- Every failure is a HARD ERROR here, so check, verify and build all stop
      -- and no fact is withheld quietly (§5.2: the quiet alternative is the
      -- def-shell silent-downgrade shape §16 already routes as a defect). The
      -- emitter and the trust report re-run the same pure analysis for the plan.
      am <- gets tcAliasMap
      case analyzeRespFacts am stmts of
        Left errs  -> forM_ errs (tcErrorK "resp-fact")
        Right plan -> forM_ (rpWarnings plan) tcWarn

-- | UPPER-BINDER-VERIFY-1 (QU1, decided 2026-12-09: refuse at check). A value
-- binder whose name is a constructor of a user sum in scope is the check error
-- @binder-names-constructor@. In scope means declared in this module or in any
-- module of its import closure, which is what 'tcAliasMap' holds here (the
-- builtin aliases, such as Response, are not user sums and are left out).
--
-- Why it is an error and not shadowing: the @llmll test@ interpreter binds such
-- a name lexically, codegen does not rename it (UPPER-BINDER-1: GHC rejects the
-- build), and a reader cannot tell @((Bx Oct) ...)@ from a constructor pattern.
-- The verifier reads binders lexically too (D8), as defence in depth for the
-- cross-module case this check cannot see (a callee parameter in a module that
-- does not import the constructor).
--
-- The binder sites: function parameters of every definition form, @let@
-- binders including destructuring patterns, match pattern binders, lambda
-- parameters, @for-all@ binders (checks and interface laws), @do@ binders and
-- @where@ (refinement) binders, wherever a type appears. An uppercase binder
-- that names no constructor (@L@) stays legal. The walk is syntactic, so it sees
-- every site once, independent of the order 'checkStatement' visits them.
checkBinderNames :: [Statement] -> TC ()
checkBinderNames stmts = do
  ctorTy <- userCtorTypes
  let refuse x = maybe (pure ()) (binderNamesCtorError x) (Map.lookup x ctorTy)
      params ps = forM_ ps $ \(x, t) -> refuse x >> ty t
      ty t = case t of
        TDependent b base e -> refuse b >> ty base >> expr e
        TList a             -> ty a
        TMap k v            -> ty k >> ty v
        TResult a b         -> ty a >> ty b
        TPair a b           -> ty a >> ty b
        TFn as r            -> mapM_ ty as >> ty r
        TPromise a          -> ty a
        TSumType cs         -> forM_ cs $ \(_, mt) -> maybe (pure ()) ty mt
        _                   -> pure ()
      pat p = case p of
        PVar x            -> refuse x
        PConstructor _ ps -> mapM_ pat ps
        _                 -> pure ()
      armPat p = case p of
        PVar _ -> pure ()
        _      -> pat p
      contract c = do
        maybe (pure ()) expr (contractPre c)
        maybe (pure ()) expr (contractPost c)
      prop pr = params (propBindings pr) >> expr (propBody pr)
      hole h = case h of
        HDelegate s         -> ty (delegateReturnType s) >> maybe (pure ()) expr (delegateOnFailure s)
        HDelegateAsync s    -> ty (delegateReturnType s) >> maybe (pure ()) expr (delegateOnFailure s)
        HProofRequired _ me -> maybe (pure ()) expr me
        _                   -> pure ()
      expr e = case e of
        ELet bs body    -> forM_ bs (\(p, mt, rhs) -> pat p >> maybe (pure ()) ty mt >> expr rhs)
                           >> expr body
        EIf c a b       -> expr c >> expr a >> expr b
        -- A whole-arm PVar is the catch-all binder. It is refused where the
        -- scrutinee type is known, in 'inferExpr (EMatch ...)' via
        -- 'checkArmCatchAllName': when it names a constructor of the
        -- scrutinee's own type 'checkPatternExpanded' gives the better advice
        -- (write ((C) ...), MATCH-NULLARY-1); any other constructor name is
        -- binder-names-constructor (adversary F1). Payload binders inside a
        -- constructor pattern are checked here.
        EMatch s arms   -> expr s >> forM_ arms (\(p, rhs) -> armPat p >> expr rhs)
        EApp _ as       -> mapM_ expr as
        EPrim _ _ as        -> mapM_ expr as
        EPair a b       -> expr a >> expr b
        EHole h         -> hole h
        EAwait a        -> expr a
        ELambda ps body -> params ps >> expr body
        EDo steps       -> forM_ steps $ \st -> maybe (pure ()) refuse (dsName st) >> expr (dsExpr st)
        _               -> pure ()
      defn ps mret c body = params ps >> maybe (pure ()) ty mret >> contract c >> expr body
      stmt s = case s of
        SDefLogic _ ps mr c b          -> defn ps mr c b
        SDef _ ps mr c b               -> defn ps mr c b
        SDefShell _ ps mr c b ds _     -> defn ps mr c b >> mapM_ expr ds
        SDefInvariant _ ps mr c b      -> defn ps mr c b
        SLetrec _ ps mr c d b          -> defn ps mr c b >> expr d
        SDefInterface _ fns laws       -> mapM_ (ty . snd) fns >> mapM_ prop laws
        STypeDef _ body                -> ty body
        SCheck pr                      -> prop pr
        SExpr x                        -> expr x
        SDefMain _ mi st md mo mstat   ->
          mapM_ expr (catMaybes [mi, Just st, md, mo, mstat])
        _                              -> pure ()
  -- RESULT-CTOR-CAPTURE (AoC B2b step 9 adversary F1): @result@ is the
  -- implicit binder of every post, so a constructor spelled @result@ in scope
  -- names a binder too. The verifier's constructor resolution bound only the
  -- parameters and read @result@ in a post as the constructor's tag (a false
  -- proof); refuse the spelling, as QU1 refuses explicit binders.
  forM_ (Map.lookup "result" ctorTy) $ \tn ->
    tcErrorK "binder-names-constructor" $
      "constructor 'result' of type '" <> tn <> "' has the name of the implicit"
      <> " binder 'result' of every post; rename the constructor (for example 'result_')"
  unless (Map.null ctorTy) $ mapM_ stmt stmts

-- | QU1: every constructor of a user sum in scope (file or import closure,
-- both in 'tcAliasMap'), mapped to its type name. Builtin aliases (Response)
-- are left out: the rule covers user sums only.
userCtorTypes :: TC (Map Name Name)
userCtorTypes = do
  am <- gets tcAliasMap
  pure $ Map.fromListWith (\_ old -> old)
    [ (c, tn) | (tn, TSumType cs) <- Map.toList am
              , not (Map.member tn builtinAliases)
              , (c, _) <- cs ]

-- | QU1: the binder-names-constructor error for binder @x@, a constructor of
-- user type @tn@.
binderNamesCtorError :: Name -> Name -> TC ()
binderNamesCtorError x tn = tcErrorK "binder-names-constructor" $
  "binder '" <> x <> "' has the name of constructor '" <> x <> "' of type '"
  <> tn <> "'; rename the binder (for example '" <> T.toLower x <> "')"

-- | AOC-B2b step 2 (adversary F1): a whole-arm catch-all binder @x@ in a
-- @match@ whose alias-expanded scrutinee type is @scrutTy@. When @x@ is a
-- constructor of the scrutinee's own type (seen through refinements),
-- 'checkPatternExpanded' refuses it with the MATCH-NULLARY-1 advice. Any other
-- constructor of a user sum in scope is refused here, whatever the scrutinee
-- type is (int, pair, a refined sum of another type ...).
checkArmCatchAllName :: Type -> Pattern -> TC ()
checkArmCatchAllName scrutTy pat = case pat of
  PVar x | x `notElem` scrutineeCtorNames scrutTy -> do
    ctorTy <- userCtorTypes
    maybe (pure ()) (binderNamesCtorError x) (Map.lookup x ctorTy)
  _ -> pure ()

-- | aoc-sound1 step 12 (ADV11): the names the compiler reads, or produces, by
-- spelling. Every builtin, and the names some reader or emitter arm matches
-- that carry no 'builtinEnv' type:
--
--   * @rem@, @^@, @**@, @%@ and the operator spellings
--     'GuardClassifier.lookupPredOp' accepts;
--   * @runtime-error@, which 'CodegenHs.emitExpr' lowers to a GHC @error@;
--   * @cons@ and @nil@, the list encoding the @llmll test@ evaluator reads
--     ('Contracts.evalBuiltinApp');
--   * @Success@ and @Error@, Result's constructors.
--
-- Spec.hs (ADV11) pins that 'CodegenHs.spellingLoweredNames' is in this set.
spelledNames :: Set.Set Name
spelledNames = Map.keysSet builtinEnv `Set.union` Set.fromList retiredSpellings

-- | aoc-sound1 step 12: the refusal of binder @x@ in definition @mFn@. The
-- message does not say which half of the rule fired, so a binder that breaks
-- both is reported once per definition.
builtinBinderError :: Maybe Name -> Name -> TC ()
builtinBinderError mFn x = do
  let msg = "binder '" <> x <> "'" <> maybe "" (\f -> " in '" <> f <> "'") mFn
            <> " has the name of a builtin. A binder that is a function, or that is"
            <> " applied, may not take a builtin's name; rename it (for example '"
            <> x <> "-fn')."
  seen <- gets (any ((== msg) . diagMessage) . tcErrors)
  unless seen $ tcErrorK "builtin-redefinition" msg

-- | aoc-sound1 step 12: the declared or inferred type of a binder is a
-- function type, through aliases and refinements.
isFnType :: Type -> TC Bool
isFnType t = do
  t' <- expandFnHead t
  pure $ case t' of
    TFn _ _ -> True
    _       -> False

-- | aoc-sound1 step 12: the binders whose type is known only by inference.
checkInferredBinders :: [(Name, Type)] -> TC ()
checkInferredBinders bs = forM_ bs $ \(x, t) ->
  when (x `Set.member` spelledNames) $ do
    fn <- isFnType t
    mFn <- gets tcCurrentFn
    when fn $ builtinBinderError mFn x

-- | aoc-sound1 step 12 (ADV11-MAP-PARAM, ADV11-RESPFACT-SECOND and the class
-- they belong to): a binder spelled like a builtin is the check error
-- @builtin-redefinition@ when it is function-typed or applied. Six findings of
-- one batch were readers of @EApp f@ that took @f@ for the builtin although a
-- binder held it; refusing the program here means no later stage (RespFact,
-- verify, contracts, codegen) ever meets one. A value binder (@ok@, @max@,
-- @first: int@) stays legal: it is read as a variable everywhere.
--
-- This walk covers the binders with a declared type and every application. It
-- is syntactic, like 'checkBinderNames', so it also sees the expressions
-- 'inferExpr' does not visit (an inline @where@ predicate, the arguments of an
-- unknown function). An operator node ('EOp') is the builtin in every stage, so
-- it is not an application of a binder.
--
-- Two forms the parser rewrites count as applications. A list literal is
-- @list-prepend@ / @list-empty@, and the generated code would call the binder.
-- @(string-concat a b c)@ is @string-concat-many@ of a literal of three or
-- more; written out by hand under a binder @string-concat@, that form is
-- indistinguishable and is refused too.
checkBuiltinBinders :: [Statement] -> TC ()
checkBuiltinBinders = mapM_ stmt
  where
    bind x sc = if x `Set.member` spelledNames then Set.insert x sc else sc
    bindAll xs sc = foldr bind sc xs
    declared d (x, t) = when (x `Set.member` spelledNames) $ do
      fn <- isFnType t
      when fn $ builtinBinderError d x
    params d sc ps = do
      forM_ ps $ \p@(_, t) -> declared d p >> ty d sc t
      pure (bindAll (map fst ps) sc)
    ty d sc t = case t of
      TDependent b base e -> declared d (b, base) >> ty d sc base >> expr d (bind b sc) e
      TList a             -> ty d sc a
      TMap k v            -> ty d sc k >> ty d sc v
      TResult a b         -> ty d sc a >> ty d sc b
      TPair a b           -> ty d sc a >> ty d sc b
      TFn as r            -> mapM_ (ty d sc) as >> ty d sc r
      TPromise a          -> ty d sc a
      TSumType cs         -> forM_ cs $ \(_, mt) -> mapM_ (ty d sc) mt
      _                   -> pure ()
    patNames p = case p of
      PVar x            -> [x]
      PConstructor _ ps -> concatMap patNames ps
      _                 -> []
    applied d sc f = when (f `Set.member` sc) $ builtinBinderError d f
    literalLen :: Expr -> Int
    literalLen (EApp "list-prepend" [_, r]) = 1 + literalLen r
    literalLen _                            = 0
    expr d sc e = case e of
      EApp f as -> do
        applied d sc f
        case (f, as) of
          ("string-concat-many", [l]) | literalLen l > 2 -> applied d sc "string-concat"
          _                                              -> pure ()
        mapM_ (expr d sc) as
      EPrim _ _ as        -> mapM_ (expr d sc) as
      ELet bs body    -> do
        sc' <- foldM (\s (p, mt, rhs) -> do
                        mapM_ (ty d s) mt
                        expr d s rhs
                        pure (bindAll (patNames p) s)) sc bs
        expr d sc' body
      EIf c a b       -> expr d sc c >> expr d sc a >> expr d sc b
      EMatch s arms   -> expr d sc s >> forM_ arms (\(p, rhs) -> expr d (bindAll (patNames p) sc) rhs)
      EPair a b       -> expr d sc a >> expr d sc b
      EHole h         -> hole d sc h
      EAwait a        -> expr d sc a
      ELambda ps body -> params d sc ps >>= \sc' -> expr d sc' body
      EDo steps       -> foldM_ (\s st -> expr d s (dsExpr st) >> pure (bindAll (maybeToList (dsName st)) s)) sc steps
      ELit _          -> pure ()
      EVar _          -> pure ()
    hole d sc h = case h of
      HDelegate s         -> ty d sc (delegateReturnType s) >> mapM_ (expr d sc) (delegateOnFailure s)
      HDelegateAsync s    -> ty d sc (delegateReturnType s) >> mapM_ (expr d sc) (delegateOnFailure s)
      HProofRequired _ me -> mapM_ (expr d sc) me
      _                   -> pure ()
    defn n ps mret c es = do
      let d = Just n
      sc <- params d Set.empty ps
      mapM_ (ty d sc) mret
      mapM_ (expr d sc) (catMaybes [contractPre c, contractPost c])
      mapM_ (expr d sc) es
    prop pr = params Nothing Set.empty (propBindings pr) >>= \sc -> expr Nothing sc (propBody pr)
    stmt s = case s of
      SDefLogic n ps mr c b        -> defn n ps mr c [b]
      SDef n ps mr c b             -> defn n ps mr c [b]
      SDefShell n ps mr c b ds _   -> defn n ps mr c (b : ds)
      SDefInvariant n ps mr c b    -> defn n ps mr c [b]
      SLetrec n ps mr c dec b      -> defn n ps mr c [b, dec]
      SDefInterface _ fns laws     -> mapM_ (ty Nothing Set.empty . snd) fns >> mapM_ prop laws
      STypeDef _ body              -> ty Nothing Set.empty body
      SCheck pr                    -> prop pr
      SExpr x                      -> expr Nothing Set.empty x
      SDefMain _ mi st md mo mstat ->
        mapM_ (expr Nothing Set.empty) (catMaybes [mi, Just st, md, mo, mstat])
      _                            -> pure ()

-- | BYTES-READ-1 / BYTES-WRITE-1, design edge case 6 (Rev 2a item 3): byte
-- stdio needs :mode cli. In :mode console the harness owns standard input as
-- its line source and captures standard output per step as UTF-8 text for the
-- event log, so neither byte command can run there; at run time each publishes
-- RErr. This is the case check can see: the entry module's def-main is
-- :mode console and one of the entry module's own statements names
-- wasi.io.stdin-bytes or wasi.io.stdout-bytes. A function in an imported
-- module is NOT checked (U3); the runtime RErr is its backstop. A module with
-- no def-main is a library and is not checked either.
checkByteStdioConsole :: [Statement] -> TC ()
checkByteStdioConsole stmts =
  when (any isConsoleMain stmts) $
    forM_ (filter (`elem` named) byteStdio) $ \n ->
      tcErrorK "byte-stdio-console" $
        n <> " needs :mode cli: in :mode console the harness reads standard "
        <> "input line by line and captures standard output as UTF-8 text, so "
        <> "byte stdio cannot run there (it would deliver RErr); use :mode cli, "
        <> "or wasi.fs.read-bytes / wasi.fs.write-bytes on a file"
  where
    byteStdio = ["wasi.io.stdin-bytes", "wasi.io.stdout-bytes"] :: [Name]
    isConsoleMain SDefMain{defMainMode = ModeConsole} = True
    isConsoleMain _                                   = False
    named = nub (concatMap (\e -> extractCalls e ++ extractRefs [] e) exprs)
    exprs = [ b | s <- stmts, Just (_, _, _, _, b) <- [normalizeDefStmt s] ]
         ++ concat [ maybe [] pure i ++ [st] ++ maybe [] pure d ++ maybe [] pure o ++ maybe [] pure x
                   | SDefMain{ defMainInit = i, defMainStep = st, defMainDone = d
                             , defMainOnDone = o, defMainStatus = x } <- stmts ]

-- | DUP-DEF-1: reject a top-level name that one module binds more than once.
--
-- Functions and types are separate namespaces, as they are in the generated
-- Haskell (a value @shape@ beside a @data Shape@ is legal), so each is checked
-- on its own. A @def-main@ has no name and is counted instead. A sequential
-- @let@ that rebinds a name is a nested shadow (LLMLL.md §12 note 5), not a
-- duplicate, and never reaches this pass.
checkDuplicateTopLevel :: [Statement] -> TC ()
checkDuplicateTopLevel stmts = do
  -- FFI-TIER1-1 (D6): a haskell.* interface entry is a top-level name. The
  -- same entry of the same package declared twice at the same type is one
  -- binding, so identical entries count once; the same name at two types, or
  -- from two packages, is a duplicate.
  let ffiNames = [ n | (n, _, _) <- nub [ (feName e, fePackage e, feType e) | e <- ffiEntriesOf stmts ] ]
      fnNames = mapMaybe fnNameOf stmts ++ ffiNames
      tyNames = [n | STypeDef n _ <- stmts] ++ [n | SDefInterface n _ _ <- stmts]
      mains   = length [() | SDefMain{} <- stmts]
      dupesOf ns   = nub (ns \\ nub ns)
      countOf ns n = length (filter (== n) ns)
      report what ns n =
        tcErrorK "duplicate-definition" $
          "duplicate top-level definition '" <> n <> "': " <> what <> " defined "
          <> T.pack (show (countOf ns n))
          <> " times in this module; a name is bound once per scope (LLMLL.md §1.1)"
  forM_ (dupesOf fnNames) (report "function" fnNames)
  forM_ (dupesOf tyNames) (report "type" tyNames)
  -- RESERVED-NAME-1: a top-level definition may not take a builtin's name.
  -- Before this check `(def string-concat [x: int] -> int x)` passed silently,
  -- and every later call got the builtin's argument hints. A parameter, let,
  -- match or lambda binder may still shadow a builtin when it is a value
  -- that is never applied ('checkBuiltinBinders'): that is lexical scope,
  -- and codegen renames the binder when its Haskell form collides
  -- (CodegenHs.buildRenameMap). This makes the SOpen builtin-shadow warning
  -- unreachable, because the declaring module now fails.
  forM_ (nub fnNames) $ \n ->
    when (Map.member n builtinEnv) $
      tcErrorK "builtin-redefinition" $
        "'" <> n <> "' is a builtin and cannot be redefined at the top level; "
        <> "rename it. A parameter or let binding may shadow it."
  when (mains > 1) $
    tcErrorK "duplicate-definition" $
      "duplicate def-main: " <> T.pack (show mains)
      <> " in this module; a module has at most one entry point"
  where
    fnNameOf (SDef n _ _ _ _)          = Just n
    fnNameOf (SDefShell n _ _ _ _ _ _)   = Just n
    fnNameOf (SDefLogic n _ _ _ _)     = Just n
    fnNameOf (SLetrec n _ _ _ _ _)     = Just n
    fnNameOf (SDefInvariant n _ _ _ _) = Just n
    fnNameOf _                         = Nothing

-- | Extract (name, type) for top-level definitions (for forward references).
collectTopLevel :: Statement -> Maybe (Name, Type)
collectTopLevel (SDefLogic name params mRet _contract _body) =
  let argTypes = map snd params
      retType  = fromMaybe (TVar "?") mRet
  in Just (name, TFn argTypes retType)
collectTopLevel (SLetrec name params mRet _contract _dec _body) =
  let argTypes = map snd params
      retType  = fromMaybe (TVar "?") mRet
  in Just (name, TFn argTypes retType)
-- LT-INV (v0.11): strict-core and permissive-shell definitions register identically.
collectTopLevel (SDef name params mRet _contract _body) =
  let argTypes = map snd params
      retType  = fromMaybe (TVar "?") mRet
  in Just (name, TFn argTypes retType)
collectTopLevel (SDefShell name params mRet _contract _body _ _) =
  let argTypes = map snd params
      retType  = fromMaybe (TVar "?") mRet
  in Just (name, TFn argTypes retType)
-- v0.12.1: def-invariant registers identically to its prior SDefLogic form.
collectTopLevel (SDefInvariant name params mRet contract body) =
  collectTopLevel (SDefLogic name params mRet contract body)
collectTopLevel (SDefInterface name fns _laws) =
  Just (name, TCustom name)  -- interfaces register as custom types
collectTopLevel (STypeDef name body) =
  Just (name, TCustom name)  -- type aliases register as custom types
collectTopLevel _ = Nothing

-- | Extract constructor bindings from sum-type definitions.
-- Each constructor is registered as a callable function in the value namespace
-- (LLMLL.md §3.3: "Use the constructor name as a function call").
-- Returns TCustom typeName — preserves declared type name until alias
-- expansion.  NOTE: nominal identity is future work; compatibleWith
-- (TSumType) compares constructor names only, not payload types.
--
-- SCOPE LIMITATION: single-file only. Cross-module constructor injection
-- must be added when ModuleEnv carries constructor bindings.
collectConstructors :: [Statement] -> [(Name, Type)]
collectConstructors stmts = concatMap go stmts
  where
    go (STypeDef typeName (TSumType ctors)) =
      let retType = TCustom typeName
      in [ case mPayload of
             -- COMP-3b-general: a nullary constructor used bare is a VALUE of the
             -- sum type (not a 0-arg function), so `(= result Established)` and
             -- `(step Closed PassiveOpen)` type-check. Pattern position reads the
             -- constructor off the scrutinee's TSumType, not this binding, so this
             -- does not affect match type-checking. Payload constructors stay
             -- functions (applied as `(Circle r)`).
             Nothing -> (ctor, retType)
             Just pt -> (ctor, TFn [pt] retType)
         | (ctor, mPayload) <- ctors ]
    go _ = []

checkStatement :: Statement -> TC ()
checkStatement (SDefLogic name params mRet contract body) = do
  lintContractReads name params contract          -- CONTRACT-READ-LINT
  withFunctionContext name False $ do
    let paramBindings = params
    withTaggedEnv SrcParam paramBindings $ do
      -- Infer body type: push "body" segment for pointer precision
      bodyType <- withSegment "body" (inferExpr body)
      recordRetType name (fromMaybe bodyType mRet)   -- FQ-RESULT-SORT-1
      -- Check return type annotation if present
      case mRet of
        Nothing -> pure ()
        Just retTy -> unify name retTy bodyType
      -- Check pre-condition is boolean (result NOT in scope — §4.3)
      case contractPre contract of
        Nothing -> pure ()
        Just pre -> do
          when (exprContainsVar "result" pre) $
            tcError $ "pre condition of '" <> name <> "' references 'result', which is only available in post clauses (§4.3)"
          preType <- inferExpr pre
          preOk <- compatibleExpanded preType TBool
          unless preOk $
            tcError $ "pre condition of '" <> name <> "' must be bool, got " <> typeLabel preType
      -- Check post-condition is boolean (has access to 'result')
      case contractPost contract of
        Nothing -> pure ()
        Just post -> do
          let resultType = fromMaybe bodyType mRet
          postType <- withEnv [("result", resultType)] (inferExpr post)
          postOk <- compatibleExpanded postType TBool
          unless postOk $
            tcError $ "post condition of '" <> name <> "' must be bool, got " <> typeLabel postType

checkStatement (SLetrec name params mRet contract dec body) = do
  withFunctionContext name True $ do
    let paramBindings = params
    withTaggedEnv SrcParam paramBindings $ do
      -- Validate :decreases is integer-typed (QF linear arithmetic restriction)
      decType <- inferExpr dec
      decOk <- compatibleExpanded decType TInt
      unless decOk $
        tcWarn $ "letrec '" <> name <> "': :decreases must be int-typed, got " <> typeLabel decType
      -- Infer body type: push "body" segment for pointer precision
      bodyType <- withSegment "body" (inferExpr body)
      recordRetType name (fromMaybe bodyType mRet)   -- FQ-RESULT-SORT-1
      case mRet of
        Nothing -> pure ()
        Just retTy -> unify name retTy bodyType
      -- Check pre-condition (result NOT in scope — §4.3)
      case contractPre contract of
        Nothing -> pure ()
        Just pre -> do
          when (exprContainsVar "result" pre) $
            tcError $ "pre condition of '" <> name <> "' references 'result', which is only available in post clauses (§4.3)"
          preType <- inferExpr pre
          preOk <- compatibleExpanded preType TBool
          unless preOk $
            tcError $ "pre condition of '" <> name <> "' must be bool, got " <> typeLabel preType
      -- Check post-condition
      case contractPost contract of
        Nothing -> pure ()
        Just post -> do
          let resultType = fromMaybe bodyType mRet
          postType <- withEnv [("result", resultType)] (inferExpr post)
          postOk <- compatibleExpanded postType TBool
          unless postOk $
            tcError $ "post condition of '" <> name <> "' must be bool, got " <> typeLabel postType

-- | LT-INV (v0.11): strict-core definition.
-- Activates core mode so that inferExpr/EApp enforces callee admissibility.
-- Also gates on isCoreBodySyntactic before type-inference — structural violations
-- are reported once here rather than as cascading downstream errors.
checkStatement (SDef name params mRet contract body) = do
  lintContractReads name params contract          -- CONTRACT-READ-LINT
  unless (isCoreBodySyntactic body) $
    modify $ \s -> s
      { tcErrors = tcErrors s ++
          [mkCoreGrammarViolation name "lambda, do, await, non-linear arithmetic, or unrestricted match"] }
  withFunctionContext name False $ withCoreMode $ do
    -- DEF-ADMIT-XMOD-1: a function passed as a value, as in (list-map xs f),
    -- meets the same admissibility test as a called one.
    fns <- gets tcFnResolve
    mapM_ checkCalleeAdmissibility
          (nub [ n | n <- extractRefs (map fst params) body, Map.member n fns ])
    withTaggedEnv SrcParam params $ do
      -- REF-META-5 Check-Hole at the return position (§3.4.6): a bare named-hole
      -- body records HoleTyped retTy instead of HoleUnknown. Every other body
      -- keeps infer-then-unify, preserving the name-attributed return mismatch.
      bodyType <- case (mRet, body) of
        (Just retTy, EHole (HNamed _)) -> retTy <$ withSegment "body" (checkExpr body retTy)
        -- LEVER-A0: bytes-zero's v1 determining context — the full body under a
        -- declared literal '-> bytes[n]' return type. The length must be
        -- syntactically present (no alias expansion): codegen reads the same
        -- annotation to emit the n-length zero value, and the two ends must
        -- agree on when the construct is legal.
        (Just retTy@(TBytes _), EApp "bytes-zero" []) -> pure retTy
        (Just retTy, _)                -> do
          t <- withSegment "body" (inferExpr body)
          unify name retTy t
          pure t
        (Nothing, _)                   -> withSegment "body" (inferExpr body)
      recordRetType name (fromMaybe bodyType mRet)   -- FQ-RESULT-SORT-1
      case contractPre contract of
        Nothing -> pure ()
        Just pre -> do
          when (exprContainsVar "result" pre) $
            tcError $ "pre condition of '" <> name <> "' references 'result', which is only available in post clauses (§4.3)"
          preType <- inferExpr pre
          preOk <- compatibleExpanded preType TBool
          unless preOk $
            tcError $ "pre condition of '" <> name <> "' must be bool, got " <> typeLabel preType
      case contractPost contract of
        Nothing -> pure ()
        Just post -> do
          let resultType = fromMaybe bodyType mRet
          postType <- withEnv [("result", resultType)] (inferExpr post)
          postOk <- compatibleExpanded postType TBool
          unless postOk $
            tcError $ "post condition of '" <> name <> "' must be bool, got " <> typeLabel postType

-- | LT-INV (v0.11): permissive-shell definition.
-- Same type-checking rules as SDefLogic; no structural or callee-admissibility restrictions.
checkStatement (SDefShell name params mRet contract body decreases tps) = do
  lintContractReads name params contract          -- CONTRACT-READ-LINT
  warnWildcardPayload name contract body          -- SHELL-FALLBACK-SILENT-1
  checkTypeParamDecls name params tps             -- GENERICS-1
  withFunctionContext name False $ do
    withTaggedEnv SrcParam params $ do
      bodyType <- case (mRet, body) of
        (Just retTy, EHole (HNamed _)) -> retTy <$ withSegment "body" (checkExpr body retTy)
        -- LEVER-A0: same bytes-zero determining-context rule as the SDef site.
        (Just retTy@(TBytes _), EApp "bytes-zero" []) -> pure retTy
        (Just retTy, _)                -> do
          t <- withSegment "body" (inferExpr body)
          unify name retTy t
          pure t
        (Nothing, _)                   -> withSegment "body" (inferExpr body)
      recordRetType name (fromMaybe bodyType mRet)   -- FQ-RESULT-SORT-1
      case contractPre contract of
        Nothing -> pure ()
        Just pre -> do
          when (exprContainsVar "result" pre) $
            tcError $ "pre condition of '" <> name <> "' references 'result', which is only available in post clauses (§4.3)"
          preType <- inferExpr pre
          preOk <- compatibleExpanded preType TBool
          unless preOk $
            tcError $ "pre condition of '" <> name <> "' must be bool, got " <> typeLabel preType
      case contractPost contract of
        Nothing -> pure ()
        Just post -> do
          let resultType = fromMaybe bodyType mRet
          postType <- withEnv [("result", resultType)] (inferExpr post)
          postOk <- compatibleExpanded postType TBool
          unless postOk $
            tcError $ "post condition of '" <> name <> "' must be bool, got " <> typeLabel postType
      -- REC-DESCENT (v0.14.24): type-check each decreases measure — int-typed over
      -- the params (same binding scope as pre), 'result' rejected. Phase 1 is
      -- verification-inert: this is the surface scope/type check only, no obligation.
      forM_ decreases $ \m -> do
        when (exprContainsVar "result" m) $
          tcError $ "decreases measure of '" <> name <> "' references 'result', which is only available in post clauses (§4.3)"
        mType <- inferExpr m
        mOk <- compatibleExpanded mType TInt
        unless mOk $
          tcError $ "decreases measure of '" <> name <> "' must be int, got " <> typeLabel mType

-- v0.12.1: def-invariant type-checks identically to its prior SDefLogic form.
checkStatement (SDefInvariant name params mRet contract body) =
  checkStatement (SDefLogic name params mRet contract body)
checkStatement (SDefInterface name fns laws) = do
  -- NAME-RESOLVE-1 D7 (plan P6): an interface method may not take a builtin's
  -- name (any builtinEnv key, the six built-in constructors included). The
  -- resolver's lookup puts interface methods before builtins, so a method
  -- named like a builtin would read differently before and after resolution.
  -- Same kind as the top-level and constructor refusals.
  forM_ (nub [ fname | (fname, _) <- fns, Map.member fname builtinEnv ]) $ \fname ->
    tcErrorK "builtin-redefinition" $
      "interface '" <> name <> "' method '" <> fname
      <> "' has the name of a builtin; rename it."
  -- Register interface function signatures
  forM_ fns $ \(fname, ftype) ->
    case ftype of
      TFn _ _ -> pure ()
      other -> tcError $
        "interface '" <> name <> "' function '" <> fname
        <> "' must have fn type, got " <> typeLabel other
  -- v0.6.2: type-check :laws as Properties (for-all bindings + bool body)
  forM_ laws $ \(Property _desc bindings body _subjects) -> do
    let ifaceBindings = fns  -- interface method signatures as env
    withEnv ifaceBindings $ withEnv bindings $ do
      bodyType <- inferExpr body
      lawOk <- compatibleExpanded bodyType TBool
      unless lawOk $
        tcError $ "interface '" <> name <> "' :laws clause must be bool, got " <> typeLabel bodyType

checkStatement (STypeDef name body) = do
  -- EFFECT-RESP: a program may not redefine a sealed builtin type. Local
  -- STypeDefs win the alias-map union (checkStatements), so without this the
  -- redefinition succeeds silently and the def-main loop hands a builtin
  -- Response to a step whose parameter is the user's type.
  -- JSON-1: the reason clause is now per-type. It used to state the Response
  -- rationale unconditionally, which became wrong the moment an opaque sealed
  -- type joined the list (Json has no constructors at all, so "its constructors
  -- are sealed because the response alphabet ..." is not a reason for it).
  when (name `elem` sealedTypeNames) $
    tcErrorK "sealed-type-redefinition" $
      "type '" <> name <> "' is supplied by the compiler and cannot be redefined; "
      <> if name == jsonTypeName
           then "it is an opaque carrier with no program-visible structure, and its \
                \operations are sealed in §13.13"
           else if name == procSpecTypeName
           then "it is an opaque process specification built only by the proc-* \
                \functions (§13.9)"
           else "its constructors are sealed because the response alphabet is a \
                \function of the command alphabet"
  -- BYTES-UNSIZED-1: the bare word `bytes` is the unsized byte type, so a
  -- user type of that name could never be referred to (every `bytes` in a type
  -- position reads as the builtin). Refused, on the RESERVED-NAME-1 precedent.
  -- Checked here, not in a parser, so both front ends refuse it alike.
  when (name == "bytes") $
    tcErrorK "reserved-type-name" $
      "type 'bytes' is reserved: the bare word bytes is the builtin byte type "
      <> "of any length; rename the type"
  -- Check that dependent type constraints are well-formed
  case body of
    TDependent bindName base constraint -> do
      -- Bring binding variable into scope before checking the constraint
      ctype <- withEnv [(bindName, base)] (inferExpr constraint)
      ctypeOk <- compatibleExpanded ctype TBool
      unless ctypeOk $
        tcWarn $ "type '" <> name <> "' constraint should be bool, got " <> typeLabel ctype
    _ -> pure ()

checkStatement (SCheck prop) = do
  -- GENERICS-1 rule 3: a for-all sits outside every type-parameter scope.
  checkForAllTypeParams (propBindings prop)
  -- Property bindings become forall quantifiers
  withEnv (propBindings prop) $ do
    bodyType <- inferExpr (propBody prop)
    chkOk <- compatibleExpanded bodyType TBool
    unless chkOk $
      tcError $ "check property '" <> propDescription prop
        <> "': body must be bool, got " <> typeLabel bodyType

checkStatement (SImport imp) = do
  -- ENV-READ-1, side condition 1. This is the FIRST check in the compiler to
  -- read importCapability at all: before this clause, checkStatement (SImport)
  -- read importInterface and nothing else, and checkWasiCapability (:1910)
  -- compares importPath only and never looks at the grant. So this is new
  -- machinery rather than one more clause on an existing check.
  --
  -- The refusal is on the IMPORT and not on the call, deliberately. The import
  -- IS the grant, so a module carrying the flag is refused whether or not it
  -- ever calls wasi.env.get. That is the stricter reading and the simpler one.
  case importCapability imp of
    Just cap
      | capDeterministic cap
      , importPath imp == "wasi.env" ->
          modify $ \s -> s
            { tcErrors = tcErrors s ++ [mkEnvDeterministicRefused (importPath imp)] }
    -- FS-STAT-1. The wasi.fs counterpart, on the wasi.env precedent directly
    -- above and with a DIFFERENT reason: wasi.fs.stat reads the wall clock, so
    -- the flag would claim replay determinism over an operation that has none.
    -- The message is its own diagnostic because the environment one argues from
    -- secrecy, which is not the reason here.
    Just cap
      | capDeterministic cap
      , importPath imp == "wasi.fs" ->
          modify $ \s -> s
            { tcErrors = tcErrors s ++ [mkFsDeterministicRefused (importPath imp)] }
    _ -> pure ()
  -- FFI-TIER1-1 (D2-D5): a haskell.* import's package and interface entries
  -- must be ones the emitter can bind. Each refusal names its own kind.
  forM_ (ffiImportErrors imp) (uncurry tcErrorK)
  -- Register imported interface functions if specified
  case importInterface imp of
    Nothing -> pure ()
    Just fns -> forM_ fns $ \(fname, ftype) ->
      -- FFI-CONV-1 (D10): callers see the lowered type (hs-text is string,
      -- hs-maybe[T] is Result[T, unit], hs-int is int).
      modify $ \s -> s { tcEnv = Map.insert fname (lowerFfiType ftype) (tcEnv s) }

-- | SOpen: inject exported names from the referenced module as bare names.
-- Qualified names (module.path.f) must already be in the env via typeCheckWithCache.
-- We look for any key of the form "<dotted-path>.<name>" and add bare aliases.
--
-- XMOD-SCOPE: the prefix is matched as a module path, not as text: the rest of
-- the key must be one name, so opening @lib@ does not pick up the keys of a
-- module @lib.sub@. The open-shadow-warning is retired: R1 ('checkBuildScope')
-- now rejects every real collision as an error, and the same module opened
-- twice is not a collision (proposal F7). The builtin-shadow warning (E13) is
-- retired too, by RESERVED-NAME-1: a module whose top-level definition takes a
-- builtin's name now fails its own check with `builtin-redefinition`
-- ('checkDuplicateTopLevel'), so an opened module can no longer export one.
checkStatement (SOpen openPath_ mNames) = do
  let prefix = T.intercalate "." openPath_ <> "."
  env <- gets tcEnv
  let ownName k = case T.stripPrefix prefix k of
        Just rest -> not (T.null rest) && not ("." `T.isInfixOf` rest)
        Nothing   -> False
      qualifying = Map.filterWithKey (\k _ -> ownName k) env
      -- Strip prefix to get bare name
      bareExports = Map.mapKeys (T.drop (T.length prefix)) qualifying
      -- Apply selective open filter if present
      filtered = case mNames of
        Nothing -> bareExports
        Just ns -> Map.filterWithKey (\k _ -> k `elem` ns) bareExports
  forM_ (Map.toList filtered) $ \(bareName, ty) -> do
    tcInsert bareName ty
    -- v0.3.5 (Phase C): tag open-imported bindings for checkout context
    modify $ \s -> s { tcProvenance = Map.insert bareName SrcOpenImport (tcProvenance s) }
    -- GENERICS-1: an opened generic keeps its declared type parameters.
    modify $ \s -> case Map.lookup (prefix <> bareName) (tcGenericDecls s) of
      Just tps -> s { tcGenericDecls = Map.insert bareName tps (tcGenericDecls s) }
      Nothing  -> s
    -- BYTES-TABULATE-1: an opened function keeps its generator kind; a local
    -- definition of the same name wins.
    modify $ \s -> case Map.lookup (prefix <> bareName) (tcGenKinds s) of
      Just k  -> s { tcGenKinds = Map.insertWith (\_new old -> old) bareName k (tcGenKinds s) }
      Nothing -> s
  -- ADMIT-VERIFIED (Option 2, seam 5): the qualified-seeded ContractStatus
  -- (typeCheckWithCacheMode seeds 'tcContractStatus' under '<path>.<name>'
  -- keys) is invisible to the bare-name admissibility lookup in
  -- 'checkCalleeAdmissibility'. Mirror the 'tcEnv' bare-alias injection above:
  -- inject the bare-keyed ContractStatus for exactly the same selectively-
  -- filtered names, so a strict-core caller of the bare callee can find the
  -- imported verified evidence. We do NOT overwrite an existing bare entry
  -- (the local file's own evidence wins; same shadow direction as 'tcEnv').
  csMap <- gets tcContractStatus
  let qualifyingCS = Map.filterWithKey (\k _ -> prefix `T.isPrefixOf` k) csMap
      bareCS       = Map.mapKeys (T.drop (T.length prefix)) qualifyingCS
      filteredCS   = case mNames of
        Nothing -> bareCS
        Just ns -> Map.filterWithKey (\k _ -> k `elem` ns) bareCS
  forM_ (Map.toList filteredCS) $ \(bareName, cs) ->
    modify $ \s -> s
      { tcContractStatus =
          Map.insertWith (\_new old -> old) bareName cs (tcContractStatus s) }
  -- MUL-VAR-1 Rev 3a: the same bare keys for the product an opened function
  -- holds, so the core-admission text names it at a bare call too.
  prods <- gets tcImportedProducts
  forM_ (Map.toList filteredCS) $ \(bareName, _) ->
    case Map.lookup (prefix <> bareName) prods of
      Just p  -> modify $ \s -> s { tcImportedProducts =
                   Map.insertWith (\_new old -> old) bareName p (tcImportedProducts s) }
      Nothing -> pure ()

-- | SExport is a compile-time annotation only; no type-checking action needed.
checkStatement (SExport _) = pure ()

-- | v0.3: STrust is already collected in checkStatements; no per-statement action.
checkStatement (STrust _ _) = pure ()

-- | v0.6: SWeaknessOk is collected by SpecCoverage; no per-statement type-check action.
checkStatement (SWeaknessOk _ _) = pure ()

checkStatement (SExpr expr) = do
  _ <- inferExpr expr
  pure ()

checkStatement (SDefMain { defMainMode = mode, defMainInit = mInit, defMainStep = stepE
                         , defMainDone = doneE, defMainOnDone = onDoneE
                         , defMainStatus = statusE }) = do
  -- Type-check the step and done? expressions
  stepTy <- inferExpr stepE
  checkStepArity mode stepTy
  checkInitRequired mInit stepTy
  mapM_ (checkInitShape stepTy) mInit
  case doneE of
    -- MODE-CLI-1: the cli loop reads no stdin, so :done? is its only exit.
    -- Without it the program cannot terminate except by a crash.
    Nothing -> when (mode == ModeCli) $
      tcErrorK "def-main-done-required"
        ":mode cli requires :done?: it is the only exit of the cli loop, which does not read stdin (MODE-CLI-1)."
    Just de -> do
      -- DONE-TYPE-1: :done? names a FUNCTION, so compare its RETURN position
      -- against bool, as 'checkStatusField' does for :status. Comparing the
      -- whole expression's type (TFn [S] bool) against TBool warned on 58 of
      -- the 59 tracked programs that declare :done?, every one of them correct.
      -- A TVar return (an unannotated def-shell) stays compatible.
      doneType <- inferExpr de
      resolved <- expandAlias doneType
      retTy    <- case resolved of
                    TFn _ r -> expandAlias r
                    other   -> pure other
      doneOk   <- compatibleExpanded retTy TBool
      -- MODE-CLI-1 (amendment 2): an error in cli, where :done? is the only
      -- exit; a warning in console, as before, where stdin EOF also exits.
      unless doneOk $ case mode of
        ModeCli     -> tcErrorK "def-main-done-type"
          ":done? must return bool in :mode cli, where it is the only exit of the loop; found a non-bool return type (MODE-CLI-1)."
        ModeConsole -> tcWarn ":done? should return bool; found a non-bool return type"
  checkStatusField mode doneE statusE
  recordSlotGenerics mode stepTy [(stepE, True)]
  recordSlotGenerics mode stepTy [ (e, False) | e <- catMaybes [doneE, statusE] ]
  mapM_ (recordOnDoneSites mode stepTy) onDoneE

-- | GENERIC-CALL-UNCHECKED-1: @:on-done@ is not type-checked, so a generic
-- called there had no entry in the site table and got no copy. When it names a
-- generic it is inferred here for its sites only: every diagnostic and every
-- other state change is dropped, so @check@ says what it said before. When the
-- inference fails no site is kept, and 'LLMLL.Specialize' reports the generic
-- as used at an unknown type ('gsUntypedUses').
--
-- Its sites have their own owner ('onDoneOwner'). With the statement's, a call
-- whose inference failed could read the entry another slot made for a call with
-- the same text.
recordOnDoneSites :: EntryMode -> Type -> Expr -> TC ()
recordOnDoneSites mode stepTy e = do
  generics <- gets tcGenericDecls
  when (any (`Map.member` generics) (extractCalls e ++ extractRefs [] e)) $ do
    owner <- siteOwner
    stepR <- expandAlias stepTy
    saved <- get
    modify $ \s -> s { tcErrors = [], tcCurrentFn = Just (onDoneOwner owner) }
    _ <- case stepR of
      TFn (st : _) _ -> checkLambdaAgainst [st] e
      _              -> inferExpr e
    recordSlotGenerics mode stepTy [(e, False)]
    after <- get
    put $ if any ((== SevError) . diagSeverity) (tcErrors after)
            then saved
            else saved { tcGenericSites = tcGenericSites after }

-- | GENERIC-CALL-UNCHECKED-1: a generic named, not called, in a slot of
-- @def-main@ (@:done? gd@). The harness calls it with the state, and a @:step@
-- (the 'True' slots) also with the Response, in console after the line. That
-- call is what gives it a type: record it in the site table with no arguments.
-- The state's type is the step's own parameter.
--
-- A type parameter that no parameter type mentions stays unfixed, as at any
-- other site. One that the call should fix, but whose type is not known (an
-- unannotated step), records NO site: taking it at int would let a proof at
-- int stand for the state's real type. 'LLMLL.Specialize' then reports the use.
-- So a generic step over a state that mentions its type parameter gives the
-- other slots no type, also when @:init@ is @(list-empty)@: a parameter or the
-- result of the step may fix the element type later.
--
-- Only a name that IS the slot's value counts ('slotValueNames'). One passed on
-- inside the slot (@(list-map xs g)@) is not called with the state.
recordSlotGenerics :: EntryMode -> Type -> [(Expr, Bool)] -> TC ()
recordSlotGenerics mode stepTy slots = do
  generics <- gets tcGenericDecls
  env      <- gets tcEnv
  am       <- gets tcAliasMap
  stepR    <- expandAlias stepTy
  let response = TCustom "Response"
      actuals isStep = case stepR of
        TFn (st : _) _
          | not isStep          -> [st]
          | mode == ModeConsole -> [st, TString, response]
          | otherwise           -> [st, response]
        _ -> []
      known t
        | mentionsUntyped t || mentionsTParam t || not (Set.null (freeTVarNames t)) = Nothing
        | otherwise = Just t
  forM_ (nub [ (g, isStep) | (e, isStep) <- slots, g <- slotValueNames e ]) $ \(g, isStep) ->
    case (Map.lookup g generics, Map.lookup g env) of
      (Just declared, Just rawTy) -> do
        (instTy, inst) <- instantiateGeneric rawTy
        let params  = case instTy of { TFn ps _ -> ps; _ -> [] }
            fixed   = concat (zipWith (rawAtParam am) params (actuals isStep))
            tyArg p = case Map.lookup p inst of
              Just v | any (Set.member v . freeTVarNames) params ->
                         listToMaybe [ t' | (v', t) <- fixed, v' == v, Just t' <- [known t] ]
              _ -> Just (TVar "?unfixed")
        mapM_ (recordGenericSite g []) (mapM (tyArg . fst) declared)
      _ -> pure ()

-- | The names an expression may evaluate to: through @if@, @match@ and @let@,
-- with a @let@ name read as what it is bound to.
slotValueNames :: Expr -> [Name]
slotValueNames = go Map.empty
  where
    go env e = case e of
      EVar v        -> Map.findWithDefault [v] v env
      EIf _ t f     -> go env t ++ go env f
      EMatch _ arms -> concat [ go (hide p env) b | (p, b) <- arms ]
      ELet binds b  -> go (foldl bind env binds) b
      _             -> []
    bind env (PVar v, _, x) = Map.insert v (go env x) env
    bind env (p, _, _)      = hide p env
    hide p env = foldr (`Map.insert` []) env (binders p)
    binders p = case p of
      PVar v            -> [v]
      PConstructor _ ps -> concatMap binders ps
      _                 -> []

-- | PROC-BOUNDARY-1 §4: the @:status@ field's check-time surface.
--
-- Two diagnostics (three before MODE-CLI-1), all warnings and none an error, because @:status@ is
-- additive and no shipped program declares it: a hard error here could only
-- fire on a program written after this ships, and the design's own gap case
-- (§6.6) names @tcWarn@ as the in-scope move.
--
-- IT DOES NOT COPY THE @:done?@ CHECK ABOVE, deliberately. That check compares
-- the inferred type of the whole EXPRESSION against 'TBool', but @:done?@ names
-- a FUNCTION, so its type is @TFn [S] bool@ and 'compatibleWith' falls through
-- to structural equality and returns False. Measured at v0.14.84: `llmll check`
-- on scripts/build-smoke/smoke.llmll, a correct program, reports
-- "1 warning ... :done? should return bool". The warning fires on every console
-- program in the corpus that declares @:done?@ by name, so it carries no
-- information. This function reads the RETURN POSITION instead, which is what
-- the sibling meant to do. The sibling was left alone here and fixed in its own
-- row, DONE-TYPE-1, the same way.
--
-- 'TVar' in return position (an unannotated @def-shell@) is compatible with
-- anything by 'compatibleWith':2777, so an inferred-return program is not
-- warned at. That is the same latitude 'checkStepArity' extends and for the
-- same reason: every console entry point in the corpus is unannotated.
checkStatusField :: EntryMode -> Maybe Expr -> Maybe Expr -> TC ()
checkStatusField _    _     Nothing   = pure ()
checkStatusField mode mDone (Just se) = do
  -- MODE-CLI-1 (amendment 3): the ":status applies only to :mode console"
  -- warning is deleted. The cli harness now applies :status on its :done?
  -- path, and with ModeHttp removed the warning's guard could never fire.
  --
  -- §6.6, the gap the proposal flags: with no :done? the settle path is
  -- unreachable, the only exit is stdin exhaustion, and exhaustion does NOT
  -- consult :status (§4.3). The projection is therefore dead code, and a
  -- program that declared it believing it would run on EOF has the design
  -- exactly backwards. A warning rather than an error, on the MATCH-CATCHALL-1
  -- precedent: the population is bounded by programs shipping past a warning.
  --
  -- Rev 3 sharpened what the dead path exits: 0, not 70. A program with no
  -- :done? has no notion of completion, so EOF is normal termination rather
  -- than starvation. That makes this warning MORE worth emitting, not less --
  -- the author asked for an exit status and will silently get 0 every run.
  -- In cli, a missing :done? is already the error def-main-done-required.
  when (mode == ModeConsole && not (isJust mDone)) $
    tcWarn ":status without :done? is dead: the only exit is stdin exhaustion, \
           \which is normal termination here and exits 0 without consulting \
           \:status"
  sTy      <- inferExpr se
  resolved <- expandAlias sTy
  retTy    <- case resolved of
                TFn _ r -> expandAlias r
                other   -> pure other
  retOk    <- compatibleExpanded retTy TInt
  unless retOk $
    tcWarn ":status should return int (an exit status in 0..255); \
           \found a non-int return type"

-- | EFFECT-RESP (RC-1): the console @:step@ takes @(S, string, Response)@.
--
-- This is the migration's ONLY diagnostic and that is why it exists. Before it,
-- 'checkStatement' for SDefMain inferred the step expression and DISCARDED the
-- result, so the step was never applied and its arity was never constrained: a
-- one-parameter step and a three-parameter step type-checked identically.
-- Adding the response parameter is therefore a breaking change that @llmll
-- check@ reported on no program at all, leaving GHC as the first observer. Same
-- check-passes/build-fails seam as WASI-RT, reached by a different route.
--
-- Deliberately constrains the PARAMETER LIST ONLY, not the return position.
-- 'collectTopLevel' gives an unannotated @def-shell@ a return type of
-- @TVar "?"@, and every console step in the corpus is unannotated, so a rule
-- requiring @(S, Command)@ back would reject the very programs it is meant to
-- migrate. The return shape is already enforced where it can be: codegen
-- destructures the pair, and 'expectPairType' covers the do-notation path.
--
-- MODE-CLI-1: the cli harness performs commands too, and has no stdin, so its
-- step takes @(S, Response)@. The same parameter-list-only rule applies, with
-- two parameters and the second compatible with Response. A one-parameter step
-- (the old @print (step args)@ shape) and a three-parameter console-shaped
-- step are both rejected here rather than at GHC.
checkStepArity :: EntryMode -> Type -> TC ()
checkStepArity ModeConsole stepTy = do
  resolved <- expandAlias stepTy
  case resolved of
    TFn ps _
      | length ps == 3 -> do
          thirdOk <- compatibleExpanded (ps !! 2) (TCustom "Response")
          unless thirdOk $ arityError (Just (ps !! 2)) (length ps)
      | otherwise -> arityError Nothing (length ps)
    -- Not a function type at all: either a hole or an ill-typed :step. Both are
    -- already diagnosed by 'inferExpr' at the call site above; a second error
    -- here would just double-report.
    _ -> pure ()
  where
    arityError mThird n = tcErrorK "def-main-step-arity" $
      ":step of a console def-main must take three parameters "
      <> "(state, input: string, response: Response) and return (state, Command); found "
      <> tshow n <> " parameter" <> (if n == 1 then "" else "s")
      <> case mThird of
           Just t  -> ", whose third is " <> typeLabel t <> " rather than Response"
           Nothing -> ""
      <> ". Each performed command yields one Response, delivered as the next "
      <> "step's third argument (EFFECT-RESP RC-1)."
checkStepArity ModeCli stepTy = do
  resolved <- expandAlias stepTy
  case resolved of
    TFn ps _
      | length ps == 2 -> do
          secondOk <- compatibleExpanded (ps !! 1) (TCustom "Response")
          unless secondOk $ arityError (Just (ps !! 1)) (length ps)
      | otherwise -> arityError Nothing (length ps)
    -- Hole or ill-typed :step: already diagnosed by 'inferExpr'.
    _ -> pure ()
  where
    arityError mSecond n = tcErrorK "def-main-step-arity" $
      ":step of a cli def-main must take two parameters "
      <> "(state, response: Response) and return (state, Command); found "
      <> tshow n <> " parameter" <> (if n == 1 then "" else "s")
      <> case mSecond of
           Just t  -> ", whose second is " <> typeLabel t <> " rather than Response"
           Nothing -> ""
      <> ". The cli loop reads no stdin; each performed command yields one "
      <> "Response, delivered as the next step's second argument (MODE-CLI-1)."

-- | CONSOLE-INIT-1: @:init@ is required unless the state type is @unit@.
--
-- 'emitMainBody' binds @state0 = ()@ when @:init@ is absent, in both the
-- ModeConsole and the ModeCli clause (MODE-CLI-1), and it does that whatever
-- type the step declared for its state. Without this check a program can declare @string@ and
-- run on @()@.
--
-- THE SILENT CASE IS THE WORSE ONE. Generated definitions carry no type
-- signatures, so GHC generalizes a step that only threads its state, and the
-- program BUILDS AND RUNS with the wrong state type. Both in-tree programs with
-- no @:init@ were in that shape. The loud case needs a step body that CONSTRAINS
-- the state, and it dies at GHC with @Expected: String / Actual: ()@ rather than
-- at @check@. This check moves both cases to @check@ time.
--
-- The rule is type-directed and it invents no value. Two alternatives were
-- rejected in the roadmap row. Deriving @state0@ from the declared type needs a
-- zero-value-per-type notion, which initializes a program's precondition for it.
-- A typed @undefined@ moves a compile-time error to run time.
--
-- THE TEST IS POSITIVE, AND THAT IS NOT STYLE. It expands aliases and then
-- demands 'TUnit' by equality. 'compatibleWith' returns True for a 'TVar'
-- against any type, so a compatibility test would wave an unknown state type
-- through the guard. 'pType' has no type-variable production and 'pTypedParam'
-- makes a parameter type mandatory, so a declared state type is never a 'TVar'
-- today. The positive test is what keeps that true if either fact changes.
--
-- MODE-CLI-1: the rule applies to every mode. The cli harness binds
-- @state0@ exactly as the console one does, so the mode parameter is gone.
--
-- THE SECOND 'expandAlias' IS IDEMPOTENT TODAY, AND IT IS KEPT ON PURPOSE.
-- 'expandAlias' recurses into @TFn args ret@, so the outer call has already
-- expanded every parameter and the inner one is a no-op. Keeping it makes this
-- check independent of that recursion. If the @TFn@ arm ever stops recursing,
-- the inner call still resolves the state type; without it, an alias of @unit@
-- would arrive as @TCustom@, compare unequal to 'TUnit', and REJECT a correct
-- program. The alias pair in the test block decides the behaviour either way:
-- an alias OF unit is accepted, and an alias of a non-unit type is rejected.
checkInitRequired :: Maybe Expr -> Type -> TC ()
checkInitRequired (Just _) _      = pure ()
checkInitRequired Nothing  stepTy = do
  resolved <- expandAlias stepTy
  case resolved of
    TFn (p0 : _) _ -> do
      stateTy <- expandAlias p0
      unless (stateTy == TUnit) $
        tcErrorK "def-main-init-required" $
          "a def-main with no :init must declare a unit state type; :step's state "
          <> "parameter is " <> typeLabel stateTy <> ", but with no :init the harness "
          <> "starts the program on (), which is not that type. Declare :init "
          <> "returning a (State, Command) pair, or declare the state parameter as "
          <> "unit (CONSOLE-INIT-1)."
    -- Not a function type, or a function of no parameters: a hole or an
    -- ill-typed :step, already diagnosed by 'inferExpr' at the call site. A
    -- second error here would double-report, exactly as in 'checkStepArity'.
    _ -> pure ()

-- | INIT-SHAPE-1: @:init@ is an expression, and it is checked as one.
--
-- Before this, the 'SDefMain' clause inferred @:step@ and @:done?@ and never
-- @:init@. Measured at v0.28.2, all of these passed @check@: @:init 0@, a pair
-- whose state disagrees with the step's, a pair whose second element is not a
-- Command, an unbound name inside @:init@, and a @wasi.fs.write@ with no
-- @wasi.fs@ import. The first three then died in GHC; the last BUILT AND RAN,
-- because 'checkWasiCapability' fires only from 'inferExpr', so an effect in
-- @:init@ escaped CAP-1 entirely.
--
-- Inferring the expression closes the unbound-name and capability cases. The
-- shape test closes the other three: the type must be a pair whose first
-- element is compatible with @:step@'s state parameter and whose second is a
-- Command.
--
-- A 'TVar' passes, as it does for @:step@ and @:done?@: an unannotated helper
-- such as @(boot)@ infers a variable, and rejecting it would reject correct
-- programs. That gap is disclosed; annotating the helper closes it.
--
-- MODE-CLI-1 removed the cli exemption: the cli harness performs @:init@'s
-- command and passes its state to the first @:step@, as console does, so the
-- shape test applies to every mode and the mode parameter is gone.
checkInitShape :: Type -> Expr -> TC ()
checkInitShape stepTy ini = do
  initTy <- inferExpr ini >>= expandAlias
  case initTy of
    TVar _       -> pure ()
    TPair a b    -> do
      stepRes <- expandAlias stepTy
      stateOk <- case stepRes of
        TFn (p0 : _) _ -> compatibleExpanded a p0
        _              -> pure True
      cmdOk   <- compatibleExpanded b (TCustom "Command")
      unless stateOk $ shapeError $
        "its state element is " <> typeLabel a <> ", but :step's state parameter is "
        <> stateLabel stepRes
      unless cmdOk $ shapeError $
        "its second element is " <> typeLabel b <> ", not a Command"
    other        -> shapeError $ "its type is " <> typeLabel other <> ", not a pair"
  where
    stateLabel (TFn (p0 : _) _) = typeLabel p0
    stateLabel _                = "unknown"
    shapeError detail = tcErrorK "def-main-init-shape" $
      ":init must return a (State, Command) pair; " <> detail
      <> ". The State is passed to the first :step, and the Command is performed "
      <> "before it (INIT-SHAPE-1)."

-- ---------------------------------------------------------------------------
-- v0.4 CAP-1: Capability Enforcement Helpers
-- ---------------------------------------------------------------------------

-- | Extract the WASI namespace from a fully-qualified function name.
-- e.g., "wasi.io.stdout" → "wasi.io", "wasi.fs.write" → "wasi.fs"
-- Takes the first two segments of the dotted path.
extractWasiNamespace :: Name -> Name
extractWasiNamespace func =
  T.intercalate "." (take 2 (T.splitOn "." func))

-- | CAP-1: Verify that a wasi.* function call has a matching capability import
-- in the current module's statement list. Capabilities are non-transitive:
-- module B importing module A does NOT inherit A's wasi capabilities.
-- Emits a structured missing-capability error if no matching import is found.
checkWasiCapability :: Name -> TC ()
checkWasiCapability func = do
  stmts <- gets tcModuleStmts
  let namespace = extractWasiNamespace func
      hasImport = any (matchesWasiImport namespace) stmts
  unless hasImport $
    modify $ \s -> s { tcErrors = tcErrors s ++ [mkMissingCapability func namespace] }
  where
    matchesWasiImport ns (SImport imp) = importPath imp == ns
    matchesWasiImport _ _ = False

-- ---------------------------------------------------------------------------
-- Expression Type Inference
-- ---------------------------------------------------------------------------

-- | True when an expression is a hole of any kind.
isHole :: Expr -> Bool
isHole (EHole _) = True
isHole _         = False

-- | Checking mode entry point.
-- At EHole (HNamed): records HoleTyped in sketch mode; reads JSON Pointer from TCState.
-- At other exprs: infer, then unify against expected (identical to existing behaviour).
checkExpr :: Expr -> Type -> TC ()
checkExpr (EHole (HNamed name)) expected =
  recordHole name (HoleTyped expected)
checkExpr (EHole hk) expected = do
  actual <- inferHole hk
  unify "<check>" expected actual
checkExpr e expected   = inferExpr e >>= \actual -> unify "<check>" expected actual

-- | XMOD-SCOPE R3: check a qualified value name @M.x@ against the build
-- closure, M being the longest module-path prefix of the name that is a
-- closure module.
--
--   * M is a direct import and exports x: nothing to say; 'tcEnv' holds @M.x@.
--   * M is a direct import and declares x without exporting it: an error.
--   * M is in the closure and is not a direct import: an error.
--   * no closure module matches and the name is not @wasi.*@: in application
--     position, the S4 warning.
--
-- Answers True when it reported an error, so the caller does not add a second
-- diagnostic for the same name.
qualifiedValueCheck :: Bool -> Name -> TC Bool
qualifiedValueCheck appPos func
  | not ("." `T.isInfixOf` func) = pure False
  | otherwise = do
      decls  <- gets tcClosureDecls
      direct <- gets tcDirectImports
      let mods = Set.union direct (Set.fromList [ dModule d | ds <- Map.elems decls, d <- ds ])
      case longestModulePrefix mods func of
        Nothing -> do
          when (appPos && not ("wasi." `T.isPrefixOf` func)) $
            tcWarn $ "dotted function name '" <> func <> "' names no imported module; "
                   <> "add (import <module-path>) and call it qualified, or add "
                   <> "(open <module-path>) as well and call the bare exported name. "
                   <> "For Result constructors, use 'ok' and 'err' instead of qualified forms."
          pure False
        Just (m, x)
          | m `Set.member` direct ->
              case [ d | d <- Map.findWithDefault [] (NsValue, x) decls, dModule d == m ] of
                (d : _) | not (dExported d) -> do
                  tcErrorK "name-not-in-scope" $
                    "'" <> x <> "' is declared in " <> T.intercalate "." m <> " and is not exported"
                  pure True
                _ -> pure False
          | otherwise -> do
              let mt = T.intercalate "." m
              tcErrorK "name-not-in-scope" $
                mt <> " is not imported here; add (import " <> mt <> ")"
              pure True

-- | XMOD-SCOPE R4: a name that is not in scope. When a module in the build
-- closure declares it, that is an error in both strictness modes, naming the
-- module and the fix: the flat Lib.hs would bind the name, so the warning's
-- "may be in scope at runtime" was true, and `build` rejected it by policy.
-- A name no closure module declares keeps the given warning-or-error, which
-- serves holes and incomplete programs.
--
-- Amendment 1: when this module has an (open M) that would bring x into scope
-- (M declares and exports x; the open is unrestricted or lists x), the name is
-- out of scope only because that open comes later. An open above the use
-- would already have bound x. The text then says to move the open.
unknownName :: Name -> Text -> TC ()
unknownName x fallback = do
  decls <- gets tcClosureDecls
  stmts <- gets tcModuleStmts
  let opensX d = dExported d && or
        [ True | SOpen p mNames <- stmts, p == dModule d
               , maybe True (x `elem`) mNames ]
  case Map.findWithDefault [] (NsValue, x) decls of
    ds@(d0 : _) -> case filter opensX ds of
      (d : _) ->
        let m = T.intercalate "." (dModule d)
        in tcErrorK "name-not-in-scope" $
             "'" <> x <> "' is used before (open " <> m <> "); move the open above its first use"
      [] ->
        let m = T.intercalate "." (dModule d0)
        in tcErrorK "name-not-in-scope" $
             if dExported d0
               then "'" <> x <> "' is declared in " <> m <> "; add (open " <> m <> ") or write " <> m <> "." <> x
               else "'" <> x <> "' is declared in " <> m <> " and is not exported"
    -- CTOR-AS-VALUE (RESERVED-NAME-1 residue (4)): True and False are bool's
    -- patterns and Success and Error are Result's; none is ever bound as a
    -- value, so "may be in scope at runtime" is false for them and `build`
    -- rejected them while plain `check` warned. An error in both modes that
    -- names the value spelling (true/false, ok/err). A bound name (a
    -- parameter or let named True) never reaches this function.
    [] | x `elem` (["True", "False", "Success", "Error"] :: [Name]) ->
           modify $ \s -> s { tcErrors = tcErrors s ++ [mkCtorAsValue x] }
       | otherwise -> tcWarnOrError fallback

-- | REGEX-CAPTURE-1 / REGEX-CASE-1: the builtins whose first argument is a
-- regex pattern.
regexBuiltins :: [Name]
regexBuiltins = ["regex-match", "regex-find", "regex-find-all", "regex-spans", "regex-replace-all"]

-- | REGEX-REPLACE-1: a backslash followed by a digit, the group-reference
-- spelling of Python, PCRE and sed.
looksLikeGroupRef :: Text -> Bool
looksLikeGroupRef r = go (T.unpack r)
  where
    go ('\\' : c : rest) = isDigit c || go rest
    go (_ : rest)         = go rest
    go []                 = False

-- | The pattern a regex call passes, when `check` can see it: a string
-- literal, or a call with no arguments to a local definition whose whole body
-- is a string literal (answered with that definition's name). Anything else is
-- computed and is left to the run-time compile.
regexPatternSource :: [Statement] -> Expr -> Maybe (Text, Maybe Text)
regexPatternSource _ (ELit (LitString p)) = Just (p, Nothing)
regexPatternSource stmts (EApp f []) =
  case [ b | s <- stmts, Just (n, [], b) <- [defShape s], n == f ] of
    [ELit (LitString p)] -> Just (p, Just f)
    _                    -> Nothing
  where
    defShape s = case s of
      SDefLogic n ps _ _ b   -> Just (n, ps, b)
      SDef n ps _ _ b        -> Just (n, ps, b)
      SDefShell n ps _ _ b _ _ -> Just (n, ps, b)
      _                      -> Nothing
regexPatternSource _ _ = Nothing

-- | Infer the type of an expression.
inferExpr :: Expr -> TC Type
inferExpr (ELit lit) = pure (inferLiteral lit)

inferExpr (EVar name) = do
  -- XMOD-SCOPE R3: a qualified value ('lib.Ran', an unexported 'priv.h') is
  -- checked against the closure first, so an unexported name reports that and
  -- not 'unbound variable'.
  qHandled <- qualifiedValueCheck False name
  mTy <- tcLookup name
  case mTy of
    Just ty -> pure ty
    Nothing -> do
      unless qHandled $
        unknownName name $ "unbound variable '" <> name <> "' (may be in scope at runtime)"
      pure (TVar name)  -- Return type variable for unbound

inferExpr (ELet bindings body) = do
  -- EC-1: Save env before processing. The foldM below uses tcInsert to make
  -- each binding visible to subsequent bindings, which mutates tcEnv.
  -- We must restore to pre-let env after the let completes, so bindings
  -- don't leak to sibling expressions (e.g. else-branches in if).
  savedEnv <- gets tcEnv
  savedProv <- gets tcProvenance
  -- Process bindings sequentially: each binding extends the scope for the next
  -- PR 4: binding head is now Pattern, not Name.
  resolvedBindings <- foldM (\acc (pat, mAnnot, expr) -> do
    inferredTy <- inferExpr expr
    newBindings <- case pat of
      -- Simple variable binding (hot path — identical to old semantics)
      PVar n -> do
        let ty = case mAnnot of
                   Nothing     -> inferredTy
                   Just annotTy -> annotTy  -- trust annotation; unify below
        case mAnnot of
          Nothing     -> pure ()
          Just annotTy -> unify n annotTy inferredTy
        pure [(n, ty)]
      -- All other patterns (pair destructuring, nested, future extensions)
      _ -> checkPattern pat inferredTy
    checkInferredBinders newBindings   -- aoc-sound1 step 12
    -- Extend scope for subsequent bindings
    mapM_ (uncurry tcInsert) newBindings
    -- FN-SHADOW-1: a later binding's RHS sees these names as let binders.
    modify $ \st -> st { tcProvenance = foldr (\(n, _) pacc -> Map.insert n SrcLetBinding pacc) (tcProvenance st) newBindings }
    pure (acc ++ newBindings)
    ) [] bindings
  -- Restore to pre-let env, then use withTaggedEnv for the body only.
  -- This ensures foldM's tcInsert mutations don't leak to sibling expressions.
  modify $ \s -> s { tcEnv = savedEnv, tcProvenance = savedProv }
  -- OBLIG-1 v2a: record simple-var let-binding RHSs so a hole in the body
  -- carries the definitional equality (= y e). Only PVar heads (a destructuring
  -- pattern has no single binder to attach an RHS to).
  --
  -- LET-PTR: the body traversal pushes the "body" segment (like function bodies,
  -- if-branches, match-arms) so a let-nested hole's sketch pointer matches its
  -- AST node (.../body). Without it the hole recorded /statements/N/body while
  -- its AST node is /statements/N/body/body, so `checkout` could not resolve the
  -- hole and returned null in_scope / assumptions for every let-nested hole.
  let letDefs = [ (n, e) | (PVar n, _, e) <- bindings ]
  withDefs letDefs (withTaggedEnv SrcLetBinding resolvedBindings
    (withSegment "body" (inferExpr body)))

inferExpr (EIf cond thenE elseE) = do
  condType <- inferExpr cond
  condOk <- compatibleExpanded condType TBool
  unless condOk $
    tcError $ "if condition must be bool, got " <> typeLabel condType
  -- Sketch propagation: if one branch is a hole, constrain it from the other.
  -- withSegment threads one RFC 6901 token per call so the stack stays clean.
  case (isHole thenE, isHole elseE) of
    (False, False) -> do
      -- Standard path (both concrete)
      thenType <- withSegment "then" (inferExpr thenE)
      elseType <- withSegment "else" (inferExpr elseE)
      branchOk <- compatibleExpanded thenType elseType
      if branchOk
        then do
          -- RET-BRANCH-PREF Stage 1. Applied ONLY on the compatible path: on the
          -- mismatch path below the program is already in error and 'thenType' is a
          -- recovery value, so changing which broken type propagates buys nothing.
          mFn <- gets tcCurrentFn
          -- RET-RESOLVE SC3': inside the Kleene pass the preference widens from
          -- the enclosing function to its whole strongly-connected component.
          -- A non-empty 'tcRetSCCs' is the pass-mode signal and the type
          -- channel never sets it, so the shipped rule stands for every other
          -- caller. 'RBP-2' is the pin: its callee is foreign, so it is in
          -- neither set and the wildcard is retained either way.
          sccs <- gets tcRetSCCs
          if Map.null sccs
            then pure (preferConcreteOnSelfCall mFn thenE thenType elseE elseType)
            else do
              let scc = maybe Set.empty (\f -> Map.findWithDefault Set.empty f sccs) mFn
              pure (preferConcreteInSCC scc mFn thenE thenType elseE elseType)
        else do
          tcWarnOrError $ "if branches have different types: " <> typeLabel thenType
                    <> " vs " <> typeLabel elseType
          pure thenType
    (False, True) -> do
      -- else is a hole: infer then, propagate into else
      thenType <- withSegment "then" (inferExpr thenE)
      withSegment "else" (checkExpr elseE thenType)
      pure thenType
    (True, False) -> do
      -- then is a hole: infer else, propagate into then
      elseType <- withSegment "else" (inferExpr elseE)
      withSegment "then" (checkExpr thenE elseType)
      pure elseType
    (True, True) -> do
      -- both holes: infer each (will emit HoleUnknown)
      withSegment "then" (void $ inferExpr thenE)
      withSegment "else" (void $ inferExpr elseE)
      pure (TVar "?")

inferExpr (EMatch expr cases) = do
  -- SCRUT-PTR: push the "scrutinee" segment (matches AstEmit's match-node key)
  -- so a hole in scrutinee position records its own pointer instead of the
  -- parent match node's — the LET-PTR defect class (v0.14.31 precedent).
  scrutType <- withSegment "scrutinee" (inferExpr expr)
  -- Resolve through type aliases so we can see the structural TSumType body
  -- (redundant; checkPattern also expands at entry — kept for checkExhaustive)
  resolvedScrutType <- expandAlias scrutType
  -- Exhaustiveness check: only for TSumType where the full constructor set is known
  checkExhaustive resolvedScrutType cases
  -- QU1 / adversary F1: a whole-arm catch-all binder may not take a
  -- constructor's name (see 'checkArmCatchAllName').
  mapM_ (checkArmCatchAllName resolvedScrutType . fst) cases
  -- Index all cases for reliable pointer paths
  let indexedCases = zip [0 :: Int ..] cases
      nonHoleArms  = [(i, pat, body) | (i, (pat, body)) <- indexedCases, not (isHole body)]
      holeArms     = [(i, pat, body) | (i, (pat, body)) <- indexedCases,     isHole body]
  -- Pass 1: synthesise non-hole arm bodies; track conflict.
  -- Each arm pointer uses three clean tokens: "arms" / i / "body"
  nonHoleResults <- forM nonHoleArms $ \(i, pat, body) -> do
    patBindings <- checkPattern pat resolvedScrutType
    checkInferredBinders patBindings   -- aoc-sound1 step 12
    -- OBLIG-1 v2b: a hole nested anywhere in this arm's body captures the arm's
    -- case hypothesis. withHyp sits INSIDE withTaggedEnv (see its haddock).
    t <- withTaggedEnv SrcMatchArm patBindings $
           withHyp (matchHypothesis expr pat) $
           withSegment "arms" $ withSegment (tshow i) $ withSegment "body" $
             inferExpr body
    pure t
  -- Unify non-hole arm types; on first mismatch record the conflicting pair
  (armT, mConflict) <- case nonHoleResults of
    [] -> pure (TVar "?", Nothing)
    (t:ts) -> foldM (\(acc, mc) t' ->
        if mc /= Nothing then pure (acc, mc)
        else do
          armOk <- compatibleExpanded acc t'
          if armOk then pure (acc, Nothing)
             else do
               tcWarn $ "match arms have different types: " <> typeLabel acc <> " vs " <> typeLabel t'
               pure (acc, Just (acc, t'))
      ) (t, Nothing) ts
  -- Pass 2: check hole arm bodies against unified arm type (or record conflict/unknown)
  forM_ holeArms $ \(i, pat, body) -> do
    patBindings <- checkPattern pat resolvedScrutType
    checkInferredBinders patBindings   -- aoc-sound1 step 12
    withTaggedEnv SrcMatchArm patBindings $
      withHyp (matchHypothesis expr pat) $
      withSegment "arms" $ withSegment (tshow i) $ withSegment "body" $ do
        case body of
          EHole (HNamed name) -> do
            let status = case mConflict of
                  Just (t1, t2) -> HoleAmbiguous t1 t2
                  Nothing       -> if armT == TVar "?" then HoleUnknown else HoleTyped armT
            recordHole name status
            -- Emit ambiguous-hole diagnostic if conflict
            case mConflict of
              Just (t1, t2) -> emitAmbiguous name t1 t2
              Nothing       -> pure ()
          _ -> checkExpr body armT  -- non-named hole kinds
  pure $ if mConflict /= Nothing then TVar "?" else armT

inferExpr (EApp func args) = do
  -- v0.4 CAP-1: capability enforcement for wasi.* calls.
  -- Check is here (in inferExpr, not checkStatement) because EApp can appear
  -- in any nesting context: let RHS, if branches, match arms, do steps, contracts.
  when ("wasi." `T.isPrefixOf` func) $ checkWasiCapability func
  -- ENV-READ-1, side conditions 2 and 3. Placed HERE, beside the capability
  -- check, for the same reason CAP-1 is here: an EApp appears in any nesting
  -- context (let RHS, if branch, match arm, do step, contract), and a check in
  -- checkStatement would miss every nested call.
  --
  -- The rule reaches a LITERAL argument only, which is the whole of what a
  -- literal rule can reach. A computed name keeps the conflation these two
  -- catch, and Spec.hs ER-14 pins that limit rather than leaving it implied.
  when (func == "wasi.env.get") $ case args of
    [ELit (LitString s)]
      | T.null s ->
          modify $ \st -> st { tcErrors = tcErrors st ++ [mkEnvNameMalformed s "empty"] }
      | "=" `T.isInfixOf` s ->
          modify $ \st -> st
            { tcErrors = tcErrors st ++ [mkEnvNameMalformed s "contains-equals"] }
    _ -> pure ()
  -- PROC-ENV-1, the literal rules (g7-tooling-builtins-proposal.md section 3).
  -- Same placement and reach as the ENV-READ-1 rule above: a LITERAL argument
  -- only. A computed bad name or timeout reaches wasi.proc.exec, which answers
  -- RErr before the child starts.
  when (func == "proc-env") $ case args of
    [_, ELit (LitString s), _]
      | T.null s ->
          modify $ \st -> st { tcErrors = tcErrors st ++ [mkProcEnvNameMalformed s "empty"] }
      | "=" `T.isInfixOf` s ->
          modify $ \st -> st
            { tcErrors = tcErrors st ++ [mkProcEnvNameMalformed s "contains-equals"] }
    _ -> pure ()
  when (func == "proc-spec") $ case args of
    [ELit (LitInt n)] | n < 1 ->
      modify $ \st -> st { tcErrors = tcErrors st ++ [mkProcTimeoutInvalid n] }
    _ -> pure ()
  -- HTTP-GET-1, the literal-URL rule (docs/design/http-get-1-proposal.md
  -- section 5). Same placement and same reach as the ENV-READ-1 rule above: a
  -- LITERAL first argument only. Both parameters are string, so a reversed
  -- literal call (wasi.http.get "out/rfc.txt" "https://...") is caught here
  -- rather than at run time, and so is a literal carrying a leading method word
  -- ("POST https://..."), which http-client's parseRequest would otherwise
  -- honour as the request method. A computed URL falls to the runtime prefix
  -- check, which answers RErr before any request; Spec.hs HG-6 pins that limit.
  when (func == "wasi.http.get") $ case args of
    (ELit (LitString u) : _)
      | not ("http://" `T.isPrefixOf` u || "https://" `T.isPrefixOf` u) ->
          modify $ \st -> st { tcErrors = tcErrors st ++ [mkHttpUrlMalformed u] }
    _ -> pure ()
  -- REGEX-CAPTURE-1 / REGEX-CASE-1, the literal-pattern rule. Same placement
  -- and reach as the two rules above, widened by one step: a call to a nullary
  -- local definition whose whole body is a string literal, which is how
  -- tools/doc-path-lint/pathlint.llmll names its patterns. A parameter or any
  -- other computed pattern is not seen; Spec.hs RX-9 pins that limit.
  when (func `elem` regexBuiltins) $ case args of
    (patArg : _) -> do
      stmts <- gets tcModuleStmts
      case regexPatternSource stmts patArg of
        Just (pat, via) -> case validatePattern (T.unpack pat) of
          Left problem -> modify $ \st -> st
            { tcErrors = tcErrors st ++ [mkInvalidRegex func pat via problem] }
          Right () -> pure ()
        Nothing -> pure ()
    [] -> pure ()
  -- REGEX-REPLACE-1: the replacement is literal. A literal replacement that
  -- holds a backslash and a digit looks like a group reference (Python's \1)
  -- and is inserted as written, so `check` says so. A computed replacement is
  -- not seen.
  when (func == "regex-replace-all") $ case args of
    [_, _, ELit (LitString r)] | looksLikeGroupRef r ->
      modify $ \st -> st { tcErrors = tcErrors st ++ [mkRegexReplacementLiteral r] }
    _ -> pure ()
  -- LT-INV (v0.11): under strict-core mode, callee must be body-faithful or trusted-prelude.
  -- FN-SHADOW-1 (fn-param-uf-1-proposal R1, R6): a call head bound by a
  -- parameter or a local binder is that binder, not the top-level function of
  -- the same name. It is never admitted on that function's evidence; under
  -- strict core it is refused and named as a binder.
  localHead <- isLocalBinder func
  -- GENERICS-1: a call to a generic def-shell (its registered type mentions a
  -- rigid parameter). A binder is never one: a parameter typed with the
  -- enclosing definition's own parameters, as `key: (fn [a] -> k)`, is
  -- applied rigidly by the ordinary path below.
  mFuncTyRaw <- tcLookup func
  let genericCallee = not localHead && maybe False mentionsTParam mFuncTyRaw
  if localHead
    then do
      inCore <- gets tcCoreMode
      when inCore $ do
        enclosing <- gets (maybe "<unknown>" id . tcCurrentFn)
        modify $ \s -> s { tcErrors = tcErrors s ++ [mkCoreBinderCallee enclosing func] }
    else if genericCallee
      then do
        -- GENERICS-1: strict core admits no generic callee in v1. Said here,
        -- by name, instead of the admission gate's "no evidence" message.
        inCore <- gets tcCoreMode
        when inCore $ do
          enclosing <- gets (maybe "<unknown>" id . tcCurrentFn)
          tcErrorK "generic-callee-in-def" $
            "def '" <> enclosing <> "' calls the generic def-shell '" <> func
            <> "': a strict-core def cannot call a generic in v1 (per-instance "
            <> "admission is GENERICS-2). Call it from a def-shell, or write a "
            <> "non-generic def-shell at the type you need"
      else checkCalleeAdmissibility func
  -- XMOD-SCOPE R3: was the S4 dotted-name warning. A qualified call to a module
  -- in the closure now resolves or is an error; the S4 text stays only for a
  -- dotted name no closure module matches (see 'qualifiedValueCheck').
  qHandled <- qualifiedValueCheck True func
  -- BUG-3 (v0.14.3): freshen the callee's TVars for this call site so a
  -- polymorphic builtin's own placeholder names (e.g. "a"/"b" in `second`)
  -- can never collide with an unrelated leaked TVar or another call's
  -- instantiation of the same signature. See freshenFnType.
  -- ALIAS-FN-APPLY-1: a value whose type is an alias of a function type is
  -- applied through the alias (LLMLL.md §3: aliases expand at call sites).
  -- GENERICS-1: a generic callee is instantiated by 'inferGenericApp' instead.
  mFuncTy    <- if genericCallee then pure Nothing
                else traverse (expandFnHead >=> freshenFnType) mFuncTyRaw
  let nArgs = length args
  -- D2: warn when a def-logic calls itself recursively without :decreases (GrammarLegacy only).
  -- Under GrammarCoreInversion: def-shell self-calls are correct (no warning); def self-calls
  -- are already caught by checkCalleeAdmissibility (core-membership-violation).
  isLetrec <- gets tcIsLetrec
  mCurrent <- gets tcCurrentFn
  gm       <- gets tcGrammarMode
  when (mCurrent == Just func && not isLetrec && gm == GrammarLegacy) $
    tcWarn $ "self-recursive call to '" <> func <> "' inside def-logic; "
              <> "use (letrec " <> func <> " [...] :decreases ...) to provide a termination measure"
  -- v0.3: trust-gap warning for cross-module calls with unproven contracts
  -- FN-SHADOW-1: not for a call through a binder, which calls no module function.
  unless localHead $ do
     csMap  <- gets tcContractStatus
     trusts <- gets tcTrusts
     case Map.lookup func csMap of
       Nothing -> pure ()  -- no contract status known (local or unknown)
       Just cs -> do
         -- Check pre-condition
         emitTrustGap func trusts (fmap erDisplayLevel (csPre cs))
         -- Check post-condition
         emitTrustGap func trusts (fmap erDisplayLevel (csPost cs))
  -- LEVER-A0: bytes/map builtins are typed by inferArrayOp, ahead of the
  -- generic builtinEnv path — a bytes[n] length is an Int (not a TVar) and
  -- map ops carry the {int,string} key gate, neither expressible as a
  -- polymorphic signature. map-empty is NOT intercepted: its
  -- TFn [] (TMap k v) entry types fully generically (list-empty precedent).
  case mFuncTyRaw of
   Just rawTy | genericCallee -> inferGenericApp func rawTy args
   _ ->
    if func `elem` arrayOpNames
    then inferArrayOp func args
    else case mFuncTy of
    Nothing -> do
      unless qHandled $
        unknownName func $ "call to unknown function '" <> func <> "'"
      pure (TVar "?")  -- wildcard: don't inject false type mismatch downstream
    Just (TFn paramTypes retType) -> do
      when (nArgs /= length paramTypes) $ do
        let hint = if func == "string-concat" && nArgs > length paramTypes
                     then " \x2014 use string-concat-many for joining more than 2 strings"
                     else ""
        tcError $ "function '" <> func <> "' expects " <> tshow (length paramTypes)
                  <> " args, got " <> tshow nArgs <> hint
      -- GENERICS-1 rule 4: a Tier 1 import never takes a type parameter.
      ffiCallee <- gets ((func `elem`) . ffiEntryNames . tcModuleStmts)
      -- v0.4 U-Lite: per-call-site substitution.
      -- Each call gets its own substitution map. When a polymorphic parameter
      -- (TVar "a") first encounters a concrete type, it binds a → T.
      -- Subsequent uses of the same TVar check consistency.
      finalSubst <- foldM (\subst (j, expected, arg) ->
        withSegment "args" $ withSegment (tshow (j :: Int)) $ do
          case arg of
            EHole hk -> do
              -- Holes: record with substituted type, don't contribute to subst
              checkExpr (EHole hk) (applySubst subst expected)
              pure subst
            _ -> do
              expected' <- expandAlias expected
              -- LAMBDA-BYTES-LEN-1: a lambda whose expected function type is
              -- ready is CHECKED against it ('checkLambdaAgainst'), as at a
              -- generic call, so an unannotated parameter takes the element
              -- type the earlier arguments fixed (the list comes first for
              -- list-map, list-filter, list-fold and list-sort-by). Synthesized,
              -- the parameter stayed @TCustom "_"@, which met any parameter
              -- type in the body; a call in a lambda body earns no length
              -- obligation, so a bytes[16] reached a bytes[32] parameter and
              -- verify said SAFE. Not ready (the arity differs, or the expected
              -- type at an unannotated parameter still has a free type
              -- variable): synthesis, as before.
              actual <- case arg of
                ELambda ps _
                  | TFn eps _ <- zonk subst expected'
                  , length eps == length ps
                  , and [ Set.null (freeTVarNames e)
                        | ((_, TCustom "_"), e) <- zip ps eps ] ->
                      checkLambdaAgainst eps arg
                _ -> inferExpr arg
              actual'   <- expandAlias actual
              -- GENERICS-1 rule 4: the mismatch this would report is named
              -- for what it is. A rigid parameter never unifies with a
              -- boundary type, so the rule holds by construction.
              if ffiCallee && mentionsTParam actual'
                then do
                  tcErrorK "ffi-type-param" $
                    "argument " <> tshow (j + 1) <> " of the Tier 1 import '" <> func
                    <> "' has type '" <> typeLabel actual <> "', which mentions a type"
                    <> " parameter; a value of a type parameter cannot cross the FFI"
                    <> " boundary. Instantiate at a concrete type in a non-generic def-shell"
                  pure subst
                else structuralUnify func subst (stripDep expected') (stripDep actual')
        ) Map.empty (zip3' [0 :: Int ..] paramTypes args)
      checkJsonNoEq func finalSubst   -- JSON-NOEQ: list-contains
      checkEqDefined func finalSubst  -- CTOR-FN-FIELD-1
      checkOrdDefined func paramTypes finalSubst  -- LIST-SORT-1
      -- GENERIC-COMPARE-1: a `compare` site records its operand type, so the
      -- specialization pass can name the unfolding (compare%int, compare%bool).
      -- A local binder named `compare` is not the builtin; a top-level
      -- `compare` is a builtin redefinition, refused elsewhere.
      when (func == "compare" && not localHead) $
        case paramTypes of
          (a : _) -> recordGenericSite func args [zonk finalSubst a]
          _       -> pure ()
      pure (applySubst finalSubst retType)
    Just (TCustom n)
      -- COMP-4: a nullary constructor applied with no args — `(Empty)` — is a
      -- VALUE of its sum type (η: `(f)` ≡ `f`). collectConstructors registers a
      -- nullary ctor as `ctor : TCustom Sum`; the bare-EVar form already types as
      -- the sum, and this makes the application form agree (so a payload sum with
      -- a nullary variant, `(| Accepted int) (| Rejected)`, is constructible).
      | null args -> pure (TCustom n)
      | otherwise -> do
          tcError $ "'" <> func <> "' is not a function (nullary constructor / value of type "
                    <> n <> ") but is applied to " <> tshow nArgs <> " arg(s)"
          pure (TCustom n)
    Just other -> do
      tcError $ "'" <> func <> "' is not a function, it has type " <> typeLabel other
      pure TUnit

-- NAME-RESOLVE-1 A1: an application-form or value-form builtin node is typed
-- as the application or variable it was written as.
inferExpr (EPrim _ (PrimSrc FormApp f) args) = inferExpr (EApp f args)
inferExpr (EPrim _ (PrimSrc FormVar v) _)    = inferExpr (EVar v)
inferExpr (EPrim p (PrimSrc FormOp op) args) = do
  -- NAME-RESOLVE-1 A1 (P14): an operator node holds a builtin of the table, so
  -- its type is the 'builtinEnv' entry of that builtin; the old "unknown
  -- operator" arm cannot be reached and is gone (a JSON-AST "op" node outside
  -- the schema is refused at load, D4).
  -- TC-EOP-1 (v0.10.7): mirror the EApp arity/type-check loop above. Prior to
  -- this fix the args were ignored entirely, so (+ 1 "x"), (= 1 "1"), (not 1),
  -- and arity-bad calls like (+ 1) silently passed. The polymorphic ops
  -- (=, !=, etc.) declare TVar "a" in builtinEnv; structuralUnify's
  -- per-call-site substitution map enforces same-tyvar-same-type within one
  -- call, so (= 1 "1") fails at arg 1 against the int bound from arg 0.
  -- BUG-3 (v0.14.3): freshen for the same reason as the EApp path above.
  mOpTy <- traverse freshenFnType (primOpType p)
  case mOpTy of
    Just (TFn paramTypes retType) -> do
      let nArgs = length args
      when (nArgs /= length paramTypes) $
        tcError $ "operator '" <> op <> "' expects " <> tshow (length paramTypes)
                  <> " args, got " <> tshow nArgs
      finalSubst <- foldM (\subst (j, expected, arg) ->
        withSegment "args" $ withSegment (tshow (j :: Int)) $ do
          case arg of
            EHole hk -> do
              checkExpr (EHole hk) (applySubst subst expected)
              pure subst
            _ -> do
              actual <- inferExpr arg
              expected' <- expandAlias expected
              actual'   <- expandAlias actual
              structuralUnify op subst (stripDep expected') (stripDep actual')
        ) Map.empty (zip3' [0 :: Int ..] paramTypes args)
      checkJsonNoEq op finalSubst     -- JSON-NOEQ: = and !=
      checkEqDefined op finalSubst    -- CTOR-FN-FIELD-1
      pure (applySubst finalSubst retType)
    Just other -> do
      tcError $ "operator '" <> op <> "' has non-function type "
                <> typeLabel other
      pure TBool
    Nothing ->
      error ("LLMLL internal (NAME-RESOLVE-1): operator node '" <> T.unpack op
             <> "' holds no builtin of builtinEnv")
  where
    primOpType (PSource b) = Map.lookup (builtinSpelling b) builtinEnv
    primOpType _           = Nothing

inferExpr (EPair a b) = do
  ta <- inferExpr a
  tb <- inferExpr b
  pure (TPair ta tb)  -- PR 1: correct product type; was TResult (unsound)

inferExpr (EHole holeKind) = inferHole holeKind

inferExpr (EAwait expr) = do
  innerType <- inferExpr expr
  case innerType of
    TPromise t -> pure (TResult t TDelegationError)  -- v0.3 §3.2: await returns Result[t, DelegationError]
    other -> do
      tcWarn $ "await applied to non-Promise type " <> typeLabel other
      pure other  -- Best-effort: unwrap whatever

-- LAMBDA-BYTES-LEN-1 step 4 (operator decision 2026-12-21, replacing plan D3):
-- an unannotated parameter (@TCustom "_"@) that the body does not mention, or
-- whose body already failed to type (the program is refused anyway), is
-- synthesized as an unconstrained type variable, so a sized type supplied for
-- it (e.g. list-map over list[bytes[16]] with @(fn [x] 0)@) is accepted.
-- "Failed to type" means an error-severity diagnostic, never a warning. A
-- used one stays @_@ and keeps the step 2 guard at every slot: its body was
-- typed with the parameter as @_@, which passes every unguarded position, and
-- is never re-checked against the supplied type (a1_w8_wrap: a bytes[16] used
-- as a list compiles to [Word8] and wraps). 'exprContainsVar' ignores
-- shadowing, so it over-approximates use and errs toward the guard. An actual
-- TVar is never bound by 'structuralUnify' and is compatible with anything.
inferExpr (ELambda params body) = do
  -- Errors only: 'tcWarn' appends warnings to 'tcErrors' too, and a warning
  -- (a trust gap, await on a non-promise) does not refuse the program, so it
  -- must not make a used parameter inert (recheck R1).
  let errCount = length . filter ((== SevError) . diagSeverity) . tcErrors
  n0 <- gets errCount
  bodyType <- withTaggedEnv SrcParam params (inferExpr body)
  n1 <- gets errCount
  let inert (x, TCustom "_") | n1 > n0 || not (mentioned x body) = TVar ("_inert$" <> x)
      inert (_, t) = t
      -- A use as the callee of an application counts too ('exprContainsVar'
      -- looks at the arguments only).
      mentioned x e = exprContainsVar x e || calls x e
      calls x (EApp f as)     = f == x || any (calls x) as
      calls x (EPrim _ _ as)      = any (calls x) as
      calls x (EIf c t e)     = calls x c || calls x t || calls x e
      calls x (ELet bs e)     = any (\(_, _, r) -> calls x r) bs || calls x e
      calls x (EMatch e cs)   = calls x e || any (calls x . snd) cs
      calls x (EPair a b)     = calls x a || calls x b
      calls x (ELambda _ e)   = calls x e
      calls x (EAwait e)      = calls x e
      calls x (EDo ss)        = any (\(DoStep _ e _) -> calls x e) ss
      calls _ (ELit _)        = False
      calls _ (EVar _)        = False
      calls _ (EHole _)       = False
  pure (TFn (map inert params) bodyType)

inferExpr (EDo steps) = do
  case steps of
    [] -> pure TUnit
    _  -> inferDoSteps steps

-- | Infer the type of a hole expression.
inferHole :: HoleKind -> TC Type
inferHole (HNamed name) = do
  -- Synthesis context: no expected type reached this hole.
  -- Return TVar (\"?\" <> name) so isHoleVar fires on downstream unification
  -- failures, classifying them as holeSensitive (D3 invariant).
  recordHole name HoleUnknown
  tcWarn $ "unresolved named hole"
  pure (TVar ("?" <> name))  -- D3 canonical form: must use ?-prefixed TVar

inferHole (HChoose _options) = do
  tcWarn "unresolved ?choose hole"
  pure (TVar "?")

inferHole (HRequestCap cap) = do
  tcWarn $ "capability request hole for: " <> cap
  pure TUnit

inferHole (HScaffold spec) = do
  tcWarn $ "scaffold hole for template: " <> scaffoldTemplate spec
  pure TUnit

inferHole (HDelegate spec) = do
  let retTy = delegateReturnType spec
  -- DELEGATE-BRIEF: a delegate hole is the unit multi-agent filling works on,
  -- so it is recorded like a named hole, typed by its declared return type.
  -- Without this the checkout brief found no sketch hole at the pointer and
  -- sent the agent no in_scope and no expected_return_type: a live fill wrote
  -- `password` for a parameter named `raw-pw`. Recorded before the fallback is
  -- checked, so the snapshot is the hole's own scope and pointer.
  recordHole ("delegate " <> delegateAgent spec) (HoleTyped retTy)
  case delegateOnFailure spec of
    Nothing -> pure ()
    Just fb -> checkExpr fb retTy
  pure retTy

inferHole (HDelegateAsync spec) = do
  -- DELEGATE-BRIEF: the agent fills the inner type T; the hole's value is
  -- Promise[T] (see below).
  recordHole ("delegate-async " <> delegateAgent spec) (HoleTyped (delegateReturnType spec))
  case delegateReturnType spec of
    TPromise _ -> do
      -- Defensive backstop for ASTs constructed outside the parsers.
      -- Parsers reject this at parse time; this only fires for
      -- programmatic AST construction.
      tcError $ "hole-delegate-async return_type is Promise[...] after normalization; "
                <> "return_type must be the inner type T, not Promise[T] "
                <> "(got " <> typeLabel (delegateReturnType spec) <> ")"
      pure (TVar "?")                 -- wildcard: matches convention at line 844
    inner -> pure (TPromise inner)    -- canonical wrapping

inferHole (HDelegatePending retType) = do
  tcError "blocking delegate hole — execution will stall"
  pure retType

inferHole HConflictResolution = do
  tcError "unresolved merge conflict hole"
  pure (TVar "?")

inferHole (HProofRequired reason mPred) = do
  tcWarn $ "proof-required hole [" <> reason <> "]: needs formal verification"
  case mPred of
    Nothing -> pure ()
    Just pred -> do
      predType <- inferExpr pred
      predOk <- compatibleExpanded predType TBool
      unless predOk $
        tcError $ "?proof-required predicate must be bool, got " <> typeLabel predType
      -- MUL-VAR-1 ("Lean worklist"): the warning keeps its form. A product
      -- of two non-constant terms is no longer 'isNonLinear', and the
      -- solver may prove it with the product facts, so its text does not say
      -- that QF-LIA cannot discharge it. DIV-VAR-1: the same for a division
      -- by a divisor that is not ground ('firstVarDivision'); a product is
      -- named before a division, as 'importedProductsOf' does.
      if isNonLinear pred
        then tcWarn "?proof-required predicate contains non-linear arithmetic: cannot be discharged by QF-LIA; Leanstral obligation required"
        else if isJust (firstNonConstProduct pred)
          then tcWarn "?proof-required predicate contains a product of two non-constant terms: verify may prove it with the product facts; where they do not, Leanstral obligation required"
          else when (isJust (firstVarDivision pred)) $
            tcWarn "?proof-required predicate contains a division by a non-constant divisor: verify may prove it with the division facts; where they do not, Leanstral obligation required"
  pure (TVar "?")

-- | Infer type from do-steps with pair-thread enforcement (PR 2).
-- Every step must return (S, Command) i.e. TPair S (TCustom "Command").
-- The state type S is unified across all steps.
-- DO-1: non-final steps that produce a Command emit a warning.
inferDoSteps :: [DoStep] -> TC Type
inferDoSteps [] = pure TUnit
inferDoSteps steps = do
  let (DoStep mName0 e0 dsc0) = head steps
  t0 <- withSegment "steps" $ withSegment "0" $ inferExpr e0
  (s0, cmd0) <- expectPairType "do-block step 0" t0
  -- DISCARD-1: check step 0 if it is not the final step; if it IS the final
  -- step, its command is performed and the marker would assert a falsehood.
  if length steps > 1
    then checkDiscardedCommand 0 cmd0 dsc0
    else checkMarkerOnFinalStep 0 dsc0
  let binding0 = case mName0 of
        Just n  -> [(n, s0)]
        Nothing -> [("_s_0", s0)]
  checkInferredBinders binding0   -- aoc-sound1 step 12
  withEnv binding0 $ go s0 (1 :: Int) (tail steps)
  where
    go sType _ [] = pure (TPair sType (TCustom "Command"))
    go sType i (DoStep mName e dsc : rest) = do
      t <- withSegment "steps" $ withSegment (tshow i) $ inferExpr e
      (si, cmdTy) <- expectPairType ("do-block step " <> tshow i) t
      -- Unify S: all steps must thread the same state type
      unify ("do-block step " <> tshow i) sType si
      -- DISCARD-1: non-final steps must opt out; the final step must not.
      if not (null rest)
        then checkDiscardedCommand i cmdTy dsc
        else checkMarkerOnFinalStep i dsc
      let bindName = case mName of
            Just n  -> n
            Nothing -> "_s_" <> tshow i
      checkInferredBinders [(bindName, si)]   -- aoc-sound1 step 12
      withEnv [(bindName, si)] $ go sType (i + 1) rest

-- | DISCARD-1: a non-final step whose command is dropped must say so.
--
-- This was a warning from v0.7, carrying a note deferring the hard error to
-- v0.8 "when (discard expr) provides an explicit opt-out". The opt-out is the
-- @:discard@ marker and this is that error, cashed at v0.14.80. 'emitDo'
-- is unchanged: it drops the command exactly as before, and the marker only
-- decides whether dropping it is legal. Generated Haskell is bit-identical.
--
-- Deliberately NOT the alternative reading (auto-composing intermediate
-- commands via 'seq-commands'): under EFFECT-RESP's response channel an
-- auto-composing do-block discards every non-final step's RESPONSE and so
-- could never consume an intermediate effect result, which is the shape the
-- driver's stages need.
checkDiscardedCommand :: Int -> Type -> Bool -> TC ()
checkDiscardedCommand i cmdTy discarded =
  when (cmdTy == TCustom "Command" && not discarded) $
    modify $ \s -> s { tcErrors = tcErrors s ++
      [(mkError Nothing $ "do-block step " <> tshow i
          <> ": codegen discards this intermediate command. "
          <> "Sequence it with `seq-commands`, or mark the step "
          <> "`[x <- e :discard]` to state that dropping it is intended.")
        { diagKind = Just "do-discard-error" }] }

-- | DISCARD-1: the final step's command is the one the harness performs, so
-- marking it discarded asserts something false. Rejected rather than ignored:
-- a marker that silently means nothing on one position and something on every
-- other is exactly the surface an agent mislearns.
checkMarkerOnFinalStep :: Int -> Bool -> TC ()
checkMarkerOnFinalStep i discarded =
  when discarded $
    modify $ \s -> s { tcErrors = tcErrors s ++
      [(mkError Nothing $ "do-block step " <> tshow i
          <> ": `:discard` is not allowed on the final step, whose command "
          <> "is the block's result and is performed. Remove the marker.")
        { diagKind = Just "do-discard-final" }] }

-- | Expect a TPair; emit "do-step-type-error" and return wildcard components
-- on failure so one bad step doesn't cascade and suppress subsequent errors.
expectPairType :: Text -> Type -> TC (Type, Type)
expectPairType _ (TPair a b) = pure (a, b)
expectPairType ctx t = do
  modify $ \s -> s { tcErrors = tcErrors s ++
    [(mkError Nothing ("do-step-type-error in " <> ctx <>
      ": step must return (S, Command), got " <> typeLabel t))
      { diagKind = Just "do-step-type-error" }] }
  pure (TVar "?", TCustom "Command")  -- wildcards; don't cascade

-- ---------------------------------------------------------------------------
-- Pattern Checking
-- ---------------------------------------------------------------------------
-- Exhaustiveness Checking (D1)
-- ---------------------------------------------------------------------------

-- | Check that a match expression is exhaustive for known sum types.
-- Only fires for TSumType, TResult, and TBool — all other types pass silently.
-- A wildcard (PWildcard) or variable (PVar) arm satisfies coverage for any type.
checkExhaustive :: Type -> [(Pattern, Expr)] -> TC ()
checkExhaustive scrutTy arms = do
  -- If any arm is a wildcard or variable, it catches everything
  let hasWildcard = any (isWild . fst) arms
  unless hasWildcard $ do
    let covered = [c | (PConstructor c _, _) <- arms]
    case scrutTy of
      TSumType ctors -> do
        let allCtors  = map fst ctors
            missing   = filter (`notElem` covered) allCtors
        unless (null missing) $
          if isResponseSum && "RBytes" `elem` missing
            then tcEmitNonExhaustiveRepair (typeLabel scrutTy) missing covered
                   "; add ((RBytes _) ...) or a wildcard (_ ...)"
            else tcEmitNonExhaustive (typeLabel scrutTy) missing covered
      TResult _ _ -> do
        -- Built-in: Success / Error must both be present
        -- NOTE: TPair is handled by the fallthrough `_ -> pure ()` case below;
        -- pair-typed scrutinees have no known constructor set to check exhaustively.
        let missing = filter (`notElem` covered) ["Success", "Error"]
        unless (null missing) $
          tcEmitNonExhaustive "Result" missing covered
      TBool -> do
        -- Built-in: True / False must both be present (if using ctor patterns)
        let boolCtors = filter (`elem` ["True", "False"]) covered
        unless (null boolCtors) $ do  -- only fire if they're using ctor patterns
          let missing = filter (`notElem` covered) ["True", "False"]
          unless (null missing) $
            tcEmitNonExhaustive "Bool" missing covered
      _ -> pure ()   -- unknown type — no false positives
  where
    isWild PWildcard = True
    isWild (PVar _)  = True
    isWild _         = False
    -- BYTES-READ-1 (F11): the sixth Response arm breaks every exhaustive
    -- five-arm match, so that one message carries its one-line repair. Every
    -- other sum keeps its message byte for byte.
    isResponseSum = Just scrutTy == Map.lookup "Response" builtinAliases

-- ---------------------------------------------------------------------------
-- Pattern Checking
-- ---------------------------------------------------------------------------

-- | Type-check a pattern against a scrutinee type, returning new bindings.
-- Expands the scrutinee type at entry so all pattern-dispatch cases see
-- the structural body (TSumType, TResult, TPair) rather than a TCustom alias.
checkPattern :: Pattern -> Type -> TC [(Name, Type)]
checkPattern pat scrutTy = do
  scrutTy' <- expandAlias scrutTy
  checkPatternExpanded pat scrutTy'

-- | Internal: pattern checking against an already-expanded scrutinee type.
checkPatternExpanded :: Pattern -> Type -> TC [(Name, Type)]
checkPatternExpanded PWildcard _ = pure []
-- MATCH-NULLARY-1 (docs/design/finding-match-nullary-ctor-unsound.md).
-- A nullary constructor written bare in a match arm — `(Idle 1)` rather than the
-- spec's `((Idle) 1)` (§3.4) — parses as a BINDER named `Idle` (Parser.hs's
-- `PVar <$> pIdent` fallthrough), not as a constructor pattern. The arm then
-- silently becomes a catch-all and every later arm is dead. Codegen emits the
-- name verbatim, which Haskell reads back as a constructor, so the generated
-- program branches correctly while the verifier reasons about the catch-all —
-- and proves postconditions the running code violates (a false SAFE under
-- --strict-verified-core). Reject it here, where the scrutinee's constructor set
-- is known, and name the correct form. Hard error, not a rewrite: `((Idle) ...)`
-- already exists and silently reinterpreting would change a program's meaning.
checkPatternExpanded (PVar name) ty = do
  -- AOC-B2b step 2 (adversary F1): see through refinements, so a refined-sum
  -- scrutinee gets this refusal as a bare sum does ('ty' is already expanded).
  let ctorNames = scrutineeCtorNames ty
  when (name `elem` ctorNames) $
    tcError $ "pattern '" <> name <> "' names a constructor of the scrutinee type ("
           <> typeLabel ty <> "), so it binds as a catch-all instead of matching that "
           <> "constructor; write ((" <> name <> ") ...) for the constructor pattern"
  pure [(name, ty)]
-- FLOAT-LIT-1 (decimal-numbers-proposal Rev 1, R1-2): an error, no longer a
-- warning. LLMLL has no implicit int-to-float conversion in expressions, so a
-- pattern has none either. Every incompatible pair except an int literal
-- against a float scrutinee already failed in GHC; that one compiled only
-- because a Haskell numeric literal pattern is overloaded. The hint names the
-- fix for that case, which is also what a JSON float pattern without
-- "literal_kind" turns into.
checkPatternExpanded (PLiteral lit) scrutTy = do
  let litTy = inferLiteral lit
  am <- gets tcAliasMap
  unless (compatibleWith am litTy scrutTy) $
    tcError $ "literal pattern type " <> typeLabel litTy
              <> " does not match scrutinee type " <> typeLabel scrutTy
              <> floatHint litTy scrutTy
  pure []
  where
    floatHint TInt TFloat =
      "; write the float pattern as 2.0, or in JSON-AST give the literal pattern \"literal_kind\": \"float\""
    floatHint _ _ = ""
checkPatternExpanded (PConstructor ctor subPats) scrutTy = do
  -- Built-in constructors: Success(v), Error(e)
  case (ctor, scrutTy) of
    ("Success", TResult t _) ->
      case subPats of
        [p] -> checkPattern p t
        _   -> do { tcError "Success takes one argument"; pure [] }
    ("Error", TResult _ e) ->
      case subPats of
        [p] -> checkPattern p e
        _   -> do { tcError "Error takes one argument"; pure [] }
    -- TSumType: look up the constructor in the known-good constructor list
    (_, TSumType ctorList) ->
      case lookup ctor ctorList of
        Nothing ->
          do { tcWarn $ "unknown constructor '" <> ctor <> "' for sum type"; pure [] }
        Just Nothing ->
          -- Nullary constructor
          if null subPats then pure []
          else do { tcWarn $ "constructor '" <> ctor <> "' takes no arguments"; pure [] }
        Just (Just payload) ->
          case subPats of
            [p] -> checkPattern p payload
            _   -> do { tcWarn $ "constructor '" <> ctor <> "' takes one argument"; pure [] }
    -- PR 4: Built-in pair constructor: (pair fst snd)
    ("pair", TPair a b) ->
      case subPats of
        [p1, p2] -> do
          bs1 <- checkPattern p1 a
          bs2 <- checkPattern p2 b
          pure (bs1 ++ bs2)
        _ -> do { tcError "pair destructor takes exactly two sub-patterns"; pure [] }
    _ -> do
      -- Unknown constructor — bind sub patterns as type vars
      bindings <- forM (zip [0..] subPats) $ \(i, p) ->
        checkPattern p (TVar (ctor <> tshow (i :: Int)))
      pure (concat bindings)

-- ---------------------------------------------------------------------------
-- v0.4 U-Lite / v0.5 U-Full: Per-Call-Site Substitution Helpers
-- ---------------------------------------------------------------------------

-- | Apply a type variable substitution map to a type, recursively.
applySubst :: Map Name Type -> Type -> Type
applySubst subst t@(TVar a)       = Map.findWithDefault t a subst
applySubst subst (TList t)        = TList (applySubst subst t)
applySubst subst (TResult a b)    = TResult (applySubst subst a) (applySubst subst b)
applySubst subst (TPair a b)      = TPair (applySubst subst a) (applySubst subst b)
applySubst subst (TFn ps r)       = TFn (map (applySubst subst) ps) (applySubst subst r)
applySubst subst (TPromise t)     = TPromise (applySubst subst t)
applySubst subst (TMap k v)       = TMap (applySubst subst k) (applySubst subst v)
applySubst subst (TDependent n b e) = TDependent n (applySubst subst b) e
applySubst _     t@(TParam _ _)    = t  -- GENERICS-1: rigid, never substituted
applySubst _     t                = t  -- TInt, TString, TBool, TUnit, TBytes, TCustom, TSumType, TFloat

-- | Strip TDependent to its base type (ignores the constraint).
stripDep :: Type -> Type
stripDep (TDependent _ base _) = base
stripDep t = t

-- | AOC-B2b step 2 (adversary F1): the constructor names of an alias-expanded
-- scrutinee type, seen through every refinement layer. A refined sum
-- (@(type Pb (where [b: Btn] true))@) has its sum's constructors.
scrutineeCtorNames :: Type -> [Name]
scrutineeCtorNames t = case t of
  TDependent _ base _ -> scrutineeCtorNames base
  TSumType ctorList   -> map fst ctorList
  TResult _ _         -> ["Success", "Error"]
  _                   -> []

-- | v0.5 U1-full: Check if a type variable occurs in a type (infinite type guard).
-- Must be structurally total over the Type ADT (Language Team review, 2026-04-21).
occursIn :: Name -> Type -> Bool
occursIn a (TVar b)           = a == b
occursIn a (TList t)          = occursIn a t
occursIn a (TResult x y)      = occursIn a x || occursIn a y
occursIn a (TPair x y)        = occursIn a x || occursIn a y
occursIn a (TFn ps r)         = any (occursIn a) ps || occursIn a r
occursIn a (TPromise t)       = occursIn a t
occursIn a (TMap k v)         = occursIn a k || occursIn a v
occursIn a (TDependent _ b _) = occursIn a b
occursIn a (TSumType ctors)   = any (\(_, mT) -> maybe False (occursIn a) mT) ctors
occursIn _ (TParam _ _)       = False  -- GENERICS-1: a rigid parameter is not a TVar
occursIn _ _                  = False  -- TInt, TString, TBool, TUnit, TBytes, TCustom, TFloat, TDelegationError

-- | Collect every distinct TVar name occurring (structurally) in a type.
-- Mirrors 'occursIn's constructor coverage exactly, as a set-builder instead
-- of a membership test. Used by 'freshenFnType' (BUG-3, v0.14.3).
freeTVarNames :: Type -> Set.Set Name
freeTVarNames (TVar a)           = Set.singleton a
freeTVarNames (TList t)          = freeTVarNames t
freeTVarNames (TResult x y)      = Set.union (freeTVarNames x) (freeTVarNames y)
freeTVarNames (TPair x y)        = Set.union (freeTVarNames x) (freeTVarNames y)
freeTVarNames (TFn ps r)         = Set.unions (map freeTVarNames ps) `Set.union` freeTVarNames r
freeTVarNames (TPromise t)       = freeTVarNames t
freeTVarNames (TMap k v)         = Set.union (freeTVarNames k) (freeTVarNames v)
freeTVarNames (TDependent _ b _) = freeTVarNames b
freeTVarNames (TSumType ctors)   = Set.unions [ maybe Set.empty freeTVarNames mT | (_, mT) <- ctors ]
freeTVarNames (TParam _ _)       = Set.empty  -- GENERICS-1: see 'instantiateGeneric'
freeTVarNames _                  = Set.empty  -- TInt, TString, TBool, TUnit, TBytes, TCustom, TFloat, TDelegationError

-- | BUG-3 (v0.14.3): instantiate a (possibly polymorphic) function type with
-- fresh, globally-unique TVar names before it is used at a call site.
--
-- Root cause this fixes: 'builtinEnv' declares polymorphic builtins with
-- fixed, literal TVar names ("a", "b", ...), e.g. @second :: TFn [TPair
-- (TVar "a") (TVar "b")] (TVar "b")@ -- and every call to the same builtin
-- resolves to the exact same 'Type' value (a constant Map lookup, never
-- instantiated). Separately, an unannotated empty-list literal is inferred
-- with an unbound 'TVar "a"' that is never resolved to a concrete element
-- type; because LLMLL has no let-generalization, this bare TVar propagates
-- structurally through the type environment wherever the binding is used.
-- When such a leaked user TVar and a builtin's own placeholder happen to
-- share a bare name, 'structuralUnify's occurs check ('occursIn', plain
-- string equality on TVar names) cannot tell "the same variable, seen
-- twice" apart from "two unrelated variables that happen to be spelled the
-- same" -- and fires a false "infinite type" on the latter.
--
-- Fix scope (deliberately narrow, not full HM let-polymorphism): freshen
-- only the *callee's own* TVars at each 'EApp'/'EOp' call site, via a
-- monotonic per-typecheck-run counter ('tcTVarCounter'). This is standard
-- Hindley-Milner instantiation (rename bound TVars to fresh names before
-- unification) applied at exactly the two call sites that look up a
-- function/operator type from the environment. It does not touch
-- let-bound value types (e.g. the leaked empty-list TVar itself is left
-- alone) -- full let-generalization/instantiation is a materially larger
-- change and out of scope for this fix; narrowing to callee-signature
-- freshening is sufficient because collisions require a *builtin's*
-- fixed-name TVar on one side, and after freshening no two call sites (nor
-- a call site and an unrelated leaked TVar) can ever share a name again.
-- No-op (and free) for any concrete, TVar-free type, which covers ordinary
-- user-defined 'def'/'def-shell' signatures (LLMLL's surface syntax has no
-- generic/type-variable annotation, so user function types never contain a
-- TVar in the first place).
-- | LEVER-A0: the bytes/map builtins whose typing cannot ride the generic
-- TVar-signature path (see the §13.12 builtinEnv block). map-empty is absent
-- on purpose — TFn [] (TMap k v) types generically.
arrayOpNames :: [Name]
arrayOpNames =
  [ "bytes-length", "bytes-get", "bytes-set", "bytes-zero", "bytes-widen"
  , "bytes-tabulate"  -- BYTES-TABULATE-1: variadic, generator slot checked by name
  , "map-has", "map-get", "map-put", "map-keys", "map-entries" ]

-- | LEVER-A0: dedicated typing for the array/map operation family (proposal
-- data-scope-lever-a-arrays-proposal.md §3). Enforces:
--   * first-argument structure (bytes[n] / map[k,v], alias-expanded);
--   * the map-key gate, {int,string} since A2.2-string (F2 disposition) — a diagnostic on the
--     OPERATION, the type former stays unrestricted;
--   * bytes-set's length-preserving result type (bytes[n] in, bytes[n] out);
--   * bytes-zero's determining-context rule — v1 admits it only as the full
--     body of a function declared '-> bytes[n]' (handled at the def sites);
--     reaching it here means the context did not determine n.
-- Lenient where the argument type is an unresolved TVar (hole/unknown):
-- accept and return the best-known type, mirroring the generic path's
-- wildcard discipline so sketch mode and hole briefs keep working.
inferArrayOp :: Name -> [Expr] -> TC Type
inferArrayOp func args = case func of
  "bytes-zero" -> do
    checkArity 0
    tcError $ "(bytes-zero) requires a context that determines bytes[n]; "
              <> "v1 supports it only as the full body of a function declared '-> bytes[n]'"
    pure (TVar "?")
  "bytes-length" -> do
    checkArity 1
    _ <- bytesArg 0
    pure TInt
  "bytes-get" -> do
    checkArity 2
    _ <- bytesArg 0
    intArg 1
    pure TInt
  "bytes-set" -> do
    checkArity 3
    bTy <- bytesArg 0
    intArg 1
    intArg 2
    pure bTy
  -- BYTES-UNSIZED-1: bytes[n] -> bytes, for any n. The argument must be the
  -- sized type: widening a value that is already `bytes` is refused, so the
  -- operation keeps one meaning (byte-io-proposal Part 4, P2).
  "bytes-widen" -> do
    checkArity 1
    t <- argAt 0
    case t of
      TBytes _ -> pure ()
      TVar _   -> pure ()  -- unresolved (hole/unknown): lenient
      other    -> tcError $ "function 'bytes-widen' expects bytes[n] as argument 1, got "
                            <> typeLabel other
    pure TBytesU
  -- BYTES-TABULATE-1 (image-library-proposal Rev 3, Part B):
  -- (bytes-tabulate n gen a1 ... ak). n is an int. gen is the bare name of a
  -- top-level def with an authored post, of type (T1 ... Tk int) -> int; the
  -- last parameter is the index. Each aj meets Tj. Anything else in the
  -- generator slot is tabulate-gen-not-named: the verifier instantiates gen's
  -- contract at a fresh index, and a lambda or a binder has none to give.
  "bytes-tabulate" -> do
    when (length args < 2) $
      tcError $ "function 'bytes-tabulate' expects at least 2 args (n gen a1 ... ak), got "
                <> tshow (length args)
    intArg 0
    let extraIx = [2 .. length args - 1]
    case drop 1 args of
      -- Sketch: a hole in the generator slot has the type the extra
      -- arguments determine.
      (EHole hk : _) -> do
        extraTys <- mapM argAt extraIx
        withSegment "args" $ withSegment "1" $
          checkExpr (EHole hk) (TFn (extraTys ++ [TInt]) TInt)
      (EVar g : _) -> do
        mPs <- tabulateGenParams g (length extraIx)
        case mPs of
          Nothing -> mapM_ argAt extraIx
          Just ps -> foldM_ (\subst (j, expected) ->
            withSegment "args" $ withSegment (tshow j) $
              case drop j args of
                (EHole hk : _) -> do
                  checkExpr (EHole hk) (applySubst subst expected)
                  pure subst
                (e : _) -> do
                  actual    <- inferExpr e
                  expected' <- expandAlias expected
                  actual'   <- expandAlias actual
                  structuralUnify func subst (stripDep expected') (stripDep actual')
                [] -> pure subst
            ) Map.empty (zip extraIx ps)
      (other : _) -> do
        _ <- argAt 1
        genNotNamed $ case other of
          ELambda {} -> "a lambda has no name and no post"
          _          -> "it is an expression, not the name of a def"
        mapM_ argAt extraIx
      [] -> pure ()
    pure TBytesU
  "map-has" -> do
    checkArity 2
    _ <- mapArgAndKey
    pure TBool
  "map-get" -> do
    checkArity 2
    (_, vt) <- mapArgAndKey
    pure vt
  -- MAP-ITER-1: ascending key order, by the order on the key class (int,
  -- string), so two = maps list alike. The key gate is mapArg's.
  "map-keys" -> do
    checkArity 1
    (kt, _) <- mapArg
    pure (TList kt)
  "map-entries" -> do
    checkArity 1
    (kt, vt) <- mapArg
    pure (TList (TPair kt vt))
  "map-put" -> do
    checkArity 3
    (kt, vt) <- mapArgAndKey
    vt' <- valueArg 2 vt
    pure (TMap kt vt')
  _ -> do  -- unreachable by construction (arrayOpNames gate)
    unknownName func $ "call to unknown function '" <> func <> "'"
    pure (TVar "?")
  where
    -- BYTES-TABULATE-1: the generator slot, (EVar g). Returns the parameter
    -- types of the k extra arguments when g's signature has k + 1 parameters,
    -- else Nothing (the extra arguments are then typed on their own).
    tabulateGenParams g k = do
      local <- isLocalBinder g
      t     <- argAt 1   -- unknown-name and XMOD-SCOPE export checks
      kinds <- gets tcGenKinds
      if local
        then do
          genNotNamed $ "'" <> g <> "' is a parameter or local binder, not a top-level def"
          pure Nothing
        else case Map.lookup g kinds of
          Nothing -> do
            case t of
              TVar _ -> pure ()   -- unknown name, already reported
              TFn {} -> genNotNamed $ "'" <> g <> "' is not a top-level def of this program"
              other  -> genNotNamed $ "'" <> g <> "' is not a function (it has type "
                                      <> typeLabel other <> ")"
            pure Nothing
          Just (False, _) -> do
            genNotNamed $ "'" <> g <> "' is not declared with def (a def-shell cannot be a generator)"
            pure Nothing
          Just (True, False) -> do
            genNotNamed $ "'" <> g <> "' has no post"
            pure Nothing
          Just (True, True) -> case t of
            TFn ps r -> do
              let nPs = length ps
              if nPs /= k + 1
                then do
                  tcError $ "bytes-tabulate: generator '" <> g <> "' takes " <> tshow nPs
                            <> " parameter(s), so the call needs " <> tshow (nPs - 1 :: Int)
                            <> " argument(s) after it, got " <> tshow k
                  pure Nothing
                else do
                  idxOk <- compatibleExpanded (last ps) TInt
                  unless idxOk $
                    tcError $ "bytes-tabulate: the last parameter of generator '" <> g
                              <> "' is the index and must be int, got " <> typeLabel (last ps)
                  retOk <- compatibleExpanded r TInt
                  unless retOk $
                    tcError $ "bytes-tabulate: generator '" <> g <> "' must return int, got "
                              <> typeLabel r
                  pure (Just (init ps))
            TVar _ -> pure Nothing
            other -> do
              genNotNamed $ "'" <> g <> "' is not a function (it has type "
                            <> typeLabel other <> ")"
              pure Nothing
    genNotNamed :: Text -> TC ()
    genNotNamed reason = do
      enclosing <- gets (maybe "<top>" id . tcCurrentFn)
      ptr <- gets tcPointerStack
      let mPtr = if null ptr then Nothing
                 else Just ("/" <> T.intercalate "/" (ptr ++ ["args", "1"]))
      modify $ \st -> st { tcErrors = tcErrors st ++ [mkTabulateGenNotNamed enclosing reason mPtr] }
    checkArity n =
      when (length args /= n) $
        tcError $ "function '" <> func <> "' expects " <> tshow (n :: Int)
                  <> " args, got " <> tshow (length args)
    argAt j = withSegment "args" $ withSegment (tshow (j :: Int)) $
      case drop j args of
        (EHole hk : _) -> do
          -- Record the hole with a wildcard expectation; array-op arg types
          -- are enforced only on concrete terms (generic-path discipline).
          checkExpr (EHole hk) (TVar "?")
          pure (TVar "?")
        (e : _)        -> inferExpr e >>= expandAlias
        []             -> pure (TVar "?")  -- arity error already reported
    bytesArg j = do
      t <- argAt j
      case t of
        TBytes _ -> pure t
        -- BYTES-UNSIZED-1: bytes-length, bytes-get and bytes-set also take the
        -- unsized type; bytes-set then keeps it (bytes in, bytes out).
        TBytesU  -> pure t
        TVar _   -> pure t  -- unresolved (hole/unknown): lenient
        other    -> do
          tcError $ "function '" <> func <> "' expects bytes[n] or bytes as argument "
                    <> tshow (j + 1) <> ", got " <> typeLabel other
          pure (TVar "?")
    intArg j = do
      t <- argAt j
      ok <- compatibleExpanded t TInt
      unless ok $
        tcError $ "function '" <> func <> "' expects int as argument "
                  <> tshow (j + 1) <> ", got " <> typeLabel t
    -- First argument must be map[k,v]; key argument (index 1) must match the
    -- map's key sort. A2.2-string (keys): the admissible key class widens from
    -- {int} to {int, string} — string keys reflect via the STRLIT interned
    -- constants + ground distinctness (Lever A §3 v1.5, delivered); other key
    -- sorts stay deferred.
    -- MAP-ITER-1: the first-argument half, shared by map-keys and
    -- map-entries, which take no key argument.
    mapArg = do
      t <- argAt 0
      case t of
        TMap kt vt -> do
          ktE <- expandAlias kt
          -- GENERICS-1: the map-key class is one predicate ('noKeyWitness'),
          -- shared with the @key@ constraint. int, string and an unresolved
          -- key sort (the gate then lands on the key arg) pass, as before;
          -- the refusal now carries the kind map-key-undefined, message
          -- unchanged. A rigid parameter passes when it is declared @key@.
          am <- gets tcAliasMap
          case noKeyWitness am ktE of
            Nothing           -> pure ()
            Just (TParam p _) -> tcConstraintMissing func ktE p TCKey
            Just _            ->
              tcErrorK "map-key-undefined" $ "map operation '" <> func <> "' requires int or string keys "
                                <> "(got map[" <> typeLabel ktE <> ",...]); "
                                <> "other key sorts are deferred (Lever A §3)"
          pure (ktE, vt)
        TVar _ -> pure (TVar "?", TVar "?")  -- unresolved map (hole/unknown): lenient
        other  -> do
          tcError $ "function '" <> func <> "' expects map[k,v] as argument 1, got "
                    <> typeLabel other
          pure (TVar "?", TVar "?")
    mapArgAndKey = do
      (kt, vt) <- mapArg
      kArgTy <- argAt 1
      case kt of
        TInt -> do
          kOk <- compatibleExpanded kArgTy TInt
          unless kOk $
            tcError $ "map operation '" <> func <> "' requires an int key for this map, got "
                      <> typeLabel kArgTy
        TString -> do
          kOk <- compatibleExpanded kArgTy TString
          unless kOk $
            tcError $ "map operation '" <> func <> "' requires a string key for this map, got "
                      <> typeLabel kArgTy
        -- GENERICS-1: a map keyed by a rigid parameter takes a key of exactly
        -- that parameter (the class test already ran on the map, above).
        TParam p _ -> do
          kOk <- compatibleExpanded kArgTy kt
          unless kOk $
            tcError $ "map operation '" <> func <> "' requires a key of type " <> p
                      <> " for this map, got " <> typeLabel kArgTy
        -- unresolved map/key sort: the key argument itself must land in the class
        _ -> do
          kInt <- compatibleExpanded kArgTy TInt
          kStr <- compatibleExpanded kArgTy TString
          unless (kInt || kStr) $
            tcError $ "map operation '" <> func <> "' requires an int or string key, got "
                      <> typeLabel kArgTy
      pure (kt, vt)
    valueArg j vt = do
      t <- argAt j
      case vt of
        TVar _ -> pure t  -- map's value sort unresolved: take the argument's
        _      -> do
          vOk <- compatibleExpanded t vt
          unless vOk $
            tcError $ "function '" <> func <> "' expects a value of type "
                      <> typeLabel vt <> " as argument " <> tshow (j + 1)
                      <> ", got " <> typeLabel t
          pure vt

freshenFnType :: Type -> TC Type
freshenFnType t =
  case Set.toList (freeTVarNames t) of
    []  -> pure t  -- no TVars: nothing to freshen (the common case for user defs)
    vs -> do
      n <- gets tcTVarCounter
      modify $ \s -> s { tcTVarCounter = n + 1 }
      let rename = Map.fromList [ (v, TVar (v <> "$" <> tshow n)) | v <- vs ]
      pure (applySubst rename t)

-- ---------------------------------------------------------------------------
-- GENERICS-1: definition-site rules, instantiation at a call, the site table
-- ---------------------------------------------------------------------------

-- | True when a type mentions a rigid type parameter.
mentionsTParam :: Type -> Bool
mentionsTParam = not . null . typeParamsIn

-- | The rigid type parameters a type mentions, in first-occurrence order.
typeParamsIn :: Type -> [(Name, Maybe TyConstraint)]
typeParamsIn = dedup . go
  where
    go t = case t of
      TParam n c       -> [(n, c)]
      TList a          -> go a
      TMap k v         -> go k ++ go v
      TResult a b      -> go a ++ go b
      TPair a b        -> go a ++ go b
      TFn as r         -> concatMap go as ++ go r
      TPromise a       -> go a
      TDependent _ b _ -> go b
      TSumType cs      -> concat [ go p | (_, Just p) <- cs ]
      _                -> []
    dedup = foldr (\x acc -> x : filter ((/= fst x) . fst) acc) []

-- | True when a type mentions the untyped-parameter wildcard @TCustom "_"@.
mentionsUntyped :: Type -> Bool
mentionsUntyped t = case t of
  TCustom "_"      -> True
  TList a          -> mentionsUntyped a
  TMap k v         -> mentionsUntyped k || mentionsUntyped v
  TResult a b      -> mentionsUntyped a || mentionsUntyped b
  TPair a b        -> mentionsUntyped a || mentionsUntyped b
  TFn as r         -> any mentionsUntyped as || mentionsUntyped r
  TPromise a       -> mentionsUntyped a
  TDependent _ b _ -> mentionsUntyped b
  _                -> False

-- | Replace each rigid parameter named in the map.
substTParams :: Map Name Type -> Type -> Type
substTParams m t = case t of
  TParam n _       -> Map.findWithDefault t n m
  TList a          -> TList (substTParams m a)
  TMap k v         -> TMap (substTParams m k) (substTParams m v)
  TResult a b      -> TResult (substTParams m a) (substTParams m b)
  TPair a b        -> TPair (substTParams m a) (substTParams m b)
  TFn as r         -> TFn (map (substTParams m) as) (substTParams m r)
  TPromise a       -> TPromise (substTParams m a)
  TDependent n b e -> TDependent n (substTParams m b) e
  TSumType cs      -> TSumType [ (c, fmap (substTParams m) p) | (c, p) <- cs ]
  _                -> t

-- | Apply a call's substitution until it settles, so a chain a -> b -> int
-- reads as int. Bounded: the occurs check keeps the map acyclic, and the
-- bound only stops a defect from looping.
zonk :: Map Name Type -> Type -> Type
zonk subst = go (50 :: Int)
  where
    go 0 t = t
    go k t = let t' = applySubst subst t in if t' == t then t else go (k - 1) t'

-- | GENERICS-1, the one point where a rigid parameter becomes a placeholder.
-- Each @TParam n@ of a generic callee becomes a fresh @TVar@, and every other
-- TVar in the type is freshened as 'freshenFnType' freshens it (one counter
-- tick for the whole call). Returns the instantiated type and each type
-- parameter's fresh variable.
--
-- A sibling of 'freshenFnType', not a change to it: 'freshenFnType' runs on
-- every callee, including a parameter whose function type mentions the
-- ENCLOSING definition's parameters (@key: (fn [a] -> k)@), and there they
-- must stay rigid, or @(key 5)@ would check.
instantiateGeneric :: Type -> TC (Type, Map Name Name)
instantiateGeneric t = do
  n <- gets tcTVarCounter
  modify $ \s -> s { tcTVarCounter = n + 1 }
  let sfx v  = v <> "$" <> tshow n
      inst   = Map.fromList [ (p, sfx p) | (p, _) <- typeParamsIn t ]
      rename = Map.fromList [ (v, TVar (sfx v)) | v <- Set.toList (freeTVarNames t) ]
  pure (substTParams (Map.map TVar inst) (applySubst rename t), inst)

-- | GENERICS-1: the definition-site rules, checked before the body.
--
--   * @type-param-shadow@: a parameter named like a primitive or a user type;
--   * @type-param-not-determined@ (rule 1): a parameter that occurs in no
--     value-parameter type, so no call could fix it;
--   * @untyped-param-in-generic@ (rule 5, first half): an untyped parameter,
--     whose wildcard would meet a rigid parameter or a constraint test.
checkTypeParamDecls :: Name -> [(Name, Type)] -> [(Name, Maybe TyConstraint)] -> TC ()
checkTypeParamDecls name params tps = unless (null tps) $ do
  am    <- gets tcAliasMap
  stmts <- gets tcModuleStmts
  let prims     = ["int", "float", string', "bool", "unit"]
      string'   = "string"
      userTypes = Set.fromList ([ n | STypeDef n _ <- stmts ] ++ [ n | SDefInterface n _ _ <- stmts ])
                  `Set.union` Map.keysSet am
      shadows p = p `elem` prims || p `Set.member` userTypes
      occurring = Set.fromList [ p | (_, t) <- params, (p, _) <- typeParamsIn t ]
  forM_ tps $ \(p, _) ->
    if shadows p
      then tcErrorK "type-param-shadow" $
        "def-shell '" <> name <> "': type parameter '" <> p <> "' has the name of "
        <> (if p `elem` prims then "a primitive type" else "a type in scope")
        <> "; rename the parameter"
      else unless (p `Set.member` occurring) $
        tcErrorK "type-param-not-determined" $
          "def-shell '" <> name <> "': type parameter '" <> p <> "' occurs in no parameter"
          <> " type, so no call can fix it (there is no explicit instantiation); use it in"
          <> " a parameter type, or drop it"
  forM_ params $ \(x, t) ->
    when (t == TCustom "_") $
      tcErrorK "untyped-param-in-generic" $
        "def-shell '" <> name <> "' declares :type-params, so every parameter needs a type;"
        <> " '" <> x <> "' has none. Annotate it, for example [" <> x <> ": a]"

-- | GENERICS-1 rule 3: a @for-all@ binder typed with a name that is no type in
-- scope but is a type parameter of a generic definition. A @for-all@ sits
-- outside every type-parameter scope, so the name is unknown there; it is
-- named as the rule it breaks.
checkForAllTypeParams :: [(Name, Type)] -> TC ()
checkForAllTypeParams binds = do
  am    <- gets tcAliasMap
  decls <- gets tcGenericDecls
  stmts <- gets tcModuleStmts
  let paramNames = Set.fromList [ p | tps <- Map.elems decls, (p, _) <- tps ]
      known n    = Map.member n am
                   || n `elem` ([ m | STypeDef m _ <- stmts ] ++ [ m | SDefInterface m _ _ <- stmts ])
      customs t  = case t of
        TCustom n        -> [n]
        TList a          -> customs a
        TMap k v         -> customs k ++ customs v
        TResult a b      -> customs a ++ customs b
        TPair a b        -> customs a ++ customs b
        TFn as r         -> concatMap customs as ++ customs r
        TPromise a       -> customs a
        TDependent _ b _ -> customs b
        _                -> []
  forM_ binds $ \(x, t) ->
    forM_ (nub [ n | n <- customs t, not (known n), n `Set.member` paramNames ]) $ \n ->
      tcErrorK "for-all-type-param" $
        "for-all binder '" <> x <> "' has type '" <> typeLabel t <> "', which names the type"
        <> " parameter '" <> n <> "'; a for-all is outside every type-parameter scope."
        <> " Instantiate at a concrete type, for example [" <> x <> ": int]"

-- | GENERICS-1 rule 2: in each strongly connected component of the call graph,
-- a call from a generic member to a member passes the caller's own type
-- parameters unchanged, so the instantiation set is finite. The component is
-- the plain one ('sccOf' over 'HoleAnalysis.buildCallGraph'), not the trust
-- report's, which subtracts discharged cycles (plan F4).
checkPolymorphicRecursion :: [Statement] -> TC ()
checkPolymorphicRecursion stmts = do
  sites <- gets tcGenericSites
  let generic = Map.fromList [ (n, map fst tps) | SDefShell{defShellName = n, defShellTypeParams = tps} <- stmts
                                                , not (null tps) ]
      comps   = sccOf stmts
      bare ps t = case t of
        TParam q _ -> q `elem` ps
        _          -> False
  unless (Map.null generic) $
    forM_ (Map.toList sites) $ \((caller, callee, _), tys) ->
      case (Map.lookup caller generic, Map.lookup caller comps) of
        (Just ps, Just comp)
          | callee `Set.member` comp
          , not (all (bare ps) tys) ->
              tcErrorK "polymorphic-recursion" $
                "'" <> caller <> "' calls '" <> callee <> "' at ["
                <> T.intercalate ", " (map typeLabel tys) <> "] inside the recursive group {"
                <> T.intercalate ", " (Set.toList comp) <> "}; a call within a recursive group"
                <> " must pass the caller's type parameters unchanged, or specialization"
                <> " would not terminate"
        _ -> pure ()

-- | GENERICS-1: type a call to a generic def-shell (synthesis steps 1 to 6).
--
--   1. Synthesize every argument that is not a lambda and match it one way
--      against the instantiated parameter type ('structuralUnify').
--   2-3. Check each lambda whose parameter types are all known, in argument
--      order, with 'checkLambdaAgainst'; its result type can fix a parameter
--      that occurs only in a function's result (@k@ in @pq-insert@). Repeat
--      until no lambda is ready.
--   4. A lambda never ready is @type-param-not-determined@, at the call.
--   5. Rule 5, second half: @untyped-arg-to-generic@.
--   6. Each declared constraint is tested on its type argument.
--   7. The type arguments are recorded in the site table, an unfixed one as
--      @TVar "?unfixed"@.
--
-- LAMBDA-BYTES-LEN-1: a lambda at a builtin or non-generic call is checked
-- with 'checkLambdaAgainst' too, when its expected parameter types are ready
-- (the 'EApp' argument fold); otherwise it keeps the synthesis path. Verdicts
-- move: an unannotated lambda parameter now has the type the call gives it.
inferGenericApp :: Name -> Type -> [Expr] -> TC Type
inferGenericApp func rawTy args = do
  mDecl <- gets (Map.lookup func . tcGenericDecls)
  let declared = fromMaybe (typeParamsIn rawTy) mDecl
  (instTy, inst) <- instantiateGeneric rawTy
  case (instTy, rawTy) of
    (TFn paramTypes retType, TFn declParams _) -> do
      let nArgs = length args
      when (nArgs /= length paramTypes) $
        tcError $ "function '" <> func <> "' expects " <> tshow (length paramTypes)
                  <> " args, got " <> tshow nArgs
      let triples        = zip3 [0 :: Int ..] (zip paramTypes declParams) args
          isLam (_, _, ELambda _ _) = True
          isLam _                   = False
          (lams, others) = partition isLam triples
          atArg j        = withSegment "args" . withSegment (tshow j)
      -- Step 1: every argument that is not a lambda.
      let instVars = Set.fromList (Map.elems inst)
      amR <- gets tcAliasMap
      (subst1, wildArgs, rawPairs) <- foldM (\(subst, wilds, raws) (j, (expected, declTy), arg) -> atArg j $
        case arg of
          EHole hk -> do
            checkExpr (EHole hk) (zonk subst expected)
            pure (subst, wilds, raws)
          _ -> do
            actual    <- inferExpr arg
            expected' <- expandAlias expected
            actual'   <- expandAlias actual
            let raws' = raws ++ rawAtParam amR expected actual
            -- Rule 5, second half: the wildcard never meets a type parameter.
            if mentionsTParam declTy && mentionsUntyped actual'
              then do
                tcErrorK "untyped-arg-to-generic" $
                  "argument " <> tshow (j + 1) <> " of the generic '" <> func
                  <> "' has no type (it comes from an untyped parameter or binding),"
                  <> " so it cannot instantiate a type parameter; annotate where it is bound"
                pure (subst, wilds, raws)
              -- GENERICS-1 (soundness): an argument whose type, at a position
              -- that instantiates a type parameter, is the unknown-return
              -- wildcard (an unannotated return, a named hole). Its real type
              -- is not known, so it cannot instantiate a parameter: taking it
              -- as unfixed would specialize at int whatever the value is.
              else if wildcardAtParam instVars (stripDep expected') (stripDep actual')
                then do
                  untypedArgUnknown func (j + 1)
                  pure (subst, j : wilds, raws)
                else do
                  s' <- structuralUnify func subst (stripDep expected') (stripDep actual')
                  pure (s', wilds, raws')
        ) (Map.empty, [], []) others
      -- Steps 2 and 3: lambdas, as they become ready.
      let ready subst (_, (expected, _), ELambda ps _) =
            case zonk subst expected of
              TFn eps _ | length eps == length ps ->
                and [ t /= TCustom "_" || Set.null (freeTVarNames e) | ((_, t), e) <- zip ps eps ]
              _ -> all ((/= TCustom "_") . snd) ps
          ready _ _ = True
          expectedParams subst expected = case zonk subst expected of
            TFn eps _ -> eps
            _         -> []
          loop subst pending = case break (ready subst) pending of
            (_, [])                            -> pure (subst, pending)
            (before, (j, (expected, _), lam) : after) -> do
              subst' <- atArg j $ do
                expected' <- expandAlias (zonk subst expected)
                t <- checkLambdaAgainst (expectedParams subst expected') lam
                structuralUnify func subst (stripDep expected') t
              loop subst' (before ++ after)
      (subst2a, stuck) <- loop subst1 lams
      -- Step 4: a lambda that never became ready.
      forM_ stuck $ \(j, (expected, declTy), lam) -> atArg j $ do
        let eps     = expectedParams subst2a expected
            lamPs   = case lam of { ELambda ps _ -> ps; _ -> [] }
            unknown = [ x | ((x, t), e) <- zip lamPs (map Just eps ++ repeat Nothing)
                          , t == TCustom "_", maybe True (not . Set.null . freeTVarNames) e ]
            argPos  = case declTy of { TFn das _ -> das; _ -> [] }
            unfixed = [ p | (p, _) <- concatMap typeParamsIn argPos
                          , Just v <- [Map.lookup p inst]
                          , not (Set.null (freeTVarNames (zonk subst2a (TVar v)))) ]
        tcErrorK "type-param-not-determined" $
          "in the call to '" <> func <> "', type parameter"
          <> (if null unfixed then "" else " '" <> T.intercalate "', '" (nub unfixed) <> "'")
          <> " is not fixed by the other arguments, and the lambda at argument "
          <> tshow (j + 1) <> " leaves its parameter"
          <> (if null unknown then "" else " '" <> T.intercalate "', '" unknown <> "'")
          <> " unannotated; annotate it, for example (fn ["
          <> (case unknown of { (x : _) -> x; [] -> "x" }) <> ": int] ...)"
        -- The body is still checked, so an error inside it is not hidden.
        void (checkLambdaAgainst eps lam)
      -- Matching reads alias-expanded types, so a parameter bound by an
      -- argument of type PositiveInt (or Task) binds to its expansion. When
      -- every argument at the parameter's positions has the SAME named type
      -- and it expands to the bound type, the parameter is that named type
      -- (proposal, "Refinement aliases as type arguments": a := PositiveInt).
      -- The specialized copy then states the alias's obligations, and a sum
      -- type keeps its name. Arguments that disagree keep the expansion.
      subst2 <- foldM (\sb v -> case nub [ r | (v', r) <- rawPairs, v' == v ] of
                          [r] | r /= zonk sb (TVar v), not (mentionsUntyped r), not (mentionsWildcard r) -> do
                                  rE <- expandAlias r
                                  bE <- expandAlias (zonk sb (TVar v))
                                  pure (if stripDep rE == stripDep bE then Map.insert v r sb else sb)
                          _ -> pure sb)
                 subst2a (Map.elems inst)
      let tyArgOf p = maybe (TVar "?unfixed") (zonk subst2 . TVar) (Map.lookup p inst)
          tyArgs    = [ (p, c, tyArgOf p) | (p, c) <- declared ]
      -- Rule 5, second half, on the type arguments themselves.
      forM_ tyArgs $ \(p, _, t) -> when (mentionsUntyped t) $
        tcErrorK "untyped-arg-to-generic" $
          "the call to the generic '" <> func <> "' instantiates type parameter '" <> p
          <> "' at '" <> typeLabel t <> "', which has no type; annotate the untyped binding"
      -- GENERICS-1 (soundness): a type argument that still mentions the
      -- unknown-return wildcard (reached through a lambda's result, say).
      -- Only an argument already refused above is not reported twice.
      when (null wildArgs) $
        forM_ tyArgs $ \(p, _, t) -> when (mentionsWildcard t) $
          tcErrorK "untyped-arg-to-generic" $
            "the call to the generic '" <> func <> "' instantiates type parameter '" <> p
            <> "' at a type that is not known (it comes from a function with no return"
            <> " annotation, or from a hole); add a return annotation to the function"
            <> " that produces it"
      -- Step 6: the declared constraints.
      forM_ tyArgs $ \(p, mc, t) -> forM_ mc $ \c -> checkTypeArgConstraint func p c t
      -- Step 7: the site table.
      recordGenericSite func args [ unfixedVars t | (_, _, t) <- tyArgs ]
      pure (zonk subst2 retType)
    _ -> do
      -- A registered generic is always a function type; this is a defect.
      tcError $ "internal: generic '" <> func <> "' has non-function type " <> typeLabel rawTy
      pure (TVar "?")
  where
    unfixedVars t = applySubst (Map.fromList [ (v, TVar "?unfixed") | v <- Set.toList (freeTVarNames t) ]) t

-- | GENERICS-1: the argument's unexpanded type at each position where the
-- instantiated parameter type is a bare type-parameter variable. A structural
-- parameter type looks through the argument's head aliases and refinements to
-- match; a variable position records the argument's type as written.
rawAtParam :: Map.Map Name Type -> Type -> Type -> [(Name, Type)]
rawAtParam am = go (32 :: Int)
  where
    go 0 _ _ = []
    go k e a = case e of
      TVar v -> [(v, a)]
      _ -> case (e, headOf k a) of
        (TList x, TList y)         -> go (k - 1) x y
        (TMap x y, TMap x' y')     -> go (k - 1) x x' ++ go (k - 1) y y'
        (TResult x y, TResult x' y') -> go (k - 1) x x' ++ go (k - 1) y y'
        (TPair x y, TPair x' y')   -> go (k - 1) x x' ++ go (k - 1) y y'
        (TPromise x, TPromise y)   -> go (k - 1) x y
        (TFn xs r, TFn ys r')
          | length xs == length ys -> concat (zipWith (go (k - 1)) xs ys) ++ go (k - 1) r r'
        _                          -> []
    headOf 0 t = t
    headOf k t = case t of
      TCustom n | Just b <- Map.lookup n am -> headOf (k - 1) b
      TDependent _ b _                      -> headOf (k - 1) b
      _                                     -> t

-- | GENERICS-1 (soundness): the @?@-wildcard of an unannotated return or a
-- named hole (@TVar "?"@, @"?$n"@, @"?name"@ and their freshenings). Not the
-- site table's own @"?unfixed"@ marker, and not a builtin's placeholder
-- (@"a$n"@), which is an unconstrained type, not an unknown one.
isUnknownWildcard :: Type -> Bool
isUnknownWildcard (TVar n) = "?" `T.isPrefixOf` n && n /= "?unfixed"
isUnknownWildcard _        = False

-- | True when a type mentions the unknown-return wildcard ('isUnknownWildcard').
mentionsWildcard :: Type -> Bool
mentionsWildcard t = case t of
  TVar _           -> isUnknownWildcard t
  TList a          -> mentionsWildcard a
  TMap k v         -> mentionsWildcard k || mentionsWildcard v
  TResult a b      -> mentionsWildcard a || mentionsWildcard b
  TPair a b        -> mentionsWildcard a || mentionsWildcard b
  TFn as r         -> any mentionsWildcard as || mentionsWildcard r
  TPromise a       -> mentionsWildcard a
  TDependent _ b _ -> mentionsWildcard b
  _                -> False

-- | GENERICS-1 (soundness): does the actual argument type carry the unknown
-- wildcard at a position where the instantiated parameter type mentions one
-- of the call's type-parameter variables? The walk is structural on both
-- sides, so a wildcard elsewhere in the argument (a function result the
-- parameter fixes to a concrete type, say) is not refused.
wildcardAtParam :: Set.Set Name -> Type -> Type -> Bool
wildcardAtParam vs expected actual
  | isUnknownWildcard actual = touches expected
  | otherwise = case (expected, actual) of
      (TList a, TList b)         -> wildcardAtParam vs a b
      (TMap k v, TMap k' v')     -> wildcardAtParam vs k k' || wildcardAtParam vs v v'
      (TResult a b, TResult c d) -> wildcardAtParam vs a c || wildcardAtParam vs b d
      (TPair a b, TPair c d)     -> wildcardAtParam vs a c || wildcardAtParam vs b d
      (TPromise a, TPromise b)   -> wildcardAtParam vs a b
      (TFn as r, TFn bs r')
        | length as == length bs -> or (zipWith (wildcardAtParam vs) as bs) || wildcardAtParam vs r r'
      _                          -> False
  where
    touches t = not (Set.null (Set.intersection vs (freeTVarNames t)))

-- | GENERICS-1 (soundness): the refusal of an argument whose type is the
-- unknown-return wildcard. Same kind as rule 5's argument half.
untypedArgUnknown :: Name -> Int -> TC ()
untypedArgUnknown func j =
  tcErrorK "untyped-arg-to-generic" $
    "argument " <> tshow j <> " of the generic '" <> func <> "' has a type that is not"
    <> " known (it comes from a function with no return annotation, or from a hole),"
    <> " so it cannot instantiate a type parameter; add a return annotation to the"
    <> " function that produces it"

-- | GENERICS-1 (synthesis step 3): check a lambda against the parameter types
-- a generic call expects. An unannotated parameter takes the expected type; an
-- annotated one must agree with an expected type that is already known; the
-- body is inferred under those bindings. Returns the lambda's function type,
-- which the caller matches against the expected type to fix the result.
-- Runs at generic calls and (LAMBDA-BYTES-LEN-1) at every builtin or
-- non-generic call whose expected parameter types are ready; any other lambda
-- keeps 'inferExpr' synthesis.
checkLambdaAgainst :: [Type] -> Expr -> TC Type
checkLambdaAgainst eps (ELambda ps body) = do
  ps' <- forM (zip ps (map Just eps ++ repeat Nothing)) $ \((x, t), me) ->
    case (t, me) of
      (TCustom "_", Just e) -> pure (x, e)
      (_, Just e) | Set.null (freeTVarNames e) -> do
        ok <- compatibleExpanded e t
        unless ok $ tcTypeMismatch ("lambda parameter " <> x) e t
        pure (x, t)
      _ -> pure (x, t)
  bodyTy <- withTaggedEnv SrcParam ps' (inferExpr body)
  pure (TFn (map snd ps') bodyTy)
checkLambdaAgainst _ e = inferExpr e

-- | GENERICS-1 (synthesis step 6): a declared constraint on one type argument.
-- A concrete type uses the existing walks, and the message names the
-- instantiation; a rigid parameter of the enclosing definition satisfies it
-- when its own constraint entails it ('constraint-missing' otherwise). An
-- unfixed type passes (AMBIG-TVAR-1): every walk accepts a 'TVar'.
checkTypeArgConstraint :: Name -> Name -> TyConstraint -> Type -> TC ()
checkTypeArgConstraint func p c t = do
  am <- gets tcAliasMap
  t' <- expandAlias t
  let inst = "'" <> func <> "' instantiates (" <> p <> " " <> tyConstraintLabel c
             <> ") at '" <> typeLabel t <> "'"
      refuse kind why = tcErrorK kind (inst <> why)
      contains w = if w == t' || w == t then "" else ": it contains '" <> typeLabel w <> "'"
  case c of
    TCEq
      | mentionsJson am t' ->
          refuse "equality-undefined" (", which has no equality: equality on a sealed JSON value is denied")
      | otherwise -> case noEqWitness am t' of
          Nothing           -> pure ()
          Just (TParam q _) -> tcConstraintMissing func t q TCEq
          Just w            -> refuse "equality-undefined" (", which has no equality" <> contains w
                                 <> "; functions, Command and Promise values have no equality")
    TCOrd -> case noOrdWitness am t' of
      Nothing           -> pure ()
      Just (TParam q _) -> tcConstraintMissing func t q TCOrd
      Just w            -> refuse "order-undefined" (", which is not ordered" <> contains w
                             <> ". Only int, string, bool and pairs of them are ordered")
    TCKey -> case noKeyWitness am t' of
      Nothing           -> pure ()
      Just (TParam q _) -> tcConstraintMissing func t q TCKey
      Just w            -> refuse "map-key-undefined" (", which is not a map key" <> contains w
                             <> ". Map keys are int or string")

-- | GENERICS-1: record one generic call in the site table. The key is the
-- enclosing component, the callee and the argument text ('SiteKey'). Two
-- calls with the same text in one component that instantiate differently
-- (only shadowing can do that) are refused, never resolved silently (plan F2).
--
-- GENERIC-COMPARE-1: a @compare@ call is recorded here too, with its operand
-- type as the one "type argument", in every definition (generic or not), so
-- the specialization pass can rewrite it to @compare%int@ / @compare%bool@.
recordGenericSite :: Name -> [Expr] -> [Type] -> TC ()
recordGenericSite func args tys = do
  owner <- siteOwner
  let key = (owner, func, map canonicalExpr args)
  old <- gets (Map.lookup key . tcGenericSites)
  case old of
    Just prev | prev /= tys ->
      tcErrorK "generic-site-ambiguous" $
        "the call (" <> func <> " ...) with the same arguments appears more than once in '"
        <> owner <> "' and instantiates '" <> func <> "' at ["
        <> T.intercalate ", " (map typeLabel prev) <> "] and at ["
        <> T.intercalate ", " (map typeLabel tys) <> "]; a name is shadowed between the two."
        <> " Rename one of the bindings"
    _ -> modify $ \s -> s { tcGenericSites = Map.insert key tys (tcGenericSites s) }

-- | The owner of the sites at this point: the enclosing definition, or the
-- statement's pointer.
siteOwner :: TC Name
siteOwner = do
  mFn <- gets tcCurrentFn
  ptr <- gets tcPointerStack
  pure $ case (mFn, ptr) of
    (Just f, _)                    -> f
    (Nothing, "statements" : i : _) -> "/statements/" <> i
    (Nothing, _)                    -> "/"

-- | Structural unification with substitution tracking.
-- When a TVar in the expected type first encounters a concrete actual type,
-- it's bound in the substitution map. If the same TVar is encountered again
-- with a different concrete type, a type-mismatch error is emitted.
--
-- v0.5 U-Full: TVar-TVar now binds (wildcard closure). Occurs check prevents
-- infinite types. Bound-TVar consistency uses recursive structuralUnify
-- instead of compatibleWith (Language Team Issue 2, 2026-04-21).
--
-- The production call site (EApp, inferExpr) expands aliases before calling,
-- and the structural clauses below rely on that (nominal TCustom comparison,
-- component recursion). ADMIT-SHARED removed one thing from that list: the
-- WILD-ASSUME guard no longer needs it, because 'admits' normalizes its own
-- argument. A direct test that skips expansion gets a live guard and possibly
-- imprecise structural comparison, not a silently dead guard.
structuralUnify :: Name -> Map Name Type -> Type -> Type -> TC (Map Name Type)
structuralUnify func subst expected actual =
  case (expected, actual) of
    -- TVar expected: check or bind in substitution
    (TVar a, _) ->
      case Map.lookup a subst of
        -- v0.5 U2-full (Issue 2): Already bound — recursively unify the bound
        -- type against the actual. This ensures that TVar-TVar bindings are
        -- enforced: if a → TVar "b" and actual = TString, the recursive call
        -- will extend the substitution with b → TString. Using compatibleWith
        -- here would silently wildcard (TVar _ matches anything) and defeat
        -- the substitution mechanism.
        --
        -- SUBSTITUTION CYCLE RISK (Language Team, 2026-04-21): If subst
        -- contains a → TVar "b" AND b → TVar "a", this recursive call will
        -- loop forever (a → b → a → ...). The occurs check (occursIn) does
        -- NOT cover this — it inspects structural occurrence in the Type AST,
        -- not cycles in the substitution map. Currently safe because:
        --   (1) The reflexive guard at L1076 blocks a → TVar "a".
        --   (2) Per-call-site scoping means subst is fresh per EApp, limiting
        --       the window for transitive TVar chains.
        -- If global substitution or cross-EApp constraint sharing is ever
        -- introduced, add a visited-set parameter or path-compression pass.
        Just bound -> structuralUnify func subst bound actual
        Nothing ->
          case actual of
            -- v0.5 U2-full: TVar-TVar wildcard closure.
            -- Bind TVar to TVar so constraints propagate through chains.
            -- Reflexive case (a == b) produces no new information.
            TVar b
              | a == b    -> pure subst  -- reflexive: no new info
              | otherwise -> pure (Map.insert a actual subst)  -- bind TVar to TVar
            -- v0.5 U1-full: Occurs check before binding.
            -- Prevents infinite types like a ~ list[a].
            _      -> if occursIn a actual
                        then do
                          tcError $ "infinite type: " <> a <> " occurs in " <> typeLabel actual
                          pure subst
                        else pure (Map.insert a actual subst)  -- bind

    -- TVar actual: wildcard (can't constrain from the expected-type side).
    -- SAFETY (Language Team review, 2026-04-21): This is correct only because
    -- substitution scope is per-call-site. The substitution map created in
    -- inferExpr (EApp ...) does NOT escape the EApp boundary. If we ever move
    -- to global substitution, this line becomes a soundness hole — actual TVars
    -- from return types would need to participate in the global constraint set.
    -- SAFE-ARG (WILD-ASSUME): the LIVE argument seam. An unannotated callee's
    -- bare wildcard must not satisfy a fact-asserting parameter type; admitting
    -- it lets a bytes[32] reach a bytes[64] param, after which the callee's VC
    -- asserts bytesLen(b) = 64 and discharges index-in-bounds against a false
    -- premise. Measured false SAFE, v0.14.34..v0.14.72
    -- (docs/design/finding-arg-position-false-safe.md).
    --
    -- FACT-AG-LEN Stage 3: the length is earned (bytesLenParamPre /
    -- bytesLenRetPost) at a call-site or body-VC obligation, and there the same
    -- hop is refuted downstream. A call in a lambda body earns NO length
    -- obligation (LAMBDA-BYTES-LEN-1), so for such a call this seam, the
    -- @TCustom "_"@ seam below ('untypedRejects') and lambda checking at the
    -- call are what enforce the length. A type error here also names the
    -- remedy (annotate the callee's return); hence 'wildAssumeRejects' rather
    -- than 'admits'. The map arm is a soundness gate. Since LAMBDA-BYTES-LEN-1
    -- step 3, the edge into a bytes[n] callee from a lambda body is also
    -- disclosed as @call-pre unchecked@, so the type checker is no longer the
    -- only guard.
    (_, TVar _) | isBareWildcard actual -> do
      -- ADMIT-SHARED: 'wildAssumeRejects' is total on unnormalized input, so this
      -- seam no longer depends on the EApp/EOp call sites having stripped and
      -- expanded 'expected' first. They still do, and label and noun therefore
      -- still read off the same type here, but the guard would fire either way.
      am <- gets tcAliasMap
      when (wildAssumeRejects am expected) $ tcWildAssumeError func expected expected
      pure subst

    (_, TVar _) -> pure subst

    -- Structural recursion for compound types
    (TList a, TList b) -> structuralUnify func subst a b

    (TResult a b, TResult c d) -> do
      s1 <- structuralUnify func subst a c
      structuralUnify func s1 b d

    (TPair a b, TPair c d) -> do
      s1 <- structuralUnify func subst a c
      structuralUnify func s1 b d

    (TPromise a, TPromise b) -> structuralUnify func subst a b

    (TMap k1 v1, TMap k2 v2) -> do
      s1 <- structuralUnify func subst k1 k2
      structuralUnify func s1 v1 v2

    -- LAMBDA-BYTES-LEN-1 step 4: no parameter-slot exemption here. A lambda
    -- parameter its body does not use is already synthesized as an
    -- unconstrained TVar ('inferExpr' ELambda), which passes the TVar arm; a
    -- used one stays @TCustom "_"@ and keeps the step 2 guard, because its body
    -- was typed with the parameter as @_@ and is never re-checked against the
    -- supplied type (a bytes[16] used as a list would compile to [Word8]).
    (TFn as r, TFn bs s) ->
      if length as == length bs then do
        s1 <- foldM (\st (a, b) -> structuralUnify func st a b) subst (zip as bs)
        structuralUnify func s1 r s
      else do
        tcTypeMismatch func expected actual
        pure subst

    -- TDependent: strip and compare base type
    (TDependent _ a _, b) -> structuralUnify func subst a b
    (a, TDependent _ b _) -> structuralUnify func subst a b

    -- TCustom wildcard. LAMBDA-BYTES-LEN-1: an untyped value (an unannotated
    -- parameter) does not satisfy a bytes[n] or map[k,bool] type; the expected
    -- side stays unguarded, as at the TVar seam.
    (TCustom "_", _) -> pure subst
    (_, TCustom "_") -> do
      am <- gets tcAliasMap
      when (untypedRejects am expected) $ tcUntypedParamError func expected expected
      pure subst

    -- GENERICS-1: a rigid type parameter unifies only with itself. An
    -- expected 'TVar' still binds to it (first arm), which is how a generic
    -- call made inside a generic body instantiates at the caller's parameter.
    (TParam a _, TParam b _)
      | a == b    -> pure subst
    (TParam _ _, _) -> tcTypeMismatch func expected actual >> pure subst
    (_, TParam _ _) -> tcTypeMismatch func expected actual >> pure subst

    -- Fallback: structural equality via compatibleWith
    _ -> do
      am <- gets tcAliasMap
      if compatibleWith am expected actual
        then pure subst
        else do
          tcTypeMismatch func expected actual
          pure subst

-- | Zip three lists (truncating to shortest).
zip3' :: [a] -> [b] -> [c] -> [(a, b, c)]
zip3' (a:as) (b:bs) (c:cs) = (a, b, c) : zip3' as bs cs
zip3' _ _ _ = []

-- ---------------------------------------------------------------------------
-- Utilities
-- ---------------------------------------------------------------------------

-- | Infer type of a literal.
inferLiteral :: Literal -> Type
inferLiteral (LitInt _)    = TInt
inferLiteral (LitFloat _)  = TFloat
inferLiteral (LitString _) = TString
inferLiteral (LitBool _)   = TBool
inferLiteral LitUnit       = TUnit

-- | Check if two types are compatible (structural equality, with TVar wildcard).
-- TDependent is checked by its base type only (constraint not evaluated).
--
-- ADMIT-SHARED: the 'AliasMap' parameter exists so the WILD-ASSUME clause below
-- lives INSIDE this predicate rather than at its callers. Hoisting the guard
-- into 'unify' would have avoided threading, and would have put the guard back
-- on a call-site-dependent footing — which is the failure mode ADMIT-SHARED
-- exists to remove. Every caller of 'compatibleWith' inherits the guard whether
-- or not it remembered to.
compatibleWith :: AliasMap -> Type -> Type -> Bool
compatibleWith _  (TVar _) _         = True  -- type variable matches anything
-- SAFE-ARG (WILD-ASSUME): the return / checkExpr seam, reached via 'unify'.
-- ACTUAL side only: a bare wildcard in EXPECTED position is the absence of a
-- declaration, so there is no asserted fact to falsify and rejecting it would
-- buy no soundness (finding Rev 1, "Direction: guard the actual side only").
-- FACT-AG-LEN Stage 3: 'wildAssumeRejects', not 'admits' — see the sibling seam
-- in 'structuralUnify' for why the bytes arm outlived its soundness role.
compatibleWith am t a@(TVar _)
  | isBareWildcard a, wildAssumeRejects am t = False
compatibleWith _  _ (TVar _)         = True
compatibleWith _  (TCustom "_") _    = True  -- untyped param wildcard
-- LAMBDA-BYTES-LEN-1: the return / checkExpr seam for an untyped value. Actual
-- side only, as for the TVar seam above.
compatibleWith am t (TCustom "_")
  | untypedRejects am t = False
compatibleWith _  _ (TCustom "_")    = True
compatibleWith _  (TCustom a) (TCustom b) = a == b
compatibleWith am (TDependent _ a _) b   = compatibleWith am a b
compatibleWith am a (TDependent _ b _)   = compatibleWith am a b
-- GENERICS-1: a rigid type parameter is compatible only with itself. The
-- 'TVar' and @TCustom "_"@ wildcards above still match it, as they match
-- every type; rule 5 keeps the untyped wildcard out of generic definitions.
compatibleWith _  (TParam a _) (TParam b _) = a == b
compatibleWith _  (TParam _ _) _         = False
compatibleWith _  _ (TParam _ _)         = False
compatibleWith am (TList a) (TList b)  = compatibleWith am a b
compatibleWith am (TMap k1 v1) (TMap k2 v2) = compatibleWith am k1 k2 && compatibleWith am v1 v2
compatibleWith am (TResult a b) (TResult c d) = compatibleWith am a c && compatibleWith am b d
-- PR 1: TPair structural equality (both components must match)
compatibleWith am (TPair a b) (TPair c d) = compatibleWith am a c && compatibleWith am b d
compatibleWith am (TPromise a) (TPromise b) = compatibleWith am a b
-- LAMBDA-BYTES-LEN-1 step 4: no parameter-slot exemption (see the
-- structuralUnify TFn arm); an unused lambda parameter arrives as a TVar.
compatibleWith am (TFn as r) (TFn bs s) =
  length as == length bs && all (uncurry (compatibleWith am)) (zip as bs) && compatibleWith am r s
compatibleWith _  (TBytes m) (TBytes n) = m == n
-- TSumType: compatible with itself and with TCustom of the same registered name
-- TSumType: structural constructor equality (v0.4 U7-lite)
-- Before U-lite: any sum ≡ any sum (unsound). Now requires matching constructors.
compatibleWith _  (TSumType a) (TSumType b) = map fst a == map fst b
compatibleWith _  a b = a == b

-- | TC-level compatibility check that expands aliases before comparison.
-- Use at call sites that receive types from inference (which may
-- contain unresolved TCustom aliases from the environment).
compatibleExpanded :: Type -> Type -> TC Bool
compatibleExpanded a b = do
  a' <- expandAlias a
  b' <- expandAlias b
  am <- gets tcAliasMap
  pure (compatibleWith am a' b')

-- | Unify two types, emitting an error if they are incompatible.
-- | Fully expand type aliases: traverses composite type structure and
-- chases alias chains transitively.  Cycle guard (per-traversal Set)
-- prevents divergence on (type A B) (type B A).
--
-- NOTE: TDependent recurses into the base type only. The predicate is
-- an Expr, not a Type; alias expansion inside contract predicates is
-- owned by Contracts.hs / FixpointEmit.hs. Do not "fix" this asymmetry
-- without coordinating with those modules.
expandAlias :: Type -> TC Type
expandAlias t0 = go Set.empty t0
  where
    go :: Set.Set Name -> Type -> TC Type
    go seen t = case t of
      TCustom n
        | n `Set.member` seen -> pure (TCustom n)   -- alias cycle: stop
        | otherwise -> do
            am <- gets tcAliasMap
            case Map.lookup n am of
              Nothing   -> pure (TCustom n)
              Just body -> go (Set.insert n seen) body
      TList a            -> TList    <$> go seen a
      TMap k v           -> TMap     <$> go seen k <*> go seen v
      TResult a b        -> TResult  <$> go seen a <*> go seen b
      TPair a b          -> TPair    <$> go seen a <*> go seen b
      TPromise a         -> TPromise <$> go seen a
      TFn args ret       -> TFn      <$> traverse (go seen) args <*> go seen ret
      TSumType ctors     -> TSumType <$> traverse
                              (\(c, mp) -> (\mp' -> (c, mp')) <$> traverse (go seen) mp)
                              ctors
      TDependent n b c   -> (\b' -> TDependent n b' c) <$> go seen b
      _                  -> pure t   -- TInt/TFloat/TString/TBool/TUnit/TBytes/TVar/TDelegationError

-- | ALIAS-FN-APPLY-1: follow the alias chain at the HEAD of a callee's type,
-- looking through TDependent, and keep the result only when it is a function
-- type. Anything else (a sum type, a refinement of a base type, an unknown
-- name) returns the input unchanged, so the not-a-function arms of
-- 'inferExpr (EApp ...)' keep their messages. Head-only: the function's own
-- parameter and return types keep their alias names for later diagnostics.
expandFnHead :: Type -> TC Type
expandFnHead t0 = go Set.empty t0
  where
    go :: Set.Set Name -> Type -> TC Type
    go seen t = case stripDep t of
      fn@(TFn _ _) -> pure fn
      TCustom n
        | n `Set.member` seen -> pure t0   -- alias cycle: stop
        | otherwise -> do
            am <- gets tcAliasMap
            case Map.lookup n am of
              Nothing   -> pure t0
              Just body -> go (Set.insert n seen) body
      _ -> pure t0

unify :: Name -> Type -> Type -> TC ()
unify ctx expected actual = do
  expected' <- expandAlias expected
  actual'   <- expandAlias actual
  am        <- gets tcAliasMap
  unless (compatibleWith am expected' actual') $
    -- SAFE-ARG: route the WILD-ASSUME rejection to its own diagnostic. Without
    -- this the message reads "got ?$0", leaking 'freshenFnType''s internal
    -- alpha-renaming counter into agent-facing output and naming no remedy.
    -- This is a diagnostic ROUTER, not a third guard: it must test exactly what
    -- the 'compatibleWith' clause above rejected on, or a rejected program gets
    -- the generic mismatch message. Hence 'wildAssumeRejects', in step with that
    -- clause (FACT-AG-LEN Stage 3). LAMBDA-BYTES-LEN-1 step 4: likewise the
    -- untyped-value clause, which rejects on 'untypedRejects'.
    if isBareWildcard actual' && wildAssumeRejects am expected'
      -- Label from the original (alias name preserved, Fix 1b); noun from the
      -- expanded form the guard above actually tested (WR-01).
      then tcWildAssumeError ctx expected expected'
      else if actual' == TCustom "_" && untypedRejects am expected'
      then tcUntypedParamError ctx expected expected'
      -- Report originals to preserve alias names in diagnostics (Fix 1b).
      else tcTypeMismatch ctx expected actual

-- | zipWithM_ with indices.
zipWithM_ :: Monad m => (a -> b -> m c) -> [a] -> [b] -> m ()
zipWithM_ f xs ys = sequence_ (zipWith f xs ys)

tshow :: Show a => a -> Text
tshow = T.pack . show

-- ---------------------------------------------------------------------------
-- Result Type
-- ---------------------------------------------------------------------------

-- | Extended result that includes the inferred type environment.
data TypeCheckResult = TypeCheckResult
  { tcrReport :: DiagnosticReport
  , tcrEnv    :: TypeEnv   -- ^ Environment after processing (with top-level defs)
  } deriving (Show)

-- ---------------------------------------------------------------------------
-- Sketch Mode (Phase 2c: --sketch)
-- ---------------------------------------------------------------------------

-- | Result of running the type checker in sketch mode.
data SketchResult = SketchResult
  { sketchHoles      :: [SketchHole]           -- ^ holes in source order
  , sketchErrors     :: [Diagnostic]           -- ^ type errors present in partial program
  , sketchInvariants :: [InvariantSuggestion]  -- ^ v0.4: matched invariant suggestions
  } deriving (Show)

-- | Run the type checker in sketch mode.
-- Accepts partial programs with holes everywhere. Returns each named hole's
-- status (Typed / Ambiguous / Unknown) and JSON Pointer, plus any type errors.
-- v0.4: Also matches function signatures against the invariant pattern registry.
runSketch :: GrammarMode -> TypeEnv -> [Statement] -> [InvariantPattern] -> SketchResult
runSketch gm env stmts patterns =
  let action          = checkStatements stmts
      (_, finalState) = runTCSketch gm env action
      invariants = concatMap (matchStmt (tcEnv finalState)) stmts
  in SketchResult
       { sketchHoles      = reverse (tcHoles finalState)
       , sketchErrors     = tcErrors finalState
       , sketchInvariants = invariants
       }
  where
    matchStmt _ (SDefLogic name params mRetType _ _) =
      let paramTypes = map snd params
          retType    = fromMaybe (TCustom "_") mRetType
          fnType     = TFn paramTypes retType
      in matchPatterns name fnType patterns
    matchStmt _ (SLetrec name params mRetType _ _ _) =
      let paramTypes = map snd params
          retType    = fromMaybe (TCustom "_") mRetType
          fnType     = TFn paramTypes retType
      in matchPatterns name fnType patterns
    -- v0.12.1: def-invariant matches identically to its prior SDefLogic form.
    matchStmt e (SDefInvariant name params mRetType c b) =
      matchStmt e (SDefLogic name params mRetType c b)
    matchStmt _ _ = []

-- ---------------------------------------------------------------------------
-- AST Helpers
-- ---------------------------------------------------------------------------

-- | Check if an expression contains a free occurrence of the given variable name.
exprContainsVar :: Name -> Expr -> Bool
exprContainsVar v (EVar n)          = n == v
exprContainsVar v (EApp _ args)     = any (exprContainsVar v) args
exprContainsVar v (EPrim _ _ args)      = any (exprContainsVar v) args
exprContainsVar v (EIf c t e)       = exprContainsVar v c || exprContainsVar v t || exprContainsVar v e
exprContainsVar v (ELet binds body) = any (\(_, _, e) -> exprContainsVar v e) binds || exprContainsVar v body
exprContainsVar v (EMatch e cases)  = exprContainsVar v e || any (\(_, b) -> exprContainsVar v b) cases
exprContainsVar v (EPair a b)       = exprContainsVar v a || exprContainsVar v b
exprContainsVar v (ELambda _ body)  = exprContainsVar v body
exprContainsVar v (EAwait e)        = exprContainsVar v e
exprContainsVar v (EDo steps)       = any (\(DoStep _ e _) -> exprContainsVar v e) steps
exprContainsVar _ (ELit _)          = False
exprContainsVar _ (EHole _)         = False

-- SHELL-FALLBACK-SILENT-1 (W-MATCH-WILDCARD-PAYLOAD): a def-shell match arm
-- writes a constructor payload as '_' where binding it by name would let the
-- verifier eliminate the match.
--
-- Three gates, and each one is a measurement rather than a taste.
--
--   * A POST must exist. Without one there is no proof goal to lose: the emitter
--     reports 'FallbackNoPost' and never reaches the body path. Gated, this
--     warning fires on ZERO functions in the tracked tree today; ungated it fires
--     on 83, over 265 arms in 10 files, none of which has a post.
--   * The body must hold NO hole. A scaffold has nothing written to prove, and
--     the emitter reports 'FallbackHole' for it, so warning here would disagree
--     with the verifier about the same function.
--   * The arm set must be REPAIRABLE ('Syntax.repairableWildcardArms'), decided
--     with the two classifiers the emitter itself refuses bodies with, so the
--     sentence "bind the payload by name" is true when we print it.
--
-- A def never gets here: 'checkStatement' for SDef refuses a wildcard payload as
-- the hard error 'mkCoreGrammarViolation'. A def-shell said nothing at all, which
-- is the asymmetry this closes. Severity is a warning, never an error: an error
-- would refuse programs LLMLL.md §4.1 admits.
--
-- KNOWN FALSE NEGATIVE, and it is deliberate. A def-shell whose proof goal comes
-- from a refinement-aliased RETURN rather than a written post (DEF-RET folds it
-- in at emission, via 'augmentContractPost') has 'contractPost' = Nothing here,
-- so this warning stays quiet on it. The disclosure is not lost: the emitter's
-- W-BODY-FALLBACK still fires on that function, because the folded post makes it
-- reach the body path. Closing it here would need the alias map at check time,
-- which buys one warning site for a coupling this gate does not otherwise need.
warnWildcardPayload :: Name -> Contract -> Expr -> TC ()
warnWildcardPayload name contract body =
  unless (isNothing (contractPost contract) || hasHole body) $ do
    let repairable = filter repairableWildcardArms (matchArmSets body)
        ctors      = nub (concatMap wildcardPayloadCtors repairable)
    unless (null ctors) $
      modify $ \s -> s
        { tcErrors = tcErrors s ++ [mkMatchWildcardPayloadWarning name ctors] }

-- CONTRACT-READ-LINT: warn on a statically out-of-bounds bytes read in a
-- contract clause (pre/post) — the decidable slice: a literal index against a
-- literal 'bytes[n]' parameter bound, e.g. '(bytes-get b 9)' where 'b : bytes[8]'.
-- Contract reads are total selects (FixpointEmit.exprToPred), so the contract
-- type-checks and can verify, but its generated runtime assertion aborts on every
-- execution. Syntactic (no solver), non-blocking, JSON-visible via diagKind.
-- See docs/design/contract-position-reads-disposition.md (disposition (c)).
lintContractReads :: Name -> [(Name, Type)] -> Contract -> TC ()
lintContractReads fnName params contract =
    mapM_ lintClause [contractPre contract, contractPost contract]
  where
    bytesLens = [ (pn, n) | (pn, TBytes n) <- params ]
    lintClause Nothing  = pure ()
    lintClause (Just e) = mapM_ emitOOB (collectBytesGets e)
    emitOOB :: (Name, Integer) -> TC ()
    emitOOB (bvar, idx) =
      case lookup bvar bytesLens of
        Just n | idx < 0 || idx >= fromIntegral n ->
          modify $ \s -> s { tcErrors = tcErrors s ++
            [mkContractReadOOBWarning fnName bvar (tshow idx) (tshow n)] }
        _ -> pure ()

-- Collect '(bytes-get <var> <literal-int>)' reads anywhere in an expression —
-- the decidable literal-index slice. A non-literal index is skipped (the
-- recursive descent into args finds no match).
collectBytesGets :: Expr -> [(Name, Integer)]
collectBytesGets (EApp "bytes-get" [EVar b, ELit (LitInt i)]) = [(b, i)]
collectBytesGets (EApp _ args)     = concatMap collectBytesGets args
collectBytesGets (EPrim _ _ args)      = concatMap collectBytesGets args
collectBytesGets (EIf c t e)       = collectBytesGets c ++ collectBytesGets t ++ collectBytesGets e
collectBytesGets (ELet binds body) = concatMap (\(_, _, e) -> collectBytesGets e) binds ++ collectBytesGets body
collectBytesGets (EMatch e cases)  = collectBytesGets e ++ concatMap (collectBytesGets . snd) cases
collectBytesGets (EPair a b)       = collectBytesGets a ++ collectBytesGets b
collectBytesGets (ELambda _ body)  = collectBytesGets body
collectBytesGets (EAwait e)        = collectBytesGets e
collectBytesGets (EDo steps)       = concatMap (\(DoStep _ e _) -> collectBytesGets e) steps
collectBytesGets (ELit _)          = []
collectBytesGets (EVar _)          = []
collectBytesGets (EHole _)         = []
