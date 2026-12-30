{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Oblig.Descent
-- Description : A call in a cycle makes the measure smaller.
--
-- EMITTER-STRUCTURE-1. 'LLMLL.FixpointEmit.emitFnConstraints' passes the call
-- cycle of the function, the sites of
-- 'LLMLL.Emit.BodyVC.collectDescentSites' and @measureOf@, which gives the
-- parameters and the translated measure of a function: 'Nothing' for no
-- measure, and an inner 'Nothing' for a component outside the fragment.
module LLMLL.Emit.Oblig.Descent
  ( emitDescent
  ) where

import Control.Monad (forM_, when)
import Data.List (nub)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.AbstractionCone (ConeRec(..), atomsOf, emptyConeRec)
import LLMLL.Diagnostic (mkWarning)
import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.BodyVC (LetBinding(..), inScopeLbs, lbName, lbReft)
import LLMLL.Emit.Env
import LLMLL.Emit.Pred (applySubst, conjoinAll, foldClosedFQ, lexLess)
import LLMLL.Emit.Sort (isMapArrRetSort, markerHasSort, markerValSort)
import LLMLL.Emit.Tag (ClauseTag(..), renderClauseTag)
import LLMLL.FixpointIR
import LLMLL.Syntax (Name)

-- REC-DESCENT (v0.14.25): strict-descent obligations. For each
-- intra-cycle call f→g (g in f's OWN SCC, DESCENT-SCC-1) where BOTH f and g declare a k=1 measure,
-- emit  pathGuard ∧ preᶠ ∧ ctxPosts ⟹ eᵍ[a/params_g] < eᶠ
-- (tag "descent"). Common ℕ order (< floored by the ≥0
-- well-foundedness constraint) — sound for different-measure
-- mutual recursion (Floyd ranking; professor Q2). A callee with
-- no measure, or an untranslatable measure, emits no descent
-- constraint (the SCC stays termination_unverified; §3.4.5).
-- REC-DESCENT lexicographic (k≥1): the caller's FULL tuple. Every
-- component must translate (any untranslatable → no descent, the
-- SCC stays termination_unverified; §3.4.5 firewall).
emitDescent
  :: FnScope -> BodyScope
  -> Set.Set Name
  -> (Name -> Maybe ([Name], Maybe [FQPred]))
  -> [(Name, [FQPred], FQPred, [(Text, FQSort, FQPred)], [LetBinding])]
  -> IO ()
emitDescent
    FnScope
      { fsSink = Sink
          { skFreshCid = freshCid, skFreshBid = freshBid, skBind = addBind
          , skConst = addConst, skOrigin = addOrigin, skDiag = addDiag
          , skConeRec = addConeRec }
      , fsName = name, fsStmtIdx = stmtIdx, fsSrcFile = srcFile
      , fsEnvIds = envIds }
    BodyScope
      { bsPre = mPre, bsBranchIds = extraBindIds, bsNames = declaredNames
      , bsConeParams = coneParams, bsLenDefs = coneLenDefs }
    sccSet measureOf sites =
  case measureOf name of
    Nothing -> pure ()   -- f declares no measure
    Just (_fParams, mFMeasPreds) -> case mFMeasPreds of
      Nothing ->           -- some caller measure component untranslatable
        addDiag $ mkWarning Nothing $ "decreases measure of '" <> name
          <> "' has a non-linear-arithmetic component; no descent obligation emitted "
          <> "(the function stays termination_unverified)."
      Just fMeasPreds ->
        forM_ sites $ \(callee, cArgs, pathGuard, ctxCalls, pathLbs) ->
          when (Set.member callee sccSet) $
            case measureOf callee of
              Nothing -> pure ()   -- callee unmeasured → SCC not fully-declared; stays partial
              Just (gParams, mGMeasPreds) -> case mGMeasPreds of
                Nothing -> pure ()  -- callee component untranslatable → skip (stays partial)
                Just gMeasPreds
                  -- EQUAL-LENGTH GATE (professor ruling (b)): a
                  -- lexicographic '<' between tuples of DIFFERENT arity is
                  -- undefined; refuse cleanly (SCC stays partial). NEVER
                  -- prefix-compare/truncate — that is the one unsound move.
                  | length gMeasPreds /= length fMeasPreds -> pure ()
                  -- DECREASES-LIT-COMPONENT-1 (D10): a descent
                  -- whose closed comparisons fold to true is
                  -- discharged here (liquid-fixpoint rejects a
                  -- goal it simplifies to true).
                  | foldClosedFQ (lexLess (map (applySubst (Map.fromList (zip gParams cArgs))) gMeasPreds) fMeasPreds) == FQTrue
                    -> pure ()
                  | otherwise -> do
                  let subst       = Map.fromList (zip gParams cArgs)
                      gMeasSubsts = map (applySubst subst) gMeasPreds
                      priorRVars  = [ rv | (rv, _, _) <- ctxCalls ]
                      -- REC-BOOL-LET-1: as in "LLMLL.Emit.Oblig.CallPre".
                      -- SCRUT-DEAD-ARM-PRE-1: branch binders too.
                      scope0      = Set.fromList priorRVars `Set.union` declaredNames
                      usableLbs   = inScopeLbs scope0 (nub pathLbs)
                  -- LEVER-A2.1: expand map-returning prior-call
                  -- results into their split components (mirrors
                  -- "LLMLL.Emit.Oblig.CallPre").
                  -- A2.2-string: mirrors the call-pre ctxDecls widening.
                  let dCtxDecls = concat
                        [ (rv, rs) : [ (rv <> "$has", markerHasSort rs)
                                     | isMapArrRetSort rs ]
                                  ++ [ (rv <> "$val", markerValSort rs)
                                     | isMapArrRetSort rs ]
                        | (rv, rs, _) <- ctxCalls ]
                  ctxBindIds <- mapM (\(dv, ds) -> do
                    bid <- freshBid
                    addBind (FQBind bid dv (FQReft "v" ds FQTrue))
                    return bid) dCtxDecls
                  lbCtxBindIds <- mapM (\lb -> do
                    bid <- freshBid
                    addBind (FQBind bid (lbName lb) (lbReft lb))
                    return bid) usableLbs
                  dcid <- freshCid
                  let ctxPosts = [ post | (_, _, post) <- ctxCalls, post /= FQTrue ]
                      lhsPred = conjoinAll $ [pathGuard | pathGuard /= FQTrue]
                                           ++ maybe [] (:[]) mPre
                                           ++ ctxPosts
                      lhs = FQReft "v" FQInt lhsPred
                      -- callee tuple <_lex caller tuple (k=1 → bare '<').
                      -- DECREASES-LIT-COMPONENT-1: closed comparisons
                      -- folded; a closed-false descent is rhs false.
                      rhs = FQReft "v" FQInt (foldClosedFQ (lexLess gMeasSubsts fMeasPreds))
                      dTag = ClauseDescent
                      dc  = FQConstraint dcid (envIds ++ extraBindIds ++ ctxBindIds ++ lbCtxBindIds) lhs rhs [name, renderClauseTag dTag]
                  -- CALL-RESULT-MARK-1 (C1): as in "LLMLL.Emit.Oblig.CallPre".
                  addConeRec dcid emptyConeRec
                    { crFacts    = concatMap atomsOf ctxPosts
                    , crGuards   = atomsOf pathGuard ++ maybe [] atomsOf mPre
                    , crLetBinds = Set.fromList lbCtxBindIds
                    , crParams   = coneParams
                    , crLenDefs  = coneLenDefs }
                  addConst dc
                  let dptr = "/statements/" <> T.pack (show stmtIdx) <> "/decreases"
                  addOrigin dcid (ConstraintOrigin name dTag dptr srcFile Nothing)
