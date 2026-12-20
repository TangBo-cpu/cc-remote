import { randomUUID } from 'node:crypto';
import { mkdir, readFile, realpath, rename, rm, stat, writeFile } from 'node:fs/promises';
import { basename, dirname, join, resolve } from 'node:path';
import {
  createLazyTranscriptState,
  createTranscriptState,
  type TranscriptSummary,
  type TranscriptState,
} from './transcriptState.js';
import { isAgentEngine, type AgentEngine } from './engineBridge.js';
import { canonicalDirectory } from './directoryService.js';
import type { NativeHistory, NativeSessionSummary } from './nativeHistory.js';

const SCHEMA_VERSION = 1;
const SUMMARY_CACHE_VERSION = 1;
const BLOOM_WORDS = 128; // 4096 bits per session (~512 bytes)
const BLOOM_MASK = BLOOM_WORDS * 32 - 1;

type StoredProject = {
  id: string;
  name: string;
  path: string;
  createdAt: number;
  updatedAt: number;
};

type StoredSession = {
  id: string;
  projectId: string;
  title: string;
  engine: AgentEngine;
  createdAt: number;
  updatedAt: number;
  archivedAt?: number;
  pinned?: boolean;
};

type StoredCatalog = {
  version: typeof SCHEMA_VERSION;
  activeProjectId?: string;
  activeSessionId?: string;
  projects: StoredProject[];
  sessions: StoredSession[];
};

type CachedSummaryEntry = {
  size: number;
  mtimeMs: number;
  summary: TranscriptSummary;
};

type SummaryCacheFile = {
  version: typeof SUMMARY_CACHE_VERSION;
  entries: Record<string, CachedSummaryEntry>;
};

type SessionSearchIndex = {
  revision: number;
  title: string;
  bloom: Uint32Array;
  hasSpecialCaseFold: boolean;
  hasNonAscii: boolean;
};

export type ProjectSummary = StoredProject & {
  sessionCount: number;
  running: boolean;
};

export type SessionSummary = StoredSession & {
  running: boolean;
  messageCount: number;
  model?: string;
  remainingTokens?: number;
  archived: boolean;
  preview?: string;
  needsAttention: boolean;
};

export type ProjectSessionCatalog = {
  version: typeof SCHEMA_VERSION;
  activeProjectId: string;
  activeSessionId: string;
  projects: ProjectSummary[];
  sessions: SessionSummary[];
};

export type SessionSearchResult = {
  sessionId: string;
  projectId: string;
  title: string;
  engine: AgentEngine;
  updatedAt: number;
  archived: boolean;
  role: 'title' | 'user' | 'assistant';
  messageIndex: number;
  snippet: string;
  matchStart: number;
  matchEnd: number;
  matchCount: number;
};

export type SessionContext = {
  project: StoredProject;
  session: StoredSession;
  transcript: TranscriptState;
};

export type ProjectSessionState = {
  catalog(): ProjectSessionCatalog;
  catalogView(): ProjectSessionCatalog;
  active(): SessionContext;
  getSession(sessionId: string): SessionContext | undefined;
  searchSessions(query: string, limit?: number, filters?: { projectId?: string; engine?: AgentEngine; archived?: boolean }): SessionSearchResult[];
  registerProject(path: string, name?: string): Promise<ProjectSessionCatalog>;
  createSession(projectId: string, title?: string, engine?: AgentEngine): Promise<SessionContext>;
  createSessionAtDirectory(path: unknown, engine: AgentEngine): Promise<SessionContext>;
  importNativeSession(session: NativeSessionSummary, history: NativeHistory): Promise<SessionContext>;
  selectSession(sessionId: string): Promise<SessionContext>;
  setSessionTitleFromPrompt(sessionId: string, prompt: string): Promise<void>;
  setSessionTitle(sessionId: string, title: string): Promise<SessionContext>;
  archiveSession(sessionId: string): Promise<SessionContext>;
  restoreSession(sessionId: string): Promise<void>;
  setSessionPinned(sessionId: string, pinned: boolean): Promise<void>;
  deleteSession(sessionId: string): Promise<{ catalog: ProjectSessionCatalog; deletedSessionId: string }>;
  flush(): Promise<void>;
};

export function titleFromPrompt(prompt: string, maxLength = 48): string {
  const firstLine = prompt
    .split(/\r?\n/)
    .map(line => line.replace(/\s+/g, ' ').trim())
    .find(line => line.length > 0) || '';
  return firstLine.slice(0, maxLength) || '新会话';
}

function isDefaultTitle(title: string): boolean {
  return title === '新会话' || title === '当前会话' || title.trim().length === 0;
}

export async function createProjectSessionState(options: {
  dataDir?: string;
  initialWorkspace: string;
  needsAttention?: (sessionId: string) => boolean;
}): Promise<ProjectSessionState> {
  const dataDir = options.dataDir ?? join(process.cwd(), '.data');
  const catalogPath = join(dataDir, 'projects.json');
  const summaryCachePath = join(dataDir, 'session-summaries.json');
  const sessionsDir = join(dataDir, 'sessions');
  // Keep unsupported sessions on disk without ever loading them into a Codex context.
  const legacySessions: unknown[] = [];
  let catalog = await loadCatalog(catalogPath, legacySessions);
  const projectsById = new Map<string, StoredProject>();
  const sessionsById = new Map<string, StoredSession>();
  let catalogVersion = 1;
  const rebuildIndexes = () => {
    projectsById.clear();
    for (const project of catalog.projects) projectsById.set(project.id, project);
    sessionsById.clear();
    for (const session of catalog.sessions) sessionsById.set(session.id, session);
    catalogVersion += 1;
  };
  const setCatalog = (next: StoredCatalog) => {
    catalog = next;
    rebuildIndexes();
  };
  rebuildIndexes();
  let mutationQueue = Promise.resolve();
  let saveQueue = Promise.resolve();
  let dirEnsured = false;
  let tmpCounter = 0;
  const transcripts = new Map<string, TranscriptState>();
  const searchIndexes = new Map<string, SessionSearchIndex>();
  let summaryCacheEntries = await loadSummaryCache(summaryCachePath);
  let summaryCacheDirty = false;
  let transcriptChangeVersion = 1;
  const onTranscriptMutate = () => {
    transcriptChangeVersion += 1;
  };
  let cachedCatalog: {
    version: number;
    transcriptVersion: number;
    attentionKey: string;
    value: ProjectSessionCatalog;
  } | undefined;

  function mutate<Args extends unknown[], Result>(apply: (...args: Args) => Promise<Result>) {
    return (...args: Args): Promise<Result> => {
      const result = mutationQueue.then(() => apply(...args));
      mutationQueue = result.then(() => undefined, () => undefined);
      return result;
    };
  }

  async function saveCatalog(value: StoredCatalog = catalog): Promise<void> {
    const serialized = JSON.stringify({ ...value, sessions: [...value.sessions, ...legacySessions] }) + '\n';
    const write = saveQueue.catch(() => undefined).then(async () => {
      const tmp = `${catalogPath}.${process.pid}.${tmpCounter += 1}.tmp`;
      let renamed = false;
      try {
        if (!dirEnsured) {
          await mkdir(dirname(catalogPath), { recursive: true });
          dirEnsured = true;
        }
        await writeFile(tmp, serialized, 'utf8');
        await rename(tmp, catalogPath);
        renamed = true;
      } catch (error) {
        dirEnsured = false;
        throw error;
      } finally {
        if (!renamed) await rm(tmp, { force: true }).catch(() => undefined);
      }
    });
    saveQueue = write;
    await write;
  }

  async function saveSummaryCache(): Promise<void> {
    const entries: Record<string, CachedSummaryEntry> = {};
    const STAT_CONCURRENCY = 16;
    const items = catalog.sessions;
    for (let i = 0; i < items.length; i += STAT_CONCURRENCY) {
      await Promise.all(items.slice(i, i + STAT_CONCURRENCY).map(async session => {
        const transcript = transcripts.get(session.id);
        if (!transcript) return;
        if (!transcript.isLoaded()) {
          const existing = summaryCacheEntries[session.id];
          if (existing) entries[session.id] = existing;
          return;
        }
        const summary = transcript.summary();
        if (summary.running) return;
        const filePath = join(sessionsDir, `${session.id}.json`);
        const info = await stat(filePath).catch(() => undefined);
        if (!info || !info.isFile()) return;
        entries[session.id] = {
          size: info.size,
          mtimeMs: Math.trunc(info.mtimeMs),
          summary,
        };
      }));
    }
    summaryCacheEntries = entries;
    summaryCacheDirty = false;
    const payload: SummaryCacheFile = { version: SUMMARY_CACHE_VERSION, entries };
    const tmp = `${summaryCachePath}.${process.pid}.${tmpCounter += 1}.tmp`;
    let renamed = false;
    try {
      await mkdir(dirname(summaryCachePath), { recursive: true });
      await writeFile(tmp, JSON.stringify(payload) + '\n', 'utf8');
      await rename(tmp, summaryCachePath);
      renamed = true;
    } catch {
      // Sidecar summary cache is purely an optimization; ignore write errors.
    } finally {
      if (!renamed) await rm(tmp, { force: true }).catch(() => undefined);
    }
  }

  async function loadTranscript(sessionId: string, eager = false): Promise<TranscriptState> {
    const existing = transcripts.get(sessionId);
    if (existing) {
      if (eager && !existing.isLoaded()) await existing.preload();
      return existing;
    }
    const filePath = join(sessionsDir, `${sessionId}.json`);
    if (!eager) {
      const cached = summaryCacheEntries[sessionId];
      if (cached && !cached.summary.running) {
        const info = await stat(filePath).catch(() => undefined);
        if (info && info.isFile()
          && info.size === cached.size
          && Math.trunc(info.mtimeMs) === cached.mtimeMs) {
          const lazy = createLazyTranscriptState(filePath, cached.summary, onTranscriptMutate);
          transcripts.set(sessionId, lazy);
          return lazy;
        }
      }
    }
    const state = await createTranscriptState(filePath, onTranscriptMutate);
    transcripts.set(sessionId, state);
    summaryCacheDirty = true;
    return state;
  }

  async function createSessionRecord(
    projectId: string,
    title = '新会话',
    engine: AgentEngine = 'codex',
    next = cloneCatalog(catalog),
  ): Promise<SessionContext> {
    if (!isAgentEngine(engine)) throw new Error('invalid_engine');
    const project = next.projects.find(item => item.id === projectId);
    if (!project) throw new Error('project_not_found');
    const now = Date.now();
    const session: StoredSession = {
      id: randomUUID(),
      projectId,
      title,
      engine,
      createdAt: now,
      updatedAt: now,
    };
    next.sessions.push(session);
    next.activeProjectId = projectId;
    next.activeSessionId = session.id;
    project.updatedAt = now;
    const transcript = await createTranscriptState(join(sessionsDir, `${session.id}.json`), onTranscriptMutate);
    try {
      await saveCatalog(next);
    } catch (error) {
      saveQueue = saveQueue.catch(() => undefined);
      throw error;
    }
    transcripts.set(session.id, transcript);
    setCatalog(next);
    return { project, session, transcript };
  }

  if (catalog.projects.length === 0) {
    const project = newProject(options.initialWorkspace);
    catalog.projects.push(project);
    const now = Date.now();
    const session: StoredSession = {
      id: randomUUID(),
      projectId: project.id,
      title: '当前会话',
      engine: 'codex',
      createdAt: now,
      updatedAt: now,
    };
    catalog.sessions.push(session);
    catalog.activeProjectId = project.id;
    catalog.activeSessionId = session.id;
    rebuildIndexes();
    await mkdir(sessionsDir, { recursive: true });
    await saveCatalog();
  }

  if (!catalog.activeProjectId || !projectsById.has(catalog.activeProjectId)) {
    catalog.activeProjectId = catalog.projects[0].id;
  }
  if (!catalog.activeSessionId || !sessionsById.has(catalog.activeSessionId)) {
    const first = catalog.sessions.find(item => item.projectId === catalog.activeProjectId);
    if (first) catalog.activeSessionId = first.id;
    else catalog.activeSessionId = (await createSessionRecord(catalog.activeProjectId)).session.id;
  }

  const STARTUP_CONCURRENCY = 16;
  const activeId = catalog.activeSessionId;
  for (let i = 0; i < catalog.sessions.length; i += STARTUP_CONCURRENCY) {
    await Promise.all(
      catalog.sessions.slice(i, i + STARTUP_CONCURRENCY).map(session =>
        loadTranscript(session.id, session.id === activeId)),
    );
  }

  function getSessionContext(sessionId: string): SessionContext | undefined {
    const session = sessionsById.get(sessionId);
    if (!session) return undefined;
    const project = projectsById.get(session.projectId);
    const transcript = transcripts.get(session.id);
    if (!project || !transcript) return undefined;
    return { project, session, transcript };
  }

  function current(): SessionContext {
    const context = getSessionContext(catalog.activeSessionId || '');
    if (!context) throw new Error('active_session_not_found');
    return context;
  }

  function computeAttentionKey(): string {
    if (!options.needsAttention) return '';
    let key = '';
    for (const session of catalog.sessions) {
      if (options.needsAttention(session.id)) key += `${session.id};`;
    }
    return key;
  }

  function snapshotCatalogView(): ProjectSessionCatalog {
    const attentionKey = computeAttentionKey();
    if (cachedCatalog
      && cachedCatalog.version === catalogVersion
      && cachedCatalog.transcriptVersion === transcriptChangeVersion
      && cachedCatalog.attentionKey === attentionKey) {
      return cachedCatalog.value;
    }
    const projectStats = new Map<string, { sessionCount: number; running: boolean }>();
    const sessions = catalog.sessions
      .map(session => {
        const summary = sessionSummary(session, transcripts.get(session.id)?.summary(), options.needsAttention?.(session.id));
        if (!summary.archived) {
          const stat = projectStats.get(summary.projectId);
          if (stat) {
            stat.sessionCount += 1;
            if (summary.running) stat.running = true;
          } else {
            projectStats.set(summary.projectId, { sessionCount: 1, running: summary.running });
          }
        }
        return summary;
      })
      .sort((a, b) => {
        if (a.archived !== b.archived) return a.archived ? 1 : -1;
        return b.updatedAt - a.updatedAt;
      });
    const projects = catalog.projects
      .map(project => {
        const stat = projectStats.get(project.id);
        return {
          ...project,
          sessionCount: stat?.sessionCount ?? 0,
          running: stat?.running ?? false,
        };
      })
      .sort((a, b) => b.updatedAt - a.updatedAt);
    const value: ProjectSessionCatalog = {
      version: SCHEMA_VERSION,
      activeProjectId: catalog.activeProjectId!,
      activeSessionId: catalog.activeSessionId!,
      projects,
      sessions,
    };
    cachedCatalog = {
      version: catalogVersion,
      transcriptVersion: transcriptChangeVersion,
      attentionKey,
      value,
    };
    return value;
  }

  function snapshotCatalog(): ProjectSessionCatalog {
    const view = snapshotCatalogView();
    return {
      version: view.version,
      activeProjectId: view.activeProjectId,
      activeSessionId: view.activeSessionId,
      projects: view.projects.map(project => ({ ...project })),
      sessions: view.sessions.map(session => ({ ...session })),
    };
  }

  function getSearchIndex(session: StoredSession, transcript: TranscriptState): SessionSearchIndex {
    const revision = transcript.revision();
    const cached = searchIndexes.get(session.id);
    if (cached && cached.revision === revision && cached.title === session.title) {
      return cached;
    }
    const bloom = new Uint32Array(BLOOM_WORDS);
    let hasSpecialCaseFold = false;
    let hasNonAscii = false;
    const scanText = (text: string) => {
      const len = text.length;
      if (len === 0) return;
      let prev = text.charCodeAt(0);
      if (prev > 127) {
        hasNonAscii = true;
        if (prev === 0x0130 || prev === 0x0131 || prev === 0x017f || prev === 0x212a) hasSpecialCaseFold = true;
      } else if (prev >= 65 && prev <= 90) {
        prev |= 32;
      }
      for (let i = 1; i < len; i += 1) {
        let cur = text.charCodeAt(i);
        if (cur > 127) {
          hasNonAscii = true;
          if (cur === 0x0130 || cur === 0x0131 || cur === 0x017f || cur === 0x212a) hasSpecialCaseFold = true;
        } else if (cur >= 65 && cur <= 90) {
          cur |= 32;
        }
        const hash = ((prev * 31 + cur) ^ (prev >>> 3)) & BLOOM_MASK;
        bloom[hash >>> 5] |= 1 << (hash & 31);
        prev = cur;
      }
    };
    const messages = transcript.messagesView();
    for (let i = 0; i < messages.length; i += 1) {
      const message = messages[i];
      if (message.role === 'user' || message.role === 'assistant') {
        scanText(message.text);
      }
    }
    const built: SessionSearchIndex = {
      revision,
      title: session.title,
      bloom,
      hasSpecialCaseFold,
      hasNonAscii,
    };
    searchIndexes.set(session.id, built);
    return built;
  }

  return {
    catalog: snapshotCatalog,
    catalogView: snapshotCatalogView,
    active: current,
    getSession: getSessionContext,

    searchSessions(query: string, limit = 50, filters: { projectId?: string; engine?: AgentEngine; archived?: boolean } = {}): SessionSearchResult[] {
      const needle = query.trim();
      if (!needle) return [];
      const maxResults = Math.max(1, Math.min(Math.trunc(limit), 50));
      const normalizedNeedle = needle.replace(/\s+/g, ' ').trim();
      const tokens = normalizedNeedle.split(' ');
      const singleToken = tokens.length === 1;
      const needleCaselessNonAscii = isCaselessOrAscii(normalizedNeedle);
      const bloomTokens = tokens.filter(token => token.length >= 2 && isCaselessOrAscii(token));
      const isCaselessExact = singleToken && normalizedNeedle.toLowerCase() === normalizedNeedle.toUpperCase();
      let unicodeMatcher: { rawPattern: RegExp; normalizedPattern: RegExp } | undefined;
      let asciiMatcher: { rawPattern: RegExp; normalizedPattern: RegExp } | undefined;
      const getUnicodeMatcher = () => unicodeMatcher ??= compileSearchMatcher(normalizedNeedle, tokens, true);
      const getAsciiMatcher = () => asciiMatcher ??= compileSearchMatcher(normalizedNeedle, tokens, false);

      const results: SessionSearchResult[] = [];
      for (const session of catalog.sessions) {
        if ((filters.projectId && session.projectId !== filters.projectId)
          || (filters.engine && session.engine !== filters.engine)
          || (filters.archived !== undefined && Boolean(session.archivedAt) !== filters.archived)) {
          continue;
        }
        const transcript = transcripts.get(session.id);
        if (!transcript) continue;
        const searchIndex = getSearchIndex(session, transcript);
        let mayMatchMessages = true;
        if (!searchIndex.hasSpecialCaseFold && bloomTokens.length > 0) {
          for (let t = 0; t < bloomTokens.length; t += 1) {
            if (!bloomMayContain(searchIndex.bloom, bloomTokens[t])) {
              mayMatchMessages = false;
              break;
            }
          }
        }

        const titleHasSpecialFold = /[\u0130\u0131\u017f\u212a]/.test(session.title);
        const useSimpleAsciiRegex = !searchIndex.hasSpecialCaseFold && !titleHasSpecialFold && needleCaselessNonAscii;
        let matchCount = 0;
        let bestText: string | undefined;
        let bestRole: SessionSearchResult['role'] = 'title';
        let bestMessageIndex = -1;

        if (isCaselessExact && !searchIndex.hasSpecialCaseFold && !titleHasSpecialFold) {
          if (mayMatchMessages) {
            const messages = transcript.messagesView();
            for (let index = messages.length - 1; index >= 0; index -= 1) {
              const message = messages[index];
              if (message.role !== 'user' && message.role !== 'assistant') continue;
              if (!message.text.includes(normalizedNeedle)) continue;
              matchCount += 1;
              if (bestText === undefined) {
                bestText = message.text;
                bestRole = message.role;
                bestMessageIndex = index;
              }
            }
          }
          if (session.title.includes(normalizedNeedle)) matchCount += 1;
        } else {
          const matcher = useSimpleAsciiRegex ? getAsciiMatcher() : getUnicodeMatcher();
          const rawPattern = matcher.rawPattern;
          if (mayMatchMessages) {
            const messages = transcript.messagesView();
            for (let index = messages.length - 1; index >= 0; index -= 1) {
              const message = messages[index];
              if (message.role !== 'user' && message.role !== 'assistant') continue;
              if (!rawPattern.test(message.text)) continue;
              matchCount += 1;
              if (bestText === undefined) {
                bestText = message.text;
                bestRole = message.role;
                bestMessageIndex = index;
              }
            }
          }
          if (rawPattern.test(session.title)) matchCount += 1;
        }

        if (matchCount === 0) continue;
        const targetText = bestText !== undefined ? bestText : session.title;
        const chosen = isCaselessExact && !searchIndex.hasSpecialCaseFold
          ? createExactSearchSnippet(targetText, normalizedNeedle)
          : createSearchSnippet(targetText, (useSimpleAsciiRegex ? getAsciiMatcher() : getUnicodeMatcher()).normalizedPattern);
        if (!chosen) continue;
        results.push({
          sessionId: session.id,
          projectId: session.projectId,
          title: session.title,
          engine: session.engine,
          updatedAt: Math.max(session.updatedAt, transcript.meta().updatedAt),
          archived: typeof session.archivedAt === 'number',
          role: bestText !== undefined ? bestRole : 'title',
          messageIndex: bestText !== undefined ? bestMessageIndex : -1,
          ...chosen,
          matchCount,
        });
      }
      return results
        .sort((a, b) => b.updatedAt - a.updatedAt)
        .slice(0, maxResults);
    },

    registerProject: mutate(async (path: string, name?: string): Promise<ProjectSessionCatalog> => {
      const canonicalPath = resolve(path);
      if (!(await stat(canonicalPath)).isDirectory()) throw new Error('workspace_not_directory');
      const next = cloneCatalog(catalog);
      let project = next.projects.find(item => samePath(item.path, canonicalPath));
      if (!project) {
        project = newProject(canonicalPath, name);
        next.projects.push(project);
      }
      project.name = cleanName(name) || project.name;
      project.updatedAt = Date.now();
      next.activeProjectId = project.id;
      const latest = next.sessions
        .filter(item => item.projectId === project!.id && !item.archivedAt)
        .sort((a, b) => b.updatedAt - a.updatedAt)[0];
      if (latest) {
        next.activeSessionId = latest.id;
        await transcripts.get(latest.id)?.preload();
        await saveCatalog(next);
        setCatalog(next);
      } else {
        await createSessionRecord(project.id, undefined, undefined, next);
      }
      return snapshotCatalog();
    }),

    createSession: mutate(createSessionRecord),

    createSessionAtDirectory: mutate(async (path: unknown, engine: AgentEngine): Promise<SessionContext> => {
      if (!isAgentEngine(engine)) throw new Error('invalid_engine');
      const canonicalPath = await canonicalDirectory(path);
      let existing = catalog.projects.find(item => samePath(item.path, canonicalPath));
      if (!existing) {
        for (const project of catalog.projects) {
          const actual = await realpath(project.path).catch(() => undefined);
          if (actual && samePath(actual, canonicalPath)) { existing = project; break; }
        }
      }
      const next = cloneCatalog(catalog);
      const project = existing
        ? next.projects.find(item => item.id === existing.id)!
        : newProject(canonicalPath);
      if (!existing) next.projects.push(project);
      const now = Date.now();
      const session: StoredSession = {
        id: randomUUID(), projectId: project.id, title: '新会话', engine,
        createdAt: now, updatedAt: now,
      };
      next.sessions.push(session);
      next.activeProjectId = project.id;
      next.activeSessionId = session.id;
      project.updatedAt = now;
      const transcriptPath = join(sessionsDir, `${session.id}.json`);
      try {
        const transcript = await createTranscriptState(transcriptPath, onTranscriptMutate);
        await transcript.flush();
        await saveCatalog(next);
        transcripts.set(session.id, transcript);
        setCatalog(next);
        return { project, session, transcript };
      } catch (error) {
        saveQueue = saveQueue.catch(() => undefined);
        await rm(transcriptPath, { force: true }).catch(() => undefined);
        throw error;
      }
    }),

    importNativeSession: mutate(async (native: NativeSessionSummary, history: NativeHistory): Promise<SessionContext> => {
      if (!isAgentEngine(native.engine) || !native.sessionId || native.sessionId !== history.sessionId) {
        throw new Error('native_history_invalid');
      }
      if (current().transcript.summary().running) throw new Error('session_busy');
      const existing = catalog.sessions.find(session => session.engine === native.engine
        && transcripts.get(session.id)?.summary().engineSessionId === native.sessionId);
      if (existing) {
        const context = getSessionContext(existing.id)!;
        await context.transcript.preload();
        if (context.transcript.summary().running) throw new Error('session_busy');
        await context.transcript.importNativeHistory(history);
        const next = cloneCatalog(catalog);
        delete next.sessions.find(session => session.id === existing.id)!.archivedAt;
        next.activeProjectId = existing.projectId;
        next.activeSessionId = existing.id;
        await saveCatalog(next);
        setCatalog(next);
        return getSessionContext(existing.id)!;
      }
      const path = await canonicalDirectory(native.workspaceDir);
      const next = cloneCatalog(catalog);
      let project = next.projects.find(project => samePath(project.path, path));
      if (!project) {
        for (const candidate of next.projects) {
          const actual = await realpath(candidate.path).catch(() => undefined);
          if (actual && samePath(actual, path)) { project = candidate; break; }
        }
      }
      project ??= newProject(path);
      if (!next.projects.includes(project)) next.projects.push(project);
      const now = Date.now();
      const session: StoredSession = {
        id: randomUUID(), projectId: project.id, engine: native.engine,
        title: cleanName(native.title) || '电脑会话', createdAt: now, updatedAt: now,
      };
      next.sessions.push(session);
      next.activeProjectId = project.id;
      next.activeSessionId = session.id;
      project.updatedAt = now;
      const transcriptPath = join(sessionsDir, `${session.id}.json`);
      try {
        const transcript = await createTranscriptState(transcriptPath, onTranscriptMutate);
        transcript.setEngineSessionId(native.sessionId);
        await transcript.importNativeHistory(history);
        await transcript.flush();
        await saveCatalog(next);
        transcripts.set(session.id, transcript);
        setCatalog(next);
        return { project, session, transcript };
      } catch (error) {
        saveQueue = saveQueue.catch(() => undefined);
        await rm(transcriptPath, { force: true }).catch(() => undefined);
        throw error;
      }
    }),

    selectSession: mutate(async (sessionId: string): Promise<SessionContext> => {
      const context = getSessionContext(sessionId);
      if (!context) throw new Error('session_not_found');
      if (context.session.archivedAt) throw new Error('session_archived');
      await context.transcript.preload();
      const next = cloneCatalog(catalog);
      next.activeProjectId = context.project.id;
      next.activeSessionId = sessionId;
      next.projects.find(item => item.id === context.project.id)!.updatedAt = Date.now();
      await saveCatalog(next);
      setCatalog(next);
      return getSessionContext(sessionId)!;
    }),

    setSessionTitleFromPrompt: mutate(async (sessionId: string, prompt: string): Promise<void> => {
      const context = getSessionContext(sessionId);
      if (!context) return;
      const now = Date.now();
      const next = cloneCatalog(catalog);
      const session = next.sessions.find(item => item.id === sessionId)!;
      if (isDefaultTitle(session.title)) {
        session.title = titleFromPrompt(prompt);
      }
      session.updatedAt = now;
      next.projects.find(item => item.id === context.project.id)!.updatedAt = now;
      await saveCatalog(next);
      setCatalog(next);
    }),

    setSessionTitle: mutate(async (sessionId: string, title: string): Promise<SessionContext> => {
      const context = getSessionContext(sessionId);
      if (!context) throw new Error('session_not_found');
      const cleaned = cleanName(title).slice(0, 48);
      if (!cleaned) throw new Error('title_required');
      const now = Date.now();
      const next = cloneCatalog(catalog);
      const session = next.sessions.find(item => item.id === sessionId)!;
      session.title = cleaned;
      session.updatedAt = now;
      next.projects.find(item => item.id === context.project.id)!.updatedAt = now;
      await saveCatalog(next);
      setCatalog(next);
      return getSessionContext(sessionId)!;
    }),

    archiveSession: mutate(async (sessionId: string): Promise<SessionContext> => {
      const context = getSessionContext(sessionId);
      if (!context) throw new Error('session_not_found');
      if (context.transcript.summary().running) throw new Error('session_busy');
      if (context.session.archivedAt) return current();
      const projectSessions = catalog.sessions.filter(item =>
        item.projectId === context.project.id && !item.archivedAt);
      if (projectSessions.length <= 1) throw new Error('last_session');
      const now = Date.now();
      const nextCatalog = cloneCatalog(catalog);
      const archived = nextCatalog.sessions.find(item => item.id === sessionId)!;
      archived.archivedAt = now;
      archived.updatedAt = now;
      nextCatalog.projects.find(item => item.id === context.project.id)!.updatedAt = now;
      if (catalog.activeSessionId === sessionId) {
        const next = catalog.sessions
          .filter(item => item.projectId === context.project.id && !item.archivedAt && item.id !== sessionId)
          .sort((a, b) => b.updatedAt - a.updatedAt)[0];
        if (!next) throw new Error('last_session');
        nextCatalog.activeSessionId = next.id;
        await transcripts.get(next.id)?.preload();
      }
      await saveCatalog(nextCatalog);
      setCatalog(nextCatalog);
      return getSessionContext(catalog.activeSessionId!)!;
    }),

    restoreSession: mutate(async (sessionId: string): Promise<void> => {
      if (!getSessionContext(sessionId)) throw new Error('session_not_found');
      const next = cloneCatalog(catalog);
      delete next.sessions.find(item => item.id === sessionId)!.archivedAt;
      await saveCatalog(next);
      setCatalog(next);
    }),

    setSessionPinned: mutate(async (sessionId: string, pinned: boolean): Promise<void> => {
      if (!getSessionContext(sessionId)) throw new Error('session_not_found');
      const next = cloneCatalog(catalog);
      next.sessions.find(item => item.id === sessionId)!.pinned = pinned;
      await saveCatalog(next);
      setCatalog(next);
    }),

    deleteSession: mutate(async (sessionId: string): Promise<{ catalog: ProjectSessionCatalog; deletedSessionId: string }> => {
      const context = getSessionContext(sessionId);
      if (!context) throw new Error('session_not_found');
      if (context.transcript.summary().running) throw new Error('session_busy');
      const projectId = context.project.id;
      const now = Date.now();
      const next: StoredCatalog = {
        ...catalog,
        projects: catalog.projects.map(item => item.id === projectId ? { ...item, updatedAt: now } : item),
        sessions: catalog.sessions.filter(item => item.id !== sessionId),
      };
      const remainingInProject = next.sessions.filter(item => item.projectId === projectId && !item.archivedAt);
      let replacement: StoredSession | undefined;
      let replacementTranscript: TranscriptState | undefined;
      if (remainingInProject.length === 0) {
        replacement = {
          id: randomUUID(), projectId, title: '新会话', engine: context.session.engine,
          createdAt: now, updatedAt: now,
        };
        replacementTranscript = await createTranscriptState(join(sessionsDir, `${replacement.id}.json`), onTranscriptMutate);
        next.sessions.push(replacement);
        remainingInProject.push(replacement);
      }
      if (next.activeSessionId === sessionId) {
        next.activeProjectId = projectId;
        next.activeSessionId = remainingInProject.sort((a, b) => b.updatedAt - a.updatedAt)[0].id;
        await transcripts.get(next.activeSessionId)?.preload();
      }
      await context.transcript.flush();
      try {
        await saveCatalog(next);
      } catch (error) {
        saveQueue = saveQueue.catch(() => undefined);
        throw error;
      }
      if (replacement && replacementTranscript) transcripts.set(replacement.id, replacementTranscript);
      setCatalog(next);
      transcripts.delete(sessionId);
      searchIndexes.delete(sessionId);
      delete summaryCacheEntries[sessionId];
      await rm(join(sessionsDir, `${sessionId}.json`), { force: true }).catch(() => undefined);
      return { catalog: snapshotCatalog(), deletedSessionId: sessionId };
    }),

    async flush(): Promise<void> {
      await mutationQueue;
      await Promise.all([...transcripts.values()].map(item => item.flush()));
      await saveQueue;
      if (summaryCacheDirty || transcripts.size > 0) {
        await saveSummaryCache();
      }
    },
  };
}

function cloneCatalog(value: StoredCatalog): StoredCatalog {
  return {
    version: value.version,
    activeProjectId: value.activeProjectId,
    activeSessionId: value.activeSessionId,
    projects: value.projects.map(project => ({ ...project })),
    sessions: value.sessions.map(session => ({ ...session })),
  };
}

function newProject(path: string, name?: string): StoredProject {
  const canonicalPath = resolve(path);
  const now = Date.now();
  return {
    id: randomUUID(),
    name: cleanName(name) || basename(canonicalPath) || canonicalPath,
    path: canonicalPath,
    createdAt: now,
    updatedAt: now,
  };
}

function sessionSummary(session: StoredSession, summary?: TranscriptSummary, needsAttention = false): SessionSummary {
  return {
    ...session,
    updatedAt: Math.max(session.updatedAt, summary?.updatedAt ?? 0),
    running: summary?.running === true,
    messageCount: summary?.messageCount ?? 0,
    model: summary?.model,
    remainingTokens: summary?.remainingTokens,
    archived: typeof session.archivedAt === 'number',
    pinned: session.pinned === true,
    preview: summary?.preview,
    needsAttention: summary?.running === true && needsAttention,
  };
}

function isCaselessOrAscii(value: string): boolean {
  for (let i = 0; i < value.length; i += 1) {
    const code = value.charCodeAt(i);
    if (code > 127) {
      const ch = value[i];
      if (ch.toLowerCase() !== ch.toUpperCase()) return false;
    }
  }
  return true;
}

function bloomMayContain(bits: Uint32Array, token: string): boolean {
  const len = token.length;
  if (len < 2) return true;
  let prev = token.charCodeAt(0);
  if (prev >= 65 && prev <= 90) prev |= 32;
  for (let i = 1; i < len; i += 1) {
    let cur = token.charCodeAt(i);
    if (cur >= 65 && cur <= 90) cur |= 32;
    const hash = ((prev * 31 + cur) ^ (prev >>> 3)) & BLOOM_MASK;
    if ((bits[hash >>> 5] & (1 << (hash & 31))) === 0) return false;
    prev = cur;
  }
  return true;
}

function compileSearchMatcher(
  normalizedNeedle: string,
  tokens: string[],
  unicode: boolean,
): { rawPattern: RegExp; normalizedPattern: RegExp } {
  const flags = unicode ? 'iu' : 'i';
  const normalizedPattern = new RegExp(escapeSearchPattern(normalizedNeedle), flags);
  const rawPattern = tokens.length > 1
    ? new RegExp(tokens.map(escapeSearchPattern).join('\\s+'), flags)
    : normalizedPattern;
  return { rawPattern, normalizedPattern };
}

function createExactSearchSnippet(
  text: string,
  needle: string,
): Pick<SessionSearchResult, 'snippet' | 'matchStart' | 'matchEnd'> | undefined {
  const normalized = text.replace(/\s+/g, ' ').trim();
  const matchIndex = normalized.indexOf(needle);
  if (matchIndex < 0) return undefined;
  return buildSnippetWindow(normalized, matchIndex, needle.length);
}

function createSearchSnippet(
  text: string,
  pattern: RegExp,
): Pick<SessionSearchResult, 'snippet' | 'matchStart' | 'matchEnd'> | undefined {
  const normalized = text.replace(/\s+/g, ' ').trim();
  const match = pattern.exec(normalized);
  if (!match) return undefined;
  return buildSnippetWindow(normalized, match.index, match[0].length);
}

function buildSnippetWindow(
  normalized: string,
  matchIndex: number,
  matchLength: number,
): Pick<SessionSearchResult, 'snippet' | 'matchStart' | 'matchEnd'> {
  const contextBefore = 44;
  const contextAfter = 72;
  const sliceStart = Math.max(0, matchIndex - contextBefore);
  const sliceEnd = Math.min(normalized.length, matchIndex + matchLength + contextAfter);
  const hasPrefix = sliceStart > 0;
  const hasSuffix = sliceEnd < normalized.length;
  const snippet = `${hasPrefix ? '…' : ''}${normalized.slice(sliceStart, sliceEnd)}${hasSuffix ? '…' : ''}`;
  const matchStart = (hasPrefix ? 1 : 0) + matchIndex - sliceStart;
  return {
    snippet,
    matchStart,
    matchEnd: matchStart + matchLength,
  };
}

function escapeSearchPattern(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

async function loadSummaryCache(path: string): Promise<Record<string, CachedSummaryEntry>> {
  try {
    const parsed = JSON.parse(await readFile(path, 'utf8')) as Partial<SummaryCacheFile>;
    if (!isRecord(parsed) || parsed.version !== SUMMARY_CACHE_VERSION || !isRecord(parsed.entries)) {
      return {};
    }
    const entries: Record<string, CachedSummaryEntry> = {};
    for (const [id, raw] of Object.entries(parsed.entries)) {
      if (!isRecord(raw) || typeof raw.size !== 'number' || typeof raw.mtimeMs !== 'number'
        || !isRecord(raw.summary) || typeof raw.summary.updatedAt !== 'number'
        || typeof raw.summary.running !== 'boolean' || typeof raw.summary.messageCount !== 'number') {
        continue;
      }
      entries[id] = {
        size: raw.size,
        mtimeMs: raw.mtimeMs,
        summary: {
          engineSessionId: typeof raw.summary.engineSessionId === 'string' ? raw.summary.engineSessionId : undefined,
          updatedAt: raw.summary.updatedAt,
          running: raw.summary.running,
          messageCount: raw.summary.messageCount,
          model: typeof raw.summary.model === 'string' ? raw.summary.model : undefined,
          remainingTokens: typeof raw.summary.remainingTokens === 'number' ? raw.summary.remainingTokens : undefined,
          preview: typeof raw.summary.preview === 'string' ? raw.summary.preview : undefined,
        },
      };
    }
    return entries;
  } catch {
    return {};
  }
}

async function loadCatalog(path: string, legacySessions: unknown[]): Promise<StoredCatalog> {
  try {
    const parsed = JSON.parse(await readFile(path, 'utf8')) as Partial<StoredCatalog>;
    if (!isRecord(parsed) || parsed.version !== SCHEMA_VERSION
      || !Array.isArray(parsed.projects) || !parsed.projects.every(isProject)
      || !Array.isArray(parsed.sessions) || !parsed.sessions.every(isSession)) {
      throw new Error(`Invalid project catalog: ${path}`);
    }
    legacySessions.push(...parsed.sessions.filter(session => !isAgentEngine(session.engine)));
    return {
      version: SCHEMA_VERSION,
      activeProjectId: typeof parsed.activeProjectId === 'string' ? parsed.activeProjectId : undefined,
      activeSessionId: typeof parsed.activeSessionId === 'string' ? parsed.activeSessionId : undefined,
      projects: parsed.projects,
      sessions: parsed.sessions.filter(session => isAgentEngine(session.engine)).map(session => ({
        ...session,
        engine: 'codex',
        pinned: session.pinned === true,
      })),
    };
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return emptyCatalog();
    throw error;
  }
}

function emptyCatalog(): StoredCatalog {
  return { version: SCHEMA_VERSION, projects: [], sessions: [] };
}

function isProject(value: unknown): value is StoredProject {
  return isRecord(value)
    && typeof value.id === 'string'
    && typeof value.name === 'string'
    && typeof value.path === 'string'
    && typeof value.createdAt === 'number'
    && typeof value.updatedAt === 'number';
}

function isSession(
  value: unknown,
): value is Omit<StoredSession, 'engine'> & { engine?: unknown } {
  if (!(isRecord(value)
    && typeof value.id === 'string'
    && typeof value.projectId === 'string'
    && typeof value.title === 'string'
    && typeof value.createdAt === 'number'
    && typeof value.updatedAt === 'number')) {
    return false;
  }
  if (value.archivedAt !== undefined && typeof value.archivedAt !== 'number') return false;
  return true;
}

function cleanName(value: string | undefined): string {
  return value?.replace(/\s+/g, ' ').trim().slice(0, 64) || '';
}

function samePath(a: string, b: string): boolean {
  return process.platform === 'win32' ? a.toLowerCase() === b.toLowerCase() : a === b;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}
