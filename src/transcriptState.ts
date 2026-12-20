import { readFileSync } from 'node:fs';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { createHash } from 'node:crypto';
import type { EngineActivity, EngineSessionInfo } from './engineBridge.js';
import { assistantPhase, type AssistantPhase, type CodexSandboxMode, type EngineTextMetadata } from './engineBridge.js';
import type { AttachmentDescriptor } from './attachmentStore.js';
import { mergeNativeMessagesWithDiff, type NativeBinding, type NativeHistory } from './nativeHistory.js';

const SCHEMA_VERSION = 1;
const SAVE_DELAY_MS = 200;
const INTERRUPTED_MESSAGE = '电脑端重启，任务已中断';
export const TRANSCRIPT_PAGE_SIZE = 10;
const TRANSCRIPT_PAGE_MAX_RECORDS = 200;
const SHA256_HEX_PATTERN = /^[a-f0-9]{64}$/;
const CURSOR_PATTERN = /^[\w-]{1,2048}$/;

export type TranscriptMessage = {
  role: 'user' | 'assistant' | 'system' | 'activity';
  text: string;
  messageId?: string;
  phase?: AssistantPhase;
  native?: NativeBinding;
  nativePrompt?: string;
  nativeLocalOnly?: boolean;
  steer?: boolean;
  attachments?: AttachmentDescriptor[];
  activityId?: string;
  activityKind?: EngineActivity['kind'];
  activityState?: EngineActivity['state'] | 'stopped';
  activityTool?: string;
  activityDetail?: string;
  activityDurationMs?: number;
};

export type TranscriptSnapshot = {
  version: typeof SCHEMA_VERSION;
  revision: number;
  running: boolean;
  updatedAt: number;
  engineSessionId?: string;
  nativeHistoryStart?: number;
  sandboxMode?: CodexSandboxMode;
  sessionInfo: EngineSessionInfo;
  messages: TranscriptMessage[];
  history?: {
    start: number;
    total: number;
    before: string | null;
    token: string;
  };
};

export type TranscriptSummary = {
  engineSessionId?: string;
  updatedAt: number;
  running: boolean;
  messageCount: number;
  model?: string;
  remainingTokens?: number;
  preview?: string;
};

export type TranscriptMeta = {
  revision: number;
  running: boolean;
  updatedAt: number;
  engineSessionId?: string;
  sessionInfo: EngineSessionInfo;
};

export type TranscriptState = {
  snapshot(page?: { before?: string }): TranscriptSnapshot;
  snapshotView(page?: { before?: string }): TranscriptSnapshot;
  meta(): TranscriptMeta;
  revision(): number;
  messagesView(): readonly TranscriptMessage[];
  summary(): TranscriptSummary;
  preload(): Promise<void>;
  isLoaded(): boolean;
  beginPrompt(
    prompt: string,
    attachments?: AttachmentDescriptor[],
    sandboxMode?: CodexSandboxMode,
    nativePrompt?: string,
    nativeLocalOnly?: boolean,
  ): void;
  appendText(text: string, metadata?: EngineTextMetadata): void;
  appendSteer(text: string): void;
  setAssistantAttachments(index: number, attachments: AttachmentDescriptor[]): boolean;
  mergeActivity(activity: EngineActivity): void;
  setSessionInfo(info: EngineSessionInfo): boolean;
  setEngineSessionId(sessionId: string | undefined): void;
  setNativePrompt(prompt: string): void;
  finishDone(): Promise<void>;
  finishStopped(): Promise<void>;
  finishError(message: string): Promise<void>;
  clear(): Promise<void>;
  importNativeHistory(history: NativeHistory): Promise<{ changed: boolean; external: boolean }>;
  recordRejectedPrompt(prompt: string, error: string, attachments?: AttachmentDescriptor[]): Promise<void>;
  flush(): Promise<void>;
};

const messageHashCache = new WeakMap<TranscriptMessage, string>();

function clearPendingAssistantPrefix(holder: { pendingAssistantPrefix: string; messageId?: string }): void {
  holder.pendingAssistantPrefix = '';
  holder.messageId = undefined;
}

export async function createTranscriptState(
  statePath = join(process.cwd(), '.data', 'transcript.json'),
  onMutate?: () => void,
): Promise<TranscriptState> {
  const initialState = await loadState(statePath);
  return instantiateTranscriptState(statePath, initialState, onMutate);
}

/**
 * Creates a lazy TranscriptState backed by a verified summary cache.
 * Serves summary() in O(1) without touching disk; loads the full transcript on demand.
 */
export function createLazyTranscriptState(
  statePath: string,
  cachedSummary: TranscriptSummary,
  onMutate?: () => void,
): TranscriptState {
  let loaded: TranscriptState | undefined;
  let loading: Promise<TranscriptState> | undefined;

  function ensureSync(): TranscriptState {
    if (loaded) return loaded;
    const initialState = loadStateSync(statePath);
    loaded = instantiateTranscriptStateSync(statePath, initialState, onMutate);
    return loaded;
  }

  async function ensureAsync(): Promise<TranscriptState> {
    if (loaded) return loaded;
    if (loading) return loading;
    const pending = createTranscriptState(statePath, onMutate).then(state => {
      if (!loaded) loaded = state;
      return loaded;
    }).finally(() => {
      if (loading === pending) loading = undefined;
    });
    loading = pending;
    return pending;
  }

  return {
    isLoaded: () => loaded !== undefined,
    async preload(): Promise<void> {
      await ensureAsync();
    },
    snapshot: page => ensureSync().snapshot(page),
    snapshotView: page => ensureSync().snapshotView(page),
    meta: () => loaded ? loaded.meta() : ensureSync().meta(),
    revision: () => loaded ? loaded.revision() : 0,
    messagesView: () => ensureSync().messagesView(),
    summary: () => loaded ? loaded.summary() : { ...cachedSummary },
    beginPrompt: (...args) => ensureSync().beginPrompt(...args),
    appendText: (...args) => ensureSync().appendText(...args),
    appendSteer: (...args) => ensureSync().appendSteer(...args),
    setAssistantAttachments: (...args) => ensureSync().setAssistantAttachments(...args),
    mergeActivity: (...args) => ensureSync().mergeActivity(...args),
    setSessionInfo: (...args) => ensureSync().setSessionInfo(...args),
    setEngineSessionId: (...args) => ensureSync().setEngineSessionId(...args),
    setNativePrompt: (...args) => ensureSync().setNativePrompt(...args),
    finishDone: async () => (await ensureAsync()).finishDone(),
    finishStopped: async () => (await ensureAsync()).finishStopped(),
    finishError: async message => (await ensureAsync()).finishError(message),
    clear: async () => (await ensureAsync()).clear(),
    importNativeHistory: async history => (await ensureAsync()).importNativeHistory(history),
    recordRejectedPrompt: async (prompt, error, attachments) =>
      (await ensureAsync()).recordRejectedPrompt(prompt, error, attachments),
    flush: async () => {
      if (loaded) await loaded.flush();
      else if (loading) await (await loading).flush();
    },
  };
}

function instantiateTranscriptStateSync(
  statePath: string,
  initialState: TranscriptSnapshot,
  onMutate?: () => void,
): TranscriptState {
  const { instance, needsInterruptSave } = buildTranscriptState(statePath, initialState, onMutate);
  if (needsInterruptSave) {
    void instance.flush().catch(error => {
      console.warn('[transcript] Could not save interrupted session history:', error);
    });
  }
  return instance;
}

async function instantiateTranscriptState(
  statePath: string,
  initialState: TranscriptSnapshot,
  onMutate?: () => void,
): Promise<TranscriptState> {
  const { instance, needsInterruptSave, saveNow } = buildTranscriptState(statePath, initialState, onMutate);
  if (needsInterruptSave) {
    await saveNow();
  }
  return instance;
}

function buildTranscriptState(
  statePath: string,
  initialState: TranscriptSnapshot,
  onMutate?: () => void,
): { instance: TranscriptState; needsInterruptSave: boolean; saveNow: () => Promise<void> } {
  let state = initialState;
  let activeWrite: Promise<void> | undefined;
  let dirty = false;
  let dirEnsured = false;
  let saveTimer: NodeJS.Timeout | undefined;
  let tmpCounter = 0;
  let cachedSummary: { revision: number; value: TranscriptSummary } | undefined;
  let cachedDefaultPage: {
    revision: number;
    start: number;
    before: string | null;
    token: string;
    view: TranscriptSnapshot;
  } | undefined;
  let lastNoopImport: {
    revision: number;
    sessionId: string;
    messages: NativeHistory['messages'];
  } | undefined;
  // Whitespace-only stream fragments may arrive before visible text; keep them
  // until a non-whitespace delta arrives so indent/code fences are not lost.
  const pending: { pendingAssistantPrefix: string; messageId?: string } = { pendingAssistantPrefix: '' };

  // O(1) current-turn tracking to avoid O(N) backward scans on every streaming delta/activity.
  let turnStartIndex = 0;
  const turnActivitiesById = new Map<string, number>();
  const turnAssistantsById = new Map<string, number>();
  let runningThinkingIndices = new Set<number>();
  let runningOtherActivityIndices = new Set<number>();

  function rebuildTurnIndex(): void {
    turnStartIndex = currentTurnStart(state.messages);
    turnActivitiesById.clear();
    turnAssistantsById.clear();
    runningThinkingIndices.clear();
    runningOtherActivityIndices.clear();
    for (let index = turnStartIndex; index < state.messages.length; index += 1) {
      const message = state.messages[index];
      if (message.role === 'activity') {
        if (message.activityId) turnActivitiesById.set(message.activityId, index);
        if (message.activityState === 'running') {
          if (message.activityKind === 'thinking') runningThinkingIndices.add(index);
          else runningOtherActivityIndices.add(index);
        }
      } else if (message.role === 'assistant' && message.messageId) {
        turnAssistantsById.set(message.messageId, index);
      }
    }
  }

  function finishRunningActivitiesFast(
    status: 'done' | 'error' | 'stopped',
    kind?: EngineActivity['kind'],
  ): void {
    const finishSet = (indices: Set<number>) => {
      if (indices.size === 0) return;
      for (const index of indices) {
        const message = state.messages[index];
        if (!message || message.role !== 'activity' || message.activityState !== 'running') continue;
        if (kind && message.activityKind !== kind) continue;
        const label = message.activityKind === 'thinking' ? '思考' : '工具执行';
        const next: TranscriptMessage = {
          ...message,
          activityState: status,
          text: status === 'done' ? `${label}完成`
            : status === 'error' ? `${label}失败` : `${label}已停止`,
        };
        state.messages[index] = next;
      }
      if (!kind) {
        indices.clear();
      } else if (kind === 'thinking') {
        runningThinkingIndices.clear();
      } else {
        for (const index of [...indices]) {
          if (state.messages[index]?.activityState !== 'running') indices.delete(index);
        }
      }
    };
    if (!kind || kind === 'thinking') finishSet(runningThinkingIndices);
    if (!kind || kind !== 'thinking') finishSet(runningOtherActivityIndices);
  }

  rebuildTurnIndex();

  async function writeSerialized(serialized: string): Promise<void> {
    const tmp = `${statePath}.${process.pid}.${tmpCounter += 1}.tmp`;
    let renamed = false;
    try {
      if (!dirEnsured) {
        await mkdir(dirname(statePath), { recursive: true });
        dirEnsured = true;
      }
      await writeFile(tmp, serialized, 'utf8');
      await rename(tmp, statePath);
      renamed = true;
    } catch (error) {
      dirEnsured = false;
      throw error;
    } finally {
      if (!renamed) await rm(tmp, { force: true }).catch(() => undefined);
    }
  }

  function drainWrites(): Promise<void> {
    if (activeWrite) return activeWrite;
    const run = (async () => {
      while (dirty) {
        dirty = false;
        const serialized = JSON.stringify(state) + '\n';
        try {
          await writeSerialized(serialized);
        } catch (error) {
          dirty = true;
          throw error;
        }
      }
    })();
    activeWrite = run;
    void run.finally(() => {
      if (activeWrite === run) activeWrite = undefined;
    }).catch(() => undefined);
    return run;
  }

  async function saveNow(): Promise<void> {
    dirty = true;
    while (true) {
      const current = activeWrite;
      if (current) {
        await current.catch(() => undefined);
      }
      if (!dirty) return;
      await drainWrites();
    }
  }

  async function commitSnapshot(next: TranscriptSnapshot): Promise<void> {
    if (activeWrite) await activeWrite.catch(() => undefined);
    const serialized = JSON.stringify(next) + '\n';
    const run = writeSerialized(serialized);
    activeWrite = run;
    try {
      await run;
    } finally {
      if (activeWrite === run) activeWrite = undefined;
    }
    state = next;
    dirty = false;
    rebuildTurnIndex();
    onMutate?.();
  }

  function scheduleSave(): void {
    dirty = true;
    if (saveTimer) clearTimeout(saveTimer);
    saveTimer = setTimeout(() => {
      saveTimer = undefined;
      void drainWrites().catch(error => {
        console.warn('[transcript] Could not save session history:', error);
      });
    }, SAVE_DELAY_MS);
    saveTimer.unref();
  }

  function mutate(update: () => void): void {
    update();
    state.revision += 1;
    state.updatedAt = Date.now();
    onMutate?.();
    scheduleSave();
  }

  async function flush(): Promise<void> {
    if (saveTimer) {
      clearTimeout(saveTimer);
      saveTimer = undefined;
    }
    while (true) {
      if (activeWrite) {
        await activeWrite;
      }
      if (!dirty) return;
      await drainWrites();
    }
  }

  function getDefaultPageView(): TranscriptSnapshot {
    if (cachedDefaultPage?.revision === state.revision) {
      return cachedDefaultPage.view;
    }
    const messages = state.messages;
    const start = transcriptPageStart(messages, messages.length);
    const slice = messages.slice(start);
    const before = start > 0
      ? Buffer.from(JSON.stringify({ index: start, anchor: hashMessage(messages[start]) })).toString('base64url')
      : null;
    const token = hashValue({ revision: state.revision, start, messages: slice });
    const view: TranscriptSnapshot = {
      ...state,
      messages: slice,
      history: {
        start,
        total: messages.length,
        before,
        token,
      },
    };
    cachedDefaultPage = { revision: state.revision, start, before, token, view };
    return view;
  }

  let needsInterruptSave = false;
  if (state.running) {
    state.running = false;
    finishRunningActivitiesFast('stopped');
    state.messages.push({ role: 'system', text: INTERRUPTED_MESSAGE });
    state.revision += 1;
    state.updatedAt = Date.now();
    clearPendingAssistantPrefix(pending);
    needsInterruptSave = true;
  }

  const instance: TranscriptState = {
    isLoaded: () => true,
    async preload(): Promise<void> {},

    snapshot(page): TranscriptSnapshot {
      if (!page) return cloneSnapshot(state);
      if (page.before === undefined) {
        return cloneSnapshot(getDefaultPageView());
      }
      return cloneSnapshot(transcriptPageView(state, page.before));
    },

    snapshotView(page): TranscriptSnapshot {
      if (!page) return state;
      if (page.before === undefined) return getDefaultPageView();
      return transcriptPageView(state, page.before);
    },

    meta(): TranscriptMeta {
      return {
        revision: state.revision,
        running: state.running,
        updatedAt: state.updatedAt,
        engineSessionId: state.engineSessionId,
        sessionInfo: { ...state.sessionInfo },
      };
    },

    revision(): number {
      return state.revision;
    },

    messagesView(): readonly TranscriptMessage[] {
      return state.messages;
    },

    summary(): TranscriptSummary {
      if (cachedSummary?.revision === state.revision) {
        return { ...cachedSummary.value };
      }
      let preview: string | undefined;
      for (let index = state.messages.length - 1; index >= 0; index -= 1) {
        const message = state.messages[index];
        if (message.role === 'user' || message.role === 'assistant') {
          const candidate = extractPreview(message.text, 160);
          if (candidate) {
            preview = candidate;
            break;
          }
        }
      }
      const value: TranscriptSummary = {
        engineSessionId: state.engineSessionId,
        updatedAt: state.updatedAt,
        running: state.running,
        messageCount: state.messages.length,
        model: state.sessionInfo.model,
        remainingTokens: state.sessionInfo.remainingTokens,
        preview,
      };
      cachedSummary = { revision: state.revision, value };
      return { ...value };
    },

    beginPrompt(
      prompt: string,
      attachments: AttachmentDescriptor[] = [],
      sandboxMode?: CodexSandboxMode,
      nativePrompt?: string,
      nativeLocalOnly?: boolean,
    ): void {
      clearPendingAssistantPrefix(pending);
      mutate(() => {
        state.running = true;
        state.sandboxMode = sandboxMode;
        state.messages.push({
          role: 'user',
          text: prompt,
          ...(nativePrompt !== undefined && nativePrompt !== prompt ? { nativePrompt } : {}),
          ...(nativeLocalOnly ? { nativeLocalOnly: true } : {}),
          attachments: attachments.length ? cloneAttachments(attachments) : undefined,
        });
        turnStartIndex = state.messages.length;
        turnActivitiesById.clear();
        turnAssistantsById.clear();
        runningThinkingIndices.clear();
        runningOtherActivityIndices.clear();
      });
    },

    appendSteer(text): void {
      if (state.running) mutate(() => state.messages.push({ role: 'user', text, steer: true }));
    },

    appendText(text: string, metadata: EngineTextMetadata = {}): void {
      if ((!text && !metadata.replace) || !state.running) return;
      const { messageId, phase, replace } = metadata;
      let last: TranscriptMessage | undefined;
      if (messageId) {
        const idx = turnAssistantsById.get(messageId);
        if (idx !== undefined) {
          const candidate = state.messages[idx];
          if (candidate?.role === 'assistant' && candidate.messageId === messageId) {
            last = candidate;
          }
        }
      } else {
        last = state.messages.at(-1);
      }
      if (last?.role === 'assistant' && last.messageId === messageId) {
        mutate(() => {
          last!.text = replace ? text : last!.text + text;
          if (phase) last!.phase = phase;
          messageHashCache.delete(last!);
        });
        return;
      }

      if (replace || pending.messageId !== messageId) clearPendingAssistantPrefix(pending);
      pending.messageId = messageId;
      // Hold leading whitespace until visible text arrives; never paint blank bubbles.
      if (!text.trim()) {
        pending.pendingAssistantPrefix += text;
        return;
      }

      const nextText = pending.pendingAssistantPrefix + text;
      clearPendingAssistantPrefix(pending);
      mutate(() => {
        finishRunningActivitiesFast('done', 'thinking');
        const msg: TranscriptMessage = {
          role: 'assistant',
          text: nextText,
          ...(messageId ? { messageId } : {}),
          ...(phase ? { phase } : {}),
        };
        const idx = state.messages.push(msg) - 1;
        if (messageId) turnAssistantsById.set(messageId, idx);
      });
    },

    setAssistantAttachments(index, attachments): boolean {
      const message = state.messages[index];
      if (message?.role !== 'assistant'
          || sameAttachments(message.attachments, attachments)) return false;
      mutate(() => {
        message.attachments = attachments.length ? cloneAttachments(attachments) : undefined;
        messageHashCache.delete(message);
      });
      return true;
    },

    mergeActivity(activity: EngineActivity): void {
      if (!state.running || activity.kind === 'summary') return;
      mutate(() => {
        if (activity.kind === 'tool' && activity.state === 'running') {
          finishRunningActivitiesFast('done', 'thinking');
        }
        const existingIndex = turnActivitiesById.get(activity.id);
        const index = existingIndex !== undefined && existingIndex >= turnStartIndex
          && state.messages[existingIndex]?.role === 'activity'
          && state.messages[existingIndex]?.activityId === activity.id
          ? existingIndex
          : -1;
        const next = activityMessage(activity, index >= 0 ? state.messages[index] : undefined);
        let targetIndex: number;
        if (index >= 0) {
          state.messages[index] = next;
          targetIndex = index;
        } else {
          targetIndex = state.messages.push(next) - 1;
          turnActivitiesById.set(activity.id, targetIndex);
        }
        runningThinkingIndices.delete(targetIndex);
        runningOtherActivityIndices.delete(targetIndex);
        if (next.activityState === 'running') {
          if (next.activityKind === 'thinking') runningThinkingIndices.add(targetIndex);
          else runningOtherActivityIndices.add(targetIndex);
        }
      });
    },

    setSessionInfo(info: EngineSessionInfo): boolean {
      const merged: EngineSessionInfo = { ...state.sessionInfo, ...info };
      if (sameSessionInfo(state.sessionInfo, merged)) return false;
      mutate(() => {
        state.sessionInfo = merged;
      });
      return true;
    },

    setEngineSessionId(sessionId: string | undefined): void {
      if (state.engineSessionId === sessionId) return;
      mutate(() => {
        if (state.engineSessionId) {
          let lastUser = -1;
          for (let index = state.messages.length - 1; index >= 0; index -= 1) {
            if (state.messages[index].role === 'user') {
              lastUser = index;
              break;
            }
          }
          state.nativeHistoryStart = state.running && lastUser >= 0 ? lastUser : state.messages.length;
        }
        state.engineSessionId = sessionId;
      });
    },

    setNativePrompt(prompt: string): void {
      if (!state.running) return;
      let user: TranscriptMessage | undefined;
      for (let index = state.messages.length - 1; index >= 0; index -= 1) {
        if (state.messages[index].role === 'user') {
          user = state.messages[index];
          break;
        }
      }
      if (!user || (user.nativePrompt ?? user.text) === prompt) return;
      mutate(() => {
        user!.nativePrompt = prompt;
        messageHashCache.delete(user!);
      });
    },

    async finishDone(): Promise<void> {
      if (!state.running) return flush();
      clearPendingAssistantPrefix(pending);
      mutate(() => {
        state.running = false;
        finishRunningActivitiesFast('done');
        if (!hasAssistantReplyAfterLastUser(state.messages)) {
          state.messages.push({ role: 'system', text: '本轮没有返回文本，请重试' });
        }
      });
      await flush();
    },

    async finishStopped(): Promise<void> {
      if (!state.running) return flush();
      clearPendingAssistantPrefix(pending);
      mutate(() => {
        state.running = false;
        finishRunningActivitiesFast('stopped');
        state.messages.push({ role: 'system', text: '已停止' });
      });
      await flush();
    },

    async finishError(message: string): Promise<void> {
      if (!state.running) return flush();
      clearPendingAssistantPrefix(pending);
      mutate(() => {
        state.running = false;
        finishRunningActivitiesFast('error');
        state.messages.push({ role: 'system', text: `错误：${message}` });
      });
      await flush();
    },

    async clear(): Promise<void> {
      clearPendingAssistantPrefix(pending);
      mutate(() => {
        state.running = false;
        state.engineSessionId = undefined;
        state.nativeHistoryStart = undefined;
        state.sandboxMode = undefined;
        state.sessionInfo = {};
        state.messages = [];
        turnStartIndex = 0;
        turnActivitiesById.clear();
        turnAssistantsById.clear();
        runningThinkingIndices.clear();
        runningOtherActivityIndices.clear();
      });
      await flush();
    },

    async importNativeHistory(history): Promise<{ changed: boolean; external: boolean }> {
      if (state.running || state.engineSessionId !== history.sessionId) {
        return { changed: false, external: false };
      }
      if (lastNoopImport
        && lastNoopImport.revision === state.revision
        && lastNoopImport.sessionId === history.sessionId
        && lastNoopImport.messages === history.messages
        && !dirty
        && !activeWrite) {
        return { changed: false, external: false };
      }
      await flush();
      if (state.running || state.engineSessionId !== history.sessionId) {
        return { changed: false, external: false };
      }
      const merged = mergeNativeMessagesWithDiff(state.messages, history.messages, state.nativeHistoryStart);
      if (!merged.changed) {
        lastNoopImport = {
          revision: state.revision,
          sessionId: history.sessionId,
          messages: history.messages,
        };
        return { changed: false, external: false };
      }
      const next: TranscriptSnapshot = {
        ...state,
        messages: merged.messages,
        revision: state.revision + 1,
        updatedAt: Date.now(),
      };
      await commitSnapshot(next);
      lastNoopImport = {
        revision: state.revision,
        sessionId: history.sessionId,
        messages: history.messages,
      };
      return { changed: true, external: merged.external };
    },

    async recordRejectedPrompt(prompt, error, attachments = []): Promise<void> {
      if (state.running) throw new Error('session_busy');
      await flush();
      await commitSnapshot({
        ...state,
        revision: state.revision + 1,
        updatedAt: Date.now(),
        messages: [...state.messages, {
          role: 'user', text: prompt, nativeLocalOnly: true,
          ...(attachments.length ? { attachments: cloneAttachments(attachments) } : {}),
        }, { role: 'system', text: '错误：' + error }],
      });
    },

    flush,
  };

  return { instance, needsInterruptSave, saveNow };
}

function emptySnapshot(): TranscriptSnapshot {
  return {
    version: SCHEMA_VERSION,
    revision: 0,
    running: false,
    updatedAt: Date.now(),
    sessionInfo: {},
    messages: [],
  };
}

function parseLoadedState(raw: string, statePath: string): TranscriptSnapshot {
  const parsed = JSON.parse(raw) as Partial<TranscriptSnapshot>;
  if (!isRecord(parsed) || parsed.version !== SCHEMA_VERSION || !Array.isArray(parsed.messages)) {
    throw new Error(`Invalid transcript state: ${statePath}`);
  }
  const rawMessages = parsed.messages as unknown[];
  const messages = new Array<TranscriptMessage>(rawMessages.length);
  for (let i = 0; i < rawMessages.length; i += 1) {
    const entry = rawMessages[i];
    if (!isTranscriptMessage(entry)) {
      throw new Error(`Invalid transcript state: ${statePath}`);
    }
    const msg = entry as TranscriptMessage & Record<string, unknown>;
    // Fast path: keep clean parsed objects untouched so V8 preserves fast hidden classes (no `delete` deopt).
    const invalidMessageId = 'messageId' in msg
      && (msg.role !== 'assistant' || typeof msg.messageId !== 'string' || !msg.messageId);
    const validPhase = msg.role === 'assistant' ? assistantPhase(msg.phase) : undefined;
    const invalidPhase = 'phase' in msg && validPhase === undefined;
    const hasNative = 'native' in msg;
    const validBinding = hasNative && msg.role === 'user' && isRecord(msg.native)
      && Array.isArray(msg.native.ids) && msg.native.ids.length > 0
      && msg.native.ids.every(id => typeof id === 'string' && id.length > 0)
      && typeof msg.native.hash === 'string' && SHA256_HEX_PATTERN.test(msg.native.hash);
    const invalidNative = hasNative && !validBinding;
    const invalidNativePrompt = 'nativePrompt' in msg && typeof msg.nativePrompt !== 'string';
    const invalidNativeLocalOnly = 'nativeLocalOnly' in msg && msg.nativeLocalOnly !== true;
    if (!invalidMessageId && !invalidPhase && !invalidNative && !invalidNativePrompt && !invalidNativeLocalOnly) {
      messages[i] = msg;
    } else {
      const { native, nativePrompt, nativeLocalOnly, messageId, phase, ...rest } = msg;
      messages[i] = {
        ...(rest as TranscriptMessage),
        ...(msg.role === 'assistant' && typeof messageId === 'string' && messageId ? { messageId } : {}),
        ...(validPhase ? { phase: validPhase } : {}),
        ...(validBinding ? { native: native as NativeBinding } : {}),
        ...(typeof nativePrompt === 'string' ? { nativePrompt } : {}),
        ...(nativeLocalOnly === true ? { nativeLocalOnly: true } : {}),
      };
    }
  }
  return {
    version: SCHEMA_VERSION,
    revision: typeof parsed.revision === 'number' ? parsed.revision : 0,
    running: parsed.running === true,
    updatedAt: typeof parsed.updatedAt === 'number' ? parsed.updatedAt : Date.now(),
    engineSessionId: typeof parsed.engineSessionId === 'string'
      ? parsed.engineSessionId
      : undefined,
    ...(Number.isSafeInteger(parsed.nativeHistoryStart)
      && parsed.nativeHistoryStart! >= 0 && parsed.nativeHistoryStart! <= messages.length
      ? { nativeHistoryStart: parsed.nativeHistoryStart } : {}),
    sandboxMode: isCodexSandboxMode(parsed.sandboxMode)
      ? parsed.sandboxMode
      : undefined,
    sessionInfo: isRecord(parsed.sessionInfo) ? parsed.sessionInfo as EngineSessionInfo : {},
    messages,
  };
}

async function loadState(statePath: string): Promise<TranscriptSnapshot> {
  try {
    return parseLoadedState(await readFile(statePath, 'utf8'), statePath);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return emptySnapshot();
    throw error;
  }
}

function loadStateSync(statePath: string): TranscriptSnapshot {
  try {
    return parseLoadedState(readFileSync(statePath, 'utf8'), statePath);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return emptySnapshot();
    throw error;
  }
}

function activityMessage(activity: EngineActivity, previous?: TranscriptMessage): TranscriptMessage {
  return {
    role: 'activity',
    text: activityLabel(activity),
    activityId: activity.id,
    activityKind: activity.kind,
    activityState: activity.state,
    activityTool: activity.toolName ?? previous?.activityTool,
    activityDetail: activity.detail ?? previous?.activityDetail,
    activityDurationMs: activity.durationMs ?? previous?.activityDurationMs,
  };
}

function activityLabel(activity: EngineActivity): string {
  if (activity.kind === 'thinking') return activity.state === 'running' ? '正在思考' : '思考完成';
  const action = activity.toolName ? `调用 ${activity.toolName}` : '调用工具';
  if (activity.state === 'running') return `正在${action}`;
  if (activity.state === 'error') return `${action}失败`;
  return `已${action}`;
}

function currentTurnStart(messages: TranscriptMessage[]): number {
  for (let index = messages.length - 1; index >= 0; index -= 1) {
    if (messages[index].role === 'user' && !messages[index].steer) return index + 1;
  }
  return 0;
}

function hasAssistantReplyAfterLastUser(messages: TranscriptMessage[]): boolean {
  let lastUser = -1;
  for (let index = messages.length - 1; index >= 0; index -= 1) {
    if (messages[index].role === 'user') {
      lastUser = index;
      break;
    }
  }
  if (lastUser < 0) return true;
  for (let index = lastUser + 1; index < messages.length; index += 1) {
    const message = messages[index];
    if (message.role === 'assistant'
      && (message.text.trim().length > 0 || Boolean(message.attachments?.length))) {
      return true;
    }
  }
  return false;
}

function hashValue(value: unknown): string {
  return createHash('sha256').update(JSON.stringify(value)).digest('base64url');
}

function hashMessage(message: TranscriptMessage): string {
  let cached = messageHashCache.get(message);
  if (cached === undefined) {
    cached = hashValue(message);
    messageHashCache.set(message, cached);
  }
  return cached;
}

function extractPreview(text: string, maxChars: number): string | undefined {
  let out = '';
  let inSpace = false;
  for (let i = 0; i < text.length; i += 1) {
    const code = text.charCodeAt(i);
    const isSpace = code <= 32 || code === 160 || code === 0x3000 || (code > 127 && /\s/.test(text[i]));
    if (isSpace) {
      if (out.length > 0) inSpace = true;
      continue;
    }
    if (inSpace) {
      out += ' ';
      inSpace = false;
      if (out.length >= maxChars) break;
    }
    out += text[i];
    if (out.length >= maxChars) break;
  }
  return out.length > 0 ? out.slice(0, maxChars).trimEnd() : undefined;
}

function sameSessionInfo(a: EngineSessionInfo, b: EngineSessionInfo): boolean {
  const keysA = Object.keys(a) as (keyof EngineSessionInfo)[];
  const keysB = Object.keys(b) as (keyof EngineSessionInfo)[];
  if (keysA.length !== keysB.length) return false;
  for (const key of keysA) {
    if (a[key] !== b[key]) return false;
  }
  return true;
}

function sameAttachments(a: AttachmentDescriptor[] | undefined, b: AttachmentDescriptor[]): boolean {
  const lenA = a?.length ?? 0;
  if (lenA !== b.length) return false;
  if (lenA === 0) return true;
  for (let i = 0; i < lenA; i += 1) {
    const left = a![i];
    const right = b[i];
    if (left.id !== right.id || left.name !== right.name || left.mimeType !== right.mimeType
      || left.size !== right.size || left.source !== right.source) {
      return false;
    }
  }
  return true;
}

function cloneAttachments(attachments: AttachmentDescriptor[]): AttachmentDescriptor[] {
  const out = new Array<AttachmentDescriptor>(attachments.length);
  for (let i = 0; i < attachments.length; i += 1) {
    const item = attachments[i];
    out[i] = item.source !== undefined
      ? { id: item.id, name: item.name, mimeType: item.mimeType, size: item.size, source: item.source }
      : { id: item.id, name: item.name, mimeType: item.mimeType, size: item.size };
  }
  return out;
}

function cloneMessage(message: TranscriptMessage): TranscriptMessage {
  const copy: TranscriptMessage = { ...message };
  if (message.attachments) copy.attachments = cloneAttachments(message.attachments);
  if (message.native) copy.native = { ids: message.native.ids.slice(), hash: message.native.hash };
  return copy;
}

function cloneSnapshot(snapshot: TranscriptSnapshot): TranscriptSnapshot {
  const messages = new Array<TranscriptMessage>(snapshot.messages.length);
  for (let i = 0; i < snapshot.messages.length; i += 1) {
    messages[i] = cloneMessage(snapshot.messages[i]);
  }
  return {
    ...snapshot,
    sessionInfo: { ...snapshot.sessionInfo },
    messages,
    ...(snapshot.history ? { history: { ...snapshot.history } } : {}),
  };
}

function transcriptPageStart(messages: TranscriptMessage[], end: number): number {
  const lowerBound = Math.max(0, end - TRANSCRIPT_PAGE_MAX_RECORDS);
  const bodyIndices: number[] = [];
  const isProcessPart = (message: TranscriptMessage) => message.role === 'assistant'
    || (message.role === 'activity'
      && (message.activityKind === 'tool' || message.activityKind === 'thinking'));
  let index = lowerBound;
  while (index < end) {
    if (!isProcessPart(messages[index])) {
      if (messages[index].role !== 'activity') bodyIndices.push(index);
      index += 1;
      continue;
    }
    const segmentStart = index;
    let typed = false;
    let lastActivity = -1;
    while (index < end && isProcessPart(messages[index])) {
      if (messages[index].phase !== undefined) typed = true;
      if (messages[index].role === 'activity') lastActivity = index;
      index += 1;
    }
    for (let part = segmentStart; part < index; part += 1) {
      const message = messages[part];
      if (message.role === 'assistant' && message.phase !== 'commentary'
        && (typed || part > lastActivity)
        && (message.text.trim().length > 0 || message.attachments?.length)) {
        bodyIndices.push(part);
      }
    }
  }
  const precedingBody = bodyIndices.at(-TRANSCRIPT_PAGE_SIZE - 1);
  return precedingBody === undefined ? lowerBound : precedingBody + 1;
}

function transcriptPageView(snapshot: TranscriptSnapshot, before?: string): TranscriptSnapshot {
  const messages = snapshot.messages;
  let end = messages.length;
  if (before !== undefined) {
    let cursor: { index?: unknown; anchor?: unknown };
    try {
      if (!CURSOR_PATTERN.test(before)) throw new Error();
      cursor = JSON.parse(Buffer.from(before, 'base64url').toString('utf8'));
      if (!cursor || !Number.isSafeInteger(cursor.index) || Number(cursor.index) < 1
        || typeof cursor.anchor !== 'string') throw new Error();
    } catch {
      throw new Error('invalid_transcript_cursor');
    }
    end = Number(cursor.index);
    if (end >= messages.length || hashMessage(messages[end]) !== cursor.anchor) {
      throw new Error('transcript_history_changed');
    }
  }
  const start = transcriptPageStart(messages, end);
  const page = messages.slice(start, end);
  return {
    ...snapshot,
    messages: page,
    history: {
      start,
      total: messages.length,
      before: start > 0
        ? Buffer.from(JSON.stringify({ index: start, anchor: hashMessage(messages[start]) })).toString('base64url')
        : null,
      token: hashValue({ revision: snapshot.revision, start, messages: page }),
    },
  };
}

function isTranscriptMessage(value: unknown): value is TranscriptMessage {
  if (!isRecord(value) || typeof value.text !== 'string') return false;
  if (value.attachments !== undefined
    && (!Array.isArray(value.attachments) || !value.attachments.every(isAttachmentDescriptor))) {
    return false;
  }
  return value.role === 'user' || value.role === 'assistant' || value.role === 'system' || value.role === 'activity';
}

function isAttachmentDescriptor(value: unknown): value is AttachmentDescriptor {
  return isRecord(value)
    && typeof value.id === 'string'
    && typeof value.name === 'string'
    && typeof value.mimeType === 'string'
    && typeof value.size === 'number'
    && (value.source === undefined || typeof value.source === 'string');
}

function isCodexSandboxMode(value: unknown): value is CodexSandboxMode {
  return value === 'read-only'
    || value === 'workspace-write'
    || value === 'danger-full-access';
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}
