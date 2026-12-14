# Contributing

The easiest contribution is an **app pack** (one JSON file, no Swift): see [docs/PACKS.md](docs/PACKS.md).
1. Copy a pack from `Resources/packs/` that is close to your app.
2. `VoiceOperator --lint your-pack.json` until it passes. Add `tests` for every phrase.
3. Try it for real (Apps tab → Connect → say the phrase). Tell us in the PR what you ran.
4. Open a PR that changes only `Resources/packs/<id>.json`.

**Safety rules reviewers check:** packs may read and open things freely; anything that sends, deletes, buys or quits must say `risk: confirm`; no shell, no fake typing, no secrets in the file.
Changes to the gate, the pack engine, MCP or permissions need a maintainer's review and a self-test (`VoiceOperator --selftest`).

**Licence:** by opening a pull request you agree that your contribution is licensed under the project's MIT licence.
