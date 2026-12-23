{-# LANGUAGE PatternSynonyms #-}
-- | NAME-RESOLVE-1 A1 (plan P7, decision D8): the test-side spelling of the
-- operator node. Before A1 the tests wrote @EOp "<name>" args@; 'EOp' became
-- @EPrim PrimOp PrimSrc [Expr]@, and the tests now write @TOp "<name>" args@,
-- which matches an operator-form builtin node by its source spelling and
-- builds the node the parsers build for that spelling. Building a name that
-- is not a builtin is a test bug and fails loudly.
module TestPrim (pattern TOp) where

import LLMLL.Syntax (Expr(..), Name, PrimOp(..), PrimSrc(..), PrimForm(..))
import LLMLL.Builtin (builtinBySpelling)
import qualified Data.Text as T

pattern TOp :: Name -> [Expr] -> Expr
pattern TOp n as <- EPrim _ (PrimSrc FormOp n) as where
  TOp n as = EPrim (opPrim n) (PrimSrc FormOp n) as

opPrim :: Name -> PrimOp
opPrim n = case builtinBySpelling n of
  Just b  -> PSource b
  Nothing -> error ("TestPrim.TOp: '" <> T.unpack n <> "' is not a builtin (NAME-RESOLVE-1)")
