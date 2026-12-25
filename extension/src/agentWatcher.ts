import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import * as vscode from 'vscode';

export type AgentStatus = 'waiting' | 'working' | 'completed';

export interface AgentEvent {
  status: AgentStatus;
  taskLabel: string;
  timestamp: number;
}

export class AgentWatcher implements vscode.Disposable {
  private readonly _onDidChangeState = new vscode.EventEmitter<AgentEvent>();
  public readonly onDidChangeState = this._onDidChangeState.event;

  private currentStatus: AgentStatus = 'waiting';
  private disposables: vscode.Disposable[] = [];
  private fsWatchers: fs.FSWatcher[] = [];
  private antigravityIdleTimer: NodeJS.Timeout | undefined;
  private antigravityPollTimer: NodeJS.Timeout | undefined;
  private activeConvId: string | null = null;
  private activeCopilotReqId: string | null = null;
  private copilotPollTimer: NodeJS.Timeout | undefined;
  private codexPollTimer: NodeJS.Timeout | undefined;
  private activeCodexFile: string | null = null;
  private lastKnownCodexSize = new Map<string, number>();
  private agentHostIdleTimer: NodeJS.Timeout | undefined;
  private lastAgentHostMtime = 0;
  private lastKnownTranscriptSize = new Map<string, number>();

  constructor(storagePath?: string) {
    this.setupTaskWatchers();
    this.setupTerminalExecutionWatchers();
    this.setupStateFileWatchers();
    this.setupAntigravityWatcher();
    this.setupCopilotChatWatcher(storagePath);
    this.setupAgentHostWatcher();
    this.setupCodexWatcher();
  }

  public getStatus(): AgentStatus {
    return this.currentStatus;
  }

  public setState(status: AgentStatus, taskLabel?: string): void {
    if (this.currentStatus === status && status !== 'working') return;
    this.currentStatus = status;
    const defaultLabel =
      status === 'working'
        ? 'Agent is thinking…'
        : status === 'completed'
          ? 'Results ready!'
          : 'Waiting for agent';

    this._onDidChangeState.fire({
      status,
      taskLabel: taskLabel || defaultLabel,
      timestamp: Date.now(),
    });
  }

  private setupTaskWatchers(): void {
    this.disposables.push(
      vscode.tasks.onDidStartTask((e) => {
        const cfg = vscode.workspace.getConfiguration('agentArcade');
        if (!cfg.get<boolean>('watchTerminalActivity', true)) return;
        this.setState('working', `Running: ${e.execution.task.name}`);
      }),
      vscode.tasks.onDidEndTask(() => {
        const cfg = vscode.workspace.getConfiguration('agentArcade');
        if (!cfg.get<boolean>('watchTerminalActivity', true)) return;
        if (this.currentStatus === 'working') {
          this.setState('completed', 'Task completed!');
        }
      }),
    );
  }

  private setupStateFileWatchers(): void {
    const cfg = vscode.workspace.getConfiguration('agentArcade');
    const customPath = cfg.get<string>('stateFilePath', '').trim();
    const defaultHomeFile = path.join(os.homedir(), '.agent-arcade', 'state.json');

    const candidates = [defaultHomeFile];
    if (customPath) candidates.push(customPath);
    for (const folder of vscode.workspace.workspaceFolders ?? []) {
      candidates.push(path.join(folder.uri.fsPath, '.agent-arcade-state.json'));
    }

    for (const filePath of candidates) {
      this.watchJsonStateFile(filePath);
    }
  }

  private watchJsonStateFile(filePath: string): void {
    const dir = path.dirname(filePath);
    const base = path.basename(filePath);

    try {
      if (!fs.existsSync(dir)) return;
      const watcher = fs.watch(dir, (_eventType, filename) => {
        if (filename && filename !== base) return;
        this.readStateFile(filePath);
      });
      this.fsWatchers.push(watcher);
    } catch {
      // Ignore inaccessible directories
    }
  }

  private readStateFile(filePath: string): void {
    try {
      if (!fs.existsSync(filePath)) return;
      const raw = fs.readFileSync(filePath, 'utf8');
      const parsed = JSON.parse(raw) as { state?: AgentStatus; task?: string };
      if (parsed.state === 'working' || parsed.state === 'completed' || parsed.state === 'waiting') {
        this.setState(parsed.state, parsed.task);
      }
    } catch {
      // Ignore partial writes or invalid JSON
    }
  }

  private setupAntigravityWatcher(): void {
    const convDir = path.join(os.homedir(), '.gemini', 'antigravity', 'conversations');
    const brainDir = path.join(os.homedir(), '.gemini', 'antigravity', 'brain');
    if (!fs.existsSync(convDir)) return;

    try {
      const watcher = fs.watch(convDir, (_eventType, filename) => {
        if (!filename) return;
        const match = /^([0-9a-f-]+)\.db(?:-wal|-shm)?$/i.exec(filename);
        if (!match) return;
        this.evaluateAntigravityConversation(match[1], convDir, brainDir);
      });
      this.fsWatchers.push(watcher);
    } catch {
      // Ignore if directory cannot be watched
    }

    // Lightweight poll fallback for macOS SQLite WAL writes that fs.watch can coalesce
    this.antigravityPollTimer = setInterval(() => {
      try {
        const now = Date.now();
        const files = fs.readdirSync(convDir);
        const seen = new Set<string>();
        for (const f of files) {
          const match = /^([0-9a-f-]+)\.db(?:-wal)?$/i.exec(f);
          if (!match) continue;
          const convId = match[1];
          if (seen.has(convId)) continue;
          const st = fs.statSync(path.join(convDir, f));
          if (now - st.mtimeMs < 6000 || this.activeConvId === convId) {
            seen.add(convId);
            this.evaluateAntigravityConversation(convId, convDir, brainDir);
          }
        }
      } catch {
        // ignore poll errors
      }
    }, 1000);
  }

  private getLatestDbMtime(convDir: string, convId: string): number {
    let latest = 0;
    for (const suffix of ['.db', '.db-wal']) {
      try {
        const p = path.join(convDir, `${convId}${suffix}`);
        if (fs.existsSync(p)) {
          latest = Math.max(latest, fs.statSync(p).mtimeMs);
        }
      } catch {
        // ignore
      }
    }
    return latest;
  }

  private evaluateAntigravityConversation(convId: string, convDir: string, brainDir: string): void {
    const transcriptPath = path.join(brainDir, convId, '.system_generated', 'logs', 'transcript.jsonl');
    const dbMtime = this.getLatestDbMtime(convDir, convId);
    let transcriptMtime = 0;
    let transcriptSize = 0;
    let isDone = false;

    try {
      if (fs.existsSync(transcriptPath)) {
        const stat = fs.statSync(transcriptPath);
        transcriptMtime = stat.mtimeMs;
        transcriptSize = stat.size;

        // Only consider transcript "done" if DB isn't actively ahead of it
        const dbAheadOfTranscript = dbMtime > transcriptMtime + 500;
        if (!dbAheadOfTranscript && stat.size > 0) {
          const readSize = Math.min(stat.size, 16384);
          const fd = fs.openSync(transcriptPath, 'r');
          const buf = Buffer.alloc(readSize);
          fs.readSync(fd, buf, 0, readSize, stat.size - readSize);
          fs.closeSync(fd);

          const lines = buf.toString('utf8').trim().split('\n');
          const lastLine = lines[lines.length - 1];
          if (lastLine) {
            const entry = JSON.parse(lastLine) as {
              type?: string;
              status?: string;
              content?: unknown;
              tool_calls?: unknown;
            };
            if (
              entry.type === 'PLANNER_RESPONSE' &&
              entry.status === 'DONE' &&
              entry.content !== undefined &&
              entry.tool_calls === undefined
            ) {
              isDone = true;
            }
          }
        }
      }
    } catch {
      isDone = false;
    }

    const prevSize = this.lastKnownTranscriptSize.get(convId);
    if (transcriptSize > 0) {
      this.lastKnownTranscriptSize.set(convId, transcriptSize);
    }

    if (isDone) {
      if (this.activeConvId === convId && this.currentStatus === 'working') {
        if (this.antigravityIdleTimer) {
          clearTimeout(this.antigravityIdleTimer);
          this.antigravityIdleTimer = undefined;
        }
        this.activeConvId = null;
        this.setState('completed', 'Results ready!');
      }
      return;
    }

    // Only trigger working if DB/transcript actually updated recently (within 6s)
    const recentlyUpdated = Date.now() - Math.max(dbMtime, transcriptMtime) < 6000 || (prevSize !== undefined && prevSize !== transcriptSize);
    if (!recentlyUpdated) return;

    this.activeConvId = convId;
    if (this.currentStatus !== 'working') {
      this.setState('working', 'Antigravity Agent is thinking…');
    }

    if (this.antigravityIdleTimer) {
      clearTimeout(this.antigravityIdleTimer);
    }
    this.antigravityIdleTimer = setTimeout(() => {
      this.evaluateAntigravityConversation(convId, convDir, brainDir);
    }, 2500);
  }

  private setupTerminalExecutionWatchers(): void {
    const win = vscode.window as unknown as {
      onDidStartTerminalShellExecution?: (cb: () => void) => vscode.Disposable;
      onDidEndTerminalShellExecution?: (cb: () => void) => vscode.Disposable;
    };
    if (typeof win.onDidStartTerminalShellExecution === 'function') {
      this.disposables.push(
        win.onDidStartTerminalShellExecution(() => {
          const cfg = vscode.workspace.getConfiguration('agentArcade');
          if (!cfg.get<boolean>('watchTerminalActivity', true)) return;
          this.setState('working', 'Running terminal command…');
        }),
      );
    }
    if (typeof win.onDidEndTerminalShellExecution === 'function') {
      this.disposables.push(
        win.onDidEndTerminalShellExecution(() => {
          const cfg = vscode.workspace.getConfiguration('agentArcade');
          if (!cfg.get<boolean>('watchTerminalActivity', true)) return;
          if (this.currentStatus === 'working') {
            this.setState('completed', 'Command finished!');
          }
        }),
      );
    }
  }

  private setupCopilotChatWatcher(storagePath?: string): void {
    const chatDirs: string[] = [];
    if (storagePath) {
      chatDirs.push(path.join(path.dirname(storagePath), 'chatSessions'));
    }

    const codeWorkspaceStorage = path.join(
      os.homedir(),
      'Library',
      'Application Support',
      'Code',
      'User',
      'workspaceStorage',
    );

    const checkSessionFile = (filePath: string) => {
      try {
        const stat = fs.statSync(filePath);
        if (Date.now() - stat.mtimeMs > 15000 && !this.activeCopilotReqId) return;
        const raw = fs.readFileSync(filePath, 'utf8');
        const parsed = JSON.parse(raw) as {
          requests?: Array<{
            requestId?: string;
            result?: unknown;
            isCanceled?: boolean;
          }>;
        };
        const reqs = parsed.requests;
        if (!reqs || reqs.length === 0) return;
        const last = reqs[reqs.length - 1];
        const reqId = last.requestId ?? String(reqs.length);
        const isDone = Boolean(last.result) || Boolean(last.isCanceled);

        if (!isDone && Date.now() - stat.mtimeMs < 15000) {
          this.activeCopilotReqId = reqId;
          if (this.currentStatus !== 'working') {
            this.setState('working', 'GitHub Copilot is thinking…');
          }
        } else if (isDone && this.activeCopilotReqId === reqId) {
          this.activeCopilotReqId = null;
          if (this.currentStatus === 'working') {
            this.setState('completed', 'Copilot results ready!');
          }
        }
      } catch {
        // Ignore partial JSON writes while streaming
      }
    };

    for (const dir of chatDirs) {
      try {
        if (fs.existsSync(dir)) {
          const w = fs.watch(dir, (_evt, filename) => {
            if (filename && filename.endsWith('.json')) {
              checkSessionFile(path.join(dir, filename));
            }
          });
          this.fsWatchers.push(w);
        }
      } catch {
        // ignore
      }
    }

    this.copilotPollTimer = setInterval(() => {
      const now = Date.now();
      for (const dir of chatDirs) {
        try {
          if (!fs.existsSync(dir)) continue;
          for (const f of fs.readdirSync(dir)) {
            if (!f.endsWith('.json')) continue;
            const fp = path.join(dir, f);
            const st = fs.statSync(fp);
            if (now - st.mtimeMs < 12000 || this.activeCopilotReqId) {
              checkSessionFile(fp);
            }
          }
        } catch {
          // ignore
        }
      }

      if (chatDirs.length === 0 && fs.existsSync(codeWorkspaceStorage)) {
        try {
          for (const ws of fs.readdirSync(codeWorkspaceStorage)) {
            const wsDir = path.join(codeWorkspaceStorage, ws);
            const wsStat = fs.statSync(wsDir);
            if (now - wsStat.mtimeMs > 30000) continue;
            const csDir = path.join(wsDir, 'chatSessions');
            if (!fs.existsSync(csDir)) continue;
            for (const f of fs.readdirSync(csDir)) {
              if (!f.endsWith('.json')) continue;
              const fp = path.join(csDir, f);
              if (now - fs.statSync(fp).mtimeMs < 12000 || this.activeCopilotReqId) {
                checkSessionFile(fp);
              }
            }
          }
        } catch {
          // ignore
        }
      }
    }, 900);
  }

  private setupAgentHostWatcher(): void {
    const globalStorageDir = path.join(
      os.homedir(),
      'Library',
      'Application Support',
      'Code',
      'User',
      'globalStorage',
    );
    const walPath = path.join(globalStorageDir, 'agent-host.db-wal');
    if (!fs.existsSync(globalStorageDir)) return;

    const onWalActivity = () => {
      try {
        if (!fs.existsSync(walPath)) return;
        const mtime = fs.statSync(walPath).mtimeMs;
        if (mtime <= this.lastAgentHostMtime) return;
        this.lastAgentHostMtime = mtime;

        if (Date.now() - mtime > 5000) return;

        if (this.currentStatus !== 'working') {
          this.setState('working', 'Copilot Agent is thinking…');
        }
        if (this.agentHostIdleTimer) {
          clearTimeout(this.agentHostIdleTimer);
        }
        this.agentHostIdleTimer = setTimeout(() => {
          if (this.currentStatus === 'working') {
            this.setState('completed', 'Your AI finished thinking!');
          }
        }, 2800);
      } catch {
        // ignore
      }
    };

    try {
      const w = fs.watch(globalStorageDir, (_evt, filename) => {
        if (filename === 'agent-host.db-wal') {
          onWalActivity();
        }
      });
      this.fsWatchers.push(w);
    } catch {
      // ignore
    }
  }

  private setupCodexWatcher(): void {
    const sessionsRoot = path.join(os.homedir(), '.codex', 'sessions');
    if (!fs.existsSync(sessionsRoot)) return;

    const getRecentSessionDirs = (): string[] => {
      const dirs: string[] = [];
      const now = new Date();
      for (const offsetDays of [0, 1]) {
        const d = new Date(now.getTime() - offsetDays * 86_400_000);
        const yyyy = String(d.getFullYear());
        const mm = String(d.getMonth() + 1).padStart(2, '0');
        const dd = String(d.getDate()).padStart(2, '0');
        const dir = path.join(sessionsRoot, yyyy, mm, dd);
        if (fs.existsSync(dir)) {
          dirs.push(dir);
        }
      }
      return dirs;
    };

    const evaluateCodexFile = (filePath: string) => {
      try {
        const stat = fs.statSync(filePath);
        const prevSize = this.lastKnownCodexSize.get(filePath);
        const isActive = this.activeCodexFile === filePath;
        const recentlyModified = Date.now() - stat.mtimeMs < 10_000;

        if (!recentlyModified && !isActive) return;

        if (stat.size <= 0) return;
        const readSize = Math.min(stat.size, 16384);
        const fd = fs.openSync(filePath, 'r');
        const buf = Buffer.alloc(readSize);
        fs.readSync(fd, buf, 0, readSize, stat.size - readSize);
        fs.closeSync(fd);

        const lines = buf.toString('utf8').trim().split('\n');
        const lastLine = lines[lines.length - 1];
        if (!lastLine) return;

        const entry = JSON.parse(lastLine) as {
          type?: string;
          payload?: { type?: string };
        };
        const payloadType = entry.payload?.type;
        const isDone =
          entry.type === 'event_msg' &&
          (payloadType === 'task_complete' || payloadType === 'turn_aborted');

        this.lastKnownCodexSize.set(filePath, stat.size);

        if (isDone) {
          if (isActive && this.currentStatus === 'working') {
            this.activeCodexFile = null;
            this.setState('completed', 'Codex finished thinking!');
          }
          return;
        }

        const sizeChanged = prevSize !== undefined && prevSize !== stat.size;
        if (recentlyModified || sizeChanged) {
          this.activeCodexFile = filePath;
          if (this.currentStatus !== 'working') {
            this.setState('working', 'Codex is thinking…');
          }
        }
      } catch {
        // Ignore partial JSONL writes while streaming
      }
    };

    this.codexPollTimer = setInterval(() => {
      const dirs = getRecentSessionDirs();
      const seen = new Set<string>();
      for (const dir of dirs) {
        try {
          for (const f of fs.readdirSync(dir)) {
            if (!f.endsWith('.jsonl')) continue;
            const fp = path.join(dir, f);
            seen.add(fp);
            evaluateCodexFile(fp);
          }
        } catch {
          // ignore
        }
      }
      if (this.activeCodexFile && !seen.has(this.activeCodexFile)) {
        evaluateCodexFile(this.activeCodexFile);
      }
    }, 900);
  }

  public dispose(): void {
    if (this.antigravityIdleTimer) {
      clearTimeout(this.antigravityIdleTimer);
    }
    if (this.antigravityPollTimer) {
      clearInterval(this.antigravityPollTimer);
    }
    if (this.copilotPollTimer) {
      clearInterval(this.copilotPollTimer);
    }
    if (this.codexPollTimer) {
      clearInterval(this.codexPollTimer);
    }
    if (this.agentHostIdleTimer) {
      clearTimeout(this.agentHostIdleTimer);
    }
    this._onDidChangeState.dispose();
    for (const d of this.disposables) d.dispose();
    for (const w of this.fsWatchers) w.close();
  }
}
