import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { createHash } from 'node:crypto';
import type {
  ClaudeActivity,
  ClaudePermissionMode,
  ClaudePermissionRequest,
  ClaudeSessionInfo,
} from './claudeBridge.js';
import { assistantPhase, type AssistantPhase, type CodexSandboxMode, type EngineTextMetadata } from './engineBridge.js';
import type { AttachmentDescriptor } from './attachmentStore.js';
import { mergeNativeMessagesWithDiff, type NativeBinding, type NativeHistory } from './nativeHistory.js';

const SCHEMA_VERSION = 1;
const SAVE_DELAY_MS = 200;
const INTERRUPTED_MESSAGE = '电脑端重启，任务已中断';
export const TRANSCRIPT_PAGE_SIZE = 10;
const TRANSCRIPT_PAGE_MAX_RECORDS = 200;

export type TranscriptMessage = {
  role: 'user' | 'assistant' | 'system' | 'activity';
  text: string;
  messageId?: string;
  phase?: AssistantPhase;
  native?: NativeBinding;
  nativePrompt?: string;
  nativeLocalOnly?: boolean;
  attachments?: AttachmentDescriptor[];
  activityId?: string;
  activityKind?: ClaudeActivity['kind'];
  activityState?: ClaudeActivity['state'] | 'stopped';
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
  permissionMode: ClaudePermissionMode;
  sandboxMode?: CodexSandboxMode;
  pendingPermissions: TranscriptPermissionRequest[];
  sessionInfo: ClaudeSessionInfo;
  messages: TranscriptMessage[];
  history?: {
    start: number;
    total: number;
    before: string | null;
    token: string;
  };
};

export type TranscriptPermissionRequest = Omit<ClaudePermissionRequest, 'input'>;

export type TranscriptSummary = {
  engineSessionId?: string;
  updatedAt: number;
  running: boolean;
  messageCount: number;
  model?: string;
  remainingTokens?: number;
  preview?: string;
  needsAttention: boolean;
};

export type TranscriptMeta = {
  revision: number;
  running: boolean;
  updatedAt: number;
  engineSessionId?: string;
  sessionInfo: ClaudeSessionInfo;
};

export type TranscriptState = {
  snapshot(page?: { before?: string }): TranscriptSnapshot;
  meta(): TranscriptMeta;
  messagesView(): readonly TranscriptMessage[];
  summary(): TranscriptSummary;
  beginPrompt(
    prompt: string,
    permissionMode: ClaudePermissionMode,
    attachments?: AttachmentDescriptor[],
    sandboxMode?: CodexSandboxMode,
    nativePrompt?: string,
    nativeLocalOnly?: boolean,
  ): void;
  appendText(text: string, metadata?: EngineTextMetadata): void;
  setAssistantAttachments(index: number, attachments: AttachmentDescriptor[]): boolean;
  mergeActivity(activity: ClaudeActivity): void;
  setSessionInfo(info: ClaudeSessionInfo): boolean;
  setEngineSessionId(sessionId: string | undefined): void;
  setNativePrompt(prompt: string): void;
  addPermission(request: ClaudePermissionRequest): void;
  removePermission(requestId: string): void;
  finishDone(): Promise<void>;
  finishStopped(): Promise<void>;
  finishError(message: string): Promise<void>;
  clear(): Promise<void>;
  importNativeHistory(history: NativeHistory): Promise<{ changed: boolean; external: boolean }>;
  recordRejectedPrompt(prompt: string, error: string, attachments?: AttachmentDescriptor[]): Promise<void>;
  flush(): Promise<void>;
};

function clearPendingAssistantPrefix(holder: { pendingAssistantPrefix: string; messageId?: string }): void {
  holder.pendingAssistantPrefix = '';
  holder.messageId = undefined;
}

export async function createTranscriptState(
  statePath = join(process.cwd(), '.data', 'transcript.json'),
): Promise<TranscriptState> {
  let state = await loadState(statePath);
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
  } | undefined;
  let lastNoopImport: {
    revision: number;
    sessionId: string;
    messages: NativeHistory['messages'];
  } | undefined;
  // Whitespace-only stream fragments may arrive before visible text; keep them
  // until a non-whitespace delta arrives so indent/code fences are not lost.
  const pending: { pendingAssistantPrefix: string; messageId?: string } = { pendingAssistantPrefix: '' };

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

  if (state.running) {
    state.running = false;
    state.pendingPermissions = [];
    finishActivities(state.messages, 'stopped');
    state.messages.push({ role: 'system', text: INTERRUPTED_MESSAGE });
    state.revision += 1;
    state.updatedAt = Date.now();
    clearPendingAssistantPrefix(pending);
    await saveNow();
  }

  return {
    snapshot(page): TranscriptSnapshot {
      if (!page) return cloneSnapshot(state);
      if (page.before === undefined) {
        if (cachedDefaultPage?.revision !== state.revision) {
          const messages = state.messages;
          const start = transcriptPageStart(messages, messages.length);
          const slice = messages.slice(start);
          cachedDefaultPage = {
            revision: state.revision,
            start,
            before: start > 0
              ? Buffer.from(JSON.stringify({ index: start, anchor: hashValue(messages[start]) })).toString('base64url')
              : null,
            token: hashValue({ revision: state.revision, start, messages: slice }),
          };
        }
        const meta = cachedDefaultPage;
        return structuredClone({
          ...state,
          messages: state.messages.slice(meta.start),
          history: {
            start: meta.start,
            total: state.messages.length,
            before: meta.before,
            token: meta.token,
          },
        });
      }
      return transcriptPage(state, page.before);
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
        needsAttention: state.pendingPermissions.length > 0,
      };
      cachedSummary = { revision: state.revision, value };
      return { ...value };
    },

    beginPrompt(
      prompt: string,
      permissionMode: ClaudePermissionMode,
      attachments: AttachmentDescriptor[] = [],
      sandboxMode?: CodexSandboxMode,
      nativePrompt?: string,
      nativeLocalOnly?: boolean,
    ): void {
      clearPendingAssistantPrefix(pending);
      mutate(() => {
        state.running = true;
        state.permissionMode = permissionMode;
        state.sandboxMode = sandboxMode;
        state.pendingPermissions = [];
        state.messages.push({
          role: 'user',
          text: prompt,
          ...(nativePrompt !== undefined && nativePrompt !== prompt ? { nativePrompt } : {}),
          ...(nativeLocalOnly ? { nativeLocalOnly: true } : {}),
          attachments: attachments.length ? structuredClone(attachments) : undefined,
        });
      });
    },

    appendText(text: string, metadata: EngineTextMetadata = {}): void {
      if ((!text && !metadata.replace) || !state.running) return;
      const { messageId, phase, replace } = metadata;
      const start = currentTurnStart(state.messages);
      let last: TranscriptMessage | undefined;
      if (messageId) {
        const tail = state.messages.at(-1);
        if (tail?.role === 'assistant' && tail.messageId === messageId) {
          last = tail;
        } else {
          for (let index = state.messages.length - 2; index >= start; index -= 1) {
            const candidate = state.messages[index];
            if (candidate.role === 'assistant' && candidate.messageId === messageId) {
              last = candidate;
              break;
            }
          }
        }
      } else {
        last = state.messages.at(-1);
      }
      if (last?.role === 'assistant' && last.messageId === messageId) {
        mutate(() => {
          last.text = replace ? text : last.text + text;
          if (phase) last.phase = phase;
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
        finishActivities(state.messages, 'done', 'thinking');
        state.messages.push({ role: 'assistant', text: nextText,
          ...(messageId ? { messageId } : {}), ...(phase ? { phase } : {}) });
      });
    },

    setAssistantAttachments(index, attachments): boolean {
      const message = state.messages[index];
      if (message?.role !== 'assistant'
          || sameAttachments(message.attachments, attachments)) return false;
      mutate(() => {
        message.attachments = attachments.length ? structuredClone(attachments) : undefined;
      });
      return true;
    },

    mergeActivity(activity: ClaudeActivity): void {
      if (!state.running || activity.kind === 'summary') return;
      mutate(() => {
        if (activity.kind === 'tool' && activity.state === 'running') {
          finishActivities(state.messages, 'done', 'thinking');
        }
        const start = currentTurnStart(state.messages);
        let index = -1;
        for (let candidate = state.messages.length - 1; candidate >= start; candidate -= 1) {
          if (state.messages[candidate].role === 'activity'
              && state.messages[candidate].activityId === activity.id) {
            index = candidate;
            break;
          }
        }
        const next = activityMessage(activity, index >= 0 ? state.messages[index] : undefined);
        if (index >= 0) state.messages[index] = next;
        else state.messages.push(next);
      });
    },

    setSessionInfo(info: ClaudeSessionInfo): boolean {
      const merged: ClaudeSessionInfo = { ...state.sessionInfo, ...info };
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
      mutate(() => { user.nativePrompt = prompt; });
    },

    addPermission(request: ClaudePermissionRequest): void {
      mutate(() => {
        const { input: _input, ...displayRequest } = request;
        const index = state.pendingPermissions.findIndex(item => item.requestId === request.requestId);
        if (index >= 0) state.pendingPermissions[index] = displayRequest;
        else state.pendingPermissions.push(displayRequest);
      });
    },

    removePermission(requestId: string): void {
      const index = state.pendingPermissions.findIndex(item => item.requestId === requestId);
      if (index < 0) return;
      mutate(() => {
        state.pendingPermissions.splice(index, 1);
      });
    },

    async finishDone(): Promise<void> {
      if (!state.running) return flush();
      clearPendingAssistantPrefix(pending);
      mutate(() => {
        state.running = false;
        state.pendingPermissions = [];
        finishActivities(state.messages, 'done');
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
        state.pendingPermissions = [];
        finishActivities(state.messages, 'stopped');
        state.messages.push({ role: 'system', text: '已停止' });
      });
      await flush();
    },

    async finishError(message: string): Promise<void> {
      if (!state.running) return flush();
      clearPendingAssistantPrefix(pending);
      mutate(() => {
        state.running = false;
        state.pendingPermissions = [];
        finishActivities(state.messages, 'error');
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
        state.permissionMode = 'auto';
        state.sandboxMode = undefined;
        state.pendingPermissions = [];
        state.sessionInfo = {};
        state.messages = [];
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
      if (state.running) throw new Error('claude_is_busy');
      await flush();
      await commitSnapshot({
        ...state,
        revision: state.revision + 1,
        updatedAt: Date.now(),
        messages: [...state.messages, {
          role: 'user', text: prompt, nativeLocalOnly: true,
          ...(attachments.length ? { attachments: structuredClone(attachments) } : {}),
        }, { role: 'system', text: '错误：' + error }],
      });
    },

    flush,
  };
}

function emptySnapshot(): TranscriptSnapshot {
  return {
    version: SCHEMA_VERSION,
    revision: 0,
    running: false,
    updatedAt: Date.now(),
    permissionMode: 'auto',
    pendingPermissions: [],
    sessionInfo: {},
    messages: [],
  };
}

async function loadState(statePath: string): Promise<TranscriptSnapshot> {
  try {
    const parsed = JSON.parse(await readFile(statePath, 'utf8')) as
      Partial<TranscriptSnapshot> & { claudeSessionId?: unknown };
    if (!isRecord(parsed) || parsed.version !== SCHEMA_VERSION
      || !Array.isArray(parsed.messages) || !parsed.messages.every(isTranscriptMessage)) {
      throw new Error(`Invalid transcript state: ${statePath}`);
    }
    return {
      version: SCHEMA_VERSION,
      revision: typeof parsed.revision === 'number' ? parsed.revision : 0,
      running: parsed.running === true,
      updatedAt: typeof parsed.updatedAt === 'number' ? parsed.updatedAt : Date.now(),
      engineSessionId: typeof parsed.engineSessionId === 'string'
        ? parsed.engineSessionId
        : typeof parsed.claudeSessionId === 'string'
          ? parsed.claudeSessionId
          : undefined,
      ...(Number.isSafeInteger(parsed.nativeHistoryStart)
        && parsed.nativeHistoryStart! >= 0 && parsed.nativeHistoryStart! <= parsed.messages.length
        ? { nativeHistoryStart: parsed.nativeHistoryStart } : {}),
      sandboxMode: isCodexSandboxMode(parsed.sandboxMode)
        ? parsed.sandboxMode
        : undefined,
      permissionMode: isPermissionMode(parsed.permissionMode) ? parsed.permissionMode : 'auto',
      pendingPermissions: Array.isArray(parsed.pendingPermissions)
        ? parsed.pendingPermissions.filter(isTranscriptPermissionRequest)
        : [],
      sessionInfo: isRecord(parsed.sessionInfo) ? parsed.sessionInfo as ClaudeSessionInfo : {},
      messages: parsed.messages.map(message => {
        const { native, nativePrompt, nativeLocalOnly, messageId, phase, ...rest } = message;
        const validBinding = message.role === 'user' && isRecord(native)
          && Array.isArray(native.ids) && native.ids.length > 0
          && native.ids.every(id => typeof id === 'string' && id.length > 0)
          && typeof native.hash === 'string' && /^[a-f0-9]{64}$/.test(native.hash);
        return {
          ...rest,
          ...(message.role === 'assistant' && typeof messageId === 'string' && messageId ? { messageId } : {}),
          ...(message.role === 'assistant' && assistantPhase(phase) ? { phase } : {}),
          ...(validBinding ? { native: native as NativeBinding } : {}),
          ...(typeof nativePrompt === 'string' ? { nativePrompt } : {}),
          ...(nativeLocalOnly === true ? { nativeLocalOnly: true } : {}),
        };
      }),
    };
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return emptySnapshot();
    throw error;
  }
}

function activityMessage(activity: ClaudeActivity, previous?: TranscriptMessage): TranscriptMessage {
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

function activityLabel(activity: ClaudeActivity): string {
  if (activity.kind === 'thinking') return activity.state === 'running' ? '正在思考' : '思考完成';
  const action = activity.toolName ? `调用 ${activity.toolName}` : '调用工具';
  if (activity.state === 'running') return `正在${action}`;
  if (activity.state === 'error') return `${action}失败`;
  return `已${action}`;
}

function currentTurnStart(messages: TranscriptMessage[]): number {
  for (let index = messages.length - 1; index >= 0; index -= 1) {
    if (messages[index].role === 'user') return index + 1;
  }
  return 0;
}

function finishActivities(
  messages: TranscriptMessage[],
  status: 'done' | 'error' | 'stopped',
  kind?: ClaudeActivity['kind'],
): void {
  for (let index = currentTurnStart(messages); index < messages.length; index += 1) {
    const message = messages[index];
    if (message.role !== 'activity' || message.activityState !== 'running'
        || (kind && message.activityKind !== kind)) continue;
    const label = message.activityKind === 'thinking' ? '思考' : '工具执行';
    messages[index] = {
      ...message,
      activityState: status,
      text: status === 'done' ? `${label}完成`
        : status === 'error' ? `${label}失败` : `${label}已停止`,
    };
  }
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

function extractPreview(text: string, maxChars: number): string | undefined {
  let out = '';
  let inSpace = false;
  for (let i = 0; i < text.length; i += 1) {
    const code = text.charCodeAt(i);
    const isSpace = code <= 32 || code === 160 || code === 0x3000 || /\s/.test(text[i]);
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

function sameSessionInfo(a: ClaudeSessionInfo, b: ClaudeSessionInfo): boolean {
  const keysA = Object.keys(a) as (keyof ClaudeSessionInfo)[];
  const keysB = Object.keys(b) as (keyof ClaudeSessionInfo)[];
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

function cloneSnapshot(snapshot: TranscriptSnapshot): TranscriptSnapshot {
  return structuredClone(snapshot);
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

function transcriptPage(snapshot: TranscriptSnapshot, before?: string): TranscriptSnapshot {
  const messages = snapshot.messages;
  let end = messages.length;
  if (before !== undefined) {
    let cursor: { index?: unknown; anchor?: unknown };
    try {
      if (!/^[\w-]{1,2048}$/.test(before)) throw new Error();
      cursor = JSON.parse(Buffer.from(before, 'base64url').toString('utf8'));
      if (!cursor || !Number.isSafeInteger(cursor.index) || Number(cursor.index) < 1
        || typeof cursor.anchor !== 'string') throw new Error();
    } catch {
      throw new Error('invalid_transcript_cursor');
    }
    end = Number(cursor.index);
    if (end >= messages.length || hashValue(messages[end]) !== cursor.anchor) {
      throw new Error('transcript_history_changed');
    }
  }
  const start = transcriptPageStart(messages, end);
  const page = messages.slice(start, end);
  return structuredClone({
    ...snapshot,
    messages: page,
    history: {
      start,
      total: messages.length,
      before: start > 0
        ? Buffer.from(JSON.stringify({ index: start, anchor: hashValue(messages[start]) })).toString('base64url')
        : null,
      token: hashValue({ revision: snapshot.revision, start, messages: page }),
    },
  });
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

function isTranscriptPermissionRequest(value: unknown): value is TranscriptPermissionRequest {
  return isRecord(value) && typeof value.requestId === 'string' && typeof value.toolName === 'string';
}

function isPermissionMode(value: unknown): value is ClaudePermissionMode {
  return value === 'manual'
    || value === 'acceptEdits'
    || value === 'auto'
    || value === 'dontAsk'
    || value === 'plan'
    || value === 'bypassPermissions';
}

function isCodexSandboxMode(value: unknown): value is CodexSandboxMode {
  return value === 'read-only'
    || value === 'workspace-write'
    || value === 'danger-full-access';
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}
