# Package

version       = "0.1.0"
author        = "Rebecca Clair"
description   = "Ergonomic MCP server framework"
license       = "MIT"
srcDir        = "src"


# Dependencies

requires "nim >= 2.2.4"
requires "hyperx"
requires "json_serialization"

# Tasks
task ci, "Run checks, tests, and h2spec/h2load if available":
  exec "nimble check"
  exec "nimble test"
  # Optional HTTP/2 conformance/perf checks (skipped if tools not installed or server not running)
  when defined(posix):
    if findExe("h2spec") != "":
      echo "h2spec detected; to run fully, start an HTTP transport on 127.0.0.1:3001 first."
      exec "sh -c 'h2spec -h 127.0.0.1 -p 3001 || true'"
    else:
      echo "h2spec not found; skipping."
    if findExe("h2load") != "":
      echo "h2load detected; to run fully, start an HTTP transport on 127.0.0.1:3001 first."
      exec "sh -c 'h2load -n100 -c4 -m10 -ph2c http://127.0.0.1:3001/mcp || true'"
    else:
      echo "h2load not found; skipping."

task runExample, "Run the stdio echo example":
  exec "nim r examples/echo_server.nim"
