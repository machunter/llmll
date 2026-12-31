-- |
-- Module      : Main
-- Description : CLI entry point for the LLMLL compiler.
--
-- Subcommands:
--   check      — parse + type-check, optional --json output
--   holes      — list and classify all holes, optional --json output
--   test       — run property-based tests (check blocks)
--   build      — emit Haskell; --emit writes JSON-AST; .ast.json input auto-delegates
--   run        — build into temp dir and execute
--   repl       — interactive read-eval-print loop
--   verify     — D4: emit .fq constraints + run liquid-fixpoint (if installed)
--   typecheck  — Phase 2c: parse + type-check; --sketch infers hole types
--   serve      — Phase 2c: HTTP endpoint for agent sketch queries (localhost:7777)
--   checkout   — v0.3: lock a hole for exclusive editing
--   patch      — v0.3: apply RFC 6902 JSON-Patch to a checked-out hole
module Main (main) where

import System.IO (hSetEncoding, hFlush, hPutStrLn, stdout, stderr, utf8)
import Data.Version (showVersion)
import Paths_llmll (version)
import System.Exit (exitFailure, exitSuccess, exitWith, ExitCode(..))
import System.FilePath (takeBaseName, takeFileName, (</>), takeExtension)
import System.Directory (createDirectoryIfMissing, findExecutable, doesFileExist, removeFile, makeAbsolute, listDirectory, doesDirectoryExist)
import System.Environment (lookupEnv)
import Data.Maybe (fromMaybe, isJust, mapMaybe, listToMaybe)
import System.Process (readProcessWithExitCode)
import Control.Exception (IOException)
import Control.Monad (unless, forM_, when, foldM, filterM)
import Numeric (showFFloat)
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import qualified Data.ByteString.Lazy as BL
import qualified Data.ByteString as BS
import Data.Aeson (Value(..), encode, object, toJSON, (.=))
import qualified Data.Aeson.KeyMap as KM
import qualified Data.Aeson.Key as K
import Data.Aeson.Text (encodeToLazyText)
import qualified Data.Aeson as A
import qualified Data.ByteString.Lazy.Char8 as BLC
import qualified Data.Text.Lazy as TL
import Options.Applicative
import qualified Data.Set as Set

import LLMLL.Parser (parseTopLevel)
import LLMLL.ParserJSON (parseJSONAST, parseJSONASTValue)
import LLMLL.AstEmit (emitJsonAST)
import LLMLL.Syntax (Statement(..), Import(..), Span(..), ModuleCache, ModulePath, ModuleEnv(..), typeLabel, Type(..), Contract(..), ProvClause(..), ContractStatus(..), DisplayLevel(..), EvidenceRecord(..), Name, Expr(..), HoleKind(..), GrammarMode(..), EntryMode(..), normalizeDefStmt, Property(..), raiseLowDP, resolveSpecEntropy)
import LLMLL.TypeCheck (typeCheck, typeCheckWithCache, typeCheckStrictWithCache, typeCheckStrictWithCacheAndStatus, typeCheckStrictWithCacheAndStatusRet, typeCheckStrictWithCacheAndStatusRetSites, typeCheckWithCacheRet, typeCheckWithCacheRetSites, emptyEnv, builtinEnv, seedCacheEnv, runSketch, SketchResult(..), HoleStatus(..), SketchHole(..), ScopeBinding(..))
import LLMLL.Module (topoSortedEnvs)
import LLMLL.LoadClosure (loadImportClosure)
import LLMLL.Hub (hubFetchLocal, resolveScaffold)
import LLMLL.HubQuery (queryBySignature, QueryResult(..))
import LLMLL.HoleAnalysis
  ( analyzeHoles, analyzeHolesWithDeps, HoleReport, HoleStatus(..)
  , totalHoles, blockingHoles, holeEntries
  , holeName, holeContext, holeDescription, holeStatus
  , formatHoleReport, formatHoleReportSExp
  , formatHoleReportJson, holeDensityWarnings, leanWorklistSelects)
import LLMLL.Ffi (ffiEntriesOf)
import LLMLL.PBT (runPropertyTestsWithSeed, assembleTestStatements, pbtTrustWritebackWith, PBTResult(..), PBTRun(..), PBTStatus(..))
import LLMLL.Module (mergeCS)
import LLMLL.CodegenHs (generateHaskell, generateHaskellMulti, CodegenResult(..), sanitizePkgName, staleCabalFiles, staleExecutables)
import LLMLL.Diagnostic
  ( DiagnosticReport(..), Diagnostic(..), Severity(..)
  , formatDiagnostic, formatDiagnosticSExp, formatParseDiagSExp, formatDiagnosticJson, writeFileUtf8
  , formatReportJson, megaparsecToDiagnostic, mkSpecWeakness, mkCandidateUnvalidated
  , mkError, mkReuseWarning, decodeSourceUtf8, importNeedsFile)
-- D4: liquid-fixpoint verification backend
import LLMLL.FixpointEmit (emitFixpoint, emitFixpointWith, emitFixpointWithCache, EmitResult(..), FallbackCause(..), renderFallbackCause, EmitOptions(..), defaultEmitOptions, buildAliasMap, augmentContractPost, AliasMap, BuiltinAxiom(..), exactPostsOf)
import LLMLL.DiagnosticFQ (solveFQText, resourceStopText, resourceStopValue, fqPathFor, runDirFor, llmllTempRoot, fqResultToReportWD, FQVerifyResult(..), ConstraintOrigin(..), nonSafeHeadline)
import LLMLL.SolverGuard (SolverLimits(..), defaultSolverLimits, setSolverLimits, getSolverLimits, renderLimits, parseLimits, installSolverSignalHandlers)
-- ABSTRACTION-VERDICT-1: every solver consumer that turns UNSAFE into a claim
import LLMLL.AbstractionVerdict (AbstractionOutcome(..), aoFallbackFns, aoReportCtx, aoCitedResult, postUnassumedConstruct, tabulateGenConstruct)
import LLMLL.ProductRecheck (recheckVerdict, recheckCandidates, counterexampleLine, RecheckAnswer(..))
import LLMLL.Serve (ServeOptions(..), defaultServeOptions, runServe)
import LLMLL.Sketch (encodeSketchResult, inferredTypeLabel)
import LLMLL.InvariantRegistry (defaultPatterns)
import LLMLL.Checkout (checkoutHole, checkoutHoleWithContext, releaseHole, checkoutStatus, CheckoutToken(..), CheckoutContext(..), FuncEntry(..), buildScopeEntries, assembleAssumptions, buildCheckoutFuncs, collectTypeDefinitions, normalizePointer, checkoutHoleMulti, MultiCheckoutResult(..), DivergenceSession(..), DivergenceMember(..), sessionMembers, loadSessions)
import LLMLL.PatchApply (applyPatch, applyPatchWithMode, PatchScopeMode(..), parsePatchRequest, PatchResult(..), VerifyUnavailable(..), PatchRequest(..), PatchOp(..), applyOps, hashFile)
import LLMLL.RefineReuse (ReuseSuggestion(..), reuseRetrieval)
import LLMLL.RespFact (renderExprS)
import LLMLL.DivergenceCheck
  ( Fill(..), FillStatus(..), ClassifiedFill(..), DivergenceContext(..)
  , DivergenceReport(..), buildDivergenceReport, divergenceReportJson )
import LLMLL.Contracts (ContractsMode(..), instrumentClosure, applyContractsMode, buildFuncEnv)
import LLMLL.VerifiedCache (saveVerifiedWithAxioms, loadVerified, verifiedPath, demotePositiveRecords)
import LLMLL.EvidenceKey (evidenceKey, evidenceKeys, moduleKeyEnv)  -- HASH-PRE-ASYM; TRUST-REPORT-GATE-1
-- GENERICS-1 (S5): the verifier reads the specialized program.
import LLMLL.Specialize (specializeWithRet, GenericStats(..), gsDefinitions, gsInstances, unreadGenerics, unverifiedGenerics)
import LLMLL.Replay (parseEventLog, EventLogEntry(..), runReplay, ReplayResult(..), runCapturingExit)
import LLMLL.LeanTranslate (translateObligation, TranslateResult(..))
import LLMLL.MCPClient (MCPResult(..), callLeanstral, proveWithLeanstral, sanitizeProof, defaultMCPConfig, MCPConfig(..))
import LLMLL.ProofCache (loadProofCache, saveProofCache, lookupProof, insertProof, ProofEntry(..), computeObligationHash, upgradeLeanstralPosts, liveObligationHashes)
import LLMLL.ProgramGraph (qualifiedCallGraph, undischargedCycleMembers, cachedDischargedFns, withImportDischarge, importUnprovedFns, importProvedFns, allUncheckedCallPres, callerClosure)
import LLMLL.TrustReport (markExactPosts, downgradeStaleVerifiedSidecarIn, carryForwardTested, markBodyFallback, markBuiltinAxioms, markInheritedAxioms, markGroundFacts, buildTrustReport, buildTrustReportWithCDP, formatTrustReport, formatTrustReportJson, formatTrustReportWith, formatTrustReportJsonWith, TrustReport(..), TrustEntry(..), CallerObligation(..), markRefuted, markMeasureNotDecreasing, markIllDefined, markDescentDischarged, markTerminationAssumed, sidecarDischargedSet, refutedClosure, downgradeContradictedTiers, callerObligationJson, injectOpenedAliases, entryHeadlineLevel, collectDeclaredRequires)
import LLMLL.ProofArtifact
import qualified Crypto.Hash.SHA256 as PASHA
import qualified Data.ByteString as PABS
import Numeric (showHex)
import LLMLL.CDP
  ( CDPResult(..), CDPScope(..), CDPWarning(..)
  , computeCDPFor
  , overAnnotationRatio, overAnnotationThreshold
  , cdpWarningLabel )
import LLMLL.AgentSpec (agentSpecJSON, agentSpecText)
import LLMLL.WeaknessCheck (generateWeaknessCandidates, WeaknessCandidate(..), wcSyntheticName)
import LLMLL.ObligationMining (mineObligations, formatObligations, formatObligationsJson)
import LLMLL.SpecCoverage (runCoverage, runCoverageWithLevels, formatCoverageText, formatCoverageJson, formatCoverageJsonWith)
import LLMLL.ObligationAssembly (assembleReport, holeContractBrief, assembleConsumedGuarantees, trustLabel, recursiveNames, recursiveSCCs, descentDischargedFns, exprToSExpr, importedContractedFns)
import LLMLL.FixpointEmit (cacheAwareAliasMap, cacheAwareContractEnv, KeyEnv, buildKeyEnv)
import LLMLL.FixpointIR (FQFile(..), emitFQFile)
import LLMLL.Feasibility (feasibilityOf, renderWitness, FeasVerdict(..))
import LLMLL.HoleAnalysis (enclosingFunc)
import System.Process (createProcess, proc, std_in, std_out, std_err, StdStream(..), waitForProcess, readCreateProcessWithExitCode, cwd)
import System.IO (hGetLine)
import Data.Time.Clock (getCurrentTime)
import Data.Time.Format.ISO8601 (iso8601Show)
import Data.IORef (newIORef, readIORef, writeIORef, modifyIORef')
import LLMLL.VerifyEnvelope (VerifyEnvelope(..), renderEnvelope)

import qualified Data.Map.Strict as Map

-- ---------------------------------------------------------------------------
-- CLI Argument Parsing
-- ---------------------------------------------------------------------------

data Command
  = CmdCheck    FilePath Bool                                -- file, --strict
  | CmdHoles    FilePath Bool (Maybe FilePath)  -- file, --deps, --deps-out
  | CmdTest     FilePath Bool (Maybe Int)                   -- file, --emit-only, PBT-GEN-NEG-1 --seed
  | CmdBuild    FilePath (Maybe FilePath) Bool Bool Bool ContractsMode  -- file, outdir, --wasm, --emit-json-ast, --emit-only, --contracts
  | CmdBuildFromJson FilePath (Maybe FilePath) Bool ContractsMode  -- file, outdir, --emit-only, contracts mode
  | CmdRun      FilePath [String]                           -- file, extra args
  | CmdRepl
  | CmdHub      FilePath                                    -- Phase 2a: hub fetch --from-file <tarball>
  | CmdHubScaffold T.Text (Maybe FilePath)                  -- v0.3: hub scaffold <template> [--output DIR]
  | CmdHubQuery T.Text                                      -- v0.6.1: hub query --signature <sig>
  | CmdVerify   FilePath (Maybe FilePath) LeanstralOpts Bool Bool Bool Bool Bool Bool Bool Bool (Maybe FilePath) Bool -- D4: file, .fq output, leanstral, --trust-report, --weakness-check, --obligations, --spec-coverage, --strict-verified-core, --obligation-report, --cdp, --strict-verify, --proof-artifact (PROOF-ARTIFACT), --determinacy (IMAGE-LIB-1)
  | CmdReplayArtifact FilePath  -- PROOF-ARTIFACT: re-derive + check a recorded artifact (fail-closed)
  | CmdTrustReport FilePath     -- TRUST-REPORT-GATE-1: solver-less trust report from the saved sidecar
  | CmdSpecCoverage FilePath    -- TRUST-REPORT-GATE-1: solver-less spec coverage from the saved sidecar
  | CmdTypecheck FilePath Bool                              -- Phase 2c: file, --sketch
  | CmdServe    ServeOptions                                -- D5: HTTP serve on localhost:7777
  | CmdCheckout       FilePath String                       -- v0.3: checkout <file.ast.json> <pointer>
  | CmdCheckoutMulti  FilePath String Int                   -- R5: checkout --multi N <file> <pointer> (divergence session)
  | CmdCheckoutRelease FilePath String                      -- v0.3: checkout --release <file> <token>
  | CmdCheckoutStatus  FilePath String                      -- v0.3: checkout --status <file> <token>
  | CmdDivergeReport  FilePath String                       -- R5: diverge-report <file> <session-id>
  | CmdPatch    FilePath FilePath Bool                       -- v0.3: patch <source.ast.json> <patch-request.json>; PATCH-PROOF-1 --require-proof
  | CmdRefine   FilePath FilePath                            -- cascading: refine <source.ast.json> <refine-request.json>
  | CmdReplay   FilePath FilePath                            -- v0.3.1: replay <source.llmll> <event-log.jsonl>
  | CmdSpec     Bool                                         -- v0.3.4: spec [--json]
  | CmdVersion                                               -- v0.11: version
  deriving (Show)

-- | Leanstral options for the verify command.
--   v0.3.1: --leanstral-mock / --leanstral-cmd (legacy MCP mock).
--   Leanstral demo (Layer-3): --leanstral (direct chat-completions + kernel check),
--   --leanstral-model, --leanstral-lean-project. The API key is read from the
--   environment (LLMLL_LEANSTRAL_API_KEY), never a flag.
data LeanstralOpts = LeanstralOpts
  { lsMock        :: Bool           -- ^ --leanstral-mock: use mock prover
  , lsCmd         :: Maybe FilePath -- ^ --leanstral-cmd: path to lean-lsp-mcp
  , lsTimeout     :: Int            -- ^ --leanstral-timeout: seconds (default 30)
  , lsLeanstral   :: Bool           -- ^ --leanstral: direct Leanstral chat-completions + kernel check
  , lsModel       :: T.Text         -- ^ --leanstral-model (default labs-leanstral-1-5)
  , lsLeanProject :: Maybe FilePath -- ^ --leanstral-lean-project: Lean 4 + Mathlib project for checking
  } deriving (Show)

data Options = Options
  { optCommand     :: Command
  , optJson        :: Bool
  , optGrammarMode :: GrammarMode
  , optSolverLimits :: SolverLimits   -- ^ VERIFY-BUDGET-1: --solver-mem-mb, --time-limit
  } deriving (Show)

optionsParser :: ParserInfo Options
optionsParser = info (helper <*> versionFlag <*> opts) $
  fullDesc
  <> progDesc ("LLMLL — Large Language Model Logical Language Compiler (v" ++ showVersion version ++ ")")
  <> header "llmll — AI-to-AI programming language compiler"
  where
    versionFlag = infoOption ("llmll " ++ showVersion version)
      (long "version" <> help "Print compiler version and exit")
    opts = Options
      <$> commandParser
      <*> switch (long "json" <> help "Output diagnostics as JSON")
      <*> option (eitherReader parseGrammarMode)
            (long "grammar" <> value GrammarCoreInversion <> metavar "MODE"
            <> help "Grammar mode: core-inversion (default) or legacy (backward-compatible grammar)")
      <*> (SolverLimits
            <$> option nonNeg
                  (long "solver-mem-mb" <> value (slMemMb defaultSolverLimits) <> metavar "MB"
                  <> help "Stop the solver (liquid-fixpoint and z3 together) above this much memory; 0 turns the limit off (default 2048)")
            <*> option nonNeg
                  (long "time-limit" <> value (slTimeSecs defaultSolverLimits) <> metavar "SECS"
                  <> help "Stop each solver run after this many seconds; 0 turns the limit off (default 120)"))

    nonNeg = eitherReader $ \s -> case reads s :: [(Int, String)] of
      [(n, "")] | n >= 0 -> Right n
      _                  -> Left ("expected a whole number >= 0, got: " ++ s)

    commandParser = subparser
      ( command "check" (info (helper <*> (CmdCheck <$> fileArg <*> switch (long "strict" <> help "Treat warnings (unbound vars, unknown fns) as hard errors")))
          (progDesc "Parse and type-check a .llmll or .ast.json file"))
      <> command "holes" (info (helper <*> holesCmd)
          (progDesc "List and classify all holes in a .llmll file"))
      <> command "test"  (info (helper <*> testCmd)
          (progDesc "Run property-based tests (check blocks)"))
      <> command "build" (info (helper <*> buildCmd)
          (progDesc "Compile .llmll to Haskell; use --emit to write JSON-AST (.ast.json) instead"))
      <> command "build-json" (info (helper <*> buildJsonCmd)
          (progDesc "Compile a .ast.json file (JSON-AST) — same as build but from JSON input"))
      -- RUN-STDIN-1 (iii): 'noIntersperse' stops option parsing after the first
      -- positional argument, so a flag-shaped pass-through reaches the program
      -- instead of being rejected by our own parser. Without it, 'llmll run
      -- prog.llmll --root x' answered "Invalid option `--root'" with the
      -- top-level usage, although the help below advertises a pass-through.
      --
      -- 'noIntersperse' and not 'forwardOptions', which was the other candidate:
      -- forwardOptions would also forward '--help' typed BEFORE the file, so
      -- 'llmll run --help' would stop printing this command's help. Measured on
      -- a standalone probe against optparse-applicative 0.18.1.0: with
      -- noIntersperse, 'run f.llmll -v' parses '-v' as a pass-through and 'run
      -- --help' still prints help.
      <> command "run"   (info (helper <*> runCmd)
          (progDesc "Compile and immediately run an LLMLL program (requires def-main)"
           <> noIntersperse))
      <> command "repl"  (info (helper <*> pure CmdRepl)
          (progDesc "Start an interactive LLMLL REPL"))
      <> command "hub"   (info (helper <*> hubCmd)
          (progDesc "Manage llmll-hub local package cache (fetch, scaffold)"))
      <> command "verify" (info (helper <*> verifyCmd)
          (progDesc "Emit .fq constraints and run liquid-fixpoint (if installed)"))
      -- TRUST-REPORT-GATE-1 (design §3.4): the solver-less renders. Neither runs
      -- the emitter or the solver, and neither name says 'verify'.
      <> command "trust-report" (info (helper <*> (CmdTrustReport <$> fileArg))
          (progDesc "Render the trust report from the saved .verified.json (no solver run; exit 0 when the file type-checks)"))
      <> command "spec-coverage" (info (helper <*> (CmdSpecCoverage <$> fileArg))
          (progDesc "Render specification coverage from the saved .verified.json (no solver run; exit 0 when the file type-checks)"))
      <> command "typecheck" (info (helper <*> typecheckCmd)
          (progDesc "Parse and type-check; with --sketch infer hole types from context"))
      <> command "serve" (info (helper <*> serveCmd)
          (progDesc "Start HTTP server on 127.0.0.1:7777 for AI agent integration"))
      <> command "checkout" (info (helper <*> checkoutCmd)
          (progDesc "Lock a hole for exclusive editing (checkout/release/status; --multi N opens a divergence session)"))
      <> command "diverge-report" (info (helper <*> divergeReportCmd)
          (progDesc "R5: collect a divergence session's fills and emit the divergence_witness record"))
      <> command "patch" (info (helper <*> patchCmd)
          (progDesc "Apply an RFC 6902 JSON-Patch to a checked-out hole"))
      <> command "refine" (info (helper <*> refineCmd)
          (progDesc "Fill a checked-out hole AND spawn new contracted sub-holes it calls (cascading decomposition)"))
      <> command "replay" (info (helper <*> replayCmd)
          (progDesc "Replay an event log against a compiled program"))
      <> command "replay-artifact" (info (helper <*> (CmdReplayArtifact <$> strArgument (metavar "ARTIFACT" <> help "Path to a proof-artifact JSON file")))
          (progDesc "Re-derive and check a recorded verification artifact (fail-closed)"))
      <> command "spec" (info (helper <*> specCmd)
          (progDesc "Emit agent specification from compiler builtins"))
      <> command "version" (info (helper <*> pure CmdVersion)
          (progDesc "Print compiler version and exit"))
      )

    fileArg = strArgument (metavar "FILE" <> help "Path to .llmll or .ast.json source file")

    buildCmd = CmdBuild
      <$> fileArg
      <*> optional (strOption
            (short 'o' <> long "output" <> metavar "DIR"
            <> help "Output directory for generated Haskell package (default: generated/<name>)"))
      <*> switch (long "wasm" <> help "Run wasm-pack after generating (requires wasm-pack in PATH)")
      <*> switch (long "emit" <> help "Emit JSON-AST (.ast.json) instead of compiling to Haskell")
      <*> switch (long "emit-only" <> help "Write Haskell files but skip the internal stack build (avoids Stack lock deadlock)")
      <*> contractsOpt

    contractsOpt = option (eitherReader parseContractsMode)
        (  long "contracts" <> value ContractsFull <> metavar "MODE"
        <> help "Runtime assertion mode: full (default), unproven, none")

    parseContractsMode :: String -> Either String ContractsMode
    parseContractsMode "full"     = Right ContractsFull
    parseContractsMode "unproven" = Right ContractsUnproven
    parseContractsMode "none"     = Right ContractsNone
    parseContractsMode s          = Left $ "unknown --contracts mode: " ++ s ++ " (expected: full, unproven, none)"

    parseGrammarMode :: String -> Either String GrammarMode
    parseGrammarMode "core-inversion"  = Right GrammarCoreInversion
    parseGrammarMode "legacy"          = Right GrammarLegacy
    parseGrammarMode s                 = Left $ "unknown --grammar mode: " ++ s ++ " (expected: core-inversion, legacy)"

    buildJsonCmd = CmdBuildFromJson
      <$> fileArg
      <*> optional (strOption
            (short 'o' <> long "output" <> metavar "DIR"
            <> help "Output directory (default: generated/<name>)"))
      <*> switch (long "emit-only" <> help "Write Haskell files but skip the internal stack build")
      <*> contractsOpt

    testCmd = CmdTest
      <$> fileArg
      <*> switch (long "emit-only" <> help "Generate QuickCheck Haskell but skip running stack test (avoids Stack lock deadlock)")
      <*> optional (option auto (long "seed" <> metavar "N" <> help
            "Draw every property's samples from seed N (default: a per-property seed derived from its body, printed with each counterexample)"))

    runCmd = CmdRun
      <$> fileArg
      <*> many (strArgument (metavar "..." <> help
            "Arguments passed through to the program (everything after FILE, \
            \flags included; use -- before an argument that starts with - and \
            \must not be read as one)"))

    hubCmd = hsubparser
      (  command "fetch" (info (helper <*> hubFetchCmd)
           (progDesc "Install a .tar.gz package into the local hub cache"))
      <> command "scaffold" (info (helper <*> hubScaffoldCmd)
           (progDesc "Copy a scaffold template to the current directory"))
      <> command "query" (info (helper <*> hubQueryCmd)
           (progDesc "Query hub for functions matching a type signature"))
      )

    hubFetchCmd = CmdHub
      <$> strOption
            (long "from-file" <> metavar "TARBALL"
            <> help "Install a .tar.gz package into the local hub cache (~/.llmll/modules/)")

    hubScaffoldCmd = CmdHubScaffold
      <$> (T.pack <$> strArgument (metavar "TEMPLATE" <> help "Template name (e.g. todo-app, rest-api)"))
      <*> optional (strOption
            (short 'o' <> long "output" <> metavar "DIR"
            <> help "Output directory (default: ./<template>/)"))

    hubQueryCmd = CmdHubQuery
      <$> (T.pack <$> strOption
            (long "signature" <> short 's' <> metavar "SIG"
            <> help "Type signature to search for (e.g. 'int -> int -> int')"))

    verifyCmd = CmdVerify
      <$> fileArg
      <*> optional (strOption
            (short 'o' <> long "fq-out" <> metavar "FILE"
            <> help "Write .fq constraint file to FILE (default: <name>.fq in /tmp)"))
      <*> leanstralOpts
      <*> switch (long "trust-report"
            <> help "Run fixpoint, then print the transitive trust summary (render saved evidence without the solver: llmll trust-report)")
      <*> switch (long "weakness-check"
            <> help "After SAFE, check if trivial implementations also satisfy contracts")
      <*> switch (long "obligations"
            <> help "On UNSAFE, suggest postcondition strengthenings on callees")
      <*> switch (long "spec-coverage"
            <> help "Run fixpoint, then print the specification coverage report (without the solver: llmll spec-coverage)")
      <*> switch (long "strict-verified-core"
            <> help "Hard-error if any function falls back from body-faithful verification or carries overflow-tainted verified evidence")
      <*> switch (long "obligation-report"
            <> help "Emit structured obligation report (JSON)")
      <*> switch (long "cdp"
            <> help "Compute contract discriminative power per function; emits discriminative_axis block in --trust-report --json")
      <*> switch (long "strict-verify"
            <> help "Sugar for --trust-report --weakness-check --spec-coverage --cdp — the recommended serious-verify path")
      <*> optional (strOption
            (long "proof-artifact" <> metavar "FILE"
            <> help "Write a unified, replayable verification record to FILE"))
      <*> switch (long "determinacy"
            <> help "With --trust-report: also check whether each verified post is exact (admits one result per input) and report post_exact")

    leanstralOpts = LeanstralOpts
      <$> switch (long "leanstral-mock"
            <> help "Use mock Leanstral prover (returns 'by sorry')")
      <*> optional (strOption
            (long "leanstral-cmd" <> metavar "PATH"
            <> help "Path to lean-lsp-mcp binary"))
      <*> option auto
            (long "leanstral-timeout" <> value 30 <> metavar "SECS"
            <> help "Leanstral timeout in seconds (default: 30)")
      <*> switch (long "leanstral"
            <> help "Discharge nonlinear-fallback obligations via a live Leanstral proof + Lean kernel check (needs LLMLL_LEANSTRAL_API_KEY + --leanstral-lean-project)")
      <*> (T.pack <$> strOption
            (long "leanstral-model" <> value "labs-leanstral-1-5" <> metavar "MODEL"
            <> help "Leanstral model id (default: labs-leanstral-1-5)"))
      <*> optional (strOption
            (long "leanstral-lean-project" <> metavar "DIR"
            <> help "Lean 4 + Mathlib project used to kernel-check generated proofs"))

    typecheckCmd = CmdTypecheck
      <$> fileArg
      <*> switch (long "sketch" <> help "Run bidirectional sketch inference — report inferred hole types")

    serveCmd = CmdServe <$> (ServeOptions
      <$> option auto
            (long "port" <> value 7777 <> metavar "PORT"
             <> help "Port to listen on (default: 7777)")
      <*> strOption
            (long "host" <> value "127.0.0.1" <> metavar "HOST"
             <> help "Host to bind (default: 127.0.0.1; TLS via reverse proxy)")
      <*> optional (strOption
            (long "token" <> metavar "TOKEN"
             <> help "Bearer token (default: auto-generated); use \"\" to disable auth")))

    checkoutCmd = mkCheckout
      <$> strArgument (metavar "FILE" <> help "Path to .ast.json file")
      <*> optional (strOption (long "release" <> metavar "TOKEN" <> help "Release a checkout lock"))
      <*> optional (strOption (long "status" <> metavar "TOKEN" <> help "Query remaining TTL for a token"))
      <*> optional (option auto (long "multi" <> metavar "N" <> help "Open/join an R5 divergence session: N concurrent scratch-isolated tokens on ONE pointer"))
      <*> optional (strArgument (metavar "POINTER" <> help "RFC 6901 pointer to hole (e.g. /statements/2/body)"))

    mkCheckout fp (Just tok) _ _ _        = CmdCheckoutRelease fp tok
    mkCheckout fp _ (Just tok) _ _        = CmdCheckoutStatus fp tok
    mkCheckout fp _ _ (Just n) (Just ptr) = CmdCheckoutMulti fp ptr n
    mkCheckout fp _ _ (Just _) Nothing    = CmdCheckout fp ""  -- --multi without pointer: error in handler
    mkCheckout fp _ _ Nothing (Just ptr)  = CmdCheckout fp ptr
    mkCheckout fp _ _ Nothing Nothing     = CmdCheckout fp ""  -- will error in handler

    divergeReportCmd = CmdDivergeReport
      <$> strArgument (metavar "FILE" <> help "Path to .ast.json file")
      <*> strArgument (metavar "SESSION" <> help "Divergence session id (from checkout --multi)")

    patchCmd = CmdPatch
      <$> strArgument (metavar "FILE" <> help "Path to .ast.json source file")
      <*> strArgument (metavar "PATCH" <> help "Path to patch-request.json")
      <*> switch (long "require-proof"
                  <> help "Refuse a patch whose patched function passes the solver only because its body fell back and its postcondition was assumed (result PatchNotProved; nothing written, lock kept)")

    refineCmd = CmdRefine
      <$> strArgument (metavar "FILE" <> help "Path to .ast.json source file")
      <*> strArgument (metavar "REFINE" <> help "Path to refine-request.json (fill H + spawn contracted sub-holes)")

    replayCmd = CmdReplay
      <$> strArgument (metavar "FILE" <> help "Path to .llmll source file")
      <*> strArgument (metavar "LOG" <> help "Path to .event-log.jsonl file")

    holesCmd = CmdHoles
      <$> fileArg
      <*> switch (long "deps" <> help "Include dependency graph in --json output")
      <*> optional (strOption
            (long "deps-out" <> metavar "FILE"
            <> help "Write dependency graph to FILE (implies --deps)"))

    specCmd = CmdSpec
      <$> switch (long "json" <> help "Output as JSON (default: formatted text for LLM prompts)")


-- ---------------------------------------------------------------------------
-- Main
-- ---------------------------------------------------------------------------

main :: IO ()
main = do
  hSetEncoding stdout utf8
  hSetEncoding stderr utf8
  opts <- execParser optionsParser
  -- VERIFY-BUDGET-1: one set of limits for every solver run of this process,
  -- and no solver outlives an interrupted run.
  setSolverLimits (optSolverLimits opts)
  installSolverSignalHandlers
  let json = optJson opts
      gm   = optGrammarMode opts
  case optCommand opts of
    CmdCheck fp strict            -> doCheck  json gm fp strict
    CmdHoles fp deps mDepsOut     -> doHoles  json gm fp deps mDepsOut
    CmdTest  fp emitOnly mSeed    -> doTest   json gm fp emitOnly mSeed
    CmdBuild fp mOut wasm emitJson emitOnly contracts -> doBuild json gm fp mOut wasm emitJson emitOnly contracts
    CmdBuildFromJson fp mOut emitOnly contracts -> doBuildFromJson json gm fp mOut emitOnly contracts
    CmdRun   fp args              -> doRun    json gm fp args
    CmdRepl                       -> doRepl gm
    CmdHub   tarball              -> doHubFetch json tarball
    CmdHubScaffold tmpl mOut      -> doHubScaffold json gm tmpl mOut
    CmdHubQuery sig               -> doHubQuery json GrammarLegacy sig
    CmdVerify fp mFqOut lsOpts trustRpt weakCheck obligs specCov strictCore obligReport cdpFlag strictVerify mPa determinacy -> doVerify json gm fp mFqOut lsOpts trustRpt weakCheck obligs specCov strictCore obligReport cdpFlag strictVerify mPa determinacy
    CmdReplayArtifact af -> doReplayArtifact json gm af
    CmdTrustReport fp             -> doTrustReport json gm fp
    CmdSpecCoverage fp            -> doSpecCoverage json gm fp
    CmdTypecheck fp sketch        -> doTypecheck json gm fp sketch
    CmdServe serveOpts            -> runServe serveOpts
    CmdCheckout fp ptr            -> doCheckout json gm fp (T.pack ptr)
    CmdCheckoutMulti fp ptr n     -> doCheckoutMulti json gm fp (T.pack ptr) n
    CmdCheckoutRelease fp tok     -> doCheckoutRelease json fp (T.pack tok)
    CmdCheckoutStatus fp tok      -> doCheckoutStatusCmd json fp (T.pack tok)
    CmdDivergeReport fp session   -> doDivergeReport json gm fp (T.pack session)
    CmdPatch fp patchFp reqProof  -> doPatch reqProof json gm fp patchFp
    CmdRefine fp patchFp          -> doRefine json gm fp patchFp
    CmdReplay fp logFp            -> doReplay json gm fp logFp
    CmdSpec jsonOut               -> doSpec jsonOut
    CmdVersion                    -> doVersion json

-- ---------------------------------------------------------------------------
-- Shared source loader
-- ---------------------------------------------------------------------------

-- | Parse source (S-expression or JSON-AST). Dispatches on file extension.
-- .ast.json / .json files are read as ByteString and routed to ParserJSON;
-- all other files go through the S-expression parser.
parseSrc :: GrammarMode -> FilePath -> T.Text -> Either Diagnostic [Statement]
parseSrc gm fp src =
  -- JSON path is handled by loadStatements (reads as BS); this path is S-expr only.
  case parseTopLevel gm fp src of
    Right stmts -> Right stmts
    Left  err   -> Left (megaparsecToDiagnostic fp err)

-- | Parse source from a lazy ByteString (used for .ast.json files).
parseSrcBS :: GrammarMode -> FilePath -> BL.ByteString -> Either Diagnostic [Statement]
parseSrcBS mode fp bs = parseJSONAST mode fp bs

-- | Unified file loader: reads the file and dispatches to the right parser.
-- Returns Left () if an error was already emitted to stdout/stderr.
loadStatements :: Bool -> GrammarMode -> FilePath -> IO (Either () [Statement])
loadStatements json gm fp
  | takeExtension fp == ".json" = do
      bs <- BL.readFile fp
      case parseSrcBS gm fp bs of
        Left diag -> do { emitParseDiag json fp diag; return (Left ()) }
        Right ss  -> return (Right ss)
  | otherwise = do
      -- TOOL-ENCODING-1: bytes then an explicit UTF-8 decode, not TIO.readFile,
      -- which decodes through the ambient locale. Both stages answer
      -- `Either Diagnostic`, so a decode failure reaches the same arm a parse
      -- failure does and needs no new error channel.
      bs <- BS.readFile fp
      case decodeSourceUtf8 fp bs >>= parseSrc gm fp of
        Left diag -> do { emitParseDiag json fp diag; return (Left ()) }
        Right ss  -> return (Right ss)

-- | Format a parse Diagnostic — S-expression by default, JSON with --json.
emitParseDiag :: Bool -> FilePath -> Diagnostic -> IO ()
emitParseDiag json fp d
  | json      = TIO.putStrLn (formatDiagnosticJson d)
  | otherwise = TIO.putStrLn (formatParseDiagSExp fp d)

-- ---------------------------------------------------------------------------
-- Multi-file loader (Phase 2a)
-- ---------------------------------------------------------------------------

-- | Load an entry-point file and recursively load all its transitive imports.
-- Returns (entryStmts, moduleCache, loadOrder) where loadOrder is a
-- topologically-sorted list of module paths (dependencies first) for codegen.
-- Falls back gracefully when no filesystem imports are found (single-file path).
loadStatementsMulti :: Bool -> GrammarMode -> FilePath -> IO (Either () ([Statement], ModuleCache, [ModulePath]))
loadStatementsMulti json gm fp = do
  mStmts <- loadStatements json gm fp
  case mStmts of
    Left ()     -> pure (Left ())
    Right stmts -> do
      -- XMOD-RUN-LOAD-1: the import fold, the evidence-key read check and the
      -- qualified-type resolution moved to LLMLL.LoadClosure, so PatchApply
      -- loads the same closure. This wrapper keeps the printing.
      result <- loadImportClosure gm fp stmts
      case result of
        Left diags -> do
          mapM_ (emitDiag json) diags
          pure (Left ())
        Right loaded -> pure (Right loaded)
  where
    emitDiag j d
      | j         = TIO.putStrLn (formatDiagnosticJson d)
      | otherwise = TIO.putStrLn (formatDiagnostic d)

takeDirectory :: FilePath -> FilePath
takeDirectory = reverse . dropWhile (\c -> c /= '/' && c /= '\\') . drop 1 . reverse

-- ---------------------------------------------------------------------------
-- check
-- ---------------------------------------------------------------------------

doCheck :: Bool -> GrammarMode -> FilePath -> Bool -> IO ()
doCheck json gm fp strict = do
  mResult <- loadStatementsMulti json gm fp
  case mResult of
    Left ()                      -> exitFailure
    Right (ss, cache, _loadOrder) -> do
      let report = if strict
                     then typeCheckStrictWithCache gm cache emptyEnv ss
                     else typeCheckWithCache gm cache emptyEnv ss
      if json
        then TIO.putStrLn (formatReportJson report)
        else if reportSuccess report
          then do
            let warns = [d | d <- reportDiagnostics report, diagSeverity d == SevWarning]
            if null warns
              then TIO.putStrLn $
                "\x2705 " <> T.pack fp <> " \8212 OK (" <> tshow (length ss) <> " statements)"
              else do
                TIO.putStrLn $
                  "\x2705 " <> T.pack fp <> " \8212 OK (" <> tshow (length ss) <> " statements, "
                  <> tshow (length warns) <> " warning" <> (if length warns == 1 then "" else "s") <> ")"
                mapM_ (TIO.putStrLn . formatDiagnostic) warns
          else mapM_ (TIO.putStrLn . formatDiagnostic) (reportDiagnostics report)
      if reportSuccess report then exitSuccess else exitFailure

-- ---------------------------------------------------------------------------
-- holes
-- ---------------------------------------------------------------------------

doHoles :: Bool -> GrammarMode -> FilePath -> Bool -> Maybe FilePath -> IO ()
doHoles json gm fp deps mDepsOut = do
  stmts <- loadStatements json gm fp
  case stmts of
    Left () -> exitFailure
    Right ss -> do
      let includeDeps = deps || isJust mDepsOut
          report = if includeDeps
                   then analyzeHolesWithDeps ss
                   else analyzeHoles ss
          warnings = holeDensityWarnings ss
      -- Emit density warnings to stderr (informational, not blocking)
      forM_ warnings $ \w ->
        hPutStrLn stderr (T.unpack ("WARNING: " <> diagMessage w))
      if json
        then do
          let jsonOut = formatHoleReportJson fp includeDeps report
          TIO.putStrLn jsonOut
          -- v0.3.3: optionally write deps to file
          case mDepsOut of
            Just outFile -> writeFileUtf8 outFile jsonOut
            Nothing      -> pure ()
        else do
          TIO.putStrLn $
            T.pack fp <> " \8212 " <> tshow (totalHoles report)
            <> " holes (" <> tshow (blockingHoles report) <> " blocking)"
          mapM_ printHoleEntry (holeEntries report)
      exitSuccess
  where
    printHoleEntry e = TIO.putStrLn $
      "  [" <> statusLabel (holeStatus e) <> "] " <> holeName e <> " in " <> holeContext e
      where
        statusLabel Blocking    = "BLOCK"
        statusLabel AgentTask   = "AGENT"
        statusLabel NonBlocking = " info"

-- (removed — now using HoleAnalysis.formatHoleReportJson)

-- ---------------------------------------------------------------------------
-- test
-- ---------------------------------------------------------------------------

-- | FFI-TIER1-1: make each import's recorded source path absolute before
-- codegen writes it into a LINE pragma. GHC prints a relative pragma path
-- relative to the generated project, which is not where the source is.
absImportSrc :: [ModuleEnv] -> [Statement] -> IO ([ModuleEnv], [Statement])
absImportSrc envs stmts = do
  envs'  <- mapM (\m -> (\ss -> m { meStatements = ss }) <$> mapM absStmt (meStatements m)) envs
  stmts' <- mapM absStmt stmts
  pure (envs', stmts')
  where
    absStmt (SImport imp) | Just (f, l) <- importSrc imp = do
      f' <- makeAbsolute f
      pure (SImport imp { importSrc = Just (f', l) })
    absStmt st = pure st

doTest :: Bool -> GrammarMode -> FilePath -> Bool -> Maybe Int -> IO ()
doTest json gm fp emitOnly mSeed = do
  -- MOD-PBT-1: use loadStatementsMulti so PBT FuncEnv can see imported
  -- def-logic via assembleTestStatements (F-018 closure).
  mResult <- loadStatementsMulti json gm fp
  case mResult of
    Left ()    -> exitFailure
    Right (stmts, cache, _loadOrder) -> do
      let mergedStmts = assembleTestStatements stmts cache
      -- --emit-only: generate the QuickCheck Haskell source and print it,
      -- but skip running stack test (avoids Stack project lock deadlock when
      -- called from inside a running `stack exec llmll` session).
      if emitOnly
        then do
          let modName = T.pack $ takeBaseName fp
              result  = generateHaskell modName mergedStmts
              libSrc  = cgHsSource result
          if json
            then TIO.putStrLn . TL.toStrict . encodeToLazyText $
                   object ["file" .= fp, "emit_only" .= True
                          , "lib_chars" .= T.length libSrc]
            else do
              TIO.putStrLn $ "   src/Lib.hs -- " <> tshow (T.length libSrc) <> " chars"
              TIO.putStrLn    "   (stack test skipped — --emit-only)"
          exitSuccess
        else do
          -- PBT-EVAL-PARITY-1: the FFI entries of the entry module and of
          -- every cached module, so a skip can name an export that a
          -- forwarded imported definition calls.
          let ffi = ffiEntriesOf stmts ++ concatMap (ffiEntriesOf . meStatements) (Map.elems cache)
          result <- runPropertyTestsWithSeed mSeed ffi mergedStmts
          -- TRUST-REPORT-GATE-1 (§3.5): stamp each tested record with its
          -- subject's evidence key (plain variant), computed with the KeyEnv
          -- the record's module is read with. An entry-module subject uses the
          -- entry KeyEnv, which 'doVerify' builds the same way (non-strict
          -- return types). An imported subject is keyed qualified in this
          -- sidecar ('PBT.buildQualMap'), and its key comes from its own
          -- module's 'moduleKeyEnv'. Lazy: a run that lifts nothing never
          -- forces the type-check.
          --
          -- GENERICS-1 (edge case 15): keys are read off the SPECIALIZED
          -- program, and a property whose subject is a generic f lands its
          -- record on the copy it calls, f@[T...], whose key is the copy's.
          -- The evaluator above ran the original program (erasure parity).
          let (_, testRetTypes0, testSites) = typeCheckWithCacheRetSites gm cache emptyEnv stmts
              (specStmts, genStats, copyRets) = specializeWithRet testRetTypes0 cache testSites stmts
              testRetTypes = Map.union copyRets testRetTypes0
              entryKeys = evidenceKeys (buildKeyEnv cache testRetTypes specStmts) False specStmts
              genericNames = Set.fromList $
                [ n | SDefShell{defShellName = n, defShellTypeParams = (_ : _)} <- stmts ]
                ++ [ n | menv <- Map.elems cache
                       , SDefShell{defShellName = n, defShellTypeParams = (_ : _)} <- meStatements menv ]
              ownersOf desc = [ "/statements/" <> tshow i
                              | (i, SCheck p) <- zip [0 :: Int ..] stmts, propDescription p == desc ]
              localPlain = Set.fromList [ n | s <- stmts, Just (n, _, _, _, _) <- [normalizeDefStmt s]
                                            , n `notElem` [ g | SDefShell{defShellName = g, defShellTypeParams = (_ : _)} <- stmts ] ]
              renameSubject desc f
                | Set.member f localPlain = Right f
                | not (Set.member (lastSeg f) genericNames) = Right f
                | otherwise =
                    case nubOrd [ c | ((o, callee, _), c) <- Map.toList (gsSiteCopies genStats)
                                    , o `elem` ownersOf desc
                                    , callee == f || lastSeg callee == f ] of
                      [c] -> Right c
                      []  -> Left ("property \"" <> desc <> "\" subject \"" <> f
                                   <> "\" is a generic def-shell, and no instantiation of it was"
                                   <> " found in the property; no trust evidence recorded")
                      cs  -> Left ("property \"" <> desc <> "\" calls the generic \"" <> f
                                   <> "\" at more than one instantiation (" <> T.intercalate ", " cs
                                   <> "); no trust evidence recorded. Split the property, one"
                                   <> " instantiation each")
              lastSeg = last . T.splitOn "."
              nubOrd = Set.toList . Set.fromList
              subjectKeyOf k = case Map.lookup k entryKeys of
                Just h  -> Just h
                Nothing -> listToMaybe
                  [ h | (path, menv) <- Map.toList cache
                      , Just bare <- [T.stripPrefix (T.intercalate "." path <> ".") k]
                      , Just h <- [Map.lookup bare (evidenceKeys (moduleKeyEnv cache menv) False (meStatements menv))] ]
          -- OBLIG-PBT-3: write back PBTPassed evidence to .verified.json.
          -- Singleton head-position contracted callee lifts to DLTested n;
          -- multi-subject / skipped / failed produce diagnostics, no lift.
          let (pbtCS, pbtDiags) = pbtTrustWritebackWith renameSubject subjectKeyOf stmts cache result
          -- SIDECAR-WRITE-FAIL-1: the results print also when the file cannot
          -- be written; the message follows them, and the exit is 1.
          saved <- if Map.null pbtCS then pure (Right ()) else do
            existing <- loadVerified fp
            -- pbtCS on the sidecar side so DLTested upgrades any DLAsserted;
            -- an existing DLVerified is preserved by evidenceCovers — DLTested
            -- does not cover it.
            saveVerifiedWithAxioms fp (Map.unionWith mergeCS pbtCS existing) [] Map.empty
          let notSaved = [ sidecarNotWritten fp err (tshow (Map.size pbtCS)
                             <> " PBT witness(es) are not recorded")
                         | Left err <- [saved] ]
          if json
            then TIO.putStrLn (pbtResultJson fp result (pbtDiags ++ map diagMessage notSaved))
            else do
              printPbtResult fp result
              unless (null pbtDiags) $ do
                TIO.putStrLn "   .verified.json write-back diagnostics:"
                mapM_ (\d -> TIO.putStrLn ("     ⚠ " <> d)) pbtDiags
              unless (Map.null pbtCS || not (null notSaved)) $
                TIO.putStrLn $ "   .verified.json updated: "
                            <> tshow (Map.size pbtCS) <> " PBT witness(es) recorded"
              mapM_ (TIO.putStrLn . sidecarNotWrittenLine) notSaved
          if pbtFailed result > 0 || not (null notSaved) then exitFailure else exitSuccess

-- | SIDECAR-WRITE-FAIL-1: a sidecar that cannot be written is one diagnostic.
-- The last argument says what the file does not hold because of it.
sidecarNotWritten :: FilePath -> IOException -> T.Text -> Diagnostic
sidecarNotWritten fp err consequence =
  (mkError Nothing ("sidecar-not-written: " <> T.pack (verifiedPath fp)
                    <> " could not be written: " <> consequence <> " (" <> tshow err <> ")"))
    { diagKind = Just "sidecar-not-written" }

-- | Its line in text mode.
sidecarNotWrittenLine :: Diagnostic -> T.Text
sidecarNotWrittenLine d = "   ERROR: " <> diagMessage d

printPbtResult :: FilePath -> PBTResult -> IO ()
printPbtResult fp r = do
  TIO.putStrLn $ T.pack fp <> " — " <> tshow (pbtTotal r) <> " properties"
  TIO.putStrLn $ "  ✅ Passed:  " <> tshow (pbtPassed r)
  TIO.putStrLn $ "  ❌ Failed:  " <> tshow (pbtFailed r)
  TIO.putStrLn $ "  ⚠️  Skipped: " <> tshow (pbtSkipped r)
  mapM_ printRun (pbtResults r)
  where
    printRun run = case pbtStatus run of
      PBTFailed -> do
        TIO.putStrLn $ "  ❌  \"" <> pbtDescription run <> "\""
        mapM_ (\cx -> TIO.putStrLn $ "     counterexample: " <> cx) (pbtCounterexample run)
      -- PBT-EVAL-PARITY-1: a skip says why, in text mode too.
      PBTSkipped ->
        mapM_ (\why -> TIO.putStrLn $ "  ⚠️  \"" <> pbtDescription run <> "\": " <> why)
              (pbtCounterexample run)
      _ -> pure ()

pbtResultJson :: FilePath -> PBTResult -> [T.Text] -> T.Text
pbtResultJson fp r writebackDiags =
  TL.toStrict . encodeToLazyText $ object
    [ "file"    .= fp
    , "total"   .= pbtTotal r
    , "passed"  .= pbtPassed r
    , "failed"  .= pbtFailed r
    , "skipped" .= pbtSkipped r
    , "results" .= map runJson (pbtResults r)
    -- OBLIG-PBT-3: additive — pre-existing v0.10.5 consumers ignore the key.
    , "writeback_diagnostics" .= writebackDiags
    ]
  where
    runJson run = object
      [ "description"   .= pbtDescription run
      , "status"        .= (show (pbtStatus run) :: String)
      , "samples_run"   .= pbtSamplesRun run
      , "counterexample".= pbtCounterexample run
      -- PBT-EVAL-PARITY-1: additive. The reason a property was skipped; the
      -- counterexample key keeps carrying it for existing consumers.
      , "skip_reason"   .= (if pbtStatus run == PBTSkipped then pbtCounterexample run else Nothing)
      -- PBT-GEN-NEG-1: additive. The seed the samples came from; pass it to
      -- `llmll test --seed` to replay the run.
      , "seed"          .= pbtSeed run
      ]
-- ---------------------------------------------------------------------------
-- build (Haskell codegen + optional WASM)
-- ---------------------------------------------------------------------------

doBuild :: Bool -> GrammarMode -> FilePath -> Maybe FilePath -> Bool -> Bool -> Bool -> ContractsMode -> IO ()
doBuild json gm fp mOutDir doWasm emitJson emitOnly contractsMode = do
  unless (json || contractsMode == ContractsFull) $
    TIO.putStrLn $ "   --contracts=" <> T.pack (show contractsMode)
  -- Auto-detect JSON-AST files and delegate to the JSON build path.
  if takeExtension fp == ".json"
    then doBuildFromJson json gm fp mOutDir emitOnly contractsMode
    else do
      -- --emit: parse the file directly to round-trip to JSON (no module merge needed)
      when emitJson $ do
        bs <- BS.readFile fp                      -- TOOL-ENCODING-1
        case decodeSourceUtf8 fp bs >>= parseSrc gm fp of
          Left diag -> do { emitParseDiag json fp diag; exitFailure }
          Right stmts -> do
            let modName = T.pack $ takeBaseName fp
                outDir  = case mOutDir of
                            Just d  -> d
                            Nothing -> "generated/" <> T.unpack modName
                astFile = outDir <> "/" <> T.unpack modName <> ".ast.json"
            createDirectoryIfMissing True outDir
            BL.writeFile astFile (emitJsonAST stmts)
            if json
              then TIO.putStrLn . TL.toStrict . encodeToLazyText $
                     object ["file" .= fp, "ast_json" .= astFile, "success" .= True]
              else TIO.putStrLn $ "✅ JSON-AST written to " <> T.pack astFile
            exitSuccess

      -- B3: use loadStatementsMulti so imported modules' definitions are
      -- inlined into Lib.hs (mirrors the doBuildFromJson path).
      mResult <- loadStatementsMulti json gm fp
      case mResult of
        Left () -> exitFailure
        Right (stmts, cache, loadOrder) -> do
          let modName      = T.pack $ takeBaseName fp
              importedEnvs = topoSortedEnvs cache loadOrder
          -- v0.6.3: typecheck gate (BUG-4) — hard error before codegen
          let tcReport = typeCheckStrictWithCache gm cache emptyEnv stmts
          unless (reportSuccess tcReport) $ do
            printTypeCheckFailure json tcReport
            exitFailure
          let -- v0.6.3 BUG-2 / XMOD-POST-RT-1: instrument contracts per mode
              -- across the whole import closure, not just the entry module
              (instrumentedEnvs, instrumentedStmts) =
                instrumentClosure contractsMode importedEnvs stmts
              outDir       = case mOutDir of
                               Just d  -> d
                               Nothing -> "generated/" <> T.unpack modName
          (envsA, stmtsA) <- absImportSrc instrumentedEnvs instrumentedStmts
          let result       = generateHaskellMulti modName envsA stmtsA
          -- Write Haskell source + optional Main.hs
          createDirectoryIfMissing True (outDir <> "/src")
          writeFileUtf8 (outDir <> "/src/Lib.hs")     (cgHsSource result)
          writeFileUtf8 (outDir <> "/package.yaml")   (cgPackageYaml result)
          removeStaleCabal outDir (cgModuleName result)
          writeFileUtf8 (outDir <> "/stack.yaml")     (cgStackYaml result)
          case cgMainHs result of
            Nothing   -> pure ()
            Just mainSrc -> do
              writeFileUtf8 (outDir <> "/src/Main.hs") mainSrc
              unless json $ TIO.putStrLn $ "   src/Main.hs -- " <> tshow (T.length mainSrc) <> " chars"

          -- Write FFI hub module
          case cgFfiModHs result of
            Nothing -> pure ()
            Just ffiModSrc -> do
              createDirectoryIfMissing True (outDir <> "/src/FFI")
              writeFileUtf8 (outDir <> "/src/FFI.hs") ffiModSrc
              unless json $ TIO.putStrLn $ "   src/FFI.hs -- " <> tshow (T.length ffiModSrc) <> " chars"

          -- Write per-library FFI stubs (generated ONCE, do not overwrite)
          forM_ (cgFfiFiles result) $ \(modN, stubsSrc) -> do
              let stubPath = outDir <> "/src/FFI/" <> T.unpack modN <> ".hs"
              exists <- doesFileExist stubPath
              if exists
                then unless json $ TIO.putStrLn $ "   src/FFI/" <> modN <> ".hs -- KEEPING existing developer file"
                else do
                  writeFileUtf8 stubPath stubsSrc
                  unless json $ TIO.putStrLn $ "   src/FFI/" <> modN <> ".hs -- generated " <> tshow (T.length stubsSrc) <> " chars"

          unless json $ do
            TIO.putStrLn $ "   src/Lib.hs -- " <> tshow (T.length (cgHsSource result)) <> " chars"
            mapM_ (\w -> TIO.putStrLn $ "   WARNING: " <> w) (cgWarnings result)

          -- Validate generated Haskell with GHC (skip when --emit-only)
          ghcOk <- if emitOnly
            then do
              unless json $ TIO.putStrLn "   (stack build skipped — --emit-only)"
              pure True
            else runGhcCheck json outDir

          if ghcOk
            then do
              if json
                then TIO.putStrLn (buildResultJson fp outDir (cgWarnings result) Nothing)
                else TIO.putStrLn $ "OK Generated Haskell package: " <> T.pack outDir
            else exitFailure

          -- Optionally run wasm-pack (WASM PoC deferred to v0.4)
          if doWasm
            then TIO.putStrLn "   INFO: --wasm targets Haskell WASM backend (ghc --target=wasm32-wasi). See docs/wasm-compat-report.md"
            else unless json $ TIO.putStrLn "   INFO: pass --wasm for WASM PoC output (requires GHC WASM backend)"

          exitSuccess

    -- | Build from a JSON-AST (.ast.json) file.

doBuildFromJson :: Bool -> GrammarMode -> FilePath -> Maybe FilePath -> Bool -> ContractsMode -> IO ()
doBuildFromJson json gm fp mOutDir emitOnly contractsMode = do
  -- P3: use loadStatementsMulti to resolve imports and get load-order
  mResult <- loadStatementsMulti json gm fp
  case mResult of
    Left () -> exitFailure
    Right (stmts, cache, loadOrder) -> do
      let rawName = T.pack $ takeBaseName fp
          modName = T.replace ".ast" "" rawName
          -- P3: collect imported envs in topo order and call generateHaskellMulti
          importedEnvs = topoSortedEnvs cache loadOrder
      -- v0.6.3: typecheck gate (BUG-4)
      let tcReport = typeCheckStrictWithCache gm cache emptyEnv stmts
      unless (reportSuccess tcReport) $ do
        printTypeCheckFailure json tcReport
        exitFailure
      let -- v0.6.3 BUG-2 / XMOD-POST-RT-1: instrument the whole import closure
          (instrumentedEnvs, instrumentedStmts) =
            instrumentClosure contractsMode importedEnvs stmts
          outDir  = case mOutDir of
                      Just d  -> d
                      Nothing -> "generated/" <> T.unpack modName
      (envsA, stmtsA) <- absImportSrc instrumentedEnvs instrumentedStmts
      let result  = generateHaskellMulti modName envsA stmtsA
      createDirectoryIfMissing True (outDir <> "/src")
      writeFileUtf8 (outDir <> "/src/Lib.hs")   (cgHsSource result)
      writeFileUtf8 (outDir <> "/package.yaml")  (cgPackageYaml result)
      removeStaleCabal outDir (cgModuleName result)
      writeFileUtf8 (outDir <> "/stack.yaml")    (cgStackYaml result)
      case cgMainHs result of
        Nothing      -> pure ()
        Just mainSrc -> writeFileUtf8 (outDir <> "/src/Main.hs") mainSrc
      forM_ (cgFfiFiles result) $ \(modN, stubsSrc) -> do
        let stubPath = outDir <> "/src/FFI/" <> T.unpack modN <> ".hs"
        exists <- doesFileExist stubPath
        unless exists $ writeFileUtf8 stubPath stubsSrc
      -- Validate generated Haskell with GHC (skip when --emit-only)
      ghcOk <- if emitOnly
        then do
          unless json $ TIO.putStrLn "   (stack build skipped — --emit-only)"
          pure True
        else runGhcCheck json outDir
      if ghcOk
        then do
          if json
            then TIO.putStrLn (buildResultJson fp outDir (cgWarnings result) Nothing)
            else TIO.putStrLn $ "OK Generated Haskell package from JSON-AST: " <> T.pack outDir
          exitSuccess
        else exitFailure

-- ---------------------------------------------------------------------------
-- run (build into temp dir + cargo run)
-- ---------------------------------------------------------------------------

doRun :: Bool -> GrammarMode -> FilePath -> [String] -> IO ()
doRun json gm fp extraArgs = do
  -- RUN-TMPDIR-1: the build directory is keyed on the source file's IDENTITY
  -- and not on its basename. It was `"/tmp/llmll-run-" <> modName`, so two
  -- DIFFERENT files sharing a basename shared one directory and one
  -- .stack-work, and a concurrent pair ran each other's program. `runDirFor`
  -- is the `fqPathFor` shape that shipped for VERDICT-UNSTABLE-1 at v0.23.12.
  --
  -- The package name stays keyed on the basename: it is the generated
  -- package's identity, not the directory's, and `sanitizePkgName modNameT`
  -- below derives the executable's component name from it.
  -- TMPDIR-HONOUR-1: under $TMPDIR when it is set, not the literal /tmp.
  tmpRoot <- llmllTempRoot
  tmpDir <- runDirFor tmpRoot <$> makeAbsolute fp
  let modName = T.unpack . T.pack $ takeBaseName fp
  -- Build into tmp dir (reuses doBuild logic via shared helpers)
  -- XMOD-RUN-LOAD-1: load the import closure and generate the same Lib.hs as
  -- `build` (typeCheckStrictWithCache, generateHaskellMulti). This path read
  -- the one file and checked it with an empty cache, so `run` failed with
  -- "call to unknown function 'lib.f'" on a program `build` accepted.
  mResult <- loadStatementsMulti json gm fp
  case mResult of
    Left () -> exitFailure
    Right (stmts, cache, loadOrder) -> do
      -- v0.6.3: typecheck gate (BUG-4)
      let tcReport = typeCheckStrictWithCache gm cache emptyEnv stmts
      unless (reportSuccess tcReport) $ do
        printTypeCheckFailure json tcReport
        exitFailure
      let modNameT = T.pack modName
          importedEnvs = topoSortedEnvs cache loadOrder
          -- v0.6.3 BUG-2 / XMOD-POST-RT-1: full mode for run, whole closure
          (instrumentedEnvs, instrumentedStmts) =
            instrumentClosure ContractsFull importedEnvs stmts
          outDir   = tmpDir
      (envsA, stmtsA) <- absImportSrc instrumentedEnvs instrumentedStmts
      let result   = generateHaskellMulti modNameT envsA stmtsA
      createDirectoryIfMissing True (outDir <> "/src")
      writeFileUtf8 (outDir <> "/src/Lib.hs")   (cgHsSource result)
      writeFileUtf8 (outDir <> "/package.yaml")  (cgPackageYaml result)
      removeStaleCabal outDir (cgModuleName result)
      writeFileUtf8 (outDir <> "/stack.yaml")   (cgStackYaml result)

      -- Write FFI hub
      case cgFfiModHs result of
        Nothing -> pure ()
        Just ffiModSrc -> do
          createDirectoryIfMissing True (outDir <> "/src/FFI")
          writeFileUtf8 (outDir <> "/src/FFI.hs") ffiModSrc

      -- Write per-library FFI stubs
      forM_ (cgFfiFiles result) $ \(modN, stubsSrc) -> do
          let stubPath = outDir <> "/src/FFI/" <> T.unpack modN <> ".hs"
          exists <- doesFileExist stubPath
          unless exists $ writeFileUtf8 stubPath stubsSrc

      case cgMainHs result of
        Nothing -> do
          TIO.putStrLn "ERROR: (def-main ...) is required for `llmll run`. Add a def-main to your .llmll file."
          exitFailure
        Just mainSrc -> do
          writeFileUtf8 (outDir <> "/src/Main.hs") mainSrc
          mStack <- findExecutable "stack"
          case mStack of
            Nothing -> do
              TIO.putStrLn "ERROR: stack not found in PATH. Install from https://haskellstack.org"
              exitFailure
            Just stackBin -> do
              -- RUN-EXEC: 'stack exec' needs the executable's component name
              -- after '--' (it was omitted, so an argument-less 'llmll run'
              -- always fell over with stack's usage text, and 'llmll run f x'
              -- tried to run the command 'x'). The component name is the
              -- sanitized package name (CodegenHs.sanitizePkgName — the
              -- 'executables:' stanza key). 'stack exec' does not build, so
              -- build first; and the child's stdout is the program's output —
              -- pass it through instead of discarding it.
              --
              -- RUN-STDIN-1 (iv): the build's diagnostics go to STDERR. They
              -- went to stdout, so `llmll run prog.llmll > out.txt` captured a
              -- linker failure into the file that is supposed to hold the
              -- program's output. Measured on a macOS SDK link break.
              (bcode, _bout, berr) <- readProcessWithExitCode stackBin
                ["build", "--stack-yaml", outDir <> "/stack.yaml"] ""
              case bcode of
                ExitFailure _ -> do
                  TIO.hPutStr stderr (T.pack berr)
                  exitFailure
                ExitSuccess -> pure ()
              let exeName = T.unpack (sanitizePkgName modNameT)
              -- RUN-STDIN-1 (i) and the buffering half. This was
              -- 'readProcessWithExitCode ... ""', and that trailing "" was the
              -- CHILD'S STDIN. A ':mode console' program is a stdin-driven step
              -- machine, so it took immediate EOF, ran ZERO steps and exited 70.
              -- The census at filing time: 20 of 20 committed 'def-main'
              -- programs are ':mode console', so the population where 'llmll
              -- run' could work at all was empty.
              --
              -- Inheriting all three handles fixes three things at once. The
              -- child reads the real stdin. Its output reaches the terminal as
              -- it is produced, rather than being held to EOF by
              -- readProcessWithExitCode. Its stderr stays stderr instead of
              -- being re-printed on our stdout.
              --
              -- Flush first: our own progress lines are buffered and the child
              -- writes to the same fd, so an unflushed line would surface after
              -- the program's output.
              hFlush stdout
              (_, _, _, ph) <- createProcess (proc stackBin
                (["exec", "--stack-yaml", outDir <> "/stack.yaml", "--", exeName] ++ extraArgs))
                { std_in = Inherit, std_out = Inherit, std_err = Inherit }
              code <- waitForProcess ph
              -- RUN-STDIN-1 (ii): PROPAGATE the child's code. This was
              -- 'ExitFailure _ -> exitFailure', and that '_' discarded it, so
              -- the 70 that named the cause was reported as a bare 1.
              --
              -- The negative arm is signal death: waitForProcess answers
              -- 'ExitFailure (-n)' when the child died on signal n, and
              -- 'exitWith' would then set a meaningless low-byte status. 128+n
              -- is the shell convention and it is what a caller expects.
              case code of
                ExitSuccess              -> exitSuccess
                ExitFailure n | n > 0    -> exitWith (ExitFailure n)
                              | otherwise -> exitWith (ExitFailure (128 - n))

runCargoCheck :: Bool -> FilePath -> IO Bool
runCargoCheck = runGhcCheck  -- legacy alias

-- | Validate generated Haskell using stack build or ghc --make.
runGhcCheck :: Bool -> FilePath -> IO Bool
runGhcCheck json outDir = do
  mStack <- findExecutable "stack"
  case mStack of
    Just stackBin -> do
      if not json then TIO.putStrLn "   Running stack build ..." else pure ()
      (code, _out, stderr_) <- readCreateProcessWithExitCode
        (proc stackBin ["build", "--no-terminal"]) { cwd = Just outDir } ""
      case code of
        ExitSuccess -> do
          if not json then TIO.putStrLn "   stack build OK" else pure ()
          pure True
        ExitFailure _ -> do
          if json
            then TIO.putStrLn . TL.toStrict . encodeToLazyText $
                   object ["ghc_check" .= False, "stderr" .= stderr_]
            else do
              TIO.putStrLn "FAIL: stack build failed:"
              TIO.putStr (T.pack stderr_)
          pure False
    Nothing -> do
      mGhc <- findExecutable "ghc"
      case mGhc of
        Nothing -> do
          let msg = "stack/ghc not found -- install from https://haskellstack.org"
          if json
            then TIO.putStrLn . TL.toStrict . encodeToLazyText $
                   object ["ghc_check" .= False, "error" .= msg]
            else do
              TIO.putStrLn $ "FAIL: " <> T.pack msg
              TIO.putStrLn "   (pass --emit-only to write the Haskell package without building it)"
          -- BUILD-NOSTACK-1: a missing toolchain is a FAILURE. This returned
          -- True ("non-fatal; user can build manually"), so `build` exited 0
          -- having compiled nothing, and every caller that grades the exit
          -- status read that as a build. --emit-only is the flag for writing
          -- the sources without building them.
          pure False
        Just ghcBin -> do
          if not json then TIO.putStrLn "   Running ghc --make ..." else pure ()
          (code, _out, stderr_) <- readCreateProcessWithExitCode
            (proc ghcBin ["--make", "-isrc", "src/Lib.hs"]) { cwd = Just outDir } ""
          case code of
            ExitSuccess -> do
              if not json then TIO.putStrLn "   ghc OK" else pure ()
              pure True
            ExitFailure _ -> do
              if json
                then TIO.putStrLn . TL.toStrict . encodeToLazyText $
                       object ["ghc_check" .= False, "stderr" .= stderr_]
                else do
                  TIO.putStrLn "FAIL: ghc --make failed:"
                  TIO.putStr (T.pack stderr_)
              pure False

runWasmPack :: Bool -> FilePath -> IO ()
runWasmPack _json _outDir =
  TIO.putStrLn "INFO: WASM now uses GHC WASM backend -- see docs/wasm-compat-report.md"

buildResultJson :: FilePath -> FilePath -> [T.Text] -> Maybe T.Text -> T.Text
buildResultJson fp outDir warnings mWasmPkg =
  TL.toStrict . encodeToLazyText $ object $
    [ "file"       .= fp
    , "out_dir"    .= outDir
    , "success"    .= True
    , "warnings"   .= warnings
    ] ++
    maybe [] (\pkg -> ["wasm_pkg" .= pkg]) mWasmPkg

-- ---------------------------------------------------------------------------
-- repl
-- ---------------------------------------------------------------------------

doRepl :: GrammarMode -> IO ()
doRepl gm = do
  TIO.putStrLn "LLMLL REPL v0.1 — type :help for commands, :quit to exit"
  TIO.putStrLn "Parse expressions and see their AST representation."
  TIO.putStrLn ""
  replLoop gm Map.empty

replLoop :: GrammarMode -> Map.Map T.Text T.Text -> IO ()
replLoop gm _env = do
  TIO.putStr "llmll> "
  hFlush stdout
  line <- TIO.getLine
  let trimmed = T.strip line
  case trimmed of
    ":quit" -> TIO.putStrLn "Goodbye."
    ":q"    -> TIO.putStrLn "Goodbye."
    ":help" -> do
      TIO.putStrLn ":help     — show this help"
      TIO.putStrLn ":quit     — exit the REPL"
      TIO.putStrLn ":check F  — parse and type-check file F"
      TIO.putStrLn ":holes F  — show holes in file F"
      TIO.putStrLn ""
      TIO.putStrLn "Enter any LLMLL expression or statement to parse and display its AST."
      replLoop gm _env
    _ | T.isPrefixOf ":check " trimmed -> do
        let fp = T.unpack (T.drop 7 trimmed)
        doCheck False gm fp False
        replLoop gm _env
      | T.isPrefixOf ":holes " trimmed -> do
        let fp = T.unpack (T.drop 7 trimmed)
        doHoles False gm fp False Nothing
        replLoop gm _env
      | T.null trimmed -> replLoop gm _env
      | otherwise -> do
          -- Try to parse as a statement or expression
          case parseTopLevel gm "<repl>" trimmed of
            Left err ->
              TIO.putStrLn $ formatDiagnosticSExp (megaparsecToDiagnostic "<repl>" err)
            Right stmts -> do
              mapM_ (\stmt -> TIO.putStrLn $ T.pack (show stmt)) stmts
              -- XMOD-RUN-LOAD-1: a line has no file to resolve an import against.
              let report = case importNeedsFile "the repl" stmts of
                    Just d  -> DiagnosticReport { reportPhase = "typecheck"
                                                , reportSuccess = False
                                                , reportDiagnostics = [d] }
                    Nothing -> typeCheck gm emptyEnv stmts
              mapM_ (TIO.putStrLn . ("  type: " <>) . formatDiagnostic)
                    (reportDiagnostics report)
          replLoop gm _env

-- ---------------------------------------------------------------------------
-- Shared Helpers
-- ---------------------------------------------------------------------------

tshow :: Show a => a -> T.Text
tshow = T.pack . show

-- ---------------------------------------------------------------------------
-- hub (Phase 2a: local tarball install)
-- ---------------------------------------------------------------------------

doHubFetch :: Bool -> FilePath -> IO ()
doHubFetch json tarball = do
  result <- hubFetchLocal tarball
  case result of
    Left err -> do
      if json
        then TIO.putStrLn . TL.toStrict . encodeToLazyText $
               object ["success" .= False, "error" .= err]
        else TIO.putStrLn $ "ERROR: " <> T.pack err
      exitFailure
    Right () -> do
      if json
        then TIO.putStrLn . TL.toStrict . encodeToLazyText $
               object ["success" .= True, "tarball" .= tarball]
        else TIO.putStrLn $ "\x2705 Hub package installed from: " <> T.pack tarball
      exitSuccess

-- ---------------------------------------------------------------------------
-- v0.3: hub scaffold
-- ---------------------------------------------------------------------------

doHubScaffold :: Bool -> GrammarMode -> T.Text -> Maybe FilePath -> IO ()
doHubScaffold json gm template mOutDir = do
  mPath <- resolveScaffold template
  case mPath of
    Nothing -> do
      let msg = "Template '" <> T.unpack template <> "' not found in ~/.llmll/templates/."
      if json
        then TIO.putStrLn . TL.toStrict . encodeToLazyText $
               object ["success" .= False, "error" .= msg]
        else do
          hPutStrLn stderr msg
          hPutStrLn stderr "Install with: llmll hub fetch --from-file <tarball>"
      exitFailure
    Just srcPath -> do
      let outDir = fromMaybe (T.unpack template) mOutDir
      createDirectoryIfMissing True outDir
      -- Copy scaffold file
      srcBytes <- BL.readFile srcPath
      let outFile = outDir </> takeFileName srcPath
      BL.writeFile outFile srcBytes
      -- Parse and report holes
      mStmts <- loadStatements json gm outFile
      case mStmts of
        Left () -> do
          unless json $ TIO.putStrLn $ "   Scaffolded to " <> T.pack outDir <> " (parse errors — holes not analyzed)"
          exitSuccess
        Right stmts -> do
          let report = analyzeHoles stmts
          if json
            then TIO.putStrLn (formatHoleReportJson outFile False report)
            else do
              TIO.putStrLn $ "\x2705 Scaffolded '" <> template <> "' \8594 " <> T.pack outDir
              TIO.putStrLn $ "   " <> tshow (totalHoles report) <> " holes ("
                <> tshow (blockingHoles report) <> " blocking)"
          exitSuccess

-- ---------------------------------------------------------------------------
-- v0.6.1: hub query
-- ---------------------------------------------------------------------------

doHubQuery :: Bool -> GrammarMode -> T.Text -> IO ()
doHubQuery json _gm sigText = do
  -- Parse the signature text into a Type for matching.
  -- Simple format: "int -> int -> int" for a 2-arg function returning int.
  let queryType = parseSigText sigText
  results <- queryBySignature queryType
  if json
    then TIO.putStrLn . TL.toStrict . encodeToLazyText $
           object
             [ "query"   .= sigText
             , "results" .= map resultToJson results
             ]
    else do
      if null results
        then TIO.putStrLn $ "No hub modules match signature: " <> sigText
        else do
          TIO.putStrLn $ "Hub query: " <> sigText
          TIO.putStrLn $ T.replicate 50 "─"
          mapM_ printResult results
          TIO.putStrLn $ T.replicate 50 "─"
          TIO.putStrLn $ tshow (length results) <> " match(es) found"
  where
    resultToJson r = object
      [ "module"      .= qrModulePath r
      , "function"    .= qrFuncName r
      , "signature"   .= qrSignature r
      , "has_contract" .= qrHasContract r
      ]
    printResult r = do
      let contractMark = if qrHasContract r then " ✅" else ""
      TIO.putStrLn $ "  " <> qrModulePath r <> "." <> qrFuncName r
        <> " : " <> qrSignature r <> contractMark

-- | Parse a simplified type signature string into a Type.
-- Supports: "int", "string", "bool", "bytes[N]", "a -> b -> c" (function),
-- and "list[T]", "Result[T, E]".
-- TVars: any single lowercase letter is treated as a wildcard TVar.
parseSigText :: T.Text -> Type
parseSigText sig =
  let parts = map T.strip (T.splitOn "->" sig)
  in case parts of
    []  -> TVar "?"
    [t] -> parseOneType t
    _   -> let args = map parseOneType (init parts)
               ret  = parseOneType (last parts)
           in TFn args ret

parseOneType :: T.Text -> Type
parseOneType t
  | t == "int"    = TInt
  | t == "float"  = TFloat
  | t == "string" = TString
  | t == "bool"   = TBool
  | t == "unit"   = TUnit
  | "bytes[" `T.isPrefixOf` t && "]" `T.isSuffixOf` t =
      let nText = T.drop 6 (T.dropEnd 1 t)
      in case reads (T.unpack nText) of
           [(n, "")] -> TBytes n
           _         -> TCustom t
  | "list[" `T.isPrefixOf` t && "]" `T.isSuffixOf` t =
      TList (parseOneType (T.drop 5 (T.dropEnd 1 t)))
  | T.length t == 1 && T.all (\c -> c >= 'a' && c <= 'z') t = TVar t
  | otherwise = TCustom t

-- ---------------------------------------------------------------------------
-- D4: verify (liquid-fixpoint)
-- ---------------------------------------------------------------------------

-- | VERIFY-RPT-1 (Commit 4): map a solver verdict to a process exit code.
-- SAFE succeeds; UNSAFE (refuted) and solver ERROR fail closed. Used by the
-- report-flag early-exit paths so they agree with the final verdict routing
-- and never exit 0 on a disproved file.
-- | The strict type-check gate's failure output. Under @--json@ it is the same
-- diagnostics object @llmll --json check@ prints ('formatReportJson'); before
-- this, the gate in @build@, @build-json@, @run@, @verify@ and the
-- @trust-report@ / @spec-coverage@ renders printed text even under @--json@.
printTypeCheckFailure :: Bool -> DiagnosticReport -> IO ()
printTypeCheckFailure json tcReport
  | json      = TIO.putStrLn (formatReportJson tcReport)
  | otherwise = mapM_ (TIO.putStrLn . formatDiagnostic) (reportDiagnostics tcReport)

fqExitCode :: FQVerifyResult -> ExitCode
fqExitCode FQSafe        = ExitSuccess
fqExitCode (FQUnsafe _)  = ExitFailure 1
fqExitCode (FQError _)   = ExitFailure 1
-- VERIFY-BUDGET-1: the solver was stopped at a limit. Distinct from 3 (no
-- solver) and 4 (contradicted evidence), so an agent can raise the limit.
fqExitCode (FQResourceLimit _) = ExitFailure 5

-- | IMAGE-LIB-1: did the main solver run give an answer over every
-- constraint? Only then does '--determinacy' run its second solve.
mainFinished :: FQVerifyResult -> Bool
mainFinished r = case r of
  FQSafe     -> True
  FQUnsafe _ -> True
  _          -> False

doVerify :: Bool -> GrammarMode -> FilePath -> Maybe FilePath -> LeanstralOpts -> Bool -> Bool -> Bool -> Bool -> Bool -> Bool -> Bool -> Bool -> Maybe FilePath -> Bool -> IO ()
doVerify json gm fp mFqOut lsOpts trustReportArg weaknessCheckArg obligations specCoverageArg strictCore obligationReport cdpFlagArg strictVerify mProofArtifact determinacy = do
  -- --strict-verify is sugar for --trust-report --weakness-check
  -- --spec-coverage --cdp together (the roadmap's "CDP default-on" recommended
  -- serious-verify path); shadowing here means every downstream reference to
  -- these four names by bare identifier picks up the OR'd value without
  -- touching the ~500 lines of body that already use them.
  let trustReport  = trustReportArg  || strictVerify
      weaknessCheck = weaknessCheckArg || strictVerify
      specCoverage  = specCoverageArg  || strictVerify
      cdpFlag       = cdpFlagArg       || strictVerify
  -- IMAGE-LIB-1 (F3): the determinacy VC is reported only in the trust report,
  -- so the flag is a usage error without it. Exit 2, before any work.
  when (determinacy && not trustReport) $ do
    hPutStrLn stderr "ERROR: --determinacy needs --trust-report"
    exitWith (ExitFailure 2)
  -- 1. Parse + type-check
  mResult <- loadStatementsMulti json gm fp
  case mResult of
    Left () -> exitFailure
    Right (srcStmts, _cache, _) -> do
      -- ADMIT-VERIFIED (Option 2, seam 6): load the entry file's OWN
      -- '.verified.json' BEFORE the strict-core type-check gate and validate it
      -- against the live def bodies+contracts ('downgradeStaleVerifiedSidecar'),
      -- so a same-file 'def'→'def' callee verified in a prior pass is admitted.
      -- Validation (the staleness guard) runs here so an absent/stale hash is
      -- demoted before the admission leg sees it (soundness (iii)+(iv)). The
      -- COLD first-ever-verify case still rejects (no prior sidecar) — the
      -- accepted LT-INV §3.5 "verify-then-build" cost; not fixed here.
      entrySidecarRaw <- loadVerified fp
      -- HASH-PRE-ASYM: the record is checked against its evidence key, which
      -- reads the return types the checker infers for unannotated defs. The
      -- strict check below takes this sidecar as input, so the key's return types
      -- come from a non-strict check here. It is lazy: a module whose defs all
      -- declare a return type never forces it.
      --
      -- GENERICS-1: the pre-check key reads the SPECIALIZED program, as every
      -- key below does, so a copy's record (f@[T...]) is checked against the
      -- copy it describes. The pass is the identity on a program with no
      -- generic definition and no generic or compare call.
      let (_, preRetTypes0, preSites) = typeCheckWithCacheRetSites gm _cache emptyEnv srcStmts
          (preStmts, _, preCopyRets) = specializeWithRet preRetTypes0 _cache preSites srcStmts
          preRetTypes = Map.union preCopyRets preRetTypes0
          preKe = buildKeyEnv _cache preRetTypes preStmts
          (entrySidecar, _staleDiags) = downgradeStaleVerifiedSidecarIn _cache preKe preStmts entrySidecarRaw
      -- v0.6.3: typecheck gate (BUG-4)
      -- FQ-RESULT-SORT-1: the same typecheck now also yields tau_ret per definition,
      -- consumed by the emit calls below so the 'result' binder is sorted from the
      -- checker's answer rather than defaulted to FQInt when '-> RetType' is absent.
      -- GENERICS-1: and the generic site table the specialization pass reads.
      let (tcReport, retTypes0, genSites) =
            typeCheckStrictWithCacheAndStatusRetSites gm _cache entrySidecar emptyEnv srcStmts
      unless (reportSuccess tcReport) $ do
        printTypeCheckFailure json tcReport
        exitFailure
      -- GENERICS-1 (S5): specialize, then verify. From here on 'stmts' is the
      -- program the verifier reads: each reached instantiation of a generic
      -- def-shell is an ordinary def-shell copy named f@[T...], every generic
      -- call is renamed to its copy, a compare at int or bool is renamed to its
      -- unfolding, and the generic sources are gone. The KeyEnv, the emitter,
      -- the sidecar write and every report below read it, so the one-KeyEnv
      -- invariant (HASH-PRE-ASYM) holds for the copies too.
      let (stmts, genStats, copyRets) = specializeWithRet retTypes0 _cache genSites srcStmts
          retTypes = Map.union copyRets retTypes0
          -- GENERICS-1 (verification step 8): a generic with no instance stays
          -- in the trust report's statements, where it renders as
          -- "unverified (generic, not instantiated)". It never reaches the
          -- emitter.
          trStmts = stmts ++ unreadGenerics genStats srcStmts
          -- GENERIC-UNINST-HEADLINE-1: those of them that owe a check (a
          -- contract, a measure, a hole, a callee with a pre).
          -- One with an instance is named too when another use has no known type.
          -- An imported generic is not in 'srcStmts', so it is never named.
          genericUnverified = unverifiedGenerics _cache (collectDeclaredRequires _cache srcStmts)
                                                 (cacheAwareAliasMap srcStmts _cache)
                                                 retTypes0 genStats srcStmts
      -- HASH-PRE-ASYM: the KeyEnv the emitter reads in this run; every record
      -- this run writes or re-reads is keyed with it.
      let verifyKe = buildKeyEnv _cache retTypes stmts
          -- TRUST-REPORT-GATE-1 (§3.5): the live obligation hash per def. A
          -- proof-cache entry upgrades a post to 'verified-lean' only when its
          -- 'obligation_hash' equals this. Lazy, so a run with no proof-cache
          -- entry to check never computes it.
          liveOblHashes = liveObligationHashes stmts
      -- TRUST-REPORT-GATE-1 (design §3.2, §3.3): '--trust-report' and
      -- '--spec-coverage' no longer exit before the solver; both render on the
      -- post-solver path below, which marks 'refuted' and exits on the verdict.
      -- The solver-less renders moved to 'llmll trust-report' and
      -- 'llmll spec-coverage' ('doTrustReport', 'doSpecCoverage').
      --
      -- The envelope. Under '--json' every report this run computes is
      -- recorded here under its §3.3 key instead of printed, and 'finishVerify'
      -- prints ONE document and exits. 'exit_code' in the document is the
      -- argument of 'finishVerify', so it cannot differ from the process status.
      -- Every exit after this point goes through 'finishVerify'.
      envVerdict <- newIORef ([] :: [(T.Text, Value)])
      envNested  <- newIORef ([] :: [(T.Text, T.Text)])
      envSolver  <- newIORef ("not-run" :: T.Text)
      -- SIDECAR-WRITE-FAIL-1: set when this run could not write the sidecar.
      -- 'finishVerify' reads it, so no exit of a run that lost its evidence is 0.
      envNotSaved <- newIORef False
      let nest k raw = modifyIORef' envNested (\xs -> filter ((/= k) . fst) xs ++ [(k, raw)])
          objectFields v = case v of
            Object o -> [ (K.toText k, x) | (k, x) <- KM.toList o ]
            _        -> []
          -- The verdict stays; the diagnostic joins it, and 'success' is false
          -- because the run did not do all of its work.
          reportNotSaved err consequence = do
            let d = sidecarNotWritten fp err consequence
                add ("diagnostics", Array ds) = ("diagnostics", Array (ds <> pure (toJSON d)))
                add ("success", _)            = ("success", Bool False)
                add kv                        = kv
            writeIORef envNotSaved True
            if json then modifyIORef' envVerdict (map add)
                    else TIO.putStrLn (sidecarNotWrittenLine d)
          finishVerify :: ExitCode -> IO a
          finishVerify verdictCode = do
            notSaved <- readIORef envNotSaved
            let code = if notSaved && verdictCode == ExitSuccess then ExitFailure 1 else verdictCode
            when json $ do
              vfs <- readIORef envVerdict
              nfs <- readIORef envNested
              sv  <- readIORef envSolver
              TIO.putStrLn (renderEnvelope VerifyEnvelope
                { veExitCode      = case code of { ExitSuccess -> 0; ExitFailure n -> n }
                , veSolverVerdict = sv
                , veVerdict       = vfs
                , veNested        = nfs })
            exitWith code
      -- 2. Emit .fq constraints + build ConstraintTable (v0.8.0: body VCs enabled)
      -- DIV-POST-WD-EVIDENCE-1: the imports whose post is proved give d >= 1.
      -- IMAGE-LIB-1: '--determinacy' builds the determinacy file beside the
      -- main one ('erDeterminacy'); the main .fq is the same either way.
      let emitOpts = defaultEmitOptions { emitBodyVCs = True, emitProvedCallees = importProvedFns _cache, emitDeterminacy = determinacy }
      -- ABSTRACTION-VERDICT-1: 'emitR0' is the emitter's own result. After the
      -- solver ran, 'emitR' (below) is the same result with each function the
      -- abstraction rule reclassified moved to the fallback lists; everything
      -- downstream of the solver reads 'emitR'.
      emitR0 <- emitFixpointWithCache emitOpts fp _cache retTypes stmts
      let fqText = erFQText emitR0
          table  = erConstraintTable emitR0
          skipped = erSkipped emitR0

      -- 3. Write .fq file
      --
      -- VERDICT-UNSTABLE-1: the default path is unique per SOURCE FILE, not per
      -- basename. It used to be @"/tmp/" <> takeBaseName fp <> ".fq"@, so two
      -- different files with the same basename shared one slot in /tmp and a
      -- concurrent pair raced between this write and the solver read below.
      -- Measured 2026-09-20: the census population carries 13 colliding
      -- basenames over 260 files, and 40 concurrent trials of a same-basename
      -- pair disagreed with their own isolated verdicts 40 times, 30 of them by
      -- reporting a REFUTED file SAFE and writing it a 'verified' sidecar.
      -- The tag hashes the ABSOLUTE path, so the same file keeps one stable slot
      -- and repeated runs do not accumulate files. An explicit '--fq-out' is
      -- unchanged: the caller named the path and owns the collision.
      --
      -- FQ-OUT-SPECIAL-1: the path is an output copy only. It is written by
      -- 'solveFQText' below (or, with no solver, on the solver-absent path),
      -- and the solver never reads it.
      tmpRoot <- llmllTempRoot
      fqPath <- fqPathFor tmpRoot mFqOut <$> makeAbsolute fp
      unless json $ do
        unless (null skipped) $
          TIO.putStrLn $ "   skipped (non-linear): " <> T.intercalate ", " skipped
        -- v0.8.0: report body-faithful and fallback functions
        unless (null (erBodyFaithfulFns emitR0)) $
          TIO.putStrLn $ "   body-faithful: " <> T.intercalate ", " (erBodyFaithfulFns emitR0)
        -- GENERICS-1 (verification step 7): the instantiation count, only for
        -- a program that declares or reaches a generic.
        when (gsDefinitions genStats > 0) $
          TIO.putStrLn $ "   generics: " <> tshow (gsDefinitions genStats) <> " definitions, "
            <> tshow (gsInstances genStats) <> " instances"
        unless (null (erBodyFallback emitR0)) $
          TIO.putStrLn $ "   body-fallback: " <> T.intercalate ", " (erBodyFallback emitR0)
        -- v0.8.0: surface diagnostics (path-limit warnings etc.)
        mapM_ (\d -> TIO.putStrLn $ "   ⚠️  " <> diagMessage d) (erDiagnostics emitR0)
        -- v0.9.0: report call-pre obligations
        unless (null (erCallPreFns emitR0)) $
          TIO.putStrLn $ "   call-pre obligations: " <> T.intercalate ", " (erCallPreFns emitR0)
        -- SHELL-CALL-PRE-1 Part 1: calls from a body with no body VC into a
        -- callee that declares a pre. No call-site obligation exists for them.
        let unchecked = allUncheckedCallPres _cache stmts (erBodyFaithfulFns emitR0)
        unless (null unchecked) $
          TIO.putStrLn $ "   call-pre unchecked: "
            <> T.intercalate ", " [ f <> " -> " <> c | (f, c) <- unchecked ]
        -- INT-1 (v0.10.8): report overflow-tainted body-faithful functions.
        unless (null (erOverflowTaintedFns emitR0)) $
          TIO.putStrLn $ "   overflow-tainted: " <> T.intercalate ", " (erOverflowTaintedFns emitR0)

      -- FQ-NAME-COLLIDE-1: a name collision the emitter could not attribute to
      -- a function. The solver may answer SAFE on it, so the file is not
      -- solved: exit 1, and no sidecar is written.
      let collisionErrs = [ d | d <- erDiagnostics emitR0
                              , diagSeverity d == SevError
                              , diagKind d == Just "fq-name-collision" ]
      unless (null collisionErrs) $ do
        if json
          then writeIORef envVerdict $ objectFields $
                 object [ "file" .= fp, "diagnostics" .= collisionErrs ]
          else mapM_ (\d -> TIO.putStrLn $ "ERROR: " <> diagMessage d) collisionErrs
        finishVerify (ExitFailure 1)

      -- v0.9.0 COMP-6 + INT-1 (v0.10.8): --strict-verified-core enforcement.
      -- Refuses both (a) functions that fell back from body-faithful verification
      -- and (b) body-faithful functions whose verified evidence is overflow-tainted
      -- (sound modulo the Int64 overflow gap at LLMLL.md §5.3.5). The two
      -- categories are mutually exclusive — overflow-taint is gated on
      -- body-faithful success — so a function appears in at most one list.
      -- AOC-B1 (LAMBDA-CALLPRE-STRICT-1, MAIN-CALLPRE-1,
      -- XMOD-STRICT-CALLPRE-1): (c) any reached call whose callee pre nothing
      -- checked ('allUncheckedCallPres': lambda and value uses, calls from a
      -- function with no body VC, def-main, reached imports) fails with cause
      -- 'call_pre_unchecked'. A caller already in this run's fallbacks is
      -- reported once, by the fallback entry.
      when strictCore $ do
        let fallbacks = erBodyFallback emitR0
            causes    = erBodyFallbackCauses emitR0  -- FALLBACK-REASON-CONST-1
            tainted   = erOverflowTaintedFns emitR0
            -- STRICT-XMOD-1: LLMLL.md §5.3 conjunct (d) across modules. A
            -- body-faithful function whose proof uses an imported contract that
            -- is not proved (asserted, tested, stale, or no sidecar) rests on an
            -- assumption. The fallback check above sees this run's entry emit
            -- only, so before this an imported fallback passed the gate.
            importDeps = importAssumedOf _cache stmts (erBodyFaithfulFns emitR0)
            -- NOPOST-CALLPRE-HEADLINE-1: a no-post fallback names the callees
            -- whose pre it calls unchecked. AOC-B1: the suffix reads entry
            -- callers only (an import or def-main edge never matches a
            -- fallback name) and leaves out the caller's own self-edge, so the
            -- message is the one it was before the list gained self-edges; the
            -- headline and the call-pre unchecked line name the self-edge.
            uncheckedS = allUncheckedCallPres _cache stmts (erBodyFaithfulFns emitR0)
            renderCause n c
              | c == FallbackNoPost
              , cs@(_:_) <- [ callee | (f, callee) <- uncheckedS, f == n, callee /= n ]
              = renderFallbackCause c <> "; call-pre unchecked: " <> T.intercalate ", " cs
              | otherwise = renderFallbackCause c
            errs :: [(T.Text, [T.Text], T.Text)]
            errs = [ ("fallback", fallbacks
                    , T.pack (show (length fallbacks))
                      <> " function(s) fell back from body-faithful verification: "
                      <> T.intercalate ", " [ n <> " (" <> renderCause n c <> ")" | (n, c) <- causes ])
                   | not (null fallbacks)
                   ]
                ++ [ ("overflow_tainted", tainted
                    , T.pack (show (length tainted))
                      <> " function(s) carry overflow-tainted verified evidence "
                      <> "(unbounded-Int arithmetic; clear via ?proof-required + Leanstral or wait for INT-2 unbounded `int`): "
                      <> T.intercalate ", " tainted)
                   | not (null tainted)
                   ]
                ++ [ ("import_assumed", map fst importDeps
                    , T.pack (show (length importDeps))
                      <> " function(s) depend on unproved imported contracts: "
                      <> renderVia importDeps)
                   | not (null importDeps)
                   ]
                ++ [ ("call_pre_unchecked", gateCallers
                    , T.pack (show (length uncheckedGate))
                      <> " call(s) are not checked against the callee's pre: "
                      <> T.intercalate ", " [ f <> " -> " <> c | (f, c) <- uncheckedGate ])
                   | not (null uncheckedGate)
                   ]
                -- GENERIC-UNINST-HEADLINE-1: a generic is verified per
                -- instance, so nothing checked one with no instance that owes a
                -- check ('unverifiedGenerics'). The gate refuses it.
                ++ [ ("generic_uninstantiated", genericUnverified
                    , tshow (length genericUnverified)
                      <> " generic(s) not verified (no call gives it a type), "
                      <> "call each once at a concrete type in this file to verify it: "
                      <> T.intercalate ", " genericUnverified
                      <> (case filter (`elem` gsUntypedUses genStats) genericUnverified of
                            [] -> ""
                            ns -> "; a use of " <> T.intercalate ", " ns <> " in this file has no known type: "
                                  <> "annotate the binding, or the def-main step, that it comes from"))
                   | not (null genericUnverified)
                   ]
            uncheckedGate = [ e | e@(f, _) <- uncheckedS, f `notElem` fallbacks ]
            -- distinct callers, first-occurrence order
            gateCallers = reverse $ foldl (\acc (f, _) -> if f `elem` acc then acc else f : acc)
                                          [] uncheckedGate
        unless (null errs) $ do
          -- TRUST-REPORT-GATE-1: the refusal nests under 'strict_errors'; the
          -- other keys stay verdict keys. 'solver_verdict' is 'not-run'.
          if json
            then do
             nest "strict_errors" . TL.toStrict . encodeToLazyText $
               [ object [ "cause" .= cause
                        , "fns"   .= fns
                        , "msg"   .= msg
                        ]
               | (cause, fns, msg) <- errs ]
             writeIORef envVerdict $ objectFields $
                   object $ ["file" .= fp]
                         ++ [ "fallback_causes" .= toJSON (Map.fromList [ (n, renderFallbackCause c) | (n, c) <- causes ]) | not (null causes) ]
                         -- FALLBACK-CENSUS-1: the census reads ONE shape on both
                         -- exit paths. A refused file exits here before the
                         -- solver runs, so without these keys the instrument
                         -- would see the body-faithful set only for files that
                         -- pass, which is the population it is measuring.
                         ++ [ "body_faithful" .= erBodyFaithfulFns emitR0
                            , "body_fallback" .= erBodyFallback emitR0
                            , "body_fallback_causes" .= toJSON (Map.fromList [ (n, renderFallbackCause c) | (n, c) <- causes ])
                            , "body_fallback_constructs" .= toJSON (Map.fromList (erFallbackConstructs emitR0))
                            , "fn_kinds" .= toJSON (fnKindMap stmts)
                            ]
            else mapM_ (\(_cause, _fns, msg) ->
                          TIO.putStrLn $ "ERROR: --strict-verified-core: " <> msg) errs
          finishVerify (ExitFailure 1)

      -- 4. Find liquid-fixpoint binary (installs as "fixpoint" or "liquid-fixpoint")
      mLF <- do
        a <- findExecutable "liquid-fixpoint"
        case a of
          Just _ -> return a
          Nothing -> findExecutable "fixpoint"
      case mLF of
        Nothing -> do
          -- No SMT backend on PATH: the proof did NOT run. Make this
          -- unmistakable -- a first-timer must not read silence as success
          -- -- and exit with a distinct non-zero code (3 = solver unavailable,
          -- distinct from 1 = refuted / strict-core). The .fq stub is still
          -- written so an expert can run fixpoint by hand.
          let reason = "liquid-fixpoint / z3 not found on PATH -- the proof did NOT run"
          writeFileUtf8 fqPath fqText
          if json
            then writeIORef envVerdict $ objectFields $
                   object [ "file" .= fp, "fq_file" .= fqPath
                           , "verified" .= False
                           , "solver_available" .= False
                           , "reason" .= (reason <> "; .fq written to " <> T.pack fqPath) ]
            else mapM_ TIO.putStrLn
                   [ ""
                   , "  ============================================================"
                   , "  !!  SOLVER NOT FOUND -- NOTHING WAS PROVEN"
                   , "  ============================================================"
                   , "  'llmll verify' needs liquid-fixpoint + z3 to discharge proofs."
                   , "  Neither was found on PATH, so the contract was NOT checked."
                   , "  (This is not a pass -- no proof ran.)"
                   , ""
                   , "  Install the backend locally:"
                   , "    stack install liquid-fixpoint   # provides the 'fixpoint' binary"
                   , "    brew install z3                 # (or apt-get install z3)"
                   , ""
                   , "  (.fq constraints written to " <> T.pack fqPath <> " for manual runs.)"
                     -- TRUST-REPORT-GATE-1 (design edge case 4): the saved
                     -- evidence is still readable, without a proof run.
                   , "  (To read saved evidence without the solver: llmll trust-report " <> T.pack fp <> ")"
                   , "  ============================================================"
                   ]
          -- v0.10 F8: obligation-report degradation (no solver → all status="open")
          when obligationReport $ do
            -- SIDECAR-ADMIT-1: staleness gate only. This path exits 3 (solver
            -- unavailable) whatever happens, so a contradiction exit would mask
            -- the more specific status. The render must still not show a tier
            -- the live source no longer supports.
            (sidecar, _stale, _contra) <- loadCheckedSidecar _cache verifyKe fp stmts Map.empty
            let trustRpt = buildTrustReport _cache trStmts sidecar
                reportText = assembleReport fp stmts _cache emitR0 Nothing trustRpt
            if json then nest "obligation_report" reportText else TIO.putStrLn reportText
          finishVerify (ExitFailure 3)   -- distinct: solver unavailable (proof did not run)

        Just lfBin -> do
          -- 5. Run liquid-fixpoint
          unless json $ TIO.putStrLn "   Running liquid-fixpoint ..."
          -- VERIFY-RPT-1 (Commit 2): invoke with '-q --json' so the verdict
          -- carries resolvable constraint ids. '-q' suppresses the human banner
          -- (otherwise the JSON line is ANSI-prefixed and banner-wrapped), and
          -- '--json' selects the structured envelope. 'parseFQOutcome' falls
          -- back to the text scrape when the envelope does not parse (a
          -- differently-built fixpoint, or a crash with no envelope), and
          -- requires the exit code to corroborate what the scrape claims.
          -- VERIFY-BUDGET-1: through the guard. A run over the memory or time
          -- limit is stopped and reads 'FQResourceLimit'.
          -- FQ-OUT-SPECIAL-1: the solver reads a private temp file, and its
          -- answer counts only if it checked every emitted constraint. The
          -- '--fq-out' / default path gets a copy, which nothing reads back. A
          -- copy that cannot be written is a warning, not a failure: the
          -- verify exit law lets '--fq-out' change no exit but 4.
          (fqResultRaw, copyFails) <-
            solveFQText lfBin (length (fqConstraints (erFQFile emitR0))) fqText [fqPath]
          case lookup fqPath copyFails of
            Nothing  -> unless json $ TIO.putStrLn $ "   .fq written to " <> T.pack fqPath
            Just err -> let msg = "⚠️  .fq not written to " <> T.pack fqPath <> ": " <> err
                        in if json then TIO.hPutStrLn stderr msg
                                   else TIO.putStrLn ("   " <> msg)
          -- MUL-VAR-1 ("Four callers"): the native recheck of each
          -- product-marked failing id runs first. An id whose model it
          -- validated loses the product mark, so the rule below reads it as
          -- complete (refuted); every other answer keeps the mark.
          (avOut, recheckAnswers) <- recheckVerdict emitR0 fqResultRaw
          -- IMAGE-LIB-1 (Part D, "Exact posts"): one more solver run, on the
          -- determinacy file, only under '--determinacy' and only when the main
          -- run gave an answer over every constraint. Its answer changes no
          -- verdict, exit code, sidecar or artifact: it is read once, by
          -- 'exactPostsOf', for the 'post_exact' key. 'Nothing' (not run) reads
          -- as not exact.
          detAnswer <- case erDeterminacy emitR0 of
            Just (detFile, owners)
              | determinacy, not (Map.null owners), mainFinished fqResultRaw -> do
                  (r, _) <- solveFQText lfBin (length (fqConstraints detFile)) (emitFQFile detFile) []
                  pure (Just r)
            _ -> pure Nothing
          let -- VERDICT-UNSTABLE-1: the exit code is part of the verdict. A
              -- solver that died must not be reported as a refutation.
              -- ABSTRACTION-VERDICT-1 (byte-io-proposal Rev 2, Part 0, clause
              -- 2): an UNSAFE answer whose every failing constraint of a
              -- function holds two or more call results of one callee is not a
              -- disproof. Those functions fall back ('emitR'), their ids leave
              -- the verdict ('fqResult'), and every reader below sees the
              -- effective verdict. Only the proof artifact keeps the raw one,
              -- because its replay re-runs the stored .fq.
              fqResult = aoResult avOut
              emitR    = aoEmit avOut
              -- MUL-VAR-1 (finding F11): each with its construct, so a product
              -- prints abstraction:nonlinear:*, never abstraction:app: with no
              -- callee.
              abstractionFns = aoAbstractionConstructs avOut
              -- CALLEE-POST-UNASSUMED-1: the functions the same rule moved
              -- because a failing constraint holds a call whose callee post
              -- was not assumed.
              unassumedFns   = aoUnassumed avOut
              -- CLAUSE-WELLDEF-1: the functions the same rule moved because only
              -- a definedness obligation failed, over marked hypotheses.
              welldefFns     = aoWelldefUnproved avOut
              -- BYTES-TABULATE-1: the functions the generator rule moved.
              tabulateFns    = aoTabulateUnverified avOut
              -- VERIFY-RPT-1 (Commit 4): refuted functions = body-faithful fns
              -- named by the constraint-table origin of each unsafe id.
              bodyFaithfulSet = Set.fromList (erBodyFaithfulFns emitR)
              unsafeOrigins = case fqResult of
                FQUnsafe ids -> [ o | i <- ids, Just o <- [Map.lookup i table] ]
                _            -> []
              -- REC-DESCENT (v0.14.25): partition the unsafe origins by clause.
              -- A failing well-foundedness ("decreases") or strict-descent
              -- ("descent") constraint is measure-not-decreasing — the DECLARED
              -- measure is unfit — NOT refuted (the postcondition is not
              -- disproved). Kept out of 'refutedSet' so a pure measure failure is
              -- never mislabeled 'refuted'. Both are hard exit-1 (FQUnsafe).
              -- CLAUSE-WELLDEF-1 (§4.4 rule 1): the three hard markers come
              -- from the verdict layer, which counts complete failing ids only,
              -- by partition. A marked id never sets one (V14, V14b).
              -- 'ill-defined' needs no body VC: a `wd-pre` id does not read the
              -- body (V12).
              measureNotDecreasingSet = aoMeasureBad avOut
              refutedSet = aoRefuted avOut
              -- IMAGE-LIB-1: the exact-post answer of each body-faithful,
              -- unrefuted function of this module. Applied only under
              -- '--determinacy' ('withExact'), at the '--trust-report' renders.
              exactPosts = exactPostsOf
                             [ n | n <- erBodyFaithfulFns emitR, not (Set.member n refutedSet) ]
                             (maybe Map.empty snd (erDeterminacy emitR0)) detAnswer
              withExact = if determinacy then markExactPosts exactPosts else id
              illDefinedSet = aoIllDefined avOut
              -- REC-DESCENT Phase 3: the descent-discharged (total-correctness) set.
              -- Extracted to 'ObligationAssembly.descentDischargedFns' (testable): a
              -- cyclic SCC discharges only on SAFE AND when every member is measured,
              -- body-faithful, AND the SCC has UNIFORM measure arity. The uniform-arity
              -- gate is load-bearing — a mixed-arity mutual SCC emits no descent
              -- constraints (equal-length gate), so its SAFE is vacuous and it must NOT
              -- discharge (professor ruling (b); see the function's haddock).
              descentDischargedSet =
                descentDischargedFns stmts (erMeasuredFns emitR) bodyFaithfulSet
                  (case fqResult of { FQSafe -> True; _ -> False })
              -- HEADLINE-TERM-1: functions whose proof holds only if a function
              -- they reach terminates, over the whole program (entry + imports).
              termClosure = termClosureOf _cache stmts descentDischargedSet
              -- TRUST-CC-1: the per-function 'body_fallback' marker, from THIS
              -- run's emit result. Suppress 'no-post' and 'unfilled-hole': both
              -- mean no proof goal was lost, so the marker would misdescribe the
              -- function (proposal §7 cases 2 and 3). The constructs come from
              -- SHELL-FALLBACK-SILENT-1's closed label set; a cause with no
              -- recorded construct renders the cause alone.
              bodyFallbackMarks = Map.fromList
                [ (n, (renderFallbackCause c, fromMaybe [] (lookup n (erFallbackConstructs emitR))))
                | (n, c) <- erBodyFallbackCauses emitR
                , c /= FallbackNoPost
                , c /= FallbackHole ]

              -- TRUST-AXIOM: the per-def sealed-builtin axiom sets, persisted so
              -- a CALLER can name what a callee's evidence rests on. The caller's
              -- own run never emits the callee's body VC, so the sidecar is the
              -- only place this can come from.
              builtinAxiomMap = Map.fromList
                [ (n, map baBuiltin axs) | (n, axs) <- erBuiltinAxioms emitR ]

              -- TRUST-AXIOM: what the IMPORTED modules recorded, keyed by both
              -- the bare and the qualified name, because a trust dependency is
              -- named qualified and a sidecar keys bare. 'Nothing' is preserved
              -- rather than flattened to an empty list: it means the callee's
              -- sidecar predates the disclosure, which the report must say.
              recordedAxiomMap = Map.fromList $ concat
                [ [ (bare, entry), (T.intercalate "." (mePath menv ++ [bare]), entry) ]
                | menv <- Map.elems _cache
                , bare <- case meBuiltinAxioms menv of
                            Just m  -> Map.keys m
                            Nothing -> [ n | (n, _) <- Map.toList (meContractStatus menv) ]
                , let entry = fmap (Map.findWithDefault [] bare) (meBuiltinAxioms menv) ]

          -- EMIT-DIAG-JSON: fold the EMITTER's diagnostics into the report.
          -- 'fqResultToReport' builds the payload from the solver result alone, so
          -- every warning raised during constraint emission (the >4096-path fallback,
          -- W-DECREASES-UNUSED, W-DECREASES-LEX, ...) was printed to stdout at the
          -- human-output site above and then dropped from '--json'. Agents read the
          -- JSON, and LLMLL's stated primary consumer is an agent, so those warnings
          -- were invisible to the audience they matter most to. Emitter diagnostics are
          -- warnings, never errors, so prepending them cannot flip 'reportSuccess':
          -- the verdict still routes through the 'FQVerifyResult' constructor.
          let report0 = fqResultToReportWD fp table (aoReportCtx avOut) fqResult
              report  = report0
                { reportDiagnostics = erDiagnostics emitR ++ reportDiagnostics report0 }

          -- ABSTRACTION-VERDICT-1: the 'body-faithful:' line printed before the
          -- solver named these functions, so say that they fell back, and print
          -- the W-BODY-FALLBACK warning the verdict layer added.
          -- CALLEE-POST-UNASSUMED-1: the same for the second cause.
          -- CLAUSE-WELLDEF-1: the hard marker and the third cause, the same way.
          unless (json || Set.null illDefinedSet) $
            TIO.putStrLn $ "   ill-defined: " <> T.intercalate ", " (Set.toList illDefinedSet)
          unless (json || (null abstractionFns && null unassumedFns && null welldefFns && null tabulateFns)) $ do
            unless (null welldefFns) $
              TIO.putStrLn $ "   clause-welldef fallback: "
                <> T.intercalate ", " [ f <> " (" <> c <> ")" | (f, c) <- welldefFns ]
            unless (null abstractionFns) $
              TIO.putStrLn $ "   abstraction fallback: "
                <> T.intercalate ", " [ f <> " (" <> c <> ")" | (f, c) <- abstractionFns ]
            unless (null unassumedFns) $
              TIO.putStrLn $ "   callee-post fallback: "
                <> T.intercalate ", " [ f <> " (" <> postUnassumedConstruct g <> ")" | (f, g) <- unassumedFns ]
            unless (null tabulateFns) $
              TIO.putStrLn $ "   tabulate-gen fallback: "
                <> T.intercalate ", " [ f <> " (" <> tabulateGenConstruct g <> ")" | (f, g) <- tabulateFns ]
            mapM_ (\d -> TIO.putStrLn $ "   ⚠️  " <> diagMessage d)
                  (drop (length (erDiagnostics emitR0)) (erDiagnostics emitR))

          -- VERIFY-HEADLINE-1: the proved set behind the SAFE headline and the
          -- '--json' counts. Pure over this run's emit result and the source.
          let headline = headlineCounts (cacheAwareAliasMap stmts _cache) retTypes
                                        stmts (erBodyFaithfulFns emitR)
                                        termClosure
                                        (Map.fromList (importAssumedOf _cache stmts (erBodyFaithfulFns emitR)))
                                        genericUnverified
              -- NOPOST-CALLPRE-HEADLINE-1: the calls whose callee pre nothing
              -- checked. Post-solver 'emitR', so a function the abstraction
              -- rule moved out of body-faithful counts as unchecked.
              uncheckedH = allUncheckedCallPres _cache stmts (erBodyFaithfulFns emitR)
          -- TRUST-REPORT-GATE-1 (design §3.3): the verdict is known, so record it
          -- now. Every exit below prints it in the one envelope. The keys are the
          -- pre-v0.30.0 verdict object's, in the same order: the report's, then
          -- the body-faithful metadata ('solver_verdict' moves to the head).
          writeIORef envSolver (case fqResult of
                                  FQSafe     -> "safe"
                                  FQUnsafe _ -> "refuted"
                                  FQError _  -> "error"
                                  FQResourceLimit _ -> "resource-limit")
          let -- v0.8.0: augment JSON with body-faithful metadata
              bodyMetaV = object $
                [ "body_faithful" .= erBodyFaithfulFns emitR
                , "body_fallback" .= erBodyFallback emitR
                  -- FALLBACK-REASON-CONST-1: the per-function cause, the histogram source
                , "body_fallback_causes" .= toJSON (Map.fromList [ (n, renderFallbackCause c) | (n, c) <- erBodyFallbackCauses emitR ])
                  -- FALLBACK-CENSUS-1: which constructs refused a contract clause,
                  -- and which functions the ratio's denominator may count.
                , "body_fallback_constructs" .= toJSON (Map.fromList (erFallbackConstructs emitR))
                , "fn_kinds" .= toJSON (fnKindMap stmts)
                  -- VERDICT-UNSTABLE-1: 'success' cannot tell a refutation
                  -- from a solver that produced no verdict. Both are false,
                  -- so every consumer reading 'success' alone reported a
                  -- dead solver as a refutation. 'scripts/fallback_census.py'
                  -- did exactly that. This field carries the distinction;
                  -- 'success' keeps its meaning so no consumer breaks.
                , "solver_verdict" .= (case fqResult of
                    FQSafe     -> "safe"    :: T.Text
                    FQUnsafe _ -> "refuted"
                    FQError _  -> "error"
                    FQResourceLimit _ -> "resource-limit")
                ]
                -- ABSTRACTION-VERDICT-1: an optional verdict key, present only
                -- when the rule reclassified a function ('solver_verdict' is
                -- the effective verdict).
                -- VERIFY-BUDGET-1: present only when the guard stopped the solver.
                ++ [ "resource_limit" .= resourceStopValue s | FQResourceLimit s <- [fqResult] ]
                ++ [ "abstraction_fallback" .= object
                       [ K.fromText f .= c | (f, c) <- abstractionFns ]
                   | not (null abstractionFns) ]
                -- CALLEE-POST-UNASSUMED-1: the twin key for the second cause,
                -- present only when non-empty.
                ++ [ "post_unassumed_fallback" .= object
                       [ K.fromText f .= postUnassumedConstruct g | (f, g) <- unassumedFns ]
                   | not (null unassumedFns) ]
                -- CLAUSE-WELLDEF-1: the hard marker (a list of names) and the
                -- third cause (name to construct), each present only when
                -- non-empty. 'solver_verdict' stays "refuted" on any kept
                -- UNSAFE id, the measure-not-decreasing precedent.
                ++ [ "ill_defined" .= Set.toList illDefinedSet | not (Set.null illDefinedSet) ]
                ++ [ "welldef_unproved" .= object
                       [ K.fromText f .= c | (f, c) <- welldefFns ]
                   | not (null welldefFns) ]
                -- GENERICS-1 (verification step 7): the JSON twin of the
                -- count line, only when a generic is declared or reached, so
                -- every other program's verdict object is unchanged.
                ++ [ "generics" .= object
                       [ "definitions"    .= gsDefinitions genStats
                       , "instances"      .= gsInstances genStats
                       , "per_definition" .= object [ K.fromText n .= c | (n, c) <- gsPerDefinition genStats ]
                       ]
                   | gsDefinitions genStats > 0 ]
                -- VERIFY-HEADLINE-1: what the SAFE verdict proved. Emitted on
                -- SAFE only: the proved set is defined over a solver pass, and
                -- a refuted or crashed run proved nothing it could name.
                ++ (case fqResult of
                      FQSafe ->
                        -- CALLPRE-HEADLINE-JSON-1: 'all_proved' agrees with
                        -- the text check mark ('safeHeadlineLines'), so an
                        -- unchecked call-pre clears it, and the edges are
                        -- named (always present on SAFE; empty when none).
                        [ "all_proved"       .= (headlineAllProved headline && null uncheckedH)
                        , "call_pre_unchecked" .= [ object ["caller" .= f, "callee" .= c] | (f, c) <- uncheckedH ]
                          -- GENERIC-UNINST-HEADLINE-1: always present on SAFE;
                          -- a non-empty list clears 'all_proved'.
                        , "generic_unverified" .= hcGenericUnverified headline
                        , "proved_count"     .= length (hcProved headline)
                        , "contracted_count" .= length (hcContracted headline)
                        , "assumed_fns"      .= hcAssumed headline
                          -- HEADLINE-TERM-1 / STRICT-XMOD-1: proved, but only if
                          -- a reached function terminates / an import holds.
                        , "termination_assumed_fns" .= viaJson (hcTermAssumed headline)
                        , "import_assumed_fns"      .= viaJson (hcImportAssumed headline)
                        ]
                      _ -> [])
          when json $ writeIORef envVerdict (objectFields (toJSON report) ++ objectFields bodyMetaV)

          -- v0.10: --obligation-report (runs regardless of SAFE/UNSAFE). The
          -- embedded trust report is refuted-marked. Under
          -- '--strict-verified-core' do not exit here — fall through to the
          -- post-solver gate so a refuted result fails closed.
          when obligationReport $ do
            (oblSidecar, _stale, oblContra) <- loadCheckedSidecar _cache verifyKe fp stmts bodyFallbackMarks
            let trustRpt = markTerminationAssumed termClosure $ markGroundFacts (erGroundFactFamilies emitR) (markInheritedAxioms recordedAxiomMap (markBuiltinAxioms (erBuiltinAxioms emitR) (markBodyFallback bodyFallbackMarks (markDescentDischarged (withImportDischarge _cache descentDischargedSet) (markMeasureNotDecreasing measureNotDecreasingSet (markIllDefined illDefinedSet (markRefuted refutedSet (buildTrustReport _cache trStmts oblSidecar))))))))
                -- CALL-RESULT-MARK-1 (H4): the report cites only the
                -- failing ids that carry no mark.
                reportText = assembleReport fp stmts _cache emitR (Just (aoCitedResult avOut)) trustRpt
            if json then nest "obligation_report" reportText else TIO.putStrLn reportText
            -- VERIFY-RPT-1 (Commit 4): exit on the solver verdict, not
            -- unconditionally — a refuted file must fail closed even via the
            -- obligation-report view. Under '--strict-verified-core' fall through
            -- to the post-solver gate instead.
            unless strictCore $ do
              -- SIDECAR-ADMIT-1: escalate from success only, so a refuted file
              -- keeps its own exit code.
              when (fqExitCode fqResult == ExitSuccess) (contradictionExit json finishVerify oblContra)
              finishVerify (fqExitCode fqResult)

          -- PROOF-ARTIFACT: emit the unified, replayable record (additive, informational).
          case mProofArtifact of
            Nothing -> pure ()
            Just paPath -> do
              -- SIDECAR-ADMIT-1: this read happens BEFORE the SAFE sidecar write
              -- below, so it consumes the previous run's tiers. That ordering is
              -- what lets the artifact kernel see a stale positive tier beside
              -- this run's fallback mark; both read-side passes now run first, so
              -- the kernel refuses only what neither pass could repair.
              (paSidecar, _stale, paContra) <- loadCheckedSidecar _cache verifyKe fp stmts bodyFallbackMarks
              meta      <- captureSolverMeta lfBin
              srcHash   <- sourceHashOf fp
              let paTrust = markTerminationAssumed termClosure $ markGroundFacts (erGroundFactFamilies emitR) (markInheritedAxioms recordedAxiomMap (markBuiltinAxioms (erBuiltinAxioms emitR) (markBodyFallback bodyFallbackMarks (markDescentDischarged (withImportDischarge _cache descentDischargedSet) (markMeasureNotDecreasing measureNotDecreasingSet (markIllDefined illDefinedSet (markRefuted refutedSet (buildTrustReport _cache trStmts paSidecar))))))))
              -- ABSTRACTION-VERDICT-1: the artifact records the RAW solver
              -- result, because 'classifyReplay' re-runs the stored .fq and
              -- compares the raw answer; the functions come from 'emitR'.
              case buildProofArtifact fp srcHash meta fqResultRaw emitR paTrust of
                -- SIDECAR-ADMIT-1: the kernel is now the LAST defence, not the
                -- only one. 'loadCheckedSidecar' has already demoted a tier this
                -- run contradicts, so 'paTrust' no longer mints a positive tier
                -- beside a fallback reason and the artifact is written with
                -- honest tiers instead of being withheld. A 'Left' here means a
                -- contradiction neither read-side pass could reach, so it keeps
                -- the refusal. Both branches now reach a '--json' caller: the
                -- message used to be printed under 'unless json'.
                Left e   -> do
                  let m = "   proof-artifact NOT written (internal inconsistency): " <> renderLaunderError e
                  if json then hPutStrLn stderr (T.unpack m) else TIO.putStrLn m
                Right pa -> do
                  BL.writeFile paPath (encode pa)
                  unless json $ TIO.putStrLn ("   proof-artifact written to " <> T.pack paPath)
              -- SIDECAR-ADMIT-1: the artifact command holds both inputs, so a
              -- contradiction it detected must not report success.
              when (fqExitCode fqResult == ExitSuccess) (contradictionExit json finishVerify paContra)

          -- 6. Report (text mode). TRUST-REPORT-GATE-1: under '--json' the verdict
          -- object was recorded in the envelope above; nothing prints here.
          -- VERIFY-NOVERDICT-HEADLINE-1: every non-SAFE result ends with one
          -- headline line (REFUTED, SOLVER ERROR or NO VERDICT), text mode only.
          let printNonSafeHeadline =
                mapM_ TIO.putStrLn (nonSafeHeadline fp (Set.toList refutedSet) fqResult)
          unless json $ case fqResult of
              FQSafe ->
                mapM_ TIO.putStrLn (safeHeadlineLines fp headline uncheckedH)
              FQUnsafe kept -> do
                mapM_ (TIO.putStrLn . formatDiagnostic) (reportDiagnostics report)
                -- MUL-VAR-1 ("Messages", Refuted): a refutation the native
                -- recheck validated prints its model, in this form only.
                mapM_ (\vals -> TIO.putStrLn ("   " <> counterexampleLine vals))
                      [ vals | (i, RValidated vals) <- recheckAnswers, i `elem` kept ]
                -- v0.4: --obligations mode
                when obligations $ do
                  oblSidecar <- loadVerified fp
                  let trustRpt = buildTrustReport _cache trStmts oblSidecar
                      oblSugs  = mineObligations table (aoCitedResult avOut) trustRpt stmts  -- CALL-RESULT-MARK-1 (H4)
                  TIO.putStr (formatObligations oblSugs)
                -- VERIFY-NOVERDICT-HEADLINE-1: the arm's last line.
                printNonSafeHeadline
              FQError e -> do
                TIO.putStrLn $ "ERROR: liquid-fixpoint: " <> e
                printNonSafeHeadline
              FQResourceLimit stop -> do
                mapM_ TIO.putStrLn
                  [ ""
                  , "  ============================================================"
                  , "  !!  STOPPED AT RESOURCE LIMIT -- NOTHING WAS PROVEN"
                  , "  ============================================================"
                  , "  " <> resourceStopText stop
                  , "  ============================================================"
                  ]
                printNonSafeHeadline
          -- TRUST-REPORT-GATE-1 (design §3.3): '--obligations' nests under
          -- 'obligation_suggestions'. The JSON emit used to sit inside the
          -- text-mode branch, so '--json --obligations' printed no suggestions.
          when (json && obligations) $ case fqResult of
            FQUnsafe _ -> do
              oblSidecar <- loadVerified fp
              let trustRpt = buildTrustReport _cache trStmts oblSidecar
              nest "obligation_suggestions" (formatObligationsJson (mineObligations table fqResult trustRpt stmts))
            _ -> pure ()

          -- v0.3: write .verified.json sidecar on SAFE; return provenCS so the
          -- CDP block below can derive the verifMap oracle without a disk re-read.
          (provenCS, writtenCS) <- case fqResult of
            FQSafe -> do
              let writeKe             = verifyKe
                  bodyFaithfulSet     = Set.fromList (erBodyFaithfulFns emitR)
                  -- INT-1 (v0.10.8): functions whose body-faithful evidence carries
                  -- unbounded-Int arithmetic. Strict-verified-core refuses these;
                  -- non-strict consumers see the flag on the per-clause record.
                  overflowTaintedSet  = Set.fromList (erOverflowTaintedFns emitR)
                  -- v0.8.1b: Post gets DLVerified only when body-faithful VC
                  -- was emitted and solver returned SAFE. This means the solver
                  -- checked: P ∧ (result = ⟦body⟧) ⇒ Q.
                  -- Pre remains DLAsserted: preconditions are caller assumptions,
                  -- not function-side proof obligations. Call-site VCs are a v0.9 item.
                  provenCS = Map.fromList
                    [ (n, ContractStatus
                        { csPre  = fmap (const (EvidenceRecord DLAsserted False (contractPreSource c) [] False Nothing Nothing False Nothing False (map pcSource (contractPreClauses c))))
                                       (contractPre c)
                            -- Pre remains asserted: no call-site VCs in v0.8.1b
                        , csPost = if Set.member n bodyFaithfulSet
                                   then let tainted = Set.member n overflowTaintedSet
                                            -- ADMIT-VERIFIED (Option 2, §6, soundness (iii)):
                                            -- stamp a hash over canonical (body, pre, post) +
                                            -- semantics tag on body-faithful SAFE post evidence.
                                            -- Untainted only — a tainted verdict is never
                                            -- admissible, so it carries no admission hash.
                                            hash = if tainted
                                                   then Nothing
                                                   -- HASH-PRE-ASYM: the evidence key, from the same
                                                   -- KeyEnv the emitter read ('LLMLL.EvidenceKey').
                                                   else snd <$> evidenceKey writeKe (Set.member n descentDischargedSet) s
                                        in fmap (const (EvidenceRecord (DLVerified "liquid-fixpoint") True (contractPostSource c) [] tainted Nothing Nothing False hash (Set.member n descentDischargedSet) (map pcSource (contractPostClauses c))))
                                                (contractPost cAug)
                                   else fmap (const (EvidenceRecord DLAsserted False (contractPostSource c) [] False Nothing Nothing False Nothing False (map pcSource (contractPostClauses c))))
                                             (contractPost cAug)
                            -- Post verified only when body-faithful VC succeeded
                        , csAssumptions = []  -- v0.8.1b: deferred to v0.9
                        })
                    | s <- stmts
                    , Just (n, _, mRet, c, _body) <- [normalizeDefStmt s]
                    -- DEF-RET Unit 2: fold the return refinement into the effective
                    -- post so it is credited (csPost) and covered by the staleness
                    -- hash. Post-only (the pre-side NIW hole is a separate ticket).
                    , let cAug = augmentContractPost (buildAliasMap stmts) mRet c
                    , contractPre c /= Nothing || contractPost cAug /= Nothing
                    ]
              -- TRUST-PRE (Part 2): persist the caller-obligation axis alongside
              -- the verified evidence. A 'requires' is a static contract
              -- property (it cannot go stale like the solver verdict), so unlike
              -- 'refuted' it IS persisted. The axis is computed by the trust
              -- report over the live source + the just-proven sidecar, then
              -- flattened to the shared '{fn, requires}' JSON shape.
              --
              -- TRUST-REPORT-GATE-1 (§3.5): the write keeps the non-solver
              -- evidence that still describes the live function. 'tested'
              -- records from the pre-run sidecar are kept when a witness is live
              -- and carries the live evidence key ('carryForwardTested'); this
              -- run's solver records take precedence by 'mergeCS' (verified over
              -- tested, tested over asserted). A post with an untainted Leanstral
              -- proof whose obligation hash matches the live one is written as
              -- 'verified-lean' on every SAFE write, not only under '--leanstral'.
              wLeanCache <- loadProofCache fp
              let validTested    = carryForwardTested _cache verifyKe stmts entrySidecarRaw
                  written        = upgradeLeanstralPosts liveOblHashes wLeanCache
                                     (Map.unionWith mergeCS provenCS validTested)
                  obReport       = buildTrustReport _cache trStmts written
                  obligationJson = concatMap (map callerObligationJson . teCallerObligations)
                                             (trEntries obReport)
              saved <- saveVerifiedWithAxioms fp written obligationJson builtinAxiomMap
              case saved of
                Left err -> reportNotSaved err
                  "the results of this run are not saved, so an import or a later report reads the earlier file, or none"
                Right () -> unless json $
                  TIO.putStrLn $ "   .verified.json written to " <> T.pack (verifiedPath fp)
              -- 'provenCS' (this run's solver records only) stays the CDP
              -- oracle below, unchanged; 'written' is what is on disk.
              pure (provenCS, written)
            -- STOP-SIDECAR-1: a run stopped at a resource limit proved nothing
            -- and refuted nothing, so it leaves the sidecar as it was. Before
            -- this case, a stop fell into the branch below as an unattributed
            -- result and demoted every positive record of the file.
            FQResourceLimit _ -> pure (Map.empty, Map.empty)
            -- HASH-PRE-ASYM S4: a run that did not end SAFE keeps no positive
            -- record it contradicted. Refuted constraints name their functions
            -- through the constraint table; anything unattributed (an empty id
            -- list, an id with no origin, a solver error) demotes every function.
            _ -> do
              let refutedFns = case fqResult of
                    FQUnsafe ids@(_:_)
                      | Just fns <- mapM (\i -> coFunction <$> Map.lookup i (erConstraintTable emitR)) ids
                      -> Just (Set.fromList fns)
                    _ -> Nothing
              demotion <- demotePositiveRecords fp refutedFns
              case demotion of
                Left (err, kept, gone) -> reportNotSaved err $ T.intercalate "; " $
                  [ "the old verified record is still there for " <> T.intercalate ", " kept
                  | not (null kept) ]
                  ++ [ "the file can be damaged, and has no verified record for " <> T.intercalate ", " gone
                     | not (null gone) ]
                Right demoted -> unless (json || null demoted) $
                  TIO.putStrLn $ "   .verified.json: positive records demoted to asserted: "
                    <> T.intercalate ", " demoted
              pure (Map.empty, Map.empty)

          -- v0.3.5: Weakness check — only runs on SAFE results
          case fqResult of
            FQSafe | weaknessCheck -> do
              unless json $ TIO.putStrLn "   Running weakness check ..."
              let candidates = generateWeaknessCandidates gm stmts
                  typeDefs   = [s | s@STypeDef{} <- stmts]
              weakDiags <- fmap concat $ mapM (checkWeaknessCandidate gm lfBin json typeDefs) candidates
              unless json $
                if null weakDiags
                  then TIO.putStrLn "   No spec weaknesses detected."
                  else do
                    TIO.putStrLn $ "   ⚠ " <> tshow (length weakDiags) <> " spec weakness(es) detected:"
                    mapM_ (TIO.putStrLn . ("   " <>) . formatDiagnostic) weakDiags
              -- TRUST-REPORT-GATE-1 (design §3.3): nests under 'weakness'. Recorded
              -- whenever the check ran, with an empty list when it found nothing,
              -- so a consumer can tell "checked, none" from "not checked".
              when json $ do
                let weakJson = object
                      [ "file" .= fp
                      , "weakness_check" .= True
                      , "weaknesses" .= map (\d -> object
                          [ "kind" .= diagKind d
                          , "message" .= diagMessage d
                          , "suggestion" .= diagSuggestion d
                          ]) weakDiags
                      ]
                nest "weakness" (TL.toStrict (encodeToLazyText weakJson))
            _ -> pure ()

          -- LT-CDP (v0.11): contract discriminative power — runs on SAFE results.
          -- CDPScopeCoreOnly: §8 gate PASSED (Outcome 0, 2026-05-28, postmortem-004);
          -- only def (strict-core) form is measured. def-shell and legacy def-logic
          -- forms emit WarnDefShellOutOfScope entries.  Per
          -- 'v0.11-cross-proposal-rollback-discipline.md' §2.1.
          -- The CDP result map is threaded into the trust report via
          -- 'buildTrustReportWithCDP' when '--trust-report --json' is also requested;
          -- otherwise it surfaces as a stdout summary block.
          cdpResults <- case (fqResult, cdpFlag) of
            (FQSafe, True) -> do
              unless json $ TIO.putStrLn "   Running CDP measurement (LT-CDP v0.11) ..."
              let cdpTypeDefs = [s | s@STypeDef{} <- stmts]
                  runOneCandidate wc = checkCDPCandidate gm lfBin cdpTypeDefs wc
                  verifMap = if trustReport
                        then Map.map (\cs ->
                                case csPost cs of
                                  Just er -> case erDisplayLevel er of
                                    DLVerified _        -> True
                                    DLVerifiedLean _    -> True
                                    -- TRUST-CC-1: 'DLContractChecked' used to
                                    -- answer True here, so a hand-written
                                    -- ':trust ... contract-checked' fed the CDP
                                    -- disambiguation as solver-backed evidence.
                                    -- The tier is retired; the surface is gone.
                                    _                   -> False
                                  Nothing -> False)
                              provenCS
                        else Map.empty
              unless trustReport $
                hPutStrLn stderr
                  "Note: --cdp without --trust-report: WarnSpecInconsistentOrUnproven used conservatively \
                  \for all zero-satisfying functions; pass --trust-report to enable \
                  \WarnSpecTooTightForOmega disambiguation."
              results <- computeCDPFor gm CDPScopeCoreOnly runOneCandidate verifMap stmts
              -- Module-level over-annotation diagnostic (proposal Risk #3).
              let intentRatio = overAnnotationRatio stmts
              when (intentRatio > overAnnotationThreshold) $
                unless json $ TIO.putStrLn $
                  "   ⚠ over-annotation-warning: "
                  <> T.pack (showFFloat (Just 1) (intentRatio * 100) "")
                  <> "% of contracted functions carry (spec-entropy :intentional); threshold is "
                  <> T.pack (showFFloat (Just 0) (overAnnotationThreshold * 100) "") <> "%"
              -- Non-JSON human summary: one line per measured function.
              unless json $ do
                let scored = Map.toAscList results
                if null scored
                  then TIO.putStrLn "   No contracted functions in scope for CDP."
                  else do
                    TIO.putStrLn $ "   CDP measured " <> tshow (length scored) <> " function(s):"
                    -- CDP deep-dive Rev 5 (item 2): the typed flag is the
                    -- headline (per the professor's flag-not-score
                    -- recommendation), the graded score is parenthetical and
                    -- shown only when it exists — no more "score=undefined"
                    -- leading a line that a warning already fully explains.
                    mapM_ (\(n, r) -> TIO.putStrLn $
                            "   " <> n <> ": "
                            <> (if null (cdpWarnings r)
                                  then ""
                                  else "[" <> T.intercalate ", " (map cdpWarningLabel (cdpWarnings r)) <> "] ")
                            <> maybe
                                 (tshow (cdpSatisfyingCount r) <> "/" <> tshow (cdpCandidateCount r) <> " reliable candidates")
                                 (\s -> "score=" <> T.pack (showFFloat (Just 3) s "")
                                        <> " (" <> tshow (cdpSatisfyingCount r) <> "/" <> tshow (cdpCandidateCount r) <> " candidates satisfy)")
                                 (cdpScore r)
                         ) scored
              pure results
            _ -> pure Map.empty

          -- --strict-verify: the spec-coverage early exit (line ~1159) was
          -- deferred (specCoverage && strictVerify) so weakness-check/cdp
          -- could run first on the SAFE result. Print the trailing coverage
          -- section from whichever exit point below is actually taken —
          -- '--cdp'/'--trust-report' combinations exit at more than one site.
          -- TRUST-REPORT-GATE-1: '--spec-coverage' always renders here now (the
          -- early exit is gone), on every post-solver exit ('postSolverExit'),
          -- refuted runs included (design edge case 2).
          let printDeferredCoverage = when specCoverage $ do
                -- COVERAGE-TIER (F-1982-1): the solver has run and written the
                -- sidecar; classify tiers on it (staleness-gated) via the trust
                -- report's headline levels, so the trailing coverage section
                -- agrees with the trust report printed alongside it — not the
                -- prior 'Map.empty' (every function 'asserted').
                covSidecarRaw <- loadVerified fp
                let (covSidecar, _) = downgradeStaleVerifiedSidecarIn _cache verifyKe stmts covSidecarRaw
                    covTrust = buildTrustReport _cache trStmts covSidecar
                    covLevels = Map.fromList [ (teName e, l)
                                             | e <- trEntries covTrust
                                             , Just l <- [entryHeadlineLevel e] ]
                    -- GENERIC-CALL-UNCHECKED-1: 'trStmts', as 'doSpecCoverage'
                    -- reads: a generic with no instance is counted.
                    coverageReport = runCoverageWithLevels trStmts covSidecar covLevels
                if json
                  then nest "spec_coverage" (formatCoverageJson coverageReport)
                  else TIO.putStr (formatCoverageText coverageReport)
              -- TRUST-REPORT-GATE-1: every exit after the solver ran.
              postSolverExit :: ExitCode -> IO a
              postSolverExit code = printDeferredCoverage >> finishVerify code

          -- v0.3.1: Leanstral proof pipeline (after liquid-fixpoint), on SAFE.
          -- Leanstral demo (Layer-2): --leanstral also routes nonlinear
          -- 'erBodyFallback' functions (real bodies) into the pipeline.
          -- TRUST-REPORT-GATE-1: moved ahead of the report renders. The removed
          -- '--trust-report' early exit used to run the prover before its render;
          -- the post-solver render below exits on the verdict, so the prover must
          -- run first or '--leanstral --trust-report' would skip it. A fallback
          -- obligation never sets the exit status, so this adds no exit (§3.1).
          -- SIDECAR-WRITE-FAIL-1: a run that could not write the sidecar stops
          -- short of the prover, as it did when the write threw: its proof cache
          -- goes to the same folder, and there is no record to re-stamp.
          sidecarLost <- readIORef envNotSaved
          case fqResult of
            FQSafe | not sidecarLost -> do
              when (lsMock lsOpts || isJust (lsCmd lsOpts) || lsLeanstral lsOpts) $
                runLeanstralPipeline json fp stmts (erBodyFallback emitR) (erFallbackConstructs emitR) lsOpts
              -- Leanstral demo (FIX B, trust surface 1): the '.verified.json'
              -- sidecar was written above, before this run's prover (if any)
              -- added proof-cache entries. Re-stamp it so a kernel-checked
              -- '/post/<name>' reads 'verified-lean' instead of contradicting the
              -- certificate. 'caller_obligations' are re-derived from the upgraded
              -- status so the persisted axis is preserved.
              -- TRUST-REPORT-GATE-1 (§3.5): no longer under the prover-flag guard,
              -- and hash-checked. The write above already applied the same upgrade
              -- with the proof cache as it was then, so with no prover run
              -- 'upgraded == writtenCS' and nothing is rewritten.
              leanCache <- loadProofCache fp
              let upgraded = upgradeLeanstralPosts liveOblHashes leanCache writtenCS
              unless (upgraded == writtenCS) $ do
                let obReport'       = buildTrustReport _cache trStmts upgraded
                    obligationJson' = concatMap (map callerObligationJson . teCallerObligations)
                                                (trEntries obReport')
                restamped <- saveVerifiedWithAxioms fp upgraded obligationJson' builtinAxiomMap
                case restamped of
                  Left err -> reportNotSaved err
                    "the leanstral proof(s) of this run are not in it as verified-lean"
                  Right () -> unless json $ TIO.putStrLn
                    "   .verified.json re-stamped: leanstral proof(s) → verified-lean"
            _ -> pure ()

          -- LT-CDP (v0.11): the trust report renders here, after the solver, so
          -- 'discriminative_axis' can be populated from the CDP map.
          -- TRUST-REPORT-GATE-1 (design §3.2): the plain '--trust-report' renders
          -- here too (the early exit is gone). Without '--cdp', 'cdpResults' is
          -- empty and 'buildTrustReportWithCDP' is 'buildTrustReport', so the plain
          -- case goes through the same marker chain.
          -- VERIFY-RPT-1 (Commit 4): defer the trust emit under
          -- '--strict-verified-core', so the gate below can fail closed.
          when (trustReport && not strictCore) $ do
            (sidecar0, _stale, cdpContra) <- loadCheckedSidecar _cache verifyKe fp stmts bodyFallbackMarks
            -- TRUST-REPORT-GATE-1 (§3.5): a post-solver render applies the
            -- hash-checked Leanstral upgrade, as the solver-less render does.
            -- After the contradiction pass: a Leanstral proof is FOR a fallback
            -- body, so the pass would otherwise refuse every one of them.
            cdpLeanCache <- loadProofCache fp
            let sidecar = upgradeLeanstralPosts liveOblHashes cdpLeanCache sidecar0
            -- VERIFY-RPT-1 (Commit 4): mark refuted on the post-solver path
            -- so 'refuted_fns' / per-entry 'refuted' are populated (the field
            -- emitters already exist; they were being fed an unmarked report).
            let report = withExact $ markTerminationAssumed termClosure $ markGroundFacts (erGroundFactFamilies emitR) (markInheritedAxioms recordedAxiomMap (markBuiltinAxioms (erBuiltinAxioms emitR) (markBodyFallback bodyFallbackMarks
                           (markDescentDischarged (withImportDischarge _cache descentDischargedSet)
                             (markMeasureNotDecreasing measureNotDecreasingSet
                              (markIllDefined illDefinedSet
                               (markRefuted refutedSet
                                 (buildTrustReportWithCDP _cache trStmts sidecar cdpResults))))))))
            if json
              then nest "trust_report" (formatTrustReportJson report)
              else TIO.putStr (formatTrustReport report)
            -- VERIFY-RPT-1 (Commit 4): fail closed on a refuted/UNSAFE verdict
            -- instead of the prior unconditional exitSuccess (which re-opened the
            -- Defect-1 fail-open on '--trust-report --cdp'). Keyed identically to
            -- the final verdict routing below.
            when (fqExitCode fqResult == ExitSuccess) (contradictionExit json postSolverExit cdpContra)
            postSolverExit (fqExitCode fqResult)

          -- VERIFY-RPT-1 (Commit 4): post-solver '--strict-verified-core'
          -- conjunct (c). The pre-solver gate (fallback/overflow-tainted) runs
          -- before the solver and cannot see the verdict; this refuses a
          -- body-faithful function the solver disproved (refuted), transitively
          -- per assume-guarantee. The '--trust-report'/'--obligation-report'
          -- renders were deferred under strict mode so this point is reached;
          -- emit a refuted-marked trust report here when requested (and not
          -- already emitted via the obligation report) before failing.
          when strictCore $ do
            (stSidecar0, _stale, stContra) <- loadCheckedSidecar _cache verifyKe fp stmts bodyFallbackMarks
            -- TRUST-REPORT-GATE-1 (§3.5): the hash-checked Leanstral upgrade, as
            -- on the render above.
            stLeanCache <- loadProofCache fp
            let stSidecar = upgradeLeanstralPosts liveOblHashes stLeanCache stSidecar0
            -- CDP deep-dive Rev 5 (item 6): was 'buildTrustReport', which
            -- drops 'discriminative_axis' to a uniform "not-requested" for
            -- every function under '--strict-verified-core --cdp --json',
            -- even pre-existing/untouched functions. The sibling non-strict
            -- branch above (not strictCore) already threads 'cdpResults'
            -- correctly; this branch just never did.
            let stReport = withExact $ markTerminationAssumed termClosure $ markGroundFacts (erGroundFactFamilies emitR) (markInheritedAxioms recordedAxiomMap (markBuiltinAxioms (erBuiltinAxioms emitR) (markBodyFallback bodyFallbackMarks (markDescentDischarged (withImportDischarge _cache descentDischargedSet) (markMeasureNotDecreasing measureNotDecreasingSet (markIllDefined illDefinedSet (markRefuted refutedSet (buildTrustReportWithCDP _cache trStmts stSidecar cdpResults))))))))
                refusal  = refutedClosure refutedSet stReport
                -- ABSTRACTION-VERDICT-1: a function the rule reclassified fell
                -- back AFTER the pre-solver gate read the fallback list, so
                -- conjunct (a) is enforced here or not at all.
                -- CALLEE-POST-UNASSUMED-1: the same for the second cause, each
                -- function rendered with its own cause and construct.
                absFns   = aoFallbackFns avOut
                absMsg   = T.pack (show (length absFns))
                  <> " function(s) fell back from body-faithful verification: "
                  <> T.intercalate ", " (
                       [ f <> " (" <> renderFallbackCause FallbackAbstraction <> ", "
                           <> c <> ")" | (f, c) <- abstractionFns ]
                    ++ [ f <> " (" <> renderFallbackCause FallbackCalleePostUnassumed <> ", "
                           <> postUnassumedConstruct g <> ")" | (f, g) <- unassumedFns ]
                    ++ [ f <> " (" <> renderFallbackCause FallbackClauseWelldefUnproved <> ", "
                           <> c <> ")" | (f, c) <- welldefFns ]
                    ++ [ f <> " (" <> renderFallbackCause FallbackTabulateGenUnverified <> ", "
                           <> tabulateGenConstruct g <> ")" | (f, g) <- tabulateFns ])
            when (trustReport && not obligationReport) $
              if json
                then nest "trust_report" (formatTrustReportJson stReport)
                else TIO.putStr (formatTrustReport stReport)
            -- CLAUSE-WELLDEF-1: an ill-defined function is refused first (the
            -- marker precedence of §4.4: ill-defined, measure-not-decreasing,
            -- refuted).
            let illMsg = "function(s) whose pre or post is not defined where the program evaluates it: "
                         <> T.intercalate ", " (Set.toList illDefinedSet)
            unless (Set.null refusal && null absFns && Set.null illDefinedSet) $ do
              if json
                then nest "strict_errors" . TL.toStrict . encodeToLazyText $
                       [ object
                           [ "cause" .= ("ill-defined" :: T.Text)
                           , "fns"   .= Set.toList illDefinedSet
                           , "msg"   .= illMsg
                           ]
                       | not (Set.null illDefinedSet) ]
                    ++ [ object
                           [ "cause" .= ("fallback" :: T.Text)
                           , "fns"   .= absFns
                           , "msg"   .= absMsg
                           ]
                       | not (null absFns) ]
                    ++ [ object
                           [ "cause" .= ("refuted" :: T.Text)
                           , "fns"   .= Set.toList refusal
                           , "msg"   .= ("body-faithful function(s) disproved by liquid-fixpoint, or transitively depending on one: "
                                         <> T.intercalate ", " (Set.toList refusal))
                           ]
                       | not (Set.null refusal) ]
                else do
                  unless (Set.null illDefinedSet) $
                    TIO.putStrLn $ "ERROR: --strict-verified-core: ill-defined: " <> illMsg
                  unless (null absFns) $
                    TIO.putStrLn $ "ERROR: --strict-verified-core: " <> absMsg
                  mapM_ (\n -> TIO.putStrLn $ "ERROR: --strict-verified-core: refuted: " <> n)
                        (Set.toList refusal)
              postSolverExit (ExitFailure 1)
            -- SIDECAR-ADMIT-1: reached only when the refusal set is empty, so
            -- the run is otherwise heading to the solver's own verdict. Escalate
            -- from success only.
            when (fqExitCode fqResult == ExitSuccess) (contradictionExit json postSolverExit stContra)

          -- VERIFY-RPT-1 (Defect 1a): route the verdict through the
          -- 'FQVerifyResult' constructor, not the lossy 'reportSuccess'
          -- projection. An UNSAFE result that resolved no constraint id used to
          -- project 'reportSuccess = True' and fail open here; keying on the
          -- constructor makes 'FQUnsafe'/'FQError' fail closed unconditionally.
          -- Placed after the SAFE sidecar write above so SAFE still persists.
          postSolverExit (fqExitCode fqResult)

-- ---------------------------------------------------------------------------
-- TRUST-REPORT-GATE-1: llmll trust-report / llmll spec-coverage
-- ---------------------------------------------------------------------------

-- | TRUST-REPORT-GATE-1 (design §3.4): the shared front half of the two
-- solver-less renders. Parse, read the entry sidecar through the evidence-key
-- check, and type-check exactly as 'doVerify' does before its emitter runs. A
-- file that fails the type-check exits 1, as 'verify' does. Returns the
-- statements, the module cache, the checked sidecar, and the names of the
-- records the check discarded.
loadForRender :: Bool -> GrammarMode -> FilePath
              -> IO ([Statement], ModuleCache, Map.Map Name ContractStatus, [Name])
loadForRender json gm fp = do
  mResult <- loadStatementsMulti json gm fp
  case mResult of
    Left () -> exitFailure
    Right (srcStmts, cache, _) -> do
      raw <- loadVerified fp
      -- GENERICS-1: the render reads the specialized program, as 'doVerify'
      -- writes it, so a copy's record (f@[T...]) is checked against the copy.
      -- A generic with no instance is kept, and renders as
      -- "unverified (generic, not instantiated)"; the identity on a program
      -- with no generic definition and no generic or compare call.
      let (_, preRetTypes0, sites) = typeCheckWithCacheRetSites gm cache emptyEnv srcStmts
          (specStmts, genStats, copyRets) = specializeWithRet preRetTypes0 cache sites srcStmts
          preRetTypes = Map.union copyRets preRetTypes0
          stmts = specStmts ++ unreadGenerics genStats srcStmts
          preKe = buildKeyEnv cache preRetTypes specStmts
          (sidecar, staleDiags) = downgradeStaleVerifiedSidecarIn cache preKe specStmts raw
          (tcReport, _) = typeCheckStrictWithCacheAndStatusRet gm cache sidecar emptyEnv srcStmts
      unless (reportSuccess tcReport) $ do
        printTypeCheckFailure json tcReport
        exitFailure
      pure (stmts, cache, sidecar, dedupNames (map fst staleDiags))
  where
    dedupNames = go Set.empty
      where go _ [] = []
            go seen (n:ns) | Set.member n seen = go seen ns
                           | otherwise         = n : go (Set.insert n seen) ns

-- | TRUST-REPORT-GATE-1 (design §3.4): @llmll trust-report <file>@. The render
-- that @verify --trust-report@ used to print before it ran the solver, moved
-- here. It reads the saved evidence, runs no emitter, no solver and no prover,
-- writes no sidecar, and exits 0 when the file type-checks.
doTrustReport :: Bool -> GrammarMode -> FilePath -> IO ()
doTrustReport json gm fp = do
  (stmts, cache, entrySidecar, discarded) <- loadForRender json gm fp
  -- Leanstral demo (FIX B, trust surface 2), hash-checked (§3.5): a
  -- '/post/<name>' with an untainted 'leanstral' entry whose obligation hash
  -- equals the live one upgrades that post to 'verified-lean'. The live hash is
  -- a pure function of the def, so this render needs no emitter for it.
  leanCache <- loadProofCache fp
  -- TERM-REPORT-PLAIN: honor the sidecar's persisted descent discharge, as the
  -- strict/CDP paths do.
  let report = markTerminationAssumed (termClosureOf cache stmts (sidecarDischargedSet entrySidecar))
             $ markDescentDischarged (withImportDischarge cache (sidecarDischargedSet entrySidecar))
                 (buildTrustReport cache stmts (upgradeLeanstralPosts (liveObligationHashes stmts) leanCache entrySidecar))
  if json
    then TIO.putStrLn (formatTrustReportJsonWith discarded report)
    else TIO.putStr (formatTrustReportWith discarded report)
  -- SIDECAR-ADMIT-1 part (2): this render has ONE input. The emitter has not
  -- run, so no tier here was checked against a VC this run produced, and no
  -- contradiction is detectable. Say so rather than let the reader assume the
  -- report was validated.
  unless json $ TIO.putStrLn
    "   (sidecar-only report: evidence is read from .verified.json and was \
    \NOT validated against a run of the VC emitter; use --strict-verify for that)"
  exitSuccess

-- | TRUST-REPORT-GATE-1 (design §3.4): @llmll spec-coverage <file>@. The
-- solver-less coverage render @verify --spec-coverage@ used to print, moved here.
doSpecCoverage :: Bool -> GrammarMode -> FilePath -> IO ()
doSpecCoverage json gm fp = do
  (stmts, cache, entrySidecar, discarded) <- loadForRender json gm fp
  -- COVERAGE-TIER (F-1982-1): classify coverage tiers on the persisted,
  -- key-checked sidecar evidence via the trust report's headline levels, so the
  -- coverage report agrees with 'llmll trust-report'.
  let covTrust = buildTrustReport cache stmts entrySidecar
      covLevels = Map.fromList [ (teName e, l)
                               | e <- trEntries covTrust
                               , Just l <- [entryHeadlineLevel e] ]
      coverageReport = runCoverageWithLevels stmts entrySidecar covLevels
  if json
    then TIO.putStrLn (formatCoverageJsonWith discarded coverageReport)
    else do
      TIO.putStr (formatCoverageText coverageReport)
      unless (null discarded) $
        TIO.putStrLn $ "records discarded (key mismatch): " <> tshow (length discarded)
                       <> " (" <> T.intercalate ", " discarded <> ")"
  exitSuccess

-- | LT-CDP (v0.11): Run the solver on one CDP candidate; return True iff the
-- solver reports SAFE (the candidate's trivial body satisfies the contract).
-- Mirrors 'checkWeaknessCandidate' but threads the SAFE/UNSAFE outcome rather
-- than constructing a spec-weakness diagnostic.
-- | CDP deep-dive Rev 5 (routed finding): the isolated per-candidate emission
-- omitted the module's 'STypeDef' statements — unlike 'tryCandidate''s
-- independent re-typecheck (WeaknessCheck.hs), which correctly prepends them
-- (F-006). Without them, any candidate whose contract references a custom
-- sum-type constructor (e.g. a nullary error-payload type) spuriously falls
-- back to non-body-faithful VC emission, even when the same candidate proves
-- body-faithful with the type-defs present — confirmed empirically: an
-- '(ok 0)' candidate against a 'Result[int, Reason]' contract falls back
-- given only '[wcSyntheticStmt wc]', but does not once 'Reason'\'s STypeDef
-- is included. Every caller now threads the module's type-defs through.
--
-- | CDP deep-dive Rev 5 (item 5): 'Nothing' means the candidate's own
-- synthetic body fell outside the QF-LIA-translatable fragment
-- ('erBodyFallback') — a solver verdict on that emission is not evidence the
-- candidate satisfies the contract, so the solver is never invoked for it.
-- | FQ-RESULT-SORT-1 stage (b): emit a SYNTHETIC program (a weakness/CDP trivial
-- candidate, or a divergence-fill competitor). These are assembled in-process and
-- never pass through the entry typecheck, so they carry no tau_ret and every
-- unannotated definition in them would fall back to the FQInt default. Run the same
-- typecheck the emitter's real caller does and feed it the result.
--
-- This matters because 'WeaknessCheck.tryCandidate' propagates the ORIGINAL
-- function's 'mRet' into the synthetic statement, so an unannotated non-int callee
-- reaches here with 'Nothing' exactly as it does on the real path. The candidate's
-- own trivial body may synthesize a different type than the original's body, which
-- is correct: the constraint is about the body actually being emitted.
emitSynthetic :: GrammarMode -> EmitOptions -> FilePath -> [Statement] -> IO EmitResult
emitSynthetic gm opts label stmts =
  let (_, retTypes) = typeCheckWithCacheRet gm Map.empty builtinEnv stmts
  in emitFixpointWithCache opts label Map.empty retTypes stmts

checkCDPCandidate :: GrammarMode -> FilePath -> [Statement] -> WeaknessCandidate -> IO (Maybe Bool)
checkCDPCandidate gm lfBin typeDefs wc = do
  let weakOpts = defaultEmitOptions { emitBodyVCs = True }
      syntheticName = wcSyntheticName wc
  emitR <- emitSynthetic gm weakOpts "<cdp-candidate>" (typeDefs ++ [wcSyntheticStmt wc])
  if syntheticName `elem` erBodyFallback emitR
    then pure Nothing
    else do
      let fqText = erFQText emitR
      -- ABSTRACTION-VERDICT-1: '-q --json' so the UNSAFE ids resolve. A mutant
      -- killed only by the missing call congruence is not a kill: its solver
      -- answer is not a disproof, so the candidate is unvalidated.
      -- FQ-OUT-SPECIAL-1 (closes CDP-FQ-RACE-1): a private temp file, not the
      -- shared /tmp/llmll-cdp-<fn>.fq, and the count check.
      (raw, _) <- solveFQText lfBin (length (fqConstraints (erFQFile emitR))) fqText []   -- VERIFY-BUDGET-1
      -- MUL-VAR-1: a mutant of a product contract is killed only by a
      -- validated model; any other recheck answer keeps it unvalidated.
      (av, _) <- recheckVerdict emitR raw
      -- CALLEE-POST-UNASSUMED-1: nor is a kill through a dropped callee post.
      if syntheticName `elem` aoFallbackFns av
        then pure Nothing
        else case aoResult av of
          FQSafe -> pure (Just True)
          _      -> pure (Just False)

-- | Check a single weakness candidate: emit .fq, run solver, return diagnostic if SAFE.
checkWeaknessCandidate :: GrammarMode -> FilePath -> Bool -> [Statement] -> WeaknessCandidate -> IO [Diagnostic]
checkWeaknessCandidate gm lfBin _json typeDefs wc = do
  -- Emit .fq for the synthetic trivial statement (v0.8.0: body-aware)
  let weakOpts = defaultEmitOptions { emitBodyVCs = True }
      syntheticName = wcSyntheticName wc
  emitR <- emitSynthetic gm weakOpts "<weakness-check>" (typeDefs ++ [wcSyntheticStmt wc])
  -- CDP deep-dive Rev 5 (item 5): if the candidate's own body fell outside
  -- the QF-LIA-translatable fragment, a solver verdict on it would be
  -- meaningless. Do not run the solver, and do not silently return [] either
  -- (that would regress --weakness-check's diagnostic surface for a
  -- function whose only weak candidate happens to be excluded) — report it
  -- as unvalidated instead.
  if syntheticName `elem` erBodyFallback emitR
    then pure [mkCandidateUnvalidated (wcFunctionName wc) (wcTrivialLabel wc)]
    else do
      let fqText = erFQText emitR
      -- Run the solver
      -- VERIFY-BUDGET-1: a stopped run has no verdict, so no diagnostic.
      -- FQ-OUT-SPECIAL-1: a private temp file, not the shared
      -- /tmp/llmll-weakness-<fn>.fq, read by '-q --json' with the exit code
      -- and the count check, not by a text scrape.
      (fqResult, _) <- solveFQText lfBin (length (fqConstraints (erFQFile emitR))) fqText []
      case fqResult of
        -- The trivial body satisfies the contracts → spec is weak. Per
        -- §4.4.6, this diagnostic raises only under ':strict' (default);
        -- ':intentional'/':unknown' suppress it — the annotation is still
        -- self-attested-visible via the trust report's over-annotation ratio
        -- (CDP.overAnnotationRatio), just not re-raised here.
        FQSafe | raiseLowDP (wcSpecEntropy wc) -> do
          let preText  = fmap renderExprS (wcPrecondition wc)
              postText = fmap renderExprS (wcPostcondition wc)
              diag     = mkSpecWeakness (wcFunctionName wc) (wcTrivialLabel wc) preText postText
          pure [diag]
        _ -> pure []  -- UNSAFE, error, or suppressed by annotation

-- ---------------------------------------------------------------------------
-- v0.3.1 / Leanstral demo: proof pipeline
-- ---------------------------------------------------------------------------

-- | Build the Leanstral obligation worklist and run the pipeline.
--
-- Two sources (Professor flag E1: scan [Statement] directly, not HoleReport):
--
--   * Layer-2 demo route: a function in 'erBodyFallback' that fell back on
--     nonlinear arithmetic. MUL-VAR-1 ("Lean worklist"): selected from the
--     outcome ('leanWorklistSelects'), its construct @abstraction:nonlinear:*@
--     or @nonlinear:*@, or a body with a remaining nonlinear operator, since a
--     product the facts prove no longer falls back. Its post landed at
--     'asserted'; under @--leanstral@ we hand its REAL body
--     @(name, params, ret, contract, body)@ to Layer-1 to state a faithful,
--     @result@-bound theorem for Leanstral to discharge + the kernel to check.
--   * Legacy proof-required holes (body-position). These have a hole body, so
--     under the faithful (result-bound) translator they resolve 'Unsupported'
--     (you cannot bind @result@ to a hole) — reported honestly, never laundered.
runLeanstralPipeline :: Bool -> FilePath -> [Statement] -> [T.Text] -> [(T.Text, [T.Text])] -> LeanstralOpts -> IO ()
runLeanstralPipeline json fp stmts fallbackNames fallbackConstructs lsOpts = do
  let fallbackSet = Set.fromList fallbackNames
      -- Layer-2: nonlinear body-fallback functions, with their real bodies.
      nonlinearFallback =
        [ (n, p, r, c, b)
        | s <- stmts
        , Just (n, p, r, c, b) <- [normalizeDefOrLetrec s]
        , n `Set.member` fallbackSet
        , leanWorklistSelects (concat [ cs | (m, cs) <- fallbackConstructs, m == n ]) b
        ]
      -- Legacy: body-position ?proof-required holes (resolve Unsupported now).
      proofHoles =
        [ (n, p, r, c, b)
        | s <- stmts
        , Just (n, p, r, c, b) <- [normalizeDefOrLetrec s]
        , EHole (HProofRequired _ _) <- [b]
        ]
      worklist = nonlinearFallback ++ proofHoles
  if null worklist
    then unless json $ putStrLn "   No obligations for Leanstral."
    else do
      unless json $ putStrLn $ "   " ++ show (length worklist) ++ " obligation(s) for Leanstral."
      cache   <- loadProofCache fp
      mApiKey <- fmap (fmap T.pack) (lookupEnv "LLMLL_LEANSTRAL_API_KEY")
      let config
            | lsMock lsOpts = defaultMCPConfig { mcpMock = True }
            | lsLeanstral lsOpts = defaultMCPConfig
                { mcpMock        = False
                , mcpLeanstral   = True
                , mcpModel       = lsModel lsOpts
                , mcpEndpoint    = "https://api.mistral.ai/v1/chat/completions"
                , mcpLeanProject = lsLeanProject lsOpts
                , mcpTimeout     = lsTimeout lsOpts
                }
            | otherwise = defaultMCPConfig
                { mcpMock     = False
                , mcpCommand  = T.pack (fromMaybe "lean-lsp-mcp" (lsCmd lsOpts))
                , mcpTimeout  = lsTimeout lsOpts
                }
      updatedCache <- foldM (processPH config mApiKey json) cache worklist
      saveProofCache fp updatedCache
      unless json $ putStrLn $ "   .proof-cache.json written to " ++ fp ++ ".proof-cache.json"
  where
    processPH config mApiKey isJson cache (name, params, ret, contract, body) = do
      case translateObligation name params ret contract body of
        LeanTheorem thm -> do
          let hash = computeObligationHash thm  -- v0.3.1 Phase F: real SHA-256
          case lookupProof ("/post/" <> name) hash cache of
            Just _ -> do
              unless isJson $ putStrLn $ "   " ++ T.unpack name ++ ": cached proof (skip)"
              pure cache
            Nothing -> do
              result <- if mcpLeanstral config
                          then case mApiKey of
                                 Nothing  -> pure (LeanstralUnavailable
                                               "LLMLL_LEANSTRAL_API_KEY not set")
                                 Just key -> proveWithLeanstral config key name thm
                          else callLeanstral config thm
              case result of
                ProofFound proof -> do
                  -- Layer-3 record: on a clean kernel check, persist the checked
                  -- .lean as the certificate and mark verified-lean. (Mock mode
                  -- never reaches here — sanitizeProof rejects 'by sorry'.)
                  -- FIX C: stamp 'verified_at' with the current UTC instant
                  -- (ISO-8601) at ProofEntry construction — the cache used to
                  -- persist an empty timestamp.
                  now <- getCurrentTime
                  let proverName = if lsLeanstral lsOpts then "leanstral" else "mock"
                      verifiedAt = T.pack (iso8601Show now)
                      entry      = ProofEntry hash proof proverName verifiedAt
                  cert <- if lsLeanstral lsOpts
                            then do
                              let certPath = takeDirectory fp </> (T.unpack name ++ ".verified.lean")
                              writeFileUtf8 certPath proof
                              pure (Just certPath)
                            else pure Nothing
                  unless isJson $ do
                    putStrLn $ "   " ++ T.unpack name ++ ": Leanstral proof found, Lean kernel + Mathlib CHECKED"
                    case cert of
                      Just cp -> putStrLn $ "   " ++ T.unpack name
                                   ++ ": verified-lean   (certificate: " ++ cp ++ ")"
                      Nothing -> pure ()
                  pure (insertProof ("/post/" <> name) entry cache)
                ProofTimeout -> do
                  unless isJson $ putStrLn $ "   " ++ T.unpack name ++ ": timeout"
                  pure cache
                ProofError e -> do
                  unless isJson $ putStrLn $ "   " ++ T.unpack name
                    ++ ": not verified (fail-closed): " ++ T.unpack e
                  pure cache
                LeanstralUnavailable e -> do
                  unless isJson $ putStrLn $ "   " ++ T.unpack name ++ ": unavailable: " ++ T.unpack e
                  pure cache
        Unsupported reason -> do
          unless isJson $ putStrLn $ "   " ++ T.unpack name ++ ": unsupported (" ++ T.unpack reason ++ ")"
          pure cache

-- | Normalize a def-like or letrec statement to @(name, params, ret, contract,
-- body)@. Extends 'normalizeDefStmt' (which omits 'SLetrec') with the letrec
-- case so the Leanstral worklist covers recursive functions too.
normalizeDefOrLetrec :: Statement -> Maybe (Name, [(Name, Type)], Maybe Type, Contract, Expr)
normalizeDefOrLetrec s@SLetrec{} =
  Just (letrecName s, letrecParams s, letrecReturn s, letrecContract s, letrecBody s)
normalizeDefOrLetrec s = normalizeDefStmt s

-- ---------------------------------------------------------------------------
-- Phase 2c: typecheck [--sketch]
-- ---------------------------------------------------------------------------

doTypecheck :: Bool -> GrammarMode -> FilePath -> Bool -> IO ()
doTypecheck json gm fp False = doCheck json gm fp False   -- non-sketch: identical to check
doTypecheck json gm fp True  = do
  -- Sketch mode: propagate types into holes
  mResult <- loadStatementsMulti json gm fp
  case mResult of
    Left () -> exitFailure
    Right (ss, cache, _) -> do
      -- Seed env with cross-module names then run sketch inference
      -- (shared with the checkout brief, XMOD-SCOPE-BRIEF)
      let result = runSketch gm (seedCacheEnv emptyEnv cache) ss defaultPatterns
      -- encodeSketchResult produces schemaVersion + sorted errors + structured fields
      BLC.putStrLn (encodeSketchResult result)
      exitSuccess

-- ---------------------------------------------------------------------------
-- v0.3: Checkout handlers
-- ---------------------------------------------------------------------------

-- | Guard: only allow .ast.json / .json files for checkout operations.
guardJsonFile :: FilePath -> IO Bool
guardJsonFile fp = do
  let ext = takeExtension fp
  if ext == ".json"
    then pure True
    else do
      hPutStrLn stderr $ "Error: checkout requires .ast.json input; run 'llmll build --emit json-ast' first"
      hPutStrLn stderr $ "  Got: " ++ fp
      pure False

-- | OBLIG-1 (population): assemble the per-hole checkout brief from parse +
-- sketch type-check. No constraint emission, no solver — checkout stays at
-- typecheck cost. On parse/load failure the brief is empty. Shared by the
-- exclusive checkout ('doCheckout') and the R5 divergence-session checkout
-- ('doCheckoutMulti') so both hand the agent the same context.
assembleCheckoutContext :: Bool -> GrammarMode -> FilePath -> T.Text -> IO CheckoutContext
assembleCheckoutContext json gm fp pointer = do
  -- v0.10 OBLIG-1: Compute staleness hashes
  sourceHash <- hashFile fp
  let verifiedFp = verifiedPath fp
  verifiedExists <- doesFileExist verifiedFp
  mVerifiedHash <- if verifiedExists
    then Just <$> hashFile verifiedFp
    else pure Nothing
  let normPtr = normalizePointer pointer
  (mScope, mTypeDefs, mPre, mPost, mPath, mFuncs, mConsumed, mExpRet, mAssumptions) <- do
    mStmts <- loadStatementsMulti json gm fp
    case mStmts of
      Left () -> pure (Nothing, Nothing, Nothing, Nothing, Nothing, Nothing, Nothing, Nothing, Nothing)
      Right (stmts, _cache, _) -> do
        -- XMOD-SCOPE-BRIEF: seed the sketch env with qualified cache exports
        -- so the hole's in_scope carries imported names — the walk's SOpen
        -- handler then adds bare aliases (source "open-import") for opened
        -- modules. Empty cache ⇒ builtinEnv, unchanged.
        let sketch = runSketch gm (seedCacheEnv builtinEnv _cache) stmts defaultPatterns
            mHole  = case [ h | h <- sketchHoles sketch
                              , normalizePointer (shPointer h) == normPtr ] of
                       (h:_) -> Just h
                       []    -> Nothing
            scope  = fmap (buildScopeEntries . shEnv) mHole
            -- OBLIG-1 (assumptions wire): v1 param refinements + v2a let-def
            -- equalities (from shEnv) + v2b match-scrutinee case hypotheses
            -- (from shHyps). Sourced ONLY from the hole's own sketch snapshot,
            -- so path-correct by construction. Same-file alias map
            -- ('buildAliasMap').
            assumptions = case mHole of
              Nothing -> Nothing
              Just h  ->
                let preds = assembleAssumptions (buildAliasMap stmts) (shEnv h) (shHyps h)
                in if null preds then Nothing else Just preds
            expRet = mHole >>= (inferredTypeLabel . shStatus)
            holeNm = maybe "" shName mHole
            (pre, post, path) = holeContractBrief stmts normPtr holeNm
            tdefs  = case mHole of
              Nothing -> Nothing
              Just h  ->
                -- XMOD-SCOPE-BRIEF: resolve against the merged alias map so a
                -- scope type declared in an imported module still yields its
                -- definition.
                let scopeTypes = Map.map sbType (shEnv h)
                    defs = collectTypeDefinitions scopeTypes Nothing aliases
                in if null defs then Nothing else Just defs
            trustRpt = buildTrustReport _cache stmts Map.empty
            -- XMOD-CG-BRIEF: bare-alias opened imports so 'callee_tier' for a
            -- bare cross-module callee resolves to the imported (qualified)
            -- entry's real tier instead of falling through to "builtin".
            trustMap = injectOpenedAliases stmts $
                         Map.fromList [(teName e, e) | e <- trEntries trustRpt]
            -- XMOD-CG-BRIEF: seed the brief's ContractEnv from the module cache
            -- (the same recipe as the verify path, 'emitFixpointWithCache'), so
            -- an imported callee's guarantee reaches 'consumed_guarantees'
            -- instead of being dropped with the same-file-only cenv.
            aliases  = cacheAwareAliasMap stmts _cache
            cenv     = cacheAwareContractEnv aliases stmts _cache
            recNames = recursiveNames stmts
            -- HOLE-STATUS + XMOD-SCOPE-BRIEF: extracted to
            -- Checkout.buildCheckoutFuncs (see its haddock). LEVER-A3: the
            -- hole's in-scope binding types gate the array-op vocabulary.
            holeScopeTys = maybe [] (map sbType . Map.elems . shEnv) mHole
            funcs = buildCheckoutFuncs stmts _cache trustMap mEnclosing aliases holeScopeTys
            mEnclosing = enclosingFunc normPtr stmts
            consumed = case mEnclosing of
              Just fn -> assembleConsumedGuarantees stmts cenv trustMap recNames fn
              Nothing -> []
        pure ( scope
             , tdefs
             , pre
             , post
             , if null path then Nothing else Just path
             , if null funcs then Nothing else Just funcs
             , if null consumed then Nothing else Just consumed
             , expRet
             , assumptions
             )
  pure CheckoutContext
    { ccScope          = mScope
    , ccExpectedReturn = mExpRet
    , ccFunctions      = mFuncs
    , ccTypeDefs       = mTypeDefs
    , ccContractPre    = mPre
    , ccPostGoal       = mPost
    , ccPathCondition  = mPath
    , ccAssumptions    = mAssumptions
    , ccObligationId   = Nothing
    , ccSourceHash     = Just sourceHash
    , ccVerifiedHash   = mVerifiedHash
    , ccConsumedGuarantees = mConsumed
    }

doCheckout :: Bool -> GrammarMode -> FilePath -> T.Text -> IO ()
doCheckout json gm fp pointer = do
  ok <- guardJsonFile fp
  unless ok exitFailure
  -- Load JSON-AST as raw Value
  raw <- BL.readFile fp
  case A.decode raw of
    Nothing -> do
      hPutStrLn stderr $ "Error: cannot parse " ++ fp ++ " as JSON"
      exitFailure
    Just astVal -> do
      ctx <- assembleCheckoutContext json gm fp pointer
      result <- checkoutHoleWithContext fp astVal pointer ctx
      case result of
        Left diag -> do
          hPutStrLn stderr $ T.unpack (diagMessage diag)
          exitFailure
        Right ct -> do
          BLC.putStrLn (encode ct)
          exitSuccess

-- | R5: open or join a divergence session — N concurrent scratch-isolated
-- tokens on ONE pointer. The shared source is never written; each token edits
-- its own scratch copy (patchable via the standard `patch` flow against that
-- scratch). The response carries the token, session id, and scratch path.
doCheckoutMulti :: Bool -> GrammarMode -> FilePath -> T.Text -> Int -> IO ()
doCheckoutMulti json gm fp pointer n = do
  ok <- guardJsonFile fp
  unless ok exitFailure
  when (T.null pointer) $ do
    hPutStrLn stderr "Error: checkout --multi requires a POINTER argument"
    exitFailure
  raw <- BL.readFile fp
  case A.decode raw of
    Nothing -> do
      hPutStrLn stderr $ "Error: cannot parse " ++ fp ++ " as JSON"
      exitFailure
    Just astVal -> do
      ctx <- assembleCheckoutContext json gm fp pointer
      result <- checkoutHoleMulti fp astVal pointer n ctx
      case result of
        Left diag -> do
          hPutStrLn stderr $ T.unpack (diagMessage diag)
          exitFailure
        Right mc -> do
          BLC.putStrLn (encode mc)
          exitSuccess

doCheckoutRelease :: Bool -> FilePath -> T.Text -> IO ()
doCheckoutRelease _json fp token = do
  ok <- guardJsonFile fp
  unless ok exitFailure
  result <- releaseHole fp token
  case result of
    Left diag -> do
      hPutStrLn stderr $ T.unpack (diagMessage diag)
      exitFailure
    Right () -> do
      BLC.putStrLn (encode (object ["released" .= True]))
      exitSuccess

doCheckoutStatusCmd :: Bool -> FilePath -> T.Text -> IO ()
doCheckoutStatusCmd _json fp token = do
  ok <- guardJsonFile fp
  unless ok exitFailure
  result <- checkoutStatus fp token
  case result of
    Left diag -> do
      hPutStrLn stderr $ T.unpack (diagMessage diag)
      exitFailure
    Right remaining -> do
      BLC.putStrLn (encode (object ["remaining_ttl" .= (round remaining :: Int)]))
      exitSuccess

-- ---------------------------------------------------------------------------
-- R5: diverge-report handler
-- ---------------------------------------------------------------------------

-- | Collect a divergence session's fills (one per isolated scratch copy),
-- classify each by verify outcome (Stage 1), and emit the standalone
-- 'divergence_witness' record after observational bucketing over Ω (Stage 2).
doDivergeReport :: Bool -> GrammarMode -> FilePath -> T.Text -> IO ()
doDivergeReport json gm fp session = do
  ok <- guardJsonFile fp
  unless ok exitFailure
  members  <- sessionMembers fp session
  sessions <- loadSessions fp
  case listToMaybe (filter ((== session) . dsSession) sessions) of
    Nothing -> do
      hPutStrLn stderr $ "Error: no divergence session " ++ T.unpack session ++ " for " ++ fp
      exitFailure
    Just ds -> do
      let pointer = dsPointer ds
      mShared <- loadStatementsMulti json gm fp
      case mShared of
        Left () -> exitFailure
        Right (sharedStmts, _cache, _) ->
          case enclosingDefTemplate pointer sharedStmts of
            Nothing -> do
              hPutStrLn stderr $ "Error: cannot locate enclosing function for pointer "
                              ++ T.unpack pointer
              exitFailure
            Just (fname, params, mRet, contract) -> do
              -- The solver is needed to identify which fills are verified (the
              -- signal-carrying set). Absent → every fill that typechecks and
              -- stays in the fragment is FSUnavailable (DIVERGE-NOSOLVER-1).
              mLF <- do
                a <- findExecutable "liquid-fixpoint"
                case a of { Just _ -> pure a; Nothing -> findExecutable "fixpoint" }
              classified <- mapM
                (classifyMember gm mLF sharedStmts fname params mRet contract)
                members
              let ctx = DivergenceContext
                    { dcSession     = session
                    , dcHole        = pointer
                    , dcParams      = params
                    , dcSpecEntropy = resolveSpecEntropy contract
                    , dcFuncEnv     = buildFuncEnv sharedStmts
                    , dcSolverAvailable = isJust mLF
                    }
                  report = buildDivergenceReport ctx classified
                  nUnavail = length (drStatusUnavailable report)
              BLC.putStrLn (encode (divergenceReportJson report))
              -- DIVERGE-NOSOLVER-1: exit 3 when ANY fill reached no verdict, as
              -- 'llmll verify' and 'llmll patch' do. The verdict is computed
              -- over the verified fills only, and an ungraded fill may be one of
              -- them, so a partial grading cannot stand as the session's result.
              -- stdout stays one JSON object; the banner goes to stderr outside
              -- --json.
              if nUnavail > 0
                then do
                  unless json $ mapM_ (hPutStrLn stderr)
                    (divergeUnavailableBanner (isJust mLF) nUnavail (drNSubmitted report))
                  exitWith (ExitFailure 3)
                else exitSuccess

-- | DIVERGE-NOSOLVER-1: the text-mode banner for a session in which some fills
-- reached no verdict. Mirrors 'patchUnverifiedBanner'.
divergeUnavailableBanner :: Bool -> Int -> Int -> [String]
divergeUnavailableBanner solverOnPath nUnavail nSub =
  [ ""
  , "  ============================================================"
  , headline
  , "  ============================================================"
  ] ++ body ++
  [ "  " ++ show nUnavail ++ " of " ++ show nSub
      ++ " fills are listed under status_partition.unavailable:"
  , "  they typechecked but were NOT graded, so the verdict covers"
  , "  only the graded fills. (This is not a type error.)"
  , "  ============================================================"
  ]
  where
    (headline, body)
      | solverOnPath =
          ( "  !!  SOLVER ERROR -- SOME FILLS WERE NOT GRADED"
          , [ "  liquid-fixpoint ran but returned no SAFE/UNSAFE verdict."
            , ""
            ] )
      | otherwise =
          ( "  !!  SOLVER NOT FOUND -- FILLS WERE NOT GRADED"
          , [ "  'llmll diverge-report' grades fills with liquid-fixpoint + z3."
            , "  Neither was found on PATH (solver_available: false)."
            , ""
            , "  Install the backend locally:"
            , "    stack install liquid-fixpoint   # provides the 'fixpoint' binary"
            , "    brew install z3                 # (or apt-get install z3)"
            , ""
            ] )

-- | Parse the top-level statement index from an RFC 6901 pointer
-- @/statements/<i>/...@ (the enclosing def's position in the program).
pointerStmtIndex :: T.Text -> Maybe Int
pointerStmtIndex ptr =
  case T.splitOn "/" (normalizePointer ptr) of
    (_ : "statements" : ixT : _) ->
      case reads (T.unpack ixT) of { [(i, "")] -> Just i; _ -> Nothing }
    _ -> Nothing

-- | Recover the enclosing function template (name, params, return, contract)
-- for a hole pointer, from the shared program.
enclosingDefTemplate
  :: T.Text -> [Statement] -> Maybe (Name, [(Name, Type)], Maybe Type, Contract)
enclosingDefTemplate pointer stmts = do
  i <- pointerStmtIndex pointer
  s <- listToMaybe (drop i stmts)
  (n, ps, mRet, c, _) <- normalizeDefStmt s
  pure (n, ps, mRet, c)

-- | Extract the body of the def named @fname@ from a (scratch) program — the
-- fill an agent wrote into that scratch copy.
extractFillBody :: Name -> [Statement] -> Maybe Expr
extractFillBody fname stmts =
  listToMaybe
    [ body | s <- stmts, Just (n, _, _, _, body) <- [normalizeDefStmt s], n == fname ]

-- | Read one member's fill from its scratch copy and classify it (Stage 1).
classifyMember
  :: GrammarMode -> Maybe FilePath -> [Statement]
  -> Name -> [(Name, Type)] -> Maybe Type -> Contract
  -> DivergenceMember -> IO ClassifiedFill
classifyMember gm mLF sharedStmts fname params mRet contract m = do
  let fid = T.take 12 (dmToken m)
  parsed <- loadStatements False gm (dmScratch m)
  case parsed of
    Left () -> pure (ClassifiedFill (Fill fid (EHole (HNamed "unparsed"))) FSTypeError)
    Right scratchStmts ->
      case extractFillBody fname scratchStmts of
        Nothing   -> pure (ClassifiedFill (Fill fid (EHole (HNamed "missing"))) FSTypeError)
        Just body
          | isUnfilledHole body ->
              pure (ClassifiedFill (Fill fid body) FSTypeError)
          | otherwise -> do
              status <- classifyFillStatus gm mLF sharedStmts fname params mRet contract body
              pure (ClassifiedFill (Fill fid body) status)
  where
    isUnfilledHole (EHole _) = True
    isUnfilledHole _         = False

-- | Classify one fill body: type-check then solve the fill in the context of
-- the shared program. The hole-fn's body is replaced by this fill within the
-- shared statement list, so calls to verified sibling helpers resolve — both
-- for type-checking and for the modular VC. Siblings are pinned to the SHARED
-- (trusted) definitions, never the scratch's, so a fill cannot weaken a helper
-- it calls. Property @check@s are dropped: R5 verifies the fill against its
-- CONTRACT, not the sibling checks (which would add unrelated VCs and tighten
-- the goal). Non-recursive def-forms + type-defs form the context; SLetrec
-- helpers are still dropped (recursive-helper support is a later increment).
classifyFillStatus
  :: GrammarMode -> Maybe FilePath -> [Statement]
  -> Name -> [(Name, Type)] -> Maybe Type -> Contract -> Expr -> IO FillStatus
classifyFillStatus gm mLF sharedStmts fname params mRet contract body = do
  let -- Preserve the hole-fn's def-form. A `def-shell` fill verifies its post
      -- modularly through sibling calls (each callee's contract discharges the
      -- call). A strict `def` keeps the strict-core admissibility gate: this
      -- isolated pass does not run the pipeline's leaf-verification, so a
      -- sibling-calling strict-def fill stays FSTypeError — a conservative
      -- bound (never a manufactured witness); R5 hole-fns are `def-shell` by
      -- convention, so the modular path is the common one.
      synthetic = case filter (defNamed fname) sharedStmts of
                    (SDefShell{defShellTypeParams = tps} : _) -> SDefShell fname params mRet contract body [] tps
                    _                 -> SDef      fname params mRet contract body
      context   = [ s | s <- sharedStmts, keepAsContext s ]
      program   = context ++ [synthetic]
      report    = typeCheck gm builtinEnv program
      hasErr    = any (\d -> diagSeverity d == SevError) (reportDiagnostics report)
  if hasErr
    then pure FSTypeError
    else do
      -- The fragment check needs no solver, so it runs first: a fill outside
      -- QF-LIA is outside-fragment with or without one.
      let emitOpts = defaultEmitOptions { emitBodyVCs = True }
      emitR <- emitSynthetic gm emitOpts "<diverge-fill>" program
      if fname `elem` erBodyFallback emitR
        -- DIVERGE-FRAGMENT-LABEL-1: the solver cannot check this fill, so it
        -- is not refuted (which means the solver disproved it). It is final,
        -- not ungraded: no solver would change it, so it does not trigger the
        -- exit-3 rule, and it never enters the verified buckets.
        then pure FSOutsideFragment
        else case mLF of
          -- DIVERGE-NOSOLVER-1: no solver means no verdict. Before, this fill
          -- was recorded as a type error, which it is not.
          Nothing    -> pure FSUnavailable
          Just lfBin -> do
            let fqText = erFQText emitR
            -- Unique temp path per invocation. A fixed /tmp/llmll-diverge-<fname>.fq
            -- races when concurrent diverge-report processes classify a fill for
            -- the same function name (e.g. two scaffolds that share a hole-fn
            -- name, run concurrently) — corrupting each other's .fq mid-solve.
            -- FQ-OUT-SPECIAL-1: 'solveFQText' makes that temp file, and adds
            -- the count check.
            -- ABSTRACTION-VERDICT-1: '-q --json' so the UNSAFE ids resolve.
            (raw, _) <- solveFQText lfBin (length (fqConstraints (erFQFile emitR))) fqText []   -- VERIFY-BUDGET-1
            -- DIVERGE-NOSOLVER-1: only UNSAFE refutes. A solver that ran and
            -- returned no verdict was recorded as refuted; it is unavailable.
            -- ABSTRACTION-VERDICT-1: a fill whose only failures need two calls
            -- to one callee to disagree falls back; it is not refuted.
            -- MUL-VAR-1: so does a fill whose only failures hold a product and
            -- whose native recheck validated no model. A validated model makes
            -- the failure complete, and the fill is refuted.
            (av, _) <- recheckVerdict emitR raw
            case aoResult av of
              -- CALLEE-POST-UNASSUMED-1: either cause, not only abstraction.
              FQSafe | fname `elem` aoFallbackFns av            -> pure FSOutsideFragment
                     | otherwise                                -> pure FSVerified
              FQUnsafe _ -> pure FSRefuted
              FQError _  -> pure FSUnavailable
              FQResourceLimit _ -> pure FSUnavailable
  where
    -- Context for classifying the fill: sibling helper defs (so their calls
    -- resolve) + type-defs. Drop the shared copy of the hole-fn — `synthetic`
    -- replaces it — and drop property checks.
    keepAsContext (SCheck _) = False
    keepAsContext STypeDef{} = True
    keepAsContext s          = case normalizeDefStmt s of
                                 Just (n, _, _, _, _) -> n /= fname
                                 Nothing              -> False
    defNamed nm s = case normalizeDefStmt s of
                      Just (n, _, _, _, _) -> n == nm
                      Nothing              -> False

-- ---------------------------------------------------------------------------
-- v0.3: Patch handler
-- ---------------------------------------------------------------------------

doPatch :: Bool -> Bool -> GrammarMode -> FilePath -> FilePath -> IO ()
doPatch = doPatchWith ScopeNormal

-- | cascading: `refine` runs the patch lifecycle under the relaxed refine scope
-- (fill H + spawn fresh contracted sub-holes the fill references).
doRefine :: Bool -> GrammarMode -> FilePath -> FilePath -> IO ()
doRefine = doPatchWith ScopeRefine False

doPatchWith :: PatchScopeMode -> Bool -> Bool -> GrammarMode -> FilePath -> FilePath -> IO ()
doPatchWith scopeMode requireProof json gm fp patchFp = do
  ok <- guardJsonFile fp
  unless ok exitFailure
  -- Read and parse patch request
  patchRaw <- BL.readFile patchFp
  case A.decode patchRaw of
    Nothing -> do
      hPutStrLn stderr $ "Error: cannot parse " ++ patchFp ++ " as JSON"
      exitFailure
    Just patchVal ->
      case parsePatchRequest patchVal of
        Left err -> do
          hPutStrLn stderr $ "Error parsing patch request: " ++ T.unpack err
          exitFailure
        Right pr -> do
          -- cascading Stage 4: gate the spawned sub-contracts before applying (refine only).
          gate <- case scopeMode of
                    ScopeRefine -> refineGate gm fp pr
                    ScopeNormal -> pure (Right ())
          case gate of
            Left gerr -> do
              BLC.putStrLn (encode (PatchApplyError gerr))
              exitFailure
            Right () -> do
              -- REFINE-REUSE: advisory retrieval attached to the success output.
              -- Runs ALONGSIDE the gate (not part of it) — it never affects the
              -- verdict. Computed BEFORE applyPatchWithMode, which overwrites the
              -- source file on success (reuseRetrievalPass re-reads that file to
              -- diff the spawned sub-contracts, so it must see the PRE-patch
              -- source). Injected only into a ScopeRefine success.
              sugg <- case scopeMode of
                        ScopeRefine -> reuseRetrievalPass gm fp pr
                        ScopeNormal -> pure []
              result <- applyPatchWithMode scopeMode requireProof gm fp pr
              let out = case result of
                          PatchSuccess{} -> injectReuse sugg (toJSON result)
                          _              -> toJSON result
              BLC.putStrLn (encode out)
              case result of
                PatchSuccess{} -> exitSuccess
                PatchVerifyUnavailable why -> do
                  -- PATCH-FAILOPEN-1: the proof did not run, so the patch was
                  -- not applied. Exit 3 as 'llmll verify' does for a missing
                  -- solver: 1 means "rejected on its merits, change the patch";
                  -- 3 means "no verdict, fix the environment and retry the same
                  -- patch". A solver error is the second kind too. stdout stays
                  -- one JSON object; the banner goes to stderr outside --json.
                  unless json $ mapM_ (hPutStrLn stderr) (patchUnverifiedBanner why)
                  exitWith (ExitFailure 3)
                _              -> exitFailure

-- | PATCH-FAILOPEN-1: the text-mode banner for a patch whose re-verify reached
-- no verdict. Mirrors doVerify's SOLVER NOT FOUND banner.
patchUnverifiedBanner :: VerifyUnavailable -> [String]
patchUnverifiedBanner why =
  [ ""
  , "  ============================================================"
  , headline
  , "  ============================================================"
  ] ++ body ++
  [ "  The patched file was NOT written and the checkout lock is kept,"
  , "  so the same patch can be retried once the solver runs."
  , "  (This is not a pass -- no proof ran.)"
  , "  ============================================================"
  ]
  where
    (headline, body) = case why of
      SolverNotFound ->
        ( "  !!  SOLVER NOT FOUND -- PATCH NOT APPLIED, NOTHING WAS PROVEN"
        , [ "  'llmll patch' re-verifies contracts with liquid-fixpoint + z3."
          , "  Neither was found on PATH, so the contract was NOT checked."
          , ""
          , "  Install the backend locally:"
          , "    stack install liquid-fixpoint   # provides the 'fixpoint' binary"
          , "    brew install z3                 # (or apt-get install z3)"
          , ""
          ] )
      SolverFailed _ ->
        ( "  !!  SOLVER ERROR -- PATCH NOT APPLIED, NOTHING WAS PROVEN"
        , [ "  liquid-fixpoint ran but returned no SAFE/UNSAFE verdict"
          , "  (the 'solver_error' field of the JSON result has its output)."
          , ""
          ] )

-- | REFINE-REUSE: inject the advisory @reuse_suggestions@ (always present on a
-- ScopeRefine success, possibly empty) and, when any suggestion is an exact
-- contract-equivalent, a non-blocking @warnings@ array carrying @W-REUSE@.
-- Additive: the refine result JSON is unversioned, so only new keys are added.
injectReuse :: [ReuseSuggestion] -> Value -> Value
injectReuse sugg (Object o) =
  let warns = [ mkReuseWarning (rsSpawned s) (rsCandidate s)
              | s <- sugg, rsRelation s == "exact-equivalent" ]
      o1 = KM.insert "reuse_suggestions" (toJSON sugg) o
      o2 = if null warns then o1 else KM.insert "warnings" (toJSON warns) o1
  in Object o2
injectReuse _ v = v

-- | REFINE-REUSE: compute the advisory reuse suggestions for a `refine`. Mirrors
-- 'refineGate' setup — parse the source, apply the ops, diff to find the newly
-- SPAWNED sub-contracts, take the pre-refine source defs as the candidate pool —
-- then runs the retrieval driver. Graceful skip (empty) on any parse failure or
-- when there is no spawn. The subsumption tier further graceful-skips when no
-- solver is installed (mirrors 'refineGate'); the exact-key tier still runs.
reuseRetrievalPass :: GrammarMode -> FilePath -> PatchRequest -> IO [ReuseSuggestion]
reuseRetrievalPass gm fp pr = do
  raw <- BL.readFile fp
  case A.decode raw of
    Nothing     -> pure []
    Just srcVal ->
      case (parseJSONASTValue gm srcVal, applyOps (prPatch pr) srcVal) of
        (Right srcStmts, Right patchedVal) ->
          case parseJSONASTValue gm patchedVal of
            Left _      -> pure []
            Right stmts -> do
              let srcNames    = [ n | s <- srcStmts, Just (n,_,_,_,_) <- [normalizeDefStmt s] ]
                  spawnedDefs = [ (n, ps, mr, c)
                                | s <- stmts, Just (n, ps, mr, c, _) <- [normalizeDefStmt s]
                                , n `notElem` srcNames ]
                  candDefs    = [ (n, ps, mr, c)
                                | s <- srcStmts, Just (n, ps, mr, c, _) <- [normalizeDefStmt s] ]
                  aliases     = buildAliasMap stmts
              if null spawnedDefs then pure [] else do
                mLF <- do a <- findExecutable "liquid-fixpoint"
                          maybe (findExecutable "fixpoint") (pure . Just) a
                reuseRetrieval mLF aliases spawnedDefs candDefs
        _ -> pure []

-- | cascading Stage 4: the contract-quality GATE run before a `refine` applies.
-- Rejects a refine whose spawned sub-contract is vacuous — a contract most generic
-- candidates satisfy discriminates nothing, so the invented decomposition would be
-- hollow. CDP is contract-based (it scores a CONTRACT by synthesizing candidate
-- bodies), so it runs on an unfilled `?body` G. Skips when no solver is
-- installed; that skip no longer lets the refine through, because the spawned
-- sub-holes carry contracts and 'reVerify' then fails closed with
-- PatchVerifyUnavailable (PATCH-FAILOPEN-1).
refineGate :: GrammarMode -> FilePath -> PatchRequest -> IO (Either T.Text ())
refineGate gm fp pr = do
  raw <- BL.readFile fp
  case A.decode raw of
    Nothing     -> pure (Right ())
    Just srcVal ->
      case (parseJSONASTValue gm srcVal, applyOps (prPatch pr) srcVal) of
        (Right srcStmts, Right patchedVal) ->
          case parseJSONASTValue gm patchedVal of
            Left _      -> pure (Right ())   -- parse/type errors surface later in re-typecheck
            Right stmts -> do
              let nameOf s     = fmap (\(n,_,_,_,_) -> n) (normalizeDefStmt s)
                  srcNames     = [ n | s <- srcStmts, Just n <- [nameOf s] ]
                  spawnedNames = [ n | s <- stmts, Just n <- [nameOf s], n `notElem` srcNames ]
                  spawnedDefs  = [ (n, ps, mr, c)
                                 | s <- stmts, Just (n, ps, mr, c, _) <- [normalizeDefStmt s]
                                 , n `notElem` srcNames ]
                  isTypeDefS s = case s of STypeDef{} -> True; _ -> False
                  gateStmts    = [ s | s <- stmts
                                     , isTypeDefS s || maybe False (`elem` spawnedNames) (nameOf s) ]
                  aliases      = buildAliasMap stmts
              if null spawnedNames then pure (Right ()) else do
                -- cascade-l3: feasibility (no-miracle) gate. Reject a spawned
                -- sub-contract that no body can discharge — some input satisfying
                -- `pre` with no `result` satisfying the post (∃input. pre ∧
                -- ∀result. ¬post). Runs BEFORE the heavier CDP vacuity pass so an
                -- infeasible spawn short-circuits. Fail-open: no z3, or an
                -- out-of-fragment / unknown result, falls through to CDP unchanged.
                mZ3  <- findExecutable "z3"
                feas <- case mZ3 of
                          Nothing -> pure (Right ())
                          Just z3 -> firstInfeasibleSpawn z3 aliases spawnedDefs
                case feas of
                  Left msg -> pure (Left msg)
                  Right () -> do
                    mLF <- do a <- findExecutable "liquid-fixpoint"
                              maybe (findExecutable "fixpoint") (pure . Just) a
                    case mLF of
                      Nothing    -> pure (Right ())   -- no solver → skip (graceful)
                      Just lfBin -> do
                        results <- computeCDPFor gm CDPScopeAllDefLogic
                                     (checkCDPCandidate gm lfBin [ s | s <- gateStmts, isTypeDefS s ])
                                     Map.empty gateStmts
                        -- Vacuity signal: a TRIVIAL (identity/constant) body satisfies the
                        -- invented contract → it discriminates no real implementation. This is
                        -- the principled CDP signal (WarnIdentity/ConstSatisfiesPost); the raw
                        -- satisfying-fraction is unreliable on an unfilled G (CDP needs the
                        -- function's own verification status to disambiguate tight-vs-inconsistent).
                        let isTrivialSat WarnIdentitySatisfiesPost = True
                            isTrivialSat WarnConstSatisfiesPost    = True
                            isTrivialSat _                          = False
                            vac = [ n | (n, r) <- Map.toList results
                                      , n `elem` spawnedNames
                                      , any isTrivialSat (cdpWarnings r) ]
                        case vac of
                          (n:_) -> pure $ Left $
                            "refine gate: spawned sub-contract '" <> n <> "' is vacuous \8212 a "
                            <> "trivial (identity/constant) body already satisfies it, so it "
                            <> "discriminates no real implementation; strengthen the contract"
                          [] -> pure (Right ())
        _ -> pure (Right ())

-- | cascade-l3 feasibility gate driver: return the first spawned sub-contract that
-- z3 proves INFEASIBLE (sat on ∃input. pre ∧ ∀result. ¬post), with its minimal
-- witnessing input; Right () if every spawn is Feasible or Abstains. Fail-open —
-- only a definitive 'Infeasible' rejects.
firstInfeasibleSpawn
  :: FilePath -> AliasMap
  -> [(Name, [(Name, Type)], Maybe Type, Contract)] -> IO (Either T.Text ())
firstInfeasibleSpawn _  _  []                      = pure (Right ())
firstInfeasibleSpawn z3 am ((n, ps, mr, c) : rest) = do
  v <- feasibilityOf z3 am ps mr c
  case v of
    Infeasible w -> pure $ Left $
      "refine gate: spawned sub-contract '" <> n <> "' is infeasible \8212 at "
      <> renderWitness w <> " (satisfying pre) no result satisfies the "
      <> "postcondition; tighten the precondition"
    _            -> firstInfeasibleSpawn z3 am rest

-- ---------------------------------------------------------------------------
-- VERIFY-HEADLINE-1: the SAFE headline says what was proved
-- ---------------------------------------------------------------------------

-- | The proved set behind a SAFE verdict (docs/design/verify-headline-proposal.md).
-- A function is CONTRACTED when it carries a postcondition after DEF-RET
-- return-refinement folding, the same effective post the '.verified.json'
-- sidecar credits. A contracted function is PROVED when it is body-faithful,
-- and ASSUMED otherwise: a body fallback, a hole body, a non-linear skip, or a
-- 'letrec' (which emits no body VC). All three lists keep source order.
data HeadlineCounts = HeadlineCounts
  { hcContracted :: [Name]
  , hcProved     :: [Name]
  , hcAssumed    :: [Name]
    -- HEADLINE-TERM-1: proved functions whose proof holds only if a function
    -- they reach terminates, each with that function (the "via").
  , hcTermAssumed   :: [(Name, Name)]
    -- STRICT-XMOD-1: proved functions (not already in 'hcTermAssumed') whose
    -- proof uses an unproved imported contract, each with that import.
  , hcImportAssumed :: [(Name, Name)]
    -- GENERIC-UNINST-HEADLINE-1: generics of this file with no instance that
    -- owe a check ('unverifiedGenerics'). They are not in 'hcContracted', which
    -- counts the definitions the verifier read.
  , hcGenericUnverified :: [Name]
  }

-- | 'erBodyFallback' is not the assumed set: it also lists functions with no
-- post ('FallbackNoPost'), which have nothing to prove. So the contracted set
-- is read from the source, with the EMITTER's inputs: the cache-aware alias
-- map and the checker-inferred return type when none is written (the
-- emitter's 'effRet'). An inferred refinement-aliased return is a post the
-- emitter tries to prove, so it counts; hangman's 'state-max-wrong' is one.
-- The body-faithful list then decides proved.
headlineCounts :: AliasMap -> Map.Map Name Type -> [Statement] -> [Name]
               -> Map.Map Name Name -> Map.Map Name Name -> [Name] -> HeadlineCounts
headlineCounts aliases retTypes stmts faithful termCl importCl genericUnverified =
  HeadlineCounts contracted proved assumed termAssumed importAssumed genericUnverified
  where
    termAssumed   = [ (n, v) | n <- proved, Just v <- [Map.lookup n termCl] ]
    importAssumed = [ (n, v) | n <- proved, Map.notMember n termCl
                             , Just v <- [Map.lookup n importCl] ]
    faithfulS  = Set.fromList faithful
    contracted = dedupe Set.empty
      [ n
      | s <- stmts
      , Just (n, mRet, c) <- [postCarrier s]
      , let effRet = maybe (Map.lookup n retTypes) Just mRet
      , isJust (contractPost (augmentContractPost aliases effRet c)) ]
    proved     = filter (`Set.member` faithfulS) contracted
    assumed    = filter (`Set.notMember` faithfulS) contracted
    postCarrier s = case normalizeDefStmt s of
      Just (n, _, mRet, c, _) -> Just (n, mRet, c)
      Nothing -> case s of
        SLetrec n _ mRet c _ _ -> Just (n, mRet, c)
        _                      -> Nothing
    dedupe _ [] = []
    dedupe seen (n : ns)
      | Set.member n seen = dedupe seen ns
      | otherwise         = n : dedupe (Set.insert n seen) ns

-- | True only when there is something proved, nothing assumed, and no
-- generic that owes a check left without an instance. A program
-- with no contracted function is NOT all-proved: vacuous truth here is the
-- defect this row removes.
headlineAllProved :: HeadlineCounts -> Bool
headlineAllProved h = not (null (hcContracted h)) && null (hcAssumed h)
                    && null (hcTermAssumed h) && null (hcImportAssumed h)
                    && null (hcGenericUnverified h)

-- | The text-mode headline on 'FQSafe'. The all-proved line is byte-identical
-- to the pre-VERIFY-HEADLINE-1 line, and every line keeps the literal
-- 'SAFE (liquid-fixpoint)' that consumers key on.
--
-- NOPOST-CALLPRE-HEADLINE-1: 'unchecked' is the 'allUncheckedCallPres' list. A
-- call whose callee pre nothing checked is not a proof, so the check mark
-- needs it empty; the warning names each call. CALLPRE-HEADLINE-JSON-1: the
-- JSON 'all_proved' key is 'headlineAllProved' AND this list empty, so it is
-- true exactly when this function's first line starts with the check mark;
-- the JSON 'call_pre_unchecked' key lists the same edges.
safeHeadlineLines :: FilePath -> HeadlineCounts -> [(Name, Name)] -> [T.Text]
safeHeadlineLines fp h unchecked
  | headlineAllProved h && null unchecked = [ "\x2705 " <> verdict ]
  | null (hcContracted h) =
      -- GENERIC-UNINST-HEADLINE-1: a generic with no instance may owe a
      -- check, so the reason is that generic.
      (warn <> verdict <> ", nothing proved: "
        <> T.intercalate "; " ((if null generics then ["no function carries a postcondition"] else genericClause)
                               ++ uncheckedClause))
      : (genericHint ++ uncheckedHint)
  | otherwise = (warn <> verdict <> ", " <> T.intercalate "; " (clauses ++ genericClause ++ uncheckedClause))
                  : (hints ++ genericHint ++ uncheckedHint)
  where
    generics = hcGenericUnverified h
    one      = length generics == 1
    genericClause =
      [ tshow (length generics) <> (if one then " generic" else " generics")
          <> " not verified (no call gives " <> (if one then "it" else "them") <> " a type): "
          <> T.intercalate ", " generics
      | not (null generics) ]
    genericHint =
      [ "   (call " <> (if one then "it" else "each") <> " once at a concrete type in this file to verify it)"
      | not (null generics) ]
    uncheckedClause =
      [ tshow (length unchecked) <> " call-pre unchecked: "
          <> T.intercalate ", " [ f <> " -> " <> c | (f, c) <- unchecked ]
      | not (null unchecked) ]
    uncheckedHint =
      [ "   (an unchecked call is not checked against the callee's pre: the caller has no body VC, or the call is in a lambda or passes the function as a value)"
      | not (null unchecked) ]
    counts = tshow (length (hcProved h)) <> " of "
               <> tshow (length (hcContracted h)) <> " contracted functions proved"
    -- The v0.26.1 'partial:' text stays byte-identical when something is assumed.
    base
      | null (hcAssumed h) = counts
      | otherwise = "partial: " <> counts <> "; "
          <> tshow (length (hcAssumed h)) <> " assumed, not proved: "
          <> T.intercalate ", " (hcAssumed h)
    termN   = length (hcTermAssumed h)
    clauses = [ base ]
      ++ [ tshow termN <> " proved only if "
             <> (if termN == 1 then "it terminates" else "they terminate")
             <> ": " <> renderVia (hcTermAssumed h)
         | termN > 0 ]
      ++ [ tshow (length (hcImportAssumed h)) <> " proved on unproved imported contracts: "
             <> renderVia (hcImportAssumed h)
         | not (null (hcImportAssumed h)) ]
    -- Each hint appears only when it is true of this program: strict-core
    -- refuses assumed functions and callers of unproved imports, and admits a
    -- function proved at partial correctness.
    hints =
      [ if null (hcImportAssumed h)
          then "   (--strict-verified-core fails on assumed functions)"
          else "   (--strict-verified-core fails on assumed functions and their callers)"
      | not (null (hcAssumed h) && null (hcImportAssumed h)) ]
      ++ [ "   (termination: add a (decreases \x2026) measure to the recursive function; see --trust-report)"
         | termN > 0 ]
    verdict = T.pack fp <> " \8212 SAFE (liquid-fixpoint)"
    warn    = "\x26A0\xFE0F  "

-- | HEADLINE-TERM-1: every function whose proof holds only if a function it
-- reaches terminates, mapped to that function. The undischarged cycles are
-- computed over the whole program; the entry's discharge comes from the
-- caller (this run's solver, or the sidecar on a render-only path) and each
-- import's from its staleness-gated sidecar.
termClosureOf :: ModuleCache -> [Statement] -> Set.Set Name -> Map.Map Name Name
termClosureOf cache stmts entryDischarged =
  let g = qualifiedCallGraph cache stmts
  in callerClosure g (undischargedCycleMembers g
                        (withImportDischarge cache entryDischarged))

-- | STRICT-XMOD-1: the given entry functions whose proof uses an unproved
-- imported contract, each with the import it reaches, in the given order.
importAssumedOf :: ModuleCache -> [Statement] -> [Name] -> [(Name, Name)]
importAssumedOf cache stmts fns =
  let cl = callerClosure (qualifiedCallGraph cache stmts) (importUnprovedFns cache)
  in [ (n, v) | n <- fns, Just v <- [Map.lookup n cl] ]

-- | @use (via loop.spin)@; a function that is its own via prints bare.
renderVia :: [(Name, Name)] -> T.Text
renderVia = T.intercalate ", " . map (\(n, v) -> if n == v then n else n <> " (via " <> v <> ")")

viaJson :: [(Name, Name)] -> [Value]
viaJson = map (\(n, v) -> object ["name" .= n, "via" .= v])

-- ---------------------------------------------------------------------------
-- v0.3: contract extraction helper (used by doVerify)
-- ---------------------------------------------------------------------------

-- | Extract (name, contract) from a statement, if it has one.
extractContract :: Statement -> Maybe (Name, Contract)
extractContract (SDefLogic name _ _ c _)  = Just (name, c)
extractContract (SLetrec name _ _ c _ _)  = Just (name, c)
extractContract (SDef      name _ _ c _)  = Just (name, c)
extractContract (SDefShell name _ _ c _ _ _)  = Just (name, c)
extractContract _                         = Nothing

-- ---------------------------------------------------------------------------
-- v0.3.1: event log replay
-- ---------------------------------------------------------------------------

doReplay :: Bool -> GrammarMode -> FilePath -> FilePath -> IO ()
doReplay json gm srcFp logFp = do
  -- TOOL-ENCODING-1. An event log is not source, so a decode failure is not a
  -- parse diagnostic; it takes doReplay's own failure idiom. The log is written
  -- as UTF-8 by every generated program since v0.14.90, so reading it through
  -- the ambient locale was the same defect one command over.
  logBytes <- BS.readFile logFp
  logContents <- case decodeSourceUtf8 logFp logBytes of
    Left d  -> do
      hPutStrLn stderr (T.unpack (diagMessage d))
      exitFailure
    Right t -> pure t
  let entries = parseEventLog logContents
  if null entries
    then do
      hPutStrLn stderr $ "No events found in " ++ logFp
      exitFailure
    else do
      unless json $
        putStrLn $ "Event log: " ++ show (length entries) ++ " events found in " ++ logFp

      -- W-REPLAY-INIT: :init's command is performed through llmll_perform
      -- before the loop and is deliberately NOT logged (CodegenHs.hs:1543-1546).
      -- Its output still reaches the same stdout stream replay reads, so if it
      -- writes anything, the bytes on the wire are not the bytes the log
      -- accounts for and alignment is not guaranteed. Measured at v0.14.82:
      -- an :init printing "init-ran" (no trailing newline) FUSES with the first
      -- event's line, breaking seq 0 only; an :init printing "init-ran\n"
      -- shifts every event and matches nothing. Replay cannot correct for
      -- either, because the stray line count is the newline count of an output
      -- the log does not record. Warn rather than fail: the program may print
      -- nothing (a (wasi.io.stdout "") init replays clean), which is not
      -- decidable from the source. The repair is REPLAY-INJECT's.
      mStmts <- loadStatements json gm srcFp
      case mStmts of
        Left _   -> pure ()   -- the build below reports the parse failure
        Right ss -> unless json $
          forM_ [ () | SDefMain{defMainMode = ModeConsole, defMainInit = Just _} <- ss ] $ \_ ->
            hPutStrLn stderr $
              "warning: W-REPLAY-INIT: this program's :init performs a command before the loop "
              ++ "and its output is not recorded in the event log; if it writes to stdout, "
              ++ "replay alignment is not guaranteed and divergences may be reported against "
              ++ "the wrong event."

      -- Build the program to get an executable
      let modName  = takeBaseName srcFp
          -- BUG-2 (v0.14.3): the executable's on-disk name is the
          -- hpack/Cabal-sanitized name (underscores -> hyphens; see
          -- CodegenHs.sanitizePkgName / emitPackageYaml), not the raw
          -- filename-derived modName. Both must agree or `which` below
          -- looks for a binary that was never built under that name.
          execName = T.unpack (sanitizePkgName (T.pack modName))
          outDir   = "generated/" ++ modName
      unless json $ putStrLn $ "Building " ++ srcFp ++ " ..."
      -- BUG-1 (v0.14.3): doBuild/doBuildFromJson always terminate the whole
      -- process via exitSuccess/exitFailure on every path (see doBuild and
      -- doBuildFromJson below), which previously killed `llmll replay`
      -- outright before it ever reached runReplay. runCapturingExit
      -- (LLMLL.Replay) intercepts that ExitCode instead of letting it
      -- propagate to the RTS, so a successful build lets replay continue
      -- and a failed build still exits with the build's own failure code
      -- (no silent swallow).
      buildCode <- runCapturingExit (doBuild json gm srcFp Nothing False False False ContractsFull)
      case buildCode of
        ExitSuccess       -> pure ()
        code@(ExitFailure _) -> exitWith code

      -- Find the executable (stack build puts it in .stack-work). `cwd` must
      -- point at the generated package's own directory so `stack exec`
      -- resolves the project whose .stack-work actually has the binary.
      let execFinder = (proc "stack" ["exec", "which", execName])
                        { std_out = CreatePipe, cwd = Just outDir }
      (_, Just hexec, _, ph) <- createProcess execFinder
      execPath <- hGetLine hexec
      _ <- waitForProcess ph

      if null execPath
        then do
          hPutStrLn stderr $ "Could not find executable for " ++ execName
          exitFailure
        else do
          unless json $ putStrLn $ "Running replay against " ++ execPath ++ " ..."
          result <- runReplay execPath entries
          putStrLn $ show (replayMatched result) ++ "/" ++ show (replayTotal result) ++ " events matched"
          -- Both halves arrive control-character-escaped from
          -- LLMLL.Replay.escapeForDiag, so a multi-line event's report stays
          -- on ONE line. Do not print raw values here: before the escape a
          -- step whose output was two lines split its own DIVERGE report
          -- across two lines and the trailing half looked like a stray.
          forM_ (replayDiverged result) $ \(sq, expected, actual) ->
            putStrLn $ "  DIVERGE seq " ++ show sq
                    ++ ": expected=\"" ++ T.unpack expected
                    ++ "\" actual=\"" ++ T.unpack actual ++ "\""
          when (replayMatched result /= replayTotal result) exitFailure

-- ---------------------------------------------------------------------------
-- spec (v0.3.4)
-- ---------------------------------------------------------------------------

doSpec :: Bool -> IO ()
doSpec jsonOut =
  if jsonOut
    then TIO.putStr agentSpecJSON
    else TIO.putStr agentSpecText

-- ---------------------------------------------------------------------------
-- version
-- ---------------------------------------------------------------------------

doVersion :: Bool -> IO ()
doVersion json =
  if json
    then TIO.putStrLn . TL.toStrict . encodeToLazyText $
           object ["version" .= showVersion version]
    else TIO.putStrLn $ T.pack ("llmll " ++ showVersion version)

-- ===========================================================================
-- PROOF-ARTIFACT (staged MVP) — assembly, solver-meta capture, fail-closed replay
-- ===========================================================================

-- | "sha256:" hash of the source file bytes (recomputable at replay).
-- | FALLBACK-CENSUS-1: the definition form of every contract-bearing
-- top-level function.
--
-- The census needs it for two readings the cause alone cannot give. First, the
-- ratio's denominator is functions WITH a post, and a reader checking the
-- figure has to see how many functions the file declares at all. Second, the
-- driver is built of `def-shell` (about 360 against about fifty `def`), and
-- `SHELL-FALLBACK-SILENT-1` asks how large the silent-downgrade population is;
-- that row cannot be sized without splitting the fallbacks by form.
fnKindMap :: [Statement] -> Map.Map T.Text T.Text
fnKindMap stmts = Map.fromList $ concatMap one stmts
  where
    one (SDef n _ _ _ _)         = [(n, "def")]
    one (SDefShell n _ _ _ _ _ _)  = [(n, "def-shell")]
    one (SDefLogic n _ _ _ _)    = [(n, "def-logic")]
    one (SDefInvariant n _ _ _ _) = [(n, "def-invariant")]
    one (SLetrec n _ _ _ _ _)    = [(n, "letrec")]
    one _                        = []

sourceHashOf :: FilePath -> IO T.Text
sourceHashOf fpath = do
  bytes <- PABS.readFile fpath
  let hex = T.pack $ concatMap (\b -> let h = showHex b "" in if length h == 1 then '0':h else h)
                               (PABS.unpack (PASHA.hash bytes))
  pure ("sha256:" <> hex)

-- | Pin the determinism inputs (§4.3): fixpoint + z3 versions and the option set.
captureSolverMeta :: FilePath -> IO SolverMeta
captureSolverMeta lfBin = do
  lim <- getSolverLimits
  fpv <- probe lfBin ["--numeric-version"]
  z3v <- do mz3 <- findExecutable "z3"
            maybe (pure "unavailable") (\z3 -> probe z3 ["--version"]) mz3
  pure SolverMeta { smFixpointVersion = fpv, smZ3Version = z3v
                  , smOptions = ["-q", "--json"]
                  -- VERIFY-BUDGET-1: the limits this run's solver ran under.
                  , smResourceLimits = Just (renderLimits lim) }
  where
    probe bin args = do (_c, o, _e) <- readProcessWithExitCode bin args ""
                        pure (T.strip (T.pack o))

-- | FQ-OUT-SPECIAL-1: the number of constraints in a stored @.fq@ text: the
-- lines that are exactly @constraint:@, as 'emitFQFile' writes each one.
countConstraintBlocks :: T.Text -> Int
countConstraintBlocks = length . filter (== "constraint:") . T.lines

fqToSolverResult :: FQVerifyResult -> SolverResult
fqToSolverResult FQSafe       = RSafe
fqToSolverResult (FQUnsafe _) = RUnsafeRefuted
fqToSolverResult (FQError _)  = RNoVC
fqToSolverResult (FQResourceLimit _) = RNoVC

-- | Re-project the trust report into the artifact, minting every per-function
-- record through the §4.1 kernel. A refuted body VC is pre-demoted off the positive
-- axis (it did not verify); the kernel still guards the deserialization path.
-- | SIDECAR-ADMIT-1 (v0.23.7): read the '.verified.json' sidecar the way every
-- consumer should read it. Two read-side passes, in this order:
--
--   1. 'downgradeStaleVerifiedSidecar' — the record must still describe the live
--      source. A stale or unhashed positive tier is demoted. This is NOT a
--      failure: the run continues on the demoted value and re-proves.
--   2. 'downgradeContradictedTiers' — the record must not contradict what THIS
--      run computed. A positive tier on a function whose body left the
--      body-faithful fragment is demoted, and IS a failure: the compiler held
--      both inputs and found them inconsistent.
--
-- Before this, seven of nine 'loadVerified' call sites read the file raw. The
-- two diagnostic lists are returned separately because only the second one
-- changes the exit status ('contradictionExit').
loadCheckedSidecar :: ModuleCache -> KeyEnv -> FilePath -> [Statement] -> Map.Map Name (T.Text, [T.Text])
                   -> IO (Map.Map Name ContractStatus, [T.Text], [T.Text])
loadCheckedSidecar cache ke fp stmts marks = do
  raw <- loadVerified fp
  let (gated,   staleDiags)   = downgradeStaleVerifiedSidecarIn cache ke stmts raw
      (checked, contraDiags)  = downgradeContradictedTiers marks gated
  pure (checked, map snd staleDiags, contraDiags)

-- | SIDECAR-ADMIT-1 unit 3: a run that DETECTED an evidence contradiction does
-- not exit 0. The consequence follows the detection capability of the
-- invocation, not a severity preference: a render with no emit result behind it
-- (the plain '--trust-report' early exit) cannot detect and therefore keeps its
-- exit status, while a run holding both inputs must not report success on
-- evidence it has just refused.
--
-- Exit code 4 is distinct from 1 (solver UNSAFE), 2 (artifact not found) and
-- 3 (solver unavailable), so a caller can tell a laundered-evidence refusal from
-- a disproved contract. It ESCALATES FROM SUCCESS ONLY: every call site guards
-- this on the status the run would otherwise report, so an already-failing run
-- keeps its more specific code and no existing non-zero status is rewritten.
--
-- The message goes to stderr in JSON mode, which keeps stdout a single valid
-- JSON document and touches no schema. Before this, the artifact kernel's
-- refusal was printed under 'unless json', so a '--json' consumer saw exit 0,
-- a SAFE verdict and an absent artifact with no explanation anywhere.
--
-- TRUST-REPORT-GATE-1: the exit goes through the caller's 'finishVerify' (the
-- second argument), so under '--json' the one envelope still prints, with
-- 'exit_code' 4. The refusal message stays on stderr in JSON mode.
contradictionExit :: Bool -> (ExitCode -> IO ()) -> [T.Text] -> IO ()
contradictionExit _    _      []    = pure ()
contradictionExit json finish diags = do
  let hdr = "ERROR: laundered evidence refused (SIDECAR-ADMIT-1):" :: T.Text
  if json
    then mapM_ (hPutStrLn stderr . T.unpack) (hdr : diags)
    else mapM_ TIO.putStrLn (hdr : diags)
  finish (ExitFailure 4)

buildProofArtifact :: FilePath -> T.Text -> SolverMeta -> FQVerifyResult -> EmitResult -> TrustReport
                   -> Either LaunderError ProofArtifact
buildProofArtifact srcPath srcHash meta fqResult emitR trust = do
  fns <- mapM (mkFnRecord . entryToInputs) (trEntries trust)
  pure ProofArtifact
    { paVersion       = proofArtifactVersion
    , paComposed      = liveComposedVersions  -- TRUST-REPORT-GATE-1 (C1): computed, not hard-coded
    , paSourcePath    = T.pack srcPath
    , paSourceHash    = Just srcHash
    , paSolver        = meta
    , paCodegenSemVer = codegenSemanticsVersion
    , paSolverResult  = fqToSolverResult fqResult
    , paVc            = erFQText emitR
    , paUnsatCore     = Nothing
    , paFunctions     = fns
    , paCertificate   = Nothing
    }
  where
    fallbackCauses  = Map.fromList (erBodyFallbackCauses emitR)  -- FALLBACK-REASON-CONST-1
    bodyFaithfulSet = Set.fromList (erBodyFaithfulFns emitR)
    -- This run's evidence drives the tier (the sidecar may be stale/absent on a
    -- first verify): a body-faithful fn whose VC was not refuted IS verified
    -- (refutedSet = body-faithful fns the solver reported UNSAFE), so
    -- body-faithful \ refuted = body-faithful fns proven SAFE.
    entryToInputs te =
      let refuted = teName te `Set.member` trRefutedFns trust
          -- CLAUSE-WELLDEF-1: an ill-defined function is not verified, even
          -- when its truth constraints held (the kernel refuses the pair).
          illDef  = teName te `Set.member` trIllDefinedFns trust
          tier | refuted || illDef                      = TAsserted
               | teName te `Set.member` bodyFaithfulSet = TVerified
               | otherwise                              = tierOf (teEffectivePostLevel te)
      in FnInputs
           { fiName           = teName te
           , fiTier           = tier
           , fiCallerObligs   = map coObRequires (teCallerObligations te)
           , fiFallbackReason = renderFallbackCause <$> Map.lookup (teName te) fallbackCauses
           , fiRefuted        = refuted
           , fiDiscrim        = Nothing
           , fiIllDefined     = illDef
           }
    tierOf Nothing                      = TNoContract
    tierOf (Just (DLVerified _))        = TVerified
    tierOf (Just (DLVerifiedLean _))    = TVerified  -- peer of verified (proven strength)
    tierOf (Just (DLTested _))          = TTested
    -- OBLIG-PBT-5b: joint-tested is a positive tested tier for the (coarser)
    -- proof-artifact; the tested-joint distinction is retained in the trust report.
    tierOf (Just (DLTestedJoint _))     = TTested
    tierOf (Just DLAsserted)            = TAsserted

-- | Re-derive + check a recorded artifact, fail-closed (§4.3).
doReplayArtifact :: Bool -> GrammarMode -> FilePath -> IO ()
doReplayArtifact json gm artFp = do
  exists <- doesFileExist artFp
  if not exists
    then TIO.putStrLn ("ERROR: artifact not found: " <> T.pack artFp) >> exitWith (ExitFailure 2)
    else do
      raw <- BL.readFile artFp
      case A.eitherDecode raw :: Either String ProofArtifact of
        Left e -> do
          TIO.putStrLn ("ERROR: proof-artifact rejected (parse / §4.1 invariant): " <> T.pack e)
          exitWith (ExitFailure 2)
        Right art -> do
          srcExists  <- doesFileExist (T.unpack (paSourcePath art))
          recomputed <- if srcExists then Just <$> sourceHashOf (T.unpack (paSourcePath art)) else pure Nothing
          -- BYTES-LEN-RANGE-1: the named source must still pass `check` under
          -- this binary ('classifyReplayChecked'). A missing source already
          -- fails closed on the hash axis, so only an existing one is checked.
          -- The check runs before the solver: a refused source needs no replay.
          srcChecks <- if srcExists
            then do
              mSrc <- loadStatementsMulti json gm (T.unpack (paSourcePath art))
              pure $ case mSrc of
                Left ()                 -> False
                Right (stmts, cache, _) ->
                  reportSuccess (fst (typeCheckWithCacheRet gm cache emptyEnv stmts))
            else pure True
          unless srcChecks $ do
            TIO.putStrLn ("\x26d4 replay FAILED CLOSED: the named source no longer passes `llmll check` (" <> paSourcePath art <> ")")
            exitWith (ExitFailure 1)
          mLF <- do a <- findExecutable "liquid-fixpoint"
                    maybe (findExecutable "fixpoint") (pure . Just) a
          case mLF of
            Nothing -> TIO.putStrLn "ERROR: liquid-fixpoint not on PATH — cannot replay" >> exitWith (ExitFailure 3)
            Just lfBin -> do
              -- VERIFY-BUDGET-1: replay under the limits the artifact recorded,
              -- so its solver metadata matches. An artifact from before the
              -- guard recorded none; the replay then runs under this run's
              -- limits and records none either.
              let recorded = smResourceLimits (paSolver art)
              forM_ (recorded >>= parseLimits) setSolverLimits
              meta0 <- captureSolverMeta lfBin
              let meta = case recorded of
                    Nothing -> meta0 { smResourceLimits = Nothing }
                    Just _  -> meta0
              -- FQ-OUT-SPECIAL-1: a private temp file, not the shared
              -- /tmp/llmll-replay-artifact.fq, and the count check against the
              -- constraint blocks of the stored VC. No verdict ('FQError',
              -- 'FQResourceLimit') maps to 'RNoVC', which fails closed.
              (rerunFQ, _) <- solveFQText lfBin (countConstraintBlocks (paVc art)) (paVc art) []
              let rerun  = fqToSolverResult rerunFQ
                  outcome0 = classifyReplayChecked srcChecks recomputed meta rerun art
              -- MUL-VAR-1 ("Verdict and recheck", Replay): a stored VC that
              -- holds a product and reproduced UNSAFE reruns the native
              -- recheck, so a recorded 'refuted' (or a fallback the recheck
              -- did not validate) must come back from it, else fail closed.
              outcome <- if recheckReplayNeeded art outcome0
                then do
                  rr <- rerunRecheckForReplay json gm art rerunFQ
                  pure (classifyRecheckReplay rr art outcome0)
                else pure outcome0
              case outcome of
                ReplayReproduced r ->
                  TIO.putStrLn ("\x2705 replay reproduced verdict: " <> T.pack (show r)) >> exitSuccess
                ReplayFailClosed reason ->
                  TIO.putStrLn ("\x26d4 replay FAILED CLOSED: " <> reason) >> exitWith (ExitFailure 1)

-- | MUL-VAR-1 ("Verdict and recheck", Replay): rerun the native recheck on
-- the stored VC. The recheck reads the emitter's constraint table, marks and
-- monomial table, which the artifact does not store, so the named source is
-- emitted again by the verify recipe and must give the stored VC byte for
-- byte; otherwise the recheck cannot be rerun and the replay fails closed.
-- The artifact format does not change.
rerunRecheckForReplay :: Bool -> GrammarMode -> ProofArtifact -> FQVerifyResult -> IO RecheckReplay
rerunRecheckForReplay json gm art rerunFQ = do
  let fp = T.unpack (paSourcePath art)
  mSrc <- loadStatementsMulti json gm fp
  case mSrc of
    Left () -> pure (RecheckNotRerun "the named source does not load")
    Right (srcStmts, cache, _) -> do
      let (_, rt0, sites) = typeCheckWithCacheRetSites gm cache emptyEnv srcStmts
          (stmts, _, copyRets) = specializeWithRet rt0 cache sites srcStmts
          retTypes = Map.union copyRets rt0
      -- DIV-POST-WD-EVIDENCE-1: the same proved-callee set as the verify path,
      -- so the recheck emits the stored VC byte for byte.
      emitR <- emitFixpointWithCache defaultEmitOptions { emitBodyVCs = True, emitProvedCallees = importProvedFns cache } fp cache retTypes stmts
      if erFQText emitR /= paVc art
        then pure (RecheckNotRerun "the named source no longer emits the stored VC")
        else do
          (ao, _) <- recheckVerdict emitR rerunFQ
          pure (RecheckRerun
                  (Set.fromList [ f | ((f, _), _) <- recheckCandidates emitR rerunFQ ])
                  (aoRefuted ao)
                  (aoIllDefined ao)
                  (Set.fromList (aoFallbackFns ao)))

-- | BUILD-DIR-REUSE. Remove what a previous build of a DIFFERENT program left
-- in outDir: its .cabal file, which makes Stack refuse the directory (S-368),
-- and its executable under each .stack-work/install/*/*/*/bin, which leaves
-- two binaries where a caller expects one. See 'staleCabalFiles' and
-- 'staleExecutables'. The dependency build in .stack-work is kept.
removeStaleCabal :: FilePath -> T.Text -> IO ()
removeStaleCabal outDir modName = do
  entries <- listDirectory outDir
  mapM_ (removeFile . (outDir </>)) (staleCabalFiles modName entries)
  bins <- installBinDirs (outDir </> ".stack-work" </> "install")
  mapM_ (\b -> listDirectory b >>= mapM_ (removeFile . (b </>)) . staleExecutables modName) bins
  where
    -- .stack-work/install/<platform>/<snapshot-hash>/<ghc-version>/bin
    installBinDirs root = do
      l1 <- subdirs root
      l2 <- concat <$> mapM subdirs l1
      l3 <- concat <$> mapM subdirs l2
      filterM doesDirectoryExist (map (</> "bin") l3)
    subdirs d = do
      ok <- doesDirectoryExist d
      if not ok then pure [] else do
        es <- listDirectory d
        filterM doesDirectoryExist (map (d </>) es)
