{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE PatternSynonyms #-}
-- |
-- Module      : ModuleSpec
-- Description : Module system tests (M-01 through M-07)
--
-- Tests for the LLMLL module system covering:
--   M-01: import + open + bare call succeeds strict typecheck
--   M-02: import without open fails strict typecheck
--   M-03: export filtering at typecheck (unexported names not injected by open)
--   M-04: selective open (open with name list)
--   M-05: open collision (duplicate bare names) is an R1 error (XMOD-SCOPE)
--   M-06: cycle detection with correct visit-order path
--   M-07: checkInterfaceMismatch unit test
module ModuleSpec (moduleSpec) where

import Test.Hspec
import qualified Data.Map.Strict as Map
import qualified Data.Text as T

import LLMLL.Syntax
import TestPrim (pattern TOp)                                  -- NAME-RESOLVE-1 A1 (P7)
import LLMLL.Parser (parseTopLevel)
import LLMLL.TypeCheck
  ( typeCheckStrictWithCache, emptyEnv
  , runSketch, seedCacheEnv, builtinEnv, SketchResult(..), SketchHole(..)
  , ScopeBinding(..), ScopeSource(..)
  -- RET-RESOLVE cross-module residue tests (RRX-1..3)
  , resolveRetTypes, typeCheckWithCacheRet, isBareWildcard
  )
import LLMLL.TypeAdmissibility (builtinAliases)
import LLMLL.InvariantRegistry (defaultPatterns)
import LLMLL.Diagnostic (reportSuccess, reportDiagnostics, diagKind, diagMessage, diagSeverity, Severity(..))
import LLMLL.Module (loadModule, buildModuleEnv, mergeModuleEnvs, checkInterfaceMismatch, isBuiltinImport, topoSortedEnvs)
import LLMLL.LoadClosure (loadImportClosure)  -- XMOD-POST-RT-1
import LLMLL.Contracts (ContractsMode(..), instrumentClosure)  -- XMOD-POST-RT-1
-- XMOD-SCOPE: build-closure name scope
import LLMLL.BuildScope (closureOf, resolveQualifiedTypes, stripModuleQualifiers, sourceBinder, closureDecls, Decl(..), Namespace(..))
import LLMLL.CodegenHs (generateHaskellMulti, cgHsSource)
import LLMLL.TypeCheck (typeCheckWithCache)
import LLMLL.Diagnostic (Diagnostic, DiagnosticReport, importNeedsFile)
import qualified Data.Text.IO as TIO
import Control.Monad (foldM)
import LLMLL.PBT
  ( runPropertyTests, assembleTestStatements
  , PBTResult(..), PBTRun(..), PBTStatus(..)
  , pbtTrustWriteback
  , canonicalDefEvidenceHash
  )
import LLMLL.TrustReport (buildTrustReport, TrustReport(..), TrustEntry(..), TrustDependency(..), injectOpenedAliases, markDescentDischarged)
import LLMLL.EvidenceKey (evidenceKey, moduleKeyEnv)  -- HASH-PRE-ASYM
import LLMLL.ProgramGraph (qualifiedCallGraph, undischargedCycleMembers, cachedDischargedFns, withImportDischarge, importUnprovedFns, importProvedFns, callerClosure)
import LLMLL.CallGraph (resolveIn)
import qualified Data.Set as Set
import LLMLL.FixpointEmit (emitFixpointWith, emitFixpointWithCache, EmitOptions(..), EmitResult(..), buildContractEnv, cacheAwareAliasMap, cacheAwareContractEnv, FallbackCause(..), renderFallbackCause, arrayTheorySyms, qualCtorMap, resolveQualCtors)
import LLMLL.FixpointIR (fqFreeSymbols, fqCtorSymCollisions, CtorSymSource(..), CtorSymRole(..), FQFile(..), emptyFQFile, FQConstraint(..), FQBind(..), FQReft(..), FQPred(..), FQBinOp(..), FQSort(..), FQConstant(..), FQDataDecl(..))
import LLMLL.ObligationAssembly (assembleConsumedGuarantees, recursiveNames, importedContractedFns)
import Data.Aeson (Value(..))
import qualified Data.Aeson.KeyMap as KM
import LLMLL.VerifiedCache (verifiedPath, saveVerified)
import Control.Exception (finally)
import Control.Monad (when)
import Data.List (find)
import System.Directory (removeFile, doesFileExist)

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- | Build a simple ModuleEnv from a module path and statements, with no
-- imported modules (empty base env).
-- FQ-RESULT-SORT-1: empty tau_ret map. Every fixture built through this helper
-- declares its returns explicitly, so tau_ret falls back to the annotation and
-- these envs are unchanged by the result-sort fix.
mkEnv :: ModulePath -> [Statement] -> ModuleEnv
mkEnv path stmts = buildModuleEnv path stmts Map.empty emptyEnv

-- | A simple def-logic that returns its parameter.
defLogic :: T.Text -> [(T.Text, Type)] -> Maybe Type -> Expr -> Statement
defLogic name params mRet body =
  SDefLogic name params mRet (Contract Nothing Nothing Nothing Nothing Nothing [] []) body

-- | Module A: defines f and g, no export restriction.
modA_stmts :: [Statement]
modA_stmts =
  [ defLogic "f" [("x", TInt)] (Just TInt) (TOp "+" [EVar "x", ELit (LitInt 1)])
  , defLogic "g" [("x", TInt)] (Just TInt) (TOp "+" [EVar "x", ELit (LitInt 2)])
  ]

modA_env :: ModuleEnv
modA_env = mkEnv ["modA"] modA_stmts

-- | Module A_export: defines f and g, exports only f.
modA_export_stmts :: [Statement]
modA_export_stmts =
  [ SExport ["f"]
  , defLogic "f" [("x", TInt)] (Just TInt) (TOp "+" [EVar "x", ELit (LitInt 1)])
  , defLogic "g" [("x", TInt)] (Just TInt) (TOp "+" [EVar "x", ELit (LitInt 2)])
  ]

modA_export_env :: ModuleEnv
modA_export_env = mkEnv ["modA_export"] modA_export_stmts

-- | A second module that also exports f (for collision testing).
modE_stmts :: [Statement]
modE_stmts =
  [ defLogic "f" [("y", TInt)] (Just TInt) (TOp "*" [EVar "y", ELit (LitInt 2)])
  ]

modE_env :: ModuleEnv
modE_env = mkEnv ["modE"] modE_stmts

-- | Build a ModuleCache from a list of ModuleEnvs.
mkCache :: [ModuleEnv] -> ModuleCache
mkCache envs = Map.fromList [(mePath e, e) | e <- envs]

-- ---------------------------------------------------------------------------
-- XMOD-SCOPE helpers (docs/design/xmod-scope-implementation-plan.md)
-- ---------------------------------------------------------------------------

xsRoot :: FilePath
xsRoot = "test/fixtures/xmod-scope"

xsParse :: String -> IO [Statement]
xsParse name = do
  src <- TIO.readFile (xsRoot ++ "/" ++ name ++ ".llmll")
  case parseTopLevel GrammarCoreInversion (name ++ ".llmll") src of
    Left err -> error (show err)
    Right ss -> pure ss

-- | The construction 'Main.loadStatementsMulti' performs: load each import
-- through 'loadModule', then apply the R2 rewrite to the entry statements.
xsLoad :: String -> IO (Either [Diagnostic] ([Statement], ModuleCache))
xsLoad name = do
  stmts <- xsParse name
  let paths = [ T.splitOn "." (importPath i) | SImport i <- stmts ]
      step (Left e) _ = pure (Left e)
      step (Right c) p
        | isBuiltinImport p = pure (Right c)
        | otherwise = do
            r <- loadModule GrammarCoreInversion False xsRoot [] c [] p
            pure (fmap (\(c', _, _) -> c') r)
  r <- foldM step (Right Map.empty) paths
  pure (fmap (\c -> (resolveQualifiedTypes stmts (closureOf stmts c), c)) r)

-- | `check` (plain) or `check --strict` / `build` (strict) on a fixture entry.
xsCheck :: Bool -> String -> IO DiagnosticReport
xsCheck strict name = do
  r <- xsLoad name
  case r of
    Left ds -> error ("load failed: " ++ show (map diagMessage ds))
    Right (ss, c) -> pure $
      if strict then typeCheckStrictWithCache GrammarCoreInversion c emptyEnv ss
                else typeCheckWithCache GrammarCoreInversion c emptyEnv ss

xsErrs, xsWarns :: DiagnosticReport -> [Diagnostic]
xsErrs  r = [ d | d <- reportDiagnostics r, diagSeverity d == SevError ]
xsWarns r = [ d | d <- reportDiagnostics r, diagSeverity d == SevWarning ]

xsKind :: T.Text -> DiagnosticReport -> [T.Text]
xsKind k r = [ diagMessage d | d <- xsErrs r, diagKind d == Just k ]

-- ---------------------------------------------------------------------------
-- Test suite
-- ---------------------------------------------------------------------------

moduleSpec :: Spec
moduleSpec = describe "Module System" $ do

  -- -----------------------------------------------------------------------
  -- M-01: import + open + bare call succeeds strict typecheck
  -- -----------------------------------------------------------------------
  describe "M-01: import + open + bare call" $ do
    it "succeeds under strict typecheck when open is present" $ do
      -- Entry module: (import modA) (open modA) (def-logic h [x: int] (f x))
      let entryStmts =
            [ SImport (Import "modA" Nothing Nothing)
            , SOpen ["modA"] Nothing   -- open all exports
            , defLogic "h" [("x", TInt)] (Just TInt) (EApp "f" [EVar "x"])
            ]
          cache = mkCache [modA_env]
          report = typeCheckStrictWithCache GrammarCoreInversion cache emptyEnv entryStmts
      reportSuccess report `shouldBe` True

  -- -----------------------------------------------------------------------
  -- M-02: import without open fails strict typecheck
  -- -----------------------------------------------------------------------
  describe "M-02: import without open fails strict" $ do
    it "bare call to imported function fails without open" $ do
      -- Entry module: (import modA) (def-logic h [x: int] (f x))
      -- No (open modA) — bare "f" is not in scope
      let entryStmts =
            [ SImport (Import "modA" Nothing Nothing)
            , defLogic "h" [("x", TInt)] (Just TInt) (EApp "f" [EVar "x"])
            ]
          cache = mkCache [modA_env]
          report = typeCheckStrictWithCache GrammarCoreInversion cache emptyEnv entryStmts
      reportSuccess report `shouldBe` False
      -- Should have at least one error referencing unbound "f"
      let errs = filter ((== SevError) . diagSeverity) (reportDiagnostics report)
      length errs `shouldSatisfy` (>= 1)

  -- -----------------------------------------------------------------------
  -- M-03: export filtering at typecheck
  -- -----------------------------------------------------------------------
  describe "M-03: export filtering at typecheck" $ do
    it "g is not in meExports when module exports only f" $ do
      Map.member "f" (meExports modA_export_env) `shouldBe` True
      Map.member "g" (meExports modA_export_env) `shouldBe` False

    it "open with unexported name g fails — SOpen finds no qualified modA_export.g" $ do
      -- Entry: (import modA_export) (open modA_export (g)) (def-logic h [x: int] (g x))
      -- Since g is not in meExports, SOpen finds no qualified "modA_export.g"
      -- in the env, so no bare "g" is injected. The bare call to g fails.
      let entryStmts =
            [ SImport (Import "modA_export" Nothing Nothing)
            , SOpen ["modA_export"] (Just ["g"])  -- selective: only g
            , defLogic "h" [("x", TInt)] (Just TInt) (EApp "g" [EVar "x"])
            ]
          cache = mkCache [modA_export_env]
          report = typeCheckStrictWithCache GrammarCoreInversion cache emptyEnv entryStmts
      reportSuccess report `shouldBe` False

  -- -----------------------------------------------------------------------
  -- M-04: selective open
  -- -----------------------------------------------------------------------
  describe "M-04: selective open" $ do
    it "(open modA (f)) makes f available but not g" $ do
      -- Entry: (import modA) (open modA (f)) (def-logic h [x: int] (f x))
      let entryStmts_ok =
            [ SImport (Import "modA" Nothing Nothing)
            , SOpen ["modA"] (Just ["f"])  -- selective: only f
            , defLogic "h" [("x", TInt)] (Just TInt) (EApp "f" [EVar "x"])
            ]
          cache = mkCache [modA_env]
          report_ok = typeCheckStrictWithCache GrammarCoreInversion cache emptyEnv entryStmts_ok
      reportSuccess report_ok `shouldBe` True

    it "(open modA (f)) leaves g unresolvable under strict typecheck" $ do
      let entryStmts_fail =
            [ SImport (Import "modA" Nothing Nothing)
            , SOpen ["modA"] (Just ["f"])
            , defLogic "h" [("x", TInt)] (Just TInt) (EApp "g" [EVar "x"])
            ]
          cache = mkCache [modA_env]
          report_fail = typeCheckStrictWithCache GrammarCoreInversion cache emptyEnv entryStmts_fail
      reportSuccess report_fail `shouldBe` False

  -- -----------------------------------------------------------------------
  -- M-05: open collision (an R1 error since XMOD-SCOPE)
  -- -----------------------------------------------------------------------
  describe "M-05: open collision error" $ do
    -- XMOD-SCOPE: was an open-shadow-warning; R1 makes it a duplicate-definition error (docs/design/xmod-scope-implementation-plan.md, Changed expectations).
    it "two imports declaring 'f' are an R1 duplicate-definition error naming both modules" $ do
      -- Both modA and modE declare "f". One build closure, one scope.
      let entryStmts =
            [ SImport (Import "modA" Nothing Nothing)
            , SImport (Import "modE" Nothing Nothing)
            , SOpen ["modA"] Nothing
            , SOpen ["modE"] Nothing
            , defLogic "h" [("x", TInt)] (Just TInt) (EApp "f" [EVar "x"])
            ]
          cache = mkCache [modA_env, modE_env]
          report = typeCheckStrictWithCache GrammarCoreInversion cache emptyEnv entryStmts
          dupErrs = filter
            (\d -> diagSeverity d == SevError
                && diagKind d == Just "duplicate-definition"
                && T.isInfixOf "'f'" (diagMessage d)
                && T.isInfixOf "modA" (diagMessage d)
                && T.isInfixOf "modE" (diagMessage d))
            (reportDiagnostics report)
      reportSuccess report `shouldBe` False
      length dupErrs `shouldBe` 1
      any (T.isInfixOf "open-shadow-warning" . diagMessage) (reportDiagnostics report) `shouldBe` False

  -- -----------------------------------------------------------------------
  -- M-06: cycle detection with correct visit-order path
  -- -----------------------------------------------------------------------
  describe "M-06: cycle detection" $ do
    it "circular import returns diagnostic with kind circular-import" $ do
      -- Use loadModule with actual fixture files.
      let srcRoot = "test/fixtures/modules"
      result <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["modC_cycle"]
      case result of
        Left diags -> do
          length diags `shouldSatisfy` (>= 1)
          let cycleDiag = head diags
          diagKind cycleDiag `shouldBe` Just "circular-import"
          -- The message should contain the cycle in visit order.
          -- modC_cycle imports modD_cycle, modD_cycle imports modC_cycle.
          -- So cycle should be: modC_cycle → modD_cycle → modC_cycle
          -- (sliced to just the cycle participants).
          let msg = diagMessage cycleDiag
          msg `shouldSatisfy` T.isInfixOf "modC_cycle"
          msg `shouldSatisfy` T.isInfixOf "modD_cycle"
          -- Verify the cycle appears in visit order (modD_cycle before the
          -- second modC_cycle occurrence)
          msg `shouldSatisfy` T.isInfixOf "modD_cycle \x2192 modC_cycle"
        Right _ ->
          expectationFailure "Expected circular-import error, got success"

  -- -----------------------------------------------------------------------
  -- M-07: checkInterfaceMismatch unit test
  -- -----------------------------------------------------------------------
  describe "M-07: checkInterfaceMismatch" $ do
    it "returns diagnostic for method with wrong type" $ do
      -- Module A exports f :: int -> int.
      -- The importer expects f :: int -> string.
      let expected = [("f", TFn [TInt] TString)]
          diags = checkInterfaceMismatch ["importer"] "TestIface" expected modA_env
      length diags `shouldBe` 1
      diagKind (head diags) `shouldBe` Just "interface-mismatch"
      diagMessage (head diags) `shouldSatisfy` T.isInfixOf "f"

    it "returns no diagnostic when types match" $ do
      let expected = [("f", TFn [TInt] TInt)]
          diags = checkInterfaceMismatch ["importer"] "TestIface" expected modA_env
      diags `shouldBe` []

    it "returns diagnostic for missing method" $ do
      let expected = [("nonexistent", TFn [TInt] TInt)]
          diags = checkInterfaceMismatch ["importer"] "TestIface" expected modA_env
      length diags `shouldBe` 1
      diagMessage (head diags) `shouldSatisfy` T.isInfixOf "not exported"

  -- -----------------------------------------------------------------------
  -- M-08: PBT cross-module FuncEnv via (open ...) — F-018 / MOD-PBT-1
  -- -----------------------------------------------------------------------
  describe "M-08: PBT cross-module FuncEnv via (open ...)" $ do
    let plusOneStmt =
          defLogic "plus-one" [("n", TInt)] (Just TInt)
            (TOp "+" [EVar "n", ELit (LitInt 1)])
        timesTwoStmt =
          defLogic "times-two" [("n", TInt)] (Just TInt)
            (TOp "*" [EVar "n", ELit (LitInt 2)])
        checkProp desc body = SCheck (Property desc [] body [])

    it "M-08.1: (open imported) makes imported def-logic resolve in FuncEnv" $ do
      -- Imported: (def-logic plus-one [n: int] (+ n 1))
      -- Local:    (import imported) (open imported) (check (= (plus-one 1) 2))
      let importedEnv = mkEnv ["imported"] [plusOneStmt]
          localStmts =
            [ SImport (Import "imported" Nothing Nothing)
            , SOpen ["imported"] Nothing
            , checkProp "plus-one-of-1-is-2"
                (TOp "=" [EApp "plus-one" [ELit (LitInt 1)], ELit (LitInt 2)])
            ]
          cache  = mkCache [importedEnv]
          merged = assembleTestStatements localStmts cache
      result <- runPropertyTests merged
      case pbtResults result of
        [run] -> pbtStatus run `shouldBe` PBTPassed
        rs    -> expectationFailure $ "expected one run, got " ++ show (length rs)

    it "M-08.2: selective (open imported (plus-one)) forwards plus-one but not times-two" $ do
      let importedEnv = mkEnv ["imported"] [plusOneStmt, timesTwoStmt]
          localStmts =
            [ SImport (Import "imported" Nothing Nothing)
            , SOpen ["imported"] (Just ["plus-one"])
            , checkProp "plus-one-passes"
                (TOp "=" [EApp "plus-one" [ELit (LitInt 1)], ELit (LitInt 2)])
            , checkProp "times-two-not-resolved"
                (TOp "=" [EApp "times-two" [ELit (LitInt 3)], ELit (LitInt 6)])
            ]
          cache  = mkCache [importedEnv]
          merged = assembleTestStatements localStmts cache
      result <- runPropertyTests merged
      let byName n = head [r | r <- pbtResults result, pbtDescription r == n]
      length (pbtResults result) `shouldBe` 2
      pbtStatus (byName "plus-one-passes")       `shouldBe` PBTPassed
      pbtStatus (byName "times-two-not-resolved") `shouldNotBe` PBTPassed

    it "M-08.3: non-exported def-logic is not forwarded even under full (open)" $ do
      -- Imported module exports only plus-one. times-two is defined but excluded.
      let importedStmts =
            [ SExport ["plus-one"]
            , plusOneStmt
            , timesTwoStmt
            ]
          importedEnv = mkEnv ["imported"] importedStmts
          localStmts =
            [ SImport (Import "imported" Nothing Nothing)
            , SOpen ["imported"] Nothing  -- "open all exports"
            , checkProp "plus-one-passes"
                (TOp "=" [EApp "plus-one" [ELit (LitInt 1)], ELit (LitInt 2)])
            , checkProp "times-two-not-exported"
                (TOp "=" [EApp "times-two" [ELit (LitInt 3)], ELit (LitInt 6)])
            ]
          cache  = mkCache [importedEnv]
          merged = assembleTestStatements localStmts cache
      result <- runPropertyTests merged
      let byName n = head [r | r <- pbtResults result, pbtDescription r == n]
      pbtStatus (byName "plus-one-passes")        `shouldBe` PBTPassed
      pbtStatus (byName "times-two-not-exported") `shouldNotBe` PBTPassed

    it "M-08.4: local def-logic shadows imported def-logic of the same name" $ do
      -- Imported f returns 1; local f returns 0. Local must win.
      let importedF = defLogic "f" [] (Just TInt) (ELit (LitInt 1))
          localF    = defLogic "f" [] (Just TInt) (ELit (LitInt 0))
          importedEnv = mkEnv ["imported"] [importedF]
          localStmts =
            [ SImport (Import "imported" Nothing Nothing)
            , SOpen ["imported"] Nothing
            , localF
            , checkProp "local-f-wins"
                (TOp "=" [EApp "f" [], ELit (LitInt 0)])
            ]
          cache  = mkCache [importedEnv]
          merged = assembleTestStatements localStmts cache
      result <- runPropertyTests merged
      case pbtResults result of
        [run] -> pbtStatus run `shouldBe` PBTPassed
        rs    -> expectationFailure $ "expected one run, got " ++ show (length rs)

    -- OBLIG-PBT-4 S8 (proposal §11.1, 2026-05-14): cross-module subjects.
    -- A ':subjects [localF importedG]' annotation must resolve through
    -- qualMap so the imported subject keys the writeback under its
    -- qualified path. The local subject stays bare-local.
    it "M-08.6: :subjects [local imported] writeback uses qualified key for imported" $ do
      let importedG = defLogic "g" [("x", TInt)] (Just TInt) (EVar "x")
          -- Add a postcondition so writeback has a slot to lift on g.
          importedGContracted =
            case importedG of
              SDefLogic n p r _c b ->
                SDefLogic n p r
                  (Contract Nothing Nothing
                     (Just (EApp ">=" [EVar "result", ELit (LitInt 0)])) Nothing Nothing [] [])
                  b
              other -> other
          localF =
            case defLogic "f" [("x", TInt)] (Just TInt) (EVar "x") of
              SDefLogic n p r _c b ->
                SDefLogic n p r
                  (Contract Nothing Nothing
                     (Just (EApp ">=" [EVar "result", ELit (LitInt 0)])) Nothing Nothing [] [])
                  b
              other -> other
          importedEnv = mkEnv ["imported"] [importedGContracted]
          localStmts =
            [ SImport (Import "imported" Nothing Nothing)
            , SOpen ["imported"] Nothing
            , localF
            , SCheck (Property "cross-mod" []
                        (TOp "and" [EApp "f" [ELit (LitInt 1)], EApp "g" [ELit (LitInt 2)]])
                        ["f", "g"])
            ]
          cache  = mkCache [importedEnv]
          result = PBTResult 1 1 0 0 [PBTRun "cross-mod" PBTPassed 100 Nothing Nothing]
          (m, _ds) = pbtTrustWriteback (const Nothing) localStmts cache result
      Map.size m `shouldBe` 2
      Map.member "f" m         `shouldBe` True   -- bare-local
      Map.member "imported.g" m `shouldBe` True  -- qualified import

    it "M-08.5: fixture-driven loadModule + PBT closes F-018 acceptance criterion" $ do
      -- Files: test/fixtures/pbt-cross-module/{imported,local}.llmll
      -- Local: (import imported) (open imported) (check (= (plus-one 1) 2))
      let srcRoot = "test/fixtures/pbt-cross-module"
      result <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["local"]
      case result of
        Left diags -> expectationFailure $
          "Failed to load fixture: " ++ show (length diags) ++ " diagnostics"
        Right (cache, _loadOrder, _path) -> do
          case Map.lookup ["local"] cache of
            Nothing -> expectationFailure "local module missing from cache"
            Just localEnv -> do
              let localStmts = meStatements localEnv
                  merged    = assembleTestStatements localStmts cache
              pbtResult <- runPropertyTests merged
              pbtPassed pbtResult  `shouldBe` 1
              pbtSkipped pbtResult `shouldBe` 0
              pbtFailed pbtResult  `shouldBe` 0

  -- -----------------------------------------------------------------------
  -- XMOD-SCOPE: a build's top-level names share one scope (R1 to R4).
  -- docs/design/xmod-name-scope-proposal.md Rev 1 (cases t1 to t19, E1 to
  -- E13) and docs/design/xmod-scope-implementation-plan.md (Test plan).
  -- Files: test/fixtures/xmod-scope/
  -- -----------------------------------------------------------------------
  describe "XMOD-SCOPE" $ do
    describe "R1: one declaration per top-level name in a build closure" $ do
      it "E1 (t13, positive witness): two imports declaring Phase, nothing opened or used, is one duplicate-definition error naming modp1 and modp2" $ do
        r <- xsCheck False "t13"
        xsKind "duplicate-definition" r `shouldBe`
          [ "duplicate top-level definition 'Phase': type declared in modp1 and in modp2; a build's top-level names share one scope (LLMLL.md \167\&1, \167\&8.5)" ]
      it "E2 (t1, full open): an error in plain check and in strict" $ do
        rp <- xsCheck False "t1"
        rs <- xsCheck True "t1"
        map (any (T.isInfixOf "'Phase'") . xsKind "duplicate-definition") [rp, rs] `shouldBe` [True, True]
      it "E2 (t10, selective open, no Phase in the bare scope): an error in plain check and in strict" $ do
        rp <- xsCheck False "t10"
        rs <- xsCheck True "t10"
        map (any (T.isInfixOf "'Phase'") . xsKind "duplicate-definition") [rp, rs] `shouldBe` [True, True]
      it "E3 (t12): a local h and a library's unexported h is an error" $ do
        r <- xsCheck False "t12"
        xsKind "duplicate-definition" r `shouldSatisfy`
          any (T.isInfixOf "'h': function declared in this module and in priv;")
      it "E4 (t11): the collision reached through wrap is an error whose text names wrap" $ do
        r <- xsCheck False "t11"
        xsKind "duplicate-definition" r `shouldBe`
          [ "duplicate top-level definition 'f': function declared in this module and in fa (fa reached through wrap); a build's top-level names share one scope (LLMLL.md \167\&1, \167\&8.5)" ]
      it "E5 (t18): the same module imported and opened twice gives no diagnostic at all" $ do
        r <- xsCheck False "t18"
        reportDiagnostics r `shouldBe` []
      it "E6 (t4): constructor Ran under A and B in two modules is a value-namespace error" $ do
        r <- xsCheck False "t4"
        xsKind "duplicate-definition" r `shouldSatisfy`
          any (T.isInfixOf "'Ran': constructor declared in ca and in cb;")
      it "E7: type Box and constructor Box from one module give no diagnostic" $ do
        r <- xsCheck False "e7"
        reportDiagnostics r `shouldBe` []
      it "t2: two opened modules declaring f is an error" $ do
        r <- xsCheck False "t2"
        xsKind "duplicate-definition" r `shouldSatisfy` any (T.isInfixOf "'f': function declared in fa and in fb;")
      it "t3: an opened module and this module declaring f is an error" $ do
        r <- xsCheck False "t3"
        xsKind "duplicate-definition" r `shouldSatisfy` any (T.isInfixOf "'f': function declared in this module and in fa;")
      it "a dependency whose own closure collides fails its own load, with the error attributed to it" $ do
        rd <- loadModule GrammarCoreInversion False xsRoot [] Map.empty [] ["dep"]
        case rd of
          Right _ -> expectationFailure "dep loaded; expected its R1 error"
          Left ds -> map diagMessage ds `shouldSatisfy`
            any (\m -> "'f': function declared in fa and in fb;" `T.isInfixOf` m
                       && not ("reached through" `T.isInfixOf` m))
        ru <- xsLoad "usedep"
        either (const True) (const False) ru `shouldBe` True
      it "two siblings that do not import each other each load alone; only the entry that joins them fails" $ do
        ra <- loadModule GrammarCoreInversion False xsRoot [] Map.empty [] ["fa"]
        rb <- loadModule GrammarCoreInversion False xsRoot [] Map.empty [] ["fb"]
        map (either (const False) (const True)) [ra, rb] `shouldBe` [True, True]
        r <- xsCheck False "siblings"
        xsKind "duplicate-definition" r `shouldSatisfy` any (T.isInfixOf "'f': function declared in fa and in fb;")
    describe "XMOD-CTOR-TYPE-NAME-1: an imported constructor named like its type is a value" $ do
      it "CTN-1: (Box n), (box.Box n) and a match on (Box n) check with no diagnostic" $ do
        r <- xsCheck False "e7b"
        reportDiagnostics r `shouldBe` []
      it "CTN-2: the same module has no error in strict mode" $ do
        r <- xsCheck True "e7b"
        map diagMessage (xsErrs r) `shouldBe` []
      it "CTN-3: meExports holds the constructor's type at the shared key; the type stays exported" $ do
        rl <- loadModule GrammarCoreInversion False xsRoot [] Map.empty [] ["box"]
        case rl of
          Left ds -> expectationFailure ("box failed to load: " ++ show (map diagMessage ds))
          Right (_, _, env) -> do
            Map.lookup "Box" (meExports env) `shouldBe` Just (TFn [TInt] (TCustom "Box"))
            [ dExported d | d <- Map.findWithDefault [] (NsType, "Box") (closureDecls (Map.singleton ["box"] env)) ]
              `shouldBe` [True]
    describe "XMOD-SIB-RESOLVE-1: a dependency reaches only what it imports" $ do
      let sibMsg = "sibdep uses 'sibf.f', and sibf is not imported there; add (import sibf) to sibdep"
      it "SIB-1: sibdep calling sibf.f without importing it is one error when sibf loads first" $ do
        r <- xsCheck False "sibmain"
        xsKind "name-not-in-scope" r `shouldBe` [sibMsg]
      it "SIB-1b: the same error when sibdep loads first" $ do
        r <- xsCheck False "sibmain2"
        xsKind "name-not-in-scope" r `shouldBe` [sibMsg]
      it "SIB-2: sibdep checked alone keeps its two warnings and no error (the limit)" $ do
        ss <- xsParse "sibdep"
        let r = typeCheckWithCache GrammarCoreInversion Map.empty emptyEnv ss
        map diagMessage (xsErrs r) `shouldBe` []
        map diagMessage (xsWarns r) `shouldSatisfy` any (T.isInfixOf "call to unknown function 'sibf.f'")
      it "SIB-3: a dependency no longer sees a type alias from a module it does not import" $ do
        r <- xsLoad "sibalmain"
        either (const True) (const False) r `shouldBe` True
      it "SIB-4: a dependency that imports sibf may call sibf.f, in either load order" $ do
        r1 <- xsCheck False "sibokmain"
        r2 <- xsCheck False "sibokmain2"
        map diagMessage (reportDiagnostics r1 ++ reportDiagnostics r2) `shouldBe` []
      it "SIB-5: a module naming itself, and a wasi call, are not reported" $ do
        r <- xsCheck False "selfqmain"
        xsKind "name-not-in-scope" r `shouldBe` []
    describe "R2: a type's identity is its declaring module plus its name" $ do
      it "E8 (t14): lib.Ctl against the opened constructor Ran is accepted (strict)" $ do
        r <- xsCheck True "t14"
        map diagMessage (xsErrs r) `shouldBe` []
      it "E8 (t15): a lib.Ctl parameter returned as Ctl is accepted (strict)" $ do
        r <- xsCheck True "t15"
        map diagMessage (xsErrs r) `shouldBe` []
      it "E9 (t8): int where Phase is expected is still rejected" $ do
        r <- xsCheck False "t8"
        map diagMessage (xsErrs r) `shouldSatisfy` any (T.isInfixOf "type mismatch in 'take-p2'")
      it "TYPE-SHADOW-1 type identity: a value of sum TA where sum TB is annotated is rejected" $ do
        r <- xsCheck False "ident"
        map diagMessage (xsErrs r) `shouldSatisfy` any (T.isInfixOf "type mismatch in 'take-tb'")
      it "an unknown qualified type lib.Ctlx is an error" $ do
        r <- xsCheck False "qtype_unknown"
        xsKind "name-not-in-scope" r `shouldBe` ["type 'lib.Ctlx' is not declared in lib"]
      it "a qualified type from a module in the closure that is not a direct import is an error with add (import lib)" $ do
        r <- xsCheck False "qtype_indirect"
        xsKind "name-not-in-scope" r `shouldBe`
          ["type 'lib.Ctl' is declared in lib, which is not imported here; add (import lib)"]
      it "after the load-time rewrite, a dependency's TCustom names agree with the alias-map keys" $ do
        rl <- loadModule GrammarCoreInversion False xsRoot [] Map.empty [] ["usesq"]
        case rl of
          Left ds -> expectationFailure ("usesq failed to load: " ++ show (map diagMessage ds))
          Right (cache, _, env) -> do
            Map.lookup "Holder" (meAliasMap env) `shouldBe` Just (TSumType [("Hold", Just (TCustom "Ctl"))])
            [ ps | SDef "k" ps _ _ _ <- meStatements env ] `shouldBe` [[("c", TCustom "Ctl")]]
            fmap (Map.member "Ctl" . meAliasMap) (Map.lookup ["lib"] cache) `shouldBe` Just True
    describe "R3: a qualified value resolves for a direct import" $ do
      it "t5 (E10): lib.Ran under the annotation lib.Ctl is accepted (strict)" $ do
        r <- xsCheck True "t5"
        map diagMessage (xsErrs r) `shouldBe` []
      it "t6 (E10): lib.f without open is accepted with no S4 warning" $ do
        r <- xsCheck False "t6"
        reportDiagnostics r `shouldBe` []
      it "an unexported priv.h is an error, and only that one" $ do
        r <- xsCheck False "qpriv"
        map diagMessage (reportDiagnostics r) `shouldBe` ["'h' is declared in priv and is not exported"]
        xsKind "name-not-in-scope" r `shouldBe` ["'h' is declared in priv and is not exported"]
      it "fa.f where fa is in the closure (through wrap) and is not imported here is an error" $ do
        r <- xsCheck False "qsib"
        xsKind "name-not-in-scope" r `shouldBe` ["fa is not imported here; add (import fa)"]
      it "wasi.http.get gets no new diagnostic (regression)" $ do
        r <- xsCheck False "wasiget"
        reportDiagnostics r `shouldBe` []
      it "stripModuleQualifiers: longest prefix, wasi untouched, PConstructor and a name in a lambda body rewritten" $ do
        let paths = Set.fromList [["lib"], ["lib", "sub"]]
            body  = EMatch (EVar "lib.Ran")
                      [ (PConstructor "lib.Ran" [], EApp "lib.sub.g" [EVar "x"])
                      , (PWildcard, EApp "wasi.io.stdout" [ELambda [("y", TInt)] (EApp "lib.f" [EVar "y"])]) ]
            stmt  = SDefShell "k" [("x", TInt)] Nothing (Contract Nothing Nothing Nothing Nothing Nothing [] []) body [] []
        stripModuleQualifiers paths [stmt] `shouldBe`
          [ SDefShell "k" [("x", TInt)] Nothing (Contract Nothing Nothing Nothing Nothing Nothing [] [])
              (EMatch (EVar "Ran")
                 [ (PConstructor "Ran" [], EApp "g" [EVar "x"])
                 , (PWildcard, EApp "wasi.io.stdout" [ELambda [("y", TInt)] (EApp "f" [EVar "y"])]) ])
              [] [] ]
      it "H4 stripModuleQualifiers: a binder that would capture M.x is renamed with its references; every other binder keeps its name" $ do
        let paths  = Set.fromList [["lib"]]
            noC    = Contract Nothing Nothing Nothing Nothing Nothing [] []
            sh ps c b ds = SDefShell "k" [ (p, TInt) | p <- ps ] Nothing c b ds []
            body ps b = case stripModuleQualifiers paths [sh ps noC b []] of
              [SDefShell _ ps' _ _ b' _ _] -> (map fst ps', b')
              other -> error (show other)
            lf x = EApp "lib.f" [x]
            f  x = EApp "f" [x]
            v    = EVar
        -- parameter; a bare reference follows the binder, the import does not
        body ["f", "x"] (EPair (lf (v "f")) (EApp "f" [v "x"]))
          `shouldBe` (["f'm", "x"], EPair (f (v "f'm")) (EApp "f'm" [v "x"]))
        -- a value use, and an operator argument
        body ["f"] (TOp "+" [v "lib.f", v "f"]) `shouldBe` (["f'm"], TOp "+" [v "f", v "f'm"])
        -- no capture in the scope: nothing is renamed
        body ["f", "g"] (EPair (v "f") (EApp "lib.h" [v "g"])) `shouldBe` (["f", "g"], EPair (v "f") (EApp "h" [v "g"]))
        -- the import is named outside the binder's scope only
        body ["x"] (EPair (lf (v "x")) (ELambda [("f", TInt)] (v "f")))
          `shouldBe` (["x"], EPair (f (v "x")) (ELambda [("f", TInt)] (v "f")))
        -- an inner binder that captures nothing hides the renamed outer one
        body ["f"] (EPair (lf (v "f")) (ELambda [("f", TInt)] (v "f")))
          `shouldBe` (["f'm"], EPair (f (v "f'm")) (ELambda [("f", TInt)] (v "f")))
        -- let: a binding sees the ones before it, not itself
        body ["x"] (ELet [(PVar "f", Nothing, lf (v "x")), (PVar "y", Nothing, v "f")] (lf (v "f")))
          `shouldBe` (["x"], ELet [(PVar "f'm", Nothing, f (v "x")), (PVar "y", Nothing, v "f'm")] (f (v "f'm")))
        -- match: the arm is the scope, the scrutinee is not
        body ["x"] (EMatch (lf (v "x")) [(PConstructor "lib.C" [PVar "f"], v "f"), (PVar "f", lf (v "f"))])
          `shouldBe` (["x"], EMatch (f (v "x")) [(PConstructor "C" [PVar "f"], v "f"), (PVar "f'm", f (v "f'm"))])
        -- do: a step sees the ones before it
        body ["x"] (EDo [DoStep (Just "f") (lf (v "x")) True, DoStep Nothing (lf (v "f")) False])
          `shouldBe` (["x"], EDo [DoStep (Just "f'm") (f (v "x")) True, DoStep Nothing (f (v "f'm")) False])
        -- holes are read and rewritten
        body ["f"] (EHole (HProofRequired "r" (Just (lf (v "f")))))
          `shouldBe` (["f'm"], EHole (HProofRequired "r" (Just (f (v "f'm")))))
        -- a name in use is never the fresh name
        body ["f"] (ELambda [("f'm", TInt)] (lf (EPair (v "f") (v "f'm"))))
          `shouldBe` (["f'm1"], ELambda [("f'm", TInt)] (f (EPair (v "f'm1") (v "f'm"))))
        map sourceBinder ["f'm", "f'm1", "f", "'m", "f'mx"] `shouldBe` ["f", "f", "f", "'m", "f'mx"]
        -- a capture in a clause or a measure alone renames the parameter in every position
        let cl e   = noC { contractPre = Just e, contractPreClauses = [ProvClause e Nothing] }
        stripModuleQualifiers paths [sh ["f"] (cl (lf (v "f"))) (v "f") [v "f"]]
          `shouldBe` [SDefShell "k" [("f'm", TInt)] Nothing (cl (f (v "f'm"))) (v "f'm") [v "f'm"] []]
        stripModuleQualifiers paths [sh ["f"] noC (v "f") [lf (v "f")]]
          `shouldBe` [SDefShell "k" [("f'm", TInt)] Nothing noC (v "f'm") [f (v "f'm")] []]
        -- a property's for-all binding
        stripModuleQualifiers paths [SCheck (Property "p" [("f", TInt)] (lf (v "f")) [])]
          `shouldBe` [SCheck (Property "p" [("f'm", TInt)] (f (v "f'm")) [])]
      it "ADV14-H4-SCOPE-SITES stripModuleQualifiers: every statement form, nested patterns, own right sides, and every place a used name can be" $ do
        let paths = Set.fromList [["lib"]]
            noC   = Contract Nothing Nothing Nothing Nothing Nothing [] []
            lf x  = EApp "lib.f" [x]
            f  x  = EApp "f" [x]
            v     = EVar
            int n = (n, TInt)
            one s = stripModuleQualifiers paths [s]
            body ps b = case one (SDefShell "k" (map int ps) Nothing noC b [] []) of
              [SDefShell _ ps' _ _ b' _ _] -> (map fst ps', b')
              other -> error (show other)
        -- every definition form scopes its parameters
        one (SDef "k" [int "f"] Nothing noC (lf (v "f"))) `shouldBe` [SDef "k" [int "f'm"] Nothing noC (f (v "f'm"))]
        one (SDefLogic "k" [int "f"] Nothing noC (lf (v "f"))) `shouldBe` [SDefLogic "k" [int "f'm"] Nothing noC (f (v "f'm"))]
        one (SDefInvariant "k" [int "f"] Nothing noC (lf (v "f"))) `shouldBe` [SDefInvariant "k" [int "f'm"] Nothing noC (f (v "f'm"))]
        one (SLetrec "k" [int "f"] Nothing noC (v "f") (lf (v "f"))) `shouldBe` [SLetrec "k" [int "f'm"] Nothing noC (v "f'm") (f (v "f'm"))]
        one (SLetrec "k" [int "f"] Nothing noC (lf (v "f")) (v "f")) `shouldBe` [SLetrec "k" [int "f'm"] Nothing noC (f (v "f'm")) (v "f'm")]
        -- a binder under two constructors
        body ["x"] (EMatch (v "x") [(PConstructor "Success" [PConstructor "pair" [PVar "f", PVar "y"]], lf (v "f"))])
          `shouldBe` (["x"], EMatch (v "x") [(PConstructor "Success" [PConstructor "pair" [PVar "f'm", PVar "y"]], f (v "f'm"))])
        -- a right side is outside its own binder's scope
        body ["x"] (ELet [(PVar "f", Nothing, v "f")] (lf (v "f")))
          `shouldBe` (["x"], ELet [(PVar "f'm", Nothing, v "f")] (f (v "f'm")))
        body ["x"] (EDo [DoStep (Just "f") (v "f") True, DoStep Nothing (lf (v "f")) False])
          `shouldBe` (["x"], EDo [DoStep (Just "f'm") (v "f") True, DoStep Nothing (f (v "f'm")) False])
        -- a call nested in a call argument, and a later binding only
        body ["f"] (EApp "h" [lf (v "f")]) `shouldBe` (["f'm"], EApp "h" [f (v "f'm")])
        body ["x"] (ELet [(PVar "f", Nothing, v "x"), (PVar "z", Nothing, lf (v "x"))] (v "z"))
          `shouldBe` (["x"], ELet [(PVar "f'm", Nothing, v "x"), (PVar "z", Nothing, f (v "x"))] (v "z"))
        -- the fresh name avoids a sibling parameter, and the name in every position
        body ["f", "f'm"] (lf (v "f")) `shouldBe` (["f'm1", "f'm"], f (v "f'm1"))
        let avoids e = fst (body ["f"] (EPair (lf (v "f")) e)) `shouldBe` ["f'm1"]
        avoids (v "f'm")
        avoids (EApp "f'm" [])
        avoids (TOp "+" [v "f'm"])
        avoids (EMatch (v "f") [(PVar "f'm", v "f")])
        avoids (ELet [(PVar "f'm", Nothing, v "f")] (v "f"))
        avoids (ELambda [int "f'm"] (v "f"))
        avoids (EDo [DoStep (Just "f'm") (v "f") True, DoStep Nothing (v "f") False])
        avoids (EHole (HProofRequired "r" (Just (v "f'm"))))
      it "codegen (r3main): Lib.hs carries the bare names, never lib_f, lib_Ran or lib_Ctl" $ do
        Right (ss, c) <- xsLoad "r3main"
        r <- xsCheck True "r3main"
        map diagMessage (xsErrs r) `shouldBe` []
        let hs = cgHsSource (generateHaskellMulti "r3main" (Map.elems c) ss)
        map (`T.isInfixOf` hs) ["lib_f", "lib_Ran", "lib_Ctl"] `shouldBe` [False, False, False]
        T.isInfixOf "f !n =" hs `shouldBe` True
      it "codegen (xmod-ag/use_double_qual): Lib.hs calls double, not lib_double" $ do
        let root = "test/fixtures/xmod-ag"
        src <- TIO.readFile (root ++ "/use_double_qual.llmll")
        ss <- either (fail . show) pure (parseTopLevel GrammarCoreInversion "use_double_qual.llmll" src)
        rl <- loadModule GrammarCoreInversion False root [] Map.empty [] ["lib"]
        case rl of
          Left ds -> expectationFailure (show (map diagMessage ds))
          Right (c, _, _) -> do
            let hs = cgHsSource (generateHaskellMulti "use_double_qual" (Map.elems c) ss)
            T.isInfixOf "lib_double" hs `shouldBe` False
            T.isInfixOf "double !x" hs `shouldBe` True
    describe "R4: an imported name that is not in scope" $ do
      it "E11 (t7): Ran without open is an error in plain check and in strict, with the add (open lib) text" $ do
        rp <- xsCheck False "t7"
        rs <- xsCheck True "t7"
        map (xsKind "name-not-in-scope") [rp, rs] `shouldBe`
          replicate 2 ["'Ran' is declared in lib; add (open lib) or write lib.Ran"]
      it "an unexported bare h is an error that says it is not exported (it stays unusable)" $ do
        r <- xsCheck False "rpriv"
        xsKind "name-not-in-scope" r `shouldBe` ["'h' is declared in priv and is not exported"]
        reportSuccess r `shouldBe` False
      it "Amendment 1: a name used before its (open lib) says to move the open" $ do
        r <- xsCheck False "openlate"
        xsKind "name-not-in-scope" r `shouldBe`
          ["'f' is used before (open lib); move the open above its first use"]
      it "Amendment 1 regression: with no later open the original R4 text stays" $ do
        r <- xsCheck False "t7"
        xsKind "name-not-in-scope" r `shouldBe`
          ["'Ran' is declared in lib; add (open lib) or write lib.Ran"]
      it "a name no closure module declares keeps the plain-check warning (regression)" $ do
        r <- xsCheck False "nowhere"
        map diagMessage (xsErrs r) `shouldBe` []
        map diagMessage (xsWarns r) `shouldBe` ["call to unknown function 'nowhere'"]
    describe "E12: a constructor declared twice in one module" $ do
      it "t19 is a duplicate-definition error in plain check (it was a warning) and in strict" $ do
        rp <- xsCheck False "t19"
        rs <- xsCheck True "t19"
        map (any (T.isInfixOf "duplicate constructor name 'Ran'") . xsKind "duplicate-definition") [rp, rs]
          `shouldBe` [True, True]
    describe "SOpen" $ do
      it "t18: no shadow warning for the same module opened twice" $ do
        r <- xsCheck False "t18"
        xsWarns r `shouldBe` []
      -- RESERVED-NAME-1 retired the "'abs' from bi shadows a builtin" warning
      -- this case used to give: bi's top-level abs is now a
      -- builtin-redefinition error in bi itself, so the open is never reached.
      it "t17: bi, which declares abs, fails its own check with builtin-redefinition" $ do
        let msg = "'abs' is a builtin and cannot be redefined at the top level; "
                  <> "rename it. A parameter or let binding may shadow it."
        rb <- xsCheck False "bi"
        xsKind "builtin-redefinition" rb `shouldBe` [msg]
        r <- xsLoad "t17"
        case r of
          Left ds -> [ diagMessage d | d <- ds, diagKind d == Just "builtin-redefinition" ] `shouldBe` [msg]
          Right _ -> expectationFailure "t17 loaded; bi's top-level abs was not rejected"
      it "lib and lib.sub both cached, open lib: no key from lib.sub is injected as a bare name" $ do
        Right (ss, c) <- xsLoad "subopen"
        let sk = runSketch GrammarCoreInversion (seedCacheEnv builtinEnv c) ss defaultPatterns
        case sketchHoles sk of
          (h : _) -> do
            Map.member "sub.subonly" (shEnv h) `shouldBe` False
            Map.member "subonly" (shEnv h) `shouldBe` False
            Map.member "f" (shEnv h) `shouldBe` True
          [] -> expectationFailure "subopen has a hole; the sketch found none"

  -- -----------------------------------------------------------------------
  -- XMOD-ALIAS: cross-module refinement-alias resolution (on-disk, end-to-end).
  -- 'use' imports the PositiveInt refinement alias from 'core' and does
  -- arithmetic/comparison (>=, -) on a value of that type. This exercises the
  -- SAME real file-loading path the CLI 'check'/'verify'/'build' use:
  -- loadModule -> buildModuleEnv -> ModuleCache -> typeCheckStrictWithCache.
  -- Before the fix, loadModule returned Left with two "type mismatch" errors
  -- ("expected int, got PositiveInt"); the identical code in-module type-checks.
  -- Files: test/fixtures/xmod-alias/{core,use}.llmll
  -- -----------------------------------------------------------------------
  -- -----------------------------------------------------------------------
  -- PBT-QUAL-1 / XMOD-RUN-LOAD-1: a property sees the definitions the built
  -- program sees. A qualified M.f through a plain (import M) is forwarded,
  -- the helpers forwarded definitions call come with them, and qualifiers are
  -- stripped as generateHaskellMulti strips them. Before this, both the R3
  -- property and the helper witness were PBTSkipped and `llmll test` exited 0.
  -- -----------------------------------------------------------------------
  describe "PBT-QUAL-1: qualified imports and helpers reach the PBT evaluator" $ do
    let withPost n ps body = SDefLogic n ps (Just TInt)
          (Contract Nothing Nothing (Just (TOp ">=" [EVar "result", ELit (LitInt 0)]))
                    Nothing Nothing [] [])
          body
        prop desc body = SCheck (Property desc [] body [])
        idF  = defLogic "f" [("n", TInt)] (Just TInt) (EVar "n")
        libEnv = mkEnv ["lib"] [idF]
        importLib = SImport (Import "lib" Nothing Nothing)
        statusOf merged = map pbtStatus . pbtResults <$> runPropertyTests merged

    it "PQ-1: a property over lib.f with (import lib) alone is evaluated and passes" $ do
      let local = [importLib, prop "id" (TOp "=" [EApp "lib.f" [ELit (LitInt 3)], ELit (LitInt 3)])]
      statusOf (assembleTestStatements local (mkCache [libEnv])) >>= (`shouldBe` [PBTPassed])

    it "PQ-2: a false property over lib.f fails rather than being skipped" $ do
      let local = [importLib, prop "wrong" (TOp "=" [EApp "lib.f" [ELit (LitInt 3)], ELit (LitInt 4)])]
      statusOf (assembleTestStatements local (mkCache [libEnv])) >>= (`shouldBe` [PBTFailed])

    it "PQ-3: an exported f that calls an unexported helper h is evaluated (helper closure)" $ do
      let h   = defLogic "h" [("n", TInt)] (Just TInt) (TOp "+" [EVar "n", ELit (LitInt 1)])
          f   = defLogic "f" [("n", TInt)] (Just TInt) (EApp "h" [EVar "n"])
          env = mkEnv ["hl"] [SExport ["f"], h, f]
          local = [ SImport (Import "hl" Nothing Nothing), SOpen ["hl"] Nothing
                  , prop "f is h" (TOp "=" [EApp "f" [ELit (LitInt 1)], ELit (LitInt 2)]) ]
      statusOf (assembleTestStatements local (mkCache [env])) >>= (`shouldBe` [PBTPassed])

    it "PQ-4: an unexported definition no forwarded body calls is still not forwarded" $ do
      let h   = defLogic "h" [("n", TInt)] (Just TInt) (EVar "n")
          env = mkEnv ["lib"] [SExport ["f"], idF, h]
          local  = [importLib, prop "id" (TOp "=" [EApp "lib.f" [ELit (LitInt 1)], ELit (LitInt 1)])]
          merged = assembleTestStatements local (mkCache [env])
      [ n | SDefLogic{defLogicName = n} <- merged ] `shouldBe` ["f"]

    it "PQ-5: writeback over a qualified, contracted lib.g keys the record lib.g" $ do
      let g     = withPost "g" [("x", TInt)] (EVar "x")
          env   = mkEnv ["lib"] [g]
          local = [importLib, prop "g-nonneg" (TOp ">=" [EApp "lib.g" [ELit (LitInt 2)], ELit (LitInt 0)])]
          result = PBTResult 1 1 0 0 [PBTRun "g-nonneg" PBTPassed 100 Nothing Nothing]
          (m, _) = pbtTrustWriteback (const Nothing) local (mkCache [env]) result
      Map.keys m `shouldBe` ["lib.g"]

    it "PQ-6: a local definition still shadows an imported one of the same name" $ do
      let localF = defLogic "f" [("n", TInt)] (Just TInt) (ELit (LitInt 0))
          local  = [ importLib, SOpen ["lib"] Nothing, localF
                   , prop "local wins" (TOp "=" [EApp "f" [ELit (LitInt 5)], ELit (LitInt 0)]) ]
      statusOf (assembleTestStatements local (mkCache [libEnv])) >>= (`shouldBe` [PBTPassed])

    -- PBT-XMOD-CTOR-1: the type declarations of the cached modules are
    -- forwarded, so an imported constructor reduces in the evaluator.
    let clibSrc = T.unlines
          [ "(type B (| A int) (| O))"
          , "(def-shell mk [n: int] -> B (if (>= n 0) (A n) O))"
          , "(def-shell sc [n: int] -> int (match (mk n) ((A a) a) ((O) 0)))" ]
        clibStmts = either (error . show) id (parseTopLevel GrammarCoreInversion "clib.llmll" clibSrc)
        clibCache = mkCache [mkEnv ["clib"] clibStmts]
        pxLocal = [ SImport (Import "clib" Nothing Nothing)
                  , prop "sc" (TOp "=" [EApp "clib.sc" [ELit (LitInt 3)], ELit (LitInt 3)]) ]
        bodyB = TSumType [("A", Just TInt), ("O", Nothing)]

    it "PX-H1: a property over an imported function that builds an imported constructor is evaluated" $ do
      [ b | STypeDef "B" b <- clibStmts ] `shouldBe` [bodyB]
      statusOf (assembleTestStatements pxLocal clibCache) >>= (`shouldBe` [PBTPassed])

    it "PX-H2: the forwarded type is declared once and precedes the first property" $ do
      let merged = assembleTestStatements pxLocal clibCache
          isB st = case st of { STypeDef "B" _ -> True; _ -> False }
          isCheck st = case st of { SCheck _ -> True; _ -> False }
          firstIx f = lookup True (zip (map f merged) [0 :: Int ..])
      length (filter isB merged) `shouldBe` 1
      ((<) <$> firstIx isB <*> firstIx isCheck) `shouldBe` Just True

    it "PX-H3: a local type declaration of the same name wins; no import leaves the list unchanged" $ do
      let localB  = STypeDef "B" TInt
          merged  = assembleTestStatements (localB : pxLocal) clibCache
          -- the map 'PBT.buildTypeAliasEnv' builds (Map.fromList, right-biased)
          aliasOf = Map.fromList [ (n, b) | STypeDef n b <- merged ]
      Map.lookup "B" aliasOf `shouldBe` Just TInt
      let plain = [prop "p" (TOp "=" [ELit (LitInt 1), ELit (LitInt 1)])]
      assembleTestStatements plain Map.empty `shouldBe` plain

    it "SV-1: importNeedsFile refuses a user-module import by name" $
      fmap diagKind (importNeedsFile "POST /typecheck" [importLib]) `shouldBe` Just (Just "import-needs-file")

    it "SV-2: importNeedsFile lets a wasi.* capability import through" $
      importNeedsFile "POST /typecheck" [SImport (Import "wasi.io" Nothing Nothing)] `shouldBe` Nothing

  describe "XMOD-ALIAS: imported refinement alias is int-compatible (on-disk)" $ do
    it "XA-DISK-1: loadModule of an importer doing >=/- on imported PositiveInt succeeds" $ do
      let srcRoot = "test/fixtures/xmod-alias"
      result <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["use"]
      case result of
        Left diags -> expectationFailure $
          "Cross-module refinement-alias load failed (XMOD-ALIAS regression): "
          ++ show (length diags) ++ " diagnostics: "
          ++ show (map diagMessage diags)
        Right (cache, _loadOrder, _path) ->
          case Map.lookup ["use"] cache of
            Nothing -> expectationFailure "use module missing from cache"
            Just useEnv -> do
              -- Re-run the entry type-check through the CLI's strict path; the
              -- imported PositiveInt must unfold to int for '>=' and '-'.
              let report = typeCheckStrictWithCache GrammarCoreInversion cache emptyEnv
                             (meStatements useEnv)
                  errs   = filter ((== SevError) . diagSeverity) (reportDiagnostics report)
              errs `shouldBe` []
              reportSuccess report `shouldBe` True

  -- -----------------------------------------------------------------------
  -- XMOD-TIER: a module importing an independently-VERIFIED function and
  -- composing with it must surface the imported function at 'verified' in the
  -- importing module's trust report, and the cross-module caller's post-side
  -- callee meet must inherit that verified tier (rather than dropping the bare
  -- callee edge, which both hides the dependency and — for a weaker callee —
  -- silently over-credits the caller). Runs the SAME real CLI path:
  -- loadModule -> buildModuleEnv -> ModuleCache -> buildTrustReport.
  --
  -- Files: test/fixtures/xmod-tier/{core,compose}.llmll. 'core.withdraw' carries
  -- a pre+post; the test seeds core.llmll.verified.json with a body-faithful
  -- verified_hash (recovered from the live parsed def so the hash matches
  -- exactly) and then varies the imported evidence per case.
  -- -----------------------------------------------------------------------
  describe "XMOD-TIER: imported verified evidence reaches the importer's trust report" $ do
    let srcRoot   = "test/fixtures/xmod-tier"
        coreFp    = srcRoot ++ "/core.llmll"
        coreSidecarFp = verifiedPath coreFp
        -- Recover the live parsed (body,pre,post) of core.withdraw so a seeded
        -- verified_hash matches the live def exactly (and a deliberately wrong
        -- hash is provably stale).
        -- HASH-PRE-ASYM: recovered through the evidence key a real `verify` of
        -- core writes (the effective pre folds PositiveInt's refinement, and the
        -- key carries the PositiveInt declaration).
        recoverWithdraw coreCache coreEnv =
          case find (\s -> case s of SDef "withdraw" _ _ _ _ -> True; _ -> False)
                    (meStatements coreEnv) of
            Just s  -> maybe (error "no key for core.withdraw") snd
                         (evidenceKey (moduleKeyEnv coreCache coreEnv) False s)
            _       -> error "core.withdraw def not found in fixture"
        mkER dl bf vh =
          EvidenceRecord dl bf Nothing [] False Nothing Nothing False vh False []
        -- Build a compose sidecar making safe-withdraw's OWN post verified (the
        -- realistic verify-time state once it has discharged withdraw's pre and
        -- proved its own post). The hash is recovered from the live def-shell.
        composeOwnSidecar composeEnv =
          case find (\s -> case s of SDefShell "safe-withdraw" _ _ _ _ _ _ -> True; _ -> False)
                    (meStatements composeEnv) of
            Just (SDefShell _ _ _ c b _ _) ->
              let h = canonicalDefEvidenceHash "def-shell" b (contractPre c) (contractPost c) []
                  v = mkER (DLVerified "liquid-fixpoint") True (Just h)
              in Map.fromList [("safe-withdraw", ContractStatus (Just v) (Just v) [])]
            _ -> Map.empty
        -- Entry of a trust report by (qualified) name.
        entryByName nm rpt = find (\e -> teName e == nm) (trEntries rpt)

    it "XMOD-TIER-POS: imported withdraw reads verified; composer reaches verified via callee meet" $ do
      coreOnly <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["core"]
      let Right (coreCache, _, _) = coreOnly
          Just coreEnv = Map.lookup ["core"] coreCache
          vh = recoverWithdraw coreCache coreEnv
          ver = mkER (DLVerified "liquid-fixpoint") True (Just vh)
      saveVerified coreFp (Map.fromList [("withdraw", ContractStatus (Just ver) (Just ver) [])])
      flip finally (removeFile coreSidecarFp) $ do
        result <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["compose"]
        case result of
          Left diags -> expectationFailure $ "load failed: " ++ show (map diagMessage diags)
          Right (cache, _ord, composeEnv) -> do
            let report = buildTrustReport cache (meStatements composeEnv)
                           (composeOwnSidecar composeEnv)
            -- (a) imported core.withdraw reads verified in compose's report.
            case entryByName "core.withdraw" report >>= teEffectivePostLevel of
              Just (DLVerified _) -> pure ()
              other -> expectationFailure $
                "imported core.withdraw should read verified, got " ++ show other
            -- (b) the cross-module callee dependency is captured (not dropped):
            -- the bare 'withdraw' call resolves to the opened import.
            case entryByName "safe-withdraw" report of
              Nothing -> expectationFailure "safe-withdraw entry missing"
              Just sw -> do
                map tdName (teDeps sw) `shouldContain` ["withdraw"]
                -- (c) safe-withdraw (own post verified) reaches verified — the
                -- meet against the (verified) imported callee does NOT floor it.
                case teEffectivePostLevel sw of
                  Just (DLVerified _) -> pure ()
                  other -> expectationFailure $
                    "safe-withdraw should reach verified, got " ++ show other

    it "XMOD-TIER-NEG: an ASSERTED imported callee floors the verified-own-post caller (no over-credit)" $ do
      -- Soundness direction: now that the dep is captured, a WEAK imported callee
      -- must drag the caller's effective post down. (Before the fix the bare edge
      -- was dropped and the caller silently kept its own verified post.)
      coreOnly <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["core"]
      let Right (coreCache, _, _) = coreOnly
          Just coreEnv = Map.lookup ["core"] coreCache
          _vh = recoverWithdraw coreCache coreEnv  -- unused: asserted evidence carries no hash
          asserted = mkER DLAsserted False Nothing
      saveVerified coreFp (Map.fromList [("withdraw", ContractStatus (Just asserted) (Just asserted) [])])
      flip finally (removeFile coreSidecarFp) $ do
        result <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["compose"]
        case result of
          Left diags -> expectationFailure $ "load failed: " ++ show (map diagMessage diags)
          Right (cache, _ord, composeEnv) -> do
            let report = buildTrustReport cache (meStatements composeEnv)
                           (composeOwnSidecar composeEnv)
            case entryByName "core.withdraw" report >>= teEffectivePostLevel of
              Just DLAsserted -> pure ()
              other -> expectationFailure $
                "asserted imported withdraw should read asserted, got " ++ show other
            case entryByName "safe-withdraw" report of
              Nothing -> expectationFailure "safe-withdraw entry missing"
              Just sw -> do
                map tdName (teDeps sw) `shouldContain` ["withdraw"]
                teEffectivePostLevel sw `shouldBe` Just DLAsserted

    it "XMOD-TIER-STALE: a stale imported verified_hash does NOT upgrade the tier" $ do
      -- The imported sidecar claims verified but carries a verified_hash that
      -- does not match the live core.withdraw body+contract. The cross-module
      -- staleness guard ('downgradeStaleVerifiedSidecar' over the cached module's
      -- own statements) must demote it to asserted, so it cannot upgrade a tier.
      coreOnly <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["core"]
      let Right (coreCache, _, _) = coreOnly
          Just coreEnv = Map.lookup ["core"] coreCache
          _liveHash = recoverWithdraw coreCache coreEnv
          -- A deliberately wrong hash (any value distinct from the live one).
          staleHash = "sha256:deadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
          staleVer  = mkER (DLVerified "liquid-fixpoint") True (Just staleHash)
      _liveHash `shouldNotBe` staleHash
      saveVerified coreFp (Map.fromList [("withdraw", ContractStatus (Just staleVer) (Just staleVer) [])])
      flip finally (removeFile coreSidecarFp) $ do
        result <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["compose"]
        case result of
          Left diags -> expectationFailure $ "load failed: " ++ show (map diagMessage diags)
          Right (cache, _ord, composeEnv) -> do
            let report = buildTrustReport cache (meStatements composeEnv)
                           (composeOwnSidecar composeEnv)
            -- Stale verified evidence demoted: imported withdraw reads asserted.
            case entryByName "core.withdraw" report >>= teEffectivePostLevel of
              Just DLAsserted -> pure ()
              other -> expectationFailure $
                "stale imported withdraw should be downgraded to asserted, got " ++ show other
            -- And it does not upgrade the caller: safe-withdraw floors to asserted.
            case entryByName "safe-withdraw" report >>= teEffectivePostLevel of
              Just DLAsserted -> pure ()
              other -> expectationFailure $
                "stale callee must not upgrade caller; expected asserted, got " ++ show other

  -- -----------------------------------------------------------------------
  -- XMOD-AG (cross-module assume-guarantee): the BODY-VC side of cross-module
  -- verification. XMOD-TIER above covers the trust TIER (imported evidence +
  -- staleness). These cases cover the complementary body-faithfulness: a caller
  -- of an IMPORTED contracted function discharges its body VC via
  -- assume-guarantee against the imported CONTRACT (seedImportedContracts feeds
  -- the imported contracts into the body-VC ContractEnv), instead of falling
  -- back to contract-only. Runs the real CLI emit path:
  -- loadModule -> ModuleCache -> emitFixpointWithCache.
  --
  -- Files: test/fixtures/xmod-ag/{lib,use_double,use_double_qual,lib_gate,use_gate}.llmll.
  -- -----------------------------------------------------------------------
  describe "XMOD-AG: cross-module callers verify body-faithful (assume-guarantee across imports)" $ do
    let srcRoot = "test/fixtures/xmod-ag"
        -- Load the entry module (+ imports) and emit the body-VC WITH the
        -- resulting cache; returns the EmitResult. Mirrors doVerify.
        emitWithCacheOf entry = do
          result <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] [entry]
          case result of
            Left diags -> error $ "load failed: " ++ show (map diagMessage diags)
            Right (cache, _ord, env) ->
              -- FQ-RESULT-SORT-1: empty tau_ret map keeps this xmod-ag harness on the
              -- pre-change sort derivation (every fixture here declares its returns),
              -- so the assertions below are unaffected by the result-sort fix.
              emitFixpointWithCache (EmitOptions True Nothing Set.empty False)
                (srcRoot ++ "/" ++ T.unpack entry ++ ".llmll") cache Map.empty
                (meStatements env)

    it "XMOD-AG-OPEN: opened-import caller (double) is body-faithful, not a fallback" $ do
      er <- emitWithCacheOf "use_double"
      erBodyFaithfulFns er `shouldContain` ["use-double"]
      ("use-double" `elem` erBodyFallback er) `shouldBe` False

    it "XMOD-AG-STRICT: opened-import caller leaves no fallback (--strict-verified-core would pass)" $ do
      er <- emitWithCacheOf "use_double"
      erBodyFallback er `shouldBe` []

    it "XMOD-AG-QUAL: qualified-access caller (lib.double) is body-faithful via dual-keying" $ do
      er <- emitWithCacheOf "use_double_qual"
      erBodyFaithfulFns er `shouldContain` ["use-double-qual"]

    it "XMOD-AG-CALLPRE: caller emits the imported callee's precondition obligation" $ do
      -- Soundness: assume-guarantee is not a free pass — the caller must PROVE
      -- the imported callee's pre (>= x 0) at the call site.
      er <- emitWithCacheOf "use_double"
      erCallPreFns er `shouldContain` ["use-double"]

    it "XMOD-AG-CONTRAST: the same caller with an EMPTY cache falls back (seeding is the cause)" $ do
      -- The pre-fix behavior, and the guard that genuine fallbacks still fire:
      -- with no cache the imported 'double' is absent from cenv, so the call
      -- cannot discharge via assume-guarantee and the whole body falls back.
      result <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] ["use_double"]
      case result of
        Left diags -> expectationFailure $ "load failed: " ++ show (map diagMessage diags)
        Right (_cache, _ord, env) -> do
          er <- emitFixpointWith (EmitOptions True Nothing Set.empty False) (srcRoot ++ "/use_double.llmll") (meStatements env)
          erBodyFallback er `shouldContain` ["use-double"]
          ("use-double" `elem` erBodyFaithfulFns er) `shouldBe` False

    it "XMOD-AG-CRASHGUARD: imported nullary-ctor post desugars coherently (no solver crash)" $ do
      -- gate-for's post references the nullary ctor 'Open'; the caller assuming
      -- it must desugar 'Open' to the SAME int tag its own match uses — one
      -- merged alias map. Body-faithful (not raw → no "Constraint with free vars").
      er <- emitWithCacheOf "use_gate"
      erBodyFaithfulFns er `shouldContain` ["use-gate"]
      ("use-gate" `elem` erBodyFallback er) `shouldBe` False

  -- -----------------------------------------------------------------------
  -- XMOD-CG-BRIEF: the checkout brief's consumed_guarantees channel is
  -- cache-aware — an IMPORTED contracted callee's guarantee appears in the
  -- brief (the same-file-only cenv silently dropped it; XMOD-COMP layer 5),
  -- with callee_tier resolved through the qualified trust entry instead of
  -- falling through to "builtin". Mirrors Main.assembleCheckoutContext's
  -- construction 1:1. Files: test/fixtures/xmod-ag/ (reused).
  -- -----------------------------------------------------------------------
  describe "XMOD-CG-BRIEF: checkout consumed_guarantees sees imported callees" $ do
    let srcRoot = "test/fixtures/xmod-ag"
        -- Main's checkout loader (loadStatementsMulti) caches the entry's
        -- IMPORTS only, not the entry module itself — drop the entry from
        -- loadModule's cache so the construction mirrors the shipped path.
        -- The callee_tier assertions below are about the NO-EVIDENCE path, but
        -- 'loadModule' merges any ambient '<fixture>.llmll.verified.json' into
        -- meContractStatus (Module.hs, 'loadVerified'). Those sidecars are
        -- gitignored build cruft: a plain 'llmll verify' anywhere over
        -- test/fixtures/ drops them, and they then flip callee_tier from
        -- "asserted" to "verified" here. The failure message ("expected
        -- asserted, but got verified") reads like a trust-model regression
        -- rather than a stale file, so clear them before loading instead of
        -- depending on ambient filesystem state. Same discipline the XMOD-TIER
        -- block above already uses via 'finally (removeFile coreSidecarFp)'.
        clearAmbientSidecars =
          mapM_ rmIfPresent
            ["lib", "lib_gate", "use_double", "use_double_qual", "use_gate"]
          where
            rmIfPresent n = do
              let fp = verifiedPath (srcRoot ++ "/" ++ n ++ ".llmll")
              present <- doesFileExist fp
              when present (removeFile fp)
        loadEntry entry = do
          clearAmbientSidecars
          result <- loadModule GrammarCoreInversion False srcRoot [] Map.empty [] [entry]
          case result of
            Left diags -> error $ "load failed: " ++ show (map diagMessage diags)
            Right (cache, _ord, env) ->
              pure (Map.delete (mePath env) cache, meStatements env)
        -- The brief-side construction under test (Main.assembleCheckoutContext).
        consumedOf cache stmts fn =
          let trustRpt = buildTrustReport cache stmts Map.empty
              trustMap = injectOpenedAliases stmts $
                           Map.fromList [(teName e, e) | e <- trEntries trustRpt]
              aliases  = cacheAwareAliasMap stmts cache
              cenv     = cacheAwareContractEnv aliases stmts cache
          in assembleConsumedGuarantees stmts cenv trustMap (recursiveNames stmts) fn
        objStr k (Object o) = case KM.lookup k o of
          Just (String s) -> Just s
          _               -> Nothing
        objStr _ _          = Nothing

    it "FQRS-9: an imported UNANNOTATED bool callee sorts its call-result binder at bool" $ do
      -- FQ-RESULT-SORT-1 stage (b). 'seedImportedContracts' rebuilds an imported
      -- ContractEnv from 'meStatements', not from 'meContracts', so before the fix
      -- the raw (absent) annotation was the only cross-module return-type signal
      -- and '_bv_call_is_big_0' was emitted at FQInt against a bool 'result'.
      -- tau_ret now rides across on 'meRetTypes', populated by the loader typecheck.
      let fxRoot = "test/fixtures/fq-result-sort"
      result <- loadModule GrammarCoreInversion False fxRoot [] Map.empty [] ["consumer"]
      case result of
        Left diags -> error $ "load failed: " ++ show (map diagMessage diags)
        Right (cache, _ord, env) -> do
          er <- emitFixpointWithCache (EmitOptions True Nothing Set.empty False)
                  (fxRoot ++ "/consumer.llmll") cache Map.empty (meStatements env)
          let fq = erFQText er
          fq `shouldSatisfy`    T.isInfixOf "_bv_call_is_big_0 : { v : bool"
          fq `shouldNotSatisfy` T.isInfixOf "_bv_call_is_big_0 : { v : int"
          erBodyFaithfulFns er `shouldSatisfy` elem "g"

    it "XMOD-CG-OPEN: opened-import callee (double) reaches the brief with a real tier" $ do
      (cache, stmts) <- loadEntry "use_double"
      let guars = consumedOf cache stmts "use-double"
      map (objStr "callee") guars `shouldBe` [Just "double"]
      map (objStr "guarantee") guars `shouldBe` [Just "(= result (+ x x))"]
      map (objStr "instantiated") guars `shouldBe` [Just "(= <call-result> (+ x x))"]
      -- callee_tier resolves through the qualified 'lib.double' trust entry
      -- (bare-aliased by injectOpenedAliases) — never the "builtin" fallthrough.
      map (objStr "callee_tier") guars `shouldBe` [Just "asserted"]

    it "XMOD-CG-QUAL: qualified callee (lib.double) reaches the brief with a real tier" $ do
      (cache, stmts) <- loadEntry "use_double_qual"
      let guars = consumedOf cache stmts "use-double-qual"
      map (objStr "callee") guars `shouldBe` [Just "lib.double"]
      map (objStr "callee_tier") guars `shouldBe` [Just "asserted"]

    it "XMOD-CG-CONTRAST: the same-file-only cenv drops the imported callee (pre-fix behavior)" $ do
      -- The pre-fix construction, kept as the causal control: with the
      -- same-file cenv the imported callee never reaches the channel.
      (cache, stmts) <- loadEntry "use_double"
      let trustRpt = buildTrustReport cache stmts Map.empty
          trustMap = Map.fromList [(teName e, e) | e <- trEntries trustRpt]
          guars    = assembleConsumedGuarantees stmts (buildContractEnv stmts)
                       trustMap (recursiveNames stmts) "use-double"
      guars `shouldBe` []

    it "XMOD-CG-KEYS: the brief cenv = same-file keys ∪ dual-keyed imports" $ do
      -- Same-file entries are preserved (no regression) and the import is
      -- seeded under BOTH its bare (opened) and qualified name, matching the
      -- verify path's dual-keying.
      (cache, stmts) <- loadEntry "use_double"
      let aliases = cacheAwareAliasMap stmts cache
          cenv    = cacheAwareContractEnv aliases stmts cache
      Map.keys cenv `shouldBe` ["double", "lib.double", "use-double"]
      Map.keys (buildContractEnv stmts) `shouldBe` ["use-double"]

  -- -----------------------------------------------------------------------
  -- XMOD-POST-RT-1: `--contracts` instruments every module in the import
  -- closure, not just the entry module. Before the fix, an imported function
  -- reached codegen with its contract untouched: CodegenHs emitted its own
  -- pre guard ("pre-condition failed") and dropped the post. Files:
  -- test/fixtures/xmod-post-rt/.
  -- -----------------------------------------------------------------------
  describe "XMOD-POST-RT-1: imported modules are instrumented like the entry module" $ do
    let xprRoot = "test/fixtures/xmod-post-rt/"
        xprLoad name = do
          src <- TIO.readFile (xprRoot ++ name ++ ".llmll")
          ss <- either (fail . show) pure
                  (parseTopLevel GrammarCoreInversion (name ++ ".llmll") src)
          r <- loadImportClosure GrammarCoreInversion (xprRoot ++ name ++ ".llmll") ss
          case r of
            Left ds -> fail (show (map diagMessage ds))
            Right (stmts, cache, order) -> pure (stmts, topoSortedEnvs cache order)
        xprGen mode name envs stmts =
          let (envs', stmts') = instrumentClosure mode envs stmts
          in cgHsSource (generateHaskellMulti name envs' stmts')
        -- the emitted definition of one Haskell function: its `name ... =`
        -- line through the blank line codegen ends every definition with
        defOf hsName hs =
          let ls    = T.lines hs
              start = dropWhile (\l -> not ((hsName <> " ") `T.isPrefixOf` l
                                            && " =" `T.isSuffixOf` l)) ls
          in T.unlines (takeWhile (not . T.null) start)
        postEr bf = EvidenceRecord (DLVerified "liquid-fixpoint") bf Nothing [] False
                      Nothing Nothing False (Just "sha256:x") False []
        withStatus name cs envs =
          [ if mePath e == ["lib"]
              then e { meContractStatus = Map.insert name cs (meContractStatus e) }
              else e
          | e <- envs ]

    it "full: an imported def-shell gets the instrumented pre and post, not the native pre" $ do
      (ss, envs) <- xprLoad "main"
      let hs = xprGen ContractsFull "main" envs ss
      T.isInfixOf "Postcondition violated in bad-inc" hs `shouldBe` True
      T.isInfixOf "Precondition violated in bad-inc" hs `shouldBe` True
      T.isInfixOf "bad_inc !x =" (defOf "bad_inc" hs) `shouldBe` True
      T.isInfixOf "pre-condition failed" (defOf "bad_inc" hs) `shouldBe` False

    it "full: an imported def gets its post guard" $ do
      (ss, envs) <- xprLoad "main"
      let hs = xprGen ContractsFull "main" envs ss
      T.isInfixOf "Postcondition violated in bad-dbl" hs `shouldBe` True

    it "full: an imported letrec gets its post guard" $ do
      (ss, envs) <- xprLoad "main"
      let recS = SLetrec "rec-f" [("x", TInt)] (Just TInt)
                   (Contract Nothing Nothing (Just (TOp ">=" [EVar "result", ELit (LitInt 0)]))
                             Nothing Nothing [] [])
                   (EVar "x") (EVar "x")
          envs' = [ if mePath e == ["lib"] then e { meStatements = meStatements e ++ [recS] } else e
                  | e <- envs ]
          hs = xprGen ContractsFull "main" envs' ss
      T.isInfixOf "Postcondition violated in rec-f" hs `shouldBe` True

    it "full: every link of a three-module chain gets its post guard" $ do
      (ss, envs) <- xprLoad "chain"
      let hs = xprGen ContractsFull "chain" envs ss
      map (\n -> T.isInfixOf ("Postcondition violated in " <> n) hs) ["c-inc", "b-inc", "a-inc"]
        `shouldBe` [True, True, True]

    it "unproven: an imported verified + body-faithful post is stripped, its pre kept" $ do
      (ss, envs) <- xprLoad "main"
      let cs = ContractStatus Nothing (Just (postEr True)) []
          hs = xprGen ContractsUnproven "main" (withStatus "good-dbl" cs envs) ss
      T.isInfixOf "Postcondition violated in good-dbl" hs `shouldBe` False
      T.isInfixOf "Precondition violated in good-dbl" hs `shouldBe` True
      -- an imported post with no evidence still gets its guard
      T.isInfixOf "Postcondition violated in bad-inc" hs `shouldBe` True

    it "unproven: a verified post that is not body-faithful keeps its guard" $ do
      (ss, envs) <- xprLoad "main"
      let cs = ContractStatus Nothing (Just (postEr False)) []
          hs = xprGen ContractsUnproven "main" (withStatus "good-dbl" cs envs) ss
      T.isInfixOf "Postcondition violated in good-dbl" hs `shouldBe` True

    it "none: no imported post guard (native pre unchanged; F4 follow-up owns it)" $ do
      (ss, envs) <- xprLoad "main"
      let hs = xprGen ContractsNone "main" envs ss
      T.isInfixOf "Postcondition violated" hs `shouldBe` False
      T.isInfixOf "pre-condition failed" (defOf "bad_inc" hs) `shouldBe` True

  -- -----------------------------------------------------------------------
  -- XMOD-SCOPE-BRIEF: the brief's callable-vocabulary channels are
  -- cache-aware — 'available_functions' lists imported exported contracted
  -- functions under the name the entry module calls them by, and the hole's
  -- 'in_scope' (seeded sketch env) carries imported names. Sibling of
  -- XMOD-CG-BRIEF (which fixed consumed_guarantees).
  -- -----------------------------------------------------------------------
  -- -----------------------------------------------------------------------
  -- HEADLINE-TERM-1 + STRICT-XMOD-1: the qualified whole-program call graph and
  -- the caller closures behind the verify headline and the strict-core gate.
  -- -----------------------------------------------------------------------
  describe "HEADLINE-TERM-1: qualified program graph and caller closures" $ do
    let parseSrc src = case parseTopLevel GrammarCoreInversion "<headline-term>" src of
          Left e      -> error ("parse failed: " ++ show e)
          Right stmts -> stmts
        modEnv path src = buildModuleEnv path (parseSrc src) Map.empty emptyEnv
        -- 'loop.spin' never returns; 'modb.spin' has the same name and returns 42.
        cache = Map.fromList
          [ (["loop"], modEnv ["loop"] "(def-shell spin [x: int] -> int (post (= result 42)) (spin x))")
          , (["modb"], modEnv ["modb"] "(def-shell spin [x: int] -> int (post (= result 42)) 42)") ]

    it "HT-G1: an opened bare call resolves to the qualified import" $ do
      let g = qualifiedCallGraph cache (parseSrc "(import loop)\n(open loop)\n(def-shell use [s: int] -> int (spin s))")
      Map.lookup "use" g `shouldBe` Just ["loop.spin"]
      Map.lookup "loop.spin" g `shouldBe` Just ["loop.spin"]

    it "HT-G2: a qualified call resolves without an open" $ do
      let g = qualifiedCallGraph cache (parseSrc "(import loop)\n(def-shell use [s: int] -> int (loop.spin s))")
      Map.lookup "use" g `shouldBe` Just ["loop.spin"]

    it "HT-G3: a local definition shadows an opened import of the same name" $ do
      let g = qualifiedCallGraph cache (parseSrc (T.unlines
                [ "(import loop)", "(open loop)"
                , "(def-shell spin [x: int] -> int 42)"
                , "(def-shell use [s: int] -> int (spin s))" ]))
      Map.lookup "use" g `shouldBe` Just ["spin"]

    it "HT-G4: a builtin call adds no edge" $ do
      let g = qualifiedCallGraph cache (parseSrc "(def-shell use [s: string] -> int (string-length s))")
      Map.lookup "use" g `shouldBe` Just []

    it "HT-G5: the same bare name in two modules stays two nodes" $ do
      let g = qualifiedCallGraph cache (parseSrc "(import loop)\n(import modb)\n(open modb)\n(def-shell use [s: int] -> int (spin s))")
          u = undischargedCycleMembers g Set.empty
      u `shouldBe` Set.fromList ["loop.spin"]
      Map.member "use" (callerClosure g u) `shouldBe` False

    it "HT-G6: an import with no sidecar is unproved and not discharged" $ do
      importUnprovedFns cache `shouldBe` Set.fromList ["loop.spin", "modb.spin"]
      cachedDischargedFns cache `shouldBe` Set.empty

    -- XMOD-TERM-REPORT-1: the trust report subtracts an import's own
    -- descent discharge, read from its staleness-gated sidecar, so an imported
    -- recursive function whose module proved it terminates is not listed.
    let walkSrc k = "(def-shell walk [n: int] -> int (pre (>= n 0)) (post (>= result 0))"
                    <> " (decreases n) (if (<= n " <> k <> ") 0 (walk (- n 1))))"
        libWith k mkEr =
          let base = modEnv ["lib"] (walkSrc k)
              c0   = Map.fromList [(["lib"], base)]
              key  t = snd <$> evidenceKey (moduleKeyEnv c0 base) t (head (meStatements base))
          in Map.fromList [(["lib"], base { meContractStatus =
               Map.singleton "walk" (ContractStatus Nothing (Just (mkEr key)) []) })]
        verifiedEr term key = EvidenceRecord (DLVerified "liquid-fixpoint") True Nothing [] False Nothing Nothing False Nothing False []
                                `withKey` (key term, term)
        withKey er (h, t) = er { erVerifiedHash = h, erTerminationVerified = t }
        entrySrc = parseSrc (T.unlines
          [ "(import lib)"
          , "(def-shell top [x: int] -> int (pre (>= x 0)) (post (>= result 0)) (lib.walk x))"
          , "(def-shell spin2 [x: int] -> int (post (= result 0)) (spin2 x))" ])
        partialOf c = trPartialFns (markDescentDischarged (withImportDischarge c Set.empty)
                                      (buildTrustReport c entrySrc Map.empty))

    it "XTR-1: an import whose sidecar proves termination is not termination-unverified" $ do
      let c = libWith "0" (verifiedEr True)
      cachedDischargedFns c `shouldBe` Set.fromList ["lib.walk"]
      Set.member "lib.walk" (partialOf c) `shouldBe` False

    it "XTR-2: an import whose body changed since its sidecar stays listed" $ do
      -- The record carries the key of the body with bound 0; the live body has 1.
      let stale = libWith "0" (verifiedEr True)
          edited = Map.adjust (\m -> (modEnv ["lib"] (walkSrc "1")) { meContractStatus = meContractStatus m }) ["lib"] stale
      cachedDischargedFns edited `shouldBe` Set.empty
      Set.member "lib.walk" (partialOf edited) `shouldBe` True

    it "DW-U1 DIV-POST-WD-EVIDENCE-1: importProvedFns keeps a fresh verified post, drops a stale or asserted one" $ do
      -- Kills M1-d (no 'validated' in importProvedFns) and M1-c (no 'positiveTier').
      -- The cache here is not passed through 'checkCacheEvidence', so the
      -- function's own gate is the only one.
      let fresh    = libWith "0" (verifiedEr True)
          edited   = Map.adjust (\m -> (modEnv ["lib"] (walkSrc "1")) { meContractStatus = meContractStatus m }) ["lib"] fresh
          asserted = libWith "0" (\_ -> EvidenceRecord DLAsserted False Nothing [] False Nothing Nothing False Nothing False [])
      importProvedFns fresh    `shouldBe` Set.fromList ["lib.walk"]
      importProvedFns edited   `shouldBe` Set.empty
      importProvedFns asserted `shouldBe` Set.empty

    it "XTR-3: an import verified without termination_verified stays listed" $ do
      let c = libWith "0" (verifiedEr False)
      cachedDischargedFns c `shouldBe` Set.empty
      Set.member "lib.walk" (partialOf c) `shouldBe` True

    it "XTR-4: the entry's own undischarged cycle stays listed beside a discharged import" $ do
      partialOf (libWith "0" (verifiedEr True)) `shouldBe` Set.fromList ["spin2"]

    it "HT-C1: callerClosure is reflexive and follows chains and diamonds" $ do
      let g = Map.fromList [("a", ["b"]), ("b", ["c"]), ("c", []), ("d", ["b", "e"]), ("e", [])]
      callerClosure g (Set.fromList ["c"]) `shouldBe`
        Map.fromList [("a", "c"), ("b", "c"), ("c", "c"), ("d", "c")]

    it "HT-C2: the nearest target is the via" $ do
      let g = Map.fromList [("a", ["b", "t2"]), ("b", ["t1"]), ("t1", []), ("t2", [])]
      callerClosure g (Set.fromList ["t1", "t2"]) `shouldBe`
        Map.fromList [("a", "t2"), ("b", "t1"), ("t1", "t1"), ("t2", "t2")]

    it "HT-C3: a discharged cycle leaves the undischarged set" $ do
      let g = Map.fromList [("f", ["g"]), ("g", ["f"]), ("h", ["f"]), ("k", [])]
      undischargedCycleMembers g Set.empty `shouldBe` Set.fromList ["f", "g"]
      undischargedCycleMembers g (Set.fromList ["f", "g"]) `shouldBe` Set.empty

    -- PARTIAL-FNS-GRAPH-1: a function used as a value is an edge, unless a
    -- binder in scope shadows its name.
    it "PFG-G1: recursion through list-fold is a cycle" $ do
      let g = qualifiedCallGraph cache (parseSrc
                "(def-shell g [acc: int y: int] -> int (list-fold (list-prepend y (list-empty)) acc g))")
      Map.lookup "g" g `shouldBe` Just ["g"]
      -- 'loop.spin' is in the shared cache and recurses too.
      undischargedCycleMembers g Set.empty `shouldBe` Set.fromList ["g", "loop.spin"]

    it "PFG-G2: a parameter that shadows a function adds no edge" $ do
      let g = qualifiedCallGraph cache (parseSrc
                "(def-shell spin [x: int] -> int (spin x))\n(def-shell k [spin: int] -> int spin)")
      Map.lookup "k" g `shouldBe` Just []

    it "PFG-G3: a let binder shadows a function in the body" $ do
      let g = qualifiedCallGraph cache (parseSrc
                "(def-shell spin [x: int] -> int (spin x))\n(def-shell k [x: int] -> int (let [(spin x)] spin))")
      Map.lookup "k" g `shouldBe` Just []

    it "PFG-G4: a lambda parameter shadows a function in the lambda body" $ do
      let g = qualifiedCallGraph cache (parseSrc
                "(def-shell spin [x: int] -> int (spin x))\n(def-shell k [xs: list[int]] -> list[int] (list-map xs (fn [spin: int] spin)))")
      Map.lookup "k" g `shouldBe` Just []

    it "PFG-G5: an opened function used as a value resolves to the import" $ do
      let g = qualifiedCallGraph cache (parseSrc
                "(import loop)\n(open loop)\n(def-shell use [xs: list[int]] -> list[int] (list-map xs spin))")
      Map.lookup "use" g `shouldBe` Just ["loop.spin"]

    it "PFG-G6: a qualified function used as a value resolves without an open" $ do
      let g = qualifiedCallGraph cache (parseSrc
                "(import loop)\n(def-shell use [xs: list[int]] -> list[int] (list-map xs loop.spin))")
      Map.lookup "use" g `shouldBe` Just ["loop.spin"]

    -- DEF-ADMIT-XMOD-1: the type checker resolves names with the graph's rule.
    it "DAX-R1: resolveIn keeps a local definition bare" $ do
      let stmts = parseSrc "(import loop)\n(open loop)\n(def-shell spin [x: int] -> int 42)"
      resolveIn cache stmts "spin" `shouldBe` ["spin"]

    it "DAX-R2: resolveIn resolves an opened name to the import" $ do
      let stmts = parseSrc "(import loop)\n(open loop)\n(def-shell use [s: int] -> int (spin s))"
      resolveIn cache stmts "spin" `shouldBe` ["loop.spin"]

    it "DAX-R3: resolveIn resolves a qualified name, and a builtin resolves to nothing" $ do
      let stmts = parseSrc "(import loop)\n(def-shell use [s: int] -> int (loop.spin s))"
      resolveIn cache stmts "loop.spin" `shouldBe` ["loop.spin"]
      resolveIn cache stmts "string-length" `shouldBe` []

  describe "XMOD-SCOPE-BRIEF: brief scope/function channels see imported names" $ do
    let parseSrc src = case parseTopLevel GrammarCoreInversion "<xmod-scope>" src of
          Left e      -> error ("parse failed: " ++ show e)
          Right stmts -> stmts
        libCache = Map.singleton ["lib"] $
          buildModuleEnv ["lib"] (parseSrc (T.unlines
            [ "(def double [x: int] -> int"
            , "  (pre (>= x 0))"
            , "  (post (= result (+ x x)))"
            , "  (+ x x))" ])) Map.empty emptyEnv
        names = map (\(n, _, _, _) -> n)

    it "XMOD-SCOPE-OPEN: an opened import is listed under its bare name" $ do
      let entry = parseSrc "(import lib)\n(open lib)"
      names (importedContractedFns entry libCache) `shouldBe` ["double"]

    it "XMOD-SCOPE-QUAL: without (open) the import is listed qualified" $ do
      let entry = parseSrc "(import lib)"
      names (importedContractedFns entry libCache) `shouldBe` ["lib.double"]

    it "XMOD-SCOPE-SHADOW: a same-named local def pushes the import to its qualified name" $ do
      let entry = parseSrc (T.unlines
            [ "(import lib)"
            , "(open lib)"
            , "(def double [x: int] -> int (post (= result x)) x)" ])
      names (importedContractedFns entry libCache) `shouldBe` ["lib.double"]

    it "XMOD-SCOPE-EXPORT: a non-exported contracted function is never listed" $ do
      -- 'meContracts' is unfiltered; the meExports membership gate must drop
      -- 'priv' entirely (a brief must not suggest an untypecheckable call).
      let cache' = Map.singleton ["lib"] $
            buildModuleEnv ["lib"] (parseSrc (T.unlines
              [ "(export pub)"
              , "(def pub [x: int] -> int (post (>= result 0)) x)"
              , "(def priv [x: int] -> int (post (>= result 0)) x)" ])) Map.empty emptyEnv
          entry = parseSrc "(import lib)\n(open lib)"
      names (importedContractedFns entry cache') `shouldBe` ["pub"]

    it "XMOD-SCOPE-SELECTIVE: (open lib (f)) leaves the unselected name qualified" $ do
      let cache' = Map.singleton ["lib"] $
            buildModuleEnv ["lib"] (parseSrc (T.unlines
              [ "(def f [x: int] -> int (post (>= result 0)) x)"
              , "(def g [x: int] -> int (post (>= result 0)) x)" ])) Map.empty emptyEnv
          entry = parseSrc "(import lib)\n(open lib (f))"
      names (importedContractedFns entry cache') `shouldMatchList` ["f", "lib.g"]

    it "XMOD-SCOPE-INSCOPE: the hole env carries the opened import (open-import source) and its qualified name" $ do
      -- The Main.assembleCheckoutContext construction: seed the sketch env
      -- with qualified cache exports; the walk's SOpen handler adds the bare
      -- alias with SrcOpenImport provenance.
      let entry = parseSrc (T.unlines
            [ "(import lib)"
            , "(open lib)"
            , "(def-shell use [x: int] -> int (post (>= result 0)) ?rest)" ])
          sketch = runSketch GrammarCoreInversion (seedCacheEnv builtinEnv libCache)
                     entry defaultPatterns
      case sketchHoles sketch of
        [h] -> do
          fmap sbSource (Map.lookup "double" (shEnv h)) `shouldBe` Just SrcOpenImport
          Map.member "lib.double" (shEnv h) `shouldBe` True
        hs  -> expectationFailure ("expected exactly one hole, got " ++ show (length hs))

  -- RET-RESOLVE, cross-module. These three are the residue tests that decide
  -- whether the imported seed works or is inert. They found it INERT: the seed
  -- was written into 'tcRetSeed', which only 'applyRetSeed' reads, and that
  -- function reaches 'collectTopLevel' results — this module's own definitions —
  -- so a qualified key like "pred.is-big" could never match one. The seed now
  -- overrides the qualified ENV binding instead. Fixture:
  -- test/fixtures/ret-resolve-xmod/, whose consumer head is UNANNOTATED, which
  -- is what separates it from test/fixtures/fq-result-sort/consumer.llmll.
  describe "RET-RESOLVE cross-module: an imported tau_ret reaches the importing module's pass" $ do
    let fxRoot = "test/fixtures/ret-resolve-xmod"
        loadConsumer = do
          result <- loadModule GrammarCoreInversion False fxRoot [] Map.empty [] ["consumer"]
          case result of
            Left diags -> error $ "load failed: " ++ show (map diagMessage diags)
            Right (cache, _ord, env) -> pure (cache, env)

    it "RRX-1: an importing module's unannotated head resolves through the imported callee" $ do
      -- Before the env override, 'result' sorted at int while the call binder
      -- sorted at bool, so the body VC equated int with bool across a module
      -- boundary. That is the same defect FQ-RESULT-SORT-1 closed in-module.
      (cache, env) <- loadConsumer
      let stmts = meStatements env
          -- The verify path: typecheck with the cache, then feed the RESOLVED
          -- map to the emitter. FQRS-9 above passes Map.empty because the sort
          -- it asserts rides on 'meRetTypes'; 'result' needs this map.
          (_rpt, retTypes) =
            typeCheckWithCacheRet GrammarCoreInversion cache builtinEnv stmts
      er <- emitFixpointWithCache (EmitOptions True Nothing Set.empty False)
              (fxRoot ++ "/consumer.llmll") cache retTypes stmts
      let fq = erFQText er
      fq `shouldSatisfy`    T.isInfixOf "result : { v : bool | true }"
      fq `shouldNotSatisfy` T.isInfixOf "result : { v : int | true }"
      fq `shouldSatisfy`    T.isInfixOf "_bv_call_is_big_0 : { v : bool"

    it "RRX-2: the seed is required, not optional" $ do
      -- The negative control. Same statements, same environment, and the ONLY
      -- difference is an empty cross-module seed. 'h' must stay a bare wildcard,
      -- which is what it did on every build before this repair. Without this
      -- cell RRX-1 would pass just as well against an inert seed, because the
      -- call binder's sort rides across on 'meRetTypes' either way (FQRS-9).
      (cache, env) <- loadConsumer
      let stmts = meStatements env
          seedOf = Map.foldrWithKey qual Map.empty
          qual path menv acc =
            let prefix = T.intercalate "." path <> "."
            in Map.union (Map.mapKeys (prefix <>) (meRetTypes menv)) acc
          envSeed = seedCacheEnv builtinEnv cache
          -- The pre-pass map, written by hand rather than taken from
          -- 'typeCheckWithCacheRet'. That entry point RUNS the pass, so feeding
          -- its output back in would start both arms from an already-resolved
          -- map, SC1 would hold it fixed, and the control would pass for the
          -- wrong reason. This is what 'recordRetType' writes before any round.
          m0 = Map.fromList [("h", TVar "?")]
          runWith sd = resolveRetTypes GrammarCoreInversion False envSeed
                         builtinAliases Map.empty sd stmts m0
      Map.lookup "h" (runWith (seedOf cache)) `shouldBe` Just TBool
      Map.lookup "h" (runWith Map.empty)      `shouldSatisfy` maybe False isBareWildcard

    it "RRX-3: the pass does not make the importing module's checker stronger" $ do
      -- SC2' across a module boundary. 'meExports' is built by 'Module.toExport'
      -- from the RAW annotation, and the override is scoped to the pass's own
      -- rounds, so nothing the pass resolves may reach what this module exports
      -- or what it accepts.
      (_cache, env) <- loadConsumer
      Map.lookup "h" (meExports env) `shouldSatisfy` maybe False isWildcardReturn

  -- -----------------------------------------------------------------------
  -- MAP-RET-POST-1: a post that reads a map-valued `result` must not emit a
  -- component the binder list does not declare.
  --
  -- The defect was a disagreement between two emission decisions. The post
  -- reflects `result` through the split map encoding off THIS function's
  -- declared return type, which is concrete. The result binder follows the
  -- CALL-RESULT MARKER's sort, which is FQInt whenever the callee's map return
  -- carries an unresolved key: an unannotated `(map-empty)`-rooted body
  -- resolves tau_ret to map[k$1,int], `syntEncodableMapTy` refuses a
  -- non-concrete key, and `typeToSort` has no TMap clause. The constraint then
  -- read `Map_select result$val` with no bind for it, and liquid-fixpoint
  -- answered `Constraint with free vars [result_val]` with exit 1 instead of a
  -- verdict.
  --
  -- The repair routes that residue to the fallback channel whole, per
  -- LLMLL.md §5.3.3's exact-reflection rule. It does NOT emit the binders: the
  -- key sort is undetermined, so a binder would have to guess between
  -- (Map_t int int) and (Map_t Str int).
  --
  -- Files: test/fixtures/map-ret-post/{lib,use,lib_ann,use_ann}.llmll.
  -- -----------------------------------------------------------------------
  describe "MAP-RET-POST-1: a map-valued result read in a post never leaves a component unbound" $ do
    let mrpRoot = "test/fixtures/map-ret-post"
        -- The real verify path: load, typecheck WITH the cache (so the imported
        -- tau_ret is carried), then feed the resolved map to the emitter. The
        -- retTypes map is not optional here: the whole defect rides on what
        -- tau_ret resolves to, so Map.empty would test a different program.
        emitMrp entry = do
          result <- loadModule GrammarCoreInversion False mrpRoot [] Map.empty [] [entry]
          case result of
            Left diags -> error $ "load failed: " ++ show (map diagMessage diags)
            Right (cache, _ord, env) -> do
              let stmts = meStatements env
                  (_rpt, retTypes) =
                    typeCheckWithCacheRet GrammarCoreInversion cache builtinEnv stmts
              emitFixpointWithCache (EmitOptions True Nothing Set.empty False)
                (mrpRoot ++ "/" ++ T.unpack entry ++ ".llmll") cache retTypes stmts

    it "MRP-1: the witness emits no constraint naming an unbound result component" $ do
      -- The assertion the row asks for, stated over the artifact rather than
      -- over an exit status: if `result_val` appears anywhere in the .fq, a
      -- `bind` for it must appear too. This holds whichever way the emitter
      -- decides, so it does not encode today's choice of remedy.
      er <- emitMrp "use"
      let fq = erFQText er
          usesVal  = T.isInfixOf "result_val" fq
          bindsVal = T.isInfixOf "bind" fq && T.isInfixOf "result_val : {" fq
      (usesVal && not bindsVal) `shouldBe` False

    it "MRP-2: the witness falls back, and names the cause" $ do
      er <- emitMrp "use"
      erBodyFallback er `shouldContain` ["use-mk"]
      ("use-mk" `elem` erBodyFaithfulFns er) `shouldBe` False
      lookup "use-mk" (erBodyFallbackCauses er) `shouldBe` Just FallbackUnboundMapResult

    it "MRP-3: the fallback cause renders on the census's closed vocabulary" $ do
      -- scripts/fallback_census.py pins this string in KNOWN_CAUSES. A rename
      -- here without a change there reports the bucket as unknown.
      renderFallbackCause FallbackUnboundMapResult `shouldBe` "map-result-components-unbound"

    it "MRP-4: the positive control stays body-faithful and keeps its split binders" $ do
      -- The guard that the repair is not too broad. Same program, and the ONLY
      -- difference is that the callee's return is annotated, so tau_ret's key
      -- is concrete and the marker splits. This cell fails if the scope check
      -- fires on a path whose components ARE emitted.
      er <- emitMrp "use_ann"
      erBodyFaithfulFns er `shouldContain` ["use-ann"]
      ("use-ann" `elem` erBodyFallback er) `shouldBe` False
      let fq = erFQText er
      fq `shouldSatisfy` T.isInfixOf "result_has : {"
      fq `shouldSatisfy` T.isInfixOf "result_val : {"

  -- -----------------------------------------------------------------------
  -- FQ-FREEVAR-GUARD-1: no emitted constraint may name a symbol its own
  -- environment does not declare.
  --
  -- MAP-RET-POST-1 above is ONE member of this class, caught at its own
  -- emission site. This is the boundary check that catches the rest. It runs
  -- where the assembled FQFile first exists, and NOT at `addConst`: `addConst`
  -- cannot see the bind table, and cannot see `strLitConsts`, which is computed
  -- out of every constraint already collected.
  --
  -- Census, on the tracked corpus at v0.23.9 (366 files, 334 of them producing
  -- a .fq, 1519 constraints, 6862 qualifiers): the check flags NOTHING, and no
  -- log carries a solver crash of any kind. The guard is inert on everything
  -- that verifies today, so the cells below are its whole firing population.
  --
  -- Files: test/fixtures/fq-freevar-guard/{letproj,letproj_ctl,argcall,argcall_ctl}.llmll.
  -- -----------------------------------------------------------------------
  -- -----------------------------------------------------------------------
  -- B2B-X (AoC B2b step 3, XMOD-CTOR-POST-1): an imported sum the entry
  -- reaches is declared in the importer's .fq exactly as a local one (plan
  -- D3), only when reached (Q4), and a name collision across the combined
  -- declarations drops and routes (D4), never unifies.
  -- -----------------------------------------------------------------------
  describe "B2B-X: imported sums in the importer's .fq" $ do
    let parseSrc nm src = case parseTopLevel GrammarCoreInversion (nm ++ ".llmll") (T.pack src) of
          Left err -> error (show err)
          Right ss -> ss
        xLib2 = mkEnv ["lib2"] (parseSrc "lib2"
                  "(type Bt (| Ap int) (| Mu int) (| Oc))\n(def-shell mk [k: int] -> Bt (post true) (Mu k))\n")
        xNest = mkEnv ["nest"] (parseSrc "nest" "(type In (| I1 int) (| I2))\n(type Out (| O1 In) (| O2))\n")
        xLa   = mkEnv ["la"] (parseSrc "la" "(type At (| Ap int) (| Oc))\n")
        emitX envs src = emitFixpointWithCache (EmitOptions True Nothing Set.empty False)
                           "entry.llmll" (mkCache envs) Map.empty (parseSrc "entry" src)
        declOf n er = find ((== n) . ddName) (fqDataDecls (erFQFile er))

    it "B2B-X-1: a reached imported sum gets its data line, and no constructor constant" $ do
      er <- emitX [xLib2] "(def-shell f [n: int] -> Bt (post (= result Oc)) Oc)"
      let fq = erFQText er
      fq `shouldSatisfy` T.isInfixOf
        "data Bt 0 = [ | ctor_ap { ctor_ap_0 : int } | ctor_mu { ctor_mu_0 : int } | ctor_oc { }]"
      fq `shouldNotSatisfy` T.isInfixOf "constant ctor_oc"
      erBodyFaithfulFns er `shouldBe` ["f"]

    it "B2B-X-2: an entry that reaches no imported sum declares none" $ do
      er <- emitX [xLib2] "(def-shell u [n: int] -> int (post (>= result n)) (+ n 0))"
      let fq = erFQText er
      fq `shouldNotSatisfy` T.isInfixOf "data Bt"
      fq `shouldNotSatisfy` T.isInfixOf "ctor_"

    it "B2B-X-3: the reach closes over constructor fields, which take the declared sort" $ do
      -- Over `Out` only: `In` is reached through `O1`'s field alone.
      er <- emitX [xNest] "(def-shell g [n: int] -> Out (post (= result O2)) O2)"
      fmap ddName (declOf "In" er) `shouldBe` Just "In"
      (declOf "Out" er >>= lookup "O1" . ddCtors) `shouldBe` Just [FQData "In"]

    it "B2B-X-4: a local sum whose constructor prints like a reached imported one drops both" $ do
      er <- emitX [xLa] ("(type Lt (| OC) (| Lq int))\n"
                      ++ "(def-shell g [n: int] -> At (post (= result Oc)) Oc)")
      lookup "g" (erBodyFallbackCauses er) `shouldBe` Just FallbackNameCollision
      fmap ddName (declOf "At" er) `shouldBe` Nothing
      fmap ddName (declOf "Lt" er) `shouldBe` Nothing

    it "B2B-X-5: two datatype names that print alike are one collision image" $ do
      let ds = [ FQDataDecl "B-t" 0 [("Fa", [FQInt]), ("Fb", [])]
               , FQDataDecl "B_t" 0 [("Ga", [FQInt]), ("Gb", [])] ]
      fqCtorSymCollisions ds `shouldBe`
        [ ("B_t", [ CtorSymSource "B-t" "B-t" CtorSymTypeName
                  , CtorSymSource "B_t" "B_t" CtorSymTypeName ]) ]

    -- XMOD-CTOR-POST-1 part 2 (AoC B2b step 4, D5): a qualified constructor
    -- value `m.C` of a sum declared in cached module `m` resolves to `C`.
    it "B2B-X-6: a qualified and an opened constructor value translate alike" $ do
      erQ <- emitX [xLib2] "(def-shell f [n: int] -> Bt (post (= result (lib2.Mu n))) (lib2.Mu n))"
      erO <- emitX [xLib2] "(def-shell f [n: int] -> Bt (post (= result (lib2.Mu n))) (Mu n))"
      mapM_ (\er -> do
               erFQText er `shouldSatisfy` T.isInfixOf "rhs { result : Bt | result = (ctor_mu n) }"
               erFQText er `shouldNotSatisfy` T.isInfixOf "lib2"
               erBodyFaithfulFns er `shouldBe` ["f"]) [erQ, erO]

    it "B2B-X-7: only a constructor of that module, and not a bound name, is rewritten" $ do
      let qm = qualCtorMap (mkCache [xLib2])
          muN = EApp "lib2.Mu" [EVar "n"]
      Map.lookup "lib2.Zz" qm `shouldBe` Nothing
      Map.lookup "lib2.mk" qm `shouldBe` Nothing
      resolveQualCtors qm Set.empty (EApp "lib2.Zz" [EVar "n"]) `shouldBe` EApp "lib2.Zz" [EVar "n"]
      resolveQualCtors qm Set.empty (EVar "lib2.Zz") `shouldBe` EVar "lib2.Zz"
      resolveQualCtors qm Set.empty (EApp "lib2.mk" [EVar "n"]) `shouldBe` EApp "lib2.mk" [EVar "n"]
      resolveQualCtors qm Set.empty muN `shouldBe` EApp "Mu" [EVar "n"]
      resolveQualCtors qm Set.empty (EVar "lib2.Oc") `shouldBe` EVar "Oc"
      -- The binder guard: with `Mu` bound, `lib2.Mu` is left alone, as is a
      -- `let`-bound `Oc` for `lib2.Oc`.
      resolveQualCtors qm (Set.singleton "Mu") muN `shouldBe` muN
      resolveQualCtors qm Set.empty (ELet [(PVar "Oc", Nothing, EVar "n")] (EVar "lib2.Oc"))
        `shouldBe` ELet [(PVar "Oc", Nothing, EVar "n")] (EVar "lib2.Oc")

    -- SCRUT-IMPORTED-TAG-1 (AoC B2b step 5): a match on a value of a reached
    -- imported sum gets the is$ tester facts and the path-local links, as a
    -- local sum does (B2A-IF-1, SUR-1). Kept beside B2B-X for its cache.
    let itBindLines er pfx = [ l | l <- T.lines (erFQText er)
                                 , ("bind" : _ : nm : _) <- [T.words l]
                                 , pfx `T.isPrefixOf` nm ]
        itFreevar er = [ d | d <- erDiagnostics er, "W-FQ-FREEVAR" `T.isInfixOf` T.pack (show d) ]
    it "B2B-IT-1: a match on a let-bound imported constructor links its tag with is$ testers" $ do
      er <- emitX [xLib2] ("(def-shell f [n: int] -> int (post (>= result 0)) "
                           ++ "(let [[y (Mu 2)]] (match y ((Oc) (- 0 1)) (_ 0))))")
      let facts = itBindLines er "_bv_tagfact_"
      facts `shouldSatisfy` any (T.isInfixOf "is$ctor_oc")
      facts `shouldSatisfy` any (T.isInfixOf "is$ctor_mu")
      erBodyFaithfulFns er `shouldBe` ["f"]

    it "B2B-IT-2: a payload link on an imported let-bound value in one if branch rides the tag fact" $ do
      er <- emitX [xLib2] ("(def-shell f [n: int] -> int (post (>= result 0)) "
                           ++ "(if (> n 0) (let [[y (Mu n)]] (match y ((Mu a) a) (_ (- 0 1)))) 0))")
      let facts = itBindLines er "_bv_tagfact_"
      facts `shouldSatisfy` any (\l -> "_bv_y_" `T.isInfixOf` l && "(ctor_mu _bv_a_" `T.isInfixOf` l)
      filter (T.isInfixOf "_bv_y_") (itBindLines er "_bv_a_") `shouldBe` []
      itFreevar er `shouldBe` []
      erBodyFaithfulFns er `shouldBe` ["f"]

  describe "FQ-FREEVAR-GUARD-1: an emitted constraint names only what its environment declares" $ do
    let ffgRoot = "test/fixtures/fq-freevar-guard"
        emitFfg entry = do
          result <- loadModule GrammarCoreInversion False ffgRoot [] Map.empty [] [entry]
          case result of
            Left diags -> error $ "load failed: " ++ show (map diagMessage diags)
            Right (cache, _ord, env) -> do
              let stmts = meStatements env
                  (_rpt, retTypes) =
                    typeCheckWithCacheRet GrammarCoreInversion cache builtinEnv stmts
              emitFixpointWithCache (EmitOptions True Nothing Set.empty False)
                (ffgRoot ++ "/" ++ T.unpack entry ++ ".llmll") cache retTypes stmts
        -- Hand-built files for the unit cells. A test that only ran the two
        -- witnesses would pass for a check that fires on their exact shape and
        -- nothing else, so the exemptions and the closure get their own cells.
        ffgReft p    = FQReft "v" FQInt p
        ffgBind i n p = FQBind i n (ffgReft p)
        ffgCon i env l r = FQConstraint i env (ffgReft l) (ffgReft r) []

    it "FFG-1: neither witness leaves a free symbol in the file that is written" $ do
      -- Stated over the artifact, and not over an exit status, so it holds
      -- whichever remedy the emitter chooses. Both cells crashed the solver
      -- before the guard: `[s]` three times for letproj, and `[s]` three times
      -- plus `[_bv_p_1]` once for argcall.
      erL <- emitFfg "letproj"
      fqFreeSymbols arrayTheorySyms (erFQFile erL) `shouldBe` []
      erA <- emitFfg "argcall"
      fqFreeSymbols arrayTheorySyms (erFQFile erA) `shouldBe` []

    it "FFG-2: the let-projection witness is body-faithful (PAIR-PROJ-LET-1)" $ do
      -- This cell asserted the OPPOSITE until PAIR-PROJ-LET-1 shipped. The
      -- free symbol was never a defect in the constraint; the parameter simply
      -- had no binder, because 'isScalarLike' admits no pair. The binder now
      -- exists and the three body constraints discharge.
      er <- emitFfg "letproj"
      erBodyFaithfulFns er `shouldContain` ["pick"]
      ("pick" `elem` erBodyFallback er) `shouldBe` False
      lookup "pick" (erBodyFallbackCauses er) `shouldBe` Nothing

    it "FFG-3: the fallback cause renders on the census's closed vocabulary" $ do
      -- scripts/fallback_census.py pins this string in KNOWN_CAUSES. A rename
      -- here without a change there reports the bucket as unknown.
      renderFallbackCause FallbackUnboundSymbols `shouldBe` "constraint-symbols-unbound"

    it "FFG-4: the control is never credited to this guard, and leaves no free symbol" $ do
      -- Same program without the `let`. It fell back on `match` (FallbackBody)
      -- before the guard existed, so crediting this guard with it would be a
      -- false positive of the test rather than of the check. Since AoC B2b
      -- step 7 (SCRUT-CALL-ENUM-1) a match on an application scrutinee is
      -- lowered, so the control is body-faithful (its post `>= 0` holds on all
      -- three arms; the `>= 1` twin is refuted). The cell keeps its point: the
      -- guard never routes this function, and the file names only what it
      -- declares.
      er <- emitFfg "letproj_ctl"
      lookup "pick" (erBodyFallbackCauses er) `shouldNotBe` Just FallbackUnboundSymbols
      erBodyFaithfulFns er `shouldContain` ["pick"]
      fqFreeSymbols arrayTheorySyms (erFQFile er) `shouldBe` []

    it "FFG-5: the call-result witness reaches a verdict and keeps its call-pre (CALL-PRE-ARGCALL-1)" $ do
      -- This cell asserted a route to fallback until PAIR-PROJ-LET-1 shipped.
      -- BOTH free symbols went with the one binder, which is the answer to the
      -- question CALL-PRE-ARGCALL-1 asked: `s` was the symbol its own remedy
      -- kept moving the crash to, and the param binder declares it.
      --
      -- `dispatch` now emits a call-pre constraint that liquid-fixpoint
      -- REFUTES, and the refutation is correct. `ctl-of` is a contract-free
      -- `def-shell`, so nothing links its opaque result to `(pair2_1 s)` and
      -- the caller cannot prove `tag-code`'s precondition. Measured on the
      -- artifact: supply that link by hand and all four constraints are SAFE.
      er <- emitFfg "argcall"
      erBodyFaithfulFns er `shouldContain` ["dispatch"]
      lookup "dispatch" (erBodyFallbackCauses er) `shouldBe` Nothing
      erCallPreFns er `shouldContain` ["dispatch"]
      -- No free symbol survives, so the guard emits no warning here.
      let msgs = map diagMessage (erDiagnostics er)
      msgs `shouldSatisfy` all (not . T.isInfixOf "W-FQ-FREEVAR")

    it "FFG-6: the call-result control stays body-faithful and keeps its call-pre" $ do
      -- The cell that fails if the guard is too broad. It names a datatype
      -- constructor, a selector and a refinement's own bound variable, and it
      -- must reach a verdict.
      er <- emitFfg "argcall_ctl"
      erBodyFaithfulFns er `shouldContain` ["dispatch"]
      ("dispatch" `elem` erBodyFallback er) `shouldBe` False
      erCallPreFns er `shouldContain` ["dispatch"]

    it "FFG-7: a free symbol in the goal is reported" $ do
      let f = emptyFQFile
                { fqBinds       = [ffgBind 0 "x" FQTrue]
                , fqConstraints = [ffgCon 0 [0]
                                    (FQBinPred FQEq (FQVar "x") (FQVar "y")) FQTrue] }
      fqFreeSymbols arrayTheorySyms f `shouldBe` [(0, ["y"])]

    it "FFG-8: a free symbol reachable ONLY through an environment binder is reported" $ do
      -- The shape of letproj.llmll, reduced. The goal names `x`, `x` is bound,
      -- and `x`'s own refinement names `y`, which nothing binds. A check that
      -- reads the constraint's two refinements alone returns [] here, and
      -- misses six of the seven constraints the two witnesses crashed on.
      let f = emptyFQFile
                { fqBinds       = [ffgBind 0 "x" (FQBinPred FQEq (FQVar "v") (FQVar "y"))]
                , fqConstraints = [ffgCon 0 [0] (FQVar "x") FQTrue] }
      fqFreeSymbols arrayTheorySyms f `shouldBe` [(0, ["y"])]

    it "FFG-9: a binder the constraint's own env omits is reported, though the file declares it" $ do
      -- The call-pre half. Bind 1 exists and carries the name, but constraint 0
      -- does not list it, and per-constraint scope is what the solver reads.
      let f = emptyFQFile
                { fqBinds       = [ffgBind 0 "a" FQTrue, ffgBind 1 "b" FQTrue]
                , fqConstraints = [ffgCon 0 [0] (FQVar "b") FQTrue] }
      fqFreeSymbols arrayTheorySyms f `shouldBe` [(0, ["b"])]

    it "FFG-10: declared constants, datatype symbols, theory symbols and the reft's own variable are in scope" $ do
      -- Each of these four exemptions was measured on the tracked corpus. Drop
      -- the theory symbols and the check flags 112 constraints across 39 files;
      -- drop the constants, 44 across 19; drop the datatype symbols, 85 across
      -- 31; drop the reft's own variable, 315 across 105. Every one of those
      -- functions verifies today, so a missing exemption demotes it.
      let f = emptyFQFile
                { fqConstants   = [FQConstant "bytesLen" [FQArr FQInt FQInt] FQInt]
                , fqDataDecls   = [FQDataDecl "Ctl" 0 [("Ran", []), ("Pair", [FQInt])]]
                , fqBinds       = [ffgBind 0 "b" FQTrue]
                , fqConstraints =
                    [ ffgCon 0 [0]
                        (FQAnd [ FQApp "bytesLen"    [FQVar "b"]
                               , FQApp "Map_select"  [FQVar "b", FQLit 0]
                               , FQApp "Map_store"   [FQVar "b", FQLit 0, FQLit 1]
                               , FQApp "Map_default" [FQVar "b"]
                               , FQBinPred FQEq (FQVar "v") (FQApp "ctor_ran" [])
                               , FQApp "ctor_pair_0" [FQVar "b"] ])
                        (FQBinPred FQEq (FQVar "v") (FQVar "b")) ] }
      fqFreeSymbols arrayTheorySyms f `shouldBe` []

    -- ---------------------------------------------------------------------
    -- PAIR-PROJ-LET-1: the parameter binder that closes the two witnesses.
    --
    -- The measurement the row demanded, run before any code was written, is
    -- what these cells pin. A hand-built .fq without a bind for `s` reproduced
    -- `Constraint with free vars [s]` and exit 1; the same file with
    -- `bind s : { v : (Pair2 int int) | true }` returned `Safe (3 constraints
    -- checked)`; and the same file again with a wrong third arm returned
    -- `Unsafe` on the arm's own constraint, so the discharge is discriminating
    -- and not vacuous. A binder at `(Pair2 int Ctl)` instead crashed with
    -- `Elaborate fails on v == pair2_1 s`, which is why the sort is not a free
    -- choice.
    -- ---------------------------------------------------------------------
    it "PPB-1: the witness's constraints SURVIVE, and the file names only what it declares" $ do
      -- FFG-1 passes on a file whose constraints were WITHDRAWN, so on its own
      -- it cannot tell a repair from a retreat. This cell is the difference.
      er <- emitFfg "letproj"
      let f = erFQFile er
      length (fqConstraints f) `shouldBe` 3
      fqFreeSymbols arrayTheorySyms f `shouldBe` []

    it "PPB-2: the pair param binds at its applied product sort" $ do
      er <- emitFfg "letproj"
      let sBind = find ((== "s") . bindName) (fqBinds (erFQFile er))
      fmap (reftSort . bindReft) sBind
        `shouldBe` Just (FQDataApp "Pair2" [FQInt, FQInt])

    it "PPB-3: an admissible payload-sum component takes the ALIAS-AWARE sort" $ do
      -- The regression pin for the second half of the patch. `typeToSort`
      -- collapses Box to int and would give `(Pair2 int int)` here, while the
      -- RESULT binder and `qualSortMap` carry `(Pair2 int Box)`. Two sorts for
      -- one type in one file is a sort-error crash, not a free-symbol one.
      er <- emitFfg "boxpair"
      let sBind = find ((== "s") . bindName) (fqBinds (erFQFile er))
      fmap (reftSort . bindReft) sBind
        `shouldBe` Just (FQDataApp "Pair2" [FQInt, FQData "Box"])

    it "PPB-4: a NON-sortable pair component still falls back, and binds nothing" $ do
      -- `Tree` is recursive, so `admissibleDatatype` refuses it and
      -- `sortableComponent` reports the component as non-sortable. The
      -- widening must not reach past that filter: `sigPairUnsafe` routes the
      -- whole function through the unchanged `contractSigGuardsBlock`.
      er <- emitFfg "unsortpair"
      erBodyFallback er `shouldContain` ["depth-of"]
      ("depth-of" `elem` erBodyFaithfulFns er) `shouldBe` False
      find ((== "s") . bindName) (fqBinds (erFQFile er)) `shouldBe` Nothing

    it "PPB-5: the pair binder carries NO tag domain" $ do
      -- `nullaryEnumArity` returns Nothing for a pair, so the reft is FQTrue.
      -- A `0 <= v <= n-1` domain on a `(Pair2 ...)`-sorted binder would be
      -- ill-sorted, and this cell fails if that function ever descends a pair.
      er <- emitFfg "letproj"
      let sBind = find ((== "s") . bindName) (fqBinds (erFQFile er))
      fmap (reftPred . bindReft) sBind `shouldBe` Just FQTrue

    it "PPB-6: a non-pair param is untouched, sort and domain both" $ do
      -- The same file carries `tag-code [p: Ctl]`. A nullary enum keeps FQInt
      -- and keeps its int-tag domain, which is what makes the emitted .fq
      -- byte-identical for every function that has no pair param.
      er <- emitFfg "argcall"
      let pBind = find ((== "p") . bindName) (fqBinds (erFQFile er))
      fmap (reftSort . bindReft) pBind `shouldBe` Just FQInt
      fmap (reftPred . bindReft) pBind
        `shouldBe` Just (FQAnd [ FQBinPred FQGe (FQVar "v") (FQLit 0)
                               , FQBinPred FQLe (FQVar "v") (FQLit 2) ])

    it "PPB-7: every constraint of the witness carries the pair binder in its own env" $ do
      -- Per-constraint scope is what the solver reads, and it is what
      -- FQ-FREEVAR-GUARD-1 checks. A binder that exists in the file but sits
      -- outside a constraint's env is the CALL-PRE-ARGCALL-1 shape, so this
      -- cell states the requirement over the env rather than over the file.
      er <- emitFfg "letproj"
      let f  = erFQFile er
          sid = fmap bindId (find ((== "s") . bindName) (fqBinds f))
      case sid of
        Nothing   -> expectationFailure "letproj emitted no bind named 's'"
        Just sid' ->
          map (elem sid' . conEnv) (fqConstraints f) `shouldBe` [True, True, True]

    -- ---------------------------------------------------------------------
    -- ADT-CYCLE-TLIST / ADT-CARRIER-COLLAPSE-1: a datatype recursive only
    -- through a carrier.
    --
    -- `LLMLL.md` §5.3.3 says such a type is NOT caught by `admissibleDatatype`,
    -- does not need to be, and may be CARRIED opaquely through a verified
    -- function. That sentence grants a capability, and these cells are what
    -- guard it. Each assertion below was measured on the compiler before it was
    -- written, and two of them contradicted the first draft of their own
    -- fixture.
    --
    -- Files: test/fixtures/adt-carrier/*.llmll.
    -- ---------------------------------------------------------------------
    describe "ADT-CARRIER: a datatype recursive only through a carrier" $ do
      let acrRoot = "test/fixtures/adt-carrier"
          emitAcr entry = do
            result <- loadModule GrammarCoreInversion False acrRoot [] Map.empty [] [entry]
            case result of
              Left diags -> error $ "load failed: " ++ show (map diagMessage diags)
              Right (cache, _ord, env) -> do
                let stmts = meStatements env
                    (_rpt, retTypes) =
                      typeCheckWithCacheRet GrammarCoreInversion cache builtinEnv stmts
                emitFixpointWithCache (EmitOptions True Nothing Set.empty False)
                  (acrRoot ++ "/" ++ T.unpack entry ++ ".llmll") cache retTypes stmts
          -- The `Node` field sorts of the emitted `Tree` declaration.
          -- `ddCtors` keys on the SOURCE constructor name; the `ctor_` prefix
          -- and the lowercasing are applied by `emitFQFile` at render time, so
          -- the `.fq` text says `ctor_node` and the IR says `Node`. FFG-10
          -- already demonstrates this with `[("Ran", []), ("Pair", [FQInt])]`.
          nodeFields er =
            find ((== "Tree") . ddName) (fqDataDecls (erFQFile er))
              >>= lookup "Node" . ddCtors

      it "ACR-1: a list-recursive type is CARRIED through a body-faithful function" $ do
        -- The cell that pins the §5.3.3 sentence. Without it the spec grants a
        -- capability that nothing guards.
        er <- emitAcr "carry-list"
        erBodyFaithfulFns er `shouldContain` ["take-first"]
        lookup "take-first" (erBodyFallbackCauses er) `shouldBe` Nothing
        let sBind = find ((== "s") . bindName) (fqBinds (erFQFile er))
        fmap (reftSort . bindReft) sBind
          `shouldBe` Just (FQDataApp "Pair2" [FQInt, FQData "Tree"])

      it "ACR-2: the list payload lowers to the OPAQUE carrier, which is what severs the cycle" $ do
        -- `Lst` is uninterpreted, so the emitted declaration is acyclic and no
        -- defining equation exists for the solver to unfold. This is the
        -- mechanism §5.3.3 now names, stated over the artifact.
        er <- emitAcr "carry-list"
        nodeFields er `shouldBe` Just [FQList]

      it "ACR-3: matching the recursive arm falls back, and the FIREWALL is the cause" $ do
        -- `admissiblePayload` admits int, bool and string only. This cell fails
        -- if that refusal ever widens to a list payload, which would put the
        -- recursion inside the fragment.
        er <- emitAcr "match-list"
        lookup "depth" (erBodyFallbackCauses er) `shouldBe` Just FallbackBody
        lookup "depth" (erFallbackConstructs er) `shouldBe` Just ["match-payload-sort"]

      it "ACR-4: constructing the recursive arm falls back on the GUARD, not the firewall" $ do
        -- MEASURED, and it contradicted this fixture's first draft. The cause is
        -- `constraint-symbols-unbound`: emission names a symbol the constraint's
        -- own environment does not declare, and FQ-FREEVAR-GUARD-1 withdraws the
        -- body VC. The construction path is closed by a guard catching a
        -- malformed constraint, not by a designed firewall. That is the same
        -- accident that masked `carry-list` before v0.23.11.
        er <- emitAcr "build-list"
        lookup "mk" (erBodyFallbackCauses er) `shouldBe` Just FallbackUnboundSymbols

      it "ACR-5: a PAIR carrier collapses the recursive component to int" $ do
        -- ADT-CARRIER-COLLAPSE-1. The field sort says `(Pair2 int int)` while a
        -- reflected constructor term over that payload would carry `Tree`.
        er <- emitAcr "collapse-pair"
        nodeFields er `shouldBe` Just [FQDataApp "Pair2" [FQInt, FQInt]]

      it "ACR-6: a Result carrier collapses it too, inside a file that VERIFIES" $ do
        -- The sharper half. This body constructs the nullary arm only, so the
        -- function is body-faithful and the collapsed field sort ships in a file
        -- that verifies. The collapse is latent, not absent.
        er <- emitAcr "collapse-result"
        nodeFields er `shouldBe` Just [FQInt]
        erBodyFaithfulFns er `shouldContain` ["mk"]

      it "ACR-7: the collapse stays unreachable, now on a designed firewall" $ do
        -- Nothing reads the collapsed sort because this function falls back.
        -- Until AoC B2b it fell back on the FREEVAR guard (the nullary `Leaf`
        -- printed as a free symbol), an accident. UPPER-BINDER-VERIFY-1 repaired
        -- that symbol and opened the path (a solver stop, "Cannot unify int with
        -- Tree"), so the path now closes on the ADT-CARRIER-COLLAPSE-1 firewall
        -- ('carrierCollapsedCtors'): a constraint that builds a constructor
        -- whose declared field sort is collapsed routes its function to
        -- fallback, with the construct `ctor-carrier-collapse`.
        er <- emitAcr "collapse-pair"
        ("mk" `elem` erBodyFaithfulFns er) `shouldBe` False
        lookup "mk" (erBodyFallbackCauses er) `shouldBe` Just FallbackBody
        lookup "mk" (erFallbackConstructs er) `shouldBe` Just ["ctor-carrier-collapse"]

      -- ACR-8 to ACR-10 close the residue ACR-1..ACR-7 left. Those seven cells
      -- cover matching on an OPAQUE carrier (ACR-3) and constructing through a
      -- pair carrier (ACR-7). Three combinations had no cell, and the row's own
      -- Next Action asks for construction AND matching on a TRANSPARENT carrier.
      -- Each assertion below was measured on the v0.23.13 binary first.
      --
      -- The two causes are different and the difference is the point. Matching
      -- closes on the `admissiblePayload` FIREWALL, which is a designed refusal.
      -- Constructing closes on the `FQ-FREEVAR-GUARD-1` GUARD, which is an
      -- accident. A cell that asserted only "it falls back" would miss that.

      it "ACR-8: matching a PAIR-carrier recursive arm falls back on the firewall" $ do
        -- Two halves in one cell, because the row's claim is that the collapse
        -- is PRESENT and UNREAD. Asserting the fallback without the field sort
        -- would pass on a file where the collapse had been repaired, and
        -- asserting the field sort without the fallback would not say the path
        -- is closed.
        er <- emitAcr "match-pair"
        nodeFields er `shouldBe` Just [FQDataApp "Pair2" [FQInt, FQInt]]
        lookup "depth" (erBodyFallbackCauses er) `shouldBe` Just FallbackBody
        lookup "depth" (erFallbackConstructs er) `shouldBe` Just ["match-payload-sort"]

      it "ACR-9: matching a Result-carrier recursive arm falls back the same way" $ do
        -- The sharper carrier: the component collapses all the way to `int`, so
        -- the declaration carries no trace of `Tree` at all.
        er <- emitAcr "match-result"
        nodeFields er `shouldBe` Just [FQInt]
        lookup "depth" (erBodyFallbackCauses er) `shouldBe` Just FallbackBody
        lookup "depth" (erFallbackConstructs er) `shouldBe` Just ["match-payload-sort"]

      it "ACR-10: constructing through a Result carrier falls back on the FIREWALL" $ do
        -- ACR-7's missing sibling, and it matters because ACR-6 shows a
        -- Result-carrier file that VERIFIES. The difference between the two is
        -- which arm the body constructs: ACR-6's `mk` builds the nullary arm and
        -- is body-faithful, this one builds the recursive arm and is not.
        --
        -- Until AoC B2b the free symbol the FREEVAR guard named was `Leaf`, the
        -- NULLARY constructor, so the path closed by accident. UPPER-BINDER-
        -- VERIFY-1 printed `Leaf` and opened it; the ADT-CARRIER-COLLAPSE-1
        -- firewall now closes it by design, on the collapsed `Node` field.
        er <- emitAcr "build-result"
        nodeFields er `shouldBe` Just [FQInt]
        ("mk" `elem` erBodyFaithfulFns er) `shouldBe` False
        lookup "mk" (erBodyFallbackCauses er) `shouldBe` Just FallbackBody
        lookup "mk" (erFallbackConstructs er) `shouldBe` Just ["ctor-carrier-collapse"]

      where
        isWildcardReturn (TFn _ r) = isBareWildcard r
        isWildcardReturn _         = False
