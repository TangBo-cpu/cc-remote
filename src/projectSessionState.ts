import { randomUUID } from 'node:crypto';
import { mkdir, readFile, realpath, rename, rm, stat, writeFile } from 'node:fs/promises';
import { basename, dirname, join, resolve } from 'node:path';
import { createTranscriptState, type TranscriptSummary, type TranscriptState } from './transcriptState.js';
import { isAgentEngine, type AgentEngine } from './engineBridge.js';
import { canonicalDirectory } from './directoryService.js';
import type { NativeHistory, NativeSessionSummary } from './nativeHistory.js';

const SCHEMA_VERSION = 1;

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
  const sessionsDir = join(dataDir, 'sessions');
  // Keep unsupported sessions on disk without ever loading them into a Codex context.
  const legacySessions: unknown[] = [];
  let catalog = await loadCatalog(catalogPath, legacySessions);
  const projectsById = new Map<string, StoredProject>();
  const sessionsById = new Map<string, StoredSession>();
  const rebuildIndexes = () => {
    projectsById.clear();
    for (const project of catalog.projects) projectsById.set(project.id, project);
    sessionsById.clear();
    for (const session of catalog.sessions) sessionsById.set(session.id, session);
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

  async function loadTranscript(sessionId: string): Promise<TranscriptState> {
    const existing = transcripts.get(sessionId);
    if (existing) return existing;
    const state = await createTranscriptState(join(sessionsDir, `${sessionId}.json`));
    transcripts.set(sessionId, state);
    return state;
  }

  async function createSessionRecord(
    projectId: string,
    title = '新会话',
    engine: AgentEngine = 'codex',
    next = structuredClone(catalog),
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
    const transcript = await createTranscriptState(join(sessionsDir, `${session.id}.json`));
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

  const STARTUP_CONCURRENCY = 12;
  for (let i = 0; i < catalog.sessions.length; i += STARTUP_CONCURRENCY) {
    await Promise.all(
      catalog.sessions.slice(i, i + STARTUP_CONCURRENCY).map(session => loadTranscript(session.id)),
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

  function snapshotCatalog(): ProjectSessionCatalog {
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
    return {
      version: SCHEMA_VERSION,
      activeProjectId: catalog.activeProjectId!,
      activeSessionId: catalog.activeSessionId!,
      projects,
      sessions,
    };
  }

  return {
    catalog: snapshotCatalog,
    active: current,
    getSession: getSessionContext,

    searchSessions(query: string, limit = 50, filters: { projectId?: string; engine?: AgentEngine; archived?: boolean } = {}): SessionSearchResult[] {
      const needle = query.trim();
      if (!needle) return [];
      const maxResults = Math.max(1, Math.min(Math.trunc(limit), 50));
      const matcher = compileSearchMatcher(needle);
      const results: SessionSearchResult[] = [];
      for (const session of catalog.sessions) {
        if ((filters.projectId && session.projectId !== filters.projectId)
          || (filters.engine && session.engine !== filters.engine)
          || (filters.archived !== undefined && Boolean(session.archivedAt) !== filters.archived)) {
          continue;
        }
        const transcript = transcripts.get(session.id);
        if (!transcript) continue;
        const messages = transcript.messagesView();
        let matchCount = 0;
        let bestText: string | undefined;
        let bestRole: SessionSearchResult['role'] = 'title';
        let bestMessageIndex = -1;
        for (let index = messages.length - 1; index >= 0; index -= 1) {
          const message = messages[index];
          if (message.role !== 'user' && message.role !== 'assistant') continue;
          if (!matcher.rawPattern.test(message.text)) continue;
          matchCount += 1;
          if (bestText === undefined) {
            bestText = message.text;
            bestRole = message.role;
            bestMessageIndex = index;
          }
        }
        const titleMatched = matcher.rawPattern.test(session.title);
        if (titleMatched) matchCount += 1;
        if (matchCount === 0) continue;
        const chosen = bestText !== undefined
          ? createSearchSnippet(bestText, matcher.normalizedPattern)
          : createSearchSnippet(session.title, matcher.normalizedPattern);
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
      const next = structuredClone(catalog);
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
      const next = structuredClone(catalog);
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
        const transcript = await createTranscriptState(transcriptPath);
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
        if (context.transcript.summary().running) throw new Error('session_busy');
        await context.transcript.importNativeHistory(history);
        const next = structuredClone(catalog);
        delete next.sessions.find(session => session.id === existing.id)!.archivedAt;
        next.activeProjectId = existing.projectId;
        next.activeSessionId = existing.id;
        await saveCatalog(next);
        setCatalog(next);
        return getSessionContext(existing.id)!;
      }
      const path = await canonicalDirectory(native.workspaceDir);
      const next = structuredClone(catalog);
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
        const transcript = await createTranscriptState(transcriptPath);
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
      const next = structuredClone(catalog);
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
      const next = structuredClone(catalog);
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
      const next = structuredClone(catalog);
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
      if (context.transcript.meta().running) throw new Error('session_busy');
      if (context.session.archivedAt) return current();
      const projectSessions = catalog.sessions.filter(item =>
        item.projectId === context.project.id && !item.archivedAt);
      if (projectSessions.length <= 1) throw new Error('last_session');
      const now = Date.now();
      const nextCatalog = structuredClone(catalog);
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
      }
      await saveCatalog(nextCatalog);
      setCatalog(nextCatalog);
      return getSessionContext(catalog.activeSessionId!)!;
    }),

    restoreSession: mutate(async (sessionId: string): Promise<void> => {
      if (!getSessionContext(sessionId)) throw new Error('session_not_found');
      const next = structuredClone(catalog);
      delete next.sessions.find(item => item.id === sessionId)!.archivedAt;
      await saveCatalog(next);
      setCatalog(next);
    }),

    setSessionPinned: mutate(async (sessionId: string, pinned: boolean): Promise<void> => {
      if (!getSessionContext(sessionId)) throw new Error('session_not_found');
      const next = structuredClone(catalog);
      next.sessions.find(item => item.id === sessionId)!.pinned = pinned;
      await saveCatalog(next);
      setCatalog(next);
    }),

    deleteSession: mutate(async (sessionId: string): Promise<{ catalog: ProjectSessionCatalog; deletedSessionId: string }> => {
      const context = getSessionContext(sessionId);
      if (!context) throw new Error('session_not_found');
      if (context.transcript.meta().running) throw new Error('session_busy');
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
        replacementTranscript = await createTranscriptState(join(sessionsDir, `${replacement.id}.json`));
        next.sessions.push(replacement);
        remainingInProject.push(replacement);
      }
      if (next.activeSessionId === sessionId) {
        next.activeProjectId = projectId;
        next.activeSessionId = remainingInProject.sort((a, b) => b.updatedAt - a.updatedAt)[0].id;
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
      await rm(join(sessionsDir, `${sessionId}.json`), { force: true }).catch(() => undefined);
      return { catalog: snapshotCatalog(), deletedSessionId: sessionId };
    }),

    async flush(): Promise<void> {
      await mutationQueue;
      await Promise.all([...transcripts.values()].map(item => item.flush()));
      await saveQueue;
    },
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

function compileSearchMatcher(needle: string): { rawPattern: RegExp; normalizedPattern: RegExp } {
  const normalizedNeedle = needle.replace(/\s+/g, ' ').trim();
  const normalizedPattern = new RegExp(escapeSearchPattern(normalizedNeedle), 'iu');
  const tokens = normalizedNeedle.split(' ').map(escapeSearchPattern);
  const rawPattern = tokens.length > 1
    ? new RegExp(tokens.join('\\s+'), 'iu')
    : normalizedPattern;
  return { rawPattern, normalizedPattern };
}

function createSearchSnippet(
  text: string,
  pattern: RegExp,
): Pick<SessionSearchResult, 'snippet' | 'matchStart' | 'matchEnd'> | undefined {
  const normalized = text.replace(/\s+/g, ' ').trim();
  const match = pattern.exec(normalized);
  if (!match) return undefined;
  const matchIndex = match.index;
  const matchLength = match[0].length;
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
