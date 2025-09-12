# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

MCPFramework is an ergonomic MCP (Model Context Protocol) server framework written in Nim. It provides a builder pattern API for creating MCP servers with support for both stdio and HTTP transports.

## Development Commands

### Coding Style & Naming Conventions
- Indentation: 2 spaces; no tabs.
- Naming: Types use `PascalCase` (e.g., `Submodule`); procs/vars use `camelCase` (e.g., `initSubmodule`, `add`); modules/files are lowercase (e.g., `submodule.nim`).
- Formatting: Use `nimpretty` (example: `nimpretty --indent:2 --maxLineLen:150 src`). Keep lines readable (<=130 chars preferred).

### Build and Test
- `nimble build` - Build the project
- `nimble test` - Run unit tests
- `nimble check` - Run Nim syntax/semantic checks
- `nimble develop` — Installs a symlinked dev version for local projects.
- `nimble ci` - Run complete CI pipeline (checks, tests, h2spec/h2load if available)

### Examples
- `nimble runExample` - Run the stdio echo example (2 second timeout)
- `nimble runHttpExample` - Run the HTTP echo example (5 second timeout)
- `nim r --path:src examples/echo_server.nim` - Run stdio example manually
- `nim r --path:src examples/http_echo_server.nim` - Run HTTP example manually

### Single Test Execution
- `nim r tests/test1.nim` - Run individual test file
- Use `--path:src` flag when running examples or tests that import framework modules


## Project Structure & Module Organization
- Source code lives in `src/`. Public API is exposed via `src/mcpframework.nim`; internal modules go under `src/mcpframework/` (e.g., `src/mcpframework/submodule.nim`).
- Tests live in `tests/`. The `tests/config.nims` adds `src/` to the path so tests can import the library.
- Package metadata is in `mcpframework.nimble` (Nimble package file).

## Architecture

### Core Components

**Dispatcher** (`src/mcpframework/core.nim`): JSON-RPC request routing and handler management with async support, timeouts, and cancellation. Supports both sync and async handlers.

**Builder** (`src/mcpframework/builder.nim`): Fluent API for server configuration. Chain methods like `.stdio()`, `.httpServer()`, `.withTools()`, `.withResources()`, `.withPrompts()` before calling `.start()`.

**Registry** (`src/mcpframework/registry.nim`): Manages tool, resource, and prompt specifications with capability registration.

**Transports**:
- **stdio** (`src/mcpframework/transports/stdio.nim`): JSON-RPC over stdin/stdout
- **http** (`src/mcpframework/transports/http.nim`): HTTP transport with HTTP/2 support

### Typed Macros

**tool macro** (`src/mcpframework/macros.nim`): Creates type-safe MCP tools with automatic JSON schema generation:
```nim
let echoTool = tool("echo", EchoParams, EchoResult):
  EchoResult(msg: params.msg)
```

**resource/prompt macros**: Similar patterns for resources and prompts (basic implementations).

### Key Types

- `JsonRpcRequest/Response`: Core JSON-RPC message types with error handling
- `DispatchHandler`: Sync handler type `proc(params: JsonString): JsonString`
- `AsyncDispatchHandler`: Async handler type `proc(params: JsonString): Future[JsonString]`
- `ToolSpec/ResourceSpec/PromptSpec`: Capability specifications for MCP protocol

## Development Patterns

### Creating Tools
Use the `tool` macro with parameter and result types. The macro generates JSON schema and handles serialization:
```nim
type
  EchoParams = object
    msg: string
type
  EchoResult = object
    msg: string

let t = tool("echo", EchoParams, EchoResult):
  EchoResult(msg: params.msg)
```

### Server Setup
Use builder pattern: `build().stdio().withTools([...]).start()`

### Handler Registration
Tools are automatically registered via the builder. Built-in handlers (initialize, resources, prompts) are registered automatically.

## Dependencies

- Toolchain: Use Nim `>= 2.2.4` (see `mcpframework.nimble`). Install/update via Nimble.
- Dependencies: Pin via Nimble; avoid introducing global state or unsafe `when defined(release)` shortcuts without justification.

- `hyperx` - HTTP/2 server implementation
- `json_serialization` - JSON handling and serialization

## Testing

The framework includes HTTP/2 conformance testing with h2spec and performance testing with h2load when these tools are available. Use `MCP_DEMO_RUN_SECONDS` environment variable to control example runtime duration.

## Testing Guidelines
- Framework: Nim's `unittest` (see `tests/test1.nim`).
- Location: Place tests under `tests/`; name files starting with `t` (e.g., `tests/t_add.nim`).
- Running: `nimble test`. Write fast, deterministic tests that assert public API behavior.

## Contributor Notes
- Public API should be re-exported from `src/mcpframework.nim`.
- Add new modules under `src/mcpframework/` and corresponding tests under `tests/`.


## Commit & Pull Request Guidelines
- Commits: Write concise, present-tense summaries; prefer Conventional Commits when possible (e.g., `feat: add add() helper`, `fix: correct overflow in add`).
- Pull Requests: Include a clear description, linked issues (e.g., `Closes #123`), and any relevant output/screenshots for behavior changes. Keep PRs focused and small.
- CI Expectations: PRs should pass `nimble check` and `nimble test` locally before review.

