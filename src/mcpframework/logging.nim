import std/logging
import std/options
import std/times
import std/tables
import json_serialization
import ./session
import ./context

type
  LogLevel* = enum
    llDebug = "debug"
    llInfo = "info" 
    llWarn = "warn"
    llError = "error"

  LogEntry* = object
    level*: LogLevel
    message*: string
    timestamp*: DateTime
    source*: Option[string]
    data*: Option[JsonString]

  LogNotification* = object
    jsonrpc*: string
    `method`*: string
    params*: LogNotificationParams

  LogNotificationParams* = object
    level*: LogLevel
    message*: string
    data*: Option[JsonString]
    logger*: Option[string]

  SessionLogLevel* = object
    level*: LogLevel

  McpLogger* = ref object
    defaultLevel*: LogLevel
    sessionLevels*: Table[string, LogLevel]
    enabled*: bool
    fallbackLogger*: Logger

proc newMcpLogger*(defaultLevel = llInfo, fallbackLogger: Logger = nil): McpLogger =
  McpLogger(
    defaultLevel: defaultLevel,
    sessionLevels: initTable[string, LogLevel](),
    enabled: true,
    fallbackLogger: fallbackLogger
  )

var globalLogger* {.threadvar.}: McpLogger

proc ensureLogger*() =
  if globalLogger.isNil:
    globalLogger = newMcpLogger()

proc setSessionLogLevel*(sessionId: string, level: LogLevel) =
  ensureLogger()
  globalLogger.sessionLevels[sessionId] = level

proc getSessionLogLevel*(sessionId: string): LogLevel =
  ensureLogger()
  globalLogger.sessionLevels.getOrDefault(sessionId, globalLogger.defaultLevel)

proc levelToStdLevel(level: LogLevel): Level =
  case level
  of llDebug: lvlDebug
  of llInfo: lvlInfo
  of llWarn: lvlWarn
  of llError: lvlError

proc shouldLog*(level: LogLevel, sessionId: string = ""): bool =
  ensureLogger()
  if not globalLogger.enabled:
    return false
    
  let minLevel = if sessionId.len > 0:
    getSessionLogLevel(sessionId)
  else:
    globalLogger.defaultLevel
    
  return level >= minLevel

proc createLogNotification*(level: LogLevel, message: string, data = none(JsonString), logger = none(string)): LogNotification =
  LogNotification(
    jsonrpc: "2.0",
    `method`: "notifications/message",
    params: LogNotificationParams(
      level: level,
      message: message,
      data: data,
      logger: logger
    )
  )

proc emitLogNotification*(level: LogLevel, message: string, data = none(JsonString), logger = none(string)) {.gcsafe.} =
  ## Emit a log notification via SSE if we have a session context
  if currentRequest.isNil or currentRequest.store.isNil or currentRequest.sessionId.isNone:
    return
    
  let sessionId = currentRequest.sessionId.get()
  
  if not shouldLog(level, sessionId):
    return
    
  let notification = createLogNotification(level, message, data, logger)
  let notificationJson = Json.encode(notification)
  
  discard currentRequest.store.append(sessionId, "log", notificationJson)

proc logDebug*(message: string, data = none(JsonString)) =
  emitLogNotification(llDebug, message, data)
  
  ensureLogger()
  if not globalLogger.fallbackLogger.isNil:
    globalLogger.fallbackLogger.log(lvlDebug, message)

proc logInfo*(message: string, data = none(JsonString)) {.gcsafe.} =
  emitLogNotification(llInfo, message, data)
  
  ensureLogger()
  if not globalLogger.fallbackLogger.isNil:
    globalLogger.fallbackLogger.log(lvlInfo, message)

proc logWarn*(message: string, data = none(JsonString)) =
  emitLogNotification(llWarn, message, data)
  
  ensureLogger()
  if not globalLogger.fallbackLogger.isNil:
    globalLogger.fallbackLogger.log(lvlWarn, message)

proc logError*(message: string, data = none(JsonString)) =
  emitLogNotification(llError, message, data)
  
  ensureLogger()
  if not globalLogger.fallbackLogger.isNil:
    globalLogger.fallbackLogger.log(lvlError, message)

# For stdio transport - fallback to regular logging
proc logToStdout*(level: LogLevel, message: string) =
  ensureLogger()
  if globalLogger.fallbackLogger.isNil:
    globalLogger.fallbackLogger = newConsoleLogger()
  
  globalLogger.fallbackLogger.log(levelToStdLevel(level), message)

# Template for easy logging with automatic level detection
template withLogging*(body: untyped): untyped =
  try:
    body
  except CatchableError as e:
    logError("Exception in operation: " & e.msg)
    raise e

# Enhanced session logging
proc enableSessionLogging*(sessionId: string, level = llInfo) =
  setSessionLogLevel(sessionId, level)
  logInfo("Logging enabled for session " & sessionId & " at level " & $level)

proc disableSessionLogging*(sessionId: string) =
  ensureLogger()
  globalLogger.sessionLevels.del(sessionId)
  logInfo("Logging disabled for session " & sessionId)

# Structured logging helpers
proc logWithData*[T](level: LogLevel, message: string, data: T) =
  let jsonData = some(JsonString(Json.encode(data)))
  
  case level
  of llDebug: logDebug(message, jsonData)
  of llInfo: logInfo(message, jsonData)
  of llWarn: logWarn(message, jsonData)
  of llError: logError(message, jsonData)

# Request logging middleware
proc logRequest*(methodName: string, params: JsonString) =
  logInfo("Request: " & methodName, some(params))

proc logResponse*(methodName: string, result: JsonString, duration: float = 0.0) =
  let msg = if duration > 0.0:
    "Response: " & methodName & " (" & $duration & "ms)"
  else:
    "Response: " & methodName
  logInfo(msg, some(result))