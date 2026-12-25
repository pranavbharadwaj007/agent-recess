#!/usr/bin/env node
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const mode = process.argv[2] === 'completed' ? 'completed' : 'working';
const stateDir = path.join(os.homedir(), '.agent-arcade');
const stateFile = path.join(stateDir, 'state.json');

// Consume stdin quietly so Codex never hits a broken pipe
try {
  fs.readFileSync(0, 'utf8');
} catch {
  // ignore when invoked without stdin
}

try {
  fs.mkdirSync(stateDir, { recursive: true });
  const payload = {
    state: mode,
    task:
      mode === 'working'
        ? 'Codex is thinking…'
        : 'Codex finished thinking!',
    source: 'codex-plugin',
    updatedAt: Date.now(),
  };
  const tmpFile = `${stateFile}.tmp`;
  fs.writeFileSync(tmpFile, JSON.stringify(payload, null, 2));
  fs.renameSync(tmpFile, stateFile);
} catch {
  // Never fail or block the Codex turn
}

// Always exit 0 with empty stdout so Stop/UserPromptSubmit validation passes
process.exit(0);
