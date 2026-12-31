{-# LANGUAGE OverloadedStrings #-}
-- | VERDICT-FIXES-2: wrong verdicts that are not false proofs. The witnesses
-- through @llmll verify@ are @scripts/tests/test_verdict_fixes_2_a1.py@ and its
-- siblings, one file per step.
module VerdictFixes2Spec (verdictFixes2Spec) where

import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T
import Control.Exception (bracket)
import System.Directory (createDirectory, findExecutable, getPermissions, getTemporaryDirectory, removeDirectoryRecursive, removeFile, setOwnerWritable, setPermissions, writable)
import System.IO (hClose, openTempFile)
import Test.Hspec

import LLMLL.DiagnosticFQ (ConstraintOrigin(..), FQVerifyResult(..))
import LLMLL.Emit.Tag (ClauseTag(..))
import LLMLL.EvidenceKey (evidenceKeys, moduleKeyEnv)
import LLMLL.FixpointEmit (EmitOptions(..), EmitResult(..), emitFixpointWith)
import LLMLL.FixpointIR
import LLMLL.Module (buildModuleEnv)
import LLMLL.PBT (canonicalPropBodyHash)
import LLMLL.Parser (parseTopLevel)
import LLMLL.ProductRecheck
import LLMLL.Syntax
import LLMLL.TrustReport (TrustReport(..), buildTrustReport, checkCacheEvidence)
import LLMLL.TypeCheck (emptyEnv)
import LLMLL.VerifiedCache (demotePositiveRecords, loadVerified, saveVerified, saveVerifiedWithAxioms, verifiedPath)

emitSrc :: Text -> IO EmitResult
emitSrc = emitFixpointWith (EmitOptions True Nothing Set.empty False) "vf2.llmll" . parsed

parsed :: Text -> [Statement]
parsed src = case parseTopLevel GrammarCoreInversion "<verdict-fixes-2>" src of
  Left err    -> error ("parse failed: " <> show err)
  Right stmts -> stmts

-- | A cache of @dep@ and @lib@. The sidecar of @lib@ holds a tested record of
-- @inc@: its evidence key is live, and its witness has the hash of the given
-- property body.
libCache :: Text -> Expr -> ModuleCache
libCache check witness = Map.fromList [(["dep"], dep), (["lib"], lib)]
  where
    env path src = buildModuleEnv path (parsed src) Map.empty emptyEnv
    dep  = env ["dep"] "(def-shell dbl [x: int] -> int (post (>= result x)) (+ x 1))"
    lib0 = env ["lib"] (T.unlines
      ["(import dep)", "(def-shell inc [x: int] -> int (post (> result x)) (+ x 1))", check])
    key  = Map.lookup "inc" (evidenceKeys (moduleKeyEnv (Map.singleton ["dep"] dep) lib0) False (meStatements lib0))
    er   = EvidenceRecord (DLTested 100) False Nothing [PbtWitness (canonicalPropBodyHash witness) "p" key]
             False Nothing Nothing False Nothing False []
    lib  = lib0 { meContractStatus = Map.singleton "inc" (ContractStatus Nothing (Just er) []) }

-- | The level of @inc@ after the load check, and the staleness list of a report
-- on a file that imports @lib@.
importedInc :: ModuleCache -> (Maybe DisplayLevel, [Text])
importedInc cache0 =
  ( Map.lookup ["lib"] cache >>= Map.lookup "inc" . meContractStatus >>= fmap erDisplayLevel . csPost
  , trStaleDowngrades (buildTrustReport cache (parsed "(import lib)") Map.empty) )
  where cache = checkCacheEvidence cache0

-- | The body-post constraints of @f@ in path order: then, else.
postsOf :: EmitResult -> [FQConstraintId]
postsOf er = [ i | (i, o) <- Map.toAscList (erConstraintTable er), coFunction o == "f"
                 , ClauseBodyPost _ <- [coClause o] ]

-- | @f@ divides where @d >= 1@ and calls @h@ elsewhere. The call gives -1
-- there, and only its post says so.
branchSrc :: Text -> Text -> Text
branchSrc pre thenE = T.unlines
  [ "(module b (export f)"
  , "  (def up [n: int] -> int (post (>= result n)) (+ n 1))"
  , "  (def-shell h [x: int d: int] -> int"
  , "    (post (and (or (>= d 1) (= result (- 0 1))) (or (< d 1) (= result (/ x d)))))"
  , "    (if (>= d 1) (/ x d) (- 0 1)))"
  , "  (def-shell f [x: int d: int] -> int (pre " <> pre <> ") (post (>= result 0))"
  , "    (if (>= d 1) " <> thenE <> " (h x d))))" ]

-- | A new empty folder under the temporary root.
freshDir :: IO FilePath
freshDir = do
  tmp <- getTemporaryDirectory
  (name, h) <- openTempFile tmp "vf2-a4"
  hClose h
  removeFile name
  createDirectory name
  pure name

positive :: FQPred
positive = FQBinPred FQGe (FQVar "d") (FQLit 1)

verdictFixes2Spec :: Spec
verdictFixes2Spec = describe "VERDICT-FIXES-2" $ do
  describe "A1 DIV-BRANCH-REFUTE-1: a divisor is positive only where it was proved" $ do
    let query src pick = do
          er <- emitSrc src
          let posts = postsOf er
              c     = pick posts
          length posts `shouldBe` 2
          let proved = provedDivisors er (FQUnsafe [c]) "f"
          proved `shouldSatisfy` (not . Set.null)
          either (fail . T.unpack) pure (buildQueryWith proved er c)
        holds h d = evalPred (Model (Map.fromList [("d", VInt d), ("x", VInt 0)]) Map.empty) h
    it "VF2-A1-1 the branch that did not prove it gets an implication that a negative divisor satisfies" $ do
      q <- query (branchSrc "(>= x 0)" "(/ x d)") last
      qHyps q `shouldSatisfy` notElem positive
      [ holds h (-1) | h@(FQImplies _ _) <- qHyps q ] `shouldBe` [Right (VBool True)]
    it "VF2-A1-2 the branch that proved it assumes d >= 1 itself" $ do
      q <- query (branchSrc "(>= x 0)" "(/ x d)") head
      last (qHyps q) `shouldBe` positive
    it "VF2-A1-3 a conjunct about a call of the other branch is dropped, and the guard stays" $ do
      q <- query (branchSrc "(>= x 0)" "(/ (up x) d)") last
      filter ("up" `T.isInfixOf`) (map fst (qVars q)) `shouldBe` []
      [ holds h (-1) | h@(FQImplies _ _) <- qHyps q ] `shouldBe` [Right (VBool True)]
    it "VF2-A1-4 a failure at a divisor below 1 is found when 0 is a possible divisor too" $ do
      mz3 <- findExecutable "z3"
      case mz3 of
        Nothing -> pendingWith "z3 not installed"
        Just z3 -> do
          er <- emitSrc (branchSrc "(>= x 0)" "(/ x d)")
          let c = last (postsOf er)
          (cleared, answers) <- recheckProducts (Just z3) er (FQUnsafe [c])
          cleared `shouldBe` Set.singleton c
          [ d < 0 | (_, RValidated vs) <- answers, ("d", VInt d) <- vs ] `shouldBe` [True]
  describe "A2 XMOD-PBT-STALE-1: an imported tested record needs a live property" $ do
    let propOf src = case [ propBody p | SCheck p <- parsed src ] of
          b : _ -> b
          []    -> error "no check block"
        solo = "(check \"p\" (for-all [x: int] (> (inc x) x)))"
    it "VF2-A2-1 the load check lowers a record with no live property, and the report still names it" $ do
      importedInc (libCache solo (propOf solo)) `shouldBe` (Just (DLTested 100), [])
      let (level, stale) = importedInc (libCache "" (propOf solo))
      level `shouldBe` Just DLAsserted
      map (T.isPrefixOf "lib.inc.post was previously tested by property \"p\"") stale `shouldBe` [True]
    it "VF2-A2-2 a live property that names an import qualified matches the hash `llmll test` writes" $ do
      let body f = "(check \"p\" :subject inc (for-all [x: int] (or (> (inc x) x) (> (" <> f <> " x) x))))"
      importedInc (libCache (body "dep.dbl") (propOf (body "dbl"))) `shouldBe` (Just (DLTested 100), [])
  describe "A4 SIDECAR-WRITE-FAIL-1: a sidecar that cannot be written is a value" $
    it "VF2-A4-1 the save and the demotion return the I/O error, and the demotion names the records it left" $
      bracket freshDir removeDirectoryRecursive $ \dir -> do
        let fp       = dir <> "/g.llmll"
            verified = EvidenceRecord (DLVerified "liquid-fixpoint") True Nothing [] False Nothing Nothing False Nothing False []
            statuses = Map.singleton "f" (ContractStatus Nothing (Just verified) [])
            failed   = either (const True) (const False)
        saveVerifiedWithAxioms (dir <> "/absent/g.llmll") statuses [] Map.empty >>= (`shouldSatisfy` failed)
        saveVerified (dir <> "/absent/g.llmll") statuses `shouldThrow` anyIOException
        saveVerifiedWithAxioms fp statuses [] Map.empty >>= (`shouldSatisfy` (not . failed))
        let path = verifiedPath fp
        perms <- getPermissions path
        setPermissions path (setOwnerWritable False perms)
        locked <- not . writable <$> getPermissions path
        if not locked then pendingWith "this user can write a read-only file" else do
          demotePositiveRecords fp Nothing >>= either (\(_, kept, gone) -> (kept, gone) `shouldBe` (["f"], []))
            (\ns -> expectationFailure ("demoted " <> show ns))
          (Map.lookup "f" <$> loadVerified fp) >>= (`shouldSatisfy` (/= Nothing))
          setPermissions path perms
          demotePositiveRecords fp Nothing >>= either (fail . show) (`shouldBe` ["f"])
