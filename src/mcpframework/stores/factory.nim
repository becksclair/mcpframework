import std/strutils
import std/os
import ./base
import ./memory
import ./file

type
  EventStoreType* = enum
    estMemory = "memory"
    estFile = "file"
    
  EventStoreConfig* = object
    storeType*: EventStoreType
    baseDir*: string        # For file store
    maxFileSize*: int64     # For file store  
    options*: seq[(string, string)]  # Additional configuration

proc createEventStore*(config: EventStoreConfig): EventStoreInterface =
  ## Factory function to create event stores based on configuration
  case config.storeType:
  of estMemory:
    result = newMemoryEventStore()
  of estFile:
    let baseDir = if config.baseDir.len > 0: config.baseDir else: getTempDir() / "mcpframework_events"
    let maxFileSize = if config.maxFileSize > 0: config.maxFileSize else: 10 * 1024 * 1024
    result = newFileEventStore(baseDir, maxFileSize)
  
  # Apply additional configuration
  if config.options.len > 0:
    result.configure(config.options)

proc createDefaultMemoryStore*(): EventStoreInterface =
  ## Create a default memory-based event store
  let config = EventStoreConfig(
    storeType: estMemory,
    options: @[]
  )
  return createEventStore(config)

proc createDefaultFileStore*(baseDir: string = ""): EventStoreInterface =
  ## Create a default file-based event store
  let dir = if baseDir.len > 0: baseDir else: getTempDir() / "mcpframework_events"
  let config = EventStoreConfig(
    storeType: estFile,
    baseDir: dir,
    maxFileSize: 10 * 1024 * 1024,
    options: @[]
  )
  return createEventStore(config)

proc parseEventStoreConfig*(configStr: string): EventStoreConfig =
  ## Parse event store configuration from string
  ## Format: "type=memory" or "type=file,baseDir=/tmp/events,maxFileSize=5242880"
  result = EventStoreConfig(storeType: estMemory, options: @[])
  
  let parts = configStr.split(',')
  for part in parts:
    let keyValue = part.split('=', 1)
    if keyValue.len == 2:
      let key = keyValue[0].strip()
      let value = keyValue[1].strip()
      
      case key:
      of "type":
        case value:
        of "memory": result.storeType = estMemory
        of "file": result.storeType = estFile
        else: result.storeType = estMemory
      of "baseDir":
        result.baseDir = value
      of "maxFileSize":
        try:
          result.maxFileSize = parseInt(value)
        except ValueError:
          result.maxFileSize = 10 * 1024 * 1024
      else:
        result.options.add((key, value))

# Utility functions for testing and development
proc createTestEventStore*(): EventStoreInterface =
  ## Create an event store suitable for testing
  return createDefaultMemoryStore()

proc createProductionFileStore*(dataDir: string): EventStoreInterface =
  ## Create a production-ready file store with optimized settings
  let config = EventStoreConfig(
    storeType: estFile,
    baseDir: dataDir / "events",
    maxFileSize: 50 * 1024 * 1024,  # 50MB files
    options: @[
      ("compression", "true"),
      ("cleanup_interval", "3600")  # 1 hour
    ]
  )
  return createEventStore(config)