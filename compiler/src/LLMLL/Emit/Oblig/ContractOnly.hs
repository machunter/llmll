{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Oblig.ContractOnly
-- Description : The standalone pre and post constraints of a function.
--
-- EMITTER-STRUCTURE-1. The two legacy constraints that take only the contract
-- of a function, not its body. When they are emitted is not decided in this
-- module: 'LLMLL.FixpointEmit.emitFnConstraints' holds the conditions and
-- passes each clause translated ('Nothing': outside the fragment).
module LLMLL.Emit.Oblig.ContractOnly
  ( emitStandalonePre
  , emitStandalonePost
  ) where

import qualified Data.Text as T

import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.Env
import LLMLL.Emit.Tag (ClauseTag(..), renderClauseTag)
import LLMLL.FixpointIR

-- | The standalone pre, from the translated clause.
emitStandalonePre :: FnScope -> Maybe FQPred -> IO ()
emitStandalonePre
    FnScope
      { fsSink = Sink
          { skFreshCid = freshCid, skConst = addConst, skSkip = addSkip
          , skOrigin = addOrigin, skEmittedPre = addEmittedPre }
      , fsName = name, fsStmtIdx = stmtIdx, fsSrcFile = srcFile
      , fsEnvIds = envIds }
    mPrePred =
  case mPrePred of
    Nothing   -> addSkip name  -- non-linear: skip with note
    Just pred -> do
      cid  <- freshCid
      let lhs = FQReft "v" FQInt FQTrue   -- no lhs restriction
          rhs = FQReft "v" FQInt pred
          tag = ClausePre
          c   = FQConstraint cid envIds lhs rhs [name, renderClauseTag tag]
      addConst c
      addEmittedPre name  -- v0.8.0: track that this pre actually emitted
      let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/pre"
      addOrigin cid (ConstraintOrigin name tag ptr srcFile Nothing)

-- | The standalone post, from the sort of @result@ and the translated clause.
emitStandalonePost :: FnScope -> FQSort -> Maybe FQPred -> IO ()
emitStandalonePost
    FnScope
      { fsSink = Sink
          { skFreshCid = freshCid, skFreshBid = freshBid, skBind = addBind
          , skConst = addConst, skSkip = addSkip, skOrigin = addOrigin
          , skEmittedPost = addEmittedPost }
      , fsName = name, fsStmtIdx = stmtIdx, fsSrcFile = srcFile
      , fsEnvIds = envIds }
    retSort mPostPred =
  case mPostPred of
    Nothing   -> addSkip name
    Just pred -> do
      cid    <- freshCid
      rbid   <- freshBid
      let resultBind = FQBind rbid "result" (FQReft "v" retSort FQTrue)
      addBind resultBind
      let lhs = FQReft "result" retSort FQTrue
          rhs = FQReft "result" retSort pred
          tag = ClausePost
          c   = FQConstraint cid (envIds ++ [rbid]) lhs rhs [name, renderClauseTag tag]
      addConst c
      addEmittedPost name  -- v0.8.0: track that this post actually emitted
      let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/post"
      addOrigin cid (ConstraintOrigin name tag ptr srcFile Nothing)
