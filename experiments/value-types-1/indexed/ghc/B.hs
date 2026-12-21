{-# LANGUAGE DataKinds #-}
module B where
import T
bad :: Integer -> Conn 'Open
bad u = if u > 0 then OpenConn 1 else ClosedConn
