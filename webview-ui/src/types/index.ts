export type ModeTab = 'arcade' | 'brain';

export type ArcadeGameId =
  | 'neon-snake'
  | 'cyber-breakout'
  | 'neon-2048'
  | 'reflex-dash';

export type BrainGameId =
  | 'speed-math'
  | 'math-maze'
  | 'cross-math'
  | 'mindsnap'
  | 'bug-hunt';

export type GameId = ArcadeGameId | BrainGameId;

export type AgentStatus = 'waiting' | 'working' | 'completed';

export interface AgentActivity {
  status: AgentStatus;
  taskLabel: string;
  startedAt: number | null;
  completedAt: number | null;
  autoPopupEnabled: boolean;
  autoDismissEnabled: boolean;
}

export interface GameMeta {
  id: GameId;
  mode: ModeTab;
  title: string;
  tagline: string;
  category: string;
  avgDuration: string;
  difficulty: 'Chill' | 'Adaptive' | 'Intense';
  accent: 'cyan' | 'purple' | 'blue' | 'emerald';
  controlsHint: string;
  featured?: boolean;
}

export interface GameStats {
  highScore: number;
  gamesPlayed: number;
  bestStreak: number;
}

export interface PlayerProgress {
  xp: number;
  streakDays: number;
  lastPlayedDate: string | null;
  brainRating: number; // Competitive ELO starting at 1200
  totalSessions: number;
  statsByGame: Record<string, GameStats>;
}

export interface AppSettings {
  soundEnabled: boolean;
  autoPopupOnThinking: boolean;
  autoDismissOnResults: boolean;
  reducedEffects: boolean;
}

export interface HostMessage {
  type: 'agentState' | 'initState' | 'settingsUpdate';
  status?: AgentStatus;
  taskLabel?: string;
  startedAt?: number;
  completedAt?: number;
  progress?: PlayerProgress;
  settings?: Partial<AppSettings>;
}
