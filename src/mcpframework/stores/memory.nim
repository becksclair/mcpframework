import std/tables
import std/times
import std/sequtils
import std/options
import std/asyncdispatch
import ./base

type
  MemoryEventStore* = ref object of EventStoreInterface
    events: Table[SessionId, seq[Event]]
    nextId: EventId
    createdAt: int64

proc newMemoryEventStore*(): MemoryEventStore =
  ## Create a new in-memory event store
  MemoryEventStore(
    events: initTable[SessionId, seq[Event]](),
    nextId: 1,
    createdAt: getTime().toUnix()
  )

# Implement the interface methods
method append*(store: MemoryEventStore, sessionId: SessionId, eventType, data: string): EventId =
  ## Append a new event and return its ID
  var eventList = store.events.getOrDefault(sessionId, @[])
  let eventId = store.nextId
  store.nextId += 1
  
  let event = createEvent(eventId, eventType, data)
  eventList.add(event)
  store.events[sessionId] = eventList
  
  return eventId

method getLastEventId*(store: MemoryEventStore, sessionId: SessionId): EventId =
  ## Get the ID of the most recent event for a session
  let eventList = store.events.getOrDefault(sessionId, @[])
  if eventList.len > 0:
    return eventList[^1].id
  return 0

method sliceFrom*(store: MemoryEventStore, sessionId: SessionId, lastEventId: EventId): seq[Event] =
  ## Get all events after the given event ID
  let eventList = store.events.getOrDefault(sessionId, @[])
  result = @[]
  for event in eventList:
    if event.id > lastEventId:
      result.add(event)

method clear*(store: MemoryEventStore, sessionId: SessionId) =
  ## Clear all events for a session
  store.events.del(sessionId)

method getEvents*(store: MemoryEventStore, sessionId: SessionId, filter: EventFilter): seq[Event] =
  ## Get events with filtering
  let eventList = store.events.getOrDefault(sessionId, @[])
  return filterEvents(eventList, filter)

method getAllSessions*(store: MemoryEventStore): seq[SessionId] =
  ## Get all active session IDs
  result = @[]
  for sessionId in store.events.keys:
    result.add(sessionId)

method getSessionEventCount*(store: MemoryEventStore, sessionId: SessionId): int =
  ## Get event count for a session
  let eventList = store.events.getOrDefault(sessionId, @[])
  return eventList.len

method getStats*(store: MemoryEventStore): EventStoreStats =
  ## Get storage statistics
  var totalEvents: int64 = 0
  var oldestId: Option[EventId] = none(EventId)
  var newestId: Option[EventId] = none(EventId)
  
  for eventList in store.events.values:
    totalEvents += eventList.len
    for event in eventList:
      if oldestId.isNone or event.id < oldestId.get():
        oldestId = some(event.id)
      if newestId.isNone or event.id > newestId.get():
        newestId = some(event.id)
  
  return EventStoreStats(
    totalEvents: totalEvents,
    totalSessions: store.events.len,
    oldestEventId: oldestId,
    newestEventId: newestId,
    storageSize: 0  # Memory usage estimation could be added
  )

method cleanup*(store: MemoryEventStore, olderThanSeconds: int64) =
  ## Remove events older than specified time
  let cutoffTime = getTime().toUnix() - olderThanSeconds
  
  for sessionId in store.events.keys:
    var eventList = store.events[sessionId]
    eventList = eventList.filter(proc(e: Event): bool = e.timestamp > cutoffTime)
    if eventList.len == 0:
      store.events.del(sessionId)
    else:
      store.events[sessionId] = eventList

method compactSession*(store: MemoryEventStore, sessionId: SessionId, keepLastN: int = 1000) =
  ## Keep only the most recent N events for a session
  if sessionId in store.events:
    var eventList = store.events[sessionId]
    if eventList.len > keepLastN:
      eventList = eventList[^keepLastN..^1]  # Keep last N events
      store.events[sessionId] = eventList

method configure*(store: MemoryEventStore, options: seq[(string, string)]) =
  ## Configure memory store (limited options available)
  for (key, value) in options:
    case key:
    of "cleanup_interval":
      # Could be used to set automatic cleanup intervals
      discard
    else:
      discard  # Ignore unknown options

method close*(store: MemoryEventStore) =
  ## Close and cleanup the memory store
  store.events.clear()
  store.nextId = 1

# Additional utility methods specific to memory store
proc getTotalMemoryUsage*(store: MemoryEventStore): int =
  ## Estimate memory usage in bytes (rough approximation)
  result = 0
  for eventList in store.events.values:
    for event in eventList:
      result += event.data.len + event.eventType.len + 32  # Rough overhead estimate

proc cloneSession*(store: MemoryEventStore, fromSessionId, toSessionId: SessionId): bool =
  ## Clone all events from one session to another
  if fromSessionId in store.events:
    let eventList = store.events[fromSessionId]
    var clonedEvents: seq[Event] = @[]
    
    for event in eventList:
      let newEventId = store.nextId
      store.nextId += 1
      clonedEvents.add(createEvent(newEventId, event.eventType, event.data, event.timestamp))
    
    store.events[toSessionId] = clonedEvents
    return true
  return false

proc debugDump*(store: MemoryEventStore): string =
  ## Create a debug dump of the store contents
  result = "MemoryEventStore Debug Dump:\n"
  result.add("Sessions: " & $store.events.len & "\n")
  result.add("Next ID: " & $store.nextId & "\n")
  
  for sessionId, eventList in store.events.pairs:
    result.add("Session: " & sessionId & " (" & $eventList.len & " events)\n")
    for event in eventList:
      result.add("  Event " & $event.id & " [" & event.eventType & "]: " & event.data[0..min(49, event.data.len-1)] & "\n")

# Backward compatibility functions are now in session.nim