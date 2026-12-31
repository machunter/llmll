{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Oblig.Floor
-- Description : The measure floor: each component of a measure is at least 0.
--
-- EMITTER-STRUCTURE-1. 'LLMLL.FixpointEmit.emitFnConstraints' translates the
-- pre and the components and passes them as values ('Nothing': outside the
-- fragment). In the comment of 'emitFloor', @measureMap@ and @mDec@ are its
-- names for the two sources of the components.
module LLMLL.Emit.Oblig.Floor
  ( emitFloor
  ) where

import Control.Monad (forM_)
import Data.Maybe (fromMaybe)
import qualified Data.Text as T

import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.Env
import LLMLL.Emit.Pred (evalClosedFQ)
import LLMLL.Emit.Tag (ClauseTag(..), renderClauseTag)
import LLMLL.FixpointIR

-- Emit well-foundedness constraints: pre ⟹ eᵢ ≥ 0, ONE PER measure component.
-- REC-DESCENT lexicographic: a def-shell's FULL tuple comes from 'measureMap'
-- (a ≥0 floor per component, so the lexicographic order on ℕᵏ is well-founded —
-- professor ruling (a)); a letrec's single :decreases still comes from 'mDec'.
-- The measure is a TERM (decPred), not a predicate — the constraint proves the
-- value is a natural number, well-founding the < order the descent uses. k=1 is
-- unchanged (a single ≥0, same constraint-id order → byte-identical .fq).
emitFloor :: FnScope -> Maybe FQPred -> [Maybe FQPred] -> IO ()
emitFloor
    FnScope
      { fsSink = Sink
          { skFreshCid = freshCid, skConst = addConst, skSkip = addSkip
          , skOrigin = addOrigin }
      , fsName = name, fsStmtIdx = stmtIdx, fsSrcFile = srcFile
      , fsEnvIds = envIds }
    mWfPre components =
  forM_ components $ \mDecPred ->
    case mDecPred of
      Nothing      -> addSkip name  -- untranslatable component: skip (SCC stays partial)
      -- DECREASES-LIT-COMPONENT-1 (D10): a closed component is decided
      -- here. A true floor (a literal @0 >= 0@) emits no constraint:
      -- liquid-fixpoint simplifies it to @true@ and stops ("RHS without
      -- single conjunct"). A false floor keeps the constraint, rhs
      -- @false@, same origin, so it is refuted with the same message.
      Just decPred | evalClosedFQ (FQBinPred FQGe decPred (FQLit 0)) == Just True -> pure ()
      Just decPred -> do
        cid  <- freshCid
        let wfGoal = FQBinPred FQGe decPred (FQLit 0)
            lhs = FQReft "v" FQInt (fromMaybe FQTrue mWfPre)
            rhs = FQReft "v" FQInt (if evalClosedFQ wfGoal == Just False then FQFalse else wfGoal)
            tag = ClauseDecreases
            c   = FQConstraint cid envIds lhs rhs [name, renderClauseTag tag]
        addConst c
        let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/decreases"
        addOrigin cid (ConstraintOrigin name tag ptr srcFile Nothing)
