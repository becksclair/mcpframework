import std/options
import json_serialization
import json_serialization/value_ops
import std/strutils
import ./core
import ./registry
import ./context
import ./session
import ./roots

proc jsonNull(): JsonString = JsonString("null")

proc encodeObject(fields: seq[(string, string)]): JsonString =
  var s = "{"
  for i, (k, v) in fields:
    if i > 0:
      s.add ","
    s.add "\"" & k & "\":" & v
  s.add "}"
  JsonString(s)

proc registerInitialize*(d: Dispatcher, reg: CapabilityRegistry, allowClientRoots: bool) =
  d.register(
    "initialize",
    proc(params: JsonString): JsonString {.gcsafe.} =
      let
        caps = reg.exportSchemas()
        # Augment with minimal roots/logging capability hints similar to MCP handshake
        roots = if allowClientRoots: "{\"supportsClientRoots\":true}"
          else:
            "{\"supportsClientRoots\":false}"
        logging = "{\"levels\":[\"debug\",\"info\",\"warn\",\"error\"],\"default\":\"info\"}"

      encodeObject(
        @[("capabilities", string(caps)), ("roots", roots), ("logging", logging)]
      ),
  )

proc registerResources*(d: Dispatcher, reg: CapabilityRegistry) =
  # resources/list
  d.register(
    "resources/list",
    proc(params: JsonString): JsonString {.gcsafe.} =
      let node = Json.decode(string(params), JsonValueRef[string])
      if node.isNil or node.kind != JsonValueKind.Object or
          not node.contains("namespace"):
        return encodeObject(@[("error", "\"invalidParams\"")])
      let ns = node["namespace"].strVal
      var page = 0
      var pageSize = 10
      if node.contains("page") and node["page"].kind == JsonValueKind.Number:
        page = strutils.parseInt(Json.encode(node["page"]))
      if node.contains("pageSize") and node["pageSize"].kind == JsonValueKind.Number:
        pageSize = strutils.parseInt(Json.encode(node["pageSize"]))
      # find matching resource
      var outItems = "[]"
      for r in reg.resources:
        if r.namespace == ns:
          if r.listProvider.isSome:
            outItems = string(r.listProvider.get()(page, pageSize))
          else:
            outItems = "[]"
          break
      JsonString(
        "{\"items\":" & outItems & ",\"page\":" & $page & ",\"pageSize\":" & $pageSize &
          "}"
      ),
  )
  # resources/subscribe
  d.register(
    "resources/subscribe",
    proc(params: JsonString): JsonString {.gcsafe.} =
      # Acknowledge and, if HTTP session present, emit a sample update event
      if not currentRequest.isNil and currentRequest.sessionId.isSome and
          not currentRequest.store.isNil:
        discard currentRequest.store.append(
          currentRequest.sessionId.get(), "resourceUpdate", "{\"ok\":true}"
        )
      encodeObject(@[("ok", "true")]),
  )
  # resources/unsubscribe
  d.register(
    "resources/unsubscribe",
    proc(params: JsonString): JsonString {.gcsafe.} =
      encodeObject(@[("ok", "true")]),
  )

proc registerPrompts*(d: Dispatcher, reg: CapabilityRegistry) =
  # prompts/completions
  d.register(
    "prompts/completions",
    proc(params: JsonString): JsonString {.gcsafe.} =
      let node = Json.decode(string(params), JsonValueRef[string])
      if node.isNil or node.kind != JsonValueKind.Object or not node.contains("name"):
        return encodeObject(@[("error", "\"invalidParams\"")])
      let name = node["name"].strVal
      let prefix =
        if node.contains("prefix") and node["prefix"].kind == JsonValueKind.String:
          node["prefix"].strVal
        else:
          ""
      var items: seq[string] = @[]
      for p in reg.prompts:
        if p.name == name and p.completionsProvider.isSome:
          items = p.completionsProvider.get()(prefix)
          break
      var arr = "["
      for i, it in items:
        if i > 0:
          arr.add ","
        arr.add "\"" & it & "\""
      arr.add "]"
      JsonString("{\"items\":" & arr & "}"),
  )

proc registerRoots*(d: Dispatcher, rts: Roots) =
  d.register(
    "roots/list_changed",
    proc(params: JsonString): JsonString {.gcsafe.} =
      let node = Json.decode(string(params), JsonValueRef[string])
      if node.isNil or node.kind != JsonValueKind.Object or not node.contains("roots"):
        return encodeObject(@[("error", "\"invalidParams\"")])
      var newRoots: seq[string] = @[]
      let arr = node["roots"]
      if arr.kind == JsonValueKind.Array:
        for i in 0 ..< arr.len:
          let it = arr[i]
          if it.kind == JsonValueKind.String:
            newRoots.add it.strVal
      if not rts.isNil:
        rts.replaceAll(newRoots)
      encodeObject(@[("ok", "true")]),
  )

proc registerBuiltinHandlers*(d: Dispatcher, reg: CapabilityRegistry, rts: Roots, allowClientRoots: bool) =
  registerInitialize(d, reg, allowClientRoots)
  registerResources(d, reg)
  registerPrompts(d, reg)
  registerRoots(d, rts)

