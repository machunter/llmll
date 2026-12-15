-- | IMAGE-LIB-1 step 1: the determinacy VC (image-library-proposal Rev 4b,
-- Part D, "Exact posts"). The emitter half: the shape of each constraint,
-- that it never enters the main file, that the product pass runs on it, and
-- the fail-closed reading of the solver's answer ('exactPostsOf'). The solver
-- half, through @llmll verify --trust-report --determinacy@, is
-- @scripts/tests/test_determinacy_1.py@, over the same fixture.
module DeterminacySpec (determinacySpec) where

import Test.Hspec

import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.IO as TIO

import LLMLL.Syntax
import LLMLL.Parser (parseTopLevel)
import LLMLL.FixpointIR
import LLMLL.FixpointEmit
  ( EmitResult(..), EmitOptions(..), defaultEmitOptions, emitFixpointWith
  , DetPending(..), buildDeterminacyFile, determinacyResultNames, exactPostsOf )
import LLMLL.DiagnosticFQ (FQVerifyResult(..))
import LLMLL.SolverGuard (ResourceStop(..), StopKind(..), defaultSolverLimits)
import LLMLL.TrustReport (markExactPosts, markRefuted, buildTrustReport, TrustReport(..), TrustEntry(..))

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

fixturePath :: FilePath
fixturePath = "../scripts/tests/fixtures/determinacy_1/det.llmll"

emitWith :: Bool -> Text -> IO EmitResult
emitWith det src = case parseTopLevel GrammarCoreInversion "det.llmll" src of
  Left err    -> error ("parse failed: " <> show err)
  Right stmts -> emitFixpointWith
                   defaultEmitOptions { emitBodyVCs = True, emitDeterminacy = det }
                   "det.llmll" stmts

-- | The determinacy file and its owner map, under the flag.
detOf :: Text -> IO (FQFile, Map.Map FQConstraintId Name)
detOf src = do
  er <- emitWith True src
  case erDeterminacy er of
    Just d  -> pure d
    Nothing -> error "no determinacy file under emitDeterminacy"

-- | The determinacy constraint of one function.
detFor :: Name -> (FQFile, Map.Map FQConstraintId Name) -> Maybe FQConstraint
detFor n (f, owners) =
  case [ c | c <- fqConstraints f, Map.lookup (conId c) owners == Just n ] of
    [c] -> Just c
    _   -> Nothing

symbolsOf :: FQPred -> Set.Set Text
symbolsOf p = case p of
  FQVar x         -> Set.singleton x
  FQBinPred _ a b -> symbolsOf a <> symbolsOf b
  FQBinArith _ a b -> symbolsOf a <> symbolsOf b
  FQAnd ps        -> foldMap symbolsOf ps
  FQOr ps         -> foldMap symbolsOf ps
  FQNot q         -> symbolsOf q
  FQApp f as      -> Set.insert f (foldMap symbolsOf as)
  FQKVar _ as     -> foldMap symbolsOf as
  FQIte a b c     -> symbolsOf a <> symbolsOf b <> symbolsOf c
  FQImplies a b   -> symbolsOf a <> symbolsOf b
  _               -> Set.empty

flatAnd :: FQPred -> [FQPred]
flatAnd (FQAnd ps) = concatMap flatAnd ps
flatAnd p = [p]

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
  FQIte a b e      -> any rawDivision [a, b, e]
  FQImplies a b    -> rawDivision a || rawDivision b
  _                -> False

n1, n2 :: Text
(n1, n2) = determinacyResultNames

detPending :: Name -> FQPred -> DetPending
detPending nm post = DetPending
  { dpName = nm, dpEnv = [0], dpSort = FQInt, dpPre = Nothing, dpPost = post, dpStmt = 0 }

paramX :: FQBind
paramX = FQBind 0 "x" (FQReft "v" FQInt FQTrue)

emptyMain :: FQFile
emptyMain = FQFile [] [] [] [paramX] []

-- ---------------------------------------------------------------------------
-- Spec
-- ---------------------------------------------------------------------------

determinacySpec :: Spec
determinacySpec = describe "IMAGE-LIB-1: the determinacy VC (Part D, exact posts)" $ do
  src <- runIO (TIO.readFile fixturePath)

  it "D-H1 the constraint has two distinct fresh result binders, the post at each, and the goal r1 = r2" $ do
    d@(f, _) <- detOf src
    n1 `shouldNotBe` n2
    case detFor "hflip-x" d of
      Nothing -> expectationFailure "no determinacy constraint for hflip-x"
      Just c  -> do
        reftPred (conRhs c) `shouldBe` FQBinPred FQEq (FQVar n1) (FQVar n2)
        let bmap = Map.fromList [ (bindId b, b) | b <- fqBinds f ]
            envNames = [ bindName b | i <- conEnv c, Just b <- [Map.lookup i bmap] ]
            resIds = [ i | i <- conEnv c, Just b <- [Map.lookup i bmap], bindName b `elem` [n1, n2] ]
        filter (`elem` [n1, n2]) envNames `shouldBe` [n1, n2]
        length (Set.fromList resIds) `shouldBe` 2
        let lhs = flatAnd (reftPred (conLhs c))
            post r = FQBinPred FQEq (FQVar r) (FQBinArith FQSub (FQBinArith FQSub (FQVar "w") (FQLit 1)) (FQVar "x"))
        lhs `shouldContain` [post n1]
        lhs `shouldContain` [post n2]
        -- `result` itself is substituted away; it is only the bound variable.
        Set.member "result" (symbolsOf (reftPred (conLhs c))) `shouldBe` False

  it "D-H2 the post is substituted at both binders, not at one of them and `result`" $ do
    d <- detOf src
    case detFor "or-post" d of
      Nothing -> expectationFailure "no determinacy constraint for or-post"
      Just c  -> do
        let ors = [ p | p@(FQOr _) <- flatAnd (reftPred (conLhs c)) ]
        length ors `shouldBe` 2
        map (\p -> Set.member n1 (symbolsOf p)) ors `shouldBe` [True, False]
        map (\p -> Set.member n2 (symbolsOf p)) ors `shouldBe` [False, True]

  it "D-H3 the pre is in the lhs" $ do
    d <- detOf src
    case detFor "pn" d of
      Nothing -> expectationFailure "no determinacy constraint for pn"
      Just c  -> flatAnd (reftPred (conLhs c)) `shouldContain` [FQBinPred FQGe (FQVar "x") (FQLit 0)]

  it "D-H4 the main .fq text is byte-identical with the flag on and off" $ do
    on  <- emitWith True src
    off <- emitWith False src
    erFQText on `shouldBe` erFQText off
    erFQFile on `shouldBe` erFQFile off
    erDeterminacy off `shouldSatisfy` (\x -> case x of { Nothing -> True; Just _ -> False })

  it "D-H5 one constraint per body-faithful int or bool function; none for a fallback" $ do
    (f, owners) <- detOf src
    Set.fromList (Map.elems owners) `shouldBe`
      -- AoC B5 (operator amendment 10): string-post's clause `string-concat` now
      -- translates (llmllStrCat), so its body is emit-faithful and gets a
      -- constraint here; the verify run then marks it an abstraction fallback
      -- and never reports it post_exact (pytest test_determinacy_1 D5, D6).
      Set.fromList ["hflip-x", "hflip-range", "or-post", "row-of", "is-pos", "pn", "string-post"]
    length (fqConstraints f) `shouldBe` Map.size owners
    -- the bool return binds both result binders at bool
    case detFor "is-pos" (f, owners) of
      Nothing -> expectationFailure "no determinacy constraint for is-pos"
      Just c  -> do
        let bmap = Map.fromList [ (bindId b, b) | b <- fqBinds f ]
        [ reftSort (bindReft b) | i <- conEnv c, Just b <- [Map.lookup i bmap], bindName b `elem` [n1, n2] ]
          `shouldBe` [FQBool, FQBool]

  it "D-H6 a bytes return gets no determinacy constraint" $ do
    (_, owners) <- detOf $ T.unlines
      [ "(def inv-at [buf: bytes i: int] -> int"
      , "  (pre (and (>= i 0) (< i (bytes-length buf))))"
      , "  (post (= result (- 255 (bytes-get buf i))))"
      , "  (- 255 (bytes-get buf i)))"
      , "(def copy [buf: bytes] -> bytes"
      , "  (post (= (bytes-length result) (bytes-length buf)))"
      , "  buf)" ]
    Map.elems owners `shouldBe` ["inv-at"]

  it "D-H7 the product pass runs on the determinacy file: row-of has one shared div##k and no raw division" $ do
    d@(f, _) <- detOf src
    case detFor "row-of" d of
      Nothing -> expectationFailure "no determinacy constraint for row-of"
      Just c  -> do
        let bmap = Map.fromList [ (bindId b, b) | b <- fqBinds f ]
            preds = reftPred (conLhs c) : reftPred (conRhs c)
                      : [ reftPred (bindReft b) | i <- conEnv c, Just b <- [Map.lookup i bmap] ]
            divs = Set.filter ("div##" `T.isPrefixOf`) (foldMap symbolsOf preds)
        any rawDivision preds `shouldBe` False
        Set.size divs `shouldBe` 1
        let lhs = flatAnd (reftPred (conLhs c))
            dv = FQVar (Set.findMin divs)
        lhs `shouldContain` [FQBinPred FQEq (FQVar n1) dv]
        lhs `shouldContain` [FQBinPred FQEq (FQVar n2) dv]

  it "D-H8 a product-pass refusal, a free symbol and a name collision each drop the constraint" $ do
    -- a monomial of degree 7 is over the limit (MUL-VAR-1 "Limits")
    let deg7 = foldr1 (FQBinArith FQMul) (replicate 7 (FQVar "x"))
        refused = detPending "big" (FQBinPred FQEq (FQVar "result") deg7)
        free    = detPending "free" (FQBinPred FQEq (FQVar "result") (FQVar "nowhere"))
        clash   = (detPending "clash" (FQBinPred FQEq (FQVar "result") (FQVar "result-det1"))) { dpEnv = [0, 1] }
        ok      = detPending "ok" (FQBinPred FQEq (FQVar "result") (FQVar "x"))
        mainF   = emptyMain { fqBinds = [paramX, FQBind 1 "result-det1" (FQReft "v" FQInt FQTrue)] }
        (f, owners) = buildDeterminacyFile mainF (fqBinds mainF) 2
                        (Set.fromList ["big", "free", "clash", "ok"]) [refused, free, clash, ok]
    Map.elems owners `shouldBe` ["ok"]
    map conId (fqConstraints f) `shouldBe` Map.keys owners
    -- a function that is not body-faithful (routed) is dropped too
    let (_, owners2) = buildDeterminacyFile emptyMain [paramX] 1 Set.empty [ok]
    owners2 `shouldBe` Map.empty

  it "D-H9 exactPostsOf: only SAFE, or UNSAFE on attributed ids, gives true" $ do
    let owners = Map.fromList [(0, "a"), (1, "b")]
        cands  = ["a", "b", "c"]
        stop   = ResourceStop StopTime defaultSolverLimits 0 1.0
    exactPostsOf cands owners (Just FQSafe) `shouldBe` Map.fromList [("a", True), ("b", True), ("c", False)]
    exactPostsOf cands owners (Just (FQUnsafe [1])) `shouldBe` Map.fromList [("a", True), ("b", False), ("c", False)]
    let allFalse = Map.fromList [ (n, False) | n <- cands ]
    exactPostsOf cands owners (Just (FQUnsafe [])) `shouldBe` allFalse
    exactPostsOf cands owners (Just (FQUnsafe [7])) `shouldBe` allFalse
    exactPostsOf cands owners (Just (FQError "boom")) `shouldBe` allFalse
    exactPostsOf cands owners (Just (FQResourceLimit stop)) `shouldBe` allFalse
    exactPostsOf cands owners Nothing `shouldBe` allFalse

  it "D-H10 two determinacy constraints for one name: one failing makes the name not exact" $ do
    let owners = Map.fromList [(0, "a"), (1, "a")]
    exactPostsOf ["a"] owners (Just (FQUnsafe [1])) `shouldBe` Map.fromList [("a", False)]

  -- Soundness adversary attempt 3: kills the mutants that drop the refuted
  -- check from 'markExactPosts' (TrustReport) and from the candidate list
  -- (Main). End to end a refuted entry is never at a verified headline today,
  -- so only a unit example sees the filter. 'markRefuted' adds a drift and the
  -- refuted set; it leaves the sidecar's verified level in place.
  it "D-A3 markExactPosts: a refuted entry gets no key, even at a verified headline" $ do
    let post = Just (EApp "=" [EVar "result", EVar "x"])
        stmt = SDef "f" [("x", TInt)] (Just TInt)
                 (Contract Nothing Nothing post Nothing Nothing [] []) (EVar "x")
        verifiedCS = ContractStatus Nothing
          (Just (EvidenceRecord (DLVerified "liquid-fixpoint") True Nothing [] False Nothing Nothing False Nothing False []))
          []
        base = buildTrustReport Map.empty [stmt] (Map.fromList [("f", verifiedCS)])
        keyOf r = [ tePostExact e | e <- trEntries r, teName e == "f" ]
    keyOf (markExactPosts (Map.fromList [("f", True)]) base) `shouldBe` [Just True]
    keyOf (markExactPosts (Map.fromList [("f", True)]) (markRefuted (Set.fromList ["f"]) base))
      `shouldBe` [Nothing]
