{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Oblig.CallContext
-- Description : What holds at a call site, for the obligations of that call.
--
-- EMITTER-STRUCTURE-1. "LLMLL.Emit.Oblig.CallPre" and
-- "LLMLL.Emit.Oblig.Descent" prove different goals about a call from the same
-- context: the path guard, the caller's pre, the posts of the prior calls and
-- the let-bound values. Each of them decides a closed goal BEFORE it calls
-- 'declareCallContext', because the binders declared here take ids and appear
-- in the @.fq@. Each takes its own constraint id after the last binder.
module LLMLL.Emit.Oblig.CallContext
  ( CallContext(..)
  , declareCallContext
  ) where

import Data.List (nub)
import qualified Data.Set as Set
import Data.Text (Text)

import LLMLL.AbstractionCone (ConeRec(..), atomsOf, emptyConeRec)
import LLMLL.Emit.BodyVC (LetBinding(..), inScopeLbs, lbName, lbReft)
import LLMLL.Emit.Env
import LLMLL.Emit.Pred (conjoinAll)
import LLMLL.Emit.Sort (isMapArrRetSort, markerHasSort, markerValSort)
import LLMLL.FixpointIR

-- | The declared context of one call site.
data CallContext = CallContext
  { ccEnvIds :: [FQBindId]
    -- ^ the parameters, the match binders, the prior-call results and the let
    -- binders in scope, in this order
  , ccLhs    :: FQReft
  , ccCone   :: ConeRec
  }

-- | Declare the binders of one call site and build its hypothesis, from the
-- path guard, the prior calls of the path and its let binders.
declareCallContext
  :: FnScope -> BodyScope
  -> FQPred -> [(Text, FQSort, FQPred)] -> [LetBinding]
  -> IO CallContext
declareCallContext
    FnScope
      { fsSink = Sink { skFreshBid = freshBid, skBind = addBind }
      , fsEnvIds = envIds }
    BodyScope
      { bsPre = mPre, bsBranchIds = extraBindIds, bsNames = declaredNames
      , bsConeParams = coneParams, bsLenDefs = coneLenDefs }
    pathGuard ctxCalls pathLbs = do
  -- F-NIW-4: declare the prior-call result vars on this path so
  -- a precondition referencing one is not a free variable; their
  -- assumed posts join the LHS hypothesis (assume-guarantee).
  -- LEVER-A2.1: a map-returning prior call also declares its
  -- split components (rv$has/rv$val) — the assumed post and a
  -- later map-op obligation root on them.
  -- A2.2-string: string-map returns (strMapArraySort marker)
  -- split too; $val carries the marker's value sort.
  let ctxDecls = concat
        [ (rv, rs) : [ (rv <> "$has", markerHasSort rs)
                     | isMapArrRetSort rs ]
                  ++ [ (rv <> "$val", markerValSort rs)
                     | isMapArrRetSort rs ]
        | (rv, rs, _) <- ctxCalls ]
  ctxBindIds <- mapM (\(dv, ds) -> do
    bid <- freshBid
    addBind (FQBind bid dv (FQReft "v" ds FQTrue))
    return bid) ctxDecls
  -- F-NIW-4b: declare the in-scope let-bound non-call values on
  -- this path with their defining equality, so a precondition
  -- referencing one is provable. Filtered to the subset whose RHS
  -- is in scope (params ∪ prior results ∪ branch binders ∪
  -- earlier lbs). SCRUT-DEAD-ARM-PRE-1: a match's tag and
  -- payload binders are declared in this environment
  -- (ARM-CALL-FREEVAR-1, 'extraBindIds'), so a let fact naming
  -- one (the match's tester fact) is admitted; without it a
  -- call in a dead arm was refuted.
  let priorRVars = [ rv | (rv, _, _) <- ctxCalls ]
      -- REC-BOOL-LET-1: every binder the env declares,
      -- the split map components and sum values too, so a
      -- let over `m$has` (a map-has result) is in scope.
      scope0     = Set.fromList priorRVars `Set.union` declaredNames
      usableLbs  = inScopeLbs scope0 (nub pathLbs)
  lbCtxBindIds <- mapM (\lb -> do
    bid <- freshBid
    addBind (FQBind bid (lbName lb) (lbReft lb))
    return bid) usableLbs
  let ctxPosts = [ post | (_, _, post) <- ctxCalls, post /= FQTrue ]
      -- LHS: path guard ∧ caller pre ∧ prior-call assumed posts
      lhsPred = conjoinAll $ [pathGuard | pathGuard /= FQTrue]
                           ++ maybe [] (:[]) mPre
                           ++ ctxPosts
  return CallContext
    { ccEnvIds = envIds ++ extraBindIds ++ ctxBindIds ++ lbCtxBindIds
    , ccLhs    = FQReft "v" FQInt lhsPred
      -- CALL-RESULT-MARK-1 (C1): the walk already keeps the
      -- path guard apart from the prior calls' posts.
    , ccCone   = emptyConeRec
        { crFacts    = concatMap atomsOf ctxPosts
        , crGuards   = atomsOf pathGuard ++ maybe [] atomsOf mPre
        , crLetBinds = Set.fromList lbCtxBindIds
        , crParams   = coneParams
        , crLenDefs  = coneLenDefs }
    }
