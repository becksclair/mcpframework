import std/asyncdispatch
import std/logging
import std/strutils
import std/tables
import pkg/hyperx/server
import ../session
import ../core
import ../context
import json_serialization
import json_serialization/value_ops

type
  HttpMode* = enum
    streamable
    sseLegacy

  HttpServerCfg* = object
    host*: string
    port*: Port
    mode*: HttpMode
    h2*: bool
    tls*: bool

  HttpServer* = ref object
    cfg: HttpServerCfg
    server: ServerContext
    store: EventStore
    dispatcher: Dispatcher
    roots: Roots

proc newHttpServer*(
    cfg: HttpServerCfg, store: EventStore, dispatcher: Dispatcher, roots: Roots
): HttpServer =
  HttpServer(cfg: cfg, store: store, dispatcher: dispatcher, roots: roots)

proc stop*(s: HttpServer) =
  if not s.isNil and not s.server.isNil:
    s.server.close()

proc parseHeaders(data: string): Table[string, string] =
  result = initTable[string, string]()
  for line in data.splitLines():
    if line.len == 0:
      continue
    let idx = line.find(':')
    if idx > 0:
      let k = toLowerAscii(line[0 ..< idx])
      var v = line[min(idx + 1, line.len - 1) .. ^1]
      if v.len > 0 and v[0] == ' ':
        v = v[1 ..^ 1]
      result[k] = v

proc sendSseEvent(strm: ClientStream, e: Event) {.async.} =
  var payload = "id: " & $e.id & "\n"
  payload.add "event: " & e.eventType & "\n"
  for ln in e.data.splitLines():
    payload.add "data: " & ln & "\n"
  payload.add "\n"
  var payloadStr = new string
  payloadStr[] = payload
  await strm.sendBody(payloadStr)

proc extractSid(headers: Table[string, string], path: string): string =
  result = headers.getOrDefault("mcp-session-id")
  if result.len == 0:
    let q = path.find('?')
    if q >= 0:
      let qs = path[q + 1 ..^ 1]
      for part in qs.split('&'):
        if part.startsWith("sid="):
          result = part[4 ..^ 1]
          break

proc extractLastEventId(headers: Table[string, string]): int64 =
  ## Extract Last-Event-ID from headers for SSE resumability
  result = 0
  let lastEventId = headers.getOrDefault("last-event-id")
  if lastEventId.len > 0:
    try:
      result = parseInt(lastEventId)
    except ValueError:
      result = 0

proc handleGet(
    s: HttpServer, strm: ClientStream, headers: Table[string, string], path: string
) {.async, gcsafe.} =
  let sid = extractSid(headers, path)
  if sid.len == 0:
    await strm.sendHeaders(400)
    let msg = "Missing mcp-session-id"
    var msgStr = new string
    msgStr[] = msg
    await strm.sendBody(msgStr, finish = true)
    return
  # Extract Last-Event-ID for resumability
  var lastId = extractLastEventId(headers)
  
  # Send appropriate SSE headers for resumability
  await strm.sendHeaders(200, contentType = "text/event-stream")
  
  # Replay events from last known ID
  for e in s.store.sliceFrom(sid, lastId):
    await sendSseEvent(strm, e)
    lastId = e.id
  var ticks = 0
  const maxTicks = 1200 # 5 minutes max (1200 * 250ms)
  
  while ticks < maxTicks:
    try:
      let news = s.store.sliceFrom(sid, lastId)
      for e in news:
        await sendSseEvent(strm, e)
        lastId = e.id
      if ticks mod 20 == 0:
        var hb = Event(id: lastId, data: "ping", eventType: "heartbeat")
        await sendSseEvent(strm, hb)
      inc ticks
      await sleepAsync(250)
    except CatchableError:
      # Client disconnected or other error - exit cleanly
      break

proc handleDelete(
    s: HttpServer, strm: ClientStream, headers: Table[string, string]
) {.async, gcsafe.} =
  let sid = extractSid(headers, "/mcp")
  if sid.len == 0:
    await strm.sendHeaders(400)
    let msg = "Missing mcp-session-id"
    var msgStr = new string
    msgStr[] = msg
    await strm.sendBody(msgStr, finish = true)
    return
  s.store.clear(sid)
  await strm.sendHeaders(204)
  var done = new string
  done[] = ""
  await strm.sendBody(done, finish = true)

proc handlePost(
    s: HttpServer, strm: ClientStream, headers: Table[string, string], body: string
) {.async, gcsafe.} =
  let sid = extractSid(headers, "/mcp")
  if sid.len == 0:
    await strm.sendHeaders(400)
    var msg = new string
    msg[] = "Missing mcp-session-id"
    await strm.sendBody(msg, finish = true)
    return
  var node = Json.decode(body, JsonValueRef[string])
  if node.isNil or node.kind != JsonValueKind.Object:
    await strm.sendHeaders(400)
    let msg = "Invalid JSON-RPC"
    var msgStr = new string
    msgStr[] = msg
    await strm.sendBody(msgStr, finish = true)
    return
  var req: JsonRpcRequest
  req.jsonrpc =
    if node.contains("jsonrpc"):
      node["jsonrpc"].strVal
    else:
      "2.0"
  if not node.contains("method") or node["method"].kind != JsonValueKind.String:
    await strm.sendHeaders(400)
    let msg = "Missing method"
    var msgStr = new string
    msgStr[] = msg
    await strm.sendBody(msgStr, finish = true)
    return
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
  # establish request context for progress + cancellation
  var progTok: Option[string]
  if node.contains("params") and node["params"].kind == JsonValueKind.Object and
      node["params"].contains("_meta"):
    let meta = node["params"]["_meta"]
    if meta.kind == JsonValueKind.Object and meta.contains("progressToken") and
        meta["progressToken"].kind == JsonValueKind.String:
      progTok = some(meta["progressToken"].strVal)
  let rid =
    if req.id.isSome:
      some(req.id.get())
    else:
      none(string)
  currentRequest =
    newRequestContext(some(sid), progTok, s.dispatcher, s.store, rid, s.roots)
  let resp = await s.dispatcher.dispatchAsync(req)
  currentRequest = nil
  let respText = Json.encode(resp)
  discard s.store.append(sid, "message", respText)
  if body.find("progressToken") >= 0:
    discard s.store.append(sid, "progress", "{\"percent\":10}")
    discard s.store.append(sid, "progress", "{\"percent\":100}")
  # Return JSON immediately (in addition to enqueuing SSE)
  await strm.sendHeaders(
    200, contentType = "application/json", contentLen = respText.len
  )
  var outStr = new string
  outStr[] = respText
  await strm.sendBody(outStr, finish = true)

proc processStream(s: HttpServer): ServerCallback =
  return proc(server: ServerContext): ClientCallback =
    return proc(client: ClientContext): StreamCallback =
      return proc(strm: ClientStream) {.async, gcsafe.} =
        var hdrsBuf = new string
        await strm.recvHeaders(hdrsBuf)
        let headers = parseHeaders(hdrsBuf[])
        let httpMethod = headers.getOrDefault(":method")
        let path = headers.getOrDefault(":path")
        var bodyBuf = new string
        while not strm.recvEnded:
          bodyBuf[].setLen 0
          await strm.recvBody(bodyBuf)
        let body = bodyBuf[]
        if httpMethod == "GET" and path == "/mcp":
          await s.handleGet(strm, headers, path)
        elif httpMethod == "POST" and path == "/mcp":
          await s.handlePost(strm, headers, body)
        elif httpMethod == "DELETE" and path == "/mcp":
          await s.handleDelete(strm, headers)
        else:
          await strm.sendHeaders(404)
          let msg = "Not Found"
          var msgStr = new string
          msgStr[] = msg
          await strm.sendBody(msgStr, finish = true)

proc start*(s: HttpServer) {.async.} =
  let logger = newConsoleLogger()
  logger.log(
    lvlInfo, "Starting HTTP/2 server on " & $s.cfg.host & ":" & $int(s.cfg.port)
  )
  s.server = newServer(s.cfg.host, s.cfg.port, ssl = false)
  await s.server.serve(processStream(s))

