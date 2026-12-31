{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Oblig.Welldef
-- Description : The definedness of each partial operation of a clause.
--
-- EMITTER-STRUCTURE-1. The clause walk is in "LLMLL.FixpointEmit", which
-- passes one 'WdGoal' per partial operation. 'emitWelldef' has three users: the
-- pre, the body post of each path, and the post of each map-return leaf. Each
-- has its own environment and hypotheses, so both are arguments.
module LLMLL.Emit.Oblig.Welldef
  ( WdGoal(..)
  , emitWelldef
  , wdGoalInContext
  ) where

import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.Env
import LLMLL.Emit.Pred (conjoinAll, evalClosedFQ)
import LLMLL.Emit.Tag (ClauseTag(..), WdClause(..), renderClauseTag)
import LLMLL.FixpointIR

-- | One definedness goal @C ⟹ π_f@ of a clause.
data WdGoal = WdGoal
  { wgCtx  :: [FQPred]  -- ^ C: formulas true where the program evaluates the op
  , wgGoal :: FQPred    -- ^ π_f over the reflected arguments
  , wgSite :: Text      -- ^ the origin's site: the op and what it needs
  }

-- | 'emitWelldef' adds one obligation `H ∧ C ⟹ π_f`. A closed goal
-- follows the RESP-FACT-1 rule: true is not emitted (liquid-
-- fixpoint rejects a `true` RHS), false is emitted as `false`.
emitWelldef :: FnScope -> WdClause -> [FQBindId] -> [FQPred] -> WdGoal -> IO ()
emitWelldef
    FnScope
      { fsSink = Sink
          { skFreshCid = freshCid, skConst = addConst, skOrigin = addOrigin }
      , fsName = name, fsStmtIdx = stmtIdx, fsSrcFile = srcFile }
    wd envs hyps o =
  case evalClosedFQ (wgGoal o) of
    Just True -> pure ()
    -- EXAMPLES-VERIFY-REGRESS-1: a goal that is already a
    -- conjunct of its hypotheses or context (the guarded
    -- `(and (map-has m k) ... (map-get m k))` shape) is a
    -- propositional tautology; emitting it made blur.llmll's
    -- .fq 800x larger and the solver run out of memory.
    _ | wdGoalInContext (hyps ++ wgCtx o) (wgGoal o) -> pure ()
    closed -> do
      wcid <- freshCid
      let tag  = ClauseWd wd
          goal = if closed == Just False then FQFalse else wgGoal o
          wc   = FQConstraint wcid envs
                   (FQReft "v" FQInt (conjoinAll (hyps ++ wgCtx o)))
                   (FQReft "v" FQInt goal) [name, renderClauseTag tag]
      addConst wc
      addOrigin wcid (ConstraintOrigin name tag
                       (wdPtr (case wd of { WdPre -> "pre"; WdPost -> "post" }))
                       srcFile (Just (wgSite o)))
  where
    wdPtr k = "/statements/" <> T.pack (show stmtIdx) <> "/" <> k

-- | EXAMPLES-VERIFY-REGRESS-1: whether every conjunct of a definedness goal
-- is syntactically one of the conjuncts of the given facts (after flattening
-- `and` and removing double negation, which the `=>` and `or` walk adds).
-- Then @facts ⟹ goal@ holds propositionally, so the obligation needs no
-- solver call. Syntactic only: a goal entailed in any other way is emitted.
wdGoalInContext :: [FQPred] -> FQPred -> Bool
wdGoalInContext facts goal = all (`elem` known) (conjunctsOf goal)
  where
    known = concatMap conjunctsOf facts
    conjunctsOf p = case p of
      FQAnd ps         -> concatMap conjunctsOf ps
      FQNot (FQNot q)  -> conjunctsOf q
      FQTrue           -> []
      _                -> [p]
