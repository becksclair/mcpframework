import std/tables
import std/options
import std/strformat
import std/times
import json_serialization
import json_serialization/value_ops
import std/asyncdispatch

type
  JsonRpcId* = string

  JsonRpcRequest* = object
    jsonrpc*: string
    `method`*: string
    id*: Option[JsonRpcId]
    params*: JsonString

  ErrorObject* = object
    code*: int
    message*: string
    data*: Option[JsonString]

  JsonRpcResponse* = object
    jsonrpc*: string
    id*: Option[JsonRpcId]
    result*: Option[JsonString]
    error*: Option[ErrorObject]

  DispatchHandler* = proc(params: JsonString): JsonString {.gcsafe.}
  AsyncDispatchHandler* = proc(params: JsonString): Future[JsonString] {.gcsafe.}

  Dispatcher* = ref object
    routes: Table[
      string, tuple[sync: Option[DispatchHandler], async: Option[AsyncDispatchHandler]]
    ]
    timeoutMs: int
    canceled: Table[string, bool]

proc newDispatcher*(timeoutMs = 30000): Dispatcher =
  Dispatcher(
    routes: initTable[
      string, tuple[sync: Option[DispatchHandler], async: Option[AsyncDispatchHandler]]
    ](),
    timeoutMs: timeoutMs,
    canceled: initTable[string, bool](),
  )

proc register*(d: Dispatcher, methodName: string, handler: DispatchHandler) =
  d.routes[methodName] = (some(handler), none(AsyncDispatchHandler))

proc registerAsync*(d: Dispatcher, methodName: string, handler: AsyncDispatchHandler) =
  d.routes[methodName] = (none(DispatchHandler), some(handler))

proc hasMethod*(d: Dispatcher, methodName: string): bool =
  methodName in d.routes

proc cancel*(d: Dispatcher, id: string) =
  d.canceled[id] = true

proc dispatch*(d: Dispatcher, req: JsonRpcRequest): JsonRpcResponse =
  ## Very small, synchronous dispatcher placeholder.
  result.jsonrpc = "2.0"
  result.id = req.id
  if req.`method` == "$/cancelRequest":
    let node = Json.decode(string(req.params), JsonValueRef[string])
    if not node.isNil and node.kind == JsonValueKind.Object and node.contains("id"):
      let idNode = node["id"]
      let cid =
        if idNode.kind == JsonValueKind.String:
          idNode.strVal
        else:
          $idNode.numVal.integer
      d.cancel(cid)
    result.result = some(JsonString("null"))
    return
  if req.`method` notin d.routes:
    result.error = some(
      ErrorObject(
        code: -32601,
        message: fmt"Method not found: {req.`method`}",
        data: none(JsonString),
      )
    )
    result.result = none(JsonString)
    return
  try:
    let tup = d.routes[req.`method`]
    let handler = tup.sync.get()
    let res = handler(req.params)
    result.result = some(res)
  except CatchableError as e:
    result.error =
      some(ErrorObject(code: -32000, message: e.msg, data: none(JsonString)))
    result.result = none(JsonString)

proc dispatchAsync*(
    d: Dispatcher, req: JsonRpcRequest
): Future[JsonRpcResponse] {.async.} =
  result.jsonrpc = "2.0"
  result.id = req.id
  if req.`method` == "$/cancelRequest":
    let node = Json.decode(string(req.params), JsonValueRef[string])
    if not node.isNil and node.kind == JsonValueKind.Object and node.contains("id"):
      let idNode = node["id"]
      let cid =
        if idNode.kind == JsonValueKind.String:
          idNode.strVal
        else:
          $idNode.numVal.integer
      d.cancel(cid)
    result.result = some(JsonString("null"))
    return
  if req.`method` notin d.routes:
    result.error = some(
      ErrorObject(
        code: -32601,
        message: fmt"Method not found: {req.`method`}",
        data: none(JsonString),
      )
    )
    result.result = none(JsonString)
    return
  let tup = d.routes[req.`method`]
  var fut: Future[JsonString]
  if tup.async.isSome:
    fut = tup.async.get()(req.params)
  else:
    proc runSync(): Future[JsonString] {.async.} =
      return tup.sync.get()(req.params)

    fut = runSync()
  when declared(withTimeout):
    if not await fut.withTimeout(d.timeoutMs):
      result.error = some(
        ErrorObject(code: -32000, message: "Request timed out", data: none(JsonString))
      )
      result.result = none(JsonString)
      if req.id.isSome:
        d.cancel(req.id.get())
      return
    else:
      result.result = some(await fut)
  else:
    # Fallback without built-in withTimeout
    var completed = false
    proc waiter() {.async.} =
      result.result = some(await fut)
      completed = true

    asyncCheck waiter()
    var waited = 0
    while not completed and waited < d.timeoutMs:
      await sleepAsync(10)
      waited += 10
    if not completed:
      result.error = some(
        ErrorObject(code: -32000, message: "Request timed out", data: none(JsonString))
      )
      result.result = none(JsonString)
      if req.id.isSome:
        d.cancel(req.id.get())

