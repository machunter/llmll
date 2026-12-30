{-# OPTIONS_GHC -Werror=missing-fields #-}
-- | EMITTER-STRUCTURE-1: the order of the emitter's effects.
-- 'emitFnConstraints' numbers its constraints and binders as it goes, and
-- several of its records and marks show in no output. These tests call it with
-- a 'Sink' that writes one entry per effect, and compare the whole list with
-- @test/fixtures/emit-order/expected.txt@.
--
-- That file was recorded before the obligation families moved out of
-- 'emitFnConstraints', and it does not change with them. When a test here
-- fails, the emitter changed, and not the record. The record of a program that
-- is added later goes into @expected-adversary.txt@ beside it.
module EmitOrderSpec (emitOrderSpec) where

import Test.Hspec

import Control.Monad (forM_, when)
import qualified Data.ByteString as BS
import Data.Graph (stronglyConnComp)
import Data.IORef
import Data.List (isPrefixOf)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import System.Directory (doesFileExist)
import System.Environment (lookupEnv)

import LLMLL.Diagnostic (Diagnostic(..))
import LLMLL.DiagnosticFQ (ConstraintOrigin(..))
import LLMLL.Emit.Env
import LLMLL.Emit.Tag (BodyArm(..), ClauseTag(..), WdClause(..), renderClauseTag)
import LLMLL.FixpointEmit
  ( KeyEnv(..), buildKeyEnv, defaultEmitOptions, emitFnConstraints, sccMembership )
import LLMLL.FixpointIR
import LLMLL.Parser (parseExpr, parseTopLevel)
import LLMLL.Resolve (Resolved(..), resolveExprIn, resolveProgram)
import LLMLL.Syntax

-- ---------------------------------------------------------------------------
-- The recording
-- ---------------------------------------------------------------------------

-- | One effect: its word, and the text of its arguments.
data Effect = Effect { efWord :: String, efArgs :: String }

-- | The effects of 'emitFnConstraints' on every function of a program, in
-- order. The inputs are the driver's except for the marks that
-- 'LLMLL.FixpointEmit.emitFixpointWithCache' puts on the callee contracts;
-- both sides of a comparison get the same ones.
record :: Bool -> [Statement] -> IO [Effect]
record bodyVCs stmts0 = do
  logR <- newIORef []
  cidR <- newIORef 0
  bidR <- newIORef 0
  ctr  <- newIORef 0
  let say w s = modifyIORef logR (Effect w s :)
      fresh r w = do
        n <- readIORef r
        writeIORef r (n + 1)
        say w (show n)
        pure n
      named w n   = say w (T.unpack n)
      with w n xs = say w (T.unpack n ++ " " ++ xs)
      stmts = unResolved (resolveProgram stmts0)
      ke    = buildKeyEnv Map.empty Map.empty stmts0
      tops  = Map.keysSet (keCenv ke)
      res ps = resolveExprIn (Set.insert "result" (Set.fromList ps `Set.union` tops))
      env = ProgEnv
        { peOpts         = defaultEmitOptions { emitBodyVCs = bodyVCs }
        , peSrcFile      = "t.llmll"
        , peAliases      = keAliases ke
        , peDeclaredSums = Set.fromList [ n | STypeDef n (TSumType _) <- stmts ]
        , peContracts    = Map.map (\(ps, c, r) -> (ps, resContract (res (map fst ps)) c, r)) (keCenv ke)
        , peMeasures     = Map.map (\(ps, es) -> (ps, map (res ps) es)) (keMeasureMap ke)
        , peRespRefs     = Map.empty
        }
      resContract f c = c { contractPre = f <$> contractPre c, contractPost = f <$> contractPost c }
      reft (FQReft v s p) = T.unpack v ++ ":" ++ show s ++ "|" ++ show p
      sink = Sink
        { skFreshCid        = fresh cidR "cid"
        , skFreshBid        = fresh bidR "bid"
        , skBind            = \b -> say "bind" (show (bindId b) ++ " " ++ T.unpack (bindName b) ++ " " ++ reft (bindReft b))
        , skConst           = \c -> say "const" $
                                show (conId c) ++ " " ++ show (conTag c) ++ " env " ++ show (conEnv c)
                                ++ "\n    lhs " ++ reft (conLhs c) ++ "\n    rhs " ++ reft (conRhs c)
        , skQuals           = say "quals" . show
        , skSkip            = named "skip"
        , skOrigin          = \i o -> say "origin" $
                                show i ++ " " ++ show (renderClauseTag (coClause o)) ++ " " ++ T.unpack (coFunction o)
                                ++ " " ++ show (coJsonPtr o) ++ " " ++ show (coSite o) ++ " " ++ coSourceFile o
        , skBodyFaithful    = named "faithful"
        , skBodyFallback    = \n c ks -> with "fallback" n (show c ++ " " ++ show ks)
        , skDiag            = \d -> say "diag" (show (diagSeverity d) ++ " " ++ show (diagCode d) ++ " " ++ show (diagMessage d))
        , skEmittedPre      = named "emitted-pre"
        , skEmittedPost     = named "emitted-post"
        , skCallPre         = named "callpre"
        , skOverflowTainted = named "overflow"
        , skBuiltinAxioms   = \n as -> with "axioms" n (show as)
        , skCallBinders     = \n bs -> with "binders" n (show bs)
        , skPayloadSeeds    = \n ss -> with "seeds" n (show ss)
        , skGroundFacts     = \n ls -> with "ground" n (show ls)
        , skBytesArrs       = \n s  -> with "bytes" n (show (Set.toList s))
        , skConeRec         = \i r -> say "cone" (show i ++ " " ++ show r)
        , skDet             = say "det" . show
        , skBodyCounter     = ctr
        }
      sccs = sccMembership (stronglyConnComp [ (n, n, ds) | (n, ds) <- Map.toList (keCallGraph ke) ])
      fn i n ps r c b d = do
        named "--" n
        emitFnConstraints env sink FnInput
          { fiName = n, fiParams = ps, fiRet = r, fiContract = c, fiBody = b, fiMeasure = d
          , fiScc = Map.findWithDefault Set.empty n sccs, fiStmtIdx = i }
        k <- readIORef ctr
        say "counter" (show k)
  forM_ (zip [0 ..] stmts) $ \(i, s) -> case s of
    SDef n ps r c b          -> fn i n ps r c (Just b) Nothing
    SDefShell n ps r c b _ _ -> fn i n ps r c (Just b) Nothing
    SLetrec n ps r c d _     -> fn i n ps r c Nothing (Just d)
    _                        -> pure ()
  reverse <$> readIORef logR

-- ---------------------------------------------------------------------------
-- The programs
-- ---------------------------------------------------------------------------

-- | One recording: the name of its block in the record, its program, whether
-- body VCs are on, and whether an effect with this word is kept.
data Case = Case
  { csName  :: String
  , csStmts :: IO [Statement]
  , csVCs   :: Bool
  , csKeep  :: String -> Bool
  }

fixtureDir :: FilePath
fixtureDir = "test/fixtures/emit-order/"

readUtf8 :: FilePath -> IO Text
readUtf8 p = TE.decodeUtf8 <$> BS.readFile p

parseSrc :: Text -> [Statement]
parseSrc src = case parseTopLevel GrammarCoreInversion "t.llmll" src of
  Left err    -> error ("parse failed: " <> show err)
  Right stmts -> stmts

-- | The recordings of @expected.txt@.
cases :: [Case]
cases =
  map (fileCase True) programs
  ++ map (fileCase False) ["legacy", "bm_post", "bm_floor", "bm_mapret", "floor_skip", "floor_neg", "noparam"]
  ++ [ Case "body closed_chain" (pure (parseSrc closedChain)) True (const True)
     , Case "body letrec_floor" (pure [letrecFloor]) True (const True)
     , Case "contracts letrec_floor" (pure [letrecFloor]) False (const True) ]

-- | The recordings of @expected-adversary.txt@: programs that a review of these
-- tests added, each for an effect that no program of 'cases' shows.
adversaryCases :: [Case]
adversaryCases = map (fileCase True)
  [ "adv_det_true", "adv_det_sort", "adv_det_map", "adv_callpre_closed"
  , "adv_scope_prior", "adv_scope_map", "adv_scope_branch", "adv_no_tree"
  , "scope_sum" ]

-- | The recording of a file in 'fixtureDir', with body VCs on or off.
fileCase :: Bool -> String -> Case
fileCase vcs n = Case
  { csName  = (if vcs then "body " else "contracts ") ++ n
  , csStmts = parseSrc <$> readUtf8 (fixtureDir ++ n ++ ".llmll")
  , csVCs   = vcs
    -- The full record of its 512 paths is 640 kB. The marks and the
    -- warnings are what this program is for.
  , csKeep  = \w -> n /= "p257" || w `notElem` ["cid", "bid", "bind", "const", "origin", "cone"] }

-- | One file each in 'fixtureDir'.
programs :: [String]
programs =
  [ "bm_post", "bm_floor", "bm_callpre", "bm_wdpre", "bm_wdpost", "bm_mapret", "bm_mrwd", "bm_ret"
  , "bm_paysub", "bm_paysub2", "bm_paysub3"
  , "legacy", "noparam", "wdcf", "floor_skip", "floor_neg"
  , "fold_true", "fold_ctx", "len_mix", "callee_unm", "callee_unt", "desc_ctx", "lendef", "branch"
  , "tabnest", "cpfalse", "retpay", "enumret", "unplaced"
  , "mr_get", "mr_prior", "mr_wd", "mapcalltail", "mixtail"
  , "unread", "noread", "paydesc", "cap", "mr_cap", "p257" ]

-- | A map return whose second call has a closed pre, @0 >= 0@. The map-return
-- variant sends it to the solver, which rejects it, so this is no file:
-- @scripts/emit_equiv.py@ would fail on it.
closedChain :: Text
closedChain = T.unlines
  [ "(def-shell w [m: map[int,int] k: int] -> map[int,int] (pre (>= k 0)) (post (map-has result k)) (map-put m k 1))"
  , "(def-shell f [m: map[int,int] k: int] -> map[int,int] (pre (>= k 1)) (post (map-has result k))"
  , "  (let [[a (w m k)] [b (w a 0)]] (map-put b k 1)))" ]

-- | The default grammar has no @letrec@, so no file reaches the second source
-- of the measure floor, 'fiMeasure'.
letrecFloor :: Statement
letrecFloor = SLetrec
  { letrecName      = "r"
  , letrecParams    = [("n", TInt)]
  , letrecReturn    = Just TInt
  , letrecContract  = Contract (Just (expr "(>= n 0)")) Nothing Nothing Nothing Nothing [] []
  , letrecDecreases = expr "n"
  , letrecBody      = expr "(if (= n 0) 0 (r (- n 1)))"
  }
  where
    expr src = either (error . show) id (parseExpr "t.llmll" src)

-- ---------------------------------------------------------------------------
-- The record files
-- ---------------------------------------------------------------------------

-- | The lines of a case.
linesOf :: Case -> IO [String]
linesOf c = do
  effects <- record (csVCs c) =<< csStmts c
  pure (concat [ lines (efWord e ++ " " ++ efArgs e) | e <- effects, csKeep c (efWord e) ])

-- | A record file: one block per case, in the order of the cases. With
-- @LLMLL_RECORD_EMIT_ORDER=1@ a file that is not there is written first. One
-- that is there is never overwritten.
readBlocks :: String -> [Case] -> IO [(String, [String])]
readBlocks name cs = do
  new   <- lookupEnv "LLMLL_RECORD_EMIT_ORDER"
  there <- doesFileExist file
  when (new == Just "1" && not there) $ do
    blocks <- mapM (\c -> (\ls -> (blockHead ++ csName c) : ls) <$> linesOf c) cs
    BS.writeFile file (TE.encodeUtf8 (T.pack (unlines (concat blocks))))
  split . lines . T.unpack <$> readUtf8 file
  where
    file = fixtureDir ++ name
    split [] = []
    split (l : ls) = let (block, rest) = break (blockHead `isPrefixOf`) ls
                     in (drop (length blockHead) l, block) : split rest

blockHead :: String
blockHead = "=== "

-- | Fails with the first line that differs and three lines around it.
sameLines :: [String] -> [String] -> Expectation
sameLines want got = case [ i | (i, True) <- zip [0 ..] (zipWith (/=) (pad want) (pad got)) ] of
  []      -> pure ()
  (i : _) -> expectationFailure $ unlines $
    ("the order of effects differs from the record at line " ++ show (i + 1 :: Int) ++ " of the block")
    : "recorded:" : nearby i want ++ "now:" : nearby i got
  where
    pad ls = map Just ls ++ replicate (max (length want) (length got) - length ls) Nothing
    nearby i ls = [ (if k == i then "  > " else "    ") ++ take 600 l
                  | (k, l) <- zip [0 ..] (ls ++ ["(end)"]), abs (k - i) <= 3 ]

emitOrderSpec :: Spec
emitOrderSpec = describe "EMITTER-STRUCTURE-1 order of effects" $ do
  beforeAll (readBlocks "expected.txt" cases) $ do
    mapM_ matchesRecord cases

    it "EMITTER-STRUCTURE-1 order of effects: the record holds every block and every tag" $ \blocks -> do
      map fst blocks `shouldBe` map csName cases
      -- The text of each origin's tag, without the name that follows a colon.
      let tags = Set.fromList [ takeWhile (/= ':') (read t) | (_, ls) <- blocks, l <- ls, ("origin" : _ : t : _) <- [words l] ]
      -- 'ClausePayloadSub' is not here: its one producer always makes the blind form.
      Set.toList tags `shouldBe` Set.toAscList (Set.fromList (map (takeWhile (/= ':') . T.unpack . renderClauseTag)
        [ ClausePre, ClausePost, ClauseDecreases, ClauseDescent
        , ClauseBodyPost BodyWhole, ClauseBodyPost BodyThen, ClauseBodyPost BodyElse
        , ClauseWd WdPre, ClauseWd WdPost
        , ClauseCallPre "", ClauseReturnPayload "", ClausePayloadSubBlind "" ]))

  beforeAll (readBlocks "expected-adversary.txt" adversaryCases) $
    mapM_ matchesRecord adversaryCases
  where
    matchesRecord c = it ("EMITTER-STRUCTURE-1 order of effects: " ++ csName c) $ \blocks ->
      case lookup (csName c) blocks of
        Nothing   -> expectationFailure ("no block for " ++ csName c)
        Just want -> linesOf c >>= sameLines want
