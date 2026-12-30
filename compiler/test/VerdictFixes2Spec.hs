{-# LANGUAGE OverloadedStrings #-}
-- | VERDICT-FIXES-2: wrong verdicts that are not false proofs. The witnesses
-- through @llmll verify@ are @scripts/tests/test_verdict_fixes_2_a1.py@ and its
-- siblings, one file per step.
module VerdictFixes2Spec (verdictFixes2Spec) where

import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T
import System.Directory (findExecutable)
import Test.Hspec

import LLMLL.DiagnosticFQ (ConstraintOrigin(..), FQVerifyResult(..))
import LLMLL.Emit.Tag (ClauseTag(..))
import LLMLL.FixpointEmit (EmitOptions(..), EmitResult(..), emitFixpointWith)
import LLMLL.FixpointIR
import LLMLL.Parser (parseTopLevel)
import LLMLL.ProductRecheck
import LLMLL.Syntax

emitSrc :: Text -> IO EmitResult
emitSrc src = case parseTopLevel GrammarCoreInversion "<verdict-fixes-2>" src of
  Left err    -> error ("parse failed: " <> show err)
  Right stmts -> emitFixpointWith (EmitOptions True Nothing Set.empty False) "vf2.llmll" stmts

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

positive :: FQPred
positive = FQBinPred FQGe (FQVar "d") (FQLit 1)

verdictFixes2Spec :: Spec
verdictFixes2Spec = describe "VERDICT-FIXES-2" $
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
