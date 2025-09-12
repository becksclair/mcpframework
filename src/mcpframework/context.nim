import std/options
import std/tables
import ./types
import ./session

type RequestContext* = ref object
  sessionId*: Option[string]
  progressToken*: Option[string]
  dispatcher*: Dispatcher
  store*: EventStore
  requestId*: Option[string]
  roots*: Roots

var currentRequest* {.threadvar.}: RequestContext

proc newRequestContext*(
    sessionId: Option[string],
    progressToken: Option[string],
    dispatcher: Dispatcher,
    store: EventStore,
    requestId: Option[string],
    roots: Roots,
): RequestContext =
  RequestContext(
    sessionId: sessionId,
    progressToken: progressToken,
    dispatcher: dispatcher,
    store: store,
    requestId: requestId,
    roots: roots,
  )

proc emitProgress*(percent: int) =
  if currentRequest.isNil or currentRequest.store.isNil:
    return
  if currentRequest.sessionId.isSome and currentRequest.progressToken.isSome:
    let sid = currentRequest.sessionId.get()
    discard
      currentRequest.store.append(sid, "progress", "{\"percent\":" & $percent & "}")

proc isCanceled*(): bool =
  if currentRequest.isNil or currentRequest.requestId.isNone:
    return false
  let rid = currentRequest.requestId.get()
  # expose via helper since 'canceled' is internal; fall back to false if not found
  try:
    when compiles(currentRequest.dispatcher.canceled):
      return
        currentRequest.dispatcher.canceled.hasKey(rid) and
        currentRequest.dispatcher.canceled[rid]
  except CatchableError:
    discard
  return false

