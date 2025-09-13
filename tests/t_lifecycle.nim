import unittest
import std/times
import std/asyncdispatch
import std/options
import ../src/mcpframework/lifecycle
import ../src/mcpframework/session

suite "lifecycle manager":
  test "creates and manages connections":
    let lm = newLifecycleManager()
    
    # Create a connection
    let conn = lm.createConnection("session1", some("test-client"), @["capability1"])
    check conn.sessionId == "session1"
    check conn.state == csUninitialized
    check conn.clientInfo.get() == "test-client"
    check conn.capabilities == @["capability1"]
    
    # Check connection retrieval
    let retrieved = lm.getConnection("session1")
    check retrieved.isSome
    check retrieved.get().sessionId == "session1"
    
    # Test state changes
    lm.setState("session1", csActive)
    let updated = lm.getConnection("session1")
    check updated.isSome
    check updated.get().state == csActive
    
    # Test connection removal
    check lm.removeConnection("session1") == true
    check lm.getConnection("session1").isNone
    
    # Test non-existent connection
    check lm.removeConnection("nonexistent") == false
  
  test "tracks connection statistics":
    let lm = newLifecycleManager()
    
    # Start with empty stats
    let emptyStats = lm.getConnectionStats()
    check emptyStats.total == 0
    check emptyStats.active == 0
    
    # Add some connections
    discard lm.createConnection("session1")
    discard lm.createConnection("session2")
    lm.setState("session1", csActive)
    lm.setState("session2", csInitializing)
    
    let stats = lm.getConnectionStats()
    check stats.total == 2
    check stats.active == 1
    check stats.initializing == 1
  
  test "cleans up idle connections":
    let lm = newLifecycleManager(maxIdleTime = 1)  # 1 second max idle
    
    discard lm.createConnection("session1")
    lm.setState("session1", csActive)
    
    # Should not be cleaned up immediately
    let removed1 = lm.cleanupIdleConnections()
    check removed1.len == 0
    
    # Manually set old timestamp for testing
    lm.setConnectionLastActivity("session1", getTime().toUnix() - 2)  # 2 seconds ago
    
    # Should be cleaned up now
    let removed2 = lm.cleanupIdleConnections()
    check removed2.len == 1
    check "session1" in removed2
    check lm.getConnection("session1").isNone
  
  test "activity updates":
    let lm = newLifecycleManager()
    
    discard lm.createConnection("session1")
    let initial = lm.getConnection("session1")
    
    # Update activity
    lm.updateActivity("session1")
    let updated = lm.getConnection("session1")
    
    check updated.isSome
    check updated.get().lastActivity >= initial.get().lastActivity
  
  test "connection age and idle time":
    let lm = newLifecycleManager()
    
    discard lm.createConnection("session1")
    
    # Test age calculation
    let age = lm.getConnectionAge("session1")
    check age.isSome
    check age.get() >= 0
    
    # Test idle time calculation
    let idleTime = lm.getConnectionIdleTime("session1")
    check idleTime.isSome
    check idleTime.get() >= 0
    
    # Test non-existent connection
    check lm.getConnectionAge("nonexistent").isNone
    check lm.getConnectionIdleTime("nonexistent").isNone
  
  test "state change callbacks":
    let lm = newLifecycleManager()
    var callbackCalled = false
    var capturedOldState: ConnectionState
    var capturedNewState: ConnectionState
    
    # Register callback
    lm.onStateChange proc(sessionId: SessionId, oldState, newState: ConnectionState) {.gcsafe.} =
      callbackCalled = true
      capturedOldState = oldState
      capturedNewState = newState
    
    # Create connection and change state
    discard lm.createConnection("session1")
    lm.setState("session1", csActive)
    
    check callbackCalled == true
    check capturedOldState == csUninitialized
    check capturedNewState == csActive