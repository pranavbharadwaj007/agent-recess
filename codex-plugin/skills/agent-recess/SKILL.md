---
name: agent-recess
description: Signals the AgentRecess IDE extension when Codex starts thinking and when a turn finishes.
---

# AgentRecess Codex Plugin

This plugin uses Codex lifecycle hooks (`UserPromptSubmit` and `Stop`) to update `~/.agent-arcade/state.json` automatically without blocking Codex or modifying prompts.
