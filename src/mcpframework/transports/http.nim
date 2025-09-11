import std/asyncdispatch
import std/logging
import pkg/hyperx/server

type
  HttpMode* = enum
    streamable
    sseLegacy

  HttpServerCfg* = object
    host*: string
    port*: Port
    mode*: HttpMode
    h2*: bool
    tls*: bool

  HttpServer* = ref object
    cfg: HttpServerCfg
    server: ServerContext

proc newHttpServer*(cfg: HttpServerCfg): HttpServer =
  HttpServer(cfg: cfg)

proc processStream(strm: ClientStream) {.async.} =
  ## Placeholder handler: respond 404 to everything for now.
  let data = new string
  await strm.recvHeaders(data)
  while not strm.recvEnded:
    data[].setLen 0
    await strm.recvBody(data)
  await strm.sendHeaders(@[(":status", "404")], finish = false)
  data[] = "Not Implemented"
  await strm.sendBody(data, finish = true)

proc start*(s: HttpServer) {.async.} =
  let logger = newConsoleLogger()
  logger.log(lvlInfo, "Starting HTTP/2 server on " & $s.cfg.host & ":" & $int(s.cfg.port))
  s.server = newServer(s.cfg.host, s.cfg.port, ssl = false)
  await s.server.serve(processStream)
