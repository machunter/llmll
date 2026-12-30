-- |
-- Module      : LLMLL.FixpointIR
-- Description : Intermediate representation for liquid-fixpoint .fq constraint files.
--
-- D4: Decoupled verification backend.
-- Rather than integrating LiquidHaskell as a GHC plugin (fragile, version-locked),
-- we emit .fq constraints directly from the LLMLL typed AST and run liquid-fixpoint
-- as a standalone binary.
--
-- Coverage: QF linear integer arithmetic only.
-- Non-linear sites are flagged as HProofRequired and skipped (D3).

module LLMLL.FixpointIR
  ( -- * Sorts
    FQSort(..)
    -- * Predicates
  , FQPred(..)
  , FQBinOp(..)
    -- * Refinement type
  , FQReft(..)
    -- * Binders (environment entries)
  , FQBind(..)
  , FQBindId
    -- * Constraints
  , FQConstraint(..)
  , FQConstraintId
    -- * Uninterpreted-function constants (NIW)
  , FQConstant(..)
    -- * Qualifiers
  , FQQualifier(..)
    -- * Data declarations (ADT sorts)
  , FQDataDecl(..)
    -- * Top-level .fq file
  , FQFile(..)
  , emptyFQFile
    -- * Emission to text
  , emitFQFile
  , qualifiersToBraces    -- FIXPOINT-UPGRADE-1
    -- * Predicate emission
  , emitPred
  , emitDisclosure        -- FQ-ARITH-FLAT-1: trust-report predicate text
  , emitSort              -- JSON-1: sort-rendering test
  , emitPredParens
    -- * STRLIT literal interning (shared by FixpointEmit + GuardClassifier)
  , strlitConst
  , strlitLen
    -- * Constructor symbols (shared by FixpointEmit; FQ-CTOR-COLLIDE-1)
  , fqCtorSym
    -- * Emission-boundary scope check (FQ-FREEVAR-GUARD-1)
  , predSymbols
  , fqFreeSymbols
    -- * MUL-VAR-1
  , mulSymbolPrefix
  , emitterSymbolPrefixes
    -- * Emission-boundary name check (FQ-NAME-COLLIDE-1)
  , predRawSymbols
  , fqNameCollisions
    -- * Names the solver owns (FQ-RESERVED-NAME-1)
  , sanitizeFQId
  , fqReservedWords
  , fqTheoryNames
  , isFQTheoryName
  , fqDropTheoryOrphans
    -- * Constructor-symbol collision check (FQ-CTOR-SYM-COLLIDE-1)
  , CtorSymRole(..)
  , CtorSymSource(..)
  , fqCtorSymCollisions
  , DataTouch(..)
  , dataTouch
  , sortTouchesData
  , predTouchedTypes
  , reftTouchedTypes
  , constraintTouchedTypes
  , fqDropData
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Char (isAlphaNum, isDigit, isUpper, ord)
import Numeric (showHex)

-- | STRLIT (Stage 1): the interned nullary Str-constant NAME of a string literal.
-- Each code point is fixed-width 6-hex (@ord c@ ≤ U+10FFFF fits in 6 hex digits),
-- so 'strlitConst' is INJECTIVE and its output lives entirely in the sanitize-
-- stable alphabet @[0-9a-f_]@ — 'sanitizeFQId' (non-injective) is the identity on
-- it, so two distinct literals never collide post-sanitize. A collision would
-- identify distinct literals → a FALSE VERIFY; hence NEVER a hash. The empty
-- string interns to bare @strlit_@. Lives here (not FixpointEmit) so the guard
-- channel (GuardClassifier) can intern literals without an import cycle.
strlitConst :: Text -> Text
strlitConst s = "strlit_" <> T.concat [ pad6 (ord c) | c <- T.unpack s ]
  where pad6 n = T.justifyRight 6 '0' (T.pack (showHex n ""))

-- | STRLIT (Stage 2): the CODE-POINT length encoded in a 'strlitConst' name — the
-- inverse of its fixed-width 6-hex-per-code-point encoding. Equals @T.length s@ =
-- the runtime @string_length@ (code points; an astral char = 1), so length facts
-- agree with the program under evaluation. @strlit_@ (the empty literal) recovers 0.
strlitLen :: Text -> Integer
strlitLen n = fromIntegral ((T.length n - T.length "strlit_") `div` 6)

-- ---------------------------------------------------------------------------
-- Sorts
-- ---------------------------------------------------------------------------

-- | Supported liquid-fixpoint base sorts (linear arithmetic fragment).
-- NIW (v0.12): FQStr/FQList are opaque carrier sorts for the measure class
-- (REF-META-3 §4.2) — values are uninterpreted; only their integer images
-- under strLen/listLen participate in constraints.
data FQSort
  = FQInt            -- ^ int
  | FQBool           -- ^ bool
  | FQUnit           -- ^ unit (for functions returning ())
  | FQStr            -- ^ opaque string carrier (built-in Str sort)
  | FQList           -- ^ opaque list carrier (uninterpreted Lst sort)
  -- JSON-1: the sealed JSON carrier. Same shape as FQList and for the same
  -- reason: no json-* builtin is reflected, so nothing ever constructs a term
  -- at this sort. It exists so a Json binder is declared at an OPAQUE sort
  -- rather than taking the int that typeToSort gives a type it has no sort
  -- for ('LLMLL.Emit.Sort.legacyIntSort'), which declared it as an integer.
  | FQJson           -- ^ opaque JSON carrier (uninterpreted Jsn sort)
  -- FLOAT-LIT-1 (D3): the float carrier, on the JSON-1 pattern. float is
  -- outside Sigma_auto (LLMLL.md §5.3.3) and nothing reflects a float term:
  -- 'buildSortEnv' declares no float binder and a used float payload falls
  -- back (match-payload-sort). The sort exists so a float payload field or
  -- binder is declared at an OPAQUE sort, not at int as typeToSort
  -- once declared it. Probe: a .fq with a Flt field and binder is accepted bare.
  | FQFloat          -- ^ opaque float carrier (uninterpreted Flt sort)
  | FQData Text      -- ^ named ADT sort, e.g. Color
  | FQDataApp Text [FQSort]  -- ^ PAIR-RET: applied (parametric) datatype sort, e.g. (Pair2 int int)
  | FQTyVar Int      -- ^ PAIR-RET: polymorphic field tyvar @(n) inside a parametric data decl
  | FQArr FQSort FQSort      -- ^ LEVER-A1: SMT array sort (index, element), rendered to
                             --   liquid-fixpoint's native map theory sort @(Map_t k v)@
                             --   with interpreted @Map_select@/@Map_store@/@Map_default@
                             --   (probe-proven on the pinned solver stack; see
                             --   docs/design/data-scope-lever-a-feasibility.md §2)
  | FQMapArr                 -- ^ LEVER-A2.1: the map-component array sort. Renders
                             --   IDENTICALLY to @FQArr FQInt FQInt@ (both are
                             --   @(Map_t int int)@ in .fq), but is a DISTINCT
                             --   Haskell value so the emitter can tell a map
                             --   return/component apart from a @bytes[n]@ return
                             --   (which share the concrete array sort). Byte-inert:
                             --   no .fq text changes.
  deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Predicates
-- ---------------------------------------------------------------------------

data FQBinOp
  = FQGe   -- ^ >=
  | FQGt   -- ^ >
  | FQLe   -- ^ <=
  | FQLt   -- ^ <
  | FQEq   -- ^ =
  | FQNeq  -- ^ /=
  | FQAdd  -- ^ +
  | FQSub  -- ^ -
  -- SIGMA-CONST-ARITH-1: `/` and `mod` are only ever built with a numeral
  -- divisor > 0. On the `int` sort fixpoint's `/` and `mod` are SMT-LIB `div`
  -- and `mod`, which equal Haskell `div` and `mod` for a positive divisor.
  -- MUL-VAR-1: `*` of two non-constant terms is built by the translators, and
  -- never reaches the solver: the product pass ('LLMLL.FixpointEmit') rewrites
  -- each constraint that holds one into its normal form, with each monomial
  -- printed as one free symbol @mul##k@.
  | FQMul  -- ^ *
  | FQDiv  -- ^ / (integer division by a numeral > 0)
  | FQMod  -- ^ mod (by a numeral > 0)
  deriving (Show, Eq)

data FQPred
  = FQTrue
  | FQFalse
  | FQVar Text                        -- ^ variable reference, e.g. "v", "n"
  | FQLit Integer                     -- ^ integer literal
  | FQBinPred FQBinOp FQPred FQPred  -- ^ comparison: p1 >= p2
  | FQBinArith FQBinOp FQPred FQPred -- ^ arithmetic: p1 + p2
  | FQAnd [FQPred]
  | FQOr  [FQPred]
  | FQNot FQPred
  | FQKVar Text [FQPred]              -- ^ $k0(v) — wf constraint variable
  | FQApp Text [FQPred]               -- ^ NIW: uninterpreted function application, e.g. (strLen s)
  | FQIte FQPred FQPred FQPred        -- ^ MINMAX-FRAG-1: int-valued (if c then a else b); a bool join is `FQAnd` of two `FQOr`, never `FQIte` or `FQImplies` (AoC B4 R2)
  | FQImplies FQPred FQPred           -- ^ MUL-VAR-1: p => q. Built only for a product fact
  deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Refinement type
-- ---------------------------------------------------------------------------

-- | A liquid-fixpoint refinement type: { v : sort | pred }
data FQReft = FQReft
  { reftVar  :: Text    -- ^ refinement variable name (usually "v")
  , reftSort :: FQSort
  , reftPred :: FQPred
  } deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Binders
-- ---------------------------------------------------------------------------

type FQBindId = Int

-- | Environment binder: bind N name : { v : sort | pred }
data FQBind = FQBind
  { bindId   :: FQBindId
  , bindName :: Text
  , bindReft :: FQReft
  } deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Constraints
-- ---------------------------------------------------------------------------

type FQConstraintId = Int

-- | A subtyping constraint: env ⊢ lhs <: rhs
data FQConstraint = FQConstraint
  { conId  :: FQConstraintId
  , conEnv :: [FQBindId]     -- ^ binder IDs in scope
  , conLhs :: FQReft
  , conRhs :: FQReft
  , conTag :: [Text]         -- ^ diagnostic metadata (function name, clause)
  } deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Qualifiers
-- ---------------------------------------------------------------------------

-- | A qualifier template: qualif Name(params): body
data FQQualifier = FQQualifier
  { qualName   :: Text
  , qualParams :: [(Text, FQSort)]  -- ^ (param name, sort)
  , qualBody   :: FQPred
  } deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Data type declarations (ADT sorts)
-- ---------------------------------------------------------------------------

-- | data Name arity = [ Ctor arity | ... ]
data FQDataDecl = FQDataDecl
  { ddName  :: Text
  , ddArity :: Int
  , ddCtors :: [(Text, [FQSort])]  -- ^ (ctor name, field sorts) — COMP-4 (a): real arities
  } deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Top-level .fq file
-- ---------------------------------------------------------------------------

-- | NIW: an uninterpreted-function constant declaration.
-- Rendered as: constant name : (func(0 , [argSort; retSort]))
data FQConstant = FQConstant
  { fqcName :: Text
  , fqcArgs :: [FQSort]
  , fqcRet  :: FQSort
  } deriving (Show, Eq)

data FQFile = FQFile
  { fqConstants   :: [FQConstant]
  , fqDataDecls   :: [FQDataDecl]
  , fqQualifiers  :: [FQQualifier]
  , fqBinds       :: [FQBind]
  , fqConstraints :: [FQConstraint]
  } deriving (Show, Eq)

emptyFQFile :: FQFile
emptyFQFile = FQFile [] [] [] [] []

-- ---------------------------------------------------------------------------
-- Emission to .fq text
-- ---------------------------------------------------------------------------

emitFQFile :: FQFile -> Text
emitFQFile f = T.unlines $
    map emitConstant  (fqConstants f)
 ++ map emitDataDecl  (fqDataDecls f)
 ++ map emitQualifier (fqQualifiers f)
 ++ map emitBind      (fqBinds f)
 ++ map emitConstraint (fqConstraints f)

emitSort :: FQSort -> Text
emitSort FQInt      = "int"
emitSort FQBool     = "bool"
emitSort FQUnit     = "unit"
emitSort FQStr      = "Str"   -- liquid-fixpoint built-in string sort (opaque under path (a))
emitSort FQList     = "Lst"   -- uninterpreted carrier sort (probe-verified accepted bare)
emitSort FQFloat    = "Flt"   -- FLOAT-LIT-1: uninterpreted carrier, probe-verified accepted bare
emitSort FQJson     = "Jsn"   -- JSON-1: uninterpreted carrier, same bare-acceptance path as Lst
emitSort (FQData n) = n
-- PAIR-RET: an applied parametric sort prints as `(TyCon arg ...)`; a field tyvar
-- prints as liquid-fixpoint's `@(n)` De-Bruijn sort variable. Both spike-confirmed
-- accepted by the pinned fixpoint (polymorphic `data Pair2 2`, applied `(Pair2 int int)`).
emitSort (FQDataApp n args) = "(" <> n <> " " <> T.unwords (map emitSort args) <> ")"
emitSort (FQTyVar i)        = "@(" <> T.pack (show i) <> ")"
-- LEVER-A1: the array sort prints as fixpoint's native map-theory sort. Only
-- int/Str element instantiations are emittable on the pinned solver — its SMT
-- bridge declares the map ops monomorphically (bool elements crash; the map
-- presence encoding is int-0/1 for exactly this reason, proposal §5 Rev 1.1).
emitSort (FQArr k v)        = "(Map_t " <> emitSort k <> " " <> emitSort v <> ")"
emitSort FQMapArr           = "(Map_t int int)"  -- identical text, distinct value

-- | NIW: constant strLen : (func(0 , [Str; int]))
emitConstant :: FQConstant -> Text
emitConstant c =
  "constant " <> sanitizeFQId (fqcName c) <> " : (func(0 , ["
  <> T.intercalate "; " (map emitSort (fqcArgs c ++ [fqcRet c]))
  <> "]))"

-- | F-NIW-3: map an LLMLL identifier to a liquid-fixpoint-legal one. The LLMLL
-- lexer admits '-', '.', '?' in names (Lexer.hs:314-315), but liquid-fixpoint's
-- identifier lexer accepts only [A-Za-z0-9_] — a hyphenated function/param/var
-- name otherwise crashes the solver at parse ("unexpected '-'"). Any non-legal
-- char maps to '_'. Identity on already-legal names (the whole existing corpus
-- plus internal _bv_/call_ names), so .fq output is byte-identical except where a
-- name would otherwise be rejected. Applied at this single emission chokepoint so
-- binders and references mangle identically and still resolve.
--
-- FQ-NAME-COLLIDE-1: the map is NOT injective. @a-b@, @a?b@, @a.b@ and @a_b@ all
-- print as @a_b@, and the solver then reads two program values as one. The
-- encoding is kept, so a file with no clash prints unchanged; 'fqNameCollisions'
-- finds each constraint where two names meet in one symbol, and the emitter
-- withdraws the owning function's VC.
--
-- MUL-VAR-1: a name with the reserved prefix @mul##@ passes unchanged. It is
-- the emitter's monomial symbol, and mapping it would give @mul__k@, a name
-- that a source program can spell. A source name cannot hold @#@ (Lexer
-- 'pWord'), so no program name reaches this branch. DIV-VAR-1: the division
-- symbols @div##k@ and @mod##k@ pass the same way.
--
-- FQ-RESERVED-NAME-1: a name that prints as a word of 'fqReservedWords' gets the
-- prefix @kw##@, because the solver's parser stops on the bare word. The words
-- are compared after the character map, so @automatic-instances@ still prints as
-- @automatic_instances@, which is no keyword. A name that holds the prefix
-- already (@kw##data@, or the selector @kw##data_0@ of a constructor @data@)
-- keeps it, so the function is idempotent. No @.llmll@ name holds @#@; a
-- JSON-AST name can, and two raw names with one image are a collision (R1).
sanitizeFQId :: Text -> Text
sanitizeFQId t
  | any (`T.isPrefixOf` t) emitterSymbolPrefixes = t
  | Just w <- T.stripPrefix keywordEscapePrefix t = keywordEscapePrefix <> legalFQChars w
  | s `Set.member` fqReservedWords = keywordEscapePrefix <> s
  | otherwise = s
  where s = legalFQChars t

-- | The character map alone, with no keyword escape. A datatype NAME prints
-- through it: the solver reads that name with a parser that has no reserved
-- words, and it must start with an uppercase letter.
legalFQChars :: Text -> Text
legalFQChars = T.map (\c -> if isAlphaNum c || c == '_' then c else '_')

-- | FQ-RESERVED-NAME-1: the prefix of an escaped keyword. It is NOT one of
-- 'emitterSymbolPrefixes', which 'LLMLL.ProofArtifact' reads as "this file has
-- product symbols".
keywordEscapePrefix :: Text
keywordEscapePrefix = "kw##"

-- | FQ-RESERVED-NAME-1: a printed name as the program spells it, for a message.
-- Only an escape comes off: the prefix before a reserved word, or before a
-- selector of a constructor so named (@kw##data_0@). A JSON-AST name @kw##foo@
-- keeps its prefix, so it does not read as a second name @foo@.
fqSourceName :: Text -> Text
fqSourceName n = case T.stripPrefix keywordEscapePrefix n of
  Just w | w `Set.member` fqReservedWords || selectorOf w `Set.member` fqReservedWords -> w
  _ -> n
  where
    selectorOf w = let (stem, k) = T.breakOnEnd "_" w
                   in if not (T.null k) && T.all isDigit k then T.dropEnd 1 stem else w

-- | 'fqSourceName' on every escaped name of a printed predicate.
fqSourceText :: Text -> Text
fqSourceText t = case T.breakOn keywordEscapePrefix t of
  (pre, rest)
    | T.null rest -> pre
    | otherwise ->
        let (w, more) = T.span (\c -> isAlphaNum c || c == '_')
                               (T.drop (T.length keywordEscapePrefix) rest)
        in pre <> fqSourceName (keywordEscapePrefix <> w) <> fqSourceText more

-- | FQ-RESERVED-NAME-1: the words that may not be a variable in a @.fq@ file.
-- The first 54 are the distinct entries of @reservedNames@ in liquid-fixpoint
-- 0.9.6.3.7 (@src/Language/Fixpoint/Parse.hs@). @as@ is reserved by SMT-LIB:
-- the solver writes it to z3 unescaped. A new solver version needs a new
-- reading of that list.
fqReservedWords :: Set.Set Text
fqReservedWords = Set.fromList
  [ "Bexp", "LIQUID", "SAT", "UNSAT", "assert", "assume", "automatic-instances"
  , "autorewrite", "autosize", "axiomatize", "bound", "class", "coerce", "data"
  , "decrease", "define", "defineLocal", "defined", "else", "embed", "exists"
  , "expression", "false", "forall", "func", "if", "import", "in", "include"
  , "infix", "infixl", "infixr", "inline", "instance", "invariant", "lazy"
  , "lazyvar", "lit", "local", "measure"
  , "mod"  -- spelling-ok: a keyword of the solver's parser, not the builtin
  , "module", "newtype", "predicate"
  , "qualif", "reflect", "rewrite", "spec", "then", "true", "type", "using"
  , "where", "with", "as" ]

-- | FQ-RESERVED-NAME-1: the functions that liquid-fixpoint 0.9.6.3.7 declares
-- for z3 in every query (@interpSymbols@ in @src/Language/Fixpoint/Smt/Theories.hs@),
-- and @not@, a prefix operator of its parser. A variable of that name takes the
-- function's sort, and the solver stops. The finite-field names (@FF_val@,
-- @FF_add@, @FF_mul@) are left out: the solver declares them for cvc5 alone,
-- and a variable of that name verifies.
fqTheoryNames :: Set.Set Text
fqTheoryNames = Set.fromList
  [ "Bag_count", "Bag_empty", "Bag_inter_min", "Bag_sng", "Bag_sub", "Bag_union"
  , "Bag_union_max", "Map_default", "Map_select", "Map_store", "Set_add"
  , "Set_cap", "Set_card", "Set_com", "Set_cup", "Set_dif", "Set_emp", "Set_empty"
  , "Set_mem", "Set_sng", "Set_sub", "_", "app", "arr_const_b", "arr_const_m"
  , "arr_const_s", "arr_map_and", "arr_map_gt", "arr_map_imp", "arr_map_ite"
  , "arr_map_le", "arr_map_not", "arr_map_or", "arr_map_plus", "arr_select_b"
  , "arr_select_m", "arr_select_s", "arr_store_b", "arr_store_m", "arr_store_s"
  , "bool_to_int", "bv16_to_int", "bv32_to_int", "bv64_to_int", "bv8_to_int"
  , "bvadd", "bvand", "bvashr", "bvcomp", "bvlshr", "bvmul", "bvnand", "bvneg"
  , "bvnor", "bvnot", "bvor", "bvsdiv", "bvsge", "bvsgt", "bvshl", "bvsle"
  , "bvslt", "bvsmod", "bvsrem", "bvsub", "bvudiv", "bvuge", "bvugt", "bvule"
  , "bvult", "bvurem", "bvxnor", "bvxor", "concat", "concatString", "extract"
  , "int_to_bv16", "int_to_bv32", "int_to_bv64", "int_to_bv8"
  , "not"  -- spelling-ok: the prefix operator of the solver's parser, not the builtin
  , "repeat"
  , "rotate_left", "rotate_right", "sign_extend", "strConcat", "strContains"
  , "strLen", "strPrefixOf", "strSuffixOf", "subString", "zero_extend" ]

-- | Is a printed name one that the solver owns: a member of 'fqTheoryNames', or
-- a name that starts with @lam_arg@. The solver tests that prefix
-- (@isLamArgSymbol@), so @lam_arg_x@ fails as @lam_arg@ does.
isFQTheoryName :: Text -> Bool
isFQTheoryName n = n `Set.member` fqTheoryNames || "lam_arg" `T.isPrefixOf` n

-- | MUL-VAR-1: the prefix of a monomial symbol, @mul##k@.
mulSymbolPrefix :: Text
mulSymbolPrefix = "mul##"

-- | The prefixes of the emitter's own symbols: @mul##k@, and (DIV-VAR-1)
-- @div##k@ and @mod##k@. SCRUT-UNLINKED-REFUTE-1: and @is$@, the prefix of a
-- datatype tester (@is$ctor_oc@). A source name cannot hold @$@ (Lexer; JSON
-- 'binderNameAs'), so no program name reaches it.
emitterSymbolPrefixes :: [Text]
emitterSymbolPrefixes = [mulSymbolPrefix, "div##", "mod##", "is$"]

-- | The emitted @.fq@ symbol for a datatype constructor (FQ-CTOR-COLLIDE-1).
--
-- Constructor symbols and ordinary binders share one flat namespace in the
-- emitted constraint file. Constructors were previously emitted as the bare
-- lowercasing of their source name, so a parameter or @let@ binder spelled like
-- any in-scope constructor took the same symbol: an @XferState@ with a @Denied@
-- state and a @denied : bool@ flag made liquid-fixpoint fail with a sort error
-- naming a type the function need not even mention. Merely DECLARING the type
-- was enough, since the datatype declaration lands in the same file.
--
-- User constructors are uppercase-initial and therefore get a reserved prefix;
-- the built-in lowercase constructor symbols (@ok@, @err@, @pair2@) are emitted
-- verbatim, because their declaration and use sites both spell them that way.
-- Constructor names are globally unique per module (the typechecker rejects a
-- duplicate within or across type definitions), so the prefix alone separates
-- the namespaces and no type qualification is needed.
--
-- Residual: a binder literally named @ctor_denied@ (or @ctor-denied@) still
-- prints as the constructor symbol. This does not always fail closed. At another
-- sort the solver stops with a sort error, but at the constructor's own sort the
-- binder and the constructor are one value, and a false post was proved
-- (FQ-NAME-COLLIDE-1, row 10). 'fqNameCollisions' rule R3 now flags such a
-- binder, and the emitter withdraws the owning function's VC.
--
-- This is the single definition of the convention. Declaration and every use
-- site route through it, which is what was missing before.
--
-- FQ-CTOR-SYM-COLLIDE-1: the map is not injective either. It lowercases and
-- sanitizes, so @Oc@ and @OC@ both print @ctor_oc@, @Mu-a@ and @Mu_a@ both
-- print @ctor_mu_a@, and a constructor @Ab_0@ prints as the selector of field
-- 0 of a constructor @Ab@. Collisions are DETECTED, not avoided: measured on
-- 2026-12-08, 207 of the 398 distinct constructor names in the tree's 1,304
-- @.llmll@ files (declared in 43 files) hold a capital after the first letter,
-- so any map that is injective over case changes the @.fq@ of files that have
-- no collision today. 'fqCtorSymCollisions' finds the images two sources
-- share; the emitter drops those datatypes from the file and withdraws the
-- VC of every function that touches them (W-FQ-NAME-COLLIDE).
fqCtorSym :: Text -> Text
fqCtorSym nm
  | not (T.null nm), isUpper (T.head nm) = "ctor_" <> legalFQChars (T.toLower nm)
  | otherwise                            = sanitizeFQId nm

emitPred :: FQPred -> Text
emitPred FQTrue               = "true"
emitPred FQFalse              = "false"
emitPred (FQVar v)            = sanitizeFQId v
emitPred (FQLit n)            = T.pack (show n)
-- BOOL-FRAG (v0.14.15): the `not` flips of (=)/(!=) live in 'cmpBody', which every
-- comparison goes through, in this position, as a chain item and at the top.
emitPred (FQBinPred op l r)   = "(" <> cmpBody op l r <> ")"
-- FQ-ARITH-FLAT-1: an arithmetic chain keeps one outer pair; see 'arithChain'.
emitPred (FQBinArith op l r)  = "(" <> arithChain op l r <> ")"
-- FQ-FLAT-NEST-1: nested conjunctions (and nested disjunctions) are printed as one
-- flat chain. 'conjoin' builds two-operand pairs, so a body with a chain of calls
-- reached liquid-fixpoint as '((((a && b) && c) && d) ...)'. liquid-fixpoint
-- 0.9.6.3.1 itself (not z3) uses memory exponential in that nesting: measured
-- 2026-11-01 on examples/heartbleed/secure-channel/sc-channel.llmll, the emitted
-- file peaked at 4.7-6.8 GB over 50-63 s, and the same constraints printed flat
-- check Safe (304) in 0.9 s at 85 MB. Flattening is associativity only; the
-- predicate is the same. An empty conjunct is 'true' and an empty disjunct is
-- 'false', so dropping them keeps the meaning.
emitPred (FQAnd ps) = case flattenAnd ps of
  []  -> "true"
  qs  -> T.intercalate " && " (map emitItem qs)
emitPred (FQOr ps) = case flattenOr ps of
  []  -> "false"
  qs  -> T.intercalate " || " (map emitItem qs)
emitPred (FQNot p)            = "(not " <> emitPredParens p <> ")"
emitPred (FQKVar k args)      = "$" <> sanitizeFQId k <> "(" <> T.intercalate "," (map emitPred args) <> ")"
-- PAIR-BOOL-COMP-1: fixpoint parses only a term as an application argument, so a
-- predicate argument (`(pair2 n (n < 0))`, `(ctor_yes (not b))`) crashed the solver.
-- It is emitted as the bool term `(if P then true else false)`; other args unchanged.
emitPred (FQApp f args)       = "(" <> sanitizeFQId f <> " " <> T.unwords (map emitArg args) <> ")"
  where
    -- MAP-PUT-NEG-1: arguments are separated by spaces, so a bare negative
    -- literal reads as a subtraction: `(Map_store m k -1)` is `Map_store m k - 1`
    -- to liquid-fixpoint, and `(pair2 -1 x)` is `pair2 - (1 x)`. Parenthesised.
    emitArg (FQLit n) | n < 0 = "(" <> T.pack (show n) <> ")"
    emitArg p | propShaped p = "(if " <> emitPredParens p <> " then true else false)"
              | otherwise    = emitPredParens p
    propShaped (FQBinPred {}) = True
    propShaped (FQNot _)      = True
    propShaped (FQAnd (_:_))  = True
    propShaped (FQOr  (_:_))  = True
    propShaped _              = False
emitPred (FQIte c a b)        = "(if " <> emitPredParens c <> " then " <> emitPredParens a <> " else " <> emitPredParens b <> ")"
-- MUL-VAR-1: a product fact, @((a >= 0 && b >= 0) => m >= 0)@. Each side is
-- printed as a chain item: a comparison bare, a conjunction in one pair. The
-- implication binds looser than every other connective, so the whole fact
-- keeps one outer pair.
emitPred (FQImplies p q)      = "(" <> emitItem p <> " => " <> emitItem q <> ")"

-- | A comparison with no outer parentheses, after the BOOL-FRAG flips.
--
-- BOOL-FRAG (v0.14.15): fixpoint accepts `not` only in predicate position, not as an
-- operand of (=)/(!=) — `result = (not b)` crashes ("free vars [not]") while &&/|| are
-- tolerated there. For bools, X = ¬Y ⟺ X ≠ Y, so push the negation through the
-- (dis)equality; this recurses, so nested `not`s collapse. `not` on an int is ill-typed
-- (TypeCheck rejects), so a FQNot operand of (=)/(!=) is always bool → the flip is sound.
cmpBody :: FQBinOp -> FQPred -> FQPred -> Text
cmpBody FQEq  l (FQNot r) = cmpBody FQNeq l r
cmpBody FQEq  (FQNot l) r = cmpBody FQNeq l r
cmpBody FQNeq l (FQNot r) = cmpBody FQEq  l r
cmpBody FQNeq (FQNot l) r = cmpBody FQEq  l r
cmpBody op l r = emitPredParens l <> " " <> emitOp op <> " " <> emitPredParens r

-- | FQ-ARITH-FLAT-1: a predicate in top position, the whole refinement of a
-- @{ v : s | p }@ or the body of a qualifier. A comparison there prints with
-- no pair of its own: @v >= 0@, not @(v >= 0)@. Nothing binds looser than the
-- refinement bar or the qualifier's own pair, so the solver reads the same
-- predicate back, and one parenthesis level fewer halves its parse cost (see
-- 'arithChain'). Every other predicate prints as 'emitPred' prints it.
emitTop :: FQPred -> Text
emitTop (FQBinPred op l r) = cmpBody op l r
emitTop p                  = emitPred p

-- | FQ-ARITH-FLAT-1: a direct item of a flat @&&@ or @||@ chain. A comparison
-- prints bare, since it binds tighter than both (Parse.hs:944-947: comparison
-- at 4, @&&@ at 3, @||@ at 2), so @a >= 0 && b < 3@ reads as
-- @(a >= 0) && (b < 3)@. An operand of a comparison, of @not@, of @if@ or of an
-- application keeps its pair: only a chain item and 'emitTop' drop it.
emitItem :: FQPred -> Text
emitItem p@(FQBinPred {}) = emitTop p
emitItem p                = emitPredParens p

-- | FQ-ARITH-FLAT-1: a predicate as the trust report discloses it.
--
-- The disclosure text is not tied to the @.fq@ printing. At the top level a
-- conjunction or disjunction prints each item with 'emitPred', so a comparison
-- keeps its own pair (@(a >= 0) && (b < 3)@), as it did before the @.fq@
-- printer dropped that pair for the solver's parse cost. Nested chains are
-- spliced in, as 'emitPred' does. Any other node, and everything below the top
-- level, prints exactly as 'emitPred' prints it.
--
-- AoC B5 (ADV-8-PARENS): an item that is itself a chain of the other
-- connective keeps its own pair, through 'emitPredParens'. 'emitPred' prints a
-- chain with no outer pair, so the two guarded arm lemmas of a Result builtin
-- (list-head, list-tail, list-nth), each a disjunction, read
-- @a || b && c || d@ without it, which under the usual precedence is a
-- different formula from the assumed @(a || b) && (c || d)@.
--
-- FQ-RESERVED-NAME-1 (KW-DISCLOSE-LEAK): a person or a tool reads this text, so
-- a name prints as the program spells it, @data@ and not @kw##data@.
emitDisclosure :: FQPred -> Text
emitDisclosure p0 = fqSourceText $ case p0 of
  FQAnd ps -> case flattenAnd ps of
    []  -> "true"
    qs  -> T.intercalate " && " (map discItem qs)
  FQOr ps -> case flattenOr ps of
    []  -> "false"
    qs  -> T.intercalate " || " (map discItem qs)
  p -> emitPred p

-- | A direct item of a disclosed top-level chain: a nested chain of the other
-- connective in one pair, anything else as 'emitPred' prints it.
discItem :: FQPred -> Text
discItem p@(FQAnd _) = emitPredParens p
discItem p@(FQOr  _) = emitPredParens p
discItem p           = emitPred p

-- | FQ-FLAT-NEST-1: splice nested 'FQAnd' operands into one list.
flattenAnd :: [FQPred] -> [FQPred]
flattenAnd = concatMap go
  where go (FQAnd qs) = flattenAnd qs
        go q          = [q]

-- | FQ-FLAT-NEST-1: splice nested 'FQOr' operands into one list.
flattenOr :: [FQPred] -> [FQPred]
flattenOr = concatMap go
  where go (FQOr qs) = flattenOr qs
        go q         = [q]

-- | FQ-ARITH-FLAT-1: an arithmetic chain, printed with no outer parentheses.
--
-- liquid-fixpoint's parser costs time exponential in parenthesis depth. At
-- each @(@, 'appliableExprP' tries 'tupleP' first, which reads the whole
-- expression and then fails for want of a comma, and @parens exprP@ reads the
-- same text again (liquid-fixpoint 0.9.6.3.7, src/Language/Fixpoint/Parse.hs
-- lines 987-988). A sum printed with one pair per operation cost 8 CPU s at 18
-- terms, and a 20-term sum stopped @verify@ at its time limit (exit 5); printed
-- flat it checks in 0.04 s. This is the arithmetic counterpart of
-- FQ-FLAT-NEST-1.
--
-- A pair is dropped only where the solver's fixity table (Parse.hs:944-947:
-- @*@ and @/@ at 7, @+@ and @-@ at 6, @mod@ at 5, all left-associative) reads
-- the same term back:
--
--   * a left operand of equal or higher precedence: @(a - b) - c@ prints
--     @a - b - c@, @(a * 2) + b@ prints @a * 2 + b@;
--   * a right operand of strictly higher precedence: @a + (b * 2)@ prints
--     @a + b * 2@;
--   * a right operand with the same associative operator, @+@ or @*@:
--     @a + (b + c)@ prints @a + b + c@, which the solver reads as
--     @(a + b) + c@. That is equal over unbounded @int@, which is the only
--     regrouping this function does. It applies only when every operator on
--     the operand's left spine at that precedence is the same one:
--     @a * ((b / 2) * c)@ keeps its pair, since @a * b / 2 * c@ reads as
--     @((a * b) / 2) * c@.
--
-- @mod@ never joins a chain, on either side: it binds looser than @+@, so
-- @a + b mod 3@ reads as @(a + b) mod 3@. A right operand that is a
-- subtraction, a division or a different operator of the same precedence
-- (@a - (b - c)@, @a * (b / 2)@, @a + (b - c)@) keeps its pair, and so does a
-- looser operand (@(a + b) * 2@). Anything that is not arithmetic prints as
-- before, through 'emitPredParens'.
arithChain :: FQBinOp -> FQPred -> FQPred -> Text
arithChain op l r = arithLeft l <> " " <> emitOp op <> " " <> arithRight r
  where
    arithLeft (FQBinArith o a b)
      | chainOp o, chainOp op, arithPrec o >= arithPrec op = arithChain o a b
    arithLeft e = emitPredParens e
    arithRight (FQBinArith o a b)
      | chainOp o, chainOp op, arithPrec o > arithPrec op = arithChain o a b
      | o == op, op `elem` [FQAdd, FQMul], pureSpine a    = arithChain o a b
    arithRight e = emitPredParens e
    -- The regrouped operand's left spine joins the outer chain, so every
    -- operator on it at this precedence must be 'op' too. Otherwise
    -- @a * ((b / 2) * c)@ would print @a * b / 2 * c@, which the solver reads
    -- as @((a * b) / 2) * c@: not equal under integer division.
    pureSpine (FQBinArith o a _)
      | chainOp o, arithPrec o == arithPrec op = o == op && pureSpine a
    pureSpine _ = True

-- | FQ-ARITH-FLAT-1: the operators that may share a chain. @mod@ is not one.
chainOp :: FQBinOp -> Bool
chainOp o = o `elem` [FQAdd, FQSub, FQMul, FQDiv]

-- | FQ-ARITH-FLAT-1: precedence in liquid-fixpoint's table, for 'chainOp' only.
arithPrec :: FQBinOp -> Int
arithPrec o
  | o `elem` [FQMul, FQDiv] = 7
  | otherwise               = 6

-- | Wrap compound predicates in parentheses to prevent precedence ambiguity.
-- FQAnd/FQOr sub-expressions must be parenthesized when used as operands.
--
-- FQ-ARITH-FLAT-1: 'FQNot' is not wrapped again. 'emitPred' already prints it
-- as @(not p)@, so the wrap gave @((not p))@, one more level that the solver's
-- parser reads twice (see 'arithChain'). One pair delimits it everywhere.
emitPredParens :: FQPred -> Text
emitPredParens p@(FQAnd _) = "(" <> emitPred p <> ")"
emitPredParens p@(FQOr  _) = "(" <> emitPred p <> ")"
emitPredParens p            = emitPred p

emitOp :: FQBinOp -> Text
emitOp FQGe  = ">="
emitOp FQGt  = ">"
emitOp FQLe  = "<="
emitOp FQLt  = "<"
emitOp FQEq  = "="
emitOp FQNeq = "/="
emitOp FQAdd = "+"
emitOp FQSub = "-"
emitOp FQMul = "*"
emitOp FQDiv = "/"
emitOp FQMod = "mod"

emitReft :: FQReft -> Text
emitReft r =
  "{ " <> sanitizeFQId (reftVar r) <> " : " <> emitSort (reftSort r)
  <> " | " <> emitTop (reftPred r) <> " }"

emitBind :: FQBind -> Text
emitBind b =
  "bind " <> T.pack (show (bindId b))
  <> " " <> sanitizeFQId (bindName b)
  <> " : " <> emitReft (bindReft b)

emitConstraint :: FQConstraint -> Text
emitConstraint c = T.unlines
  [ "constraint:"
  , "  env [" <> T.intercalate "; " (map (T.pack . show) (conEnv c)) <> "]"
  , "  lhs " <> emitReft (conLhs c)
  , "  rhs " <> emitReft (conRhs c)
  , "  id " <> T.pack (show (conId c))
  -- liquid-fixpoint tagP expects [Int], not [Text]. Emit constraint ID as tag
  -- for traceability. Human-readable tags live in ConstraintTable (DiagnosticFQ).
  , "  tag [" <> T.pack (show (conId c)) <> "]"
  ]

emitQualifier :: FQQualifier -> Text
emitQualifier q =
  "qualif " <> sanitizeFQId (qualName q)
  <> "(" <> T.intercalate ", " (map emitParam (qualParams q)) <> ")"
  <> ": (" <> emitTop (qualBody q) <> ")"
  where
    emitParam (nm, srt) = sanitizeFQId nm <> " : " <> emitSort srt

-- | FIXPOINT-UPGRADE-1: rewrite the qualifier lines of a @.fq@ text into the
-- syntax of liquid-fixpoint 0.9.6.3.4 and later.
--
-- 'emitQualifier' writes @qualif N(v : int): (p)@, the syntax up to 0.9.6.3.3.
-- From 0.9.6.3.4 the parser reads @qualif N(v : int) { p }@ and rejects the
-- colon. Neither version reads the other form, so the text stays in the old
-- form everywhere (proof artifacts, hashes, @--fq-out@ for an old solver) and
-- 'LLMLL.SolverGuard' applies this function to the file only when a probe of
-- the solver says it needs braces.
--
-- 'emitQualifier' puts each qualifier on one line, and its parameter list
-- holds no @)@, so the first @"): "@ ends the parameters. A line that does not
-- have that shape, including one already in the brace form, is unchanged, so
-- the function is idempotent.
qualifiersToBraces :: Text -> Text
qualifiersToBraces = T.intercalate "\n" . map line . T.splitOn "\n"
  where
    line l
      | "qualif " `T.isPrefixOf` l
      , (params, rest) <- T.breakOn "): " l
      , Just body <- T.stripPrefix "): " rest
      , "(" `T.isPrefixOf` body
      = params <> ") { " <> body <> " }"
      | otherwise = l

emitDataDecl :: FQDataDecl -> Text
emitDataDecl d =
  "data " <> legalFQChars (ddName d) <> " " <> T.pack (show (ddArity d))
  <> " = [" <> T.concat (map emitCtor (ddCtors d)) <> "]"
  where
    -- liquid-fixpoint's .fq grammar parses the data *type* name with an
    -- uppercase identifier parser (fTyConP), so lowercasing it (the prior
    -- "bug B1" fix) made the declaration line unparseable for every user sum
    -- type AND desynced it from the sort reference site, which preserves case
    -- (emitSort (FQData n) = n, this module). The type name now preserves
    -- source case so declaration and reference agree.
    --
    -- Each constructor is emitted in fixpoint's ADT syntax `| ctor { fields }`.
    -- COMP-4 (a): an admissible sum carries REAL fields (`ctor_i : sort`) so
    -- constructor/selector terms discharge (the field name IS the selector);
    -- inadmissible (recursive) and nullary ctors emit `{ }`. Constructor symbols
    -- and field names stay sanitized lowercase, agreeing with the translation site.
    emitCtor (nm, flds) =
      let cn     = fqCtorSym nm
          fields = T.intercalate ", "
            [ cn <> "_" <> T.pack (show i) <> " : " <> emitSort s | (i, s) <- zip [0 :: Int ..] flds ]
      in if null flds then " | " <> cn <> " { }"
                      else " | " <> cn <> " { " <> fields <> " }"

-- ---------------------------------------------------------------------------
-- FQ-FREEVAR-GUARD-1: the emission-boundary scope check
-- ---------------------------------------------------------------------------

-- | Every symbol a predicate names: a variable, an application head, and the
-- arguments of a kvar. Names come back in EMITTED form, because 'sanitizeFQId'
-- is what the solver reads. Two source names that sanitize to one symbol are one
-- symbol here, which is the collision 'fqCtorSym' documents.
predSymbols :: FQPred -> Set.Set Text
predSymbols p = case p of
  FQTrue           -> Set.empty
  FQFalse          -> Set.empty
  FQLit _          -> Set.empty
  FQVar v          -> Set.singleton (sanitizeFQId v)
  FQNot q          -> predSymbols q
  FQAnd ps         -> Set.unions (map predSymbols ps)
  FQOr  ps         -> Set.unions (map predSymbols ps)
  FQBinPred _ a b  -> predSymbols a `Set.union` predSymbols b
  FQBinArith _ a b -> predSymbols a `Set.union` predSymbols b
  FQKVar _ args    -> Set.unions (map predSymbols args)
  FQApp f args     -> Set.insert (sanitizeFQId f) (Set.unions (map predSymbols args))
  FQIte c a b      -> Set.unions (map predSymbols [c, a, b])
  FQImplies a b    -> predSymbols a `Set.union` predSymbols b

-- | FQ-FREEVAR-GUARD-1. Report, for each constraint, every symbol the constraint
-- names that its own environment does not declare.
--
-- liquid-fixpoint answers @Crash@ ("Constraint with free vars") instead of a
-- verdict when that set is not empty, so a caller must run this before it writes
-- the file. The scope is read and not inferred: 'conEnv' carries the
-- constraint's own binder IDs.
--
-- A symbol is IN SCOPE when one of these is true.
--
--   * A binder in 'conEnv' carries the name.
--   * The file declares it with @constant@. That covers the measure UFs and
--     every interned @strlit_@ name.
--   * The file declares it with @data@: the sort name, a constructor symbol, or
--     a selector field.
--   * The solver interprets it natively. That set is the @theory@ argument,
--     because the emitter decides which theory it uses, and this module does not.
--   * It is the refinement's own bound variable.
--
-- The environment is read as a CLOSURE, and not as the constraint's two
-- refinements alone. A @let@-bound projection puts the free symbol in the
-- refinement of an environment binder, and not in the goal. The narrower reading
-- misses it. Measured on cell c39b of @docs/design/resp-fact-proposal.md@: the
-- solver names @s@ on three constraints, and the narrower reading flags none.
fqFreeSymbols :: Set.Set Text -> FQFile -> [(FQConstraintId, [Text])]
fqFreeSymbols theory f =
    [ (conId c, map fqSourceName (Set.toList free))
    | c <- fqConstraints f
    , let free = constraintFree c
    , not (Set.null free) ]
  where
    bindMap = Map.fromList [ (bindId b, b) | b <- fqBinds f ]

    declared = Set.unions
      [ Set.fromList [ sanitizeFQId (fqcName k) | k <- fqConstants f ]
      , Set.fromList $ concat
          [ legalFQChars (ddName d)
            : [ fqCtorSym cn | (cn, _) <- ddCtors d ]
            -- SCRUT-UNLINKED-REFUTE-1: the tester of each declared constructor.
            ++ [ "is$" <> fqCtorSym cn | (cn, _) <- ddCtors d ]
            ++ [ fqCtorSym cn <> "_" <> T.pack (show i)
               | (cn, flds) <- ddCtors d, i <- [0 .. length flds - 1] ]
          | d <- fqDataDecls f ]
      , theory ]

    reftFree r = Set.delete (sanitizeFQId (reftVar r)) (predSymbols (reftPred r))

    constraintFree c =
      let envBinds = [ b | i <- conEnv c, Just b <- [Map.lookup i bindMap] ]
          inScope  = Set.union declared
                       (Set.fromList [ sanitizeFQId (bindName b) | b <- envBinds ])
          named    = Set.unions
            ( reftFree (conLhs c)
            : reftFree (conRhs c)
            : [ reftFree (bindReft b) | b <- envBinds ] )
      in named Set.\\ inScope

-- ---------------------------------------------------------------------------
-- FQ-NAME-COLLIDE-1: the emission-boundary name check
-- ---------------------------------------------------------------------------

-- | Every name a predicate holds, as the emitter wrote it, BEFORE
-- 'sanitizeFQId': a variable and an application head, recursively, including
-- the arguments of a kvar. 'predSymbols' returns the printed form; this returns
-- the source form, so two spellings that print as one symbol stay apart.
predRawSymbols :: FQPred -> Set.Set Text
predRawSymbols p = case p of
  FQTrue           -> Set.empty
  FQFalse          -> Set.empty
  FQLit _          -> Set.empty
  FQVar v          -> Set.singleton v
  FQNot q          -> predRawSymbols q
  FQAnd ps         -> Set.unions (map predRawSymbols ps)
  FQOr  ps         -> Set.unions (map predRawSymbols ps)
  FQBinPred _ a b  -> predRawSymbols a `Set.union` predRawSymbols b
  FQBinArith _ a b -> predRawSymbols a `Set.union` predRawSymbols b
  FQKVar _ args    -> Set.unions (map predRawSymbols args)
  FQApp f args     -> Set.insert f (Set.unions (map predRawSymbols args))
  FQIte c a b      -> Set.unions (map predRawSymbols [c, a, b])
  FQImplies a b    -> predRawSymbols a `Set.union` predRawSymbols b

-- | FQ-NAME-COLLIDE-1. Report, for each constraint, the names that reach the
-- solver as one symbol although the program means two values. 'sanitizeFQId'
-- is not injective, and the emitter's internal names share one namespace with
-- the program's, so the solver can read two values as one and prove a false
-- post. The check reads the constraint and the closure of its environment, as
-- 'fqFreeSymbols' does. Three rules:
--
--   * R1, different source spellings. Two different raw names, among the
--     environment binders and the variables and application heads of every
--     refinement, that 'sanitizeFQId' maps to one symbol (@a-b@ and @a_b@).
--   * R2, one name bound twice. Two binders of the environment with one raw
--     name (a parameter @result@ beside the result binder, a parameter spelled
--     like a fresh @_bv_@ name). A raw name that holds @$@ is exempt: the
--     @.llmll@ lexer never produces @$@, so such a binder is internal, and
--     nested matches legitimately repeat the @x$tag@ binder. The JSON-AST
--     reader refuses @$@ in a binder, which is what makes the exemption sound.
--   * R3, a binder that is a declared symbol. An environment binder whose
--     printed name is a @constant@ (a measure, an interned @strlit_@), a
--     constructor symbol or a selector. FQ-RESERVED-NAME-1: or a function the
--     solver declares itself ('isFQTheoryName'), when a refinement of the
--     closure names it. An unused parameter of such a name stops nothing.
--
-- Each flagged constraint comes back with the clashing names, raw, for the
-- diagnostic. A file with no clash returns @[]@.
fqNameCollisions :: FQFile -> [(FQConstraintId, [Text])]
fqNameCollisions f =
    [ (conId c, names)
    | c <- fqConstraints f
    , let names = clashes c
    , not (null names) ]
  where
    bindMap = Map.fromList [ (bindId b, b) | b <- fqBinds f ]

    declared = Set.unions
      [ Set.fromList [ sanitizeFQId (fqcName k) | k <- fqConstants f ]
      , Set.fromList $ concat
          [ fqCtorSym cn
            : [ fqCtorSym cn <> "_" <> T.pack (show i) | i <- [0 .. length flds - 1] ]
          | d <- fqDataDecls f, (cn, flds) <- ddCtors d ] ]

    clashes c =
      let envBinds = [ b | i <- conEnv c, Just b <- [Map.lookup i bindMap] ]
          raw = Set.unions
            ( Set.fromList (map bindName envBinds)
            : predRawSymbols (reftPred (conLhs c))
            : predRawSymbols (reftPred (conRhs c))
            : [ predRawSymbols (reftPred (bindReft b)) | b <- envBinds ] )
          byImage = Map.fromListWith Set.union
            [ (sanitizeFQId n, Set.singleton n) | n <- Set.toList raw ]
          r1 = concat [ Set.toList ns | ns <- Map.elems byImage, Set.size ns > 1 ]
          r2 = [ n | (n, k) <- Map.toList (Map.fromListWith (+)
                                 [ (bindName b, 1 :: Int) | b <- envBinds ])
                   , k > 1, not ("$" `T.isInfixOf` n) ]
          r3 = [ bindName b | b <- envBinds
                            , let n = sanitizeFQId (bindName b)
                            , n `Set.member` declared
                              || isFQTheoryName n && n `Set.member` used ]
          used = Set.map sanitizeFQId $ Set.unions
            ( predRawSymbols (reftPred (conLhs c))
            : predRawSymbols (reftPred (conRhs c))
            : [ predRawSymbols (reftPred (bindReft b)) | b <- envBinds ] )
      in Set.toList (Set.fromList (r1 ++ r2 ++ r3))

-- | FQ-RESERVED-NAME-1: remove what a withdrawn function leaves in the file. The
-- solver parses every bind and qualifier, used or not, so @{ v = not + 1 }@ would
-- still stop it. In a file with a binder that prints as a solver function,
-- drop each bind that no constraint holds, and each qualifier with a parameter
-- of such a name. Every other file is returned unchanged.
fqDropTheoryOrphans :: FQFile -> FQFile
fqDropTheoryOrphans f
  | not (any (isTheory . bindName) (fqBinds f)) = f
  | otherwise = f
      { fqBinds      = [ b | b <- fqBinds f, bindId b `Set.member` kept ]
      , fqQualifiers = [ q | q <- fqQualifiers f, not (any (isTheory . fst) (qualParams q)) ] }
  where
    isTheory = isFQTheoryName . sanitizeFQId
    kept     = Set.fromList (concatMap conEnv (fqConstraints f))

-- ---------------------------------------------------------------------------
-- FQ-CTOR-SYM-COLLIDE-1: constructor, tester and selector symbols that print
-- alike
-- ---------------------------------------------------------------------------

-- | What a printed datatype symbol stands for.
data CtorSymRole
  = CtorSymCtor        -- ^ the constructor itself (@ctor_mu@)
  | CtorSymTester      -- ^ its tester (@is$ctor_mu@)
  | CtorSymField Int   -- ^ the selector of field @i@ (@ctor_mu_0@)
  | CtorSymTypeName    -- ^ XMOD-CTOR-POST-1 (D4): the datatype name itself
                       --   (@B-t@ prints @B_t@); its source is (type, type)
  | CtorSymReserved    -- ^ SORT-NAME-CAPTURE: a sort name the emitter or the
                       --   solver already owns ('reservedSortImages')
  deriving (Show, Eq, Ord)

-- | One source of a printed datatype symbol: the datatype, the constructor's
-- source spelling, and the role.
data CtorSymSource = CtorSymSource
  { cssType :: Text
  , cssCtor :: Text
  , cssRole :: CtorSymRole
  } deriving (Show, Eq, Ord)

-- | FQ-CTOR-SYM-COLLIDE-1. Every printed image that two different sources
-- share, over the constructors, testers and selectors of every declaration.
-- 'fqCtorSym' is not injective (see its note), so @Mu-a@ and @Mu_a@ in one
-- type print one constructor (the solver stops: "already declared"), @Oc@ and
-- @OC@ in two types print one ("ambiguous constant reference"), and a
-- constructor @Ab_0@ prints as the selector of field 0 of @Ab@. A tester
-- image is @is$@ before a constructor image, so testers collide exactly when
-- their constructors do; they are listed for completeness. A file with no
-- collision returns @[]@. The images come back in ascending order.
--
-- XMOD-CTOR-POST-1 (D4): the printed datatype name is an image too
-- ('CtorSymTypeName', 'legalFQChars' of the name), so two sums named @B-t@ and
-- @B_t@ (one local and one imported, or two imported) are one collision, and
-- both are dropped rather than declared as one datatype.
fqCtorSymCollisions :: [FQDataDecl] -> [(Text, [CtorSymSource])]
fqCtorSymCollisions ds =
    [ (img, Set.toList srcs) | (img, srcs) <- Map.toList byImage, Set.size srcs > 1 ]
  where
    byImage = Map.fromListWith Set.union $
      [ (img, Set.singleton src)
      | d <- ds, (c, flds) <- ddCtors d
      , let cs = fqCtorSym c
            mk = CtorSymSource (ddName d) c
      , (img, src) <- (cs, mk CtorSymCtor)
                      : ("is$" <> cs, mk CtorSymTester)
                      : [ (cs <> "_" <> T.pack (show i), mk (CtorSymField i))
                        | i <- [0 .. length flds - 1] ] ]
      ++
      [ (legalFQChars (ddName d), Set.singleton (CtorSymSource (ddName d) (ddName d) CtorSymTypeName))
      | d <- ds ]
      ++
      -- SORT-NAME-CAPTURE (AoC B2b step 9 adversary F1): a user sum whose
      -- printed name is a sort the emitter or the solver already uses (Lst,
      -- the list carrier) would redefine that sort, so every list became one
      -- constructor and a false post verified. The reserved name is a second
      -- source of the image, so such a sum collides and is dropped (fail closed).
      [ (r, Set.singleton (CtorSymSource r r CtorSymReserved))
      | r <- Set.toList reservedSortImages
      , any (\d -> legalFQChars (ddName d) == r && d `notElem` builtinDataDecls) ds ]

-- | SORT-NAME-CAPTURE: the emitter's own datatype declarations, which hold a
-- reserved name by right (FixpointEmit adds them when a module uses pairs or
-- builds a Result).
builtinDataDecls :: [FQDataDecl]
builtinDataDecls =
  [ FQDataDecl "Pair2" 2 [("pair2", [FQTyVar 0, FQTyVar 1])]
  , FQDataDecl "Result" 2 [("ok", [FQTyVar 0]), ("err", [FQTyVar 1])] ]

-- | SORT-NAME-CAPTURE: the sort names a user datatype may not print as. The
-- emitter's carrier and builtin sorts ('emitSort': Str, Lst, Flt, Jsn, Map_t;
-- the builtin datatypes Pair2 and Result) and liquid-fixpoint's own sort
-- names (int, bool, real, Bool, Int, Real, BitVec, Set_Set, Map_t, Str).
reservedSortImages :: Set.Set Text
reservedSortImages = Set.fromList
  [ "Lst", "Str", "Flt", "Jsn", "Map_t", "Pair2", "Result"
  , "int", "bool", "unit", "real", "Int", "Bool", "Real", "BitVec", "Set_Set", "Map", "Set" ]

-- | FQ-CTOR-SYM-COLLIDE-1: the datatypes to drop and the symbols they declare.
data DataTouch = DataTouch
  { dtTypes   :: Set.Set Text                -- ^ the closed set of datatype names
  , dtSymType :: Map.Map Text (Set.Set Text) -- ^ printed ctor/tester/selector symbol -> its datatypes
  } deriving (Show, Eq)

-- | Close a set of datatype names under "a declaration with a field whose sort
-- names a type in the set" (the declaration cannot be emitted once that type
-- is dropped), and collect every symbol the closed set declares.
dataTouch :: [FQDataDecl] -> Set.Set Text -> DataTouch
dataTouch ds seed = DataTouch closed symType
  where
    closed = go seed
    go s =
      let s' = Set.union s (Set.fromList
                 [ ddName d | d <- ds, not (ddName d `Set.member` s)
                            , any (sortTouchesData s) (concatMap snd (ddCtors d)) ])
      in if Set.size s' == Set.size s then s else go s'
    symType = Map.fromListWith Set.union
      [ (sym, Set.singleton (ddName d))
      | d <- ds, ddName d `Set.member` closed, (c, flds) <- ddCtors d
      , let cs = fqCtorSym c
      , sym <- cs : ("is$" <> cs) : [ cs <> "_" <> T.pack (show i) | i <- [0 .. length flds - 1] ] ]

-- | Does the sort name a type in the set, at any nesting.
sortTouchesData :: Set.Set Text -> FQSort -> Bool
sortTouchesData s srt = not (Set.null (sortTypes s srt))

sortTypes :: Set.Set Text -> FQSort -> Set.Set Text
sortTypes s srt = case srt of
  FQData n        -> if n `Set.member` s then Set.singleton n else Set.empty
  FQDataApp n as  -> Set.unions ((if n `Set.member` s then Set.singleton n else Set.empty)
                                 : map (sortTypes s) as)
  FQArr k v       -> sortTypes s k `Set.union` sortTypes s v
  _               -> Set.empty

-- | The dropped datatypes whose symbols a predicate names.
predTouchedTypes :: DataTouch -> FQPred -> Set.Set Text
predTouchedTypes dt p = Set.unions
  [ ts | sym <- Set.toList (predSymbols p), Just ts <- [Map.lookup sym (dtSymType dt)] ]

-- | The dropped datatypes a refinement names, through its sort or its predicate.
reftTouchedTypes :: DataTouch -> FQReft -> Set.Set Text
reftTouchedTypes dt r = sortTypes (dtTypes dt) (reftSort r) `Set.union` predTouchedTypes dt (reftPred r)

bindTouchedTypes :: DataTouch -> FQBind -> Set.Set Text
bindTouchedTypes dt b = reftTouchedTypes dt (bindReft b)
  `Set.union` Set.fromList (concat [ Set.toList ts | Just ts <- [Map.lookup (sanitizeFQId (bindName b)) (dtSymType dt)] ])

-- | The dropped datatypes a constraint's closure names: its two refinements and
-- the sort, refinement and name of each environment binder.
constraintTouchedTypes :: DataTouch -> Map.Map FQBindId FQBind -> FQConstraint -> Set.Set Text
constraintTouchedTypes dt bmap c = Set.unions
  ( reftTouchedTypes dt (conLhs c)
  : reftTouchedTypes dt (conRhs c)
  : [ bindTouchedTypes dt b | i <- conEnv c, Just b <- [Map.lookup i bmap] ] )

-- | Drop the datatypes of the set from a file, with every constant, qualifier
-- and bind that names one of them. Constraints are the caller's: it routes
-- their owners. An empty set is the identity.
fqDropData :: DataTouch -> FQFile -> FQFile
fqDropData dt f
  | Set.null (dtTypes dt) = f
  | otherwise = f
      { fqDataDecls  = [ d | d <- fqDataDecls f, not (ddName d `Set.member` dtTypes dt) ]
      , fqConstants  = [ k | k <- fqConstants f
                           , not (any (sortTouchesData (dtTypes dt)) (fqcRet k : fqcArgs k))
                           , not (sanitizeFQId (fqcName k) `Map.member` dtSymType dt) ]
      , fqQualifiers = [ q | q <- fqQualifiers f
                           , not (any (sortTouchesData (dtTypes dt) . snd) (qualParams q))
                           , Set.null (predTouchedTypes dt (qualBody q)) ]
      , fqBinds      = [ b | b <- fqBinds f, Set.null (bindTouchedTypes dt b) ]
      }
