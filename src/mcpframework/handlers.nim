import std/options
import json_serialization
import json_serialization/value_ops
import std/strutils
import ./core
import ./registry
import ./context
import ./session
import ./roots
import ./subscriptions
import ./resources
import ./logging as mcpLogging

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
      # Parse initialization parameters
      var clientVersion = "unknown"
      var clientCapabilities: JsonString = JsonString("{}")
      
      try:
        let node = Json.decode(string(params), JsonValueRef[string])
        if not node.isNil and node.kind == JsonValueKind.Object:
          if node.contains("protocolVersion"):
            let versionNode = node["protocolVersion"]
            if versionNode.kind == JsonValueKind.String:
              clientVersion = versionNode.strVal
          if node.contains("capabilities"):
            clientCapabilities = JsonString(Json.encode(node["capabilities"]))
      except CatchableError:
        discard # Continue with defaults
      
      # Build server capabilities
      let toolsCount = reg.tools.len
      let resourcesCount = reg.resources.len  
      let promptsCount = reg.prompts.len
      
      let serverCapabilities = encodeObject(@[
        ("tools", "{\"listSupported\":" & (if toolsCount > 0: "true" else: "false") & 
                  ",\"count\":" & $toolsCount & "}"),
        ("resources", "{\"listSupported\":" & (if resourcesCount > 0: "true" else: "false") &
                     ",\"subscribeSupported\":true" &
                     ",\"count\":" & $resourcesCount & "}"),
        ("prompts", "{\"listSupported\":" & (if promptsCount > 0: "true" else: "false") &
                   ",\"count\":" & $promptsCount & "}"),
        ("roots", if allowClientRoots: "{\"listChangedSupported\":true}" 
                  else: "{\"listChangedSupported\":false}"),
        ("logging", "{\"levels\":[\"debug\",\"info\",\"warn\",\"error\"]}"),
        ("progress", "{\"enabled\":true}")
      ])
      
      let serverInfo = encodeObject(@[
        ("name", "\"MCPFramework\""),
        ("version", "\"0.1.0\""),
        ("protocolVersion", "\"2025-03-26\"")
      ])
      
      encodeObject(@[
        ("protocolVersion", "\"2025-03-26\""),
        ("capabilities", string(serverCapabilities)),
        ("serverInfo", string(serverInfo))
      ])
  )
  
  # Also register the notifications/initialized handler  
  d.register(
    "notifications/initialized",
    proc(params: JsonString): JsonString {.gcsafe.} =
      # Client has completed initialization
      logInfo("Client initialization completed")
      JsonString("null")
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
      let node = Json.decode(string(params), JsonValueRef[string])
      if node.isNil or node.kind != JsonValueKind.Object or not node.contains("uri"):
        return encodeObject(@[("error", "\"Missing uri parameter\"")])
      
      let uri = node["uri"].strVal
      
      if not currentRequest.isNil and currentRequest.sessionId.isSome:
        let sessionId = currentRequest.sessionId.get()
        # TODO: Get subscription manager from server context
        # For now, just acknowledge the subscription
        discard currentRequest.store.append(
          sessionId, "resourceSubscribe", 
          "{\"uri\":\"" & uri & "\",\"subscribed\":true}"
        )
        return encodeObject(@[("subscriptionId", "\"temp_sub_" & uri & "\""), ("subscribed", "true")])
      else:
        return encodeObject(@[("error", "\"No active session\"")])
  )
  
  # resources/unsubscribe
  d.register(
    "resources/unsubscribe", 
    proc(params: JsonString): JsonString {.gcsafe.} =
      let node = Json.decode(string(params), JsonValueRef[string])
      if node.isNil or node.kind != JsonValueKind.Object or not node.contains("subscriptionId"):
        return encodeObject(@[("error", "\"Missing subscriptionId parameter\"")])
      
      let subscriptionId = node["subscriptionId"].strVal
      
      if not currentRequest.isNil and currentRequest.sessionId.isSome:
        let sessionId = currentRequest.sessionId.get()
        discard currentRequest.store.append(
          sessionId, "resourceUnsubscribe",
          "{\"subscriptionId\":\"" & subscriptionId & "\",\"unsubscribed\":true}"
        )
        return encodeObject(@[("unsubscribed", "true")])
      else:
        return encodeObject(@[("error", "\"No active session\"")])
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

