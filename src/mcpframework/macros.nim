import std/macros
import std/options
import json_serialization
import ./registry
import ./core

# Typed, ergonomic macros

macro tool*(nameLit: static[string], ParamType: typedesc, ResultType: typedesc, body: untyped): untyped =
  ## Usage:
  ##   let t = tool "echo", EchoParams, EchoResult:
  ##     ## 'params' is in scope with type EchoParams
  ##     ResultType(field: params.field)
  let handlerName = genSym(nskProc, "toolHandler")
  let wrapperName = genSym(nskProc, "toolJsonWrapper")
  let paramsSym = ident("params")
  let QJson = quote do: json_serialization.Json
  result = quote do:
    proc `handlerName`(`paramsSym`: `ParamType`): `ResultType` =
      `body`
    proc `wrapperName`(p: JsonString): JsonString {.gcsafe.} =
      let decoded = `QJson`.decode(string(p), `ParamType`)
      let res = `handlerName`(decoded)
      JsonString(`QJson`.encode(res))
    ToolSpec(name: `nameLit`, schema: none(JsonString), handler: `wrapperName`)

macro resource*(namespaceLit: static[string], body: untyped): untyped =
  result = quote do:
    ResourceSpec(namespace: `namespaceLit`, schema: none(JsonString), pageSize: 10)

macro prompt*(nameLit: static[string], ArgType: typedesc, body: untyped): untyped =
  ## Minimal typed prompt descriptor for now.
  result = quote do:
    PromptSpec(name: `nameLit`, schema: none(JsonString), supportsCompletions: true, supportsMultimodal: true)
