{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Oblig.MapReturn
-- Description : The obligations of a body that builds a map, leaf by leaf.
--
-- EMITTER-STRUCTURE-1. The variant that 'LLMLL.FixpointEmit.emitFnConstraints'
-- takes when it can peel the body into a 'MapRetTree'. It replaces the general
-- path: the presence of each map-get key, the pre of each call step, the post,
-- and the definedness of the post. Its environment has no match binders and its
-- constraints have no cone record. The path cap and the body-faithful mark stay
-- with the caller; the mark comes after this family.
module LLMLL.Emit.Oblig.MapReturn
  ( emitMapReturn
  ) where

import Control.Monad (forM, forM_, unless, when)
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.Builtin (Builtin(..), builtinSpelling)
import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.BodyVC (MapRetStep(..))
import LLMLL.Emit.Env
import LLMLL.Emit.Oblig.Welldef (WdGoal, emitWelldef)
import LLMLL.Emit.Pred (conjoinAll, evalClosedFQ, selfEqReft)
import LLMLL.Emit.Sort (markerHasSort, markerValSort)
import LLMLL.Emit.Tag (BodyArm(..), ClauseTag(..), WdClause(..), renderClauseTag)
import LLMLL.FixpointIR
import LLMLL.Syntax (Expr)

-- | The arguments after the scope: the translated pre; the site of a call from
-- its arguments; the sorts of @result$has@ and @result$val@; the translated
-- post and its definedness goals; the leaves of
-- 'LLMLL.Emit.BodyVC.flattenMapRetTree'.
emitMapReturn
  :: FnScope -> Maybe FQPred
  -> ([Expr] -> Maybe Text)
  -> (FQSort, FQSort)
  -> FQPred -> [WdGoal]
  -> [([MapRetStep], [FQPred], (FQPred, FQPred), Maybe Bool)]
  -> IO ()
emitMapReturn
    fn@FnScope
      { fsSink = Sink
          { skFreshCid = freshCid, skFreshBid = freshBid, skBind = addBind
          , skConst = addConst, skOrigin = addOrigin, skCallPre = addCallPre }
      , fsName = name, fsStmtIdx = stmtIdx, fsSrcFile = srcFile
      , fsEnvIds = envIds }
    mPre callSite (hasSort, valSort) postPred wdPostGoals leaves = do
  let isMRGet MRGet{} = True
      -- AoC B5 (D13 (b)): a call step with a pre owes it too.
      isMRGet (MRCall _ _ (Just _) _ _ _) = True
      isMRGet _       = False
  -- Record the call-pre marker once per function (any leaf with a
  -- chain get emits a presence obligation); 'addCallPre' appends,
  -- so keep it out of the per-leaf loop to avoid duplicate entries.
  when (any (\(steps, _, _, _) -> any isMRGet steps) leaves)
       (addCallPre name)
  forM_ leaves $ \(steps, guards, (hT, vT), prov) -> do
    -- LEVER-A2.1: chain-step binders — pins ride the binder
    -- refinement (the F-NIW-4b discipline), so both the presence
    -- obligations and the final constraint see them via the env.
    stepBindIdss <- forM steps $ \st -> do
      bid <- freshBid
      case st of
        -- A2.2-string: the get-step binder carries the chain's value
        -- sort (Str for a string-map read) so the pin is well-sorted.
        MRGet v _ sel vSort -> do
          addBind (FQBind bid v (selfEqReft vSort sel))
          return [bid]
        MRDef v t -> do
          addBind (FQBind bid v (selfEqReft FQInt t))
          return [bid]
        -- AoC B5 (D13 (b)): the call result's fresh components,
        -- unconstrained; the callee post is a hypothesis of the
        -- obligations after this step and of the final constraint.
        MRCall v _ _ _ ms _ -> do
          addBind (FQBind bid (v <> "$has") (FQReft "v" (markerHasSort ms) FQTrue))
          vbid <- freshBid
          addBind (FQBind vbid (v <> "$val") (FQReft "v" (markerValSort ms) FQTrue))
          return [bid, vbid]
    let stepBindIds = concat stepBindIdss
    -- A2.2-string: result$val threads the return type's value-array
    -- sort ((Map_t int Str) for a string-valued map return).
    rhbid <- freshBid
    addBind (FQBind rhbid "result$has"
              (FQReft "v" hasSort FQTrue))
    rvbid <- freshBid
    addBind (FQBind rvbid "result$val"
              (FQReft "v" valSort FQTrue))
    -- LEVER-A2.1: PROVE-polarity presence obligation per chain get.
    -- F-011.3: the path guard gates each obligation — a shared get
    -- ahead of a branch is proven under g and under ¬g (jointly
    -- unconditional); an arm-local get only under its arm's guard.
    -- AoC B5 (D13 (b)): a call step's pre is proved the same
    -- way, tag "call-pre:<callee>". Each obligation assumes the
    -- posts of the call steps BEFORE it only, in chain order.
    let stepPosts = [ [ q | MRCall _ _ _ (Just q) _ _ <- take i steps ]
                    | i <- [0 .. length steps] ]
        allPosts  = last stepPosts
        getObls = [ o | (st, prior) <- zip steps stepPosts
                      , o <- case st of
                          MRGet _ pres _ _ -> [(pres, ClauseCallPre (builtinSpelling BMapGet), prior, Nothing)]
                          MRCall _ f (Just q) _ _ as ->
                            [ (q, ClauseCallPre f, prior
                              , callSite as) ]
                          _ -> [] ]
    forM_ getObls $ \(pres, otag, prior, oSite) -> do
      ocid <- freshCid
      let olhs = FQReft "v" FQInt (conjoinAll (maybe [] (:[]) mPre ++ guards ++ prior))
          orhs = FQReft "v" FQInt pres
          oc = FQConstraint ocid (envIds ++ stepBindIds) olhs orhs
                 [name, renderClauseTag otag]
      addConst oc
      let optr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
      addOrigin ocid (ConstraintOrigin name otag optr srcFile oSite)
    cid <- freshCid
    -- F-011.3: the else-arm's `result$has = m$has ∧ result$val = m$val`
    -- for a returned param map is the body-VC aliasing of `result`
    -- to ⟦body⟧ (component-pin discipline), NOT a surface `(= result m)`
    -- of two independently-built maps — so it does not trip the
    -- whole-structure-`=` firewall (contract channel only). Same
    -- discipline MAP-RET-CALL already ships for call tails.
    let pins = [ FQBinPred FQEq (FQVar "result$has") hT
               , FQBinPred FQEq (FQVar "result$val") vT ]
        lhsPred = conjoinAll (maybe [] (:[]) mPre ++ guards ++ allPosts ++ pins)
        lhs = FQReft "result" FQInt lhsPred
        rhs = FQReft "result" FQInt postPred
        tag = ClauseBodyPost $ case prov of
                Nothing    -> BodyWhole
                Just True  -> BodyThen
                Just False -> BodyElse
        c = FQConstraint cid (envIds ++ stepBindIds ++ [rhbid, rvbid]) lhs rhs [name, renderClauseTag tag]
    -- POST-TRUE-1: see "LLMLL.Emit.Oblig.BodyPost".
    unless (evalClosedFQ postPred == Just True) $ do
      addConst c
      let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
      addOrigin cid (ConstraintOrigin name tag ptr srcFile Nothing)
    -- CLAUSE-WELLDEF-1: the post's definedness on this leaf,
    -- with the truth constraint's environment and hypotheses.
    forM_ wdPostGoals $
      emitWelldef fn WdPost (envIds ++ stepBindIds ++ [rhbid, rvbid]) [lhsPred]
