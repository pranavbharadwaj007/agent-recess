# AgentRecess — Codex Plugin

In-house Codex plugin that hooks into Codex's lifecycle events (`UserPromptSubmit` and `Stop`) so **AgentRecess** pops in the instant you submit a prompt and shows the **"Your AI finished thinking!"** popup when Codex completes its turn.

## Presentation Deck (Codex Community Meetup — Bengaluru)

![AgentRecess × Codex Meetup Deck](./deck-preview.gif)

- **Interactive HTML deck:** [`./index.html`](./index.html) (self-contained — open in any browser, Arrow keys / Space to navigate, `F` for fullscreen)

## How it works

- `UserPromptSubmit` → writes `{"state":"working","task":"Codex is thinking…"}` to `~/.agent-arcade/state.json`.
- `Stop` → writes `{"state":"completed","task":"Codex finished thinking!"}` to `~/.agent-arcade/state.json`.
- Always exits `0` with empty `stdout`, so it never slows down or blocks Codex.

## macOS Floating Overlay (No VS Code Required)

Pairs directly with the native Swift/AppKit menu-bar overlay in [`../desktop-overlay/`](../desktop-overlay/):

- **Build & run:** `cd ../desktop-overlay && ./build.sh && open build/AgentRecess.app`
- **Auto-detection:** Watches both `~/.agent-arcade/state.json` (from these hooks) and all new/resumed `~/.codex/sessions/**/*.jsonl` threads (for Codex Desktop App).
- **Behavior:** Hides to the menu bar when closed, pops in on prompt submit, shows **"Your AI finished thinking!"** on completion, and returns to Codex on **Go to Results**.

## Manual install

Copy `hooks.json` to `~/.codex/hooks.json` (and update the path to `scripts/signal-recess.mjs` if you move this repository).
