# This module provides backward compatibility and re-exports from the stores package
import ./stores/base
import ./stores/memory
import ./stores/file
import ./stores/factory

# Re-export types for backward compatibility
export SessionId, Event, EventId, EventStoreInterface

# Type alias for backward compatibility
type EventStore* = EventStoreInterface

# Factory functions for backward compatibility
proc newEventStore*(): EventStore =
  ## Create a new memory event store for backward compatibility
  createDefaultMemoryStore()

proc newFileEventStore*(baseDir: string): EventStore =
  ## Create a new file event store
  createDefaultFileStore(baseDir)

# Re-export the main types and functions
export base, memory, file, factory

