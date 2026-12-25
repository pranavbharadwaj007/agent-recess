# AgentRecess — macOS Floating Overlay (Codex Edition)

Standalone native macOS menu-bar app (`Swift` + `AppKit` + `WKWebView`) that **auto-pops over Codex Desktop App, Codex CLI, or any terminal** the instant Codex starts thinking — **zero VS Code required**, and leaves the existing VS Code & Antigravity IDE extension completely untouched.

## Build & Run

```bash
cd desktop-overlay
chmod +x build.sh
./build.sh
open build/AgentRecess.app
```

## How It Works

1. Lives quietly in the macOS menu bar (game controller icon) with **zero Dock clutter**.
2. Embeds `webview-ui/dist` offline via a loopback-only `127.0.0.1` HTTP server (so Vite ES modules, sound, and `localStorage` work cleanly with zero CORS issues).
3. Injects an `acquireVsCodeApi()` shim before React loads — **zero edits to `webview-ui/`**.
4. Listens to **both**:
   - `~/.agent-arcade/state.json` (updated immediately by `~/.codex/hooks.json` `UserPromptSubmit` / `Stop` hooks).
   - `~/.codex/sessions/YYYY/MM/DD/*.jsonl` (native fallback watching Codex rollout events).
5. **Pop-in & Dismiss Flow:**
   - Prompt submitted in Codex → Floating **AgentRecess** HUD smoothly appears on the right side of your screen.
   - Codex finishes → **"Your AI finished thinking!"** modal pops in over your active game.
   - Click **Go to Results** → Overlay smoothly hides so you're right back in Codex.

## Demo Shortcuts (Menu Bar)

- **Show / Hide Overlay** (`Cmd+Shift+R`)
- **Simulate: Codex Thinking** — test the auto-pop live during a meetup demo even offline!
- **Simulate: Results Ready** — test the completion modal and `Go to Results` dismiss flow!
- **Auto-Pop on Codex Prompt** — toggle anytime.
