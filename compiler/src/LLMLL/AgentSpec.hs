-- |
-- Module      : LLMLL.AgentSpec
-- Description : Compiler-emitted agent specification for LLM system prompts.
--
-- Reads 'builtinEnv' from TypeCheck and serializes it as a structured spec
-- for inclusion in agent system prompts.  Single source of truth: adding a
-- new builtin to 'builtinEnv' automatically appears in the agent spec.
--
-- v0.3.4: Phase B from agent-prompt-semantics-gap.md
module LLMLL.AgentSpec
  ( -- * Core
    agentSpec
  , agentSpecJSON
  , agentSpecText
    -- * Types
  , AgentSpec(..)
  , BuiltinEntry(..)
  , OperatorEntry(..)
    -- * SPEC-PRE-1
  , builtinPreTable
  ) where

import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as T
import Data.Set (Set)
import qualified Data.Set as Set

import LLMLL.Syntax (Type(..), Name)
import LLMLL.TypeCheck (builtinEnv)

-- ---------------------------------------------------------------------------
-- Data Types
-- ---------------------------------------------------------------------------

-- | Complete agent specification.
data AgentSpec = AgentSpec
  { asVersion    :: Text
  , asBuiltins   :: [BuiltinEntry]
  , asOperators  :: [OperatorEntry]
  } deriving (Show, Eq)

-- | A builtin function entry.
data BuiltinEntry = BuiltinEntry
  { beName     :: Name
  , beParams   :: [(Name, Text)]   -- ^ param name + type label
  , beReturns  :: Text             -- ^ return type label
  , bePre      :: Maybe Text       -- ^ SPEC-PRE-1: the call's pre, if partial
  } deriving (Show, Eq)

-- | An operator entry.
data OperatorEntry = OperatorEntry
  { aoOp      :: Name
  , aoParams  :: [Text]           -- ^ type labels for each operand
  , aoReturns :: Text             -- ^ return type label
  , aoPre     :: Maybe Text       -- ^ SPEC-PRE-1: the call's pre, if partial
  } deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Operator Set
-- ---------------------------------------------------------------------------

-- | All names routed through the operator node / emitOp in codegen.
-- Must match the pattern matches in CodegenHs.emitOp exactly.
operatorNames :: Set Name
operatorNames = Set.fromList
  [ "+", "-", "*", "/", "mod"          -- arithmetic
  , "=", "!=", "<", ">", "<=", ">="    -- comparison
  , "and", "or", "not", "=>", "<=>"     -- logic (IMPL-SUGAR: implication/biconditional)
  ]

-- ---------------------------------------------------------------------------
-- SPEC-PRE-1: the preconditions of the partial builtins
-- ---------------------------------------------------------------------------

-- | The pre of each partial builtin the spec lists, in the
-- 'LLMLL.FixpointEmit.wdSiteText' form @<call> needs <pred>@ (LLMLL.md §13.12,
-- the string-code and bit pres, and @/@ and @mod@). The key set is
-- 'LLMLL.Contracts.clauseGuardedOps' restricted to the names 'agentSpec'
-- prints (@%@ is not in 'builtinEnv'); Spec.hs pins that equality, so a
-- partial builtin added later needs a row here.
builtinPreTable :: Map.Map Name Text
builtinPreTable = Map.fromList $
  [ ("map-get",   "(map-get m k) needs (map-has m k)")
  , ("bytes-get", "(bytes-get b i) needs (and (<= 0 i) (< i (bytes-length b)))")
  , ("bytes-set", "(bytes-set b i v) needs (and (<= 0 i) (< i (bytes-length b)) (<= 0 v) (<= v 255))")
  , ("bytes-make", "(bytes-make n v) needs (and (>= n 0) (<= 0 v) (<= v 255))")
  , ("bytes-slice", "(bytes-slice b s e) needs (and (<= 0 s) (<= s e) (<= e (bytes-length b)))")
  , ("bytes-tabulate", "(bytes-tabulate n gen a1 ... ak) needs (>= n 0), the generator's pre at each index below n, and each generated value in 0..255 (T1, T2, T3 of LLMLL.md 13.12)")
  , ("string-code-at", "(string-code-at s i) needs (and (<= 0 i) (< i (string-length s)))")
  , ("string-from-code", "(string-from-code c) needs (and (<= 0 c) (<= c 1114111) (or (< c 55296) (> c 57343)))")
  , ("unwrap", "(unwrap r) needs (is-ok r)")
  , ("/",   "(/ a d) needs (>= d 1)")
  , ("mod", "(mod a d) needs (>= d 1)")
  ]
  ++ [ (op, "(" <> op <> " a b) needs (and (>= a 0) (>= b 0))") | op <- ["bit-and", "bit-or", "bit-xor"] ]
  ++ [ (op, "(" <> op <> " a k) needs (and (>= a 0) (>= k 0))") | op <- ["bit-shl", "bit-shr"] ]

-- ---------------------------------------------------------------------------
-- Exclusion
-- ---------------------------------------------------------------------------

-- | Capability-gated names excluded from the agent spec.
-- Uses prefix match so new wasi.* functions are automatically excluded.
isExcluded :: Name -> Bool
isExcluded n = "wasi." `T.isPrefixOf` n

-- ---------------------------------------------------------------------------
-- Core Generation
-- ---------------------------------------------------------------------------

-- | Generate the agent spec from builtinEnv.
-- Deterministic: all output is sorted alphabetically.
agentSpec :: AgentSpec
agentSpec = AgentSpec
  { asVersion   = "0.3.5"
  , asBuiltins  = sort' beName  builtinEntries
  , asOperators = sort' aoOp    operatorEntries
  }
  where
    -- Partition builtinEnv into operators and functions
    allEntries = Map.toAscList builtinEnv
    (operatorEntries, builtinEntries) = foldr partition ([], []) allEntries

    partition (name, ty) (ops, fns)
      | isExcluded name = (ops, fns)     -- skip wasi.*
      | name `Set.member` operatorNames = (mkOp name ty : ops, fns)
      | otherwise                       = (ops, mkFn name ty : fns)

    -- BYTES-TABULATE-1: variadic, so its builtinEnv signature (name
    -- membership only) does not describe a call. The row states the call.
    mkFn "bytes-tabulate" _ = BuiltinEntry
      { beName    = "bytes-tabulate"
      , beParams  = [ ("n", "int")
                    , ("gen", "def with post: (T1, …, Tk, int) → int")
                    , ("a1 … ak", "T1 … Tk") ]
      , beReturns = "bytes"
      , bePre     = Map.lookup "bytes-tabulate" builtinPreTable
      }
    mkFn name (TFn params ret) = BuiltinEntry
      { beName    = name
      , beParams  = zipWith (\i t -> (paramName i t, renderType t)) [0 :: Int ..] params
      , beReturns = renderType ret
      , bePre     = Map.lookup name builtinPreTable
      }
    mkFn name ty = BuiltinEntry name [] (renderType ty) (Map.lookup name builtinPreTable)

    mkOp name (TFn params ret) = OperatorEntry
      { aoOp      = name
      , aoParams  = map renderType params
      , aoReturns = renderType ret
      , aoPre     = Map.lookup name builtinPreTable
      }
    mkOp name ty = OperatorEntry name [] (renderType ty) (Map.lookup name builtinPreTable)

    sort' f = sortBy' (\a b -> compare (f a) (f b))

-- | Stable sort by a comparator (not importing Data.List.sortBy to keep deps minimal)
sortBy' :: (a -> a -> Ordering) -> [a] -> [a]
sortBy' _ [] = []
sortBy' cmp (x:xs) = sortBy' cmp lesser ++ [x] ++ sortBy' cmp greater
  where
    lesser  = [y | y <- xs, cmp y x /= GT]
    greater = [y | y <- xs, cmp y x == GT]

-- ---------------------------------------------------------------------------
-- Type Rendering
-- ---------------------------------------------------------------------------

-- | Render a type in polymorphic Haskell-style notation for agent prompts.
renderType :: Type -> Text
renderType TInt            = "int"
renderType TFloat          = "float"
renderType TString         = "string"
renderType TBool           = "bool"
renderType TUnit           = "unit"
renderType (TBytes n)      = "bytes[" <> T.pack (show n) <> "]"
renderType TBytesU         = "bytes"
renderType (TList t)       = "list[" <> renderType t <> "]"
renderType (TMap k v)      = "map[" <> renderType k <> ", " <> renderType v <> "]"
renderType (TResult t e)   = "Result[" <> renderType t <> ", " <> renderType e <> "]"
renderType (TPair a b)     = "(" <> renderType a <> ", " <> renderType b <> ")"
renderType (TFn args ret)  = "(" <> T.intercalate ", " (map renderType args) <> ") → " <> renderType ret
renderType (TPromise t)    = "Promise[" <> renderType t <> "]"
renderType (TDependent _ b _) = renderType b
renderType TDelegationError = "DelegationError"
renderType (TVar n)        = n
renderType (TParam n _)    = n  -- GENERICS-1: a rigid type parameter, by name
renderType (TCustom n)     = n
renderType (TSumType ctors) = T.intercalate " | " (map fst ctors)

-- | Generate a parameter name from index and type.
paramName :: Int -> Type -> Name
paramName _ TString = "s"
paramName _ TInt    = "n"
paramName _ TBool   = "b"
paramName _ (TList _) = "xs"
paramName _ (TResult _ _) = "r"
paramName _ (TVar n) = n
paramName i _ = "x" <> T.pack (show i)

-- ---------------------------------------------------------------------------
-- JSON Output
-- ---------------------------------------------------------------------------

-- | Emit the agent spec as a JSON string.
agentSpecJSON :: Text
agentSpecJSON = T.unlines
  [ "{"
  , "  \"version\": " <> jsonStr (asVersion spec) <> ","
  , "  \"builtins\": ["
  , T.intercalate ",\n" (map emitBuiltinJSON (asBuiltins spec))
  , "  ],"
  , "  \"operators\": ["
  , T.intercalate ",\n" (map emitOpJSON (asOperators spec))
  , "  ],"
  , "  \"constructors\": {"
  , "    \"Result\": {\"variants\": [\"Success\", \"Error\"], \"note\": \"ok(v) → Success, err(e) → Error\"},"
  , "    \"Pair\": {\"variants\": [\"pair\"], \"note\": \"pair(a, b) → (a, b); first(p)/second(p) to project\"}"
  , "  },"
  , "  \"evaluation_model\": \"strict, left-to-right\","
  , "  \"pattern_kinds\": [\"constructor\", \"bind\", \"literal\", \"wildcard\"],"
  , "  \"type_nodes\": ["
  , "    {\"kind\": \"primitive\", \"values\": [\"int\", \"float\", \"string\", \"bool\", \"unit\"]},"
  , "    {\"kind\": \"result\", \"syntax\": \"Result[ok_type, err_type]\"},"
  , "    {\"kind\": \"list\", \"syntax\": \"list[elem_type]\"},"
  , "    {\"kind\": \"pair\", \"syntax\": \"(A, B)\"},"
  , "    {\"kind\": \"fn\", \"syntax\": \"fn [params] → return_type\"}"
  , "  ]"
  , "}"
  ]
  where
    spec = agentSpec

emitBuiltinJSON :: BuiltinEntry -> Text
emitBuiltinJSON e =
  "    {\"name\": " <> jsonStr (beName e)
  <> ", \"params\": [" <> T.intercalate ", " (map fmtParam (beParams e)) <> "]"
  <> ", \"returns\": " <> jsonStr (beReturns e)
  <> maybe "" (\p -> ", \"pre\": " <> jsonStr p) (bePre e) <> "}"
  where
    fmtParam (n, t) = "[" <> jsonStr n <> ", " <> jsonStr t <> "]"

emitOpJSON :: OperatorEntry -> Text
emitOpJSON e =
  "    {\"op\": " <> jsonStr (aoOp e)
  <> ", \"params\": [" <> T.intercalate ", " (map jsonStr (aoParams e)) <> "]"
  <> ", \"returns\": " <> jsonStr (aoReturns e)
  <> maybe "" (\p -> ", \"pre\": " <> jsonStr p) (aoPre e) <> "}"

jsonStr :: Text -> Text
jsonStr t = "\"" <> T.concatMap escape t <> "\""
  where
    escape '"'  = "\\\""
    escape '\\' = "\\\\"
    escape '\n' = "\\n"
    escape c    = T.singleton c

-- ---------------------------------------------------------------------------
-- Text Output (for direct LLM system prompt inclusion)
-- ---------------------------------------------------------------------------

-- | Emit the agent spec as a token-dense text reference.
agentSpecText :: Text
agentSpecText = T.unlines $
  [ "## LLMLL Built-in Functions"
  , ""
  ] ++ map emitBuiltinText (asBuiltins spec) ++
  [ ""
  , "## Operators"
  , ""
  ] ++ map emitOpText (asOperators spec) ++
  [ ""
  , "## Constructors"
  , ""
  , "- Result: Success(value) / Error(err) — use ok(v)/err(e) to construct"
  , "- Pair: pair(a, b) — use first(p)/second(p) to project"
  , ""
  , "## Evaluation Model"
  , ""
  , "Strict, left-to-right. let bindings are sequential."
  , ""
  , "## Pattern Kinds (for match arms)"
  , ""
  , "- constructor: {\"kind\": \"constructor\", \"constructor\": \"Success\", \"sub_patterns\": [{\"kind\": \"bind\", \"name\": \"x\"}]}"
  , "- bind: {\"kind\": \"bind\", \"name\": \"x\"}"
  , "- literal: {\"kind\": \"literal\", \"value\": {\"kind\": \"lit-int\", \"value\": 0}}"
  , "- wildcard: {\"kind\": \"wildcard\"}"
  , ""
  , "## Type Nodes (for JSON-AST)"
  , ""
  , "- Primitive: {\"kind\": \"primitive\", \"name\": \"int\"} (also: float, string, bool, unit)"
  , "- Result: {\"kind\": \"result\", \"ok_type\": ..., \"err_type\": ...}"
  , "- List: {\"kind\": \"list\", \"element_type\": ...}"
  , "- Pair: {\"kind\": \"pair-type\", \"first_type\": ..., \"second_type\": ...}"
  , "- Function: {\"kind\": \"fn-type\", \"param_types\": [...], \"return_type\": ...}"
  ]
  where
    spec = agentSpec

emitBuiltinText :: BuiltinEntry -> Text
emitBuiltinText e =
  let name = beName e
      sig  = T.intercalate " → " (map snd (beParams e) ++ [beReturns e])
      pad  = T.replicate (max 1 (22 - T.length name)) " "
  in name <> pad <> ": " <> sig <> preLine (bePre e)

emitOpText :: OperatorEntry -> Text
emitOpText e =
  let name = aoOp e
      sig  = T.intercalate " → " (aoParams e ++ [aoReturns e])
      pad  = T.replicate (max 1 (22 - T.length name)) " "
  in name <> pad <> ": " <> sig <> preLine (aoPre e)

-- | SPEC-PRE-1: a partial builtin's pre, on a second line under its signature.
preLine :: Maybe Text -> Text
preLine = maybe "" (\p -> "\n" <> T.replicate 24 " " <> "pre: " <> p)
