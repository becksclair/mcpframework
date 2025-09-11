when defined(mcp_http_integration):
  import unittest
  import std/asyncdispatch
  import pkg/hyperx/client
  import mcpframework

  type
    EchoParams = object
      msg: string
    EchoResult = object
      msg: string

  suite "http streamable":
    test "POST then GET SSE returns message":
      let t1 = tool("echo", EchoParams, EchoResult):
        EchoResult(msg: params.msg)
      var h = build().http().withTools([t1]).start()
      waitFor sleepAsync(100)
      proc runClient() {.async.} =
        var client = newClient("127.0.0.1", Port 3001, ssl = false)
        with client:
          let body = "{" &
            "\"jsonrpc\":\"2.0\",\"id\":\"1\",\"method\":\"echo\",\"params\":{\"msg\":\"hi\"}}"
          let resp = await client.post("/mcp?sid=test", cast[seq[byte]](body.toOpenArrayByte(0, body.high)))
          doAssert ":status: 202" in resp.headers
          let strm = client.newClientStream()
          with strm:
            await strm.sendHeaders(hmGet, "/mcp?sid=test", accept = "text/event-stream")
            var headers = new string
            await strm.recvHeaders(headers)
            doAssert headers[].contains(":status: 200")
            var chunk = new string
            await strm.recvBody(chunk)
            doAssert chunk[].contains("data:")
            doAssert chunk[].contains("\"result\"")
      waitFor runClient()
      h.close()
      waitFor runClient()
      h.close()
else:
  import unittest
  suite "http streamable":
    test "skipped":
      check true
