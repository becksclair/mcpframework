import std/macros
import std/options
import json_serialization
import ./registry

macro tool*(nameLit: static[string], body: untyped): untyped =
  ## Minimal placeholder macro that produces a ToolSpec at compile-time.
  ## The handler is not wired yet; this is for descriptor/demo purposes.
  result = quote do:
    ToolSpec(name: `nameLit`, schema: none(JsonString))

macro resource*(namespaceLit: static[string], body: untyped): untyped =
  result = quote do:
    ResourceSpec(namespace: `namespaceLit`, schema: none(JsonString), pageSize: 10)

macro prompt*(nameLit: static[string], body: untyped): untyped =
  result = quote do:
    PromptSpec(name: `nameLit`, schema: none(JsonString), supportsCompletions: true, supportsMultimodal: true)
