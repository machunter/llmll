-- | NAME-RESOLVE-1 A1 (design: docs/design/name-resolve-proposal.md Rev 3,
-- section 3): the name-resolution pass.
--
-- Every name a program applies or uses as a value is looked up once, in this
-- order:
--
--   1. a local binder (a parameter, a @let@ binder in sequence, a @match@
--      pattern variable, a lambda parameter, a @do@ step binder, the binder of
--      a type predicate @(where [b: t] ...)@, a @for-all@ binder, and @result@
--      in a @post@);
--   2. a top-level name of the module (a function of any form, a @haskell.*@
--      interface entry, a constructor, the six built-in constructors, an
--      interface method, a @def-invariant@);
--   3. a builtin of the table ('LLMLL.Builtin.builtinBySpelling');
--   4. otherwise the name stays as it is (a qualified or opened name, or an
--      unknown name that the checker reports).
--
-- A name found at step 3 becomes a builtin node: an application
-- @EApp f as@ becomes @EPrim (PSource b) (PrimSrc FormApp f) as@ and a value
-- use @EVar f@ becomes @EPrim (PSource b) (PrimSrc FormVar f) []@. The source
-- form and spelling are kept, so 'LLMLL.Syntax.legacyProgram' gives back the
-- input exactly (hspec NR-RT-1) and 'LLMLL.PBT.canonicalExpr' prints the same
-- text (NR-RT-2). An 'EPrim' already in the input (the operator form the
-- parsers build) is kept, and its arguments are resolved, so the pass is
-- idempotent (NR-RT-3).
--
-- The claim of section 3: steps 2 and 3 compete only for interface methods,
-- because nothing else at the top level can take a builtin's name. A function
-- or @haskell.*@ entry named like a builtin is refused by
-- 'LLMLL.TypeCheck.checkDuplicateTopLevel' (RESERVED-NAME-1); a constructor
-- named like a builtin is refused by the constructor check of
-- 'LLMLL.TypeCheck.checkStatement' (STypeDef); an interface method named like
-- a builtin is refused by D7 (NAME-RESOLVE-1 step 3); and no user module can
-- live under @wasi.*@ ('LLMLL.Module.isBuiltinImport'), so a qualified
-- builtin name never names a user function. For a program that passes
-- @check@, step 2 therefore never hides a builtin; it is kept for the order's
-- sake and for hand-built trees.
--
-- A type predicate @(where [b: t] e)@ is resolved with its own binder @b@
-- and the names in scope at the place the type is written, the scope the
-- verifier reads it in today (Amendment 5, F3). An alias declaration
-- (@type@) sees the module's top-level names. A parameter or return type of a
-- function sees the function's parameters too: in
-- @(def-shell f [max: int y: (where [v: int] (< v max))] ...)@ the @max@ of
-- the predicate is the parameter, not the builtin (hspec NR-RT-14, pytest
-- test_nr4_where_param_scope.py). The type of a lambda or @for-all@ binder sees
-- every binder of the same list, as a parameter's does (Amendment 6, hspec
-- NR-RT-16). That holds for a VALUE use. An applied head @(f ...)@ in the
-- type of a parameter, or of a lambda or @for-all@ binder, never means a binder
-- of the same list: 'LLMLL.TypeCheck.checkBuiltinBinders' (@params@) reads those
-- types without them, so @(abs s)@ under a parameter named @abs@ passes @check@
-- as the builtin, and it is the builtin here too (Amendment 8, F1; hspec
-- NR-RT-17, pytest test_nr6_where_head_scope.py). A @let@ annotation sees the binders before it, and a type in a
-- hole sees the locals around it. 'resolveExprIn' and 'resolvedViolations'
-- give a predicate the same scope: the given set, the enclosing binders and
-- the predicate's binder.
--
-- Release 1 calls this pass only at FixpointEmit's boundary (plan P3), with
-- 'resolveProgram', 'resolveExprIn' and 'resolveApplied'. FixpointEmit checks
-- the trees it reads with 'assertResolved' (plan P8).
module LLMLL.Resolve
  ( Resolved(..)
  , resolveProgram
  , resolveExprIn
  , resolveApplied
  , resolvedViolations
  , assertResolved
  , topLevelNames
  ) where

import Data.Maybe (fromMaybe)
import qualified Data.Set as Set
import Data.Set (Set)
import Data.Text (Text)
import qualified Data.Text as T
import System.Environment (lookupEnv)
import System.IO.Unsafe (unsafePerformIO)

import LLMLL.Builtin (builtinBySpelling, builtinCtorNames)
import LLMLL.BuildScope (travContract)
import LLMLL.Syntax

-- | A program whose builtin names are resolved ('resolveProgram').
newtype Resolved = Resolved { unResolved :: [Statement] }
  deriving (Show, Eq)

-- | Which names the walk resolves: every name ('ResolveAll'), or only
-- application heads ('ResolveHeads', 'resolveApplied').
data Mode = ResolveAll | ResolveHeads
  deriving (Eq)

-- | The walk's context: the mode, the names in scope for a value use, and the
-- names in scope for an applied head. The two sets differ only inside the type
-- of a binder of a parameter list ('binderTypeCx').
data Ctx = Ctx
  { cxMode  :: Mode
  , cxScope :: Set Name
  , cxHeads :: Set Name
  }

-- | A context with one scope for both uses.
ctxOf :: Mode -> Set Name -> Ctx
ctxOf m scope = Ctx m scope scope

-- | The walk returns the rewritten tree and the names it resolved, in order.
-- The pair is an 'Applicative' over the list monoid.
type W a = ([Name], a)

-- ---------------------------------------------------------------------------
-- Entry points
-- ---------------------------------------------------------------------------

-- | Resolve every expression and type of a program. The top-level names are
-- the program's own ('topLevelNames').
resolveProgram :: [Statement] -> Resolved
resolveProgram ss =
  let top = topLevelNames ss
  in Resolved (map (snd . stmtW (ctxOf ResolveAll top)) ss)

-- | Resolve an expression whose free names in the given set are bound (a
-- parameter list, a sort environment, the module's top-level names).
resolveExprIn :: Set Name -> Expr -> Expr
resolveExprIn scope = snd . exprW (ctxOf ResolveAll scope)

-- | Resolve only application heads (plan P4): an 'EVar' stays as it is, so a
-- value binder named like a builtin in an input whose scope is not known is
-- not read as the builtin. Local binders inside the expression still shadow.
resolveApplied :: Expr -> Expr
resolveApplied = snd . exprW (ctxOf ResolveHeads Set.empty)

-- | Plan P8: the names of the table that an 'EApp' head or an 'EVar' of the
-- expression uses while no enclosing local binder and no name of the given
-- scope binds them. Empty for a resolved expression. Each occurrence is
-- listed once, in walk order.
resolvedViolations :: Set Name -> Expr -> [Name]
resolvedViolations scope = fst . exprW (ctxOf ResolveAll scope)

-- | Plan P8: the expression itself, checked when the environment variable
-- @LLMLL_CHECK_RESOLVED@ is @1@ (hspec and CI set it). A builtin name that an
-- 'EApp' head or an 'EVar' of the expression still uses unbound is an internal
-- error that names the site: a reader of the resolved node would take it for a
-- user name and give up a proof in silence.
assertResolved :: Text -> Set Name -> Expr -> Expr
assertResolved site scope e
  | not checkResolved = e
  | otherwise = case resolvedViolations scope e of
      []      -> e
      (n : _) -> error $ "LLMLL internal (NAME-RESOLVE-1 R2-5): unresolved builtin name '"
                   <> T.unpack n <> "' at " <> T.unpack site

-- | The flag, read once per process.
checkResolved :: Bool
checkResolved = unsafePerformIO ((== Just "1") <$> lookupEnv "LLMLL_CHECK_RESOLVED")
{-# NOINLINE checkResolved #-}

-- | Step 2 of the lookup order: the names a module binds at the top level.
topLevelNames :: [Statement] -> Set Name
topLevelNames ss = Set.fromList $
     [ n | s <- ss, Just n <- [fnName s] ]
  ++ [ n | SImport i <- ss
         , "haskell." `T.isPrefixOf` importPath i
         , (n, _) <- fromMaybe [] (importInterface i) ]
  ++ [ k | STypeDef _ t <- ss, k <- ctorNames t ]
  ++ builtinCtorNames
  ++ [ m | SDefInterface _ fns _ <- ss, (m, _) <- fns ]
  where
    fnName s = case s of
      SDefLogic n _ _ _ _       -> Just n
      SDef n _ _ _ _            -> Just n
      SDefShell n _ _ _ _ _ _   -> Just n
      SDefInvariant n _ _ _ _   -> Just n
      SLetrec n _ _ _ _ _       -> Just n
      _                         -> Nothing
    ctorNames t = case t of
      TSumType cs      -> concat [ k : maybe [] ctorNames mp | (k, mp) <- cs ]
      TDependent _ b _ -> ctorNames b
      _                -> []

-- ---------------------------------------------------------------------------
-- Statements
-- ---------------------------------------------------------------------------

stmtW :: Ctx -> Statement -> W Statement
stmtW cx st = case st of
  SDefLogic n ps r c b ->
    (\ps' r' c' b' -> SDefLogic n ps' r' c' b')
      <$> sigW ps <*> traverse (typeW (inner ps)) r <*> contractW (inner ps) c <*> exprW (inner ps) b
  SDef n ps r c b ->
    (\ps' r' c' b' -> SDef n ps' r' c' b')
      <$> sigW ps <*> traverse (typeW (inner ps)) r <*> contractW (inner ps) c <*> exprW (inner ps) b
  SDefShell n ps r c b ds tps ->
    (\ps' r' c' b' ds' -> SDefShell n ps' r' c' b' ds' tps)
      <$> sigW ps <*> traverse (typeW (inner ps)) r <*> contractW (inner ps) c
      <*> exprW (inner ps) b <*> traverse (exprW (inner ps)) ds
  SDefInvariant n ps r c b ->
    (\ps' r' c' b' -> SDefInvariant n ps' r' c' b')
      <$> sigW ps <*> traverse (typeW (inner ps)) r <*> contractW (inner ps) c <*> exprW (inner ps) b
  SLetrec n ps r c d b ->
    (\ps' r' c' d' b' -> SLetrec n ps' r' c' d' b')
      <$> sigW ps <*> traverse (typeW (inner ps)) r <*> contractW (inner ps) c
      <*> exprW (inner ps) d <*> exprW (inner ps) b
  SDefInterface n fns laws ->
    SDefInterface n <$> paramsW fns <*> traverse (propertyW cx) laws
  STypeDef n t  -> STypeDef n <$> typeW cx t
  SCheck p      -> SCheck <$> propertyW cx p
  SImport i     ->
    (\iface -> SImport i { importInterface = iface })
      <$> traverse paramsW (importInterface i)
  SExpr e       -> SExpr <$> exprW cx e
  m@SDefMain{}  ->
    (\i s d od stt -> m { defMainInit = i, defMainStep = s, defMainDone = d
                        , defMainOnDone = od, defMainStatus = stt })
      <$> traverse (exprW cx) (defMainInit m) <*> exprW cx (defMainStep m)
      <*> traverse (exprW cx) (defMainDone m) <*> traverse (exprW cx) (defMainOnDone m)
      <*> traverse (exprW cx) (defMainStatus m)
  _             -> pure st
  where
    paramsW = traverse (\(x, t) -> (,) x <$> typeW cx t)
    -- A function's parameter and return types see every parameter (F3: the
    -- verifier's scope for an inline predicate on a parameter). An applied head
    -- in a parameter type does not ('binderTypeCx').
    sigW ps = bindersW cx ps
    inner ps = bindAll (map fst ps) cx

-- | A contract: the pre side with the parameters in scope, the post side with
-- @result@ too. Both the scalar clauses and the per-conjunct lists
-- ('BuildScope.travContract'; SRC-CONJ-1 keeps the scalar equal to the fold
-- of the list).
-- Each side is traversed alone, so a name is reported once.
contractW :: Ctx -> Contract -> W Contract
contractW cx c =
  let preOnly  = c { contractPost = Nothing, contractPostClauses = [] }
      postOnly = c { contractPre = Nothing, contractPreClauses = [] }
      (wPre, cPre)   = travContract (exprW cx) preOnly
      (wPost, cPost) = travContract (exprW (bindAll [resultName] cx)) postOnly
  in ( wPre ++ wPost
     , c { contractPre         = contractPre cPre
         , contractPreClauses  = contractPreClauses cPre
         , contractPost        = contractPost cPost
         , contractPostClauses = contractPostClauses cPost } )

-- | The name a @post@ clause binds to the function's return value.
resultName :: Name
resultName = "result" -- spelling-ok: the post binder, not a builtin call

propertyW :: Ctx -> Property -> W Property
propertyW cx p =
  (\bs b -> p { propBindings = bs, propBody = b })
    <$> bindersW cx (propBindings p)
    <*> exprW inner (propBody p)
  where
    inner = bindAll (map fst (propBindings p)) cx

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------

-- | Every expression inside a type. A predicate @(where [b: t] e)@ is resolved
-- with the scope of the place the type is written plus @b@ (see the module
-- header; Amendment 5, F3).
typeW :: Ctx -> Type -> W Type
typeW cx t = case t of
  TList a          -> TList <$> typeW cx a
  TMap k v         -> TMap <$> typeW cx k <*> typeW cx v
  TResult a e      -> TResult <$> typeW cx a <*> typeW cx e
  TPair a b        -> TPair <$> typeW cx a <*> typeW cx b
  TFn as r         -> TFn <$> traverse (typeW cx) as <*> typeW cx r
  TPromise a       -> TPromise <$> typeW cx a
  TDependent v a p ->
    TDependent v <$> typeW cx a
                 <*> exprW (bindAll [v] cx) p
  TSumType cs      -> TSumType <$> traverse (\(k, mp) -> (,) k <$> traverse (typeW cx) mp) cs
  _                -> pure t

-- ---------------------------------------------------------------------------
-- Expressions
-- ---------------------------------------------------------------------------

exprW :: Ctx -> Expr -> W Expr
exprW cx e = case e of
  EVar v
    | cxMode cx == ResolveAll, Just b <- free cxScope v ->
        ([v], EPrim (PSource b) (PrimSrc FormVar v) [])
    | otherwise -> pure e
  EApp f as
    | Just b <- free cxHeads f ->
        let (w, as') = traverse go as
        in (f : w, EPrim (PSource b) (PrimSrc FormApp f) as')
    | otherwise -> EApp f <$> traverse go as
  EPrim p s as   -> EPrim p s <$> traverse go as
  ELit _         -> pure e
  EIf a b c      -> EIf <$> go a <*> go b <*> go c
  EPair a b      -> EPair <$> go a <*> go b
  EAwait a       -> EAwait <$> go a
  EHole h        -> EHole <$> holeW cx h
  ELet bs body   -> letW cx bs body
  EMatch sc arms ->
    EMatch <$> go sc
           <*> traverse (\(p, a) -> (,) p <$> exprW (bindAll (patVars p) cx) a) arms
  ELambda ps body ->
    ELambda <$> bindersW cx ps  -- a sibling binder is a value here (Amendment 6)
            <*> exprW (bindAll (map fst ps) cx) body
  EDo steps      -> EDo <$> doW cx steps
  where
    go = exprW cx
    free scope n | n `Set.member` scope cx = Nothing
                 | otherwise               = builtinBySpelling n

-- | @let@ binds in sequence: a binding's expression and annotation see the
-- binders before it; the body sees them all.
letW :: Ctx -> [(Pattern, Maybe Type, Expr)] -> Expr -> W Expr
letW cx0 bs0 body0 = loop cx0 bs0 []
  where
    loop cx [] acc = ELet (reverse acc) <$> exprW cx body0
    loop cx ((p, mt, x) : rest) acc =
      let (w1, mt') = traverse (typeW cx) mt
          (w2, x')  = exprW cx x
          (w3, r)   = loop (bindAll (patVars p) cx) rest ((p, mt', x') : acc)
      in (w1 ++ w2 ++ w3, r)

-- | A @do@ step's binder is in scope in the steps after it.
doW :: Ctx -> [DoStep] -> W [DoStep]
doW _ [] = pure []
doW cx (st : rest) =
  let (w1, x') = exprW cx (dsExpr st)
      cx'      = maybe cx (\n -> bindAll [n] cx) (dsName st)
      (w2, r)  = doW cx' rest
  in (w1 ++ w2, st { dsExpr = x' } : r)

holeW :: Ctx -> HoleKind -> W HoleKind
holeW cx h = case h of
  HDelegate sp        -> HDelegate <$> delegateW sp
  HDelegateAsync sp   -> HDelegateAsync <$> delegateW sp
  HDelegatePending t  -> HDelegatePending <$> typeW cx t
  HProofRequired w mp -> HProofRequired w <$> traverse (exprW cx) mp
  _                   -> pure h
  where
    delegateW sp =
      (\t f -> sp { delegateReturnType = t, delegateOnFailure = f })
        <$> typeW cx (delegateReturnType sp)
        <*> traverse (exprW cx) (delegateOnFailure sp)

bindAll :: [Name] -> Ctx -> Ctx
bindAll ns cx = cx { cxScope = foldr Set.insert (cxScope cx) ns
                   , cxHeads = foldr Set.insert (cxHeads cx) ns }

-- | The binders of a parameter list (a function's, a lambda's, a @for-all@'s).
bindersW :: Ctx -> [(Name, Type)] -> W [(Name, Type)]
bindersW cx ps = traverse (\(x, t) -> (,) x <$> typeW (binderTypeCx (map fst ps) cx) t) ps

-- | The context of the types in a parameter list: every binder of the list is
-- in scope for a value use (Amendment 5 F3, Amendment 6) and none for an applied
-- head (Amendment 8 F1), the scope 'LLMLL.TypeCheck.checkBuiltinBinders' reads
-- those heads in. A binder inside the predicate is in scope for both.
binderTypeCx :: [Name] -> Ctx -> Ctx
binderTypeCx ns cx = (bindAll ns cx) { cxHeads = cxHeads cx }

patVars :: Pattern -> [Name]
patVars p = case p of
  PVar n            -> [n]
  PConstructor _ ps -> concatMap patVars ps
  _                 -> []
