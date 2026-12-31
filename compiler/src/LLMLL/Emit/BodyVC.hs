{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.BodyVC
-- Description : The body verification condition tree and the walks over it.
--
-- EMITTER-STRUCTURE-1. The types that 'LLMLL.FixpointEmit.bodyToPredM' builds
-- and the walks that read them. Every field is lazy, as before the move. The
-- tree of a map return ('MapRetTree') is here too.
--
-- "LLMLL.Emit.Env" imports this module. This module imports neither it nor
-- "LLMLL.FixpointEmit", which re-exports the names it exported before the move.
module LLMLL.Emit.BodyVC
  ( SortEnv
  , BodyVC(..)
  , CallSite(..)
  , PreObl(..)
  , CongKey
  , LetBinding(..)
  , DeclTy(..)
  , FlatPath
    -- * Binders
  , lbReft
  , subtreeLbs
  , inScopeLbs
  , collectBranchBinders
    -- * Paths
  , flattenBodyVC
  , flattenBodyVCTagged
  , arrayResultPath
  , pinnableTail
  , isSplitMapName
  , pathBranchSides
  , countPathsBounded
    -- * Calls
  , collectCallSites
  , callResultCallees
  , letAliasRhs
  , collectLenDefs
  , collectCallPreObligations
  , collectDescentSites
    -- * The tree of a map return
  , MapRetStep(..)
  , MapRetTree(..)
  , flattenMapRetTree
  ) where

import Data.List (partition)
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.AbstractionCone (atomsOf, exactLengthBuiltins, lengthHeads)
import LLMLL.Emit.Pred (conjoin, conjoinAll, predVars, selfEqReft)
import LLMLL.Emit.Sort (SortEnv, isMapArrRetSort, markerHasSort, markerValSort)
import LLMLL.FixpointIR
import LLMLL.Syntax

-- | A body verification condition tree.
data BodyVC
  = SimpleVC [LetBinding] FQPred
    -- ^ A straight-line sequence of let-bindings followed by a result predicate
  | BranchVC FQPred [(Name, FQSort, FQPred)] BodyVC BodyVC
    -- ^ A two-way branch: guard; binders INTRODUCED at this node (the synthetic
    --   match guard + arm payloads for a Result elimination, each later declared
    --   at trivial refinement FQTrue by 'collectBranchBinders'; empty @[]@ for an
    --   if-then-else or a hoisted branch); then-VC; else-VC.
  | CallVC
    -- ^ v0.9.0: Compositional call site
    { cvSite         :: CallSite  -- ^ the call: what every rebuild carries through
    , cvContinuation :: BodyVC    -- ^ rest of the body after the call
    }
  deriving (Show, Eq)

-- | One call: every field of a 'CallVC' node but its continuation. Rebuild a
-- node by record update, naming only the field that changes, so that no mark
-- is dropped or reset.
data CallSite = CallSite
  { cvCallee         :: Name           -- ^ callee function name
  , cvArgs           :: [FQPred]       -- ^ translated argument predicates
  , cvArgExprs       :: [Expr]
    -- ^ OBLIG-D4: the SURFACE argument expressions of this call, kept
    -- alongside their translation. 'cvArgs' is already lowered (and
    -- alpha-renamed), so it cannot be rendered back into a form the
    -- report layer can match against the source body. The obligation id's
    -- site discriminator is this vector, so it has to survive translation.
    -- Empty for the builtin arms (bytes-get/set/zero, map-get): those carry
    -- no user-visible call-pre site.
  , cvPreObligation  :: Maybe FQPred   -- ^ callee pre after substitution (PROVE polarity)
  , cvPostAssumption :: Maybe FQPred   -- ^ callee post after substitution (ASSUME polarity)
  , cvPostParts      :: [(Text, FQPred)]
    -- ^ TRUST-AXIOM (professor finding 4): 'cvPostAssumption' SPLIT into the
    -- parts the emitting arm built it from, each tagged with what it is.
    -- @"reflection"@ DEFINES the builtin's encoding in the theory
    -- (@r = Map_store(b,i,v)@); @"lemma"@ is a substantive fact ABOUT the
    -- operation that the encoding does not give you
    -- (@bytesLen(r) = bytesLen(b)@). A reader of the merged predicate cannot
    -- tell the definition from the theorem, and the theorem is the half that
    -- can be wrong.
    --
    -- TAGGED WHERE IT IS BUILT, never recovered from the assembled predicate.
    -- The four sealed-builtin arms of 'bodyToPredM' know which conjunct is
    -- which because they write them separately; a later walk over an
    -- @FQAnd@ would be guessing from shape. Empty for a user-function call:
    -- its post is the callee's own contract, discharged by the callee's body
    -- VC, not an axiom (LLMLL.md §5.3.4).
    --
    -- INVARIANT the arms keep: @conjoinAll (map snd cvPostParts) == post@
    -- whenever the list is non-empty.
  , cvResultVar      :: Name           -- ^ fresh result variable (_call_g_N)
  , cvResultSort     :: FQSort         -- ^ sort of the result
  , cvCongKey        :: Maybe CongKey
    -- ^ CALL-CONGRUENCE-1 (docs/design/ffi-determinism-proposal.md Part 3):
    -- the callee's alpha-renamed binder and parameter sorts when this call
    -- takes part in congruence, or Nothing. Just only for a user or function-parameter
    -- callee whose parameter and return types are all int, bool or string
    -- (R2). Two calls pair only when their keys are equal (R3), so a
    -- shadowed parameter name never pairs with the parameter.
  , cvPostUnassumed  :: Bool
    -- ^ CALLEE-POST-UNASSUMED-1: True when the callee's contract HAS a
    -- post and the post was NOT assumed at this call (outside the
    -- fragment, or dropped by a call-site sort guard). Set once, where the
    -- user-call arm of 'bodyToPredM' builds the node, BEFORE
    -- 'addCongruence' runs: a congruence fact can later fill
    -- 'cvPostAssumption', so @isNothing cvPostAssumption@ is not this flag.
    -- Every rebuild ('graftLeaves', the scrutinee rebuild,
    -- 'addCongruence', 'prependLB', 'setCallVCContinuation') must pass it
    -- through, never reset it. A future drop site added after the node is
    -- built must set it too. False for the sealed builtins and for a callee
    -- with no post (no authored hypothesis was dropped).
  , cvPreParts       :: [PreObl]
    -- ^ BYTES-TABULATE-1: PROVE-polarity obligations of this call beyond
    -- 'cvPreObligation', each its own constraint (so a failure names which
    -- one) with constants declared in that constraint's environment only.
    -- Empty for every arm but bytes-tabulate (T2 and T3). Like
    -- 'cvPostUnassumed', every rebuild must pass it through: a lost part is
    -- a lost proof obligation.
  } deriving (Show, Eq)

-- | BYTES-TABULATE-1 (image-library-proposal Part B, "Obligations at a call
-- site"): one extra call-site obligation. Its clause tag is
-- @call-pre:<callee>:<poTag>@, so 'classifyClause' and every @call-pre:@
-- reader keep working. 'poBinders' are fresh constants, declared at @true@ in
-- this constraint's environment and nowhere else: they never enter a prior-call
-- context, a body-post environment or a later constraint, so the index occurs
-- in no hypothesis but its range and the clause (the ∀-introduction condition).
data PreObl = PreObl
  { poTag     :: Text               -- ^ e.g. @gen-pre:<g>@ (T2), @byte-range:<g>@ (T3)
  , poBinders :: [(Name, FQSort)]   -- ^ fresh constants, universally read
  , poPred    :: FQPred             -- ^ the goal (PROVE polarity)
  } deriving (Show, Eq)

-- | CALL-CONGRUENCE-1: a call's congruence key, the callee's alpha-renamed
-- binder and the sort of each parameter (int, bool or string only).
type CongKey = (Name, [FQSort])

-- | A single let-binding in the body VC.
--
-- SCRUT-UNLINKED-REFUTE-1: 'LetFact' is a path-local fact binder. Its
-- refinement IS 'lbRhs' (@{ v : bool | rhs }@), where a 'LetBinding' is the
-- equality @v = rhs@. It carries facts true of every run that name binders in
-- scope only on its own path (the is$ tester facts of a match), so it rides
-- the path's let list instead of a branch binder, which every constraint env
-- of the function declares. Read every binder through 'lbReft'.
data LetBinding
  = LetBinding
  { lbName :: Text     -- ^ Alpha-renamed variable name
  , lbSort :: FQSort   -- ^ Sort of the binding
  , lbRhs  :: FQPred   -- ^ RHS predicate (what the variable equals)
  }
  | LetFact
  { lbName :: Text     -- ^ fresh binder name
  , lbSort :: FQSort   -- ^ always 'FQBool'
  , lbRhs  :: FQPred   -- ^ the fact the binder's refinement asserts
  }
  -- | PAYLOAD-FACT-DROP-1: a note, never a binder. The payload binder '_lbSeed'
  -- was declared at a type with a refinement the verifier does not assume. The
  -- driver takes every note out ('splitSeeds') before it reads the tree.
  | LetSeed
  { lbName :: Text     -- ^ always 'seedMark'
  , lbSort :: FQSort   -- ^ always 'FQBool'
  , lbRhs  :: FQPred   -- ^ always 'FQTrue'
  , _lbSeed :: Name    -- ^ the payload's solver name
  , _lbDecl :: DeclTy  -- ^ its declared type and where the value comes from
  } deriving (Show, Eq)

-- | PAYLOAD-FACT-DROP-1: the declared type of a value, with the parameter or the
-- callee it comes from. A pair the body builds has one entry per component.
data DeclTy
  = DeclTy Type Name
  | DeclPair (Maybe DeclTy) (Maybe DeclTy)
  deriving (Show, Eq)

-- | A flattened path through the body-VC tree:
-- (path guard conjunction, accumulated let-bindings, result predicate)
type FlatPath = (FQPred, [LetBinding], FQPred)

-- ---------------------------------------------------------------------------
-- Binders
-- ---------------------------------------------------------------------------

-- | The refinement a let binder is declared with: @v = rhs@ for a
-- 'LetBinding', the fact itself for a 'LetFact' (bound name kept clear of the
-- fact's own names, as 'selfEqReft' does).
lbReft :: LetBinding -> FQReft
lbReft (LetBinding _ srt t) = selfEqReft srt t
lbReft (LetSeed _ srt t _ _) = FQReft "v" srt t
lbReft (LetFact _ srt t) =
  let named = predSymbols t
      w = head [ c | c <- "v" : [ "v" <> T.pack (show i) | i <- [0 :: Int ..] ]
                   , not (c `Set.member` named) ]
  in FQReft w srt t

-- | F-NIW-4b: all let-bindings reachable in a BodyVC. `prependLB` parks
-- let-bindings at the leaf SimpleVC of a CallVC continuation, so a call-pre
-- obligation's path lbs are gathered from its continuation subtree.
subtreeLbs :: BodyVC -> [LetBinding]
subtreeLbs (SimpleVC lbs _)          = lbs
subtreeLbs (BranchVC _ _ t e)        = subtreeLbs t ++ subtreeLbs e
subtreeLbs (CallVC _ cont) = subtreeLbs cont

-- | F-NIW-4b: the subset of candidate let-bindings whose RHS free variables are
-- all already in scope (params ∪ prior-call results ∪ already-included lbs),
-- to a fixpoint and in dependency order. Out-of-scope lbs (e.g. bound after the
-- call) are excluded — admitting them would re-introduce free variables. Sound:
-- an lb is a let-definition equality, a tautology in context.
-- SCRUT-DEAD-ARM-PRE-1: the call-pre and descent callers put the match branch
-- binders (tag and payload) in the scope: they are declared in every environment
-- (ARM-CALL-FREEVAR-1), so a let fact that names one is in scope.
inScopeLbs :: Set.Set Text -> [LetBinding] -> [LetBinding]
inScopeLbs scope lbs0 =
  let (ok, rest) = partition (\lb -> all (`Set.member` scope) (predVars (lbRhs lb))) lbs0
  in if null ok
       then []
       else ok ++ inScopeLbs (foldr (Set.insert . lbName) scope ok) rest

-- | COMP-3b-general: every match-introduced binder (synthetic guard + arm
-- payloads) carried in a 'BranchVC' binder field across the whole VC tree, so the
-- driver can declare them all at trivial refinement FQTrue. This is the SOLE
-- emitter of these binders — it generalizes the former single-shot
-- @extraResultBinds@ from one top-level match to arbitrarily-nested matches.
-- Soundness (professor confirm gate, Q1): each binder is 'freshName'-unique
-- (globally distinct, well-formed flat context) and a payload symbol only occurs
-- in its own arm's path predicates, so a flat FQTrue declaration is vacuous on any
-- constraint where it does not occur — the validity-preserving weakening lemma.
collectBranchBinders :: BodyVC -> [(Name, FQSort, FQPred)]
collectBranchBinders (SimpleVC _ _)            = []
collectBranchBinders (BranchVC _ bs t e)       = bs ++ collectBranchBinders t ++ collectBranchBinders e
collectBranchBinders (CallVC _ cont) = collectBranchBinders cont

-- ---------------------------------------------------------------------------
-- Flattening and path counting (v0.8.0)
-- ---------------------------------------------------------------------------

-- | Flatten a BodyVC tree into a list of paths.
-- Each path is (guard, let-bindings, result predicate).
-- For SimpleVC, the guard is FQTrue (unconditional).
-- For BranchVC, each branch produces paths with guard conjunction.
flattenBodyVC :: BodyVC -> [FlatPath]
flattenBodyVC = map (\(p, _, _) -> p) . flattenBodyVCTagged

-- | CALL-RESULT-MARK-1 (byte-io-proposal Rev 2b item 2.3, condition C1): the
-- same paths as 'flattenBodyVC', which is its projection, so the two cannot
-- disagree and the .fq text cannot change. Each path also carries, apart, the
-- atoms of its branch guards and the atoms of the call posts on it.
-- 'flattenBodyVC' merges the two into one path guard, and the clause-1 cone
-- must tell a recorded fact (a post) from a path atom (a guard).
flattenBodyVCTagged :: BodyVC -> [(FlatPath, [FQPred], [FQPred])]
flattenBodyVCTagged (SimpleVC lbs result) = [((FQTrue, lbs, result), [], [])]
flattenBodyVCTagged (BranchVC guard _ thenVC elseVC) =
  let thenPaths = [ ((conjoin guard g, lbs, r), atomsOf guard ++ gs, ps)
                  | ((g, lbs, r), gs, ps) <- flattenBodyVCTagged thenVC ]
      elsePaths = [ ((conjoin (FQNot guard) g, lbs, r), atomsOf (FQNot guard) ++ gs, ps)
                  | ((g, lbs, r), gs, ps) <- flattenBodyVCTagged elseVC ]
  in thenPaths ++ elsePaths
-- v0.9.0: Flatten a CallVC by threading postcondition as guard and
-- result variable as let-binding into the continuation paths.
-- The precondition obligation is emitted separately during constraint
-- emission — it is NOT folded into the body-post constraint.
flattenBodyVCTagged (CallVC CallSite{ cvPostAssumption = mPost, cvResultVar = resultVar, cvResultSort = resultSort } cont) =
  let contPaths = flattenBodyVCTagged cont
      -- Add result variable as a let-binding and postcondition as guard
      resultLB = LetBinding resultVar resultSort (FQVar resultVar)
      -- LEVER-A2.1: a map-returning callee's result is a SPLIT component pair;
      -- declare the components (self-eq declaration, the resultLB pattern) so
      -- the assumed post and downstream map ops that root on them are bound.
      -- A2.2-string: string-map returns split too; $val at the marker's value sort.
      compLBs = [ LetBinding (resultVar <> sfx) srt (FQVar (resultVar <> sfx))
                | isMapArrRetSort resultSort
                , (sfx, srt) <- [ ("$has", markerHasSort resultSort)
                                , ("$val", markerValSort resultSort) ] ]
  in [ ( ( conjoinAll [guard, fromMaybe FQTrue mPost]
         , resultLB : compLBs ++ lbs
         , resultPred )
       , gs
       , maybe [] atomsOf mPost ++ ps )
     | ((guard, lbs, resultPred), gs, ps) <- contPaths
     ]

-- | LEVER-A2.1: does any flattened path RETURN an array-sorted let-bound var
-- (a map-returning call's result)? The generic body-post constraint equates
-- `result` (int reft) against the path result — ill-sorted for an array var,
-- so the caller routes to fallback instead (§6.1).
-- MAP-IF-1 (AoC B4, D9 (b)): a path whose result is a split map parameter
-- (the 'markTailArrLeaves' leaf, 'isSplitMapName' over the function's sort
-- env) counts too, so the decision below and 'pinnableTail' stay one.
arrayResultPath :: SortEnv -> BodyVC -> Bool
arrayResultPath se bvc = any (arrTail se) (flattenBodyVC bvc)

-- | MAP-RET-CALL (A4 F-2): is this flattened path's tail a map-returning
-- CALL-RESULT var (a marker-sorted LetBinding on the path)? Every path must be
-- for the component-pinned tail-call emission. MAP-IF-1 (AoC B4, D9 (b)): a
-- split map parameter tail (declared only as v$has / v$val) is pinnable too,
-- so a parameter leaf beside a call leaf pins each leaf to its own
-- components. A scalar tail, or a map leaf whose type 'mapArrEncodableTy'
-- refuses (it has no split binders), still routes the function to fallback.
pinnableTail :: SortEnv -> (FQPred, [LetBinding], FQPred) -> Bool
pinnableTail = arrTail

-- | The shared leaf test of 'arrayResultPath' and 'pinnableTail'.
arrTail :: SortEnv -> (FQPred, [LetBinding], FQPred) -> Bool
arrTail se (_, lbs, rp) = case rp of
  FQVar v -> any (\lb -> lbName lb == v && isMapArrRetSort (lbSort lb)) lbs
             || isSplitMapName se v
  _       -> False

-- | MAP-IF-1 (AoC B4, D9): a split map parameter — declared only through its
-- components @v$has@ / @v$val@, never under its bare name.
isSplitMapName :: SortEnv -> Name -> Bool
isSplitMapName se v =
     Map.notMember v se
  && Map.member (v <> "$has") se
  && Map.member (v <> "$val") se

-- | Per-path outermost-branch provenance, in the SAME order as 'flattenBodyVC'.
-- For each flattened path: @Just True@ if it descends from the then-subtree of
-- the outermost 'BranchVC', @Just False@ from the else-subtree, @Nothing@ if the
-- tree has no branch (unconditional). Used to localize a refuted arm structurally
-- rather than by a path-index midpoint, which mislabels under unbalanced nesting
-- (unequal then/else path counts). Mirrors 'flattenBodyVC's recursion so the two
-- lists align positionally.
pathBranchSides :: BodyVC -> [Maybe Bool]
pathBranchSides (SimpleVC _ _)             = [Nothing]
pathBranchSides (BranchVC _ _ thenVC elseVC) =
  [Just True  | _ <- flattenBodyVC thenVC] ++
  [Just False | _ <- flattenBodyVC elseVC]
pathBranchSides (CallVC _ cont)  = pathBranchSides cont

-- | Count paths in a BodyVC tree with an upper bound.
-- Stops counting once the limit is exceeded (avoids state explosion).
countPathsBounded :: Int -> BodyVC -> Int
countPathsBounded limit = go
  where
    go (SimpleVC _ _) = 1
    go (BranchVC _ _ tvc evc) =
      let tc = go tvc
      in if tc >= limit then tc
         else let ec = go evc
              in min limit (tc + ec)
    go (CallVC _ cont) = go cont  -- v0.9.0: paths determined by continuation

-- ---------------------------------------------------------------------------
-- The calls of a tree
-- ---------------------------------------------------------------------------

-- | COMP-4 (b) intro-side: every (callee, translated-args) call site in the VC
-- tree, for emitting per-call payload-subtyping obligations. Path-independent
-- (the subtyping is a static fact about the arg/param types, not a runtime
-- obligation), so guards/context are not collected.
collectCallSites :: BodyVC -> [(Name, [FQPred])]
collectCallSites (SimpleVC _ _)               = []
collectCallSites (BranchVC _ _ t e)           = collectCallSites t ++ collectCallSites e
collectCallSites (CallVC CallSite{ cvCallee = c, cvArgs = args } cont) = (c, args) : collectCallSites cont

-- | Every call-result binder of the tree, mapped to its callee. Binder names
-- are fresh and unique across the tree, so one whole-tree map is sound.
callResultCallees :: BodyVC -> Map Name (Name, [FQPred])
callResultCallees (SimpleVC _ _)     = Map.empty
callResultCallees (BranchVC _ _ t e) = Map.union (callResultCallees t) (callResultCallees e)
callResultCallees (CallVC CallSite{ cvCallee = c, cvArgs = as, cvResultVar = rv } cont) = Map.insert rv (c, as) (callResultCallees cont)

-- | Every let binder of the tree ('LetBinding' only, never a 'LetFact'),
-- mapped to its right-hand side.
letAliasRhs :: BodyVC -> Map Name FQPred
letAliasRhs bvc = Map.fromList
  [ (lbName lb, lbRhs lb)
  | ((_, lbs, _), _, _) <- flattenBodyVCTagged bvc
  , lb@LetBinding{} <- lbs ]

-- | ABSTRACTION-LEN-EXACT-1 (byte-io-proposal Rev 2b item 7): each call of
-- an 'exactLengthBuiltins' arm in the emitted tree, as its result variable and
-- the @"lemma"@ part of the arm that states the result's exact length
-- (@bytesLen(r) = e - s@ for a slice). Read from 'cvPostParts', where the arm
-- tagged it, never from the merged post. The cone counts an entry for a
-- constraint only when the atom is one of that constraint's call-post facts,
-- so the call is on its path (condition C1).
collectLenDefs :: BodyVC -> Map Name FQPred
collectLenDefs (SimpleVC _ _)     = Map.empty
collectLenDefs (BranchVC _ _ t e) = Map.union (collectLenDefs t) (collectLenDefs e)
collectLenDefs (CallVC CallSite{ cvCallee = c, cvPostParts = parts, cvResultVar = rv } cont) =
  Map.union here (collectLenDefs cont)
  where
    here = Map.fromList $
      [ (rv, a)
      | Set.member c exactLengthBuiltins
      , ("lemma", a@(FQBinPred FQEq (FQApp h [FQVar r]) _)) <- parts
      , r == rv, Set.member h lengthHeads ]
      -- AoC B5 (plan D7a): list-tail's Success part, guarded by the match
      -- tag, keyed by the payload binder its equation defines. The cone
      -- reads only that equation's length as the payload's length symbol;
      -- the whole part stays a recorded fact ('LLMLL.AbstractionCone').
      ++ [ (t, a)
         | c == "list-tail", Set.member c exactLengthBuiltins
         , ("lemma", a@(FQOr [FQNot (FQVar _), FQAnd cs])) <- parts
         , FQBinPred FQEq (FQApp "listLen" [FQVar t]) _ <- cs ]

-- | v0.9.0: Collect all call-pre obligations from a BodyVC tree.
-- Returns (calleeName, preconditionPred, pathGuard) for each CallVC
-- that has a non-Nothing precondition obligation.
-- Path guards are accumulated through BranchVC nodes.
-- F-NIW-4: each obligation carries its path's prior-call context — the result var,
-- sort, and assumed post of every CallVC on the path before it. A later call whose
-- precondition references an earlier call's result (e.g. withdraw-twice's
-- `(withdraw after-first second)`) is then provable under the earlier call's
-- assumed post (assume-guarantee; the trust meet over those callees is taken
-- downstream by TrustReport over the syntactic call graph). Without this context
-- the result var is a free variable in the param-scoped call-pre constraint.
--
-- OBLIG-D4: each obligation also carries the call's SURFACE argument vector,
-- which names the call site (two calls to one callee from one body are
-- otherwise indistinguishable in the origin table).
--
-- BYTES-TABULATE-1: each 'cvPreParts' entry is one more obligation, its callee
-- slot @<callee>:<poTag>@ (so its clause tag is @call-pre:<callee>:<poTag>@)
-- and its last component the constants its constraint environment declares.
-- Every other obligation declares none.
collectCallPreObligations :: BodyVC -> [(Name, FQPred, FQPred, [(Text, FQSort, FQPred)], [LetBinding], [Expr], [(Name, FQSort)])]
collectCallPreObligations = go FQTrue []
  where
    go _guard _calls (SimpleVC _ _) = []
    go guard calls (BranchVC g _ thenVC elseVC) =
      go (conjoin guard g) calls thenVC ++ go (conjoin guard (FQNot g)) calls elseVC
    go guard calls (CallVC CallSite{ cvCallee = callee, cvArgExprs = argEs, cvPreObligation = mPre, cvPostAssumption = mPost
                                   , cvResultVar = rVar, cvResultSort = rSort, cvPreParts = preParts } cont) =
      let preObligs = (case mPre of
            -- F-NIW-4b: attach the path's let-bindings (which prependLB has pushed
            -- into the leaf of `cont`) so a precondition referencing a let-bound
            -- non-call value (e.g. `(g y)` where `y = x+1`) can be proved under
            -- that value's defining equality. The emission filters them to the
            -- subset in scope at the call.
            Just prePred -> [(callee, prePred, guard, calls, subtreeLbs cont, argEs, [])]
            Nothing      -> [])
            ++ [ (callee <> ":" <> poTag po, poPred po, guard, calls, subtreeLbs cont, argEs, poBinders po)
               | po <- preParts ]
          -- subsequent obligations may assume this call's post over its result var
          calls' = calls ++ [(rVar, rSort, fromMaybe FQTrue mPost)]
          contObligs = go guard calls' cont
      in preObligs ++ contObligs

-- | REC-DESCENT (v0.14.25): like 'collectCallPreObligations', but yields the
-- callee's translated ARGUMENTS (not its precondition) for EVERY 'CallVC' node,
-- so the descent emitter can substitute them into the callee's measure. Same
-- path-guard / prior-call-context threading as the call-pre walk.
collectDescentSites :: BodyVC -> [(Name, [FQPred], FQPred, [(Text, FQSort, FQPred)], [LetBinding])]
collectDescentSites = go FQTrue []
  where
    go _guard _calls (SimpleVC _ _) = []
    go guard calls (BranchVC g _ thenVC elseVC) =
      go (conjoin guard g) calls thenVC ++ go (conjoin guard (FQNot g)) calls elseVC
    go guard calls (CallVC CallSite{ cvCallee = callee, cvArgs = args, cvPostAssumption = mPost
                                   , cvResultVar = rVar, cvResultSort = rSort } cont) =
      let here    = [(callee, args, guard, calls, subtreeLbs cont)]
          calls'  = calls ++ [(rVar, rSort, fromMaybe FQTrue mPost)]
      in here ++ go guard calls' cont

-- ---------------------------------------------------------------------------
-- The tree of a map return
-- ---------------------------------------------------------------------------

-- | LEVER-A2.1: one peeled step of a straight-line map-returning body chain.
data MapRetStep
  = MRGet Name FQPred FQPred FQSort  -- ^ bound var, presence pred (PROVE), value select (pin), value sort (A2.2-string: Str for a string-map read, else int)
  | MRDef Name FQPred                 -- ^ bound var, defining scalar term (pin)
  | MRCall Name Name (Maybe FQPred) (Maybe FQPred) FQSort [Expr]
    -- ^ AoC B5 (MAP-PUT-LET-1, D13 (b)): bound var, contracted callee, its
    --   substituted pre (PROVE on the chain's path), its substituted post
    --   (ASSUMED from this step on, over the bound var's fresh components),
    --   the callee's map-return marker sort, and the surface arguments.

-- | F-011.3: a guarded tree of map-return leaves. A 'Leaf' carries the
-- straight-line steps peeled on its path (each 'MRGet' its presence obligation
-- and pin, each 'MRDef' its scalar pin) plus the terminal component pair; a
-- 'Branch' carries the reflected guard and its two arms. Reflecting an @if@
-- through the array-valued result is sound and stays in QF_AUFLIA (same
-- fragment as the straight-line map path): each leaf becomes one component-pin
-- constraint with the path guard conjoined onto its LHS and the arm tag taken
-- from provenance (§6.1 exact-reflection; a branch-free body is a single Leaf,
-- byte-identical to the pre-F-011.3 straight-line emission).
data MapRetTree
  = Leaf [MapRetStep] (FQPred, FQPred)
  | Branch FQPred MapRetTree MapRetTree

-- | F-011.3: flatten a 'MapRetTree' to one entry per leaf —
-- @(path steps, accumulated guard predicates, terminal component pair,
-- outermost-branch provenance)@. Guards accumulate top-down (@¬g@ on the else
-- arm); provenance is the OUTERMOST branch side (@Nothing@ for a branch-free
-- tree), mirroring 'pathBranchSides' so a refuted arm localizes structurally
-- (@body-post-then@/@body-post-else@) rather than by a path-index midpoint.
flattenMapRetTree :: MapRetTree -> [([MapRetStep], [FQPred], (FQPred, FQPred), Maybe Bool)]
flattenMapRetTree = go [] Nothing
  where
    go accG prov (Leaf steps term) = [(steps, accG, term, prov)]
    go accG prov (Branch g l r)    =
         go (accG ++ [g])       (setProv True  prov) l
      ++ go (accG ++ [FQNot g]) (setProv False prov) r
    setProv side Nothing = Just side
    setProv _    p       = p
