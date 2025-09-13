import std/os
import std/strutils
import std/times
import std/json
import std/sequtils
import std/asyncdispatch
import std/tables
import std/algorithm
import std/options
import ./base

type
  FileEventStore* = ref object of EventStoreInterface
    baseDir: string
    nextId: EventId
    sessionDirs: Table[SessionId, string]
    maxFileSize: int64
    compressionEnabled: bool

proc initializeNextId(store: FileEventStore) =
  ## Initialize the next ID by scanning existing files
  var maxId: EventId = 0
  
  if dirExists(store.baseDir):
    for sessionDirPath in walkDir(store.baseDir):
      if sessionDirPath.kind == pcDir:
        for eventFile in walkDir(sessionDirPath.path):
          if eventFile.kind == pcFile and eventFile.path.endsWith(".jsonl"):
            try:
              for line in lines(eventFile.path):
                if line.strip().len > 0:
                  let eventJson = parseJson(line)
                  let eventId = eventJson["id"].getInt()
                  if eventId > maxId:
                    maxId = eventId
            except CatchableError:
              continue
  
  store.nextId = maxId + 1

proc getSessionDir(store: FileEventStore, sessionId: SessionId): string =
  ## Get the directory path for a session
  if sessionId in store.sessionDirs:
    return store.sessionDirs[sessionId]
  
  let sessionDir = store.baseDir / "session_" & sessionId
  if not dirExists(sessionDir):
    createDir(sessionDir)
  
  store.sessionDirs[sessionId] = sessionDir
  return sessionDir

proc getEventFileName(sessionDir: string, eventId: EventId): string =
  ## Get the filename for an event file
  return sessionDir / "events_" & $(eventId div 1000) & ".jsonl"

proc newFileEventStore*(baseDir: string, maxFileSize: int64 = 10 * 1024 * 1024): FileEventStore =
  ## Create a new file-based event store
  let store = FileEventStore(
    baseDir: baseDir,
    nextId: 1,
    sessionDirs: initTable[SessionId, string](),
    maxFileSize: maxFileSize,
    compressionEnabled: false
  )
  
  # Create base directory if it doesn't exist
  if not dirExists(baseDir):
    createDir(baseDir)
  
  # Initialize next ID from existing files
  initializeNextId(store)
  
  return store

proc readEventsFromFile(filePath: string, sinceId: EventId = 0): seq[Event] =
  ## Read events from a JSONL file
  result = @[]
  
  if not fileExists(filePath):
    return
  
  try:
    for line in lines(filePath):
      if line.strip().len > 0:
        let eventJson = parseJson(line)
        let event = Event(
          id: eventJson["id"].getInt(),
          data: eventJson["data"].getStr(),
          eventType: eventJson["eventType"].getStr(),
          timestamp: eventJson["timestamp"].getInt()
        )
        
        if event.id > sinceId:
          result.add(event)
  except CatchableError:
    # Handle corrupted files gracefully
    discard

proc writeEventToFile(filePath: string, event: Event) =
  ## Write an event to a JSONL file
  let eventJson = %*{
    "id": event.id,
    "data": event.data,
    "eventType": event.eventType,
    "timestamp": event.timestamp
  }
  
  let file = open(filePath, fmAppend)
  try:
    file.writeLine($eventJson)
  finally:
    file.close()

# Implement the interface methods
method append*(store: FileEventStore, sessionId: SessionId, eventType, data: string): EventId =
  ## Append a new event to the file store
  let eventId = store.nextId
  store.nextId += 1
  
  let sessionDir = store.getSessionDir(sessionId)
  let eventFile = getEventFileName(sessionDir, eventId)
  let event = createEvent(eventId, eventType, data)
  
  writeEventToFile(eventFile, event)
  
  return eventId

method getLastEventId*(store: FileEventStore, sessionId: SessionId): EventId =
  ## Get the ID of the most recent event for a session
  let sessionDir = store.getSessionDir(sessionId)
  var lastId: EventId = 0
  
  if dirExists(sessionDir):
    for eventFile in walkDir(sessionDir):
      if eventFile.kind == pcFile and eventFile.path.endsWith(".jsonl"):
        let events = readEventsFromFile(eventFile.path)
        for event in events:
          if event.id > lastId:
            lastId = event.id
  
  return lastId

method sliceFrom*(store: FileEventStore, sessionId: SessionId, lastEventId: EventId): seq[Event] =
  ## Get all events after the given event ID
  let sessionDir = store.getSessionDir(sessionId)
  result = @[]
  
  if dirExists(sessionDir):
    for eventFile in walkDir(sessionDir):
      if eventFile.kind == pcFile and eventFile.path.endsWith(".jsonl"):
        let events = readEventsFromFile(eventFile.path, lastEventId)
        result.add(events)
  
  # Sort by event ID to ensure proper ordering
  result.sort(proc(a, b: Event): int = 
    if a.id < b.id: -1
    elif a.id > b.id: 1
    else: 0
  )

method clear*(store: FileEventStore, sessionId: SessionId) =
  ## Clear all events for a session
  let sessionDir = store.getSessionDir(sessionId)
  
  if dirExists(sessionDir):
    removeDir(sessionDir)
    store.sessionDirs.del(sessionId)

method getEvents*(store: FileEventStore, sessionId: SessionId, filter: EventFilter): seq[Event] =
  ## Get events with filtering
  let sinceId = if filter.sinceId.isSome: filter.sinceId.get() else: 0
  let allEvents = store.sliceFrom(sessionId, sinceId)
  return filterEvents(allEvents, filter)

method getAllSessions*(store: FileEventStore): seq[SessionId] =
  ## Get all active session IDs
  result = @[]
  
  if dirExists(store.baseDir):
    for sessionDir in walkDir(store.baseDir):
      if sessionDir.kind == pcDir:
        let dirName = extractFilename(sessionDir.path)
        if dirName.startsWith("session_"):
          result.add(dirName[8..^1])  # Remove "session_" prefix

method getSessionEventCount*(store: FileEventStore, sessionId: SessionId): int =
  ## Get event count for a session
  let events = store.sliceFrom(sessionId, 0)
  return events.len

method getStats*(store: FileEventStore): EventStoreStats =
  ## Get storage statistics
  var totalEvents: int64 = 0
  var totalSessions = 0
  var oldestId: Option[EventId] = none(EventId)
  var newestId: Option[EventId] = none(EventId)
  var storageSize: int64 = 0
  
  if dirExists(store.baseDir):
    for sessionDir in walkDir(store.baseDir):
      if sessionDir.kind == pcDir:
        totalSessions += 1
        
        for eventFile in walkDir(sessionDir.path):
          if eventFile.kind == pcFile and eventFile.path.endsWith(".jsonl"):
            let fileInfo = getFileInfo(eventFile.path)
            storageSize += fileInfo.size
            
            let events = readEventsFromFile(eventFile.path)
            totalEvents += events.len
            
            for event in events:
              if oldestId.isNone or event.id < oldestId.get():
                oldestId = some(event.id)
              if newestId.isNone or event.id > newestId.get():
                newestId = some(event.id)
  
  return EventStoreStats(
    totalEvents: totalEvents,
    totalSessions: totalSessions,
    oldestEventId: oldestId,
    newestEventId: newestId,
    storageSize: storageSize
  )

method cleanup*(store: FileEventStore, olderThanSeconds: int64) =
  ## Remove events older than specified time
  let cutoffTime = getTime().toUnix() - olderThanSeconds
  
  for sessionId in store.getAllSessions():
    let sessionDir = store.getSessionDir(sessionId)
    
    for eventFile in walkDir(sessionDir):
      if eventFile.kind == pcFile and eventFile.path.endsWith(".jsonl"):
        let events = readEventsFromFile(eventFile.path)
        let recentEvents = events.filter(proc(e: Event): bool = e.timestamp > cutoffTime)
        
        if recentEvents.len == 0:
          # Remove the entire file if no recent events
          removeFile(eventFile.path)
        elif recentEvents.len < events.len:
          # Rewrite the file with only recent events
          removeFile(eventFile.path)
          for event in recentEvents:
            writeEventToFile(eventFile.path, event)

method compactSession*(store: FileEventStore, sessionId: SessionId, keepLastN: int = 1000) =
  ## Keep only the most recent N events for a session
  let allEvents = store.sliceFrom(sessionId, 0)
  
  if allEvents.len > keepLastN:
    # Clear the session and rewrite with only the last N events
    store.clear(sessionId)
    let recentEvents = allEvents[^keepLastN..^1]
    
    for event in recentEvents:
      let sessionDir = store.getSessionDir(sessionId)
      let eventFile = getEventFileName(sessionDir, event.id)
      writeEventToFile(eventFile, event)

method configure*(store: FileEventStore, options: seq[(string, string)]) =
  ## Configure the file store
  for (key, value) in options:
    case key:
    of "max_file_size":
      try:
        store.maxFileSize = parseInt(value)
      except ValueError:
        discard
    of "compression":
      store.compressionEnabled = value == "true"
    else:
      discard

method close*(store: FileEventStore) =
  ## Close the file store
  store.sessionDirs.clear()

# Async operations for better performance
method appendAsync*(store: FileEventStore, sessionId: SessionId, eventType, data: string): Future[EventId] {.async.} =
  ## Async version of append
  result = store.append(sessionId, eventType, data)

method flushAsync*(store: FileEventStore): Future[void] {.async.} =
  ## Flush is not needed for immediate file writes
  discard