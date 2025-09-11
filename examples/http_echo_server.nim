import mcpframework
import std/asyncdispatch
import std/os
import std/strutils

type
  EchoParams = object
    msg: string
  EchoResult = object
    msg: string

let echoTool = tool("echo", EchoParams, EchoResult):
  EchoResult(msg: params.msg)

when isMainModule:
  var server = build().http().withTools([echoTool]).withLogging("info").start()
  echo "HTTP echo server started on 127.0.0.1:3001 (HTTP/2)."
  let secsEnv = getEnv("MCP_DEMO_RUN_SECONDS")
  if secsEnv.len > 0:
    let ms = strutils.parseInt(secsEnv) * 1000
    proc shutdown() {.async.} =
      await sleepAsync(ms)
      server.close()
      quit 0
    asyncCheck shutdown()
  runForever()
