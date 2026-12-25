#!/usr/bin/env bash
set -euo pipefail

# AgentRecess — One-command installer for macOS (Codex Floating Overlay + VS Code/Antigravity Extension)
REPO_ROOT="$(cd "$(dirname "$0")" && pwd)"
OPEN_APP=1
BUILD_EXT=0
INSTALL_HOOKS=1

for arg in "$@"; do
  case "$arg" in
    --no-open) OPEN_APP=0 ;;
    --extension) BUILD_EXT=1 ;;
    --no-hooks) INSTALL_HOOKS=0 ;;
    --help|-h)
      cat << 'USAGE'
Usage: ./install.sh [options]

Options:
  --extension   Also build the VS Code / Antigravity IDE extension
  --no-open     Build without launching AgentRecess.app at the end
  --no-hooks    Skip installing Codex lifecycle hooks into ~/.codex/hooks.json
USAGE
      exit 0
      ;;
  esac
done

echo "==> 1/4 Installing webview-ui dependencies..."
npm --prefix "$REPO_ROOT/webview-ui" install --no-audit --no-fund

echo "==> 2/4 Building webview-ui..."
npm --prefix "$REPO_ROOT/webview-ui" run build

if [ "$BUILD_EXT" -eq 1 ]; then
  echo "==> Building VS Code / Antigravity IDE extension..."
  npm --prefix "$REPO_ROOT/extension" install --no-audit --no-fund
  npm --prefix "$REPO_ROOT/extension" run compile
fi

if [ "$(uname -s)" = "Darwin" ] && command -v swiftc >/dev/null 2>&1; then
  echo "==> 3/4 Building native macOS floating overlay (AgentRecess.app)..."
  chmod +x "$REPO_ROOT/desktop-overlay/build.sh"
  "$REPO_ROOT/desktop-overlay/build.sh"

  if [ "$INSTALL_HOOKS" -eq 1 ]; then
    echo "==> 4/4 Configuring Codex hooks (safe, non-destructive)..."
    mkdir -p "$HOME/.codex" "$HOME/.agent-arcade"
    HOOKS_TARGET="$HOME/.codex/hooks.json"
    SIGNAL_SCRIPT="$REPO_ROOT/codex-plugin/scripts/signal-recess.mjs"
    chmod +x "$SIGNAL_SCRIPT"

    if [ -f "$HOOKS_TARGET" ]; then
      echo "    Existing $HOOKS_TARGET found — leaving untouched."
      echo "    See $REPO_ROOT/codex-plugin/README.md to merge hooks manually."
    else
      cat > "$HOOKS_TARGET" << EOF
{
  "UserPromptSubmit": [
    {
      "matcher": "",
      "hooks": [
        {
          "type": "command",
          "command": "node $SIGNAL_SCRIPT working",
          "timeout": 5
        }
      ]
    }
  ],
  "Stop": [
    {
      "matcher": "",
      "hooks": [
        {
          "type": "command",
          "command": "node $SIGNAL_SCRIPT completed",
          "timeout": 5
        }
      ]
    }
  ]
}
EOF
      echo "    Installed $HOOKS_TARGET"
    fi
  else
    echo "==> 4/4 Skipping Codex hooks (--no-hooks)"
  fi

  echo ""
  echo "AgentRecess is ready!"
  echo "  Overlay app : $REPO_ROOT/desktop-overlay/build/AgentRecess.app"
  echo "  Menu bar    : Look for the game controller icon (keep it running; closing the window only hides it)"
  echo "  Simulate    : Menu bar -> Simulate: Codex Thinking / Results Ready"

  if [ "$OPEN_APP" -eq 1 ]; then
    echo "==> Launching AgentRecess.app..."
    open "$REPO_ROOT/desktop-overlay/build/AgentRecess.app"
  fi
else
  echo "==> macOS swiftc not found — skipping native macOS overlay build."
  echo "    Run the standalone web app anytime with: npm run dev"
fi
