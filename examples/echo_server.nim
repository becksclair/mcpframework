import mcpframework
import std/os
import std/asyncdispatch

type
  EchoParams = object
    msg: string
  EchoResult = object
    msg: string

let echoTool = tool "echo", EchoParams, EchoResult:
  EchoResult(msg: params.msg)

when isMainModule:
  var server = build().stdio().withTools([echoTool]).withLogging("info").start()
  echo "Echo server started (stdio). Press Ctrl+C to exit."
  # Keep process alive; transports are async.
  runForever()

