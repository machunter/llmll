-- | EMITTER-STRUCTURE-1: tests of the emitter's named arguments
-- ('LLMLL.Emit.Env'). Each test tells two arguments of the same type apart
-- that no other test and no corpus file does. Every description starts with
-- the row's name.
module EmitStructureSpec (emitStructureSpec) where

import Test.Hspec

import Control.Monad (forM_)
import Data.List (nub)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.Syntax
import LLMLL.Parser (parseExpr, parseTopLevel)
import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.Env (MatchCtx(..))
import LLMLL.FixpointIR
import LLMLL.FixpointEmit
  ( EmitResult(..), EmitOptions(..), defaultEmitOptions, emitFixpoint, emitFixpointWith
  , BodyVC(..), CallSite(..), PreObl(..), SortEnv, ContractEnv, buildContractEnv, bodyToPredFrom, bodyToPredFromRS
  , CongKey, addCongruence, setCallVCContinuation )

parseSrc :: Text -> [Statement]
parseSrc src = case parseTopLevel GrammarCoreInversion "w1.llmll" src of
  Left err    -> error ("parse failed: " <> show err)
  Right stmts -> stmts

-- | One function with a pre only, one with a post only, one whose post the
-- emitter cannot translate, and one that calls a contracted function.
sinkSrc :: Text
sinkSrc = T.unlines
  [ "(def-shell onlypre [x: int] -> int (pre (>= x 0)) x)"
  , "(def-shell onlypost [x: int] -> int (post (>= result 0)) 1)"
  , "(def-shell skipped [x: int] -> int (post (>= (/ result 0) 0)) 1)"
  , "(def-shell callsit [x: int] -> int (pre (>= x 1)) (post (>= result 0)) (onlypre x))"
  ]

-- | The six name lists the emitter fills through six actions of one type,
-- @Text -> IO ()@.
data Routed = Routed
  { rSkipped, rBodyFaithful, rEmittedPre, rEmittedPost, rCallPre, rOverflow :: [Text]
  } deriving (Show, Eq)

routed :: EmitResult -> Routed
routed er = Routed
  { rSkipped      = erSkipped er
  , rBodyFaithful = erBodyFaithfulFns er
  , rEmittedPre   = erEmittedPre er
  , rEmittedPost  = erEmittedPost er
  , rCallPre      = erCallPreFns er
  , rOverflow     = erOverflowTaintedFns er
  }

-- ---------------------------------------------------------------------------
-- The environment of the body translator
-- ---------------------------------------------------------------------------

exprOf :: Text -> Expr
exprOf src = case parseExpr "env.llmll" src of
  Left err -> error ("parse failed: " <> show err)
  Right e  -> e

-- | The imported callee @m.h@, whose post divides by its second parameter.
divCallee :: ContractEnv
divCallee = Map.mapKeys (const "m.h") $ buildContractEnv $ parseSrc
  "(def-shell h [x: int d: int] -> int (pre (>= d 1)) (post (= result (/ x d))) (/ x d))"

-- | The conjuncts of the post assumed at @(m.h a b)@, for these proved callees
-- and this recursive set.
assumedAt :: Set.Set Name -> Set.Set Name -> [FQPred]
assumedAt proved scc =
  case snd (bodyToPredFromRS 0 intAB Map.empty Map.empty Map.empty noMatchCtx proved divCallee scc
              (EApp "m.h" [EVar "a", EVar "b"])) of
    Just (CallVC CallSite{ cvPostAssumption = Just p } _) -> conjuncts p
    other -> error ("no assumed post: " <> show other)
  where
    noMatchCtx = MatchCtx { mcCtorSums = Map.empty, mcPairSorts = Map.empty, mcDeclTags = Map.empty, mcCtorData = Map.empty }
    intAB = Map.fromList [("a", FQInt), ("b", FQInt)] :: SortEnv
    conjuncts (FQAnd ps) = concatMap conjuncts ps
    conjuncts p          = [p]

-- | The constraints of @c@ whose failure rests on a payload fact that nothing
-- proves: each clause with the parameter the fact comes from.
payloadMarks :: Text -> IO [(Text, Text)]
payloadMarks src = do
  er <- emitFixpointWith defaultEmitOptions { emitBodyVCs = True } "w2.llmll" (parseSrc src)
  pure (nub [ (coClause o, from) | (cid, from) <- Map.toList (erPayloadUnassumed er)
                                 , Just o <- [Map.lookup cid (erConstraintTable er)], coFunction o == "c" ])

-- ---------------------------------------------------------------------------
-- The marks of a call node
-- ---------------------------------------------------------------------------

-- | A call node as the mark tests read it: the callee, the argument
-- expressions, whether an authored post was not assumed, the congruence key,
-- the tags of the extra obligations and the number of post parts.
type Marks = (Name, [Expr], Bool, Maybe CongKey, [Text], Int)

-- | A call node's marks and its continuation.
marksOf :: BodyVC -> Maybe (Marks, BodyVC)
marksOf vc = case vc of
  CallVC site k -> Just ( ( cvCallee site, cvArgExprs site, cvPostUnassumed site, cvCongKey site
                          , map poTag (cvPreParts site), length (cvPostParts site) )
                        , k )
  _             -> Nothing

-- | A call node with a value of its own in every field, over a continuation.
handNode :: BodyVC -> BodyVC
handNode k = CallVC
  { cvSite = CallSite
      { cvCallee         = "g"
      , cvArgs           = [FQVar "y"]
      , cvArgExprs       = [EVar "y"]
      , cvPreObligation  = Just (FQBinPred FQGe (FQVar "y") (FQLit 1))
      , cvPostAssumption = Just (FQBinPred FQEq (FQVar "r") (FQLit 2))
      , cvPostParts      = [("lemma", FQBinPred FQEq (FQVar "r") (FQLit 2))]
      , cvResultVar      = "r"
      , cvResultSort     = FQStr
      , cvCongKey        = Just ("g", [FQInt])
      , cvPostUnassumed  = True
      , cvPreParts       = [PreObl "part" [("i", FQInt)] (FQBinPred FQGe (FQVar "i") (FQLit 3))]
      }
  , cvContinuation = k
  }

-- | The marks of every call node, in tree order.
nodesOf :: BodyVC -> [Marks]
nodesOf vc = case vc of
  SimpleVC {}      -> []
  BranchVC _ _ t e -> nodesOf t ++ nodesOf e
  _                -> maybe [] (\(m, k) -> m : nodesOf k) (marksOf vc)

-- | The body tree of a program over @y@, @n@ (int) and @b@ (bool). The posts of
-- @g@ and @rg@ divide by zero, so no call assumes them.
marksTree :: Text -> BodyVC
marksTree src =
  case snd (bodyToPredFrom 0 (Map.fromList [("y", FQInt), ("n", FQInt), ("b", FQBool)]) callees Set.empty (exprOf src)) of
    Just vc -> vc
    Nothing -> error ("the body translator fell back on " <> T.unpack src)
  where
    callees = buildContractEnv $ parseSrc $ T.unlines
      [ "(def-shell g [x: int] -> int (post (>= (/ result 0) 0)) x)"
      , "(def-shell rg [x: int] -> Result[int, int] (post (>= (/ result 0) 0)) (ok x))"
      , "(def-shell gen [i: int] -> int (post (>= result 0)) 0)"
      ]

emitStructureSpec :: Spec
emitStructureSpec = describe "EMITTER-STRUCTURE-1: the emitter's named arguments" $ do
  -- Over the two modes the six lists are pairwise different, so a swap of any
  -- two of the six actions fails one of these two tests.
  it "EMITTER-STRUCTURE-1 sink routing, contracts only: skipped, emitted pre and emitted post reach their own lists" $ do
    er <- emitFixpoint "w1.llmll" (parseSrc sinkSrc)
    routed er `shouldBe` Routed
      { rSkipped      = ["skipped"]
      , rBodyFaithful = []
      , rEmittedPre   = ["onlypre", "callsit"]
      , rEmittedPost  = ["onlypost", "callsit"]
      , rCallPre      = []
      , rOverflow     = []
      }
  it "EMITTER-STRUCTURE-1 sink routing, body VCs: body-faithful and call-pre reach their own lists" $ do
    er <- emitFixpointWith defaultEmitOptions { emitBodyVCs = True } "w1.llmll" (parseSrc sinkSrc)
    routed er `shouldBe` Routed
      { rSkipped      = []
      , rBodyFaithful = ["onlypost", "callsit"]
      , rEmittedPre   = []
      , rEmittedPost  = []
      , rCallPre      = ["callsit"]
      , rOverflow     = []
      }

  -- The proved callees and the recursive set are both sets of names. Read in the
  -- wrong place, a recursive callee's division post is assumed as if proved.
  describe "the body translator's environment" $ do
    let bAtLeast1 = FQBinPred FQGe (FQVar "b") (FQLit 1)
        bNotZero  = FQBinPred FQNeq (FQVar "b") (FQLit 0)
    it "EMITTER-STRUCTURE-1 environment routing: a proved callee's division post gives a divisor of at least 1" $ do
      assumedAt (Set.singleton "m.h") Set.empty `shouldContain` [bAtLeast1]
    it "EMITTER-STRUCTURE-1 environment routing: a callee in the recursive set only gives a divisor that is not 0" $ do
      let ps = assumedAt Set.empty (Set.singleton "m.h")
      ps `shouldContain` [bNotZero]
      ps `shouldNotContain` [bAtLeast1]
    -- Kept at the outer environment, either arm below has no sort for its payload
    -- and the whole match falls back.
    it "EMITTER-STRUCTURE-1 environment routing: the Error arm of a Result builtin reads its own payload" $
      case snd (bodyToPredFrom 0 Map.empty Map.empty Set.empty
                  (exprOf "(match (list-head xs) ((Success s) \"a\") ((Error e) e))")) of
        Just (CallVC CallSite{ cvCallee = callee } (BranchVC _ _ _ errArm)) -> do
          callee `shouldBe` "list-head"
          errArm `shouldBe` SimpleVC [] (FQVar "_bv_e_1")
        other -> expectationFailure ("expected the list-head call over a branch, got: " <> show other)
    it "EMITTER-STRUCTURE-1 environment routing: the second arm of an opaque Result match reads its own payload" $
      case snd (bodyToPredFrom 0 (Map.fromList [("r$ok", FQInt), ("r$err", FQInt), ("r$tag", FQInt)]) Map.empty Set.empty
                  (exprOf "(match r ((Success s) s) ((Error e) e))")) of
        Just (BranchVC guard _ okArm errArm) -> do
          guard `shouldBe` FQBinPred FQEq (FQVar "r$tag") (FQLit 0)
          okArm `shouldBe` SimpleVC [] (FQVar "_bv_s_0")
          errArm `shouldBe` SimpleVC [] (FQVar "_bv_e_1")
        other -> expectationFailure ("expected one branch, got: " <> show other)

    -- The declared type of a match's scrutinee and payloads is in scope inside the
    -- match only. A match on a projection is linked to no other value, so without
    -- that type its payload has no mark, and a proof that needs the payload's
    -- unassumed refinement is reported as REFUTED.
    let s4   = "(type S4 (where [s: int] (< s 4)))"
        t    = "(type T (| A S4) (| B) (| D int))"
        c sig scr = "(def-shell c " <> sig <> " -> int (post (< result 4)) " <> scr <> ")"
        inner = "(match (first w) ((Success k) k) ((Error f) 0))"
    it "EMITTER-STRUCTURE-1 declared types: a user-sum match on a projection knows its scrutinee" $
      payloadMarks (s4 <> t <> c "[p: (T, int)]" "(match (first p) ((A k) k) ((B) 0) ((D j) 1))")
        >>= (`shouldBe` [("body-post-then", "p")])
    it "EMITTER-STRUCTURE-1 declared types: each arm of a Result match on a projection knows its payload" $ do
      payloadMarks (s4 <> c "[p: (Result[(Result[S4, string], int), string], int)]"
                     ("(match (first p) ((Success w) " <> inner <> ") ((Error e) 0))"))
        >>= (`shouldBe` [("body-post-then", "p")])
      payloadMarks (s4 <> c "[p: (Result[string, (Result[S4, string], int)], int)]"
                     ("(match (first p) ((Success e) 0) ((Error w) " <> inner <> "))"))
        >>= (`shouldBe` [("body-post-else", "p")])

  -- Every rebuild of a call node carries each mark through. A lost 'cvPreParts'
  -- is a lost proof obligation; a lost 'cvPostUnassumed' turns a fallback into a
  -- refutation; a lost 'cvArgExprs' moves an obligation id.
  describe "a rebuilt call node keeps its marks" $ do
    let g = ("g", [EVar "y"], True, Just ("g", [FQInt]), [], 0)
        r = ("rg", [EVar "y"], True, Nothing, [], 0)
        t = ("bytes-tabulate", [], False, Nothing, ["byte-range:gen"], 1)
        inOperand = "(let [(x (bytes-tabulate n gen))] (bytes-length x))"
        keeps what src want =
          it ("EMITTER-STRUCTURE-1 call marks: " <> what) $ nodesOf (marksTree src) `shouldBe` want
    keeps "a let-bound call" "(let [(x (g y))] (+ x 1))" [g]
    keeps "a call under an operator, grafted into a let" "(let [(x (+ 1 (g y)))] x)" [g]
    keeps "a call in each arm of an if, grafted into a let" "(let [(x (if b (g y) (+ 1 (g y))))] x)" [g, g]
    keeps "a call after a let of a plain value" "(let [(x (+ y 1))] (g y))" [g]
    keeps "a call as the scrutinee of a match" "(match (rg y) ((Success s) s) ((Error e) 0))" [r]
    keeps "a let-bound bytes-tabulate" inOperand [t]
    keeps "a bytes-tabulate under an operator, grafted into a let" "(let [(x (bytes-length (bytes-tabulate n gen)))] x)" [t]
    keeps "a bytes-tabulate after a let of a plain value" "(let [(x (+ y 1))] (bytes-tabulate n gen))" [t]
    it "EMITTER-STRUCTURE-1 call marks: a bytes-tabulate after the congruence pass" $
      nodesOf (addCongruence (marksTree inOperand)) `shouldBe` [t]
    it "EMITTER-STRUCTURE-1 call marks: a replaced continuation changes nothing else, and only the identity is replaced" $ do
      let identity = SimpleVC [] (FQVar "r")
          newCont  = SimpleVC [] (FQLit 7)
      setCallVCContinuation (handNode identity) newCont `shouldBe` handNode newCont
      setCallVCContinuation (handNode newCont) identity `shouldBe` handNode newCont
    -- ADV-ES3-1: 'Marks' reads 6 of the 11 fields of a call node. This test reads
    -- 'cvArgs', 'cvPreObligation' and 'cvPostAssumption', which a rebuild could drop.
    it "EMITTER-STRUCTURE-1 call marks: ADV-ES3-1 each rebuild keeps the arguments, the pre and the post" $ do
      let callee = buildContractEnv (parseSrc "(def-shell h [x: int] -> int (pre (>= x 0)) (post (>= result x)) x)")
          y      = FQVar "y"
          site src = case snd (bodyToPredFrom 0 (Map.fromList [("y", FQInt)]) callee Set.empty (exprOf src)) of
            Just vc@(CallVC c _) -> (c, addCongruence vc)
            other -> error ("no call node: " <> show other)
          want src = do
            let (c, congr) = site src
            cvArgs c `shouldBe` [y]
            cvPreObligation c `shouldBe` Just (FQBinPred FQGe y (FQLit 0))
            cvPostAssumption c `shouldBe` Just (FQBinPred FQGe (FQVar (cvResultVar c)) y)
            case congr of
              CallVC c' _ -> c' `shouldBe` c      -- one call only: the pass adds no fact
              other       -> expectationFailure (show other)
      want "(h y)"                          -- the arm itself
      want "(let [(x (h y))] (+ x 1))"      -- the let identity rebuild
      want "(let [(x (+ 1 (h y)))] x)"      -- graftFrom
      want "(let [(x (+ y 1))] (h y))"      -- prependLB
    -- ADV-ES3-4: the builtin arms with no precondition keep their arguments too. Test
    -- P1 reads 'cvArgs' only where the arm has a precondition.
    forM_ [ ("(bit-and y 1)", [FQVar "y"]), ("(bytes-widen buf)", [FQVar "buf"])
          , ("(bytes-concat buf b2)", [FQVar "buf", FQVar "b2"]), ("(bytes-to-list buf)", [FQVar "buf"])
          , ("(bytes-from-string str)", [FQVar "str"]) ] $ \(src, want) ->
      it ("EMITTER-STRUCTURE-1 call marks: ADV-ES3-4 the arguments of " <> T.unpack src) $
        case snd (bodyToPredFrom 0 (Map.fromList [("y", FQInt)]) Map.empty Set.empty (exprOf src)) of
          Just (CallVC c _) -> cvArgs c `shouldBe` want
          other             -> expectationFailure ("no call node: " <> show other)
