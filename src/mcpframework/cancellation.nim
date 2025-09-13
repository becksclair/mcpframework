import std/asyncdispatch
import std/tables
import std/options
import std/times
import ./errors
import ./context

type
  CancellationToken* = ref object
    cancelled*: bool
    reason*: string
    cancelledAt*: DateTime

  CancellationRegistry* = ref object
    tokens: Table[string, CancellationToken]
    timeouts: Table[string, Future[void]]

var globalCancellation* {.threadvar.}: CancellationRegistry

proc newCancellationRegistry*(): CancellationRegistry =
  CancellationRegistry(
    tokens: initTable[string, CancellationToken](),
    timeouts: initTable[string, Future[void]]()
  )

proc newCancellationToken*(): CancellationToken =
  CancellationToken(
    cancelled: false,
    reason: "",
    cancelledAt: now()
  )

proc cancel*(token: CancellationToken, reason = "Request cancelled") =
  if not token.cancelled:
    token.cancelled = true
    token.reason = reason
    token.cancelledAt = now()

proc isCancelled*(token: CancellationToken): bool =
  token.cancelled

proc throwIfCancelled*(token: CancellationToken) =
  if token.cancelled:
    raise newMcpError(CancelledError, token.reason)

proc register*(registry: CancellationRegistry, id: string, token: CancellationToken) =
  registry.tokens[id] = token

proc cancel*(registry: CancellationRegistry, id: string, reason = "Request cancelled") =
  if id in registry.tokens:
    registry.tokens[id].cancel(reason)
    
    # Cancel any associated timeout future
    if id in registry.timeouts:
      let timeoutFut = registry.timeouts[id]
      if not timeoutFut.finished:
        timeoutFut.fail(newException(CatchableError, "Cancelled"))
      registry.timeouts.del(id)

proc unregister*(registry: CancellationRegistry, id: string) =
  registry.tokens.del(id)
  if id in registry.timeouts:
    registry.timeouts[id].fail(newException(CatchableError, "Cancelled"))
    registry.timeouts.del(id)

proc withTimeoutAndCancellation*[T](fut: Future[T], timeoutMs: int, token: CancellationToken = nil): Future[T] {.async.} =
  ## Execute a future with timeout, optionally with cancellation token
  let timeoutFut = sleepAsync(timeoutMs)
  
  # Manual race implementation - check which completes first
  var completed = false
  var result: T
  var isTimeout = false
  
  # Start both operations
  proc waitForResult() {.async.} =
    try:
      result = await fut
      completed = true
    except CatchableError:
      completed = true
      raise
  
  proc waitForTimeout() {.async.} =
    await timeoutFut
    if not completed:
      isTimeout = true
      completed = true
  
  # Start both tasks
  let resultTask = waitForResult()
  let timeoutTask = waitForTimeout()
  
  asyncCheck resultTask
  asyncCheck timeoutTask
  
  # Wait for one to complete
  while not completed:
    # Check cancellation token periodically
    if not token.isNil and token.isCancelled:
      raise newMcpError(CancelledError, token.reason)
    await sleepAsync(10)  # Small delay to prevent busy waiting
  
  if isTimeout:
    raise newMcpError(TimeoutError, "Operation timed out after " & $timeoutMs & "ms")
  else:
    return result

proc withCancellation*[T](fut: Future[T], token: CancellationToken): Future[T] {.async.} =
  ## Execute a future with cancellation support
  if token.isNil:
    return await fut
  
  # Periodically check for cancellation
  proc cancellationChecker() {.async.} =
    while not fut.finished:
      token.throwIfCancelled()
      await sleepAsync(100)  # Check every 100ms
  
  let checker = cancellationChecker()
  
  try:
    let result = await fut
    checker.fail(newException(CatchableError, "Cancelled"))
    return result
  except CatchableError as e:
    checker.fail(newException(CatchableError, "Cancelled"))
    raise e

proc createTimeoutFuture*(registry: CancellationRegistry, id: string, timeoutMs: int) {.async.} =
  ## Create a timeout future that will cancel a request after the specified time
  await sleepAsync(timeoutMs)
  
  # If we reach here, the timeout expired
  if id in registry.tokens:
    registry.cancel(id, "Request timed out after " & $timeoutMs & "ms")

proc setupTimeout*(registry: CancellationRegistry, id: string, timeoutMs: int) =
  ## Setup a timeout for a request
  if timeoutMs > 0:
    let timeoutFut = createTimeoutFuture(registry, id, timeoutMs)
    registry.timeouts[id] = timeoutFut
    asyncCheck timeoutFut

# Initialize thread-local cancellation registry
proc ensureCancellationRegistry*() =
  if globalCancellation.isNil:
    globalCancellation = newCancellationRegistry()

# Enhanced context support
proc getCancellationToken*(): CancellationToken =
  ## Get cancellation token for current request
  if currentRequest.isNil or currentRequest.requestId.isNone:
    return nil
    
  ensureCancellationRegistry()
  let id = currentRequest.requestId.get()
  
  if id in globalCancellation.tokens:
    return globalCancellation.tokens[id]
  
  # Create new token for this request
  let token = newCancellationToken()
  globalCancellation.register(id, token)
  return token

proc cancelCurrentRequest*(reason = "Request cancelled") =
  ## Cancel the current request if available
  if currentRequest.isNil or currentRequest.requestId.isNone:
    return
    
  ensureCancellationRegistry()
  let id = currentRequest.requestId.get()
  globalCancellation.cancel(id, reason)