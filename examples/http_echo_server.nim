import mcpframework
import std/asyncdispatch
import std/os
import std/strutils
import std/oswalkdir
import mcpframework/context
import mcpframework/roots

type
  EchoParams = object
    msg: string
  EchoResult = object
    msg: string

let echoTool = tool("echo", EchoParams, EchoResult):
  EchoResult(msg: params.msg)

# Resource: items namespace with simple pagination
var itemsRes = ResourceSpec(
  namespace: "items",
  schema: none(JsonString),
  pageSize: 10,
  templateUri: some("test://items/{id}"),
  listProvider: some(proc(page, pageSize: int): JsonString {.closure, gcsafe.} =
    let start = page * pageSize + 1
    let stop = start + pageSize - 1
    var s = "["
    for i in start .. stop:
      if i > start: s.add ","
      s.add $i
    s.add "]"
    JsonString(s)
  )
)

# Prompt: simple completions provider
var simplePrompt = PromptSpec(
  name: "simple",
  schema: none(JsonString),
  supportsCompletions: true,
  supportsMultimodal: false,
  multimodalSchema: some(JsonString("{\"type\":\"object\",\"properties\":{\"image\":{\"type\":\"string\"}}}")),
  completionsProvider: some(proc(prefix: string): seq[string] {.closure, gcsafe.} =
    let base = @["alpha", "beta", "gamma", "delta"]
    for x in base:
      if prefix.len == 0 or x.startsWith(prefix): result.add x
  )
)

# Filesystem-backed resource guarded by roots
let allowedRoot = getCurrentDir()

var fsRes = ResourceSpec(
  namespace: "fs",
  schema: none(JsonString),
  pageSize: 10,
  listProvider: some(proc(page, pageSize: int): JsonString {.closure, gcsafe.} =
    var files: seq[string] = @[]
    let rootDir = getCurrentDir()
    for kind, path in walkDir(rootDir):
      if kind == pcFile:
        if not currentRequest.isNil and not currentRequest.roots.isNil:
          if roots.isAllowed(currentRequest.roots, path): files.add(path)
        else:
          files.add(path)
    # paginate
    let start = page * pageSize
    let stop = min(start + pageSize, files.len)
    var s = "["
    for i in start ..< stop:
      if i > start: s.add ","
      s.add "\"" & files[i] & "\""
    s.add "]"
    JsonString(s)
  )
)

when isMainModule:
  var server = build()
    .http()
    .withTools([echoTool])
    .withResources([itemsRes, fsRes])
    .withPrompts([simplePrompt])
    .withLogging("info")
    .start()

  echo "HTTP echo server started on 127.0.0.1:3001 (HTTP/2)."
  let secsEnv = getEnv("MCP_DEMO_RUN_SECONDS")
  if secsEnv.len > 0:
    let ms = strutils.parseInt(secsEnv) * 1000
    proc shutdown() {.async.} =
      await sleepAsync(ms)
      server.close()
      quit 0
    asyncCheck shutdown()
  runForever()

