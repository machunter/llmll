{-# LANGUAGE OverloadedStrings #-}
-- |
-- Module      : LLMLL.CodegenHs
-- Description : Transpile LLMLL AST to Haskell source code (v0.1.2+).
--
-- Replaces the v0.1.1 Rust/LlmllVal emitter in 'LLMLL.Codegen'.
--
-- Generated layout (v0.1.2 — single-module):
--
-- @
--   \<outDir\>/
--     src/
--       Lib.hs       ← all def-logic, types, interfaces, §13 stdlib preamble
--       Main.hs      ← def-main harness (only if SDefMain present)
--       FFI/\<X\>.hs  ← foreign import ccall stubs for c.* imports
--     package.yaml   ← hpack descriptor
-- @
--
-- The multi-module split (Logic.hs, Types.hs, Interfaces.hs, Capabilities.hs)
-- is deferred to v0.2 alongside the module system. See docs/compiler-team-roadmap.md.
module LLMLL.CodegenHs
  ( -- * Entry point
    generateHaskell
  , generateHaskellMulti   -- ^ P3: multi-file entry point
    -- * Result
  , CodegenResult(..)
    -- * Import classification (re-exported for Main.hs)
  , ImportKind(..)
  , classifyImport
    -- * Internals (exported for test coverage)
  , emitExpr
  , emitLit
  , emitApp
  , constraintHsClasses   -- GENERICS-1 (S6): pinned by the preamble coverage test
  , typeParamContext
  , emitOp   -- BUILTIN-BODY-1: lets the test fold separate operator routing from hand-written equations exactly
  , wrap     -- BUILTIN-BODY-1: same purpose, for the generic fallthrough form
  , toHsType
  , hsArg    -- FN-PARAM-PAREN-1
  , HsArgPos(..)
  , mapLlmllPrimType
  , runtimePreamble
    -- * HTTP-GET-1: the one conditional preamble block, its imports, its
    -- package.yaml entries and the predicate that gates all three. Exported so
    -- the WASI-RT completeness fold in Spec.hs can fold over
    -- runtimePreamble ++ httpGetPreamble, and so the dependency names can be
    -- pinned against compiler/generated-deps.txt.
  , httpGetPreamble
  , httpGetImports
  , httpGetDeps
  , usesHttpGet
    -- * LIST-KIND-1 / FS-SIZE-1: the second conditional block (POSIX file
    -- status), gated the same way. It needs `unix` (getSymbolicLinkStatus,
    -- getFileStatus), which only a program that calls wasi.fs.list-kinds or
    -- wasi.fs.size pays for, so every other project stays portable.
  , posixFsPreamble
  , posixFsImports
  , posixFsDeps
  , usesPosixFs
  , emitHole
    -- * Event Log (v0.3.1)
  , emitEventLogPreamble
    -- * Package-name sanitization (BUG-2, v0.14.3 — shared with Main.hs so the
    -- generated executable's on-disk name always matches package.yaml)
  , sanitizePkgName
  , packageNameFor   -- EXAMPLE-BUILD-1
  , mayFail           -- EVAL-ORDER-1: pinned over the Expr grammar and builtinEnv in Spec.hs
  , esResultForcers   -- EVAL-STRICT-1: the builtin result forcers, pinned against builtinEnv in Spec.hs
  , staleCabalFiles   -- BUILD-DIR-REUSE: which .cabal files a rebuild into a used -o dir must remove
  , staleExecutables  -- BUILD-DIR-REUSE: which executables under .stack-work/install/*/*/*/bin it must remove
  , emitStmt
    -- * RESERVED-NAME-1: collision renaming (exported for test coverage)
  , reservedHsNames
  , isReservedHsName
  , buildRenameMap
  , renameStatements
  , spellingLoweredNames   -- aoc-sound1 step 12 (ADV11): pinned against TypeCheck.spelledNames in Spec.hs
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Data.List (nub, intercalate)
import Data.Maybe (catMaybes, isJust)
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map

import LLMLL.Syntax
import LLMLL.Contracts (clauseGuardTag)
import LLMLL.BuildScope (stripModuleQualifiers)
import LLMLL.TypeAdmissibility (buildAliasMap, mentionsNoEq)
import LLMLL.Ffi (ffiPackageModules, FfiEntry(..), ffiEntriesOf, ffiEntryNames, camelName, forcerFor, lowerFfiType, convIn, convOut)
import qualified Data.Set as Set
import LLMLL.Builtin (Builtin(..), spellingLoweredBuiltins, spellingsOf)  -- NAME-RESOLVE-1 A0
import Data.Char (isUpper)

-- ---------------------------------------------------------------------------
-- Result type
-- ---------------------------------------------------------------------------

data CodegenResult = CodegenResult
  { cgHsSource    :: Text            -- ^ src/Lib.hs
  , cgMainHs      :: Maybe Text      -- ^ src/Main.hs (if SDefMain present)
  , cgPackageYaml :: Text            -- ^ package.yaml
  , cgStackYaml   :: Text            -- ^ stack.yaml (resolver pin)
  , cgFfiModHs    :: Maybe Text      -- ^ src/FFI.hs re-export hub (if c.* present)
  , cgFfiFiles    :: [(Text, Text)]  -- ^ [(ModuleName, src/FFI/Name.hs)]
  , cgModuleName  :: Text
  , cgWarnings    :: [Text]
  } deriving (Show, Eq)

-- ---------------------------------------------------------------------------
-- Import classification
-- ---------------------------------------------------------------------------

data ImportKind
  = HackageImport Text   -- ^ haskell.<pkg> → import qualified Data.<Pkg>
  | CLibImport    Text   -- ^ c.<lib>       → foreign import ccall stubs
  | WasiImport           -- ^ wasi.*        → stdlib preamble handles it
  | UnknownImport
  deriving (Show, Eq)

classifyImport :: Import -> ImportKind
classifyImport imp
  | "haskell." `T.isPrefixOf` path = HackageImport (T.drop 8 path)
  | "c."       `T.isPrefixOf` path = CLibImport    (T.drop 2 path)
  | "wasi."    `T.isPrefixOf` path = WasiImport
  | otherwise                      = UnknownImport
  where path = importPath imp

-- ---------------------------------------------------------------------------
-- Entry point
-- ---------------------------------------------------------------------------

generateHaskell :: Text -> [Statement] -> CodegenResult
generateHaskell modName stmts0 =
  -- RESERVED-NAME-1: rename every user-bound name whose Haskell form collides
  -- with a generated or imported name, once, before any emitter runs. An
  -- empty map (no collision) leaves the statements untouched.
  let renameMap = buildRenameMap stmts0
      stmts     = renameStatements renameMap stmts0
      srcOf     = Map.fromList [ (new, toHsIdent old) | (old, new) <- Map.toList renameMap ]
      imports   = [imp | SImport imp <- stmts]
      hackageMs = nub [pkg | imp <- imports, HackageImport pkg <- [classifyImport imp]]
      cLibs     = nub [lib | imp <- imports, CLibImport lib   <- [classifyImport imp]]
      hasFfi    = not (null cLibs)
      hasMain   = any isDefMain stmts

      -- HTTP-GET-1. One predicate, computed ONCE and threaded to the three
      -- places that must agree: the imports, the preamble splice and the
      -- package.yaml entries. generateHaskellMulti concatenates every module's
      -- statements before calling here, so a call in an imported module is seen.
      httpGet   = usesHttpGet stmts
      -- LIST-KIND-1 / FS-SIZE-1. Same single-predicate discipline as httpGet
      -- above.
      posixFs = usesPosixFs stmts

      -- CTOR-FN-FIELD-1: the user sum types that hold a function, Command or
      -- Promise somewhere. GHC cannot derive Eq or Show for them, so they are
      -- emitted with no deriving clause; `check` refuses = on them
      -- (equality-undefined). Computed over the whole program, which for a
      -- multi-module build is every module's statements (generateHaskellMulti).
      noEq      = let am = buildAliasMap stmts
                  in Set.fromList [ n | STypeDef n body@(TSumType _) <- stmts, mentionsNoEq am body ]
      -- FFI-TIER1-1 (D1): one forced, typed binding per haskell.* interface
      -- entry, read from the statements BEFORE the rename (the camel-cased
      -- Haskell export name comes from the LLMLL name) and named by the map.
      ffiLines  = emitFfiBindings renameMap stmts0
      libHs     = emitLibHs modName hackageMs httpGet posixFs srcOf noEq ffiLines stmts
      mainHs    = if hasMain then Just (emitMainHs modName stmts) else Nothing
      pkgYaml   = emitPackageYaml modName hasMain httpGet posixFs hackageMs
      ffiMod    = if hasFfi then Just (emitFfiModHs cLibs) else Nothing
      ffiFiles  = [(toHsModName lib, emitFfiStub lib imports) | lib <- cLibs]
      warnings  = concatMap stmtWarnings stmts
  in CodegenResult
       { cgHsSource    = libHs
       , cgMainHs      = mainHs
       , cgPackageYaml = pkgYaml
       , cgStackYaml   = emitStackYaml
       , cgFfiModHs    = ffiMod
       , cgFfiFiles    = ffiFiles
       , cgModuleName  = modName
       , cgWarnings    = warnings
       }

-- | P3: Multi-file entry point.
-- Takes the topologically-ordered list of imported ModuleEnvs (dependencies first,
-- produced by topoSortedEnvs in Module.hs) and the entry-point statement list.
-- Concatenates all imported module statements before the entry-point statements
-- so the generated Lib.hs contains the full transitive closure of definitions.
generateHaskellMulti :: Text -> [ModuleEnv] -> [Statement] -> CodegenResult
generateHaskellMulti modName importedEnvs entryStmts =
  -- importedEnvs are already in post-order (deps before dependents).
  -- De-duplicate SImport nodes: the consolidated stmts list needs imports
  -- from all modules for hackage/c-lib header generation, but duplicate
  -- SImport nodes are harmless since emitStmt produces "" for them.
  --
  -- XMOD-SCOPE R3: a qualified value name ('lib.f', 'lib.Ran') is emitted as
  -- its bare Haskell name. The checker accepted it only for a direct import
  -- that exports it, and R1 makes the bare name unique in this one Lib.hs, so
  -- dropping the qualifier cannot capture another declaration; a local binder
  -- of the bare name is renamed where it would capture (H4). The AST keeps
  -- the qualified name up to this point, because the verifier's contract key
  -- and the evidence key read it.
  let paths    = Set.fromList (map mePath importedEnvs)
      allStmts = stripModuleQualifiers paths
                   (concatMap meStatements importedEnvs ++ entryStmts)
  in generateHaskell modName allStmts


isDefMain :: Statement -> Bool
isDefMain SDefMain{} = True
isDefMain _          = False

-- ---------------------------------------------------------------------------
-- src/Lib.hs
-- ---------------------------------------------------------------------------


-- | Compute a Prelude hiding clause for any LLMLL type names that clash with Prelude exports.
preludeClashes :: [Text]
preludeClashes = ["Word", "Map"]  -- extend if needed

preludeHiding :: Text
preludeHiding
  | null preludeClashes = "import Prelude"
  | otherwise = "import Prelude hiding (" <> T.intercalate ", " preludeClashes <> ")"

emitLibHs :: Text -> [Text] -> Bool -> Bool -> Map Text Text -> Set.Set Name -> [Text] -> [Statement] -> Text
emitLibHs _modName hackagePkgs httpGet posixFs srcOf noEq ffiLines stmts = T.unlines $
  [ "{-# LANGUAGE ScopedTypeVariables #-}"
  -- AMBIG-TVAR-1 (docs/design/ambig-tvar-1-proposal.md): a type that nothing
  -- fixes and that carries only Eq, Ord or Show, such as the element type of a
  -- compared or sorted (list-empty), is instantiated at (). No value of it
  -- exists at run time, so the instance cannot change the result. A program
  -- that GHC defaults already (a numeric class) keeps its type: neither () nor
  -- [] has a numeric instance. Every emitted module carries this pragma.
  , "{-# LANGUAGE ExtendedDefaultRules #-}"
  -- EVAL-STRICT-1: bindings and arguments are forced with bang patterns.
  , "{-# LANGUAGE BangPatterns #-}"
  , "{-# OPTIONS_GHC -Wno-overlapping-patterns #-}"  -- suppress spurious warnings from generated catch-all arms
  , "-- Generated by LLMLL compiler v0.1.3 (Haskell backend)"
  , "-- DO NOT EDIT — regenerate with `llmll build`"
  , "module Lib where"
  , ""
  , preludeHiding
  ] ++
  -- Hackage imports from haskell.* declarations
  map hackageImportLine hackagePkgs ++
  -- `sort` normalises wasi_fs_list's output. listDirectory's order is
  -- filesystem-dependent, so without it the same program on the same inputs
  -- produces a different event log on a different machine and `llmll replay`
  -- reports divergence the program did not cause.
  [ "import Data.List (isPrefixOf, intercalate, nub, sort, foldl')"
  , "import Data.Char (ord, chr)"
  , "import qualified Data.Map.Strict as Map"
  -- FS-ENCODING-1: hSetEncoding + utf8 + hGetContents pin the fs text bodies to
  -- UTF-8 instead of the ambient locale. Measured: under a POSIX locale a READ
  -- of a valid UTF-8 file fails on the lead byte (0xC2 for U+00A7) and a WRITE
  -- of any non-ASCII string fails to encode, both surfacing as a spurious RErr
  -- on input the program was right about.
  , "import System.IO (hPutStr, hPutStrLn, stderr, openFile, hClose, IOMode(..)"
  , "                 , hSetEncoding, utf8, hGetContents)"
  , "import Test.QuickCheck (quickCheck, property)"
  , "import qualified Control.Concurrent.Async as Async"
  , "import Control.Exception (try, evaluate, onException, SomeException, IOException, bracket)"
  , "-- REGEX-ASYNC-1: qualified, so the import reserves no user name."
  , "import qualified Control.Exception as LExc"
  -- EFFECT-RESP: the response slot is an IORef built once at load time with
  -- unsafePerformIO (already imported below for regex-match).
  , "import Data.IORef (IORef, newIORef, readIORef, writeIORef)"
  -- WASI-RT: wasi_fs_delete's totality guard needs doesFileExist/removeFile,
  -- and `when` to make the guard a no-op rather than an exception on a
  -- missing path. `evaluate` (above) is what keeps wasi_fs_read from being
  -- a lazy no-op; it was already in scope.
  -- listDirectory, not getDirectoryContents: it already omits "." and "..",
  -- so the exclusion is a property of the primitive rather than a filter that
  -- would need its own test.
  -- FS-RMDIR-1 adds doesDirectoryExist and removeDirectory. removeDirectory,
  -- NOT removeDirectoryRecursive: the empty-only restriction is a property of
  -- the primitive chosen here, so widening it later is an edit a reviewer can
  -- see rather than a flag someone flips.
  -- FS-STAT-1 / FS-EXISTS-1 add getModificationTime and pathIsSymbolicLink.
  -- Both are in `directory`, already a dependency.
  , "import System.Directory (doesFileExist, doesDirectoryExist, removeFile, removeDirectory, listDirectory, createDirectoryIfMissing, copyFile, getModificationTime, pathIsSymbolicLink)"
  -- FS-STAT-1 / FS-EXISTS-1. The shared probe classifies getModificationTime's
  -- failure three ways using `base` alone. NOT `unix`: Rev 2 chose base
  -- classification so the operations carry no POSIX-only restriction.
  , "import System.IO.Error (isDoesNotExistError, catchIOError)"
  -- FS-STAT-1. An age is a difference of two wall-clock readings.
  , "import Data.Time.Clock (UTCTime, getCurrentTime, diffUTCTime)"
  , "import Control.Monad (when)"
  , "import Data.Bits (xor)"
  , "import Data.Word (Word8)"
  -- REGEX-CAPTURE-1 / REGEX-CASE-1: qualified, so no name these modules export
  -- joins the unqualified scope a user name can collide with (RESERVED-NAME-1's
  -- hsImportedNames stays as it was). Data.Foldable's toList reads a MatchText,
  -- which is a base Array, so the generated project needs no `array` entry.
  , "import qualified Text.Regex.TDFA as LRX"
  , "import qualified Data.Char as LChar"
  , "import qualified Data.Foldable as LFold"
  -- LIST-SORT-1: sort and sortOn, qualified on the same rule, so sortOn does
  -- not join the unqualified scope.
  , "import qualified Data.List as LList"
  -- BITWISE-1: qualified on the same rule (.&., .|., shiftL and shiftR stay out
  -- of the unqualified scope).
  , "import qualified Data.Bits as LBits"
  , "import System.IO.Unsafe (unsafePerformIO)"
  -- STR-INDEX-LINEAR-1: string_char_at / string_slice read a cached array past
  -- index 32. All three are base modules and all three are qualified, so no
  -- name joins the unqualified scope a user name can collide with, and the
  -- generated project needs no package.yaml entry (GHC.Arr, not `array`).
  , "import qualified GHC.Arr as LArr"
  , "import qualified System.Mem.StableName as LSN"
  , "import qualified Data.IORef as LRef"
  -- EVAL-ORDER-1: pseq, qualified on the same rule. In base.
  , "import qualified GHC.Conc as LConc"
  -- CAP-PROC Phase 2. All four bodies are unconditional, so runtimePreamble
  -- stays a top-level CAF and the WASI-RT completeness guard in Spec.hs can
  -- keep folding over it without knowing the program's import set. The cost is
  -- three package.yaml entries (process, cryptohash-sha256, bytestring), all
  -- three already compiler dependencies, so the LTS snapshot is cached and the
  -- generated-project closure moves 31 -> 33 packages (measured, lts-22.43).
  , "import qualified System.Process as P"
  , "import System.Exit (ExitCode(..))"
  -- PROC-BOUNDARY-1: wasi_proc_args's body. Unconditional like the CAP-PROC
  -- Phase 2 bodies above, so runtimePreamble stays a top-level CAF the WASI-RT
  -- completeness fold can walk without knowing the program's import set. base
  -- only; no package.yaml entry is owed and the generated closure does not move.
  -- lookupEnv is ENV-READ-1's. It is the Maybe-returning lookup, NOT getEnv,
  -- and the difference is the whole point: getEnv throws on an unset name, and
  -- an unset name must arrive as RErr rather than as an exception.
  , "import System.Environment (getArgs, lookupEnv, getEnvironment)"
  , "import System.Timeout (timeout)"
  , "import GHC.Clock (getMonotonicTimeNSec)"
  , "import qualified Data.ByteString as BS"
  -- BYTES-READ-1 / BYTES-WRITE-1: hIsClosed and the stdin/stdout handles for
  -- the byte stdio bodies. Qualified, so the import reserves no user name.
  , "import qualified System.IO as LIO"
  , "import qualified Crypto.Hash.SHA256 as SHA256"
  , "import Numeric (showHex)"
  ] ++
  -- HTTP-GET-1. The imports, the preamble body and the package.yaml entries are
  -- all conditional on the SAME predicate (usesHttpGet, computed once in
  -- generateHaskell). An unconditional import with a conditional dependency
  -- would not compile for every other program.
  (if httpGet then httpGetImports else []) ++
  (if posixFs then posixFsImports else []) ++
  [ ""
  , "-- ---------------------------------------------------------------------------"
  , "-- §13 Runtime Preamble — always in scope"
  , "-- ---------------------------------------------------------------------------"
  , ""
  ] ++
  runtimePreamble ++
  -- HTTP-GET-1. The one preamble block that is NOT part of the runtimePreamble
  -- CAF, because its body needs http-client, which only a program that calls
  -- wasi.http.get pays for. The WASI-RT completeness fold in Spec.hs folds over
  -- runtimePreamble ++ httpGetPreamble, so the name stays covered.
  (if httpGet then httpGetPreamble else []) ++
  (if posixFs then posixFsPreamble else []) ++
  [ ""
  , "-- ---------------------------------------------------------------------------"
  , "-- Program"
  , "-- ---------------------------------------------------------------------------"
  , ""
  ] ++
  map (emitStmtRenamed srcOf noEq) (filter (not . isDefMain) stmts) ++
  -- FFI-TIER1-1: the bindings are the LAST block, so their LINE pragmas need
  -- no pragma after them returning attribution to Lib.hs.
  ffiLines

-- | FFI-TIER1-1 (D1): the haskell.* interface bindings. Each is eta-expanded
-- to its parameters, calls the export by its qualified Haskell name, and wraps
-- the result in 'llmll_full' with the forcer for its type, so a bottom inside
-- a library result surfaces where the result is first demanded (EVAL-STRICT-1).
-- A LINE pragma before each of the two lines makes GHC report a missing export
-- or a type the export does not instantiate at the .llmll import line (D7). An
-- import read from JSON-AST has no line, and gets a comment instead. Identical
-- entries from two modules give one binding (D6).
--
-- FFI-CALLBACK-LAZY-1: a library may call an LLMLL function with an argument it
-- has not evaluated, so a function-typed parameter is passed in a wrapper that
-- evaluates each argument, left to right, before the call (LLMLL.md §4.7). The
-- wrapper has exactly the parameters the LLMLL type lists. Haskell does not
-- separate @(fn [a b] -> (fn [x] -> c))@ from a function of three arguments,
-- and with a third parameter the evaluation would wait for @x@.
-- For the same reason the library can call the function that a callback
-- returned: @foldr@ does, when its callback is declared as
-- @(fn [a] -> (fn [b] -> c))@. So a returned function gets a wrapper of its own,
-- at every nesting. The binding cannot tell this case from a returned function
-- the library only passes on, such as a function accumulator, and wraps both.
-- A callback that returns its function accumulator unchanged therefore adds one
-- wrapper at each step, and a call of the last one runs through them all.
-- The outermost constructor is enough, and a full forcer would make a fold that
-- builds a list quadratic: each callback argument an entry can declare has a
-- type variable for its type in the export, so the library can only pass on a
-- value LLMLL built, and the WHNF of such a value is a full value
-- (EVAL-STRICT-1). A new package in 'ffiPackageModules', or a boundary type
-- allowed inside a function type, can make that false: see the comment there.
emitFfiBindings :: Map Name Text -> [Statement] -> [Text]
emitFfiBindings renameMap stmts = case entries of
  [] -> []
  es -> [ "", "-- haskell.* interface bindings (FFI-TIER1-1)" ] ++ ffiForcers ++ concatMap bind es
  where
    -- The forcers 'forcerFor' names beyond the preamble's. Emitted only with
    -- a binding, so a program with no haskell.* interface is byte-identical.
    -- Data.Map.Strict forces values to WHNF only, so a nested structure inside
    -- a value still needs the walk.
    ffiForcers =
      [ "llmll_uM :: (k -> ()) -> (v -> ()) -> Map.Map k v -> ()"
      , "llmll_uM rk rv m = Map.foldrWithKey (\\k v acc -> rk k `seq` rv v `seq` acc) () m"
      , ""
      , "llmll_uP2 :: (a -> ()) -> (b -> ()) -> (a, b) -> ()"
      , "llmll_uP2 ra rb (a, b) = ra a `seq` rb b"
      , ""
      , "llmll_uEi :: (e -> ()) -> (t -> ()) -> Either e t -> ()"
      , "llmll_uEi re _ (Left e) = re e"
      , "llmll_uEi _ rt (Right t) = rt t"
      , "" ]
    entries = nubOn (\e -> (feName e, fePackage e, feType e)) (ffiEntriesOf stmts)
    nubOn f = go []
      where go _ [] = []
            go seen (x:xs) | f x `elem` seen = go seen xs
                           | otherwise       = x : go (f x : seen) xs
    bind e =
      let hsN      = Map.findWithDefault (toHsIdent (feName e)) (feName e) renameMap
          (ps, r)  = case feType e of
                       TFn as r' -> (as, r')
                       t         -> ([], t)
          args     = [ "a" <> T.pack (show i) | i <- [1 .. length ps] ]
          lhsArgs  = case feType e of
                       TFn [] _ -> ["_"]
                       _        -> args
          -- FFI-CONV-1 (D10): convert each argument in and the result out; an
          -- id converter emits nothing, so an entry with no boundary type is
          -- the plain Rev 2 binding. The signature and the forcer read the
          -- LOWERED type, the type the program sees.
          -- A function type has no converter, so the wrapper replaces none.
          argIn (TFn cs cr, a) = callbackIn 1 cs cr a
          argIn (p, a) = maybe a (\c -> "(" <> c <> " " <> a <> ")") (convIn p)
          call0    = T.unwords ((feModule e <> "." <> camelName (feName e)) : map argIn (zip ps args))
          call     = maybe call0 (\c -> c <> " (" <> call0 <> ")") (convOut r)
          sig      = hsN <> " :: " <> toHsType (lowerFfiType (feType e))
          defn     = T.unwords (hsN : lhsArgs) <> " = llmll_full " <> forcerFor (lowerFfiType r) <> " (" <> call <> ")"
          pragma   = case feSrc e of
                       Just (f, l) -> ["{-# LINE " <> T.pack (show l) <> " " <> hsString f <> " #-}"]
                       Nothing     -> []
          note     = case feSrc e of
                       Just _  -> ""
                       Nothing -> " (no source line: read from JSON-AST)"
      in ("-- haskell." <> fePackage e <> " interface entry " <> feName e <> note)
         : pragma ++ [sig] ++ pragma ++ [defn]
    -- FFI-CALLBACK-LAZY-1: the wrapper of the function f, of type
    -- @(fn ps -> res)@; a zero-parameter function takes one unit argument. The
    -- bangs let GHC keep the arguments unboxed; pseq is what promises the order.
    -- k numbers the first name, so that nested wrappers do not reuse one.
    callbackIn :: Int -> [Type] -> Type -> Text -> Text
    callbackIn k ps res f =
      let k'   = k + max 1 (length ps)
          var  = ("c" <>) . T.pack . show
          cs   = map var [k .. k' - 1]
          call = T.unwords (f : cs)
          body = case res of
            TFn qs res' -> "case " <> call <> " of { !" <> var k' <> " -> "
                           <> callbackIn (k' + 1) qs res' (var k') <> " }"
            _           -> call
      in "(\\ " <> T.unwords (map ("!" <>) cs) <> " -> "
         <> T.concat (map (<> " `LConc.pseq` ") cs) <> body <> ")"
    hsString f = "\"" <> T.concatMap esc (T.pack f) <> "\""
    esc '"'  = "\\\""
    esc '\\' = "\\\\"
    esc c    = T.singleton c

-- | Map haskell.<pkg> short names to their actual Haskell module paths.
-- Unknown packages fall back to capitalize-and-join.
hackageModuleMap :: Map Text Text
hackageModuleMap = ffiPackageModules  -- FFI-TIER1-1: one table, shared with the checker (D5)

-- | RESERVED-NAME-1 residue (1): qualified, so the module's exports cannot
-- collide with a user name or with the runtime preamble's own uses of
-- Prelude names (Data.Map.Strict.map, Data.Text.elem). No LLMLL program can
-- name an unqualified export, so nothing reachable is lost.
hackageImportLine :: Text -> Text
hackageImportLine pkg =
  case Map.lookup pkg hackageModuleMap of
    Just modPath -> "import qualified " <> modPath
    Nothing      -> "import qualified " <> pkgToModule pkg  -- fallback: capitalize segments
  where
    pkgToModule p = T.intercalate "." (map capitalise (T.splitOn "." p))
    capitalise t  = case T.uncons t of
      Nothing     -> t
      Just (c,rest) -> T.singleton (toUpper c) <> rest
    toUpper c
      | c >= 'a' && c <= 'z' = toEnum (fromEnum c - 32)
      | otherwise             = c

-- ---------------------------------------------------------------------------
-- §13 Runtime Preamble
-- ---------------------------------------------------------------------------

runtimePreamble :: [Text]
runtimePreamble =
  [ "-- EVAL-STRICT-1. LLMLL is call-by-value. Codegen keeps one invariant: the"
  , "-- WHNF of every term it builds is a full value. Arguments, let bindings and"
  , "-- do steps are forced to WHNF; a builtin whose result is a structure is"
  , "-- wrapped at its call site in llmll_full with the forcer for its result type,"
  , "-- so the structure is built once, fully. A forcer returns () after forcing."
  , "llmll_uW :: a -> ()"
  , "llmll_uW x = x `seq` ()"
  , ""
  , "llmll_uL :: (a -> ()) -> [a] -> ()"
  , "llmll_uL _ []     = ()"
  , "llmll_uL r (y:ys) = r y `seq` llmll_uL r ys"
  , ""
  , "llmll_uS :: [a] -> ()"
  , "llmll_uS = llmll_uL llmll_uW"
  , ""
  , "llmll_uE :: (a -> ()) -> Either String a -> ()"
  , "llmll_uE _ (Left m)  = llmll_uS m"
  , "llmll_uE r (Right v) = r v"
  , ""
  , "llmll_full :: (a -> ()) -> a -> a"
  , "llmll_full r x = r x `seq` x"
  , ""
  , "-- §13.4 Pair"
  , "llmll_pair :: a -> b -> (a, b)"
  , "llmll_pair a b = (a, b)"
  , ""
  , "-- §13.5 List"
  , "list_empty :: [a]"
  , "list_empty = []"
  , ""
  , "list_append :: [a] -> a -> [a]"
  , "list_append xs x = xs ++ [x]"
  , ""
  , "list_prepend :: a -> [a] -> [a]"
  , "list_prepend = (:)"
  , ""
  , "list_contains :: Eq a => [a] -> a -> Bool"
  , "list_contains = flip elem"
  , ""
  , "list_length :: [a] -> Int"
  , "list_length = length"
  , ""
  , "list_head :: [a] -> Either String a"
  , "list_head []    = Left \"list_head: empty list\""
  , "list_head (x:_) = Right x"
  , ""
  , "list_tail :: [a] -> Either String [a]"
  , "list_tail []     = Left \"list_tail: empty list\""
  , "list_tail (_:xs) = Right xs"
  , ""
  , "list_map :: [a] -> (a -> b) -> [b]"
  , "list_map = flip map"
  , ""
  , "list_filter :: [a] -> (a -> Bool) -> [a]"
  , "list_filter = flip filter"
  , ""
  , "list_fold :: [a] -> b -> (b -> a -> b) -> b"
  -- EVAL-STRICT-1: foldl' evaluates each accumulator, so a callback call whose
  -- result the next call discards is still evaluated, as call-by-value requires.
  , "list_fold xs acc f = foldl' f acc xs"
  , ""
  , "-- INT-INDEX-WRAP-1: the index is the unbounded int. It is compared first and"
  , "-- narrowed only once it lies inside the list, where fromInteger is exact; a"
  , "-- narrowing seam used to wrap 2^64 to 0. The message names the true index."
  , "list_nth :: [a] -> Integer -> Either String a"
  , "list_nth xs i"
  , "  | i < 0 || i >= toInteger (length xs) = Left (\"list_nth: index \" ++ show i ++ \" out of range\")"
  , "  | otherwise                           = Right (xs !! fromInteger i)"
  , ""
  , "range :: Integer -> Integer -> [Integer]"  -- LT-INT (v0.11): Class B value-shape
  , "range from to = [from .. to - 1]"
  , ""
  -- LIST-SORT-1. Ord on Integer, String (code points), Bool (False < True)
  -- and tuples (lexicographic) IS the order on O, so the derived instances
  -- carry the spec. sortOn computes each key once and is stable.
  , "list_sort :: Ord a => [a] -> [a]"
  , "list_sort = LList.sort"
  , ""
  , "list_sort_by :: Ord k => [a] -> (a -> k) -> [a]"
  , "list_sort_by xs key = LList.sortOn key xs"
  , ""
  , "list_reverse :: [a] -> [a]"
  , "list_reverse = reverse"
  , ""
  , "-- §13.12 Bytes / map operations (Lever A stage A0)."
  , "-- Builtin contracts fire here as runtime assertions (the §5.3.4 backstop);"
  , "-- verify-time discharge of the same obligations is stage A1/A2."
  -- BYTES-UNSIZED-1: the class, both instances, the three dispatching names and
  -- the nine new operations. A verbatim copy of the LLMLL.RuntimePure blocks
  -- (PBT-EVAL-PARITY-1 checks it line for line); the list instance holds the
  -- v0.39.0 [Word8] bodies, and bytes_length / bytes_get / bytes_set stay
  -- top-level names, so emitApp and build-smoke see them where they were.
  , "-- BYTES-UNSIZED-1 (byte-io-proposal Part 4). bytes[n] lowers to [Word8] and"
  , "-- bytes to a strict ByteString; one class gives both the three operations, so"
  , "-- codegen emits one name per operation. The list instance holds the v0.39.0"
  , "-- [Word8] bodies unchanged (a [w] head keeps it Haskell 2010; bytes[n] only"
  , "-- ever reaches it at Word8). llmll_uB forces a result; llmll_bytesLabel names"
  , "-- the value in a clause message."
  , "class LlmllBytes b where"
  , "  llmll_bytesLength :: b -> Int"
  , "  llmll_bytesGet    :: b -> Integer -> Integer"
  , "  llmll_bytesSet    :: b -> Integer -> Integer -> b"
  , "  llmll_uB          :: b -> ()"
  , "  llmll_bytesLabel  :: b -> String"
  , ""
  , "instance Integral w => LlmllBytes [w] where"
  , "  llmll_bytesLength = length"
  , "  llmll_bytesGet b i"
  , "    | i < 0 || i >= toInteger (length b) = error (\"bytes-get: pre-condition failed: index \" ++ show i ++ \" out of bounds for bytes[\" ++ show (length b) ++ \"]\")"
  , "    | otherwise                          = fromIntegral (b !! fromInteger i)"
  , "  llmll_bytesSet b i v"
  , "    | i < 0 || i >= toInteger (length b) = error (\"bytes-set: pre-condition failed: index \" ++ show i ++ \" out of bounds for bytes[\" ++ show (length b) ++ \"]\")"
  , "    | v < 0 || v > 255                   = error (\"bytes-set: pre-condition failed: value \" ++ show v ++ \" outside byte range 0..255\")"
  , "    | otherwise                          = let k = fromInteger i in take k b ++ [fromIntegral v] ++ drop (k + 1) b"
  , "  llmll_uB = llmll_uS"
  , "  llmll_bytesLabel b = \"bytes[\" ++ show (length b) ++ \"]\""
  , ""
  , "-- The index is the unbounded int, compared before it is narrowed"
  , "-- (INT-INDEX-WRAP-1), so 2^64 + 1 is out of bounds, not index 1."
  , "instance LlmllBytes BS.ByteString where"
  , "  llmll_bytesLength = BS.length"
  , "  llmll_bytesGet b i"
  , "    | i < 0 || i >= toInteger (BS.length b) = error (\"bytes-get: pre-condition failed: index \" ++ show i ++ \" out of bounds for bytes of length \" ++ show (BS.length b))"
  , "    | otherwise                             = toInteger (BS.index b (fromInteger i))"
  , "  llmll_bytesSet b i v"
  , "    | i < 0 || i >= toInteger (BS.length b) = error (\"bytes-set: pre-condition failed: index \" ++ show i ++ \" out of bounds for bytes of length \" ++ show (BS.length b))"
  , "    | v < 0 || v > 255                      = error (\"bytes-set: pre-condition failed: value \" ++ show v ++ \" outside byte range 0..255\")"
  , "    | otherwise                             = let k = fromInteger i in BS.concat [BS.take k b, BS.singleton (fromInteger v), BS.drop (k + 1) b]"
  , "  llmll_uB b = b `seq` ()"
  , "  llmll_bytesLabel b = \"bytes of length \" ++ show (BS.length b)"
  , ""
  , "bytes_length :: LlmllBytes b => b -> Int"
  , "bytes_length = llmll_bytesLength"
  , ""
  , "bytes_get :: LlmllBytes b => b -> Integer -> Integer"
  , "bytes_get = llmll_bytesGet"
  , ""
  , "bytes_set :: LlmllBytes b => b -> Integer -> Integer -> b"
  , "bytes_set = llmll_bytesSet"
  , ""
  , "-- The length comes first. A length past the Int range stops rather than wraps."
  , "bytes_make :: Integer -> Integer -> BS.ByteString"
  , "bytes_make n v"
  , "  | n < 0                           = error (\"bytes-make: pre-condition failed: length \" ++ show n ++ \" is negative\")"
  , "  | v < 0 || v > 255                = error (\"bytes-make: pre-condition failed: value \" ++ show v ++ \" outside byte range 0..255\")"
  , "  | n > toInteger (maxBound :: Int) = error (\"bytes-make: length \" ++ show n ++ \" is too large to represent\")"
  , "  | otherwise                       = BS.replicate (fromInteger n) (fromInteger v)"
  , ""
  , "-- BYTES-TABULATE-1. Byte i is f i, for i from 0 in order, filled into one buffer."
  , "-- The length guards come first; a value outside 0..255 stops before it is narrowed."
  , "bytes_tabulate :: Integer -> (Integer -> Integer) -> BS.ByteString"
  , "bytes_tabulate n f"
  , "  | n < 0                           = error (\"bytes-tabulate: pre-condition failed: length \" ++ show n ++ \" is negative\")"
  , "  | n > toInteger (maxBound :: Int) = error (\"bytes-tabulate: length \" ++ show n ++ \" is too large to represent\")"
  , "  | otherwise                       = fst (BS.unfoldrN (fromInteger n) step 0)"
  , "  where"
  , "    step i = let v = f i in"
  , "      if v < 0 || v > 255"
  , "        then error (\"bytes-tabulate: generator value \" ++ show v ++ \" at index \" ++ show i ++ \" outside byte range 0..255\")"
  , "        else Just (fromInteger v, i + 1)"
  , ""
  , "-- The half-open range [s, e). A pre, not a clamp: an offset error stops here."
  , "bytes_slice :: BS.ByteString -> Integer -> Integer -> BS.ByteString"
  , "bytes_slice b s e"
  , "  | s < 0 || s > e || e > toInteger (BS.length b) = error (\"bytes-slice: pre-condition failed: range [\" ++ show s ++ \", \" ++ show e ++ \") outside bytes of length \" ++ show (BS.length b))"
  , "  | otherwise                                     = BS.take (fromInteger (e - s)) (BS.drop (fromInteger s) b)"
  , ""
  , "bytes_concat :: BS.ByteString -> BS.ByteString -> BS.ByteString"
  , "bytes_concat a b = BS.append a b"
  , ""
  , "bytes_concat_many :: [BS.ByteString] -> BS.ByteString"
  , "bytes_concat_many = BS.concat"
  , ""
  , "bytes_to_list :: BS.ByteString -> [Integer]"
  , "bytes_to_list b = map toInteger (BS.unpack b)"
  , ""
  , "bytes_widen :: [Word8] -> BS.ByteString"
  , "bytes_widen = BS.pack"
  , ""
  , "-- Error k: k is the index of the first element outside 0..255."
  , "bytes_from_list :: [Integer] -> Either Integer BS.ByteString"
  , "bytes_from_list xs = case [ k | (k, x) <- zip [0 ..] xs, x < 0 || x > 255 ] of"
  , "  (k : _) -> Left k"
  , "  []      -> Right (BS.pack (map fromInteger xs))"
  , ""
  , "-- UTF-8. A lone surrogate U+DC80..U+DCFF is the byte GHC could not decode in"
  , "-- argv or a directory name, so it maps back to that one byte; any other lone"
  , "-- surrogate encodes as U+FFFD. Each code point gives 1 to 4 bytes."
  , "bytes_from_string :: String -> BS.ByteString"
  , "bytes_from_string s = BS.pack (concatMap llmll_utf8Enc s)"
  , ""
  , "llmll_utf8Enc :: Char -> [Word8]"
  , "llmll_utf8Enc ch"
  , "  | c >= 0xDC80 && c <= 0xDCFF = [fromIntegral (c - 0xDC00)]"
  , "  | c >= 0xD800 && c <= 0xDFFF = [0xEF, 0xBF, 0xBD]"
  , "  | c < 0x80                   = [fromIntegral c]"
  , "  | c < 0x800                  = [fromIntegral (0xC0 + c `div` 64), fromIntegral (0x80 + c `mod` 64)]"
  , "  | c < 0x10000                = [fromIntegral (0xE0 + c `div` 4096), fromIntegral (0x80 + (c `div` 64) `mod` 64), fromIntegral (0x80 + c `mod` 64)]"
  , "  | otherwise                  = [fromIntegral (0xF0 + c `div` 262144), fromIntegral (0x80 + (c `div` 4096) `mod` 64), fromIntegral (0x80 + (c `div` 64) `mod` 64), fromIntegral (0x80 + c `mod` 64)]"
  , "  where c = LChar.ord ch"
  , ""
  , "-- Strict UTF-8 (RFC 3629: no overlong form, no surrogate, nothing past"
  , "-- U+10FFFF). Error k: k is the offset of the first byte of the first invalid"
  , "-- or truncated sequence. The result never holds a lone surrogate."
  , "bytes_to_string :: BS.ByteString -> Either Integer String"
  , "bytes_to_string b = llmll_utf8Dec b 0 []"
  , ""
  , "llmll_utf8Dec :: BS.ByteString -> Int -> String -> Either Integer String"
  , "llmll_utf8Dec b k acc"
  , "  | k >= n                                                       = Right (reverse acc)"
  , "  | x < 0x80                                                     = next 1 x"
  , "  | x >= 0xC2 && x <= 0xDF && cb 1 0x80 0xBF                     = next 2 ((x - 0xC0) * 64 + y 1)"
  , "  | x == 0xE0 && cb 1 0xA0 0xBF && cb 2 0x80 0xBF                = next 3 three"
  , "  | x == 0xED && cb 1 0x80 0x9F && cb 2 0x80 0xBF                = next 3 three"
  , "  | x >= 0xE1 && x <= 0xEF && x /= 0xED && cb 1 0x80 0xBF && cb 2 0x80 0xBF = next 3 three"
  , "  | x == 0xF0 && cb 1 0x90 0xBF && cb 2 0x80 0xBF && cb 3 0x80 0xBF = next 4 four"
  , "  | x >= 0xF1 && x <= 0xF3 && cb 1 0x80 0xBF && cb 2 0x80 0xBF && cb 3 0x80 0xBF = next 4 four"
  , "  | x == 0xF4 && cb 1 0x80 0x8F && cb 2 0x80 0xBF && cb 3 0x80 0xBF = next 4 four"
  , "  | otherwise                                                    = Left (toInteger k)"
  , "  where"
  , "    n = BS.length b"
  , "    x = at 0"
  , "    at j = fromIntegral (BS.index b (k + j)) :: Int"
  , "    cb j lo hi = k + j < n && at j >= lo && at j <= hi"
  , "    y j = at j - 0x80"
  , "    three = (x - 0xE0) * 4096 + y 1 * 64 + y 2"
  , "    four = (x - 0xF0) * 262144 + y 1 * 4096 + y 2 * 64 + y 3"
  , "    next m cp = llmll_utf8Dec b (k + m) (LChar.chr cp : acc)"
  , ""
  , "-- The forcer of a Result whose Error carries an int (bytes-from-list,"
  , "-- bytes-to-string); llmll_uE's Error carries a string."
  , "llmll_uEI :: (a -> ()) -> Either Integer a -> ()"
  , "llmll_uEI _ (Left k)  = k `seq` ()"
  , "llmll_uEI r (Right v) = r v"
  , ""
  -- INT-INDEX-WRAP-1 (D2): a timeout in microseconds, clamped into Int before
  -- System.Timeout sees it. Inside Int64 it is the identity; a count past
  -- maxBound used to wrap (18446744073710 s became 0.45 s).
  , "llmll_clampInt :: Integer -> Int"
  , "llmll_clampInt x = fromInteger (max (toInteger (minBound :: Int)) (min (toInteger (maxBound :: Int)) x))"
  , ""
  -- INT-INDEX-WRAP-1 (D3): the process exit for a :status value. Nothing is
  -- success (0). A value above 255 or below -127 exits 255, as GHC's exitWith
  -- already does for every Int outside -127..255; deciding on the Integer
  -- removes the wrap (2^64 used to crash the harness with ExitFailure 0).
  , "llmll_exitStatus :: Integer -> Maybe Int"
  , "llmll_exitStatus 0 = Nothing"
  , "llmll_exitStatus n"
  , "  | n > 255 || n < (-127) = Just 255"
  , "  | otherwise             = Just (fromInteger n)"
  , ""
  , "bytes_zero :: Int -> [Word8]"
  , "bytes_zero n = replicate n 0"
  , ""
  , "map_has :: Ord k => Map.Map k v -> k -> Bool"
  , "map_has m k = Map.member k m"
  , ""
  , "map_get :: (Ord k, Show k) => Map.Map k v -> k -> v"
  , "map_get m k = case Map.lookup k m of"
  , "  Just v  -> v"
  , "  Nothing -> error (\"map-get: pre-condition failed: key \" ++ show k ++ \" not present (map-has is the required pre)\")"
  , ""
  -- CLAUSE-WELLDEF-1 (clause-welldef-proposal.md Rev 3 §4.6): a partial
  -- operation inside a pre or post. Contracts.guardClause rewrites each one to
  -- the clause% name 'emitApp' lowers to these helpers. Each tests the
  -- operation's own precondition first and stops with a message naming the
  -- function and the clause, so the check raises neither the builtin's error
  -- nor an ArithException (the divisor test precedes the division).
  , "llmll_cl_map_get :: (Ord k, Show k) => String -> Map.Map k v -> k -> v"
  , "llmll_cl_map_get ctx m k = case Map.lookup k m of"
  , "  Just v  -> v"
  , "  Nothing -> error (ctx ++ \" is undefined: map-get key \" ++ show k ++ \" not present\")"
  , ""
  -- BYTES-UNSIZED-1: the two byte helpers take either byte type (the class);
  -- llmll_bytesLabel prints bytes[n] for the list instance, so a bytes[n]
  -- clause message is the v0.39.0 text. bytes-make and bytes-slice are partial
  -- too, so a clause guards them the same way.
  , "llmll_cl_bytes_get :: LlmllBytes b => String -> b -> Integer -> Integer"
  , "llmll_cl_bytes_get ctx b i"
  , "  | i < 0 || i >= toInteger (bytes_length b) = error (ctx ++ \" is undefined: bytes-get index \" ++ show i ++ \" out of bounds for \" ++ llmll_bytesLabel b)"
  , "  | otherwise                                = bytes_get b i"
  , ""
  , "llmll_cl_bytes_set :: LlmllBytes b => String -> b -> Integer -> Integer -> b"
  , "llmll_cl_bytes_set ctx b i v"
  , "  | i < 0 || i >= toInteger (bytes_length b) = error (ctx ++ \" is undefined: bytes-set index \" ++ show i ++ \" out of bounds for \" ++ llmll_bytesLabel b)"
  , "  | v < 0 || v > 255                         = error (ctx ++ \" is undefined: bytes-set value \" ++ show v ++ \" outside byte range 0..255\")"
  , "  | otherwise                                = bytes_set b i v"
  , ""
  , "llmll_cl_bytes_make :: String -> Integer -> Integer -> BS.ByteString"
  , "llmll_cl_bytes_make ctx n v"
  , "  | n < 0            = error (ctx ++ \" is undefined: bytes-make length \" ++ show n ++ \" is negative\")"
  , "  | v < 0 || v > 255 = error (ctx ++ \" is undefined: bytes-make value \" ++ show v ++ \" outside byte range 0..255\")"
  , "  | otherwise        = bytes_make n v"
  , ""
  , "llmll_cl_bytes_tabulate :: String -> Integer -> (Integer -> Integer) -> BS.ByteString"
  , "llmll_cl_bytes_tabulate ctx n f"
  , "  | n < 0                           = error (ctx ++ \" is undefined: bytes-tabulate length \" ++ show n ++ \" is negative\")"
  , "  | n > toInteger (maxBound :: Int) = error (ctx ++ \" is undefined: bytes-tabulate length \" ++ show n ++ \" is too large to represent\")"
  , "  | otherwise                       = bytes_tabulate n g"
  , "  where"
  , "    g i = let v = f i in"
  , "      if v < 0 || v > 255"
  , "        then error (ctx ++ \" is undefined: bytes-tabulate generator value \" ++ show v ++ \" at index \" ++ show i ++ \" outside byte range 0..255\")"
  , "        else v"
  , ""
  , "llmll_cl_bytes_slice :: String -> BS.ByteString -> Integer -> Integer -> BS.ByteString"
  , "llmll_cl_bytes_slice ctx b s e"
  , "  | s < 0 || s > e || e > toInteger (BS.length b) = error (ctx ++ \" is undefined: bytes-slice range [\" ++ show s ++ \", \" ++ show e ++ \") outside bytes of length \" ++ show (BS.length b))"
  , "  | otherwise                                     = bytes_slice b s e"
  , ""
  , "llmll_cl_unwrap :: String -> Either String a -> a"
  , "llmll_cl_unwrap _   (Right v) = v"
  , "llmll_cl_unwrap ctx (Left e)  = error (ctx ++ \" is undefined: unwrap of an error value: \" ++ e)"
  , ""
  , "llmll_cl_div :: String -> Integer -> Integer -> Integer"
  , "llmll_cl_div ctx a b"
  , "  | b == 0    = error (ctx ++ \" is undefined: division by zero\")"
  , "  | otherwise = a `div` b"
  , ""
  , "llmll_cl_mod :: String -> Integer -> Integer -> Integer"
  , "llmll_cl_mod ctx a b"
  , "  | b == 0    = error (ctx ++ \" is undefined: modulo by zero\")"
  , "  | otherwise = a `mod` b"
  , ""
  , "map_put :: Ord k => Map.Map k v -> k -> v -> Map.Map k v"
  , "map_put m k v = Map.insert k v m"
  , ""
  , "map_empty :: Map.Map k v"
  , "map_empty = Map.empty"
  , ""
  -- MAP-ITER-1. Ascending key order: Map.keys and Map.toAscList walk the tree
  -- in Ord order, which on Integer and String is the order on O.
  , "map_keys :: Map.Map k v -> [k]"
  , "map_keys = Map.keys"
  , ""
  , "map_entries :: Map.Map k v -> [(k, v)]"
  , "map_entries = Map.toAscList"
  , ""
  , "-- §13.6 String"
  , "string_length :: String -> Int"
  , "string_length = length"
  , ""
  , "string_contains :: String -> String -> Bool"
  , "string_contains haystack needle = any (needle `isPrefixOf`) (tails haystack)"
  , "  where tails [] = [[]]; tails s@(_:xs) = s : tails xs"
  , ""
  , "string_concat :: String -> String -> String"
  -- EVAL-STRICT-1: copy the left operand strictly and share the right one,
  -- which is a full value already. A forcer over the whole result would walk
  -- the right operand again at every call, and a loop that prepends to a
  -- growing string would then cost quadratic time (measured: path-lint 1.58x).
  , "string_concat a b = llmll_appendS a b"
  , ""
  , "llmll_appendS :: [a] -> [a] -> [a]"
  , "llmll_appendS [] b     = b"
  , "llmll_appendS (c:cs) b = let r = llmll_appendS cs b in r `seq` (c : r)"
  , ""
  , "string_slice :: String -> Integer -> Integer -> String"
  , "-- Out-of-range endpoints CLAMP, matching the out-of-range convention"
  , "-- string_char_at already implements below (return the empty result rather"
  , "-- than index off the end). `from` and `to` are each clamped into [0, n],"
  , "-- and the result is the half-open [from, to) window of what survives; a"
  , "-- transposed pair (to <= from) still yields \"\", as the spec's string"
  , "-- builtin table documents."
  , "-- The clamp on `from` is what keeps the LENGTH right: the unclamped form"
  , "-- `take (to - from) (drop from s)` fed a negative `from` into the take"
  , "-- count while `drop` no-opped on it, so string_slice \"abc\" (-1) 1"
  , "-- returned \"ab\" -- two characters for a one-character window."
  , "-- STR-INDEX-LINEAR-1: a window that starts at 32 or later reads the cached"
  , "-- array of s (llmll_strIx below), so a scan of windows over one string is"
  , "-- linear rather than quadratic. Same result as the list walk for every input."
  , "-- INT-INDEX-WRAP-1: both endpoints are unbounded ints and are clamped as"
  , "-- Integers; only the clamped values, which lie in [0, n], are narrowed."
  , "string_slice s from to"
  , "  | max 0 from < 32 ="
  , "      let n  = toInteger (length s)"
  , "          lo = min n (max 0 from)"
  , "          hi = min n (max 0 to)"
  , "      in if hi <= lo then \"\" else take (fromInteger (hi - lo)) (drop (fromInteger lo) s)"
  , "  | otherwise ="
  , "      let (a, n0) = llmll_strIx s"
  , "          n  = toInteger n0"
  , "          lo = min n (max 0 from)"
  , "          hi = min n (max 0 to)"
  , "      in if hi <= lo then \"\" else [ a LArr.! fromInteger k | k <- [lo .. hi - 1] ]"
  , ""
  , "-- STR-INDEX-LINEAR-1: an index below 32 walks the list, which costs i steps"
  , "-- and allocates nothing; a larger index reads the cached array of s. The"
  , "-- documented decomposition (list-map (range 0 n) (fn [i] (string-char-at s i)))"
  , "-- was quadratic through `s !! i` and is linear now."
  , "-- INT-INDEX-WRAP-1: the index is compared as an unbounded int before it is"
  , "-- narrowed, so 2^64 + 2 answers \"\" rather than reading index 2."
  , "string_char_at :: String -> Integer -> String"
  , "string_char_at s i"
  , "  | i < 0     = \"\""
  , "  | i < 32    = case drop (fromInteger i) s of { (c:_) -> [c]; [] -> \"\" }"
  , "  | otherwise = let (a, n) = llmll_strIx s"
  , "                in if i < toInteger n then [a LArr.! fromInteger i] else \"\""
  , ""
  , "-- STR-INDEX-LINEAR-1. A random-access copy of each of the last four strings"
  , "-- indexed past 32, keyed by StableName. Equal StableNames are one heap object,"
  , "-- so the cached array always holds that string's characters: a hit cannot"
  , "-- answer for a different string, and a miss only costs one O(n) copy. The"
  , "-- answer never depends on the cache, so the builtin stays a pure function and"
  , "-- codegen_semantics_version does not change. EVAL-STRICT-1 has already forced"
  , "-- s to a value, which is what keeps its StableName stable across calls."
  , "llmll_strCache :: LRef.IORef [(LSN.StableName String, LArr.Array Int Char, Int)]"
  , "llmll_strCache = unsafePerformIO (LRef.newIORef [])"
  , "{-# NOINLINE llmll_strCache #-}"
  , ""
  , "llmll_strIx :: String -> (LArr.Array Int Char, Int)"
  , "llmll_strIx s = unsafePerformIO $ do"
  , "  sn <- LSN.makeStableName $! s"
  , "  es <- LRef.readIORef llmll_strCache"
  , "  case [ (a, n) | (sn', a, n) <- es, sn' == sn ] of"
  , "    (hit : _) -> return hit"
  , "    [] -> do"
  , "      let n = length s"
  , "          a = LArr.listArray (0, n - 1) s"
  , "      a `seq` LRef.atomicModifyIORef' llmll_strCache (\\cur -> (take 4 ((sn, a, n) : cur), ()))"
  , "      return (a, n)"
  , "{-# NOINLINE llmll_strIx #-}"
  , ""
  , "-- BITWISE-1 (docs/design/byte-io-proposal.md Part 5). Each body checks its pre on"
  , "-- the unbounded int and raises a named error, as bytes_get does. A shift count is"
  , "-- compared as an Integer before it narrows to Int (INT-INDEX-WRAP-1)."
  , "bit_and :: Integer -> Integer -> Integer"
  , "bit_and a b"
  , "  | a < 0 || b < 0 = error (\"bit-and: pre-condition failed: operands \" ++ show a ++ \" and \" ++ show b ++ \" must be non-negative\")"
  , "  | otherwise      = a LBits..&. b"
  , ""
  , "bit_or :: Integer -> Integer -> Integer"
  , "bit_or a b"
  , "  | a < 0 || b < 0 = error (\"bit-or: pre-condition failed: operands \" ++ show a ++ \" and \" ++ show b ++ \" must be non-negative\")"
  , "  | otherwise      = a LBits..|. b"
  , ""
  , "bit_xor :: Integer -> Integer -> Integer"
  , "bit_xor a b"
  , "  | a < 0 || b < 0 = error (\"bit-xor: pre-condition failed: operands \" ++ show a ++ \" and \" ++ show b ++ \" must be non-negative\")"
  , "  | otherwise      = LBits.xor a b"
  , ""
  , "bit_shl :: Integer -> Integer -> Integer"
  , "bit_shl a k"
  , "  | a < 0 || k < 0                  = error (\"bit-shl: pre-condition failed: value \" ++ show a ++ \" and shift \" ++ show k ++ \" must be non-negative\")"
  , "  | k > toInteger (maxBound :: Int) = error (\"bit-shl: shift \" ++ show k ++ \" is too large to represent the result\")"
  , "  | otherwise                       = LBits.shiftL a (fromInteger k)"
  , ""
  , "bit_shr :: Integer -> Integer -> Integer"
  , "bit_shr a k"
  , "  | a < 0 || k < 0                  = error (\"bit-shr: pre-condition failed: value \" ++ show a ++ \" and shift \" ++ show k ++ \" must be non-negative\")"
  , "  | k > toInteger (maxBound :: Int) = 0"
  , "  | otherwise                       = LBits.shiftR a (fromInteger k)"
  , ""
  , "-- CHAR-CODE-1 (Part 3). string_code_at delegates to string_char_at, so it shares"
  , "-- the Integer index check and the STR-INDEX-LINEAR-1 cache. Past the end it has"
  , "-- no value to answer: every non-negative int is a possible code."
  , "string_code_at :: String -> Integer -> Integer"
  , "string_code_at s i = case string_char_at s i of"
  , "  (c:_) -> toInteger (LChar.ord c)"
  , "  []    -> error (\"string-code-at: pre-condition failed: index \" ++ show i ++ \" out of bounds for a string of length \" ++ show (length s))"
  , ""
  , "string_from_code :: Integer -> String"
  , "string_from_code c"
  , "  | c < 0 || c > 1114111     = error (\"string-from-code: pre-condition failed: code \" ++ show c ++ \" outside 0..1114111\")"
  , "  | c >= 55296 && c <= 57343 = error (\"string-from-code: pre-condition failed: code \" ++ show c ++ \" is a surrogate\")"
  , "  | otherwise                = [LChar.chr (fromInteger c)]"
  , ""
  -- BITWISE-1 / CHAR-CODE-1: the clause guards (CLAUSE-WELLDEF-1 §7 risk 6), on the
  -- pattern of the llmll_cl_ helpers above.
  , "llmll_cl_bit_and :: String -> Integer -> Integer -> Integer"
  , "llmll_cl_bit_and ctx a b"
  , "  | a < 0 || b < 0 = error (ctx ++ \" is undefined: bit-and of a negative operand: \" ++ show a ++ \", \" ++ show b)"
  , "  | otherwise      = bit_and a b"
  , ""
  , "llmll_cl_bit_or :: String -> Integer -> Integer -> Integer"
  , "llmll_cl_bit_or ctx a b"
  , "  | a < 0 || b < 0 = error (ctx ++ \" is undefined: bit-or of a negative operand: \" ++ show a ++ \", \" ++ show b)"
  , "  | otherwise      = bit_or a b"
  , ""
  , "llmll_cl_bit_xor :: String -> Integer -> Integer -> Integer"
  , "llmll_cl_bit_xor ctx a b"
  , "  | a < 0 || b < 0 = error (ctx ++ \" is undefined: bit-xor of a negative operand: \" ++ show a ++ \", \" ++ show b)"
  , "  | otherwise      = bit_xor a b"
  , ""
  , "llmll_cl_bit_shl :: String -> Integer -> Integer -> Integer"
  , "llmll_cl_bit_shl ctx a k"
  , "  | a < 0 || k < 0                  = error (ctx ++ \" is undefined: bit-shl of a negative value or shift: \" ++ show a ++ \", \" ++ show k)"
  , "  | k > toInteger (maxBound :: Int) = error (ctx ++ \" is undefined: bit-shl shift \" ++ show k ++ \" is too large\")"
  , "  | otherwise                       = bit_shl a k"
  , ""
  , "llmll_cl_bit_shr :: String -> Integer -> Integer -> Integer"
  , "llmll_cl_bit_shr ctx a k"
  , "  | a < 0 || k < 0 = error (ctx ++ \" is undefined: bit-shr of a negative value or shift: \" ++ show a ++ \", \" ++ show k)"
  , "  | otherwise      = bit_shr a k"
  , ""
  , "llmll_cl_string_code_at :: String -> String -> Integer -> Integer"
  , "llmll_cl_string_code_at ctx s i"
  , "  | null (string_char_at s i) = error (ctx ++ \" is undefined: string-code-at index \" ++ show i ++ \" out of bounds for a string of length \" ++ show (length s))"
  , "  | otherwise                 = string_code_at s i"
  , ""
  , "llmll_cl_string_from_code :: String -> Integer -> String"
  , "llmll_cl_string_from_code ctx c"
  , "  | c < 0 || c > 1114111 || (c >= 55296 && c <= 57343) = error (ctx ++ \" is undefined: string-from-code of \" ++ show c ++ \", not a text code point\")"
  , "  | otherwise                                          = string_from_code c"
  , ""
  , "string_split :: String -> String -> [String]"
  , "string_split _   []  = [\"\"]"
  -- SPLIT-EMPTY-1: an empty separator matches at every position, so no split
  -- point is well defined. Without this equation the guard below is always
  -- True and `go` produces `"" : go s` with `s` unchanged, an INFINITE list.
  -- The subject comes back unsplit. At an empty sep AND an empty str this
  -- equation and the one above both answer [""], so neither order shadows the
  -- other.
  , "string_split []  str = [str]"
  -- EVAL-STRICT-1: one left-to-right pass. The former body rebuilt each piece
  -- through a lazy `let (w:ws) = go (tail s)`, cheap only while a caller read
  -- a prefix. Under call-by-value every piece is built, and this form cut the
  -- path-lint run from 12.3 s to 11.6 s (base 8.7 s). Same pieces, including a
  -- trailing "" after a final separator.
  , "string_split sep str = go str"
  , "  where"
  , "    n = length sep"
  , "    go s = case brk [] s of"
  , "      (w, Nothing)   -> [w]"
  , "      (w, Just rest) -> w : go rest"
  , "    brk acc t"
  , "      | sep `isPrefixOf` t = (reverse acc, Just (drop n t))"
  , "      | otherwise = case t of"
  , "          []     -> (reverse acc, Nothing)"
  , "          (c:cs) -> brk (c:acc) cs"
  , ""
  , "string_trim :: String -> String"
  , "string_trim = reverse . dropWhile isSpace . reverse . dropWhile isSpace"
  , "  where isSpace c = c `elem` (\" \\t\\n\\r\" :: String)"
  , ""
  , "string_concat_many :: [String] -> String"
  , "string_concat_many = concat"
  , ""
  , "string_empty' :: String -> Bool"
  , "string_empty' s = null s"
  , ""
  , "-- | PREAMBLE COMPROMISE (v0.7): unsafePerformIO preserves the pure type"
  , "-- of each regex builtin while catching invalid patterns at run time."
  , "-- Do NOT remove the try/evaluate wrapper — it prevents partiality."
  , "--"
  , "-- REGEX-CAPTURE-1: the wrapper forces the WHOLE result (the forcer is the"
  , "-- builtin's esResultForcers entry) inside the try. evaluate alone reaches"
  , "-- weak head normal form, and a pattern error found after the try returned"
  , "-- would crash the program instead of answering the fallback."
  , "--"
  , "-- REGEX-ASYNC-1: an asynchronous exception (stack or heap overflow, Ctrl-C)"
  , "-- is rethrown, so the run ends instead of keeping a fallback in the thunk."
  , "-- Only a synchronous exception (an invalid pattern) answers the fallback."
  , "llmll_rxTotal :: (a -> ()) -> a -> a -> a"
  , "llmll_rxTotal force fallback v ="
  , "  case unsafePerformIO (try (evaluate (force v `seq` v))) of"
  , "    Right x -> x"
  , "    Left e  -> case (LExc.fromException e :: Maybe LExc.SomeAsyncException) of"
  , "      Just _  -> LExc.throw (e :: SomeException)"
  , "      Nothing -> fallback"
  , ""
  , "-- | REGEX-CASE-1: a leading (?i) compiles the rest without regard to case."
  , "-- (?i) anywhere else stays in the pattern, where regex-tdfa rejects it."
  , "-- LLMLL.RegexPattern.splitCaseFlag is the same rule at check time."
  , "llmll_rxCompile :: String -> LRX.Regex"
  , "llmll_rxCompile ('(':'?':'i':')':rest) ="
  , "  LRX.makeRegexOpts LRX.defaultCompOpt { LRX.caseSensitive = False } LRX.defaultExecOpt rest"
  , "llmll_rxCompile pattern ="
  , "  LRX.makeRegexOpts LRX.defaultCompOpt LRX.defaultExecOpt pattern"
  , ""
  , "llmll_uP :: (a, b) -> ()"
  , "llmll_uP (a, b) = a `seq` b `seq` ()"
  , ""
  , "regex_match :: String -> String -> Bool"
  , "regex_match pattern subject ="
  , "  llmll_rxTotal llmll_uW False (LRX.matchTest (llmll_rxCompile pattern) subject)"
  , ""
  , "-- | The leftmost match as [whole, group 1 .. group N]; [] for no match. A"
  , "-- group that took no part in the match reads \"\"."
  , "regex_find :: String -> String -> [String]"
  , "regex_find pattern subject = llmll_rxTotal (llmll_uL llmll_uS) [] $"
  , "  case LRX.matchOnceText (llmll_rxCompile pattern) subject of"
  , "    Nothing        -> []"
  , "    Just (_, m, _) -> map fst (LFold.toList m)"
  , ""
  , "-- | Every non-overlapping match, left to right, each shaped as regex_find's."
  , "regex_find_all :: String -> String -> [[String]]"
  , "regex_find_all pattern subject = llmll_rxTotal (llmll_uL (llmll_uL llmll_uS)) [] $"
  , "  map (map fst . LFold.toList) (LRX.matchAllText (llmll_rxCompile pattern) subject)"
  , ""
  , "-- | The (start, end) half-open character span of each regex_find_all match."
  , "regex_spans :: String -> String -> [(Integer, Integer)]"
  , "regex_spans pattern subject = llmll_rxTotal (llmll_uL llmll_uP) [] $"
  , "  [ (fromIntegral o, fromIntegral (o + l))"
  , "  | m <- LRX.matchAllText (llmll_rxCompile pattern) subject"
  , "  , (_, (o, l)) <- take 1 (LFold.toList m) ]"
  , ""
  -- REGEX-REPLACE-1. Built on regex_spans, so matching (leftmost-longest
  -- POSIX ERE, the (?i) rule, empty matches) and totality cannot diverge from
  -- it: an invalid pattern gives no spans and the subject comes back. One
  -- walk over the subject, so the cost is linear in it plus the matches.
  , "regex_replace_all :: String -> String -> String -> String"
  , "regex_replace_all pattern subject replacement = go 0 subject (regex_spans pattern subject)"
  , "  where"
  , "    go _ rest [] = rest"
  , "    go pos rest ((s, e) : more) ="
  , "      let (kept, rest') = splitAt (fromIntegral (s - pos)) rest"
  , "      in kept ++ replacement ++ go e (drop (fromIntegral (e - s)) rest') more"
  , ""
  , "-- | REGEX-CASE-1: per-character simple case mapping; keeps the length."
  , "string_lower :: String -> String"
  , "string_lower = map LChar.toLower"
  , ""
  , "string_upper :: String -> String"
  , "string_upper = map LChar.toUpper"
  , ""
  -- STR-ORDER-1 (docs/design/collect-order-1-proposal.md). Lexicographic by
  -- code point: `compare` on String compares Chars, which are code points.
  -- Equal to UTF-8 byte order on text with no lone surrogate.
  , "string_compare :: String -> String -> Integer"
  , "string_compare a b = case compare a b of"
  , "  LT -> -1"
  , "  EQ -> 0"
  , "  GT -> 1"
  , ""
  -- GENERIC-COMPARE-1 (docs/design/generics-proposal.md). The derived Ord at
  -- each type in O is the spec's order (COLLECT-ORDER-1), mapped to the
  -- Integer -1, 0 or 1, never Ordering.
  , "llmll_compare :: Ord a => a -> a -> Integer"
  , "llmll_compare a b = case compare a b of"
  , "  LT -> -1"
  , "  EQ -> 0"
  , "  GT -> 1"
  , ""
  -- PATH-NORM-1. Lexical POSIX normalization (posixpath.normpath), with one
  -- stated difference: a leading "//" becomes "/". It never reads the
  -- filesystem, so "a/link/../c" is "a/c" whatever link points to.
  , "path_normalize :: String -> String"
  , "path_normalize \"\" = \".\""
  , "path_normalize p ="
  , "  let absP = \"/\" `isPrefixOf` p"
  , "      segs = filter (\\x -> x /= \"\" && x /= \".\") (llmll_splitSlash p)"
  , "      step acc \"..\" = case acc of"
  , "        (x:xs) | x /= \"..\" -> xs"
  , "        _ | absP      -> acc"
  , "          | otherwise -> \"..\" : acc"
  , "      step acc x = x : acc"
  , "      body = intercalate \"/\" (reverse (foldl' step [] segs))"
  , "  in if absP then '/' : body else (if null body then \".\" else body)"
  , ""
  , "llmll_splitSlash :: String -> [String]"
  , "llmll_splitSlash str = case break (== '/') str of"
  , "  (a, [])       -> [a]"
  , "  (a, _ : rest) -> a : llmll_splitSlash rest"
  , ""
  -- PROC-ENV-1 / PROC-REDIRECT-1. The sealed process specification. stderr is
  -- Nothing (discarded), Just (Left ()) (merged into stdout) or Just (Right p).
  -- A discarded stream writes to /dev/null rather than to a closed handle, so
  -- a child that writes never sees EBADF. Every builder answers a new value.
  , "data ProcSpec = ProcSpec"
  , "  { llmll_psTimeout :: Integer"
  , "  , llmll_psCwd     :: String"
  , "  , llmll_psStdin   :: String"
  , "  , llmll_psStdout  :: Maybe String"
  , "  , llmll_psStderr  :: Maybe (Either () String)"
  , "  , llmll_psEnv     :: [(String, String)]"
  , "  } deriving (Eq, Show)"
  , ""
  , "proc_spec :: Integer -> ProcSpec"
  , "proc_spec t = ProcSpec t \".\" \"/dev/null\" Nothing Nothing []"
  , "proc_cwd :: ProcSpec -> String -> ProcSpec"
  , "proc_cwd s d = s { llmll_psCwd = d }"
  , "proc_stdin :: ProcSpec -> String -> ProcSpec"
  , "proc_stdin s f = s { llmll_psStdin = f }"
  , "proc_stdout :: ProcSpec -> String -> ProcSpec"
  , "proc_stdout s f = s { llmll_psStdout = Just f }"
  , "proc_stderr :: ProcSpec -> String -> ProcSpec"
  , "proc_stderr s f = s { llmll_psStderr = Just (Right f) }"
  , "proc_stderr_to_stdout :: ProcSpec -> ProcSpec"
  , "proc_stderr_to_stdout s = s { llmll_psStderr = Just (Left ()) }"
  , "proc_env :: ProcSpec -> String -> String -> ProcSpec"
  , "proc_env s k v = s { llmll_psEnv = llmll_psEnv s ++ [(k, v)] }"
  , ""
  , "-- §13.7 Numeric (LT-INT v0.11: Class B — mathematical-integer semantics)"
  , "int_to_string :: Integer -> String"
  , "int_to_string = show"
  , ""
  , "string_to_int :: String -> Either String Integer"
  , "string_to_int s = case reads s of"
  , "  [(n, \"\")] -> Right n"
  , "  _         -> Left (\"string_to_int: cannot parse '\" ++ s ++ \"'\")"
  , ""
  , "llmll_abs :: Integer -> Integer"
  , "llmll_abs = abs"
  , ""
  , "llmll_min :: Integer -> Integer -> Integer"
  , "llmll_min = min"
  , ""
  , "llmll_max :: Integer -> Integer -> Integer"
  , "llmll_max = max"
  , ""
  , "-- §13.8 Result helpers"
  , "llmll_ok :: a -> Either e a"
  , "llmll_ok = Right"
  , ""
  , "llmll_err :: e -> Either e a"
  , "llmll_err = Left"
  , ""
  , "-- Short aliases used by codegen"
  , "ok :: a -> Either e a"
  , "ok = Right"
  , ""
  , "err :: e -> Either e a"
  , "err = Left"
  , ""
  , "is_ok :: Either e a -> Bool"
  , "is_ok (Right _) = True"
  , "is_ok _         = False"
  , ""
  , "llmll_unwrap :: Either String a -> a"
  , "llmll_unwrap (Right v) = v"
  , "llmll_unwrap (Left e)  = error (\"unwrap: \" ++ e)"
  , ""
  , "-- B2 fix: codegen emits bare 'unwrap'; provide alias for call-site compatibility."
  , "unwrap :: Either String a -> a"
  , "unwrap = llmll_unwrap"
  , ""
  , "unwrap_or :: Either e a -> a -> a"
  , "unwrap_or (Right v) _ = v"
  , "unwrap_or _         d = d"
  , ""
  -- EFFECT-RESP (RC-1): the response channel.
  --
  -- Command is `IO ()` and carries no result, so `perform cmd` cannot return a
  -- payload through the type. The response travels in a slot the command
  -- writes and the harness reads.
  --
  -- The rejected alternative was to source the payload from the harness's
  -- existing stdout capture (captureStdout, emitEventLogPreamble below). That
  -- makes wasi.io.stdout and wasi.fs.read INDISTINGUISHABLE in the channel: a
  -- program receiving `RText s` could not tell whether s came from a file or
  -- from its own print, and the program's console output would be swallowed
  -- into the response value. The response must be produced by performing the
  -- command while knowing WHICH command was performed.
  --
  -- RC-2 (seq-commands is discard-left) needs no code: seq_commands a b = a >> b
  -- already leaves b's slot write as the last one, so the composite yields b's
  -- response and drops a's.
  --
  -- SINGLE-THREADED. One global slot is correct because the console harness is
  -- a straight-line loop (emitMainBody below) that performs one command at a
  -- time. It does not survive concurrency, and :mode http would need a
  -- per-request slot. That mode does not run today, so there is no witness;
  -- whoever wires warp needs to read this paragraph first.
  , "data Response"
  , "  = RNone"
  , "  | RText String"
  , "  | RCode Integer"
  , "  | RErr String"
  , "  | RList [String]"
  -- BYTES-READ-1: last, as in builtinAliases. Strict ByteString, the lowering
  -- of the unsized bytes type (toHsType TBytesU).
  , "  | RBytes BS.ByteString"
  , "  deriving (Eq, Show)"
  , ""
  , "{-# NOINLINE llmll_response_slot #-}"
  , "llmll_response_slot :: IORef Response"
  , "llmll_response_slot = unsafePerformIO (newIORef RNone)"
  , ""
  -- Clears the slot BEFORE performing. Every Command bottoms out in a wasi.*
  -- builtin and every builtin below writes the slot, so no stale value can be
  -- re-delivered today; the clear is what keeps that from depending on the
  -- builtin set staying complete.
  , "llmll_reset_response :: IO ()"
  , "llmll_reset_response = writeIORef llmll_response_slot RNone"
  , ""
  , "llmll_perform :: IO () -> IO Response"
  , "llmll_perform cmd = do"
  , "  llmll_reset_response"
  , "  cmd"
  , "  readIORef llmll_response_slot"
  , ""
  -- An effect failure must arrive as a VALUE, not an exception: that is what
  -- preserves "logic functions cannot crash from IO" (LLMLL.md:1747) once a
  -- program can observe its own effects.
  , "llmll_publish :: Response -> IO ()"
  , "llmll_publish = writeIORef llmll_response_slot"
  , ""
  , "llmll_publish_io :: IO Response -> IO ()"
  , "llmll_publish_io act = do"
  , "  r <- try act"
  , "  llmll_publish (either (\\e -> RErr (show (e :: IOException))) id r)"
  , ""
  , "-- §13.9 WASI command constructors (IO actions for v0.1.2)"
  -- stdout/stderr publish RNone and do NOT catch. The console harness's own
  -- output channel failing is harness breakage, and turning it into a program-
  -- visible RErr would let a program read a broken harness as a failed effect
  -- of its own. Deliberate asymmetry with the fs/http bodies below.
  , "wasi_io_stdout :: String -> IO ()"
  , "wasi_io_stdout s = putStr s >> llmll_publish RNone"
  , ""
  , "wasi_io_stderr :: String -> IO ()"
  , "wasi_io_stderr s = hPutStr stderr s >> llmll_publish RNone"
  , ""
  , "{-# SPECIALIZE wasi_http_response :: Integer -> String -> IO () #-}"
  , "wasi_http_response :: Integral i => i -> String -> IO ()"
  , "wasi_http_response code body = do"
  , "  putStrLn (show (fromIntegral code :: Integer) ++ \" \" ++ body)"
  , "  llmll_publish (RCode (fromIntegral code))"
  , ""
  -- WASI-RT: builtinEnv declared seven wasi.* names and only the three above
  -- had definitions, so a program calling any of the four below type-checked
  -- clean and died at GHC with "Variable not in scope".
  -- Keep this block in sync with the builtinEnv list. The Spec.hs describe
  -- block "CodegenHs: builtin lowering completeness (BUILTIN-BODY-1, WASI-RT)"
  -- fails if a declared name has no definition here.
  -- BUILTIN-BODY-1 widened that check from the wasi. prefix to every name in
  -- builtinEnv. The prefix covered 16 of 101 names, and sha1 sat outside it
  -- in the same broken state these four were in.
  -- FS-ENCODING-1. writeFile encodes through the ambient locale, so a string
  -- carrying any character outside it fails with "cannot encode character",
  -- caught by llmll_publish_io and surfaced as RErr. That is a spurious failure
  -- on a string the program constructed legitimately, and it makes the same
  -- program succeed or fail depending on the shell that launched it. UTF-8 is
  -- pinned so the byte image of a write is a property of the program.
  --
  -- This is a real behaviour change for a non-UTF-8 locale that could encode
  -- the string: those writes previously produced locale bytes and now produce
  -- UTF-8. Under a POSIX locale they failed outright, so nothing that worked
  -- stops working; what changes is which bytes land for latin1-style locales.
  , "wasi_fs_write :: String -> String -> IO ()"
  , "wasi_fs_write path contents = llmll_publish_io $"
  , "  bracket (openFile path WriteMode) hClose $ \\h -> do"
  , "    hSetEncoding h utf8"
  , "    hPutStr h contents"
  , "    return RNone"
  , ""
  -- FS-COPY-1. copyFile moves BYTES and never decodes, which is the whole
  -- point: read-then-write cannot express a copy of a binary artifact, because
  -- wasi.fs.read of one yields RErr under any encoding, UTF-8 included. Measured
  -- against a file carrying byte 0xFF. driver-spec section 8:336-337 requires
  -- that where an agent needs a copy of the subject to check its own work, the
  -- copy be the ORIGINAL, UNMODIFIED subject, so a lossy text round trip fails
  -- a MUST rather than merely being inconvenient.
  --
  -- Overwrites an existing destination and raises on a missing source
  -- directory, both inherited from copyFile and both surfacing as RErr through
  -- llmll_publish_io. The overwrite behaviour matches wasi_fs_write above
  -- rather than introducing a second convention.
  , "wasi_fs_copy :: String -> String -> IO ()"
  , "wasi_fs_copy src dst = llmll_publish_io (copyFile src dst >> return RNone)"
  , ""
  -- BYTES-READ-1 / BYTES-WRITE-1 (BYTE-IO step 3). The byte channel. Strict
  -- ByteString throughout: BS.readFile and BS.hGetContents read the whole
  -- input before they return, so no lazy thunk escapes llmll_publish_io's try
  -- (an IO failure arrives as RErr, never as an exception in a logic
  -- function). Nothing here decodes or encodes; the UTF-8 pins of the text
  -- bodies above are untouched.
  --
  -- The cli flag. The cli main sets it before :init, so a command issued from
  -- an imported module reads the ENTRY's mode. It stays False under the
  -- console harness, which owns stdin as its line source and captures stdout
  -- per step as UTF-8 text: there the two stdio bodies publish RErr and touch
  -- neither handle (check refuses the case it can see, byte-stdio-console).
  -- SINGLE-THREADED, like llmll_response_slot: a future :mode http must set
  -- it per request.
  , "{-# NOINLINE llmll_cli_mode #-}"
  , "llmll_cli_mode :: IORef Bool"
  , "llmll_cli_mode = unsafePerformIO (newIORef False)"
  , ""
  , "llmll_set_cli_mode :: IO ()"
  , "llmll_set_cli_mode = writeIORef llmll_cli_mode True"
  , ""
  -- An empty file is RBytes of length 0, not RNone (the wasi_fs_list rule).
  , "wasi_fs_read_bytes :: String -> IO ()"
  , "wasi_fs_read_bytes path = llmll_publish_io (RBytes <$> BS.readFile path)"
  , ""
  -- Overwrites, as wasi_fs_write does.
  , "wasi_fs_write_bytes :: String -> BS.ByteString -> IO ()"
  , "wasi_fs_write_bytes path b = llmll_publish_io (BS.writeFile path b >> return RNone)"
  , ""
  -- BS.hGetContents closes stdin when it finishes, and a second read of a
  -- closed handle raises. hIsClosed first, so a second read delivers RBytes of
  -- length 0, as an empty file does (P13, edge case 21).
  , "wasi_io_stdin_bytes :: IO ()"
  , "wasi_io_stdin_bytes = do"
  , "  cli <- readIORef llmll_cli_mode"
  , "  if not cli"
  , "    then llmll_publish (RErr \"wasi.io.stdin-bytes: byte stdin needs :mode cli\")"
  , "    else llmll_publish_io $ do"
  , "      closed <- LIO.hIsClosed LIO.stdin"
  , "      if closed then return (RBytes BS.empty) else RBytes <$> BS.hGetContents LIO.stdin"
  , ""
  -- The SAME stdout handle wasi_io_stdout writes, never binary mode and never
  -- the file descriptor, so text and byte writes keep command order (P13).
  -- No catch in :mode cli: the wasi_io_stdout rule for the program's own
  -- output channel.
  , "wasi_io_stdout_bytes :: BS.ByteString -> IO ()"
  , "wasi_io_stdout_bytes b = do"
  , "  cli <- readIORef llmll_cli_mode"
  , "  if not cli"
  , "    then llmll_publish (RErr \"wasi.io.stdout-bytes: byte stdout needs :mode cli\")"
  , "    else BS.hPut LIO.stdout b >> llmll_publish RNone"
  , ""
  -- Idempotent by design. removeFile on a missing path throws, and an uncaught
  -- exception inside a Command breaks the no-crash property LLMLL.md:1747
  -- relies on. The doesFileExist guard is TOCTOU-racy under concurrency; the
  -- console harness is a single-threaded loop (see emitMainBody below), so no
  -- witness exists in this backend. Recorded, not paid for.
  --
  -- FS-RMDIR-1 fixes a DEFECT here, and the defect was in the idempotence
  -- guard itself. MEASURED: doesFileExist returns False on a DIRECTORY, so a
  -- delete aimed at a directory took the `when` false branch, removed nothing,
  -- and published RNone. The caller read a successful deletion off an operation
  -- that did nothing, which is worse than an error: RNone is the same answer a
  -- real deletion gives, so no caller could tell the two apart.
  --
  -- The directory test therefore runs FIRST and raises. This is a BEHAVIOUR
  -- CHANGE: a delete on a directory that answered RNone now answers RErr. The
  -- file path below is unchanged, including its idempotence on a missing path.
  , "wasi_fs_delete :: String -> IO ()"
  , "wasi_fs_delete path = llmll_publish_io $ do"
  , "  isDir <- doesDirectoryExist path"
  , "  if isDir"
  , "    then ioError (userError (\"wasi.fs.delete: \" ++ path ++ \" is a directory; use wasi.fs.rmdir\"))"
  , "    else do"
  , "      exists <- doesFileExist path"
  , "      when exists (removeFile path)"
  , "      return RNone"
  , ""
  -- FS-RMDIR-1. The directory counterpart of wasi_fs_delete above, and the
  -- four cases are decided here rather than inherited from a primitive:
  --
  --   existing FILE       -> RErr, naming wasi.fs.delete. Silently succeeding
  --                          on the wrong kind of path is the defect this
  --                          commit fixes in the other direction.
  --   missing path        -> RNone. Idempotent, on wasi_fs_delete's convention,
  --                          so a gate clearing scratch state need not probe.
  --   EMPTY directory     -> removeDirectory, RNone.
  --   NON-EMPTY directory -> removeDirectory raises, llmll_publish_io catches
  --                          it, RErr. Not enumerated as a branch: the
  --                          primitive already decides it, and re-deciding it
  --                          here would add a listDirectory race for nothing.
  --
  -- RECURSIVE DELETION IS DELIBERATELY NOT IMPLEMENTED, and the ground is the
  -- capability gap rather than difficulty. There is NO runtime capability
  -- check (CAP-1-REAL): CodegenHs emits no capability code at all, and
  -- wasi.fs.delete's documented "sensitive" review (LLMLL.md §13.9) is not
  -- implemented either. A recursive delete would therefore run under a root
  -- that is DECLARED AND UNENFORCED, so the blast radius of a wrong path
  -- argument would be bounded by nothing the compiler checks. Empty-only keeps
  -- the damage of any single call to one directory entry.
  --
  -- The doesDirectoryExist/doesFileExist guards are TOCTOU-racy under
  -- concurrency, on the wasi_fs_delete precedent directly above: the console
  -- harness is a single-threaded loop, so no witness exists in this backend.
  , "wasi_fs_rmdir :: String -> IO ()"
  , "wasi_fs_rmdir path = llmll_publish_io $ do"
  , "  isFile <- doesFileExist path"
  , "  if isFile"
  , "    then ioError (userError (\"wasi.fs.rmdir: \" ++ path ++ \" is a file; use wasi.fs.delete\"))"
  , "    else do"
  , "      isDir <- doesDirectoryExist path"
  , "      when isDir (removeDirectory path)"
  , "      return RNone"
  , ""
  -- EFFECT-RESP (RC-1): this is the command the response channel exists for.
  -- WASI-RT's stopgap body performed the read and discarded the contents,
  -- because Command is IO () and there was no channel to return them on. Now
  -- there is: the contents are published as RText and an IO failure as RErr.
  --
  -- `evaluate` is not decoration, and under FS-ENCODING-1 it guards TWO
  -- distinct failures rather than one.
  --
  -- (1) The original reason: hGetContents is lazy, so a body that does not
  -- force the string performs no read at all. It compiles, runs, raises nothing
  -- on an unreadable path, and passes every string-shape test. Unforced, the
  -- thunk escapes into the response slot and is forced later, OUTSIDE the try,
  -- where a decode failure becomes a crash instead of an RErr.
  --
  -- (2) New with the bracket: hClose runs on the way out. If the force moves
  -- outside the bracket the handle is already closed when the string is
  -- demanded, and the read yields TRUNCATED OR EMPTY contents with no error at
  -- all. That failure publishes a well-formed RText and is invisible to any
  -- test that only checks the arm, which is why Spec.hs pins a read larger than
  -- one buffer rather than only a short one.
  --
  -- FS-ENCODING-1: hSetEncoding pins UTF-8. Measured, a POSIX-locale read of a
  -- valid UTF-8 file fails on the lead byte (0xC2 for U+00A7). A file that is
  -- genuinely not UTF-8 still yields RErr, and that is correct: bytes that are
  -- not text do not belong on the text channel. wasi.fs.sha256 (below) and
  -- wasi.fs.copy are the byte-level paths.
  , "wasi_fs_read :: String -> IO ()"
  , "wasi_fs_read path = llmll_publish_io $"
  , "  bracket (openFile path ReadMode) hClose $ \\h -> do"
  , "    hSetEncoding h utf8"
  , "    contents <- hGetContents h"
  , "    _ <- evaluate (length contents)"
  , "    return (RText contents)"
  , ""
  -- CAP-PROC, first operation. The `sort` is not cosmetic: listDirectory's
  -- order is filesystem-dependent, and an unsorted listing makes the event log
  -- machine-dependent for identical inputs, which `llmll replay` reads as
  -- divergence. listDirectory already omits "." and "..".
  --
  -- An empty directory yields `RList []`, NOT RNone. The distinction matters:
  -- RNone is what llmll_reset_response leaves in the slot, so collapsing them
  -- would make a successful empty listing indistinguishable from a command that
  -- published nothing.
  , "wasi_fs_list :: String -> IO ()"
  , "wasi_fs_list path = llmll_publish_io $ do"
  , "  entries <- listDirectory path"
  , "  _ <- evaluate (length entries)"
  , "  return (RList (sort entries))"
  , ""
  -- CAP-PROC Phase 2 ------------------------------------------------------
  --
  -- `True` creates parents, and the operation is idempotent on an existing
  -- directory. Both matter: the driver calls mkdir on stage directories that
  -- may already exist from a resumed run, and an exception there would break
  -- the no-crash property LLMLL.md:1747 relies on.
  , "wasi_fs_mkdir :: String -> IO ()"
  , "wasi_fs_mkdir path ="
  , "  llmll_publish_io (createDirectoryIfMissing True path >> return RNone)"
  , ""
  -- FS-STAT-1 and FS-EXISTS-1 --------------------------------------------
  --
  -- ONE PROBE SERVES BOTH. `getModificationTime` answers presence and age in a
  -- single call, and 'System.IO.Error' classifies its failure. `Just t` is
  -- present, `Nothing` is absent, and any OTHER IOException is re-raised so
  -- 'llmll_publish_io' publishes RErr.
  --
  -- `doesFileExist` CANNOT do this and Rev 2 killed it as the primitive.
  -- Measured under a parent at mode 0000 it returns False rather than raising,
  -- so it reports a present-but-unreachable file as absent. That conflation is
  -- exactly what the three-way answer exists to prevent, and it would make an
  -- unreadable path indistinguishable from a missing one.
  , "llmll_fs_probe :: String -> IO (Maybe UTCTime)"
  , "llmll_fs_probe path ="
  , "  (Just <$> getModificationTime path)"
  , "    `catchIOError` \\e ->"
  , "      if isDoesNotExistError e then return Nothing else ioError e"
  , ""
  -- FS-STAT-1. The artifact's age in SECONDS on the RCode arm.
  --
  -- A NEGATIVE AGE ANSWERS RErr AND IS NOT CLAMPED TO ZERO. Rev 2 section 4
  -- withdrew the clamp the roadmap row specified for a release. The consumer is
  -- `liveness.advancing`, a liveness check, and clamping reports MAXIMAL
  -- FRESHNESS: the one input that should make the gate abstain would become its
  -- strongest evidence of progress. That is SKIP-SILENT-1's class. Reachable by
  -- `touch -d tomorrow`, by an archive unpack, and by clock skew across machines.
  --
  -- THE RErr RULE IS WHAT MAKES THE DECLARED FACT TRUE. LLMLL.RespFact declares
  -- {v : int | v >= 0} on this arm, and it holds because the negative case never
  -- reaches the arm — not because a clamp rewrote the value. Changing this
  -- branch to a clamp would keep the predicate true and make it a lie.
  --
  -- An ABSENT path answers RErr, not RCode. There is no age of a missing file,
  -- and zero would be the same maximal-freshness report the clamp gave.
  , "wasi_fs_stat :: String -> IO ()"
  , "wasi_fs_stat path = llmll_publish_io $ do"
  , "  probed <- llmll_fs_probe path"
  , "  case probed of"
  , "    Nothing -> ioError (userError (\"wasi.fs.stat: \" ++ path ++ \" does not exist\"))"
  , "    Just mtime -> do"
  , "      now <- getCurrentTime"
  , "      let age = truncate (diffUTCTime now mtime) :: Integer"
  , "      if age < 0"
  , "        then ioError (userError (\"wasi.fs.stat: \" ++ path ++ \" has a modification time in the future; the age is negative and is NOT clamped\"))"
  , "        else return (RCode age)"
  , ""
  -- FS-EXISTS-1. A three-way presence answer on the RText arm.
  --
  -- THE SYMLINK TEST RUNS BEFORE THE DIRECTORY TEST, and the order is the
  -- design. `doesDirectoryExist` FOLLOWS a symlink to a directory, so testing
  -- it first would report "dir" for a symlink and the "symlink" kind would be
  -- unreachable.
  --
  -- The kind refinement runs only AFTER the probe reports present, so the
  -- permission case is already excluded when these two run.
  --
  -- RESIDUE, recorded rather than fixed: a DANGLING symlink answers "absent".
  -- `getModificationTime` follows the link, so a link whose target is gone
  -- fails with a does-not-exist error and the probe cannot distinguish it from
  -- a missing path. Rev 3 section 7 does not enumerate this case. Fixing it
  -- means testing `pathIsSymbolicLink` BEFORE the probe, which changes the
  -- settled order, so it is routed rather than taken here.
  , "wasi_fs_exists :: String -> IO ()"
  , "wasi_fs_exists path = llmll_publish_io $ do"
  , "  probed <- llmll_fs_probe path"
  , "  case probed of"
  , "    Nothing -> return (RText \"absent\")"
  , "    Just _  -> do"
  , "      isLink <- pathIsSymbolicLink path"
  , "      if isLink"
  , "        then return (RText \"symlink\")"
  , "        else do"
  , "          isDir <- doesDirectoryExist path"
  , "          return (RText (if isDir then \"dir\" else \"file\"))"
  , ""
  -- PROC-BOUNDARY-1 half one. The argument vector, on the EXISTING RList arm.
  --
  -- getArgs, so argv[0] IS EXCLUDED. That is the vector a program reasons about
  -- -- its flags -- and it is what the pre-MODE-CLI-1 cli harness passed to
  -- :step. Since MODE-CLI-1 both entry modes read arguments only through this
  -- builtin. Publishing argv[0] here would disagree with that earlier
  -- meaning of "the arguments", and the
  -- executable's own path is a fact about how the process was launched rather
  -- than about what it was asked to do.
  --
  -- `evaluate (length as)` for the wasi_fs_list reason: forcing inside
  -- llmll_publish_io keeps any failure a VALUE (RErr) rather than a thunk the
  -- PROGRAM forces later, where the exception becomes a crash instead of the
  -- arm the channel promises. getArgs does not realistically throw; the force
  -- costs one traversal of a list that is empty in most runs and keeps the body
  -- structurally identical to its siblings rather than a special case a later
  -- edit can get wrong.
  --
  -- The empty vector publishes `RList []`, NOT RNone, on wasi_fs_list's rule:
  -- RNone is what llmll_reset_response leaves in the slot, so collapsing them
  -- would make "invoked with no arguments" indistinguishable from "no command
  -- published anything".
  , "wasi_proc_args :: IO ()"
  , "wasi_proc_args = llmll_publish_io $ do"
  , "  as <- getArgs"
  , "  _ <- evaluate (length as)"
  , "  return (RList as)"
  , ""
  -- Nanoseconds since an unspecified epoch, as RCode. The epoch is unspecified
  -- ON PURPOSE: only DIFFERENCES of two readings from the same process are
  -- meaningful, and nothing in the type system can enforce that, because a
  -- reading persisted with wasi.fs.write and re-read through wasi.fs.read comes
  -- back as a String and is re-parsed. Cross-run differencing is therefore a
  -- trust-channel assumption, not a checkable one; no phantom-origin type
  -- survives the round trip through the filesystem.
  , "wasi_clock_monotonic :: IO ()"
  , "wasi_clock_monotonic = llmll_publish_io $ do"
  , "  ns <- getMonotonicTimeNSec"
  , "  return (RCode (fromIntegral ns))"
  , ""
  -- ENV-READ-1. lookupEnv, so unset is a Maybe rather than an exception.
  --
  -- THE UNSET ARM IS RErr AND NEVER RText "". A variable can be set AND empty,
  -- and RErr is what separates that state from unset. Answering "" for absence
  -- is the JSON-SCALAR-1 defect exactly: a port ran its whole corpus with 50
  -- flags silently dropped, and the program type-checked and verified.
  --
  -- `evaluate (length v)` forces inside llmll_publish_io, on the wasi_fs_list
  -- and wasi_proc_args rule: a failure must arrive as a VALUE (RErr) and not as
  -- a thunk the program forces later, where the exception becomes a crash
  -- instead of the arm the channel promises.
  --
  -- The RErr payload names the variable. For a literal name that reveals
  -- nothing, the name being in the source already; for a computed name it puts
  -- the computed name in an error string. Naming it is the deliberate choice,
  -- because the alternative leaves a caller no diagnostic at all.
  --
  -- NO CAPTURE HAPPENS HERE, and none can: eventJsonL below writes the
  -- `captures` array as a literal []. That is why :deterministic true on a
  -- wasi.env import is refused in the TYPE CHECKER (TypeCheck.hs:1716) rather
  -- than handled here. The guard lands before the mechanism, not after it.
  , "wasi_env_get :: String -> IO ()"
  , "wasi_env_get name = llmll_publish_io $ do"
  , "  mv <- lookupEnv name"
  , "  case mv of"
  , "    Nothing -> return (RErr (\"wasi.env.get: \" ++ name ++ \" is not set\"))"
  , "    Just v  -> do"
  , "      _ <- evaluate (length v)"
  , "      return (RText v)"
  , ""
  -- BS.readFile is strict, so unlike wasi_fs_read there is no lazy-IO thunk to
  -- force; the `evaluate` below forces the hex rendering instead, keeping an
  -- encoding failure inside the try where it becomes RErr.
  --
  -- Hashing happens on BYTES, inside the builtin. Composing wasi.fs.read with a
  -- pure hash would hash DECODED TEXT: readFile is locale-decoded and throws on
  -- invalid UTF-8, so a binary artifact is not merely mis-hashed but unreadable.
  -- The driver uses this digest as a resume gate and a provenance pin, so a
  -- text round trip would silently disagree with the reference implementation.
  , "wasi_fs_sha256 :: String -> IO ()"
  , "wasi_fs_sha256 path = llmll_publish_io $ do"
  , "  bytes <- BS.readFile path"
  , "  let hex2 b = let s = showHex b \"\" in if length s == 1 then '0' : s else s"
  , "      digest = concatMap hex2 (BS.unpack (SHA256.hash bytes))"
  , "  _ <- evaluate (length digest)"
  , "  return (RText digest)"
  , ""
  -- exec + argv, never a shell string. `P.proc` does no shell interpretation,
  -- so metacharacters in argv are data. This does NOT bound authority: argv is
  -- unconstrained and a granted program that interprets its arguments as
  -- instructions delivers unbounded authority through them. primEffect gives
  -- this name ⊤ for that reason; see the note there.
  --
  -- Child output goes to FILES, not through the response channel: the channel
  -- carries a scalar (the exit code) and the payload stays on disk, which is
  -- the file-indirection property that keeps the Response arm set at five.
  --
  -- UseHandle: createProcess closes these handles after the fork, so the
  -- SUCCESS path must not close them again. The FAILURE path must, and the
  -- `onException` guards are not defensive decoration -- they were added after
  -- a measured defect. With a nonexistent executable, createProcess throws,
  -- llmll_publish_io turns it into RErr, and without these the two write
  -- handles leak still-open. GHC's handle lock then makes a LATER, unrelated
  -- wasi.fs.read of the same path fail with "resource busy (file is locked)",
  -- so one bad spawn corrupts a subsequent operation. hClose is idempotent, so
  -- closing on the error path cannot double-close what createProcess took.
  --
  -- A negative timeout means "no limit" (System.Timeout.timeout's own
  -- convention). On overrun the child is terminated and reaped under a bounded
  -- secondary wait, so a child ignoring SIGTERM costs 5s rather than a hang,
  -- and the overrun arrives as RErr — a budget overrun is a stage failure the
  -- program can branch on, not a crash.
  --
  -- PROC-MERGE-1. EQUAL PATH STRINGS MEAN MERGE: one handle, passed to both
  -- std_out and std_err, which is what a shell's `2>&1` does. Before this,
  -- equal paths opened TWO handles at position 0 over one file and they wrote
  -- over each other, so no working program can depend on the old behaviour and
  -- the change repairs a silent corruption rather than altering a contract.
  --
  -- THE TEST IS STRING EQUALITY, NOT PATH IDENTITY, and that is a decision
  -- rather than an oversight: "log" and "./log" name one file and do NOT
  -- merge. Canonicalizing would need a syscall against a file that does not
  -- exist yet, and a merge convention that depends on the filesystem's state
  -- is worse than one a reader can settle from the call site.
  --
  -- ORDERING IS NOT PROMISED, and it cannot be. The interleaving is the order
  -- the CHILD flushes, not the order it writes: measured, a child writing
  -- stdout first and stderr second lands stderr FIRST in the merged file,
  -- because stdout is block-buffered when its fd is a file and stderr is not.
  -- A caller depending on the interleaving is depending on the child's
  -- buffering, which it does not control.
  --
  -- PROC-STDIN-SHARE-1. std_in is BOUND, and leaving it unset was a defect.
  -- createProcess inherits an unset stream, so parent and child read ONE
  -- descriptor. A :mode console parent reads a line of stdin per step, so a
  -- child that reads stdin takes bytes the parent needed. Measured on
  -- aarch64-osx: at 7893 bytes of parent stdin the child reads nothing; at 9693
  -- it reads "NE1034", the TAIL of the parent's "LINE1034" cut where the 8 KiB
  -- handle buffer ended. Three runs at 138893 bytes took three different
  -- victims and one made the parent SKIP a step input. The five shipped ports
  -- do not trip it only because git and llmll do not read stdin.
  --
  -- NoStream is the WRONG constructor here and the process documentation says
  -- so: it "Close[s] the stream's file descriptor without passing a Handle" and
  -- "should only be used with child processes that don't use the file
  -- descriptor at all". A closed descriptor 0 is re-allocated by the child's
  -- first open, and a read of it raises EBADF rather than reporting EOF. The
  -- documentation names the alternative used here: pass a Handle.
  --
  -- inH opens LAST. Two independent constraints select that order. The existing
  -- two-handle exception path stays intact, and the open order is observable
  -- when two paths name one real file, so it is normative rather than
  -- incidental (stdout, then stderr, then stdin).
  --
  -- PROC-STDIN-1. NO equality rule applies to inPath, and an earlier revision
  -- of this design had one. `in == out` was to answer RErr. Two things killed
  -- it. The natural migration of refutecrux.llmll:511, which already passes
  -- "/dev/null" for BOTH output paths, produces in == out == err and would have
  -- turned a shipped port into a runtime error. And the rule fires at run time,
  -- so it shortens no repair distance for an agent, which is the criterion at
  -- docs/compiler-team-roadmap.md:5.
  --
  -- What `in == out` on one REAL file does instead is defined, and it matches
  -- the shell: outH opens first in WriteMode and truncates, so the child reads
  -- an EMPTY file. Measured: `cat < f > f` takes a 12-byte file to 0 bytes.
  , "wasi_proc_run :: String -> [String] -> String -> String -> String -> Integer -> String -> IO ()"
  , "wasi_proc_run exe args cwd outPath errPath secs inPath = llmll_publish_io $ do"
  , "  outH <- openFile outPath WriteMode"
  , "  errH <- if errPath == outPath then return outH else"
  , "            openFile errPath WriteMode `onException` hClose outH"
  , "  inH  <- openFile inPath ReadMode"
  , "            `onException` (hClose outH >> hClose errH)"
  , "  let closeAll = hClose outH >> hClose errH >> hClose inH"
  , "  (_, _, _, ph) <- P.createProcess (P.proc exe args)"
  , "                     { P.cwd     = Just cwd"
  , "                     , P.std_in  = P.UseHandle inH"
  , "                     , P.std_out = P.UseHandle outH"
  , "                     , P.std_err = P.UseHandle errH"
  , "                     } `onException` closeAll"
  , "  finished <- timeout (llmll_clampInt (secs * 1000000)) (P.waitForProcess ph)"
  , "  case finished of"
  , "    Nothing -> do"
  , "      P.terminateProcess ph"
  , "      _ <- timeout 5000000 (P.waitForProcess ph)"
  , "      return (RErr (\"wasi.proc.run: \" ++ exe ++ \" exceeded \""
  , "                    ++ show secs ++ \"s\"))"
  , "    Just ExitSuccess     -> return (RCode 0)"
  , "    Just (ExitFailure c) -> return (RCode (fromIntegral c))"
  , ""
  -- PROC-ENV-1 / PROC-REDIRECT-1. wasi.proc.run's lifecycle with the handles
  -- and environment read from a ProcSpec. The environment is the parent's with
  -- the overrides on top, last override winning: System.Process REPLACES the
  -- environment when given one, so passing the overrides alone would take
  -- PATH from the child (env-channel-proposal.md section 6). A name check and
  -- a timeout check run first, so a computed bad value answers RErr before
  -- any file is opened or any child starts.
  , "wasi_proc_exec :: String -> [String] -> ProcSpec -> IO ()"
  , "wasi_proc_exec exe args spec = llmll_publish_io $"
  , "  case filter (\\(k, _) -> null k || '=' `elem` k) (llmll_psEnv spec) of"
  , "    ((k, _) : _) -> return (RErr (\"wasi.proc.exec: \" ++ show k"
  , "                                 ++ \" cannot name an environment variable\"))"
  , "    [] | llmll_psTimeout spec < 1 ->"
  , "           return (RErr (\"wasi.proc.exec: timeout must be at least 1 second (got \""
  , "                         ++ show (llmll_psTimeout spec) ++ \")\"))"
  , "       | otherwise -> do"
  , "      parentEnv <- getEnvironment"
  , "      let override envs (k, v) = filter ((/= k) . fst) envs ++ [(k, v)]"
  , "          finalEnv = foldl' override parentEnv (llmll_psEnv spec)"
  , "          secs     = llmll_psTimeout spec"
  , "      outH <- openFile (maybe \"/dev/null\" id (llmll_psStdout spec)) WriteMode"
  , "      errH <- case llmll_psStderr spec of"
  , "                Just (Left ())  -> return outH"
  , "                Just (Right f)  -> openFile f WriteMode `onException` hClose outH"
  , "                Nothing         -> openFile \"/dev/null\" WriteMode `onException` hClose outH"
  , "      inH  <- openFile (llmll_psStdin spec) ReadMode"
  , "                `onException` (hClose outH >> hClose errH)"
  , "      let closeAll = hClose outH >> hClose errH >> hClose inH"
  , "      (_, _, _, ph) <- P.createProcess (P.proc exe args)"
  , "                         { P.cwd     = Just (llmll_psCwd spec)"
  , "                         , P.env     = Just finalEnv"
  , "                         , P.std_in  = P.UseHandle inH"
  , "                         , P.std_out = P.UseHandle outH"
  , "                         , P.std_err = P.UseHandle errH"
  , "                         } `onException` closeAll"
  , "      finished <- timeout (llmll_clampInt (secs * 1000000)) (P.waitForProcess ph)"
  , "      case finished of"
  , "        Nothing -> do"
  , "          P.terminateProcess ph"
  , "          _ <- timeout 5000000 (P.waitForProcess ph)"
  , "          return (RErr (\"wasi.proc.exec: \" ++ exe ++ \" exceeded \""
  , "                        ++ show secs ++ \"s\"))"
  , "        Just ExitSuccess     -> return (RCode 0)"
  , "        Just (ExitFailure c) -> return (RCode (fromIntegral c))"
  , ""
  -- No network runtime in this backend. A real body needs http-client plus TLS
  -- in every generated project's dependency set, which is a material expansion
  -- for a builtin with zero in-tree call sites. `error` would break the same
  -- no-crash property as above, and a silent no-op would let a program believe
  -- it posted. Diagnosed twice instead: a cgWarnings entry at codegen and this
  -- line at run time.
  -- Publishes RErr rather than RNone: RNone would read as "the post succeeded
  -- and returned nothing", which is the one thing this body cannot claim.
  , "wasi_http_post :: String -> String -> IO ()"
  , "wasi_http_post url _body = do"
  , "  hPutStrLn stderr (\"wasi.http.post: no runtime in this backend (url=\" ++ url ++ \")\")"
  , "  llmll_publish (RErr (\"wasi.http.post: no runtime in this backend (url=\" ++ url ++ \")\"))"
  , ""
  -- EFFECT-RESP RC-2 (seq-commands is discard-left) is delivered by this
  -- definition UNCHANGED: `a >> b` leaves b's slot write last, so the composite
  -- yields b's response and drops a's. Do not "implement" RC-2 here. A test
  -- pins this line for that reason.
  , "seq_commands :: IO () -> IO () -> IO ()"
  , "seq_commands a b = a >> b"
  , ""
  , "-- §13.11 Cryptographic operations (v0.6.1)"
  , "-- HMAC-SHA1: RFC 2104 + FIPS 180-4 (opaque; correctness is Asserted)"
  , "-- Uses Data.Bits for XOR; sha1_hash is a simplified implementation."
  , "-- In production, replace with crypton or cryptohash-sha1."
  , "hmac_sha1 :: [Word8] -> [Word8] -> [Word8]"
  , "hmac_sha1 key msg ="
  , "  let key' = if length key > 64 then sha1_hash key else key ++ replicate (64 - length key) 0"
  , "      opad = map (\\b -> xor b 0x5c) key'"
  , "      ipad = map (\\b -> xor b 0x36) key'"
  , "  in sha1_hash (opad ++ sha1_hash (ipad ++ msg))"
  , ""
  , "sha1_hash :: [Word8] -> [Word8]"
  , "sha1_hash input ="
  , "  -- NOT SHA-1. A polynomial rolling hash truncated to 20 bytes, with no"
  , "  -- preimage or collision resistance. Disclosed as a stub since CRYPTO-1"
  , "  -- (docs/design/critique-2026-07-19-triage.md:34); the sha1 -> sha1_stub"
  , "  -- rename was considered and retracted (critique-2026-05-23-triage.md:25)."
  , "  -- A prior line here asserted conformance to a published test-vector"
  , "  -- suite; that claim was false and is removed rather than weakened. A"
  , "  -- test pins that no such claim reappears in this preamble."
  , "  -- hmac_sha1 above is built entirely from this, so it is a stub too."
  , "  let h = foldl (\\acc b -> (acc * 31 + fromIntegral b) `mod` (2^160 :: Integer)) 0 input"
  , "      toBytes 0 _ = []"
  , "      toBytes n v = fromIntegral (v `mod` 256) : toBytes (n-1 :: Int) (v `div` 256)"
  , "  in take 20 (toBytes (20 :: Int) h ++ repeat 0)"
  ] ++ jsonPreamble

-- ---------------------------------------------------------------------------
-- §13.13 JSON (JSON-1)
-- ---------------------------------------------------------------------------

-- | JSON-1: the thirteen §13.13 builtins, hand-rolled.
--
-- Appended to 'runtimePreamble' rather than spliced conditionally at the call
-- site, for two reasons. It adds NO package dependency, so the closure argument
-- that would motivate conditional emission does not apply (aeson would have
-- added a measured 40 packages to a generated project; this adds zero). And
-- keeping it inside the single top-level CAF is what lets the WASI-RT
-- completeness fold in Spec.hs keep folding over one list without knowing the
-- program's import set — the property CodegenHs:189-191 deliberately preserves.
--
-- NUMBERS ARE STORED AS LEXEMES ('JNum String'). A parsed number's source text
-- is emitted back unchanged, so a round trip is byte-exact for numbers and the
-- serializer owes no float-formatting rule. Haskell's 'show' for Double and
-- CPython's 'repr' disagree across a wide band (1.0e-3 vs 0.001, 1.0e22 vs
-- 1e+22, 9.999999999999999e22 vs 1e+23), and storing the lexeme removes the
-- question rather than answering it.
--
-- OBJECTS ARE ASSOCIATION LISTS in parse order. Duplicate member names are
-- REJECTED at parse (RFC 7493 §2.3), compared after unescaping, which is what
-- makes 'json_set' replace-in-place total and the law
-- @json_get (json_set v k x) k == Right x@ unconditional.
--
-- Correctness tier is `asserted`, the sha1/hmac-sha1 precedent (LLMLL.md
-- §13.11). Unlike those stubs it carries a differential gate: Spec.hs runs this
-- parser against aeson (already a compiler dependency, free to the generated
-- closure) over the JSONTestSuite corpus.
jsonPreamble :: [Text]
jsonPreamble =
  [ ""
  , "-- §13.13 JSON — sealed opaque carrier (JSON-1)"
  , "data Json"
  , "  = JNull"
  , "  | JBool Bool"
  , "  | JNum String      -- source lexeme, never re-formatted"
  , "  | JStr String"
  , "  | JArr [Json]"
  , "  | JObj [(String, Json)]"
  , "  deriving (Eq, Show)"
  , ""
  , "-- EVAL-STRICT-1: the forcer for a Json value (see llmll_full)."
  , "llmll_uJ :: Json -> ()"
  , "llmll_uJ JNull      = ()"
  , "llmll_uJ (JBool b)  = b `seq` ()"
  , "llmll_uJ (JNum s)   = llmll_uS s"
  , "llmll_uJ (JStr s)   = llmll_uS s"
  , "llmll_uJ (JArr xs)  = llmll_uL llmll_uJ xs"
  , "llmll_uJ (JObj kvs) = llmll_uL (\\(k, v) -> llmll_uS k `seq` llmll_uJ v) kvs"
  , ""
  , "jsonMaxDepth :: Int"
  , "jsonMaxDepth = 512"
  , ""
  , "jsonIsDigit :: Char -> Bool"
  , "jsonIsDigit c = c >= '0' && c <= '9'"
  , ""
  , "jsonIsHex :: Char -> Bool"
  , "jsonIsHex c = jsonIsDigit c || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')"
  , ""
  , "jsonHexVal :: Char -> Int"
  , "jsonHexVal c"
  , "  | jsonIsDigit c        = ord c - ord '0'"
  , "  | c >= 'a' && c <= 'f' = ord c - ord 'a' + 10"
  , "  | otherwise            = ord c - ord 'A' + 10"
  , ""
  , "jsonSkipWs :: String -> String"
  , "jsonSkipWs (c:cs) | c == ' ' || c == '\\t' || c == '\\n' || c == '\\r' = jsonSkipWs cs"
  , "jsonSkipWs s = s"
  , ""
  , "-- RFC 8259 §6 grammar: -? (0 | [1-9][0-9]*) (. [0-9]+)? ([eE][+-]?[0-9]+)?"
  , "jsonNumOk :: String -> Bool"
  , "jsonNumOk t0 ="
  , "  let t1 = case t0 of { ('-':r) -> r ; _ -> t0 }"
  , "      (ip, t2) = span jsonIsDigit t1"
  , "      intOk = case ip of { [] -> False ; ('0':x) -> null x ; _ -> True }"
  , "      (fr, t3) = case t2 of"
  , "                   ('.':r) -> let (ds, r') = span jsonIsDigit r in (Just ds, r')"
  , "                   _       -> (Nothing, t2)"
  , "      fracOk = case fr of { Just ds -> not (null ds) ; Nothing -> True }"
  , "      exOk = case t3 of"
  , "               (e:r) | e == 'e' || e == 'E' ->"
  , "                 let r1 = case r of { (sg:rr) | sg == '+' || sg == '-' -> rr ; _ -> r }"
  , "                     (ds, r2) = span jsonIsDigit r1"
  , "                 in not (null ds) && null r2"
  , "               [] -> True"
  , "               _  -> False"
  , "  in intOk && fracOk && exOk"
  , ""
  , "jsonIsIntLexeme :: String -> Bool"
  , "jsonIsIntLexeme lx = jsonNumOk lx && not (any (\\c -> c == '.' || c == 'e' || c == 'E') lx)"
  , ""
  , "jsonPString :: String -> Either String (String, String)"
  , "jsonPString = go []"
  , "  where"
  , "    go _   []         = Left \"json-parse: unterminated string\""
  , "    go acc ('\"':r)    = Right (reverse acc, r)"
  , "    go _   ['\\\\']      = Left \"json-parse: dangling backslash\""
  , "    go acc ('\\\\':e:r) = case e of"
  , "      '\"'  -> go ('\"':acc) r"
  , "      '\\\\' -> go ('\\\\':acc) r"
  , "      '/'  -> go ('/':acc) r"
  , "      'b'  -> go ('\\b':acc) r"
  , "      'f'  -> go ('\\f':acc) r"
  , "      'n'  -> go ('\\n':acc) r"
  , "      'r'  -> go ('\\r':acc) r"
  , "      't'  -> go ('\\t':acc) r"
  , "      'u'  -> case r of"
  , "        (a:b:c:d:r')"
  , "          | all jsonIsHex [a,b,c,d] ->"
  , "              let hi = jsonHexVal a * 4096 + jsonHexVal b * 256"
  , "                       + jsonHexVal c * 16 + jsonHexVal d"
  , "              in if hi >= 0xD800 && hi <= 0xDBFF"
  , "                   then case r' of"
  , "                     ('\\\\':'u':a2:b2:c2:d2:r2)"
  , "                       | all jsonIsHex [a2,b2,c2,d2]"
  , "                       , let lo = jsonHexVal a2 * 4096 + jsonHexVal b2 * 256"
  , "                                  + jsonHexVal c2 * 16 + jsonHexVal d2"
  , "                       , lo >= 0xDC00 && lo <= 0xDFFF ->"
  , "                           let cp = 0x10000 + (hi - 0xD800) * 1024 + (lo - 0xDC00)"
  , "                           in go (chr cp : acc) r2"
  , "                     _ -> Left \"json-parse: unpaired high surrogate\""
  , "                   else if hi >= 0xDC00 && hi <= 0xDFFF"
  , "                     then Left \"json-parse: unpaired low surrogate\""
  , "                     else go (chr hi : acc) r'"
  , "        _ -> Left \"json-parse: invalid \\\\u escape\""
  , "      _    -> Left (\"json-parse: invalid escape '\\\\\" ++ [e] ++ \"'\")"
  , "    go acc (ch:r)"
  , "      | ch < ' '  = Left \"json-parse: unescaped control character in string\""
  , "      | otherwise = go (ch:acc) r"
  , ""
  , "jsonPNumber :: String -> Either String (String, String)"
  , "jsonPNumber s ="
  , "  let (lx, r) = span (\\c -> jsonIsDigit c || c == '-' || c == '+'"
  , "                            || c == '.' || c == 'e' || c == 'E') s"
  , "  in if null lx then Left \"json-parse: expected a number\""
  , "     else if jsonNumOk lx then Right (lx, r)"
  , "     else Left (\"json-parse: malformed number '\" ++ lx ++ \"'\")"
  , ""
  , "jsonLit :: String -> Json -> String -> Either String (Json, String)"
  , "jsonLit w v s ="
  , "  if w `isPrefixOf` s then Right (v, drop (length w) s)"
  , "  else Left (\"json-parse: invalid literal at '\" ++ take 8 s ++ \"'\")"
  , ""
  , "jsonPValue :: Int -> String -> Either String (Json, String)"
  , "jsonPValue d _ | d > jsonMaxDepth ="
  , "  Left \"json-parse: maximum nesting depth exceeded\""
  , "jsonPValue _ [] = Left \"json-parse: unexpected end of input\""
  , "jsonPValue d s@(c:cs)"
  , "  | c == '{' = jsonPObj (d+1) (jsonSkipWs cs) []"
  , "  | c == '[' = jsonPArr (d+1) (jsonSkipWs cs) []"
  , "  | c == '\"' = case jsonPString cs of"
  , "      Left e        -> Left e"
  , "      Right (t, r)  -> Right (JStr t, r)"
  , "  | c == 't' = jsonLit \"true\"  (JBool True)  s"
  , "  | c == 'f' = jsonLit \"false\" (JBool False) s"
  , "  | c == 'n' = jsonLit \"null\"  JNull         s"
  , "  | c == '-' || jsonIsDigit c = case jsonPNumber s of"
  , "      Left e        -> Left e"
  , "      Right (lx, r) -> Right (JNum lx, r)"
  , "  | otherwise = Left (\"json-parse: unexpected character '\" ++ [c] ++ \"'\")"
  , ""
  , "jsonPArr :: Int -> String -> [Json] -> Either String (Json, String)"
  , "jsonPArr _ [] _ = Left \"json-parse: unterminated array\""
  , "jsonPArr _ (']':r) [] = Right (JArr [], r)"
  , "jsonPArr d s acc = case jsonPValue d s of"
  , "  Left e -> Left e"
  , "  Right (v, r1) -> case jsonSkipWs r1 of"
  , "    (',':r2) -> jsonPArr d (jsonSkipWs r2) (v:acc)"
  , "    (']':r2) -> Right (JArr (reverse (v:acc)), r2)"
  , "    _        -> Left \"json-parse: expected ',' or ']' in array\""
  , ""
  , "jsonPObj :: Int -> String -> [(String, Json)] -> Either String (Json, String)"
  , "jsonPObj _ [] _ = Left \"json-parse: unterminated object\""
  , "jsonPObj _ ('}':r) [] = Right (JObj [], r)"
  , "jsonPObj d ('\"':cs) acc = case jsonPString cs of"
  , "  Left e -> Left e"
  , "  Right (k, r1) -> case jsonSkipWs r1 of"
  , "    (':':r2) -> case jsonPValue d (jsonSkipWs r2) of"
  , "      Left e -> Left e"
  , "      Right (v, r3) ->"
  , "        -- RFC 7493 §2.3: duplicates are rejected, compared AFTER unescaping"
  , "        -- (jsonPString has already unescaped both sides here). RFC 8259 §4"
  , "        -- leaves this 'unpredictable', and the inputs are agent-authored."
  , "        if any (\\kv -> fst kv == k) acc"
  , "          then Left (\"json-parse: duplicate object member '\" ++ k"
  , "                     ++ \"' (RFC 7493 §2.3)\")"
  , "          else case jsonSkipWs r3 of"
  , "            (',':r4) -> jsonPObj d (jsonSkipWs r4) ((k,v):acc)"
  , "            ('}':r4) -> Right (JObj (reverse ((k,v):acc)), r4)"
  , "            _        -> Left \"json-parse: expected ',' or '}' in object\""
  , "    _ -> Left \"json-parse: expected ':' after object member name\""
  , "jsonPObj _ _ _ = Left \"json-parse: expected a quoted member name in object\""
  , ""
  , "json_parse :: String -> Either String Json"
  , "json_parse s = case jsonPValue 0 (jsonSkipWs s) of"
  , "  Left e -> Left e"
  , "  Right (v, rest) -> case jsonSkipWs rest of"
  , "    [] -> Right v"
  , "    r  -> Left (\"json-parse: trailing input at '\" ++ take 20 r ++ \"'\")"
  , ""
  , "jsonU :: Int -> String"
  , "jsonU cp"
  , "  | cp > 0xFFFF ="
  , "      let n  = cp - 0x10000"
  , "          hi = 0xD800 + n `div` 1024"
  , "          lo = 0xDC00 + n `mod` 1024"
  , "      in jsonU4 hi ++ jsonU4 lo"
  , "  | otherwise = jsonU4 cp"
  , "  where"
  , "    jsonU4 v = \"\\\\u\" ++ [hexd (v `div` 4096), hexd ((v `div` 256) `mod` 16)"
  , "                        ,hexd ((v `div` 16) `mod` 16), hexd (v `mod` 16)]"
  , "    hexd k = if k < 10 then chr (ord '0' + k) else chr (ord 'a' + k - 10)"
  , ""
  , "jsonQuote :: String -> String"
  , "jsonQuote t = '\"' : concatMap esc t ++ \"\\\"\""
  , "  where"
  , "    esc ch = case ch of"
  , "      '\"'  -> \"\\\\\\\"\""
  , "      '\\\\' -> \"\\\\\\\\\""
  , "      '\\n' -> \"\\\\n\""
  , "      '\\r' -> \"\\\\r\""
  , "      '\\t' -> \"\\\\t\""
  , "      '\\b' -> \"\\\\b\""
  , "      '\\f' -> \"\\\\f\""
  , "      _ | ch < ' ' || ch > '~' -> jsonU (ord ch)"
  , "        | otherwise            -> [ch]"
  , ""
  , "-- Deterministic, one-space indent, members in stored order. NOT specified"
  , "-- against any external producer's bytes: the resume gate compares a digest"
  , "-- this run recorded against the file as it is now, so self-consistency is"
  , "-- the whole requirement and cross-implementation byte-identity is not."
  , "jsonRender :: Int -> Json -> String"
  , "jsonRender _ JNull     = \"null\""
  , "jsonRender _ (JBool b) = if b then \"true\" else \"false\""
  , "jsonRender _ (JNum lx) = lx"
  , "jsonRender _ (JStr t)  = jsonQuote t"
  , "jsonRender _ (JArr []) = \"[]\""
  , "jsonRender i (JArr vs) ="
  , "  \"[\\n\" ++ intercalate \",\\n\""
  , "       [ replicate (i+1) ' ' ++ jsonRender (i+1) v | v <- vs ]"
  , "  ++ \"\\n\" ++ replicate i ' ' ++ \"]\""
  , "jsonRender _ (JObj []) = \"{}\""
  , "jsonRender i (JObj kvs) ="
  , "  \"{\\n\" ++ intercalate \",\\n\""
  , "       [ replicate (i+1) ' ' ++ jsonQuote k ++ \": \" ++ jsonRender (i+1) v"
  , "       | (k,v) <- kvs ]"
  , "  ++ \"\\n\" ++ replicate i ' ' ++ \"}\""
  , ""
  , "json_serialize :: Json -> String"
  , "json_serialize = jsonRender 0"
  , ""
  , "json_get :: Json -> String -> Either String Json"
  , "json_get (JObj kvs) k = case lookup k kvs of"
  , "  Just v  -> Right v"
  , "  Nothing -> Left (\"json-get: no member '\" ++ k ++ \"'\")"
  , "json_get _ k = Left (\"json-get: not an object (looking for '\" ++ k ++ \"')\")"
  , ""
  , "json_get_string :: Json -> String -> Either String String"
  , "json_get_string o k = case json_get o k of"
  , "  Left e         -> Left e"
  , "  Right (JStr t) -> Right t"
  , "  Right _        -> Left (\"json-get-string: member '\" ++ k ++ \"' is not a string\")"
  , ""
  , "-- Strict on '1.0': it denotes an integral value but is not an integer"
  , "-- lexeme, and silent narrowing is the worse failure."
  , "json_get_int :: Json -> String -> Either String Integer"
  , "json_get_int o k = case json_get o k of"
  , "  Left e         -> Left e"
  , "  Right (JNum lx)"
  , "    | jsonIsIntLexeme lx -> Right (read lx)"
  , "    | otherwise -> Left (\"json-get-int: member '\" ++ k ++ \"' is '\" ++ lx"
  , "                         ++ \"', which is not an integer lexeme\")"
  , "  Right _ -> Left (\"json-get-int: member '\" ++ k ++ \"' is not a number\")"
  , ""
  , "-- The source lexeme, unparsed. A caller comparing it to a literal gets"
  , "-- STRLIT string equality, which is inside Sigma_auto; a float comparison"
  , "-- would not be."
  , "json_get_number :: Json -> String -> Either String String"
  , "json_get_number o k = case json_get o k of"
  , "  Left e          -> Left e"
  , "  Right (JNum lx) -> Right lx"
  , "  Right _         -> Left (\"json-get-number: member '\" ++ k ++ \"' is not a number\")"
  , ""
  , "json_get_bool :: Json -> String -> Either String Bool"
  , "json_get_bool o k = case json_get o k of"
  , "  Left e          -> Left e"
  , "  Right (JBool b) -> Right b"
  , "  Right _         -> Left (\"json-get-bool: member '\" ++ k ++ \"' is not a bool\")"
  , ""
  , "json_array :: Json -> Either String [Json]"
  , "json_array (JArr vs) = Right vs"
  , "json_array _         = Left \"json-array: not an array\""
  , ""
  -- JSON-SCALAR-1. The projection family: json_get_* above MINUS THE KEY.
  -- json_array is the member that already existed, which is why these are
  -- shaped as it is (Either, failure carries a reason) rather than as a
  -- total function with a default. A scalar element of a json_array had no
  -- reader at all before this, and the workaround -- serialize, strip the
  -- quotes -- loses every character jsonQuote escapes.
  --
  -- The error strings say "not a string" rather than naming a member, because
  -- there is no member: that difference from json_get_string's message is the
  -- one visible sign at a call site of which family was used.
  , "json_as_string :: Json -> Either String String"
  , "json_as_string (JStr t) = Right t"
  , "json_as_string _        = Left \"json-as-string: not a string\""
  , ""
  -- Strict on '1.0', the same rule as json_get_int and for the same reason.
  , "json_as_int :: Json -> Either String Integer"
  , "json_as_int (JNum lx)"
  , "  | jsonIsIntLexeme lx = Right (read lx)"
  , "  | otherwise = Left (\"json-as-int: '\" ++ lx"
  , "                      ++ \"' is not an integer lexeme\")"
  , "json_as_int _ = Left \"json-as-int: not a number\""
  , ""
  , "json_as_bool :: Json -> Either String Bool"
  , "json_as_bool (JBool b) = Right b"
  , "json_as_bool _         = Left \"json-as-bool: not a bool\""
  , ""
  , "json_as_number :: Json -> Either String String"
  , "json_as_number (JNum lx) = Right lx"
  , "json_as_number _         = Left \"json-as-number: not a number\""
  , ""
  , "json_object :: Json"
  , "json_object = JObj []"
  , ""
  , "-- Replace-in-place, append when absent. Total on an object because the"
  , "-- parser rejects duplicates, which is what makes"
  , "-- json_get (json_set v k x) k == Right x hold unconditionally."
  , "jsonUpsert :: String -> Json -> [(String, Json)] -> [(String, Json)]"
  , "jsonUpsert k v [] = [(k, v)]"
  , "jsonUpsert k v ((k0,v0):r)"
  , "  | k0 == k   = (k, v) : r"
  , "  | otherwise = (k0, v0) : jsonUpsert k v r"
  , ""
  , "json_set :: Json -> String -> Json -> Either String Json"
  , "json_set (JObj kvs) k v = Right (JObj (jsonUpsert k v kvs))"
  , "json_set _ k _ = Left (\"json-set: not an object (setting '\" ++ k ++ \"')\")"
  , ""
  , "json_of_string :: String -> Json"
  , "json_of_string = JStr"
  , ""
  , "json_of_int :: Integer -> Json"
  , "json_of_int n = JNum (show n)"
  , ""
  , "json_of_bool :: Bool -> Json"
  , "json_of_bool = JBool"
  , ""
  , "json_of_list :: [Json] -> Json"
  , "json_of_list = JArr"
  ]

-- ---------------------------------------------------------------------------
-- §13.9 wasi.http.get (HTTP-GET-1) — the one CONDITIONAL preamble block
-- ---------------------------------------------------------------------------

-- | HTTP-GET-1. Does any statement body apply wasi.http.get? Computed ONCE in
-- generateHaskell and threaded to the imports, the preamble splice and the
-- package.yaml entries, which must agree or the generated project does not
-- compile. Bodies only, via stmtExprs: a type, a contract or a pattern cannot
-- hold the call. callsName is total over Expr, so a call nested in a branch or
-- a match arm is found.
usesHttpGet :: [Statement] -> Bool
usesHttpGet = any (any (callsName "wasi.http.get") . stmtExprs)

-- | The four package.yaml entries a fetching program adds. Pinned against
-- compiler/generated-deps.txt (Spec.hs HG-16), which the CI Stack cache key
-- hashes, so the cache learns this group instead of rebuilding it on every run
-- while reporting a hit.
--
-- http-types is already in http-client's closure; it is listed so that
-- `import Network.HTTP.Types.Status` resolves as a DIRECT dependency, which
-- stack requires. filepath is a GHC boot package (takeDirectory).
httpGetDeps :: [Text]
httpGetDeps = ["http-client", "http-client-tls", "http-types", "filepath"]

-- | LIST-KIND-1 / FS-SIZE-1: does the program call a builtin whose body needs
-- POSIX file status (wasi.fs.list-kinds or wasi.fs.size)? One predicate gates
-- the import, the preamble block and the package.yaml entry, on the
-- 'usesHttpGet' precedent: an unconditional import with a conditional
-- dependency would not compile for every other program.
usesPosixFs :: [Statement] -> Bool
usesPosixFs stmts =
  any (\n -> any (any (callsName n) . stmtExprs) stmts) posixFsBuiltins

-- | The builtins whose bodies live in 'posixFsPreamble'.
posixFsBuiltins :: [Name]
posixFsBuiltins = ["wasi.fs.list-kinds", "wasi.fs.size"]

-- | The one package.yaml entry a program that calls a POSIX file-status
-- builtin adds.
-- Pinned against compiler/generated-deps.txt (Spec.hs HG-16).
posixFsDeps :: [Text]
posixFsDeps = ["unix"]

posixFsImports :: [Text]
posixFsImports = [ "import qualified System.Posix.Files as PF" ]

-- | LIST-KIND-1. Each entry is classified by getSymbolicLinkStatus, which does
-- NOT follow a link, so a dangling link is "l" and a FIFO is "o" (wasi.fs.exists
-- answers "absent" and "file" for those two). Sorted by NAME before the prefix
-- is added, so the order is wasi.fs.list's. Any IOException (the directory, or
-- an entry removed between the listing and its lstat) answers RErr through
-- llmll_publish_io, as wasi.fs.list does.
posixFsPreamble :: [Text]
posixFsPreamble =
  [ ""
  , "wasi_fs_list_kinds :: String -> IO ()"
  , "wasi_fs_list_kinds path = llmll_publish_io $ do"
  , "  entries <- listDirectory path"
  , "  let dir = if not (null path) && last path == '/' then path else path ++ \"/\""
  , "  kinds <- mapM (\\e -> do"
  , "                  st <- PF.getSymbolicLinkStatus (dir ++ e)"
  , "                  return (llmll_entryKind st : ' ' : e))"
  , "                (sort entries)"
  , "  _ <- evaluate (length (concat kinds))"
  , "  return (RList kinds)"
  , ""
  , "llmll_entryKind :: PF.FileStatus -> Char"
  , "llmll_entryKind st"
  , "  | PF.isSymbolicLink st = 'l'"
  , "  | PF.isDirectory st    = 'd'"
  , "  | PF.isRegularFile st  = 'f'"
  , "  | otherwise            = 'o'"
  -- FS-SIZE-1. getFileStatus FOLLOWS a symlink. A missing path or a dangling
  -- link throws IOException, which llmll_publish_io answers as RErr. A target
  -- that is not a regular file is refused BEFORE the size is read, so only a
  -- regular file's st_size reaches RCode: that is what makes the RespFact row
  -- {v >= 0} true. The file is never opened, so a FIFO does not block.
  , ""
  , "wasi_fs_size :: String -> IO ()"
  , "wasi_fs_size path = llmll_publish_io $ do"
  , "  st <- PF.getFileStatus path"
  , "  if PF.isRegularFile st"
  , "    then return (RCode (fromIntegral (PF.fileSize st)))"
  , "    else ioError (userError (\"wasi.fs.size: \" ++ path ++ \" is not a regular file\"))"
  ]

-- | HTTP-GET-1 imports. renameFile and openBinaryTempFile come from modules the
-- unconditional header already imports (directory, base); they are imported
-- HERE, as a second import of the same module, so a non-fetching program
-- carries no unused import. methodGet is http-types' Method constant: the
-- generated module has no OverloadedStrings, so a bare "GET" would not type.
httpGetImports :: [Text]
httpGetImports =
  [ "import Network.HTTP.Client (newManager, parseRequest, withResponse, responseStatus, responseBody, brRead, method, redirectCount, responseTimeout, responseTimeoutMicro, HttpException)"
  , "import Network.HTTP.Client.TLS (tlsManagerSettings)"
  , "import Network.HTTP.Types.Status (statusCode)"
  , "import Network.HTTP.Types.Method (methodGet)"
  , "import System.FilePath (takeDirectory)"
  , "import System.IO (openBinaryTempFile)"
  , "import System.Directory (renameFile)"
  ]

-- | HTTP-GET-1 (§13.9). The contract is docs/design/http-get-1-proposal.md
-- section 4, clause by clause:
--
--   4.1 scheme: a url not beginning http:// or https:// answers RErr before
--       any request (the parser would also refuse it; two independent guards);
--   4.2 redirects: followed, bounded at 10, the final status decides;
--   4.3 the body streams into a temporary in dest's directory, binary, never
--       decoded, never held whole;
--   4.4 rename onto dest and RNone only when the body reader reached end of
--       stream WITHOUT an exception AND the final status is 2xx;
--   4.5 every other case removes the temporary, leaves dest as it was, and
--       answers RErr prefixed "wasi.http.get: ";
--   4.6 a 60-second whole-transfer budget (responseTimeoutMicro);
--   4.7 certificate validation ON (tlsManagerSettings), no insecure mode;
--   4.8 method GET, set explicitly, because parseRequest honours a leading
--       method word in the string;
--   4.9 dest's parent is not created; a missing parent is RErr.
--
-- llmll_publish_io catches IOException ONLY. http-client throws HttpException,
-- which is not one, so this body catches it itself; without that `try` a
-- refused connection would be an uncaught exception rather than an RErr value,
-- breaking the no-crash property every other wasi body keeps.
--
-- A body that ends before its declared length raises inside brRead, so a
-- truncated 200 never reaches the rename: that is the conjunction in 4.4, and
-- it is the clause that protects the campaign's provenance root (a SHA-256 pin
-- over dest). A rule that renamed on 2xx alone would pin a partial download.
httpGetPreamble :: [Text]
httpGetPreamble =
  [ ""
  , "-- HTTP-GET-1 (§13.9): fetch url to dest as BYTES. RNone on a 2xx with the"
  , "-- complete body renamed onto dest; RErr otherwise with dest UNCHANGED."
  , "wasi_http_get :: String -> String -> IO ()"
  , "wasi_http_get url dest = llmll_publish_io $"
  , "  if not (isPrefixOf \"http://\" url || isPrefixOf \"https://\" url)"
  , "    then return (RErr \"wasi.http.get: unsupported scheme\")"
  , "    else do"
  , "      r <- try (llmll_http_fetch url dest)"
  , "      return (either (\\e -> RErr (\"wasi.http.get: \" ++ show (e :: HttpException))) id r)"
  , ""
  , "llmll_http_fetch :: String -> String -> IO Response"
  , "llmll_http_fetch url dest = do"
  , "  mgr <- newManager tlsManagerSettings"
  , "  req0 <- parseRequest url"
  , "  let req = req0 { method = methodGet"
  , "                 , redirectCount = 10"
  , "                 , responseTimeout = responseTimeoutMicro 60000000 }"
  , "  (tmp, h) <- openBinaryTempFile (takeDirectory dest) \".wasi-http-get\""
  , "  let cleanup = hClose h >> removeFile tmp"
  , "      body = do"
  , "        outcome <- withResponse req mgr $ \\resp -> do"
  , "          let code = statusCode (responseStatus resp)"
  , "              loop = do"
  , "                chunk <- brRead (responseBody resp)"
  , "                if BS.null chunk then return () else BS.hPut h chunk >> loop"
  , "          r <- try loop"
  , "          return (either (\\e -> Left (code, e :: HttpException)) (const (Right code)) r)"
  , "        hClose h"
  , "        case outcome of"
  , "          Left (c, e) -> do"
  , "            removeFile tmp"
  , "            return (RErr (\"wasi.http.get: incomplete transfer (HTTP \" ++ show c ++ \"): \" ++ show e))"
  , "          Right c"
  , "            | c >= 200 && c < 300 -> renameFile tmp dest >> return RNone"
  , "            | otherwise -> do"
  , "                removeFile tmp"
  , "                return (RErr (\"wasi.http.get: HTTP \" ++ show c))"
  -- Clause 4.6, two layers. responseTimeout above covers the connection and
  -- the response headers (http-client applies it to nothing else); this
  -- System.Timeout wrapper covers the whole transfer, body included. When the
  -- wrapper fires, the exception it throws into `body` already ran `cleanup`,
  -- so the Nothing arm must NOT clean again (removeFile on the removed
  -- temporary would raise and reach llmll_publish_io as the wrong RErr).
  --
  -- MEASURED 2026-09-07 (scripts/tests/test_http_get_1.py, the two hung-server
  -- cells), in two runs of the built program. Run one had responseTimeout
  -- ALONE: a listener that never answers, and one that stalls after one body
  -- byte, both held the process past 130 s, so the library's budget covered
  -- neither shape here (the reason was not established). Run two added this
  -- wrapper: both shapes answer RErr at about 60 s. So System.Timeout DOES
  -- interrupt a blocked socket read in the generated program's RTS. That is
  -- the discriminator PROC-TIMEOUT-1 leaves implicit: waitForProcess is a
  -- blocking safe foreign call the non-threaded RTS cannot interrupt, while a
  -- socket read goes through the IO manager and can be. The budget is REAL,
  -- clause 4.6 stands as written, and this wrapper is the layer that delivers
  -- it; do not remove it on the argument that responseTimeout already covers
  -- the header phase, because measured, it did not.
  , "  res <- timeout 60000000 (body `onException` cleanup)"
  , "  case res of"
  , "    Nothing -> return (RErr \"wasi.http.get: budget of 60 seconds exceeded\")"
  , "    Just r  -> return r"
  ]

-- ---------------------------------------------------------------------------
-- Statement emitter
-- ---------------------------------------------------------------------------

emitStmt :: Statement -> Text
emitStmt (STypeDef name body)             = emitTypeDef name body
emitStmt (SDefInterface name fns laws)      = emitInterface name fns laws
emitStmt (SDefLogic name params mRet c b) = emitDefLogic name params mRet c b
-- LT-INV (v0.11): SDef and SDefShell emit identically to SDefLogic.
emitStmt (SDef      name params mRet c b) = emitDefLogic name params mRet c b
-- GENERICS-1 (S6): a generic def-shell keeps its type parameters, so its
-- signature carries the class context of their declared constraints.
emitStmt (SDefShell name params mRet c b _ tps) = emitDefLogicWith tps name params mRet c b
-- v0.12.1: def-invariant codegen unchanged from its prior SDefLogic form.
emitStmt (SDefInvariant name params mRet c b) = emitDefLogic name params mRet c b
-- D2: SLetrec emits as a regular Haskell function.
-- The {- letrec :decreases ... -} marker is a breadcrumb for the D4 LH annotation pass.
emitStmt (SLetrec name params mRet c dec b) =
  "{- letrec :decreases " <> emitExpr dec <> " -}\n"
  <> emitDefLogic name params mRet c b
emitStmt (SCheck prop)                    = emitCheck prop
emitStmt (SImport _)                      = ""  -- handled in header
emitStmt (SExpr _)                        = ""  -- top-level exprs not representable
emitStmt SDefMain{}                       = ""  -- goes to Main.hs
emitStmt (SOpen _ _)                      = ""  -- compile-time namespace annotation
emitStmt (SExport _)                      = ""  -- compile-time export annotation
emitStmt (STrust _ _)                     = ""  -- trust declaration (compile-time)
emitStmt (SWeaknessOk _ _)                = ""  -- weakness suppression (compile-time)

-- | RESERVED-NAME-1: 'emitStmt', except that a sum type with a renamed
-- constructor derives Eq only and gets 'emitShowInstance', so 'show' prints
-- the source constructor name. @srcOf@ maps a renamed Haskell name to its
-- unrenamed form; it is empty for a program with no collision, and then this
-- is 'emitStmt' exactly.
--
-- CTOR-FN-FIELD-1: a sum type in @noEq@ (it holds a function, Command or
-- Promise) gets no deriving clause and no Show instance, renamed or not,
-- because GHC has neither instance for its fields. @noEq@ is empty for a
-- program with no such type, and then the output is unchanged.
emitStmtRenamed :: Map Text Text -> Set.Set Name -> Statement -> Text
emitStmtRenamed srcOf noEq (STypeDef name (TSumType ctors))
  | name `Set.member` noEq = sumTypeDecl name ctors <> "\n"
  | any ((`Map.member` srcOf) . fst) ctors =
      sumTypeDecl name ctors
         <> "\n  deriving (Eq)\n"
         <> emitShowInstance srcOf (toHsIdent name) ctors
emitStmtRenamed _ _ stmt = emitStmt stmt

-- | The @data@ declaration of a sum type, without its deriving clause.
sumTypeDecl :: Name -> [(Name, Maybe Type)] -> Text
sumTypeDecl name ctors =
  let fmtCtor (c, Nothing) = toHsIdent c
      fmtCtor (c, Just t)  = toHsIdent c <> " " <> hsArg AppArg t
  in "data " <> toHsIdent name <> "\n  = " <> T.intercalate "\n  | " (map fmtCtor ctors)

-- | Emit a type declaration as newtype / data / type alias.
emitTypeDef :: Name -> Type -> Text
emitTypeDef name (TSumType ctors) =
  sumTypeDecl name ctors <> "\n  deriving (Eq, Show)\n"
emitTypeDef name (TCustom body)
  -- Sum type from ParserJSON (legacy path — should not reach here after refactor,
  -- kept as fallback for any TCustom that still contains a pipe-separated list).
  | " | " `T.isInfixOf` body =
      let parts = map T.strip (T.splitOn " | " body)
          ctors  = T.intercalate "\n  | " (map emitCtorDecl parts)
      in "data " <> toHsIdent name <> "\n  = " <> ctors
         <> "\n  deriving (Eq, Show)\n"
  -- Plain type alias
  | otherwise = "type " <> toHsIdent name <> " = " <> toHsType (TCustom body) <> "\n"
emitTypeDef name (TDependent _ base _) =
  -- Emit as type alias so QuickCheck can generate values via the base Arbitrary instance.
  "type " <> toHsIdent name <> " = " <> toHsType base <> "\n"
emitTypeDef name body =
  "type " <> toHsIdent name <> " = " <> toHsType body <> "\n"

-- | Map LLMLL primitive type name to the correct Haskell type.
-- Used in constructor payload position where TCustom would otherwise emit the name verbatim.
mapLlmllPrimType :: Text -> Text
mapLlmllPrimType "unit"   = "()"
mapLlmllPrimType "string" = "String"
mapLlmllPrimType "int"    = "Integer"  -- LT-INT (v0.11): mathematical-integer semantics
mapLlmllPrimType "bool"   = "Bool"
mapLlmllPrimType "float"  = "Double"
mapLlmllPrimType other    = toHsIdent other  -- user-defined types: pascal-case

-- | Emit one data constructor from "CtorName" or "CtorName:PayloadType".
emitCtorDecl :: Text -> Text
emitCtorDecl t =
  case T.splitOn ":" t of
    [ctor]          -> toHsIdent ctor
    [ctor, payload] -> toHsIdent ctor <> " " <> mapLlmllPrimType (T.strip payload)
    (ctor:rest)     -> toHsIdent ctor <> " " <> mapLlmllPrimType (T.strip (T.intercalate ":" rest))
    []              -> "_Unknown"

-- | Emit a single data constructor (legacy helper; kept for completeness).
emitDataCtor :: Text -> Text
emitDataCtor t =
  let ws = T.words t
  in case ws of
    []     -> "_Unknown"
    [c]    -> toHsIdent c
    (c:ts) -> toHsIdent c <> " " <> T.unwords (map (hsArg AppArg . TCustom) ts)

-- | Emit a def-interface as a Haskell typeclass + law properties.
emitInterface :: Name -> [(Name, Type)] -> [Property] -> Text
emitInterface name fns laws = T.unlines $
  [ "class " <> toHsIdent name <> " t where" ]
  ++ map emitMethod fns
  ++ [ "" ]
  ++ concatMap (emitLaw name) (zip [1..] laws)
  where
    emitMethod (fname, ftype) =
      "  " <> toHsIdent fname <> " :: t -> " <> emitFnType ftype

-- | Emit a single interface law as a QuickCheck property.
-- Naming convention: prop_InterfaceName_law_N (auto-numbered).
emitLaw :: Name -> (Int, Property) -> [Text]
emitLaw ifaceName (idx, Property _desc bindings body _subjects) =
  let propName = "prop_" <> toHsIdent ifaceName <> "_law_" <> tshow idx
      paramNames = T.unwords (map (toHsIdent . fst) bindings)
      paramTypes = map (hsArg ArrowArg . snd) bindings
      sig = propName <> " :: " <> T.intercalate " -> " (paramTypes ++ ["Bool"])
      def = propName <> " " <> paramNames <> " = " <> emitExpr body
  in [ "-- " <> toHsIdent ifaceName <> " law " <> tshow idx
     , sig
     , def
     , ""
     ]
  where
    tshow :: Show a => a -> Text
    tshow = T.pack . show

emitFnType :: Type -> Text
emitFnType (TFn args ret) =
  T.intercalate " -> " (map (hsArg ArrowArg) args ++ [toHsType ret])
emitFnType t = toHsType t

-- | Emit a def-logic as a Haskell function.
emitDefLogic :: Name -> [(Name, Type)] -> Maybe Type -> Contract -> Expr -> Text
emitDefLogic = emitDefLogicWith []

-- | GENERICS-1 (S6): the Haskell classes a declared constraint maps to:
-- @eq@ to Eq, @ord@ to Ord, @key@ to Ord and Show (the preamble's map
-- functions take @(Ord k, Show k)@, witness G1). A bare parameter maps to
-- none. Codegen stays polymorphic; the context comes from the declared
-- constraint, not from the reached preamble calls (plan F1), and a pinned
-- test (Spec.hs, G1-S6) checks that every preamble context is covered by the
-- class set of the constraint its argument's gate demands.
constraintHsClasses :: Maybe TyConstraint -> [Text]
constraintHsClasses c = case c of
  Nothing    -> []
  Just TCEq  -> ["Eq"]
  Just TCOrd -> ["Ord"]
  Just TCKey -> ["Ord", "Show"]

-- | GENERICS-1 (S6): the signature context of a generic, in declared order:
-- @(Ord tp_k, Show tp_k) => @, or empty when no parameter is constrained.
typeParamContext :: [(Name, Maybe TyConstraint)] -> Text
typeParamContext tps =
  case [ cls <> " " <> toHsType (TParam p c) | (p, c) <- tps, cls <- constraintHsClasses c ] of
    []  -> ""
    [x] -> x <> " => "
    xs  -> "(" <> T.intercalate ", " xs <> ") => "

-- | 'emitDefLogic' with the type parameters of a generic def-shell. A generic
-- always emits its signature when its return type is declared (rule 5 types
-- every parameter), with 'typeParamContext' in front; with no declared
-- return GHC infers the signature, context included.
emitDefLogicWith :: [(Name, Maybe TyConstraint)] -> Name -> [(Name, Type)] -> Maybe Type -> Contract -> Expr -> Text
emitDefLogicWith tps name params mRet contract body = T.unlines $
  sigLines ++
  [ toHsIdent name <> paramNames <> " ="
  , "  " <> bodyWithPre
  , ""
  ]
  where
    -- Only emit a type signature when we have an explicit return type.
    -- Omitting the sig lets GHC infer the most general type without conflicts.
    sigLines
      | Just retT <- mRet, not (isPolyType retT) =
        [ toHsIdent name <> " :: " <> typeParamContext tps
          <> T.intercalate " -> " (paramTys ++ [toHsType retT])
        ]
      | otherwise = []  -- omit sig; GHC infers
    -- EVAL-STRICT-1 (LLMLL.md §4): a zero-parameter definition is a function of
    -- (), so a call `(k)` evaluates its body there and a bare `k` evaluates
    -- nothing. A Haskell top-level value would be one term for both.
    paramTys = if null params then ["()"] else map (hsArg ArrowArg . snd) params
    -- EVAL-ORDER-1: each parameter has a bang. The caller has evaluated every
    -- argument already ('esForceArgs'), so no result changes. The bang gives
    -- GHC back part of the strictness that pseq hides from it.
    paramNames = if null params then " ()"
                 else " " <> T.unwords (map (("!" <>) . toHsIdent . fst) params)
    -- Wrap body in a pre-condition assertion using seq (purely functional).
    -- LT-PPR (v0.11): predicate-carrying ?proof-required in pre-position emits
    -- the predicate directly as the assertion; the error stub is elided since
    -- the predicate IS the runnable check. Post-position wraps result in a let
    -- so the assertion sees the computed value before it is returned.
    bodyWithPre = case contractPre contract of
      Just (EHole (HProofRequired _ (Just pred))) ->
        let preExpr = "if " <> emitExpr pred <> " then () else error \"pre-condition (proof-required predicate) failed\""
        in "(let { _pre_ = " <> preExpr <> " } in _pre_ `seq` " <> bodyWithPost <> ")"
      Nothing -> bodyWithPost
      Just e  ->
        let preExpr = "if " <> emitExpr e <> " then () else error \"pre-condition failed\""
        in "(let { _pre_ = " <> preExpr <> " } in _pre_ `seq` " <> bodyWithPost <> ")"
    bodyWithPost = case contractPost contract of
      Just (EHole (HProofRequired _ (Just pred))) ->
        "(let { _result_ = " <> emitBodyExpr <> "; _ppost_ = if " <> emitExpr pred
        <> " then () else error \"post-condition (proof-required predicate) failed\" } in _ppost_ `seq` _result_)"
      _ -> emitBodyExpr
    -- LEVER-A0: bytes-zero's length comes from the declared return type — the
    -- typechecker admits (bytes-zero) as a body only under a literal
    -- '-> bytes[n]' (the v1 determining context), so mRet is authoritative here.
    emitBodyExpr = case (mRet, body) of
      -- EVAL-STRICT-1: the buffer is built fully, like every structure a builtin returns.
      (Just (TBytes n), EApp "bytes-zero" []) -> "(llmll_full llmll_uS (bytes_zero " <> T.pack (show n) <> "))"
      -- EXAMPLE-BUILD-1: `llmll build` instruments contracts before this point,
      -- so a `(bytes-zero)` body with a pre or post arrives wrapped in a `let`
      -- or an `if` and the case above does not see it. The checker admits
      -- `bytes-zero` only as a whole body under a literal `bytes[n]` return, so
      -- every zero-argument `bytes-zero` in this definition is that body; it
      -- gets its length here and the generic path emits it.
      (Just (TBytes n), _)                    -> emitExpr (fillBytesZero n body)
      _                                       -> emitExpr body

-- | EXAMPLE-BUILD-1: give each zero-argument `bytes-zero` its length.
fillBytesZero :: Int -> Expr -> Expr
fillBytesZero n = go
  where
    go e = case e of
      EApp "bytes-zero" [] -> EApp "bytes-zero" [ELit (LitInt (fromIntegral n))]
      EPrim _ (PrimSrc FormOp "bytes-zero") [] -> EApp "bytes-zero" [ELit (LitInt (fromIntegral n))]
      EApp f as      -> EApp f (map go as)
      EPrim pOp pSrc as       -> EPrim pOp pSrc (map go as)
      ELet bs b      -> ELet [ (p, t, go x) | (p, t, x) <- bs ] (go b)
      EIf c t f      -> EIf (go c) (go t) (go f)
      EMatch sc arms -> EMatch (go sc) [ (p, go x) | (p, x) <- arms ]
      EPair a b      -> EPair (go a) (go b)
      EAwait x       -> EAwait (go x)
      ELambda ps x   -> ELambda ps (go x)
      EDo steps      -> EDo [ st { dsExpr = go (dsExpr st) } | st <- steps ]
      _              -> e

-- | Emit a check block as a QuickCheck property.
emitCheck :: Property -> Text
emitCheck prop = T.unlines
  [ "-- check: " <> propDescription prop
  , "prop_" <> sanitizeCheckLabel (propDescription prop)
    <> " :: " <> T.intercalate " -> " (map (hsArg ArrowArg . snd) (propBindings prop) ++ ["Bool"])
  , "prop_" <> sanitizeCheckLabel (propDescription prop)
    <> " " <> T.unwords (map (toHsIdent . fst) (propBindings prop))
    <> " = " <> emitExpr (propBody prop)
  , ""
  ]

-- | Sanitize a check-block label for use as a Haskell 'prop_*' function name.
-- Replaces any character outside [a-zA-Z0-9] with '_', then collapses runs of
-- underscores, and strips a leading/trailing underscore.
sanitizeCheckLabel :: Text -> Text
sanitizeCheckLabel lbl =
  let replaced  = T.map (\c -> if isAsciiAlphaNum c then c else '_') lbl
      collapsed = T.intercalate "_" . filter (not . T.null) $ T.splitOn "__" replaced
  in T.dropWhile (== '_') . T.dropWhileEnd (== '_') $ collapsed
  where
    isAsciiAlphaNum c = (c >= 'a' && c <= 'z')
                     || (c >= 'A' && c <= 'Z')
                     || (c >= '0' && c <= '9')

-- ---------------------------------------------------------------------------
-- Expression emitter
-- ---------------------------------------------------------------------------

emitExpr :: Expr -> Text
emitExpr (ELit lit)        = emitLit lit
emitExpr (EVar name)       = toHsIdent name
emitExpr (EPair a b)       =
  esForceArgs False [a, b] $ \as' -> case as' of
    [a', b'] -> "(" <> emitExpr a' <> ", " <> emitExpr b' <> ")"
    _        -> error "emitExpr EPair: esForceArgs changed the arity"
emitExpr (EIf c t f)       =
  esBeforeArms (mayFail c && (mayFail t || mayFail f)) (emitExpr c) $ \c' ->
    "(if " <> c' <> " then " <> emitExpr t <> " else " <> emitExpr f <> ")"
emitExpr (ELet bs body)    = emitLet bs body
emitExpr (EApp f [msg])                   -- v0.6.3: contract assertion (BUG-2)
  | f == "runtime-error" || f == clauseGuardTag <> "runtime-error"
  = "(error " <> emitExpr msg <> ")"
-- EVAL-STRICT-1 (LLMLL.md §4): a call to a zero-parameter function passes ().
emitExpr (EApp func [])
  | esZeroArgCall func     = "(" <> toHsIdent func <> " ())"
emitExpr (EApp func args)
  | func `elem` esLazyOps  = esLazyArgs args (emitApp func)
  | otherwise              = esForceArgs (not (esIsCtor func)) args (esForceResult func . emitApp func)
emitExpr (EPrim _ (PrimSrc FormOp op) args)
  | op `elem` esLazyOps    = esLazyArgs args (emitOp op)
  | otherwise              = esForceArgs (op `notElem` esTotalOps) args (emitOp op)
-- NAME-RESOLVE-1 A1: an application-form or value-form builtin node is emitted
-- as the application or variable it was written as.
emitExpr (EPrim _ (PrimSrc FormApp f) args) = emitExpr (EApp f args)
emitExpr (EPrim _ (PrimSrc FormVar v) _)    = emitExpr (EVar v)
emitExpr (EMatch scrut cs) = emitMatch scrut cs
emitExpr (ELambda [] body) = "(\\() -> " <> emitExpr body <> ")"  -- EVAL-STRICT-1
emitExpr (ELambda ps body) =
  "(\\" <> T.unwords (map (toHsIdent . fst) ps) <> " -> " <> emitExpr body <> ")"
emitExpr (EAwait e)        =
  -- v0.3 §3.2: exception-safe await returning Result[t, DelegationError]
  "(do { r_ <- try (Async.wait " <> emitExpr e <> "); "
  <> "case r_ of { Left (e_ :: SomeException) -> pure (Left (show e_)); "
  <> "Right v_ -> pure (Right v_) } })"
emitExpr (EDo steps)       = emitDo steps
emitExpr (EHole hk)        = emitHole hk

-- | EVAL-STRICT-1 (LLMLL.md §4): each binding is evaluated before the next and
-- before the body. A nested forced `case` per binding, in binding order, so a
-- binding sees only the bindings before it. A Haskell `let` is lazy and
-- recursive: an unread binding never ran, and `(let [(x 1) (x (+ x 1))] x)`
-- was a GHC "Conflicting definitions" error after `llmll check` accepted it.
--
-- EVAL-ORDER-1: a binding that may fail before a later binding or a body that
-- may fail is followed by pseq ('esOrdered').
emitLet :: [(Pattern, Maybe Type, Expr)] -> Expr -> Text
emitLet binds body = go binds
  where
    go [] = emitExpr body
    go (b@(pat, _, e) : rest) =
      let ordered = bindMayFail b && (any bindMayFail rest || mayFail body)
      in "(case " <> emitExpr e <> " of { " <> esOrdered ordered pat (go rest) <> " })"
    -- A pattern that its value may not match fails in the binding itself.
    bindMayFail (pat, _, e) = mayFail e || refutable pat
    refutable pat = case pat of
      PVar _            -> False
      PWildcard         -> False
      PConstructor c ps | c `elem` spellingsOf (Set.singleton BPair) -> any refutable ps
      _                 -> True

emitApp :: Name -> [Expr] -> Text
emitApp "first"  [a] = "(fst " <> emitExpr a <> ")"
emitApp "second" [a] = "(snd " <> emitExpr a <> ")"
emitApp "pair"   [a,b] = "(" <> emitExpr a <> ", " <> emitExpr b <> ")"
-- BYTES-TABULATE-1: the generator becomes a function of the index, with the
-- extra arguments applied first. 'emitExpr' has already forced n and each
-- non-atomic extra argument, in order, through 'esForceArgs', so they are
-- evaluated once, before the index loop, even when n is 0 (call-by-value).
-- The clause form takes the context string first, as the other guarded
-- operations do; it is variadic, so it cannot use their generic equation.
emitApp "bytes-tabulate" (n : g : as) =
  "(bytes_tabulate " <> wrap n <> " " <> tabulateGenFn g as <> ")"
emitApp "clause%bytes-tabulate" (ctx : n : g : as) =
  "(llmll_cl_bytes_tabulate " <> wrap ctx <> " " <> wrap n <> " " <> tabulateGenFn g as <> ")"
-- CLAUSE-WELLDEF-1: the guarded partial operations of a clause check
-- (Contracts.guardClause). The first argument is the context string.
emitApp f (ctx : args)
  | Just op <- T.stripPrefix clauseGuardTag f
  , Just h  <- lookup op clauseGuardHelpers
  = "(" <> h <> " " <> T.unwords (map wrap (ctx : args)) <> ")"
-- B3 fix: operators used as app fn names (kind:app, fn:"/") must be routed to
-- emitOp, otherwise we emit `(/ (i) (width))` which GHC parses as a section.
emitApp op args
  | op `elem` ["/", "mod", "%", "+", "-", "*", "=", "!=",
               "<", ">", "<=", ">=", "and", "or", "not", "=>", "<=>"]
  = emitOp op args
-- LT-INT (v0.11): Class A LENGTH primitives keep concrete `Int` Haskell
-- results and are lifted back to `Integer` here. INT-INDEX-WRAP-1: INDEX
-- arguments no longer cross a `fromIntegral :: Int` seam, which wrapped 2^64
-- to 0; list_nth, string_slice, string_char_at, bytes_get and bytes_set take
-- the unbounded `Integer`, compare it, and narrow only inside the collection
-- (int-index-wrap-1-proposal D1). bytes-zero keeps its seam: its length comes
-- from a TBytes Int that BYTES-LEN-RANGE-1 already bounds.
emitApp "list-length"   [xs]     = "(fromIntegral (list_length " <> wrap xs <> ") :: Integer)"
emitApp "string-length" [s]      = "(fromIntegral (string_length " <> wrap s <> ") :: Integer)"
-- LEVER-A0: bytes ops take the same Class-A seam (Int indices at the Haskell
-- boundary, Integer at the LLMLL surface). Map ops need no seam cases — keys
-- and values are already Integer-typed, so the generic fallback emits
-- (map_has (m) (k)) etc. via toHsIdent.
emitApp "bytes-length"  [b]      = "(fromIntegral (bytes_length " <> wrap b <> ") :: Integer)"
emitApp "bytes-get"     [b,i]    = "(bytes_get " <> wrap b <> " " <> wrap i <> ")"
emitApp "bytes-set"     [b,i,v]  = "(bytes_set " <> wrap b <> " " <> wrap i <> " " <> wrap v <> ")"
-- EXAMPLE-BUILD-1: the length 'fillBytesZero' gives an instrumented body.
emitApp "bytes-zero"    [n]      = "(bytes_zero (fromIntegral " <> wrap n <> " :: Int))"
emitApp "list-nth"      [xs,i]   = "(list_nth " <> wrap xs <> " " <> wrap i <> ")"
emitApp "string-slice"  [s,f,t]  = "(string_slice " <> wrap s <> " " <> wrap f <> " " <> wrap t <> ")"
emitApp "string-char-at" [s,i]   = "(string_char_at " <> wrap s <> " " <> wrap i <> ")"
-- BUILTIN-BODY-1. The preamble binding is sha1_hash, not sha1, so without
-- this case the name reached the generic fallthrough below and emitted a
-- call to an identifier nothing defines. A program calling sha1 passed
-- `llmll check`, verified SAFE, and died at GHC with "Variable not in
-- scope". Its sibling hmac-sha1 resolves through the fallthrough already,
-- because hmac_sha1 IS the preamble's name for it. No coercion is needed
-- here: bytes[20] lowers to [Word8], which is what sha1_hash takes.
emitApp "sha1"          [b]      = "(sha1_hash " <> wrap b <> ")"
-- GENERIC-COMPARE-1: `compare` lowers to the preamble's llmll_compare, which
-- returns the Integer -1, 0 or 1. The fallthrough would bind Prelude's
-- `compare`, which returns Ordering. compare%<shape> (compare%int,
-- compare%(int,bool), ...) are the specialization pass's names for the same
-- call (the verifier's program only); they lower identically if they ever
-- reach codegen.
emitApp f [a, b]
  | f == "compare" || "compare%" `T.isPrefixOf` f
  = "(llmll_compare " <> wrap a <> " " <> wrap b <> ")"
emitApp func args =
  "(" <> toHsIdent func <> " " <> T.unwords (map wrap args) <> ")"

-- | BYTES-TABULATE-1: the generator of a tabulate as a Haskell function of the
-- index, @(\llmll_ti -> g a1 ... ak llmll_ti)@. @llmll_ti@ takes the reserved
-- prefix, so no user name can be captured by it.
tabulateGenFn :: Expr -> [Expr] -> Text
tabulateGenFn g as =
  "(\\llmll_ti -> " <> wrap g <> " " <> T.unwords (map wrap as ++ ["llmll_ti"]) <> ")"

-- | CLAUSE-WELLDEF-1: the preamble helper of each guarded clause operation.
clauseGuardHelpers :: [(Name, Text)]
clauseGuardHelpers =
  [ ("map-get",   "llmll_cl_map_get")
  , ("bytes-get", "llmll_cl_bytes_get")
  , ("bytes-set", "llmll_cl_bytes_set")
  , ("bytes-make",  "llmll_cl_bytes_make")   -- BYTES-UNSIZED-1
  , ("bytes-slice", "llmll_cl_bytes_slice")
  , ("bytes-tabulate", "llmll_cl_bytes_tabulate")  -- BYTES-TABULATE-1 (own emitApp equation)
  , ("unwrap",    "llmll_cl_unwrap")
  , ("/",         "llmll_cl_div")
  , ("mod",       "llmll_cl_mod")
  , ("%",         "llmll_cl_mod")
  , ("bit-and",   "llmll_cl_bit_and")
  , ("bit-or",    "llmll_cl_bit_or")
  , ("bit-xor",   "llmll_cl_bit_xor")
  , ("bit-shl",   "llmll_cl_bit_shl")
  , ("bit-shr",   "llmll_cl_bit_shr")
  , ("string-code-at",   "llmll_cl_string_code_at")
  , ("string-from-code", "llmll_cl_string_from_code") ]

-- | Wrap an argument expression in parentheses for safe Haskell emission.
-- LT-INT (v0.11): used by `emitApp` Class A clauses to insert `fromIntegral`
-- conversions cleanly without re-parenthesising the original expression.
wrap :: Expr -> Text
wrap e = "(" <> emitExpr e <> ")"


emitOp :: Name -> [Expr] -> Text
emitOp "="   [a,b] = "(" <> emitExpr a <> " == " <> emitExpr b <> ")"
emitOp "!="  [a,b] = "(" <> emitExpr a <> " /= " <> emitExpr b <> ")"
emitOp "and" [a,b] = "(" <> emitExpr a <> " && " <> emitExpr b <> ")"
emitOp "or"  [a,b] = "(" <> emitExpr a <> " || " <> emitExpr b <> ")"
emitOp "not" [a]   = "(not " <> emitExpr a <> ")"
-- IMPL-SUGAR: implication (not a || b) and biconditional (Bool ==)
emitOp "=>"  [a,b] = "(not " <> emitExpr a <> " || " <> emitExpr b <> ")"
emitOp "<=>" [a,b] = "(" <> emitExpr a <> " == " <> emitExpr b <> ")"
-- P4 fix: LLMLL `/` is integer division (spec §13.1); emit `div`, not `/`.
-- `/` as a bare Haskell infix requires Fractional, which Int does not satisfy.
emitOp "/"   [a,b] = "(" <> emitExpr a <> " `div` " <> emitExpr b <> ")"
-- `mod` already correct; `%` is not valid Haskell infix — guard both spellings.
emitOp "%"   [a,b] = "(" <> emitExpr a <> " `mod` " <> emitExpr b <> ")"
emitOp "mod" [a,b] = "(" <> emitExpr a <> " `mod` " <> emitExpr b <> ")"
emitOp op    args  =
  "(" <> T.intercalate (" " <> op <> " ") (map emitExpr args) <> ")"

-- | EVAL-ORDER-1 (LLMLL.md §4.7): the scrutinee is evaluated before an arm.
-- A Haskell @case@ with a name or @_@ as its first alternative evaluates
-- nothing, so that arm gets a bang, and pseq when the scrutinee and the arm's
-- body may both fail. In every other match the pseq stands before all the arms
-- ('esBeforeArms') when the scrutinee and any arm may fail. The catch-all below
-- counts as such an arm: GHC can see that a scrutinee reaches only it. For the
-- same reason a pseq inside one arm is not enough: GHC drops an arm that the
-- scrutinee cannot reach, and the pseq with it.
emitMatch :: Expr -> [(Pattern, Expr)] -> Text
emitMatch scrut cs = esBeforeArms orderedArms (emitExpr scrut) $ \scrut' ->
  "(case " <> scrut' <> " of { "
  <> T.intercalate "; " arms
  <> catchAll
  <> "})"
  where
    (orderedArms, arms) = case cs of
      ((pat, body) : rest) | catchesAll pat ->
        (False, esOrdered (mayFail scrut && mayFail body) pat (emitExpr body) : map emitArm rest)
      _ -> (mayFail scrut && (not exhaustive || any (mayFail . snd) cs), map emitArm cs)
    catchesAll pat = case pat of { PVar _ -> True; PWildcard -> True; _ -> False }
    emitArm (pat, body) = emitPat pat <> " -> " <> emitExpr body
    -- Only add a catch-all if the last pattern is not already exhaustive
    lastIsWild = case cs of
      [] -> False
      _  -> case fst (last cs) of
              PWildcard -> True
              PVar _    -> True   -- variable patterns are exhaustive
              _         -> False
    -- Any arm with a variable/wildcard pattern is exhaustive (it catches everything)
    anyArmIsExhaustive = any (catchesAll . fst) cs
    -- Suppress if Left+Right both appear (exhaustive Either match)
    ctorNames = [c | (PConstructor c _, _) <- cs]
    isEitherExhaustive = "Left" `elem` ctorNames && "Right" `elem` ctorNames
    -- Suppress if True+False both appear (exhaustive Bool match)
    isBoolExhaustive   = "True" `elem` ctorNames && "False" `elem` ctorNames
    -- Suppress if Success+Error both appear (exhaustive Result match)
    isResultExhaustive = "Success" `elem` ctorNames && "Error" `elem` ctorNames
    -- Suppress for TSumType: type-checker already verified exhaustiveness statically;
    -- if running, all constructors are covered (or there's a wildcard — also caught above).
    -- MATCH-CATCHALL-1. This read `isAdtExhaustive = not (null ctorNames)`, on
    -- the stated ground that any constructor pattern means the type checker
    -- already proved exhaustiveness. It does not. 'TypeCheck.checkExhaustive'
    -- proves it for 'TSumType', 'TResult' and 'TBool', and for every other
    -- scrutinee type it takes its own '_ -> pure () -- unknown type — no false
    -- positives' arm and proves nothing. Each layer assumed the other checked.
    --
    -- The witness ships CLEAN, with no warning to ship past:
    --
    --   (type Color (| Red) (| Green) (| Blue))
    --   (def mk [n: int] (if (> n 0) Red Blue))
    --   (def-shell pick [n: int] -> int (match (mk n) ((Red) 1) ((Green) 2)))
    --
    -- The scrutinee is a call to an unannotated function, so the checker does
    -- not recognise its type. Emitted before this change:
    -- `case (mk (n)) of { Red -> 1; Green -> 2 }`, and `pick 0` raised GHC's
    -- `Non-exhaustive patterns in case`.
    --
    -- The suppressor is DELETED rather than replaced by a coverage test. A
    -- coverage test needs the declared constructor set, 'emitExpr :: Expr ->
    -- Text' threads no environment, and threading one touches every arm of it
    -- to suppress an arm that is provably dead. The cost of deleting is that a
    -- fully-covering ADT match now carries an unreachable catch-all: inert at
    -- run time, and invisible to the compiler because 'emitPackageYaml' ships
    -- '-threaded' alone, with no '-Wall' and no '-Werror', so GHC reports no
    -- redundant-pattern warning. Restore a coverage test here if a generated
    -- project ever turns warnings on.
    exhaustive = lastIsWild || anyArmIsExhaustive || isEitherExhaustive
                            || isBoolExhaustive || isResultExhaustive
    catchAll = if exhaustive
               then " "
               else "; _ -> error \"non-exhaustive match\" "

-- PR 3: pure let-chain emitter for do-blocks.
-- Each step desugars to a let-binding that destructures the (State, Command) pair.
-- Intermediate commands are bound to _cmdN (discarded but named to avoid
-- GHC -Wunused-binds). The final step's pair is returned as the block result.
--
-- Example:
--   (do [s1 <- e0] [s2 <- e1] e2)
-- emits:
--   (let { (s1, _cmd0) = e0; (s2, _cmd1) = e1; (_s_2, _cmd2) = e2 } in (_s_2, _cmd2))
emitDo :: [DoStep] -> Text
emitDo [] = "((), ())"  -- empty do: unit state, unit command
emitDo steps =
  let ishow     = T.pack . show   -- local alias: tshow not in scope here
      indexed   = zip [0 :: Int ..] steps
      bindings  = map mkBinding indexed
      (finalIdx, _) = last indexed
      finalState = stateVar ishow finalIdx (last steps)
      finalCmd   = "_cmd" <> ishow finalIdx
  -- EVAL-STRICT-1 (LLMLL.md §4, §9.6): every step is evaluated, in order,
  -- including an anonymous step and a `:discard` step, as the let chain the
  -- block compiles to. Each step's pair is forced by a nested `case`.
  -- EVAL-ORDER-1: with pseq when this step and a later one may fail.
  in foldr (\(e, pat, ordered) k -> "(case " <> emitExpr e <> " of { "
                                     <> esOrderedText ordered ("llmll_p@" <> pat) pat "llmll_p" k <> " })")
           ("(" <> finalState <> ", " <> finalCmd <> ")") bindings
  where
    stateVar _     _ (DoStep (Just n) _ _) = toHsIdent n
    stateVar ishow i (DoStep Nothing  _ _) = "_s_" <> ishow i

    mkBinding (i, step@(DoStep _ e _)) =
      let ishow = T.pack . show
      in ( e, "(" <> stateVar ishow i step <> ", _cmd" <> ishow i <> ")"
         , mayFail e && any (\(DoStep _ e' _) -> mayFail e') (drop (i + 1) steps) )

emitHole :: HoleKind -> Text
emitHole (HNamed n)        = "( error (\"hole: \" ++ " <> T.pack (show (T.unpack n)) <> ") {- HOLE -} )"
emitHole (HDelegate spec)  = case delegateOnFailure spec of
  Nothing -> "( error (\"delegate: \" ++ " <> T.pack (show (T.unpack (delegateAgent spec))) <> ") )"
  Just fb -> emitExpr fb
emitHole (HDelegateAsync s)= "( error (\"delegate-async: \" ++ " <> T.pack (show (T.unpack (delegateAgent s))) <> ") )"
emitHole (HDelegatePending _) = "( error \"delegate-pending: blocking hole\" )"
-- D3: proof-required holes in body position compile to an error stub — the LH pipeline validates this site.
-- LT-PPR (v0.11): predicate-carrying form in pre/post is handled by emitDefLogic; body position ignores the predicate.
emitHole (HProofRequired r _) = "( error \"PROOF REQUIRED [" <> r <> "]: add LiquidHaskell annotation\" )"
emitHole (HScaffold spec)  = "( error (\"scaffold: \" ++ " <> T.pack (show (T.unpack (scaffoldTemplate spec))) <> ") )"
emitHole _                 = "( error \"unresolved hole\" )"

-- ---------------------------------------------------------------------------
-- Pattern emitter
-- ---------------------------------------------------------------------------

emitPat :: Pattern -> Text
emitPat PWildcard             = "_"
emitPat (PVar n)              = toHsIdent n
emitPat (PLiteral lit)        = emitLit lit
emitPat (PConstructor "pair" [p1, p2]) = "(" <> emitPat p1 <> ", " <> emitPat p2 <> ")"
emitPat (PConstructor c [])   = rewriteCtor c
emitPat (PConstructor c subs) = "(" <> rewriteCtor c <> " " <> T.unwords (map emitPat subs) <> ")"

-- | Rewrite LLMLL constructor names to their Haskell codegen equivalents.
-- Result[t,e] is emitted as Either e t, so Success -> Right, Error -> Left.
rewriteCtor :: Name -> Text
rewriteCtor "Success" = "Right"
rewriteCtor "Error"   = "Left"
rewriteCtor other     = toHsIdent other

-- ---------------------------------------------------------------------------
-- Literal emitter
-- ---------------------------------------------------------------------------

emitLit :: Literal -> Text
emitLit (LitInt n)    = "(" <> T.pack (show n) <> " :: Integer)"  -- LT-INT (v0.11): unbounded
-- FLOAT-LIT-1 (Rev 1, R1-1): a zero literal is +0.0, whatever its sign or
-- spelling. A negative literal is parenthesised and annotated like the int arm
-- (D8): bare, (Box -0.5) is GHC's parse error "Box - 0.5". `check` refuses a
-- non-finite literal, so the last arm is unreachable; it emits a typed error
-- rather than the unbound identifier Infinity GHC used to reject.
emitLit (LitFloat d)
  | isNaN d || isInfinite d =
      "(error \"internal: non-finite float literal reached codegen (FLOAT-LIT-1)\" :: Double)"
  | d == 0    = "0.0"
  | d < 0     = "(" <> T.pack (show d) <> " :: Double)"
  | otherwise = T.pack (show d)
emitLit (LitString s) = T.pack (show (T.unpack s))  -- uses Haskell show for quoting
emitLit (LitBool b)   = if b then "True" else "False"
emitLit LitUnit       = "()"

-- ---------------------------------------------------------------------------
-- Type emitter (for signatures)
-- ---------------------------------------------------------------------------

-- | True when a type is a polymorphic variable (GHC cannot unify with concrete types).
isPolyType :: Type -> Bool
isPolyType (TVar _)     = True
isPolyType (TCustom "_") = True
-- GENERICS-1: a rigid parameter is declared, so the signature is emitted
-- (with its class context, S6) rather than left to inference.
isPolyType (TParam _ _) = False
isPolyType _            = False

toHsType :: Type -> Text
toHsType TInt              = "Integer"  -- LT-INT (v0.11): mathematical-integer semantics
toHsType TFloat            = "Double"
toHsType TString           = "String"
toHsType TBool             = "Bool"
toHsType TUnit             = "()"
toHsType (TBytes _)        = "[Word8]"
-- BYTES-UNSIZED-1: strict ByteString (byte-io-proposal Part 4); the preamble
-- already imports Data.ByteString qualified as BS. The operations over it are
-- the LlmllBytes instance and the bytes_* bodies of the runtime preamble.
toHsType TBytesU           = "BS.ByteString"
toHsType (TList t)         = "[" <> toHsType t <> "]"
toHsType (TMap k v)        = "(Map.Map " <> hsArg AppArg k <> " " <> hsArg AppArg v <> ")"
toHsType (TResult t e)     = "(Either " <> hsArg AppArg e <> " " <> hsArg AppArg t <> ")"
toHsType (TPair a b)       = "(" <> toHsType a <> ", " <> toHsType b <> ")"  -- PR 1: pair tuple
toHsType (TPromise t)      = "(Async.Async " <> hsArg AppArg t <> ")"
toHsType (TFn [] ret)      = "(() -> " <> toHsType ret <> ")"  -- EVAL-STRICT-1: zero-parameter function
toHsType (TFn args ret)    =
  T.intercalate " -> " (map (hsArg ArrowArg) args ++ [toHsType ret])
toHsType (TDependent _ b _)  = toHsType b
toHsType TDelegationError  = "String"
toHsType (TVar n)          = T.toLower n
-- GENERICS-1: the prefix keeps a parameter clear of Haskell keywords and of
-- the 'a' an untyped parameter emits (below).
toHsType (TParam n _)      = "tp_" <> toHsIdent n
toHsType (TCustom "Command") = "IO ()"
toHsType (TCustom "_")     = "a"
toHsType (TCustom n)       = toHsIdent n
-- TSumType is only valid in STypeDef body position; if it appears inline
-- (e.g. as a constructor payload referencing an anonymous sum) emit the
-- constructor names joined as a type variable (should not arise in practice).
toHsType (TSumType ctors)  = T.intercalate "_or_" (map (toHsIdent . fst) ctors)

-- | Where a printed type is used: to the left of an arrow, or as an argument
-- of a type application ('Map.Map', 'Either', 'Async.Async', a constructor).
data HsArgPos = ArrowArg | AppArg deriving Eq

-- | FN-PARAM-PAREN-1: 'toHsType' for a type used as an argument, parenthesised
-- where Haskell needs it. A function type needs parentheses in both positions
-- (@(a -> b) -> c@, @Either e (a -> b)@); 'Command' prints two words, @IO ()@,
-- so it needs them in an application only. Every other type is one token or
-- already bracketed, and prints as 'toHsType' prints it, so a type that was
-- correct before prints the same bytes.
hsArg :: HsArgPos -> Type -> Text
hsArg pos (TDependent _ b _)                  = hsArg pos b
hsArg _   t@(TFn (_:_) _)                     = "(" <> toHsType t <> ")"
hsArg AppArg t@(TCustom "Command")            = "(" <> toHsType t <> ")"
hsArg _   t                                   = toHsType t

-- ---------------------------------------------------------------------------
-- Event Log helpers emitted into generated Main.hs (v0.3.1)
-- ---------------------------------------------------------------------------

-- | Preamble functions emitted into the generated Main.hs for event logging.
--   Provides: headerJsonL, eventJsonL (with escape), captureStdout.
emitEventLogPreamble :: [Text]
emitEventLogPreamble =
  [ "-- Event Log (v0.3.1 §10a)"
  , "headerJsonL :: String -> String"
  , "headerJsonL m = \"{\\\"type\\\":\\\"header\\\",\\\"version\\\":\\\"0.3.1\\\",\\\"module\\\":\\\"\" ++ m ++ \"\\\"}\""
  , ""
  , "eventJsonL :: Int -> String -> String -> String -> String -> String"
  , "eventJsonL sq ik iv rk rv ="
  , "  \"{\\\"type\\\":\\\"event\\\",\\\"seq\\\":\" ++ show sq"
  , "  ++ \",\\\"input\\\":{\\\"kind\\\":\\\"\" ++ ik ++ \"\\\",\\\"value\\\":\\\"\" ++ esc iv"
  , "  ++ \"\\\"},\\\"result\\\":{\\\"kind\\\":\\\"\" ++ rk ++ \"\\\",\\\"value\\\":\\\"\" ++ esc rv"
  , "  ++ \"\\\"},\\\"captures\\\":[]}\""
  , "  where esc = concatMap (\\c -> if c == '\"' then \"\\\\\\\"\" else if c == '\\n' then \"\\\\n\" else [c])"
  , ""
  , "captureStdout :: IO () -> IO String"
  , "captureStdout action = do"
  , "  oldStdout <- hDuplicate stdout"
  -- CAPTURE-PIPE-1. THE SINK IS A FILE, NOT A PIPE, and the reason is a
  -- deadlock that was measured before it was explained. Until this change the
  -- capture went through `createPipe`: the write end was copied onto stdout
  -- for the step and the read end was read back AFTER the step, on the same
  -- thread. A pipe holds 16 KiB on macOS and 64 KiB on Linux. A step that wrote
  -- more than that blocked in the write with nobody reading, and the program
  -- slept in `select` forever: no exit, no diagnostic, no event-log line.
  -- Measured on the doc-claims port with a subject that failed every fixture:
  -- 28 fixtures printed 15,893 bytes and passed, 29 hung, 31 would have
  -- printed 18,316 bytes. Linux CI passed the same run because 18 KiB is under
  -- 64 KiB, which is why it reached the tree unseen.
  --
  -- A forked reader over the pipe was REFUSED, not overlooked, and ITS
  -- PREMISE HAS SINCE CHANGED while the refusal stands on its own.
  --
  -- The argument was: the generated project ships no ghc-options, so this is
  -- the non-threaded RTS, and GHC.IO.FD.writeRawBufferPtr takes its blocking
  -- branch for a handle whose fdIsNonBlocking is False, which stdout's is. A
  -- blocking write on descriptor 1 stops every green thread, the reader
  -- included.
  --
  -- PROC-TIMEOUT-1 SHIPPED `-threaded` (emitPackageYaml below), so the first
  -- clause of that argument is now false: the RTS way is `rts_thr`. The
  -- refusal is KEPT because the reason to keep it is the second clause and not
  -- the first: a regular file has no buffer bound, so the step completes
  -- whatever it prints, and a capture that cannot deadlock at any size is
  -- better than one that survives because a runtime schedules around it.
  -- Re-deriving the forked reader from the threaded RTS would trade a
  -- structural property for a scheduling one. Recorded here rather than left
  -- for a reader to find the stale premise and conclude the file is wrong.
  --
  -- THE FILE LIVES UNDER getTemporaryDirectory AND NOT IN THE WORKING
  -- DIRECTORY. A step that lists its own directory must not see the capture;
  -- the ports list fixture directories and their work directories, and one
  -- unexpected entry is a verdict (FS-RMDIR-1). It is removed after the read,
  -- so a crash mid-step leaves at most one llmll-captureNNNN.txt in TMPDIR.
  , "  tmpDir <- getTemporaryDirectory"
  , "  (capPath, writeEnd) <- openTempFile tmpDir \"llmll-capture.txt\""
  -- CAPTURE-ENCODING-1 (v0.14.90), kept across CAPTURE-PIPE-1. The pipe ends
  -- came from System.Posix.IO.fdToHandle in BINARY mode, which is the ABSENCE
  -- of a codec rather than a codec that happens to be wrong: setLocaleEncoding
  -- cannot reach a binary handle, and hGetEncoding answered Nothing on both
  -- ends with the locale already moved. A binary handle writes a Char's LOW
  -- BYTE, so `→` (U+2192) went out as 0x92 and `✅` (U+2705) as 0x05. Ablation
  -- measured each pin doing work: writeEnd only gave a latin-1 re-decode
  -- (c3 a2 c2 86 c2 92); readEnd only rejected the truncated byte
  -- (hGetContents: invalid byte sequence).
  --
  -- openTempFile returns a TEXT handle carrying the locale's codec, which main
  -- has already moved to UTF-8, so the pins below are no longer the only codec
  -- source. They stay by name: the capture must not depend on the order in
  -- which main moves the locale, and scripts/build-smoke/capture_encoding.llmll
  -- asserts the bytes either way.
  --
  -- PLACEMENT IS PART OF THE FIX, the way it is for FD-CAPTURE-1's hClose below,
  -- and it is MEASURED rather than assumed. This line must come BEFORE the
  -- hDuplicateTo: the redirect copies this handle onto stdout, so pinning it
  -- afterwards leaves `action` writing through an unpinned stdout. Moving the
  -- line down by one reproduced, on the pipe,
  --   hGetContents: invalid argument (cannot decode byte sequence starting from 146)
  -- where 146 is 0x92 -- the truncated U+2192 arriving at a correctly pinned read.
  , "  hSetEncoding writeEnd utf8"
  , "  hDuplicateTo writeEnd stdout"
  , "  action"
  , "  hFlush stdout"
  , "  hDuplicateTo oldStdout stdout"
  -- BUG-1 follow-on (v0.14.3): hDuplicateTo does not reliably preserve the
  -- NoBuffering mode set at program start (`stdout` picks up writeEnd's
  -- default BlockBuffering across the redirect/restore round trip, verified
  -- empirically -- omitting this line reproduces a hang on interactive
  -- step-by-step stdin/stdout, e.g. under `llmll replay`, because the
  -- restored stdout's write below sits in an unflushed block buffer that
  -- the reader blocks on forever). Re-assert NoBuffering after every
  -- restore rather than relying on inherited Handle state.
  , "  hSetBuffering stdout NoBuffering"
  -- FD-CAPTURE-1 (v0.14.89). `hDuplicate stdout` above allocates a descriptor
  -- on EVERY step and this is what gives it back. Without it the duplicate is
  -- reclaimed only when GC finalizes the Handle, which is not a bound: a
  -- console program that steps faster than the collector accumulates them
  -- until fd numbers pass FD_SETSIZE, and the non-threaded RTS then dies with
  -- "file descriptor NNNN out of range for select (0--1024)". Measured before
  -- the fix at 139 open write handles to the program's own stdout, growing
  -- with the run; the refute-crux port died at fd 1103 partway through its
  -- corpus while a 1400-step probe that only wrote to stdout survived, which
  -- is why the regression test pins this SOURCE and not a step count.
  --
  -- Placement is part of the fix: it must follow the hDuplicateTo restore
  -- above, or stdout is restored from an already-closed descriptor.
  , "  hClose oldStdout"
  , "  hClose writeEnd"
  -- A fresh handle for the read, rather than a seek on writeEnd: the dup2
  -- above shared writeEnd's file offset with descriptor 1 for the length of
  -- the step, and a handle that was never redirected has no such history.
  , "  readEnd <- openFile capPath ReadMode"
  -- CAPTURE-ENCODING-1 (v0.14.90), the other half. Binary mode decodes each
  -- byte as a latin-1 Char, which is what turned the truncated 0x92 back into
  -- U+0092 so the real stdout re-encoded it as c2 92 -- a plausible-looking
  -- two-byte sequence rather than a visible fault. Pinning only the write end
  -- does not fix this and does not leave it alone either; see the ablation
  -- above.
  , "  hSetEncoding readEnd utf8"
  , "  output <- hGetContents readEnd"
  , "  length output `seq` pure ()   -- force lazy I/O (professor flag #1)"
  -- hGetContents closes the handle at EOF, which the force above reached;
  -- hClose on a semi-closed handle is a no-op, and saying it here keeps the
  -- per-step descriptor budget visible: every handle this function opens is
  -- closed in this function. The file goes with it.
  , "  hClose readEnd"
  , "  removeFile capPath"
  -- BUG-1 follow-on (v0.14.3): must be putStrLn, not putStr. Each step's
  -- captured output is echoed back to the real stdout with no delimiter
  -- between steps when `output` itself has no trailing newline (e.g.
  -- wasi.io.stdout does not append one) -- consecutive steps' output runs
  -- together on the wire ("helloworld" for inputs "hello","world"). `llmll
  -- replay`'s runReplay/replayOne (LLMLL.Replay) synchronizes step-by-step
  -- via hGetLine on this same stream, so with no newline it doesn't just
  -- look wrong -- it deadlocks: hGetLine blocks forever waiting for a line
  -- terminator that never arrives, since the child won't reach EOF until it
  -- gets more stdin, which the parent won't send until hGetLine returns.
  -- The event log's own recorded value is captured into `output` above,
  -- before this line, so this only affects the echoed real-stdout framing,
  -- not what gets logged/compared.
  , "  putStrLn output"
  , "  pure output"
  , ""
  -- EFFECT-RESP (RC-1): perform one command and return BOTH channels, the
  -- event log's stdout capture and the program's response. They are separate on
  -- purpose. Sourcing the response from `output` would make wasi.io.stdout and
  -- wasi.fs.read indistinguishable in the channel and would swallow the
  -- program's own console output into the response value.
  , "performStep :: IO () -> IO (String, Response)"
  , "performStep cmd = do"
  , "  llmll_reset_response"
  , "  output <- captureStdout cmd"
  , "  resp <- readIORef llmll_response_slot"
  , "  pure (output, resp)"
  ]

-- ---------------------------------------------------------------------------
-- src/Main.hs harness
-- ---------------------------------------------------------------------------

emitMainHs :: Text -> [Statement] -> Text
emitMainHs modName stmts =
  case [s | s@SDefMain{} <- stmts] of
    []     -> ""
    (dm:_) -> T.unlines $
      [ "{-# LANGUAGE BangPatterns #-}"  -- EVAL-STRICT-1: the harness forces each step
      , "{-# LANGUAGE ExtendedDefaultRules #-}"  -- AMBIG-TVAR-1: every emitted module
      , "module Main where"
      , "import Lib"
      -- No System.Environment import: neither harness calls getArgs. Since
      -- MODE-CLI-1 (v0.29.0) arguments reach a program only through the
      -- wasi.proc.args builtin, whose body lives in Lib (runtimePreamble).
      -- PROC-BOUNDARY-1: the harnesses' terminal paths. Imported
      -- unconditionally rather than per-mode because emitMainHs emits ONE
      -- import block for both harnesses (console and cli); the generated
      -- project sets no -Wall (emitPackageYaml below ships no ghc-options), so
      -- an import one harness body does not use costs a name in scope and
      -- nothing else.
      , "import System.Exit (exitWith, exitSuccess, ExitCode(..))"
      , "import System.IO (hSetBuffering, hFlush, hClose, hIsEOF, hPutStrLn, hGetContents, openFile, openTempFile, IOMode(..), BufferMode(..), stdin, stdout, stderr, hSetEncoding, utf8)"
      -- FS-ENCODING-1, second half. See the note on emitMainBody below: the fs
      -- bodies pin their OWN handles, but every other text handle in a generated
      -- program -- the three standard ones, the event log, and the capture file
      -- captureStdout opens -- still resolved the AMBIENT locale.
      , "import GHC.IO.Encoding (setLocaleEncoding)"
      , "import Data.IORef (newIORef, readIORef, modifyIORef')"
      , "import GHC.IO.Handle (hDuplicate, hDuplicateTo)"
      -- CAPTURE-PIPE-1: the capture sink is a temporary file. `directory` is
      -- already a dependency of every generated project (emitPackageYaml), so
      -- this import adds no package. System.Posix.IO, and with it `unix`, left
      -- with the pipe.
      , "import System.Directory (getTemporaryDirectory, removeFile)"
      -- EVAL-ORDER-1: the def-main expressions are emitted into this module, and
      -- 'emitExpr' may write pseq in them.
      , "import qualified GHC.Conc as LConc"
      , ""
      ] ++ emitEventLogPreamble ++ [""] ++ emitMainBody modName dm

-- | EFFECT-RESP: the console harness is a Mealy loop over the response channel.
--
--   r0        = perform initCmd        -- RNone when :init has no command (RC-3)
--   loop s r  = let (s', cmd) = step s line r
--               in if done? s' then on-done s'   -- cmd is NOT performed (RC-4)
--                             else loop s' (perform cmd)
--
-- Three things this shape gets right that the pseudocode leaves implicit.
--
-- The stdin channel and the response channel are SEPARATE parameters. The step
-- signature is (S, string, Response) -> (S, Command). Collapsing stdin into
-- RText would make console input indistinguishable from a wasi.fs.read payload
-- and would change every existing program's meaning, not just its arity.
--
-- done? moved from the top of the loop to AFTER the step call, and is applied
-- to s' rather than s. That is RC-4: done? is evaluated only on a state that has
-- received a response. The consequence is visible and is the design's, not an
-- accident: the terminating step's command is dropped, so a program whose final
-- effect matters must issue it from a non-terminating step and terminate on the
-- response. Programs with :on-done are unaffected there, since on-done still
-- runs and its command is still performed.
--
-- The terminating turn still CONSUMES a stdin line, so it is still logged, with
-- an empty output value. Skipping the entry would leave `llmll replay` driving
-- one fewer input than the recorded run consumed, which is a divergence the
-- harness manufactured rather than one the program produced.
-- PROC-BOUNDARY-1 §4: the two terminal paths, and their asymmetry is the whole
-- design content.
--
--   :done? DECLARED, and it holds   -> apply :status to the final state, exit
--                                      with it. No :status means exit 0.
--   :done? DECLARED, stdin exhausts -> exit a fixed 70. :status is NOT
--                                      consulted. This is the case the whole
--                                      guarantee exists for.
--   :done? NOT DECLARED             -> exit 0 on exhaustion.
--
-- THE DISCRIMINATOR IS DECLARATION, NOT FIRING, and Rev 3 corrects Rev 2 here.
-- Under the Rev 2 rule the exhaustion status was unconditional, which made every
-- run of a program with no :done? exit 70. That is a false alarm on a SUCCESSFUL
-- run: a program that declares no completion predicate has no notion of
-- completion, so reaching EOF is not starvation, it is the normal end of input.
-- Rev 2's rule could only ever fire on such a program, never distinguish
-- anything about it, and it broke three shipped programs to say nothing.
--
-- The guarantee survives intact WHERE "starved" IS MEANINGFUL: no program that
-- declares a completion predicate can exit 0 without reaching it. That is still
-- unconditional on the caller's state modelling, which is what §4.3 was
-- protecting; it is now also conditional on the caller having asked the question
-- at all, which is not a weakening because a program with no :done? has no
-- starvation to be protected from.
--
-- The mechanism: `loop` now returns `Maybe Integer` instead of `()`. Nothing is
-- exhaustion, `Just n` is a settled run carrying the status. Threading the
-- outcome back to `main` rather than calling exitWith from inside the branches
-- is what keeps `hClose logHandle` on both paths. It is not tidiness: the
-- header line written before the loop is the ONLY log write with no following
-- hFlush, so a program that reaches EOF before its first step would lose the
-- header entirely if the exit jumped over the close.
--
-- WHY EOF DOES NOT CONSULT :status, since the code cannot say it. A projection
-- from state alone cannot see the difference. A run that completed every stage
-- and a run whose input ran out sit in the SAME state; what separates them is
-- :done?, a predicate OUTSIDE the state. Applying :status at both paths would
-- make protection from the silent-success bug conditional on the caller having
-- modelled a terminal phase, and a flat state type would keep the bug. Fixing
-- 70 at the harness makes "no program exits 0 on a starved stdin" hold whatever
-- the state type is.
--
-- 70 is NOT reserved from the program: a :status may return 70 deliberately, so
-- a shell can distinguish neither-is-success from success but not exhaustion
-- from a chosen 70. Stated rather than left to inference; making 70
-- unavailable buys a distinction nothing needs at the cost of a hole in an
-- otherwise total 0..255 range.
--
-- NO SHIPPED PROGRAM CHANGES BEHAVIOUR. The three console programs in the tree
-- that declare no :done? (examples/replay-demo, examples/proof_required_test,
-- compiler/test/fixtures/pair_type_test) keep exiting 0, MEASURED, and the ones
-- that do declare it were already unable to exit 0 by exhaustion because they
-- did not terminate that way in any gate. :status is additive on top.
-- FS-ENCODING-1, SECOND HALF. The first half pinned UTF-8 on the two fs bodies'
-- own handles (wasi_fs_read / wasi_fs_write in runtimePreamble). That left the
-- generated program's OTHER text handles resolving the ambient locale, and the
-- gap is not theoretical: MEASURED under LC_ALL=C on Linux, fs_encoding.llmll
-- wrote "section § marker" to disk as correct UTF-8, read it back correctly, and
-- then DIED printing it -- `<stdout>: hPutChar: invalid argument (cannot encode
-- character '\167')`. Every later step (sha256, wasi.fs.copy, the multi-buffer
-- round trip) never ran, so ONE encode failure on stdout reported as four
-- independent gate failures and implicated wasi.fs.copy, which was innocent.
-- CI run 31035476326; the same binary passes every assertion under C.UTF-8.
--
-- setLocaleEncoding is the mechanism rather than a per-site hSetEncoding sweep,
-- because per-site pinning does not actually hold here. GHC's dupHandle_ builds
-- the new Handle's codec from getLocaleEncoding, so hDuplicate/hDuplicateTo --
-- which captureStdout calls three times per step -- RESET the encoding to the
-- locale's no matter what the source handle carried. Moving the locale itself is
-- what makes those duplicates UTF-8; it also covers the event-log handle, which
-- openFile creates in TEXT mode. It is the same reason the existing NoBuffering
-- line in captureStdout has to be re-asserted after a restore rather than
-- inherited.
--
-- THIS NOTE USED TO CLAIM IT COVERED "the createPipe/fdToHandle pair without
-- naming them" TOO, AND THAT WAS FALSE. CAPTURE-ENCODING-1 (v0.14.90):
-- System.Posix.IO.fdToHandle returned a handle in BINARY mode, and a binary
-- handle has no codec for the locale to inform -- hGetEncoding answered Nothing
-- there even with the locale already moved to UTF-8. Those two pipe ends were
-- the one place in a generated program that setLocaleEncoding genuinely could
-- not reach. CAPTURE-PIPE-1 replaced the pipe with a temporary file whose two
-- handles come from openTempFile and openFile, both TEXT mode, so the sentence
-- now holds for every handle here; captureStdout still pins its two by name,
-- for the reason given there.
--
-- The three standard handles still need explicit pins: the RTS creates them
-- before main runs, so setLocaleEncoding cannot reach them retroactively.
--
-- This does NOT weaken the fs bodies' own hSetEncoding calls, which stay: they
-- state the fs contract locally and independently of which harness runs them.
emitMainBody :: Text -> Statement -> [Text]
emitMainBody modName SDefMain{defMainMode = ModeConsole, defMainStep = step, defMainInit = mInit, defMainDone = mDone, defMainOnDone = mOnDone, defMainStatus = mStatus} =
  [ "main :: IO ()"
  , "main = do"
  , "  setLocaleEncoding utf8"
  , "  hSetEncoding stdin utf8"
  , "  hSetEncoding stdout utf8"
  , "  hSetEncoding stderr utf8"
  , "  hSetBuffering stdin LineBuffering"
  , "  hSetBuffering stdout NoBuffering"
  , "  logHandle <- openFile \"" <> modName <> ".event-log.jsonl\" WriteMode"
  , "  hPutStrLn logHandle (headerJsonL \"" <> modName <> "\")"
  , "  seqRef <- newIORef (0 :: Int)"
  ] ++ harnessInitBlock mInit ++
  [ "  outcome <- loop state0 r0 logHandle seqRef"
  , "  hClose logHandle"
  , "  llmll_terminate outcome"
  , "  where"
  -- ExitFailure 0 is an error in GHC ("ExitFailure 0 makes no sense"), so the
  -- zero case must branch to exitSuccess rather than be folded in.
  , "    llmll_terminate :: Maybe Integer -> IO ()"
  , exhaustionClause
  , "    llmll_terminate (Just 0) = exitSuccess"
  , "    llmll_terminate (Just n) = maybe exitSuccess (exitWith . ExitFailure) (llmll_exitStatus n)"
  , "    loop s r logHandle seqRef = do"
  , "      eof <- hIsEOF stdin"
  , "      if eof then return Nothing else do"
  , "        line <- getLine"
  , "        seqN <- readIORef seqRef"
  , "        let !(s', cmd) = " <> stepCall step <> " s line r"  -- EVAL-STRICT-1
  ] ++ doneLines ++ settleDef
  where
    stepCall (EVar n) = toHsIdent n
    stepCall e        = "(\\ s l r -> " <> emitExpr e <> " s l r)"
    -- The exhaustion status, gated on whether :done? is DECLARED. mDone is the
    -- discriminator and it is the only one available: whether :done? FIRED is a
    -- run-time fact, and `Nothing` reaching this clause already says it did not.
    --
    -- With no :done? the (Just _) clauses below are unreachable -- settleDef is
    -- empty, so nothing in the emitted loop constructs a Just. They are kept
    -- rather than dropped so llmll_terminate stays total under its signature; a
    -- one-clause definition would be a partial function whose fall-through is a
    -- pattern-match failure rather than an exit.
    exhaustionClause = case mDone of
      Just _  -> "    llmll_terminate Nothing  = exitWith (ExitFailure 70)"
      Nothing -> "    llmll_terminate Nothing  = exitSuccess"
    -- The non-terminating branch: perform, capture, log, recurse on the
    -- response. performStep clears the slot before performing and reads it
    -- after, so the delivered response is this command's and not a stale one.
    continueLines ind =
      [ ind <> "(output, resp) <- performStep cmd"
      , ind <> "hPutStrLn logHandle (eventJsonL seqN \"stdin\" line \"stdout\" output)"
      , ind <> "hFlush logHandle"
      , ind <> "modifyIORef' seqRef (+1)"
      , ind <> "loop s' resp logHandle seqRef"
      ]
    doneLines = case mDone of
      Nothing -> continueLines "        "
      Just e  ->
          ("        if " <> emitExpr e <> " s' then settle s' seqN line logHandle else do")
        : continueLines "          "
    -- RC-4's settle step. `cmd` is deliberately absent from this branch: it is
    -- constructed and not performed. It stays a plain (not _-prefixed) binding
    -- because the else branch below uses it, so there is no unused-binding
    -- warning to suppress.
    --
    -- The result kind is "none", NOT "stdout". This turn performs no command,
    -- so the program writes no line, and a "stdout" entry carrying "" claimed
    -- an output that was never produced. Measured at v0.14.82, that claim made
    -- the entry unmatchable for essentially every program: `llmll replay`
    -- wrote the input, called hGetLine, hit EOF because the process had
    -- exited, and reported a divergence on the one entry that exists to keep
    -- replay ALIGNED. It could match only by accident -- a program whose
    -- :on-done printed exactly a bare newline replayed 2/2, comparing "" from
    -- the log against "" read off the wire, two facts that are unrelated and
    -- happened to be equal. "none" says what is true (no command ran), keeps
    -- the entry so the input count still matches the recorded run, and lets
    -- Replay.replayOne skip the read instead of guessing.
    --
    -- THE LIMIT THIS LEAVES, stated because a passing count will not state it
    -- (A2): :on-done's command runs HERE, outside performStep, so its output
    -- reaches the real stdout and is recorded nowhere. The settle entry can
    -- match while carrying no information about it. A green `llmll replay` is
    -- therefore not evidence that :on-done ran, or ran correctly. Bringing it
    -- inside the oracle needs its output newline-framed like every other
    -- turn's, which would change the stdout bytes of every shipped program
    -- that declares :done?; that trade belongs to REPLAY-INJECT
    -- (docs/compiler-team-roadmap.md), not here.
    settleDef = case mDone of
      Nothing -> []
      Just _  ->
        [ "    settle " <> harnessSettleParam mOnDone mStatus <> " seqN line logHandle = do"
        , "      hPutStrLn logHandle (eventJsonL seqN \"stdin\" line \"none\" \"\")"
        , "      hFlush logHandle"
        ] ++ harnessOnDoneLine mOnDone ++
        -- PROC-BOUNDARY-1: the settled run's status leaves through the return
        -- value, so `main` still closes the log before exiting. :on-done keeps
        -- running FIRST and its command is still performed here, outside
        -- performStep, exactly as before -- the status application is appended
        -- after it and observes only the state, so it cannot reorder anything.
        [ "      return (Just (" <> harnessStatusExpr mStatus <> "))" ]

-- | MODE-CLI-1: the cli harness is the console harness without stdin.
--
-- Three parts of the console clause are absent: the stdin read, the event log
-- and the EOF exit. :init's command is performed and its Response goes to the
-- first :step, which takes (State, Response). The loop calls :step on the state
-- and the last response, tests :done?, and either settles (RC-4: the command
-- that same step returned is discarded, :on-done runs, the process exits with
-- :status) or performs the command and repeats.
--
-- llmll_perform, not performStep: there is no event log, so the step's output
-- is not captured and goes straight to the real stdout. emitEventLogPreamble is
-- in every Main.hs, so llmll_perform and Response are in scope here.
--
-- The encoding pins are the console clause's, for the FS-ENCODING-1 reason:
-- the RTS creates the standard handles before main runs. stdin gets no pin
-- because nothing reads it. NoBuffering matches the console harness; without a
-- stdin loop nothing else would flush stdout between steps.
--
-- :done? is REQUIRED in cli ('TypeCheck' reports def-main-done-required), so
-- the loop has one exit and llmll_terminate takes Integer, not Maybe Integer.
-- The emitter keeps no opinion, as the console clause's initBlock note says:
-- with no :done? it emits a predicate that never holds, so the generated code
-- stays well-formed for test helpers that skip the type check.
emitMainBody _ SDefMain{defMainMode = ModeCli, defMainStep = step, defMainInit = mInit, defMainDone = mDone, defMainOnDone = mOnDone, defMainStatus = mStatus} =
  [ "main :: IO ()"
  , "main = do"
  , "  setLocaleEncoding utf8"
  , "  hSetEncoding stdout utf8"
  , "  hSetEncoding stderr utf8"
  , "  hSetBuffering stdout NoBuffering"
  -- BYTES-READ-1 / BYTES-WRITE-1: before :init, so :init's command already
  -- sees cli mode. The console clause does not set it.
  , "  llmll_set_cli_mode"
  ] ++ harnessInitBlock mInit ++
  [ "  outcome <- loop state0 r0"
  , "  llmll_terminate outcome"
  , "  where"
  -- ExitFailure 0 is an error in GHC, so 0 branches to exitSuccess.
  , "    llmll_terminate :: Integer -> IO ()"
  , "    llmll_terminate 0 = exitSuccess"
  , "    llmll_terminate n = maybe exitSuccess (exitWith . ExitFailure) (llmll_exitStatus n)"
  , "    loop s r = do"
  , "      let !(s', cmd) = " <> stepCall step <> " s r"  -- EVAL-STRICT-1
  , "      if " <> doneCall <> " s' then settle s' else do"
  , "        r' <- llmll_perform cmd"
  , "        loop s' r'"
  , "    settle " <> harnessSettleParam mOnDone mStatus <> " = do"
  ] ++ harnessOnDoneLine mOnDone ++
  [ "      return (" <> harnessStatusExpr mStatus <> ")" ]
  where
    stepCall (EVar n) = toHsIdent n
    stepCall e        = "(\\ s r -> " <> emitExpr e <> " s r)"
    doneCall = maybe "(\\_ -> False)" emitExpr mDone

emitMainBody _ _ = ["main :: IO ()", "main = return ()"]

-- ---------------------------------------------------------------------------
-- Harness helpers shared by the console and cli clauses of emitMainBody
-- ---------------------------------------------------------------------------
--
-- MODE-CLI-1: these four were local to the console clause. They moved here,
-- unchanged in output, so the cli clause emits the same :init, :on-done and
-- :status code. The hspec case T-C1 pins the console bytes across the move.

-- RC-3: :init's command supplies the FIRST response, so there is no special
-- initial case. It is performed through llmll_perform (not captureStdout),
-- which keeps init's own output going straight to the real stdout as it did
-- before, and it is not logged, as it was not before.
--
-- CONSOLE-INIT-1: the Nothing arm's () is now the DECLARED state, not a
-- default. 'TypeCheck.checkInitRequired' rejects a def-main that omits :init
-- unless the step declares a unit state, so this arm is reached only for a
-- program whose state type IS unit. Before that check the arm emitted () for
-- any declared type, and a step that merely threaded its state built and ran
-- on the wrong one, because generated definitions carry no type signatures.
--
-- This stays an emitter with no opinion, deliberately. All three codegen
-- entry points in app/Main.hs (doBuild, doBuildFromJson, doRun) run
-- typeCheckStrict and exitFailure before reaching generateHaskell, so the
-- check is fail-closed ahead of this line on both the S-expression and the
-- JSON-AST paths. A rejection here would duplicate that and would break the
-- test helpers that call generateHaskell with no type check in front.
harnessInitBlock :: Maybe Expr -> [Text]
harnessInitBlock mInit = case mInit of
  Nothing -> [ "  let state0 = ()"
             , "  let r0 = RNone" ]
  Just e  -> [ "  let !(state0, initCmd) = " <> emitExpr e  -- EVAL-STRICT-1
             , "  r0 <- llmll_perform initCmd" ]

harnessOnDoneLine :: Maybe Expr -> [Text]
harnessOnDoneLine mOnDone = maybe [] (\od -> ["      " <> emitExpr od <> " s'"]) mOnDone

-- Absent :status is exit 0, which is what every program shipped before this
-- field did on the :done? path. The annotation pins the literal's type
-- rather than leaving it to the use site, so the generated code does not
-- depend on where GHC generalizes the where-block's binding group.
harnessStatusExpr :: Maybe Expr -> Text
harnessStatusExpr mStatus = maybe "0 :: Integer" (\st -> emitExpr st <> " s'") mStatus

-- Underscore-prefixed when NEITHER :on-done nor :status is present, so
-- -Wunused-matches stays quiet on generated code. :status reads the final
-- state too, so it binds the parameter for the same reason :on-done does.
harnessSettleParam :: Maybe Expr -> Maybe Expr -> Text
harnessSettleParam mOnDone mStatus
  | isJust mOnDone || isJust mStatus = "s'"
  | otherwise                        = "_s'"

-- ---------------------------------------------------------------------------
-- package.yaml
-- ---------------------------------------------------------------------------

-- | Emit a stack.yaml that pins the LTS resolver for the generated package.
emitStackYaml :: Text
emitStackYaml = T.unlines
  [ "resolver: lts-22.43   # GHC 9.6.6 — pin before production deploy"
  , "packages:"
  , "  - ."
  ]

-- | Sanitize a filename-derived module name into a valid Cabal/hpack package
-- (and dependency, and executable-component) name. Cabal package names may
-- only contain letters, digits, and hyphens -- hpack's 'dependencies:' field
-- parses each entry as a package name and rejects underscores outright
-- (\"invalid dependency\"), even though the top-level 'name:' field is more
-- lenient about what it accepts. BUG-2 (v0.14.3): any def-main program whose
-- filename contained an underscore (e.g. event_log_test.llmll) failed to
-- build because 'modName' was emitted verbatim as its own self-dependency.
-- The standard Cabal convention is underscore -> hyphen, applied uniformly
-- to 'name:', the 'executables:' stanza key, and the self-dependency entry
-- so all three stay mutually consistent (hpack auto-links the internal
-- library to an executable whose dependency name matches the package name).
sanitizePkgName :: Text -> Text
sanitizePkgName = T.map (\c -> if c == '_' then '-' else c)

-- | EXAMPLE-BUILD-1: the generated PACKAGE's name. It was the sanitized file
-- stem, so a program named after a package in the dependency closure (`base`,
-- `text`, and 30 more measured on v0.27.2) made Stack read the local package as
-- a replacement for that library and refuse the build plan (S-4804). The prefix
-- makes every stem safe. The EXECUTABLE keeps 'sanitizePkgName', because the
-- tools, CI and `llmll run` find a built binary by that name.
packageNameFor :: Text -> Text
packageNameFor modName = "llmll-" <> sanitizePkgName modName

-- | The @.cabal@ files in an output directory that belong to no package this
-- build writes. hpack names the file after the package, so building program B
-- into a directory that program A used leaves @a.cabal@ beside @b.cabal@, and
-- Stack then refuses with "Multiple Cabal files found" (S-368). Measured on
-- the EVAL-STRICT-1 branch: the doc-claims port builds every @run fixture into
-- one directory, so the second such fixture failed. The caller removes these.
staleCabalFiles :: Text -> [FilePath] -> [FilePath]
staleCabalFiles modName entries =
  [ e | e <- entries
      , ".cabal" `T.isSuffixOf` T.pack e
      , T.pack e /= packageNameFor modName <> ".cabal" ]

-- | The executables in an install root's @bin/@ that another program built.
-- The executable is named after the file stem ('emitPackageYaml'), so the
-- previous program's binary survives a rebuild beside the new one, and a
-- caller that needs exactly one binary there (the doc-claims port's @run
-- fixtures) then fails with no-single-binary. The caller removes these.
staleExecutables :: Text -> [FilePath] -> [FilePath]
staleExecutables modName entries =
  [ e | e <- entries, T.pack e /= sanitizePkgName modName ]

emitPackageYaml :: Text -> Bool -> Bool -> Bool -> [Text] -> Text
emitPackageYaml modName hasMain httpGet posixFs hackagePkgs =
  let pkgName = packageNameFor modName
      exeName = sanitizePkgName modName
  in T.unlines $
  [ "name: " <> pkgName
  , "version: 0.1.0"
  , "dependencies:"
  , "  - base >= 4.14"
  , "  - containers"
  , "  - QuickCheck"
  , "  - async"
  , "  - regex-tdfa"
  -- WASI-RT: wasi_fs_delete's doesFileExist/removeFile guard. `directory` is a
  -- GHC boot package and is already a compiler dependency
  -- (compiler/package.yaml), so the LTS snapshot build is already cached in CI
  -- and this entry costs no resolver movement.
  , "  - directory"
  -- CAP-PROC: wasi_proc_run needs `process`, wasi_fs_sha256 needs
  -- `cryptohash-sha256` and `bytestring`. All three are already compiler
  -- dependencies (compiler/package.yaml), so the LTS snapshot is cached in CI
  -- and these cost no resolver movement — the same argument as `directory`
  -- above. Measured against lts-22.43, the generated-project closure moves
  -- from 31 to 33 packages. http-client + http-client-tls (HTTP-GET-1) are NOT
  -- in this unconditional list: they move the closure to 75, so they are
  -- emitted further down only for a program that calls wasi.http.get.
  , "  - process"
  , "  - cryptohash-sha256"
  , "  - bytestring"
  -- FS-STAT-1: wasi_fs_stat differences getCurrentTime against
  -- getModificationTime, and both UTCTime and diffUTCTime come from `time`.
  -- `time` is a GHC boot package and is already a compiler dependency
  -- (compiler/package.yaml, `time >= 1.12`), so the LTS snapshot is already
  -- cached in CI and this entry costs no resolver movement — the same argument
  -- `directory` carries above. Measured closure: 33 packages to 34.
  --
  -- The `unix` alternative (getFileStatus) is REFUSED: it would make both
  -- operations POSIX-only, which is what base classification exists to avoid.
  , "  - time"
  ] ++
  -- HTTP-GET-1. Four entries, emitted ONLY when the program calls wasi.http.get
  -- (usesHttpGet), because they are the one dependency group that is NOT a
  -- compiler dependency and NOT in the CI snapshot cache by default. Measured
  -- 2026-09-07 on lts-22.43: http-client + http-client-tls move a generated
  -- project's closure from 33 to 75 packages (41 new: crypton, tls, four
  -- crypton-x509-*, three asn1-*, network, socks, pem, hourglass, cereal, ...),
  -- a 40-second cold build on Apple silicon. Every program that does not fetch
  -- keeps the 33-package list above, byte for byte (Spec.hs HG-14). The names
  -- are pinned against compiler/generated-deps.txt, which the CI Stack cache
  -- key hashes, so the cache learns this group (Spec.hs HG-16).
  (if httpGet then map ("  - " <>) httpGetDeps else []) ++
  -- LIST-KIND-1 / FS-SIZE-1 (one predicate, usesPosixFs). `unix` is already in every generated project's closure
  -- (directory and process depend on it on POSIX; measured 33 packages either
  -- way on lts-22.43), so this entry moves no resolver. It is conditional for
  -- portability, not for build cost: FS-STAT-1 refused `unix` so a program
  -- that does not ask for a lstat-level kind does not become POSIX-only.
  (if posixFs then map ("  - " <>) posixFsDeps else []) ++
  -- No `unix`. src/Main.hs imported System.Posix.IO for the event-log capture
  -- harness until CAPTURE-PIPE-1 moved the capture from a pipe to a temporary
  -- file; getTemporaryDirectory and removeFile come from `directory`, listed
  -- above. hasMain is still in scope for the executable stanza below.
  map (\p -> "  - " <> p) (hackagePkgNames hackagePkgs) ++
  [ ""
  , "library:"
  , "  source-dirs: src"
  , "  exposed-modules: [Lib]"
  ] ++
  (if hasMain
    then [ ""
         , "executables:"
         , "  " <> exeName <> ":"
         , "    main: Main.hs"
         , "    source-dirs: src"
         -- PROC-TIMEOUT-1. `-threaded` is what makes wasi.proc.run's timeout
         -- FIRE. Without it the RTS way is `rts_v`, System.Timeout.timeout
         -- cannot interrupt the FFI call `waitForProcess` blocks in, and a
         -- one-second budget against a thirty-second child exits 0 reporting
         -- thirty seconds: the budget is silently inert rather than late.
         --
         -- MEASURED 2026-09-12 at the smallest unit, one `wasi.proc.run` of
         -- `/bin/sleep 30` with a budget of 1. Before: `rts_v`, 30s. After:
         -- `rts_thr`, 1s.
         --
         -- THE ROADMAP ROW SAID THIS OPTION DOES NOT WORK AND THE ROW WAS
         -- WRONG, which is why this comment gives the measurement rather than
         -- the conclusion. The earlier attempt hand-edited an ALREADY-BUILT
         -- project, and stack does not relink an executable when only
         -- package.yaml and the .cabal file change; `rm -rf .stack-work/dist`
         -- then produced `rts_thr` from the same one-line edit. A generated
         -- project is built fresh by `llmll build`, so it never meets that
         -- stale-dist case, and the option reaches the link on the first
         -- build. A stale artifact reading as "the fix did not work" is the
         -- failure mode this paragraph exists to stop repeating.
         , "    ghc-options:"
         , "      - -threaded"
         , "    dependencies:"
         , "      - " <> pkgName
         ]
    else [])

-- Map haskell.<pkg> import path to the Hackage package name
hackagePkgNames :: [Text] -> [Text]
hackagePkgNames = nub . map toPkg
  where
    toPkg "aeson"    = "aeson"
    toPkg "text"     = "text"
    toPkg p          = T.intercalate "-" (T.splitOn "." p)

-- ---------------------------------------------------------------------------
-- FFI stubs for c.* imports
-- ---------------------------------------------------------------------------

emitFfiModHs :: [Text] -> Text
emitFfiModHs libs = T.unlines $
  [ "-- Auto-generated by llmll build. DO NOT EDIT."
  , "{-# LANGUAGE ExtendedDefaultRules #-}"  -- AMBIG-TVAR-1: every emitted module
  , "module FFI (" <> T.intercalate ", " (map (\l -> "module FFI." <> toHsModName l) libs) <> ") where"
  ] ++ map (\l -> "import FFI." <> toHsModName l) libs

emitFfiStub :: Text -> [Import] -> Text
emitFfiStub lib imports = T.unlines $
  [ "-- FFI stub for '" <> lib <> "'. Generated ONCE."
  , "-- Implement these using the C library API."
  , "{-# LANGUAGE ForeignFunctionInterface #-}"
  -- AMBIG-TVAR-1: every emitted module. A stub written by an earlier build is
  -- developer-owned and is not rewritten (app/Main.hs); its foreign imports
  -- are fully typed, so no defaulting can apply to it either way.
  , "{-# LANGUAGE ExtendedDefaultRules #-}"
  , "module FFI." <> toHsModName lib <> " where"
  , "import Foreign.C"
  , ""
  ] ++ concatMap (stubsForLib lib) imports

stubsForLib :: Text -> Import -> [Text]
stubsForLib lib imp
  | classifyImport imp == CLibImport lib =
      maybe [] (map emitFfiDecl) (importInterface imp)
  | otherwise = []

emitFfiDecl :: (Name, Type) -> Text
emitFfiDecl (fname, ftype) =
  let hsName = toHsIdent fname
  in "foreign import ccall \"" <> fname <> "\" " <> hsName
     <> " :: " <> emitFnType ftype

-- ---------------------------------------------------------------------------
-- Identifier helpers
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- RESERVED-NAME-1: user names that collide with generated Haskell
-- ---------------------------------------------------------------------------
--
-- Every module's statements are concatenated into ONE Lib.hs, which imports
-- Prelude and a fixed set of names unqualified and defines the §13 preamble at
-- top level; Main.hs imports Lib and defines the harness. A user name whose
-- Haskell form ('toHsIdent') is one of those names passed `llmll check` and then
-- failed GHC (measured 2026-10-13: 279 of 533 checked (name, position) cases,
-- with diagnostics that point at generated code the author never wrote).
--
-- The fix is name mangling at codegen, not a reserved list in the language:
-- Haskell's names are not LLMLL's. A user-bound name that collides is emitted
-- as @<hsname>_u<k>@; every other name is emitted exactly as before, so a
-- program that uses none of these names produces byte-identical Haskell.
--
-- Renaming must be UNOBSERVABLE. The one place a Haskell identifier reaches a
-- program's output is a derived 'Show' instance, so a sum type with a renamed
-- constructor gets a hand-written one that prints the source name
-- ('emitShowInstance').
--
-- The rename is applied to the AST once, at the top of 'generateHaskell'
-- ('renameStatements'), so every emission site sees the final name and
-- 'toHsIdent' leaves it fixed: @_u<k>@ carries no @-@, @?@ or @.@.
--
-- UPPER-BINDER-1: LLMLL admits an uppercase identifier as a value binder
-- (LLMLL.md §2.1; kebab-case is a convention only, §2.5), but GHC reads an
-- identifier that starts with an uppercase letter as a constructor, so
-- @(let [[L ..]] ..)@ failed GHC with "Not in scope: data constructor 'L'".
-- An uppercase VALUE binder (a let, parameter, lambda, match, do or check
-- binder, or a function name) is therefore renamed to @v_<hsname>@. Type,
-- constructor and interface names keep their uppercase form.
--
-- ADV10B-FIRST-PARAM (aoc-sound1 step 11): 'emitApp' and 'emitExpr' lower an
-- application by the LLMLL spelling of its head. A binder may take a
-- builtin's spelling, and a call through it is a call of the binder. Most of
-- those spellings are renamed already, because their Haskell form is a
-- preamble or Prelude name; 'spellingLoweredNames' holds the rest. Such a
-- binder is renamed as a colliding one is, so no spelling equation reads it.

-- | The names codegen lowers by spelling whose own Haskell form is not
-- reserved, so a binder of that name needs a rename of its own. Spec.hs
-- (ADV10B-FIRST-PARAM) checks that every spelling-lowered name is renamed.
spellingLoweredNames :: Set.Set Name
spellingLoweredNames =
  spellingsOf spellingLoweredBuiltins
    `Set.union` Set.fromList ["runtime-error"]  -- spelling-ok: retired, leaves in A6

-- | R: every Haskell name a user-bound name must not take. Values, types,
-- classes and constructors alike, because LLMLL has one namespace for them all
-- and the rename map is keyed by the LLMLL name. Pinned in Spec.hs
-- (RESERVED-NAME-1) against the names the emitted Lib.hs and Main.hs define
-- and import unqualified.
reservedHsNames :: Set.Set Text
reservedHsNames = Set.fromList $
     hsKeywords
  ++ hsPreludeNames
  ++ hsImportedNames
  ++ hsPreambleNames
  ++ hsHarnessNames
  ++ hsTemporaryNames

-- | Haskell 2010 reserved identifiers. forall, mdo, proc and rec are not
-- listed: measured, each builds as an LLMLL name.
hsKeywords :: [Text]
hsKeywords =
  [ "case", "class", "data", "default", "deriving", "do", "else", "foreign"
  , "if", "import", "in", "infix", "infixl", "infixr", "instance", "let"
  , "module", "newtype", "of", "then", "type", "where" ]

-- | Prelude's export list (GHC 9.6.6, lts-22.43), minus the operators (no
-- LLMLL name is symbolic) and minus Word, which 'preludeHiding' hides.
hsPreludeNames :: [Text]
hsPreludeNames =
  -- values and class methods
  [ "abs", "acos", "acosh", "all", "and", "any", "appendFile", "asTypeOf"
  , "asin", "asinh", "atan", "atan2", "atanh", "break", "ceiling", "compare"
  , "concat", "concatMap", "const", "cos", "cosh", "curry", "cycle"
  , "decodeFloat", "div", "divMod", "drop", "dropWhile", "either", "elem"
  , "encodeFloat", "enumFrom", "enumFromThen", "enumFromThenTo", "enumFromTo"
  , "error", "errorWithoutStackTrace", "even", "exp", "exponent", "fail"
  , "filter", "flip", "floatDigits", "floatRadix", "floatRange", "floor"
  , "fmap", "foldMap", "foldl", "foldl1", "foldr", "foldr1", "fromEnum"
  , "fromInteger", "fromIntegral", "fromRational", "fst", "gcd", "getChar"
  , "getContents", "getLine", "head", "id", "init", "interact", "ioError"
  , "isDenormalized", "isIEEE", "isInfinite", "isNaN", "isNegativeZero"
  , "iterate", "last", "lcm", "length", "lex", "liftA2", "lines", "log"
  , "logBase", "lookup", "map", "mapM", "mapM_", "mappend", "max", "maxBound"
  , "maximum", "maybe", "mconcat", "mempty", "min", "minBound", "minimum"
  , "mod", "negate", "not", "notElem", "null", "odd", "or", "otherwise", "pi"
  , "pred", "print", "product", "properFraction", "pure", "putChar", "putStr"
  , "putStrLn", "quot", "quotRem", "read", "readFile", "readIO", "readList"
  , "readLn", "readParen", "reads", "readsPrec", "realToFrac", "recip", "rem"
  , "repeat", "replicate", "return", "reverse", "round", "scaleFloat"
  , "scanl", "scanl1", "scanr", "scanr1", "seq", "sequence", "sequenceA"
  , "sequence_", "show", "showChar", "showList", "showParen", "showString"
  , "shows", "showsPrec", "significand", "signum", "sin", "sinh", "snd"
  , "span", "splitAt", "sqrt", "subtract", "succ", "sum", "tail", "take"
  , "takeWhile", "tan", "tanh", "toEnum", "toInteger", "toRational"
  , "traverse", "truncate", "uncurry", "undefined", "unlines", "until"
  , "unwords", "unzip", "unzip3", "userError", "words", "writeFile", "zip"
  , "zip3", "zipWith", "zipWith3"
  -- types, classes and constructors
  , "Applicative", "Bool", "Bounded", "Char", "Double", "EQ", "Either", "Enum"
  , "Eq", "False", "FilePath", "Float", "Floating", "Foldable", "Fractional"
  , "Functor", "GT", "IO", "IOError", "Int", "Integer", "Integral", "Just"
  , "LT", "Left", "Maybe", "Monad", "MonadFail", "Monoid", "Nothing", "Num"
  , "Ord", "Ordering", "Rational", "Read", "ReadS", "Real", "RealFloat"
  , "RealFrac", "Right", "Semigroup", "Show", "ShowS", "String"
  , "Traversable", "True" ]

-- | Every name an unqualified import list in Lib.hs (including the
-- HTTP-GET-1 imports) or Main.hs brings into scope, with each @T(..)@
-- expanded to the type and its constructors. Operators are omitted.
hsImportedNames :: [Text]
hsImportedNames =
  [ "isPrefixOf", "intercalate", "nub", "sort", "foldl'", "ord", "chr"
  , "hPutStr", "hPutStrLn", "stderr", "openFile", "hClose", "hSetEncoding"
  , "utf8", "hGetContents", "quickCheck", "property", "try", "evaluate"
  , "onException", "SomeException", "IOException", "bracket", "IORef"
  , "newIORef", "readIORef", "writeIORef", "doesFileExist"
  , "doesDirectoryExist", "removeFile", "removeDirectory", "listDirectory"
  , "createDirectoryIfMissing", "copyFile", "getModificationTime"
  , "pathIsSymbolicLink", "isDoesNotExistError", "catchIOError", "UTCTime"
  , "getCurrentTime", "diffUTCTime", "when", "xor", "Word8"
  , "unsafePerformIO", "getArgs", "lookupEnv", "getEnvironment", "timeout"
  , "getMonotonicTimeNSec", "showHex"
  , "IOMode", "ReadMode", "WriteMode", "AppendMode", "ReadWriteMode"
  , "ExitCode", "ExitSuccess", "ExitFailure"
  -- HTTP-GET-1 (conditional imports; reserved unconditionally so a name's
  -- emitted form does not depend on whether the program fetches)
  , "newManager", "parseRequest", "withResponse", "responseStatus"
  , "responseBody", "brRead", "method", "redirectCount", "responseTimeout"
  , "responseTimeoutMicro", "HttpException", "tlsManagerSettings"
  , "statusCode", "methodGet", "takeDirectory", "openBinaryTempFile"
  , "renameFile"
  -- Main.hs
  , "exitWith", "exitSuccess", "hSetBuffering", "hFlush", "hIsEOF"
  , "openTempFile", "BufferMode", "NoBuffering", "LineBuffering"
  , "BlockBuffering", "stdin", "stdout", "setLocaleEncoding"
  , "modifyIORef'", "hDuplicate", "hDuplicateTo", "getTemporaryDirectory" ]

-- | Every top-level name the Lib.hs preamble defines ('runtimePreamble',
-- its 'jsonPreamble', 'httpGetPreamble' and 'posixFsPreamble'), including the Response and Json
-- types and constructors. The llmll_-prefixed ones are covered by the prefix
-- rule in 'isReservedHsName' and are not repeated here.
hsPreambleNames :: [Text]
hsPreambleNames =
  [ "Response", "RNone", "RText", "RCode", "RErr", "RList", "RBytes"
  , "Json", "JNull", "JBool", "JNum", "JStr", "JArr", "JObj"
  , "ProcSpec"
  , "bit_and", "bit_or", "bit_shl", "bit_shr", "bit_xor"
  , "bytes_get", "bytes_length", "bytes_set", "bytes_zero", "err", "hmac_sha1"
  -- BYTES-UNSIZED-1
  , "LlmllBytes", "bytes_make", "bytes_slice", "bytes_tabulate", "bytes_concat", "bytes_concat_many"
  , "bytes_from_list", "bytes_to_list", "bytes_widen", "bytes_from_string", "bytes_to_string"
  , "int_to_string", "is_ok", "jsonHexVal", "jsonIsDigit", "jsonIsHex"
  , "jsonIsIntLexeme", "jsonLit", "jsonMaxDepth", "jsonNumOk", "jsonPArr"
  , "jsonPNumber", "jsonPObj", "jsonPString", "jsonPValue", "jsonQuote"
  , "jsonRender", "jsonSkipWs", "jsonU", "jsonUpsert", "json_array"
  , "json_as_bool", "json_as_int", "json_as_number", "json_as_string"
  , "json_get", "json_get_bool", "json_get_int", "json_get_number"
  , "json_get_string", "json_object", "json_of_bool", "json_of_int"
  , "json_of_list", "json_of_string", "json_parse", "json_serialize"
  , "json_set", "list_append", "list_contains", "list_empty", "list_filter"
  , "list_fold", "list_head", "list_length", "list_map", "list_nth"
  , "list_prepend", "list_reverse", "list_sort", "list_sort_by", "list_tail"
  , "map_empty", "map_entries", "map_get", "map_has", "map_keys", "map_put"
  , "ok", "path_normalize", "proc_cwd", "proc_env", "proc_spec", "proc_stderr"
  , "proc_stderr_to_stdout", "proc_stdin", "proc_stdout"
  , "range", "regex_find", "regex_find_all", "regex_match"
  , "regex_replace_all", "regex_spans", "seq_commands", "sha1_hash"
  , "string_char_at", "string_code_at", "string_concat", "string_concat_many"
  , "string_from_code"
  , "string_compare", "string_contains", "string_empty'", "string_length", "string_slice"
  , "string_lower", "string_split", "string_to_int", "string_trim"
  , "string_upper", "unwrap", "unwrap_or"
  , "wasi_clock_monotonic", "wasi_env_get", "wasi_fs_copy", "wasi_fs_delete"
  , "wasi_fs_exists", "wasi_fs_list", "wasi_fs_list_kinds", "wasi_fs_mkdir", "wasi_fs_read"
  , "wasi_fs_rmdir", "wasi_fs_sha256", "wasi_fs_size", "wasi_fs_stat", "wasi_fs_write"
  , "wasi_http_get", "wasi_http_post", "wasi_http_response", "wasi_io_stderr"
  , "wasi_io_stdout", "wasi_proc_args", "wasi_proc_exec", "wasi_proc_run"
  -- BYTES-READ-1 / BYTES-WRITE-1
  , "wasi_fs_read_bytes", "wasi_fs_write_bytes", "wasi_io_stdin_bytes", "wasi_io_stdout_bytes" ]

-- | Every top-level name the Main.hs harness defines ('emitEventLogPreamble'
-- and 'emitMainBody'), plus the two functions its @main@ binds in a @where@
-- clause. @loop@ and @settle@ are in scope where the harness emits the
-- :step, :done?, :on-done and :status references, so a user function of
-- either name was captured by the harness's own (measured: a
-- @(def-shell loop ...)@ used as :step passed check and failed GHC).
-- llmll_terminate, the third, is covered by the llmll_ prefix.
hsHarnessNames :: [Text]
hsHarnessNames = ["main", "headerJsonL", "eventJsonL", "captureStdout", "performStep", "loop", "settle"]

-- | Fixed temporary names codegen binds around user code. The patterned ones
-- (llmll_*, _cmdN, _s_N) are in 'isReservedHsName'.
hsTemporaryNames :: [Text]
hsTemporaryNames = ["_pre_", "_result_", "_ppost_", "r_", "e_", "v_"]

-- | Is this Haskell name unavailable to a user binding? R, the @llmll_@ and
-- @prop_@ prefixes, and the do-block temporaries @_cmd<n>@ and @_s_<n>@.
-- @prop_@ is the prefix of every QuickCheck property codegen emits
-- ('emitCheck', 'emitLaw'), so a user @prop_x@ could collide with the
-- property of a check labelled "x".
isReservedHsName :: Text -> Bool
isReservedHsName h =
     h `Set.member` reservedHsNames
  || "llmll_" `T.isPrefixOf` h
  || "prop_" `T.isPrefixOf` h
  || numbered "_cmd" || numbered "_s_"
  where
    numbered p = case T.stripPrefix p h of
      Just ds -> not (T.null ds) && T.all (\c -> c >= '0' && c <= '9') ds
      Nothing -> False

-- | Every name a program binds: top-level def, def-shell, def-logic, letrec
-- and def-invariant names, interface names and methods, type names,
-- constructor names, and local binders (params, let, match and do binders,
-- lambda params, check and law bindings).
userBoundNames :: [Statement] -> Set.Set Name
userBoundNames stmts = Set.unions (map stmtNames stmts)
  where
    stmtNames s = case s of
      SDefLogic n ps _ c b       -> defNames n ps c [b]
      SDef n ps _ c b            -> defNames n ps c [b]
      SDefShell n ps _ c b ds _    -> defNames n ps c (b : ds)
      SDefInvariant n ps _ c b   -> defNames n ps c [b]
      SLetrec n ps _ c d b       -> defNames n ps c [d, b]
      SDefInterface n fns laws   -> Set.insert n (Set.fromList (map fst fns))
                                      <> Set.unions (map propNames laws)
      STypeDef n body            -> Set.insert n (Set.fromList (typeDefCtors body))
      SCheck p                   -> propNames p
      SExpr e                    -> exprBinders e
      SDefMain{}                 -> Set.unions (map exprBinders (stmtExprs s))
      -- FFI-TIER1-1: a haskell.* interface entry binds a top-level name.
      SImport _                  -> Set.fromList (ffiEntryNames [s])
      _                          -> Set.empty
    defNames n ps c es = Set.insert n (Set.fromList (map fst ps))
      <> Set.unions (map exprBinders (es ++ catMaybes [contractPre c, contractPost c]))
    propNames p = Set.fromList (map fst (propBindings p)) <> exprBinders (propBody p)

-- | The constructor names a type definition declares. The pipe-text form is
-- 'emitTypeDef''s legacy TCustom branch.
typeDefCtors :: Type -> [Name]
typeDefCtors (TSumType cs) = map fst cs
typeDefCtors (TCustom body)
  | " | " `T.isInfixOf` body =
      [ T.strip (T.takeWhile (/= ':') p) | p <- T.splitOn " | " body ]
typeDefCtors _ = []

exprBinders :: Expr -> Set.Set Name
exprBinders e = case e of
  ELet bs b      -> Set.unions [ patBinders p <> exprBinders x | (p, _, x) <- bs ] <> exprBinders b
  EMatch s arms  -> exprBinders s <> Set.unions [ patBinders p <> exprBinders x | (p, x) <- arms ]
  ELambda ps b   -> Set.fromList (map fst ps) <> exprBinders b
  EDo steps      -> Set.unions [ maybe Set.empty Set.singleton n <> exprBinders x | DoStep n x _ <- steps ]
  EApp _ as      -> Set.unions (map exprBinders as)
  EPrim _ _ as       -> Set.unions (map exprBinders as)
  EIf c t f      -> exprBinders c <> exprBinders t <> exprBinders f
  EPair a b      -> exprBinders a <> exprBinders b
  EAwait x       -> exprBinders x
  EHole h        -> Set.unions (map exprBinders (holeExprs h))
  ELit _         -> Set.empty
  EVar _         -> Set.empty

patBinders :: Pattern -> Set.Set Name
patBinders p = case p of
  PVar n             -> Set.singleton n
  PConstructor _ ps  -> Set.unions (map patBinders ps)
  _                  -> Set.empty

-- | The expressions a hole carries that codegen emits.
holeExprs :: HoleKind -> [Expr]
holeExprs h = case h of
  HDelegate spec             -> maybe [] pure (delegateOnFailure spec)
  HProofRequired _ (Just e)  -> [e]
  _                          -> []

-- | The rename map: LLMLL name to emitted Haskell name, for colliding names
-- only. A name collides when its Haskell form is reserved ('isReservedHsName'),
-- when codegen lowers it by its spelling ('spellingLoweredNames'), or when another user name has the same Haskell form (@a-b@ and @a_b@). A
-- colliding name becomes @<hsname>_u<k>@, k the smallest integer >= 1 whose
-- result is not reserved, is not the Haskell form of any user name, and is not
-- already taken by an earlier entry. Names are assigned in ascending order,
-- so the map is deterministic, and the last condition makes it one-to-one.
-- UPPER-BINDER-1: a value name (not a type, constructor or interface name)
-- whose Haskell form starts with an uppercase letter also gets an entry,
-- because GHC reads it as a constructor. Its candidates are @v_<hsname>@ and
-- then @v_<hsname>_u<k>@, under the same conditions.
buildRenameMap :: [Statement] -> Map Name Text
buildRenameMap stmts = snd (foldl assign (Set.empty, Map.empty) colliding)
  where
    names     = Set.toAscList (userBoundNames stmts)
    hsOf      = toHsIdent
    formCount = Map.fromListWith (+) [ (hsOf n, 1 :: Int) | n <- names ]
    userForms = Map.keysSet formCount
    -- UPPER-BINDER-1: the names that are not values keep their form.
    nonValue  = Set.fromList $
         [ n | STypeDef n _ <- stmts ]
      ++ [ c | STypeDef _ body <- stmts, c <- typeDefCtors body ]
      ++ [ n | SDefInterface n _ _ <- stmts ]
    startsUpper t = case T.uncons t of
      Just (c, _) -> c >= 'A' && c <= 'Z'
      Nothing     -> False
    upper     = Set.fromList [ n | n <- names, n `Set.notMember` nonValue
                                 , startsUpper (hsOf n) ]
    colliding = [ n | n <- names
                    , isReservedHsName (hsOf n)
                      || n `Set.member` spellingLoweredNames
                      || Map.findWithDefault 0 (hsOf n) formCount > 1
                      || n `Set.member` upper ]
    -- The property names this program's checks and laws emit. A renamed
    -- prop_ name keeps its prefix, so it must also avoid these.
    propNames = Set.fromList $
         [ "prop_" <> sanitizeCheckLabel (propDescription p) | SCheck p <- stmts ]
      ++ [ "prop_" <> toHsIdent i <> "_law_" <> T.pack (show k)
         | SDefInterface i _ laws <- stmts, k <- [1 .. length laws] ]
    assign (taken, m) n =
      let base  = hsOf n
          cands
            | n `Set.member` upper =
                ("v_" <> base) : [ "v_" <> base <> "_u" <> T.pack (show k) | k <- [1 :: Int ..] ]
            | otherwise = [ base <> "_u" <> T.pack (show k) | k <- [1 :: Int ..] ]
          ok c  = not (c `Set.member` reservedHsNames)
                  && not (c `Set.member` userForms)
                  && not (c `Set.member` taken)
                  && not (c `Set.member` propNames)
          new   = head (filter ok cands)
      in (Set.insert new taken, Map.insert n new m)

-- | Apply a rename map to a program. Binders take their mapped name. A
-- reference takes it only when it resolves to a user binding: a local binder
-- in scope, a top-level definition, a constructor or an interface method. A
-- reference to a builtin is emitted by name and is never renamed, so a
-- parameter named @string-concat@ is renamed inside its own scope while a call
-- to the builtin elsewhere still emits @string_concat@. Type references are
-- renamed when they name a user type or interface.
renameStatements :: Map Name Text -> [Statement] -> [Statement]
renameStatements m stmts
  | Map.null m = stmts
  | otherwise  = map renStmt stmts
  where
    topVals = Set.fromList $
      [ n | s <- stmts, Just n <- [defNameOf s] ]
      ++ [ c | STypeDef _ body <- stmts, c <- typeDefCtors body ]
      -- Not a method spelled like a name codegen lowers: `check` resolves no
      -- call to a method, so that call is the builtin's.
      ++ [ f | SDefInterface _ fns _ <- stmts, (f, _) <- fns
             , f `Set.notMember` spellingLoweredNames ]
      ++ ffiEntryNames stmts  -- FFI-TIER1-1: a call to an entry takes its binding's name
    topTypes = Set.fromList $
      [ n | STypeDef n _ <- stmts ] ++ [ n | SDefInterface n _ _ <- stmts ]
    defNameOf s = case s of
      SDefLogic n _ _ _ _     -> Just n
      SDef n _ _ _ _          -> Just n
      SDefShell n _ _ _ _ _ _   -> Just n
      SDefInvariant n _ _ _ _ -> Just n
      SLetrec n _ _ _ _ _     -> Just n
      _                       -> Nothing

    bind n = maybe n id (Map.lookup n m)
    ref locals n
      | n `Set.member` locals || n `Set.member` topVals = bind n
      | otherwise = n
    ctorRef n
      | n `Set.member` topVals = bind n
      | otherwise = n

    renTy t = case t of
      TCustom n
        | n `Set.member` topTypes -> TCustom (bind n)
        | otherwise               -> t
      TList a          -> TList (renTy a)
      TMap k v         -> TMap (renTy k) (renTy v)
      TResult a b      -> TResult (renTy a) (renTy b)
      TPair a b        -> TPair (renTy a) (renTy b)
      TFn as r         -> TFn (map renTy as) (renTy r)
      TPromise a       -> TPromise (renTy a)
      TDependent n b e -> TDependent n (renTy b) e
      TSumType cs      -> TSumType [ (bind c, fmap renTy p) | (c, p) <- cs ]
      _                -> t

    renParams ps = [ (bind n, renTy t) | (n, t) <- ps ]

    renContract locals c = c
      { contractPre  = fmap (renExpr locals) (contractPre c)
      , contractPost = fmap (renExpr locals) (contractPost c) }

    renDef n ps r c bodies =
      let locals = Set.fromList (map fst ps)
      in (bind n, renParams ps, fmap renTy r, renContract locals c, map (renExpr locals) bodies)

    renProp p =
      let locals = Set.fromList (map fst (propBindings p))
      in p { propBindings = renParams (propBindings p)
           , propBody     = renExpr locals (propBody p) }

    renStmt s = case s of
      SDefLogic n ps r c b ->
        let (n', ps', r', c', bs') = renDef n ps r c [b]
        in SDefLogic n' ps' r' c' (head bs')
      SDef n ps r c b ->
        let (n', ps', r', c', bs') = renDef n ps r c [b]
        in SDef n' ps' r' c' (head bs')
      SDefShell n ps r c b ds tps ->
        let (n', ps', r', c', bs') = renDef n ps r c (b : ds)
        in SDefShell n' ps' r' c' (head bs') (tail bs') tps
      SDefInvariant n ps r c b ->
        let (n', ps', r', c', bs') = renDef n ps r c [b]
        in SDefInvariant n' ps' r' c' (head bs')
      SLetrec n ps r c d b ->
        let (n', ps', r', c', bs') = renDef n ps r c [d, b]
        in case bs' of
             [d', b'] -> SLetrec n' ps' r' c' d' b'
             _        -> error "renameStatements: SLetrec arity"
      SDefInterface n fns laws ->
        SDefInterface (bind n) [ (bind f, renTy t) | (f, t) <- fns ] (map renProp laws)
      STypeDef n body -> STypeDef (bind n) (renTypeDefBody body)
      SCheck p -> SCheck (renProp p)
      SExpr e -> SExpr (renExpr Set.empty e)
      SDefMain{} -> s
        { defMainInit   = fmap (renExpr Set.empty) (defMainInit s)
        , defMainStep   = renExpr Set.empty (defMainStep s)
        , defMainDone   = fmap (renExpr Set.empty) (defMainDone s)
        , defMainOnDone = fmap (renExpr Set.empty) (defMainOnDone s)
        , defMainStatus = fmap (renExpr Set.empty) (defMainStatus s) }
      _ -> s

    -- The legacy pipe-text sum type: rename each constructor and payload type
    -- in place, keeping the text shape 'emitCtorDecl' parses.
    renTypeDefBody body = case body of
      TCustom txt | " | " `T.isInfixOf` txt ->
        TCustom (T.intercalate " | " (map renPart (T.splitOn " | " txt)))
      _ -> renTy body
    renPart p = case T.breakOn ":" (T.strip p) of
      (c, rest)
        | T.null rest -> bind c
        | otherwise   ->
            let ty = T.strip (T.drop 1 rest)
                ty' = if ty `Set.member` topTypes then bind ty else ty
            in bind c <> ":" <> ty'

    renPat p = case p of
      PVar n            -> PVar (bind n)
      PConstructor c ps -> PConstructor (ctorRef c) (map renPat ps)
      _                 -> p

    renExpr locals e = case e of
      ELit _       -> e
      EVar n       -> EVar (ref locals n)
      EApp f as    -> EApp (ref locals f) (map (renExpr locals) as)
      EPrim pOp pSrc as     -> EPrim pOp pSrc (map (renExpr locals) as)
      EIf c t f    -> EIf (renExpr locals c) (renExpr locals t) (renExpr locals f)
      EPair a b    -> EPair (renExpr locals a) (renExpr locals b)
      EAwait x     -> EAwait (renExpr locals x)
      EHole h      -> EHole (renHole locals h)
      ELambda ps b ->
        ELambda (renParams ps) (renExpr (locals <> Set.fromList (map fst ps)) b)
      -- A binding sees the bindings before it ('emitLet' nests them).
      ELet bs b ->
        let go ls [] = ([], ls)
            go ls ((p, t, x) : rest) =
              let x'          = renExpr ls x
                  ls'         = ls <> patBinders p
                  (rest', lf) = go ls' rest
              in ((renPat p, fmap renTy t, x') : rest', lf)
            (bs', lsFinal) = go locals bs
        in ELet bs' (renExpr lsFinal b)
      EMatch s arms ->
        EMatch (renExpr locals s)
               [ (renPat p, renExpr (locals <> patBinders p) x) | (p, x) <- arms ]
      -- A step sees the state names bound by the steps before it ('emitDo').
      EDo steps ->
        let go _  [] = []
            go ls (DoStep n x d : rest) =
              DoStep (fmap bind n) (renExpr ls x) d
                : go (maybe ls (`Set.insert` ls) n) rest
        in EDo (go locals steps)

    renHole locals h = case h of
      HDelegate spec ->
        HDelegate spec { delegateOnFailure = fmap (renExpr locals) (delegateOnFailure spec) }
      HProofRequired r (Just x) -> HProofRequired r (Just (renExpr locals x))
      _ -> h

-- | RESERVED-NAME-1: the 'Show' instance of a sum type with a renamed
-- constructor. It prints each constructor's unrenamed Haskell form, so the
-- output is the derived instance's output for the same program with a
-- non-colliding spelling. 'showParen' at precedence 11 is what deriving emits
-- for a one-field constructor.
emitShowInstance :: Map Text Text -> Text -> [(Name, Maybe Type)] -> Text
emitShowInstance srcOf tyName ctors = T.unlines $
  ("instance Show " <> tyName <> " where") : map clause ctors
  where
    src c = T.unpack (Map.findWithDefault c c srcOf)
    clause (c, Nothing) =
      "  showsPrec _ " <> c <> " = showString " <> T.pack (show (src c))
    clause (c, Just _) =
      "  showsPrec d (" <> c <> " x) = showParen (d >= 11) (showString "
      <> T.pack (show (src c ++ " ")) <> " . showsPrec 11 x)"

toHsIdent :: Text -> Text
toHsIdent = T.map sanitize
  where
    sanitize '-' = '_'
    sanitize '?' = '\''
    sanitize '.' = '_'
    sanitize  c  = c

toHsModName :: Text -> Text
toHsModName t = case T.uncons (T.map sanitize t) of
  Nothing       -> "Unknown"
  Just (c, rest) -> T.singleton (toUpper c) <> rest
  where
    sanitize '-' = '_'
    sanitize '.' = '_'
    sanitize  c  = c
    toUpper c
      | c >= 'a' && c <= 'z' = toEnum (fromEnum c - 32)
      | otherwise             = c

-- ---------------------------------------------------------------------------
-- Warnings
-- ---------------------------------------------------------------------------

-- | Codegen-time diagnostics. Surfaced by `llmll build` (Main.hs prints each
-- as "WARNING: ..." and buildResultJson carries them in the JSON envelope).
--
-- WASI-RT: the only current warning is wasi.http.post, whose preamble body is
-- a stderr-diagnosed stub rather than a network call. Diagnosing at codegen as
-- well as at run time means a program that posts is told so before it runs,
-- not only while it runs.
stmtWarnings :: Statement -> [Text]
stmtWarnings s
  | any (callsName "wasi.http.post") (stmtExprs s) =
      [ "wasi.http.post has no network runtime in the Haskell backend; the \
        \generated body writes a diagnostic to stderr and performs no request." ]
  | otherwise = []

-- | Every expression directly held by a statement. Bodies only — types,
-- contracts and patterns carry no applied names that primEffect would reach.
stmtExprs :: Statement -> [Expr]
stmtExprs s = case s of
  SDefLogic{}     -> [defLogicBody s]
  SDef{}          -> [defBody s]
  SDefShell{}     -> defShellBody s : defShellDecreases s
  SDefInvariant{} -> [defInvariantBody s]
  SLetrec{}       -> [letrecDecreases s, letrecBody s]
  SExpr e         -> [e]
  SDefMain{}      -> catMaybes [ defMainInit s, Just (defMainStep s)
                               , defMainDone s, defMainOnDone s
                               , defMainStatus s ]
  _               -> []

-- | Does this expression apply the given name anywhere inside it?
-- Total over the Expr grammar (Syntax.hs:218-231); a new constructor added
-- without a case here is a -Wincomplete-patterns build failure, which is the
-- intent.
callsName :: Name -> Expr -> Bool
callsName n = go
  where
    go e = case e of
      EApp f args    -> f == n || any go args
      EPrim _ _ args     -> any go args
      ELit _         -> False
      EVar v         -> v == n
      ELet binds b   -> any (\(_, _, x) -> go x) binds || go b
      EIf c t f      -> go c || go t || go f
      EMatch scr arms-> go scr || any (go . snd) arms
      EPair a b      -> go a || go b
      EHole _        -> False
      EAwait x       -> go x
      ELambda _ b    -> go b
      EDo steps      -> any (\(DoStep _ x _) -> go x) steps

-- ---------------------------------------------------------------------------
-- EVAL-STRICT-1: call-by-value code generation (LLMLL.md §4)
-- ---------------------------------------------------------------------------

-- | The operators whose right operand is evaluated only when the left does not
-- decide the result (LLMLL.md §13.3). The right operand is never forced; the
-- left one is forced only by 'esLazyArgs'.
esLazyOps :: [Name]
esLazyOps = ["and", "or", "=>"]

-- | EVAL-ORDER-1: the operands of one of 'esLazyOps', then the call. When both
-- operands may fail, the left one is evaluated first and pseq stands before the
-- operator, for the reason given at 'esBeforeArms': the operator chooses what
-- to evaluate next, as an @if@ does. The operator itself still decides whether
-- the right operand is evaluated.
esLazyArgs :: [Expr] -> ([Expr] -> Text) -> Text
esLazyArgs args k = case args of
  [a, b] | mayFail a && mayFail b ->
    esBeforeArms True (emitExpr a) $ \_ -> k [EVar "llmll_p", b]
  _ -> k args

-- | Force each argument that is not already a value to WHNF, in a nested
-- `case`, then emit the call over the bound names. A variable is bound to a
-- value already, a literal is one, and a lambda is a closure, so they stay in
-- place; that also keeps the emitApp equations that match on a literal
-- argument. Inner forcings reuse the names; each is scoped to its own argument.
--
-- EVAL-ORDER-1: the first parameter says whether the call itself may fail once
-- its arguments are values. An argument that may fail, before a later argument
-- or a call that may fail, is followed by pseq ('esOrderedText').
esForceArgs :: Bool -> [Expr] -> ([Expr] -> Text) -> Text
esForceArgs callMayFail args k = go (zip [0 :: Int ..] args) []
  where
    go [] acc = k (reverse acc)
    go ((i, a) : rest) acc
      | isAtom a  = go rest (a : acc)
      | otherwise =
          let v = "llmll_sa" <> T.pack (show i)
              ordered = mayFail a && (callMayFail || any (mayFail . snd) rest)
          in "(case " <> emitExpr a <> " of { "
             <> esOrderedText ordered v v v (go rest (EVar v : acc)) <> " })"
    isAtom e = case e of
      EVar _     -> True
      ELit _     -> True
      ELambda {} -> True
      _          -> False

-- | EVAL-ORDER-1 (LLMLL.md §4.7): may evaluating this expression fail or never
-- end? A bang gives strictness and not order: under optimisation GHC may
-- evaluate a later operand first, and then a program reports the later failure
-- or fails where it should not end. @pseq@ keeps the order, and it is written
-- only where both sides may fail, because no other order can be observed.
--
-- The answer is yes unless the form is listed here, so a new builtin or a new
-- constructor of 'Expr' is safe by default. A wrong "no" loses the order; a
-- wrong "yes" costs a few instructions. Memory exhaustion is not covered.
mayFail :: Expr -> Bool
mayFail expr = case expr of
  ELit _     -> False
  EVar _     -> False
  ELambda {} -> False
  EPair a b  -> mayFail a || mayFail b
  EIf c t f  -> mayFail c || mayFail t || mayFail f
  EPrim _ (PrimSrc FormOp op) as -> op `notElem` esTotalOps || any mayFail as
  EPrim _ (PrimSrc FormApp f) as -> mayFail (EApp f as)
  EPrim _ (PrimSrc FormVar _) _  -> False   -- a builtin's name used as a value
  EApp f []  | f `elem` esEmptyValues -> False
  EApp f [a] | f `elem` esProjections -> mayFail a
  EApp f [a] | f `elem` esLengths     -> mayFail a
  EApp f as  | esIsCtor f             -> any mayFail as
  _          -> True

-- | The operators that give a value for every operand value. @/@, @mod@ and @%@
-- are not here: they fail on 0.
esTotalOps :: Set.Set Name
esTotalOps = spellingsOf (Set.fromList
  [ BAdd, BSub, BMul, BEq, BNeq, BLt, BGt, BLe, BGe, BAnd, BOr, BNot, BImplies, BIff ])

-- | The other builtin calls 'mayFail' says no for: two that build an empty
-- value, the two projections of a pair, whose parts are values already, and the
-- three lengths.
--
-- REPEAT-CALL-COST-1: a length has no pre, and it ends because its argument is
-- a full value (EVAL-STRICT-1), so a complete and finite string, list or bytes.
-- That holds for a parameter of a @fn@ that a @haskell.*@ library calls too: the
-- wrapper in 'emitFfiBindings' evaluates it before the call.
-- A pseq after a length also stops GHC from sharing the repeated call, which
-- then walks the string again. A builtin that returned a lazy or an endless
-- list would make this "no" wrong: give it a forcer in 'esResultForcers'.
esEmptyValues, esProjections, esLengths :: Set.Set Name
esEmptyValues = spellingsOf (Set.fromList [BListEmpty, BMapEmpty])
esProjections = spellingsOf (Set.fromList [BFirst, BSecond])
esLengths     = spellingsOf (Set.fromList [BStringLength, BListLength, BBytesLength])

-- | Is this applied name a data constructor? A constructor has at most one
-- payload, so an application is saturated. A dotted name is not accepted: the
-- build path drops the qualifier before emission, so one here is not resolved.
esIsCtor :: Name -> Bool
esIsCtor n = not ("." `T.isInfixOf` n) && maybe False (isUpper . fst) (T.uncons n)

-- | EVAL-ORDER-1: one forced @case@ alternative, @!pat -> k@, or with order
-- @!opat -> v `LConc.pseq` k@, where @opat@ also binds @v@ to the whole value.
esOrderedText :: Bool -> Text -> Text -> Text -> Text -> Text
esOrderedText ordered opat pat v k
  | ordered   = "!" <> opat <> " -> " <> v <> " `LConc.pseq` " <> k
  | otherwise = "!" <> pat <> " -> " <> k

-- | EVAL-ORDER-1: an @if@, a @case@ or a lazy operator, given the text of its
-- scrutinee (the left operand). When ordered,
-- the scrutinee is bound first and pseq stands between it and every arm. A pseq
-- inside the scrutinee is not enough: when GHC sees that every arm fails, it may
-- evaluate a later operand of the scrutinee before an earlier one.
esBeforeArms :: Bool -> Text -> (Text -> Text) -> Text
esBeforeArms ordered scrut k
  | ordered   = "(case " <> scrut <> " of { " <> esOrderedText True "llmll_p" "llmll_p" "llmll_p" (k "llmll_p") <> " })"
  | otherwise = k scrut

-- | 'esOrderedText' for the pattern of a let binding, or of a match's first arm.
-- A variable names the value itself; any other pattern gets @llmll_p@, a prefix
-- no user name can take.
esOrdered :: Bool -> Pattern -> Text -> Text
esOrdered ordered pat = case pat of
  PVar n | n /= "_" -> let v = toHsIdent n in esOrderedText ordered v v v
  PWildcard         -> esOrderedText ordered "llmll_p" "_" "llmll_p"
  _                 -> esOrderedText ordered ("llmll_p@" <> esBangPat pat) (esBangPat pat) "llmll_p"

-- | A let binding's pattern after a bang. A compound pattern is parenthesised.
esBangPat :: Pattern -> Text
esBangPat pat = case pat of
  PVar _    -> emitPat pat
  PWildcard -> "_"
  _         -> "(" <> emitPat pat <> ")"

-- | `(k)` passes () unless `k` is a zero-argument builtin, a constructor, or a
-- `wasi.*` name. Everything else of arity 0 is a zero-parameter function: a
-- definition, or a binding or parameter of type `fn [] -> t`.
esZeroArgCall :: Name -> Bool
esZeroArgCall n =
  n `notElem` ["list-empty", "map-empty", "bytes-zero"]
  && not ("wasi." `T.isPrefixOf` n)
  && not (startsUpper (last (T.splitOn "." n)))
  where startsUpper t = maybe False (isUpper . fst) (T.uncons t)

-- | Rule 3 of the invariant. A builtin whose result is a structure returns it
-- as a lazy Haskell value; the call is wrapped in llmll_full with the forcer
-- for its result type. A builtin not named here returns a scalar, a Command,
-- or a value that is a forced argument or a part of one.
esForceResult :: Name -> Text -> Text
esForceResult f call = case lookup f esResultForcers of
  Just r  -> "(llmll_full (" <> r <> ") " <> call <> ")"
  Nothing -> call

esResultForcers :: [(Name, Text)]
esResultForcers =
  [ ("list-append",        "llmll_uL llmll_uW")
  , ("list-map",           "llmll_uL llmll_uW")
  , ("list-filter",        "llmll_uL llmll_uW")
  , ("range",              "llmll_uL llmll_uW")
  -- LIST-SORT-1: list results over forced elements, forced like list-filter's.
  , ("list-sort",          "llmll_uL llmll_uW")
  , ("list-sort-by",       "llmll_uL llmll_uW")
  , ("list-reverse",       "llmll_uL llmll_uW")
  -- MAP-ITER-1.
  , ("map-keys",           "llmll_uL llmll_uW")
  , ("map-entries",        "llmll_uL llmll_uP")
  , ("list-head",          "llmll_uE llmll_uW")
  , ("list-tail",          "llmll_uE llmll_uW")
  , ("list-nth",           "llmll_uE llmll_uW")
  , ("string-concat-many", "llmll_uS")
  , ("string-slice",       "llmll_uS")
  , ("string-char-at",     "llmll_uS")
  -- CHAR-CODE-1: a string result, and its guarded clause form.
  , ("string-from-code",   "llmll_uS")
  , ("clause%string-from-code", "llmll_uS")
  , ("string-trim",        "llmll_uS")
  , ("string-split",       "llmll_uL llmll_uS")
  -- REGEX-CAPTURE-1 / REGEX-CASE-1.
  , ("regex-find",         "llmll_uL llmll_uS")
  , ("regex-find-all",     "llmll_uL (llmll_uL llmll_uS)")
  , ("regex-spans",        "llmll_uL llmll_uP")
  , ("regex-replace-all",  "llmll_uS")  -- REGEX-REPLACE-1
  , ("string-lower",       "llmll_uS")
  , ("string-upper",       "llmll_uS")
  -- PATH-NORM-1: a string result, forced like string-lower's.
  , ("path-normalize",     "llmll_uS")
  , ("int-to-string",      "llmll_uS")
  , ("string-to-int",      "llmll_uE llmll_uW")
  -- BYTES-UNSIZED-1: bytes-set returns the type it was given, so its forcer is
  -- the class's (llmll_uS on the list instance, as before; WHNF on the strict
  -- ByteString). A ByteString result is whole at WHNF, so the operations that
  -- return `bytes` need no entry; the three below return a list or a Result.
  , ("bytes-set",          "llmll_uB")
  , ("clause%bytes-set",   "llmll_uB")  -- CLAUSE-WELLDEF-1: the guarded bytes-set
  , ("bytes-to-list",      "llmll_uL llmll_uW")
  , ("bytes-from-list",    "llmll_uEI llmll_uW")
  , ("bytes-to-string",    "llmll_uEI llmll_uS")
  , ("bytes-zero",         "llmll_uS")  -- EXAMPLE-BUILD-1: reached only with its length
  , ("sha1",               "llmll_uS")
  , ("hmac-sha1",          "llmll_uS")
  , ("json-parse",         "llmll_uE llmll_uJ")
  , ("json-serialize",     "llmll_uS")
  , ("json-set",           "llmll_uE llmll_uJ")
  , ("json-get",           "llmll_uE llmll_uW")
  , ("json-array",         "llmll_uE llmll_uW")
  , ("json-get-string",    "llmll_uE llmll_uS")
  , ("json-get-number",    "llmll_uE llmll_uS")
  , ("json-get-int",       "llmll_uE llmll_uW")
  , ("json-get-bool",      "llmll_uE llmll_uW")
  , ("json-as-string",     "llmll_uE llmll_uS")
  , ("json-as-number",     "llmll_uE llmll_uS")
  , ("json-as-int",        "llmll_uE llmll_uW")
  , ("json-as-bool",       "llmll_uE llmll_uW")
  ]
