# `mcpserver` Library Architecture

## High-level overview

`mcpframework` is a layered Nim library that lets authors implement complete MCP servers with a few lines (happy path), while exposing lower-level hooks for transport, scheduling, serialization, logging, and state if they need to tweak or override.

```
[ Application logic ]
        ▲    ▲    ▲
   Tools  Resources  Prompts   (ergonomic DSL/macros)
        │    │    │
     [Capability Registry + Schema/Validation]
                    │
        [MCP Core Server (JSON-RPC 2.0)]
                    │
     ┌──────────────┴───────────────────────┐
     │             Transports               │
     │  • stdio (JSON-RPC)                  │
     │  • HTTP Streamable (POST/GET)        │  ← spec’s current transport; SSE optional
     │  • HTTP+SSE (legacy, opt-in)         │
     │   (HTTP/2 by default via HyperX)     │
     └──────────────┬───────────────────────┘
                    │
            [Runtime & Utilities]
            • Session store (in-mem / pluggable)
            • Event streaming (SSE writer)
            • Progress, cancellation, logging
            • Roots support & directory guards
            • Auth & Origin checks
            • Observability hooks
```

### Why this shape

* **MCP conformance today**: Streamable HTTP replaces the old HTTP+SSE transport (SSE is deprecated but kept for compatibility). The spec explicitly warns about **Origin** checks and local binding for Streamable HTTP; we bake those into defaults. ([Model Context Protocol][1])
* **Reference behaviors to model**:

  * Streamable HTTP sessions keyed by `mcp-session-id` header with resumability via event store; GET upgrades to an SSE stream managed by the same transport. &#x20;
  * SSE legacy flow (`GET /sse` to open, POST `/message` with `sessionId`) for older clients. &#x20;
  * Roots lifecycle: declare capability, react to `roots/list_changed`, and replace access roots dynamically. &#x20;
  * Logging & per-session level management and message notifications.&#x20;
  * Progress tokens on tool calls, resource updates on a cadence.&#x20;
* **HTTP/2**: default transport for HTTP endpoints uses a **pure Nim HTTP/2 server** (HyperX) with impressive throughput and h2spec/h2load-tested design; SSE works fine over HTTP/2 and is widely supported by browsers as an EventSource stream. ([GitHub][2])

## Component breakdown

### 1) Ergonomic Public API (top layer)

* **Server builder**: `McpServer.build` with sane defaults and one-liners:

  * `.stdio()` or `.http(addr="127.0.0.1", port=3001, mode=streamable, h2=true)`
  * `.withTools`, `.withResources`, `.withPrompts` accept **declarative descriptors** (compile-time macros convert Nim types to JSON schemas and MCP registries).
  * `.withRootsPolicy(...)` sets allowed directories and integrates with MCP Roots protocol out of the box (dynamic replacement on `roots/list_changed`). Behavior mirrors the FS server: roots updates replace allow-list entirely. &#x20;
  * `.withAuth(...)` chooses `none | bearer | mtls` and **Origin allow-list** (default: `localhost` only, as the spec advises for Streamable HTTP). ([Model Context Protocol][1])
  * `.withLogging(...)` persists per-session level and exposes MCP `notifications/message`; on stdio, we provide a fallback handler similar to Everything’s manual implementation.&#x20;
  * `.withEventStore(inMemory|custom)` wires resumability for Streamable HTTP POST/GET cycles.&#x20;

* **Macros for ergonomics** (no runtime reflection):

  * `tool` macro: define name, params (Nim typed), and handler; auto-gen schema and register with MCP.
  * `resource` macro: define static/dynamic resource providers; supports pagination, subscriptions, and templates (Everything server paginates 10 items; template URIs like `test://static/resource/{id}`). &#x20;
  * `prompt` macro: define prompt metadata and optional argument completions (Everything shows simple/complex/resource prompts).&#x20;

* **Progress**: helpers to **emit progress** when requests carry `_meta.progressToken`, matching the “progress token” note in Everything.&#x20;

* **Sampling/Elicitation**: opt-in helpers for structured output schemas and elicitation flows (Everything demonstrates `startElicitation` and a `structuredContent` tool that returns output with a schema).&#x20;

### 2) MCP Core

* **JSON-RPC 2.0** request/response/cancellation, strict error codes, and session-aware routing. Spec-accurate JSON-RPC compliance with proper timeouts and cancel on timeout, per updated spec guidance. ([jsonrpc.org][3])
* **Capabilities registry** (tools/resources/prompts/roots/logging/sampling), with versioned negotiation.

### 3) Transports

* **stdio**: line-oriented JSON-RPC over stdin/stdout with graceful shutdown and cancellation.
* **HTTP (Streamable)**:

  * **POST `/mcp`** for client→server JSON-RPC messages; **GET `/mcp`** for SSE stream (server→client multi-message), both bound to a `mcp-session-id` and an **event store** for resumability. Mirrors the reference server flow. &#x20;
  * **DELETE `/mcp`** ends a session (spec mentions session termination; ref shows handler).&#x20;
  * **Security defaults**: check `Origin`, bind to `127.0.0.1` by default, require auth when bound to `0.0.0.0`. ([Model Context Protocol][1])
* **HTTP+SSE (legacy)**:

  * **GET `/sse`** to open stream; **POST `/message?sessionId=...`** for client→server messages (compat path, disabled by default). &#x20;
  * We document it as deprecated in spec and expose a switch to keep compatibility for older clients. ([Model Context Protocol][4])
* **HTTP/2**:

  * Default for HTTP endpoints via **HyperX** — a pure Nim HTTP/2 server with proven throughput (2M req/s benchmark) and design notes; SSE over HTTP/2 is fully viable. ([GitHub][2])

### 4) Runtime & Utilities

* **Session store**: In-memory default with interface for Redis/file/DB implementations; necessary for Streamable HTTP resumability (mirrors the ref server’s in-memory event store).&#x20;
* **SSE writer**: back-pressure aware emitter that formats `text/event-stream`, flushes frames, and sends heartbeats.
* **Roots subsystem**: capability flag `roots: { listChanged: true }`, server-side validation of client roots, and “replace-all” policy on `roots/list_changed` notification (exactly as the FS server). &#x20;
* **Filesystem guard** (optional module): Normalizes realpaths and rejects traversal outside allow-list (the FS server normalizes, resolves symlinks, and guards operations).&#x20;
* **Logging subsystem**: per-session log level, `notifications/message` emission, default periodic logs (toggleable), parity with Everything.&#x20;
* **Progress & cancellation**: helpers to generate progress notifications when `_meta.progressToken` is present; timeouts issue cancellation as the spec recommends.  ([Gist][5])

## Data flow (Streamable HTTP + SSE, HTTP/2)

```mermaid
sequenceDiagram
  participant C as MCP Client
  participant H as HTTP/2 Server (HyperX)
  participant S as McpServer
  participant E as EventStore

  C->>H: POST /mcp (initialize)
  H->>S: JSON-RPC initialize
  S->>E: create session + stream context
  S-->>H: JSON response (sessionId)
  H-->>C: 200 OK + body (JSON)

  C->>H: GET /mcp (SSE) with mcp-session-id
  H->>S: subscribe stream
  S-->>H: text/event-stream frames (progress, notifications, results)
  H-->>C: SSE streaming

  C->>H: POST /mcp (subsequent requests) with mcp-session-id
  H->>S: route to existing session
  S-->>E: append events for resumability
  S-->>H: immediate result or stream continuation

  C->>H: DELETE /mcp (terminate)
  H->>S: close session
  S->>E: purge session
```

(Shape mirrors the reference Streamable HTTP server with session reuse and GET for SSE.  )

## Key design decisions

* **Streamable HTTP as first-class**; **legacy SSE** supported behind a flag (spec depreciation but common in the wild). ([Model Context Protocol][4])
* **HTTP/2 baseline** (HyperX) for concurrency & performance; automatic HTTP/1.1 fallback (via the same HyperX server in h2c mode or a small httpbeast shim if needed). ([GitHub][2])
* **Origin & localhost defaults** on Streamable HTTP for security (spec requires this). ([Model Context Protocol][1])
* **Session scopes** for logging levels (Everything’s stdio note informs us to keep levels per session).&#x20;
* **Roots replacement semantics** for safe FS exposure.&#x20;

# Technology Stack

## Core

* **Nim 2.2.4** (stdlib `json`, `unittest`, `async*` for CLI and stdio pieces). ([Nim Programming Language][6])
* **JSON-RPC 2.0**: implement in-house (lean) or wrap **status-im/nim-json-rpc** for routing/marshalling if it fits (transport-agnostic). ([GitHub][7]) ([jsonrpc.org][3])
* **Serialization**: prefer **status-im/nim-json-serialization** for direct-to-type encode/decode (fast, no `JsonNode` hop). ([GitHub][8])
  (Fallback: stdlib `json` or **treeform/jsony** if users opt in. ([Nim Programming Language][9]))
* **HTTP/2**: **nitely/nim-hyperx** for server + SSE streaming over h2; supports h2c for plaintext and TLS+ALPN for full h2. ([GitHub][2])
* **SSE**: RFC/MDN semantics; EventSource over HTTP/2 works and browser stream limits are negotiated per h2 streams. ([MDN Web Docs][10])
* **Config**: **nimyaml** for file-based config, environment overrides. ([nimyaml.org][11])

## Test & tooling

* **Nimble** + stdlib **unittest** for unit/integration. ([Nim Programming Language][12])
* **HTTP/2 conformance**: **h2spec** and **h2load** in CI to validate HyperX endpoints (HyperX is tested with these tools). ([GitHub][2])
* **Streamable HTTP cross-tests**: follow the reference server behaviors (session reuse, 400 on missing session, resumability via Last-Event-ID). &#x20;
* **Property-like fuzz**: While Nim lacks a mainstream PBT library, we’ll include deterministic randomized tests inspired by PBT practice to shake parsers & routing (documented rationale). ([hypothesis.works][13])

# Implementation Roadmap

## Phase 1 — MVP (stdio + Streamable HTTP over HTTP/2)

1. **Core types & schemas**

   * Define MCP data types and error codes per spec version `2025-03-26`. ([Model Context Protocol][14])
   * Macros to derive JSON schemas from Nim object types (subset sufficient for MCP tool/prompt/resource argument shapes).
2. **MCP Core**

   * JSON-RPC dispatcher, timeouts, cancellation, progress.
3. **Transports**

   * **Stdio**: line-buffered read/write, graceful shutdown.
   * **Streamable HTTP** (HyperX):

     * POST `/mcp` route; GET `/mcp` for SSE; **DELETE** to end session. Match session init and reuse rules; integrate in-memory event store. &#x20;
     * Security defaults: Origin allow-list, localhost bind. ([Model Context Protocol][1])
4. **Ergonomic layer**

   * `McpServer.build` and `tool/resource/prompt` macros.
   * Defaults: periodic logging messages and resource update demo generators (toggleable), mirroring Everything cadence for quick validation.&#x20;
5. **Roots**

   * Capability advertise; fetch roots on init; handle `roots/list_changed` to replace allow-list.&#x20;

## Phase 2 — Legacy SSE transport + FS module

1. **Legacy SSE**:

   * GET `/sse` + POST `/message?sessionId=` compatibility mode (off by default).&#x20;
2. **Filesystem guard module**

   * Normalization, symlink resolution, allow-list enforcement (as in FS server).&#x20;

## Phase 3 — Observability, Auth, and Extensibility

* **Auth**: Bearer/mTLS pluggable checks; CORS as needed.
* **Metrics/log exporters**: pluggable sinks.
* **Pluggable event stores**: Redis/file adapters.
* **CLI**: scaffold project, validate config, run server in chosen mode.

# Performance Considerations

* **HTTP/2 concurrency** via HyperX; multiplexed streams minimize head-of-line blocking and reduce connection overhead. ([GitHub][2])
* **SSE over h2** is a simple text stream; we send **heartbeats** and support **Last-Event-ID** for replay (the reference GET handler checks this).&#x20;
* **Zero-copy path** for JSON when possible (nim-json-serialization) to avoid `JsonNode` overhead. ([GitHub][8])
* **Timeouts & cancellation** to prevent resource leaks; framework auto-cancels on elapsed time as per spec guidance. ([Gist][5])
* **Backpressure**: async write with pending-frame limits on SSE connections; drop strategy configurable.

# Security Considerations

* **Origin check** (required by spec) and **localhost binding** by default for Streamable HTTP to mitigate DNS rebinding. ([Model Context Protocol][1])
* **Auth**: bearer or mTLS, optional but recommended when not bound to localhost.
* **Roots**: **replace all** directories on client roots change; **normalize & resolve symlinks** to avoid traversal. &#x20;
* **Session termination**: DELETE route and server-side cleanup.&#x20;

# Testing Strategy (full suite)

## Layers & coverage

1. **Unit tests**

   * JSON-RPC parsing/validation, error mapping and cancellation.
   * Schema derivation macros produce correct JSON Schema fragments (goldens).
   * Roots state machine: init fetch → list\_changed → full replacement (assert invariants matching FS docs).&#x20;
   * Logging level precedence / filtering (per-session level).&#x20;
2. **Integration tests**

   * **stdio**: initialize, tool call with `_meta.progressToken`, progress notifications appear.&#x20;
   * **Streamable HTTP over HTTP/2**:

     * POST initialize → GET SSE stream → POST calls reuse session (400 on missing sid). &#x20;
     * Resumability via `Last-Event-ID`.&#x20;
     * DELETE terminates session; subsequent POST returns 400/Not Found.&#x20;
   * **SSE legacy** (opt-in): GET /sse, POST /message?sessionId; reconnect behavior. &#x20;
   * **Roots**: client advertises roots capability; server requests `roots/list` on init; then processes `roots/list_changed` and replaces allow-list.&#x20;
3. **Protocol compliance**

   * **h2spec + h2load** against our HyperX endpoint in CI (sanity & perf smoke). HyperX documents use of these tools. ([GitHub][2])
4. **Property-style fuzz**

   * Randomized JSON-RPC request generators and stream timing jitter across transports (documented properties rather than a formal PBT lib). ([hypothesis.works][13])

## Test utilities

* **In-proc client** for stdio and Streamable HTTP.
* **Golden files** for schemas and sample JSON-RPC envelopes.
* **Fixtures** for tool/resource/prompt demos mirroring Everything behaviors:

  * resources: 1–100; even plaintext, odd base64; pagination 10; subscription updates on cadence. &#x20;
  * logging timer cadence and stderr messages (toggleable in tests).&#x20;

# API Design (ergonomics vs. control)

## Ergonomic mode (90% case)

* **One builder call** to stand up a fully compliant server:

  * Provide tools/resources/prompts via macros; provide optional roots policy; choose `stdio` or `http` (h2 on by default).
* **Auto behaviors**:

  * Streamable HTTP session lifecycle, SSE stream attach, Origin checks, timeouts + cancellation, progress emission when token present, logging with per-session setLevel, roots list on init + updates.
* **Minimal code path** lets authors only write business logic for tools/resources/prompts; everything else is batteries-included.

## Expert mode (full control)

* Swap transports (pass your own server), override event store, customize schedulers, alter SSE buffering/heartbeat policy, override auth, shape logs/metrics exporters, and intercept raw JSON-RPC envelopes (before/after hooks).

# Public API surface (names & semantics, no code)

* **`McpServer`**

  * `build(…) -> ServerHandle`
  * `.stdio()` / `.http(addr, port, mode = streamable|sse, h2 = true|false, tls?)`
  * `.withTools(ToolSpec|ToolSpec[])`
  * `.withResources(ResourceSpec|ResourceSpec[])`
  * `.withPrompts(PromptSpec|PromptSpec[])`
  * `.withRootsPolicy(allowList?, allowClientRoots = true)`
  * `.withAuth(mode, config)`
  * `.withLogging(defaultLevel = "info", periodic = false, sink?)`
  * `.withEventStore(inMemory|custom)`
  * `.onBeforeDispatch(cb)` / `.onAfterDispatch(cb)` (raw envelope interceptors)
  * `.start()` / `.close()`
* **Macros**

  * `tool "name": (params: NimType) -> ResultType`

    * Generates MCP tool descriptor, Nim↔JSON marshaling, and JSON Schema for params.
  * `resource "namespace": provider(options…)`

    * Pagination, subscriptions (`subscribe`/`unsubscribe`), templates.
  * `prompt "name": (args: NimType) -> PromptDescriptor`

    * Supports completions and multimodal message definitions.
* **Utilities**

  * `emitProgress(token, percentage|message)`
  * `sendLog(level, data)`
  * `roots.replaceAll(newRoots)` and guard helpers for filesystem paths.
  * `withSession(ctx)` to access per-session metadata (id, log level, roots).

# Non-functional requirements

* **Performance**: HTTP/2 + zero-copy JSON path, async streaming, backpressure.
* **Security by default**: Origin check, localhost bind, authentication options, FS guards.
* **Compatibility**: Spec v2025-03-26; Streamable HTTP primary; SSE legacy optional. ([Model Context Protocol][14])
* **Maintainability**: small cohesive modules, no unnecessary abstractions.
* **Docs**: concise examples (no heavy codegen), cookbook for common patterns.

# Potential risks & mitigations

* **HTTP/2 corner cases** (flow control, stream resets): validate continuously with h2spec; loop in HyperX updates. ([Nitely’s blog][15])
* **SSE legacy complexity**: keep behind feature flag; default off; document deprecation. ([Model Context Protocol][4])
* **Schema gaps**: Nim lacks “official” JSON Schema derivation — our macro outputs the MCP-needed subset; allow users to provide hand-rolled schemas where needed.
* **Windows**: HyperX is pure Nim; if users demand HTTP/1.1 fallback on Windows, ship an optional `httpbeast` shim (document support matrix).

---

## Appendix — What we’re mirroring from the reference servers

* **Transports & commands** (stdio, sse, streamableHttp).&#x20;
* **SSE shape**: GET `/sse`, POST `/message?sessionId=...`. &#x20;
* **Streamable HTTP**: POST and GET `/mcp`, session reuse via `mcp-session-id`, event store for resumability, and close hooks. &#x20;
* **Roots lifecycle**: advertise capability, request on init, replace allow-list on `roots/list_changed`. &#x20;
* **Logging**: per-session setLevel and message notifications.&#x20;
* **Progress & cadences**: `_meta.progressToken` usage; periodic logging & resource updates.&#x20;

[1]: https://modelcontextprotocol.io/specification/2025-03-26/basic/transports?utm_source=chatgpt.com "Transports"
[2]: https://github.com/nitely/nim-hyperx?utm_source=chatgpt.com "nitely/nim-hyperx: Pure Nim http2 client and server"
[3]: https://www.jsonrpc.org/specification?utm_source=chatgpt.com "JSON-RPC 2.0 Specification"
[4]: https://modelcontextprotocol.io/legacy/concepts/transports?utm_source=chatgpt.com "Transports"
[5]: https://gist.github.com/hesreallyhim/d974990b8c80cf6f32b88bfe39b76f9a?utm_source=chatgpt.com "MCP specification collated into one file (v2025-03-26)"
[6]: https://nim-lang.org/docs/lib.html?utm_source=chatgpt.com "Nim Standard Library"
[7]: https://github.com/status-im/nim-json-rpc?utm_source=chatgpt.com "Nim library for implementing JSON-RPC clients and servers"
[8]: https://github.com/status-im/nim-json-serialization?utm_source=chatgpt.com "status-im/nim-json-serialization"
[9]: https://nim-lang.org/docs/json.html?utm_source=chatgpt.com "std/json"
[10]: https://developer.mozilla.org/en-US/docs/Web/API/Server-sent_events/Using_server-sent_events?utm_source=chatgpt.com "Using server-sent events - Web APIs | MDN - Mozilla"
[11]: https://nimyaml.org/?utm_source=chatgpt.com "NimYAML - NimYAML"
[12]: https://nim-lang.org/docs/unittest.html?utm_source=chatgpt.com "std/unittest"
[13]: https://hypothesis.works/articles/what-is-property-based-testing/?utm_source=chatgpt.com "definition of property based testing - Hypothesis"
[14]: https://modelcontextprotocol.io/specification/2025-03-26?utm_source=chatgpt.com "Specification"
[15]: https://nitely.github.io/2024/10/24/http-2-in-depth-server-client-design.html?utm_source=chatgpt.com "HTTP/2 in-depth server design | Nitely's blog"
