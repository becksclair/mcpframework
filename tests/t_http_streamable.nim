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
          # Initialize capabilities
          let initBody = "{" &
            "\"jsonrpc\":\"2.0\",\"id\":\"2\",\"method\":\"initialize\",\"params\":{}}"
          let initResp = await client.post("/mcp?sid=test", cast[seq[byte]](initBody.toOpenArrayByte(0, initBody.high)))
          doAssert ":status: 202" in initResp.headers

          # Echo tool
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
            var gotResult = false
            var gotCaps = false
            var gotResUpdate = false
            for i in 0 .. 5:
              await strm.recvBody(chunk)
              if chunk[].len == 0: continue
              if chunk[].contains("\"result\""): gotResult = true
              if chunk[].contains("\"capabilities\""): gotCaps = true
              if chunk[].contains("event: resourceUpdate"): gotResUpdate = true
              if gotResult and gotCaps: break
            doAssert gotResult
            doAssert gotCaps

          # Now subscribe to resources and verify we receive a resourceUpdate event
          let subBody = "{" &
            "\"jsonrpc\":\"2.0\",\"id\":\"3\",\"method\":\"resources/subscribe\",\"params\":{}}"
          let subResp = await client.post("/mcp?sid=test", cast[seq[byte]](subBody.toOpenArrayByte(0, subBody.high)))
          doAssert ":status: 202" in subResp.headers
          let s2 = client.newClientStream()
          with s2:
            await s2.sendHeaders(hmGet, "/mcp?sid=test", accept = "text/event-stream")
            var headers2 = new string
            await s2.recvHeaders(headers2)
            doAssert headers2[].contains(":status: 200")
            var chunk2 = new string
            var sawUpdate = false
            for i in 0 .. 5:
              await s2.recvBody(chunk2)
              if chunk2[].contains("event: resourceUpdate"): 
                sawUpdate = true
                break
            doAssert sawUpdate

          # resources/list for items namespace (page=0, pageSize=5)
          let listBody = "{" &
            "\"jsonrpc\":\"2.0\",\"id\":\"4\",\"method\":\"resources/list\",\"params\":{\"namespace\":\"items\",\"page\":0,\"pageSize\":5}}"
          let listResp = await client.post("/mcp?sid=test", cast[seq[byte]](listBody.toOpenArrayByte(0, listBody.high)))
          doAssert ":status: 202" in listResp.headers
          let s3 = client.newClientStream()
          with s3:
            await s3.sendHeaders(hmGet, "/mcp?sid=test", accept = "text/event-stream")
            var headers3 = new string
            await s3.recvHeaders(headers3)
            doAssert headers3[].contains(":status: 200")
            var chunk3 = new string
            var sawList = false
            for i in 0 .. 6:
              await s3.recvBody(chunk3)
              if chunk3[].contains("\"items\":[1,2,3,4,5]"):
                sawList = true
                break
            doAssert sawList

          # prompts/completions for name="simple", prefix="a"
          let compBody = "{" &
            "\"jsonrpc\":\"2.0\",\"id\":\"5\",\"method\":\"prompts/completions\",\"params\":{\"name\":\"simple\",\"prefix\":\"a\"}}"
          let compResp = await client.post("/mcp?sid=test", cast[seq[byte]](compBody.toOpenArrayByte(0, compBody.high)))
          doAssert ":status: 202" in compResp.headers
          let s4 = client.newClientStream()
          with s4:
            await s4.sendHeaders(hmGet, "/mcp?sid=test", accept = "text/event-stream")
            var headers4 = new string
            await s4.recvHeaders(headers4)
            doAssert headers4[].contains(":status: 200")
            var chunk4 = new string
            var sawAlpha = false
            for i in 0 .. 6:
              await s4.recvBody(chunk4)
              if chunk4[].contains("\"items\":[\"alpha\""):
                sawAlpha = true
                break
            doAssert sawAlpha
      waitFor runClient()
      h.close()
else:
  import unittest
  suite "http streamable":
    test "skipped":
      check true
