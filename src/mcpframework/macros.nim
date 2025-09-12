import std/macros
import std/strutils
import std/options
import json_serialization
import ./registry

# Typed, ergonomic macros

macro tool*(
    nameLit: static[string], ParamType: typedesc, ResultType: typedesc, body: untyped
): untyped =
  ## Usage:
  ##   let t = tool "echo", EchoParams, EchoResult:
  ##     ## 'params' is in scope with type EchoParams
  ##     ResultType(field: params.field)
  let handlerName = genSym(nskProc, "toolHandler")
  let wrapperName = genSym(nskProc, "toolJsonWrapper")
  let paramsSym = ident("params")
  # Build a minimal JSON Schema for ParamType at compile-time
  proc isIdent(n: NimNode, s: string): bool =
    n.kind in {nnkIdent, nnkSym} and $n == s

  proc schemaFor(t: NimNode): string =
    case t.kind
    of nnkSym, nnkIdent:
      let name = $t
      if name in ["string", "cstring"]:
        return "{\"type\":\"string\"}"
      if name in [
        "int", "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32",
        "uint64",
      ]:
        return "{\"type\":\"integer\"}"
      if name in ["float", "float32", "float64"]:
        return "{\"type\":\"number\"}"
      if name == "bool":
        return "{\"type\":\"boolean\"}"
      return "{\"type\":\"object\"}"
    of nnkBracketExpr:
      # seq[T] or Option[T]
      if isIdent(t[0], "seq") or isIdent(t[0], "openArray"):
        let itemS = schemaFor(t[1])
        return "{\"type\":\"array\",\"items\":" & itemS & "}"
      if isIdent(t[0], "Option"):
        # caller should mark optional at object field level; fallback to underlying
        return schemaFor(t[1])
      return "{\"type\":\"object\"}"
    of nnkObjectTy:
      var props: seq[string] = @[]
      var reqs: seq[string] = @[]
      let recList = t[2]
      for rec in recList:
        if rec.kind == nnkIdentDefs:
          let fType = rec[1]
          let opt = fType.kind == nnkBracketExpr and isIdent(fType[0], "Option")
          for i in 0 ..< rec.len - 2:
            if rec[i].kind in {nnkIdent, nnkSym}:
              let fname = $rec[i]
              let st =
                if opt:
                  schemaFor(fType[1])
                else:
                  schemaFor(fType)
              props.add("\"" & fname & "\":" & st)
              if not opt:
                reqs.add("\"" & fname & "\"")
      var s = "{\"type\":\"object\""
      s.add(",\"properties\":{" & props.join(",") & "}")
      if reqs.len > 0:
        s.add(",\"required\":[" & reqs.join(",") & "]")
      s.add("}")
      return s
    of nnkEnumTy:
      var vals: seq[string] = @[]
      for it in t[1]:
        if it.kind in {nnkIdent, nnkSym}:
          vals.add("\"" & $it & "\"")
      return "{\"type\":\"string\",\"enum\":[" & vals.join(",") & "]}"
    else:
      return "{\"type\":\"object\"}"

  let tnode = getType(ParamType)
  let schemaStr = schemaFor(tnode)
  let QJson = quote:
    json_serialization.Json
  result = quote:
    proc `handlerName`(`paramsSym`: `ParamType`): `ResultType` =
      `body`

    proc `wrapperName`(p: JsonString): JsonString {.gcsafe.} =
      let decoded = `QJson`.decode(string(p), `ParamType`)
      let res = `handlerName`(decoded)
      JsonString(`QJson`.encode(res))

    ToolSpec(
      name: `nameLit`, schema: some(JsonString(`schemaStr`)), handler: `wrapperName`
    )

macro resource*(namespaceLit: static[string], body: untyped): untyped =
  result = quote:
    ResourceSpec(namespace: `namespaceLit`, schema: none(JsonString), pageSize: 10)

macro prompt*(nameLit: static[string], ArgType: typedesc, body: untyped): untyped =
  ## Minimal typed prompt descriptor for now.
  result = quote:
    PromptSpec(
      name: `nameLit`,
      schema: none(JsonString),
      supportsCompletions: true,
      supportsMultimodal: true,
    )

