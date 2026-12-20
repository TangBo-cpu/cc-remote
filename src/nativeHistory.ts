import { createHash } from 'node:crypto';
import type { TranscriptMessage } from './transcriptState.js';
import type { AgentEngine, AssistantPhase } from './engineBridge.js';

export const MAX_NATIVE_SESSION_BYTES = 20 * 1024 * 1024;

export type NativeSessionSummary = {
  sessionId: string;
  engine: AgentEngine;
  title: string;
  workspaceDir: string;
  updatedAt: number;
};

export type NativeMessage = {
  id: string;
  role: 'user' | 'assistant';
  text: string;
  phase?: AssistantPhase;
};

export type NativeHistory = {
  sessionId: string;
  messages: NativeMessage[];
  running: boolean;
};

export type NativeBinding = { ids: string[]; hash: string };

type Turn<T> = { messages: T[] };

const turnBindingCache = new WeakMap<NativeMessage, {
  messages: NativeMessage[];
  binding: NativeBinding;
}>();

function turns<T extends { role: string }>(messages: T[]): { leading: T[]; turns: Turn<T>[] } {
  const leading: T[] = [];
  const result: Turn<T>[] = [];
  for (let i = 0; i < messages.length; i += 1) {
    const message = messages[i];
    if (message.role === 'user') result.push({ messages: [message] });
    else if (result.length > 0) result[result.length - 1].messages.push(message);
    else leading.push(message);
  }
  return { leading, turns: result };
}

function normalize(text: string): string {
  return text.includes('\r') ? text.replace(/\r\n/g, '\n').trim() : text.trim();
}

function sameIds(a: string[], b: string[]): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i += 1) {
    if (a[i] !== b[i]) return false;
  }
  return true;
}

function sameBinding(a: NativeBinding | undefined, b: NativeBinding): boolean {
  if (!a || a.hash !== b.hash) return false;
  return sameIds(a.ids, b.ids);
}

function sameTurnMessages(a: NativeMessage[], b: NativeMessage[]): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i += 1) {
    if (a[i] !== b[i]) return false;
  }
  return true;
}

function assistantText(turn: Turn<{ role: string; text: string }>): string {
  let combined = '';
  for (let i = 0; i < turn.messages.length; i += 1) {
    const message = turn.messages[i];
    if (message.role === 'assistant') combined += message.text;
  }
  return normalize(combined);
}

function matchesReplies(
  local: Turn<{ role: string; text: string }>,
  native: Turn<{ role: string; text: string }>,
): boolean {
  if (assistantText(local) === assistantText(native)) return true;
  let expected = '';
  for (let i = 0; i < local.messages.length; i += 1) {
    const message = local.messages[i];
    if (message.role === 'assistant') expected += normalize(message.text);
  }
  if (!expected) return false;
  const offsets = new Set([0]);
  for (let i = 0; i < native.messages.length; i += 1) {
    const message = native.messages[i];
    if (message.role !== 'assistant') continue;
    const text = normalize(message.text);
    for (const offset of [...offsets]) {
      if (expected.startsWith(text, offset)) offsets.add(offset + text.length);
    }
  }
  return offsets.has(expected.length);
}

function binding(turn: Turn<NativeMessage>): NativeBinding {
  const first = turn.messages[0];
  const cached = turnBindingCache.get(first);
  if (cached && sameTurnMessages(cached.messages, turn.messages)) {
    return cached.binding;
  }
  const ids = new Array<string>(turn.messages.length);
  for (let i = 0; i < turn.messages.length; i += 1) ids[i] = turn.messages[i].id;
  const computed: NativeBinding = {
    ids,
    hash: createHash('sha256').update(JSON.stringify(turn.messages)).digest('hex'),
  };
  turnBindingCache.set(first, { messages: turn.messages, binding: computed });
  return computed;
}

function matches(local: Turn<TranscriptMessage>, native: Turn<NativeMessage>): boolean {
  const user = local.messages[0];
  let prompt = normalize(user.nativePrompt ?? user.text);
  const nativePrompt = normalize(native.messages[0].text);
  if (!user.nativePrompt && user.attachments?.length) {
    prompt ||= '请查看附件并根据内容处理。';
    const marker = '\n\n以下附件由用户通过 CC Remote 上传。请先读取需要的文件。\n';
    if (nativePrompt.startsWith(prompt + marker)) {
      return matchesReplies(local, native);
    }
  }
  return prompt === nativePrompt && matchesReplies(local, native);
}

function hasPhaseChange(existing: TranscriptMessage[], incoming: NativeMessage[]): boolean {
  let existingCursor = 0;
  for (let i = 0; i < incoming.length; i += 1) {
    const message = incoming[i];
    if (message.role !== 'assistant') continue;
    let existingReply: TranscriptMessage | undefined;
    while (existingCursor < existing.length) {
      const candidate = existing[existingCursor++];
      if (candidate.role === 'assistant') {
        existingReply = candidate;
        break;
      }
    }
    if (message.phase
      && (message.phase !== existingReply?.phase || message.id !== existingReply?.messageId)) {
      return true;
    }
  }
  return false;
}

export function mergeNativeMessages(
  messages: TranscriptMessage[],
  incoming: NativeMessage[],
  start = 0,
): { messages: TranscriptMessage[]; external: boolean } {
  const { messages: merged, external } = mergeNativeMessagesWithDiff(messages, incoming, start);
  return { messages: merged, external };
}

export function mergeNativeMessagesWithDiff(
  messages: TranscriptMessage[],
  incoming: NativeMessage[],
  start = 0,
): { messages: TranscriptMessage[]; external: boolean; changed: boolean } {
  const local = turns(start > 0 ? messages.slice(start) : messages);
  const native = turns(incoming).turns;
  if (native.length === 0) {
    if (local.turns.some(turn => turn.messages[0].native)) throw new Error('native_history_conflict');
    return { messages, external: false, changed: false };
  }
  const ids = new Set<string>();
  for (let i = 0; i < incoming.length; i += 1) {
    const id = incoming[i].id;
    if (!id || ids.has(id)) throw new Error('native_history_invalid');
    ids.add(id);
  }
  // O(N) zero-allocation fast path when every local turn is already bound 1:1 and unchanged.
  if (local.turns.length === native.length) {
    let allUnchanged = true;
    for (let i = 0; i < native.length; i += 1) {
      const existing = local.turns[i].messages;
      const previous = existing[0].native;
      if (existing[0].nativeLocalOnly || !previous) {
        allUnchanged = false;
        break;
      }
      const turn = native[i];
      if (previous.ids[0] !== turn.messages[0].id) {
        allUnchanged = false;
        break;
      }
      const nextBinding = binding(turn);
      if (!sameBinding(previous, nextBinding) || hasPhaseChange(existing, turn.messages)) {
        allUnchanged = false;
        break;
      }
    }
    if (allUnchanged) return { messages, external: false, changed: false };
  }
  const byId = new Map<string, number>();
  for (let index = 0; index < native.length; index += 1) {
    byId.set(native[index].messages[0].id, index);
  }
  let byPrompt: Map<string, number[]> | undefined;
  const getByPrompt = (): Map<string, number[]> => {
    if (byPrompt) return byPrompt;
    byPrompt = new Map<string, number[]>();
    for (let index = 0; index < native.length; index += 1) {
      const key = normalize(native[index].messages[0].text);
      const indexes = byPrompt.get(key);
      if (indexes) indexes.push(index);
      else byPrompt.set(key, [index]);
    }
    return byPrompt;
  };

  const candidates = local.turns.map(turn => {
    if (turn.messages[0].nativeLocalOnly) return null;
    const user = turn.messages[0];
    const previous = user.native;
    const known = previous ? byId.get(previous.ids[0]) : undefined;
    const indexes = previous ? known === undefined ? [] : [known]
      : user.attachments?.length && !user.nativePrompt
        ? native.flatMap((source, index) => matches(turn, source) ? [index] : [])
        : (getByPrompt().get(normalize(user.nativePrompt ?? user.text)) ?? [])
          .filter(index => matches(turn, native[index]));
    // Failed requests may never have reached the engine; retain their diagnostics.
    if (indexes.length === 0 && !previous && !assistantText(turn)
        && turn.messages.some(message => message.role === 'system')) return null;
    if (indexes.length === 0) throw new Error('native_history_conflict');
    return indexes;
  });
  const earliest: number[] = [];
  let previousIndex = -1;
  for (const indexes of candidates) {
    if (!indexes) { earliest.push(-1); continue; }
    const index = indexes.find(candidate => candidate > previousIndex);
    if (index === undefined) throw new Error('native_history_conflict');
    earliest.push(index);
    previousIndex = index;
  }
  let nextIndex = native.length;
  for (let index = candidates.length - 1; index >= 0; index--) {
    const indexes = candidates[index];
    if (!indexes) continue;
    let match: number | undefined;
    for (let i = indexes.length - 1; i >= 0; i -= 1) {
      if (indexes[i] < nextIndex) { match = indexes[i]; break; }
    }
    if (match !== earliest[index]) throw new Error('native_history_conflict');
    nextIndex = match;
  }

  const matched = new Map<number, number>();
  earliest.forEach((index, localIndex) => { if (index >= 0) matched.set(index, localIndex); });
  const result: TranscriptMessage[] = start > 0
    ? [...messages.slice(0, start), ...local.leading]
    : [...local.leading];
  let external = false;
  let changed = false;
  let localIndex = 0;
  const appendDiagnostics = () => {
    while (localIndex < local.turns.length && candidates[localIndex] === null) {
      result.push(...local.turns[localIndex++].messages);
    }
  };
  appendDiagnostics();
  for (let index = 0; index < native.length; index += 1) {
    const turn = native[index];
    const nextBinding = binding(turn);
    const existingIndex = matched.get(index);
    if (existingIndex === undefined) {
      external = true;
      changed = true;
      for (let messageIndex = 0; messageIndex < turn.messages.length; messageIndex += 1) {
        const message = turn.messages[messageIndex];
        result.push({
          role: message.role,
          text: message.text,
          ...(message.phase ? { messageId: message.id, phase: message.phase } : {}),
          ...(messageIndex === 0 ? { native: nextBinding } : {}),
        });
      }
      continue;
    }
    const existing = local.turns[existingIndex].messages;
    const previous = existing[0].native;
    const idsIdentical = previous !== undefined && sameIds(previous.ids, nextBinding.ids);
    if (previous && !idsIdentical) {
      const nextIdSet = new Set(nextBinding.ids);
      if (previous.ids.some(id => !nextIdSet.has(id))) {
        throw new Error('native_history_conflict');
      }
    }
    const phasesChanged = hasPhaseChange(existing, turn.messages);
    if (phasesChanged || (previous ? previous.hash !== nextBinding.hash
      : assistantText(local.turns[existingIndex]) !== assistantText(turn))) {
      external = true;
      changed = true;
      const existingReplies = existing.filter(message => message.role === 'assistant');
      result.push({ ...existing[0], native: nextBinding });
      const replies = turn.messages.slice(1);
      let replyCursor = 0;
      const updatedReplies: TranscriptMessage[] = [];
      const updatedByMessageId = new Map<string, TranscriptMessage>();
      const updatedByText = new Map<string, TranscriptMessage>();
      let lastNonCommentaryReply: TranscriptMessage | undefined;
      const trackUpdated = (updated: TranscriptMessage) => {
        updatedReplies.push(updated);
        if (updated.messageId && !updatedByMessageId.has(updated.messageId)) {
          updatedByMessageId.set(updated.messageId, updated);
        }
        if (!updatedByText.has(updated.text)) {
          updatedByText.set(updated.text, updated);
        }
        if (updated.phase !== 'commentary') {
          lastNonCommentaryReply = updated;
        }
      };
      for (let i = 1; i < existing.length; i += 1) {
        const message = existing[i];
        if (message.role !== 'assistant') result.push(message);
        else if (replyCursor < replies.length) {
          const reply = replies[replyCursor++];
          const { attachments: _attachments, ...rest } = message;
          const updated: TranscriptMessage = { ...rest, text: reply.text, messageId: reply.id, phase: reply.phase };
          result.push(updated);
          trackUpdated(updated);
        }
      }
      while (replyCursor < replies.length) {
        const message = replies[replyCursor++];
        const updated: TranscriptMessage = {
          role: message.role,
          text: message.text,
          ...(message.phase ? { messageId: message.id, phase: message.phase } : {}),
        };
        result.push(updated);
        trackUpdated(updated);
      }
      // Keep files when resync splits or combines legacy reply blocks.
      for (const message of existingReplies) {
        if (!message.attachments?.length) continue;
        const target = (message.messageId ? updatedByMessageId.get(message.messageId) : undefined)
          ?? updatedByText.get(message.text)
          ?? lastNonCommentaryReply
          ?? updatedReplies.at(-1);
        if (target) {
          target.attachments = [...new Map(
            [...(target.attachments ?? []), ...message.attachments].map(attachment => [attachment.id, attachment]),
          ).values()];
        }
      }
    } else {
      if (!sameBinding(previous, nextBinding)) {
        changed = true;
        result.push({ ...existing[0], native: nextBinding }, ...existing.slice(1));
      } else {
        result.push(...existing);
      }
    }
    localIndex = existingIndex + 1;
    appendDiagnostics();
  }
  if (result.length !== messages.length) changed = true;
  if (!changed) return { messages, external: false, changed: false };
  return { messages: result, external, changed };
}
