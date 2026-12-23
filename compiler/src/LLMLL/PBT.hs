{-# LANGUAGE TypeApplications #-}
-- |
-- Module      : LLMLL.PBT
-- Description : Property-based testing for LLMLL check blocks.
--
-- Executes all `check` statements in an LLMLL program using QuickCheck:
--   * Each `for-all [x: T ...]` binding generates random values of type T
--   * The property body is evaluated using the symbolic evaluator from Contracts
--   * Results are reported with counterexamples where available
--
-- Since LLMLL is not yet a general-purpose interpreter, evaluation is
-- symbolic (constant-folding). Full evaluation requires the Rust runtime (Agent E).
module LLMLL.PBT
  ( -- * Entry Points
    runPropertyTests
  , runPropertyTestsWithFfi
  , runPropertyTestsWithSeed
  , runPropertyTestsIO
    -- * PBT-GEN-NEG-1: deterministic, signed, refinement-respecting samples
  , generateSamplesPure
  , propertySeed
  , pbtGeneratorTag
  , intBoundaries
  , maxRefineAttempts
  , unreducedReason
  , ctorNamesOf

    -- * Driver helpers
  , assembleTestStatements

    -- * OBLIG-PBT-3: trust-report write-back
  , HeadResolution(..)
  , headContractedSubject
  , canonicalPropBodyHash
  , canonicalExpr
  , canonicalType
  , canonicalHole
  , canonicalParam
  , canonicalName
    -- * ADMIT-VERIFIED (Option 2): def-evidence staleness hash
  , admitVerifiedSemanticsTag
  , canonicalDefEvidenceHash
  , canonicalDefEvidenceHashWith
  , pbtTrustWriteback
  , pbtTrustWritebackWith

    -- * Results
  , PBTResult(..)
  , PBTRun(..)
  , PBTStatus(..)
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Set (Set)
import qualified Data.Set as Set
import Data.List (foldl', sortOn)
import Data.Ord (Down(..))
import Data.Char (isControl)
import qualified Data.ByteString as BS
import Numeric (showHex)

import qualified Test.QuickCheck as QC
import Test.QuickCheck
  ( Gen, vectorOf, arbitrary, choose
  , Arbitrary(..), quickCheckWithResult, stdArgs, Args(..), Result(..)
  , counterexample, forAll)
import Test.QuickCheck.Gen (unGen)
import Test.QuickCheck.Random (mkQCGen)
import Control.Exception (try, SomeException)
import Data.IORef (IORef, newIORef, modifyIORef', readIORef)
import qualified Crypto.Hash.SHA256 as SHA256

import LLMLL.Syntax
import LLMLL.Contracts (evalExprPBT, Halt(..), FuncDef(..), FuncEnv, buildFuncEnv, maxFuel, modeledBuiltins, builtinCtorNames, bytesValE, bytesFlat)
import Data.Word (Word8)
import LLMLL.Ffi (FfiEntry(..), ffiEntriesOf, camelName)
import LLMLL.BuildScope (stripModuleQualifiers, sourceBinder, longestModulePrefix)
import LLMLL.CallGraph (extractRefs)
import LLMLL.HoleAnalysis (extractCalls)
import LLMLL.RespFact (renderExprS)

-- ---------------------------------------------------------------------------
-- Type-alias environment (OBLIG-PBT-2 / F-032)
-- ---------------------------------------------------------------------------

-- | Map from user-defined type name to its underlying type body. Built from
-- the module's 'STypeDef' statements so 'generateValue' can resolve 'TCustom'
-- references (e.g. @(type Ledger (Accounts, TransactionLog))@) before
-- generating samples.
type TypeAliasEnv = Map Name Type

-- | Build the alias env from a statement list.
buildTypeAliasEnv :: [Statement] -> TypeAliasEnv
buildTypeAliasEnv stmts = Map.fromList
  [ (n, body) | STypeDef n body <- stmts ]

-- | Resolve a 'TCustom' name through the alias env, with a cycle guard.
-- Mirrors 'LLMLL.TypeCheck.expandAlias' in pure form (no TC monad), bounded
-- by 'maxAliasDepth' to keep generation termination certain on self-referential
-- aliases (e.g. @(type Tree (list[Tree]))@).
expandAliasPure :: TypeAliasEnv -> Type -> Type
expandAliasPure aliases = go Set.empty
  where
    go seen (TCustom n)
      | Set.member n seen = TCustom n              -- cycle detected; stop
      | Just body <- Map.lookup n aliases = go (Set.insert n seen) body
      | otherwise = TCustom n                       -- unknown alias; pass through
    go _ ty = ty

-- | Maximum depth for recursive type generation (e.g. lists of pairs of lists).
-- Combined with 'listMaxLen' this bounds generator runtime for arbitrarily
-- nested type expressions.
maxGenDepth :: Int
maxGenDepth = 5

-- | Maximum list length the generator will emit. Small constant keeps
-- per-sample evaluation cheap; QuickCheck's existing shrinking is not in
-- scope for the static-eval path.
listMaxLen :: Int
listMaxLen = 8

-- ---------------------------------------------------------------------------
-- Result Types
-- ---------------------------------------------------------------------------

data PBTStatus
  = PBTPassed          -- ^ Property holds for all samples
  | PBTFailed          -- ^ Counterexample found
  | PBTSkipped         -- ^ Could not evaluate (non-constant body)
  | PBTError Text      -- ^ Unexpected error during testing
  deriving (Show, Eq)

-- | Result for a single property (check block).
data PBTRun = PBTRun
  { pbtDescription   :: Text
  , pbtStatus        :: PBTStatus
  , pbtSamplesRun    :: Int
  , pbtCounterexample :: Maybe Text  -- ^ Concrete counterexample if failed
  , pbtSeed          :: Maybe Int   -- ^ PBT-GEN-NEG-1: the seed the samples came from
  } deriving (Show, Eq)

-- | Aggregate results across all check blocks.
data PBTResult = PBTResult
  { pbtTotal   :: Int
  , pbtPassed  :: Int
  , pbtFailed  :: Int
  , pbtSkipped :: Int
  , pbtResults :: [PBTRun]
  } deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Driver helpers
-- ---------------------------------------------------------------------------

-- | Assemble the statement list that the PBT runner should see, given the
-- local module's statements and the module cache produced by
-- 'LLMLL.Module.loadModule' / 'loadStatementsMulti'.
--
-- F-018 / MOD-PBT-1: extends PBT FuncEnv visibility to honor @(open path)@ —
-- imported modules' @def-logic@ declarations are concatenated ahead of the
-- local statement list so that 'buildFuncEnv' (which extracts SDefLogic only)
-- picks them up. Restrictions:
--
--   * Only 'SDefLogic' is forwarded from imports — 'SCheck' blocks and
--     'SDefInterface' laws from imported modules stay with their owning
--     module; running them from @llmll test local.llmll@ would surprise the
--     user (their own test target).
--   * Each forwarded name must be in 'meExports' of the source module
--     (respects the imported module's @(export ...)@ clause).
--   * If @(open path (names))@ restricts the open, only those names are
--     forwarded.
--   * Imports come first, local stmts last — 'Map.fromList' right-bias gives
--     local-shadows-import semantics matching the type-checker.
--
-- PBT-QUAL-1 widens this in three ways, so a property sees what the built
-- program sees ('CodegenHs.generateHaskellMulti'):
--
--   * A direct @(import M)@ of a cached user module forwards each exported
--     definition of M that the file names QUALIFIED, as @M.f@. Since
--     XMOD-SCOPE R3 that call resolves with the import alone. An unqualified
--     name still needs an open (M-08.2 pins that a name the selective open
--     leaves out is not forwarded).
--   * The helper closure: an unexported definition that a forwarded body or
--     contract calls (transitively, across the cache) is forwarded too, or
--     the forwarded body cannot reduce and its property is skipped. A helper
--     no forwarded definition reaches stays out (M-08.3).
--   * 'BuildScope.stripModuleQualifiers' rewrites @M.f@ to @f@ for every
--     cached module path. R1 ('checkBuildScope') makes each top-level name
--     unique in the closure, so the rewrite cannot capture a declaration, and
--     a local binder named @f@ is renamed where it would capture (H4).
--
-- PBT-XMOD-CTOR-1: the type declarations of every cached module, exported or
-- not, are forwarded ahead of the forwarded definitions, so a property can
-- reach an imported constructor (a forwarded or helper body can build a
-- constructor of an unexported type). The declarations are inert: they give
-- the evaluator constructor names and the generator type bodies. R1
-- ('BuildScope.checkBuildScope') makes their names unique in any program that
-- checks. @llmll test@ does not run R1, so a closure that @check@ rejects for
-- a duplicate constructor still evaluates, by constructor name. Local
-- statements stay last, so a local declaration of the same name wins in
-- 'buildTypeAliasEnv'.
assembleTestStatements :: [Statement] -> ModuleCache -> [Statement]
assembleTestStatements localStmts cache =
  let openSpecs   = [(openPath o, openNames o) | o@SOpen{} <- localStmts]
      paths       = Set.fromList (Map.keys cache)
      imported    = Set.fromList
                      [ path | SImport imp <- localStmts
                             , let path = T.splitOn "." (importPath imp)
                             , Map.member path cache ]
      qualified   = Map.fromListWith (++)
                      [ (m, [x]) | r <- concatMap localRefs localStmts
                                 , Just (m, x) <- [longestModulePrefix paths r]
                                 , Set.member m imported ]
      importSpecs = [ (m, Just xs) | (m, xs) <- Map.toList qualified ]
      strip       = stripModuleQualifiers paths
      visible     = dedupDefs (strip (concatMap forwardedDefs (openSpecs ++ importSpecs)))
      localNames  = Set.fromList (concatMap (maybe [] pure . testDefName) localStmts)
      universe    = Map.fromList
        [ (n, s) | menv <- Map.elems cache
                 , s <- strip (meStatements menv)
                 , Just n <- [testDefName s] ]
      helpers     = helperClosure universe
                      (localNames `Set.union` Set.fromList (concatMap (maybe [] pure . testDefName) visible))
                      visible
      typeDecls   = [ s | menv <- Map.elems cache, s@STypeDef{} <- strip (meStatements menv) ]
  in typeDecls ++ visible ++ helpers ++ strip localStmts
  where
    forwardedDefs (path, mNames) =
      case Map.lookup path cache of
        Nothing   -> []
        Just menv ->
          let nameFilter = case mNames of
                Nothing -> const True
                Just ns -> let s = Set.fromList ns in (`Set.member` s)
              isExported n = Map.member n (meExports menv)
          in [ s | s <- meStatements menv, Just n <- [testDefName s]
                 , isExported n, nameFilter n ]

-- | The names a local statement refers to, where a qualified @M.f@ can appear:
-- a definition's body and contract, and a property's body.
localRefs :: Statement -> [Name]
localRefs s = case s of
  SCheck p -> extractCalls (propBody p) ++ extractRefs (map fst (propBindings p)) (propBody p)
  _        -> testDefRefs s

-- | The name of a definition the PBT evaluator can call.
testDefName :: Statement -> Maybe Name
testDefName s = case s of
  SDefLogic{defLogicName = n} -> Just n
  SDef{defName = n}           -> Just n
  SDefShell{defShellName = n} -> Just n
  SLetrec{letrecName = n}     -> Just n
  _                           -> Nothing

-- | Every name a definition's body or contract refers to, as a call or as a
-- value, less its own parameters.
testDefRefs :: Statement -> [Name]
testDefRefs s = case s of
  SDefLogic _ ps _ c b   -> refs ps c [b]
  SDef _ ps _ c b        -> refs ps c [b]
  SDefShell _ ps _ c b _ _ -> refs ps c [b]
  SLetrec _ ps _ c d b   -> refs ps c [d, b]
  _                      -> []
  where
    refs ps c es =
      let params = map fst ps
          exprs  = es ++ maybe [] pure (contractPre c) ++ maybe [] pure (contractPost c)
      -- extractRefs gives names used as values; extractCalls gives call heads.
      in concatMap (\e -> extractCalls e ++ extractRefs params e) exprs

-- | PBT-QUAL-1: the unexported definitions the forwarded ones need, found by
-- following references through the whole cache. @known@ holds names already
-- present (local and forwarded); a local name shadows, so it is never pulled.
helperClosure :: Map Name Statement -> Set Name -> [Statement] -> [Statement]
helperClosure universe known0 seeds = go known0 (concatMap testDefRefs seeds) []
  where
    go _ [] acc = reverse acc
    go known (r:rs) acc
      | Set.member r known = go known rs acc
      | otherwise = case Map.lookup r universe of
          Nothing -> go known rs acc
          Just s  -> go (Set.insert r known) (testDefRefs s ++ rs) (s : acc)

-- | Keep the first definition of each name; an open and an import of the same
-- module forward the same statements.
dedupDefs :: [Statement] -> [Statement]
dedupDefs = go Set.empty
  where
    go _ [] = []
    go seen (s:rest) = case testDefName s of
      Just n | Set.member n seen -> go seen rest
             | otherwise         -> s : go (Set.insert n seen) rest
      Nothing                    -> s : go seen rest

-- ---------------------------------------------------------------------------
-- Entry Points
-- ---------------------------------------------------------------------------

-- | Run all check blocks and interface laws in a list of statements (pure, symbolic evaluation).
runPropertyTests :: [Statement] -> IO PBTResult
runPropertyTests stmts = runPropertyTestsWithFfi (ffiEntriesOf stmts) stmts

-- | PBT-EVAL-PARITY-1: as 'runPropertyTests', with the Tier 1 FFI entries the
-- skip reason may name. 'Main.doTest' passes the entries of the entry module
-- AND of every cached module, because 'assembleTestStatements' forwards an
-- imported definition without the import that declares its FFI callee.
runPropertyTestsWithFfi :: [FfiEntry] -> [Statement] -> IO PBTResult
runPropertyTestsWithFfi = runPropertyTestsWithSeed Nothing

-- | PBT-GEN-NEG-1: as 'runPropertyTestsWithFfi', with an optional seed
-- override (`llmll test --seed N`). With no override each property draws
-- from its own deterministic seed ('propertySeed'), so a run is reproducible
-- and a reported counterexample replays with `--seed <the printed seed>`.
runPropertyTestsWithSeed :: Maybe Int -> [FfiEntry] -> [Statement] -> IO PBTResult
runPropertyTestsWithSeed mSeed ffi stmts = do
  let funcEnv     = buildFuncEnv stmts
      aliasEnv    = buildTypeAliasEnv stmts
      ctors       = ctorNamesOf stmts
      checks      = [prop | SCheck prop <- stmts]
      -- v0.6.2: extract interface laws as properties (auto-numbered descriptions)
      lawProps    = [ prop { propDescription = ifName <> "_law_" <> T.pack (show idx) }
                    | SDefInterface ifName _ laws <- stmts
                    , (idx, prop) <- zip [(1::Int)..] laws
                    ]
      allProps    = checks ++ lawProps
  runs <- mapM (runPropertyWith mSeed ctors ffi funcEnv aliasEnv) allProps
  let passed  = length [() | r <- runs, pbtStatus r == PBTPassed]
      failed  = length [() | r <- runs, pbtStatus r == PBTFailed]
      skipped = length [() | r <- runs, pbtStatus r == PBTSkipped]
  pure $ PBTResult
    { pbtTotal   = length allProps
    , pbtPassed  = passed
    , pbtFailed  = failed
    , pbtSkipped = skipped
    , pbtResults = runs
    }

-- | Alias for IO-based entry point.
runPropertyTestsIO :: [Statement] -> IO PBTResult
runPropertyTestsIO = runPropertyTests

-- ---------------------------------------------------------------------------
-- Running a Single Property
-- ---------------------------------------------------------------------------

-- | Run a single check block with a top-level function environment.
--
-- OBLIG-PBT-2 / F-032: takes a 'TypeAliasEnv' so 'generateValue' can resolve
-- @TCustom@ aliases declared via @(type Foo (..))@ in the same module
-- (or imported via 'assembleTestStatements').
--
-- PBT-GEN-NEG-1: the samples come from one deterministic seed per property,
-- refinement-typed bindings are drawn by rejection sampling (LLMLL.md §5.2),
-- and a failing sample is shrunk toward 0 before it is reported.
runPropertyWith :: Maybe Int -> Set Name -> [FfiEntry] -> FuncEnv -> TypeAliasEnv -> LLMLL.Syntax.Property -> IO PBTRun
runPropertyWith mSeed ctors ffi funcEnv aliasEnv prop = do
  let bindings = propBindings prop
      body     = propBody prop
      desc     = propDescription prop
      nSamples = 100  -- number of random samples
      seed     = maybe (propertySeed body) id mSeed
      gctx     = GenCtx aliasEnv ctors funcEnv
      (samples, used) = generateSamplesWith gctx seed bindings nSamples
      evalEnv env = evalPropertyBodyWith ctors funcEnv env body
      evalOut env = evalOutcome ctors funcEnv env body
      withSeed t = t <> " (seed " <> T.pack (show seed) <> ")"
      failRun env = PBTRun desc PBTFailed nSamples
                      (Just (withSeed (formatBinding (shrinkFailing gctx bindings ((== Just False) . evalEnv) env))))
                      (Just seed)
      -- PBT-CALLEE-PRE-1: a sample on which a callee pre fails inside a
      -- function body is a failure. Shrinking keeps a candidate only when it
      -- is blamed on the same (caller, callee).
      sameBlame g f env = case evalOut env of
        OBlame g' f' _ -> g' == g && f' == f
        _              -> False
      blameRun env0 g f =
        let env' = shrinkFailing gctx bindings (sameBlame g f) env0
            txt  = case evalOut env' of
                     OBlame g' f' t -> blameText g' f' t
                     _              -> blameText g f ""
        in PBTRun desc PBTFailed nSamples
             (Just (withSeed (formatBinding env' <> " — " <> txt))) (Just seed)

  if length samples < nSamples
    -- PBT-GEN-NEG-1: rejection sampling ran out of attempts. Fail closed: a
    -- skip, never a pass, so no `tested` evidence is written.
    then pure $ PBTRun desc PBTSkipped 0
           (Just ("generation failure: the refinement types of the for-all bindings accepted "
                  <> T.pack (show (length samples)) <> " of " <> T.pack (show nSamples)
                  <> " samples within " <> T.pack (show used)
                  <> " attempts (LLMLL.md §5.2 rejection sampling, cap "
                  <> T.pack (show maxRefineAttempts) <> ")"))
           (Just seed)
    else
     -- Each sample is evaluated once: the blame scan and the Bool results
     -- share 'outs'.
     let outs = map evalOut samples in
     case [ (e, g, f) | (e, OBlame g f _) <- zip samples outs ] of
     ((env0, g, f) : _) -> pure (blameRun env0 g f)
     [] -> do
      let results = [ case o of { OBool v -> Just v; _ -> Nothing } | o <- outs ]
          nFuel   = length [ () | OOutOfFuel <- outs ]
      case sequence results of
        -- All evaluations returned concrete booleans
        Just bools ->
          case [i | (i, False) <- zip [(0::Int)..] bools] of
            []    -> pure $ PBTRun desc PBTPassed nSamples Nothing (Just seed)
            (i:_) -> pure (failRun (samples !! i))

        -- Some could not be evaluated statically: fall back to QuickCheck so
        -- the discard accounting (F-033) classifies the skip. The broadened
        -- generator (post F-032) makes this path productive on most well-formed
        -- properties rather than the previous TInt|TBool-only whitelist.
        Nothing ->
          case tryQuickCheck seed samples ctors funcEnv body of
            Just qcResult -> qcResult >>= \r ->
              case qcStatus r of
                -- PBT-GEN-NEG-1: report the first failing sample of the same
                -- batch, shrunk, instead of QuickCheck's text of an index.
                PBTFailed | (env:_) <- [ e | e <- samples, evalEnv e == Just False ] ->
                  pure (failRun env) { pbtSamplesRun = qcSamples r }
                -- ADV-2 (PBT-FUEL-PASS-1): a sample that reached the nesting
                -- limit was discarded, and a false property can pass on the
                -- rest (the samples large enough to break it are exactly the
                -- deep ones). Fail closed: a skip that names the limit, no
                -- `tested` evidence.
                PBTPassed | nFuel > 0 ->
                  pure $ PBTRun desc PBTSkipped (qcSamples r)
                    (Just (T.pack (show nFuel) <> " of " <> T.pack (show nSamples)
                           <> " samples reached the evaluator's limit of "
                           <> T.pack (show maxFuel)
                           <> " nested calls and were not checked; the property is not reported as passed (test on smaller inputs)"))
                    (Just seed)
                _ ->
                  -- PBT-EVAL-PARITY-1: a skip names what stopped the reduction.
                  let cx = case (qcStatus r, unreducedReason ctors ffi funcEnv (map fst bindings) body) of
                             (PBTSkipped, Just why) ->
                               Just (maybe why (\d -> d <> " — " <> why) (qcCounterex r))
                             _ -> qcCounterex r
                  in pure $ PBTRun desc (qcStatus r) (qcSamples r) cx (Just seed)
            Nothing       ->
              let reason
                    | bodyMentionsCommand body =
                        "Property body produces a Command value — Command expressions require full runtime evaluation (not statically evaluable)"
                    | otherwise =
                        "Property contains non-constant expressions — requires full runtime evaluation"
              in pure $ PBTRun desc PBTSkipped 0 (Just reason) (Just seed)

-- | Evaluate a property body in a given binding environment.
-- Returns Just True/False for concrete results, Nothing for non-evaluable.
evalPropertyBodyWith :: Set Name -> FuncEnv -> Map Name Expr -> Expr -> Maybe Bool
evalPropertyBodyWith ctors funcEnv env body =
  case evalExprPBT ctors funcEnv maxFuel env body of
    Right (ELit (LitBool b)) -> Just b
    _                        -> Nothing

-- | PBT-CALLEE-PRE-1: what the evaluation of one sample says.
data Outcome
  = OBool Bool
  | OBlame Name Name Text   -- ^ caller, callee, the callee's argument values
  | OOutOfDomain Name       -- ^ a pre of this callee failed in the property frame
  | OStuck                  -- ^ did not reduce to a Bool
  | OOutOfFuel              -- ^ PBT-FUEL-MSG-1: reached the evaluator's nesting limit
  deriving (Show, Eq)

evalOutcome :: Set Name -> FuncEnv -> Map Name Expr -> Expr -> Outcome
evalOutcome ctors funcEnv env body =
  case evalExprPBT ctors funcEnv maxFuel env body of
    Right (ELit (LitBool b)) -> OBool b
    Right _                  -> OStuck
    Left (Blame g f _ t)     -> OBlame g f t
    Left (OutOfDomain f)     -> OOutOfDomain f
    Left Stuck               -> OStuck
    Left OutOfFuel           -> OOutOfFuel

-- | The failure text of a blamed sample.
blameText :: Name -> Name -> Text -> Text
blameText g f t = "precondition of " <> f <> " violated in " <> g <> ": " <> t

-- ---------------------------------------------------------------------------
-- Sample Generation (PBT-GEN-NEG-1)
-- ---------------------------------------------------------------------------

-- | PBT-GEN-NEG-1: the generator identity, folded into the property-body
-- witness hash ('canonicalPropBodyHash'). A `tested` record earned under an
-- earlier generator carries a witness the live hash no longer matches, so
-- 'TrustReport' downgrades it once instead of carrying it forward. "gen2" is
-- the signed, refinement-respecting generator; the unnamed "gen1" drew every
-- int from 'NonNegative' and ignored refinements. Change it whenever the
-- sample distribution changes in a way a passed property's evidence rests on.
--
-- The tag also names the EVALUATOR semantics a sample was judged under.
-- "gen3" (INT-INDEX-WRAP-1): an index outside Int64 no longer wraps, in the
-- built program or in the evaluator, and genInt draws such indices, so a
-- `tested` record judged under gen2 can be false for the program as built now.
-- "gen4" (BYTES-UNSIZED-1, step 3 S4): a @bytes[n]@ sample is now n byte
-- values (before, a string literal on which no property body reduced), and
-- the unsized @bytes@ is drawn at length 0..32. A `tested` record judged under
-- gen3 rests on the old distribution, so it no longer counts as live.
-- "gen5" (PBT-CALLEE-PRE-1): a callee pre is now decided at each user call,
-- and a pre that fails inside a function body fails the property instead of
-- discarding the sample. A `tested` record judged under gen4 may rest on
-- samples the built program stops on, so it no longer counts as live.
-- "gen6" (NAME-RESOLVE-1 A1): types and holes in a hash preimage are printed
-- by 'canonicalType' and 'canonicalHole', not by Haskell @show@, so every hash
-- that prints a type (a lambda parameter, a let annotation, a hole) moved once.
-- A `tested` record judged under gen5 no longer counts as live.
pbtGeneratorTag :: Text
pbtGeneratorTag = "gen6"

-- | LLMLL.md §5.2: rejection sampling reports a generation failure after
-- 10,000 attempts. An attempt is one base-type candidate tested against a
-- refinement predicate; the budget is per property.
maxRefineAttempts :: Int
maxRefineAttempts = 10000

-- | QuickCheck size parameter for every draw. Bounds strings and the
-- size-scaled int bucket.
genSize :: Int
genSize = 30

-- | LLMLL.md §5.1: the edge cases a primitive int generator targets. 2^32
-- is the RFC 1982 serial-space bound; ±2^31 and ±2^63 are the Int32 and
-- Int64 boundaries the Class A shims narrow to (LLMLL.md §13.5/§13.6).
intBoundaries :: [Integer]
intBoundaries =
  [ 0, 1, -1
  , 2 ^ (31 :: Int) - 1, negate (2 ^ (31 :: Int))
  , 2 ^ (32 :: Int)
  , 2 ^ (63 :: Int) - 1, negate (2 ^ (63 :: Int)) ]

-- | Signed int draws: boundary values, a small-value bias, the size-scaled
-- signed range, and occasional large magnitudes past Int64.
genInt :: Gen Integer
genInt = QC.frequency
  [ (1, QC.elements intBoundaries)
  , (3, choose (-16, 16))
  , (5, QC.resize 1000 arbitrary)
  , (1, choose (negate (2 ^ (64 :: Int)), 2 ^ (64 :: Int))) ]

-- | BYTES-UNSIZED-1: byte draws, with the two ends of the range and the sign
-- bit boundary weighted in.
genByte :: Gen Word8
genByte = QC.frequency [ (1, QC.elements [0, 127, 128, 255]), (4, choose (0, 255)) ]

-- | BYTES-UNSIZED-1: the longest unsized @bytes@ sample.
bytesMaxLen :: Int
bytesMaxLen = 32

-- | The default seed of a property: the leading 60 bits of its body hash, so
-- the same property draws the same samples on every run.
propertySeed :: Expr -> Int
propertySeed body =
  let hex = T.take 15 (T.drop (T.length ("sha256:" :: Text)) (canonicalPropBodyHash body))
  in foldl' (\acc c -> acc * 16 + hexVal c) 0 (T.unpack hex)
  where
    hexVal c
      | c >= '0' && c <= '9' = fromEnum c - fromEnum '0'
      | c >= 'a' && c <= 'f' = fromEnum c - fromEnum 'a' + 10
      | otherwise            = 0

-- | What generation needs beyond the type: the alias map, and the evaluator
-- inputs that decide a refinement predicate.
data GenCtx = GenCtx
  { gcAliases :: TypeAliasEnv
  , gcCtors   :: Set Name
  , gcFuncEnv :: FuncEnv
  }

-- | A generator threading the remaining refinement budget. 'Nothing' means
-- the budget ran out.
type RGen a = Int -> Gen (Maybe a, Int)

-- | Generate up to N binding environments from one seed. Returns the
-- samples and the refinement attempts used. Fewer than N samples means the
-- budget ran out (a generation failure).
generateSamplesWith :: GenCtx -> Int -> [(Name, Type)] -> Int -> ([Map Name Expr], Int)
generateSamplesWith gctx seed bindings n =
  let (envs, left) = unGen (go n [] maxRefineAttempts) (mkQCGen seed) genSize
  in (envs, maxRefineAttempts - left)
  where
    go 0 acc budget = pure (reverse acc, budget)
    go k acc budget = do
      (mEnv, budget') <- genBinding gctx bindings budget
      case mEnv of
        Nothing  -> pure (reverse acc, budget')
        Just env -> go (k - 1) (env : acc) budget'

-- | 'generateSamplesWith' from the module statements' environments; for tests.
generateSamplesPure :: Int -> [Statement] -> [(Name, Type)] -> Int -> ([Map Name Expr], Int)
generateSamplesPure seed stmts =
  generateSamplesWith (GenCtx (buildTypeAliasEnv stmts) (ctorNamesOf stmts) (buildFuncEnv stmts)) seed

-- | Generate a single binding environment.
genBinding :: GenCtx -> [(Name, Type)] -> RGen (Map Name Expr)
genBinding gctx bindings budget0 = go bindings [] budget0
  where
    go [] acc b = pure (Just (Map.fromList (reverse acc)), b)
    go ((name, ty) : rest) acc b = do
      (mv, b') <- generateValue gctx maxGenDepth ty b
      case mv of
        Nothing -> pure (Nothing, b')
        Just v  -> go rest ((name, v) : acc) b'

-- | Lift a plain draw into 'RGen'.
pureG :: Gen Expr -> RGen Expr
pureG g b = (\v -> (Just v, b)) <$> g

-- | Run draws in sequence, stopping on the first budget failure.
seqG :: [RGen Expr] -> RGen [Expr]
seqG [] b = pure (Just [], b)
seqG (g : gs) b = do
  (mv, b') <- g b
  case mv of
    Nothing -> pure (Nothing, b')
    Just v  -> do
      (mvs, b'') <- seqG gs b'
      pure ((v :) <$> mvs, b'')

-- | Does a refinement predicate hold of a candidate? A predicate the evaluator
-- cannot reduce is treated as false (reject), so an undecidable refinement
-- exhausts the budget and the property skips rather than passes.
refinementHolds :: GenCtx -> Name -> Expr -> Expr -> Bool
refinementHolds gctx binder predE v =
  evalPropertyBodyWith (gcCtors gctx) (gcFuncEnv gctx) (Map.singleton binder v) predE == Just True

-- | Generate a random sample expression of the given LLMLL type.
--
-- OBLIG-PBT-2 / F-032: returns 'Expr' (not 'Literal') so complex types
-- can produce 'EPair' / @EApp \"cons\" [..]@ / @EApp ConstructorName [..]@
-- shapes that downstream builtins ('first', 'list-fold', etc.) can
-- pattern-match. Recursion depth is bounded by 'maxGenDepth' to guarantee
-- termination on self-referential aliases; 'TCustom' is resolved via
-- 'expandAliasPure' against the supplied 'TypeAliasEnv'.
--
-- PBT-GEN-NEG-1: ints are signed ('genInt'), and a 'TDependent' is drawn by
-- rejection sampling against its predicate, at any depth.
generateValue :: GenCtx -> Int -> Type -> RGen Expr
generateValue _ _ TInt         = pureG (ELit . LitInt <$> genInt)
generateValue _ _ TFloat       = pureG (ELit . LitFloat <$> (arbitrary :: Gen Double))
generateValue _ _ TString      = pureG (ELit . LitString . T.pack <$> (arbitrary :: Gen String))
generateValue _ _ TBool        = pureG (ELit . LitBool <$> (arbitrary :: Gen Bool))
generateValue _ _ TUnit        = pureG (pure (ELit LitUnit))
-- BYTES-UNSIZED-1 (step 3, S4): one generator for both byte types, drawing the
-- evaluator's canonical value ('bytesValE'): exactly n bytes for @bytes[n]@,
-- a length in 0..'bytesMaxLen' for @bytes@. It used to draw a string literal,
-- which no bytes operation reduces on, so every such property skipped (F10).
generateValue _ _ (TBytes n)   = pureG (bytesValE . BS.pack <$> vectorOf n genByte)
generateValue _ _ TBytesU      = pureG $ do
  len <- choose (0, bytesMaxLen)
  bytesValE . BS.pack <$> vectorOf len genByte
generateValue gctx depth (TDependent binder base predE) = loop
  where
    -- LLMLL.md §5.2 rejection sampling: draw from the base type, keep the
    -- candidate only when the predicate reduces to true.
    loop b
      | b <= 0    = pure (Nothing, b)
      | otherwise = do
          (mv, b') <- generateValue gctx depth base (b - 1)
          case mv of
            Nothing -> pure (Nothing, b')
            Just v
              | refinementHolds gctx binder predE v -> pure (Just v, b')
              | otherwise                           -> loop b'

-- Complex types
generateValue gctx depth (TPair a b) = \bud -> do
  (mvs, bud') <- seqG [ generateValue gctx (depth - 1) a
                      , generateValue gctx (depth - 1) b ] bud
  pure (case mvs of Just [va, vb] -> Just (EPair va vb); _ -> Nothing, bud')
generateValue gctx depth (TList elt)
  | depth <= 0 = pureG (pure (EApp "nil" []))
  | otherwise  = \bud -> do
      len <- choose (0, listMaxLen)
      (mvs, bud') <- seqG (replicate len (generateValue gctx (depth - 1) elt)) bud
      pure (foldr (\e acc -> EApp "cons" [e, acc]) (EApp "nil" []) <$> mvs, bud')
generateValue gctx depth (TResult okTy errTy)
  | depth <= 0 = pureG (pure (EApp "Error" [ELit LitUnit]))
  | otherwise = \bud -> do
      tag <- arbitrary :: Gen Bool
      let (ctor, ty) = if tag then ("Success", okTy) else ("Error", errTy)
      (mv, bud') <- generateValue gctx (depth - 1) ty bud
      pure ((\v -> EApp ctor [v]) <$> mv, bud')
generateValue gctx depth (TSumType ctors)
  | null ctors = pureG (pure (ELit LitUnit))  -- empty sum is unreachable; surface a unit
  | depth <= 0 =
      -- prefer nullary constructors at depth-cap to guarantee termination on
      -- recursive ADTs; if none exist, emit a unit-payload placeholder.
      case [c | (c, Nothing) <- ctors] of
        (nullaryName : _) -> pureG (pure (EApp nullaryName []))
        []                -> pureG (pure (ELit LitUnit))
  | otherwise = \bud -> do
      idx <- choose (0, length ctors - 1)
      let (cname, mPayload) = ctors !! idx
      case mPayload of
        Nothing        -> pure (Just (EApp cname []), bud)
        Just payloadTy -> do
          (mv, bud') <- generateValue gctx (depth - 1) payloadTy bud
          pure ((\v -> EApp cname [v]) <$> mv, bud')
generateValue gctx depth (TCustom n)
  -- Resolve through the alias env. If it resolves to itself (cycle or
  -- unknown), fall back to an int so generation does not loop.
  | depth <= 0 = pureG (ELit . LitInt <$> genInt)
  | otherwise =
      case expandAliasPure (gcAliases gctx) (TCustom n) of
        TCustom m | m == n -> pureG (ELit . LitInt <$> genInt)
        resolved          -> generateValue gctx (depth - 1) resolved

-- Catch-all: TFn / TPromise / TVar / TDelegationError / TMap. These types do
-- not have natural value generators (functions cannot be randomly synthesized
-- here; promises and free type variables would require unification). Fall back
-- to a signed int and let downstream evaluation skip if the body can't
-- reduce. Tracked outside F-032 scope.
generateValue _ _ _ = pureG (ELit . LitInt <$> genInt)

-- | PBT-GEN-NEG-1: shrink a failing sample greedily, one top-level int
-- binding at a time, toward 0 ('QC.shrinkIntegral'). A candidate is kept only
-- when the property still evaluates to false on it AND the binding's
-- refinement (when its type is one) still holds, so the reported
-- counterexample is a legal input. Other shapes are reported as drawn.
shrinkFailing :: GenCtx -> [(Name, Type)] -> (Map Name Expr -> Bool) -> Map Name Expr -> Map Name Expr
shrinkFailing gctx bindings stillFails = go (1000 :: Int)
  where
    go 0 env = env
    go k env = case firstStep env of
      Nothing   -> env
      Just env' -> go (k - 1) env'
    firstStep env = listToMaybe'
      [ env'
      | (name, ty) <- bindings
      , cand <- candidates ty (Map.lookup name env)
      , legal ty cand
      , let env' = Map.insert name cand env
      , stillFails env' ]
    candidates _ (Just (ELit (LitInt v))) = map (ELit . LitInt) (QC.shrinkIntegral v)
    -- BYTES-UNSIZED-1: an unsized bytes sample shrinks toward length 0 by
    -- dropping bytes ('QC.shrinkList' with no element shrink). A bytes[n]
    -- sample keeps its length, so it is reported as drawn.
    candidates ty (Just v)
      | isUnsizedBytes ty, Just bs <- bytesFlat v =
          map (bytesValE . BS.pack) (QC.shrinkList (const []) (BS.unpack bs))
    candidates _ _ = []
    isUnsizedBytes ty = case expandAliasPure (gcAliases gctx) ty of
      TBytesU                  -> True
      TDependent _ TBytesU _   -> True
      _                        -> False
    legal ty cand = case resolveTop ty of
      TDependent binder _ predE -> refinementHolds gctx binder predE cand
      _                         -> True
    resolveTop ty = case ty of
      TCustom _ -> case expandAliasPure (gcAliases gctx) ty of
                     t@(TDependent {}) -> t
                     _                 -> ty
      _         -> ty
    listToMaybe' xs = case xs of { (x:_) -> Just x; [] -> Nothing }

-- | Heuristic: does the expression contain a call to a function that is
-- known to return Command (wasi.* imports, or any function whose name
-- starts with a typical LLMLL command prefix)?
-- Used to produce a better PBTSkipped diagnostic.
bodyMentionsCommand :: Expr -> Bool
bodyMentionsCommand expr = go expr
  where
    go (EApp fn args)         = isCommandFn fn || any go args
    go (ELet bindings body)   = any (\(_, _, e) -> go e) bindings || go body
    go (EIf _ t e)            = go t || go e
    go (EMatch e cases)       = go e || any (go . snd) cases
    go (EPair a b)            = go a || go b
    go (EDo steps)            = any goStep steps
    go (ELambda _ body)       = go body
    go _                      = False

    goStep (DoStep _ e _) = go e  -- PR 2: unified constructor

    -- Names known to produce a Command value — only WASI/IO imports qualify.
    -- Keep this list narrow: false positives cause valid properties to be skipped.
    isCommandFn n = any (`T.isPrefixOf` n)
      ["wasi.", "console.", "http.", "fs."]

-- ---------------------------------------------------------------------------
-- QuickCheck Integration (for integer-only properties)
-- ---------------------------------------------------------------------------

-- | Run a property under QuickCheck with the broadened sample generator.
--
-- OBLIG-PBT-2 / F-032: the prior 'isSimpleType' whitelist (TInt|TBool|
-- TDependent TInt only) excluded most realistic properties; now the same
-- 'generateValue' shape used by the static-eval path is lifted into
-- QuickCheck's 'Gen' via 'unsafePerformIO'-free composition. Always returns
-- 'Just' — fallback is universal; the only previous role of returning
-- 'Nothing' was to gate on simple-type bindings, which is no longer the
-- discriminator.
tryQuickCheck :: Int -> [Map Name Expr] -> Set Name -> FuncEnv -> Expr -> Maybe (IO QCRun)
tryQuickCheck seed samples ctors funcEnv body = Just (runQC seed samples ctors funcEnv body)

data QCRun = QCRun
  { qcStatus     :: PBTStatus
  , qcSamples    :: Int
  , qcCounterex  :: Maybe Text
  } deriving (Show)

-- | PBT-GEN-NEG-1: QuickCheck drives the SAME batch the static path drew
-- (no second generation), and its index choice replays from the property's
-- seed, so the verdict is deterministic.
runQC :: Int -> [Map Name Expr] -> Set Name -> FuncEnv -> Expr -> IO QCRun
runQC seed preSamples ctors funcEnv body = do
  -- F-033: count body-evaluator discards out of band so PBTSkipped can
  -- distinguish "body never reduced to a bool" (likely an unmodeled
  -- builtin in the property body) from "precondition kept failing"
  -- (a useful signal, not a compiler gap). 'forAll' calls 'prop' once
  -- per sample inside QC's IO scope, so an IORef closed over here is
  -- safe and correct.
  bodyDiscardCount <- newIORef (0 :: Int)
  -- PBT-FUEL-MSG-1: the subset of those that reached the nesting limit.
  fuelDiscardCount <- newIORef (0 :: Int)
  -- PBT-CALLEE-PRE-1: property-frame pre failures, counted per callee.
  calleeDiscards <- newIORef (Map.empty :: Map Name Int)
  let prop :: Map Name Expr -> QC.Property
      prop env = case evalOutcome ctors funcEnv env body of
        OBool b         -> QC.property b
        -- The direct path reports a blamed batch before QuickCheck runs, so
        -- this arm is a fail-closed backstop.
        OBlame g f t    -> counterexample (T.unpack (blameText g f t)) (QC.property False)
        OOutOfDomain f  -> QC.ioProperty $ do
                             modifyIORef' calleeDiscards (Map.insertWith (+) f 1)
                             pure (QC.discard :: QC.Property)
        OStuck          -> QC.ioProperty $ do
                             modifyIORef' bodyDiscardCount (+1)
                             pure (QC.discard :: QC.Property)
        OOutOfFuel      -> QC.ioProperty $ do
                             modifyIORef' bodyDiscardCount (+1)
                             modifyIORef' fuelDiscardCount (+1)
                             pure (QC.discard :: QC.Property)

      -- forAll the pre-built samples by indexing — QuickCheck picks an int
      -- in [0, len-1] and we project to the corresponding env.
      genIdx :: Gen (Map Name Expr)
      genIdx = do
        i <- choose (0, length preSamples - 1)
        pure (preSamples !! i)

  -- PBT-EVAL-PARITY-1: chatty = False. The default printed "*** Gave up!"
  -- and "+++ OK" lines to stdout, ahead of `llmll --json test`'s document,
  -- so the output did not parse as JSON. The Result carries everything.
  -- PBT-GEN-NEG-1: replay from the property seed.
  let args = stdArgs { chatty = False, replay = Just (mkQCGen seed, genSize) }
  result <- (try (quickCheckWithResult args (forAll genIdx prop)) :: IO (Either SomeException Result))
  bodyDiscards <- readIORef bodyDiscardCount
  fuelDiscards <- readIORef fuelDiscardCount
  callees <- readIORef calleeDiscards
  case result of
    Left ex -> pure $ QCRun (PBTError (T.pack (show ex))) 0 Nothing
    Right r  -> pure $ resultsToQCRun bodyDiscards fuelDiscards callees r

-- | Convert a QC 'Result' to a 'QCRun'. The 'bodyDiscards' argument is the
-- out-of-band count of samples whose body did not reduce to a 'LitBool'
-- (F-033 discard-classification); used to refine the GaveUp diagnostic.
resultsToQCRun :: Int -> Int -> Map Name Int -> Result -> QCRun
resultsToQCRun bodyDiscards fuelDiscards callees r = case r of
  Success { numTests = n }                        -> QCRun PBTPassed n Nothing
  Failure { numTests = n, output = out }          -> QCRun PBTFailed n (Just (T.pack out))
  GaveUp  { numTests = n }                        -> QCRun PBTSkipped n (Just (gaveUpDiag bodyDiscards fuelDiscards callees n))
  NoExpectedFailure { numTests = n }              -> QCRun PBTFailed n (Just "Property was expected to fail but passed")
  _                                               -> QCRun PBTSkipped 0 (Just "Unknown QuickCheck result")

-- | F-033 GaveUp diagnostic: classify by whether the body evaluator or the
-- precondition path dominated the discards. If the body discarded on every
-- attempted sample (samples_run = 0, bodyDiscards > 0), the proximate cause
-- is almost certainly an unmodeled builtin or an unreduced callee body in
-- the property body — not a hard-to-satisfy precondition.
gaveUpDiag :: Int -> Int -> Map Name Int -> Int -> Text
gaveUpDiag bodyDiscards fuelDiscards callees samplesRun
  -- PBT-CALLEE-PRE-1: every sample discarded and some fell outside a callee's
  -- pre in the property frame: name the callee that discarded most.
  | samplesRun == 0, ((f, k) : _) <- sortOn (\(c, m) -> (Down m, c)) (Map.toList callees) =
      T.pack (show k) <> " of " <> T.pack (show (bodyDiscards + sum (Map.elems callees)))
      <> " samples outside the pre of " <> f
  | samplesRun == 0 && bodyDiscards > 0 =
      "property body did not reduce on any sample ("
      <> T.pack (show bodyDiscards)
      <> " evaluated, 0 returned bool — "
      <> (if fuelDiscards > 0
            -- PBT-FUEL-MSG-1: name the limit, so a slow correct property is
            -- not read as a wrong program or a pre failure.
            then T.pack (show fuelDiscards) <> " of them reached the evaluator's limit of "
                 <> T.pack (show maxFuel) <> " nested calls; test on smaller inputs)"
            else "likely unmodeled builtin or unreduced callee body in property body)")
  | otherwise =
      "QuickCheck gave up — too many precondition failures"

-- ---------------------------------------------------------------------------
-- PBT-EVAL-PARITY-1: constructors and the skip reason
-- ---------------------------------------------------------------------------

-- | The constructor names the evaluator treats as values: every sum-type
-- constructor the statements declare, plus the sealed 'Response' arms.
ctorNamesOf :: [Statement] -> Set Name
ctorNamesOf stmts = Set.union builtinCtorNames $ Set.fromList
  [ c | STypeDef _ body <- stmts, TSumType cs <- [body], (c, _) <- cs ]

-- | Why a property body cannot reduce, found statically: the first call, in
-- depth-first order through the definitions the body reaches, that the
-- evaluator cannot answer. A Tier 1 FFI export is named with its Haskell
-- origin; any other name is reported as unmodeled. The walk sees what is
-- REACHABLE, not what a sample took, so the reason is a diagnosis attached
-- to a skip and never a reason to skip.
unreducedReason :: Set Name -> [FfiEntry] -> FuncEnv -> [Name] -> Expr -> Maybe Text
unreducedReason ctors ffi fe bound0 body0 = go Set.empty [] (Set.fromList bound0) body0
  where
    ffiMap = Map.fromList [ (feName e, e) | e <- ffi ]
    evaluatorOnly = Set.fromList
      ["cons", "nil", "some", "none", "is-some", "list-is-empty?", "Success", "Error"]
    go seen via bound e = firstJust (map (classify seen via bound') (extractCalls e))
      where bound' = Set.union bound (Set.fromList (boundNames e))
    classify seen via bound n
      | Just fe' <- Map.lookup n ffiMap =
          Just ("calls Tier 1 FFI export " <> n <> " (haskell." <> fePackage fe'
                <> ", " <> feModule fe' <> "." <> camelName n <> ")" <> viaText via
                <> "; the test evaluator cannot run Haskell code")
      | Just (FuncDef ps b _ _) <- Map.lookup n fe =
          if n `Set.member` seen then Nothing
          else go (Set.insert n seen) (via ++ [n]) (Set.fromList ps) b
      | n `Set.member` bound || n `Set.member` ctors
        || n `Set.member` modeledBuiltins || n `Set.member` evaluatorOnly = Nothing
      | otherwise =
          Just ("calls " <> n <> viaText via <> ", which the test evaluator does not model")
    viaText [] = ""
    viaText vs = " via " <> T.intercalate " -> " vs
    firstJust xs = case [ x | Just x <- xs ] of
      (x:_) -> Just x
      []    -> Nothing
    boundNames ex = case ex of
      ELambda ps b    -> map fst ps ++ boundNames b
      ELet bs b       -> [ v | (PVar v, _, _) <- bs ] ++ concatMap (\(_, _, x) -> boundNames x) bs ++ boundNames b
      EMatch x arms   -> boundNames x ++ concatMap (\(p, a) -> patVars p ++ boundNames a) arms
      EIf c t f       -> boundNames c ++ boundNames t ++ boundNames f
      EApp _ as'      -> concatMap boundNames as'
      EPrim _ _ as'       -> concatMap boundNames as'
      EPair a b       -> boundNames a ++ boundNames b
      _               -> []
    patVars p = case p of
      PVar v             -> [v]
      PConstructor _ ps  -> concatMap patVars ps
      _                  -> []

-- ---------------------------------------------------------------------------
-- Formatting
-- ---------------------------------------------------------------------------

formatBinding :: Map Name Expr -> Text
formatBinding env =
  T.intercalate ", " $
    map (\(n, v) -> sourceBinder n <> " = " <> formatExpr v) (Map.toList env)

formatExpr :: Expr -> Text
formatExpr (ELit (LitInt n))    = T.pack (show n)
formatExpr (ELit (LitFloat f))  = T.pack (show f)
formatExpr (ELit (LitString s)) = "\"" <> s <> "\""
formatExpr (ELit (LitBool b))   = if b then "true" else "false"
formatExpr (ELit LitUnit)       = "()"
formatExpr (EVar n)             = n
formatExpr other                = renderExprS other  -- never the Haskell form (REPR-LEAK-WEAKNESS)

-- | Format a PBTResult as a human-readable summary.
formatPBTResult :: PBTResult -> Text
formatPBTResult r =
  T.unlines $
    [ "Property Test Results: " <> tshow (pbtTotal r) <> " properties"
    , "  Passed:  " <> tshow (pbtPassed r)
    , "  Failed:  " <> tshow (pbtFailed r)
    , "  Skipped: " <> tshow (pbtSkipped r)
    , ""
    ] ++ map formatRun (pbtResults r)

formatRun :: PBTRun -> Text
formatRun r =
  statusLabel (pbtStatus r) <> " \"" <> pbtDescription r <> "\""
  <> maybe "" (\cx -> "\n    counterexample: " <> cx) (pbtCounterexample r)
  where
    statusLabel PBTPassed    = "✅"
    statusLabel PBTFailed    = "❌"
    statusLabel PBTSkipped   = "⚠️"
    statusLabel (PBTError e) = "💥 " <> e

tshow :: Show a => a -> Text
tshow = T.pack . show

-- ---------------------------------------------------------------------------
-- OBLIG-PBT-3: PBT-to-trust-report write-back
-- ---------------------------------------------------------------------------

-- | Resolution outcome for the singleton-head-position subject linkage rule
-- (proposal §3). A @(check ...)@ block lifts at most one function; the
-- contracted callees mentioned in head position determine which.
data HeadResolution
  = HRNone               -- ^ No contracted callee in head position; no lift
  | HRSingleton Name     -- ^ Exactly one contracted callee; lift target
  | HRMulti [Name]       -- ^ ≥2 distinct contracted callees; diagnostic, no lift
  deriving (Show, Eq)

-- | Resolve the contracted subject of a property body against the assembled
-- (post-'assembleTestStatements') statement list. Walks head-position 'EApp'
-- operators reachable through 'EApp'-args, 'ELet', 'EIf', 'EMatch', 'EPair',
-- 'ELambda', 'EDo', 'EOp'-args (proposal §3 — same shape set as
-- 'TrustReport.extractCalls'). Filters to operators that resolve to an
-- 'SDefLogic'/'SLetrec' with @contractPost /= Nothing@; returns 'HRSingleton'
-- iff that set is exactly one name.
headContractedSubject :: [Statement] -> Expr -> HeadResolution
headContractedSubject mergedStmts body =
  let contractedPostNames = Set.fromList
        [ n | SDefLogic{defLogicName=n, defLogicContract=c} <- mergedStmts
            , contractPost c /= Nothing ]
        `Set.union` Set.fromList
        [ n | SLetrec{letrecName=n, letrecContract=c} <- mergedStmts
            , contractPost c /= Nothing ]
        -- LT-INV (v0.11)
        `Set.union` Set.fromList
        [ n | SDef{defName=n, defContract=c} <- mergedStmts
            , contractPost c /= Nothing ]
        `Set.union` Set.fromList
        [ n | SDefShell{defShellName=n, defShellContract=c} <- mergedStmts
            , contractPost c /= Nothing ]
      mentioned = Set.fromList (collectHeadOps body)
      hits = Set.toList (Set.intersection mentioned contractedPostNames)
  in case hits of
       []   -> HRNone
       [x]  -> HRSingleton x
       xs   -> HRMulti xs

-- | Collect every 'EApp' operator name reachable by recursive descent through
-- the shapes listed in proposal §3. 'EOp' is not collected — operators
-- (@+@, @=@, etc.) cannot be contracted user functions.
collectHeadOps :: Expr -> [Name]
collectHeadOps = go
  where
    go (EApp n args)        = n : concatMap go args
    go (EPrim _ _ args)         = concatMap go args
    go (ELet binds body)    = concatMap (\(_, _, e) -> go e) binds ++ go body
    go (EIf c t e)          = go c ++ go t ++ go e
    go (EMatch e cases)     = go e ++ concatMap (go . snd) cases
    go (EPair a b)          = go a ++ go b
    go (ELambda _ b)        = go b
    go (EDo steps)          = concatMap (\(DoStep _ e _) -> go e) steps
    go (EAwait e)           = go e
    go (ELit _)             = []
    go (EVar _)             = []
    go (EHole _)            = []

-- | SHA-256 of the canonical s-expression serialization of a property body.
-- Output shape: @\"sha256:\" <> 64 hex chars@. The canonical serializer
-- ('canonicalExpr' below) is exhaustive over every 'Expr' constructor — it is
-- deliberately independent of 'ObligationAssembly.exprToSExpr', which falls
-- through to Haskell @show@ for several shapes that occur in property bodies
-- ('ELet'/'EIf'/'EMatch'/'EPair'/'ELambda'/'EDo'). The hash is used by
-- 'TrustReport.buildTrustReport' on read to detect property-body drift and
-- downgrade stale 'DLTested n' entries to 'DLAsserted' (proposal §7).
canonicalPropBodyHash :: Expr -> Text
canonicalPropBodyHash e =
  -- PBT-GEN-NEG-1: the generator tag is part of the preimage, so a witness
  -- written under an earlier generator no longer matches ('pbtGeneratorTag').
  let bytes = SHA256.hash (TE.encodeUtf8 (pbtGeneratorTag <> ":" <> canonicalExpr e))
      hex   = T.pack $ concatMap (\b -> let h = showHex b "" in if length h == 1 then '0':h else h)
                                 (BS.unpack bytes)
  in "sha256:" <> hex

-- | ADMIT-VERIFIED (Option 2, §4.4): a semantics/toolchain-version tag folded
-- into the def-evidence hash so that a contract-stable, body-stable function
-- whose *verification semantics* changed (e.g. INT-3 bounded codegen) does not
-- silently re-admit stale persisted evidence. Bump on any change to the VC
-- semantics that a persisted 'erBodyFaithful' verdict depends on.
admitVerifiedSemanticsTag :: Text
-- REC-HASH-FORM (b0): bumped av1 -> av2 alongside the def-form addition to the
-- preimage below, so every pre-REC-HASH-FORM sidecar is invalidated once (the
-- preimage change already drifts every hash; the tag bump records the reason).
-- HASH-PRE-ASYM: av2 -> av3 with the dependency fragment and the effective pre
-- (docs/design/hash-pre-asym-proposal.md Rev 3, S1); every key moves once.
admitVerifiedSemanticsTag = "av3;qf-lia;int=unbounded"

-- | ADMIT-VERIFIED (Option 2): SHA-256 over the canonical serialization of a
-- def's @(form, body, pre, post)@ together with 'admitVerifiedSemanticsTag'.
-- This is the staleness primitive for the persisted-evidence admission leg: the
-- verifier stamps it on body-faithful SAFE entries ('Main.saveVerified') and
-- 'TrustReport.downgradeStaleVerifiedSidecar' recomputes it on read against the
-- live def bodies + contracts. Hashing the contract clauses (not the body
-- alone) closes the §4.4 "contract drift with stable body" soundness hole; the
-- version tag closes the cross-semantics hole. Absent contract clauses
-- serialize to the literal @(none)@ so a pre→nothing edit changes the hash.
--
-- REC-HASH-FORM (b0 of REC-BODY-VC): the leading @form@ tag ('Syntax.defFormTag')
-- closes the probe-E laundering hole — a 'def-shell' -> 'def' rename with a
-- stable @(body, pre, post)@ now drifts the hash, so the stale partial-correctness
-- sidecar is downgraded rather than admitted into the strict-core total tier.
--
-- Output shape matches 'canonicalPropBodyHash': @\"sha256:\" <> 64 hex@.
-- REC-DESCENT Phase 3 (professor Q1): the trailing @decs@ (the def-shell's
-- 'decreases' measure list) enters the preimage — a total-correctness verdict
-- depends on the measure exactly as it depends on pre/post, so editing the
-- measure must invalidate the cached total sidecar. Byte-INERT for the empty
-- list: a decreases-free def emits no measure fragment, so its hash is
-- unchanged from the REC-HASH-FORM shape.
canonicalDefEvidenceHash :: Text -> Expr -> Maybe Expr -> Maybe Expr -> [Expr] -> Text
canonicalDefEvidenceHash = canonicalDefEvidenceHashWith ""

-- | HASH-PRE-ASYM: the def-evidence hash with a dependency fragment: what the
-- proof read from outside the def's own text (callee interfaces, type
-- declarations, seeded facts, the recursion group). 'LLMLL.EvidenceKey' builds
-- it. An empty fragment adds nothing to the preimage, so a def that reads
-- nothing from outside keeps the plain 'canonicalDefEvidenceHash' value.
canonicalDefEvidenceHashWith :: Text -> Text -> Expr -> Maybe Expr -> Maybe Expr -> [Expr] -> Text
canonicalDefEvidenceHashWith deps formTag body mPre mPost decs =
  let clause = maybe "(none)" canonicalExpr
      measurePart = if null decs then ""
                    else " (decreases " <> T.intercalate " " (map canonicalExpr decs) <> ")"
      payload = "(def-evidence "
             <> admitVerifiedSemanticsTag <> " "
             <> "(form " <> formTag <> ") "
             <> "(body " <> canonicalExpr body <> ") "
             <> "(pre " <> clause mPre <> ") "
             <> "(post " <> clause mPost <> ")"
             <> measurePart
             <> (if T.null deps then "" else " (deps " <> deps <> ")")
             <> ")"
      bytes = SHA256.hash (TE.encodeUtf8 payload)
      hex   = T.pack $ concatMap (\b -> let h = showHex b "" in if length h == 1 then '0':h else h)
                                 (BS.unpack bytes)
  in "sha256:" <> hex

-- | Exhaustive canonical serialization. Total over 'Expr'. Structurally
-- stable: alpha-equivalent variations in 'ELambda' bindings are NOT
-- normalized (the user-visible binding names are part of the hash), so
-- renaming a bound variable in a property invalidates the cached hash —
-- the conservative direction, consistent with §7's "editing a property
-- body invalidates the cached DLTested."
canonicalExpr :: Expr -> Text
canonicalExpr (ELit (LitInt n))    = "(int " <> T.pack (show n) <> ")"
canonicalExpr (ELit (LitFloat f))  = "(float " <> T.pack (show f) <> ")"
canonicalExpr (ELit (LitString s)) = "(str " <> escapeText s <> ")"
canonicalExpr (ELit (LitBool b))   = if b then "(true)" else "(false)"
canonicalExpr (ELit LitUnit)       = "(unit)"
canonicalExpr (EVar n)             = "(var " <> canonicalName n <> ")"
canonicalExpr (EApp n args)        = "(app " <> canonicalName n <> spaceList (map canonicalExpr args) <> ")"
-- NAME-RESOLVE-1 A1: a builtin node prints in the form the source wrote it,
-- so its text (and every evidence hash over it) is the pre-A1 text.
canonicalExpr (EPrim _ (PrimSrc FormOp n) args)  = "(op " <> n <> spaceList (map canonicalExpr args) <> ")"
canonicalExpr (EPrim _ (PrimSrc FormApp n) args) = canonicalExpr (EApp n args)
canonicalExpr (EPrim _ (PrimSrc FormVar n) _)    = canonicalExpr (EVar n)
canonicalExpr (EIf c t e)          = "(if " <> canonicalExpr c <> " " <> canonicalExpr t <> " " <> canonicalExpr e <> ")"
canonicalExpr (ELet binds body)    = "(let " <> spaceList (map canonicalBinding binds) <> " " <> canonicalExpr body <> ")"
canonicalExpr (EMatch e cases)     = "(match " <> canonicalExpr e <> spaceList (map canonicalCase cases) <> ")"
canonicalExpr (EPair a b)          = "(pair " <> canonicalExpr a <> " " <> canonicalExpr b <> ")"
canonicalExpr (EHole h)            = "(hole " <> canonicalHole h <> ")"
canonicalExpr (EAwait e)           = "(await " <> canonicalExpr e <> ")"
canonicalExpr (ELambda params b)   = "(lam " <> spaceList (map canonicalParam params) <> " " <> canonicalExpr b <> ")"
canonicalExpr (EDo steps)          = "(do " <> spaceList (map canonicalStep steps) <> ")"

canonicalBinding :: (Pattern, Maybe Type, Expr) -> Text
canonicalBinding (p, mTy, e) =
  "(bind " <> canonicalPattern p <> " " <> maybe "_" canonicalType mTy <> " " <> canonicalExpr e <> ")"

canonicalCase :: (Pattern, Expr) -> Text
canonicalCase (p, e) = "(case " <> canonicalPattern p <> " " <> canonicalExpr e <> ")"

canonicalPattern :: Pattern -> Text
canonicalPattern (PConstructor n ps) = "(ctor " <> canonicalName n <> spaceList (map canonicalPattern ps) <> ")"
canonicalPattern (PVar n)            = "(pvar " <> canonicalName n <> ")"
canonicalPattern (PLiteral l)        = canonicalExpr (ELit l)
canonicalPattern PWildcard           = "(_)"

canonicalParam :: (Name, Type) -> Text
canonicalParam (n, ty) = "(param " <> canonicalName n <> " " <> canonicalType ty <> ")"

-- | NAME-RESOLVE-1 A1 (plan F8): the canonical S-expression of a type, used in
-- every hash preimage that prints a type. Before, the preimage held Haskell
-- @show@ of the type, which prints the constructors of a 'TDependent'
-- predicate's expression; a resolved predicate (an 'EPrim' node) and its
-- legacy reading would then hash apart. Here a predicate is printed with
-- 'canonicalExpr', which prints a builtin node in the form the source wrote,
-- so a resolved and a legacy type print the same text. Every constructor has
-- its own tag and every compound is parenthesised, so the text is injective.
canonicalType :: Type -> Text
canonicalType t = case t of
  TInt               -> "(int)"
  TFloat             -> "(float)"
  TString            -> "(string)"
  TBool              -> "(bool)"
  TUnit              -> "(unit)"
  TBytes n           -> "(bytes " <> T.pack (show n) <> ")"
  TBytesU            -> "(bytes-unsized)"
  TList a            -> "(list " <> canonicalType a <> ")"
  TMap k v           -> "(map " <> canonicalType k <> " " <> canonicalType v <> ")"
  TResult a e        -> "(result " <> canonicalType a <> " " <> canonicalType e <> ")"
  TPair a b          -> "(tuple " <> canonicalType a <> " " <> canonicalType b <> ")"
  TFn as r           -> "(fn (" <> T.intercalate " " (map canonicalType as) <> ") " <> canonicalType r <> ")"
  TPromise a         -> "(promise " <> canonicalType a <> ")"
  TDependent v b p   -> "(where " <> canonicalName v <> " " <> canonicalType b <> " " <> canonicalExpr p <> ")"
  TDelegationError   -> "(delegation-error)"
  TVar n             -> "(tvar " <> canonicalName n <> ")"
  TCustom n          -> "(named " <> canonicalName n <> ")"
  TSumType cs        -> "(sum" <> spaceList [ "(ctor " <> canonicalName k <> " " <> maybe "_" canonicalType mp <> ")" | (k, mp) <- cs ] <> ")"
  TParam n mc        -> "(tparam " <> canonicalName n <> " " <> maybe "_" tyConstraintLabel mc <> ")"

-- | NAME-RESOLVE-1 A1 (plan F8): the canonical text of a hole. Holes hold
-- types and expressions (a delegate's return type and @on-failure@, a
-- @?proof-required@ predicate), so they are printed with 'canonicalType' and
-- 'canonicalExpr' rather than @show@.
canonicalHole :: HoleKind -> Text
canonicalHole h = case h of
  HNamed n            -> "(named " <> canonicalName n <> ")"
  HChoose ns          -> "(choose" <> spaceList (map canonicalName ns) <> ")"
  HRequestCap c       -> "(request-cap " <> escapeText c <> ")"
  HScaffold sp        -> "(scaffold " <> canonicalName (scaffoldTemplate sp)
                         <> " " <> optText (scaffoldLanguage sp)
                         <> " (" <> T.intercalate " " (map canonicalName (scaffoldModules sp)) <> ")"
                         <> " " <> optText (scaffoldStyle sp)
                         <> " " <> optText (scaffoldVersion sp) <> ")"
  HDelegate sp        -> "(delegate " <> delegateText sp <> ")"
  HDelegateAsync sp   -> "(delegate-async " <> delegateText sp <> ")"
  HDelegatePending ty -> "(delegate-pending " <> canonicalType ty <> ")"
  HConflictResolution -> "(conflict-resolution)"
  HProofRequired w mp -> "(proof-required " <> escapeText w <> " " <> maybe "(none)" canonicalExpr mp <> ")"
  where
    optText = maybe "(none)" escapeText
    delegateText sp =
      canonicalName (delegateAgent sp) <> " " <> escapeText (delegateDescription sp)
      <> " " <> canonicalType (delegateReturnType sp)
      <> " " <> maybe "(none)" canonicalExpr (delegateOnFailure sp)

canonicalStep :: DoStep -> Text
-- DISCARD-1: 'dsDiscard' is deliberately NOT part of the canonical form. The
-- marker is erasable and carries no semantic content, so including it would
-- move RefineReuse dedup keys (RefineReuse.hs:144) and cached verdicts for
-- programs whose meaning did not change.
canonicalStep (DoStep mName e _) = "(step " <> maybe "_" canonicalName mName <> " " <> canonicalExpr e <> ")"

-- | NAME-RESOLVE-1 step 4 (Amendment 5, KEY-NAME-QUOTE): a name as the
-- canonical printers write it. A name that holds a character the printers
-- themselves use (space, parenthesis, double quote, backslash) or a control
-- character, and the empty name, is printed as a Haskell string literal,
-- quoted and escaped; every other name prints as itself, so the text of every
-- ordinary program (and every evidence hash over it) is unchanged. Without
-- the quoting, a JSON-AST name such as @"a (int)) (param b"@ moves a boundary
-- and two different programs print the same text (one evidence key).
-- A quoted name starts with @"@, which no unquoted name can, so the map is
-- injective.
canonicalName :: Name -> Text
canonicalName n
  | T.null n || T.any needsQuote n = T.pack (show (T.unpack n))
  | otherwise                      = n
  where
    needsQuote c = c `elem` (" ()\"\\" :: String) || isControl c

spaceList :: [Text] -> Text
spaceList [] = ""
spaceList xs = " " <> T.intercalate " " xs

escapeText :: Text -> Text
escapeText s = "\"" <> T.replace "\"" "\\\"" s <> "\""

-- | Build the PBT-derived contract-status map and the informational
-- diagnostics for non-lifting cases (multi-subject, skipped, error,
-- no-contracted-callee, no-post-clause). Pure; called by 'doTest' which
-- handles the file I/O.
--
-- Takes the *local* statement list (pre-'assembleTestStatements') and the
-- 'ModuleCache' separately, so that name attribution (local vs imported)
-- is precise: a name defined in 'localStmts' is local; a name reachable
-- only through an 'SOpen' is imported and qualified for the sidecar key.
--
-- Per proposal §6 the within-channel join across multiple 'PBTPassed'
-- properties on the same subject uses @max@ on sample counts and union on
-- 'erPbtWitnesses' (deduplicated by 'pwHash'). This is @mergePbtWriteback@
-- below — distinct from 'Module.mergeCS' which is the sidecar-vs-base
-- lattice-monotonic merge.
--
-- Per proposal §8 the sidecar key is the qualified import path when the
-- subject came from @(open path …)@, bare-local otherwise.
--
-- TRUST-REPORT-GATE-1 (§3.5): the first argument maps a sidecar key (bare or
-- qualified, as above) to the subject's live evidence key. 'LLMLL.EvidenceKey'
-- imports this module, so the caller ('Main.doTest') computes the keys and this
-- module only stamps them on each witness ('pwSubjectKey'). 'const Nothing'
-- writes unkeyed witnesses, which the read check does not accept.
pbtTrustWriteback :: (Name -> Maybe Text)
                  -> [Statement]
                  -> ModuleCache
                  -> PBTResult
                  -> (Map Name ContractStatus, [Text])
pbtTrustWriteback = pbtTrustWritebackWith (\_ f -> Right f)

-- | GENERICS-1: 'pbtTrustWriteback' with a subject rename. Given the
-- property's description and a subject name, it answers the name the record
-- lands on: for a generic subject, the specialized copy the property calls
-- (@f\@[int]@), so @tested@ lifts to that instance only, never to the generic
-- or another instance (edge case 15); 'Left' is a diagnostic and no record.
-- The identity rename is 'pbtTrustWriteback'.
pbtTrustWritebackWith :: (Text -> Name -> Either Text Name)
                      -> (Name -> Maybe Text)
                      -> [Statement]
                      -> ModuleCache
                      -> PBTResult
                      -> (Map Name ContractStatus, [Text])
pbtTrustWritebackWith renameSubject subjectKeyOf localStmts cache result =
  let -- Local names: only those defined in the local file. SOpen-forwarded
      -- imports do not appear here even after 'assembleTestStatements'
      -- because we work off 'localStmts' directly.
      localNames = Set.fromList
        ([n | SDefLogic{defLogicName=n} <- localStmts] ++
         [n | SLetrec{letrecName=n} <- localStmts] ++
         -- LT-INV (v0.11)
         [n | SDef{defName=n} <- localStmts] ++
         [n | SDefShell{defShellName=n} <- localStmts] ++
         -- v0.12.1
         [n | SDefInvariant{defInvariantName=n} <- localStmts])
      qualMap     = buildQualMap localStmts cache localNames
      mergedStmts = assembleTestStatements localStmts cache
      -- Subject resolution happens against the merged list so imported
      -- def-logic statements are visible. Right-bias of the iteration order
      -- ('importedDLs ++ localStmts' in 'assembleTestStatements') means
      -- 'Map.fromList' gives local-shadows-import semantics, matching the
      -- type-checker.
      contractByName = Map.fromList $
        [ (n, c) | SDefLogic{defLogicName=n, defLogicContract=c} <- mergedStmts ]
        ++
        [ (n, c) | SLetrec{letrecName=n, letrecContract=c} <- mergedStmts ]
        -- LT-INV (v0.11)
        ++
        [ (n, c) | SDef{defName=n, defContract=c} <- mergedStmts ]
        ++
        [ (n, c) | SDefShell{defShellName=n, defShellContract=c} <- mergedStmts ]
        -- v0.12.1
        ++
        [ (n, c) | SDefInvariant{defInvariantName=n, defInvariantContract=c} <- mergedStmts ]
      -- SCheck blocks stay with the owning module (assembleTestStatements
      -- comment line 124-126); property descriptions are local-only.
      -- PBT-QUAL-1: read the properties from the merged list, where
      -- 'assembleTestStatements' has stripped @M.f@ to @f@, so a qualified
      -- subject resolves against the forwarded definitions. Only local SCheck
      -- and interface blocks are in it; imports forward definitions only.
      propsByDesc = Map.fromList $
        [ (propDescription p, p)
        | SCheck p <- mergedStmts
        ] ++
        [ (ifName <> "_law_" <> T.pack (show idx), p)
        | SDefInterface ifName _ laws <- mergedStmts
        , (idx, p) <- zip [(1::Int)..] laws
        ]
      -- F-GATE-8: Functions whose body is a delegation hole (HDelegate or
      -- HDelegateAsync) are excluded from DLTested write-back. The static
      -- evaluator can only observe the delegateOnFailure fallback — not the
      -- real delegated implementation — so any PBTPassed result on such a
      -- call tests the fallback path only and carries no information about
      -- whether the actual postcondition holds.
      -- F-EL5-3: Extended to SDef (strict-core) for the same reason — a
      -- delegation hole inside def makes the return value opaque regardless
      -- of grammar form.
      delegateBodies = Set.fromList $
        [ n | SDefShell n _ _ _ (EHole (HDelegate _)) _ _        <- mergedStmts ]
        ++ [ n | SDefShell n _ _ _ (EHole (HDelegateAsync _)) _ _ <- mergedStmts ]
        ++ [ n | SDef      n _ _ _ (EHole (HDelegate _))        <- mergedStmts ]
        ++ [ n | SDef      n _ _ _ (EHole (HDelegateAsync _)) <- mergedStmts ]
      processed = map (processRun renameSubject subjectKeyOf contractByName qualMap propsByDesc delegateBodies) (pbtResults result)
      (mapsList, diagsList) = unzip processed
      mergedMap = foldl' (Map.unionWith mergePbtWriteback) Map.empty mapsList
  in (mergedMap, concat diagsList)

-- | Process a single PBTRun: lift on PBTPassed.
--
-- OBLIG-PBT-4: when the property carries an explicit ':subject f' or
-- ':subjects [f₁ … fₖ]' annotation ('propSubjects' non-empty), the
-- head-position scan is bypassed entirely and each declared subject with a
-- post-condition receives its own 'DLTested n' record, all sharing the same
-- 'pbt_witnesses' hash (per proposal §11.1 inference rule, 2026-05-14). On
-- absence of the annotation, the v0.10.5 singleton-head-position semantics
-- continue to apply unchanged.
processRun :: (Text -> Name -> Either Text Name)  -- ^ GENERICS-1: subject → record name
           -> (Name -> Maybe Text)  -- ^ TRUST-REPORT-GATE-1: sidecar key → live evidence key
           -> Map Name Contract
           -> Map Name Name      -- ^ bare → qualified sidecar key
           -> Map Name LLMLL.Syntax.Property
           -> Set Name           -- ^ F-GATE-8: names with hole-delegate bodies
           -> PBTRun
           -> (Map Name ContractStatus, [Text])
processRun renameSubject subjectKeyOf contractByName qualMap propsByDesc delegateBodies run =
  case pbtStatus run of
    PBTPassed ->
      case Map.lookup (pbtDescription run) propsByDesc of
        Nothing -> (Map.empty, [])  -- no matching property body; cannot lift
        Just prop ->
          let body = propBody prop
              subjects = propSubjects prop
              n      = pbtSamplesRun run
              desc   = pbtDescription run
              h      = canonicalPropBodyHash body
              mkEntry f =
                let key = Map.findWithDefault f f qualMap
                    -- TRUST-REPORT-GATE-1: each subject's record carries a
                    -- witness stamped with THAT subject's evidence key.
                    w   = PbtWitness h desc (subjectKeyOf key)
                    er  = EvidenceRecord (DLTested n) False Nothing [w] False Nothing Nothing False Nothing False []
                    cs  = ContractStatus { csPre = Nothing, csPost = Just er, csAssumptions = [] }
                in (key, cs)
              -- GENERICS-1: the record lands on the name the rename gives
              -- (a generic subject's copy), or nowhere, with a diagnostic.
              liftOne f = case renameSubject desc f of
                Left d   -> (Map.empty, [d])
                Right f' -> let (k, cs) = mkEntry f' in (Map.singleton k cs, [])
              -- F-GATE-8: Guard a candidate subject against delegation holes.
              -- The static evaluator observes only delegateOnFailure, not the
              -- real implementation, so PBTPassed carries no evidence about the
              -- actual postcondition. Post-clause trust stays at DLAsserted.
              guardDelegate f kLift =
                if Set.member f delegateBodies
                  then let d = "property \"" <> desc
                             <> "\" subject \"" <> f
                             <> "\" has a hole-delegate body — the static evaluator"
                             <> " observes only the fallback path; post-clause trust"
                             <> " not lifted (stays asserted)"
                       in (Map.empty, [d])
                  else kLift
          in if not (null subjects)
               then
                 -- OBLIG-PBT-4 path: explicit annotation. For each declared
                 -- subject: (a) absent from contractByName → silent skip; the
                 -- type-checker is the source of truth for resolution and
                 -- already rejects unbound names. (b) present but post=Nothing
                 -- → S3 informational diagnostic. (c) present with post → lift.
                 let go f (accMap, accDiags) =
                       case Map.lookup f contractByName of
                         Just c | contractPost c /= Nothing ->
                           let (blockMap, blockDiags) = guardDelegate f (liftOne f)
                           in (Map.union blockMap accMap, blockDiags ++ accDiags)
                         Just _ ->
                           let d = "property \"" <> desc
                                 <> "\" declares subject \"" <> f
                                 <> "\" which has no postcondition; no slot to lift"
                           in (accMap, d : accDiags)
                         Nothing -> (accMap, accDiags)
                     (m, ds) = foldr go (Map.empty, []) subjects
                 in (m, reverse ds)
               else
                 -- v0.10.5 path: singleton-head-position scan, unchanged.
                 let contractedNames = Map.keysSet (Map.filter (\c -> contractPost c /= Nothing) contractByName)
                     mentioned       = Set.fromList (collectHeadOps body)
                     hits            = Set.toList (Set.intersection mentioned contractedNames)
                 in case hits of
                      [] -> (Map.empty, [])
                      [f] -> guardDelegate f (liftOne f)
                      fs ->
                        let diag = "property \"" <> desc
                                 <> "\" covers multiple contracted callees ("
                                 <> T.intercalate ", " fs
                                 <> "); no trust evidence recorded — split the property or add an explicit ':subject f' / ':subjects [f₁ … fₖ]' annotation"
                        in (Map.empty, [diag])
    PBTFailed -> (Map.empty, ["property \"" <> pbtDescription run <> "\" failed; no trust evidence recorded"])
    PBTSkipped -> (Map.empty, [])
    PBTError _ -> (Map.empty, [])

-- | Within-channel join across PBTPassed properties on the same subject
-- (proposal §6). @max@ on 'DLTested' sample counts; union of
-- 'erPbtWitnesses' deduplicated by 'pwHash'. Falls through to a
-- 'mergeCS'-like lattice rule on asymmetric / non-tested inputs (defensive;
-- @pbtTrustWriteback@ only produces 'DLTested' clauses).
mergePbtWriteback :: ContractStatus -> ContractStatus -> ContractStatus
mergePbtWriteback a b = ContractStatus
  { csPre  = mergePbtER (csPre a) (csPre b)
  , csPost = mergePbtER (csPost a) (csPost b)
  , csAssumptions = case csAssumptions a of [] -> csAssumptions b; xs -> xs
  }
  where
    mergePbtER Nothing y = y
    mergePbtER x Nothing = x
    mergePbtER (Just x) (Just y) = Just (joinER x y)

    joinER x y =
      let lvl = case (erDisplayLevel x, erDisplayLevel y) of
                  (DLTested n1, DLTested n2) -> DLTested (max n1 n2)
                  (lx, ly) | evidenceCovers lx ly -> lx
                           | otherwise            -> ly
          ws  = dedupWitnesses (erPbtWitnesses x ++ erPbtWitnesses y)
      in EvidenceRecord
           { erDisplayLevel    = lvl
           , erBodyFaithful    = erBodyFaithful x || erBodyFaithful y
           , erSource          = case erSource x of { Just s -> Just s; Nothing -> erSource y }
           , erPbtWitnesses    = ws
           -- INT-1: join propagates taint (either side tainted ⇒ join tainted).
           -- DLTested evidence never sets the flag in v0.10.8, so the OR is
           -- effectively dormant on the PBT joiner; written explicitly so a
           -- future verifier-side taint join inherits the right semantics.
           , erOverflowTainted     = erOverflowTainted x || erOverflowTainted y
           -- LT-PPR (v0.11): predicate fields not carried through PBT join;
           -- PBT evidence is never predicate-carrying (asserted origin only).
           , erPredicateForm       = Nothing
           , erPredicateText       = Nothing
           , erRuntimeCheckEmitted = False
           -- ADMIT-VERIFIED: PBT join never produces body-faithful verified
           -- evidence; the hash is verifier-stamped only, so drop it here.
           , erVerifiedHash        = Nothing
           -- REC-DESCENT: PBT join never establishes termination.
           , erTerminationVerified = False
           -- SRC-CONJ-1: prefer the side that carries per-conjunct provenance,
           -- mirroring the erSource preference above.
           , erSources             = case erSources x of { [] -> erSources y; xs -> xs }
           }

    dedupWitnesses ws =
      let go _    []     = []
          go seen (w:rest)
            | Set.member (pwHash w) seen = go seen rest
            | otherwise = w : go (Set.insert (pwHash w) seen) rest
      in go Set.empty ws

-- | Build a map @bare name → qualified sidecar key@ for names that came from
-- an @(open path)@ import. Local names are excluded so locally-shadowed
-- imports use the bare key, matching 'assembleTestStatements' right-bias
-- semantics. Qualified key is @T.intercalate \".\" path <> \".\" <> name@,
-- consistent with 'TrustReport.collectAllContractStatus'.
buildQualMap :: [Statement] -> ModuleCache -> Set Name -> Map Name Name
buildQualMap localStmts cache localNames =
  Map.fromList
    [ (n, qual)
    -- PBT-QUAL-1: a direct (import M) reaches M's exported names as M.n, so
    -- it qualifies the sidecar key the same way a full open does.
    | (path, mNames) <- [ (openPath o, openNames o) | o@SOpen{} <- localStmts ]
                        ++ [ (T.splitOn "." (importPath imp), Nothing) | SImport imp <- localStmts ]
    -- A name the file does not reach qualified gets no writeback subject from
    -- this map entry, because headContractedSubject finds subjects only among
    -- the definitions 'assembleTestStatements' forwarded.
    , Just menv <- [Map.lookup path cache]
    , s <- meStatements menv
    , Just n <- [extractContractedName s]
    , Map.member n (meExports menv)
    , maybe True (n `elem`) mNames
    , not (Set.member n localNames)
    , let qual = T.intercalate "." path <> "." <> n
    ]
  where
    extractContractedName (SDefLogic{defLogicName=n, defLogicContract=c})
      | contractPost c /= Nothing = Just n
    extractContractedName (SLetrec{letrecName=n, letrecContract=c})
      | contractPost c /= Nothing = Just n
    -- LT-INV (v0.11)
    extractContractedName (SDef{defName=n, defContract=c})
      | contractPost c /= Nothing = Just n
    extractContractedName (SDefShell{defShellName=n, defShellContract=c})
      | contractPost c /= Nothing = Just n
    extractContractedName _ = Nothing
