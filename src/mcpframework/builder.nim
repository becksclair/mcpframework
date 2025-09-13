import std/asyncdispatch
import ./registry
import ./core
import ./session
import ./handlers
import ./roots
import ./lifecycle
import ./transports/stdio
import ./transports/http as httpTransport

type
  TransportMode* = enum
    tmStdio
    tmHttp

  McpServerBuilder* = ref object
    mode: TransportMode
    httpAddr: string
    httpPort: int
    httpMode: httpTransport.HttpMode
    h2: bool
    tls: bool
    tools: seq[ToolSpec]
    resources: seq[ResourceSpec]
    prompts: seq[PromptSpec]
    loggingDefault: string
    roots: Roots
    allowClientRoots: bool

  ServerHandle* = ref object
    builder: McpServerBuilder
    stdio: StdioServer
    http: httpTransport.HttpServer
    registry: CapabilityRegistry
    dispatcher: Dispatcher
    store: EventStore
    roots: Roots
    lifecycle: LifecycleManager

proc build*(): McpServerBuilder =
  McpServerBuilder(
    mode: tmStdio,
    httpAddr: "127.0.0.1",
    httpPort: 3001,
    httpMode: HttpMode.streamable,
    h2: true,
    tls: false,
    tools: @[],
    resources: @[],
    prompts: @[],
    loggingDefault: "info",
    roots: nil,
    allowClientRoots: true,
  )

proc stdio*(b: McpServerBuilder): McpServerBuilder =
  b.mode = tmStdio
  b

proc httpServer*(b: McpServerBuilder): McpServerBuilder =
  b.mode = tmHttp
  b.httpAddr = "127.0.0.1"
  b.httpPort = 3001
  b.httpMode = httpTransport.HttpMode.streamable
  b.h2 = true
  b.tls = false
  b

template http*(b: McpServerBuilder): McpServerBuilder =
  httpServer(b)

## Additional http(..) overload with parameters can be added later.

## Parametrized variant to be added in a later iteration.

proc withTools*(b: McpServerBuilder, specs: openArray[ToolSpec]): McpServerBuilder =
  for s in specs:
    b.tools.add s
  b

proc withResources*(
    b: McpServerBuilder, specs: openArray[ResourceSpec]
): McpServerBuilder =
  for s in specs:
    b.resources.add s
  b

proc withPrompts*(b: McpServerBuilder, specs: openArray[PromptSpec]): McpServerBuilder =
  for s in specs:
    b.prompts.add s
  b

proc withLogging*(b: McpServerBuilder, defaultLevel = "info"): McpServerBuilder =
  b.loggingDefault = defaultLevel
  b

proc withRootsPolicy*(
    b: McpServerBuilder, allowList: seq[string], allowClientRoots: bool = true
): McpServerBuilder =
  b.roots = newRoots(allowList)
  b.allowClientRoots = allowClientRoots
  b

proc start*(b: McpServerBuilder): ServerHandle =
  var handle = ServerHandle(builder: b)
  handle.registry = newRegistry()
  for t in b.tools:
    handle.registry.register t
  for r in b.resources:
    handle.registry.register r
  for p in b.prompts:
    handle.registry.register p
  handle.dispatcher = core.newDispatcher()
  handle.store = newEventStore()
  handle.roots = b.roots
  handle.lifecycle = newLifecycleManager()
  
  # Set up lifecycle hooks
  handle.lifecycle.onStateChange do (sessionId: SessionId, oldState, newState: ConnectionState):
    echo "Connection ", sessionId, " state changed: ", oldState, " -> ", newState
  
  handle.lifecycle.onCleanup do (sessionId: SessionId):
    echo "Cleaning up connection: ", sessionId
    # Clean up session-specific resources
    handle.store.clear(sessionId)
  
  for t in handle.registry.tools:
    handle.dispatcher.register(t.name, t.handler)
  # Built-in handlers (initialize, resources, prompts)
  registerBuiltinHandlers(
    handle.dispatcher, handle.registry, handle.roots, b.allowClientRoots
  )
  
  # Start cleanup timer
  asyncCheck(handle.lifecycle.startCleanupTimer())
  
  case b.mode
  of tmStdio:
    handle.stdio = newStdioServer(handle.dispatcher)
    asyncCheck(handle.stdio.start())
  of tmHttp:
    let cfg = httpTransport.HttpServerCfg(
      host: b.httpAddr, port: Port(b.httpPort), mode: b.httpMode, h2: b.h2, tls: b.tls
    )
    handle.http =
      httpTransport.newHttpServer(cfg, handle.store, handle.dispatcher, handle.roots)
    asyncCheck(handle.http.start())
  return handle

proc close*(h: ServerHandle) =
  if not h.isNil:
    # Terminate all active connections
    if not h.lifecycle.isNil:
      let activeConnections = h.lifecycle.getActiveConnections()
      for conn in activeConnections:
        h.lifecycle.terminateConnection(conn.sessionId)
    
    if not h.stdio.isNil:
      h.stdio.stop()
    
    if not h.http.isNil:
      h.http.stop()

