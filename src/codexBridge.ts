import { spawn, type ChildProcessWithoutNullStreams } from 'node:child_process';
import { StringDecoder } from 'node:string_decoder';
import { stat } from 'node:fs/promises';
import { MAX_NATIVE_SESSION_BYTES, type NativeHistory, type NativeMessage, type NativeSessionSummary } from './nativeHistory.js';
import {
  assistantPhase,
  normalizeCodexSandboxMode,
  normalizeEngineEffort,
  normalizeEngineModel,
  type EngineActivity,
  type EngineBridge,
  type EngineCommandOption,
  type EngineRunOptions,
  type EngineRunResult,
  type EngineSessionInfo,
  type AssistantPhase,
} from './engineBridge.js';

export type CodexBridgeOptions = {
  codexBin: string;
  codexArgs?: string[];
  workspaceDir: string;
};

export type CodexModelOption = {
  model: string;
  displayName: string;
  description: string;
  isDefault: boolean;
};

export type CodexSkillOption = {
  name: string;
  description: string;
  path: string;
};

export type CodexQuestion = {
  questionId: string;
  question?: string;
  questions?: Array<{
    title: string;
    options: Array<{ label: string; description?: string }>;
    isSecret?: boolean;
  }>;
  request?: { id: string | number; keys: string[] };
};

const nativeCommands = ['compact', 'review'] as const;
type NativeCommand = typeof nativeCommands[number];

type CurrentRun = {
  process?: CodexProcess;
  stopped: boolean;
  settled: boolean;
  sessionId?: string;
  turnId?: string;
  nativeCommand?: NativeCommand;
  sawDelta: boolean;
  messages: Map<string, { text: string; phase?: AssistantPhase }>;
  stderr: string;
  options: EngineRunOptions;
  resolve: (result: EngineRunResult) => void;
};

type PendingRequest = {
  resolve: (result: unknown) => void;
  reject: (error: Error) => void;
};

type CodexProcess = {
  child: ChildProcessWithoutNullStreams;
  pending: Map<string, PendingRequest>;
  nextRequestId: number;
  stderr: string;
  stdoutBuffer: string;
  decoder: StringDecoder;
  exitCode: number | null;
  closed: boolean;
  threadId?: string;
  threadKey?: string;
};

const MAX_CODEX_HISTORY_CACHE = 16;
const CODEX_STAT_CONCURRENCY = 12;

export class CodexBridge implements EngineBridge {
  private current: CurrentRun | null = null;
  private process: CodexProcess | null = null;
  private initializing: Promise<CodexProcess> | null = null;
  private historyCache = new Map<string, { path: string; stamp: string; history: NativeHistory }>();

  constructor(private readonly options: CodexBridgeOptions) {}

  isRunning(): boolean {
    return this.current !== null;
  }

  clearThread(): void {
    if (this.current || !this.process) return;
    this.process.threadId = undefined;
    this.process.threadKey = undefined;
  }

  async answerQuestion(question: CodexQuestion, answers: string[]): Promise<string | undefined> {
    const run = this.current;
    const state = run?.process;
    if (!run?.sessionId || !run.turnId || run.stopped || run.settled || !state
        || state.closed || !state.child.stdin.writable) throw new Error('codex_question_expired');
    if (question.request) {
      const { id, keys } = question.request;
      const result = { answers: Object.fromEntries(keys.map((key, i) => [key, { answers: [answers[i]] }])) };
      await new Promise<void>((resolve, reject) => {
        state.child.stdin.write(JSON.stringify({ id, result }) + '\n', err => err ? reject(err) : resolve());
      });
      return;
    }
    const text = answers.length === 1 ? answers[0] : answers.map((answer, i) => `${i + 1}. ${answer}`).join('\n');
    const result = await this.request(state, 'turn/steer', {
      threadId: run.sessionId, expectedTurnId: run.turnId, input: [{ type: 'text', text }],
    }, 15_000);
    if (!isRecord(result) || result.turnId !== run.turnId) throw new Error('codex_steer_failed');
    return text;
  }

  async listSessions(cursor?: string): Promise<{ sessions: NativeSessionSummary[]; nextCursor: string | null }> {
    const state = await this.ensureProcess();
    const page = await this.request(state, 'thread/list', {
      limit: 50, sortKey: 'updated_at', sourceKinds: ['cli', 'vscode', 'appServer', 'exec'], archived: false,
      ...(cursor ? { cursor } : {}),
    }, 10_000);
    if (!isRecord(page) || !Array.isArray(page.data)
        || (page.nextCursor != null && typeof page.nextCursor !== 'string')
        || (cursor && page.nextCursor === cursor)) throw new Error('native_session_list_invalid');
    const candidates = page.data.filter(thread => !(isRecord(thread) && isRecord(thread.source) && 'subAgent' in thread.source));
    const summaries = new Array<NativeSessionSummary | null>(candidates.length).fill(null);
    let index = 0;
    await Promise.all(Array.from({ length: Math.min(CODEX_STAT_CONCURRENCY, candidates.length) }, async () => {
      while (index < candidates.length) {
        const current = index++;
        try {
          summaries[current] = await codexSessionSummary(candidates[current]);
        } catch (error) {
          if (!(error instanceof Error && error.message === 'native_session_too_large')) throw error;
        }
      }
    }));
    const sessions = summaries.filter((summary): summary is NativeSessionSummary => summary !== null);
    return { sessions, nextCursor: typeof page.nextCursor === 'string' && page.nextCursor ? page.nextCursor : null };
  }

  async getSessionInfo(sessionId: string): Promise<NativeSessionSummary | null> {
    const state = await this.ensureProcess();
    const result = await this.request(state, 'thread/read', { threadId: sessionId }, 5_000);
    const summary = await codexSessionSummary(isRecord(result) ? result.thread : undefined);
    if (summary && summary.sessionId !== sessionId) throw new Error('native_history_invalid');
    return summary;
  }

  async readHistory(sessionId: string, maxBytes?: number): Promise<NativeHistory> {
    const state = await this.ensureProcess();
    const read = await this.request(state, 'thread/read', { threadId: sessionId }, 5_000);
    const thread = isRecord(read) && isRecord(read.thread) ? read.thread : undefined;
    if (!thread || thread.id !== sessionId) throw new Error('native_history_invalid');
    const threadPath = stringValue(thread.path);
    const threadActive = isRecord(thread.status) && thread.status.type === 'active';
    let threadStamp: string | undefined;
    if (threadPath) {
      const info = await stat(threadPath).catch(error => {
        if (maxBytes !== undefined) throw error;
        return undefined;
      });
      if (info) {
        if (maxBytes !== undefined && info.size > maxBytes) throw new Error('native_session_too_large');
        threadStamp = `${info.size}:${info.mtimeMs}:${info.ctimeMs}`;
        if (!threadActive) {
          const cached = this.historyCache.get(sessionId);
          if (cached && cached.path === threadPath && cached.stamp === threadStamp) {
            this.historyCache.delete(sessionId);
            this.historyCache.set(sessionId, cached);
            return cached.history;
          }
        }
      }
    } else if (maxBytes !== undefined) {
      throw new Error('native_session_not_found');
    }
    let turns: unknown[];
    try {
      turns = await this.readHistoryPages(state, 'thread/turns/list', {
        threadId: sessionId, itemsView: 'full',
      });
    } catch (error) {
      const cause = error instanceof Error ? error.cause : undefined;
      if (!(isRecord(cause) && cause.code === -32601)
          && !(error instanceof Error && /method not found|unknown method|unsupported method/i.test(error.message))) {
        throw error;
      }
      const legacy = await this.request(state, 'thread/read', {
        threadId: sessionId, includeTurns: true,
      }, 5_000);
      if (!isRecord(legacy) || !isRecord(legacy.thread)
          || legacy.thread.id !== sessionId || !Array.isArray(legacy.thread.turns)) {
        throw new Error('native_history_invalid');
      }
      turns = legacy.thread.turns;
    }
    const messages: NativeMessage[] = [];
    let running = threadActive;
    for (const turn of turns) {
      if (!isRecord(turn) || typeof turn.id !== 'string' || !Array.isArray(turn.items)) {
        throw new Error('native_history_invalid');
      }
      running ||= turn.status === 'inProgress';
      let items = turn.items;
      if (turn.itemsView && turn.itemsView !== 'full') {
        const entries = await this.readHistoryPages(state, 'thread/items/list', {
          threadId: sessionId, turnId: turn.id,
        });
        items = entries.map(entry => {
          if (!isRecord(entry) || entry.turnId !== turn.id || !isRecord(entry.item)) {
            throw new Error('native_history_invalid');
          }
          return entry.item;
        });
      }
      for (const item of items) {
        if (!isRecord(item) || typeof item.id !== 'string' || !item.id) {
          throw new Error('native_history_invalid');
        }
        if (item.type === 'agentMessage' && typeof item.text === 'string' && item.text.trim()) {
          const phase = assistantPhase(item.phase);
          messages.push({ id: item.id, role: 'assistant', text: item.text,
            ...(phase ? { phase } : {}) });
        } else if (item.type === 'userMessage' && Array.isArray(item.content)) {
          const text = item.content.filter(input => isRecord(input)
            && input.type === 'text' && typeof input.text === 'string')
            .map(input => input.text).join('\n');
          const hasImage = item.content.some(input => isRecord(input)
            && (input.type === 'image' || input.type === 'localImage'));
          if (text.trim() || hasImage) messages.push({
            id: item.id, role: 'user', text: text || '[图片]',
          });
        }
      }
    }
    const history: NativeHistory = { sessionId, messages, running };
    if (!running && threadPath && threadStamp) {
      if (this.historyCache.has(sessionId)) this.historyCache.delete(sessionId);
      this.historyCache.set(sessionId, { path: threadPath, stamp: threadStamp, history });
      while (this.historyCache.size > MAX_CODEX_HISTORY_CACHE) {
        const oldest = this.historyCache.keys().next().value as string | undefined;
        if (oldest === undefined) break;
        this.historyCache.delete(oldest);
      }
    }
    return history;
  }

  private async readHistoryPages(
    state: CodexProcess,
    method: string,
    params: Record<string, unknown>,
  ): Promise<unknown[]> {
    const data: unknown[] = [];
    const cursors = new Set<string>();
    let cursor: string | undefined;
    do {
      const page = await this.request(state, method, {
        ...params, sortDirection: 'asc', limit: 100, ...(cursor ? { cursor } : {}),
      }, 5_000);
      if (!isRecord(page) || !Array.isArray(page.data)
          || (page.nextCursor != null && typeof page.nextCursor !== 'string')) {
        throw new Error('native_history_invalid');
      }
      data.push(...page.data);
      cursor = typeof page.nextCursor === 'string' && page.nextCursor ? page.nextCursor : undefined;
      if (cursor && cursors.has(cursor)) throw new Error('native_history_invalid');
      if (cursor) cursors.add(cursor);
    } while (cursor);
    return data;
  }

  async listModels(): Promise<CodexModelOption[]> {
    const state = await this.ensureProcess();
    const models = new Map<string, CodexModelOption>();
    const cursors = new Set<string>();
    let cursor: string | undefined;
    do {
      const result = await this.request(state, 'model/list', {
        limit: 100,
        ...(cursor ? { cursor } : {}),
      }, 15_000);
      if (!isRecord(result) || !Array.isArray(result.data)) {
        throw new Error('invalid_codex_model_catalog');
      }
      for (const item of result.data) {
        if (!isRecord(item) || item.hidden === true || typeof item.model !== 'string') continue;
        const model = normalizeEngineModel(item.model);
        if (!model) continue;
        models.set(model, {
          model,
          displayName: typeof item.displayName === 'string' ? item.displayName : model,
          description: typeof item.description === 'string' ? item.description : '',
          isDefault: item.isDefault === true,
        });
      }
      cursor = typeof result.nextCursor === 'string' && result.nextCursor ? result.nextCursor : undefined;
      if (cursor && cursors.has(cursor)) throw new Error('invalid_codex_model_cursor');
      if (cursor) cursors.add(cursor);
    } while (cursor);
    return [...models.values()];
  }

  async listSkills(): Promise<CodexSkillOption[]> {
    const state = await this.ensureProcess();
    const result = await this.request(state, 'skills/list', {
      cwds: [this.options.workspaceDir],
      forceReload: true,
    }, 15_000);
    if (!isRecord(result) || !Array.isArray(result.data)) {
      throw new Error('invalid_codex_skill_catalog');
    }
    const skills = new Map<string, CodexSkillOption>();
    for (const entry of result.data) {
      if (!isRecord(entry) || !Array.isArray(entry.skills)) continue;
      for (const item of entry.skills) {
        if (!isRecord(item) || item.enabled === false
          || typeof item.name !== 'string' || typeof item.path !== 'string') continue;
        if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/.test(item.name)) continue;
        skills.set(item.name, {
          name: item.name,
          path: item.path,
          description: typeof item.description === 'string' ? item.description : '',
        });
      }
    }
    return [...skills.values()];
  }

  async listCommands(): Promise<string[]> {
    return (await this.listCommandCatalog()).map(command => command.name);
  }

  async listCommandCatalog(): Promise<EngineCommandOption[]> {
    const skills = await this.listSkills();
    return [
      { name: 'compact', source: 'builtin', description: '压缩上下文，保留关键进展' },
      { name: 'review', source: 'builtin', description: '审查代码，查找潜在问题' },
      ...skills.filter(skill => !nativeCommands.some(name => name === skill.name))
        .map(skill => ({ name: skill.name, source: 'skill' as const, description: skill.description })),
    ];
  }

  async run(options: EngineRunOptions): Promise<EngineRunResult> {
    if (this.current) throw new Error('Codex is already running');
    const model = normalizeEngineModel(options.model);
    const effort = normalizeEngineEffort(options.effort);
    const sandbox = normalizeCodexSandboxMode(options.sandboxMode);
    let resolveRun: (result: EngineRunResult) => void = () => {};
    const completed = new Promise<EngineRunResult>(resolve => {
      resolveRun = resolve;
    });
    const run: CurrentRun = {
      stopped: false,
      settled: false,
      sessionId: options.sessionId,
      sawDelta: false,
      messages: new Map(),
      stderr: '',
      options,
      resolve: resolveRun,
    };
    this.current = run;
    try {
      const command = options.prompt.match(/^\/([A-Za-z0-9][A-Za-z0-9._-]{0,127})(?:\s|$)/);
      const nativeCommand = nativeCommands.find(name => name === command?.[1]);
      const argumentsText = command ? options.prompt.slice(command[1].length + 1).trim() : '';
      if (nativeCommand && options.imagePaths?.length) {
        throw new Error('Codex 原生命令不接受图片附件，请单独发送命令。');
      }
      if (nativeCommand === 'compact' && argumentsText) {
        throw new Error('/compact 不接受参数，请单独发送 /compact。');
      }
      const processState = await this.ensureProcess();
      run.process = processState;
      if (run.stopped || run.settled) return await completed;
      if (nativeCommand === 'compact' && !options.sessionId && !processState.threadId) {
        throw new Error('当前会话还没有 Codex 上下文，请先发送一条消息。');
      }
      const skill = command && !nativeCommand
        ? (await this.listSkills()).find(item => item.name === command[1])
        : undefined;
      if (command && !nativeCommand && !skill) throw new Error('codex_command_not_found');
      if (run.stopped || run.settled) return await completed;
      const thread = await this.ensureThread(processState, options, model, sandbox);
      if (run.stopped || run.settled) return await completed;
      if (thread.model) {
        options.onEvent({ type: 'thread.started', thread });
      }
      const threadId = thread.id;
      if (threadId !== run.sessionId) {
        run.sessionId = threadId;
        options.onSessionId(threadId);
      }
      run.nativeCommand = nativeCommand;
      if (nativeCommand === 'compact') {
        await this.request(processState, 'thread/compact/start', { threadId }, 15_000);
        return await completed;
      }
      if (nativeCommand === 'review') {
        const result = await this.request(processState, 'review/start', {
          threadId,
          target: argumentsText
            ? { type: 'custom', instructions: argumentsText }
            : { type: 'uncommittedChanges' },
          delivery: 'inline',
        }, 15_000);
        const turn = isRecord(result) && isRecord(result.turn) ? result.turn : undefined;
        if (!turn || typeof turn.id !== 'string') throw new Error('codex_review_start_failed');
        run.turnId = turn.id;
        return await completed;
      }
      const input: Array<Record<string, unknown>> = [{
        type: 'text',
        text: skill ? options.prompt.replace(/^\//, '$') : options.prompt,
      }];
      options.onPrompt?.(String(input[0].text));
      if (skill) input.push({ type: 'skill', name: skill.name, path: skill.path });
      for (const path of [...new Set(options.imagePaths ?? [])]) {
        if (path.trim()) input.push({ type: 'localImage', path });
      }
      const result = await this.request(processState, 'turn/start', {
        threadId,
        input,
        approvalPolicy: 'never',
        ...(model ? { model } : {}),
        ...(effort && effort !== 'auto' ? { effort } : {}),
        ...(options.serviceTier ? { serviceTierForTurn: options.serviceTier } : {}),
      });
      const turn = isRecord(result) && isRecord(result.turn) ? result.turn : undefined;
      if (!turn || typeof turn.id !== 'string') throw new Error('codex_turn_start_failed');
      run.turnId = turn.id;
      return await completed;
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      this.finishRun(run, run.process?.exitCode ?? null, message);
      return await completed;
    } finally {
      if (this.current === run) this.current = null;
    }
  }

  stop(): boolean {
    const run = this.current;
    if (!run) return false;
    run.stopped = true;
    const processState = run.process;
    if (processState && run.sessionId && run.turnId) {
      void this.request(processState, 'turn/interrupt', {
        threadId: run.sessionId,
        turnId: run.turnId,
      }).catch(() => this.terminateProcess(processState));
      const timer = setTimeout(() => {
        if (this.current === run && !run.settled) this.terminateProcess(processState);
      }, 2_000);
      timer.unref();
    } else {
      this.terminateProcess(processState ?? this.process);
    }
    return true;
  }

  close(): void {
    this.terminateProcess(this.process);
  }

  private async ensureProcess(): Promise<CodexProcess> {
    if (this.initializing) return this.initializing;
    const pending = this.startProcess();
    this.initializing = pending;
    try {
      return await pending;
    } finally {
      if (this.initializing === pending) this.initializing = null;
    }
  }

  private async startProcess(): Promise<CodexProcess> {
    const existing = this.process;
    if (existing && !existing.closed) return existing;

    const child = spawn(this.options.codexBin, [
      ...(this.options.codexArgs ?? []),
      'app-server',
    ], {
      cwd: this.options.workspaceDir,
      shell: false,
      stdio: ['pipe', 'pipe', 'pipe'],
      env: { ...process.env },
    });
    const state: CodexProcess = {
      child,
      pending: new Map(),
      nextRequestId: 0,
      stderr: '',
      stdoutBuffer: '',
      decoder: new StringDecoder('utf8'),
      exitCode: null,
      closed: false,
    };
    this.process = state;
    if (this.current) this.current.process = state;

    child.stdout.on('data', (chunk: Buffer) => {
      let searchFrom = state.stdoutBuffer.length;
      state.stdoutBuffer += state.decoder.write(chunk);
      let start = 0;
      let index: number;
      while ((index = state.stdoutBuffer.indexOf('\n', searchFrom)) >= 0) {
        const line = state.stdoutBuffer.slice(start, index);
        start = index + 1;
        searchFrom = start;
        this.handleLine(state, line);
      }
      if (start > 0) state.stdoutBuffer = state.stdoutBuffer.slice(start);
    });
    child.stderr.on('data', (chunk: Buffer) => {
      const text = chunk.toString('utf8');
      state.stderr = appendBounded(state.stderr, text);
      const run = this.current;
      if (run?.process === state) run.stderr = appendBounded(run.stderr, text);
    });
    child.once('error', error => this.handleProcessFailure(state, error));
    child.stdin.once('error', error => this.handleProcessFailure(state, error));
    child.once('close', code => {
      state.exitCode = code;
      state.closed = true;
      const rest = state.decoder.end();
      if (rest) state.stdoutBuffer += rest;
      if (state.stdoutBuffer.trim()) this.handleLine(state, state.stdoutBuffer);
      this.rejectPending(state, new Error('codex_app_server_exited'));
      const run = this.current;
      if (run?.process === state) {
        this.finishRun(run, code, run.stopped ? undefined : 'codex_app_server_exited');
      }
    });

    let timer: NodeJS.Timeout | undefined;
    try {
      await Promise.race([
        this.request(state, 'initialize', {
          clientInfo: { name: 'cc-remote', title: 'CC Remote', version: '0.1.0' },
        }),
        new Promise<never>((_, reject) => {
          timer = setTimeout(() => reject(new Error('codex_initialize_timeout')), 15_000);
          timer.unref();
        }),
      ]);
      this.notify(state, 'initialized');
      return state;
    } catch (error) {
      this.terminateProcess(state);
      throw error;
    } finally {
      if (timer) clearTimeout(timer);
    }
  }

  private async ensureThread(
    state: CodexProcess,
    options: EngineRunOptions,
    model: string | undefined,
    sandbox: ReturnType<typeof normalizeCodexSandboxMode>,
  ): Promise<{ id: string; model?: string }> {
    const additionalDirectories = [...new Set(options.additionalDirectories ?? [])]
      .filter(directory => directory.trim());
    const threadKey = JSON.stringify({ model, sandbox, additionalDirectories });
    const requestedThreadId = options.sessionId ?? state.threadId;
    if (state.threadId === requestedThreadId && state.threadKey === threadKey) {
      return { id: state.threadId! };
    }

    const params = {
      approvalPolicy: 'never',
      cwd: this.options.workspaceDir,
      sandbox,
      ...(model ? { model } : {}),
      ...(additionalDirectories.length
        ? { runtimeWorkspaceRoots: [this.options.workspaceDir, ...additionalDirectories] }
        : {}),
    };
    const result = requestedThreadId
      ? await this.request(state, 'thread/resume', { threadId: requestedThreadId, ...params })
      : await this.request(state, 'thread/start', params);
    const thread = isRecord(result) && isRecord(result.thread) ? result.thread : undefined;
    if (!thread || typeof thread.id !== 'string') throw new Error('codex_thread_start_failed');
    state.threadId = thread.id;
    state.threadKey = threadKey;
    const resultModel = isRecord(result) && typeof result.model === 'string'
      ? result.model
      : undefined;
    return {
      id: thread.id,
      ...(typeof thread.model === 'string'
        ? { model: thread.model }
        : resultModel ? { model: resultModel } : {}),
    };
  }

  private request(state: CodexProcess, method: string, params: unknown, timeoutMs?: number): Promise<unknown> {
    if (state.closed || state.child.stdin.destroyed) {
      return Promise.reject(new Error('codex_app_server_not_running'));
    }
    const id = String(++state.nextRequestId);
    return new Promise((resolve, reject) => {
      const timer = timeoutMs ? setTimeout(() => {
        state.pending.delete(id);
        reject(new Error(`codex_request_timeout: ${method}`));
      }, timeoutMs) : undefined;
      timer?.unref();
      state.pending.set(id, {
        resolve: result => { if (timer) clearTimeout(timer); resolve(result); },
        reject: error => { if (timer) clearTimeout(timer); reject(error); },
      });
      try {
        state.child.stdin.write(JSON.stringify({ id, method, params }) + '\n');
      } catch (error) {
        state.pending.delete(id);
        if (timer) clearTimeout(timer);
        reject(error instanceof Error ? error : new Error(String(error)));
      }
    });
  }

  private notify(state: CodexProcess, method: string): void {
    if (!state.closed && !state.child.stdin.destroyed) {
      state.child.stdin.write(JSON.stringify({ method }) + '\n');
    }
  }

  private handleLine(state: CodexProcess, line: string): void {
    const trimmed = line.trim();
    if (!trimmed) return;
    let message: unknown;
    try {
      message = JSON.parse(trimmed);
    } catch {
      this.current?.options.onEvent({ type: 'parse_error', line: trimmed });
      return;
    }
    if (!isRecord(message)) return;

    if ((typeof message.id === 'string' || typeof message.id === 'number')
      && ('result' in message || 'error' in message)) {
      const pending = state.pending.get(String(message.id));
      if (!pending) return;
      state.pending.delete(String(message.id));
      if (message.error !== undefined) {
        const error = isRecord(message.error) && typeof message.error.message === 'string'
          ? message.error.message
          : String(message.error);
        pending.reject(new Error(error, { cause: message.error }));
      } else {
        pending.resolve(message.result);
      }
      return;
    }
    if (typeof message.method !== 'string') return;

    const params = isRecord(message.params) ? message.params : {};
    const event: Record<string, unknown> = {
      type: message.method.replaceAll('/', '.'),
      ...params,
    };
    if (message.method === 'item/tool/requestUserInput') event.requestId = message.id;
    const run = this.current;
    if (!run || run.process !== state || run.settled) return;
    const foundSessionId = extractCodexThreadId(event);
    if (foundSessionId && run.sessionId && foundSessionId !== run.sessionId) return;
    if (run.nativeCommand && !run.turnId && event.type === 'turn.started' && isRecord(event.turn)
      && typeof event.turn.id === 'string') run.turnId = event.turn.id;
    if (run.turnId) {
      const eventTurnId = typeof event.turnId === 'string' ? event.turnId
        : isRecord(event.turn) && typeof event.turn.id === 'string' ? event.turn.id : undefined;
      if (eventTurnId && eventTurnId !== run.turnId) return;
    }
    run.options.onEvent(event);

    if (foundSessionId && foundSessionId !== run.sessionId) {
      run.sessionId = foundSessionId;
      state.threadId = foundSessionId;
      run.options.onSessionId(foundSessionId);
    }
    const item = isRecord(event.item) ? event.item : undefined;
    const agentItem = item?.type === 'agentMessage' || item?.type === 'agent_message';
    const messageId = stringValue(event.itemId) ?? (agentItem ? stringValue(item?.id) : undefined);
    const previous = messageId ? run.messages.get(messageId) : undefined;
    const phase = assistantPhase(item?.phase) ?? previous?.phase;
    const text = extractCodexText(event);
    if (messageId && event.type === 'item.started' && agentItem) {
      run.messages.set(messageId, { text: previous?.text ?? '', phase });
    } else if (event.type === 'item.agentMessage.delta' && text) {
      run.sawDelta = true;
      if (messageId) {
        if (previous) {
          previous.text += text;
          if (phase) previous.phase = phase;
        } else {
          run.messages.set(messageId, { text, phase });
        }
      }
      run.options.onText(text, { messageId, phase });
    } else if (messageId && event.type === 'item.completed' && agentItem) {
      if (text !== previous?.text || phase !== previous?.phase) {
        run.options.onText(text, { messageId, phase, replace: true });
      }
      run.messages.set(messageId, { text, phase });
    } else if (text && !run.sawDelta) {
      run.options.onText(text);
    }
    const eventError = extractCodexError(event);
    if (eventError) run.stderr = appendBounded(run.stderr, `${eventError}\n`);

    if (event.type === 'turn.completed' && isRecord(event.turn)) {
      const status = event.turn.status;
      if (status === 'interrupted') run.stopped = true;
      if (run.nativeCommand === 'compact' && status === 'completed' && !run.stopped) {
        run.options.onText('上下文压缩完成。');
      }
      this.finishRun(run, status === 'completed' || run.stopped ? 0 : 1, eventError);
    }
  }

  private handleProcessFailure(state: CodexProcess, error: Error): void {
    this.rejectPending(state, error);
    const run = this.current;
    if (run?.process === state) this.finishRun(run, state.exitCode, error.message);
  }

  private rejectPending(state: CodexProcess, error: Error): void {
    for (const pending of state.pending.values()) pending.reject(error);
    state.pending.clear();
  }

  private finishRun(run: CurrentRun, exitCode: number | null, error?: string): void {
    if (run.settled) return;
    run.settled = true;
    run.resolve({
      exitCode: error && exitCode === 0 ? null : exitCode,
      stopped: run.stopped,
      sessionId: run.sessionId,
      stderr: run.stderr.trim() || error || '',
    });
  }

  private terminateProcess(state: CodexProcess | null | undefined): void {
    if (!state || state.closed) return;
    if (this.process === state) this.process = null;
    state.closed = true;
    if (!state.child.stdin.destroyed) state.child.stdin.end();
    if (process.platform === 'win32' && state.child.pid) {
      spawn('taskkill', ['/pid', String(state.child.pid), '/t', '/f'], {
        stdio: 'ignore',
        shell: false,
      });
      // Under heavy system load, spawning taskkill itself can stall for tens
      // of seconds. Fall back to terminating the child through its existing
      // handle (TerminateProcess, no new process) so a stop never hangs on
      // process creation; descendants are still left to the taskkill tree.
      const killFallback = setTimeout(() => {
        if (state.child.exitCode === null && !state.child.killed) state.child.kill();
      }, 1_500);
      killFallback.unref?.();
    } else {
      state.child.kill();
    }
  }
}

export function extractCodexQuestion(event: unknown): CodexQuestion | null {
  if (!isRecord(event)) return null;
  const request = event.type === 'item.tool.requestUserInput';
  const item = request ? event : event.item;
  if (!isRecord(item) || !Array.isArray(item.questions)) return null;
  if (!request && (event.type !== 'item.completed'
    || (item.type !== 'agentMessage' && item.type !== 'agent_message'))) return null;
  const questionId = stringValue(request ? item.itemId : item.id);
  const first = item.questions[0];
  if (!questionId || !isRecord(first)) return null;
  const requestId = event.requestId;
  const rpcId = typeof requestId === 'string' || typeof requestId === 'number' ? requestId : undefined;
  // Older notifications can carry a preview without a reply channel.
  if (request && rpcId === undefined) {
    if (first.isSecret === true) return { questionId };
    const question = stringValue(first.question);
    return question ? { questionId, question: truncate(question, 180) } : null;
  }
  const keys: string[] = [];
  const questions: CodexQuestion['questions'] = [];
  for (const entry of item.questions) {
    if (!isRecord(entry)) return null;
    if (request) {
      const key = stringValue(entry.id);
      if (!key || keys.includes(key)) return null;
      keys.push(key);
    }
    if (entry.isSecret === true) {
      if (!request) return null;
      questions.push({ title: '请输入保密回答', isSecret: true, options: [] });
      continue;
    }
    const title = stringValue(request ? entry.question : entry.title);
    if (!title) return null;
    const options = [];
    for (const option of Array.isArray(entry.options) ? entry.options : []) {
      const label = stringValue(isRecord(option) ? option.label : option);
      const description = isRecord(option) ? stringValue(option.description) : undefined;
      if (label) options.push({ label, ...(description ? { description } : {}) });
    }
    questions.push({ title, options });
  }
  return {
    questionId, questions,
    ...(!questions[0].isSecret ? { question: truncate(questions[0].title, 180) } : {}),
    ...(request && rpcId !== undefined ? { request: { id: rpcId, keys } } : {}),
  };
}

export function extractCodexActivities(event: unknown): EngineActivity[] {
  if (!isRecord(event)
    || (event.type !== 'item.started' && event.type !== 'item.completed')
    || !isRecord(event.item)) {
    return [];
  }
  const item = event.item;
  if (typeof item.id !== 'string' || typeof item.type !== 'string') return [];

  const failed = item.status === 'failed' || item.status === 'error';
  const state = event.type === 'item.started' ? 'running' : failed ? 'error' : 'done';
  if (item.type === 'reasoning') {
    return [{ id: item.id, kind: 'thinking', state }];
  }
  const toolName = codexToolName(item);
  if (!toolName) return [];
  return [{
    id: item.id,
    kind: 'tool',
    state,
    toolName,
    detail: codexItemDetail(item),
  }];
}

export function extractCodexSessionInfo(event: unknown): EngineSessionInfo | null {
  if (!isRecord(event)) return null;
  const model = isRecord(event.thread) && typeof event.thread.model === 'string'
    ? event.thread.model
    : typeof event.model === 'string' ? event.model : undefined;
  if (event.type === 'thread.tokenUsage.updated' && isRecord(event.tokenUsage)) {
    // total accumulates across the whole thread, so it races past the context
    // window within a few turns; last is the most recent model request, which
    // is what the context window actually holds.
    const usage = (isRecord(event.tokenUsage.last) ? event.tokenUsage.last : undefined)
      ?? (isRecord(event.tokenUsage.total) ? event.tokenUsage.total : undefined);
    if (!usage) return null;
    const usedTokens = tokenValue(usage.totalTokens)
      || tokenValue(usage.inputTokens) + tokenValue(usage.outputTokens);
    const contextWindow = optionalTokenValue(event.tokenUsage.modelContextWindow);
    return {
      ...(model ? { model } : {}),
      usedTokens,
      ...(contextWindow === undefined
        ? {}
        : {
            contextWindow,
            remainingTokens: Math.max(0, contextWindow - usedTokens),
          }),
    };
  }
  if (event.type !== 'turn.completed' || !isRecord(event.usage)) {
    return model ? { model } : null;
  }
  const usage = event.usage;
  const inputTokens = tokenValue(usage.input_tokens ?? usage.inputTokens);
  const outputTokens = tokenValue(usage.output_tokens ?? usage.outputTokens);
  const contextWindow = optionalTokenValue(
    usage.context_window ?? usage.contextWindow,
  );
  const usedTokens = inputTokens + outputTokens;
  return {
    ...(model ? { model } : {}),
    usedTokens,
    ...(contextWindow === undefined
      ? {}
      : {
          contextWindow,
          remainingTokens: Math.max(0, contextWindow - usedTokens),
      }),
  };
}

function extractCodexThreadId(event: unknown): string | undefined {
  if (!isRecord(event)) return undefined;
  if (typeof event.threadId === 'string') return event.threadId;
  if (event.type === 'thread.started' && typeof event.thread_id === 'string') {
    return event.thread_id;
  }
  if (event.type === 'thread.started' && isRecord(event.thread) && typeof event.thread.id === 'string') {
    return event.thread.id;
  }
  return undefined;
}

function extractCodexText(event: unknown): string {
  if (!isRecord(event)) return '';
  if (event.type === 'item.agentMessage.delta' && typeof event.delta === 'string') {
    return event.delta;
  }
  if (event.type !== 'item.completed' || !isRecord(event.item)) return '';
  if (event.item.type === 'exitedReviewMode' && typeof event.item.review === 'string') {
    return event.item.review;
  }
  return (event.item.type === 'agent_message' || event.item.type === 'agentMessage')
    && typeof event.item.text === 'string'
    ? event.item.text
    : '';
}

function extractCodexError(event: unknown): string | undefined {
  if (!isRecord(event)) return undefined;
  if (event.type === 'error' && typeof event.message === 'string') {
    return event.message;
  }
  if (event.type === 'error' && isRecord(event.error) && typeof event.error.message === 'string') {
    return event.error.message;
  }
  if (event.type === 'turn.completed'
    && isRecord(event.turn)
    && event.turn.status === 'failed'
    && isRecord(event.turn.error)
    && typeof event.turn.error.message === 'string') {
    return event.turn.error.message;
  }
  if (event.type === 'turn.failed') {
    if (typeof event.error === 'string') return event.error;
    if (isRecord(event.error) && typeof event.error.message === 'string') {
      return event.error.message;
    }
  }
  return undefined;
}

function codexToolName(item: Record<string, unknown>): string | undefined {
  if (item.type === 'command_execution' || item.type === 'commandExecution') return 'Shell';
  if (item.type === 'file_change' || item.type === 'fileChange') return 'FileChange';
  if (item.type === 'contextCompaction') return 'Compact';
  if (item.type === 'mcp_tool_call' || item.type === 'mcpToolCall') {
    const server = stringValue(item.server);
    const tool = stringValue(item.tool) ?? stringValue(item.name);
    return server && tool ? `${server}.${tool}` : tool ?? 'MCP';
  }
  if (item.type === 'dynamicToolCall') return stringValue(item.tool) ?? 'Tool';
  if (item.type === 'web_search' || item.type === 'webSearch') return 'WebSearch';
  return undefined;
}

function codexItemDetail(item: Record<string, unknown>): string | undefined {
  for (const key of ['command', 'path', 'query', 'name']) {
    const value = item[key];
    if (typeof value === 'string' && value.trim()) return truncate(value.trim(), 240);
    if (Array.isArray(value)) {
      const joined = value.filter((part): part is string => typeof part === 'string').join(' ');
      if (joined.trim()) return truncate(joined.trim(), 240);
    }
  }
  return undefined;
}

function truncate(value: string, maxLength: number): string {
  return value.length <= maxLength ? value : `${value.slice(0, maxLength - 1)}…`;
}

function optionalTokenValue(value: unknown): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined;
}

function tokenValue(value: unknown): number {
  return optionalTokenValue(value) ?? 0;
}

function stringValue(value: unknown): string | undefined {
  return typeof value === 'string' && value.trim() ? value.trim() : undefined;
}

async function codexSessionSummary(thread: unknown): Promise<NativeSessionSummary | null> {
  if (!isRecord(thread) || !stringValue(thread.id) || !stringValue(thread.cwd)
      || !stringValue(thread.path) || typeof thread.updatedAt !== 'number' || !Number.isFinite(thread.updatedAt)) return null;
  let info;
  try { info = await stat(thread.path as string); }
  catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return null;
    throw error;
  }
  if (!info.isFile()) return null;
  if (info.size > MAX_NATIVE_SESSION_BYTES) throw new Error('native_session_too_large');
  return {
    sessionId: thread.id as string, engine: 'codex', workspaceDir: thread.cwd as string,
    title: (stringValue(thread.name) || stringValue(thread.preview) || 'Codex 会话').replace(/\s+/g, ' ').slice(0, 96),
    updatedAt: thread.updatedAt * 1000,
  };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}

function appendBounded(current: string, addition: string): string {
  const next = current + addition;
  return next.length > 16_000 ? next.slice(-16_000) : next;
}
