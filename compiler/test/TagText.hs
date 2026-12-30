-- | EMITTER-STRUCTURE-1: the text of a clause tag, for the tests that name a
-- clause by its text.
module TagText (clauseText, isWdText) where

import Data.Text (Text)

import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.Tag (ClauseTag(..), WdClause(..), renderClauseTag)

-- | The text of an origin's clause tag.
clauseText :: ConstraintOrigin -> Text
clauseText = renderClauseTag . coClause

-- | Is this the text of a definedness clause?
isWdText :: Text -> Bool
isWdText t = t `elem` map (renderClauseTag . ClauseWd) [WdPre, WdPost]
