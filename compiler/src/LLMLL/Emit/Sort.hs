-- |
-- Module      : LLMLL.Emit.Sort
-- Description : The solver sort of a type and of a term.
--
-- EMITTER-STRUCTURE-1. 'typeToSort' and 'typeToSortA' list every constructor of
-- 'Type' by name, so a new type stops the build until it has a sort.
--
-- The catch-alls that stay are not over the sort of a type: they are over
-- 'FQPred' or 'FQSort', or they answer "not a sum" ('admissibleDatatype') and
-- "no part" ('reachesRecursion').
--
-- "LLMLL.FixpointEmit" imports this module and re-exports the names it exported
-- before the move. This module does not import it.
module LLMLL.Emit.Sort
  ( -- * The sort of a type
    typeToSort
  , typeToSortA
  , fieldSort
  , legacyIntSort
    -- * Which sums get a datatype
  , admissibleDatatype
  , reachesRecursion
    -- * The array sorts
  , byteArraySort
  , mapArraySort
  , strMapArraySort
  , isMapArrRetSort
  , markerValSort
  , markerHasSort
    -- * The sort of a term
  , SortEnv
  , leafSort
  , predSortOf
  , strValArrTerm
  , mapSelValSort
  ) where

import Control.Applicative ((<|>))
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import qualified Data.Text as T

import LLMLL.FixpointIR
import LLMLL.Syntax
import LLMLL.TypeAdmissibility (AliasMap, opaqueSealedNames, resolveAliasTy)

-- ---------------------------------------------------------------------------
-- The sort of a type
-- ---------------------------------------------------------------------------

-- | The @int@ that 'typeToSort' gives a type it has no sort for. Most of its uses
-- are wrong guesses, kept as they were: verdict-fixes-2, Bug 1, reads each use.
-- Do not add a use for a new type; give the type its own sort.
legacyIntSort :: FQSort
legacyIntSort = FQInt

-- | The sort of a type, read without the alias map. Every constructor of 'Type'
-- has its own case, so a new one stops the build here.
--
-- The cases equal to 'legacyIntSort' were one silent default. They are guesses,
-- except a sum whose constructors have no payload: it is an int tag (COMP-3c),
-- so @int@ is its right sort. This function does not see which sum it has.
typeToSort :: Type -> FQSort
typeToSort TInt    = FQInt
typeToSort TBool   = FQBool
typeToSort TString = FQStr            -- NIW: opaque carrier for string measures
typeToSort (TList _) = FQList         -- NIW: opaque carrier for list measures
-- JSON-1: without this clause TCustom "Json" takes the 'legacyIntSort' of
-- `TCustom _` below and a Json binder is declared at sort int. Nothing can exploit
-- that today (the type checker rejects int predicates over Json, and JSON-NOEQ
-- rejects equality), but a binder whose declared sort disagrees with its type is
-- a trap for the next arm that reflects a json-* name.
typeToSort (TCustom "Json") = FQJson
-- FLOAT-LIT-1 (D3): float once lowered to FQInt through a default case. The
-- fallback firewall kept that from mattering (no float binder is declared and
-- a used float payload falls back), but the declared sort disagreed with the
-- type, the trap JSON-1 names above.
typeToSort TFloat = FQFloat
typeToSort (TDependent _ base _) = typeToSort base
-- PAIR-RET: a pair lowers to the parametric product sort `(Pair2 s0 s1)`, recursively
-- (nested pairs nest the applied sort — spike-confirmed). This is unconditional so the
-- binder sort always agrees with exprToPred's (sort-blind) selector emission; the
-- discharging *scope* is QF-LIA-scalar components (int/bool/string-measure), enforced
-- per-operator by exprToPred — a non-scalar projection used outside Σ_auto falls back.
typeToSort (TPair a b) = FQDataApp "Pair2" [typeToSort a, typeToSort b]
-- BYTES-UNSIZED-1 (byte-io-proposal P6, D6): both byte types are the byte array.
-- A `bytes[n]` constructor field used to be declared `int` through a default case.
typeToSort (TBytes _) = byteArraySort
typeToSort TBytesU    = byteArraySort
typeToSort TUnit            = legacyIntSort
typeToSort (TMap _ _)       = legacyIntSort
typeToSort (TResult _ _)    = legacyIntSort
typeToSort (TFn _ _)        = legacyIntSort
typeToSort (TPromise _)     = legacyIntSort
typeToSort TDelegationError = legacyIntSort
typeToSort (TVar _)         = legacyIntSort
typeToSort (TCustom _)      = legacyIntSort  -- any name but "Json", above
typeToSort (TSumType _)     = legacyIntSort  -- right for an enum, a guess for a payload sum
typeToSort (TParam _ _)     = legacyIntSort

-- | COMP-4 (a): alias-aware sort. An admissible sum lowers to its native FQData
-- sort so constructor/selector terms type-check; everything else (int-tag enum,
-- refinement alias, base type) falls through to 'typeToSort' unchanged.
typeToSortA :: AliasMap -> Type -> FQSort
typeToSortA am t = case t of
  -- PAIR-RET-2: alias-AWARE pair lowering — a component is mapped through
  -- typeToSortA (not the alias-unaware typeToSort), so an admissible sum component
  -- `(int, Box)` lowers to `(Pair2 int Box)` instead of collapsing Box to int.
  -- (The non-admissible case is firewalled by sigPairUnsafe before emission.)
  TPair a b -> FQDataApp "Pair2" [typeToSortA am a, typeToSortA am b]
  -- COMP-4-RESULT: a constructed Result lowers to the native polymorphic datatype
  -- `(Result a b)` so `(ok e)`/`(err e)` reflect (closing the COMP-4 (a) drift —
  -- ok/err are lowercase builtins the uppercase-ctor guard misses). The non-admissible
  -- payload case is firewalled by resultReturnUnsafe before emission; opaque/received
  -- Results (param scrutinees) stay on the skolem path (disjoint binders).
  TResult a b -> FQDataApp "Result" [typeToSortA am a, typeToSortA am b]
  TCustom n | Just (TSumType ctors) <- Map.lookup n am
            , admissibleDatatype am (TSumType ctors)
            , hasRealPayload ctors -> FQData n
  -- a resolved (anonymous) TSumType return: reverse-lookup its decl name
  TSumType ctors
    | admissibleDatatype am t
    , hasRealPayload ctors
    , (n:_) <- [ nm | (nm, TSumType c) <- Map.toList am, c == ctors ] -> FQData n
  -- PAIR-ALIAS-PARAM-1: an alias (refined or not) whose expansion is a pair
  -- takes the pair's applied sort. It fell to typeToSort's int guess, so a
  -- `-> Pt` result binder was int while its body built a Pair2 term (a solver
  -- crash), and a `Pt` param missed 'pairParamSorts'.
  -- Only these two constructors can resolve to another type ('resolveAliasTy').
  TCustom _        -> pairOrPlain
  TDependent _ _ _ -> pairOrPlain
  -- Every other type has the sort that 'typeToSort' gives.
  TSumType _       -> typeToSort t
  TInt             -> typeToSort t
  TFloat           -> typeToSort t
  TString          -> typeToSort t
  TBool            -> typeToSort t
  TUnit            -> typeToSort t
  TBytes _         -> typeToSort t
  TBytesU          -> typeToSort t
  TList _          -> typeToSort t
  TMap _ _         -> typeToSort t
  TFn _ _          -> typeToSort t
  TPromise _       -> typeToSort t
  TDelegationError -> typeToSort t
  TVar _           -> typeToSort t
  TParam _ _       -> typeToSort t
  where
    pairOrPlain
      | TPair a b <- resolveAliasTy am t = FQDataApp "Pair2" [typeToSortA am a, typeToSortA am b]
      | otherwise                        = typeToSort t
    -- A pure nullary enum (all unit/empty payloads) is int-tag-desugared
    -- (COMP-3c) → keep FQInt; only a sum with a real payload field uses the
    -- native FQData sort. Mirrors typeSorts' fieldsOf (unit is not a field).
    hasRealPayload cs = any realField cs
    realField (_, Just pt) = resolveAliasTy am pt /= TUnit
    realField (_, Nothing) = False

-- | CTOR-FIELD-SORT-1: the declared sort of a constructor field of type @pt@
-- in the sum @owner@. It is the sort a term of that type gets everywhere else
-- ('typeToSortA': a payload sum is its 'FQData', a pair or a 'Result' its
-- applied sort), so building or projecting the constructor type-checks in the
-- solver. The alias-unaware 'typeToSort' declared such a field @int@, and every
-- term that built one crashed liquid-fixpoint.
--
-- Two cases keep today's 'typeToSort':
--
--   * the owner reaches recursion ('reachesRecursion'). A sum recursive through
--     a pair or 'Result' carrier keeps its collapsed field sorts on purpose:
--     ADT-CARRIER-COLLAPSE-1 pins them as unreachable (ModuleSpec ACR-5 to
--     ACR-10), and the precise sort would put a recursive datatype into the
--     @.fq@, which 'admissibleDatatype' forbids;
--   * the sort names a user datatype that this file does not declare (the
--     set passed in: the entry module's sums and the imported sums the entry
--     reaches, 'reachedImportedSums'). Any other imported sum has no @data@
--     declaration in this file's .fq.
--
-- 'typeSorts' and 'buildCtorSums' both call this, so the declaration and the
-- match translator's field map cannot disagree.
fieldSort :: AliasMap -> Set.Set Name -> Type -> Type -> FQSort
fieldSort am declared owner pt
  | reachesRecursion am owner = typeToSort pt
  | all (`Set.member` declared) (dataNames precise) = precise
  | otherwise = typeToSort pt
  where
    precise = typeToSortA am pt
    dataNames s = case s of
      FQData n -> [n]
      FQDataApp n ss | n `elem` ["Pair2", "Result"] -> concatMap dataNames ss
                     | otherwise                    -> n : concatMap dataNames ss
      FQArr a b -> dataNames a ++ dataNames b
      _ -> []

-- ---------------------------------------------------------------------------
-- Which sums get a datatype
-- ---------------------------------------------------------------------------

-- | COMP-4 (a) §5: a sum type is admissible for the native FQData path iff its
-- reachable type-closure is ACYCLIC (transitive-closure acyclicity, Rev 3) — a
-- recursive datatype (Tree = Node Tree Tree) is EXCLUDED so z3's datatype theory
-- stays decidable. Conservative: a payload that is neither a base type nor an
-- acyclically-reachable sum is treated as a non-sum leaf.
admissibleDatatype :: AliasMap -> Type -> Bool
admissibleDatatype am = go Set.empty
  where
    go seen t = case sumOf t of
      Nothing -> True   -- base / non-sum payload: a leaf, fine
      Just (nm, ctors)
        | nm `Set.member` seen -> False                       -- cycle → inadmissible
        | otherwise -> all (go (Set.insert nm seen)) [ pt | (_, Just pt) <- ctors ]
    sumOf t = case t of
      TSumType ctors -> Just ("", ctors)
      TCustom n      -> case Map.lookup n am of
                          Just (TSumType ctors) -> Just (n, ctors)
                          Just other            -> sumOf other
                          Nothing               -> Nothing
      _              -> Nothing

-- | MATCH-DEAD-PAYLOAD: does a type reach a named type that reaches itself,
-- through ANY constructor (pairs, lists, maps, Result and function types
-- included)? 'admissibleDatatype' treats a carrier as a leaf, so a `Tree`
-- recursive only through `list[Tree]` passes it; this check does not. A
-- sealed opaque type (`Json`) has no body and holds no user type, so it is a
-- leaf. Any other unknown named type counts as recursive, which keeps the
-- firewall closed.
reachesRecursion :: AliasMap -> Type -> Bool
reachesRecursion am = go Set.empty
  where
    go path t = case t of
      TCustom n
        | n `elem` opaqueSealedNames -> False
        | n `Set.member` path -> True
        | otherwise -> maybe True (go (Set.insert n path)) (Map.lookup n am)
      TSumType cs       -> any (go path) [ pt | (_, Just pt) <- cs ]
      TList a           -> go path a
      TMap a b          -> go path a || go path b
      TResult a b       -> go path a || go path b
      TPair a b         -> go path a || go path b
      TFn as r          -> any (go path) (r : as)
      TPromise a        -> go path a
      TDependent _ a _  -> go path a
      _                 -> False

-- ---------------------------------------------------------------------------
-- The array sorts
-- ---------------------------------------------------------------------------

-- | The bytes[n] lowering: int-indexed, int-element SMT array (elements are
-- byte values 0–255; the range is a ground fact per read, injectRangeFacts).
byteArraySort :: FQSort
byteArraySort = FQArr FQInt FQInt

-- | The component-array sort of the two-array map encoding (int keys, int-0/1
-- presence / int values). One sort for both components in the v1 class.
mapArraySort :: FQSort
mapArraySort = FQMapArr

-- | A2.2-string (residue lift): the string-map marker/component sort. Mirrors
-- the int-map convention where the whole-map RETURN marker equals the component
-- sort ('mapArraySort' = FQMapArr): a string-valued map return is marked
-- @FQArr FQInt FQStr@ — distinct from FQMapArr (int/bool maps) and from
-- byteArraySort (FQArr FQInt FQInt) — and its $val component carries the same
-- sort. Every marker-dispatch site widens via 'isMapArrRetSort'.
strMapArraySort :: FQSort
strMapArraySort = FQArr FQInt FQStr

-- | A2.2-string (residue lift): is this sort a map-return marker (int/bool map
-- OR string-valued map)? The widened guard for every `== mapArraySort` return-
-- dispatch site; bytes returns (byteArraySort) remain excluded.
isMapArrRetSort :: FQSort -> Bool
isMapArrRetSort s =
     s == mapArraySort            -- int keys, int/bool values (FQMapArr)
  || s == strMapArraySort         -- int keys, string values
  || s == FQArr FQStr FQInt       -- string keys, int/bool values
  || s == FQArr FQStr FQStr       -- string keys, string values

-- | A2.2-string (residue lift): the $val component sort a map-return marker
-- implies (marker = $val sort, the established convention).
markerValSort :: FQSort -> FQSort
markerValSort s = if isMapArrRetSort s then s else mapArraySort

-- | A2.2-string (keys): the $has component sort a map-return marker implies —
-- int-0/1 presence over the marker's KEY sort.
markerHasSort :: FQSort -> FQSort
markerHasSort (FQArr FQStr _) = FQArr FQStr FQInt
markerHasSort _               = mapArraySort

-- ---------------------------------------------------------------------------
-- The sort of a term
-- ---------------------------------------------------------------------------

-- | Sort environment: maps variable names to their FQ sorts.
-- Used by bodyToPredM to reject non-int vars in the QF-LIA fragment.
type SortEnv = Map Name FQSort

-- 'leafSort' and 'predSortOf' disagree on purpose, and each has its callers.
-- 'predSortOf' reads no environment and says 'FQInt' for every variable and
-- application; 'leafSort' reads the environment and says 'Nothing' when it cannot
-- decide. (predSortOf / leafSort): a string variable is FQInt / Just FQStr;
-- @pair2_1 p@ with a bool part is FQInt / Just FQBool; a product fact
-- ('FQImplies') is FQBool / Nothing; a map array variable is FQInt / Nothing.

-- | LET-CALL-CONT-1: the sort of a let-RHS leaf result, for the leaf-graft
-- binder. The sort env must already hold everything the path above the leaf
-- declares. 'Nothing' when undecided (the caller falls back) — never a guess,
-- since a wrong sort is a solver crash. A map-return marker sort is
-- undecided here: its $has/$val components are only seeded on the alias path.
leafSort :: SortEnv -> FQPred -> Maybe FQSort
leafSort se p = case p of
  FQTrue            -> Just FQBool
  FQFalse           -> Just FQBool
  FQNot _           -> Just FQBool
  FQAnd _           -> Just FQBool
  FQOr _            -> Just FQBool
  FQBinPred _ _ _   -> Just FQBool
  FQLit _           -> Just FQInt
  FQBinArith _ _ _  -> Just FQInt
  FQVar x           -> case Map.lookup x se of
                         Just s | not (isMapArrRetSort s) -> Just s
                         _ -> Nothing
  FQIte _ a b       -> leafSort se a <|> leafSort se b
  FQApp f _ | f `elem` ["bytesLen", "listLen", "strLen"] -> Just FQInt
  FQApp "Map_select" [arr, _] -> Just (mapSelValSort se arr)
  FQApp n [] | "strlit_" `T.isPrefixOf` n -> Just FQStr
  -- PAIR-LET-SORT-1: a selector's sort is its argument's Pair2 component.
  FQApp "pair2_0" [q] | Just (FQDataApp "Pair2" [s0, _]) <- leafSort se q -> Just s0
  FQApp "pair2_1" [q] | Just (FQDataApp "Pair2" [_, s1]) <- leafSort se q -> Just s1
  -- PAIR-LET-LIT-1: a pair literal is sorted at both of its components.
  FQApp "pair2" [a, b] | Just sa <- leafSort se a, Just sb <- leafSort se b -> Just (FQDataApp "Pair2" [sa, sb])
  _                 -> Nothing

-- | Infer the FQSort of a predicate result.
-- In BODY-VC-0, we only support int-typed results.
predSortOf :: FQPred -> FQSort
predSortOf (FQLit _)         = FQInt
predSortOf (FQVar _)         = FQInt  -- in BODY-VC-0, all vars in SortEnv are FQInt
predSortOf (FQBinArith _ _ _) = FQInt
predSortOf (FQBinPred _ _ _) = FQBool  -- comparisons return bool
predSortOf FQTrue            = FQBool
predSortOf FQFalse           = FQBool
predSortOf (FQNot _)         = FQBool
predSortOf (FQAnd _)         = FQBool
predSortOf (FQOr _)          = FQBool
predSortOf (FQKVar _ _)      = FQInt  -- fallback
predSortOf (FQApp _ _)       = FQInt  -- NIW: measures are integer-valued
predSortOf (FQIte _ a _)     = predSortOf a  -- MINMAX-FRAG-1: int-valued branches
predSortOf (FQImplies _ _)   = FQBool  -- MUL-VAR-1: a product fact

-- | A2.2-string: does this value-array term have a Str element sort — a $val
-- binder declared (Map_t int Str), through any Map_store chain? Recovered from
-- the SortEnv, so the body channel needs no AliasMap. A Map_default-rooted array
-- (map-empty) is int-sorted, so a string put onto an empty map is NOT Str-rooted
-- and correctly falls back (Stage-1 defers string map-empty construction).
strValArrTerm :: SortEnv -> FQPred -> Bool
strValArrTerm se (FQVar n) = case Map.lookup n se of
  Just (FQArr _ FQStr) -> True
  _                    -> False
strValArrTerm se (FQApp "Map_store" (a:_)) = strValArrTerm se a
-- A2.2-string (map-empty lift): a Str-DEFAULTED empty root (the type-directed
-- default is self-identifying) — so a get over an empty-rooted string chain
-- sorts its result var Str.
strValArrTerm _  (FQApp "Map_default" [FQApp n []])
  | "strlit_" `T.isPrefixOf` n = True
strValArrTerm _  _ = False

-- | A2.2-string: the element (range) sort a map-get yields from a value array —
-- Str for a (Map_t int Str) $val, else int. Sorts the fresh map-get result
-- binder to match the Map_select (replacing the FQInt hardwire at the map-get
-- CallVC), so a string-valued get is well-sorted end to end.
mapSelValSort :: SortEnv -> FQPred -> FQSort
mapSelValSort se vl = if strValArrTerm se vl then FQStr else FQInt
