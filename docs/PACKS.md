# App packs

A **pack** is one JSON file that teaches Voice Operator how to control one app (with AppleScript) or one tool server (with MCP).
Built-in packs live in `Resources/packs/`. Packs you add yourself go in `~/Library/Application Support/VoiceOperator/packs/` and stay **off** until you turn them on in the Apps tab.

```json
{
  "schema": 1,
  "id": "music",
  "app": "Music",
  "bundle": "com.apple.Music",
  "about": "play, pause, next, what's playing",
  "verbs": {
    "pause": {
      "say": ["(?:pause|stop)(?: the)? (?:music|song|track)"],
      "global": true,
      "label": "pause",
      "applescript": [
        "on voice()",
        "  tell application \"Music\" to pause",
        "  return \"paused\"",
        "end voice"
      ]
    },
    "playq": {
      "say": ["play (?<q>.+?) (?:in|on) music"],
      "slots": { "q": "text" },
      "args": ["q"],
      "private": true,
      "applescript": ["on voice(q)", "  ...", "end voice"]
    }
  },
  "tests": [
    { "say": "pause the music", "verb": "pause", "front": "Safari" },
    { "say": "pause", "front": "Safari" }
  ]
}
```

## Fields
- **say** – regular expressions matched against the *whole* sentence (case-insensitive, anchored for you). Named groups `(?<q>…)` fill slots.
- **slots** – `text`, `html` (escaped for HTML bodies), `number`, `address` (spoken "jane at example dot com"), `url` (http/https only).
- **args** – the slots, in order, passed to `on voice(a, b, …)`. Slot values reach the script as **data**. Never put `{q}` into script text: lint rejects it.
- **global** / **when** – by default a verb only fires while its app is in front. `global: true` fires anywhere; `when: ["Music"]` fires only in those apps. `requires_running: true` also needs the app open.
- **private** – the result is shown on screen but never written to the log file (default for MCP).
- **risk** – `confirm` or `deny`. It can only **raise** the engine's own level (the engine already asks before anything that looks like send / delete / trash / purchase / quit, judged from what the script *does*, not the text it returns). Risky verbs are also refused in hands-free mode.
- **tests** – phrases that must trigger exactly this verb (or nothing). They run against *all* packs together, so a pack can't hijack another's phrases.

## MCP tool servers
```json
"servers": { "files": { "command": "npx", "args": ["-y", "some-mcp-server"], "env": { "TOKEN": "keychain:my-token" } } },
"verbs": { "find": { "say": ["find file (?<q>.+)"], "global": true, "slots": { "q": "text" },
           "mcp": { "server": "files", "tool": "search", "args": { "query": "{q}" } } } }
```
A server is a **program that runs on your Mac**, so it never starts until you tick "Allow it to run" next to the exact command in the Apps tab. It gets a minimal environment (secrets only from the Keychain), calls time out after 15 s, and it is stopped when idle, on "Stop everything", and on quit. A tool asks for confirmation unless the server marks it `readOnlyHint` (and not `destructiveHint`). The AI helper never sees tool descriptions and never writes tool arguments: only your phrase and typed slots do.

## Check your pack
```
VoiceOperator --lint path/to/pack.json
```
Lint checks structure, the safety rules above, compiles each script (when the app is installed), and runs your `tests` against every pack.
