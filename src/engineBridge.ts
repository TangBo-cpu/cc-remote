export type AgentEngine = 'codex';

export type EngineCommandOption = {
  name: string;
  source: 'builtin' | 'skill';
  description: string;
};

export type CodexSandboxMode =
  | 'read-only'
  | 'workspace-write'
  | 'danger-full-access';

export type EngineEffortLevel =
  | 'auto'
  | 'low'
  | 'medium'
  | 'high'
  | 'xhigh';

export type EngineActivity = {
  id: string;
  kind: 'thinking' | 'tool' | 'summary';
  state: 'running' | 'done' | 'error';
  toolName?: string;
  detail?: string;
  durationMs?: number;
};

export type EngineSessionInfo = {
  model?: string;
  contextWindow?: number;
  usedTokens?: number;
  remainingTokens?: number;
};

export type AssistantPhase = 'commentary' | 'partial_answer' | 'final_answer';

export function assistantPhase(value: unknown): AssistantPhase | undefined {
  return value === 'commentary' || value === 'partial_answer' || value === 'final_answer'
    ? value : undefined;
}

export type EngineTextMetadata = {
  messageId?: string;
  phase?: AssistantPhase;
  replace?: boolean;
};

export type CodexServiceTier = 'default' | 'priority';

export type EngineRunOptions = {
  prompt: string;
  sessionId?: string;
  model?: string;
  effort?: EngineEffortLevel;
  serviceTier?: CodexServiceTier;
  additionalDirectories?: string[];
  imagePaths?: string[];
  sandboxMode?: CodexSandboxMode;
  onEvent: (event: unknown) => void;
  onText: (text: string, metadata?: EngineTextMetadata) => void;
  onSessionId: (sessionId: string) => void;
  onPrompt?: (prompt: string) => void;
};

export type EngineRunResult = {
  exitCode: number | null;
  stopped: boolean;
  sessionId?: string;
  stderr: string;
};

export interface EngineBridge {
  isRunning(): boolean;
  run(options: EngineRunOptions): Promise<EngineRunResult>;
  stop(): boolean;
  close(): void;
}

export function isAgentEngine(value: unknown): value is AgentEngine {
  return value === 'codex';
}

export function normalizeAgentEngine(value: unknown): AgentEngine {
  if (value === undefined) return 'codex';
  if (!isAgentEngine(value)) throw new Error('invalid_engine');
  return value;
}

export function normalizeEngineModel(value: unknown): string | undefined {
  if (value === undefined || value === null || value === '') return undefined;
  if (typeof value !== 'string') throw new Error('invalid_model');
  const model = value.trim();
  if (!/^[A-Za-z0-9][A-Za-z0-9._/-]{0,127}$/.test(model)) {
    throw new Error('invalid_model');
  }
  return model;
}

export function normalizeEngineEffort(value: unknown): EngineEffortLevel | undefined {
  if (value === undefined || value === null || value === '') return undefined;
  if (typeof value !== 'string') throw new Error('invalid_effort');
  if (!['auto', 'low', 'medium', 'high', 'xhigh'].includes(value)) {
    throw new Error('invalid_effort');
  }
  return value as EngineEffortLevel;
}

export function normalizeCodexSandboxMode(value: unknown): CodexSandboxMode {
  if (value === undefined || value === null || value === '') {
    return 'danger-full-access';
  }
  if (value === 'manual') return 'read-only';
  if (value === 'read-only'
    || value === 'workspace-write'
    || value === 'danger-full-access') {
    return value;
  }
  throw new Error('invalid_permission_mode');
}
