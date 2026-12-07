import { access, appendFile, open, readFile, readdir, stat, writeFile } from 'node:fs/promises';
import type { Stats } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { MAX_NATIVE_SESSION_BYTES, type NativeHistory, type NativeMessage, type NativeSessionSummary } from './nativeHistory.js';

export const CLAUDE_APP_ENTRYPOINT = 'cc-app';
const SDK_ENTRYPOINTS = new Set(['sdk-cli', 'sdk-ts', 'sdk-py']);
const MAX_HISTORY_CACHE_ENTRIES = 16;
const MAX_HISTORY_CACHE_BYTES = 64 * 1024 * 1024;
const MAX_SUMMARY_CACHE_ENTRIES = 500;
const MAX_PATH_CACHE_ENTRIES = 1000;
const MAX_SYNC_CACHE_ENTRIES = 500;
const IO_CONCURRENCY = 12;
const SDK_MARKER = Buffer.from('sdk-');
const CUSTOM_TITLE_MARKER = Buffer.from('custom-title');

const sessionPathCache = new Map<string, string>();
const syncedHistoryCache = new Map<string, { stamp: string; title: string }>();

function setBoundedMap<K, V>(map: Map<K, V>, key: K, value: V, limit: number): void {
  if (map.has(key)) map.delete(key);
  map.set(key, value);
  while (map.size > limit) {
    const oldest = map.keys().next().value as K | undefined;
    if (oldest === undefined) break;
    map.delete(oldest);
  }
}

async function mapBounded<T, R>(
  items: readonly T[],
  concurrency: number,
  worker: (item: T) => Promise<R>,
): Promise<R[]> {
  if (items.length === 0) return [];
  const results = new Array<R>(items.length);
  let cursor = 0;
  const count = Math.min(concurrency, items.length);
  await Promise.all(Array.from({ length: count }, async () => {
    while (cursor < items.length) {
      const index = cursor++;
      results[index] = await worker(items[index]);
    }
  }));
  return results;
}

export class ClaudeHistoryReader {
  private cache = new Map<string, { path: string; stamp: string; bytes: number; history: NativeHistory }>();
  private cacheBytes = 0;
  private summaryCache = new Map<string, { stamp: string; summary: NativeSessionSummary | null }>();

  constructor(private readonly projectsDir = join(
    process.env.CLAUDE_CONFIG_DIR || join(homedir(), '.claude'), 'projects',
  )) {}

  forget(sessionId: string): void {
    const existing = this.cache.get(sessionId);
    if (existing) {
      this.cacheBytes -= existing.bytes;
      this.cache.delete(sessionId);
    }
    sessionPathCache.delete(`${this.projectsDir}\0${sessionId}.jsonl`);
  }

  private putHistoryCache(sessionId: string, entry: { path: string; stamp: string; bytes: number; history: NativeHistory }): void {
    const existing = this.cache.get(sessionId);
    if (existing) {
      this.cacheBytes -= existing.bytes;
      this.cache.delete(sessionId);
    }
    this.cache.set(sessionId, entry);
    this.cacheBytes += entry.bytes;
    while (this.cache.size > MAX_HISTORY_CACHE_ENTRIES
      || (this.cache.size > 1 && this.cacheBytes > MAX_HISTORY_CACHE_BYTES)) {
      const oldestKey = this.cache.keys().next().value as string | undefined;
      if (oldestKey === undefined) break;
      const oldest = this.cache.get(oldestKey);
      if (oldest) this.cacheBytes -= oldest.bytes;
      this.cache.delete(oldestKey);
    }
  }

  private async readCachedSummary(path: string, sessionId: string, info?: Stats): Promise<NativeSessionSummary | null> {
    let stats = info;
    if (!stats) {
      try {
        stats = await stat(path);
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code === 'ENOENT') return null;
        throw error;
      }
    }
    if (!stats.isFile() || stats.size > MAX_NATIVE_SESSION_BYTES) return null;
    const stamp = `${stats.size}:${stats.mtimeMs}:${stats.ctimeMs}`;
    const cached = this.summaryCache.get(path);
    if (cached && cached.stamp === stamp) {
      this.summaryCache.delete(path);
      this.summaryCache.set(path, cached);
      return cached.summary ? { ...cached.summary } : null;
    }
    const summary = await readClaudeSessionSummary(path, sessionId, stats);
    setBoundedMap(this.summaryCache, path, { stamp, summary }, MAX_SUMMARY_CACHE_ENTRIES);
    return summary ? { ...summary } : null;
  }

  async listSessions(cursor?: string): Promise<{ sessions: NativeSessionSummary[]; nextCursor: string | null }> {
    if (cursor !== undefined && !/^(0|[1-9][0-9]{0,8})$/.test(cursor)) throw new Error('invalid_cursor');
    let projects;
    try {
      projects = await readdir(this.projectsDir, { withFileTypes: true });
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return { sessions: [], nextCursor: null };
      throw error;
    }
    const projectDirs = projects.filter(project => project.isDirectory()).map(project => join(this.projectsDir, project.name));
    const candidates: { path: string; sessionId: string }[] = [];
    const dirEntries = await mapBounded(projectDirs, IO_CONCURRENCY, async directory => {
      try {
        return { directory, entries: await readdir(directory, { withFileTypes: true }) };
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code === 'ENOENT') return { directory, entries: [] };
        throw error;
      }
    });
    for (const { directory, entries } of dirEntries) {
      for (const file of entries) {
        if (!file.isFile() || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.jsonl$/i.test(file.name)) continue;
        candidates.push({ path: join(directory, file.name), sessionId: file.name.slice(0, -6) });
      }
    }
    const statted = await mapBounded(candidates, IO_CONCURRENCY, async candidate => {
      try {
        const info = await stat(candidate.path);
        if (info.size <= MAX_NATIVE_SESSION_BYTES) {
          return { ...candidate, updatedAt: info.mtimeMs, info };
        }
        return undefined;
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code === 'ENOENT') return undefined;
        throw error;
      }
    });
    const files = statted.filter((entry): entry is NonNullable<typeof entry> => entry !== undefined);
    files.sort((a, b) => b.updatedAt - a.updatedAt || a.sessionId.localeCompare(b.sessionId));
    const offset = Number(cursor || 0);
    const pageFiles = files.slice(offset, offset + 50);
    const summaries = await mapBounded(pageFiles, IO_CONCURRENCY, file =>
      this.readCachedSummary(file.path, file.sessionId, file.info));
    const sessions = summaries.filter((summary): summary is NativeSessionSummary => summary !== null);
    return { sessions, nextCursor: offset + 50 < files.length ? String(offset + 50) : null };
  }

  async getSessionInfo(sessionId: string): Promise<NativeSessionSummary | null> {
    if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(sessionId)) return null;
    const path = await findSessionTranscript(this.projectsDir, sessionId + '.jsonl');
    return path ? this.readCachedSummary(path, sessionId) : null;
  }

  async read(sessionId: string, maxBytes?: number): Promise<NativeHistory | null> {
    if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(sessionId)) return null;
    const cached = this.cache.get(sessionId);
    let path = cached?.path;
    let info;
    try {
      if (path) info = await stat(path);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error;
      this.forget(sessionId);
      path = undefined;
    }
    path ??= await findSessionTranscript(this.projectsDir, sessionId + '.jsonl') ?? undefined;
    if (!path) return null;
    info ??= await stat(path);
    if (maxBytes !== undefined && info.size > maxBytes) throw new Error('native_session_too_large');
    const stamp = [info.size, info.mtimeMs, info.ctimeMs].join(':');
    // shortcut: JSONL has no process liveness signal; use recent writes until Claude exposes one.
    const withRecentActivity = (history: NativeHistory): NativeHistory => ({
      ...history, running: history.running && Date.now() - info.mtimeMs < 30_000,
    });
    if (cached?.path === path && cached.stamp === stamp) {
      this.cache.delete(sessionId);
      this.cache.set(sessionId, cached);
      return withRecentActivity(cached.history);
    }
    const source = maxBytes === undefined ? await readFile(path, 'utf8') : await readBoundedTranscript(path, maxBytes, info.size);
    const history = parseClaudeHistory(sessionId, source);
    this.putHistoryCache(sessionId, { path, stamp, bytes: info.size, history });
    return withRecentActivity(history);
  }
}

async function readBoundedTranscript(path: string, limit: number, hintedSize?: number): Promise<string> {
  const handle = await open(path, 'r');
  try {
    const fileSize = hintedSize ?? (await handle.stat()).size;
    if (fileSize > limit) throw new Error('native_session_too_large');
    const initialCap = Math.min(Math.max(fileSize + 1, 1), limit + 1);
    let buffer = Buffer.allocUnsafe(initialCap);
    let length = 0;
    while (true) {
      if (length === buffer.length) {
        if (length > limit) throw new Error('native_session_too_large');
        const nextCap = Math.min(Math.max(buffer.length * 2, length + 4096), limit + 1);
        const grown = Buffer.allocUnsafe(nextCap);
        buffer.copy(grown, 0, 0, length);
        buffer = grown;
      }
      const { bytesRead } = await handle.read(buffer, length, buffer.length - length, length);
      if (!bytesRead) break;
      length += bytesRead;
      if (length > limit) throw new Error('native_session_too_large');
    }
    return buffer.subarray(0, length).toString('utf8');
  } finally {
    await handle.close();
  }
}

async function readClaudeSessionSummary(path: string, sessionId: string, providedInfo?: Stats): Promise<NativeSessionSummary | null> {
  try {
    const info = providedInfo ?? await stat(path);
    if (!info.isFile() || info.size > MAX_NATIVE_SESSION_BYTES) return null;
    const source = await readBoundedTranscript(path, MAX_NATIVE_SESSION_BYTES, info.size);
    let workspaceDir: string | undefined;
    let title: string | undefined;
    let customTitle: string | undefined;
    const boundary = source.lastIndexOf('\n') + 1;
    let lineStart = 0;
    while (lineStart < boundary) {
      const lineEnd = source.indexOf('\n', lineStart);
      if (lineEnd < 0 || lineEnd >= boundary) break;
      const line = source.slice(lineStart, lineEnd);
      lineStart = lineEnd + 1;
      if (!line.trim()) continue;
      // Once workspaceDir and first user title are found, only custom-title lines matter.
      if (workspaceDir && title && !line.includes('custom-title')) continue;
      let entry;
      try { entry = JSON.parse(line); } catch { continue; }
      if (!entry || typeof entry !== 'object' || entry.isSidechain === true
          || entry.sessionId && entry.sessionId !== sessionId) continue;
      if (typeof entry.cwd === 'string' && entry.cwd.trim()) workspaceDir ??= entry.cwd;
      if (entry.type === 'custom-title' && typeof entry.customTitle === 'string') customTitle = entry.customTitle;
      if (!title && entry.type === 'user' && entry.isMeta !== true) {
        const content = entry.message?.content;
        const text = typeof content === 'string' ? content : Array.isArray(content)
          ? content.filter((block: { type?: unknown; text?: unknown }) => block?.type === 'text' && typeof block.text === 'string')
            .map((block: { text: string }) => block.text).join(' ') : '';
        if (text.trim()) title = text;
      }
    }
    if (!workspaceDir) return null;
    return {
      sessionId, engine: 'claude', workspaceDir, updatedAt: info.mtimeMs,
      title: (customTitle?.trim() || title || 'Claude 会话').replace(/\s+/g, ' ').slice(0, 96),
    };
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT'
        || error instanceof Error && error.message === 'native_session_too_large') return null;
    throw error;
  }
}

export function parseClaudeHistory(sessionId: string, source: string): NativeHistory {
  const boundary = source.lastIndexOf('\n') + 1;
  const entries = source.slice(0, boundary).split('\n').filter(line => line.trim()).map(line => {
    const value: unknown = JSON.parse(line);
    if (!value || typeof value !== 'object' || Array.isArray(value)) {
      throw new Error('native_history_invalid');
    }
    return value as Record<string, unknown>;
  }).filter(entry => entry.sessionId === sessionId && entry.isSidechain !== true);
  const main = entries.filter(entry => entry.type === 'user' || entry.type === 'assistant');
  let chain = main;
  const last = main.at(-1);
  if (last && typeof last.uuid === 'string' && 'parentUuid' in last) {
    const byId = new Map(entries.filter(entry => typeof entry.uuid === 'string')
      .map(entry => [entry.uuid as string, entry]));
    const visited = new Set<string>();
    chain = [];
    let entry: Record<string, unknown> | undefined = last;
    while (entry && typeof entry.uuid === 'string') {
      if (visited.has(entry.uuid)) throw new Error('native_history_invalid');
      visited.add(entry.uuid);
      chain.push(entry);
      const parent: string | undefined = typeof entry.parentUuid === 'string' ? entry.parentUuid
        : entry.subtype === 'compact_boundary' && typeof entry.logicalParentUuid === 'string'
          ? entry.logicalParentUuid : undefined;
      entry = parent ? byId.get(parent) : undefined;
    }
    chain.reverse();
  }
  const messages: NativeMessage[] = [];
  const messageIndexById = new Map<string, number>();
  for (const entry of chain) {
    if ((entry.type !== 'user' && entry.type !== 'assistant')
        || typeof entry.uuid !== 'string' || !entry.uuid
        || entry.isMeta === true || entry.isCompactSummary === true) continue;
    const message = entry.message as Record<string, unknown> | undefined;
    if (!message || typeof message !== 'object') continue;
    const content = message.content;
    if (entry.type === 'user' && Array.isArray(content)
        && content.some(block => block?.type === 'tool_result')) continue;
    let text = typeof content === 'string' ? content : Array.isArray(content)
      ? content.filter(block => block?.type === 'text' && typeof block.text === 'string')
        .map(block => block.text).join('') : '';
    if (!text.trim() && entry.type === 'user' && Array.isArray(content)
        && content.some(block => block?.type === 'image')) text = '[图片]';
    if (!text.trim()) continue;
    if (entry.type === 'user' && /^<command-name>\/compact<\/command-name>(?:\s|$)/.test(text.trim())) continue;
    if (entry.type === 'user' && /^<local-command-(?:stdout|stderr)>/.test(text.trim())) continue;
    const next: NativeMessage = { id: entry.uuid, role: entry.type, text };
    const existing = messageIndexById.get(next.id);
    if (existing !== undefined) messages[existing] = next;
    else {
      messageIndexById.set(next.id, messages.length);
      messages.push(next);
    }
  }
  let lastWork: Record<string, unknown> | undefined;
  for (let i = entries.length - 1; i >= 0; i -= 1) {
    const entry = entries[i];
    if ((entry.type === 'user' || entry.type === 'assistant'
      || (entry.type === 'system' && entry.subtype === 'local_command'))
      && entry.isMeta !== true && entry.isCompactSummary !== true) {
      lastWork = entry;
      break;
    }
  }
  const lastMessage = lastWork?.message as Record<string, unknown> | undefined;
  const content = lastMessage?.content;
  const localCommandOutput = typeof content === 'string' && /^<local-command-(?:stdout|stderr)>/.test(content.trim());
  const running = boundary < source.length || lastWork?.type === 'user' && !localCommandOutput
    || lastMessage?.stop_reason === 'tool_use'
    || (Array.isArray(content) && content.some(block => block?.type === 'tool_use'));
  return { sessionId, messages, running };
}

export async function findSessionTranscript(root: string, fileName: string): Promise<string | null> {
  const cacheKey = `${root}\0${fileName}`;
  const cached = sessionPathCache.get(cacheKey);
  if (cached) {
    try {
      await access(cached);
      return cached;
    } catch {
      sessionPathCache.delete(cacheKey);
    }
  }
  let rootEntries;
  try {
    rootEntries = await readdir(root, { withFileTypes: true });
  } catch {
    return null;
  }
  const depth1Dirs: string[] = [];
  for (const entry of rootEntries) {
    if (entry.isFile() && entry.name === fileName) {
      const found = join(root, entry.name);
      setBoundedMap(sessionPathCache, cacheKey, found, MAX_PATH_CACHE_ENTRIES);
      return found;
    }
    if (entry.isDirectory()) depth1Dirs.push(join(root, entry.name));
  }
  // Standard Claude layout places main transcripts directly inside <projects>/<project>/<sessionId>.jsonl.
  for (let i = 0; i < depth1Dirs.length; i += IO_CONCURRENCY) {
    const batch = depth1Dirs.slice(i, i + IO_CONCURRENCY);
    const hits = await Promise.all(batch.map(async dir => {
      const candidate = join(dir, fileName);
      try {
        await access(candidate);
        return candidate;
      } catch {
        return null;
      }
    }));
    const found = hits.find((hit): hit is string => hit !== null);
    if (found) {
      setBoundedMap(sessionPathCache, cacheKey, found, MAX_PATH_CACHE_ENTRIES);
      return found;
    }
  }
  // Fallback BFS for non-standard nesting, skipping known subagent/tool-result subtrees.
  const pending = [...depth1Dirs];
  let cursor = 0;
  while (cursor < pending.length) {
    const directory = pending[cursor++];
    let entries;
    try {
      entries = await readdir(directory, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const entry of entries) {
      if (entry.isDirectory()) {
        if (entry.name === 'subagents' || entry.name === 'tool-results') continue;
        pending.push(join(directory, entry.name));
      } else if (entry.isFile() && entry.name === fileName) {
        const found = join(directory, entry.name);
        setBoundedMap(sessionPathCache, cacheKey, found, MAX_PATH_CACHE_ENTRIES);
        return found;
      }
    }
  }
  return null;
}

export async function syncClaudeSessionHistory(options: {
  sessionId: string;
  title: string;
  projectsDir?: string;
}): Promise<boolean> {
  if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(options.sessionId)) return false;
  const root = options.projectsDir ?? join(
    process.env.CLAUDE_CONFIG_DIR || join(homedir(), '.claude'), 'projects',
  );
  const path = await findSessionTranscript(root, `${options.sessionId}.jsonl`);
  if (!path) return false;
  const title = options.title.trim();
  const info = await stat(path).catch(() => undefined);
  if (!info || !info.isFile()) return false;
  const stamp = `${info.size}:${info.mtimeMs}:${info.ctimeMs}`;
  const cachedSync = syncedHistoryCache.get(path);
  if (cachedSync && cachedSync.stamp === stamp && cachedSync.title === title) {
    return false;
  }
  const original = await readFile(path);
  if (original.length > 0 && original[original.length - 1] !== 10) return false;
  const updates: { offset: number; before: Buffer; after: Buffer }[] = [];
  let latestTitle: string | undefined;
  let hasMessages = false;
  let lineStart = 0;
  while (lineStart < original.length) {
    const lineEnd = original.indexOf(10, lineStart);
    if (lineEnd < 0) return false;
    const line = original.subarray(lineStart, lineEnd);
    const maybeRelevant = !hasMessages
      || line.includes(SDK_MARKER)
      || line.includes(CUSTOM_TITLE_MARKER);
    if (maybeRelevant) {
      try {
        const entry = JSON.parse(line.toString('utf8')) as Record<string, unknown>;
        if (entry.sessionId === options.sessionId && entry.isSidechain !== true) {
          if (entry.type === 'user' || entry.type === 'assistant') hasMessages = true;
          if (entry.type === 'custom-title' && typeof entry.customTitle === 'string') {
            latestTitle = entry.customTitle;
          }
          if (typeof entry.entrypoint === 'string' && SDK_ENTRYPOINTS.has(entry.entrypoint)) {
            const span = topLevelStringSpan(line, 'entrypoint');
            if (span) {
              const before = line.subarray(span.start, span.end);
              const replacement = JSON.stringify(CLAUDE_APP_ENTRYPOINT).padEnd(before.length, ' ');
              updates.push({
                offset: lineStart + span.start,
                before,
                after: Buffer.from(replacement),
              });
            }
          }
        }
      } catch {}
    }
    lineStart = lineEnd + 1;
  }
  const needsTitle = hasMessages && title.length > 0 && latestTitle !== title;
  if (updates.length === 0 && !needsTitle) {
    setBoundedMap(syncedHistoryCache, path, { stamp, title }, MAX_SYNC_CACHE_ENTRIES);
    return false;
  }

  if (updates.length > 0) {
    const handle = await open(path, 'r+');
    try {
      for (const update of updates) {
        const current = Buffer.allocUnsafe(update.before.length);
        await handle.read(current, 0, current.length, update.offset);
        if (!current.equals(update.before)) return false;
      }
      // Keep a copy before changing metadata; never truncate a live transcript.
      try {
        await writeFile(`${path}.cc-remote-history.bak`, original, { flag: 'wx', mode: 0o600 });
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code !== 'EEXIST') throw error;
      }
      for (const update of updates) {
        await handle.write(update.after, 0, update.after.length, update.offset);
      }
    } finally {
      await handle.close();
    }
  }
  if (needsTitle) {
    await appendFile(path, JSON.stringify({
      type: 'custom-title',
      customTitle: title,
      sessionId: options.sessionId,
    }) + '\n');
  }
  const updatedInfo = await stat(path).catch(() => undefined);
  if (updatedInfo) {
    setBoundedMap(
      syncedHistoryCache,
      path,
      { stamp: `${updatedInfo.size}:${updatedInfo.mtimeMs}:${updatedInfo.ctimeMs}`, title },
      MAX_SYNC_CACHE_ENTRIES,
    );
  }
  return true;
}

function topLevelStringSpan(line: Buffer, key: string): { start: number; end: number } | undefined {
  let depth = 0;
  for (let index = 0; index < line.length; index += 1) {
    const character = line[index];
    if (character === 123 || character === 91) depth += 1;
    else if (character === 125 || character === 93) depth -= 1;
    else if (character === 34) {
      const start = index;
      index += 1;
      while (index < line.length && line[index] !== 34) {
        index += line[index] === 92 ? 2 : 1;
      }
      if (depth !== 1 || line.subarray(start + 1, index).toString('utf8') !== key) continue;
      let valueStart = index + 1;
      while (line[valueStart] === 32 || line[valueStart] === 9) valueStart += 1;
      if (line[valueStart] !== 58) continue;
      valueStart += 1;
      while (line[valueStart] === 32 || line[valueStart] === 9) valueStart += 1;
      if (line[valueStart] !== 34) continue;
      let valueEnd = valueStart + 1;
      while (valueEnd < line.length && line[valueEnd] !== 34) {
        valueEnd += line[valueEnd] === 92 ? 2 : 1;
      }
      return { start: valueStart, end: valueEnd + 1 };
    }
  }
  return undefined;
}
