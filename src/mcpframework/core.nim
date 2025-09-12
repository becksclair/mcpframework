import std/tables
import std/options
import std/strformat
import json_serialization
import json_serialization/value_ops
import std/asyncdispatch
import ./types
import ./errors
import ./cancellation
import ./logging as mcpLogging

export types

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
  ## Synchronous dispatcher with enhanced error handling
  result.jsonrpc = "2.0"
  result.id = req.id
  
  # Log incoming request
  mcpLogging.logRequest(req.`method`, req.params)
  
  # Handle cancellation requests
  if req.`method` == "$/cancelRequest":
    ensureCancellationRegistry()
    let node = Json.decode(string(req.params), JsonValueRef[string])
    if not node.isNil and node.kind == JsonValueKind.Object and node.contains("id"):
      let idNode = node["id"]
      let cid =
        if idNode.kind == JsonValueKind.String:
          idNode.strVal
        else:
          $idNode.numVal.integer
      globalCancellation.cancel(cid)
      d.cancel(cid)
    result.result = some(JsonString("null"))
    mcpLogging.logInfo("Request cancelled: " & req.`method`)
    return
    
  # Check if method exists
  if req.`method` notin d.routes:
    result = createErrorResponse(req, MethodNotFound)
    mcpLogging.logWarn("Method not found: " & req.`method`)
    return
    
  # Execute handler with error handling
  try:
    let tup = d.routes[req.`method`]
    if tup.sync.isSome:
      let handler = tup.sync.get()
      let res = handler(req.params)
      result.result = some(res)
      mcpLogging.logResponse(req.`method`, res)
    else:
      result = createErrorResponse(req, InternalError, "No sync handler available")
  except McpError as e:
    result = createErrorResponse(req, 
      case e.code
      of JSON_RPC_PARSE_ERROR: ParseError
      of JSON_RPC_INVALID_REQUEST: InvalidRequest
      of JSON_RPC_METHOD_NOT_FOUND: MethodNotFound
      of JSON_RPC_INVALID_PARAMS: InvalidParams
      of JSON_RPC_INTERNAL_ERROR: InternalError
      of MCP_TIMEOUT_ERROR: TimeoutError
      of MCP_CANCELLED_ERROR: CancelledError
      else: InternalError,
      e.msg, e.data)
    mcpLogging.logError("MCP Error in " & req.`method` & ": " & e.msg)
  except CatchableError as e:
    result = createErrorResponse(req, InternalError, "Internal server error: " & e.msg)
    mcpLogging.logError("Exception in " & req.`method` & ": " & e.msg)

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

