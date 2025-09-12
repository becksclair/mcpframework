import std/options
import std/asyncdispatch
import json_serialization
import ./session
import ./context

type
  ProgressEvent* = object
    progress*: int
    message*: Option[string]
    total*: Option[int]

  ProgressNotification* = object
    jsonrpc*: string
    `method`*: string
    params*: ProgressNotificationParams

  ProgressNotificationParams* = object
    progressToken*: string
    progress*: int
    message*: Option[string]
    total*: Option[int]

proc newProgressNotification*(token: string, progress: int, message = none(string), total = none(int)): ProgressNotification =
  ProgressNotification(
    jsonrpc: "2.0",
    `method`: "notifications/progress",
    params: ProgressNotificationParams(
      progressToken: token,
      progress: progress,
      message: message,
      total: total
    )
  )

proc emitProgressAsync*(percent: int, message = none(string), total = none(int)) {.async.} =
  ## Emit progress notification asynchronously via the event store
  if currentRequest.isNil or currentRequest.store.isNil:
    return
    
  if currentRequest.sessionId.isSome and currentRequest.progressToken.isSome:
    let token = currentRequest.progressToken.get()
    let sid = currentRequest.sessionId.get()
    
    # Create proper MCP progress notification
    let notification = newProgressNotification(token, percent, message, total)
    let notificationJson = Json.encode(notification)
    
    # Emit via event store for SSE delivery
    discard currentRequest.store.append(sid, "progress", notificationJson)

proc emitProgressMessage*(message: string, percent = none(int), total = none(int)) {.async.} =
  ## Emit a progress message with optional percentage
  let progress = percent.get(0)
  await emitProgressAsync(progress, some(message), total)

proc emitProgressComplete*(message = "Operation completed") {.async.} =
  ## Emit completion progress (100%)
  await emitProgressAsync(100, some(message))

proc withProgress*[T](fut: Future[T], token: string, steps: int = 100): Future[T] {.async.} =
  ## Wrapper that automatically emits progress for long-running operations
  if currentRequest.isNil or not currentRequest.progressToken.isSome:
    return await fut
    
  # Emit starting progress
  await emitProgressAsync(0, some("Starting operation"))
  
  # For now, just complete the future and emit completion
  # In a real implementation, we'd need the future to cooperatively emit progress
  let result = await fut
  await emitProgressComplete("Operation completed")
  
  return result

# Backward compatibility with the old emitProgress
proc emitProgress*(percent: int) =
  ## Synchronous progress emission (kept for backward compatibility)
  if currentRequest.isNil or currentRequest.store.isNil:
    return
  if currentRequest.sessionId.isSome and currentRequest.progressToken.isSome:
    let sid = currentRequest.sessionId.get()
    discard currentRequest.store.append(sid, "progress", "{\"percent\":" & $percent & "}")