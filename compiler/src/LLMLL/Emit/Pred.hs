{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Pred
-- Description : Operations on solver predicates.
--
-- EMITTER-STRUCTURE-1. Pure functions on 'FQPred': conjunction, the deciders of
-- closed goals, the descent goal, substitution, and the names a predicate reads.
--
-- A leaf: it imports "LLMLL.FixpointIR" and "LLMLL.Syntax" only.
-- "LLMLL.FixpointEmit" imports this module and re-exports the names it exported
-- before the move.
module LLMLL.Emit.Pred
  ( -- * Conjunction
    conjoin
  , conjoinAll
    -- * Closed goals
  , evalClosedFQ
  , foldClosedFQ
    -- * The descent goal
  , lexLess
    -- * Substitution and names
  , applySubst
  , predVars
  , selfEqReft
  ) where

import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.FixpointIR
import LLMLL.Syntax

-- ---------------------------------------------------------------------------
-- Predicate helpers (v0.8.0)
-- ---------------------------------------------------------------------------

-- | Conjoin two predicates, simplifying FQTrue identity.
conjoin :: FQPred -> FQPred -> FQPred
conjoin FQTrue q     = q
conjoin p      FQTrue = p
conjoin p      q      = FQAnd [p, q]

-- | Conjoin a list of predicates.
conjoinAll :: [FQPred] -> FQPred
conjoinAll = foldr conjoin FQTrue

-- | RESP-FACT-1: decide a CLOSED predicate (no variable, k-var or application
-- leaf) over int literals. @Nothing@ for an open predicate. Used to fold a
-- closed call-pre RHS (true → not emitted; false → emitted as @false@).
--
-- POST-SELF-EQ-1: a comparison of two structurally equal terms is decided too
-- (@=@, @>=@, @<=@ true; @!=@, @>@, @<@ false), open or not, because every
-- .fq term is a total function of its symbols. liquid-fixpoint simplifies the
-- same goal to @true@ and rejects it ("RHS without single conjunct"). The
-- definedness of the terms is not decided here; 'LLMLL.Emit.Oblig.Welldef.emitWelldef'
-- checks it.
evalClosedFQ :: FQPred -> Maybe Bool
evalClosedFQ p = case p of
  FQTrue          -> Just True
  FQFalse         -> Just False
  FQAnd ps        -> and <$> mapM evalClosedFQ ps
  FQOr ps         -> or  <$> mapM evalClosedFQ ps
  FQNot q         -> not <$> evalClosedFQ q
  FQBinPred op a b
    | a == b, op `elem` [FQEq, FQGe, FQLe] -> Just True
    | a == b, op `elem` [FQNeq, FQGt, FQLt] -> Just False
  FQBinPred op a b -> do
    x <- closedInt a
    y <- closedInt b
    case op of
      FQGe  -> Just (x >= y)
      FQGt  -> Just (x > y)
      FQLe  -> Just (x <= y)
      FQLt  -> Just (x < y)
      FQEq  -> Just (x == y)
      FQNeq -> Just (x /= y)
      _     -> Nothing
  _ -> Nothing
  where
    closedInt (FQLit n) = Just n
    closedInt (FQBinArith op a b) = do
      x <- closedInt a
      y <- closedInt b
      case op of
        FQAdd -> Just (x + y)
        FQSub -> Just (x - y)
        _     -> Nothing
    closedInt _ = Nothing

-- | DECREASES-LIT-COMPONENT-1 (D10): fold the CLOSED comparisons of a goal
-- (both sides integer literals, @+@/@-@ only) to @true@/@false@ and absorb
-- them: a true conjunct and a false disjunct are dropped, a false conjunct
-- makes its conjunction false, a true disjunct makes its disjunction true; an
-- empty conjunction is true and an empty disjunction false. An open atom is
-- left as it is (@x < x@ stays: only literal comparisons are decided here),
-- and a predicate with no closed atom is returned unchanged, so a descent
-- with no closed measure component prints byte-identically.
foldClosedFQ :: FQPred -> FQPred
foldClosedFQ p = case p of
  FQAnd ps ->
    let qs = map foldClosedFQ ps
    in if FQFalse `elem` qs then FQFalse
       else if qs == ps then p
       else case filter (/= FQTrue) qs of
              []  -> FQTrue
              [q] -> q
              rs  -> FQAnd rs
  FQOr ps ->
    let qs = map foldClosedFQ ps
    in if FQTrue `elem` qs then FQTrue
       else if qs == ps then p
       else case filter (/= FQFalse) qs of
              []  -> FQFalse
              [q] -> q
              rs  -> FQOr rs
  FQNot q -> case foldClosedFQ q of
    FQTrue  -> FQFalse
    FQFalse -> FQTrue
    q'      -> FQNot q'
  FQBinPred _ a b
    | closedT a, closedT b -> case evalClosedFQ p of
        Just True  -> FQTrue
        Just False -> FQFalse
        Nothing    -> p
  _ -> p
  where
    closedT (FQLit _) = True
    closedT (FQBinArith op a b) = op `elem` [FQAdd, FQSub] && closedT a && closedT b
    closedT _ = False

-- | Lexicographic strict-less predicate: gs <_lex fs (callee tuple strictly below
-- caller tuple). REC-DESCENT lexicographic (k>1). k=1 collapses to a bare '<' so a
-- k=1 descent '.fq' is byte-identical to the pre-lexicographic encoding; k>1 is the
-- QF-LIA disjunction ⋁ᵢ (g₀=f₀ ∧ … ∧ g_{i-1}=f_{i-1} ∧ gᵢ<fᵢ), each atom linear.
-- Precondition: length gs == length fs (the caller enforces the equal-length gate;
-- a lexicographic order over differing arities is undefined — professor ruling (b)).
lexLess :: [FQPred] -> [FQPred] -> FQPred
lexLess [g] [f] = FQBinPred FQLt g f
lexLess gs  fs  = FQOr [ mkTerm i | i <- [0 .. length gs - 1] ]
  where
    mkTerm i = let eqs = [ FQBinPred FQEq (gs !! j) (fs !! j) | j <- [0 .. i - 1] ]
                   lt  = FQBinPred FQLt (gs !! i) (fs !! i)
               in if null eqs then lt else FQAnd (eqs ++ [lt])

-- ---------------------------------------------------------------------------
-- Substitution and names
-- ---------------------------------------------------------------------------

-- | Capture-free predicate substitution.
-- Replaces free variables in a FQPred according to the substitution map.
-- Variables not in the map are left unchanged.
applySubst :: Map Name FQPred -> FQPred -> FQPred
applySubst subst (FQVar v) = Map.findWithDefault (FQVar v) v subst
applySubst subst (FQBinPred op l r) = FQBinPred op (applySubst subst l) (applySubst subst r)
applySubst subst (FQBinArith op l r) = FQBinArith op (applySubst subst l) (applySubst subst r)
applySubst subst (FQAnd ps) = FQAnd (map (applySubst subst) ps)
applySubst subst (FQOr ps) = FQOr (map (applySubst subst) ps)
applySubst subst (FQNot p) = FQNot (applySubst subst p)
applySubst subst (FQApp f args) = FQApp f (map (applySubst subst) args)  -- NIW: substitute measure args
applySubst subst (FQIte c a b) = FQIte (applySubst subst c) (applySubst subst a) (applySubst subst b)
applySubst subst (FQImplies a b) = FQImplies (applySubst subst a) (applySubst subst b)
applySubst _ p = p  -- FQLit, FQTrue, FQFalse unchanged

predVars :: FQPred -> [Text]
predVars (FQVar v)            = [v]
predVars (FQLit _)            = []
predVars FQTrue               = []
predVars FQFalse              = []
predVars (FQBinPred _ l r)   = predVars l ++ predVars r
predVars (FQBinArith _ l r)  = predVars l ++ predVars r
predVars (FQAnd ps)           = concatMap predVars ps
predVars (FQOr  ps)           = concatMap predVars ps
predVars (FQNot p)            = predVars p
predVars (FQKVar _ args)      = concatMap predVars args
predVars (FQApp _ args)       = concatMap predVars args  -- NIW: measure args carry the free vars
predVars (FQIte c a b)        = concatMap predVars [c, a, b]
predVars (FQImplies a b)      = predVars a ++ predVars b

-- | FQ-NAME-COLLIDE-1: the refinement @{ v : s | v = t }@ that pins a binder
-- to its defining term. When @t@ names @v@ itself (a parameter called @v@), the
-- bound variable would capture it: @{ v : int | v = (v + 1) }@ is false and
-- makes the whole environment false, and @{ v : int | v = v }@ says nothing.
-- So the bound variable is @v@ unless @t@ names it, and otherwise the first of
-- @v0@, @v1@, ... that @t@ does not name. The text is unchanged whenever no
-- capture was present.
selfEqReft :: FQSort -> FQPred -> FQReft
selfEqReft srt t = FQReft w srt (FQBinPred FQEq (FQVar w) t)
  where
    -- 'predSymbols' returns printed names, and every candidate is printed as
    -- itself, so this compares what the solver reads. The list is infinite and
    -- 'named' finite, so a candidate always exists.
    named = predSymbols t
    w = case [ c | c <- "v" : [ "v" <> T.pack (show i) | i <- [0 :: Int ..] ]
                 , not (c `Set.member` named) ] of
          (c : _) -> c
          []      -> "v"
