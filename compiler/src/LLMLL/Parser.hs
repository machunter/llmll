{-# LANGUAGE StrictData #-}
-- |
-- Module      : LLMLL.Parser
-- Description : Parse LLMLL S-expressions into the AST.
--
-- Takes raw source text (not pre-tokenized) and parses directly into
-- the AST types defined in "LLMLL.Syntax". Uses Megaparsec for
-- error reporting with source spans.
module LLMLL.Parser
  ( parseModule
  , parseStatements
  , parseTopLevel
  , parseExpr
  , ParseError
    -- * LT-INV (v0.11)
  , isCoreBodySyntactic
  , isOperator   -- NAME-RESOLVE-1 A0: pinned against its v0.50.0 literal in Spec.hs (NR-A0-3)
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Data.Void (Void)
import Control.Monad (forM_, when)
import Text.Megaparsec hiding (ParseError)
import Text.Megaparsec.Char
import qualified Text.Megaparsec.Char.Lexer as L

import LLMLL.Syntax
import LLMLL.Diagnostic (modeHttpRetiredMessage)
import LLMLL.FloatLit (classifyFloatLit, floatLitRangeMessage)
import qualified Data.Set as Set
import LLMLL.Builtin (Builtin(BAnd), builtinSpelling, builtinBySpelling, sexpOpBuiltins)  -- NAME-RESOLVE-1 A0, A1

type Parser = Parsec Void Text
type ParseError = ParseErrorBundle Text Void

-- ---------------------------------------------------------------------------
-- Whitespace & Helpers
-- ---------------------------------------------------------------------------

-- | Skip whitespace and ;; comments.
sc :: Parser ()
sc = L.space space1 (L.skipLineComment ";;") empty

-- | Lexeme: parse then skip trailing whitespace.
lexeme' :: Parser a -> Parser a
lexeme' = L.lexeme sc

-- | Symbol: parse a specific string then skip whitespace.
symbol :: Text -> Parser Text
symbol = L.symbol sc

-- | Parse the ARROW token: ASCII @->@ or Unicode @\x2192@ (U+2192).
-- Both map to the same AST position; canonical output uses @->@.
pArrowSym :: Parser ()
pArrowSym = sc *> (() <$ choice [string "->", string "\x2192"]) <* sc

-- | Parse something wrapped in parentheses.
parens :: Parser a -> Parser a
parens = between (symbol "(") (symbol ")")

-- | Parse something wrapped in brackets.
brackets :: Parser a -> Parser a
brackets = between (symbol "[") (symbol "]")

-- ---------------------------------------------------------------------------
-- Top-Level Entry Points
-- ---------------------------------------------------------------------------

-- | Parse a complete LLMLL module.
parseModule :: GrammarMode -> FilePath -> Text -> Either ParseError Module
parseModule mode fp = parse (sc *> pModule mode <* eof) fp

-- | Parse a list of top-level statements (for files without a module wrapper).
parseStatements :: GrammarMode -> FilePath -> Text -> Either ParseError [Statement]
parseStatements mode fp = parse (sc *> many (pStatement mode) <* eof) fp

-- | Unified top-level parser: accepts both bare statements and files that
-- begin with an optional @(module Name imports body)@ wrapper (single-file
-- model, v0.1.1 limitation — see LLMLL.md §8).
--
-- When a @(module ...)@ form is detected the module name is discarded and
-- its body statements are returned as flat top-level statements.  Multiple
-- @(module ...)@ forms in one file are also allowed (rare but harmless) —
-- all their bodies are concatenated.
--
-- @(import ...)@ at top level (inside or outside a module block) is parsed
-- as an 'SImport' node; capability enforcement is deferred to v0.2.
parseTopLevel :: GrammarMode -> FilePath -> Text -> Either ParseError [Statement]
parseTopLevel mode fp = parse (sc *> (concat <$> many (pTopLevelItem mode)) <* eof) fp

-- | Parse a single expression (for testing/REPL).
parseExpr :: FilePath -> Text -> Either ParseError Expr
parseExpr fp = parse (sc *> pExpr <* eof) fp

-- ---------------------------------------------------------------------------
-- Top-Level Items (unified: statements + optional module wrappers)
-- ---------------------------------------------------------------------------

-- | One top-level item expands to zero or more statements.
-- A @(module Name imports body)@ form is flattened into its imports + body.
-- Any other form is a single statement.
pTopLevelItem :: GrammarMode -> Parser [Statement]
pTopLevelItem mode = pModuleFlattened mode <|> (pure <$> pStatement mode)

-- | Parse @(module Name [imports...] [open/export...] [statements...])@ and return
-- its contents as a flat list of statements.  The module name is
-- ignored (single-file model).  Imports become 'SImport' nodes.
-- v0.2: open/export declarations are also accepted before body statements.
pModuleFlattened :: GrammarMode -> Parser [Statement]
pModuleFlattened mode = do
  _ <- try (symbol "(" *> symbol "module")
  _ <- pIdent          -- module name: recorded but not used in single-file model
  imports <- many (try pImportStmt)
  opens   <- many (try pOpenDecl <|> try pExportDecl)
  body    <- many (pStatement mode)
  _ <- symbol ")"
  pure (imports ++ opens ++ body)

-- ---------------------------------------------------------------------------
-- Module (full module form, used by parseModule)
-- ---------------------------------------------------------------------------

pModule :: GrammarMode -> Parser Module
pModule mode = parens $ do
  _ <- symbol "module"
  name <- pIdent
  imports <- many (try pImportStmt)
  body <- many (pStatement mode)
  pure $ Module name (map extractImport imports) body
  where
    extractImport (SImport i) = i
    extractImport _           = error "impossible: non-import in import position"

-- ---------------------------------------------------------------------------
-- Statements
-- ---------------------------------------------------------------------------

pStatement :: GrammarMode -> Parser Statement
pStatement mode = choice $
  (case mode of
    GrammarCoreInversion -> [pDef, pDefShell]
    GrammarLegacy        -> [pLetrec]) ++
  [ pDefLogicRemoved
  , pDefInvariant
  , pDefMain
  , pDefInterface
  , pTypeDef
  , pCheckBlock
  , pGenDecl
  , pImportStmt
  , pOpenDecl
  , pExportDecl
  , pTrustDecl
  , pWeaknessOkDecl
  , SExpr <$> pExpr
  ]

-- | v0.12.1: 'def-logic' was removed under all grammar modes (no auto-rewrite,
-- no escape valve — see @docs/design/core-shell-inversion-proposal.md@ Rev 4).
-- The keyword is recognised here only to emit a clear diagnostic instead of a
-- generic "unexpected token" parse error; it fires in both 'GrammarLegacy' and
-- 'GrammarCoreInversion' because it lives in the shared tail of 'pStatement'.
pDefLogicRemoved :: Parser Statement
pDefLogicRemoved = do
  _ <- try (symbol "(" *> symbol "def-logic")
  fail $ "removed-construct: 'def-logic' was removed in v0.12.1 and is "
      ++ "rejected under all grammar modes (no auto-rewrite); use 'def' for "
      ++ "strict-core or 'def-shell' for permissive"

-- | v0.12.1: Parse (def-invariant name [x: type] body) — the S-expression
-- surface form for 'SDefInvariant' (LLMLL.md §11.4/§12 grammar:
-- @def-invariant = "(" "def-invariant" IDENT "[" typed-param "]" expr ")"@).
-- Mirrors 'LLMLL.ParserJSON.parseDefInvariant', the pre-existing JSON-AST
-- reference implementation: single typed-param (not a param list), no
-- return-type/pre/post clauses (Contract is all-Nothing, matching the
-- verification semantics of 'SDefShell'/'SDefLogic' — Phase 2b, no obligations).
pDefInvariant :: Parser Statement
pDefInvariant = do
  _ <- try (symbol "(" *> symbol "def-invariant")
  name  <- pBinderIdent "function"
  param <- brackets pTypedParam
  body  <- pExpr
  _ <- symbol ")"
  pure $ SDefInvariant name [param] Nothing (Contract Nothing Nothing Nothing Nothing Nothing [] []) body

-- | Parse (letrec name [params] :decreases measure body)
-- Introduces an explicitly recursive function with a termination measure.
-- The :decreases expression must be integer-valued and must strictly decrease
-- in each recursive call (QF linear arithmetic, for LH verification in D4).
pLetrec :: Parser Statement
pLetrec = do
  _ <- try (symbol "(" *> symbol "letrec")
  name    <- pBinderIdent "function"
  pTypeParamsRefused "letrec" name
  params  <- brackets (many pDefParam)
  preClauses <- many (try pPreClause)
  -- SRC-CONJ-1: post accepts multiple clauses, symmetric with pre.
  postClauses <- many (try pPostClause)
  mEntropy <- optional (try pSpecEntropyClause)
  dec     <- symbol ":decreases" *> pExpr
  body    <- pExpr
  _       <- symbol ")"
  let (mPre, mPreSrc, preCls) = foldClauses preClauses
      (mPost, mPostSrc, postCls) = foldClauses postClauses
  pure $ SLetrec name params Nothing (Contract mPre mPreSrc mPost mPostSrc mEntropy preCls postCls) dec body

-- | LT-INV (v0.11): Parse (def name [params] (pre ...) (post ...) body) — strict-core.
-- Uses notFollowedBy (char '-') so that (def-logic), (def-shell), (def-main),
-- (def-interface) are not consumed as (def ...) with a leading '-'.
pDef :: Parser Statement
pDef = do
  _ <- try (symbol "(" *>
            lexeme' (string "def" <* notFollowedBy (char '-' <|> alphaNumChar <|> char '_')))
  name <- pBinderIdent "function"
  pTypeParamsRefused "def" name
  params <- brackets (many pDefParam)
  -- DEF-RET (v0.13.x): optional return-type annotation after the param brackets,
  -- before contract clauses. Absent → Nothing (inferred), byte-identical to pre-DEF-RET.
  mRet <- optional (try (pArrowSym *> pType))
  preClauses <- many (try pPreClause)
  -- SRC-CONJ-1: post accepts multiple clauses, symmetric with pre.
  postClauses <- many (try pPostClause)
  mEntropy <- optional (try pSpecEntropyClause)
  body <- pExpr
  _ <- symbol ")"
  let (mPre, mPreSrc, preCls) = foldClauses preClauses
      (mPost, mPostSrc, postCls) = foldClauses postClauses
  pure $ SDef name params mRet (Contract mPre mPreSrc mPost mPostSrc mEntropy preCls postCls) body

-- | LT-INV (v0.11): Parse (def-shell name [params] (pre ...) (post ...) body) — permissive.
-- GENERICS-1: an optional @:type-params [entry…]@ clause sits between the name
-- and the param brackets; 'bindTypeParams' then scopes it over the definition.
pDefShell :: Parser Statement
pDefShell = do
  _ <- try (symbol "(" *> symbol "def-shell")
  name <- pBinderIdent "function"
  tps <- option [] pTypeParamsClause
  params <- brackets (many pDefParam)
  -- DEF-RET (v0.13.x): optional return-type annotation (see pDef).
  mRet <- optional (try (pArrowSym *> pType))
  preClauses <- many (try pPreClause)
  -- SRC-CONJ-1: post accepts multiple clauses, symmetric with pre.
  postClauses <- many (try pPostClause)
  mEntropy <- optional (try pSpecEntropyClause)
  -- REC-DESCENT (v0.14.24): optional termination-measure clause, def-shell only.
  mDecreases <- optional (try pDecreasesClause)
  body <- pExpr
  _ <- symbol ")"
  let (mPre, mPreSrc, preCls) = foldClauses preClauses
      (mPost, mPostSrc, postCls) = foldClauses postClauses
  pure $ bindTypeParams $
    SDefShell name params mRet (Contract mPre mPreSrc mPost mPostSrc mEntropy preCls postCls) body (maybe [] id mDecreases) tps

-- | GENERICS-1: @:type-params [a (k ord) …]@. An entry is a bare name or
-- @(name eq|ord|key)@.
pTypeParamsClause :: Parser [(Name, Maybe TyConstraint)]
pTypeParamsClause = do
  _ <- try (symbol ":type-params")
  brackets (many pEntry)
  where
    pEntry = (parens $ do
                n <- pBinderIdent "type parameter"
                c <- pIdent
                case parseTyConstraint c of
                  Just k  -> pure (n, Just k)
                  Nothing -> fail $ "type parameter '" ++ T.unpack n
                                 ++ "': unknown constraint '" ++ T.unpack c
                                 ++ "' (expected eq, ord or key)")
             <|> ((\n -> (n, Nothing)) <$> pBinderIdent "type parameter")

-- | GENERICS-1: a @:type-params@ clause on any form but @def-shell@ is refused
-- with @type-params-not-supported@, as 'pDefLogicRemoved' refuses def-logic:
-- recognised only to say why, instead of a generic parse error.
pTypeParamsRefused :: Text -> Name -> Parser ()
pTypeParamsRefused form name = do
  found <- optional (try (lookAhead (symbol ":type-params")))
  case found of
    Nothing -> pure ()
    Just _  -> fail (T.unpack (typeParamsNotSupportedMessage form name))

-- | A def-logic param is either a typed binding (name: type) or a bare name.
-- Bare names are given a wildcard type to unblock parsing; type inference is v0.2.
pDefParam :: Parser (Name, Type)
pDefParam = do
  n <- pBinderIdent "parameter"
  (do _ <- symbol ":"
      ty <- pType
      pure (n, ty)) <|> pure (n, TCustom "_")

-- | Parse (def-interface Name [fn-sig ...] [:laws [(for-all ...) ...]])
pDefInterface :: Parser Statement
pDefInterface = do
  _ <- try (symbol "(" *> symbol "def-interface")
  name <- pBinderIdent "interface"
  pTypeParamsRefused "def-interface" name
  fns <- many (try pInterfaceFn)
  laws <- option [] pLawsClause
  _ <- symbol ")"
  pure $ SDefInterface name fns laws

-- | Parse :laws [(for-all [...] body) ...]
pLawsClause :: Parser [Property]
pLawsClause = do
  _ <- symbol ":laws"
  brackets (many pLawForAll)

-- | Parse a single law: (for-all [bindings] body) or (∀ [bindings] body)
pLawForAll :: Parser Property
pLawForAll = parens $ do
  _ <- try (symbol "for-all") <|> (T.singleton <$> char '\x2200' <* sc)
  bindings <- brackets (many pTypedParam)
  body <- pExpr
  pure $ Property "" bindings body []

-- | Parse a function signature in a def-interface:
--   [name (fn [arg-types] -> ret-type)]
pInterfaceFn :: Parser (Name, Type)
pInterfaceFn = brackets $ do
  name <- pBinderIdent "interface method"
  ty <- pFnType
  pure (name, ty)

-- | Parse (fn [arg-types] -> ret-type)  or  (fn [arg-types] → ret-type)
-- Accepts both bare types [string int] and named params [name: string x: int]
pFnType :: Parser Type
pFnType = parens $ do
  _ <- try (symbol "fn") <|> (T.singleton <$> char '\x03BB' <* sc)  -- fn or λ
  args <- brackets (many pFnParam)
  pArrowSym
  ret <- pType
  pure $ TFn args ret
  where
    -- Try named param first (name: type), fall back to bare type
    pFnParam = try (do
      _ <- pBinderIdent "parameter"
      _ <- symbol ":"
      pType) <|> pType

-- | Parse (type Name definition)
pTypeDef :: Parser Statement
pTypeDef = do
  _ <- try (symbol "(" *> symbol "type")
  name <- pBinderIdent "type"
  pTypeParamsRefused "type" name
  body <- pTypeBody
  _ <- symbol ")"
  pure $ STypeDef name body

-- | Parse the body of a type definition.
pTypeBody :: Parser Type
pTypeBody = choice
  [ try pWhereType   -- (where [x: base] constraint)
  , try pSumTypeMultiArm     -- (| Ctor1 Payload) (| Ctor2 Payload) ...
  , pType
  ]

-- | Parse dependent/where type: (where [x: base] constraint)
pWhereType :: Parser Type
pWhereType = parens $ do
  _ <- symbol "where"
  (bindName, baseTy) <- brackets pTypedParam
  constraint <- pExpr
  pure $ TDependent bindName baseTy constraint

-- | Parse one ADT arm: (| ConstructorName [PayloadType])
--   e.g.  (| StartGame Word)   or   (| Guess Letter)
pSumArm :: Parser (Name, Maybe Type)
pSumArm = parens $ do
  _ <- symbol "|"
  ctor <- pBinderIdent "constructor"
  payload <- optional pType
  pure (ctor, payload)

-- | Parse a sum type with one or more (| Ctor Payload) arms.
-- The arms are direct children of the enclosing (type ...) parens,
-- so we do NOT wrap this in another parens call.
pSumTypeMultiArm :: Parser Type
pSumTypeMultiArm = do
  arms <- some (try pSumArm)
  pure $ TSumType arms

-- | Parse (check "description" [:subject f | :subjects [f g …]] (for-all [...] body))
--
-- OBLIG-PBT-4: optional ':subject f' (sugar for ':subjects [f]') or
-- ':subjects [f₁ … fₖ]' keyword metadata appears between the description
-- and the for-all. Names are deduplicated; empty ':subjects []' is rejected
-- with a parse error (proposal §11.1 S6). Absence of the keyword keeps the
-- v0.10.5 head-position-scan behavior at the writeback site.
pCheckBlock :: Parser Statement
pCheckBlock = do
  _ <- try (symbol "(" *> symbol "check")
  desc <- pStringLiteral
  subjects <- pCheckSubjects
  prop <- pForAll
  _ <- symbol ")"
  pure $ SCheck (Property desc (propBindings prop) (propBody prop) subjects)

-- | Parse the optional ':subject f' / ':subjects [f g …]' keyword on a check
-- block. Returns @[]@ when absent. Dedupes; rejects an empty list.
pCheckSubjects :: Parser [Name]
pCheckSubjects =
      -- ':subjects' must be tried before ':subject' (longest-match — the
      -- former is a prefix of the latter at the byte level).
      try (do _ <- symbol ":subjects"
              ns <- brackets (many pIdent)
              if null ns
                then fail "(check :subjects []) must declare ≥1 subject"
                else pure (dedupeNames ns))
  <|> try (do _ <- symbol ":subject"
              n <- pIdent
              pure [n])
  <|> pure []
  where
    dedupeNames = foldr (\n acc -> if n `elem` acc then acc else n : acc) []

-- | Parse (gen TypeName generator-expr)
-- Introduces a custom PBT generator for a named type (LLMLL v0.1.1 §5.2).
-- Represented as a top-level SExpr since Statement doesn't have a GenDecl arm yet.
pGenDecl :: Parser Statement
pGenDecl = do
  _ <- try (symbol "(" *> symbol "gen")
  _typeName <- pIdent
  genExpr <- pExpr
  _ <- symbol ")"
  pure $ SExpr genExpr  -- store the generator expression; type index deferred to v0.2

-- | Parse (for-all [bindings] body) or (∀ [bindings] body)
pForAll :: Parser Property
pForAll = parens $ do
  _ <- try (symbol "for-all") <|> (T.singleton <$> char '\x2200' <* sc)  -- for-all or ∀
  bindings <- brackets (many pTypedParam)
  body <- pExpr
  pure $ Property "" bindings body []

-- | Parse an import statement.
-- (import foo.bar.baz)
-- (import foo.bar.baz (interface [...]))
-- (import foo.bar.baz (capability ...))
pImportStmt :: Parser Statement
pImportStmt = do
  pos <- getSourcePos
  _ <- try (symbol "(" *> symbol "import")
  path <- pDottedIdent
  iface <- optional (try pInterfaceSpec)
  cap <- optional (try pCapabilitySpec)
  _ <- symbol ")"
  -- FFI-TIER1-1: record where the import is, for the LINE pragmas codegen
  -- puts on a haskell.* interface binding.
  pure $ SImport (ImportAt path iface cap (Just (sourceName pos, unPos (sourceLine pos))))

-- | Parse (open foo.bar) or (open foo.bar (f g h)) — v0.2.
-- Pulls all or named exports of a module into the current bare scope.
pOpenDecl :: Parser Statement
pOpenDecl = do
  _ <- try (symbol "(" *> symbol "open")
  path <- splitDotted <$> pDottedIdent
  names <- optional (parens (many pIdent))
  _ <- symbol ")"
  pure $ SOpen path names

-- | Parse (export f g h) — v0.2.
-- Restricts which top-level names are visible to importers.
pExportDecl :: Parser Statement
pExportDecl = do
  _ <- try (symbol "(" *> symbol "export")
  names <- many pIdent
  _ <- symbol ")"
  pure $ SExport names

-- | Parse (trust foo.bar.baz :level proven|tested|asserted) — v0.3.
-- Acknowledges an unproven contract from an imported function.
pTrustDecl :: Parser Statement
pTrustDecl = do
  _ <- try (symbol "(" *> symbol "trust")
  target <- pDottedIdent
  _ <- symbol ":level"
  level <- pTrustLevel
  _ <- symbol ")"
  pure $ STrust target level

-- | Parse (weakness-ok name "reason") — v0.6.
-- Suppresses weakness warnings for the named function, requiring a non-empty reason.
pWeaknessOkDecl :: Parser Statement
pWeaknessOkDecl = do
  _ <- try (symbol "(" *> symbol "weakness-ok")
  name <- pIdent
  reason <- pStringLiteral
  when (T.null reason) $
    fail "weakness-ok requires a non-empty reason string"
  _ <- symbol ")"
  pure $ SWeaknessOk name reason

-- | Parse a trust level keyword.
pTrustLevel :: Parser DisplayLevel
pTrustLevel = choice
  -- TRUST-CC-1: 'contract-checked' was retired as a trust level. It is matched
  -- here only to give a named error instead of a bare "unexpected token": an
  -- agent that read the pre-retirement spec will still write it.
  [ try (symbol "contract-checked")
      *> fail "trust level 'contract-checked' was retired (TRUST-CC-1); \
              \a body that leaves the fragment reports 'asserted' plus a \
              \body_fallback marker on the trust report"
  -- TRUST-LEVEL-FLOOR-1: a declaration silences a gap only while the evidence
  -- covers the declared level, and a verified clause has no gap to silence.
  , try (symbol "verified") *> fail trustVerifiedRejected
  , DLTested 0           <$ symbol "tested"
  , DLAsserted           <$ symbol "asserted"
  ]

-- | Split a dotted Text identifier into a module path.
splitDotted :: Text -> [Text]
splitDotted = T.splitOn "."

-- | Parse (def-main :mode console|cli :init expr :step expr ...)
--
-- MODE-HTTP-1: @:mode http@ is a parse error that names HTTP-SERVE-1.
--
-- PROC-BOUNDARY-1: @:status@ is appended LAST, keeping the existing
-- fixed-order discipline every other field already has (each @optional@ below
-- is sequential, so @:on-done@ before @:done?@ has never parsed either). A
-- program writing @:status@ ahead of @:on-done@ is rejected the same way and
-- for the same reason.
pDefMain :: Parser Statement
pDefMain = do
  _ <- try (symbol "(" *> symbol "def-main")
  mode    <- pModeKeyword *> pEntryMode
  initE   <- optional (symbol ":init"    *> pExpr)
  stepE   <- symbol ":step"              *> pExpr
  doneE   <- optional (symbol ":done?"   *> pExpr)
  onDoneE <- optional (symbol ":on-done" *> pExpr)
  statusE <- optional (symbol ":status"  *> pExpr)
  _       <- symbol ")"
  pure $ SDefMain mode initE stepE doneE onDoneE statusE
  where
    pModeKeyword = symbol ":mode"

-- | Parse the mode keyword after `:mode`.
--
-- MODE-HTTP-1: @http@ is matched only to reject it with a hint. The old
-- harness was an @error@ stub, so no program could have depended on it.
pEntryMode :: Parser EntryMode
pEntryMode = choice
  [ ModeConsole <$ symbol "console"
  , ModeCli     <$ symbol "cli"
  , symbol "http" *> fail (T.unpack modeHttpRetiredMessage)
  ]

pInterfaceSpec :: Parser [(Name, Type)]
pInterfaceSpec = parens $ do
  _ <- symbol "interface"
  brackets (many pInterfaceFn)

pCapabilitySpec :: Parser Capability
pCapabilitySpec = parens $ do
  _ <- symbol "capability"
  kind <- pCapKind
  target <- option "" (pStringLiteral <|> (T.pack . show <$> pIntLit) <|> pIdent)
  det <- option False pDeterministicFlag
  pure $ Capability kind target det

pCapKind :: Parser CapabilityKind
pCapKind = choice
  [ CapReadWrite     <$ try (symbol "read-write")
  , CapRead          <$ try (symbol "read")
  , CapWrite         <$ try (symbol "write")
  , CapNetConnect    <$ try (symbol "connect")
  , CapNetServe      <$ try (symbol "serve")
  , CapHttpPost      <$ try (symbol "post")
  , CapRandomGet     <$ try (symbol "get-bytes")  -- longest-match-first: must precede "get"
  , CapHttpGet       <$ try (symbol "get")
  , CapClockMonotonic <$ try (symbol "monotonic-read")
  , CapCustom <$> pIdent
  ]

pDeterministicFlag :: Parser Bool
pDeterministicFlag = do
  _ <- symbol ":deterministic"
  (True <$ symbol "true") <|> (False <$ symbol "false")

-- ---------------------------------------------------------------------------
-- Contracts
-- ---------------------------------------------------------------------------

-- | SRC-CONJ-1: fold authored clause pairs into the scalar contract view plus
-- the per-conjunct provenance list. 0 or 1 clause keeps the legacy shape
-- (scalar source, empty list); >= 2 clauses left-and-fold the exprs and RETAIN
-- each clause's :source as a 'ProvClause' (previously dropped as "ambiguous
-- provenance", LLMLL.md §4.6). The fold order is the author order; RFC-COV-1
-- and the trust report's pre_sources/post_sources arrays index against it.
-- The join is the operator node @primOp BAnd@, as a written @(and a b)@ is: an
-- application of @and@ would be a call of a parameter of that name
-- (ADV11-CLAUSE-FOLD-AND).
foldClauses :: [(Expr, Maybe Text)] -> (Maybe Expr, Maybe Text, [ProvClause])
foldClauses []       = (Nothing, Nothing, [])
foldClauses [(p, s)] = (Just p, s, [])
foldClauses ps       = ( Just (foldl1 (\a b -> primOp BAnd [a, b]) (map fst ps))
                       , Nothing
                       , map (uncurry ProvClause) ps )

-- | Parse (pre expr) or (pre expr :source "...").
-- v0.6: optional :source annotation for per-clause provenance.
pPreClause :: Parser (Expr, Maybe Text)
pPreClause = parens $ do
  _ <- symbol "pre"
  expr <- pExpr
  src <- optional (try $ symbol ":source" *> pStringLiteral)
  pure (expr, src)

-- | Parse (post expr) or (post expr :source "...").
-- v0.6: optional :source annotation for per-clause provenance.
pPostClause :: Parser (Expr, Maybe Text)
pPostClause = parens $ do
  _ <- symbol "post"
  expr <- pExpr
  src <- optional (try $ symbol ":source" *> pStringLiteral)
  pure (expr, src)

-- | Parse (decreases e1 e2 … ek) — REC-DESCENT (v0.14.24), def-shell only.
-- A list of one or more int-valued termination measures over the params. v1
-- discharges only the k=1 case; k>1 rides through the surface (W-DECREASES-LEX
-- in a later phase). Phase 1 parses + round-trips only, no obligation.
pDecreasesClause :: Parser [Expr]
pDecreasesClause = parens $ do
  _ <- symbol "decreases"
  some pExpr

-- | Parse (spec-entropy :strict | :intentional | :unknown) — LT-CDP (v0.11).
-- Per `contract-discriminative-power-proposal.md` §3, the clause sits at the
-- same syntactic level as `pre` and `post` inside `def-logic` / `letrec`. The
-- value is the author's intent annotation; unknown labels are a parse error.
pSpecEntropyClause :: Parser SpecEntropy
pSpecEntropyClause = parens $ do
  _ <- symbol "spec-entropy"
  choice
    [ SpecEntropyStrict      <$ symbol ":strict"
    , SpecEntropyIntentional <$ symbol ":intentional"
    , SpecEntropyUnknown     <$ symbol ":unknown"
    ]

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------

pType :: Parser Type
pType = choice
  [ try pPairType   -- Phase 2c: (T1, T2) pair-type in parameter positions
  , TInt      <$ symbol "int"
  , TFloat    <$ symbol "float"
  , TString   <$ symbol "string"
  , TBool     <$ symbol "bool"
  , TUnit     <$ symbol "unit"
  , try pBytesType
  , try pBytesUnsizedType
  , try pListType
  , try pMapType
  , try pResultType
  , try pPromiseType
  , try pFnType
  , try pWhereType
  , try pHsMaybeType
  , resolveNamedType <$> pIdent
  ]

-- | FFI-CONV-1 (D10): @hs-maybe[T]@, a boundary type valid only inside a
-- haskell.* interface entry (the checker refuses it elsewhere). Encoded as
-- @Result[T, hs-maybe]@; the checker lowers it to @Result[T, unit]@.
pHsMaybeType :: Parser Type
pHsMaybeType = do
  _ <- symbol "hs-maybe"
  t <- brackets pType
  pure (TResult t (TCustom "hs-maybe"))

-- | Resolve well-known type names to their built-in constructors.
-- Anything not in this list stays as TCustom.
-- If a new built-in type constructor is added to the Type ADT with a
-- typeLabel that could collide with TCustom, extend this function.
resolveNamedType :: Text -> Type
resolveNamedType "DelegationError" = TDelegationError
resolveNamedType n                 = TCustom n

-- | Phase 2c: parse pair-type (T1, T2) in type position into TPair T1 T2.
-- PR 2 fix: was producing TResult (unsound); now correctly produces TPair.
pPairType :: Parser Type
pPairType = do
  _ <- try (lookAhead (symbol "("))
  parens $ do
    t1 <- pType
    _  <- symbol ","
    t2 <- pType
    pure (TPair t1 t2)

-- | BYTES-LEN-RANGE-1 (int-index-wrap-1-proposal D4). The length is read as an
-- unbounded Integer and must lie in [0, 2^63 - 1] before it is narrowed to the
-- Int that 'TBytes' carries. The narrowing used to come first, so
-- bytes[9223372036854775808] became TBytes (-2^63): the verifier then held
-- bytesLen(r) = -2^63 beside bytesLen(r) >= 0, and every goal discharged (a
-- false `verified`). bytes[2^64 + 3] read as bytes[3].
--
-- A length out of range is REGISTERED as a delayed parse error (the
-- FLOAT-LIT-1 mechanism), so an enclosing 'try' cannot swallow it, and parsing
-- continues with bytes[0]. The message begins "bytes-length-range:", which
-- 'LLMLL.Diagnostic.megaparsecToDiagnostic' turns into the diagnostic kind.
-- 'pIntLit' reads no sign, so only the upper bound can fail here.
pBytesType :: Parser Type
pBytesType = do
  _ <- symbol "bytes"
  o <- getOffset
  n <- brackets pIntLit
  if not (bytesLengthInRange n)
    then do
      end <- getOffset
      setOffset o
      registerFancyFailure (Set.singleton (ErrorFail (T.unpack (bytesLengthRangeMessage (T.pack (show n))))))
      setOffset end
      pure (TBytes 0)
    else pure (TBytes (fromInteger n))

-- | BYTES-UNSIZED-1: the bare word @bytes@ is the unsized byte type. It comes
-- after 'pBytesType', so @bytes[4]@ (and @bytes [4]@) keep their meaning, and
-- it must not be followed by an identifier character or @[@: without that
-- boundary a user type such as @bytes-buf@ would split into @bytes@ and a
-- stray @-buf@. The identifier characters are those of 'pIdent'.
pBytesUnsizedType :: Parser Type
pBytesUnsizedType =
  TBytesU <$ lexeme' (string "bytes" <* notFollowedBy (alphaNumChar <|> oneOf ("-_?.[" :: String)))

pListType :: Parser Type
pListType = do
  _ <- symbol "list"
  TList <$> brackets pType

pMapType :: Parser Type
pMapType = do
  _ <- symbol "map"
  brackets $ do
    k <- pType
    _ <- optional (symbol ",")
    TMap k <$> pType

pResultType :: Parser Type
pResultType = do
  _ <- symbol "Result"
  brackets $ do
    t <- pType
    _ <- optional (symbol ",")
    TResult t <$> pType

pPromiseType :: Parser Type
pPromiseType = do
  _ <- symbol "Promise"
  TPromise <$> brackets pType

-- ---------------------------------------------------------------------------
-- Expressions
-- ---------------------------------------------------------------------------

pExpr :: Parser Expr
pExpr = choice
  [ try pLetExpr
  , try pCondExpr      -- (cond [c1 e1] [c2 e2] [_ fallback]) sugar
  , try pIfExpr
  , try pMatchExpr
  , try pFnExpr        -- (fn [params] body) lambda in expression position
  , try pPairExpr
  , try pAwaitExpr
  , try pDoExpr
  , try pHoleExpr
  , try pListLitExpr   -- [expr ...] list literal in expression position
  , try pSExprApp     -- (func args...)
  , pAtom
  ]

-- | Parse a list literal in expression position: [expr expr ...]
-- Desugars to foldr list-prepend (list-empty) — same as lit-list in JSON-AST.
-- Empty [] desugars to (list-empty).
pListLitExpr :: Parser Expr
pListLitExpr = do
  items <- brackets (many (try pExpr))
  pure $ foldr (\item acc -> EApp "list-prepend" [item, acc])
               (EApp "list-empty" [])
               items

-- | Parse (fn [typed-params] body) or (fn [typed-params] -> ret-type body)
-- Anonymous function / lambda expression.
-- The -> ret-type annotation is optional; we only parse it if '->' is present.
pFnExpr :: Parser Expr
pFnExpr = parens $ do
  _ <- try (symbol "fn") <|> (T.singleton <$> char '\x03BB' <* sc)  -- fn or λ
  params <- brackets (many pDefParam)
  _ <- optional (try (pArrowSym *> pType))  -- only consume type when -> present
  body <- pExpr
  pure $ ELambda params body

-- | Parse (let [bindings] body)
pLetExpr :: Parser Expr
pLetExpr = parens $ do
  _ <- symbol "let"
  bindings <- brackets (many pLetBinding)
  body <- pExpr
  pure $ ELet bindings body

pLetBinding :: Parser (Pattern, Maybe Type, Expr)
pLetBinding =
  -- v0.1.2 canonical: (pattern expr)
  (parens $ do
    pat  <- pPattern
    val  <- pExpr
    pure (pat, Nothing, val))
  -- v0.1.1 legacy: [pattern expr]  (kept for backward compatibility)
  <|> (brackets $ do
    pat  <- pPattern
    val  <- pExpr
    pure (pat, Nothing, val))
  -- Note: type annotations on let bindings could be added later

-- | Parse (if cond then else)
pIfExpr :: Parser Expr
pIfExpr = parens $ do
  _ <- symbol "if"
  cond  <- pExpr
  thenE <- pExpr
  elseE <- pExpr <?> "else branch (if requires exactly 3 sub-expressions: condition, then, else)"
  pure $ EIf cond thenE elseE

-- | Parse (cond [cond1 expr1] [cond2 expr2] ... [_ fallback])
-- Desugars to nested (if cond1 expr1 (if cond2 expr2 ... fallback)).
-- The final arm can use _ as a wildcard (always matched as true fallback).
pCondExpr :: Parser Expr
pCondExpr = parens $ do
  _ <- symbol "cond"
  arms <- some (brackets $ (,) <$> pExpr <*> pExpr)
  pure $ foldr desugarArm (ELit (LitBool False)) arms
  where
    desugarArm (cond, body) rest =
      case cond of
        EVar "_"  -> body            -- wildcard arm: always taken, ignore rest
        _         -> EIf cond body rest

-- | Parse (match expr [patterns])
pMatchExpr :: Parser Expr
pMatchExpr = parens $ do
  _ <- symbol "match"
  expr <- pExpr
  cases <- some pMatchCase
  pure $ EMatch expr cases

pMatchCase :: Parser (Pattern, Expr)
pMatchCase = parens $ do
  pat <- pPattern
  body <- pExpr
  pure (pat, body)

-- | Parse pattern in match arm.
-- Handles:
--   (Ctor var1 var2)  — constructor pattern with arguments, wrapped in parens
--   _                 — wildcard
--   literal           — literal
--   ident             — variable binding
pPattern :: Parser Pattern
pPattern = choice
  [ try $ do     -- standalone _ wildcard (not followed by ident chars)
      _ <- char '_'
      notFollowedBy (alphaNumChar <|> char '-' <|> char '_')
      sc
      pure PWildcard
  , try $ parens $ do   -- (pair p1 p2) — pair is reserved, handle before general ctor
      _ <- symbol "pair"
      p1 <- pPattern
      p2 <- pPattern
      pure $ PConstructor "pair" [p1, p2]
  , try $ parens $ do   -- (Ctor arg1 arg2 ...) constructor pattern
      name <- pIdent
      args <- many pPattern
      pure $ PConstructor name args
  , PLiteral <$> pLiteral
  , PVar <$> pBinderIdent "binder"     -- also matches _foo as a single named binder
  ]

-- | Parse (pair a b)
pPairExpr :: Parser Expr
pPairExpr = parens $ do
  _ <- symbol "pair"
  a <- pExpr
  EPair a <$> pExpr

-- | Parse (await expr)
pAwaitExpr :: Parser Expr
pAwaitExpr = parens $ do
  _ <- symbol "await"
  EAwait <$> pExpr

-- | Parse (do [name <- expr] ... final-expr)
-- The "do" head must be a whole token: require a word boundary so a call to a
-- user function whose name merely starts with "do" (e.g. 'double', 'done') is
-- NOT mis-lexed as a do-block with the remainder as an identifier.
pDoExpr :: Parser Expr
pDoExpr = parens $ do
  _ <- lexeme' (try (string "do" <* notFollowedBy (alphaNumChar <|> char '-' <|> char '_')))
  steps <- some pDoStep
  pure $ EDo steps

-- | DISCARD-1: the optional @:discard@ marker rides the bracketed form only.
-- A bare (unbracketed) step cannot carry it, which costs nothing: a step that
-- wants to discard its command and does not need the state binding writes
-- @[_ <- e :discard]@. 'pIdent' already accepts @_@ as a leading character
-- (see its definition), so that surface needs no lexer change.
pDoStep :: Parser DoStep
pDoStep = try pDoBind <|> (\e -> DoStep Nothing e False) <$> pExpr
  where
    pDoBind = brackets $ do
      name <- pBinderIdent "binder"
      _ <- symbol "<-"
      e <- pExpr
      dsc <- option False (True <$ symbol ":discard")
      pure (DoStep (Just name) e dsc)

-- | Parse hole expressions.
pHoleExpr :: Parser Expr
pHoleExpr = choice
  [ try pDelegateHole
  , try pDelegateAsyncHole
  , try pScaffoldHole
  , try pChooseHole
  , try pRequestCapHole
  , try pProofRequiredParensHole  -- LT-PPR: predicate-carrying form, before bare form
  , try pProofRequiredHole        -- D3: bare form, must come before pNamedHole
  , pNamedHole
  ]

-- | Parse (?proof-required :reason "tag" pred-expr) — LT-PPR predicate-carrying form.
pProofRequiredParensHole :: Parser Expr
pProofRequiredParensHole = parens $ do
  _ <- symbol "?proof-required"
  reason <- option "manual" (symbol ":reason" *> pStringLiteral)
  pred <- pExpr
  pure $ EHole (HProofRequired reason (Just pred))

-- | Parse ?proof-required (D3 manual proof obligation marker, bare leaf form).
pProofRequiredHole :: Parser Expr
pProofRequiredHole = do
  _ <- string "?proof-required"
  sc
  pure $ EHole (HProofRequired "manual" Nothing)

pNamedHole :: Parser Expr
pNamedHole = do
  _ <- char '?'
  name <- T.pack <$> some (alphaNumChar <|> char '-' <|> char '_')
  sc
  pure $ EHole (HNamed name)

pChooseHole :: Parser Expr
pChooseHole = parens $ do
  _ <- symbol "?choose"
  opts <- many pIdent
  pure $ EHole (HChoose opts)

pRequestCapHole :: Parser Expr
pRequestCapHole = parens $ do
  _ <- symbol "?request-cap"
  cap <- pDottedIdent
  pure $ EHole (HRequestCap cap)

pScaffoldHole :: Parser Expr
pScaffoldHole = parens $ do
  _ <- symbol "?scaffold"
  template <- pIdent
  lang    <- optional (symbol ":language" *> pIdent)
  mods    <- option [] (symbol ":modules" *> brackets (many pIdent))
  style   <- optional (symbol ":style" *> pIdent)
  version <- optional (symbol ":version" *> pStringLiteral)
  pure $ EHole (HScaffold (ScaffoldSpec template lang mods style version))

pDelegateHole :: Parser Expr
pDelegateHole = parens $ do
  _ <- symbol "?delegate"
  agent <- pAgentRef
  desc <- pStringLiteral
  pArrowSym
  retTy <- pType
  onFail <- optional (try pOnFailure)
  pure $ EHole (HDelegate (DelegateSpec agent desc retTy onFail))

pDelegateAsyncHole :: Parser Expr
pDelegateAsyncHole = parens $ do
  _ <- symbol "?delegate-async"
  agent <- pAgentRef
  desc <- pStringLiteral
  pArrowSym
  retTy <- pType
  let raw = DelegateSpec agent desc retTy Nothing
  case normalizeAsyncDelegateSpec raw of
    Left err -> fail (T.unpack err)
    Right spec -> pure $ EHole (HDelegateAsync spec)

pOnFailure :: Parser Expr
pOnFailure = parens $ symbol "on-failure" *> pExpr

-- | Parse a general S-expression application: (func arg1 arg2 ...)
-- The head can be an identifier OR an operator symbol like >, >=, +, -, etc.
pSExprApp :: Parser Expr
pSExprApp = parens $ do
  func <- pFuncName
  args <- many pExpr
  if isOperator func
    then opNode func args
    -- Sugar: (string-concat a b c ...) with 3+ args → (string-concat-many [a, b, c, ...])
    -- Binary (string-concat a b) is untouched. See compiler-team-roadmap.md.
    else if func == "string-concat" && length args > 2
      then let listExpr = foldr (\item acc -> EApp "list-prepend" [item, acc])
                                (EApp "list-empty" [])
                                args
           in pure $ EApp "string-concat-many" [listExpr]
      else pure $ EApp func args

-- | Parse a function/operator name: either an identifier or an operator symbol.
-- Recognises both ASCII operators and their Unicode aliases (see LLMLL.md §2.4).
pFuncName :: Parser Name
pFuncName = lexeme' $ choice
  [ try (string "<=>") , try (string "=>")  -- IMPL-SUGAR: maximal munch before "<=" and single "="
  , try (string ">=") , try (string "<=") , try (string "!=") , try (string "->")
  -- ALIAS-LOWER-1: a Unicode alias is replaced by its ASCII name here, before
  -- the node is built, so both spellings give identical AST nodes (LLMLL.md
  -- §2.4) and no glyph reaches TypeCheck, emitted JSON-AST or checkout/patch.
  , ">="  <$ char '\x2265'  -- ≥
  , "<="  <$ char '\x2264'  -- ≤
  , "!="  <$ char '\x2260'  -- ≠
  , "and" <$ char '\x2227'  -- ∧
  , "or"  <$ char '\x2228'  -- ∨
  , "not" <$ char '\x00AC'  -- ¬
  , "=>"  <$ char '\x21D2'  -- ⇒
  , "<=>" <$ char '\x21D4'  -- ⇔
  , try (string "\x2192") -- →
  , T.singleton <$> oneOf ("><=+-*/" :: String)
  , do
      first <- letterChar <|> char '_'
      rest <- T.pack <$> many (alphaNumChar <|> char '-' <|> char '_' <|> char '?' <|> char '.')
      let ident = T.cons first rest
      if ident `elem` reservedWords
        then fail $ "reserved word " ++ T.unpack ident ++ " used as identifier"
        else pure ident
  ]

-- | NAME-RESOLVE-1 A1: the operator node of an 'isOperator' head. Every
-- 'isOperator' name is a builtin, so the lookup cannot miss; a miss would be a
-- table bug and is reported as a parse failure, never built by text.
opNode :: Name -> [Expr] -> Parser Expr
opNode func args = case builtinBySpelling func of
  Just b  -> pure (EPrim (PSource b) (PrimSrc FormOp func) args)
  Nothing -> fail ("internal: operator " ++ T.unpack func ++ " is not a builtin (NAME-RESOLVE-1)")

-- | REGEX-LOWER-1: this list must not name anything 'emitOp' cannot lower.
--
-- A name here becomes an operator node ('EPrim'), and CodegenHs.emitOp carries named lowerings
-- for ten operators and then a fallback that intercalates the operator name
-- LITERALLY between its arguments. That fallback is correct exactly for names
-- which are already valid Haskell infix operators. `regex-match` was not, so
-- `(regex-match p s)` emitted `(p regex-match s)`, GHC lexed it as
-- `p regex - match s`, and the preamble's own `regex_match` binding
-- (CodegenHs.hs:395-396) was referenced by nothing for the builtin's whole
-- life. It typechecked and it VERIFIED, and then it did not build.
--
-- Removed rather than given an emitOp case, so the two lists cannot drift
-- apart again: `regex-match` now parses as an 'EApp' and reaches emitApp's
-- default, which applies `toHsIdent` and so emits `regex_match` prefix, the
-- preamble binding's exact name. `is-valid?` was a phantom, named here and
-- nowhere else in the compiler: no builtinEnv type, no preamble, no spec
-- entry, no callers. As an 'EApp' it now fails `check` (exit 1) instead of
-- warning and exiting 0 about a program that could never work.
--
-- The Unicode aliases are not listed: pFuncName replaces each with its ASCII
-- name before this is consulted (ALIAS-LOWER-1).
isOperator :: Name -> Bool
isOperator n = n `elem` map builtinSpelling sexpOpBuiltins

-- ---------------------------------------------------------------------------
-- Atoms
-- ---------------------------------------------------------------------------

pAtom :: Parser Expr
pAtom = choice
  [ ELit <$> pLiteral
  , EVar <$> pIdent
  ]

pLiteral :: Parser Literal
pLiteral = choice
  [ pFloatLiteral                      -- FLOAT-LIT-1: FLOAT and "-" FLOAT
  , try $ LitInt   <$> pSignedDecimal   -- P3: negative literals e.g. -1, -42
  , LitInt <$> lexeme' L.decimal
  , LitString <$> pStringLiteral
  , LitBool True  <$ symbol "true"
  , LitBool False <$ symbol "false"
  , LitUnit       <$ symbol "()"
  ]

-- | FLOAT-LIT-1: a float literal, LLMLL.md §12 (decimal-numbers-proposal Rev 1,
-- R1-3):
--
-- > FLOAT  = DIGITS ( FRAC [ EXP ] | EXP ) ;
-- > DIGITS = "0" | NZDIGIT { DIGIT } ;
-- > FRAC   = "." DIGIT { DIGIT } ;
-- > EXP    = ( "e" | "E" ) [ "+" | "-" ] DIGIT { DIGIT } ;
--
-- with the literal production @"-" FLOAT@ (no space after the sign). Only the
-- SHAPE is under 'try', so @-3@, @007@ and @01@, which have no fraction and no
-- exponent, fall through to the INT parsers unchanged.
--
-- A literal with the float shape that the rules refuse is REGISTERED as a
-- delayed parse error at its first character, and parsing continues with a
-- placeholder value. It is not thrown: a thrown failure inside a 'try'ed
-- context (a list literal, a pattern) is swallowed by the enclosing 'many' or
-- choice and resurfaces as an unrelated "expecting ']'". Two refusals:
--
--   * a leading zero (@00.5@, @01e3@), which DIGITS excludes as RFC 8259 does;
--   * the range rule ('LLMLL.FloatLit.classifyFloatLit'): the value rounds to
--     an infinity, or a non-zero value rounds to 0.0. The message begins
--     "float-literal-range:", which 'LLMLL.Diagnostic.megaparsecToDiagnostic'
--     turns into the diagnostic kind.
--
-- Replaces megaparsec's 'L.float', which accepts @00.5@ and reads the exponent
-- as a bounded Int, so @1e18446744073709551617@ became @10.0@ (D7). Here the
-- exponent digits are read as an 'Integer'.
pFloatLiteral :: Parser Literal
pFloatLiteral = do
  o <- getOffset
  (spelling, negative, whole, fracDigits, ex) <- try (lexeme' pFloatShape)
  let refuse msg = do
        end <- getOffset
        setOffset o
        registerFancyFailure (Set.singleton (ErrorFail (T.unpack msg)))
        setOffset end
        pure (LitFloat 0.0)
  if length whole > 1 && take 1 whole == "0"
    then refuse ("a float literal cannot begin with a leading zero (LLMLL.md §12 FLOAT): "
                 <> spelling <> "; write 0.5, not 00.5")
    else case classifyFloatLit negative (read (whole ++ fracDigits))
                                (ex - toInteger (length fracDigits)) of
           Right d  -> pure (LitFloat d)
           Left why -> refuse (floatLitRangeMessage spelling why)

-- | The float shape with its optional sign: (spelling, negative, integer
-- digits, fraction digits, exponent). The integer part is any digit run here
-- so that a leading zero is reported by 'pFloatLiteral' rather than parsed as
-- an INT followed by a stray @.5@.
pFloatShape :: Parser (Text, Bool, String, String, Integer)
pFloatShape = do
  sign  <- option "" ("-" <$ char '-')
  whole <- some digitChar
  frac  <- optional (char '.' *> some digitChar)
  ex    <- case frac of
             Nothing -> Just <$> pExponent
             Just _  -> optional pExponent
  let (exSpelling, exValue) = maybe ("", 0) id ex
      spelling = T.pack (sign ++ whole ++ maybe "" ('.' :) frac ++ exSpelling)
  pure (spelling, not (null sign), whole, maybe "" id frac, exValue)
  where
    pExponent = do
      e  <- oneOf ['e', 'E']
      sg <- option "" ((: []) <$> oneOf ['+', '-'])
      ds <- some digitChar
      let v = read ds :: Integer
      pure (e : sg ++ ds, if sg == "-" then negate v else v)

-- | Signed decimal: matches '-' immediately followed by digits (no space).
-- 'try' in pLiteral ensures we backtrack if '-' appears as the subtraction OP.
pSignedDecimal :: Parser Integer
pSignedDecimal = lexeme' $ do
  _ <- char '-'
  n <- L.decimal
  pure (negate n)

-- ---------------------------------------------------------------------------
-- Primitive Parsers
-- ---------------------------------------------------------------------------

pStringLiteral :: Parser Text
pStringLiteral = lexeme' $ do
  _ <- char '"'
  content <- T.pack <$> manyTill pStringChar (char '"')
  pure content
  where
    -- P2: handle \uXXXX before Megaparsec's L.charLiteral (which doesn't recognise \u).
    pStringChar :: Parser Char
    pStringChar = (char '\\' *> pEscape) <|> anySingleBut '"'

    pEscape :: Parser Char
    pEscape =
          (char 'u' *> pUnicodeEscape)   -- \uXXXX
      <|> (char 'n' *> pure '\n')        -- standard Haskell-style escapes
      <|> (char 't' *> pure '\t')
      <|> (char 'r' *> pure '\r')
      <|> (char '\\' *> pure '\\')
      <|> (char '"' *> pure '"')
      <|> (char '0' *> pure '\0')
      <|> anySingle  -- pass through anything else (best-effort)

    pUnicodeEscape :: Parser Char
    pUnicodeEscape = do
      h1 <- hexDigitChar; h2 <- hexDigitChar
      h3 <- hexDigitChar; h4 <- hexDigitChar
      let code = foldl (\acc c -> acc * 16 + fromEnum (hexVal c)) 0 [h1,h2,h3,h4]
      pure (toEnum code)

    hexVal :: Char -> Int
    hexVal c
      | c >= '0' && c <= '9' = fromEnum c - fromEnum '0'
      | c >= 'a' && c <= 'f' = fromEnum c - fromEnum 'a' + 10
      | c >= 'A' && c <= 'F' = fromEnum c - fromEnum 'A' + 10
      | otherwise             = 0

pIntLit :: Parser Integer
pIntLit = lexeme' L.decimal

pIdent :: Parser Name
pIdent = lexeme' $ do
  first <- letterChar <|> char '_'
  rest <- T.pack <$> many (alphaNumChar <|> char '-' <|> char '_' <|> char '?' <|> char '.')
  let ident = T.cons first rest
  -- Reject keywords as identifiers
  if ident `elem` reservedWords
    then fail $ "reserved word " ++ T.unpack ident ++ " used as identifier"
    else pure ident

-- | AST-NAME-DOT-1: an identifier in a binder position (a function, a
-- parameter, a @let@, match or do binder, an interface or interface method,
-- a type, a constructor, a type parameter) may not hold a dot; see
-- 'LLMLL.Syntax.dottedBinderMessage'. 'pIdent' reads dots because a
-- reference may be qualified (@cq.cq@), so the binder check is made here.
-- The refusal is REGISTERED as a delayed parse error (the FLOAT-LIT-1
-- mechanism), so an enclosing 'try' or 'many' cannot swallow it into an
-- unrelated "expecting" message; parsing continues with the name as read.
--
-- BV-NAME-RESERVE-1: nor may it spell an internal verifier binder
-- ('LLMLL.Syntax.isReservedInternalName'), refused the same way.
pBinderIdent :: Text -> Parser Name
pBinderIdent what = do
  o <- getOffset
  n <- pIdent
  let refusal
        | "." `T.isInfixOf` n       = Just (dottedBinderMessage what n)
        | isReservedInternalName n  = Just (reservedInternalBinderMessage what n)
        | otherwise                 = Nothing
  forM_ refusal $ \msg -> do
    end <- getOffset
    setOffset o
    registerFancyFailure (Set.singleton (ErrorFail (T.unpack msg)))
    setOffset end
  pure n

pDottedIdent :: Parser Name
pDottedIdent = lexeme' $ do
  first <- letterChar <|> char '_'
  rest <- T.pack <$> many (alphaNumChar <|> char '-' <|> char '_' <|> char '.')
  pure $ T.cons first rest

-- | BUG-5 follow-on (v0.14.3): keep the leading "@" in the stored agent
-- name. DelegateSpec's field doc (Syntax.hs) and every other producer/
-- consumer of an "agent" value (AstEmit.hs's verbatim JSON emission, the
-- JSON-AST fixtures under examples/, and the tools/llmll-orchestra Python
-- side) treat it as always carrying "@" -- e.g. "@crypto-agent", never
-- "crypto-agent". Discarding the '@' here (as the old implementation did)
-- was the one inconsistent producer: an S-expression-sourced ?delegate
-- hole would round-trip to JSON-AST as "agent": "crypto-agent" (no "@"),
-- unlike every hand-authored fixture and every other code path.
pAgentRef :: Parser Name
pAgentRef = lexeme' $ do
  _ <- char '@'
  rest <- some (alphaNumChar <|> char '-' <|> char '_')
  pure (T.cons '@' (T.pack rest))

-- | Parse a typed parameter: name: type
pTypedParam :: Parser (Name, Type)
pTypedParam = do
  name <- pBinderIdent "parameter"
  _ <- symbol ":"
  ty <- pType
  pure (name, ty)

reservedWords :: [Text]
reservedWords =
  [ "module", "import", "def-logic", "def-interface", "let", "if"
  , "match", "check", "pre", "post", "for-all", "type", "where"
  , "pair", "await", "do", "on-failure", "fn", "true", "false"
  , "capability", "letrec"
  -- v0.2 module system
  , "open", "export"
  -- LT-INV (v0.11) core/shell grammar
  , "def", "def-shell"
  ]

-- isCoreBodySyntactic is defined in LLMLL.Syntax and re-exported from here.
