{-# LANGUAGE OverloadedStrings #-}
-- | HEADLINE-TERM-1 + STRICT-XMOD-1 + PARTIAL-FNS-GRAPH-1: the whole-program
-- call graph with module-qualified node names.
--
-- Why a separate module. 'LLMLL.ProgramGraph' reads sidecar evidence through
-- 'LLMLL.TrustReport', so 'TrustReport' could not import the graph from there.
-- The graph itself needs only the syntax, so it lives here and both modules
-- import it. 'ProgramGraph' re-exports these names for its existing callers.
--
-- Naming. Entry-module functions keep their bare name, matching
-- 'erBodyFaithfulFns' and the entry's trust entries. A function of cached
-- module @a.b@ is @a.b.f@, matching 'buildModuleEntries'.
--
-- Resolution of a name inside a module, in order: a function defined in that
-- module; a qualified @m.f@ naming a cached module that defines @f@; a bare
-- name through each of that module's 'SOpen' statements. The last step keeps
-- EVERY opened module that defines the name: the type checker has no
-- ambiguity rule for opens, and an extra edge can only add a warning, never
-- hide one. Names that resolve to nothing (builtins, let-bound lambdas) add no
-- edge.
--
-- Edges. A call adds an edge ('HoleAnalysis.extractCalls'). So does a
-- function used as a value, as in @(list-fold xs acc g)@, when no binder in
-- scope shadows the name ('extractRefs', PARTIAL-FNS-GRAPH-1). A reference is
-- not a call, so the second kind over-approximates; that only adds a
-- termination disclosure, never removes one.
module LLMLL.CallGraph
  ( qualifiedCallGraph
  , resolveIn
  , extractRefs
  , unprovedEdges
  , unprovedEdgesIn
  , defMainRefs
  , defsOf
  , undischargedCycleMembers
  , callerClosure
  ) where

import Data.Graph (stronglyConnComp, SCC(..))
import Data.List (foldl', nub, sort)
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Maybe (mapMaybe)
import Data.Set (Set)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.Syntax
import LLMLL.HoleAnalysis (extractCallsScoped)

-- | Every function of the program (entry plus cached modules) mapped to the
-- functions it calls or uses as a value, all names qualified as described in
-- the module header.
qualifiedCallGraph :: ModuleCache -> [Statement] -> Map Name [Name]
qualifiedCallGraph cache entryStmts =
  Map.unions (graphFor "" entryStmts
               : [ graphFor (prefixOf p) (meStatements m) | (p, m) <- Map.toList cache ])
  where
    graphFor :: Text -> [Statement] -> Map Name [Name]
    graphFor prefix stmts =
      let resolve = resolveWith cache prefix stmts
      in Map.fromList
           -- FN-SHADOW-1: a call head bound by a parameter or local binder is
           -- not an edge ('extractCallsScoped'), as a shadowed value use is not
           -- ('extractRefs').
           [ (prefix <> f, nub (concatMap resolve (extractCallsScoped ps body ++ extractRefs ps body)))
           | (f, ps, body) <- defsOf stmts ]

-- | DEF-ADMIT-XMOD-1: resolve a name written in the ENTRY module to the graph
-- nodes it may denote, by the rule in the module header. The type checker's
-- 'def' admissibility check uses this, so the check and the graph cannot
-- disagree about which function a name means. Empty for a builtin or a
-- constructor. It does not see local binders: a caller removes those first
-- ('extractRefs' does).
resolveIn :: ModuleCache -> [Statement] -> Name -> [Name]
resolveIn cache = resolveWith cache ""

-- | Build the resolver once per module: the definition tables do not depend
-- on the name, so a caller that resolves many names shares them.
resolveWith :: ModuleCache -> Text -> [Statement] -> Name -> [Name]
resolveWith cache prefix stmts = resolve
  where
    modDefs :: Map Text (Set Name)
    modDefs = Map.fromList
      [ (prefixOf p, Set.fromList [ d | (d, _, _) <- defsOf (meStatements m) ])
      | (p, m) <- Map.toList cache ]
    locals = Set.fromList [ d | (d, _, _) <- defsOf stmts ]
    opens  = [ (prefixOf op, mNames) | SOpen op mNames <- stmts ]
    resolve n
      | Set.member n locals = [prefix <> n]
      | otherwise           = qualified n ++ opened n
    qualified n = case T.breakOnEnd "." n of
      ("", _)     -> []
      (pre, base) -> [ pre <> base
                     | Just ds <- [Map.lookup pre modDefs]
                     , Set.member base ds ]
    opened n =
      [ op <> n
      | (op, mNames) <- opens
      , maybe True (n `elem`) mNames
      , Just ds <- [Map.lookup op modDefs]
      , Set.member n ds ]

-- | The function definitions of a module: name, parameter names, body. The
-- same statement forms 'HoleAnalysis.buildCallGraph' keys.
defsOf :: [Statement] -> [(Name, [Name], Expr)]
defsOf = mapMaybe go
  where
    go (SLetrec n ps _ _ _ b) = Just (n, map fst ps, b)
    go s = (\(n, ps, _, _, b) -> (n, map fst ps, b)) <$> normalizeDefStmt s

-- | FN-PARAM-UF-1 (R5): for each entry function, the callees a BODY-FAITHFUL
-- body VC does not prove a pre for. A body VC proves the pre of each direct
-- call it translates; it proves nothing for a function passed as a value
-- (`extractRefs`) or for a call inside a lambda body, which the VC does not
-- enter. Resolved to graph nodes as 'qualifiedCallGraph' resolves an edge.
--
-- BYTES-TABULATE-1: the generator slot of a bytes-tabulate call is not an
-- unproved edge. The call's T2 obligation proves the generator's pre at every
-- index 0 <= i < n. A generator also passed elsewhere as a value stays
-- unproved through that occurrence; a tabulate inside a lambda body stays
-- unproved through 'lambdaCalls', whose 'extractCallsScoped' yields it.
unprovedEdges :: ModuleCache -> [Statement] -> Map Name [Name]
unprovedEdges cache = unprovedEdgesIn cache ""

-- | AOC-B1 (XMOD-STRICT-CALLPRE-1): 'unprovedEdges' for the module whose
-- statements are given and whose functions carry the name prefix @prefix@
-- (@""@ for the entry, @"a.b."@ for cached module @a.b@). Keys and targets are
-- qualified as 'qualifiedCallGraph' qualifies them.
unprovedEdgesIn :: ModuleCache -> Text -> [Statement] -> Map Name [Name]
unprovedEdgesIn cache prefix stmts =
  let resolve = resolveWith cache prefix stmts
  in Map.fromList
       [ (prefix <> f, nub (concatMap resolve (refsWith True ps body ++ lambdaCalls (Set.fromList ps) body)))
       | (f, ps, body) <- defsOf stmts ]
  where
    -- call heads inside a lambda body, scope-aware
    lambdaCalls bound e = case e of
      ELambda ps b   -> extractCallsScoped (Set.toList (Set.union bound (Set.fromList (map fst ps)))) b
      EApp _ as      -> concatMap (lambdaCalls bound) as
      EPrim _ _ as       -> concatMap (lambdaCalls bound) as
      EIf a b c      -> concatMap (lambdaCalls bound) [a, b, c]
      EPair a b      -> lambdaCalls bound a ++ lambdaCalls bound b
      EAwait a       -> lambdaCalls bound a
      EMatch s arms  -> lambdaCalls bound s ++ concat [ lambdaCalls (Set.union bound (pv p)) b | (p, b) <- arms ]
      ELet bs body   ->
        let step (acc, bd) (p, _, r) = (acc ++ lambdaCalls bd r, Set.union bd (pv p))
            (inB, bd') = foldl' step ([], bound) bs
        in inB ++ lambdaCalls bd' body
      EDo steps      -> fst (foldl' (\(acc, bd) (DoStep mn x _) -> (acc ++ lambdaCalls bd x, maybe bd (`Set.insert` bd) mn)) ([], bound) steps)
      _              -> []
    pv p = case p of
      PVar n            -> Set.singleton n
      PConstructor _ ps -> Set.unions (map pv ps)
      _                 -> Set.empty

prefixOf :: ModulePath -> Text
prefixOf p = T.intercalate "." p <> "."

-- | AOC-B1 (MAIN-CALLPRE-1): the functions the entry's @def-main@ calls or
-- names as a value in @:init@, @:step@, @:done?@, @:on-done@ and @:status@,
-- resolved as an entry-module edge is. Nothing checks a callee pre at these
-- sites: the harness applies them to run-time state. Kept out of
-- 'qualifiedCallGraph' and 'defsOf' so the termination closure does not see
-- @def-main@. Order: statement order, then slot order; may repeat a name.
defMainRefs :: ModuleCache -> [Statement] -> [Name]
defMainRefs cache stmts =
  concatMap resolve
    [ n
    | SDefMain { defMainInit = i, defMainStep = st, defMainDone = d
               , defMainOnDone = od, defMainStatus = ss } <- stmts
    , e <- maybe [] pure i ++ [st] ++ maybe [] pure d ++ maybe [] pure od ++ maybe [] pure ss
    , n <- extractCallsScoped [] e ++ extractRefs [] e ]
  where
    resolve = resolveWith cache "" stmts

-- | PARTIAL-FNS-GRAPH-1: the names a body uses as VALUES (an 'EVar' that no
-- parameter, @let@, lambda, @match@ or @do@ binder in scope shadows). The
-- caller resolves them, so a local variable that is not a function adds no
-- edge. A @let@ binding sees only the binders before it; a @do@ step sees the
-- names bound by the steps before it.
extractRefs :: [Name] -> Expr -> [Name]
extractRefs = refsWith False

-- | 'extractRefs', optionally without the generator slot of each
-- bytes-tabulate call ('unprovedEdges', BYTES-TABULATE-1).
refsWith :: Bool -> [Name] -> Expr -> [Name]
refsWith skipTabGen params = go (Set.fromList params)
  where
    go bound expr = case expr of
      EVar n
        | Set.member n bound -> []
        | otherwise          -> [n]
      ELit _          -> []
      EHole _         -> []
      EApp "bytes-tabulate" (n : EVar _ : rest)
        | skipTabGen  -> concatMap (go bound) (n : rest)
      EApp _ args     -> concatMap (go bound) args
      EPrim _ _ args      -> concatMap (go bound) args
      EIf c t e       -> go bound c ++ go bound t ++ go bound e
      EPair a b       -> go bound a ++ go bound b
      EAwait e        -> go bound e
      ELambda ps body -> go (Set.union bound (Set.fromList (map fst ps))) body
      EMatch s arms   -> go bound s
                         ++ concat [ go (Set.union bound (patVars p)) b | (p, b) <- arms ]
      ELet binds body ->
        let step (acc, b) (p, _, e) = (acc ++ go b e, Set.union b (patVars p))
            (inBinds, bound') = foldl' step ([], bound) binds
        in inBinds ++ go bound' body
      EDo steps ->
        let step (acc, b) (DoStep mn e _) = (acc ++ go b e, maybe b (`Set.insert` b) mn)
        in fst (foldl' step ([], bound) steps)

    patVars :: Pattern -> Set Name
    patVars (PVar n)            = Set.singleton n
    patVars (PConstructor _ ps) = Set.unions (map patVars ps)
    patVars _                   = Set.empty

-- | Members of a cyclic strongly connected component (a self-call counts),
-- minus the descent-discharged set. These are the functions whose proof holds
-- only if they terminate.
undischargedCycleMembers :: Map Name [Name] -> Set Name -> Set Name
undischargedCycleMembers g discharged =
  Set.fromList
    [ n
    | CyclicSCC ns <- stronglyConnComp [ (n, n, ds) | (n, ds) <- Map.toList g ]
    , n <- ns
    , Set.notMember n discharged ]

-- | Reflexive caller closure of a target set. Each function that reaches a
-- target maps to the nearest one it reaches (a target maps to itself). The
-- walk starts from the targets in ascending order, so the result is
-- deterministic.
callerClosure :: Map Name [Name] -> Set Name -> Map Name Name
callerClosure g targets = go (Map.fromList [ (t, t) | t <- Set.toAscList targets ])
                             (Set.toAscList targets)
  where
    callers :: Map Name [Name]
    callers = Map.map sort $ Map.fromListWith (++)
      [ (callee, [caller]) | (caller, callees) <- Map.toList g, callee <- callees ]
    go acc []       = acc
    go acc frontier =
      let step (a, next) n =
            let via = a Map.! n
                new = [ c | c <- Map.findWithDefault [] n callers, Map.notMember c a ]
            in (foldl' (\m c -> Map.insert c via m) a new, next ++ new)
          (acc', next') = foldl' step (acc, []) frontier
      in go acc' (nub next')
