-- | EMITTER-STRUCTURE-1: tests of the emitter's named arguments
-- ('LLMLL.Emit.Env'). Each test tells two arguments of the same type apart
-- that no other test and no corpus file does. Every description starts with
-- the row's name.
module EmitStructureSpec (emitStructureSpec) where

import Test.Hspec

import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.Syntax
import LLMLL.Parser (parseTopLevel)
import LLMLL.FixpointEmit
  ( EmitResult(..), EmitOptions(..), defaultEmitOptions, emitFixpoint, emitFixpointWith )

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
