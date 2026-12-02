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
  , callerClosure
  ) where

import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Set (Set)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import LLMLL.Syntax
import LLMLL.CallGraph (qualifiedCallGraph, undischargedCycleMembers, callerClosure)
import LLMLL.TrustReport (downgradeStaleVerifiedSidecarIn, positiveTier)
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

-- HASH-PRE-ASYM: checked against the module's own 'KeyEnv' (its transitive
-- imports, its recorded return types), the view its records were written with.
validated :: ModuleCache -> ModuleEnv -> Map Name ContractStatus
validated cache m =
  fst (downgradeStaleVerifiedSidecarIn cache (moduleKeyEnv cache m) (meStatements m) (meContractStatus m))
