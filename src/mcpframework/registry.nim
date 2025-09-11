import std/sequtils
import std/options
import json_serialization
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

  PromptSpec* = object
    name*: string
    schema*: Option[JsonString]
    supportsCompletions*: bool
    supportsMultimodal*: bool

  CapabilityRegistry* = ref object
    tools*: seq[ToolSpec]
    resources*: seq[ResourceSpec]
    prompts*: seq[PromptSpec]

proc newRegistry*(): CapabilityRegistry =
  CapabilityRegistry(
    tools: @[], resources: @[], prompts: @[]
  )

proc register*(r: CapabilityRegistry, spec: ToolSpec) = r.tools.add spec
proc register*(r: CapabilityRegistry, spec: ResourceSpec) = r.resources.add spec
proc register*(r: CapabilityRegistry, spec: PromptSpec) = r.prompts.add spec
