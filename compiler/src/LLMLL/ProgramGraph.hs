{-# LANGUAGE OverloadedStrings #-}
-- | HEADLINE-TERM-1 + STRICT-XMOD-1: the whole-program call graph with
-- module-qualified node names, and the caller closures read by the 'verify'
-- headline, the '--json' fields, '--strict-verified-core' and the trust report.
--
-- The graph itself ('qualifiedCallGraph', 'undischargedCycleMembers',
-- 'callerClosure') lives in 'LLMLL.CallGraph' and is re-exported here, so the
-- trust report can import it without an import cycle (PARTIAL-FNS-GRAPH-1).
-- This module keeps the functions that read sidecar evidence through
-- 'LLMLL.TrustReport', and the two lists of unchecked calls.
module LLMLL.ProgramGraph
  ( qualifiedCallGraph
  , undischargedCycleMembers
  , cachedDischargedFns
  , withImportDischarge
  , importUnprovedFns
  , importProvedFns
  , importBodyVCFns
  , importUncheckedCallPres
  , allUncheckedCallPres
  , uncheckedCallPresFrom
  , callerClosure
  ) where

import Data.List (nub)
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Set (Set)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.Syntax
import LLMLL.CallGraph (qualifiedCallGraph, undischargedCycleMembers, callerClosure,
                        unprovedEdgesIn, defMainRefs, defsOf)
import LLMLL.TrustReport (downgradeStaleVerifiedSidecarIn, positiveTier, collectDeclaredRequires, uncheckedCallPres)
import LLMLL.EvidenceKey (moduleKeyEnv)

prefixOf :: ModulePath -> Text
prefixOf p = T.intercalate "." p <> "."

-- | Descent-discharged functions of the cached modules, qualified. Read from
-- each module's sidecar AFTER the staleness gate, so an edited body does not
-- keep a total-correctness claim its sidecar no longer backs.
cachedDischargedFns :: ModuleCache -> Set Name
cachedDischargedFns cache = Set.unions
  [ Set.fromList
      [ prefixOf p <> f
      | (f, cs) <- Map.toList (validated cache m)
      , Just er <- [csPost cs]
      , positiveTier (erDisplayLevel er)
      , erTerminationVerified er ]
  | (p, m) <- Map.toList cache ]

-- | XMOD-TERM-REPORT-1: a descent-discharged set widened with the imports'
-- own discharge ('cachedDischargedFns'). The entry's set comes from this run's
-- solver, or from its sidecar on a render-only path; an import's comes only
-- from its staleness-gated sidecar. Every 'markDescentDischarged' call and
-- 'termClosureOf' read this one union, so the trust report's @partial_fns@
-- and the headline's @termination_assumed_fns@ cannot disagree about an
-- imported function. Before this the report subtracted only the entry's set
-- and listed an imported function whose own module proved it terminates.
withImportDischarge :: ModuleCache -> Set Name -> Set Name
withImportDischarge cache entry = Set.union entry (cachedDischargedFns cache)

-- | Contracted functions of the cached modules whose post is not proved
-- (asserted or tested), qualified. The staleness gate applies, so a missing
-- sidecar and an edited body both land here.
importUnprovedFns :: ModuleCache -> Set Name
importUnprovedFns cache = Set.unions
  [ Set.fromList
      [ prefixOf p <> f
      | (f, cs) <- Map.toList (validated cache m)
      , Just er <- [csPost cs]
      , not (positiveTier (erDisplayLevel er)) ]
  | (p, m) <- Map.toList cache ]

-- | DIV-POST-WD-EVIDENCE-1: contracted functions of the cached modules whose
-- post is proved (a positive tier), qualified. The mirror of
-- 'importUnprovedFns', through the same staleness gate, so an edited callee
-- leaves the set. The emitter assumes @d >= 1@ from a division in the post of
-- a function in this set ('emitProvedCallees'), and only @d /= 0@ otherwise.
importProvedFns :: ModuleCache -> Set Name
importProvedFns cache = Set.unions
  [ Set.fromList
      [ prefixOf p <> f
      | (f, cs) <- Map.toList (validated cache m)
      , Just er <- [csPost cs]
      , positiveTier (erDisplayLevel er) ]
  | (p, m) <- Map.toList cache ]

-- | AOC-B1 (XMOD-STRICT-CALLPRE-1): functions of the cached modules that have
-- a body VC, qualified: the staleness-gated sidecar record has a post, is
-- body-faithful and sits at a positive tier. A body VC checks the pre of every
-- direct call it translates, so only such a function's lambda and value edges
-- stay unchecked ('importUncheckedCallPres').
--
-- B3 compatibility (NOPOST-BODY-VC-1). This is one of the two predicates B1
-- reads "has a body VC" through; the other is the entry's 'erBodyFaithfulFns'.
-- The sidecar has no entry for a no-post function today, so an imported no-post
-- function is treated as having no body VC and every one of its pre-carrying
-- edges is listed. That fails closed. When B3 gives a no-post function a body
-- VC it must record a body-VC flag for it in the sidecar, and this predicate
-- must read that flag; nothing else in B1 changes.
importBodyVCFns :: ModuleCache -> Set Name
importBodyVCFns cache = Set.unions
  [ Set.fromList
      [ prefixOf p <> f
      | (f, cs) <- Map.toList (validated cache m)
      , Just er <- [csPost cs]
      , erBodyFaithful er
      , positiveTier (erDisplayLevel er) ]
  | (p, m) <- Map.toList cache ]

-- | AOC-B1 (XMOD-STRICT-CALLPRE-1): the unchecked call-pre edges inside the
-- imported functions the entry reaches, qualified (@lib.wrapi -> lib.need@).
-- A function in 'importBodyVCFns' contributes its lambda and value edges
-- ('unprovedEdgesIn'); any other contributes every edge of the call graph,
-- self-edges included. An edge is kept when its callee declares a pre, a
-- refined parameter type or a refined payload (REFINED-PARAM-UNCHECKED-1:
-- 'collectDeclaredRequires'), or a sized bytes[n] parameter
-- (LAMBDA-BYTES-LEN-1), and its
-- caller is reachable over 'qualifiedCallGraph' from an entry function or from
-- a @def-main@ reference ('defMainRefs'). Order: module path, then statement
-- order, then graph order.
importUncheckedCallPres :: ModuleCache -> [Statement] -> [(Name, Name)]
importUncheckedCallPres cache entryStmts =
  importUncheckedCallPresFrom ([ f | (f, _, _) <- defsOf entryStmts ] ++ defMainRefs cache entryStmts)
                              cache entryStmts

-- | PATCH-CALLPRE-DISCLOSE-1: 'importUncheckedCallPres' with the start of the
-- walk given: an edge is kept when its caller is reachable from @roots@.
importUncheckedCallPresFrom :: [Name] -> ModuleCache -> [Statement] -> [(Name, Name)]
importUncheckedCallPresFrom roots cache entryStmts =
  [ (qf, c)
  | (p, m) <- Map.toList cache
  , let pre      = prefixOf p
        stmts    = meStatements m
        unproved = unprovedEdgesIn cache pre stmts
  , qf <- nub [ pre <> f | (f, _, _) <- defsOf stmts ]
  , Set.member qf reached
  , c <- if Set.member qf bodyVC
           then Map.findWithDefault [] qf unproved
           else Map.findWithDefault [] qf graph
  , Map.member c reqs ]
  where
    graph  = qualifiedCallGraph cache entryStmts
    reqs   = collectDeclaredRequires cache entryStmts
    bodyVC = importBodyVCFns cache
    reached = reachableFrom graph roots

-- | The given functions and every function they reach.
reachableFrom :: Map Name [Name] -> [Name] -> Set Name
reachableFrom graph = go Set.empty
  where
    go seen [] = seen
    go seen (n : ns)
      | Set.member n seen = go seen ns
      | otherwise = go (Set.insert n seen) (Map.findWithDefault [] n graph ++ ns)

-- | AOC-B1: the one list of calls whose callee pre nothing checked: the
-- entry's edges, self-edges and @def-main@ edges ('uncheckedCallPres'), then
-- the edges inside reached imported functions ('importUncheckedCallPres').
-- The text @call-pre unchecked:@ line, the strict gate's no-post suffix and
-- the SAFE headline all read it.
allUncheckedCallPres :: ModuleCache -> [Statement] -> [Name] -> [(Name, Name)]
allUncheckedCallPres cache stmts faithful =
  uncheckedCallPres cache stmts faithful ++ importUncheckedCallPres cache stmts

-- | PATCH-CALLPRE-DISCLOSE-1: 'allUncheckedCallPres' for a run that built body
-- VCs only for some entry functions: the edges of those @callers@, then the
-- edges inside the imported functions they reach. A function outside the slice
-- is not body-faithful there although its calls are correct, so
-- 'allUncheckedCallPres' would name each of them. No @def-main@ edge is kept:
-- @def-main@ is not a function.
--
-- A copy of an imported generic (@lib.gw\@[int]@) is an entry function after
-- 'LLMLL.Specialize', so its edges are among the entry's and the walk into the
-- imports does not see them. It is kept by the rule for an imported function:
-- when @callers@ reach it. The run must have checked every copy.
uncheckedCallPresFrom :: [Name] -> ModuleCache -> [Statement] -> [Name] -> [(Name, Name)]
uncheckedCallPresFrom callers cache stmts faithful =
  [ e | e@(f, _) <- uncheckedCallPres cache stmts faithful
      , f `elem` callers || (isImportedCopy f && Set.member f reached) ]
  ++ importUncheckedCallPresFrom callers cache stmts
  where
    reached = reachableFrom (qualifiedCallGraph cache stmts) callers
    isImportedCopy f = case T.breakOn "@[" f of
      (source, args) -> not (T.null args) && Set.member source imported
    imported = Set.fromList
      [ prefixOf p <> f | (p, m) <- Map.toList cache, (f, _, _) <- defsOf (meStatements m) ]

-- HASH-PRE-ASYM: checked against the module's own 'KeyEnv' (its transitive
-- imports, its recorded return types), the view its records were written with.
validated :: ModuleCache -> ModuleEnv -> Map Name ContractStatus
validated cache m =
  fst (downgradeStaleVerifiedSidecarIn cache (moduleKeyEnv cache m) (meStatements m) (meContractStatus m))
