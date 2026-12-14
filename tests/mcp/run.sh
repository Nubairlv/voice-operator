#!/bin/bash
# End-to-end test of the MCP client against a harmless stdlib-only Python server (read-only tool, destructive tool,
# unannotated tool, chatty stderr, crash, timeout). Needs a debug build: swift build
cd "$(dirname "$0")/../.."; B=.build/debug/VoiceOperator; T=$(mktemp -d); HERE=$PWD/tests/mcp
cat > $T/mcp.json <<JSON
{"schema":1,"id":"mcptest","app":"MCP test","servers":{"srv":{"command":"python3","args":["$HERE/server.py"]}},
 "verbs":{"echo":{"say":["mcp echo (?<q>.+)"],"global":true,"slots":{"q":"text"},"mcp":{"server":"srv","tool":"echo","args":{"q":"{q}"}},"label":"echo"},
  "wipe":{"say":["mcp wipe (?<q>.+)"],"global":true,"slots":{"q":"text"},"mcp":{"server":"srv","tool":"wipe","args":{"q":"{q}"}},"label":"wipe a path"},
  "plain":{"say":["mcp plain"],"global":true,"mcp":{"server":"srv","tool":"noannot"},"label":"plain tool"},
  "noisy":{"say":["mcp noisy"],"global":true,"mcp":{"server":"srv","tool":"noisy"},"label":"noisy"},
  "crash":{"say":["mcp crash"],"global":true,"mcp":{"server":"srv","tool":"crash"},"label":"crash"}}}
JSON
export VO_PACKS=$T VO_ENABLE_ALL_PACKS=1; fail=0
t(){ out=$($B --cli "$2" | tail -1); echo "$out" | grep -q "$3" && echo "ok   $1" || { echo "FAIL $1: $out"; fail=1; }; }
t "read-only tool runs" "mcp echo hello" "ok: echo: hello"
t "destructive tool asks (nobody confirms)" "mcp wipe /x" "refused"
t "unannotated tool asks" "mcp plain" "refused"
t "chatty stderr does not deadlock" "mcp noisy" "ok: noisy done"
t "crash is reported" "mcp crash" "server exited"
$B --mcp-kill-test "$HERE/server.py" | grep -q "after stopAll alive: false" && echo "ok   stopAll ends the server" || { echo "FAIL stopAll"; fail=1; }
rm -rf $T; exit $fail
