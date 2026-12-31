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
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.Diagnostic (mkWarning)
import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.BodyVC (LetBinding)
import LLMLL.Emit.Env
import LLMLL.Emit.Oblig.CallContext (CallContext(..), declareCallContext)
import LLMLL.Emit.Pred (applySubst, foldClosedFQ, lexLess)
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
    fn@FnScope
      { fsSink = Sink
          { skFreshCid = freshCid, skConst = addConst, skOrigin = addOrigin
          , skDiag = addDiag, skConeRec = addConeRec }
      , fsName = name, fsStmtIdx = stmtIdx, fsSrcFile = srcFile }
    bodyScope sccSet measureOf sites =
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
                  ctx <- declareCallContext fn bodyScope pathGuard ctxCalls pathLbs
                  dcid <- freshCid
                  let -- callee tuple <_lex caller tuple (k=1 → bare '<').
                      -- DECREASES-LIT-COMPONENT-1: closed comparisons
                      -- folded; a closed-false descent is rhs false.
                      rhs = FQReft "v" FQInt (foldClosedFQ (lexLess gMeasSubsts fMeasPreds))
                      dTag = ClauseDescent
                      dc  = FQConstraint dcid (ccEnvIds ctx) (ccLhs ctx) rhs [name, renderClauseTag dTag]
                  addConeRec dcid (ccCone ctx)
                  addConst dc
                  let dptr = "/statements/" <> T.pack (show stmtIdx) <> "/decreases"
                  addOrigin dcid (ConstraintOrigin name dTag dptr srcFile Nothing)
