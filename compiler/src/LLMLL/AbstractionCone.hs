-- |
-- Module      : LLMLL.AbstractionCone
-- Description : CALL-RESULT-MARK-1, the clause-1 cone of influence: is an
--               UNSAFE answer on one kept constraint able to rest on a value
--               the verifier knows only in part?
--
-- docs/design/byte-io-proposal.md, Amendment Rev 2b (2026-11-17), items 2-6
-- and 10. Clause 1 of the abstraction mark used to fire on a whole constraint
-- environment that held one result of a partially reflected builtin
-- ('LLMLL.FixpointEmit.abstractedBuiltins'). It now fires only when that
-- result can reach the goal or a path atom of the constraint through the
-- recorded facts. Pure: this module reads one constraint, its binders and the
-- record the emitter wrote for it, and changes no @.fq@ text.
--
-- THE BIT (Rev 2b item 2).
--
--   * Seeds: each clause-1 result binder in the constraint's environment, and
--     each uninterpreted symbol a clause-1 reflection introduces
--     ('clause1SeedUFs': @strCode@ and, AoC B5 edge case 6, @llmllStrCat@,
--     the uninterpreted concatenation a binary @string-concat@ reflects onto
--     in a body and translates to in a clause). A new partial UF is a seed by
--     name.
--   * Seed-by-name trigger (AoC B5, plan D8b): clause 1 also runs on a kept
--     constraint whose @lhs@, @rhs@ or an environment refinement names a
--     'clause1SeedUFs' symbol as an application head, with no call result of
--     the owning builtin in scope ('clause1SeedOwner'). A clause
--     @llmllStrCat@ term alone is then enough. The trigger only adds marks.
--   * Scan (condition C2): the @lhs@, the @rhs@, and the refinement of every
--     bind id in the environment with its bound variable replaced by the
--     binder name. A kvar anywhere sets the bit.
--   * Recorded facts, by position (condition C1). An @lhs@ atom is a fact
--     only when the emitter recorded it for THIS constraint as an atom of a
--     call post on this constraint's flattened path ('crFacts'), or as an
--     atom 'addConst' injected into this constraint after all three injectors
--     ran ('crInjected'), and it is not also a guard or pre atom of this
--     constraint ('crGuards'). An environment refinement is a fact only when
--     its binder is a let binder this site created ('crLetBinds') and its name
--     is bound once in the environment. No shape test makes an atom a fact.
--     (AoC B5) The body-post constraint's own plain @result = e@ equation is
--     a fact too ('crResultDef'; see ALIASES BY BODY DEFINITION below).
--   * Path atoms: every other atom. A branch guard, a conjunct of the pre,
--     the map-return result pin pair, an enum domain atom, a parameter
--     refinement, an atom a later pass rewrote (the MUL-VAR-1 product pass),
--     a bool-value fact, an atom of unknown origin. A misclassified fact can only be a path atom, which can
--     only keep a mark.
--   * Frozen symbols: the function's parameters and 'coneFrozenHeads'. A
--     frozen symbol never joins D and never links two atoms.
--   * Closure: D starts as the seeds. A fact that names a symbol of D adds
--     every symbol it names that is not frozen. Repeat until nothing joins.
--   * The bit is set when a symbol of D occurs in the goal or in a path atom.
--   * Fail-closed: the bit is set when the constraint holds a kvar, or when
--     the emitter wrote no record for it (every constraint kind other than
--     body-post, call-pre, descent and return-payload: well-definedness, payload subtyping,
--     measure well-foundedness, the closed RESP-FACT pre).
--
-- When the environment holds no clause-1 result and the constraint names no
-- seed symbol, clause 1 does not run, so this module is not consulted
-- ('LLMLL.FixpointEmit', @abstracted@).
--
-- SOUNDNESS LEMMA (Rev 2b item 5, with conditions C4, F-1, F-2, F-3).
--
-- Let a kept constraint have hypotheses H and goal R, and let the bit be
-- clear. Let M be a model of H and not R. Run the program on the parameter
-- values of M, with each single-call callee returning the value M gives it
-- (the modular reading, P16). Proceed by induction along the path in
-- evaluation order (F-3), and stop at the first call whose pre fails on the
-- real values.
--
-- Each symbol outside D is one of THREE KINDS (F-2):
--
--   1. a parameter;
--   2. a value fixed by an exact equation over symbols outside D (a let
--      equation, an exact builtin reflection, an exact bit form);
--   3. a single-call result that the modular reading lets M choose.
--
-- Every other inexactly constrained symbol has its own mark: clause-1
-- results are seeds, and clause-2 results (two calls to one callee), callee
-- posts not assumed at a call (CALLEE-POST-UNASSUMED-1) and products
-- (MUL-VAR-1) are marked by their own rules, which keep the
-- whole-environment form. Bool-value facts are path atoms. So the run gives
-- each symbol outside D the value M gives it, and each path atom has the same
-- truth value as in M.
--
-- Give each D symbol its run value. ARRAY REALIZATION (F-1, Fix B): an array
-- in D takes its run value on @[0, len)@ and 0 outside, so each recorded fact
-- holds, including a byte-range fact at an out-of-range index. A NON-D ARRAY,
-- such as a parameter @b@, is realized as the model array with length
-- @bytesLen_M(b)@. A cell outside that length (@Map_select b 99@ in witness
-- N1) belongs to the encoding, not to the run, and no guard or goal can read
-- it on a run that reaches the check: a body read fails its own pre first,
-- and CLAUSE-WELLDEF-1 guards a clause read.
--
-- FROZEN HEADS ARE REALIZABLE, NOT EXACT (C4): every model value of a frozen
-- term over non-D arguments is the encoding of some real value with the same
-- observations. @bytesLen@, @strLen@, @listLen@ and the three array symbols
-- qualify. @strCode@ does not (a model may give it a value no string has at
-- that index), so it is a seed and stays off the frozen list permanently.
--
-- R names no D symbol, so R stays false. The induction ends in one of two
-- cases: the run reaches the failing point with R false, or an earlier call
-- on the path fails its own pre on the same input. Both are real defects.
-- Two side conditions: each dropped statement terminates or fails visibly
-- (the seed builtins are total under their pres, and modular calls return by
-- P16), and the fragment outside D is exact, which every unmarked constraint
-- already assumes. A newly unmarked well-definedness id reports
-- @ill-defined@ and a newly unmarked descent id reports
-- measure-not-decreasing, by the existing partition; each is a check at a
-- point on the path, so the lemma covers both.
--
-- AUDIT (condition C6, finding F-2; Rev 2b item 10). Soundness rests on two
-- lists. 'coneFrozenHeads' fails closed: an unlisted symbol links atoms.
-- 'LLMLL.FixpointEmit.abstractedBuiltins' does not fail closed, so it is
-- audited here and by an hspec test (CR-C1):
--
--   * The builtin 'CallVC' arms of 'bodyToPredM' are fourteen named arms:
--     @bytes-get@, @bytes-set@, @bytes-zero@, @map-get@, @string-code-at@,
--     @string-from-code@, @bytes-make@, @bytes-widen@, @bytes-slice@,
--     @bytes-concat@, @bytes-concat-many@, @bytes-to-list@,
--     @bytes-from-string@, (BYTES-TABULATE-1) @bytes-tabulate@ and (AoC B5,
--     LIST-LEN-AXIOM-1) the nine list arms @list-empty@, @list-prepend@,
--     @list-append@, @list-reverse@, @list-sort@, @list-sort-by@,
--     @list-map@, @list-filter@ and @range@, and (AoC B5, LIST-TAIL-MATCH-1)
--     the three Result arms @list-tail@, @list-head@ and @list-nth@ (a direct
--     match scrutinee only). Each is in 'sealedAxiomBuiltins'.
--   * Each sealed name is in exactly one of @abstractedBuiltins@ (the result
--     is reflected in part: @string-code-at@, @string-from-code@,
--     @bytes-make@, @bytes-slice@, @bytes-concat@, @bytes-concat-many@,
--     @bytes-to-list@, @bytes-from-string@, @bytes-tabulate@, the nine list
--     arms: a length only; the three Result arms: guarded lengths, the
--     payloads are seeds) and 'exactSealedBuiltins' (the
--     result is pinned by an exact reflection: @bytes-get@ and @map-get@ a
--     read, @bytes-set@ a store, @bytes-zero@ the constant array, and
--     @bytes-widen@ the identity). The CR-C1 test fails CI when a new sealed
--     arm is not classified.
--   * The two other builtin arms reflect the arithmetic term itself: the
--     exact bit forms ('exactBitBuiltins'), and (DIV-VAR-1) `/` and `mod` by
--     a divisor that is not ground ('exactDivBuiltins'), whose result is the
--     division term with a PROVE pre @d >= 1@. Neither is sealed.
--   * No other arm of 'bodyToPredM' gives a fresh result with only a lemma.
--     A user-function call is covered by clause 2 (two calls to one callee),
--     the callee-post mark (CALLEE-POST-UNASSUMED-1) and the modular reading
--     (P16): its single result is kind 3 above.

-- LENGTH OF A PARTIAL RESULT (ABSTRACTION-LEN-EXACT-1; Rev 2b item 7, with
-- the professor addendum and the user-approved @bytes-make@ and @bytes-set@
-- rows).
--
-- For a result @x@ of an 'exactLengthBuiltins' call, the term @bytesLen(x)@
-- (or @listLen(x)@, or @strLen(x)@) is a symbol of its own, @L_x@, separate
-- from the content @x@. The seed is the content @x@. @L_x@ is outside D only
-- when the constraint holds the exact length equation of @x@ as a recorded
-- fact AND its right side names no D symbol. Three conditions:
--
--   1. One monotone fixpoint. @L_x@ starts outside D and joins D as soon as a
--      symbol of its equation's right side joins D; it never leaves. Both
--      rules only add, so the least fixpoint does not depend on worklist
--      order. (A two-pass form is unsound for a chain such as a slice whose
--      bound reads a later D symbol.)
--   2. The equation defines @L_x@ only. It is not a D-atom of @x@: it never
--      pulls @e@ and @s@ (or any right-side symbol) into D.
--   3. By position (C1, C2). The equation is the @"lemma"@ part of the
--      qualifying arm ('crLenDefs', written by the emitter for each call
--      result of the body), and it counts only when that atom is a recorded
--      call-post fact of THIS constraint's @lhs@, that is, its call is on this
--      constraint's path. A text match elsewhere does not count. Any other
--      occurrence of @x@ (a @Map_select@, a @Map_store@, an array equality, a
--      callee argument) still names @x@; only the length leaves.
--
-- ALIASES BY BODY DEFINITION (AoC B5 step 3, operator amendment 3; the
-- professor consult b5-result-alias-consult.md, F1 and F3-F6). Two parts:
--
--   (i) The constraint's own result equation @result = e@ ('crResultDef',
--       written by the emitter for the body-post constraint only) is a
--       recorded fact, not a path atom. @result@ is a fresh binder that only
--       this equation defines, so the equation is a definitional extension:
--       rule (a) puts @result@ in D whenever @e@ names a D symbol. The enum
--       domain atom and the map-return pin pair are not recorded and stay
--       path atoms.
--   (ii) An alias @y = x@ transfers the length: it adds @(L_y, {L_x})@ to the
--       length equations and makes @y@ a defined result, so @listLen(y)@
--       reads as @L_y@. The content @y@ stays in D with @x@. It applies only
--       when ALL hold: the equation is the result equation of (i) (@y@ is
--       @result@) or the refinement of a let binder this site created and
--       counts (@letFact@), with @y@ that binder BY POSITION (the bound
--       variable of its own refinement), never read off an @=@ atom's text;
--       and the right side is a variable @x@ that is a length-defined result
--       whose lemma counts on this path (C1, C2) or another alias that
--       qualifies (chains, in any order: one more monotone link). A path
--       guard, a pre atom, a callee post, an injected fact, a contract-side
--       term or a guarded Result-arm lemma is never an alias source; a
--       right side that is not a variable (an @ite@ result) gives no alias.
--
-- Soundness (F1): a body definition @y = x@ holds on every run that reaches
-- the constraint, and @listLen@ is a function symbol in M, so
-- @L_y(M) = L_x(M) = L_x(run) = L_y(run)@ whenever @L_x@ is outside D.
-- @bytes-widen@ needs no rule of its own (F6): P2 reflects it as the
-- identity, so @(let [y (bytes-widen x)] ...)@ gives the let alias @y = x@.
--
-- LENGTH OF A STRING LITERAL (AoC B5 step 6, operator amendment 8; professor
-- consult b5-strlit-cone-consult.md, F1 and F2). @strLen(strlit_k)@ reads as
-- a length symbol @L#strlit_k@ when the injected fact
-- @strLen(strlit_k) = n@ is an @lhs@ atom of THIS constraint that
-- 'LLMLL.FixpointEmit' injected here ('crInjected', by position). Its
-- equation has no right-side symbol, so @L#strlit_k@ never joins D by rule
-- (b), and it stays outside D: it is frozen (its value is the constant @n@
-- in every model of the constraint), so a fact that names it beside a D
-- symbol (the clause lemma over a body @llmllStrCat@ term) does not pull it
-- in. The literal's CONTENT @strlit_k@ is not frozen: the solver fixes only
-- its length and its distinctness, so a model may give it other characters,
-- and it joins D by rule (a) like any other symbol. Soundness: @n@ is the
-- runtime code-point length ('strlitLen'), so @L#strlit_k@ has its run value
-- in every model of the constraint (kind 2 of the lemma). Without the
-- injected fact the term reads as before (@strLen@ applied to the content).
--
-- Rows ('exactLengthBuiltins'): @bytes-slice b s e@ (@bytesLen(r) = e - s@,
-- exact when the slice pre holds), @bytes-concat a b@
-- (@bytesLen(r) = bytesLen(a) + bytesLen(b)@), @bytes-to-list b@
-- (@listLen(r) = bytesLen(b)@), @string-from-code c@ (@strLen(r) = 1@, exact
-- when the pre holds), @bytes-make n v@ (@bytesLen(r) = n@: the runtime builds
-- exactly @n@ bytes when the pre holds), @bytes-set b i v@
-- (@bytesLen(r) = bytesLen(b)@: a store keeps the length; @r@ is in D only
-- through its reflection @r = Map_store(b, i, v)@ when @b@ is), and
-- @bytes-tabulate n g …@ (@bytesLen(r) = n@: the runtime builds exactly @n@
-- bytes or stops, when T1 holds; BYTES-TABULATE-1), and (AoC B5,
-- LIST-LEN-AXIOM-1) the eight exact list rows of 'LLMLL.ContainerLength':
-- @list-empty@ (@listLen(r) = 0@), @list-prepend@ and @list-append@
-- (@listLen(xs) + 1@), @list-reverse@, @list-sort@, @list-sort-by@ and
-- @list-map@ (@listLen(xs)@), @range a b@ (@max(0, b - a)@); each is total.
-- Not rows: @bytes-concat-many@ (@bytesLen(r) >= 0@), @bytes-from-string@
-- (a range), @string-code-at@ (no length), @bytes-widen@ (no lemma), and
-- list-filter (two @"bound"@ parts, @0 <= listLen(r) <= listLen(xs)@, which
-- 'LLMLL.FixpointEmit.collectLenDefs' never reads).
-- (AoC B5, STRING-RESULT-FRAG-1) the five exact string rows: @string-concat a
-- b@ (@strLen(r) = strLen(a) + strLen(b)@), @string-slice s a e@
-- (@max(0, clamp(e) - clamp(a))@ with @clamp(v) = min(max(v, 0), strLen(s))@),
-- @string-char-at s i@ (@ite(0 <= i < strLen(s), 1, 0)@), @string-lower@ and
-- @string-upper@ (@strLen(s)@); each is total. Not rows: @string-trim@
-- (bounds @0 <= strLen(r) <= strLen(s)@) and @int-to-string@ (the bound
-- @strLen(r) >= 1@); both are @"bound"@ parts only.
--
-- Soundness, as the lemma: when the call's pre holds, the run meets the
-- equation and its right side has the same value in the run and in M, so
-- @L_x@ does too. When the pre fails, the run stops there (the lemma's
-- earlier-failing-call case).

-- LENGTH OF A GUARDED RESULT (AoC B5, LIST-TAIL-MATCH-1; plan D7a). A direct
-- match on @(list-tail xs)@ has the two recorded facts
-- @F1 = not g || (listLen(xs) >= 1 && listLen(t) = listLen(xs) - 1)@ and
-- @F2 = g || listLen(xs) = 0@, with @g@ the match guard (Success when true)
-- and @t@ the Success payload, a seed. 'crLenDefs' keys @F1@ by @t@. When
-- @F1@ is a recorded call-post fact of this constraint's @lhs@, the conjunct
-- @listLen(t) = rhs@ defines @L#t@: a symbol reading only. No atom is added
-- to the @.fq@, and no fact is added here except the @L#t@ length equation.
-- @F1@ stays a recorded fact (it is not a length-equation atom), now naming
-- @{g, L#t}@; if @L#t@ joins D, rule (a) pulls @g@ in and the mark returns,
-- the conservative direction.
--
-- Why it is sound (kinds 1-3 of the lemma above). On a constraint whose path
-- has @g@ (the Success arm), the run reaches the arm only when @xs@ is not
-- empty, and the run's @t@ has length @listLen(xs) - 1@, so @L#t@ is a
-- kind-2 symbol (fixed by an exact equation over symbols outside D). On a
-- constraint whose path has @not g@ (the Error arm), @t@ is not in lexical
-- scope, so @L#t@ occurs in no goal and no path atom, only in @F1@, which
-- @not g@ already satisfies; any value of @L#t@ realizes it. A constraint
-- with neither atom (one before the match) cannot name @t@ either. The
-- content symbol @t@ stays a seed in every case. @listLen(t) = listLen(xs) -
-- 1@ is never emitted unguarded, never as the payload binder's refinement and
-- never as a let fact: on the Error arm, @listLen(xs) = 0@ with the
-- measure's non-negativity on @listLen(t)@ would make the arm vacuous.

module LLMLL.AbstractionCone
  ( ConeRec(..)
  , emptyConeRec
  , ConeInput(..)
  , coneInput
  , coneBit
  , coneHits
  , payloadConeHits
  , PostFlows
  , valueSymbols
  , clause1SeedUFs
  , clause1SeedOwner
  , coneFrozenHeads
  , atomsOf
  , exactLengthBuiltins
  , lengthHeads
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Map.Strict as Map
import Data.Map.Strict (Map)
import qualified Data.Set as Set
import LLMLL.Builtin (exactLengthBuiltinSet, spellingsOf)  -- NAME-RESOLVE-1 A0
import Data.Set (Set)

import LLMLL.FixpointIR

-- | What the emitter recorded for one constraint, at the site that built it
-- (condition C1). Atoms are compared structurally with the constraint's own
-- @lhs@ atoms, so an atom a later pass rewrote no longer matches its record
-- and reads as a path atom.
data ConeRec = ConeRec
  { crFacts    :: [FQPred]
    -- ^ atoms of each call post on this constraint's path (a callee post, or
    -- a builtin's reflection and lemma)
  , crGuards   :: [FQPred]
    -- ^ atoms of the path guard and of the function's pre, as built here
  , crLetBinds :: Set FQBindId
    -- ^ the env binders this site created for a let equation ('selfEqReft')
  , crInjected :: [FQPred]
    -- ^ the @lhs@ atoms 'addConst' added, after all three injectors ran
  , crParams   :: Set Text
    -- ^ the owner's parameter binders, in emitted (sanitized) form; frozen
  , crLenDefs  :: Map Text FQPred
    -- ^ ABSTRACTION-LEN-EXACT-1: each 'exactLengthBuiltins' call result of
    -- the body (raw name) with the @"lemma"@ atom of its arm. It counts for a
    -- constraint only when the atom is also one of that constraint's recorded
    -- call-post facts ('crFacts') in its @lhs@
  , crResultDef :: Maybe FQPred
    -- ^ AoC B5 (amendment 3, part (i)): the right side @e@ of this
    -- constraint's own plain @result = e@ equation (body-post only). The atom
    -- is a fact when it is an @lhs@ atom of the constraint and not a guard
  } deriving (Show, Eq)

emptyConeRec :: ConeRec
emptyConeRec = ConeRec [] [] Set.empty [] Set.empty Map.empty Nothing

-- | ABSTRACTION-LEN-EXACT-1 (Rev 2b item 7): the builtins whose length lemma
-- is an exact equation. The engineer's adopted rows include @bytes-make@ and
-- @bytes-set@. BYTES-TABULATE-1: @bytes-tabulate n g …@ (@bytesLen(r) = n@),
-- so L is exact when @n@ is (image-library-proposal edge case 4a). AoC B5
-- (LIST-LEN-AXIOM-1): the eight exact list rows of 'LLMLL.ContainerLength';
-- @list-filter@ is a bound and is not here.
exactLengthBuiltins :: Set Text
exactLengthBuiltins = spellingsOf exactLengthBuiltinSet  -- NAME-RESOLVE-1 A0

-- | The length heads a length symbol @L_x@ stands for.
lengthHeads :: Set Text
lengthHeads = Set.fromList ["bytesLen", "listLen", "strLen"]

-- | One constraint, classified. Every set holds emitted symbol names
-- ('predSymbols').
data ConeInput = ConeInput
  { ciSeeds  :: Set Text     -- ^ the seed binders and 'clause1SeedUFs'
  , ciFrozen :: Set Text     -- ^ the parameters and 'coneFrozenHeads'
  , ciGoal   :: Set Text     -- ^ the symbols of the @rhs@
  , ciFacts  :: [Set Text]   -- ^ one symbol set per recorded fact
  , ciPath   :: [Set Text]   -- ^ one symbol set per path atom
  , ciKVar   :: Bool         -- ^ a kvar occurs in the scanned predicates
  , ciLenEqs :: [(Text, Set Text)]
    -- ^ ABSTRACTION-LEN-EXACT-1: each length symbol @L_x@ with the symbols of
    -- its recorded equation's right side
  } deriving (Show, Eq)

-- | Rev 2b item 2.1: the partial uninterpreted symbols a clause-1 reflection
-- introduces. A seed by name. @band@ joins when BITWISE-WIDTH-1 ships.
clause1SeedUFs :: Set Text
clause1SeedUFs = Set.fromList ["strCode", "llmllStrCat"]

-- | AoC B5 (plan D8b): the builtin that owns each 'clause1SeedUFs' symbol.
-- Clause 1 attributes a mark that only a seed symbol triggered to the
-- owner, as @abstraction:app:<owner>@. Its key set is 'clause1SeedUFs'.
clause1SeedOwner :: Map Text Text
clause1SeedOwner = Map.fromList
  [ ("strCode", "string-code-at"), ("llmllStrCat", "string-concat") ]

-- | Rev 2b item 2.5: the interpreted symbols that are frozen. Each is
-- realizable (C4). Nothing else is frozen except the owner's parameters.
coneFrozenHeads :: Set Text
coneFrozenHeads = Set.fromList
  ["bytesLen", "strLen", "listLen", "Map_select", "Map_store", "Map_default"]

-- | The conjuncts of a predicate, nested conjunctions spliced, @true@ dropped.
atomsOf :: FQPred -> [FQPred]
atomsOf p = filter (/= FQTrue) (go p)
  where go (FQAnd qs) = concatMap go qs
        go q          = [q]

-- | Classify one constraint. 'Nothing' when the emitter wrote no record for
-- it: the caller then keeps the whole-environment mark (fail-closed).
--
-- The third argument names the seed binders (raw binder names, as in the
-- environment).
coneInput :: Map FQBindId FQBind -> Maybe ConeRec -> Set Text -> FQConstraint -> Maybe ConeInput
coneInput _ Nothing _ _ = Nothing
coneInput bindById (Just rec) seedNames c = Just ConeInput
  { ciSeeds  = Set.map symOf seedNames `Set.union` clause1SeedUFs
  , ciFrozen = crParams rec `Set.union` coneFrozenHeads `Set.union` Set.map lenSym litDefined
  , ciGoal   = Set.unions (map syms rhsAtoms)
  , ciFacts  = map syms ([ a | a <- lhsFacts, a `notElem` lenEqAtoms, a `notElem` litEqAtoms ] ++ envFacts)
  , ciPath   = map syms (lhsPath ++ envPath)
  , ciKVar   = any hasKVar (lhsAtoms ++ rhsAtoms ++ concatMap snd envAtoms)
  , ciLenEqs = [ (lenSym (symOf x), syms rhs) | (x, rhs) <- lenDefs ]
               ++ [ (lenSym y, Set.singleton (lenSym x)) | (y, x) <- aliases ]
               ++ [ (lenSym (symOf n), Set.empty) | (n, _) <- litDefs ]
  }
  where
    -- AoC B5 part (i): the result equation, by position.
    resultAtom = [ FQBinPred FQEq (FQVar "result") e | Just e <- [crResultDef rec] ]
    -- AoC B5 part (ii): the alias candidates, each (defined binder, right-side
    -- variable), emitted forms. Sources: the result equation (when it is a
    -- fact here) and each counted let binder whose own refinement is
    -- @w = x@ with @w@ its bound variable.
    aliasCands =
      [ (symOf "result", symOf x)
      | a@(FQBinPred FQEq _ (FQVar x)) <- resultAtom, a `elem` lhsFacts ]
      ++ [ (symOf (bindName b), symOf x)
         | b <- envBinds, letFact b
         , FQReft w _ (FQBinPred FQEq (FQVar w') (FQVar x)) <- [bindReft b]
         , w' == w, x /= w ]
    -- The qualifying aliases: right side a counted length-defined result, or
    -- (chains) another qualifying alias. Least fixpoint; only adds.
    lenKeys = Set.fromList [ symOf x | (x, _) <- lenDefs ]
    aliases = goA lenKeys []
      where
        goA ok acc =
          let new = [ (y, x) | (y, x) <- aliasCands, x `Set.member` ok
                             , y /= x, (y, x) `notElem` acc ]
          in if null new then acc
             else goA (ok `Set.union` Set.fromList (map fst new)) (acc ++ new)
    -- ABSTRACTION-LEN-EXACT-1: the length equations that count here (by
    -- position: a call-post fact of this constraint's lhs), and the symbol
    -- reading that turns their lengths into @L_x@.
    bareDefs = [ (x, rhs)
               | (x, a@(FQBinPred FQEq (FQApp h [FQVar x']) rhs)) <- Map.toList (crLenDefs rec)
               , x' == x, h `Set.member` lengthHeads
               , a `elem` crFacts rec, a `elem` lhsFacts ]
    -- AoC B5 (plan D7a): list-tail's Success lemma is guarded by the match
    -- tag. Its conjunct listLen(t) = rhs defines L#t. Counted by position,
    -- as a bare lemma is: the whole guarded part is a recorded call-post fact
    -- of this constraint's lhs.
    guardedDefs = [ (t, rhs)
                  | (t, a@(FQOr [FQNot (FQVar _), FQAnd cs])) <- Map.toList (crLenDefs rec)
                  , FQBinPred FQEq (FQApp h [FQVar t']) rhs <- cs
                  , t' == t, h `Set.member` lengthHeads
                  , a `elem` crFacts rec, a `elem` lhsFacts ]
    lenDefs    = bareDefs ++ guardedDefs
    -- The guarded part is not a length-equation atom: it stays a recorded
    -- fact, which now names {g, L#t}.
    lenEqAtoms = [ a | (x, a) <- Map.toList (crLenDefs rec), x `elem` map fst bareDefs ]
    defined = Set.fromList [ symOf x | (x, _) <- lenDefs ] `Set.union` Set.fromList (map fst aliases)
    -- AoC B5 step 6 (operator amendment 8, b5-strlit-cone-consult.md F2): a
    -- string literal whose exact length fact strLen(strlit_k) = n was
    -- injected into THIS constraint's lhs (crInjected, by position) has a
    -- length symbol L#strlit_k with no right-side symbol. Its content
    -- strlit_k is not frozen and still joins D by rule (a).
    litDefs = [ (n, a)
              | a@(FQBinPred FQEq (FQApp "strLen" [FQApp n []]) (FQLit _)) <- crInjected rec
              , "strlit_" `T.isPrefixOf` n, a `elem` lhsFacts ]
    litEqAtoms = map snd litDefs
    litDefined = Set.fromList [ symOf n | (n, _) <- litDefs ]
    syms = lenSymbols defined litDefined
    lhsAtoms = atomsOf (reftPred (conLhs c))
    rhsAtoms = atomsOf (reftPred (conRhs c))
    isFact a = (a `elem` crFacts rec || a `elem` crInjected rec || a `elem` resultAtom)
               && not (a `elem` crGuards rec)
    lhsFacts = filter isFact lhsAtoms
    lhsPath  = filter (not . isFact) lhsAtoms
    envBinds = [ b | i <- conEnv c, Just b <- [Map.lookup i bindById] ]
    nameCount = Map.fromListWith (+) [ (bindName b, 1 :: Int) | b <- envBinds ]
    -- Each refinement with its bound variable replaced by the binder name;
    -- `true` and `x = x` carry no atom.
    envAtoms =
      [ (b, [ a | a <- atomsOf (renameVarFQ (reftVar r) (bindName b) (reftPred r))
                , not (trivialSelf (bindName b) a) ])
      | b <- envBinds, let r = bindReft b ]
    letFact b = bindId b `Set.member` crLetBinds rec
                && Map.findWithDefault 0 (bindName b) nameCount == 1
    envFacts = concat [ as | (b, as) <- envAtoms, letFact b ]
    envPath  = concat [ as | (b, as) <- envAtoms, not (letFact b) ]
    trivialSelf n (FQBinPred FQEq (FQVar x) (FQVar y)) = x == n && y == n
    trivialSelf _ _ = False

-- | Rev 2b items 2.6-2.8: the closure and the bit.
coneBit :: ConeInput -> Bool
coneBit ci
  | ciKVar ci = True
  | otherwise = any touches (ciGoal ci : ciPath ci)
  where
    unfrozen s = s `Set.difference` ciFrozen ci
    facts = map unfrozen (ciFacts ci)
    d0 = ciSeeds ci `Set.difference` ciFrozen ci
    -- One monotone step: rule (a) over the facts, rule (b) over the length
    -- equations (only L_x joins). Iterated to the least fixpoint.
    step d =
      let da = foldl (\acc f -> if Set.null (Set.intersection f acc) then acc else Set.union acc f) d facts
      in foldl (\acc (l, r) -> if Set.null (Set.intersection r acc) then acc else Set.insert l acc) da (ciLenEqs ci)
    close d =
      let d' = step d
      in if Set.size d' == Set.size d then d else close d'
    dFinal = close d0
    touches s = not (Set.null (Set.intersection s dFinal))

-- | Does clause 1 mark this constraint? True when there is no record
-- (fail-closed) or when the cone reaches the goal or a path atom.
coneHits :: Map FQBindId FQBind -> Maybe ConeRec -> Set Text -> FQConstraint -> Bool
coneHits bindById mRec seedNames c =
  maybe True coneBit (coneInput bindById mRec seedNames c)

-- | PAYLOAD-FACT-DROP-1: what one call-post atom of a function defines. Each
-- entry: the terms it reads, and the call's own names (its result and the
-- payloads it declares) that get their value from them. An atom that names
-- arguments only has no entry: it is true of them on every run.
type PostFlows = [(FQPred, [([FQPred], Set Text)])]

-- | PAYLOAD-FACT-DROP-1: can a payload binder in the set reach the goal or a
-- path atom of the constraint? The binder's declared type has a refinement that
-- the verifier does not assume, so a counterexample that depends on it may use a
-- value the program never gets.
--
-- This is 'coneBit' for another kind of seed. A clause-1 seed is a value the
-- verifier reflects in part; a payload is an ordinary value with one hypothesis
-- missing. So the question is which values can change when the payload does, and
-- a definition is read in one direction: @y = k + m@ and a post @y >= k + m@ make
-- @y@ depend on @k@ and @m@, and never @m@ on @k@.
--
--   * Up: the value that holds the payload, through the arm link
--     (@tag = k => r = C p@), an alias, a projection and an @if@ of these. The
--     missing refinement is a fact about that value too.
--   * Down: from there, a let binder from its right side, a payload from its
--     value and its refinement's names, a call's own names from its post
--     ('PostFlows'), the constraint's value variable from its equation.
--   * Every environment atom is a fact; only an @lhs@ atom that is no call post,
--     no injected fact and no value equation is a path atom. An injected fact is
--     true of every value and joins nothing.
--   * A link counts only when the path does not exclude its arm. It never joins
--     the tag: a different payload does not change which constructor the value has.
--   * A function head (a selector, a constructor, a measure) is not a symbol: it
--     is the same function in every run. Its arguments are read.
--   * A pair has a symbol for each component, so @second y@ does not read
--     @first y@.
--
-- The constraint is the one the emitter built, before the product pass: its
-- atoms are the ones on record, and a product reads as its factors.
--
-- The mark is not a soundness condition for a proof. Too narrow, a false
-- refutation stays; too wide, a true one becomes "not proved".
payloadConeHits :: Map FQBindId FQBind -> Maybe ConeRec -> PostFlows -> Set Text -> FQConstraint -> Bool
payloadConeHits bindById mRec posts seedNames c =
  any (touches dFinal . reads') (rhsAtoms ++ lhsPath)
  where
    rec      = maybe emptyConeRec id mRec
    lhsAtoms = atomsOf (reftPred (conLhs c))
    rhsAtoms = atomsOf (reftPred (conRhs c))
    isPost a = a `elem` map fst posts || a `elem` crFacts rec
    isFact a = definesValue a || ((isPost a || a `elem` crInjected rec) && a `notElem` crGuards rec)
    definesValue (FQBinPred FQEq (FQVar x) _) =
      x `elem` ["result", "result$has", "result$val", "_bv_payload"]  -- spelling-ok: the value variable of a constraint, not a builtin
    definesValue _ = False
    lhsPath  = filter (not . isFact) lhsAtoms
    -- each environment refinement over the binder's name
    envAtoms = [ (bindName b, atomsOf (renameVarFQ (reftVar r) (bindName b) (reftPred r)))
               | i <- conEnv c, Just b <- [Map.lookup i bindById], let r = bindReft b ]
    -- the definitions @x = rhs@: let binders, and the value variable
    defs = Map.fromList $
      [ (symOf x, rhs) | (x, as) <- envAtoms, FQBinPred FQEq (FQVar y) rhs <- as, y == x, rhs /= FQVar x ]
      ++ [ (symOf x, rhs) | a@(FQBinPred FQEq (FQVar x) rhs) <- lhsAtoms, definesValue a ]
    -- the arm links the path admits: the matched term and the payload names
    linksOf as = [ (t, Set.unions (map valueSymbols ps))
                 | FQOr [l, FQBinPred FQEq t (FQApp _ ps)] <- as, armExcluded l == Just False ]
    links    = concatMap (linksOf . snd) envAtoms
    aliases  = [ (symOf x, y) | (a, _) <- posts, a `elem` lhsAtoms, FQBinPred FQEq (FQVar x) y@(FQVar _) <- [a] ]

    -- up: from the payloads to the values that hold them
    seeds    = Set.map symOf seedNames `Set.difference` crParams rec
    upFinal  = fixpoint upStep seeds
    upStep u = Set.unions $ u : [ holders t | (t, ps) <- links, touches u ps ]
                           ++ [ holders t | (x, t) <- Map.toList defs ++ aliases, x `Set.member` u ]
    holders t = case norm t of
      FQVar x                                   -> live (Set.singleton (symOf x))
      FQApp h [t'] | h `elem` [proj0, proj1]    -> holders t'
      FQIte _ a b                               -> holders a `Set.union` holders b
      _                                         -> Set.empty

    -- down: from there to every value defined from them
    dFinal   = fixpoint downStep (Set.unions [ whole x | x <- Set.toList upFinal ])
    downStep d = Set.unions (d : [ ts | (rs, ts) <- flows, touches d rs ])
    flows    = [ (rs, notGuard ts) | (rs, ts) <- defFlows ++ postFlows ++ concatMap envFlows envAtoms ]
    defFlows = [ (component i, live (Set.singleton (x <> sfx)))
               | (x, rhs) <- Map.toList defs
               , (i, sfx) <- [(rhs, ""), (FQApp proj0 [rhs], c0), (FQApp proj1 [rhs], c1)] ]
    component = reads' . norm
    postFlows = [ (Set.unions (map reads' ts), ownPart a own)
                | (a, es) <- posts, a `elem` lhsAtoms, (ts, own) <- es ]
    -- the parts of a call's own names that its atom reads
    ownPart a own = let here = Set.filter ((`Set.member` own) . base) (reads' a)
                    in if Set.null here then Set.unions (map whole (Set.toList own)) else here
    envFlows (x, as) = concatMap flow as
      where
        payloads = Set.unions (map snd (linksOf as))
        flow (FQBinPred FQEq (FQVar y) _) | y == x = []   -- in 'defs'
        flow (FQOr [l, q]) | Just excluded <- armExcluded l =
          if excluded || isTester q then [] else case q of
            FQBinPred FQEq t (FQApp _ ps) -> [(reads' t, Set.unions (map reads' ps))]
            _                             -> [refines q]
        flow q = [refines q]
        -- a refinement: of the binder itself, or of a payload the binder links
        refines q =
          let rs = reads' q
              own | symOf x `Set.member` Set.map base rs = Set.singleton (symOf x)
                  | otherwise                            = payloads
              ts = Set.filter ((`Set.member` own) . base) rs
          in (rs, if Set.null ts then rs else ts)

    fixpoint f d = let d' = f d in if Set.size d' == Set.size d then d else fixpoint f d'
    touches a b  = not (Set.null (Set.intersection a b))
    live         = Set.filter ((`Set.notMember` crParams rec) . base)
    whole x      = live (Set.fromList [x, x <> c0, x <> c1])

    -- The symbols a predicate reads. A bare name reads both its components.
    reads' p = live (go (norm p))
      where
        go q = case q of
          FQApp h [FQVar x] | h == proj0 -> Set.singleton (symOf x <> c0)
                            | h == proj1 -> Set.singleton (symOf x <> c1)
          FQVar x          -> whole (symOf x)
          FQApp _ as       -> Set.unions (map go as)
          FQNot a          -> go a
          FQAnd as         -> Set.unions (map go as)
          FQOr as          -> Set.unions (map go as)
          FQBinPred _ a b  -> go a `Set.union` go b
          FQBinArith _ a b -> go a `Set.union` go b
          FQKVar _ as      -> Set.unions (map go as)
          FQIte a b e      -> Set.unions (map go [a, b, e])
          FQImplies a b    -> go a `Set.union` go b
          _                -> Set.empty
    proj0 = "pair2_0"
    proj1 = "pair2_1"
    -- a suffix that no emitted name has
    c0 = "#pair2_0"
    c1 = "#pair2_1"
    base x = case [ y | Just y <- [T.stripSuffix c0 x, T.stripSuffix c1 x] ] of { y : _ -> y; [] -> x }

    -- A projection of a pair the environment builds reads as its component.
    norm p = case p of
      FQApp h [a] | h == proj0 || h == proj1 -> case builtPair defs a of
        Just (x, y) -> norm (if h == proj0 then x else y)
        Nothing     -> FQApp h [norm a]
      FQApp f as       -> FQApp f (map norm as)
      FQNot q          -> FQNot (norm q)
      FQAnd ps         -> FQAnd (map norm ps)
      FQOr ps          -> FQOr (map norm ps)
      FQBinPred o a b  -> FQBinPred o (norm a) (norm b)
      FQBinArith o a b -> FQBinArith o (norm a) (norm b)
      FQKVar k as      -> FQKVar k (map norm as)
      FQIte a b q      -> FQIte (norm a) (norm b) (norm q)
      FQImplies a b    -> FQImplies (norm a) (norm b)
      _                -> p
    builtPair ds t = case t of
      FQApp "pair2" [x, y] -> Just (x, y)
      FQVar x | Just r <- Map.lookup (symOf x) ds -> builtPair (Map.delete (symOf x) ds) r
      FQApp h [a] | h == proj0 -> builtPair ds a >>= builtPair ds . fst
                  | h == proj1 -> builtPair ds a >>= builtPair ds . snd
      _                    -> Nothing

    -- An arm guard: @not g || x@ or @g || x@. 'Just True': the path excludes the arm.
    armExcluded (FQNot g) | isArmGuard g = Just (FQNot g `elem` lhsAtoms || otherTag g)
    armExcluded g | isArmGuard g         = Just (g `elem` lhsAtoms)
    armExcluded _                        = Nothing
    isArmGuard (FQBinPred FQEq (FQVar t) (FQLit _)) = isTagName t
    isArmGuard (FQVar v)                            = isTagName v
    isArmGuard _                                    = False
    isTagName v = "$tag" `T.isSuffixOf` v || "_bv__match_success_" `T.isPrefixOf` v
    guardNames  = Set.fromList [ symOf v | Just b <- map (`Map.lookup` bindById) (conEnv c)
                                         , let v = bindName b, isTagName v ]
    notGuard    = Set.filter ((`Set.notMember` guardNames) . base)
    otherTag (FQBinPred FQEq (FQVar t) (FQLit k)) =
      or [ True | FQBinPred FQEq (FQVar t') (FQLit k') <- lhsAtoms, t' == t, k' /= k ]
    otherTag _ = False
    isTester (FQNot p)   = isTester p
    isTester (FQApp h _) = "is$" `T.isPrefixOf` h
    isTester _           = False

-- | The names a predicate reads as values: every variable, no function head.
valueSymbols :: FQPred -> Set Text
valueSymbols p = case p of
  FQApp _ as       -> Set.unions (map valueSymbols as)
  FQNot q          -> valueSymbols q
  FQAnd ps         -> Set.unions (map valueSymbols ps)
  FQOr ps          -> Set.unions (map valueSymbols ps)
  FQBinPred _ a b  -> valueSymbols a `Set.union` valueSymbols b
  FQBinArith _ a b -> valueSymbols a `Set.union` valueSymbols b
  FQKVar _ as      -> Set.unions (map valueSymbols as)
  FQIte a b q      -> Set.unions (map valueSymbols [a, b, q])
  FQImplies a b    -> valueSymbols a `Set.union` valueSymbols b
  _                -> predSymbols p

-- | ABSTRACTION-LEN-EXACT-1: the length symbol of a defined result.
lenSym :: Text -> Text
lenSym x = "L#" <> x

-- | 'predSymbols', except that a length head applied to a defined result
-- reads as its length symbol and does not name the result.
lenSymbols :: Set Text -> Set Text -> FQPred -> Set Text
lenSymbols defined litDefined = go
  where
    go p = case p of
      FQApp h [FQVar x]
        | h `Set.member` lengthHeads, symOf x `Set.member` defined -> Set.singleton (lenSym (symOf x))
      -- AoC B5 (amendment 8): strLen of a literal whose length fact counts here
      FQApp "strLen" [FQApp n []]
        | symOf n `Set.member` litDefined -> Set.singleton (lenSym (symOf n))
      FQApp f as       -> Set.insert (symOf f) (Set.unions (map go as))
      FQNot q          -> go q
      FQAnd ps         -> Set.unions (map go ps)
      FQOr ps          -> Set.unions (map go ps)
      FQBinPred _ a b  -> go a `Set.union` go b
      FQBinArith _ a b -> go a `Set.union` go b
      FQKVar _ as      -> Set.unions (map go as)
      FQIte a b q      -> Set.unions [go a, go b, go q]
      FQImplies a b    -> go a `Set.union` go b
      _                -> predSymbols p

-- | The emitted form of one name.
symOf :: Text -> Text
symOf n = case Set.toList (predSymbols (FQVar n)) of
  [s] -> s
  _   -> n

hasKVar :: FQPred -> Bool
hasKVar p = case p of
  FQKVar _ _       -> True
  FQNot q          -> hasKVar q
  FQAnd ps         -> any hasKVar ps
  FQOr ps          -> any hasKVar ps
  FQBinPred _ a b  -> hasKVar a || hasKVar b
  FQBinArith _ a b -> hasKVar a || hasKVar b
  FQApp _ as       -> any hasKVar as
  FQIte a b q      -> hasKVar a || hasKVar b || hasKVar q
  FQImplies a b    -> hasKVar a || hasKVar b
  _                -> False

-- | Replace a variable. A predicate binds no variable, so this is plain
-- substitution.
renameVarFQ :: Text -> Text -> FQPred -> FQPred
renameVarFQ from to = go
  where
    go p = case p of
      FQVar x | x == from -> FQVar to
      FQNot q          -> FQNot (go q)
      FQAnd ps         -> FQAnd (map go ps)
      FQOr ps          -> FQOr (map go ps)
      FQBinPred o a b  -> FQBinPred o (go a) (go b)
      FQBinArith o a b -> FQBinArith o (go a) (go b)
      FQKVar k as      -> FQKVar k (map go as)
      FQApp f as       -> FQApp f (map go as)
      FQIte a b q      -> FQIte (go a) (go b) (go q)
      FQImplies a b    -> FQImplies (go a) (go b)
      _                -> p
