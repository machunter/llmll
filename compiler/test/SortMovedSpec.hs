{-# LANGUAGE OverloadedStrings #-}
-- | Soundness adversary, EMITTER-STRUCTURE-1 step 4 (finding ADV-ES1C-S4-1).
-- The parts of "LLMLL.Emit.Sort" that moved unchanged and whose arms no targeted
-- test holds: 'reachesRecursion' per type constructor, an alias in
-- 'admissibleDatatype', an alias of unit in 'typeToSortA', and a sum inside a
-- pair or a Result in 'fieldSort'.
module SortMovedSpec (spec) where

import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text, unpack)
import Test.Hspec

import LLMLL.Emit.Sort (admissibleDatatype, fieldSort, reachesRecursion, typeToSortA)
import LLMLL.FixpointIR (FQSort (..))
import LLMLL.Syntax (Expr (..), Literal (..), Type (..))

spec :: Spec
spec = describe "EMITTER-STRUCTURE-1 ADV-ES1C-S4-1 the moved sort helpers" $ do
  let owner carrier = Map.fromList [("S", TSumType [("N1", Just (carrier (TCustom "S"))), ("N2", Nothing)])]
      carriers :: [(Text, Type -> Type)]
      carriers =
        [ ("itself", id), ("list", TList), ("map key", \t -> TMap t TInt), ("map value", TMap TInt)
        , ("Result ok", \t -> TResult t TInt), ("Result err", TResult TInt)
        , ("pair first", \t -> TPair t TInt), ("pair second", TPair TInt)
        , ("function argument", \t -> TFn [t] TInt), ("function result", TFn [TInt])
        , ("Promise", TPromise), ("refinement", \t -> TDependent "x" t (ELit (LitBool True))) ]
      box  = TSumType [("Full", Just TInt), ("Empty", Nothing)]
  mapM_ (\(nm, c) ->
    it ("reachesRecursion: a sum recursive through " <> unpack nm <> " is recursive; int there is not") $ do
      reachesRecursion (owner c) (TCustom "S") `shouldBe` True
      reachesRecursion Map.empty (c TInt) `shouldBe` False) carriers
  it "reachesRecursion: an unknown named type counts as recursive, a sealed opaque type does not" $ do
    reachesRecursion Map.empty (TCustom "Command") `shouldBe` True
    reachesRecursion Map.empty (TCustom "Json") `shouldBe` False
  it "admissibleDatatype: a sum recursive through an alias of itself is refused" $ do
    let am = Map.fromList [("SA", TCustom "S"), ("S", TSumType [("N1", Just (TCustom "SA")), ("N2", Just TInt)])]
    admissibleDatatype am (TCustom "S") `shouldBe` False
  it "typeToSortA: a sum whose only payload is an alias of unit is an int tag" $ do
    let am = Map.fromList [("Un", TUnit), ("S", TSumType [("N1", Just (TCustom "Un")), ("N2", Nothing)])]
    typeToSortA am (TCustom "S") `shouldBe` FQInt
  it "fieldSort: an undeclared sum inside a pair or a Result keeps the plain sort" $ do
    let am    = Map.fromList [("Box", box), ("Own", TSumType [("O", Just (TPair TInt (TCustom "Box")))])]
        own   = TCustom "Own"
        has   = Set.fromList ["Own", "Box"]
        hasNo = Set.fromList ["Own"]
        p     = TPair TInt (TCustom "Box")
        r     = TResult (TCustom "Box") TInt
    fieldSort am has own p `shouldBe` FQDataApp "Pair2" [FQInt, FQData "Box"]
    fieldSort am hasNo own p `shouldBe` FQDataApp "Pair2" [FQInt, FQInt]
    fieldSort am has own r `shouldBe` FQDataApp "Result" [FQData "Box", FQInt]
    fieldSort am hasNo own r `shouldBe` FQInt
