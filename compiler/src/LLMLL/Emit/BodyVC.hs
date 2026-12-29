{-# OPTIONS_GHC -Werror=missing-fields #-}
-- |
-- Module      : LLMLL.Emit.BodyVC
-- Description : The body verification condition tree and its parts.
--
-- EMITTER-STRUCTURE-1. The types that 'LLMLL.FixpointEmit.bodyToPredM' builds
-- and the walks over the tree read. Every field is lazy, as before the move.
--
-- "LLMLL.Emit.Env" imports this module. This module imports neither it nor
-- "LLMLL.FixpointEmit", which re-exports the types it exported before the move.
module LLMLL.Emit.BodyVC
  ( SortEnv
  , BodyVC(..)
  , CallSite(..)
  , PreObl(..)
  , CongKey
  , LetBinding(..)
  , DeclTy(..)
  , FlatPath
  ) where

import Data.Map.Strict (Map)
import Data.Text (Text)

import LLMLL.FixpointIR
import LLMLL.Syntax

-- | Sort environment: maps variable names to their FQ sorts.
-- Used by bodyToPredM to reject non-int vars in the QF-LIA fragment.
type SortEnv = Map Name FQSort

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
