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
      echo "h2spec detected; starting HTTP example and running h2spec."
      exec "sh -c 'MCP_DEMO_RUN_SECONDS=6 nim r --path:src examples/http_echo_server.nim & pid=$!; sleep 1; h2spec -h 127.0.0.1 -p 3001 || true; wait $pid'"
    else:
      echo "h2spec not found; skipping."
    if findExe("h2load") != "":
      echo "h2load detected; starting HTTP example and running h2load."
      exec "sh -c 'MCP_DEMO_RUN_SECONDS=4 nim r --path:src examples/http_echo_server.nim & pid=$!; sleep 1; h2load -n100 -c4 -m10 -ph2c http://127.0.0.1:3001/mcp || true; wait $pid'"
    else:
      echo "h2load not found; skipping."

task runExample, "Run the stdio echo example":
  # Run for a short duration so CI/quality gates don't hang
  exec "MCP_DEMO_RUN_SECONDS=2 nim r --path:src examples/echo_server.nim"

task runHttpExample, "Run the HTTP echo example":
  exec "MCP_DEMO_RUN_SECONDS=5 nim r --path:src examples/http_echo_server.nim"
