# Voice Operator

**[Project page](docs/index.html)** (open locally, or enable GitHub Pages on the `/docs` folder to publish it).

A small native macOS menu-bar app: hold a key, say what you want, and it operates the app in front of you — switch tabs, press buttons, open apps and folders, use menu items, press keys, type, scroll. Local-first: speech recognition and the optional AI helper both run on your Mac. Outside AI services are optional, off by default, and always behind a safety gate.

**Status: early prototype (v0.1).** It works for the cases listed under "Verified" below; expect rough edges.

## How it works
`speech → text → rules → what's on screen (Accessibility tree + menu bar) → optional AI helper that only PICKS among real on-screen options → safety gate (allow / confirm / deny) → action → activity log (never stores what you said or typed)`

- **Screen-first:** "go to the first tab", "click sign in", "zoom in" are matched against the front app's actual controls and menus, not a fixed phrase list.
- **Safety gate:** quitting, deleting, sending, buying, saving over files, credential apps and similar need your confirmation or are blocked. A "Stop everything" button and menu item halt all actions.
- **Models** (Models tab): curated, Overhear-style list — download, switch, delete. Speech uses a bundled whisper.cpp server; the AI helper uses a bundled llama.cpp server with any small GGUF (e.g. Qwen3 0.6B). Downloads over 500 MB ask first; 1 GB of disk is always kept spare.
- **Connections** (optional): OpenAI-compatible services, Anthropic API, OpenAI Codex or Claude Code CLIs (uses *their* login; this app never reads tokens), or a remote speech service. Keys go in the macOS Keychain; a sample of what would be sent is shown before first use; emails/long numbers can be masked.

## Direct app connections and app packs (Apps tab)
Each connected app is described by a small JSON **pack** (`Resources/packs/`), so anyone can add an app without writing Swift: see [docs/PACKS.md](docs/PACKS.md) and [CONTRIBUTING.md](CONTRIBUTING.md). Packs can also talk to MCP tool servers, which only run after you allow them. Check a pack with `VoiceOperator --lint pack.json`.

Connect an app once (macOS asks "Voice Operator wants to control …") and commands go straight to it instead of through the screen: **browsers** (real tab titles/addresses, switch/open/close/reload), **Finder** (new window/folder, move selection to Trash), **Notes**, **Calendar** (read today/tomorrow/next), **Music**, **Mail** (unread count, latest email, start a draft). Mail can never be sent by the app; Trash actions always ask and are refused in hands-free mode. Scripts are fixed templates, spoken text is escaped as data, and results that may be private are shown but never written to the log file. Apps you don't connect keep working through the screen.

## Hands-free mode
Tap the push-to-talk key once (or use the menu / Voice page button) and keep giving commands one after another; no key presses. Say "stop listening", press Stop everything, lock the screen, or wait 2 minutes of silence to end it. The mic indicator stays on while it's listening. Hands-free is stricter than push-to-talk: it won't click plain text on a guess, and it ignores speech that isn't a command.

## Build
Requirements: macOS 13+, Xcode command-line tools, cmake. Optional: an Apple Development signing identity (keeps macOS permissions stable across rebuilds; ad-hoc signing is the fallback).
```
scripts/build-whisper.sh          # builds the speech engine into Resources/whisper
LLAMA_BIN=/path/to/llama.cpp/build/bin ./build.sh   # bundles llama-server and builds build/VoiceOperator.app
open build/VoiceOperator.app
```
Grant **Accessibility** and **Microphone** when asked (Voice tab). Default key: hold ⌃⌥Space.

Dev helpers: `VoiceOperator --cli "go to first tab" --dry`, `--snap` (what the app sees), `--scan`, `--search "qwen3"`, `--choose`, `--stt file.wav`.

## Verified so far (on one Mac: M2, 8 GB)
Tab switching in Brave, menu items, app launching, hold-to-talk → local whisper → action, model download/cancel/select, local AI helper picking among options. **Not verified:** hands-free in a noisy room or with other people talking; the external connections (OpenAI-compatible, Anthropic, Codex, Claude), the confirm dialog click-through, mail search (not ported), non-English speech.

## Licence
MIT: see [LICENSE](LICENSE). Bundled components and their notices: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Downloaded models keep their publishers' licences.
