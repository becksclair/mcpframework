import std/options
import json_serialization
import std/strutils
import ./core

type
  ToolSpec* = object
    name*: string
    schema*: Option[JsonString]
    handler*: DispatchHandler

  ResourceSpec* = object
    namespace*: string
    schema*: Option[JsonString]
    pageSize*: int
    ## placeholder provider hooks
    listProvider*:
      Option[proc(page: int, pageSize: int): JsonString {.closure, gcsafe.}]
    subscribeProvider*: Option[proc() {.closure, gcsafe.}]
    templateUri*: Option[string]

  PromptSpec* = object
    name*: string
    schema*: Option[JsonString]
    supportsCompletions*: bool
    supportsMultimodal*: bool
    ## optional completion provider placeholder
    completionsProvider*: Option[proc(prefix: string): seq[string] {.closure, gcsafe.}]
    multimodalSchema*: Option[JsonString]

  CapabilityRegistry* = ref object
    tools*: seq[ToolSpec]
    resources*: seq[ResourceSpec]
    prompts*: seq[PromptSpec]

proc exportSchemas*(r: CapabilityRegistry): JsonString =
  ## Export a minimal capabilities payload with tool/resource/prompt schemas
  var s = "{\"tools\":["
  for i, t in r.tools:
    if i > 0:
      s.add ","
    let sch =
      if t.schema.isSome:
        string(t.schema.get())
      else:
        "{}"
    s.add "{\"name\":\"" & t.name & "\",\"schema\":" & sch & "}"
  s.add "],\"resources\":["
  for i, x in r.resources:
    if i > 0:
      s.add ","
    let sch =
      if x.schema.isSome:
        string(x.schema.get())
      else:
        "{}"
    var obj =
      "{\"namespace\":\"" & x.namespace & "\",\"schema\":" & sch & ",\"pageSize\":" &
      $x.pageSize
    if x.templateUri.isSome:
      obj.add ",\"templateUri\":\"" & x.templateUri.get().replace("\n", " ") & "\""
    obj.add "}"
    s.add obj
  s.add "],\"prompts\":["
  for i, p in r.prompts:
    if i > 0:
      s.add ","
    let sch =
      if p.schema.isSome:
        string(p.schema.get())
      else:
        "{}"
    var pobj =
      "{\"name\":\"" & p.name & "\",\"schema\":" & sch & ",\"completions\":" &
      (if p.supportsCompletions: "true" else: "false") & ",\"multimodal\":" &
      (if p.supportsMultimodal: "true" else: "false")
    if p.multimodalSchema.isSome:
      pobj.add ",\"multimodalSchema\":" & string(p.multimodalSchema.get())
    pobj.add "}"
    s.add pobj
  s.add "]}"
  JsonString(s)

proc newRegistry*(): CapabilityRegistry =
  CapabilityRegistry(tools: @[], resources: @[], prompts: @[])

proc register*(r: CapabilityRegistry, spec: ToolSpec) =
  r.tools.add spec

proc register*(r: CapabilityRegistry, spec: ResourceSpec) =
  r.resources.add spec

proc register*(r: CapabilityRegistry, spec: PromptSpec) =
  r.prompts.add spec

