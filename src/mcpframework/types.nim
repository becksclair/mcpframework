import std/options
import std/asyncdispatch
import std/tables
import json_serialization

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

  # Forward declarations to break circular dependencies
  Dispatcher* = ref object
    routes*: Table[
      string, tuple[sync: Option[DispatchHandler], async: Option[AsyncDispatchHandler]]
    ]
    timeoutMs*: int
    canceled*: Table[string, bool]
  
  Roots* = ref object
    allow*: seq[string]
  
  DispatchHandler* = proc(params: JsonString): JsonString {.gcsafe.}
  AsyncDispatchHandler* = proc(params: JsonString): Future[JsonString] {.gcsafe.}