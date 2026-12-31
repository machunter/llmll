{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.Oblig.BodyPost
-- Description : The post of a body, path by path, and what goes with it.
--
-- EMITTER-STRUCTURE-1. The general path of
-- 'LLMLL.FixpointEmit.emitFnConstraints': the determinacy record, then for each
-- path the post, the refinements that a returned payload owes, and the
-- definedness of the post. The caller decides the plan of every path before the
-- first constraint, and it does not call this family when the post reads map
-- components that nothing declares or when a return leaf has no plan. The path
-- cap, the match binders and the body-faithful mark stay with the caller; the
-- mark comes after this family. A body that 'LLMLL.Emit.BodyVC.MapRetTree'
-- describes goes to "LLMLL.Emit.Oblig.MapReturn" instead.
module LLMLL.Emit.Oblig.BodyPost
  ( BodyPost(..)
  , emitBodyPost
  ) where

import Control.Monad (forM_, unless)
import Data.Maybe (fromMaybe, isJust)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.AbstractionCone (ConeRec(..), atomsOf, emptyConeRec)
import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.BodyVC (FlatPath, lbName, lbReft)
import LLMLL.Emit.Env
import LLMLL.Emit.Oblig.Welldef (WdGoal, emitWelldef)
import LLMLL.Emit.Pred (conjoinAll, evalClosedFQ)
import LLMLL.Emit.Tag (BodyArm(..), ClauseTag(..), WdClause(..), renderClauseTag)
import LLMLL.FixpointIR

-- | The values that only this family reads.
data BodyPost = BodyPost
  { bpPost   :: FQPred    -- ^ the translated post
  , bpWd     :: [WdGoal]  -- ^ its definedness goals
  , bpSort   :: FQSort    -- ^ the sort of @result@
  , bpMap    :: Maybe (FQSort, FQSort)
    -- ^ MAP-RET-CALL: the sorts of @result$has@ and @result$val@, exactly when
    -- the result is pinned by its two map components
  , bpDomain :: [FQPred]
    -- ^ the enum domain of @result@; empty when 'bpMap' is set
  , bpPaths  :: [(Maybe Bool, (FlatPath, [FQPred], [FQPred]), Maybe [(Text, FQSort, FQPred, FQPred)])]
    -- ^ per path: the branch side it descends from; the path with its guard
    -- atoms and its call-post atoms; and the refinements that its returned
    -- payload owes, as (constructor, sort, payload, refinement)
  }

emitBodyPost :: FnScope -> BodyScope -> BodyPost -> IO ()
emitBodyPost
    fn@FnScope
      { fsSink = Sink
          { skFreshCid = freshCid, skFreshBid = freshBid, skBind = addBind
          , skConst = addConst, skOrigin = addOrigin
          , skConeRec = addConeRec, skDet = addDet }
      , fsName = name, fsStmtIdx = stmtIdx, fsSrcFile = srcFile
      , fsEnvIds = envIds }
    BodyScope
      { bsPre = mPre, bsBranchIds = extraBindIds
      , bsConeParams = coneParams, bsLenDefs = coneLenDefs }
    BodyPost
      { bpPost = postPred, bpWd = wdPostGoals, bpSort = retSort
      , bpMap = mapSorts, bpDomain = resultDom, bpPaths = paths } = do
  let mapRetMode = isJust mapSorts
  -- IMAGE-LIB-1 (Part D, "Exact posts"): the determinacy VC,
  -- once per function, from the same 'mPre' and 'postPred'
  -- as the per-path constraints below and the same parameter
  -- environment. It holds no body. Only an int or bool
  -- result: a bytes, map, pair or sum result has no
  -- constraint, so its post is not exact (fail-closed). A
  -- closed-true post emits no body-post constraint and is
  -- not exact either.
  unless (mapRetMode
          || retSort `notElem` [FQInt, FQBool]
          || evalClosedFQ postPred == Just True) $
    addDet DetPending
      { dpName = name, dpEnv = envIds, dpSort = retSort
      , dpPre = mPre, dpPost = postPred, dpStmt = stmtIdx }
  forM_ paths $ \(prov, ((guard, lbs, resultPred), guardAtoms, postAtoms), rpPlan) -> do
    -- Emit binders for each let-binding in this path
    lbBindIds <- mapM (\lb -> do
      bid <- freshBid
      let b = FQBind bid (lbName lb) (lbReft lb)
      addBind b
      return bid) lbs
    -- Emit result binder(s): the scalar result, or (map-ret
    -- mode) the split result$has/result$val components at the
    -- return type's array sorts.
    resultBindIds <- case mapSorts of
      Just (hasSort, valSort) -> do
        rh <- freshBid
        addBind (FQBind rh "result$has"
                  (FQReft "v" hasSort FQTrue))
        rv <- freshBid
        addBind (FQBind rv "result$val"
                  (FQReft "v" valSort FQTrue))
        return [rh, rv]
      Nothing -> do
        rbid <- freshBid
        addBind (FQBind rbid "result" (FQReft "v" retSort FQTrue))
        return [rbid]
    -- Build LHS: guard ∧ pre ∧ (result = body-result), where the
    -- map-ret equation is the component pin pair.
    let resultEqs = case resultPred of
          FQVar v | mapRetMode ->
            [ FQBinPred FQEq (FQVar "result$has") (FQVar (v <> "$has"))
            , FQBinPred FQEq (FQVar "result$val") (FQVar (v <> "$val")) ]
          _ -> [FQBinPred FQEq (FQVar "result") resultPred]
        lhsPred  = conjoinAll $ [guard | guard /= FQTrue]
                              ++ maybe [] (:[]) mPre
                              ++ resultEqs
                              ++ resultDom
        lhs = FQReft "result" retSort lhsPred
        rhs = FQReft "result" retSort postPred
    -- Determine tag from structural branch provenance (the
    -- outermost branch side this path descends from), not a
    -- path-index midpoint — the midpoint mislabeled the refuted
    -- arm under unbalanced nesting (unequal then/else path counts).
    let tag = ClauseBodyPost $ case prov of
                Nothing    -> BodyWhole
                Just True  -> BodyThen
                Just False -> BodyElse
    cid <- freshCid
    let allEnvIds = envIds ++ extraBindIds ++ lbBindIds ++ resultBindIds
        c = FQConstraint cid allEnvIds lhs rhs [name, renderClauseTag tag]
    -- CALL-RESULT-MARK-1 (C1): this constraint's facts are the
    -- call posts on its path and its own let binders; the
    -- branch guards and the pre are path atoms. AoC B5
    -- (amendment 3, part (i)): the plain `result = e`
    -- equation is a definition fact; the map-return pin
    -- pair and the enum domain atom stay path atoms.
    addConeRec cid emptyConeRec
      { crFacts    = postAtoms
      , crGuards   = guardAtoms ++ maybe [] atomsOf mPre
      , crLetBinds = Set.fromList lbBindIds
      , crParams   = coneParams
      , crLenDefs  = coneLenDefs
      , crResultDef = if mapRetMode then Nothing else Just resultPred }
    -- POST-TRUE-1: a post that is closed and true, `(post true)`
    -- or `(post (>= 0 0))`, has nothing to prove, and
    -- liquid-fixpoint's sanitizer rejects a `true` RHS ("RHS
    -- without single conjunct"). The call-pre obligations
    -- are still emitted. Same rule as RESP-FACT-1's call-pre case.
    -- POST-SELF-EQ-1: a reflexive post, `(= k k)`, is decided too.
    unless (evalClosedFQ postPred == Just True) $ do
      addConst c
      let ptr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
      addOrigin cid (ConstraintOrigin name tag ptr srcFile Nothing)
    -- PAYLOAD-RETURN-CHECK-1 (plan D2): one constraint per
    -- refined constructor leaf, beside the post (never
    -- conjoined to it) and emitted even when the post is
    -- closed-true. Its lhs is this path's guard, the pre and
    -- the payload equation, with no `result` equation (S2).
    -- The value variable is the reserved `_bv_payload`,
    -- never `v`: guard, pre and payload are over source
    -- parameter names, and a parameter named `v` would be
    -- captured (B1). Same environment and cone record as the
    -- body-post constraint of this path.
    forM_ (fromMaybe [] rpPlan) $ \(rpCtor, psort, rpE, pFQ) -> do
      rcid <- freshCid
      let rpTag = ClauseReturnPayload rpCtor
          rpLhs = conjoinAll $ [guard | guard /= FQTrue]
                             ++ maybe [] (:[]) mPre
                             ++ [FQBinPred FQEq (FQVar "_bv_payload") rpE]
          rc = FQConstraint rcid allEnvIds
                 (FQReft "_bv_payload" psort rpLhs)
                 (FQReft "_bv_payload" psort pFQ)
                 [name, renderClauseTag rpTag]
      addConeRec rcid emptyConeRec
        { crFacts    = postAtoms
        , crGuards   = guardAtoms ++ maybe [] atomsOf mPre
        , crLetBinds = Set.fromList lbBindIds
        , crParams   = coneParams
        , crLenDefs  = coneLenDefs }
      addConst rc
      let rptr = "/statements/" <> T.pack (show stmtIdx) <> "/body"
      addOrigin rcid (ConstraintOrigin name rpTag rptr srcFile Nothing)
    -- CLAUSE-WELLDEF-1: the post's definedness on this path,
    -- with the truth constraint's environment and hypotheses.
    forM_ wdPostGoals $ emitWelldef fn WdPost allEnvIds [lhsPred]
