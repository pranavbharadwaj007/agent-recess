# AgentRecess

**Your AI is coding. Your brain doesn't have to wait.**

AgentRecess turns AI waiting time into short, crisp brain-training drills and arcade mini-games that **automatically pop in when your AI agent starts thinking** and pause with a **"Your AI finished thinking!"** popup the instant results arrive.

Works with **Codex (Desktop App, CLI, VS Code Extension)**, **GitHub Copilot**, and **Antigravity IDE**.

---

## Demo Video

[![AgentRecess × Codex Demo](./assets/demo-poster.jpg)](https://drive.google.com/file/d/1KhdJr5MOQ25zzcX_whxsn74M7moyskM-/view?usp=sharing)

- **Compressed Shareable Video (in repo, ~41 MB, 1080p):** [`assets/agent-recess-codex-share.mp4`](./assets/agent-recess-codex-share.mp4)
- **High-Resolution Video (Google Drive):** [Watch / Download Full Quality](https://drive.google.com/file/d/1KhdJr5MOQ25zzcX_whxsn74M7moyskM-/view?usp=sharing)

---

## Try It in 30 Seconds (One Command)

### Option 1: macOS Floating Overlay for Codex (Recommended — No VS Code Required)

```bash
git clone https://github.com/pranavbharadwaj007/agent-recess.git
cd agent-recess
chmod +x install.sh && ./install.sh
```

This builds the ~182 KB native macOS menu-bar app (`desktop-overlay/build/AgentRecess.app`), safely sets up `~/.codex/hooks.json` (without overwriting any existing hooks), and launches the overlay.

- **Close the window** (red button or **`Go to Results`**) — it hides back to the menu bar and keeps listening.
- **Send any prompt in Codex** — AgentRecess pops in automatically while Codex thinks (watches both `~/.agent-arcade/state.json` and all new/resumed `~/.codex/sessions/**/*.jsonl` threads).
- **Menu-bar game controller icon** — includes **`Show / Hide Overlay` (`Cmd+Shift+R`)**, **`Auto-Pop on Codex Prompt`**, and **`Simulate: Codex Thinking / Results Ready`**.

### Option 2: Ask Your AI Agent to Install It

Paste this into Codex, Claude Code, Antigravity, or Cursor:

```text
Clone https://github.com/pranavbharadwaj007/agent-recess.git into a scratch folder, run ./install.sh, and verify AgentRecess.app is running. Leave any existing ~/.codex/hooks.json untouched.
```

---

## Other Modes

### Standalone Web Preview (Any OS)

```bash
npm --prefix webview-ui install
npm run dev
```

### VS Code & Antigravity IDE Extension

```bash
./install.sh --extension --no-open
code --extensionDevelopmentPath="$PWD/extension"
# Or for Antigravity IDE:
antigravity-ide --extensionDevelopmentPath="$PWD/extension"
```

---

## What's Inside

- **`webview-ui/`** — React + TypeScript + Vite UI with two modes:
  - **Brain Training:** *Speed Math Duel* (45s blitz + ELO), *Math Maze*, *Cross Math Grid*, *Mindsnap Matrix*
  - **Arcade:** *Neon Snake*, *Cyber Breakout*, *2048 Neon*, *Reflex Dash*
- **`desktop-overlay/`** — Standalone native macOS floating overlay (`Swift` + `AppKit` + `WKWebView` + loopback-only local HTTP server; zero Electron bloat).
- **`codex-plugin/`** — Codex lifecycle hooks (`UserPromptSubmit` / `Stop`) and skill writing atomically to `~/.agent-arcade/state.json`.
- **`extension/`** — VS Code / Antigravity IDE auto-popup & completion watcher (Codex, GitHub Copilot, Antigravity IDE, tasks, terminal shell executions, and state-file hooks).
- **`launch-video/`** — Compressed launch video (`launch-video/out/agent-arcade-launch.mp4`) and HyperFrames source.

## Manual Testing / Custom Agent Hook

Any agent or script can drive AgentRecess via `~/.agent-arcade/state.json`:

```bash
mkdir -p ~/.agent-arcade
# Pop in:
echo '{"state":"working","task":"Refactoring code","updatedAt":1}' > ~/.agent-arcade/state.json
# Show "Your AI finished thinking!" popup:
echo '{"state":"completed","task":"Results ready!","updatedAt":2}' > ~/.agent-arcade/state.json
```

*(Or use the menu-bar **Simulate** items / `codex-plugin/scripts/signal-recess.mjs working|completed`.)*
