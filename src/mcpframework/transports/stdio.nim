import std/asyncdispatch
import std/strutils
import std/logging
import std/options
import json_serialization
import json_serialization/value_ops
import ../core
import ../context

type StdioServer* = ref object
  running: bool
  dispatcher: Dispatcher
  thr: Thread[StdioServer]

proc parseJsonRpc(line: string): bool =
  ## Simple check: must contain jsonrpc and method.
  result = line.find("\"jsonrpc\"") >= 0 and line.find("\"method\"") >= 0

proc stdioLoop(s: StdioServer) {.thread, nimcall.} =
  let logger = newConsoleLogger()
  s.running = true
  while s.running:
    var line: string
    try:
      line = stdin.readLine()
    except EOFError:
      break
    except CatchableError as e:
      logger.log(lvlError, "stdio read error: " & e.msg)
      break
    if line.len == 0:
      continue
    if not parseJsonRpc(line):
      continue
    # Parse minimal JSON-RPC as DOM
    var node = Json.decode(line, JsonValueRef[string])
    if node.isNil or node.kind != JsonValueKind.Object:
      continue
    var req: JsonRpcRequest
    req.jsonrpc =
      if node.contains("jsonrpc"):
        node["jsonrpc"].strVal
      else:
        "2.0"
    if not node.contains("method") or node["method"].kind != JsonValueKind.String:
      continue
    req.`method` = node["method"].strVal
    if node.contains("params"):
      let paramsStr = Json.encode(node["params"]) # encode subvalue
      req.params = JsonString(paramsStr)
    else:
      req.params = JsonString("null")
    if node.contains("id"):
      let idNode = node["id"]
      case idNode.kind
      of JsonValueKind.String:
        req.id = some(idNode.strVal)
      of JsonValueKind.Number:
        req.id = some($idNode.numVal.integer)
      else:
        req.id = none(JsonRpcId)
    else:
      req.id = none(JsonRpcId)
    # populate minimal request context (no session id on stdio)
    let rid =
      if req.id.isSome:
        some(req.id.get())
      else:
        none(string)
    
    # Create context safely without shared store/roots for stdio
    currentRequest =
      newRequestContext(none(string), none(string), s.dispatcher, nil, rid, nil)
    
    try:
      let resp = waitFor s.dispatcher.dispatchAsync(req)
      if resp.id.isSome:
        let respText = Json.encode(resp)
        stdout.writeLine(respText)
        stdout.flushFile()
    finally:
      # Always clean up context
      currentRequest = nil

proc stop*(s: StdioServer) =
  s.running = false

proc start*(s: StdioServer) {.async.} =
  createThread(s.thr, stdioLoop, s)

proc newStdioServer*(dispatcher: Dispatcher): StdioServer =
  StdioServer(running: false, dispatcher: dispatcher)

