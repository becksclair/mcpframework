# This is just an example to get you started. You may wish to put all of your
# tests into a single file, or separate them into multiple `test1`, `test2`
# etc. files (better names are recommended, just make sure the name starts with
# the letter 't').
#
# To run these tests, simply execute `nimble test`.

import unittest
import mcpframework

type
  EchoParams = object
    msg: string
  EchoResult = object
    msg: string

suite "builder and registry compile":
  test "can build stdio server and register typed tool":
    let t1 = tool("echo", EchoParams, EchoResult):
      EchoResult(msg: params.msg)
    let r1 = resource "items":
      discard
    let p1 = prompt("simple", EchoParams):
      discard
    var b = build().stdio().withTools([t1]).withResources([r1]).withPrompts([p1]).withLogging()
    let h = b.start()
    check h != nil
