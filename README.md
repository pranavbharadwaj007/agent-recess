# AgentRecess

**Your AI is coding. Your brain doesn't have to wait.**

AgentRecess is a modular IDE gaming & brain-training experience built with React, TypeScript, Vite, HTML Canvas, and a VS Code Extension host that **automatically pops in when your AI agent is thinking and auto-dismisses when results arrive**.

## Architecture

- `webview-ui/` — Standalone React + TypeScript + Vite application (works in any browser or inside a VS Code Webview via `src/bridge/vscodeBridge.ts`).
- `extension/` — VS Code Extension (`AgentWatcher`, `ArcadePanel`, status bar indicator, URI handler, and task/file watchers).

## Quick Start (Standalone Preview)

```bash
npm run dev
```

## Run in VS Code (Auto-Popup & Auto-Dismiss)

1. Build both the webview UI and extension:
   ```bash
   npm run build
   ```
2. Launch VS Code with the extension loaded:
   ```bash
   code --extensionDevelopmentPath=/Users/pranavn/.gemini/antigravity/scratch/agent-arcade/extension
   ```
3. **Auto-Popup Triggers**:
   - **Codex (VS Code / CLI / Desktop)**: Automatically watches `~/.codex/sessions/YYYY/MM/DD/*.jsonl` — pops in on `task_started` / streaming events and shows the completion popup on `task_complete` or `turn_aborted`.
   - **GitHub Copilot Chat & Agent Mode**: Automatically watches VS Code `chatSessions/*.json` and `globalStorage/agent-host.db-wal`.
   - **Antigravity IDE**: Automatically watches `~/.gemini/antigravity/conversations/` and `transcript.jsonl`.
   - **State file hook**: Write `{"state":"working","task":"Refactoring"}` to `~/.agent-arcade/state.json` (or `.agent-arcade-state.json` in your workspace) to pop in, and `{"state":"completed"}` to pause, save, and auto-dismiss.
   - **VS Code Tasks**: Long-running VS Code tasks automatically trigger the pop-in/dismiss lifecycle when `agentArcade.watchTerminalActivity` is enabled.
   - **Commands / URI**: `AgentRecess: Signal Agent Thinking (Pop In)` / `vscode://agentrecess.agentrecess/start` and `/complete`.
