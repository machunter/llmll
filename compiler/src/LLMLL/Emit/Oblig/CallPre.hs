{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Oblig.CallPre
-- Description : The precondition of each call of the body.
--
-- EMITTER-STRUCTURE-1. 'LLMLL.FixpointEmit.emitFnConstraints' passes the
-- obligations of 'LLMLL.Emit.BodyVC.collectCallPreObligations' and @callSite@,
-- which renders the argument vector of a call ('Nothing' for an empty one).
module LLMLL.Emit.Oblig.CallPre
  ( emitCallPre
  ) where

import Control.Monad (forM_, unless)
import Data.List (nub)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.AbstractionCone (ConeRec(..), atomsOf, emptyConeRec)
import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.BodyVC (LetBinding(..), inScopeLbs, lbName, lbReft)
import LLMLL.Emit.Env
import LLMLL.Emit.Pred (conjoinAll, evalClosedFQ)
import LLMLL.Emit.Sort (isMapArrRetSort, markerHasSort, markerValSort)
import LLMLL.Emit.Tag (ClauseTag(..), renderClauseTag)
import LLMLL.FixpointIR
import LLMLL.Syntax (Expr, Name)

-- v0.9.0: Emit call-pre obligations for any CallVC nodes
-- Each obligation is a separate constraint proving the callee's
-- precondition is satisfied at the call site.
emitCallPre
  :: FnScope -> BodyScope
  -> ([Expr] -> Maybe Text)
  -> [(Name, FQPred, FQPred, [(Text, FQSort, FQPred)], [LetBinding], [Expr], [(Name, FQSort)])]
  -> IO ()
emitCallPre
    FnScope
      { fsSink = Sink
          { skFreshCid = freshCid, skFreshBid = freshBid, skBind = addBind
          , skConst = addConst, skOrigin = addOrigin, skCallPre = addCallPre
          , skConeRec = addConeRec }
      , fsName = name, fsStmtIdx = stmtIdx, fsSrcFile = srcFile
      , fsEnvIds = envIds }
    BodyScope
      { bsPre = mPre, bsBranchIds = extraBindIds, bsNames = declaredNames
      , bsConeParams = coneParams, bsLenDefs = coneLenDefs }
    callSite callObligations =
  unless (null callObligations) $ do
    addCallPre name
    forM_ (zip [0::Int ..] callObligations) $ \(cpIdx, (callee, prePred0, pathGuard, ctxCalls, pathLbs, cpArgEs, cpBinders)) ->
     -- RESP-FACT-1 (§16 item 7, cell c38; §8 item 21): a callee
     -- precondition that is CLOSED after argument substitution and
     -- constructor lowering — `(= p Ran)` at `(h Ran x)` becomes
     -- `(1 = 1)` — is decided here. Closed-true: nothing to prove,
     -- and liquid-fixpoint's sanitizer rejects a `true` RHS ("RHS
     -- without single conjunct"), so the constraint is not emitted.
     -- Closed-false (`(0 = 1)` from a literal tag that violates the
     -- pre): KEPT, as `false`, so the refutation stands. Open: as
     -- before. Only a closed predicate changes; the corpus has none
     -- that reaches a verdict today (the closed-true case crashed).
     -- POST-SELF-EQ-1: a reflexive pre, `(>= y y)`, is decided too.
     let mClosed = evalClosedFQ prePred0
         prePred = if mClosed == Just False then FQFalse else prePred0
     in unless (mClosed == Just True) $ do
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
      -- BYTES-TABULATE-1: the obligation's own constants (the
      -- index and value of T2 and T3), declared at true in this
      -- constraint's environment only.
      poBindIds <- mapM (\(dv, ds) -> do
        bid <- freshBid
        addBind (FQBind bid dv (FQReft "v" ds FQTrue))
        return bid) cpBinders
      cid <- freshCid
      let cpTag = ClauseCallPre callee
          ctxPosts = [ post | (_, _, post) <- ctxCalls, post /= FQTrue ]
          -- LHS: path guard ∧ caller pre ∧ prior-call assumed posts
          lhsPred = conjoinAll $ [pathGuard | pathGuard /= FQTrue]
                               ++ maybe [] (:[]) mPre
                               ++ ctxPosts
          lhs = FQReft "v" FQInt lhsPred
          -- RHS: callee's precondition (PROVE polarity — caller must prove this)
          rhs = FQReft "v" FQInt prePred
          c = FQConstraint cid (envIds ++ extraBindIds ++ ctxBindIds ++ lbCtxBindIds ++ poBindIds) lhs rhs [name, renderClauseTag cpTag]
      -- CALL-RESULT-MARK-1 (C1): the walk already keeps the
      -- path guard apart from the prior calls' posts.
      addConeRec cid emptyConeRec
        { crFacts    = concatMap atomsOf ctxPosts
        , crGuards   = atomsOf pathGuard ++ maybe [] atomsOf mPre
        , crLetBinds = Set.fromList lbCtxBindIds
        , crParams   = coneParams
        , crLenDefs  = coneLenDefs }
      addConst c
      -- OBLIG-D4: the pointer stays on the enclosing BODY —
      -- oblig-0-spec §3.2 treats `origin` as separate mutable
      -- metadata, and the id is the key. The call-level
      -- discriminator rides 'coSite' instead: the call's
      -- alpha-normalized surface argument vector, which names
      -- the call without naming a position in the body.
      --
      -- NO ARGUMENT VECTOR, NO SITE. This walk also yields the
      -- BUILTIN call-pre nodes (bytes-get, bytes-set, map-get),
      -- which carry no surface arguments, and a nullary callee
      -- carries none either. An empty vector is the same token
      -- at every call, so it discriminates nothing; emitting it
      -- would only lengthen the id. Those obligations keep the
      -- original un-sited id and stay indistinguishable from a
      -- sibling — a real residual limit, not a silent one.
      let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
          mSite = callSite cpArgEs
      addOrigin cid (ConstraintOrigin name cpTag ptr srcFile mSite)
