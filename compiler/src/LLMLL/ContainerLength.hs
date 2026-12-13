{-# LANGUAGE OverloadedStrings #-}
-- |
-- Module      : LLMLL.ContainerLength
-- Description : AoC B5: the container length lemma table (one builder per builtin).
--
-- One row per list or string builtin of the settled lemma table
-- (docs/design/container-length-proposal.md, Rev 1). A row holds the
-- builtin's name, its kind and the FQ builder of its tagged parts. The
-- emitter, the clause injector and the parity check (Spec.hs B5-PARITY,
-- which checks every builder exhaustively in a small scope against the
-- @llmll test@ evaluator) call the same builder; there is no second
-- reference relation.
--
-- Conventions (@L@ = @listLen@, @S@ = @strLen@):
--
--   * A container argument is a term whose length is @FQApp "listLen" [t]@ or
--     @FQApp "strLen" [t]@; an int argument is an int term. A function
--     argument (@list-map@, @list-filter@, @list-sort-by@) is not passed.
--   * 'Exact' rows give exactly one part @("lemma", L(r) = rhs)@ (or @S(r)@).
--   * 'Bound' rows give only @"bound"@ parts; they are never exact.
--   * 'ArmPair' rows (the three @Result@ builtins) give two @"lemma"@ parts,
--     @FQOr [FQNot g, ok]@ then @FQOr [g, err]@, with @g@ the match guard
--     (Success when @g@).
--   * Every builder is compositional in the result term: it only places the
--     term, so substituting @r := t@ in its output equals building with @t@.
--   * A builder applied to the wrong number of arguments gives no part (no
--     fact), never a weaker or different one.
--
-- @max@, @min@ and the clamp are 'FQIte' over linear terms.
module LLMLL.ContainerLength
  ( LemmaKind(..)
  , LemmaBuilder(..)
  , LemmaRow(..)
  , containerLemmas
  , lookupContainerLemma
  , containerLemmaNames
  ) where

import Data.List (find)
import Data.Text (Text)

import LLMLL.FixpointIR (FQPred(..), FQBinOp(..))

-- | How a row's parts may be read.
data LemmaKind
  = Exact    -- ^ one @"lemma"@ equation over the result's length
  | Bound    -- ^ @"bound"@ parts only; never read as a length definition
  | ArmPair  -- ^ a @Result@ builtin: one guarded lemma per match arm
  deriving (Show, Eq, Ord)

-- | The builder of a row's tagged parts.
data LemmaBuilder
  = Plain (FQPred -> [FQPred] -> [(Text, FQPred)])
    -- ^ result term, argument terms
  | Arms  (FQPred -> FQPred -> [FQPred] -> [(Text, FQPred)])
    -- ^ match guard @g@ (Success when true), Success payload term, argument terms

data LemmaRow = LemmaRow
  { lrName    :: Text
  , lrKind    :: LemmaKind
  , lrBuilder :: LemmaBuilder
  }

-- | The 19 rows, in the order of the parity scope (plan D3).
containerLemmas :: [LemmaRow]
containerLemmas =
  [ exact "list-empty"   $ \r as -> case as of
      []       -> [lemma (eq (lL r) (FQLit 0))]
      _        -> []
  , exact "list-prepend" $ \r as -> case as of
      [_x, xs] -> [lemma (eq (lL r) (add (lL xs) (FQLit 1)))]
      _        -> []
  , exact "list-append"  $ \r as -> case as of
      [xs, _x] -> [lemma (eq (lL r) (add (lL xs) (FQLit 1)))]
      _        -> []
  , exact "list-reverse" sameList
  , exact "list-sort"    sameList
  , exact "list-sort-by" sameList
  , exact "list-map"     sameList
  , bound "list-filter"  $ \r as -> case as of
      [xs]     -> [ ("bound", FQBinPred FQLe (FQLit 0) (lL r))
                  , ("bound", FQBinPred FQLe (lL r) (lL xs)) ]
      _        -> []
  , exact "range"        $ \r as -> case as of
      [a, b]   -> [lemma (eq (lL r) (maxT (FQLit 0) (sub b a)))]
      _        -> []
  , arms "list-tail"     $ \g t as -> case as of
      [xs]     -> armPair g
                    (FQAnd [ FQBinPred FQGe (lL xs) (FQLit 1)
                           , eq (lL t) (sub (lL xs) (FQLit 1)) ])
                    (eq (lL xs) (FQLit 0))
      _        -> []
  , arms "list-head"     $ \g _ as -> case as of
      [xs]     -> armPair g (FQBinPred FQGe (lL xs) (FQLit 1)) (eq (lL xs) (FQLit 0))
      _        -> []
  , arms "list-nth"      $ \g _ as -> case as of
      [xs, i]  -> let inRange = FQAnd [ FQBinPred FQLe (FQLit 0) i
                                      , FQBinPred FQLt i (lL xs) ]
                  in armPair g inRange (FQNot inRange)
      _        -> []
  , exact "string-concat" $ \r as -> case as of
      [a, b]   -> [lemma (eq (sL r) (add (sL a) (sL b)))]
      _        -> []
  , bound "int-to-string" $ \r as -> case as of
      [_n]     -> [("bound", FQBinPred FQGe (sL r) (FQLit 1))]
      _        -> []
  , exact "string-slice" $ \r as -> case as of
      [s, a, e] -> let clamp v = minT (maxT v (FQLit 0)) (sL s)
                   in [lemma (eq (sL r) (maxT (FQLit 0) (sub (clamp e) (clamp a))))]
      _         -> []
  , exact "string-char-at" $ \r as -> case as of
      [s, i]   -> [lemma (eq (sL r)
                    (FQIte (FQAnd [FQBinPred FQLe (FQLit 0) i, FQBinPred FQLt i (sL s)])
                           (FQLit 1) (FQLit 0)))]
      _        -> []
  , exact "string-lower" sameStr
  , exact "string-upper" sameStr
  , bound "string-trim"  $ \r as -> case as of
      [s]      -> [ ("bound", FQBinPred FQLe (FQLit 0) (sL r))
                  , ("bound", FQBinPred FQLe (sL r) (sL s)) ]
      _        -> []
  ]
  where
    exact n b = LemmaRow n Exact   (Plain b)
    bound n b = LemmaRow n Bound   (Plain b)
    arms  n b = LemmaRow n ArmPair (Arms b)
    lemma p   = ("lemma", p)
    armPair g ok err = [ ("lemma", FQOr [FQNot g, ok]), ("lemma", FQOr [g, err]) ]
    sameList r as = case as of
      [xs] -> [lemma (eq (lL r) (lL xs))]
      _    -> []
    sameStr r as = case as of
      [s]  -> [lemma (eq (sL r) (sL s))]
      _    -> []

-- | The row of a builtin, if it has one.
lookupContainerLemma :: Text -> Maybe LemmaRow
lookupContainerLemma n = find ((== n) . lrName) containerLemmas

-- | The 19 builtin names, in table order.
containerLemmaNames :: [Text]
containerLemmaNames = map lrName containerLemmas

lL, sL :: FQPred -> FQPred
lL t = FQApp "listLen" [t]
sL t = FQApp "strLen" [t]

eq, add, sub :: FQPred -> FQPred -> FQPred
eq  = FQBinPred FQEq
add = FQBinArith FQAdd
sub = FQBinArith FQSub

maxT, minT :: FQPred -> FQPred -> FQPred
maxT a b = FQIte (FQBinPred FQGe a b) a b
minT a b = FQIte (FQBinPred FQLe a b) a b
