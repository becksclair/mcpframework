import std/times
import std/tables
import std/asyncdispatch
import std/options
import ./types
import ./session

type
  ConnectionState* = enum
    csUninitialized = "uninitialized"
    csInitializing = "initializing"
    csActive = "active"
    csTerminating = "terminating"
    csTerminated = "terminated"
  
  ConnectionInfo* = object
    sessionId*: SessionId
    state*: ConnectionState
    createdAt*: int64
    lastActivity*: int64
    clientInfo*: Option[string]
    capabilities*: seq[string]
    
  LifecycleManager* = ref object
    connections*: Table[SessionId, ConnectionInfo]
    maxIdleTime*: int64  # seconds
    cleanupInterval*: int64  # seconds
    onConnectionStateChange*: Option[proc(sessionId: SessionId, oldState, newState: ConnectionState) {.gcsafe.}]
    onConnectionCleanup*: Option[proc(sessionId: SessionId) {.gcsafe.}]

proc newLifecycleManager*(
  maxIdleTime: int64 = 3600,  # 1 hour default
  cleanupInterval: int64 = 300  # 5 minutes default
): LifecycleManager =
  ## Create a new lifecycle manager
  LifecycleManager(
    connections: initTable[SessionId, ConnectionInfo](),
    maxIdleTime: maxIdleTime,
    cleanupInterval: cleanupInterval,
    onConnectionStateChange: none(proc(sessionId: SessionId, oldState, newState: ConnectionState) {.gcsafe.}),
    onConnectionCleanup: none(proc(sessionId: SessionId) {.gcsafe.})
  )

proc updateActivity*(lm: LifecycleManager, sessionId: SessionId) {.gcsafe.} =
  ## Update the last activity timestamp for a session
  if sessionId in lm.connections:
    lm.connections[sessionId].lastActivity = getTime().toUnix()

proc createConnection*(
  lm: LifecycleManager, 
  sessionId: SessionId, 
  clientInfo = none(string),
  capabilities: seq[string] = @[]
): ConnectionInfo {.gcsafe.} =
  ## Create a new connection
  let now = getTime().toUnix()
  let conn = ConnectionInfo(
    sessionId: sessionId,
    state: csUninitialized,
    createdAt: now,
    lastActivity: now,
    clientInfo: clientInfo,
    capabilities: capabilities
  )
  
  lm.connections[sessionId] = conn
  
  # Notify state change if handler is set
  if lm.onConnectionStateChange.isSome:
    lm.onConnectionStateChange.get()(sessionId, csTerminated, csUninitialized)
  
  return conn

proc setState*(lm: LifecycleManager, sessionId: SessionId, newState: ConnectionState) {.gcsafe.} =
  ## Change connection state with notification
  if sessionId in lm.connections:
    let oldState = lm.connections[sessionId].state
    lm.connections[sessionId].state = newState
    lm.updateActivity(sessionId)
    
    # Notify state change if handler is set
    if lm.onConnectionStateChange.isSome:
      lm.onConnectionStateChange.get()(sessionId, oldState, newState)

proc getConnection*(lm: LifecycleManager, sessionId: SessionId): Option[ConnectionInfo] {.gcsafe.} =
  ## Get connection info for a session
  if sessionId in lm.connections:
    return some(lm.connections[sessionId])
  return none(ConnectionInfo)

proc getAllConnections*(lm: LifecycleManager): seq[ConnectionInfo] {.gcsafe.} =
  ## Get all connection info
  result = @[]
  for conn in lm.connections.values:
    result.add(conn)

proc getActiveConnections*(lm: LifecycleManager): seq[ConnectionInfo] {.gcsafe.} =
  ## Get all active connections
  result = @[]
  for conn in lm.connections.values:
    if conn.state == csActive:
      result.add(conn)

proc removeConnection*(lm: LifecycleManager, sessionId: SessionId): bool {.gcsafe.} =
  ## Remove a connection
  if sessionId in lm.connections:
    let conn = lm.connections[sessionId]
    
    # Set state to terminated before removal
    if conn.state != csTerminated:
      lm.setState(sessionId, csTerminated)
    
    # Notify cleanup if handler is set
    if lm.onConnectionCleanup.isSome:
      lm.onConnectionCleanup.get()(sessionId)
    
    lm.connections.del(sessionId)
    return true
  return false

proc cleanupIdleConnections*(lm: LifecycleManager): seq[SessionId] {.gcsafe.} =
  ## Clean up idle connections and return removed session IDs
  result = @[]
  let now = getTime().toUnix()
  let cutoffTime = now - lm.maxIdleTime
  
  var toRemove: seq[SessionId] = @[]
  
  for sessionId, conn in lm.connections.pairs:
    if conn.lastActivity < cutoffTime and conn.state in {csActive, csUninitialized}:
      toRemove.add(sessionId)
  
  for sessionId in toRemove:
    if lm.removeConnection(sessionId):
      result.add(sessionId)

proc startCleanupTimer*(lm: LifecycleManager) {.async.} =
  ## Start periodic cleanup of idle connections
  while true:
    await sleepAsync(int(lm.cleanupInterval * 1000))  # Convert to milliseconds
    let removed = lm.cleanupIdleConnections()
    if removed.len > 0:
      echo "Cleaned up ", removed.len, " idle connections"

proc getConnectionStats*(lm: LifecycleManager): tuple[
  total: int,
  active: int,
  initializing: int,
  terminating: int,
  terminated: int
] {.gcsafe.} =
  ## Get connection statistics
  result = (total: 0, active: 0, initializing: 0, terminating: 0, terminated: 0)
  
  result.total = lm.connections.len
  
  for conn in lm.connections.values:
    case conn.state:
    of csActive:
      inc result.active
    of csInitializing:
      inc result.initializing
    of csTerminating:
      inc result.terminating
    of csTerminated:
      inc result.terminated
    else:
      discard

# Lifecycle hook registration
proc onStateChange*(
  lm: LifecycleManager, 
  handler: proc(sessionId: SessionId, oldState, newState: ConnectionState) {.gcsafe.}
) {.gcsafe.} =
  ## Register a state change handler
  lm.onConnectionStateChange = some(handler)

proc onCleanup*(
  lm: LifecycleManager,
  handler: proc(sessionId: SessionId) {.gcsafe.}
) {.gcsafe.} =
  ## Register a cleanup handler
  lm.onConnectionCleanup = some(handler)

# Integration helpers
proc initializeConnection*(lm: LifecycleManager, sessionId: SessionId) {.gcsafe.} =
  ## Mark connection as initialized
  lm.setState(sessionId, csInitializing)

proc activateConnection*(lm: LifecycleManager, sessionId: SessionId) {.gcsafe.} =
  ## Mark connection as active
  lm.setState(sessionId, csActive)

proc terminateConnection*(lm: LifecycleManager, sessionId: SessionId) {.gcsafe.} =
  ## Mark connection for termination
  lm.setState(sessionId, csTerminating)

proc isConnectionActive*(lm: LifecycleManager, sessionId: SessionId): bool {.gcsafe.} =
  ## Check if connection is active
  let conn = lm.getConnection(sessionId)
  if conn.isSome:
    return conn.get().state == csActive
  return false

proc getConnectionAge*(lm: LifecycleManager, sessionId: SessionId): Option[int64] {.gcsafe.} =
  ## Get connection age in seconds
  let conn = lm.getConnection(sessionId)
  if conn.isSome:
    let now = getTime().toUnix()
    return some(now - conn.get().createdAt)
  return none(int64)

proc getConnectionIdleTime*(lm: LifecycleManager, sessionId: SessionId): Option[int64] {.gcsafe.} =
  ## Get connection idle time in seconds
  let conn = lm.getConnection(sessionId)
  if conn.isSome:
    let now = getTime().toUnix()
    return some(now - conn.get().lastActivity)
  return none(int64)

# Test helpers
proc setConnectionLastActivity*(lm: LifecycleManager, sessionId: SessionId, timestamp: int64) {.gcsafe.} =
  ## Test helper to manually set last activity timestamp
  if sessionId in lm.connections:
    lm.connections[sessionId].lastActivity = timestamp