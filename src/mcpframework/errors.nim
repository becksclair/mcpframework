import std/options
import json_serialization
import ./types

# Standard JSON-RPC 2.0 error codes
const
  JSON_RPC_PARSE_ERROR* = -32700
  JSON_RPC_INVALID_REQUEST* = -32600  
  JSON_RPC_METHOD_NOT_FOUND* = -32601
  JSON_RPC_INVALID_PARAMS* = -32602
  JSON_RPC_INTERNAL_ERROR* = -32603

# MCP-specific server error codes (range: -32000 to -32099)
const
  MCP_TIMEOUT_ERROR* = -32000
  MCP_CANCELLED_ERROR* = -32001
  MCP_RESOURCE_NOT_FOUND* = -32002
  MCP_RESOURCE_ACCESS_DENIED* = -32003
  MCP_TOOL_EXECUTION_ERROR* = -32004
  MCP_VALIDATION_ERROR* = -32005
  MCP_CONNECTION_ERROR* = -32006
  MCP_AUTHENTICATION_ERROR* = -32007
  MCP_AUTHORIZATION_ERROR* = -32008
  MCP_RATE_LIMIT_ERROR* = -32009
  MCP_SESSION_ERROR* = -32010

type
  McpErrorKind* = enum
    ParseError
    InvalidRequest
    MethodNotFound
    InvalidParams
    InternalError
    TimeoutError
    CancelledError
    ResourceNotFound
    ResourceAccessDenied
    ToolExecutionError
    ValidationError
    ConnectionError
    AuthenticationError
    AuthorizationError
    RateLimitError
    SessionError

  McpError* = object of CatchableError
    code*: int
    data*: Option[JsonString]

proc errorCode*(kind: McpErrorKind): int =
  case kind
  of ParseError: JSON_RPC_PARSE_ERROR
  of InvalidRequest: JSON_RPC_INVALID_REQUEST
  of MethodNotFound: JSON_RPC_METHOD_NOT_FOUND
  of InvalidParams: JSON_RPC_INVALID_PARAMS
  of InternalError: JSON_RPC_INTERNAL_ERROR
  of TimeoutError: MCP_TIMEOUT_ERROR
  of CancelledError: MCP_CANCELLED_ERROR
  of ResourceNotFound: MCP_RESOURCE_NOT_FOUND
  of ResourceAccessDenied: MCP_RESOURCE_ACCESS_DENIED
  of ToolExecutionError: MCP_TOOL_EXECUTION_ERROR
  of ValidationError: MCP_VALIDATION_ERROR
  of ConnectionError: MCP_CONNECTION_ERROR
  of AuthenticationError: MCP_AUTHENTICATION_ERROR
  of AuthorizationError: MCP_AUTHORIZATION_ERROR
  of RateLimitError: MCP_RATE_LIMIT_ERROR
  of SessionError: MCP_SESSION_ERROR

proc errorMessage*(kind: McpErrorKind): string =
  case kind
  of ParseError: "Parse error"
  of InvalidRequest: "Invalid Request"
  of MethodNotFound: "Method not found"
  of InvalidParams: "Invalid params"
  of InternalError: "Internal error"
  of TimeoutError: "Request timed out"
  of CancelledError: "Request was cancelled"
  of ResourceNotFound: "Resource not found"
  of ResourceAccessDenied: "Access to resource denied"
  of ToolExecutionError: "Tool execution failed"
  of ValidationError: "Validation failed"
  of ConnectionError: "Connection error"
  of AuthenticationError: "Authentication failed"
  of AuthorizationError: "Authorization failed"
  of RateLimitError: "Rate limit exceeded"
  of SessionError: "Session error"

proc newMcpError*(kind: McpErrorKind, message = "", data = none(JsonString)): ref McpError =
  let msg = if message.len > 0: message else: errorMessage(kind)
  result = newException(McpError, msg)
  result.code = errorCode(kind)
  result.data = data

proc createErrorResponse*(req: JsonRpcRequest, kind: McpErrorKind, message = "", data = none(JsonString)): JsonRpcResponse =
  result.jsonrpc = "2.0"
  result.id = req.id
  result.error = some(ErrorObject(
    code: errorCode(kind),
    message: if message.len > 0: message else: errorMessage(kind),
    data: data
  ))
  result.result = none(JsonString)

proc createErrorResponse*(id: Option[JsonRpcId], kind: McpErrorKind, message = "", data = none(JsonString)): JsonRpcResponse =
  result.jsonrpc = "2.0"
  result.id = id
  result.error = some(ErrorObject(
    code: errorCode(kind),
    message: if message.len > 0: message else: errorMessage(kind),
    data: data
  ))
  result.result = none(JsonString)

template tryCatch*(body: untyped): JsonRpcResponse =
  ## Helper template to wrap operations with standard error handling
  try:
    body
  except McpError as e:
    createErrorResponse(none(JsonRpcId), 
      case e.code
      of JSON_RPC_PARSE_ERROR: ParseError
      of JSON_RPC_INVALID_REQUEST: InvalidRequest
      of JSON_RPC_METHOD_NOT_FOUND: MethodNotFound
      of JSON_RPC_INVALID_PARAMS: InvalidParams
      of JSON_RPC_INTERNAL_ERROR: InternalError
      of MCP_TIMEOUT_ERROR: TimeoutError
      of MCP_CANCELLED_ERROR: CancelledError
      of MCP_RESOURCE_NOT_FOUND: ResourceNotFound
      of MCP_RESOURCE_ACCESS_DENIED: ResourceAccessDenied
      of MCP_TOOL_EXECUTION_ERROR: ToolExecutionError
      of MCP_VALIDATION_ERROR: ValidationError
      of MCP_CONNECTION_ERROR: ConnectionError
      of MCP_AUTHENTICATION_ERROR: AuthenticationError
      of MCP_AUTHORIZATION_ERROR: AuthorizationError
      of MCP_RATE_LIMIT_ERROR: RateLimitError
      of MCP_SESSION_ERROR: SessionError
      else: InternalError,
      e.msg, e.data)
  except TimeoutError:
    createErrorResponse(none(JsonRpcId), TimeoutError, "Operation timed out")
  except CatchableError as e:
    createErrorResponse(none(JsonRpcId), InternalError, "Internal server error: " & e.msg)