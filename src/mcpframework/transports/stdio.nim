import std/asyncdispatch
import std/strutils
import std/logging

type
  StdioServer* = ref object
    running: bool

proc start*(s: StdioServer) {.async.} =
  ## Placeholder: echo loop for now.
  s.running = true
  let logger = newConsoleLogger()
  while s.running:
    logger.log(lvlDebug, "stdio heartbeat")
    await sleepAsync(50)

proc stop*(s: StdioServer) =
  s.running = false

proc newStdioServer*(): StdioServer = StdioServer(running: false)
