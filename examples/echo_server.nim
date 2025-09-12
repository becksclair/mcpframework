import mcpframework
import std/os
import std/strutils
import std/asyncdispatch

type
  EchoParams = object
    msg: string
  EchoResult = object
    msg: string

let echoTool = tool("echo", EchoParams, EchoResult):
  EchoResult(msg: params.msg)

when isMainModule:
  var server = build().stdio().withTools([echoTool]).withLogging("info").start()

  echo "Echo server started (stdio)."
  let secsEnv = getEnv("MCP_DEMO_RUN_SECONDS")
  if secsEnv.len > 0:
    let ms = strutils.parseInt(secsEnv) * 1000
    proc shutdown() {.async.} =
      await sleepAsync(ms)
      server.close()
      quit 0
    asyncCheck shutdown()
  runForever()

