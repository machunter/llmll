-- | NAME-RESOLVE-1 A0 (docs/design/name-resolve-proposal.md Rev 3): the one
-- builtin table.
--
-- This is the only module that holds the spellings of the builtins. Every
-- other module names a builtin through a 'Builtin' constructor and
-- 'builtinSpelling', or through one of the property sets below; the
-- spelling lint (@scripts/spelling_lint.py@) counts the string literals that
-- remain elsewhere against a baseline that may only fall.
--
-- 'Builtin' has one constructor per non-constructor key of
-- 'LLMLL.TypeCheck.builtinEnv' (144). The six 'Response' constructors that
-- 'builtinEnv' also types are 'builtinCtorNames'; they are constructors, not
-- builtins. 'builtinType' stays in "LLMLL.TypeCheck" (it needs 'Type'); this
-- module imports no LLMLL module (a leaf).
--
-- The property sets replace nine hand-kept name lists (finding N1). Each old
-- list keeps its name and type at its use site and is derived from a set
-- here, plus, where the old list held a name outside the table, an explicit
-- retired part ('retiredSpellings').
module LLMLL.Builtin
  ( Builtin(..)
  , builtinSpelling
  , builtinBySpelling
  , builtinCtorNames
  , retiredSpellings
  , jsonOpBuiltins
  , sexpOpBuiltins
    -- * Property sets (N1)
  , calleeArmSkipBuiltins
  , spellingLoweredBuiltins
  , modeledBuiltinSet
  , exactLengthBuiltinSet
  , ufBearingBuiltins
  , nullaryBuiltins
  , spellingsOf
  ) where

import           Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import           Data.Set (Set)
import qualified Data.Set as Set
import           Data.Text (Text)

-- | One constructor per builtin of 'LLMLL.TypeCheck.builtinEnv' (constructors
-- excluded), in the order of that table.
data Builtin
  = BAdd
  | BSub
  | BMul
  | BDiv
  | BMod
  | BEq
  | BNeq
  | BLt
  | BGt
  | BLe
  | BGe
  | BAnd
  | BOr
  | BNot
  | BImplies
  | BIff
  | BPair
  | BFirst
  | BSecond
  | BListEmpty
  | BListAppend
  | BListPrepend
  | BListContains
  | BListLength
  | BListHead
  | BListTail
  | BListMap
  | BListFilter
  | BListFold
  | BListNth
  | BRange
  | BListSort
  | BListSortBy
  | BListReverse
  | BCompare
  | BStringLength
  | BStringContains
  | BStringConcat
  | BStringSlice
  | BStringCharAt
  | BStringCodeAt
  | BStringFromCode
  | BBitAnd
  | BBitOr
  | BBitXor
  | BBitShl
  | BBitShr
  | BStringSplit
  | BStringTrim
  | BStringConcatMany
  | BRegexMatch
  | BRegexFind
  | BRegexFindAll
  | BRegexSpans
  | BRegexReplaceAll
  | BStringLower
  | BStringUpper
  | BStringCompare
  | BPathNormalize
  | BStringEmptyP
  | BIntToString
  | BStringToInt
  | BAbs
  | BMin
  | BMax
  | BOk
  | BErr
  | BIsOk
  | BUnwrap
  | BUnwrapOr
  | BWasiIoStdout
  | BWasiIoStderr
  | BWasiHttpResponse
  | BWasiHttpPost
  | BWasiHttpGet
  | BWasiFsRead
  | BWasiFsWrite
  | BWasiFsReadBytes
  | BWasiFsWriteBytes
  | BWasiIoStdinBytes
  | BWasiIoStdoutBytes
  | BWasiFsDelete
  | BWasiFsRmdir
  | BWasiFsCopy
  | BWasiFsList
  | BWasiProcRun
  | BWasiProcArgs
  | BWasiClockMonotonic
  | BWasiFsMkdir
  | BWasiFsSha256
  | BWasiFsStat
  | BWasiFsExists
  | BWasiEnvGet
  | BWasiFsListKinds
  | BWasiFsSize
  | BWasiProcExec
  | BProcSpec
  | BProcCwd
  | BProcStdin
  | BProcStdout
  | BProcStderr
  | BProcStderrToStdout
  | BProcEnv
  | BSeqCommands
  | BHmacSha1
  | BSha1
  | BBytesLength
  | BBytesGet
  | BBytesSet
  | BBytesZero
  | BBytesMake
  | BBytesSlice
  | BBytesConcat
  | BBytesConcatMany
  | BBytesFromList
  | BBytesToList
  | BBytesWiden
  | BBytesFromString
  | BBytesTabulate
  | BBytesToString
  | BMapHas
  | BMapGet
  | BMapPut
  | BMapEmpty
  | BMapKeys
  | BMapEntries
  | BJsonParse
  | BJsonSerialize
  | BJsonGet
  | BJsonGetString
  | BJsonGetInt
  | BJsonGetBool
  | BJsonGetNumber
  | BJsonArray
  | BJsonAsString
  | BJsonAsInt
  | BJsonAsBool
  | BJsonAsNumber
  | BJsonObject
  | BJsonSet
  | BJsonOfString
  | BJsonOfInt
  | BJsonOfBool
  | BJsonOfList
  deriving (Eq, Ord, Show, Enum, Bounded)

-- | The source spelling of a builtin: its 'builtinEnv' key.
builtinSpelling :: Builtin -> Text
builtinSpelling BAdd                     = "+"
builtinSpelling BSub                     = "-"
builtinSpelling BMul                     = "*"
builtinSpelling BDiv                     = "/"
builtinSpelling BMod                     = "mod"
builtinSpelling BEq                      = "="
builtinSpelling BNeq                     = "!="
builtinSpelling BLt                      = "<"
builtinSpelling BGt                      = ">"
builtinSpelling BLe                      = "<="
builtinSpelling BGe                      = ">="
builtinSpelling BAnd                     = "and"
builtinSpelling BOr                      = "or"
builtinSpelling BNot                     = "not"
builtinSpelling BImplies                 = "=>"
builtinSpelling BIff                     = "<=>"
builtinSpelling BPair                    = "pair"
builtinSpelling BFirst                   = "first"
builtinSpelling BSecond                  = "second"
builtinSpelling BListEmpty               = "list-empty"
builtinSpelling BListAppend              = "list-append"
builtinSpelling BListPrepend             = "list-prepend"
builtinSpelling BListContains            = "list-contains"
builtinSpelling BListLength              = "list-length"
builtinSpelling BListHead                = "list-head"
builtinSpelling BListTail                = "list-tail"
builtinSpelling BListMap                 = "list-map"
builtinSpelling BListFilter              = "list-filter"
builtinSpelling BListFold                = "list-fold"
builtinSpelling BListNth                 = "list-nth"
builtinSpelling BRange                   = "range"
builtinSpelling BListSort                = "list-sort"
builtinSpelling BListSortBy              = "list-sort-by"
builtinSpelling BListReverse             = "list-reverse"
builtinSpelling BCompare                 = "compare"
builtinSpelling BStringLength            = "string-length"
builtinSpelling BStringContains          = "string-contains"
builtinSpelling BStringConcat            = "string-concat"
builtinSpelling BStringSlice             = "string-slice"
builtinSpelling BStringCharAt            = "string-char-at"
builtinSpelling BStringCodeAt            = "string-code-at"
builtinSpelling BStringFromCode          = "string-from-code"
builtinSpelling BBitAnd                  = "bit-and"
builtinSpelling BBitOr                   = "bit-or"
builtinSpelling BBitXor                  = "bit-xor"
builtinSpelling BBitShl                  = "bit-shl"
builtinSpelling BBitShr                  = "bit-shr"
builtinSpelling BStringSplit             = "string-split"
builtinSpelling BStringTrim              = "string-trim"
builtinSpelling BStringConcatMany        = "string-concat-many"
builtinSpelling BRegexMatch              = "regex-match"
builtinSpelling BRegexFind               = "regex-find"
builtinSpelling BRegexFindAll            = "regex-find-all"
builtinSpelling BRegexSpans              = "regex-spans"
builtinSpelling BRegexReplaceAll         = "regex-replace-all"
builtinSpelling BStringLower             = "string-lower"
builtinSpelling BStringUpper             = "string-upper"
builtinSpelling BStringCompare           = "string-compare"
builtinSpelling BPathNormalize           = "path-normalize"
builtinSpelling BStringEmptyP            = "string-empty?"
builtinSpelling BIntToString             = "int-to-string"
builtinSpelling BStringToInt             = "string-to-int"
builtinSpelling BAbs                     = "abs"
builtinSpelling BMin                     = "min"
builtinSpelling BMax                     = "max"
builtinSpelling BOk                      = "ok"
builtinSpelling BErr                     = "err"
builtinSpelling BIsOk                    = "is-ok"
builtinSpelling BUnwrap                  = "unwrap"
builtinSpelling BUnwrapOr                = "unwrap-or"
builtinSpelling BWasiIoStdout            = "wasi.io.stdout"
builtinSpelling BWasiIoStderr            = "wasi.io.stderr"
builtinSpelling BWasiHttpResponse        = "wasi.http.response"
builtinSpelling BWasiHttpPost            = "wasi.http.post"
builtinSpelling BWasiHttpGet             = "wasi.http.get"
builtinSpelling BWasiFsRead              = "wasi.fs.read"
builtinSpelling BWasiFsWrite             = "wasi.fs.write"
builtinSpelling BWasiFsReadBytes         = "wasi.fs.read-bytes"
builtinSpelling BWasiFsWriteBytes        = "wasi.fs.write-bytes"
builtinSpelling BWasiIoStdinBytes        = "wasi.io.stdin-bytes"
builtinSpelling BWasiIoStdoutBytes       = "wasi.io.stdout-bytes"
builtinSpelling BWasiFsDelete            = "wasi.fs.delete"
builtinSpelling BWasiFsRmdir             = "wasi.fs.rmdir"
builtinSpelling BWasiFsCopy              = "wasi.fs.copy"
builtinSpelling BWasiFsList              = "wasi.fs.list"
builtinSpelling BWasiProcRun             = "wasi.proc.run"
builtinSpelling BWasiProcArgs            = "wasi.proc.args"
builtinSpelling BWasiClockMonotonic      = "wasi.clock.monotonic"
builtinSpelling BWasiFsMkdir             = "wasi.fs.mkdir"
builtinSpelling BWasiFsSha256            = "wasi.fs.sha256"
builtinSpelling BWasiFsStat              = "wasi.fs.stat"
builtinSpelling BWasiFsExists            = "wasi.fs.exists"
builtinSpelling BWasiEnvGet              = "wasi.env.get"
builtinSpelling BWasiFsListKinds         = "wasi.fs.list-kinds"
builtinSpelling BWasiFsSize              = "wasi.fs.size"
builtinSpelling BWasiProcExec            = "wasi.proc.exec"
builtinSpelling BProcSpec                = "proc-spec"
builtinSpelling BProcCwd                 = "proc-cwd"
builtinSpelling BProcStdin               = "proc-stdin"
builtinSpelling BProcStdout              = "proc-stdout"
builtinSpelling BProcStderr              = "proc-stderr"
builtinSpelling BProcStderrToStdout      = "proc-stderr-to-stdout"
builtinSpelling BProcEnv                 = "proc-env"
builtinSpelling BSeqCommands             = "seq-commands"
builtinSpelling BHmacSha1                = "hmac-sha1"
builtinSpelling BSha1                    = "sha1"
builtinSpelling BBytesLength             = "bytes-length"
builtinSpelling BBytesGet                = "bytes-get"
builtinSpelling BBytesSet                = "bytes-set"
builtinSpelling BBytesZero               = "bytes-zero"
builtinSpelling BBytesMake               = "bytes-make"
builtinSpelling BBytesSlice              = "bytes-slice"
builtinSpelling BBytesConcat             = "bytes-concat"
builtinSpelling BBytesConcatMany         = "bytes-concat-many"
builtinSpelling BBytesFromList           = "bytes-from-list"
builtinSpelling BBytesToList             = "bytes-to-list"
builtinSpelling BBytesWiden              = "bytes-widen"
builtinSpelling BBytesFromString         = "bytes-from-string"
builtinSpelling BBytesTabulate           = "bytes-tabulate"
builtinSpelling BBytesToString           = "bytes-to-string"
builtinSpelling BMapHas                  = "map-has"
builtinSpelling BMapGet                  = "map-get"
builtinSpelling BMapPut                  = "map-put"
builtinSpelling BMapEmpty                = "map-empty"
builtinSpelling BMapKeys                 = "map-keys"
builtinSpelling BMapEntries              = "map-entries"
builtinSpelling BJsonParse               = "json-parse"
builtinSpelling BJsonSerialize           = "json-serialize"
builtinSpelling BJsonGet                 = "json-get"
builtinSpelling BJsonGetString           = "json-get-string"
builtinSpelling BJsonGetInt              = "json-get-int"
builtinSpelling BJsonGetBool             = "json-get-bool"
builtinSpelling BJsonGetNumber           = "json-get-number"
builtinSpelling BJsonArray               = "json-array"
builtinSpelling BJsonAsString            = "json-as-string"
builtinSpelling BJsonAsInt               = "json-as-int"
builtinSpelling BJsonAsBool              = "json-as-bool"
builtinSpelling BJsonAsNumber            = "json-as-number"
builtinSpelling BJsonObject              = "json-object"
builtinSpelling BJsonSet                 = "json-set"
builtinSpelling BJsonOfString            = "json-of-string"
builtinSpelling BJsonOfInt               = "json-of-int"
builtinSpelling BJsonOfBool              = "json-of-bool"
builtinSpelling BJsonOfList              = "json-of-list"

-- | The inverse of 'builtinSpelling'. 'Nothing' for every other name: the
-- 'builtinCtorNames', the 'retiredSpellings' and any user name.
builtinBySpelling :: Text -> Maybe Builtin
builtinBySpelling n = Map.lookup n spellingMap

spellingMap :: Map Text Builtin
spellingMap = Map.fromList [ (builtinSpelling b, b) | b <- [minBound .. maxBound] ]

-- | The six 'Response' constructors 'builtinEnv' types beside the builtins.
builtinCtorNames :: [Text]
builtinCtorNames = ["RNone", "RText", "RCode", "RErr", "RList", "RBytes"]

-- | The names outside the table that a binder may still not take
-- ('LLMLL.TypeCheck.spelledNames'): operator spellings the verifier accepts
-- (@rem@, @^@, @**@, @%@ and the aliases @==@, @/=@, @≠@, @≤@, @≥@),
-- @runtime-error@ (codegen), @cons@ and @nil@ (the @llmll test@ evaluator's
-- list encoding), and Result's constructors @Success@ and @Error@.
retiredSpellings :: [Text]
retiredSpellings =
  [ "rem", "^", "**", "%", "==", "/=", "\x2260", "\x2264", "\x2265"
  , "runtime-error", "cons", "nil", "Success", "Error" ]

-- | The 16 operator names of the JSON-AST schema's @op@ node (@ExprOp@ enum).
jsonOpBuiltins :: [Builtin]
jsonOpBuiltins =
  [ BAdd, BSub, BMul, BDiv, BEq, BNeq, BLt, BGt, BLe, BGe
  , BAnd, BOr, BNot, BImplies, BIff, BMod ]

-- | The 15 operators the S-expression parser builds as an operator node
-- ('LLMLL.Parser.isOperator'): the JSON-AST set without @mod@.
sexpOpBuiltins :: [Builtin]
sexpOpBuiltins =
  [ BAdd, BSub, BMul, BDiv, BEq, BNeq, BLt, BGt, BLe, BGe
  , BAnd, BOr, BNot, BImplies, BIff ]

-- | The table part of the heads the callee arm of 'bodyToPredM' never takes
-- beyond 'lookupArithOp' and 'lookupPredOp'
-- ('LLMLL.FixpointEmit.calleeArmSkips', and the copy in
-- 'LLMLL.ObligationAssembly.collectContractedCalls').
calleeArmSkipBuiltins :: Set Builtin
calleeArmSkipBuiltins = Set.fromList [BNot, BAnd, BOr, BMul, BDiv, BMod]

-- | NAME-RESOLVE-1 A1 (proposal risk R4): the builtins that take no
-- parameter ('LLMLL.TypeCheck.builtinEnv' types them as @TFn []@ or as a
-- plain value). A bare use of one of them is the call itself, so
-- 'LLMLL.Syntax.callOf' reads its value form as a call.
nullaryBuiltins :: Set Builtin
nullaryBuiltins = Set.fromList
  [ BListEmpty, BBytesZero, BMapEmpty, BJsonObject
  , BWasiIoStdinBytes, BWasiProcArgs, BWasiClockMonotonic ]

-- | The table part of 'LLMLL.CodegenHs.spellingLoweredNames'.
spellingLoweredBuiltins :: Set Builtin
spellingLoweredBuiltins = Set.fromList [BFirst, BSecond, BPair, BSha1]

-- | 'LLMLL.Contracts.modeledBuiltins': every builtin the @llmll test@
-- evaluator reduces. The complement is the wasi./proc-/json- families,
-- @seq-commands@ and @hmac-sha1@ / @sha1@.
modeledBuiltinSet :: Set Builtin
modeledBuiltinSet = Set.fromList
  [ BAdd, BSub, BMul, BDiv, BMod, BEq, BNeq, BLt, BGt, BLe, BGe
  , BAnd, BOr, BNot, BImplies, BIff
  , BPair, BFirst, BSecond
  , BListEmpty, BListAppend, BListPrepend, BListContains, BListLength
  , BListHead, BListTail, BListMap, BListFilter, BListFold, BListNth, BRange
  , BStringLength, BStringContains, BStringConcat, BStringSlice, BStringCharAt
  , BStringSplit, BStringTrim, BStringConcatMany, BRegexMatch, BRegexFind
  , BRegexFindAll, BRegexSpans, BStringLower, BStringUpper, BPathNormalize
  , BStringEmptyP, BIntToString, BStringToInt, BAbs, BMin, BMax
  , BStringCompare, BListSort, BListSortBy, BListReverse, BCompare
  , BMapKeys, BMapEntries, BRegexReplaceAll
  , BStringCodeAt, BStringFromCode
  , BBitAnd, BBitOr, BBitXor, BBitShl, BBitShr
  , BOk, BErr, BIsOk, BUnwrap, BUnwrapOr
  , BBytesLength, BBytesGet, BBytesSet, BBytesZero
  , BBytesMake, BBytesSlice, BBytesConcat, BBytesConcatMany
  , BBytesFromList, BBytesToList, BBytesWiden
  , BBytesFromString, BBytesToString
  , BBytesTabulate
  , BMapHas, BMapGet, BMapPut, BMapEmpty
  ]

-- | 'LLMLL.AbstractionCone.exactLengthBuiltins': the builtins whose length
-- lemma is an exact equation.
exactLengthBuiltinSet :: Set Builtin
exactLengthBuiltinSet = Set.fromList
  [ BBytesSlice, BBytesConcat, BBytesToList, BStringFromCode, BBytesMake, BBytesSet
  , BBytesTabulate
  , BListEmpty, BListPrepend, BListAppend, BListReverse, BListSort
  , BListSortBy, BListMap, BRange
  , BListTail, BListHead, BListNth
  , BStringConcat, BStringSlice, BStringCharAt, BStringLower, BStringUpper ]

-- | The builtins whose clause term is an uninterpreted function or a datatype
-- term that the RefineReuse driver's standalone @.fq@ cannot declare
-- ('LLMLL.RefineReuse', @ufBearing@).
ufBearingBuiltins :: Set Builtin
ufBearingBuiltins = Set.fromList
  [BStringLength, BListLength, BFirst, BSecond, BOk, BErr, BStringConcat]

-- | The spellings of a set of builtins, for a use site that keeps a
-- @Set Text@.
spellingsOf :: Set Builtin -> Set Text
spellingsOf = Set.map builtinSpelling
