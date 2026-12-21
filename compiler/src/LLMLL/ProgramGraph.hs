{-# LANGUAGE OverloadedStrings #-}
-- | HEADLINE-TERM-1 + STRICT-XMOD-1: the whole-program call graph with
-- module-qualified node names, and the caller closures read by the 'verify'
-- headline, the '--json' fields, '--strict-verified-core' and the trust report.
--
-- The graph itself ('qualifiedCallGraph', 'undischargedCycleMembers',
-- 'callerClosure') lives in 'LLMLL.CallGraph' and is re-exported here, so the
-- trust report can import it without an import cycle (PARTIAL-FNS-GRAPH-1).
-- This module keeps the two functions that read sidecar evidence through
-- 'LLMLL.TrustReport'.
module LLMLL.ProgramGraph
  ( qualifiedCallGraph
  , undischargedCycleMembers
  , cachedDischargedFns
  , withImportDischarge
  , importUnprovedFns
  , importProvedFns
  , importBodyVCFns
  , importUncheckedCallPres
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
import LLMLL.TrustReport (downgradeStaleVerifiedSidecarIn, positiveTier, collectDeclaredRequires)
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
    roots  = [ f | (f, _, _) <- defsOf entryStmts ] ++ defMainRefs cache entryStmts
    reached = go Set.empty roots
    go seen [] = seen
    go seen (n : ns)
      | Set.member n seen = go seen ns
      | otherwise = go (Set.insert n seen) (Map.findWithDefault [] n graph ++ ns)

-- HASH-PRE-ASYM: checked against the module's own 'KeyEnv' (its transitive
-- imports, its recorded return types), the view its records were written with.
validated :: ModuleCache -> ModuleEnv -> Map Name ContractStatus
validated cache m =
  fst (downgradeStaleVerifiedSidecarIn cache (moduleKeyEnv cache m) (meStatements m) (meContractStatus m))
