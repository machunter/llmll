{-# LANGUAGE PatternSynonyms #-}
-- | DIV-VAR-1 step 1b: division and @mod@ by a divisor that is not ground, in
-- the emitter (the clause arm, the body arm, the ANF hoist, the product pass),
-- at each other reader of 'exprToPred', and in the native recheck. The pure
-- normal form and the facts are in "ProductSpec" (step 1a); the witness table
-- through @llmll verify@ is @scripts/tests/test_div_var_1.py@.
module DivSpec (divSpec, divStep2Spec) where

import Test.Hspec

import Control.Monad (forM, forM_)
import Control.Monad.State.Strict (evalState)
import Data.List (isInfixOf, isPrefixOf, isSuffixOf, sort)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import System.Directory (findExecutable, listDirectory)

import LLMLL.Syntax
import TestPrim (pattern TOp)                                  -- NAME-RESOLVE-1 A1 (P7)
import LLMLL.Diagnostic (Diagnostic(..))
import LLMLL.Parser (parseTopLevel)
import LLMLL.Feasibility (fqPredToSMT)
import qualified LLMLL.Feasibility as Feas
import LLMLL.FixpointIR
import LLMLL.FixpointEmit
  ( EmitResult(..), EmitOptions(..), FallbackCause(..), BodyVC(..), CallSite(..), CallBinder(..)
  , emitFixpointWith, exprToPred, exprToPredWD, WDObl(..), PartialOp(..), partialPre, wdSiteText
  , refusedConstructs, bodyToPredFrom, aNormalizeBody, collectCallBinders, exactDivBuiltins
  , sealedAxiomBuiltins, sigmaAutoPred, measureToPred, extractQualifiers, exprHasVarDiv, assumedPostWD
  , productPass, ProductPass(..), firstGroundDivisorBelow1 )
import LLMLL.DiagnosticFQ (FQVerifyResult(..), ConstraintOrigin(..)
  , fqResultToReportWD, emptyWdReportCtx, WdReportCtx(..), divisionObligationText)
import LLMLL.Emit.Tag (ClauseTag(..), WdClause(..))
import TagText (clauseText, isWdText)
import LLMLL.Diagnostic (mkBodyFallbackProduct, ProductWhy(..), DiagnosticReport(..), Severity(..))
import LLMLL.HoleAnalysis (isNonLinear, leanWorklistSelects)
import LLMLL.PatchApply (notProvedMessage, PatchedFn(..))
import LLMLL.AbstractionVerdict (AbstractionOutcome(..), applyAbstractionVerdict, divisionConstruct)
import qualified LLMLL.ProductNF as PNF
import qualified LLMLL.ProductFacts as PF
import LLMLL.ProductRecheck

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

emitSrc :: Text -> IO EmitResult
emitSrc src = case parseTopLevel GrammarCoreInversion "<div-var>" src of
  Left err    -> error ("parse failed: " <> show err)
  Right stmts -> emitFixpointWith (EmitOptions True Nothing Set.empty False) "div-var.llmll" stmts

constraintsOf :: EmitResult -> [FQConstraint]
constraintsOf = fqConstraints . erFQFile

tagged :: Text -> EmitResult -> [FQConstraint]
tagged t er = [ c | c <- constraintsOf er, t `elem` conTag c ]

v :: Name -> Expr
v = EVar

i :: Integer -> Expr
i = ELit . LitInt

app :: Name -> [Expr] -> Expr
app = EApp

op :: Name -> [Expr] -> Expr
op = TOp

intSe :: Map.Map Name FQSort
intSe = Map.fromList [ (n, FQInt) | n <- ["x", "y", "d", "w", "c"] ]

-- | Every symbol a constraint names: its environment, lhs and rhs.
predsOf :: EmitResult -> FQConstraint -> [FQPred]
predsOf er c = reftPred (conLhs c) : reftPred (conRhs c)
  : [ reftPred (bindReft b) | k <- conEnv c, Just b <- [Map.lookup k bmap] ]
  where bmap = Map.fromList [ (bindId b, b) | b <- fqBinds (erFQFile er) ]

-- | A division by anything but a positive literal.
rawDivision :: FQPred -> Bool
rawDivision p = case p of
  FQBinArith o _ (FQLit k) | o `elem` [FQDiv, FQMod], k <= 0 -> True
  FQBinArith o a (FQLit _) | o `elem` [FQDiv, FQMod] -> rawDivision a
  FQBinArith o _ _ | o `elem` [FQDiv, FQMod] -> True
  FQBinArith _ a b -> rawDivision a || rawDivision b
  FQBinPred _ a b  -> rawDivision a || rawDivision b
  FQAnd ps         -> any rawDivision ps
  FQOr ps          -> any rawDivision ps
  FQNot q          -> rawDivision q
  FQApp _ as       -> any rawDivision as
  FQKVar _ as      -> any rawDivision as
  FQIte a b e      -> any rawDivision [a, b, e]
  FQImplies a b    -> rawDivision a || rawDivision b
  _                -> False

callVC :: Expr -> Maybe BodyVC
callVC e = case snd (bodyToPredFrom 0 intSe Map.empty Set.empty e) of
  Just vc@CallVC{} -> Just vc
  _                -> Nothing

-- | A bare conjunct in a predicate, spliced.
flatAnd :: FQPred -> [FQPred]
flatAnd (FQAnd ps) = concatMap flatAnd ps
flatAnd p = [p]

rowOfSrc, unguardedSrc, colOfSrc :: Text
rowOfSrc = T.unlines
  [ "(module g (export row-of)"
  , "  (def row-of [w: int c: int h: int i: int] -> int"
  , "    (pre (and (>= w 1) (and (>= c 1) (and (>= h 1) (and (>= i 0) (< i (* (* w h) c)))))))"
  , "    (post (and (= result (/ i (* w c))) (and (>= result 0) (< result h))))"
  , "    (/ i (* w c))))" ]
colOfSrc = T.unlines
  [ "(module g (export col-of)"
  , "  (def col-of [w: int c: int h: int i: int] -> int"
  , "    (pre (and (>= w 1) (and (>= c 1) (and (>= h 1) (and (>= i 0) (< i (* (* w h) c)))))))"
  , "    (post (and (= result (/ (mod i (* w c)) c)) (and (>= result 0) (< result w))))"
  , "    (/ (mod i (* w c)) c)))" ]
unguardedSrc = T.unlines
  [ "(module u (export f)"
  , "  (def f [e: int d: int q: int] -> int (pre (= (/ e d) q)) (post (= result e)) e))" ]

-- | One division with an obligation the solver can decide either way: the
-- @call-pre:/@ id and the @body-post@ id.
negSrc :: Text
negSrc = T.unlines
  [ "(module n (export f)"
  , "  (def f [x: int w: int] -> int (pre (>= w 1)) (post (= result 0)) (/ x (- 0 w))))" ]

ids :: Text -> EmitResult -> [FQConstraintId]
ids t = map conId . tagged t

-- ---------------------------------------------------------------------------
-- The spec
-- ---------------------------------------------------------------------------

divSpec :: Spec
divSpec = describe "DIV-VAR-1 step 1b: the emitter, the gates and the recheck" $ do

  describe "the clause arm" $ do
    it "DV-E-1 a division by a variable gives its term and one obligation, the operands' obligations first" $ do
      exprToPredWD [] (op "/" [v "e", v "d"])
        `shouldBe` Just (FQBinArith FQDiv (FQVar "e") (FQVar "d"), [WDObl [] (FQBinPred FQGe (FQVar "d") (FQLit 1)) (app "/" [v "e", v "d"])])
      exprToPredWD [] (app "mod" [v "e", v "d"])
        `shouldBe` Just (FQBinArith FQMod (FQVar "e") (FQVar "d"), [WDObl [] (partialPre (PDivVar (FQVar "d"))) (app "mod" [v "e", v "d"])])
      fmap (map woGoal . snd) (exprToPredWD [] (op "/" [op "mod" [v "e", v "w"], v "c"]))
        `shouldBe` Just [partialPre (PDivVar (FQVar "w")), partialPre (PDivVar (FQVar "c"))]
      -- the context is the earlier conjuncts
      fmap (map woCtx . snd) (exprToPredWD [] (op "and" [op ">=" [v "d", i 1], op "=" [op "/" [v "e", v "d"], v "q"]]))
        `shouldBe` Just [[FQBinPred FQGe (FQVar "d") (FQLit 1)]]
    it "DV-E-2 a constant divisor adds no obligation; a ground divisor <= 0 and rem, quot refuse with their label" $ do
      exprToPredWD [] (op "/" [v "e", i 3]) `shouldBe` Just (FQBinArith FQDiv (FQVar "e") (FQLit 3), [])
      forM_ [ (op "/" [v "e", i 0], "nonlinear:/"), (op "mod" [v "e", i (-3)], "nonlinear:mod")
            , (op "/" [v "e", op "-" [i 0, i 2]], "nonlinear:/"), (app "mod" [v "e", op "-" [i 2, i 2]], "nonlinear:mod")
            , (op "/" [v "e", op "/" [i 1, i 2]], "nonlinear:/"), (app "rem" [v "e", v "d"], "app:rem")
            , (app "quot" [v "e", v "d"], "app:quot") ] $ \(e, label) -> do
        exprToPred e `shouldBe` Nothing
        refusedConstructs (op "=" [v "result", e]) `shouldBe` [label]
    it "DV-E-3 the site text names the divisor: (/ e d) needs (>= d 1)" $ do
      fmap (map wdSiteText . snd) (exprToPredWD [] (op "/" [v "e", v "d"])) `shouldBe` Just ["(/ e d) needs (>= d 1)"]
      fmap (map wdSiteText . snd) (exprToPredWD [] (app "mod" [v "e", op "*" [v "w", v "c"]]))
        `shouldBe` Just ["(mod e (* w c)) needs (>= (* w c) 1)"]
    it "DV-E-4 edge case 6: an unguarded division in a pre gives one wd-pre constraint with goal d >= 1" $ do
      er <- emitSrc unguardedSrc
      map (reftPred . conRhs) (tagged "wd-pre" er) `shouldBe` [FQBinPred FQGe (FQVar "d") (FQLit 1)]
      -- the guarded form is a tautology (its goal is in its context), so it is not sent
      er2 <- emitSrc (T.replace "(pre (= (/ e d) q))" "(pre (=> (>= d 1) (= (/ e d) q)))" unguardedSrc)
      tagged "wd-pre" er2 `shouldBe` []
      "f" `elem` erBodyFaithfulFns er2 `shouldBe` True
    it "DV-E-4b a clause `mod` that a function-typed parameter shadows is not the builtin" $ do
      er <- emitSrc $ T.unlines
        [ "(module s (export f)"
        , "  (def-shell f [mod: (fn [int int] -> int) x: int d: int] -> int (pre (>= d 1)) (post (>= (mod x d) 0)) 0))" ]
      lookup "f" (erFallbackConstructs er) `shouldBe` Just ["nonlinear:mod"]
      lookup "f" (erBodyFallbackCauses er) `shouldBe` Just FallbackContractPost
    it "DV-E-4c SHADOW-MOD-1: a shadowed clause `mod` by a ground divisor is not the builtin either" $ do
      -- v0.42.0 verified both: the clause read the parameter as the builtin
      erPost <- emitSrc $ T.unlines
        [ "(module s (export f)"
        , "  (def-shell f [mod: (fn [int int] -> int) x: int] -> int (post (>= (mod x 2) 0)) 0))" ]
      lookup "f" (erBodyFallbackCauses erPost) `shouldBe` Just FallbackContractPost
      "f" `elem` erBodyFaithfulFns erPost `shouldBe` False
      erPre <- emitSrc $ T.unlines
        [ "(module s (export f)"
        , "  (def-shell f [mod: (fn [int int] -> int) x: int] -> int (pre (= (mod x 2) 5)) (post false) 0))" ]
      lookup "f" (erBodyFallbackCauses erPre) `shouldBe` Just FallbackContractPre
      "f" `elem` erBodyFaithfulFns erPre `shouldBe` False
      -- without the shadow, the ground divisor keeps the builtin reading
      erOk <- emitSrc "(module s (export g) (def-shell g [x: int] -> int (post (>= (mod x 2) 0)) 0))"
      "g" `elem` erBodyFaithfulFns erOk `shouldBe` True

  describe "the body arm" $ do
    it "DV-E-5 a body division is a CallVC with pre d >= 1 and one reflection part" $ do
      forM_ [("/", FQDiv, "call_div"), ("mod", FQMod, "call_mod")] $ \(o, fo, base) ->
        case callVC (op o [v "x", v "d"]) of
          Just (CallVC vc _) -> do
            let r = cvResultVar vc
                term = FQBinPred FQEq (FQVar r) (FQBinArith fo (FQVar "x") (FQVar "d"))
            cvCallee vc `shouldBe` o
            cvArgs vc `shouldBe` [FQVar "x", FQVar "d"]
            cvPreObligation vc `shouldBe` Just (partialPre (PDivVar (FQVar "d")))
            cvPostParts vc `shouldBe` [("reflection", term)]
            cvPostAssumption vc `shouldBe` Just term
            cvResultSort vc `shouldBe` FQInt
            (cvCongKey vc, cvPostUnassumed vc, cvPreParts vc) `shouldBe` (Nothing, False, [])
            r `shouldSatisfy` T.isInfixOf base
          _ -> expectationFailure "no CallVC"
    it "DV-E-5b a ground divisor <= 0 and a shadowed name have no body arm; a positive one keeps its inline term" $ do
      callVC (op "/" [v "x", i 0]) `shouldBe` Nothing
      snd (bodyToPredFrom 0 intSe Map.empty Set.empty (op "/" [v "x", i 0])) `shouldBe` Nothing
      snd (bodyToPredFrom 0 intSe Map.empty Set.empty (op "/" [v "x", i 2]))
        `shouldBe` Just (SimpleVC [] (FQBinArith FQDiv (FQVar "x") (FQLit 2)))
      -- NAME-RESOLVE-1 A2: a parameter named mod is an ordinary function parameter, read like one named g
      er <- emitSrc "(module s (export f) (def-shell f [mod: (fn [int int] -> int) x: int d: int] -> int (pre (>= d 1)) (post (>= result 0)) (mod x d)))"
      erG <- emitSrc "(module s (export f) (def-shell f [g: (fn [int int] -> int) x: int d: int] -> int (pre (>= d 1)) (post (>= result 0)) (g x d)))"
      lookup "f" (erBodyFallbackCauses er) `shouldBe` Nothing
      lookup "f" (erBodyFallbackCauses er) `shouldBe` lookup "f" (erBodyFallbackCauses erG)
      -- a let-bound name
      let letBound = ELet [(PVar "mod", Nothing, ELambda [("a", TInt)] (v "a"))] (app "mod" [v "x", v "d"])
      snd (bodyToPredFrom 0 intSe Map.empty Set.empty letBound) `shouldBe` Nothing
    it "DV-E-6 a division result is not abstractable, and / and mod are not sealed axioms" $ do
      exactDivBuiltins `shouldBe` Set.fromList ["/", "mod"]
      Set.intersection exactDivBuiltins sealedAxiomBuiltins `shouldBe` Set.empty
      fmap (map (\(_, cb) -> (cbCallee cb, cbAbstractable cb)) . collectCallBinders) (callVC (op "/" [v "x", v "d"]))
        `shouldBe` Just [("/", False)]
    it "DV-E-7 two divisions in one constraint carry no abstraction mark" $ do
      er <- emitSrc colOfSrc
      length (tagged "call-pre:/" er ++ tagged "call-pre:mod" er) `shouldBe` 2
      erAbstracted er `shouldBe` Map.empty
      erPostUnassumed er `shouldBe` Map.empty
    it "DV-E-8 the hoist fires per occurrence: in an operand, in a guard, in a tabulate argument; never for a constant divisor" $ do
      let norm e = evalState (aNormalizeBody (Set.fromList ["bytes-tabulate"]) e) 0
          letRhs e = case e of
            ELet [(PVar _, _, r)] b -> r : letRhs b
            _ -> []
          isDiv e = case e of
            EApp o _ -> o `elem` ["/", "mod"]
            TOp o _  -> o `elem` ["/", "mod"]
            _        -> False
      -- both spellings: the parser's EOp `/` and EApp `mod`
      letRhs (norm (op "+" [op "/" [v "x", v "d"], i 1])) `shouldBe` [op "/" [v "x", v "d"]]
      letRhs (norm (op "+" [i 1, app "mod" [v "x", v "d"]])) `shouldBe` [app "mod" [v "x", v "d"]]
      letRhs (norm (EIf (op ">" [op "/" [v "x", v "d"], i 2]) (i 1) (i 0))) `shouldBe` [op "/" [v "x", v "d"]]
      -- nested: the inner one first
      length (filter isDiv (letRhs (norm (op "+" [op "/" [app "mod" [v "x", v "d"], v "c"], i 1])))) `shouldBe` 2
      letRhs (norm (app "bytes-tabulate" [op "/" [v "x", v "d"], v "g"])) `shouldBe` [op "/" [v "x", v "d"]]
      forM_ [ op "+" [op "/" [v "x", i 2], i 1], op "+" [app "mod" [v "x", op "+" [i 1, i 2]], i 1]
            , EIf (op ">" [op "/" [v "x", i 2], i 2]) (i 1) (i 0) ] $ \e -> norm e `shouldBe` e
    it "DV-E-9 a division in a later `and` operand is lowered first, so its obligation is owed on its own path" $ do
      er <- emitSrc $ T.unlines
        [ "(module a (export f)"
        , "  (def f [x: int d: int] -> int (post (>= result 0))"
        , "    (if (and (>= d 1) (> (/ x d) 2)) 1 0)))" ]
      "f" `elem` erBodyFaithfulFns er `shouldBe` True
      map (elem (FQBinPred FQGe (FQVar "d") (FQLit 1)) . flatAnd . reftPred . conLhs) (tagged "call-pre:/" er) `shouldBe` [True]
    it "DV-E-9b (bytes-tabulate (/ n d) g ...) is hoisted and owes d >= 1" $ do
      er <- emitSrc $ T.unlines
        [ "(module t (export f)"
        , "  (def g [k: int i: int] -> int (pre (and (>= i 0) (>= k 0))) (post (= result 7)) 7)"
        , "  (def f [n: int d: int] -> bytes (pre (and (>= n 0) (>= d 1))) (post (= (bytes-length result) (/ n d)))"
        , "    (bytes-tabulate (/ n d) g n)))" ]
      "f" `elem` erBodyFaithfulFns er `shouldBe` True
      length (tagged "call-pre:/" er) `shouldBe` 1
      tagged "call-pre:bytes-tabulate" er `shouldSatisfy` (not . null)

  describe "the product pass" $ do
    it "DV-E-10 golden: a body and clauses with constant divisors print v0.42.0's .fq bytes" $ do
      src <- TIO.readFile "test/fixtures/div_var_1/const.llmll"
      want <- TIO.readFile "test/fixtures/div_var_1/const.fq"
      er <- case parseTopLevel GrammarCoreInversion "const.llmll" src of
        Left e -> error (show e)
        Right stmts -> emitFixpointWith (EmitOptions True Nothing Set.empty False) "const.llmll" stmts
      T.unpack (qualifiersToBraces (erFQText er)) `shouldBe` T.unpack want
    it "DV-E-11 no kept constraint holds a raw division, over the div_var_1 and mul_var_1 witnesses" $ do
      let dv = "../scripts/tests/fixtures/div_var_1/"
          mv = "../scripts/tests/fixtures/mul_var_1/"
          -- one module: the import is replaced by geom's definitions
          inline geom src
            | "(import geom)" `T.isInfixOf` src = T.replace "geom." "" (T.replace "(import geom)" geom src)
            | otherwise = src
          -- the hflip-at mutants hold the same clauses; two stand for them
          pick f = not ("m-hflip-at-" `isPrefixOf` f) || f `elem` ["m-hflip-at-01.llmll", "m-hflip-at-40.llmll"]
      geomSrc <- TIO.readFile (dv <> "geom.llmll")
      let geomDefs = T.dropEnd 2 (T.unlines (drop 4 (T.lines geomSrc)))   -- the defs, without the module's `)`
      dvFiles <- sort . filter (\f -> ".llmll" `isSuffixOf` f && pick f) <$> listDirectory dv
      mvFiles <- sort . filter (".llmll" `isSuffixOf`) <$> listDirectory mv
      length dvFiles `shouldSatisfy` (> 90)
      bad <- forM ([ (dv, f) | f <- dvFiles ] ++ [ (mv, f) | f <- mvFiles ]) $ \(dir, f) -> do
        src <- TIO.readFile (dir <> f)
        er <- emitSrc (inline geomDefs src)
        pure [ (f, conId c) | c <- constraintsOf er, any rawDivision (predsOf er c) ]
      concat bad `shouldBe` []
    it "DV-E-11b each division symbol has a binder at true, a table entry and the product mark; each mul## symbol is printed" $ do
      forM_ [rowOfSrc, colOfSrc, unguardedSrc] $ \src -> do
        er <- emitSrc src
        let bmap = Map.fromList [ (bindId b, b) | b <- fqBinds (erFQFile er) ]
        forM_ (constraintsOf er) $ \c -> do
          let syms = Set.unions (map predSymbols (predsOf er c))
              own s = any (`T.isPrefixOf` s) emitterSymbolPrefixes
              named = Set.fromList [ bindName b | k <- conEnv c, Just b <- [Map.lookup k bmap], own (bindName b) ]
              used = Set.filter own syms
          used `shouldSatisfy` (`Set.isSubsetOf` named)
          -- a monomial only inside a division gets no symbol
          Set.filter ("mul##" `T.isPrefixOf`) named `shouldBe` Set.filter ("mul##" `T.isPrefixOf`) used
          Map.keysSet (Map.findWithDefault Map.empty (conId c) (erMonoTable er)) `shouldBe` named
          (conId c `Set.member` erProductMarked er) `shouldBe` not (Set.null used)
        sum [ 1 :: Int | c <- constraintsOf er, "div##0" `Set.member` Set.unions (map predSymbols (predsOf er c)) ] `shouldSatisfy` (> 0)
    it "DV-E-11c over 32 division pairs the function falls back with nonlinear:/" $ do
      let ps = [ "x" <> T.pack (show n) | n <- [1 .. 33 :: Int] ]
          goal = foldr1 (\a b -> "(+ " <> a <> " " <> b <> ")") [ "(/ " <> p <> " d)" | p <- ps ]
      er <- emitSrc $ T.unlines
        [ "(module o (export f)"
        , "  (def-shell f [d: int " <> T.unwords [ p <> ": int" | p <- ps ] <> "] -> int"
        , "    (pre (>= d 1)) (post (>= " <> goal <> " 0)) 0))" ]
      lookup "f" (erFallbackConstructs er) `shouldBe` Just ["nonlinear:/"]
      [ c | c <- constraintsOf er, "f" `elem` conTag c ] `shouldBe` []
    it "DV-E-11d the ground-fact family is division-facts, beside product-facts; erDivDefs names each divisor" $ do
      er <- emitSrc rowOfSrc
      lookup "row-of" (erGroundFactFamilies er) `shouldSatisfy` maybe False (\fs -> all (`elem` fs) ["product-facts", "division-facts"])
      let wc = FQBinArith FQMul (FQVar "w") (FQVar "c")
      fmap (Set.fromList . Map.elems) (Right (erDivDefs er) :: Either PNF.Refusal (Map.Map FQConstraintId PNF.Poly))
        `shouldBe` Set.fromList . pure <$> PNF.toPoly wc
      [ t | k <- Map.keys (erDivDefs er), Just o <- [Map.lookup k (erConstraintTable er)], let t = clauseText o
          , not (isWdText t || t == "call-pre:/") ] `shouldBe` []
      lin <- emitSrc "(module l (export f) (def f [x: int] -> int (post (= result (/ x 2))) (/ x 2)))"
      concatMap snd (erGroundFactFamilies lin) `shouldNotContain` ["division-facts"]
      erDivDefs lin `shouldBe` Map.empty
    it "DV-E-11e sanitizeFQId keeps div##k and mod##k, and a source div_0 stays apart" $ do
      emitPred (FQVar "div##0") `shouldBe` "div##0"
      emitPred (FQVar "mod##12") `shouldBe` "mod##12"
      predSymbols (FQAnd [FQVar "div##0", FQVar "div_0", FQVar "mod##0", FQVar "mod"])
        `shouldBe` Set.fromList ["div##0", "div_0", "mod##0", "kw##mod"]

  describe "the gates" $ do
    it "DV-E-12 sigmaAutoPred keeps its answer: a variable divisor is outside, a constant one inside" $ do
      sigmaAutoPred (op "=" [v "result", op "/" [v "e", v "d"]]) `shouldBe` Nothing
      sigmaAutoPred (op "=" [v "result", app "mod" [v "e", v "d"]]) `shouldBe` Nothing
      sigmaAutoPred (op "=" [v "result", op "/" [v "e", i 2]]) `shouldSatisfy` (/= Nothing)
      exprHasVarDiv (op "=" [v "result", op "/" [v "e", i 0]]) `shouldBe` False
    it "DV-E-13 measureToPred refuses a variable divisor; a constant one stays" $ do
      measureToPred (op "/" [v "a", v "b"]) `shouldBe` Nothing
      measureToPred (op "+" [app "mod" [v "a", v "b"], i 1]) `shouldBe` Nothing
      measureToPred (op "/" [v "a", i 2]) `shouldSatisfy` (/= Nothing)
      er <- emitSrc $ T.unlines
        [ "(module m (export f)"
        , "  (def-shell f [a: int b: int] -> int (pre (and (>= a 0) (>= b 1))) (post (>= result 0))"
        , "    (decreases (/ a b)) (if (= a 0) 0 (f (- a 1) b))))" ]
      tagged "decreases" er `shouldBe` []
      tagged "descent" er `shouldBe` []
    it "DV-E-14 the refine feasibility gate abstains on a variable divisor and not on a constant one" $ do
      let q post = Feas.buildQuery Map.empty [("x", TInt), ("d", TInt)] (Just TInt)
                     (Contract Nothing Nothing (Just post) Nothing Nothing [] [])
      q (op "=" [v "result", op "/" [v "x", v "d"]]) `shouldBe` Nothing
      q (op "=" [v "result", op "/" [v "x", i 2]]) `shouldSatisfy` (/= Nothing)
      -- the renderer itself is unchanged
      fqPredToSMT (FQBinArith FQDiv (FQVar "x") (FQLit 8)) `shouldBe` Just "(div x 8)"
    it "DV-E-15 a clause with a variable divisor gives no qualifier" $ do
      let sorts = Map.fromList [ (n, FQInt) | n <- ["result", "x", "d"] ]
      extractQualifiers sorts "post" "f" (op ">=" [v "result", op "/" [v "x", v "d"]]) `shouldBe` []
      extractQualifiers sorts "post" "f" (op ">=" [v "result", v "x"]) `shouldSatisfy` (not . null)
    it "DV-E-16 firstVarDivision: the emitter's test, in pre-order, both spellings" $ do
      firstVarDivision (op "+" [op "/" [v "x", v "d"], app "mod" [v "x", v "y"]]) `shouldBe` Just (op "/" [v "x", v "d"])
      firstVarDivision (EIf (op ">" [app "mod" [v "x", v "d"], i 0]) (i 1) (i 0)) `shouldBe` Just (app "mod" [v "x", v "d"])
      firstVarDivision (op "+" [op "/" [v "x", op "+" [i 1, i 2]], op "/" [v "x", i 0]]) `shouldBe` Nothing
      firstVarDivision (app "rem" [v "x", v "d"]) `shouldBe` Nothing

  describe "the recheck" $ do
    it "DV-R-1 the query prints (div e d) and (mod e d), with the symbols expanded and no division binder" $ do
      er <- emitSrc colOfSrc
      let c = head (tagged "body-post" er)
      case buildQuery er (conId c) of
        Left why -> expectationFailure (T.unpack why)
        Right q -> do
          map fst (qVars q) `shouldSatisfy` all (\s -> not (any (`T.isPrefixOf` s) emitterSymbolPrefixes))
          case queryScript q of
            Left why -> expectationFailure (T.unpack why)
            Right s -> do
              T.unpack s `shouldContain` "(div "
              T.unpack s `shouldContain` "(mod |i| (* |c| |w|))"
              T.unpack s `shouldNotContain` "##"
    it "DV-R-2 evalPred is Haskell div and mod at every divisor but 0; 0 is not a value" $ do
      let m = Model (Map.fromList [("x", VInt (-7)), ("d", VInt (-2)), ("z", VInt 0)]) Map.empty
          ev o d = evalPred m (FQBinArith o (FQVar "x") (FQVar d))
      ev FQDiv "d" `shouldBe` Right (VInt 3)      -- SMT-LIB: 4
      ev FQMod "d" `shouldBe` Right (VInt (-1))   -- SMT-LIB: 1
      evalPred m (FQBinArith FQDiv (FQVar "x") (FQLit 2)) `shouldBe` Right (VInt (-4))
      ev FQDiv "z" `shouldBe` Left "division by zero"
      ev FQMod "z" `shouldBe` Left "division by zero"
    it "DV-R-2b a model that divides by zero is unreadable; a model only SMT-LIB's div satisfies is invalid" $ do
      mz3 <- findExecutable "z3"
      case mz3 of
        Nothing -> pendingWith "z3 not installed"
        Just z3 -> do
          let sorts = Map.fromList [ (n, FQInt) | n <- ["x", "d"] ]
              run hyps goal = either (pure . RAbstain) (recheckQuery z3) (mkQuery sorts Map.empty hyps goal)
              eq a k = FQBinPred FQEq a (FQLit k)
              dv = FQBinArith FQDiv (FQVar "x") (FQVar "d")
          a0 <- run [eq (FQVar "d") 0] (FQBinPred FQNeq dv (FQLit 5))
          a0 `shouldBe` RSatUnreadable "division by zero"
          -- SMT-LIB gives (div -7 -2) = 4, Haskell 3
          a1 <- run [eq (FQVar "x") (-7), eq (FQVar "d") (-2)] (FQBinPred FQNeq dv (FQLit 4))
          case a1 of
            RSatInvalid _ -> pure ()
            other -> expectationFailure (show other)
          -- d = -1, where both agree: a validated counterexample
          a2 <- run [eq (FQVar "d") (-1), eq (FQVar "x") 3] (FQBinPred FQGe dv (FQLit 0))
          a2 `shouldSatisfy` isValidated
    it "DV-R-3 d >= 1 is asserted only for a divisor whose definedness id the solver did not refute" $ do
      er <- emitSrc rowOfSrc
      let post = conId (head (tagged "body-post" er))
          defs = Map.keys (erDivDefs er)
          hypsWith r = fmap qHyps (buildQueryWith (provedDivisors er r "row-of") er post)
          dHyps r = length <$> hypsWith r
      Right base <- pure (length . qHyps <$> buildQuery er post)
      defs `shouldSatisfy` (not . null)
      -- proved: the divisor is in the query
      dHyps (FQUnsafe [post]) `shouldBe` Right (base + 1)
      -- every definedness id refuted: not assumed
      dHyps (FQUnsafe (post : defs)) `shouldBe` Right base
      -- another function's divisors do not count
      provedDivisors er (FQUnsafe [post]) "other" `shouldBe` Set.empty
    it "DV-R-4 a division-only constraint carries the product mark, and no raw product" $ do
      er <- emitSrc "(module d (export f) (def f [x: int d: int] -> int (pre (>= d 1)) (post (>= result 0)) (/ x d)))"
      let posts = tagged "body-post" er
      posts `shouldSatisfy` (not . null)
      forM_ posts $ \c -> do
        conId c `Set.member` erProductMarked er `shouldBe` True
        any (PF.hasProduct . reftPred) [conLhs c, conRhs c] `shouldBe` False
    it "DV-R-5 the construct of an uncleared division id is abstraction:nonlinear:/, and a cleared one is refuted" $ do
      er <- emitSrc "(module d (export f) (def f [x: int d: int] -> int (pre (>= d 1)) (post (>= result 0)) (/ x d)))"
      let cs = ids "body-post" er
          av = applyAbstractionVerdict Set.empty er (FQUnsafe cs)
          rf = applyAbstractionVerdict (Set.fromList cs) er (FQUnsafe cs)
      divisionConstruct `shouldBe` "abstraction:nonlinear:/"
      lookup "f" (erFallbackConstructs (aoEmit av)) `shouldBe` Just [divisionConstruct]
      aoResult av `shouldBe` FQSafe
      aoAbstractionConstructs av `shouldBe` [("f", divisionConstruct)]
      aoRefuted rf `shouldBe` Set.fromList ["f"]
      -- a product with no division keeps its construct
      er2 <- emitSrc "(module p (export f) (def f [x: int y: int] -> int (post (>= result 0)) (* x y)))"
      let av2 = applyAbstractionVerdict Set.empty er2 (FQUnsafe (ids "body-post" er2))
      lookup "f" (erFallbackConstructs (aoEmit av2)) `shouldBe` Just ["abstraction:nonlinear:*"]
    it "DV-R-6 recheckVerdict: a negative divisor is refuted through call-pre:/ (d >= 1 is not assumed there)" $ do
      mz3 <- findExecutable "z3"
      case mz3 of
        Nothing -> pendingWith "z3 not installed"
        Just _ -> do
          er <- emitSrc negSrc
          let unsafe = ids "call-pre:/" er ++ ids "body-post" er
          (av, answers) <- recheckVerdict er (FQUnsafe unsafe)
          aoRefuted av `shouldBe` Set.fromList ["f"]
          length answers `shouldSatisfy` (> 0)
          [ diagMessage d | d <- erDiagnostics (aoEmit av), diagCode d == Just "W-BODY-FALLBACK" ] `shouldBe` []

-- ---------------------------------------------------------------------------
-- Step 2: messages, holes, other callers
-- ---------------------------------------------------------------------------

divStep2Spec :: Spec
divStep2Spec = describe "DIV-VAR-1 step 2: messages, holes and other callers" $ do
  let origin cl = ConstraintOrigin "f" cl "/statements/1/body" "t.llmll" Nothing
      table = Map.fromList [ (5, origin (ClauseCallPre "/")), (6, origin (ClauseCallPre "mod")), (7, origin (ClauseCallPre "g")) ]
      report ctx is = reportDiagnostics (fqResultToReportWD "t.llmll" table ctx (FQUnsafe is))
  it "DV-M-1 a refuted d >= 1 names the divisor's operator; another call-pre keeps its text" $ do
    divisionObligationText "f" (ClauseCallPre "/") `shouldBe` Just "the divisor of '/' in 'f' is not proved to be at least 1 (call-pre:/)"
    divisionObligationText "f" (ClauseCallPre "mod") `shouldBe` Just "the divisor of 'mod' in 'f' is not proved to be at least 1 (call-pre:mod)"
    divisionObligationText "f" (ClauseCallPre "g") `shouldBe` Nothing
    divisionObligationText "f" (ClauseCallPre "bytes-tabulate") `shouldBe` Nothing
    let ds = report emptyWdReportCtx [5, 6, 7]
    map diagMessage ds `shouldBe`
      [ "the divisor of '/' in 'f' is not proved to be at least 1 (call-pre:/) (constraint #5)"
      , "the divisor of 'mod' in 'f' is not proved to be at least 1 (call-pre:mod) (constraint #6)"
      , "call-site precondition of 'g' not satisfied in 'f' \x2014 caller does not prove callee's precondition (constraint #7)" ]
    map diagKind ds `shouldBe` replicate 3 (Just "lh-unsafe")
    map diagSeverity ds `shouldBe` replicate 3 SevError
    map diagPointer ds `shouldBe` replicate 3 (Just "/statements/1/body")
  it "DV-M-2 a marked d >= 1 is lh-may-fail and names the divisor's operator" $ do
    let ctx = emptyWdReportCtx { wrMarkedIds = Set.fromList [5, 6]
                               , wrMarkCause = Map.fromList [(5, divisionConstruct), (6, divisionConstruct)] }
        ds  = report ctx [5, 6]
    map diagMessage ds `shouldBe`
      [ "the divisor of '/' in 'f' is not proved to be at least 1 (call-pre:/): the counterexample uses a value the verifier knows only in part (abstraction:nonlinear:/), so no run may reach it (constraint #5)"
      , "the divisor of 'mod' in 'f' is not proved to be at least 1 (call-pre:mod): the counterexample uses a value the verifier knows only in part (abstraction:nonlinear:/), so no run may reach it (constraint #6)" ]
    map diagKind ds `shouldBe` replicate 2 (Just "lh-may-fail")
    map diagSeverity ds `shouldBe` replicate 2 SevWarning
  it "DV-M-3 the W-BODY-FALLBACK text names a division for a division construct, and a product otherwise" $ do
    let first c w = head (T.lines (diagMessage (mkBodyFallbackProduct "f" c (Just "/statements/1/post") w)))
    first "abstraction:nonlinear:/" ProductNotProved `shouldBe` "W-BODY-FALLBACK f: the post is not proved. A division is in the failing constraint."
    first "nonlinear:/" ProductOverLimit `shouldBe` "W-BODY-FALLBACK f: the post is not proved. A division is in the failing constraint."
    first "nonlinear:mod" ProductOverLimit `shouldBe` "W-BODY-FALLBACK f: the post is not proved. A division is in the failing constraint."
    first "abstraction:nonlinear:*" ProductNotProved `shouldBe` "W-BODY-FALLBACK f: the post is not proved. A product is in the failing constraint."
    first "nonlinear:*" ProductOverLimit `shouldBe` "W-BODY-FALLBACK f: the post is not proved. A product is in the failing constraint."
    let third c w = T.lines (diagMessage (mkBodyFallbackProduct "f" c (Just "/statements/1/post") w)) !! 2
    forM_ ["abstraction:nonlinear:/", "nonlinear:/", "nonlinear:mod"] $ \c -> do
      third c ProductNotProved `shouldBe` "  Division facts did not prove it. Native z3 found no counterexample."
      third c ProductOverLimit `shouldBe` "  This constraint is over the limit for divisions after its equations are applied."
    forM_ ["abstraction:nonlinear:*", "nonlinear:*"] $ \c -> do
      third c ProductNotProved `shouldBe` "  Product facts did not prove it. Native z3 found no counterexample."
      third c ProductOverLimit `shouldBe` "  This constraint is over the limit for products after its equations are applied."
    -- the pair limit counts product pairs, whatever the construct
    third "abstraction:nonlinear:/" (ProductPairLimit 70 64) `shouldBe` third "abstraction:nonlinear:*" (ProductPairLimit 70 64)
    -- through the verdict rule: an uncleared division id
    er <- emitSrc "(module d (export f) (def f [x: int d: int] -> int (pre (>= d 1)) (post (>= result 0)) (/ x d)))"
    let av = applyAbstractionVerdict Set.empty er (FQUnsafe (ids "body-post" er))
        ws = [ diagMessage d | d <- erDiagnostics (aoEmit av), diagCode d == Just "W-BODY-FALLBACK" ]
    map (take 3 . T.lines) ws `shouldBe`
      [[ "W-BODY-FALLBACK f: the post is not proved. A division is in the failing constraint."
       , "  Refused by: abstraction:nonlinear:/   at /statements/1/body"
       , "  Division facts did not prove it. Native z3 found no counterexample." ]]
    any (T.isInfixOf "Refused by: abstraction:nonlinear:/") ws `shouldBe` True
  it "DV-M-4 isNonLinear: a variable divisor is not flagged; a ground divisor <= 0 and rem are" $ do
    isNonLinear (op "/" [v "x", v "y"]) `shouldBe` False
    isNonLinear (op "mod" [v "x", v "y"]) `shouldBe` False
    isNonLinear (app "mod" [v "x", op "*" [v "w", v "c"]]) `shouldBe` False
    isNonLinear (op "*" [v "x", op "/" [v "a", v "b"]]) `shouldBe` False
    isNonLinear (op "/" [v "x", i 0]) `shouldBe` True
    isNonLinear (op "mod" [v "x", op "-" [i 2, i 2]]) `shouldBe` True
    isNonLinear (op "/" [op "/" [v "x", i 0], v "d"]) `shouldBe` True   -- its operands are still scanned
    isNonLinear (app "rem" [v "x", v "y"]) `shouldBe` True
    isNonLinear (op "/" [v "x", i 8]) `shouldBe` False
  it "DV-M-5 leanWorklistSelects takes abstraction:nonlinear:/ and nonlinear:/, and no longer a variable divisor by syntax" $ do
    let lin = op "+" [v "x", v "y"]
    leanWorklistSelects ["abstraction:nonlinear:/"] lin `shouldBe` True
    leanWorklistSelects ["nonlinear:/"] lin `shouldBe` True
    leanWorklistSelects [] (op "/" [v "x", v "y"]) `shouldBe` False
    leanWorklistSelects [] (op "/" [v "x", i 0]) `shouldBe` True
    leanWorklistSelects ["abstraction:app:g"] (op "/" [v "x", v "y"]) `shouldBe` False
  it "DV-M-6 the patch notProved message of a division names no callee" $ do
    notProvedMessage (PatchedFn "f" False (Just "abstraction-unsafe") [divisionConstruct])
      `shouldBe` "'f' was not proved: a division is in the failing constraint, and native z3 found no counterexample (abstraction:nonlinear:/). Its postcondition was assumed."
    notProvedMessage (PatchedFn "f" False (Just "abstraction-unsafe") ["abstraction:nonlinear:*"])
      `shouldBe` "'f' was not proved: a product is in the failing constraint, and native z3 found no counterexample (abstraction:nonlinear:*). Its postcondition was assumed."
  it "DV-A-1 adversary F1: a callee post's division gives the caller d /= 0, not d >= 1" $ do
    let post = op "=" [v "result", op "/" [v "x", v "y"]]
        cs   = maybe [] (\q -> PF.flatConjuncts [q]) (assumedPostWD False post)
    cs `shouldSatisfy` (FQBinPred FQNeq (FQVar "y") (FQLit 0) `elem`)
    cs `shouldSatisfy` (FQBinPred FQGe (FQVar "y") (FQLit 1) `notElem`)
  it "DV-A-2 adversary F2/F3: a ground divisor of 0 or less is not a positive literal to hasVarDiv" $ do
    let d e = FQBinArith FQDiv (FQVar "x") e
        m e = FQBinArith FQMod (FQVar "x") e
    PF.hasVarDiv (d (FQBinArith FQSub (FQLit 0) (FQLit 2))) `shouldBe` True
    PF.hasVarDiv (d (FQLit 0)) `shouldBe` True
    PF.hasVarDiv (m (FQLit (-3))) `shouldBe` True
    PF.hasVarDiv (d (FQVar "y")) `shouldBe` True
    PF.hasVarDiv (d (FQLit 4)) `shouldBe` False
    PF.hasVarDiv (m (FQBinArith FQAdd (FQLit 1) (FQLit 1))) `shouldBe` False
  it "DV-A-3 adversary2 (mutant A2): a division under a context gives the caller d /= 0, not d >= 1" $ do
    let post = op "or" [op "=" [v "y", i 0], op "=" [v "result", op "/" [v "x", v "y"]]]
        sub q = q : case q of
          FQAnd ps -> concatMap sub ps
          FQOr ps -> concatMap sub ps
          FQNot r -> sub r
          FQImplies a b -> sub a ++ sub b
          _ -> []
        atoms = maybe [] sub (assumedPostWD False post)
    atoms `shouldSatisfy` (FQBinPred FQNeq (FQVar "y") (FQLit 0) `elem`)
    atoms `shouldSatisfy` (FQBinPred FQGe (FQVar "y") (FQLit 1) `notElem`)
  it "DW-1 DIV-POST-WD-EVIDENCE-1: a proved callee's post division gives d >= 1, an unproved one's d /= 0" $ do
    let post = op "=" [v "result", op "/" [v "x", v "y"]]
        cs b = maybe [] (\q -> PF.flatConjuncts [q]) (assumedPostWD b post)
    cs True `shouldSatisfy` (FQBinPred FQGe (FQVar "y") (FQLit 1) `elem`)
    cs True `shouldSatisfy` (FQBinPred FQNeq (FQVar "y") (FQLit 0) `notElem`)
    cs False `shouldSatisfy` (FQBinPred FQNeq (FQVar "y") (FQLit 0) `elem`)
    cs False `shouldSatisfy` (FQBinPred FQGe (FQVar "y") (FQLit 1) `notElem`)
  forM_ [("call arm", 0 :: Int), ("bytes-tabulate arm", 1)] $ \(armLabel, armIx) ->
   it ("DW-A3-1 adversary3 C1: a local function with a proved import's name gets no d >= 1 (" <> armLabel <> ")") $ do
    -- The proved set holds qualified import names as bare text. A local
    -- definition with the same text shadows the import in the ContractEnv, so
    -- a set naming it must change nothing. The tabulate twin cannot be reached
    -- end to end (a generator is a `def`, whose own wd-post would refute), so
    -- it is checked here at the emitter.
    --
    -- AST-NAME-DOT-1 (plan amendment 2026-12-01): both parsers now refuse a
    -- dotted binder, so the dotted local is built here as an AST. The source
    -- spells it with the placeholder `cqZcq` / `tbZgb`, and 'dotted' renames
    -- the definition and its uses. The emitter's subtraction stays as
    -- belt-and-braces for an AST that reaches it by another road.
    let emitWith pv stmts = emitFixpointWith (EmitOptions True Nothing pv False) "dw-a3.llmll" stmts
        parseOk src = case parseTopLevel GrammarCoreInversion "<dw-a3>" src of
          Left err    -> error ("parse failed: " <> show err)
          Right stmts -> stmts
        callSrc = T.unlines
          [ "(def-shell cqZcq [x: int y: int] -> int (pre (>= y 1)) (post (>= (/ x (- 0 y)) (- 0 1000000000))) (+ (/ x (- 0 2)) 0))"
          , "(def-shell k [u: int] -> int (pre (>= u 1)) (post (= result 99)) (let [(r (cqZcq 0 u))] 0))" ]
        tabSrc = T.unlines
          [ "(def tbZgb [i: int] -> int (pre (>= i 0)) (post (and (>= result 0) (>= (mod 7 (- 256 result)) 0))) (mod i 200))"
          , "(def tbl [n: int] -> bytes (pre (>= n 0)) (post (= (bytes-length result) n)) (bytes-tabulate n tbZgb))" ]
        (src, placeholder, callee, caller) =
          [(callSrc, "cqZcq", "cq.cq", "k"), (tabSrc, "tbZgb", "tb.gb", "tbl")] !! armIx
        rn n = if n == placeholder then callee else n
        rnE e = case e of
          EVar n      -> EVar (rn n)
          EApp f as   -> EApp (rn f) (map rnE as)
          TOp o as    -> TOp o (map rnE as)
          ELet bs b   -> ELet [ (p, t, rnE x) | (p, t, x) <- bs ] (rnE b)
          EIf c t f   -> EIf (rnE c) (rnE t) (rnE f)
          EMatch x as -> EMatch (rnE x) [ (p, rnE b) | (p, b) <- as ]
          EPair a b   -> EPair (rnE a) (rnE b)
          EAwait x    -> EAwait (rnE x)
          ELambda ps b -> ELambda ps (rnE b)
          other       -> other
        dotted st = case st of
          SDefShell n ps r c b d tps -> SDefShell (rn n) ps r c (rnE b) d tps
          SDef n ps r c b            -> SDef (rn n) ps r c (rnE b)
          other                      -> other
        stmts = map dotted (parseOk src)
    -- The rename took: the dotted name is defined and used, the placeholder gone.
    length (filter (== T.unpack callee) (words (filter (`notElem` ("\"(),[]{}" :: String)) (show stmts))))
      `shouldSatisfy` (>= 2)
    show stmts `shouldNotSatisfy` isInfixOf (T.unpack placeholder)
    base  <- emitWith Set.empty stmts
    named <- emitWith (Set.singleton callee) stmts
    caller `elem` erBodyFaithfulFns base `shouldBe` True
    erFQText named `shouldBe` erFQText base
  it "DV-A-4 adversary2 (mutants H11, H12, H14): hasVarDiv sees a variable divisor under not, an application and an ite" $ do
    let dv = FQBinArith FQDiv (FQVar "x") (FQVar "y")
        d4 = FQBinArith FQDiv (FQVar "x") (FQLit 4)
    PF.hasVarDiv (FQNot (FQBinPred FQLe dv (FQLit 0))) `shouldBe` True
    PF.hasVarDiv (FQApp "bytesGet" [FQVar "b", FQBinArith FQAdd (FQLit 4) dv]) `shouldBe` True
    PF.hasVarDiv (FQIte (FQBinPred FQGe dv (FQLit 0)) dv (FQLit 0)) `shouldBe` True
    PF.hasVarDiv (FQNot (FQBinPred FQLe d4 (FQLit 0))) `shouldBe` False
    PF.hasVarDiv (FQApp "bytesGet" [FQVar "b", d4]) `shouldBe` False
    PF.hasVarDiv (FQIte (FQBinPred FQGe d4 (FQLit 0)) d4 (FQLit 0)) `shouldBe` False

  -- DIV-WD-REFUTE-LOST-1 (div-wd-plan.md step 2): a refused call-pre keeps a
  -- refute-only copy whose goal is the conjunct prefix before the first
  -- refused conjunct.
  let negTwo   = FQBinArith FQSub (FQLit 0) (FQLit 2)
      preFirst = FQBinPred FQGe negTwo (FQLit 1)
      divConj  = FQBinPred FQGt (FQBinArith FQDiv (FQLit 7) negTwo) (FQLit 0)
      con k lhs goal tag = FQConstraint k [] (FQReft "v" FQInt lhs) (FQReft "v" FQInt goal) ["g", tag]
      goalOf k pp' = [ reftPred (conRhs c) | c <- ppConstraints pp', conId c == k ]
  it "DW-2 a refused call-pre keeps a refute-only copy with the prefix -2 >= 1; a refused post keeps none" $ do
    let cp   = con 1 FQTrue (FQAnd [preFirst, divConj]) "call-pre:vf.f"
        post = con 2 FQTrue (FQAnd [preFirst, divConj]) "post"
        pp'  = productPass (Set.singleton 1) (Set.fromList [1, 2]) Map.empty 100 [cp, post]
    ppRefuteOnly pp' `shouldBe` [1]
    goalOf 1 pp' `shouldBe` [preFirst]
    goalOf 2 pp' `shouldBe` [FQAnd [preFirst, divConj]]
    map (conId . fst) (ppRefused pp') `shouldBe` [1, 2]
    [ c | (c, _) <- ppRefused pp', conId c == 1 ] `shouldBe` [cp]
    firstGroundDivisorBelow1 cp `shouldBe` Just (-2)
    firstGroundDivisorBelow1 (con 3 FQTrue preFirst "post") `shouldBe` Nothing
  it "DW-3 with the division conjunct first the prefix is empty: no refute-only copy" $ do
    let cp  = con 1 FQTrue (FQAnd [divConj, preFirst]) "call-pre:vf.f"
        pp' = productPass (Set.singleton 1) (Set.singleton 1) Map.empty 100 [cp]
    ppRefuteOnly pp' `shouldBe` []
    goalOf 1 pp' `shouldBe` [FQAnd [divConj, preFirst]]
    map (conId . fst) (ppRefused pp') `shouldBe` [1]
  it "DW-4 a refused division in the hypotheses refuses the copy too: no refute-only copy" $ do
    let hyp = FQBinPred FQGe (FQBinArith FQDiv (FQVar "x") negTwo) (FQLit 0)
        cp  = con 1 hyp (FQAnd [preFirst, divConj]) "call-pre:vf.f"
        pp' = productPass (Set.singleton 1) (Set.singleton 1) Map.empty 100 [cp]
    ppRefuteOnly pp' `shouldBe` []
    goalOf 1 pp' `shouldBe` [FQAnd [preFirst, divConj]]
  it "DW-5 aoRefuted holds a fallback function only through a refute-only id; SAFE refutes nothing" $ do
    er <- emitSrc $ T.unlines
      [ "(module m (export f g)"
      , "  (def f [x: int y: int] -> int (pre (and (>= y 1) (> (/ x y) 0))) (post (> result 0)) (/ x y))"
      , "  (def g [u: int] -> int (post (> result 0)) (f 7 (- 0 2))))" ]
    let ros = Set.toList (erRefuteOnlyIds er)
    ros `shouldSatisfy` ((== 1) . length)
    "g" `elem` erBodyFallback er `shouldBe` True
    "g" `elem` erBodyFaithfulFns er `shouldBe` False
    "g" `elem` erCallPreFns er `shouldBe` False
    [ reftPred (conRhs c) | c <- constraintsOf er, conId c `elem` ros ] `shouldBe` [preFirst]
    aoRefuted (applyAbstractionVerdict Set.empty er (FQUnsafe ros)) `shouldBe` Set.fromList ["g"]
    -- the same UNSAFE id, not refute-only, leaves the fallback function alone
    aoRefuted (applyAbstractionVerdict Set.empty er { erRefuteOnlyIds = Set.empty } (FQUnsafe ros))
      `shouldBe` Set.empty
    aoRefuted (applyAbstractionVerdict Set.empty er FQSafe) `shouldBe` Set.empty

  -- Adversary round 1 on step 2 (ADV-1, ADV-2 and the surviving mutants F2,
  -- A4, F7, F9).

  -- ADV-1: a refute-only id that carries the abstraction mark (a
  -- string-code-at result in its cone) refutes nothing, and the answer
  -- becomes SAFE when it was the only failing id.
  it "ADV-U1 an abstraction-marked refute-only id does not refute its function" $ do
    er <- emitSrc $ T.unlines
      [ "(module m (export f s1)"
      , "  (def f [a: int x: int y: int] -> int (pre (and (>= a 1) (or (< y 1) (> (/ x y) 0)))) (post (> result 0)) 1)"
      , "  (def-shell s1 [u: int] -> int (post (> result 0)) (let [(c (string-code-at \"A\" 0))] (f c 7 (- 0 2)))))" ]
    let ros = Set.toList (erRefuteOnlyIds er)
    ros `shouldSatisfy` ((== 1) . length)
    Map.keys (erAbstracted er) `shouldSatisfy` (\ks -> all (`elem` ks) ros)
    let ao = applyAbstractionVerdict Set.empty er (FQUnsafe ros)
    aoRefuted ao `shouldBe` Set.empty
    aoResult ao `shouldBe` FQSafe
    -- the same id without the mark refutes
    aoRefuted (applyAbstractionVerdict Set.empty er { erAbstracted = Map.empty } (FQUnsafe ros))
      `shouldBe` Set.fromList ["s1"]

  -- mutant F2: an id outside withOrigin gets no refute-only copy, even when
  -- the call-pre set names it.
  it "ADV-U2 productPass keeps no copy for an id without an origin" $ do
    let negTwo = FQBinArith FQSub (FQLit 0) (FQLit 2)
        pre1   = FQBinPred FQGe negTwo (FQLit 1)
        divC   = FQBinPred FQGt (FQBinArith FQDiv (FQLit 7) negTwo) (FQLit 0)
        cp     = FQConstraint 1 [] (FQReft "v" FQInt FQTrue) (FQReft "v" FQInt (FQAnd [pre1, divC])) ["g", "call-pre:vf.f"]
        pp'    = productPass (Set.singleton 1) Set.empty Map.empty 100 [cp]
    ppRefuteOnly pp' `shouldBe` []

  -- mutant A4: a refute-only id whose clause is not TRUTH refutes nothing.
  it "ADV-U3 a refute-only id outside the TRUTH partition does not refute" $ do
    er <- emitSrc $ T.unlines
      [ "(module m (export f g)"
      , "  (def f [x: int y: int] -> int (pre (and (>= y 1) (> (/ x y) 0))) (post (> result 0)) (/ x y))"
      , "  (def g [u: int] -> int (post (> result 0)) (f 7 (- 0 2))))" ]
    let ros = Set.toList (erRefuteOnlyIds er)
        er' = er { erConstraintTable = foldr (Map.adjust (\o -> o { coClause = ClauseWd WdPre })) (erConstraintTable er) ros }
    ros `shouldSatisfy` ((== 1) . length)
    aoRefuted (applyAbstractionVerdict Set.empty er' (FQUnsafe ros)) `shouldBe` Set.empty

  -- mutant F9: a function the name-collision guard routed keeps no
  -- refute-only copy.
  it "ADV-U4 a collision-routed function keeps no refute-only copy" $ do
    er <- emitSrc $ T.unlines
      [ "(module m (export f c1)"
      , "  (def f [a: int x: int y: int] -> int (pre (and (>= a 1) (or (< y 1) (> (/ x y) 0)))) (post (> result 0)) 1)"
      , "  (def-shell c1 [p-q: int p_q: int] -> int (pre (>= p_q 1)) (post (> result 0)) (f p_q 7 (- 0 2))))" ]
    erRefuteOnlyIds er `shouldBe` Set.empty
    "c1" `elem` erBodyFallback er `shouldBe` True

  -- mutant F7 and ADV-2: a prefix of conjuncts true on their face keeps no
  -- copy; liquid-fixpoint rejects a goal it simplifies to true ("RHS without
  -- single conjunct") and the whole file stops.
  it "ADV-U5 a prefix of true conjuncts keeps no refute-only copy" $ do
    let negTwo = FQBinArith FQSub (FQLit 0) (FQLit 2)
        divC   = FQBinPred FQGt (FQBinArith FQDiv (FQLit 7) negTwo) (FQLit 0)
        cpWith g = FQConstraint 1 [] (FQReft "v" FQInt FQTrue) (FQReft "v" FQInt (FQAnd [g, divC])) ["g", "call-pre:vf.f"]
        run g  = ppRefuteOnly (productPass (Set.singleton 1) (Set.singleton 1) Map.empty 100 [cpWith g])
    run FQTrue `shouldBe` []
    run (FQBinPred FQGe (FQLit 1) (FQLit 1)) `shouldBe` []
    run (FQBinPred FQGe (FQVar "t") (FQVar "t")) `shouldBe` []
    run (FQOr [FQBinPred FQLt negTwo (FQLit 1), FQVar "b"]) `shouldBe` []
    -- a ground conjunct that is false is kept: it is the refutation
    run (FQBinPred FQGe negTwo (FQLit 1)) `shouldBe` [1]
    run (FQBinPred FQGe (FQVar "t") (FQLit 1)) `shouldBe` [1]

  -- ADV-2 end to end: the call with a ground-true prefix emits no
  -- refute-only copy, so the file's other constraints still reach the solver.
  it "ADV-U6 a call whose prefix is ground-true emits no refute-only copy" $ do
    er <- emitSrc $ T.unlines
      [ "(module m (export f t1)"
      , "  (def f [a: int x: int y: int] -> int (pre (and (>= a 1) (or (< y 1) (> (/ x y) 0)))) (post (> result 0)) 1)"
      , "  (def-shell t1 [u: int] -> int (post (> result 0)) (f 1 7 (- 0 2))))" ]
    erRefuteOnlyIds er `shouldBe` Set.empty

  -- Adversary R3 (mutants S2, S3, S4): the `silent` filter of
  -- applyAbstractionVerdict, one disjunct per mark. ADV-U1 pins only the
  -- abstraction mark. The id is g's refute-only call-pre (unmarked in the
  -- emitted result); each case adds one mark by hand.
  it "ADV-R3-U1 a refute-only id with the callee-post-unassumed or an uncleared product mark refutes nothing; a cleared product mark refutes" $ do
    er <- emitSrc $ T.unlines
      [ "(module m (export f g)"
      , "  (def f [x: int y: int] -> int (pre (and (>= y 1) (> (/ x y) 0))) (post (> result 0)) (/ x y))"
      , "  (def g [u: int] -> int (post (> result 0)) (f 7 (- 0 2))))" ]
    let ros = Set.toList (erRefuteOnlyIds er)
    ros `shouldSatisfy` ((== 1) . length)
    -- unmarked: refutes
    aoRefuted (applyAbstractionVerdict Set.empty er (FQUnsafe ros)) `shouldBe` Set.fromList ["g"]
    -- S2: the callee-post-unassumed mark
    let erC = er { erPostUnassumed = Map.fromList [ (i, "pos-only") | i <- ros ] }
        aoC = applyAbstractionVerdict Set.empty erC (FQUnsafe ros)
    aoRefuted aoC `shouldBe` Set.empty
    aoResult aoC `shouldBe` FQSafe
    -- S3: the product mark, not cleared
    let erP = er { erProductMarked = Set.fromList ros }
        aoP = applyAbstractionVerdict Set.empty erP (FQUnsafe ros)
    aoRefuted aoP `shouldBe` Set.empty
    aoResult aoP `shouldBe` FQSafe
    -- S4: the product mark, cleared by the native recheck: refutes
    aoRefuted (applyAbstractionVerdict (Set.fromList ros) erP (FQUnsafe ros)) `shouldBe` Set.fromList ["g"]

  -- Adversary R3 (mutants T6, T7, T8, CGT, CLT, CNE): the arms of
  -- refutePrefix's `trivTrue` that ADV-U5 does not reach. A conjunct true on
  -- its face is dropped; a ground conjunct that is false is kept (it is the
  -- refutation). liquid-fixpoint 0.9.6.3.7 crashes ("RHS without single
  -- conjunct") on a goal of `2 /= 1` as on `1 >= 1`.
  it "ADV-R3-U2 trivTrue: not, nested and/or, implication and the strict and /= comparisons" $ do
    let negTwo = FQBinArith FQSub (FQLit 0) (FQLit 2)
        divC   = FQBinPred FQGt (FQBinArith FQDiv (FQLit 7) negTwo) (FQLit 0)
        cpWith g = FQConstraint 1 [] (FQReft "v" FQInt FQTrue) (FQReft "v" FQInt (FQAnd [g, divC])) ["g", "call-pre:vf.f"]
        run g  = ppRefuteOnly (productPass (Set.singleton 1) (Set.singleton 1) Map.empty 100 [cpWith g])
    run (FQNot FQFalse) `shouldBe` []                                      -- T6
    run (FQOr [FQAnd [FQTrue, FQTrue], FQVar "b"]) `shouldBe` []           -- T8
    run (FQImplies (FQVar "b") FQTrue) `shouldBe` []                       -- T7
    run (FQBinPred FQNeq (FQLit 2) (FQLit 1)) `shouldBe` []
    run (FQBinPred FQGt (FQLit 1) (FQLit 1)) `shouldBe` [1]                -- CGT
    run (FQBinPred FQLt (FQLit 1) (FQLit 1)) `shouldBe` [1]                -- CLT
    run (FQBinPred FQNeq (FQLit 1) (FQLit 1)) `shouldBe` [1]               -- CNE

  -- Adversary R3 (mutant F8): a function the FREEVAR guard routed keeps no
  -- refute-only copy. k's body names the parameter t, which the constraint
  -- environment does not declare (the DL-7 witness, FREEVAR-PARAM-1 shape);
  -- its call breaks f's pre conjunct a >= 1 before the division by -2.
  -- Without the exclusion, k keeps the copy 0 >= 1 and is refuted while its
  -- twin kc (no refused division) is routed whole and is not. (AOC-B2B step
  -- 3: the earlier witness, an unprinted nullary Leaf, is printed since
  -- step 1; that program is ADV-R3-U3b.)
  it "ADV-R3-U3 a FREEVAR-routed function keeps no refute-only copy" $ do
    er <- emitSrc $ T.unlines
      [ "(module m (export f k)"
      , "  (type T (| Small int) (| Big int))"
      , "  (type W (| Wrap T))"
      , "  (def f [a: int x: int y: int] -> int (pre (and (>= a 1) (or (< y 1) (> (/ x y) 0)))) (post (> result 0)) 1)"
      , "  (def-shell k [t: T] -> W (post (= result (Wrap (Big 0)))) (let [(r (f 0 7 (- 0 2)))] (Wrap t))))" ]
    any (T.isInfixOf "W-FQ-FREEVAR: 'k'" . diagMessage) (erDiagnostics er) `shouldBe` True
    erRefuteOnlyIds er `shouldBe` Set.empty
    "k" `elem` erBodyFallback er `shouldBe` True

  -- AOC-B2B step 3 (operator amendment, block 2): the same exclusion for the
  -- ADT-CARRIER-COLLAPSE-1 firewall. k builds Node (ok Leaf) of a sum
  -- recursive through a Result carrier, so it is routed on
  -- ctor-carrier-collapse; it keeps no refute-only copy of f's broken pre.
  it "ADV-R3-U3b a ctor-carrier-collapse-routed function keeps no refute-only copy" $ do
    er <- emitSrc $ T.unlines
      [ "(module m (export f k)"
      , "  (type Tree (| Leaf) (| Node Result[Tree, string]))"
      , "  (def f [a: int x: int y: int] -> int (pre (and (>= a 1) (or (< y 1) (> (/ x y) 0)))) (post (> result 0)) 1)"
      , "  (def-shell k [u: int] -> Tree (post (= result (Node (ok Leaf)))) (let [(r (f 0 7 (- 0 2)))] (Node (ok Leaf)))))" ]
    lookup "k" (erFallbackConstructs er) `shouldBe` Just ["ctor-carrier-collapse"]
    erRefuteOnlyIds er `shouldBe` Set.empty
    "k" `elem` erBodyFallback er `shouldBe` True
