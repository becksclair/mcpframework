import std/tables
import std/options
import std/strformat
import std/sequtils
import std/times
import json_serialization

type
  JsonRpcId* = string

  JsonRpcRequest* = object
    jsonrpc*: string
    `method`*: string
    id*: Option[JsonRpcId]
    params*: JsonString

  JsonRpcResponse* = object
    jsonrpc*: string
    id*: Option[JsonRpcId]
    result*: JsonString
    error*: Option[string]

  DispatchHandler* = proc (params: JsonString): JsonString {.gcsafe.}

  Dispatcher* = ref object
    routes: Table[string, DispatchHandler]
    timeoutMs: int

proc newDispatcher*(timeoutMs = 30000): Dispatcher =
  Dispatcher(routes: initTable[string, DispatchHandler](), timeoutMs: timeoutMs)

proc register*(d: Dispatcher, methodName: string, handler: DispatchHandler) =
  d.routes[methodName] = handler

proc hasMethod*(d: Dispatcher, methodName: string): bool = methodName in d.routes

proc dispatch*(d: Dispatcher, req: JsonRpcRequest): JsonRpcResponse =
  ## Very small, synchronous dispatcher placeholder.
  result.jsonrpc = "2.0"
  result.id = req.id
  if req.`method` notin d.routes:
    result.error = some(fmt"Method not found: {req.`method`}")
    result.result = JsonString("null")
    return
  try:
    let res = d.routes[req.`method`](req.params)
    result.result = res
  except CatchableError as e:
    result.error = some(e.msg)
    result.result = JsonString("null")
