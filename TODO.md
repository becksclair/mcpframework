# MCPFramework TODO

## Implementation Status vs Specification

### ✅ Completed Features

**Core Infrastructure (40% complete)**
- ✅ JSON-RPC 2.0 dispatcher with async support
- ✅ Basic builder pattern API
- ✅ Tool/Resource/Prompt registry system
- ✅ Typed macros for tool definitions
- ✅ Stdio transport implementation
- ✅ Basic HTTP transport with HyperX
- ✅ Simple session/event store
- ✅ Echo examples (stdio + HTTP)

### ⚠️ Partially Implemented Features

**HTTP Transport (60% complete)**
- ✅ POST /mcp endpoint for JSON-RPC
- ✅ GET /mcp endpoint for SSE streaming
- ✅ Session management with mcp-session-id
- ⚠️ DELETE /mcp endpoint (basic implementation, needs testing)
- ❌ Last-Event-ID resumability support
- ❌ Proper Origin checks for security
- ❌ Authentication support
- ❌ TLS/SSL support

**MCP Protocol Compliance (50% complete)**
- ✅ Basic capability negotiation
- ✅ Tool invocation
- ⚠️ Resource listing (partial pagination)
- ⚠️ Resource subscriptions (stub implementation)
- ⚠️ Prompt completions (basic implementation)
- ❌ Progress token handling (stub only)
- ❌ Proper cancellation mechanism
- ❌ Logging notifications
- ❌ Roots protocol implementation

### ❌ Missing Features from Specification

**Phase 1 Requirements Not Yet Implemented**
- Proper event store persistence and resumability
- Complete SSE streaming with heartbeats and reconnection
- MCP error codes and standardized error handling
- Progress emission when `_meta.progressToken` is present
- Request cancellation and timeout handling
- Proper logging subsystem with per-session levels
- Roots capability integration

**Phase 2+ Features (Not Started)**
- Legacy SSE transport compatibility
- Filesystem guard module
- Bearer/mTLS authentication
- Pluggable event stores (Redis/file)
- Metrics and observability
- CLI tooling

---

## 🔴 CRITICAL ISSUES (Fix Immediately)

### 1. Memory Safety Violations - `transports/http.nim`
**Severity: CRITICAL** | **Risk: High** | **Files: http.nim**

**Problem**: Direct heap allocation with `new string` creates potential GC issues and memory leaks.

**Lines affected**: 55-56, 80-82, 112-114, 119-120, 194-195, 218-220

**Current code**:
```nim
var payload = new string
payload[] = "id: " & $e.id & "\n"
```

**Solution**: Replace with stack-allocated strings or proper ref handling
```nim
var payload = "id: " & $e.id & "\n"
# or for ref semantics:
var payload = newStringOfCap(256)
payload.add "id: " & $e.id & "\n"
```

### 2. Thread Safety Violations - `stdio.nim`, `context.nim`  
**Severity: CRITICAL** | **Risk: High** | **Files: stdio.nim:69-70, context.nim:15**

**Problem**: `currentRequest {.threadvar.}` accessed across thread boundaries without synchronization.

**Solution**: 
- Implement proper thread-local storage management
- Add synchronization for cross-thread access
- Consider using channels for thread communication

### 3. Out of Memory Error in Tests
**Severity: CRITICAL** | **Risk: High** | **Files: tests/t_roots_changed.nim**

**Problem**: Test crashes with "out of memory" during HTTP/2 server startup.

**Investigation needed**: 
- Memory leak in HTTP server initialization
- Infinite loop in SSE streaming
- Resource cleanup not happening

---

## 🟠 MAJOR ISSUES (Fix This Week)

### 4. Improper Exception Handling - `core.nim`
**Severity: MAJOR** | **Risk: Medium** | **Lines: 92-95, 147-163**

**Problem**: `except CatchableError` masks specific errors including system errors.

**Solution**: Catch specific exception types and provide proper JSON-RPC error responses.

### 5. Path Traversal Vulnerability - `roots.nim`  
**Severity: MAJOR** | **Risk: High** | **Lines: 16-22**

**Problem**: `startsWith` check insufficient for path traversal protection.

**Current code**:
```nim
if np.startsWith(nb): return true
```

**Solution**:
```nim
let canonical = canonicalizePath(np)  
let allowedCanonical = canonicalizePath(nb)
if canonical.startsWith(allowedCanonical & DirSep): return true
```

### 6. JSON Injection Risks - `registry.nim`
**Severity: MAJOR** | **Risk: Medium** | **Lines: 48, 62**

**Problem**: Unescaped JSON string building with user input.

**Solution**: Use proper JSON encoding functions instead of string concatenation.

### 7. Unused Imports Cleanup
**Severity: MINOR** | **Risk: Low** | **11 warnings from compiler**

Files with unused imports:
- `core.nim`: sequtils
- `registry.nim`: sequtils  
- `session.nim`: times, options, strutils
- `roots.nim`: paths, sequtils
- `context.nim`: tables
- `builder.nim`: options, logging, strformat
- `macros.nim`: context, core

---

## 🟡 ARCHITECTURE & PERFORMANCE ISSUES

### 8. Resource Leaks in HTTP Transport
**Severity: MAJOR** | **Risk: Medium** | **Lines: http.nim:95-104**

**Problem**: Infinite SSE loops without proper cleanup mechanisms.

**Solution**: Add connection state tracking and cleanup on disconnect.

### 9. Inefficient String Building
**Severity: MINOR** | **Risk: Low** | **Files: registry.nim:39-83, handlers.nim:13-20**

**Problem**: Manual string concatenation instead of efficient builders.

**Solution**: Use `strings.join()` or `StringBuffer` for better performance.

### 10. Blocking I/O in Async Context
**Severity: MINOR** | **Risk: Low** | **Lines: stdio.nim:24**

**Problem**: `stdin.readLine()` blocks in threaded context.

**Solution**: Use async I/O or proper thread isolation.

---

## 🔧 MISSING CORE FEATURES

### MCP Protocol Compliance
- [ ] **Progress Token Support**: Proper `_meta.progressToken` handling and emission
- [ ] **Cancellation Mechanism**: Implement request cancellation and timeouts
- [ ] **Error Standardization**: Use proper MCP error codes and formats
- [ ] **Logging Notifications**: Per-session logging with MCP `notifications/message`
- [ ] **Roots Integration**: Complete roots protocol with dynamic updates

### HTTP Transport Completeness  
- [ ] **SSE Resumability**: Implement Last-Event-ID support for reconnection
- [ ] **Origin Security**: Add Origin header validation for security
- [ ] **Authentication**: Implement bearer/mTLS authentication
- [ ] **Connection Management**: Proper lifecycle and cleanup
- [ ] **Rate Limiting**: Add request rate limiting and backpressure

### Session & State Management
- [ ] **Persistent Event Store**: Replace in-memory with pluggable storage
- [ ] **Session Recovery**: Implement session recovery after disconnect  
- [ ] **Connection Pooling**: Add efficient connection management
- [ ] **Memory Management**: Implement proper cleanup and GC management

---

## 🧪 TESTING & QUALITY

### Test Coverage
- [ ] **Unit Tests**: Add comprehensive unit tests for each module
- [ ] **Integration Tests**: HTTP/2 transport full flow testing
- [ ] **Protocol Compliance**: MCP specification compliance testing
- [ ] **Security Tests**: Path traversal and injection attack tests
- [ ] **Performance Tests**: Load and stress testing
- [ ] **Memory Tests**: Memory leak detection and GC testing

### Code Quality
- [ ] **Documentation**: Add comprehensive API documentation
- [ ] **Type Safety**: Improve type annotations and safety
- [ ] **Error Handling**: Standardize error handling patterns
- [ ] **Logging**: Add structured logging throughout
- [ ] **Metrics**: Add observability and metrics collection

---

## 📋 IMPLEMENTATION ROADMAP

### Phase 1: Critical Fixes (This Week)
1. ✅ **Day 1**: Fix memory safety violations
2. ✅ **Day 2**: Fix thread safety issues  
3. ✅ **Day 3**: Debug and fix OOM error in tests
4. ✅ **Day 4**: Clean up unused imports and warnings
5. ✅ **Day 5**: Fix path traversal vulnerability

### Phase 2: Core Feature Completion (Next 2 Weeks)
1. **Week 2**: Complete HTTP transport (SSE, Origin checks, auth)
2. **Week 3**: Implement missing MCP protocol features
3. **Week 4**: Add comprehensive error handling and logging

### Phase 3: Testing & Documentation (Week 5-6)
1. **Week 5**: Add unit and integration tests
2. **Week 6**: Add documentation and examples

### Phase 4: Advanced Features (Future)
1. Performance optimizations and connection pooling
2. Advanced authentication and security features  
3. CLI tooling and development utilities
4. Monitoring and observability features

---

## 🏁 SUCCESS CRITERIA

### Phase 1 Complete When:
- [ ] All tests pass without memory errors
- [ ] No compiler warnings 
- [ ] No critical security vulnerabilities
- [ ] Thread-safe operation confirmed

### MVP Complete When:  
- [ ] Full MCP protocol compliance for tools/resources/prompts
- [ ] HTTP/2 transport with SSE streaming works reliably
- [ ] Stdio transport handles all MCP operations
- [ ] Examples demonstrate all major features
- [ ] Basic security and authentication working

### Production Ready When:
- [ ] Comprehensive test coverage (>80%)
- [ ] Full security audit completed
- [ ] Performance benchmarks meet requirements  
- [ ] Documentation complete
- [ ] CLI tooling available

---

*Last Updated: 2025-09-13*
*Status: In Progress - Phase 1 Critical Fixes*