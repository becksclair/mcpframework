import std/options
import std/asyncdispatch
import std/times
import std/sequtils

type
  SessionId* = string
  EventId* = int64
  
  Event* = object
    id*: EventId
    data*: string
    eventType*: string
    timestamp*: int64  # Unix timestamp
    
  EventFilter* = object
    eventTypes*: Option[seq[string]]  # Filter by event types
    sinceId*: Option[EventId]        # Events after this ID
    limit*: Option[int]              # Maximum number of events
    
  EventStoreInterface* = ref object of RootObj
    ## Abstract interface for event storage backends
    
  EventStoreStats* = object
    totalEvents*: int64
    totalSessions*: int
    oldestEventId*: Option[EventId]
    newestEventId*: Option[EventId]
    storageSize*: int64  # bytes

# Core event store operations
method append*(store: EventStoreInterface, sessionId: SessionId, eventType, data: string): EventId {.base, gcsafe.} =
  ## Append a new event to the store and return its ID
  raise newException(CatchableError, "append not implemented")

method getLastEventId*(store: EventStoreInterface, sessionId: SessionId): EventId {.base, gcsafe.} =
  ## Get the ID of the most recent event for a session
  raise newException(CatchableError, "getLastEventId not implemented")

method sliceFrom*(store: EventStoreInterface, sessionId: SessionId, lastEventId: EventId): seq[Event] {.base, gcsafe.} =
  ## Get all events for a session after the given event ID
  raise newException(CatchableError, "sliceFrom not implemented")

method clear*(store: EventStoreInterface, sessionId: SessionId) {.base, gcsafe.} =
  ## Clear all events for a session
  raise newException(CatchableError, "clear not implemented")

# Advanced event store operations
method getEvents*(store: EventStoreInterface, sessionId: SessionId, filter: EventFilter): seq[Event] {.base, gcsafe.} =
  ## Get events with filtering support
  raise newException(CatchableError, "getEvents not implemented")

method getAllSessions*(store: EventStoreInterface): seq[SessionId] {.base, gcsafe.} =
  ## Get all active session IDs
  raise newException(CatchableError, "getAllSessions not implemented")

method getSessionEventCount*(store: EventStoreInterface, sessionId: SessionId): int {.base, gcsafe.} =
  ## Get the number of events for a session
  raise newException(CatchableError, "getSessionEventCount not implemented")

method getStats*(store: EventStoreInterface): EventStoreStats {.base, gcsafe.} =
  ## Get storage statistics
  raise newException(CatchableError, "getStats not implemented")

# Cleanup and maintenance operations
method cleanup*(store: EventStoreInterface, olderThanSeconds: int64) {.base, gcsafe.} =
  ## Remove events older than the specified time
  raise newException(CatchableError, "cleanup not implemented")

method compactSession*(store: EventStoreInterface, sessionId: SessionId, keepLastN: int = 1000) {.base, gcsafe.} =
  ## Compact a session by keeping only the most recent N events
  raise newException(CatchableError, "compactSession not implemented")

# Async operations for advanced stores
method appendAsync*(store: EventStoreInterface, sessionId: SessionId, eventType, data: string): Future[EventId] {.base, async.} =
  ## Async version of append for stores that support it
  result = store.append(sessionId, eventType, data)

method flushAsync*(store: EventStoreInterface): Future[void] {.base, async.} =
  ## Flush any pending writes to storage
  # Default implementation is a no-op
  discard

# Configuration and lifecycle
method configure*(store: EventStoreInterface, options: seq[(string, string)]) {.base, gcsafe.} =
  ## Configure the store with key-value options
  raise newException(CatchableError, "configure not implemented")

method close*(store: EventStoreInterface) {.base, gcsafe.} =
  ## Close the store and release resources
  raise newException(CatchableError, "close not implemented")

# Utility functions
proc createEvent*(id: EventId, eventType, data: string, timestamp: int64 = 0): Event =
  ## Create a new Event object
  let ts = if timestamp == 0: getTime().toUnix() else: timestamp
  Event(
    id: id,
    data: data,
    eventType: eventType,
    timestamp: ts
  )

proc filterEvents*(events: seq[Event], filter: EventFilter): seq[Event] =
  ## Apply a filter to a sequence of events
  result = events
  
  # Filter by event types
  if filter.eventTypes.isSome:
    let allowedTypes = filter.eventTypes.get()
    result = result.filter(proc(e: Event): bool = e.eventType in allowedTypes)
  
  # Filter by ID (events after sinceId)
  if filter.sinceId.isSome:
    let sinceId = filter.sinceId.get()
    result = result.filter(proc(e: Event): bool = e.id > sinceId)
  
  # Apply limit
  if filter.limit.isSome:
    let limit = filter.limit.get()
    if result.len > limit:
      result = result[0..<limit]

proc createDefaultFilter*(): EventFilter =
  ## Create a default filter with no restrictions
  EventFilter(
    eventTypes: none(seq[string]),
    sinceId: none(EventId),
    limit: none(int)
  )