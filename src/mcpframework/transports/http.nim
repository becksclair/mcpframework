import std/asyncdispatch
import std/logging
import std/strutils
import std/tables
import pkg/hyperx/server
import ../session
import ../core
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

proc newHttpServer*(cfg: HttpServerCfg, store: EventStore, dispatcher: Dispatcher): HttpServer =
  HttpServer(cfg: cfg, store: store, dispatcher: dispatcher)

proc stop*(s: HttpServer) =
  if not s.isNil and not s.server.isNil:
    s.server.close()

proc parseHeaders(data: string): Table[string, string] =
  result = initTable[string, string]()
  for line in data.splitLines():
    if line.len == 0: continue
    let idx = line.find(':')
    if idx > 0:
      let k = toLowerAscii(line[0 ..< idx])
      var v = line[min(idx+1, line.len-1) .. ^1]
      if v.len > 0 and v[0] == ' ': v = v[1..^1]
      result[k] = v

proc sendSseEvent(strm: ClientStream, e: Event) {.async.} =
  var payload = new string
  payload[] = "id: " & $e.id & "\n"
  payload[].add "event: " & e.eventType & "\n"
  for ln in e.data.splitLines():
    payload[].add "data: " & ln & "\n"
  payload[].add "\n"
  await strm.sendBody(payload)

proc extractSid(headers: Table[string, string], path: string): string =
  result = headers.getOrDefault("mcp-session-id")
  if result.len == 0:
    let q = path.find('?')
    if q >= 0:
      let qs = path[q+1..^1]
      for part in qs.split('&'):
        if part.startsWith("sid="):
          result = part[4..^1]
          break

proc handleGet(s: HttpServer, strm: ClientStream, headers: Table[string, string], path: string) {.async.} =
  let sid = extractSid(headers, path)
  if sid.len == 0:
    await strm.sendHeaders(400)
    var msg = new string; msg[] = "Missing mcp-session-id"
    await strm.sendBody(msg, finish = true)
    return
  var lastId: int64 = 0
  if headers.hasKey("last-event-id"):
    try:
      lastId = parseInt(headers["last-event-id"]) 
    except CatchableError:
      discard
  await strm.sendHeaders(200, contentType = "text/event-stream")
  for e in s.store.sliceFrom(sid, lastId):
    await sendSseEvent(strm, e)
    lastId = e.id
  var ticks = 0
  while true:
    let news = s.store.sliceFrom(sid, lastId)
    for e in news:
      await sendSseEvent(strm, e)
      lastId = e.id
    if ticks mod 20 == 0:
      var hb = Event(id: lastId, data: "ping", eventType: "heartbeat")
      await sendSseEvent(strm, hb)
    inc ticks
    await sleepAsync(250)

proc handleDelete(s: HttpServer, strm: ClientStream, headers: Table[string, string]) {.async.} =
  let sid = extractSid(headers, "/mcp")
  if sid.len == 0:
    await strm.sendHeaders(400)
    var msg = new string; msg[] = "Missing mcp-session-id"
    await strm.sendBody(msg, finish = true)
    return
  s.store.clear(sid)
  await strm.sendHeaders(204)
  var done = new string; done[] = ""
  await strm.sendBody(done, finish = true)

proc handlePost(s: HttpServer, strm: ClientStream, headers: Table[string, string], body: string) {.async.} =
  let sid = extractSid(headers, "/mcp")
  if sid.len == 0:
    await strm.sendHeaders(400)
    var msg = new string; msg[] = "Missing mcp-session-id"
    await strm.sendBody(msg, finish = true)
    return
  var node = Json.decode(body, JsonValueRef[string])
  if node.isNil or node.kind != JsonValueKind.Object:
    await strm.sendHeaders(400)
    var msg = new string; msg[] = "Invalid JSON-RPC"
    await strm.sendBody(msg, finish = true)
    return
  var req: JsonRpcRequest
  req.jsonrpc = if node.contains("jsonrpc"): node["jsonrpc"].strVal else: "2.0"
  if not node.contains("method") or node["method"].kind != JsonValueKind.String:
    await strm.sendHeaders(400)
    var msg2 = new string; msg2[] = "Missing method"
    await strm.sendBody(msg2, finish = true)
    return
  req.`method` = node["method"].strVal
  if node.contains("params"):
    let paramsStr = Json.encode(node["params"])  # encode subvalue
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
  let resp = await s.dispatcher.dispatchAsync(req)
  let respText = Json.encode(resp)
  discard s.store.append(sid, "message", respText)
  if body.find("progressToken") >= 0:
    discard s.store.append(sid, "progress", "{\"percent\":10}")
    discard s.store.append(sid, "progress", "{\"percent\":100}")
  await strm.sendHeaders(202)
  var ack = new string; ack[] = ""
  await strm.sendBody(ack, finish = true)

proc processStream(s: HttpServer): ServerCallback =
  return proc (server: ServerContext): ClientCallback =
    return proc (client: ClientContext): StreamCallback =
      return proc (strm: ClientStream) {.async.} =
        var hdrs = new string
        await strm.recvHeaders(hdrs)
        let headers = parseHeaders(hdrs[])
        let httpMethod = headers.getOrDefault(":method")
        let path = headers.getOrDefault(":path")
        var body = new string
        while not strm.recvEnded:
          body[].setLen 0
          await strm.recvBody(body)
        if httpMethod == "GET" and path == "/mcp":
          await s.handleGet(strm, headers, path)
        elif httpMethod == "POST" and path == "/mcp":
          await s.handlePost(strm, headers, body[])
        elif httpMethod == "DELETE" and path == "/mcp":
          await s.handleDelete(strm, headers)
        else:
          await strm.sendHeaders(404)
          var msg = new string; msg[] = "Not Found"
          await strm.sendBody(msg, finish = true)

proc start*(s: HttpServer) {.async.} =
  let logger = newConsoleLogger()
  logger.log(lvlInfo, "Starting HTTP/2 server on " & $s.cfg.host & ":" & $int(s.cfg.port))
  s.server = newServer(s.cfg.host, s.cfg.port, ssl = false)
  await s.server.serve(processStream(s))
