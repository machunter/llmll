-- |
-- Module      : LLMLL.Emit.Tag
-- Description : The clause tag of a constraint, its text and the shared questions about it.
--
-- EMITTER-STRUCTURE-1. A constraint's clause tag says which clause, or which
-- obligation of a body, it came from. 'renderClauseTag' is the only place with
-- the texts. Every function here lists each tag by name, so a new tag stops the
-- build until each question has an answer for it.
--
-- There is no parser from a text to a tag, and no 'Data.String.IsString'
-- instance: a misspelled tag does not compile.
--
-- A leaf below the emitter: of this library it imports only "LLMLL.Builtin".
module LLMLL.Emit.Tag
  ( -- * The tag and its text
    ClauseTag(..)
  , BodyArm(..)
  , WdClause(..)
  , renderClauseTag
    -- * Questions that several readers ask
  , callPreSlotOf
  , isWdClause
  , isBodyPost
  , isMeasureClause
  , isBlindPayload
    -- * The slot of a call precondition
  , CallPreKind(..)
  , callPreKind
  , callPreSlot
  , callPreContractName
  , genPrePart
  , byteRangePart
  ) where

import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.Builtin (Builtin(..), builtinSpelling)

-- ---------------------------------------------------------------------------
-- The tag and its text
-- ---------------------------------------------------------------------------

data ClauseTag
  = ClausePre                    -- ^ the contract's pre, emitted without body VCs
  | ClausePost                   -- ^ the contract's post, emitted without body VCs
  | ClauseDecreases              -- ^ the measure is at least 0
  | ClauseDescent                -- ^ the measure decreases at a recursive call
  | ClauseBodyPost BodyArm       -- ^ the body satisfies the post
  | ClauseWd WdClause            -- ^ a clause is defined where it is evaluated
  | ClauseCallPre Text
    -- ^ a call satisfies a precondition. The text is the slot: a callee's name
    -- or a nested form. 'callPreKind' reads it.
  | ClauseReturnPayload Text     -- ^ a returned constructor's payload; the constructor
  | ClausePayloadSub Text        -- ^ an argument's payload; the callee
  | ClausePayloadSubBlind Text
    -- ^ as 'ClausePayloadSub', where a failure is not a refutation; the callee
  deriving (Show, Eq)

-- | The part of the body that a body-post constraint covers.
data BodyArm = BodyWhole | BodyThen | BodyElse
  deriving (Show, Eq)

-- | The clause that a definedness constraint is about.
data WdClause = WdPre | WdPost
  deriving (Show, Eq)

-- | The text of a tag, as messages, reports and 'LLMLL.FixpointIR.conTag' hold it.
renderClauseTag :: ClauseTag -> Text
renderClauseTag tag = case tag of
  ClausePre                    -> "pre"
  ClausePost                   -> "post"
  ClauseDecreases              -> "decreases"
  ClauseDescent                -> "descent"
  ClauseBodyPost BodyWhole     -> "body-post"
  ClauseBodyPost BodyThen      -> "body-post-then"
  ClauseBodyPost BodyElse      -> "body-post-else"
  ClauseWd WdPre               -> "wd-pre"
  ClauseWd WdPost              -> "wd-post"
  ClauseCallPre slot           -> "call-pre:" <> slot
  ClauseReturnPayload ctor     -> "return-payload:" <> ctor
  ClausePayloadSub callee      -> "payload-sub:" <> callee
  ClausePayloadSubBlind callee -> "payload-sub-blind:" <> callee

-- ---------------------------------------------------------------------------
-- Questions that several readers ask
-- ---------------------------------------------------------------------------

-- | The slot of a call precondition, 'Nothing' for any other tag.
callPreSlotOf :: ClauseTag -> Maybe Text
callPreSlotOf tag = case tag of
  ClauseCallPre slot      -> Just slot
  ClausePre               -> Nothing
  ClausePost              -> Nothing
  ClauseDecreases         -> Nothing
  ClauseDescent           -> Nothing
  ClauseBodyPost _        -> Nothing
  ClauseWd _              -> Nothing
  ClauseReturnPayload _   -> Nothing
  ClausePayloadSub _      -> Nothing
  ClausePayloadSubBlind _ -> Nothing

-- | CLAUSE-WELLDEF-1: is this a definedness constraint?
isWdClause :: ClauseTag -> Bool
isWdClause tag = case tag of
  ClauseWd _              -> True
  ClausePre               -> False
  ClausePost              -> False
  ClauseDecreases         -> False
  ClauseDescent           -> False
  ClauseBodyPost _        -> False
  ClauseCallPre _         -> False
  ClauseReturnPayload _   -> False
  ClausePayloadSub _      -> False
  ClausePayloadSubBlind _ -> False

-- | Does this constraint say that the body, or one arm of it, satisfies the post?
isBodyPost :: ClauseTag -> Bool
isBodyPost tag = case tag of
  ClauseBodyPost _        -> True
  ClausePre               -> False
  ClausePost              -> False
  ClauseDecreases         -> False
  ClauseDescent           -> False
  ClauseWd _              -> False
  ClauseCallPre _         -> False
  ClauseReturnPayload _   -> False
  ClausePayloadSub _      -> False
  ClausePayloadSubBlind _ -> False

-- | Is this constraint about a termination measure?
isMeasureClause :: ClauseTag -> Bool
isMeasureClause tag = case tag of
  ClauseDecreases         -> True
  ClauseDescent           -> True
  ClausePre               -> False
  ClausePost              -> False
  ClauseBodyPost _        -> False
  ClauseWd _              -> False
  ClauseCallPre _         -> False
  ClauseReturnPayload _   -> False
  ClausePayloadSub _      -> False
  ClausePayloadSubBlind _ -> False

-- | Is this a payload constraint whose failure is not a refutation?
-- 'ClausePayloadSub' is not one.
isBlindPayload :: ClauseTag -> Bool
isBlindPayload tag = case tag of
  ClausePayloadSubBlind _ -> True
  ClausePayloadSub _      -> False
  ClausePre               -> False
  ClausePost              -> False
  ClauseDecreases         -> False
  ClauseDescent           -> False
  ClauseBodyPost _        -> False
  ClauseWd _              -> False
  ClauseCallPre _         -> False
  ClauseReturnPayload _   -> False

-- ---------------------------------------------------------------------------
-- The slot of a call precondition
-- ---------------------------------------------------------------------------

-- | What the slot of a 'ClauseCallPre' says. It is a view of the text and not
-- part of the tag: a function that comes from JSON-AST can have a @:@ in its
-- name, so a user function can be named like a nested form, and today's answers
-- depend on the text only.
data CallPreKind
  = TabulateLength           -- ^ BYTES-TABULATE-1, T1: the length is not negative
  | TabulateGenPre Text      -- ^ T2: the generator's pre holds at every index; the generator
  | TabulateByteRange Text   -- ^ T3: the generator's values are bytes; the generator
  | DivisorAtLeast1 Text     -- ^ DIV-VAR-1: the divisor is at least 1; the operator
  | CalleePre Text           -- ^ the callee's own pre; the callee
  deriving (Show, Eq)

-- | The kind of a slot. Every text has one.
callPreKind :: Text -> CallPreKind
callPreKind slot
  | slot `elem` map builtinSpelling [BDiv, BMod]           = DivisorAtLeast1 slot
  | slot == tabulateName                                   = TabulateLength
  | Just g <- T.stripPrefix (nestedIn genPrePart) slot     = TabulateGenPre g
  | Just g <- T.stripPrefix (nestedIn byteRangePart) slot  = TabulateByteRange g
  | otherwise                                              = CalleePre slot

-- | The slot of a kind: @callPreSlot (callPreKind s) == s@ for every @s@.
callPreSlot :: CallPreKind -> Text
callPreSlot kind = case kind of
  TabulateLength      -> tabulateName
  TabulateGenPre g    -> nestedIn genPrePart <> g
  TabulateByteRange g -> nestedIn byteRangePart <> g
  DivisorAtLeast1 op  -> op
  CalleePre callee    -> callee

-- | The function whose contract the slot's condition comes from. Every slot
-- that starts with @bytes-tabulate:@ gives @bytes-tabulate@. That is wrong for
-- a JSON-AST function with such a name, whose own pre is then not shown. Kept
-- here on purpose; see the bugs that EMITTER-STRUCTURE-1 (run 1c) reports for
-- verdict-fixes-2.
callPreContractName :: Text -> Text
callPreContractName slot
  | nestedIn "" `T.isPrefixOf` slot = tabulateName
  | otherwise                       = slot

-- | The nested parts of a @bytes-tabulate@ slot, before the generator's name.
genPrePart, byteRangePart :: Text
genPrePart    = "gen-pre:"
byteRangePart = "byte-range:"

nestedIn :: Text -> Text
nestedIn part = tabulateName <> ":" <> part

tabulateName :: Text
tabulateName = builtinSpelling BBytesTabulate
