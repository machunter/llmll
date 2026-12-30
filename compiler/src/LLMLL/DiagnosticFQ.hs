-- |
-- Module      : LLMLL.DiagnosticFQ
-- Description : Parse liquid-fixpoint output → [Diagnostic] with JSON Pointers.
--
-- D4: liquid-fixpoint returns SAFE or UNSAFE with constraint IDs.
-- We map each failed constraint ID back to a Diagnostic using the ConstraintTable
-- built by FixpointEmit. The Diagnostic carries a JSON Pointer to the original
-- .ast.json location so AI agents can iterate precisely.

module LLMLL.DiagnosticFQ
  ( -- * Constraint origin table
    ConstraintOrigin(..)
  , ConstraintTable
    -- * Parse liquid-fixpoint output
  , FQVerifyResult(..)
  , parseFQResult
  , parseFQResultJSON
  , parseFQOutcome
  , runFQSolver
    -- * FQ-OUT-SPECIAL-1: solve only a private file, and check the count
  , parseFQNumCstr
  , decideSolved
  , solveFQText
  , resourceStopText
  , resourceStopValue
    -- * Where the constraint file and the run build directory go
  , fqPathFor
  , runDirFor
  , llmllTempRoot
  , resolveTempRoot
  , pathTag
  , fqResultToReport
    -- * CLAUSE-WELLDEF-1: definedness obligations in the report
  , isWdClause   -- re-exported from "LLMLL.Emit.Tag"
  , WdFailKind(..)
  , WdReportCtx(..)
  , emptyWdReportCtx
  , fqResultToReportWD
    -- * BYTES-TABULATE-1: the T1, T2 and T3 texts
  , tabulateObligationText
  , divisionObligationText
    -- * VERIFY-NOVERDICT-HEADLINE-1: the headline of a non-SAFE run
  , nonSafeHeadline
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Set (Set)
import qualified Data.Set as Set
import Data.Maybe (mapMaybe, fromMaybe, listToMaybe)
import qualified Data.Aeson as A
import Data.Aeson (Value(..))
import qualified Data.Aeson.KeyMap as KM
import Data.Aeson.Types (parseMaybe, parseJSON)
import qualified Data.Text.Encoding as TE
import qualified Data.ByteString.Lazy as BL
import Data.Foldable (toList)
import System.Exit (ExitCode(..))
import System.FilePath (takeBaseName, isRelative, (</>))
import Numeric (showHex)
import qualified Crypto.Hash.SHA256 as SHA
import qualified Data.ByteString as BS

import LLMLL.FixpointIR (FQConstraintId)
import LLMLL.Emit.Tag
  ( ClauseTag(..), BodyArm(..), WdClause(..), CallPreKind(..), renderClauseTag
  , callPreKind, callPreSlotOf, isWdClause, isBodyPost, isMeasureClause )
import LLMLL.SolverGuard (ResourceStop(..), SolverLimits(..), renderStopKind, runSolverGuarded, solverFormText)
import Control.Exception (IOException, SomeException, bracket, try)
import System.Directory (getTemporaryDirectory, makeAbsolute, removeFile)
import System.Environment (lookupEnv)
import System.IO (hClose, openBinaryTempFile)
import LLMLL.Diagnostic
  ( Diagnostic(..), DiagnosticReport(..), Severity(..)
  , mkError, mkWarning, reportDiagnostics )

-- ---------------------------------------------------------------------------
-- Constraint origin table
-- ---------------------------------------------------------------------------

-- | Where in the LLMLL source a given constraint originated.
data ConstraintOrigin = ConstraintOrigin
  { coFunction   :: Text      -- ^ enclosing def-logic / letrec name
  , coClause     :: ClauseTag -- ^ the clause or obligation; 'renderClauseTag' gives its text
  , coJsonPtr    :: Text      -- ^ JSON Pointer: "/statements/2/pre"
  , coSourceFile :: FilePath  -- ^ original .llmll or .ast.json path
  , coSite       :: Maybe Text
    -- ^ OBLIG-D4: site discriminator, non-positional. @Just <rendered arg
    -- vector>@ for a user-function call-pre constraint, 'Nothing' otherwise.
    -- Two calls to one callee from one body share 'coFunction', 'coClause' AND
    -- 'coJsonPtr' (the pointer names the enclosing body, not the call), so the
    -- obligation id derived from them collided. The arg vector is a NAME for
    -- the call, not a position: reordering the calls moves the site with the
    -- call, and renaming a parameter does not move it (the vector is
    -- alpha-normalized against the enclosing function's parameter list).
  } deriving (Show)

-- | Map from constraint ID to its origin in the LLMLL source.
type ConstraintTable = Map FQConstraintId ConstraintOrigin

-- | CLAUSE-WELLDEF-1: how a function's failing definedness ids failed. A
-- complete id is a disproof; a marked one (its environment lost an authored
-- hypothesis) is not.
data WdFailKind = WdComplete | WdMarkedOnly
  deriving (Show, Eq)

-- | CLAUSE-WELLDEF-1: what the verdict layer decided, as the report needs it.
data WdReportCtx = WdReportCtx
  { wrMarkedIds :: Set FQConstraintId
    -- ^ kept failing ids that carry a mark: a WD one is "not proved defined"
  , wrWdFailing :: Map Text WdFailKind
    -- ^ each function with a failing WD id; it qualifies that function's
    -- refutation and measure texts (N5)
  , wrMarkCause :: Map FQConstraintId Text
    -- ^ CALL-RESULT-MARK-1 (H4): for each id in 'wrMarkedIds', the construct
    -- of the mark that hit it (@abstraction:app:<g>@,
    -- @post-unassumed:app:<g>@, @payload-fact:<name>@ or
    -- @abstraction:nonlinear:*@)
  } deriving (Show, Eq)

emptyWdReportCtx :: WdReportCtx
emptyWdReportCtx = WdReportCtx Set.empty Map.empty Map.empty

-- ---------------------------------------------------------------------------
-- Parse liquid-fixpoint output
-- ---------------------------------------------------------------------------

data FQVerifyResult
  = FQSafe
  | FQUnsafe [FQConstraintId]  -- ^ IDs of failed constraints
  | FQError  Text              -- ^ liquid-fixpoint binary error / parse error
  | FQResourceLimit ResourceStop
    -- ^ VERIFY-BUDGET-1: the guard stopped the solver at its memory or time
    -- limit. No verdict exists, so nothing is proved and nothing is refuted.
  deriving (Show, Eq)

-- | VERIFY-BUDGET-1: run the solver on one @.fq@ under the guard and read its
-- verdict by the 'parseFQOutcome' rule.
runFQSolver :: FilePath -> [String] -> IO FQVerifyResult
runFQSolver bin args = do
  r <- runSolverGuarded bin args
  pure $ case r of
    Left stop            -> FQResourceLimit stop
    Right (code, o, e)   -> parseFQOutcome code (T.pack o <> T.pack e)

-- | FQ-OUT-SPECIAL-1: solve the emitted @.fq@ text and return the verdict.
--
-- The solver reads only a file this call creates with 'openBinaryTempFile'
-- (exclusive create, mode 0600, a fresh name in 'getTemporaryDirectory') and
-- removes afterwards. Before, every caller handed the solver a path that
-- anyone could name in advance (@--fq-out@, the default
-- @/tmp/llmll-<base>-<tag>.fq@, @/tmp/llmll-cdp-<fn>.fq@, ...). A symlink to
-- @/dev/null@, a FIFO, or a concurrent writer at that path made the solver
-- read no constraints and answer Safe, and a false program got a @verified@
-- record (measured on v0.37.0 with plain @llmll verify@).
--
-- @copies@ are output only: each gets the same text, in the solver's
-- qualifier form, before the solver starts, and is never read back. A copy
-- that cannot be written does not throw; it is returned with its error.
--
-- @expected@ is the number of constraints the emitter produced. A Safe or
-- Unsafe answer counts only if the solver reports that it checked exactly
-- that many ('decideSolved').
solveFQText :: FilePath      -- ^ the solver binary
            -> Int           -- ^ emitted constraint count
            -> Text          -- ^ the @.fq@ text
            -> [FilePath]    -- ^ output copies
            -> IO (FQVerifyResult, [(FilePath, Text)])
solveFQText bin expected fqText copies = do
  txt <- solverFormText bin fqText
  let bytes = TE.encodeUtf8 txt
  failed <- concat <$> mapM (writeCopy bytes) copies
  tmpDir <- getTemporaryDirectory
  res <- bracket (openBinaryTempFile tmpDir "llmll-solve.fq")
                 (\(path, h) -> ignoreIO (hClose h) >> ignoreIO (removeFile path))
                 (\(path, h) -> do
                    BS.hPut h bytes
                    hClose h
                    r <- runSolverGuarded bin ["-q", "--json", path]
                    pure $ case r of
                      Left stop          -> FQResourceLimit stop
                      Right (code, o, e) -> decideSolved expected code (T.pack o <> T.pack e))
  pure (res, failed)
  where
    writeCopy :: BS.ByteString -> FilePath -> IO [(FilePath, Text)]
    writeCopy bytes p = do
      r <- try (BS.writeFile p bytes) :: IO (Either IOException ())
      pure $ case r of
        Left err -> [(p, T.pack (show err))]
        Right () -> []
    ignoreIO :: IO () -> IO ()
    ignoreIO act = do
      _ <- try act :: IO (Either SomeException ())
      pure ()

-- | FQ-OUT-SPECIAL-1: the 'parseFQOutcome' verdict, kept only when the solver
-- reports that it checked exactly @expected@ constraints. A Safe answer over
-- fewer constraints than were emitted is not a proof of the emitted ones.
-- Zero is a legal count: a closed-true post emits no constraint (POST-TRUE-1).
-- A missing count (a text banner, no JSON stats) is no verdict either.
-- 'FQError' and 'FQResourceLimit' pass through.
decideSolved :: Int -> ExitCode -> Text -> FQVerifyResult
decideSolved expected code merged =
  case parseFQOutcome code merged of
    r@FQSafe       -> counted r
    r@(FQUnsafe _) -> counted r
    other          -> other
  where
    counted r = case parseFQNumCstr merged of
      Just n
        | n == expected -> r
        | otherwise     -> FQError $ "liquid-fixpoint checked " <> T.pack (show n)
                             <> " of " <> T.pack (show expected)
                             <> " emitted constraints; no verdict"
      Nothing -> FQError "liquid-fixpoint reported no constraint count; no verdict"

-- | VERIFY-NOVERDICT-HEADLINE-1: the one text-mode headline of a verify run
-- that is not 'FQSafe'. A refuted run names the refuted functions; a crash,
-- a no-verdict count mismatch and a resource stop each say that nothing was
-- proved or refuted. No result contains the substring @SAFE@, so a consumer
-- that keys on @SAFE (liquid-fixpoint)@ never accepts one of these runs.
--
-- The NO VERDICT case reads the 'FQError' text suffix. 'decideSolved' has two
-- texts that end in @no verdict@ (@liquid-fixpoint checked N of M emitted
-- constraints; no verdict@ and @liquid-fixpoint reported no constraint count;
-- no verdict@); a new no-verdict text must end the same way, or it prints
-- SOLVER ERROR.
nonSafeHeadline :: FilePath -> [Text] -> FQVerifyResult -> Maybe Text
nonSafeHeadline _  _   FQSafe = Nothing
nonSafeHeadline fp fns (FQUnsafe _) =
  Just ("\x274C " <> T.pack fp <> " \8212 REFUTED (liquid-fixpoint)"
          <> (if null fns then "" else ": " <> T.intercalate ", " fns))
nonSafeHeadline fp _ (FQError e)
  | "no verdict" `T.isSuffixOf` e =
      Just ("\x274C " <> T.pack fp <> " \8212 NO VERDICT (liquid-fixpoint): nothing was proved or refuted")
  | otherwise =
      Just ("\x274C " <> T.pack fp <> " \8212 SOLVER ERROR (liquid-fixpoint): nothing was proved or refuted")
nonSafeHeadline fp _ (FQResourceLimit _) =
  Just ("\x274C " <> T.pack fp <> " \8212 NO VERDICT (liquid-fixpoint): stopped at a resource limit; nothing was proved or refuted")

-- | FQ-OUT-SPECIAL-1: the @numCstr@ the solver reports in its @-q --json@
-- envelope, from either shape (top-level @tag@, or under @status@ from
-- 0.9.6.3.4), Safe and Unsafe:
--   @{"tag":"Safe","contents":{"numCstr":N,..}}@
--   @{"tag":"Unsafe","contents":[{"numCstr":N,..},[ids]]}@
-- 'Nothing' when no envelope decodes or it carries no count.
parseFQNumCstr :: Text -> Maybe Int
parseFQNumCstr txt =
  listToMaybe (mapMaybe tryDecode candidates)
  where
    cleaned    = stripAnsi txt
    candidates = filter looksJson (T.lines cleaned) ++ [T.strip cleaned]
    looksJson l = "{" `T.isPrefixOf` T.strip l
    tryDecode s =
      A.decode (BL.fromStrict (TE.encodeUtf8 (T.strip s))) >>= envelopeCount

    envelopeCount :: Value -> Maybe Int
    envelopeCount (Object o)
      | Nothing <- KM.lookup "tag" o
      , Just st@(Object _) <- KM.lookup "status" o
      = envelopeCount st
    envelopeCount (Object o) =
      case KM.lookup "contents" o of
        Just st@(Object _)                        -> statsCount st
        Just (Array arr) | (st : _) <- toList arr -> statsCount st
        _                                         -> Nothing
    envelopeCount _ = Nothing

    statsCount :: Value -> Maybe Int
    statsCount (Object s) = KM.lookup "numCstr" s >>= parseMaybe parseJSON
    statsCount _          = Nothing

-- | Parse liquid-fixpoint stdout into a structured result.
--
-- liquid-fixpoint output format:
--   SAFE
-- or:
--   UNSAFE
--   <N> constraints violated
--   ...constraint id <N>...
parseFQResult :: Text -> FQVerifyResult
parseFQResult out
  | safeIn && not unsafeIn = FQSafe
  | unsafeIn               = FQUnsafe (extractIds out)
  | otherwise              = FQError out
  where
    outUp    = T.toUpper out
    safeIn   = "SAFE"   `T.isInfixOf` outUp
    unsafeIn = "UNSAFE" `T.isInfixOf` outUp
    -- Extract constraint IDs from lines like: id 47 ...
    extractIds :: Text -> [FQConstraintId]
    extractIds txt = mapMaybe parseId (T.lines txt)
      where
        parseId line =
          let ws = T.words line
          in case dropWhile (/= "id") ws of
               (_:nStr:_) -> case reads (T.unpack nStr) of
                               [(n,"")] -> Just n
                               _        -> Nothing
               _          -> Nothing

-- | VERIFY-RPT-1 (Defect 1b / pointer quality): parse the structured envelope
-- emitted by @fixpoint -q --json@. The text 'parseFQResult' path scrapes
-- constraint ids from the human banner and finds none (the @Unsafe:@ status
-- line carries no @id N@ tokens), yielding @FQUnsafe []@ — no resolvable
-- pointer. The JSON envelope carries the real ids, so they map through the
-- 'ConstraintTable' to source pointers.
--
-- Envelope shape is tag-keyed and heterogeneous in @contents@:
--   @{"tag":"Safe","contents":{stats}}@
--   @{"tag":"Unsafe","contents":[{stats},[ids]]}@
-- From liquid-fixpoint 0.9.6.3.4 the same object is under a @status@ key
-- (FIXPOINT-UPGRADE-1); both shapes decode.
-- With @-q@ the output is a single clean JSON line; without it the line is
-- ANSI-prefixed and preceded by banner noise, so we strip ANSI and scan for a
-- JSON-object line as a robustness fallback. Returns 'Nothing' on any parse
-- failure so callers fall back to 'parseFQResult'.
parseFQResultJSON :: Text -> Maybe FQVerifyResult
parseFQResultJSON txt =
  listToMaybe (mapMaybe tryDecode candidates)
  where
    cleaned    = stripAnsi txt
    candidates = filter looksJson (T.lines cleaned) ++ [T.strip cleaned]
    looksJson l = "{" `T.isPrefixOf` T.strip l
    tryDecode s =
      A.decode (BL.fromStrict (TE.encodeUtf8 (T.strip s))) >>= envelopeToResult

    envelopeToResult :: Value -> Maybe FQVerifyResult
    -- FIXPOINT-UPGRADE-1: from liquid-fixpoint 0.9.6.3.4 the envelope is
    -- @{"status":{"tag":..,"contents":..},"solution":[..],"nonCutsSolution":[..]}@.
    -- Without this case the decode fails, the text scrape runs, and an UNSAFE
    -- verdict loses its constraint ids, so a refutation has no source pointer.
    envelopeToResult (Object o)
      | Nothing <- KM.lookup "tag" o
      , Just st@(Object _) <- KM.lookup "status" o
      = envelopeToResult st
    envelopeToResult (Object o) =
      case KM.lookup "tag" o of
        Just (String "Safe")   -> Just FQSafe
        Just (String "Unsafe") ->
          case KM.lookup "contents" o of
            Just (Array arr) ->
              case toList arr of
                [_stats, idsV] ->
                  Just (FQUnsafe (fromMaybe [] (parseMaybe parseJSON idsV)))
                _ -> Just (FQUnsafe [])
            _ -> Just (FQUnsafe [])
        _ -> Nothing
    envelopeToResult _ = Nothing

-- | VERDICT-UNSTABLE-1: where 'llmll verify' writes the constraint file.
--
-- The default path must be unique per SOURCE FILE. It used to be
-- @"/tmp/" <> takeBaseName src <> ".fq"@, which is unique per BASENAME, so two
-- different files with the same basename shared one slot. A concurrent pair
-- then raced between the write and the solver read, and the loser handed
-- liquid-fixpoint the other file's constraints.
--
-- Measured 2026-09-20 before the fix: the census population carries 13
-- colliding basenames over 260 files, and 40 concurrent trials of a
-- same-basename pair disagreed with their own isolated verdicts 40 times. 30
-- of those reported a REFUTED file SAFE and wrote it a @verified@ sidecar, so
-- the defect failed OPEN far more often than closed.
--
-- @src@ must be ABSOLUTE. A relative path collides exactly as the basename did,
-- because two workers verifying the same repo-relative file in separate tree
-- copies would hash the same string.
--
-- The tag is stable across runs, so /tmp holds one file per source file rather
-- than one per run. That is the reason this is a hash rather than
-- 'System.IO.openTempFile': the accumulation a fresh temp file per run would
-- cause is worse than the residual it would close. The residual is two
-- concurrent runs of the SAME absolute path, which write identical bytes.
--
-- FQ-OUT-SPECIAL-1: this path is OUTPUT ONLY. llmll writes a copy of the
-- constraint text there for a human, and the solver never reads it: it reads
-- a private temp file ('solveFQText'). A symlink, a FIFO or a concurrent
-- writer at this path therefore cannot change a verdict.
--
-- TMPDIR-HONOUR-1: the folder is 'llmllTempRoot' (@$TMPDIR@, else @/tmp@),
-- passed in as the first argument. It was the literal @/tmp@, so a caller that
-- moved its temporary folder off a full system volume still filled it.
fqPathFor :: FilePath         -- ^ the temporary root, from 'llmllTempRoot'
          -> Maybe FilePath   -- ^ an explicit @--fq-out@, which is honoured as given
          -> FilePath         -- ^ the ABSOLUTE path of the source file
          -> FilePath
fqPathFor _    (Just out) _   = out
fqPathFor root Nothing    src =
  root </> ("llmll-" <> takeBaseName src <> "-" <> T.unpack (pathTag src) <> ".fq")

-- | RUN-TMPDIR-1: where @llmll run@ builds a source file's generated package.
--
-- The same defect as 'fqPathFor' in another place. @doRun@ built into
-- @\"\/tmp\/llmll-run-\" <> takeBaseName fp@, so two different files with one
-- basename shared one directory and one @.stack-work@. Each run rewrites
-- @src\/Lib.hs@ and @src\/Main.hs@, so a sequential pair is correct and the
-- defect needs concurrency.
--
-- Measured 2026-09-21 before the fix over four concurrent trials of two
-- same-basename fixtures: five of eight invocations answered for the wrong
-- program. Three printed the other program's marker and exited with the other
-- program's status, with nothing in either stream to say so, and two failed at
-- exit 1 when @ghc-pkg init@ found the package database already there.
--
-- @src@ must be ABSOLUTE, for the reason given above 'fqPathFor'.
--
-- The tag is stable across runs, so \/tmp holds one directory per source file
-- rather than one per run, and the Stack build cache in @.stack-work@ survives
-- between runs of the same file. That cache is what makes a warm @llmll run@
-- cost about 6 s instead of a cold build, and it is the reason this is a hash
-- rather than a fresh temporary directory.
--
-- TMPDIR-HONOUR-1: the folder is 'llmllTempRoot', as for 'fqPathFor'. Each
-- directory holds a full Stack build (about 105 MB) and nothing removes it.
runDirFor :: FilePath   -- ^ the temporary root, from 'llmllTempRoot'
          -> FilePath   -- ^ the ABSOLUTE path of the source file
          -> FilePath
runDirFor root src =
  root </> ("llmll-run-" <> takeBaseName src <> "-" <> T.unpack (pathTag src))

-- | TMPDIR-HONOUR-1: the folder that 'fqPathFor' and 'runDirFor' name a path
-- in. @$TMPDIR@ when it is set and not empty, otherwise @/tmp@. This is
-- 'getTemporaryDirectory' with one difference: an empty @TMPDIR@ falls back to
-- @/tmp@ instead of naming a path relative to the working directory.
resolveTempRoot :: Maybe String -> FilePath
resolveTempRoot (Just d) | not (null d) = d
resolveTempRoot _                       = "/tmp"

-- | 'resolveTempRoot' over the environment, made absolute when @TMPDIR@ is a
-- relative path, so the name does not depend on the working directory.
llmllTempRoot :: IO FilePath
llmllTempRoot = do
  root <- resolveTempRoot <$> lookupEnv "TMPDIR"
  if isRelative root then makeAbsolute root else pure root

-- | Twelve hex characters of the SHA256 of a path. Used by 'fqPathFor' and
-- 'runDirFor', which key a temporary name on a source file's identity.
pathTag :: FilePath -> Text
pathTag p =
  T.take 12 . T.pack . concatMap byteHex . BS.unpack
            . SHA.hash . TE.encodeUtf8 . T.pack $ p
  where
    byteHex b = let h = showHex b "" in if length h == 1 then '0':h else h

-- | VERDICT-UNSTABLE-1: decide the outcome from the exit code AND the output.
--
-- A refutation is negative evidence (@LLMLL.md@ §4.4) and
-- @--strict-verified-core@ refuses a refuted function, so a solver that DIED
-- must never be reported as one. 'parseFQResult' alone cannot tell the two
-- apart: it scans for the substring @UNSAFE@ over stdout and stderr merged, and
-- it is reached exactly when the JSON envelope does not decode, which is the
-- crash case. A killed process that emitted a partial @Unsafe@ envelope then
-- reads as @FQUnsafe []@, and a partial @Safe@ envelope reads as 'FQSafe'.
--
-- Measured against the real binary 2026-09-20: @fixpoint -q --json@ exits 0 on
-- Safe and 1 on Unsafe. Any other code means it produced no verdict. So a
-- decoded envelope is positive evidence and outranks the code, and a bare
-- text scrape must be corroborated by the matching code or it becomes
-- 'FQError'. The rule demands positive evidence; it never trusts an exit
-- status on its own.
--
-- 'parseFQResult' keeps its text-only signature for callers with no exit code.
parseFQOutcome :: ExitCode -> Text -> FQVerifyResult
parseFQOutcome code merged =
  case parseFQResultJSON merged of
    Just r  -> r          -- a decoded envelope is the solver's own answer
    Nothing -> case parseFQResult merged of
      FQUnsafe ids | code == ExitFailure 1 -> FQUnsafe ids
      FQSafe       | code == ExitSuccess   -> FQSafe
      FQError e                            -> FQError e
      _                                    -> FQError noVerdict
  where
    noVerdict =
      "produced no verdict (exit " <> renderExit code <> "): " <> merged
    renderExit ExitSuccess     = "0"
    renderExit (ExitFailure n) = T.pack (show n)

-- | Drop ANSI CSI escape sequences (@ESC [ … m@) so a banner-wrapped JSON line
-- is recoverable. Used only by 'parseFQResultJSON'.
stripAnsi :: Text -> Text
stripAnsi = go
  where
    go t = case T.break (== '\x1b') t of
      (before, rest)
        | T.null rest -> before
        | otherwise   -> before <> go (T.drop 1 (T.dropWhile (/= 'm') rest))

-- ---------------------------------------------------------------------------
-- Convert to DiagnosticReport
-- ---------------------------------------------------------------------------

-- | Convert a FQVerifyResult + ConstraintTable → DiagnosticReport.
--
-- Each failed constraint becomes one Diagnostic with machine-readable fields:
--   diagKind     = Just "lh-unsafe"
--   diagMessage  = human description of which clause failed
--   diagPointer  = Just "/statements/N/pre"  (JSON Pointer for AI iteration)
--
-- BOTH UNSAFE paths carry that kind: 'toDiag', which builds one Diagnostic per
-- failed constraint id (including an id absent from the table, which yields an
-- unknown-origin diagnostic), and 'fallbackUnsafeDiag', the VERIFY-RPT-1
-- synthetic for an UNSAFE verdict that resolves no id at all. 'toDiag' set only
-- 'diagPointer' until 2026-09-21, so the two paths disagreed: a RESOLVED
-- refutation reached @--json@ with the @kind@ key absent while the fallback
-- carried it, and this comment described neither path. An agent selecting
-- refutations out of a @--json@ payload now has one key to test.
fqResultToReport :: FilePath -> ConstraintTable -> FQVerifyResult -> DiagnosticReport
fqResultToReport fp table = fqResultToReportWD fp table emptyWdReportCtx

-- | CLAUSE-WELLDEF-1: 'fqResultToReport' with the verdict layer's context, so
-- a definedness id renders as such and a function with a failing one gets the
-- qualified refutation text (clause-welldef-proposal.md Rev 3 §4.4, N5).
fqResultToReportWD :: FilePath -> ConstraintTable -> WdReportCtx -> FQVerifyResult -> DiagnosticReport
fqResultToReportWD _fp _table _ FQSafe =
  DiagnosticReport
    { reportPhase       = "lh-fixpoint"
    , reportDiagnostics = []
    , reportSuccess     = True
    }
fqResultToReportWD fp table wctx (FQUnsafe ids) =
  let diags0 = mapMaybe (toDiag fp table wctx) ids
      -- VERIFY-RPT-1 (Defect 1b): when the solver reports UNSAFE but no
      -- constraint id resolves to a diagnostic — empty 'ids' (text-scrape
      -- failure) or ids absent from the table — synthesize a function-level
      -- fallback so the payload is never empty.
      diags  = if null diags0 then [fallbackUnsafeDiag table] else diags0
  in DiagnosticReport
    { reportPhase       = "lh-fixpoint"
    -- VERIFY-RPT-1 (Defect 1a, load-bearing): UNSAFE always fails closed,
    -- regardless of whether any id resolved. An unmappable unsafe id is still
    -- unsafe. The exit/verdict decision in doVerify routes through the
    -- 'FQVerifyResult' constructor, not this projection.
    , reportDiagnostics = diags
    , reportSuccess     = False
    }
fqResultToReportWD _fp _table _ (FQResourceLimit stop) =
  let d = (mkError Nothing (resourceStopText stop)) { diagKind = Just "resource-limit" }
  in DiagnosticReport
    { reportPhase       = "lh-fixpoint"
    , reportDiagnostics = [d]
    , reportSuccess     = False
    }
fqResultToReportWD _fp _table _ (FQError txt) =
  let d = mkError Nothing ("liquid-fixpoint error: " <> txt)
  in DiagnosticReport
    { reportPhase       = "lh-fixpoint"
    , reportDiagnostics = [d]
    , reportSuccess     = False
    }

-- | BYTES-TABULATE-1 (image-library-proposal Part B, edge case 3): the text of
-- a bytes-tabulate obligation, by its clause tag: @call-pre:bytes-tabulate@
-- (T1), @call-pre:bytes-tabulate:gen-pre:<g>@ (T2) and
-- @call-pre:bytes-tabulate:byte-range:<g>@ (T3). 'Nothing' for any other tag.
tabulateObligationText :: Text -> ClauseTag -> Maybe Text
tabulateObligationText fn tag = callPreSlotOf tag >>= \slot -> case callPreKind slot of
  TabulateLength -> Just ("the length of bytes-tabulate in '" <> fn <> "' may be negative (T1)")
  TabulateGenPre g ->
    Just ("the pre of generator '" <> g <> "' is not proved at every index 0 ≤ i < n of bytes-tabulate in '"
          <> fn <> "' (T2)")
  TabulateByteRange g ->
    Just ("a value of generator '" <> g <> "' is not proved to lie in 0..255 at every index of bytes-tabulate in '"
          <> fn <> "' (T3); its post must bound the result")
  DivisorAtLeast1 _ -> Nothing
  CalleePre _       -> Nothing

-- | DIV-VAR-1 (finding 14): the text of the @d >= 1@ obligation of a body
-- division, by its clause tag @call-pre:/@ or @call-pre:mod@. 'Nothing' for
-- any other tag.
divisionObligationText :: Text -> ClauseTag -> Maybe Text
divisionObligationText fn tag = callPreSlotOf tag >>= \slot -> case callPreKind slot of
  DivisorAtLeast1 o ->
    Just ("the divisor of '" <> o <> "' in '" <> fn <> "' is not proved to be at least 1 ("
          <> renderClauseTag tag <> ")")
  TabulateLength      -> Nothing
  TabulateGenPre _    -> Nothing
  TabulateByteRange _ -> Nothing
  CalleePre _         -> Nothing

-- | One Diagnostic per failed constraint id. An unmarked id carries
-- @diagKind = Just "lh-unsafe"@ (the kind 'fallbackUnsafeDiag' uses), or
-- @clause-ill-defined@ for a definedness id, as an error. CALL-RESULT-MARK-1:
-- a marked id ('wrMarkedIds') carries @lh-may-fail@, as a warning.
toDiag :: FilePath -> ConstraintTable -> WdReportCtx -> FQConstraintId -> Maybe Diagnostic
toDiag fp table wctx cid =
  case Map.lookup cid table of
    Nothing ->
      let d = mkError Nothing $
                "constraint #" <> T.pack (show cid) <> " failed (unknown origin)"
      in Just d { diagKind = Just "lh-unsafe" }
    -- CALL-RESULT-MARK-1 (byte-io-proposal Rev 2b item 8, H4): a marked
    -- failing id of a function that stays refuted is not cited as a failure.
    -- Its model may be one no run gives, so it renders as a warning of kind
    -- @lh-may-fail@. A marked WD id keeps its text; only kind and severity
    -- change.
    Just orig | marked0, not (isWdClause (coClause orig)) ->
      let fn   = coFunction orig
          tl   = ": the counterexample uses a value the verifier knows only in part"
                 <> maybe "" (\k -> " (" <> k <> ")") (Map.lookup cid (wrMarkCause wctx))
                 <> ", so no run may reach it (constraint #" <> T.pack (show cid) <> ")"
          tag  = coClause orig
          -- the tags with no text of their own
          generic = renderClauseTag tag <> "-condition of '" <> fn <> "' may fail" <> tl
          msg = case tag of
                  ClauseBodyPost _ -> "body verification of '" <> fn <> "' may fail" <> tl
                  ClauseCallPre slot
                    -- BYTES-TABULATE-1: T1, T2 and T3 are named here too.
                    | Just t <- tabulateObligationText fn tag -> t <> tl
                    -- DIV-VAR-1: the divisor of a body division.
                    | Just t <- divisionObligationText fn tag -> t <> tl
                    | otherwise ->
                        "call-site precondition of '" <> slot <> "' may not hold in '" <> fn <> "'" <> tl
                  -- PAYLOAD-RETURN-CHECK-1 (AoC B2c): a returned constructor's payload.
                  ClauseReturnPayload c ->
                    "the payload of the returned '" <> c <> "' in '" <> fn <> "' may not satisfy its declared refinement" <> tl
                  ClausePre               -> generic
                  ClausePost              -> generic
                  ClauseDecreases         -> generic
                  ClauseDescent           -> generic
                  ClausePayloadSub _      -> generic
                  ClausePayloadSubBlind _ -> generic
                  ClauseWd _              -> generic   -- the guard above excludes it
      in Just (mkWarning Nothing msg) { diagPointer = Just (coJsonPtr orig), diagKind = Just "lh-may-fail" }
    Just orig ->
      let tag = coClause orig
          -- the tags with no text of their own
          generic = renderClauseTag tag <> "-condition of '" <> coFunction orig <> "' not verified"
          msg = case tag of
                  ClauseBodyPost BodyWhole -> "body verification of '" <> coFunction orig
                                      <> "' failed — implementation does not satisfy postcondition"
                  ClauseBodyPost BodyThen  -> "body verification of '" <> coFunction orig
                                      <> "' failed (then-branch does not satisfy postcondition)"
                  ClauseBodyPost BodyElse  -> "body verification of '" <> coFunction orig
                                      <> "' failed (else-branch does not satisfy postcondition)"
                  ClauseCallPre callee
                    -- BYTES-TABULATE-1: a failed T1, T2 or T3 names which one.
                    | Just t <- tabulateObligationText (coFunction orig) tag -> t
                    -- DIV-VAR-1: a failed d >= 1 names the divisor's operator.
                    | Just t <- divisionObligationText (coFunction orig) tag -> t
                    | otherwise ->
                        "call-site precondition of '" <> callee
                        <> "' not satisfied in '" <> coFunction orig
                        <> "' — caller does not prove callee's precondition"
                  -- PAYLOAD-RETURN-CHECK-1 (AoC B2c): a returned constructor's
                  -- payload does not satisfy the declared payload refinement.
                  ClauseReturnPayload c ->
                    "body verification of '" <> coFunction orig
                    <> "' failed — the payload of the returned '" <> c
                    <> "' does not satisfy its declared refinement"
                  ClausePayloadSub callee ->
                    "payload subtyping for call to '" <> callee
                    <> "' not satisfied in '" <> coFunction orig
                    <> "' — argument's payload does not satisfy the callee param's declared refinement (COMP-4 b)"
                  -- CLAUSE-WELLDEF-1: a definedness obligation names the
                  -- clause and the guard it needs. A marked one is "not
                  -- proved defined": its environment lost an authored
                  -- hypothesis, so it is not a disproof.
                  ClauseWd wd ->
                    "the " <> (case wd of { WdPre -> "pre"; WdPost -> "post" })
                    <> " of '" <> coFunction orig <> "' is "
                    <> (if marked then "not proved defined" else "not defined")
                    <> " where it is evaluated"
                    <> maybe "" (": " <>) (coSite orig)
                  -- DECREASES-MSG-1: say which half of the termination rule
                  -- failed (§5.3.3).
                  ClauseDecreases -> generic <> ": the measure may be negative where the pre holds (each component must be >= 0 under the pre)"
                  ClauseDescent   -> generic <> ": the measure does not decrease at a recursive call"
                  ClausePre               -> generic
                  ClausePost              -> generic
                  ClausePayloadSubBlind _ -> generic
                <> qualifier
                <> " (constraint #" <> T.pack (show cid) <> ")"
          marked = cid `Set.member` wrMarkedIds wctx
          isWd   = isWdClause tag
          -- N5: a refutation or measure failure of a function with a failing
          -- definedness id may rest on a junk read.
          qualifier
            | isWd = ""
            | not (isBodyPost tag || isMeasureClause tag) = ""
            | otherwise = case Map.lookup (coFunction orig) (wrWdFailing wctx) of
                Just WdComplete   -> "; the counter-example may sit at a point where the clause is undefined; fix the ill-defined clause first"
                Just WdMarkedOnly -> "; the counter-example may sit at a point where the clause is not proved defined"
                Nothing           -> ""
          kind | isWd && not marked = "clause-ill-defined"
               | isWd               = "lh-may-fail"   -- CALL-RESULT-MARK-1 (H4)
               | otherwise          = "lh-unsafe"
          d   | isWd && marked = mkWarning Nothing msg
              | otherwise      = mkError Nothing msg
      in Just d { diagPointer = Just (coJsonPtr orig), diagKind = Just kind }
  where
    marked0 = cid `Set.member` wrMarkedIds wctx

-- | VERIFY-RPT-1 (Defect 1b): fallback diagnostic for an UNSAFE verdict that
-- carries no resolvable constraint id. Points at the first known origin's
-- pointer (the '/statements/N/body' clause carrying the offending fill — the
-- target a repair agent must edit), else the document root. Guarantees the
-- 'FQUnsafe' diagnostic payload is never empty, so 'verify' and 'patch' never
-- report an unsafe result with zero diagnostics.
fallbackUnsafeDiag :: ConstraintTable -> Diagnostic
fallbackUnsafeDiag table =
  let mOrig = case Map.elems table of
                (o:_) -> Just o
                []    -> Nothing
      ptr   = maybe "/" coJsonPtr mOrig
      fn    = maybe "" (\o -> " of '" <> coFunction o <> "'") mOrig
      msg   = "body verification" <> fn
              <> " failed \8212 implementation does not satisfy contract "
              <> "(liquid-fixpoint UNSAFE; no constraint id resolved to a source location)"
      d     = mkError Nothing msg
  in d { diagPointer = Just ptr, diagKind = Just "lh-unsafe" }

-- | VERIFY-BUDGET-1: one line that says which limit stopped the solver.
resourceStopText :: ResourceStop -> Text
resourceStopText s =
  "liquid-fixpoint stopped at the " <> renderStopKind (rsKind s) <> " limit ("
    <> limitPart <> "; peak " <> T.pack (show (rsPeakMb s)) <> " MB after "
    <> T.pack (show (round (rsElapsedS s) :: Int)) <> " s). Nothing was proved. "
    <> "Raise the limit with --solver-mem-mb or --time-limit (0 turns it off)."
  where
    l = rsLimits s
    limitPart = "memory " <> lim (slMemMb l) " MB" <> ", time " <> lim (slTimeSecs l) " s"
    lim 0 _ = "off"
    lim n u = T.pack (show n) <> u

-- | VERIFY-BUDGET-1: the @resource_limit@ object of the @verify --json@
-- document. A limit of 0 (off) renders as null.
resourceStopValue :: ResourceStop -> Value
resourceStopValue s = A.object
  [ "kind"      A..= renderStopKind (rsKind s)
  , "limit_mb"  A..= off (slMemMb (rsLimits s))
  , "limit_s"   A..= off (slTimeSecs (rsLimits s))
  , "peak_mb"   A..= rsPeakMb s
  , "elapsed_s" A..= (fromIntegral (round (rsElapsedS s * 10) :: Int) / 10 :: Double)
  ]
  where
    off :: Int -> Maybe Int
    off 0 = Nothing
    off n = Just n
