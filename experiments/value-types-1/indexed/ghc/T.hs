{-# LANGUAGE GADTs, DataKinds, KindSignatures #-}
{-# OPTIONS_GHC -Wincomplete-patterns -Winaccessible-code #-}
module T where
data State = Open | Closed
data Conn (s :: State) where { OpenConn :: Integer -> Conn 'Open; ClosedConn :: Conn 'Closed }
send :: Conn 'Open -> Integer -> Conn 'Open
send (OpenConn s) n = OpenConn (s + n)
data Kind = KRead | KWrite
data Req (k :: Kind) where { Get :: Integer -> Req 'KRead; Put :: Integer -> Req 'KWrite }
data Resp (k :: Kind) where { Data :: Integer -> Resp 'KRead; Ack :: Resp 'KWrite }
serve :: Req k -> Resp k
serve r = case r of { Get k -> Data k; Put _ -> Ack }
fetch :: Integer -> Integer
fetch k = case serve (Get k) of { Data d -> d }
many :: [Conn 'Open] -> [Conn 'Open]
many = map (`send` 1)
