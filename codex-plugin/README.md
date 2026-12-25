# AgentRecess — Codex Plugin

In-house Codex plugin that hooks into Codex's lifecycle events (`UserPromptSubmit` and `Stop`) so **AgentRecess** pops in the instant you submit a prompt and shows the **"Your AI finished thinking!"** popup when Codex completes its turn.

## How it works

- `UserPromptSubmit` → writes `{"state":"working","task":"Codex is thinking…"}` to `~/.agent-arcade/state.json`.
- `Stop` → writes `{"state":"completed","task":"Codex finished thinking!"}` to `~/.agent-arcade/state.json`.
- Always exits `0` with empty `stdout`, so it never slows down or blocks Codex.

## Manual install

Copy `hooks.json` to `~/.codex/hooks.json` (and update the path to `scripts/signal-recess.mjs` if you move this repository).
