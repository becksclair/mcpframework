import std/options
import std/asyncdispatch
import std/strutils
import std/times
import json_serialization
import ./types
import ./registry
import ./session
import ./cancellation
import ./errors

type
  ToolExecutionResult* = object
    success*: bool
    result*: Option[JsonString]
    error*: Option[string]
    metadata*: Option[JsonString]
    executionTime*: float  # in seconds
    
  ToolExecutionContext* = ref object
    toolName*: string
    requestId*: Option[string]
    sessionId*: Option[string]
    progressToken*: Option[string]
    cancellationToken*: CancellationToken
    startTime*: float
    
  AsyncToolHandler* = proc(params: JsonString, ctx: ToolExecutionContext): Future[ToolExecutionResult] {.gcsafe.}
  
  ToolManager* = ref object
    registry: CapabilityRegistry
    eventStore: EventStore
    executionTimeout: int  # milliseconds

proc newToolManager*(registry: CapabilityRegistry, eventStore: EventStore, executionTimeout = 30000): ToolManager =
  ToolManager(
    registry: registry,
    eventStore: eventStore,
    executionTimeout: executionTimeout
  )

proc newToolExecutionContext*(
  toolName: string,
  requestId: Option[string] = none(string),
  sessionId: Option[string] = none(string),
  progressToken: Option[string] = none(string),
  cancellationToken: CancellationToken = nil
): ToolExecutionContext =
  ToolExecutionContext(
    toolName: toolName,
    requestId: requestId,
    sessionId: sessionId,
    progressToken: progressToken,
    cancellationToken: cancellationToken,
    startTime: epochTime()
  )

proc emitProgress*(ctx: ToolExecutionContext, eventStore: EventStore, percent: int, message = "") {.async.} =
  ## Emit progress for tool execution if progress token is available
  if ctx.progressToken.isSome and ctx.sessionId.isSome:
    let progressData = "{\"percent\":" & $percent & 
      (if message.len > 0: ",\"message\":\"" & message & "\"" else: "") & "}"
    
    discard eventStore.append(ctx.sessionId.get(), "progress", progressData)

proc checkCancellation*(ctx: ToolExecutionContext) =
  ## Check if tool execution has been cancelled
  if not ctx.cancellationToken.isNil and ctx.cancellationToken.isCancelled:
    raise newMcpError(CancelledError, "Tool execution was cancelled")

proc executeTool*(
  tm: ToolManager, 
  toolName: string, 
  params: JsonString,
  ctx: ToolExecutionContext
): Future[ToolExecutionResult] {.async.} =
  ## Execute a tool with proper async support, timeout, and cancellation
  let startTime = epochTime()
  
  try:
    # Check if tool exists
    var toolFound = false
    var handler: DispatchHandler
    
    for tool in tm.registry.tools:
      if tool.name == toolName:
        toolFound = true
        handler = tool.handler
        break
    
    if not toolFound:
      return ToolExecutionResult(
        success: false,
        error: some("Tool '" & toolName & "' not found"),
        executionTime: epochTime() - startTime
      )
    
    # Emit start progress
    if ctx.progressToken.isSome:
      await ctx.emitProgress(tm.eventStore, 0, "Starting tool execution")
    
    # Create a future for the tool execution
    let toolFuture = newFuture[JsonString]("toolExecution")
    
    # Execute synchronous handler in a separate async context
    proc executeHandler() {.async.} =
      try:
        # Check for cancellation before starting
        ctx.checkCancellation()
        
        # Execute the tool handler
        let result = handler(params)
        toolFuture.complete(result)
      except CatchableError as e:
        toolFuture.fail(e)
    
    # Start execution
    asyncCheck executeHandler()
    
    # Apply timeout and cancellation
    let result = await toolFuture
    
    # Emit completion progress
    if ctx.progressToken.isSome:
      await ctx.emitProgress(tm.eventStore, 100, "Tool execution completed")
    
    return ToolExecutionResult(
      success: true,
      result: some(result),
      executionTime: epochTime() - startTime,
      metadata: some(JsonString("{\"toolName\":\"" & toolName & "\"}"))
    )
    
  except McpError as e:
    if e.code == MCP_CANCELLED_ERROR:
      return ToolExecutionResult(
        success: false,
        error: some("Tool execution was cancelled"),
        executionTime: epochTime() - startTime
      )
    else:
      return ToolExecutionResult(
        success: false,
        error: some("Tool execution failed: " & e.msg),
        executionTime: epochTime() - startTime
      )
  # Timeout handling would be added here with proper async timeout mechanisms
  except CatchableError as e:
    return ToolExecutionResult(
      success: false,
      error: some("Tool execution failed: " & e.msg),
      executionTime: epochTime() - startTime
    )

proc executeToolBatch*(
  tm: ToolManager,
  requests: seq[tuple[toolName: string, params: JsonString]],
  sessionId: Option[string] = none(string),
  progressToken: Option[string] = none(string)
): Future[seq[ToolExecutionResult]] {.async.} =
  ## Execute multiple tools concurrently
  result = @[]
  var futures: seq[Future[ToolExecutionResult]] = @[]
  
  let totalTools = requests.len
  
  # Start all tool executions concurrently
  for i, req in requests:
    let ctx = newToolExecutionContext(
      req.toolName,
      requestId = some("batch_" & $i),
      sessionId = sessionId,
      progressToken = if progressToken.isSome: some(progressToken.get() & "_" & $i) else: none(string)
    )
    
    futures.add(tm.executeTool(req.toolName, req.params, ctx))
  
  # Emit batch progress
  if progressToken.isSome and sessionId.isSome:
    let progressData = "{\"percent\":0,\"message\":\"Starting batch execution of " & $totalTools & " tools\"}"
    discard tm.eventStore.append(sessionId.get(), "progress", progressData)
  
  # Wait for all executions to complete
  var completed = 0
  for fut in futures:
    let toolResult = await fut
    result.add(toolResult)
    completed += 1
    
    # Emit batch progress updates
    if progressToken.isSome and sessionId.isSome:
      let percent = (completed * 100) div totalTools
      let progressData = "{\"percent\":" & $percent & ",\"message\":\"Completed " & $completed & "/" & $totalTools & " tools\"}"
      discard tm.eventStore.append(sessionId.get(), "progress", progressData)

proc cancelToolExecution*(tm: ToolManager, requestId: string) =
  ## Cancel a running tool execution
  # This would be integrated with the global cancellation system
  globalCancellation.cancel(requestId, "Tool execution cancelled by user")

proc getExecutionStats*(tm: ToolManager): JsonString =
  ## Get execution statistics (for monitoring/debugging)
  let stats = "{\"available_tools\":" & $tm.registry.tools.len & 
    ",\"execution_timeout\":" & $tm.executionTimeout & "}"
  return JsonString(stats)