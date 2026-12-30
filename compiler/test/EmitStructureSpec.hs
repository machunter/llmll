-- | EMITTER-STRUCTURE-1: tests of the emitter's named arguments
-- ('LLMLL.Emit.Env'). Each test tells two arguments of the same type apart
-- that no other test and no corpus file does. The tables at the end record
-- what each clause tag and each type gives today. Every description starts
-- with the row's name.
module EmitStructureSpec (emitStructureSpec) where

import Test.Hspec
import Test.QuickCheck (Gen, arbitrary, conjoin, elements, forAll, listOf, oneof, (.&&.), (===))
import qualified Test.QuickCheck as QC

import Control.Monad (forM_)
import Data.List (nub, sortOn)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.Syntax
import LLMLL.Parser (parseExpr, parseTopLevel)
import LLMLL.DiagnosticFQ
  ( ConstraintOrigin(..), FQVerifyResult(..), WdFailKind(..), WdReportCtx(..)
  , emptyWdReportCtx, fqResultToReportWD, isWdClause )
import LLMLL.Diagnostic (Diagnostic(..), DiagnosticReport(..), Severity(..))
import LLMLL.AbstractionVerdict (AbstractionOutcome(..), applyAbstractionVerdict)
import qualified LLMLL.AbstractionVerdict as AV
import qualified LLMLL.ProductRecheck as PR
import qualified LLMLL.ProductNF as PNF
import LLMLL.ObligationAssembly
  ( ObligationKind(..), ObligationObj(..), assembleConstraintObligations, assembleSafePreObligations, deriveBacking )
import LLMLL.ObligationMining (ObligationSuggestion(..), SuggestionStrength(..), mineObligations)
import LLMLL.PatchApply (CalleePreUnmet(..), calleePreUnmet)
import LLMLL.TrustReport (buildTrustReport)
import LLMLL.Emit.Env (FallbackCause(..), MatchCtx(..))
import LLMLL.Emit.Sort (leafSort, predSortOf)
import qualified LLMLL.Emit.Tag as Tag
import TagText (clauseText)
import LLMLL.FixpointIR
import LLMLL.FixpointEmit
  ( EmitResult(..), EmitOptions(..), defaultEmitOptions, emitFixpoint, emitFixpointWith
  , BodyVC(..), CallSite(..), PreObl(..), SortEnv, ContractEnv, buildContractEnv, bodyToPredFrom, bodyToPredFromRS
  , CongKey, addCongruence, setCallVCContinuation
  , AliasMap, typeToSort, typeToSortA, divDefsOf, productRefusalCause )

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
  pure (nub [ (clauseText o, from) | (cid, from) <- Map.toList (erPayloadUnassumed er)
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

-- ---------------------------------------------------------------------------
-- Every clause tag through every reader
-- ---------------------------------------------------------------------------

-- | The clause of a constraint origin, from its text in 'tagRows'. The one
-- place where the tag table names the type of a clause.
tagOf :: Text -> Tag.ClauseTag
tagOf t = case lookup t (zip (map fst tagRows) clauseTags) of
  Just tag -> tag
  Nothing  -> error ("no clause tag has the text " <> show t)

-- | The divisors that 'divDefsOf' finds in these constraints. The table is the
-- one that belongs to them.
divDefsAt :: Map.Map FQConstraintId ConstraintOrigin -> [FQConstraint] -> Map.Map FQConstraintId PNF.Poly
divDefsAt = divDefsOf

-- | What the readers of a clause tag answer for one constraint of @f@, with
-- id 5, at site @SITE@.
data TagRow = TagRow
  { tgPartitions :: (Text, Text)
    -- ^ 'AV.partitionOf', 'PR.partitionOf'
  , tgWd         :: Bool
  , tgBacks      :: [ObligationKind]   -- ^ the kinds that 'deriveBacking' calls smt
  , tgObligation :: [(ObligationKind, Text)]
    -- ^ the obligation of the failed id. The id holds the channel
  , tgSafePre    :: [Text]             -- ^ the ids of the safe pre-obligations
  , tgDivisor    :: Bool               -- ^ 'divDefsOf', for the goal @d >= 1@
  , tgRefusal    :: FallbackCause      -- ^ 'productRefusalCause'
  , tgUnmet      :: Maybe (Text, Text) -- ^ 'calleePreUnmet': the callee and its pre
  , tgVerdict    :: [Text]             -- ^ the hard sets of the verdict that hold @f@
  , tgMined      :: [(Text, Text, Text, SuggestionStrength)]
    -- ^ 'mineObligations': callee, clause, suggestion, strength
  , tgMessages   :: [(Severity, Maybe Text, Text)]
    -- ^ the report of the failed id: plain; @f@ has a complete failing
    -- definedness id; it has a marked one; id 5 is marked with cause @K@
  } deriving (Show, Eq)

tagSrc :: Text
tagSrc = T.unlines
  [ "(def-shell g [n: int] -> int (pre (>= n 1)) (post (>= result 1)) n)"
  , "(def-shell f [x: int d: int] -> int (pre (>= x 0)) (post (>= result 0)) (g x))"
  ]

tagRow :: Text -> IO TagRow
tagRow t = do
  er0 <- emitFixpointWith defaultEmitOptions { emitBodyVCs = True } "t.llmll" stmts
  let er      = er0 { erConstraintTable = table }
      verdict = applyAbstractionVerdict Set.empty er failed
  pure TagRow
    { tgPartitions = (avText (AV.partitionOf tag), prText (PR.partitionOf tag))
    , tgWd         = isWdClause tag
    , tgBacks      = [ k | k <- [HoleObligation, ContractObligation, PreconditionObligation, TerminationObligation, BranchObligation]
                         , deriveBacking table "f" k == "smt" ]
    , tgObligation = [ (ooKind o, ooId o)
                     | o <- assembleConstraintObligations stmts cenv table (Just failed) trust ["f", "g"] [] [] Set.empty Set.empty [5] ]
    , tgSafePre    = [ ooId o
                     | o <- assembleSafePreObligations stmts cenv table (Just FQSafe) trust ["f", "g"] [] [] Set.empty Set.empty ]
    , tgDivisor    = Map.keys (divDefsAt table [constraint]) == [5]
    , tgRefusal    = productRefusalCause False [(tag, PNF.Refusal "nonlinear:*" "test", constraint)]
    , tgUnmet      = (\c -> (cpuCallee c, cpuRequiredPre c)) <$> calleePreUnmet stmts table [5]
    , tgVerdict    = [ nm | (nm, fns) <- [("refuted", aoRefuted verdict), ("ill-defined", aoIllDefined verdict), ("measure-bad", aoMeasureBad verdict)]
                          , Set.member "f" fns ]
    , tgMined      = [ (osCallee s, osClause s, osSuggestion s, osStrength s) | s <- mineObligations table failed trust stmts ]
    , tgMessages   = [ (diagSeverity d, diagKind d, diagMessage d)
                     | ctx <- [ emptyWdReportCtx
                              , emptyWdReportCtx { wrWdFailing = Map.fromList [("f", WdComplete)] }
                              , emptyWdReportCtx { wrWdFailing = Map.fromList [("f", WdMarkedOnly)] }
                              , emptyWdReportCtx { wrMarkedIds = Set.singleton 5, wrMarkCause = Map.fromList [(5, "K")] } ]
                     , d <- reportDiagnostics (fqResultToReportWD "t.llmll" table ctx failed) ]
    }
  where
    tag    = tagOf t
    stmts  = parseSrc tagSrc
    cenv   = buildContractEnv stmts
    trust  = buildTrustReport Map.empty stmts Map.empty
    failed = FQUnsafe [5]
    table  = Map.fromList [(5, ConstraintOrigin "f" tag "/p" "t.llmll" (Just "SITE"))]
    constraint = FQConstraint 5 [] (FQReft "v" FQInt FQTrue)
                   (FQReft "v" FQInt (FQBinPred FQGe (FQVar "d") (FQLit 1))) ["f", t]
    avText p = case p of
      AV.PTruth -> "truth"
      AV.PWd    -> "definedness"
      AV.PMeas  -> "measure"
    prText p = case p of
      PR.PTruth       -> "truth"
      PR.PDefinedness -> "definedness"
      PR.PMeasure     -> "measure"

-- | Clause tags with today's answers: every form that the emitter writes, and
-- three @call-pre:@ texts that only a user function's name can give
-- (@bytes-tabulatex@, @a:b@, @bytes-tabulate:foo@).
tagRows :: [(Text, TagRow)]
tagRows =
  [ ("pre", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [ContractObligation]
      , tgObligation = [(ContractObligation, "oblig:f:contract:3e8d3243e99c:e2cfbe04cdb2")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackContractPre, tgUnmet = Nothing, tgVerdict = ["refuted"]
      , tgMined = [("f", "pre", "pre-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Verified)]
      , tgMessages = alike
          (unsafe "pre-condition of 'f' not verified (constraint #5)")
          (mayFail "pre-condition of 'f' may fail: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("post", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [ContractObligation]
      , tgObligation = [(ContractObligation, "oblig:f:contract:3e8d3243e99c:e2cfbe04cdb2")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["refuted"]
      , tgMined = [("g", "post", "Producer 'g' does not guarantee the post-condition required by 'f'. Candidate strengthening: add postcondition on 'g'.", Verified)]
      , tgMessages = alike
          (unsafe "post-condition of 'f' not verified (constraint #5)")
          (mayFail "post-condition of 'f' may fail: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("decreases", TagRow
      { tgPartitions = ("measure", "measure"), tgWd = False, tgBacks = [TerminationObligation]
      , tgObligation = [(TerminationObligation, "oblig:f:termination:3e8d3243e99c:0b5348ee8c54")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["measure-bad"]
      , tgMined = [("f", "decreases", "decreases-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages =
          [ unsafe "decreases-condition of 'f' not verified: the measure may be negative where the pre holds (each component must be >= 0 under the pre) (constraint #5)"
          , unsafe "decreases-condition of 'f' not verified: the measure may be negative where the pre holds (each component must be >= 0 under the pre); the counter-example may sit at a point where the clause is undefined; fix the ill-defined clause first (constraint #5)"
          , unsafe "decreases-condition of 'f' not verified: the measure may be negative where the pre holds (each component must be >= 0 under the pre); the counter-example may sit at a point where the clause is not proved defined (constraint #5)"
          , mayFail "decreases-condition of 'f' may fail: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)" ]
      })
  , ("descent", TagRow
      { tgPartitions = ("measure", "measure"), tgWd = False, tgBacks = []
      , tgObligation = [(TerminationObligation, "oblig:f:termination:3e8d3243e99c:0b5348ee8c54")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["measure-bad"]
      , tgMined = [("f", "descent", "descent-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages =
          [ unsafe "descent-condition of 'f' not verified: the measure does not decrease at a recursive call (constraint #5)"
          , unsafe "descent-condition of 'f' not verified: the measure does not decrease at a recursive call; the counter-example may sit at a point where the clause is undefined; fix the ill-defined clause first (constraint #5)"
          , unsafe "descent-condition of 'f' not verified: the measure does not decrease at a recursive call; the counter-example may sit at a point where the clause is not proved defined (constraint #5)"
          , mayFail "descent-condition of 'f' may fail: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)" ]
      })
  , ("body-post", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [HoleObligation, ContractObligation, BranchObligation]
      , tgObligation = [(ContractObligation, "oblig:f:contract:3e8d3243e99c:e2cfbe04cdb2")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["refuted"]
      , tgMined = [("f", "body-post", "body-post-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages =
          [ unsafe "body verification of 'f' failed — implementation does not satisfy postcondition (constraint #5)"
          , unsafe "body verification of 'f' failed — implementation does not satisfy postcondition; the counter-example may sit at a point where the clause is undefined; fix the ill-defined clause first (constraint #5)"
          , unsafe "body verification of 'f' failed — implementation does not satisfy postcondition; the counter-example may sit at a point where the clause is not proved defined (constraint #5)"
          , mayFail "body verification of 'f' may fail: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)" ]
      })
  , ("body-post-then", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [HoleObligation, ContractObligation, BranchObligation]
      , tgObligation = [(ContractObligation, "oblig:f:contract:3e8d3243e99c:e2cfbe04cdb2")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["refuted"]
      , tgMined = [("f", "body-post-then", "body-post-then-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages =
          [ unsafe "body verification of 'f' failed (then-branch does not satisfy postcondition) (constraint #5)"
          , unsafe "body verification of 'f' failed (then-branch does not satisfy postcondition); the counter-example may sit at a point where the clause is undefined; fix the ill-defined clause first (constraint #5)"
          , unsafe "body verification of 'f' failed (then-branch does not satisfy postcondition); the counter-example may sit at a point where the clause is not proved defined (constraint #5)"
          , mayFail "body verification of 'f' may fail: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)" ]
      })
  , ("body-post-else", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [HoleObligation, ContractObligation, BranchObligation]
      , tgObligation = [(ContractObligation, "oblig:f:contract:3e8d3243e99c:e2cfbe04cdb2")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["refuted"]
      , tgMined = [("f", "body-post-else", "body-post-else-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages =
          [ unsafe "body verification of 'f' failed (else-branch does not satisfy postcondition) (constraint #5)"
          , unsafe "body verification of 'f' failed (else-branch does not satisfy postcondition); the counter-example may sit at a point where the clause is undefined; fix the ill-defined clause first (constraint #5)"
          , unsafe "body verification of 'f' failed (else-branch does not satisfy postcondition); the counter-example may sit at a point where the clause is not proved defined (constraint #5)"
          , mayFail "body verification of 'f' may fail: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)" ]
      })
  , ("wd-pre", TagRow
      { tgPartitions = ("definedness", "definedness"), tgWd = True, tgBacks = []
      , tgObligation = [(ContractObligation, "oblig:f:welldef:3e8d3243e99c:d94766a12738")]
      , tgSafePre = []
      , tgDivisor = True, tgRefusal = FallbackContractPre, tgUnmet = Nothing, tgVerdict = ["ill-defined"]
      , tgMined = [("f", "wd-pre", "wd-pre-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (illDefined "the pre of 'f' is not defined where it is evaluated: SITE (constraint #5)")
          (mayFail "the pre of 'f' is not proved defined where it is evaluated: SITE (constraint #5)")
      })
  , ("wd-post", TagRow
      { tgPartitions = ("definedness", "definedness"), tgWd = True, tgBacks = []
      , tgObligation = [(ContractObligation, "oblig:f:welldef:3e8d3243e99c:d94766a12738")]
      , tgSafePre = []
      , tgDivisor = True, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["ill-defined"]
      , tgMined = [("f", "wd-post", "wd-post-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (illDefined "the post of 'f' is not defined where it is evaluated: SITE (constraint #5)")
          (mayFail "the post of 'f' is not proved defined where it is evaluated: SITE (constraint #5)")
      })
  , ("call-pre:g", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-g:3e8d3243e99c:d22093f1c8bd"]
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Just ("g", "(>= n 1)"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:g", "call-pre:g-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "call-site precondition of 'g' not satisfied in 'f' — caller does not prove callee's precondition (constraint #5)")
          (mayFail "call-site precondition of 'g' may not hold in 'f': the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("call-pre:/", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-/:3e8d3243e99c:f811b53dc1e0"]
      , tgDivisor = True, tgRefusal = FallbackBody, tgUnmet = Just ("/", "/"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:/", "call-pre:/-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "the divisor of '/' in 'f' is not proved to be at least 1 (call-pre:/) (constraint #5)")
          (mayFail "the divisor of '/' in 'f' is not proved to be at least 1 (call-pre:/): the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("call-pre:mod", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-mod:3e8d3243e99c:b57fbd102d28"]
      , tgDivisor = True, tgRefusal = FallbackBody, tgUnmet = Just ("mod", "mod"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:mod", "call-pre:mod-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "the divisor of 'mod' in 'f' is not proved to be at least 1 (call-pre:mod) (constraint #5)")
          (mayFail "the divisor of 'mod' in 'f' is not proved to be at least 1 (call-pre:mod): the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("call-pre:map-get", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-map-get:3e8d3243e99c:d590187a4e54"]
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Just ("map-get", "map-get"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:map-get", "call-pre:map-get-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "call-site precondition of 'map-get' not satisfied in 'f' — caller does not prove callee's precondition (constraint #5)")
          (mayFail "call-site precondition of 'map-get' may not hold in 'f': the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("call-pre:bytes-tabulate", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-bytes-tabulate:3e8d3243e99c:8a4cdd45479c"]
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Just ("bytes-tabulate", "bytes-tabulate"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:bytes-tabulate", "call-pre:bytes-tabulate-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "the length of bytes-tabulate in 'f' may be negative (T1) (constraint #5)")
          (mayFail "the length of bytes-tabulate in 'f' may be negative (T1): the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("call-pre:bytes-tabulatex", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-bytes-tabulatex:3e8d3243e99c:33c3efb07b21"]
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Just ("bytes-tabulatex", "bytes-tabulatex"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:bytes-tabulatex", "call-pre:bytes-tabulatex-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "call-site precondition of 'bytes-tabulatex' not satisfied in 'f' — caller does not prove callee's precondition (constraint #5)")
          (mayFail "call-site precondition of 'bytes-tabulatex' may not hold in 'f': the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("call-pre:a:b", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-a:b:3e8d3243e99c:083f070e1b31"]
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Just ("a:b", "a:b"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:a:b", "call-pre:a:b-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "call-site precondition of 'a:b' not satisfied in 'f' — caller does not prove callee's precondition (constraint #5)")
          (mayFail "call-site precondition of 'a:b' may not hold in 'f': the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("call-pre:bytes-tabulate:gen-pre:h", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-bytes-tabulate:gen-pre:h:3e8d3243e99c:5de384edcd1c"]
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Just ("bytes-tabulate:gen-pre:h", "bytes-tabulate"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:bytes-tabulate:gen-pre:h", "call-pre:bytes-tabulate:gen-pre:h-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "the pre of generator 'h' is not proved at every index 0 ≤ i < n of bytes-tabulate in 'f' (T2) (constraint #5)")
          (mayFail "the pre of generator 'h' is not proved at every index 0 ≤ i < n of bytes-tabulate in 'f' (T2): the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("call-pre:bytes-tabulate:byte-range:h", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-bytes-tabulate:byte-range:h:3e8d3243e99c:07af8e32494d"]
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Just ("bytes-tabulate:byte-range:h", "bytes-tabulate"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:bytes-tabulate:byte-range:h", "call-pre:bytes-tabulate:byte-range:h-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "a value of generator 'h' is not proved to lie in 0..255 at every index of bytes-tabulate in 'f' (T3); its post must bound the result (constraint #5)")
          (mayFail "a value of generator 'h' is not proved to lie in 0..255 at every index of bytes-tabulate in 'f' (T3); its post must bound the result: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("call-pre:bytes-tabulate:foo", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = [PreconditionObligation]
      , tgObligation = [(PreconditionObligation, "oblig:f:call-pre:3e8d3243e99c:1fcf1b2e094b")]
      , tgSafePre = ["oblig:f:call-pre-bytes-tabulate:foo:3e8d3243e99c:81bc3176003e"]
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Just ("bytes-tabulate:foo", "bytes-tabulate"), tgVerdict = ["refuted"]
      , tgMined = [("f", "call-pre:bytes-tabulate:foo", "call-pre:bytes-tabulate:foo-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "call-site precondition of 'bytes-tabulate:foo' not satisfied in 'f' — caller does not prove callee's precondition (constraint #5)")
          (mayFail "call-site precondition of 'bytes-tabulate:foo' may not hold in 'f': the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("return-payload:B", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = []
      , tgObligation = [(ContractObligation, "oblig:f:contract:3e8d3243e99c:e2cfbe04cdb2")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["refuted"]
      , tgMined = [("f", "return-payload:B", "return-payload:B-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "body verification of 'f' failed — the payload of the returned 'B' does not satisfy its declared refinement (constraint #5)")
          (mayFail "the payload of the returned 'B' in 'f' may not satisfy its declared refinement: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("payload-sub:g", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = []
      , tgObligation = [(ContractObligation, "oblig:f:contract:3e8d3243e99c:e2cfbe04cdb2")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["refuted"]
      , tgMined = [("f", "payload-sub:g", "payload-sub:g-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "payload subtyping for call to 'g' not satisfied in 'f' — argument's payload does not satisfy the callee param's declared refinement (COMP-4 b) (constraint #5)")
          (mayFail "payload-sub:g-condition of 'f' may fail: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  , ("payload-sub-blind:g", TagRow
      { tgPartitions = ("truth", "truth"), tgWd = False, tgBacks = []
      , tgObligation = [(ContractObligation, "oblig:f:contract:3e8d3243e99c:e2cfbe04cdb2")]
      , tgSafePre = []
      , tgDivisor = False, tgRefusal = FallbackBody, tgUnmet = Nothing, tgVerdict = ["refuted"]
      , tgMined = [("f", "payload-sub-blind:g", "payload-sub-blind:g-condition of 'f' could not be verified (constraint #5). Consider strengthening the postcondition.", Advisory)]
      , tgMessages = alike
          (unsafe "payload-sub-blind:g-condition of 'f' not verified (constraint #5)")
          (mayFail "payload-sub-blind:g-condition of 'f' may fail: the counterexample uses a value the verifier knows only in part (K), so no run may reach it (constraint #5)")
      })
  ]
  where
    unsafe m     = (SevError, Just "lh-unsafe", m)
    illDefined m = (SevError, Just "clause-ill-defined", m)
    mayFail m    = (SevWarning, Just "lh-may-fail", m)
    -- a failing definedness id of @f@ changes nothing in this report
    alike m marked = [m, m, m, marked]

-- | The tags of 'tagRows', in the same order.
clauseTags :: [Tag.ClauseTag]
clauseTags =
  [ Tag.ClausePre
  , Tag.ClausePost
  , Tag.ClauseDecreases
  , Tag.ClauseDescent
  , Tag.ClauseBodyPost Tag.BodyWhole
  , Tag.ClauseBodyPost Tag.BodyThen
  , Tag.ClauseBodyPost Tag.BodyElse
  , Tag.ClauseWd Tag.WdPre
  , Tag.ClauseWd Tag.WdPost
  , Tag.ClauseCallPre "g"
  , Tag.ClauseCallPre "/"
  , Tag.ClauseCallPre "mod"
  , Tag.ClauseCallPre "map-get"
  , Tag.ClauseCallPre "bytes-tabulate"
  , Tag.ClauseCallPre "bytes-tabulatex"
  , Tag.ClauseCallPre "a:b"
  , Tag.ClauseCallPre "bytes-tabulate:gen-pre:h"
  , Tag.ClauseCallPre "bytes-tabulate:byte-range:h"
  , Tag.ClauseCallPre "bytes-tabulate:foo"
  , Tag.ClauseReturnPayload "B"
  , Tag.ClausePayloadSub "g"
  , Tag.ClausePayloadSubBlind "g"
  ]

-- | The slots of the @call-pre:@ rows of 'tagRows', and the edges of the nested
-- forms.
slotRows :: [Text]
slotRows =
  [ s | (t, _) <- tagRows, Just s <- [T.stripPrefix "call-pre:" t] ]
  ++ [ "", "bytes-tabulate:", "bytes-tabulate:gen-pre:", "bytes-tabulate:gen-pre", "bytes-tabulate:byte-range:"
     , "bytes-tabulate:gen-pre:a:b", "bytes-tabulate:gen-pre:byte-range:h", "gen-pre:h", "x:bytes-tabulate:gen-pre:h"
     , "bytes-tabulate:mod", "/x", "mod:x" ]

-- | Random slots. Plain random text almost never starts with a builtin's name,
-- so most slots are joined from the parts of the nested forms.
genSlot :: Gen Text
genSlot = oneof
  [ T.pack <$> arbitrary
  , T.concat <$> listOf (oneof [elements ["bytes-tabulate", "gen-pre", "byte-range", ":", "/", "mod", "h"], T.pack <$> arbitrary])
  , ("bytes-tabulate:" <>) . T.pack <$> arbitrary
  , (<>) <$> elements ["bytes-tabulate:gen-pre:", "bytes-tabulate:byte-range:"] <*> (T.pack <$> arbitrary)
  ]

-- | A law of slots, over 'slotRows' and random slots.
everySlot :: (Text -> QC.Property) -> QC.Property
everySlot law = conjoin (map law slotRows) .&&. forAll genSlot law

-- | The text tests on a slot that the readers used before the tag type: the kind from
-- 'LLMLL.DiagnosticFQ' (@tabulateObligationText@, @divisionObligationText@),
-- the contract's name from 'calleePreUnmet'.
oldKind :: Text -> Tag.CallPreKind
oldKind s
  | s `elem` ["/", "mod"] = Tag.DivisorAtLeast1 s
  | otherwise = case T.stripPrefix "bytes-tabulate" s of
      Just "" -> Tag.TabulateLength
      Just rest
        | Just g <- T.stripPrefix ":gen-pre:" rest    -> Tag.TabulateGenPre g
        | Just g <- T.stripPrefix ":byte-range:" rest -> Tag.TabulateByteRange g
      _ -> Tag.CalleePre s

oldContractName :: Text -> Text
oldContractName s
  | "bytes-tabulate:" `T.isPrefixOf` s = "bytes-tabulate"
  | otherwise                          = s

-- ---------------------------------------------------------------------------
-- Every type's sort
-- ---------------------------------------------------------------------------

-- | The aliases of the sort table: refinements, sums with and without a
-- payload, a recursive sum and an alias of itself.
sortAliases :: AliasMap
sortAliases = Map.fromList
  [ ("Nat",   TDependent "x" TInt (ELit (LitBool True)))
  , ("Str1",  TString)
  , ("Pt",    TPair TInt TBool)
  , ("Res",   TResult TInt TString)
  , ("Box",   boxSum)
  , ("BoxA",  TCustom "Box")
  , ("Color", colorSum)
  , ("U",     TSumType [("A", Just TUnit)])
  , ("Tree",  treeSum)
  , ("Loop",  TCustom "Loop")
  ]

boxSum, colorSum, treeSum :: Type
boxSum   = TSumType [("Full", Just TInt), ("Empty", Nothing)]
colorSum = TSumType [("Red", Nothing), ("Blue", Nothing)]
treeSum  = TSumType [("Node", Just (TCustom "Tree")), ("Leaf", Nothing)]

-- | For each constructor of 'Type': types with their 'typeToSort' and their
-- 'typeToSortA' under 'sortAliases'. Some answers are wrong guesses that the
-- emitter gives today: @int@ for the aliases @Str1@, @Res@ and @BoxA@.
sortRows :: [(Text, [(Type, FQSort, FQSort)])]
sortRows =
  [ ("TInt",             [same TInt FQInt])
  , ("TBool",            [same TBool FQBool])
  , ("TString",          [same TString FQStr])
  , ("TFloat",           [same TFloat FQFloat])
  , ("TUnit",            [same TUnit FQInt])
  , ("TBytes",           [same (TBytes 4) (FQArr FQInt FQInt)])
  , ("TBytesU",          [same TBytesU (FQArr FQInt FQInt)])
  , ("TList",            [same (TList TInt) FQList])
  , ("TMap",             [same (TMap TInt TInt) FQInt, same (TMap TString TString) FQInt])
  , ("TPair",            [same (TPair TInt TBool) (pair FQInt FQBool), (boxUnit, pair FQInt FQInt, pair box FQInt)])
  , ("TResult",          [(TResult TInt TString, FQInt, FQDataApp "Result" [FQInt, FQStr])])
  , ("TFn",              [same (TFn [TInt] TInt) FQInt])
  , ("TPromise",         [same (TPromise TInt) FQInt])
  , ("TDependent",       [ same (refined TString) FQStr
                         , (refined (TCustom "Pt"), FQInt, pair FQInt FQBool)
                         , same (refined (TCustom "Box")) FQInt
                         , same (refined (TResult TInt TString)) FQInt
                         , same (refined (TCustom "Str1")) FQInt
                         , (refined boxUnit, pair FQInt FQInt, pair box FQInt) ])
  , ("TDelegationError", [same TDelegationError FQInt])
  , ("TVar",             [same (TVar "a") FQInt])
  , ("TCustom",          same (TCustom "Json") FQJson
                         : [ same (TCustom n) FQInt | n <- ["ProcSpec", "Command", "Response", "Unknown", "Nat", "Color", "U", "Tree", "Loop"] ]
                        ++ [ same (TCustom n) FQInt | n <- ["Str1", "Res", "BoxA"] ]
                        ++ [ (TCustom "Pt", FQInt, pair FQInt FQBool), (TCustom "Box", FQInt, box) ])
  , ("TSumType",         [ (boxSum, FQInt, box), same colorSum FQInt, same treeSum FQInt
                         , same (TSumType [("Q", Just TInt)]) FQInt ])
  , ("TParam",           [same (TParam "a" Nothing) FQInt, same (TParam "a" (Just TCOrd)) FQInt])
  ]
  where
    same t s  = (t, s, s)
    pair a b  = FQDataApp "Pair2" [a, b]
    box       = FQData "Box"
    boxUnit   = TPair (TCustom "Box") TUnit
    refined t = TDependent "x" t (ELit (LitBool True))

-- | Types whose sort needs the alias map: @int@ when it is empty.
undeclaredTypes :: Text -> [Type]
undeclaredTypes c = case c of
  "TCustom"  -> [TCustom "Pt", TCustom "Box"]
  "TSumType" -> [boxSum]
  _          -> []

-- | Terms with their 'predSortOf' and their 'leafSort'. The two disagree on
-- purpose: 'predSortOf' reads no environment.
termSorts :: [(FQPred, FQSort, Maybe FQSort)]
termSorts =
  [ (FQTrue, FQBool, Just FQBool)
  , (FQFalse, FQBool, Just FQBool)
  , (FQLit 3, FQInt, Just FQInt)
  , (FQBinPred FQGe (FQVar "x") (FQLit 1), FQBool, Just FQBool)
  , (FQBinArith FQAdd (FQVar "x") (FQLit 1), FQInt, Just FQInt)
  , (FQAnd [FQTrue], FQBool, Just FQBool)
  , (FQOr [FQTrue], FQBool, Just FQBool)
  , (FQNot FQTrue, FQBool, Just FQBool)
  , (FQKVar "k0" [FQVar "x"], FQInt, Nothing)
  , (FQImplies FQTrue FQTrue, FQBool, Nothing)
    -- variables
  , (FQVar "x", FQInt, Just FQInt)
  , (FQVar "s", FQInt, Just FQStr)
  , (FQVar "b", FQInt, Just FQBool)
  , (FQVar "buf", FQInt, Just (FQArr FQInt FQInt))
  , (FQVar "si", FQInt, Nothing), (FQVar "ss", FQInt, Nothing)   -- string-keyed map arrays (ADV-ES1C-3)
  , (FQVar "m", FQInt, Nothing)
  , (FQVar "ms", FQInt, Nothing)
  , (FQVar "unbound", FQInt, Nothing)
    -- an if: 'leafSort' takes the first arm that has a sort
  , (FQIte FQTrue (FQVar "s") (FQVar "s"), FQInt, Just FQStr)
  , (FQIte FQTrue FQFalse (FQLit 1), FQBool, Just FQBool)
  , (FQIte FQTrue (FQVar "unbound") (FQVar "s"), FQInt, Just FQStr)
    -- applications
  , (FQApp "bytesLen" [FQVar "buf"], FQInt, Just FQInt)
  , (FQApp "listLen" [FQVar "x"], FQInt, Just FQInt)
  , (FQApp "strLen" [FQVar "s"], FQInt, Just FQInt)
  , (FQApp "Map_select" [FQVar "m", FQVar "x"], FQInt, Just FQInt)
  , (FQApp "Map_select" [FQVar "ms", FQVar "x"], FQInt, Just FQStr)
  , (FQApp "Map_select" [FQApp "Map_store" [FQVar "ms", FQVar "x", FQVar "s"], FQVar "x"], FQInt, Just FQStr)
  , (FQApp "Map_select" [FQApp "Map_default" [FQApp "strlit_a" []], FQVar "x"], FQInt, Just FQStr)
  , (FQApp "Map_select" [FQApp "Map_default" [FQLit 0], FQVar "x"], FQInt, Just FQInt)
  , (FQApp "strlit_a" [], FQInt, Just FQStr)
  , (FQApp "pair2_0" [FQVar "p"], FQInt, Just FQInt)
  , (FQApp "pair2_1" [FQVar "p"], FQInt, Just FQBool)
  , (FQApp "pair2_1" [FQVar "x"], FQInt, Nothing)
  , (FQApp "pair2" [FQVar "s", FQLit 1], FQInt, Just (FQDataApp "Pair2" [FQStr, FQInt]))
  , (FQApp "pair2" [FQVar "unbound", FQLit 1], FQInt, Nothing)
  , (FQApp "unknown" [FQVar "x"], FQInt, Nothing)
  ]

termEnv :: SortEnv
termEnv = Map.fromList
  [ ("x", FQInt), ("s", FQStr), ("b", FQBool), ("p", FQDataApp "Pair2" [FQInt, FQBool])
  , ("buf", FQArr FQInt FQInt), ("m", FQMapArr), ("ms", FQArr FQInt FQStr)
  , ("si", FQArr FQStr FQInt), ("ss", FQArr FQStr FQStr) ]

-- ---------------------------------------------------------------------------
-- The text tag of an emitted constraint
-- ---------------------------------------------------------------------------

-- | A program whose constraints cover the common clause tags.
conTagSrc :: Text
conTagSrc = T.unlines
  [ "(def g [n: int] -> int (pre (>= n 1)) (post (>= result 1)) n)"
  , "(def-shell f [x: int d: int] -> int (pre (>= x 0)) (post (>= result 0)) (if (>= d 1) (g d) 0))"
  , "(def-shell h [x: int d: int] -> int (pre (>= d 1)) (post (= result (/ x d))) (/ x d))"
  , "(def-shell r [n: int] -> int (pre (>= n 0)) (post (>= result 0)) (decreases n) (if (<= n 0) 0 (r (- n 1))))"
  ]

-- | A function of this name calls @g@, whose pre is @n >= 1@. The result is
-- the constraints of that call, and those that 'erDivDefs' holds a divisor for.
-- The name is set in the tree: only JSON-AST can spell a name with a colon.
callPreDivisors :: Name -> IO ([FQConstraintId], [FQConstraintId])
callPreDivisors f = do
  er <- emitFixpointWith defaultEmitOptions { emitBodyVCs = True } "wd.llmll" $ map rename $ parseSrc $ T.unlines
    [ "(def-shell g [n: int] -> int (pre (>= n 1)) (post (>= result 1)) n)"
    , "(def-shell ff [x: int d: int] -> int (pre (>= x 0)) (post (>= result 0)) (if (>= d 1) (g d) 0))" ]
  let calls = [ conId c | c <- fqConstraints (erFQFile er), conTag c == [f, "call-pre:g"] ]
  pure (calls, [ i | i <- calls, Map.member i (erDivDefs er) ])
  where
    rename (SDefShell "ff" ps r c b ds tps) = SDefShell f ps r c b ds tps
    rename st = st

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

  -- Each reader's answer for each clause tag, as the emitter gives it today.
  -- Some answers look wrong ('descent' backs no obligation); they are recorded,
  -- not approved.
  describe "every reader of a clause tag" $
    forM_ tagRows $ \(t, want) ->
      it ("EMITTER-STRUCTURE-1 clause tag: " <> T.unpack t) $ tagRow t >>= (`shouldBe` want)

  describe "every type's sort" $
    forM_ sortRows $ \(c, rows) ->
      it ("EMITTER-STRUCTURE-1 sort of a type: " <> T.unpack c) $ do
        forM_ rows $ \(t, plain, aliased) ->
          (t, typeToSort t, typeToSortA sortAliases t) `shouldBe` (t, plain, aliased)
        forM_ (undeclaredTypes c) $ \t -> (t, typeToSortA Map.empty t) `shouldBe` (t, FQInt)

  it "EMITTER-STRUCTURE-1 sort of a term: predSortOf and leafSort" $
    [ (p, predSortOf p, leafSort termEnv p) | (p, _, _) <- termSorts ] `shouldBe` termSorts

  -- 'divDefsOf' reads the function's name too ('legacyDivName').
  it "EMITTER-STRUCTURE-1 a function named wd-f: the pre of a call it makes counts as a divisor" $ do
    (calls, divisors) <- callPreDivisors "wd-f"
    length calls `shouldBe` 1
    divisors `shouldBe` calls
  it "EMITTER-STRUCTURE-1 a function named ff: the pre of a call it makes is no divisor" $ do
    (calls, divisors) <- callPreDivisors "ff"
    length calls `shouldBe` 1
    divisors `shouldBe` []

  it "EMITTER-STRUCTURE-1 conTag: every constraint is tagged with the function and the clause of its origin" $ do
    er <- emitFixpointWith defaultEmitOptions { emitBodyVCs = True } "tags.llmll" (parseSrc conTagSrc)
    let cs = sortOn conId (fqConstraints (erFQFile er))
        originTag c = (\o -> [coFunction o, clauseText o]) <$> Map.lookup (conId c) (erConstraintTable er)
    map originTag cs `shouldBe` map (Just . conTag) cs
    map conTag cs `shouldBe`
      [ ["g", "body-post"]
      , ["f", "body-post-then"], ["f", "body-post-else"], ["f", "call-pre:g"]
      , ["h", "body-post"], ["h", "call-pre:/"]
      , ["r", "decreases"], ["r", "body-post-then"], ["r", "body-post-else"], ["r", "call-pre:r"], ["r", "descent"] ]

  -- ADV-ES1C-1: the other half of the name rule. 'divDefsOf' accepts
  -- the function names "call-pre:/" and "call-pre:mod" too; no other call-pre
  -- name counts.
  forM_ [("call-pre:/", True), ("call-pre:mod", True), ("call-pre:g", False), ("call-pre:modx", False), ("wdf", False)] $ \(nm, counts) ->
    it ("EMITTER-STRUCTURE-1 ADV-ES1C-1 a function named " <> T.unpack nm <> ": its call's pre "
        <> (if counts then "counts as a divisor" else "is no divisor")) $ do
      (calls, divisors) <- callPreDivisors nm
      length calls `shouldBe` 1
      divisors `shouldBe` (if counts then calls else [])

  -- ADV-ES1C-2: the reader 'welldefWarning', which 'tagRows' does not hold.
  forM_ [("wd-pre", "the pre of 'f' is not proved defined"), ("wd-post", "the post of 'f' is not proved defined")] $ \(t, want) ->
    it ("EMITTER-STRUCTURE-1 ADV-ES1C-2 W-CLAUSE-WELLDEF-UNPROVED names the clause of " <> T.unpack t) $ do
      er0 <- emitFixpointWith defaultEmitOptions { emitBodyVCs = True } "t.llmll" (parseSrc tagSrc)
      let er = er0 { erConstraintTable = Map.fromList [(5, ConstraintOrigin "f" (tagOf t) "/p" "t.llmll" (Just "SITE"))]
                   , erAbstracted = Map.fromList [(5, "K")] }
          ds = erDiagnostics (aoEmit (applyAbstractionVerdict Set.empty er (FQUnsafe [5])))
      [ T.isInfixOf want (diagMessage d) | d <- ds, diagCode d == Just "W-CLAUSE-WELLDEF-UNPROVED" ] `shouldBe` [True]

  -- 'LLMLL.Emit.Tag' against the text tests that it replaces.
  it "EMITTER-STRUCTURE-1 tag type: renderClauseTag gives the texts of the tag table, all different" $ do
    map Tag.renderClauseTag clauseTags `shouldBe` map fst tagRows
    length (nub (map Tag.renderClauseTag clauseTags)) `shouldBe` 22
  it "EMITTER-STRUCTURE-1 tag type: a slot's kind gives the slot back" $
    everySlot $ \s -> Tag.callPreSlot (Tag.callPreKind s) === s
  -- Only the colon tells "payload-sub:" from "payload-sub-blind:".
  it "EMITTER-STRUCTURE-1 tag type: each shared question gives the answer of the old text test" $
    forM_ clauseTags $ \tag -> do
      let t = Tag.renderClauseTag tag
      (t, Tag.callPreSlotOf tag) `shouldBe` (t, if "call-pre:" `T.isPrefixOf` t then Just (T.drop 9 t) else Nothing)
      (t, Tag.isWdClause tag) `shouldBe` (t, "wd-" `T.isPrefixOf` t)
      (t, Tag.isBodyPost tag) `shouldBe` (t, t `elem` ["body-post", "body-post-then", "body-post-else"])
      (t, Tag.isMeasureClause tag) `shouldBe` (t, t `elem` ["decreases", "descent"])
      (t, Tag.isBlindPayload tag) `shouldBe` (t, "payload-sub-blind:" `T.isPrefixOf` t)
  it "EMITTER-STRUCTURE-1 tag type: a slot's kind and contract name are those of the old text tests" $
    everySlot $ \s -> (Tag.callPreKind s, Tag.callPreContractName s) === (oldKind s, oldContractName s)
