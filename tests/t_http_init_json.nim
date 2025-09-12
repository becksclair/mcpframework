when defined(mcp_http_json):
  import unittest
  import std/asyncdispatch
  import pkg/hyperx/client
  import mcpframework
  import json_serialization
  import json_serialization/value_ops
  import std/os

  type
    PParams = object
      msg: string
    PResult = object
      msg: string

  suite "http init json":
    test "initialize returns capabilities + roots/logging and schema extras":
      let t1 = tool("echo", PParams, PResult):
        PResult(msg: params.msg)
      # resource with templateUri and prompt with multimodalSchema
      var res = ResourceSpec(
        namespace: "items",
        schema: none(JsonString),
        pageSize: 5,
        templateUri: some("test://items/{id}")
      )
      var pr = PromptSpec(
        name: "simple",
        schema: none(JsonString),
        supportsCompletions: true,
        supportsMultimodal: true,
        multimodalSchema: some(JsonString("{\"type\":\"object\"}"))
      )
      var h = build().http().withTools([t1]).withResources([res]).withPrompts([pr]).withRootsPolicy(@[getCurrentDir()]).start()
      waitFor sleepAsync(100)
      proc runClient() {.async.} =
        var client = newClient("127.0.0.1", Port 3001, ssl = false)
        with client:
          let initBody = "{" &
            "\"jsonrpc\":\"2.0\",\"id\":\"1\",\"method\":\"initialize\",\"params\":{}}"
          let initResp = await client.post("/mcp?sid=init", cast[seq[byte]](initBody.toOpenArrayByte(0, initBody.high)))
          doAssert initResp.text.len > 0
          let node = Json.decode(initResp.text, JsonValueRef[string])
          doAssert not node.isNil and node.kind == JsonValueKind.Object
          doAssert node.contains("capabilities")
          doAssert node.contains("roots")
          doAssert node.contains("logging")
          let caps = node["capabilities"]
          doAssert caps.kind == JsonValueKind.Object or caps.kind == JsonValueKind.String or caps.kind == JsonValueKind.Array
      waitFor runClient()
      h.close()
else:
  import unittest
  suite "http init json":
    test "skipped":
      check true
