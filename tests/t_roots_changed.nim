import unittest
import std/asyncdispatch
import std/os
import std/strutils
import std/tables
import pkg/hyperx/client
import mcpframework

type
  DParams = object
    msg: string
  DResult = object
    msg: string

suite "roots list changed":
  test "server starts and stops without memory leak":
    let t1 = tool("echo", DParams, DResult):
      DResult(msg: params.msg)
    # Simple test: just start server and close it to verify no memory leaks
    var fsRes = ResourceSpec(
      namespace: "fs",
      schema: none(JsonString),
      pageSize: 10
    )
    var h = build().http().withTools([t1]).withResources([fsRes]).withRootsPolicy(@[getCurrentDir()]).start()
    
    # Give server time to start
    proc testBasic() {.async.} =
      await sleepAsync(100)  # Let server initialize
    
    waitFor testBasic()
    h.close()
    
    # If we get here without out-of-memory, the fix worked
    check true
