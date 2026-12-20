import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { createReadStream, watch as fsWatch, type FSWatcher } from 'node:fs';
import { lstat, open, readdir, readFile, readlink, realpath, stat } from 'node:fs/promises';
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const MAX_FILE_BYTES = 768 * 1024;
const MAX_GIT_OUTPUT_BYTES = 8 * 1024 * 1024;
const GIT_TIMEOUT_MS = 8000;
const MAX_FALLBACK_FILES = 5000;
const MAX_FULL_HASH_BYTES = 16 * 1024 * 1024;
const DIRECT_READ_HASH_BYTES = 1024 * 1024;
const SAMPLE_HASH_BYTES = 64 * 1024;
const FINGERPRINT_CONCURRENCY = 12;
const FINGERPRINT_CACHE_MAX = 2000;
const FINGERPRINT_RACY_NS = 2_000_000_000n;
const BROWSABLE_CACHE_TTL_MS = 5000;
const WATCH_SNAPSHOT_MAX_AGE_MS = 10_000;
const FALLBACK_CONCURRENCY = 12;
const FALLBACK_IGNORES = new Set(['.git', 'node_modules', 'build', 'dist', '.dart_tool']);
const pathCollator = new Intl.Collator('en', { sensitivity: 'base' });
const utf8FatalDecoder = new TextDecoder('utf-8', { fatal: true });

type FingerprintCacheEntry = {
  ino: bigint;
  size: bigint;
  mtimeNs: bigint;
  ctimeNs: bigint;
  fingerprint: string;
};

type FileStamp = {
  ino: bigint;
  size: bigint;
  mtimeNs: bigint;
  ctimeNs: bigint;
};

type GitRepoInfo = {
  available: boolean;
  gitDir?: string;
  isRepoRoot?: boolean;
};

export type WorkspaceServiceOptions = {
  watch?: boolean;
};

export type WorkspaceChange = {
  path: string;
  fingerprint?: string;
  previousPath?: string;
  staged?: string;
  unstaged?: string;
};

export type WorkspaceSnapshot = {
  rootName: string;
  gitAvailable: boolean;
  branch?: string;
  files: string[];
  changes: WorkspaceChange[];
};

export type WorkspaceFile = {
  path: string;
  content: string;
  size: number;
  truncated: boolean;
};

export class WorkspaceService {
  private readonly resolvedRootDir: string;
  private readonly watchEnabled: boolean;
  private gitInfoPromise?: Promise<GitRepoInfo>;
  private snapshotPromise?: Promise<WorkspaceSnapshot>;
  private browsableCache?: { files: Set<string>; expiresAt: number };
  private trackedIndexCache?: { stamp: FileStamp; files: string[]; fileSet: Set<string> };
  private fingerprintCache = new Map<string, FingerprintCacheEntry>();
  private watcher?: FSWatcher;
  private watchReady = false;
  private watchDirty = true;
  private watchSnapshotCache?: {
    snapshot: WorkspaceSnapshot;
    indexStamp: FileStamp | null;
    headStamp: FileStamp | null;
    capturedAt: number;
    hasRacyChanges: boolean;
  };

  constructor(readonly rootDir: string, options: WorkspaceServiceOptions = {}) {
    this.resolvedRootDir = resolve(rootDir);
    this.watchEnabled = options.watch === true;
  }

  close(): void {
    this.watcher?.close();
    this.watcher = undefined;
    this.watchReady = false;
    this.watchDirty = true;
    this.watchSnapshotCache = undefined;
  }

  snapshot(): Promise<WorkspaceSnapshot> {
    if (this.snapshotPromise) return this.snapshotPromise;
    const pending = this.buildSnapshot().finally(() => {
      if (this.snapshotPromise === pending) this.snapshotPromise = undefined;
    });
    this.snapshotPromise = pending;
    return pending;
  }

  private ensureWatcher(): void {
    if (!this.watchEnabled || this.watcher) return;
    try {
      const watcher = fsWatch(this.resolvedRootDir, { recursive: true }, () => {
        this.watchDirty = true;
      });
      watcher.on('error', () => {
        this.watchDirty = true;
        this.watchReady = false;
        if (this.watcher === watcher) this.watcher = undefined;
        watcher.close();
      });
      watcher.unref?.();
      this.watcher = watcher;
      this.watchReady = true;
    } catch {
      this.watchReady = false;
    }
  }

  private async tryCachedWatchSnapshot(gitInfo: GitRepoInfo): Promise<WorkspaceSnapshot | undefined> {
    const cached = this.watchSnapshotCache;
    if (!this.watchEnabled || !this.watchReady || this.watchDirty || !cached) return undefined;
    if (Date.now() - cached.capturedAt > WATCH_SNAPSHOT_MAX_AGE_MS) return undefined;
    if (cached.hasRacyChanges) return undefined;
    if (gitInfo.available && gitInfo.gitDir) {
      const [indexStamp, headStamp] = await Promise.all([
        readFileStamp(join(gitInfo.gitDir, 'index')),
        readFileStamp(join(gitInfo.gitDir, 'HEAD')),
      ]);
      if (!sameStamp(indexStamp, cached.indexStamp) || !sameStamp(headStamp, cached.headStamp)) {
        return undefined;
      }
    }
    return cloneWorkspaceSnapshot(cached.snapshot);
  }

  private async buildSnapshot(): Promise<WorkspaceSnapshot> {
    const gitInfo = await this.resolveGitInfo();
    const cached = await this.tryCachedWatchSnapshot(gitInfo);
    if (cached) return cached;

    this.ensureWatcher();
    const startedDirtyReset = this.watchReady;
    if (startedDirtyReset) this.watchDirty = false;

    if (!gitInfo.available) {
      const files = await listFilesFallback(this.resolvedRootDir);
      const snapshot: WorkspaceSnapshot = {
        rootName: basename(this.rootDir),
        gitAvailable: false,
        files,
        changes: [],
      };
      if (startedDirtyReset && !this.watchDirty) {
        this.watchSnapshotCache = {
          snapshot: cloneWorkspaceSnapshot(snapshot),
          indexStamp: null,
          headStamp: null,
          capturedAt: Date.now(),
          hasRacyChanges: false,
        };
      }
      return snapshot;
    }

    const gitDir = gitInfo.gitDir;
    const [statusRaw, branch, trackedData, indexStamp, headStamp] = await Promise.all([
      this.git(['--no-optional-locks', 'status', '--porcelain=v1', '--untracked-files=all', '-z']),
      this.readBranch(gitDir),
      this.readTrackedFiles(gitInfo),
      gitDir ? readFileStamp(join(gitDir, 'index')) : Promise.resolve(null),
      gitDir ? readFileStamp(join(gitDir, 'HEAD')) : Promise.resolve(null),
    ]);

    const changes = parseGitStatus(statusRaw);
    const files = trackedData !== undefined
      ? mergeTrackedAndUntracked(trackedData, changes)
      : (await this.git(['--no-optional-locks', 'ls-files', '-co', '--exclude-standard', '-z']))
        .split('\0')
        .filter(Boolean)
        .sort(comparePaths);

    this.browsableCache = {
      files: trackedData !== undefined && files === trackedData.files
        ? trackedData.fileSet
        : new Set(files),
      expiresAt: Date.now() + BROWSABLE_CACHE_TTL_MS,
    };

    const nowNs = BigInt(Date.now()) * 1_000_000n;
    let hasRacyChanges = false;
    await runBounded(changes, FINGERPRINT_CONCURRENCY, async change => {
      const result = await this.changeFingerprint(change.path, nowNs);
      change.fingerprint = result.fingerprint;
      if (result.racy) hasRacyChanges = true;
    });

    const snapshot: WorkspaceSnapshot = {
      rootName: basename(this.rootDir),
      gitAvailable: true,
      branch,
      files,
      changes,
    };
    if (startedDirtyReset && !this.watchDirty) {
      this.watchSnapshotCache = {
        snapshot: cloneWorkspaceSnapshot(snapshot),
        indexStamp,
        headStamp,
        capturedAt: Date.now(),
        hasRacyChanges,
      };
    }
    return snapshot;
  }

  private async readBranch(gitDir?: string): Promise<string | undefined> {
    if (gitDir) {
      try {
        const head = (await readFile(join(gitDir, 'HEAD'), 'utf8')).trim();
        if (head.startsWith('ref: refs/heads/')) {
          return head.slice('ref: refs/heads/'.length).trim() || undefined;
        }
        return undefined;
      } catch {
        // Fall through to git branch.
      }
    }
    return (await this.git(['branch', '--show-current'])).trim() || undefined;
  }

  private async readTrackedFiles(
    gitInfo: GitRepoInfo,
  ): Promise<{ files: string[]; fileSet: Set<string> } | undefined> {
    if (!gitInfo.isRepoRoot || !gitInfo.gitDir) return undefined;
    const indexPath = join(gitInfo.gitDir, 'index');
    const stamp = await readFileStamp(indexPath);
    if (!stamp) {
      // Unborn repository with no staged files yet.
      return { files: [], fileSet: new Set() };
    }
    const nowNs = BigInt(Date.now()) * 1_000_000n;
    const cached = this.trackedIndexCache;
    if (cached && sameStamp(cached.stamp, stamp) && nowNs - stamp.mtimeNs > FINGERPRINT_RACY_NS) {
      return { files: cached.files, fileSet: cached.fileSet };
    }
    try {
      const buf = await readFile(indexPath);
      const parsed = parseGitIndexPaths(buf);
      if (parsed === null) return undefined;
      parsed.sort(comparePaths);
      const fileSet = new Set(parsed);
      this.trackedIndexCache = { stamp, files: parsed, fileSet };
      return { files: parsed, fileSet };
    } catch {
      return undefined;
    }
  }

  private async changeFingerprint(
    path: string,
    nowNs: bigint,
  ): Promise<{ fingerprint?: string; racy: boolean }> {
    try {
      const normalized = normalizeRelative(path);
      const candidate = resolveWorkspacePath(this.resolvedRootDir, normalized);
      const info = await lstat(candidate, { bigint: true });
      const hash = createHash('sha256');
      if (info.isSymbolicLink()) {
        hash.update('symlink\0').update(await readlink(candidate));
        return { fingerprint: hash.digest('hex'), racy: nowNs - info.mtimeNs <= FINGERPRINT_RACY_NS };
      }
      if (!info.isFile()) return { fingerprint: undefined, racy: false };
      const racy = nowNs - info.mtimeNs <= FINGERPRINT_RACY_NS;
      const cached = this.fingerprintCache.get(normalized);
      if (cached
        && !racy
        && cached.ino === info.ino
        && cached.size === info.size
        && cached.mtimeNs === info.mtimeNs
        && cached.ctimeNs === info.ctimeNs) {
        return { fingerprint: cached.fingerprint, racy: false };
      }
      const actual = await realpath(candidate);
      assertInsideRoot(this.resolvedRootDir, actual);
      if (info.size > BigInt(MAX_FULL_HASH_BYTES)) {
        // Large untracked binaries/artifacts use size + head/tail sampling to avoid stalling snapshots.
        const handle = await open(actual, 'r');
        try {
          const head = Buffer.allocUnsafe(SAMPLE_HASH_BYTES);
          const tail = Buffer.allocUnsafe(SAMPLE_HASH_BYTES);
          const { bytesRead: headRead } = await handle.read(head, 0, SAMPLE_HASH_BYTES, 0);
          const tailPos = Number(info.size) - SAMPLE_HASH_BYTES;
          const { bytesRead: tailRead } = await handle.read(tail, 0, SAMPLE_HASH_BYTES, Math.max(0, tailPos));
          hash.update(`sampled:${info.size.toString()}\0`);
          hash.update(head.subarray(0, headRead));
          hash.update(tail.subarray(0, tailRead));
        } finally {
          await handle.close();
        }
      } else if (info.size <= BigInt(DIRECT_READ_HASH_BYTES)) {
        hash.update(await readFile(actual));
      } else {
        for await (const chunk of createReadStream(actual)) hash.update(chunk);
      }
      const fingerprint = hash.digest('hex');
      if (this.fingerprintCache.has(normalized)) this.fingerprintCache.delete(normalized);
      this.fingerprintCache.set(normalized, {
        ino: info.ino,
        size: info.size,
        mtimeNs: info.mtimeNs,
        ctimeNs: info.ctimeNs,
        fingerprint,
      });
      while (this.fingerprintCache.size > FINGERPRINT_CACHE_MAX) {
        const oldest = this.fingerprintCache.keys().next().value as string | undefined;
        if (oldest === undefined) break;
        this.fingerprintCache.delete(oldest);
      }
      return { fingerprint, racy };
    } catch (error) {
      return {
        fingerprint: (error as NodeJS.ErrnoException).code === 'ENOENT' ? 'deleted' : undefined,
        racy: false,
      };
    }
  }

  async readFile(relativePath: string): Promise<WorkspaceFile> {
    const safePath = normalizeRelative(relativePath);
    await this.assertBrowsablePath(safePath);
    const candidate = resolveWorkspacePath(this.resolvedRootDir, safePath);
    const actual = await realpath(candidate);
    assertInsideRoot(this.resolvedRootDir, actual);
    const info = await stat(actual);
    if (!info.isFile()) throw new Error('not_a_file');

    const bytesToRead = Math.min(info.size, MAX_FILE_BYTES);
    const handle = await open(actual, 'r');
    try {
      const buffer = Buffer.allocUnsafe(bytesToRead);
      const { bytesRead } = await handle.read(buffer, 0, bytesToRead, 0);
      const data = buffer.subarray(0, bytesRead);
      if (data.includes(0)) throw new Error('binary_file');
      return {
        path: safePath,
        content: decodeWorkspaceText(data, info.size > MAX_FILE_BYTES),
        size: info.size,
        truncated: info.size > MAX_FILE_BYTES,
      };
    } finally {
      await handle.close();
    }
  }

  async diff(relativePath: string, staged: boolean): Promise<string> {
    const safePath = normalizeRelative(relativePath);
    await this.assertBrowsablePath(safePath);
    resolveWorkspacePath(this.resolvedRootDir, safePath);
    return this.git([
      'diff',
      '--no-ext-diff',
      '--no-textconv',
      '--no-color',
      '--unified=3',
      ...(staged ? ['--cached'] : []),
      '--',
      literalPathspec(safePath),
    ]);
  }

  private resolveGitInfo(): Promise<GitRepoInfo> {
    if (this.gitInfoPromise) return this.gitInfoPromise;
    const pending = this.detectGitInfo().catch(error => {
      if (this.gitInfoPromise === pending) this.gitInfoPromise = undefined;
      throw error;
    });
    this.gitInfoPromise = pending;
    return pending;
  }

  private async detectGitInfo(): Promise<GitRepoInfo> {
    const dotGit = join(this.resolvedRootDir, '.git');
    try {
      const info = await stat(dotGit);
      if (info.isDirectory()) {
        const headInfo = await stat(join(dotGit, 'HEAD')).catch(() => undefined);
        if (headInfo?.isFile()) {
          return { available: true, gitDir: dotGit, isRepoRoot: true };
        }
      } else if (info.isFile()) {
        const pointer = (await readFile(dotGit, 'utf8')).trim();
        if (pointer.startsWith('gitdir:')) {
          const target = resolve(this.resolvedRootDir, pointer.slice('gitdir:'.length).trim());
          const headInfo = await stat(join(target, 'HEAD')).catch(() => undefined);
          if (headInfo?.isFile()) {
            return { available: true, gitDir: target, isRepoRoot: true };
          }
        }
      }
    } catch {
      // No direct .git entry in rootDir.
    }

    if (!(await hasGitMarker(dirname(this.resolvedRootDir)))) {
      return { available: false };
    }

    try {
      const output = await this.git(['rev-parse', '--is-inside-work-tree', '--absolute-git-dir']);
      const lines = output.trim().split(/\r?\n/);
      if (lines[0]?.trim() === 'true') {
        return {
          available: true,
          gitDir: lines[1]?.trim() || undefined,
          isRepoRoot: false,
        };
      }
      return { available: false };
    } catch (error) {
      if (await hasGitMarker(this.resolvedRootDir)) throw error;
      return { available: false };
    }
  }

  private async assertBrowsablePath(safePath: string): Promise<void> {
    if (safePath === '.git' || safePath.startsWith('.git/')) {
      throw new Error('file_not_browsable');
    }
    const gitInfo = await this.resolveGitInfo();
    if (!gitInfo.available) {
      if (safePath.split('/').some(segment => FALLBACK_IGNORES.has(segment))) {
        throw new Error('file_not_browsable');
      }
      return;
    }
    if (this.browsableCache
      && Date.now() < this.browsableCache.expiresAt
      && this.browsableCache.files.has(safePath)) {
      return;
    }
    const tracked = await this.readTrackedFiles(gitInfo);
    if (tracked?.fileSet.has(safePath)) return;
    const output = await this.git([
      '--no-optional-locks',
      'ls-files',
      '-co',
      '--exclude-standard',
      '-z',
      '--',
      literalPathspec(safePath),
    ]);
    if (!output.split('\0').includes(safePath)) throw new Error('file_not_browsable');
  }

  private async git(args: string[]): Promise<string> {
    const result = await execFileAsync('git', ['-C', this.resolvedRootDir, ...args], {
      encoding: 'utf8',
      maxBuffer: MAX_GIT_OUTPUT_BYTES,
      timeout: GIT_TIMEOUT_MS,
      killSignal: 'SIGTERM',
      windowsHide: true,
    });
    return result.stdout;
  }
}

function mergeTrackedAndUntracked(
  tracked: { files: string[]; fileSet: Set<string> },
  changes: WorkspaceChange[],
): string[] {
  let extras: string[] | undefined;
  for (const change of changes) {
    if (change.unstaged === '?' && !tracked.fileSet.has(change.path)) {
      (extras ??= []).push(change.path);
    }
  }
  if (!extras) return tracked.files;
  return [...tracked.files, ...extras].sort(comparePaths);
}

/**
 * Parses git index format versions 2 and 3 to list tracked file paths without spawning git.
 * Returns null for unsupported versions (e.g. v4 prefix compression) or malformed buffers.
 */
export function parseGitIndexPaths(buf: Buffer): string[] | null {
  if (buf.length < 12) return null;
  if (buf[0] !== 0x44 || buf[1] !== 0x49 || buf[2] !== 0x52 || buf[3] !== 0x43) return null; // 'DIRC'
  const version = buf.readUInt32BE(4);
  if (version !== 2 && version !== 3) return null;
  const entryCount = buf.readUInt32BE(8);
  const paths: string[] = [];
  let offset = 12;
  let lastPath = '';
  for (let i = 0; i < entryCount; i += 1) {
    if (offset + 62 > buf.length) return null;
    const flags = buf.readUInt16BE(offset + 60);
    const hasExtended = version === 3 && (flags & 0x4000) !== 0;
    const nameStart = offset + (hasExtended ? 64 : 62);
    if (nameStart >= buf.length) return null;
    const nameLen = flags & 0x0fff;
    let nameEnd: number;
    if (nameLen < 0x0fff) {
      nameEnd = nameStart + nameLen;
      if (nameEnd >= buf.length || buf[nameEnd] !== 0) return null;
    } else {
      nameEnd = buf.indexOf(0, nameStart);
      if (nameEnd < 0) return null;
    }
    const entryPath = buf.toString('utf8', nameStart, nameEnd);
    if (entryPath !== lastPath) {
      paths.push(entryPath);
      lastPath = entryPath;
    }
    const entryLen = ((nameEnd - offset) + 8) & ~7;
    offset += entryLen;
    if (offset > buf.length) return null;
  }
  return paths;
}

async function readFileStamp(filePath: string): Promise<FileStamp | null> {
  try {
    const info = await stat(filePath, { bigint: true });
    if (!info.isFile()) return null;
    return {
      ino: info.ino,
      size: info.size,
      mtimeNs: info.mtimeNs,
      ctimeNs: info.ctimeNs,
    };
  } catch {
    return null;
  }
}

function sameStamp(a: FileStamp | null, b: FileStamp | null): boolean {
  if (a === b) return true;
  if (!a || !b) return false;
  return a.ino === b.ino && a.size === b.size && a.mtimeNs === b.mtimeNs && a.ctimeNs === b.ctimeNs;
}

function cloneWorkspaceSnapshot(snapshot: WorkspaceSnapshot): WorkspaceSnapshot {
  return {
    rootName: snapshot.rootName,
    gitAvailable: snapshot.gitAvailable,
    branch: snapshot.branch,
    files: snapshot.files.slice(),
    changes: snapshot.changes.map(change => ({ ...change })),
  };
}

export function parseGitStatus(raw: string): WorkspaceChange[] {
  const records = raw.split('\0');
  const changes: WorkspaceChange[] = [];
  for (let index = 0; index < records.length; index += 1) {
    const record = records[index];
    if (!record || record.length < 4) continue;
    const x = record[0];
    const y = record[1];
    const path = record.slice(3);
    const renamed = x === 'R' || x === 'C' || y === 'R' || y === 'C';
    const previousPath = renamed ? records[++index] || undefined : undefined;
    changes.push({
      path,
      ...(previousPath ? { previousPath } : {}),
      ...(x !== ' ' && x !== '?' ? { staged: x } : {}),
      ...(y !== ' ' ? { unstaged: y } : {}),
    });
  }
  return changes.sort((a, b) => comparePaths(a.path, b.path));
}

export function normalizeRelative(input: string): string {
  const normalized = input.replaceAll('\\', '/').replace(/^\.\//, '');
  if (!normalized || isAbsolute(input) || normalized.startsWith('/') || normalized.split('/').includes('..')) {
    throw new Error('invalid_path');
  }
  return normalized;
}

function resolveWorkspacePath(resolvedRoot: string, normalized: string): string {
  const candidate = resolve(resolvedRoot, normalized);
  assertInsideRoot(resolvedRoot, candidate);
  return candidate;
}

function assertInsideRoot(resolvedRoot: string, candidate: string): void {
  const child = resolve(candidate);
  const relativePath = relative(resolvedRoot, child);
  if (relativePath === '' || (!relativePath.startsWith(`..${sep}`) && relativePath !== '..' && !isAbsolute(relativePath))) {
    return;
  }
  throw new Error('path_outside_workspace');
}

async function runBounded<T>(
  items: readonly T[],
  concurrency: number,
  worker: (item: T) => Promise<void>,
): Promise<void> {
  if (items.length === 0) return;
  let cursor = 0;
  const count = Math.min(concurrency, items.length);
  await Promise.all(Array.from({ length: count }, async () => {
    while (cursor < items.length) {
      await worker(items[cursor++]);
    }
  }));
}

async function listFilesFallback(rootDir: string): Promise<string[]> {
  const files: string[] = [];
  const queue = [rootDir];
  let cursor = 0;
  while (cursor < queue.length && files.length < MAX_FALLBACK_FILES) {
    const batch = queue.slice(cursor, cursor + FALLBACK_CONCURRENCY);
    cursor += batch.length;
    await Promise.all(batch.map(async dir => {
      if (files.length >= MAX_FALLBACK_FILES) return;
      const entries = await readdir(dir, { withFileTypes: true }).catch(() => []);
      for (const entry of entries) {
        if (files.length >= MAX_FALLBACK_FILES) return;
        if (FALLBACK_IGNORES.has(entry.name) || entry.isSymbolicLink()) continue;
        const absolute = resolve(dir, entry.name);
        if (entry.isDirectory()) {
          queue.push(absolute);
        } else if (entry.isFile()) {
          files.push(relative(rootDir, absolute).replaceAll('\\', '/'));
        }
      }
    }));
  }
  return files.sort(comparePaths);
}

function comparePaths(a: string, b: string): number {
  return pathCollator.compare(a, b);
}

function literalPathspec(path: string): string {
  return `:(literal)${path}`;
}

function decodeWorkspaceText(data: Buffer, truncated: boolean): string {
  try {
    return utf8FatalDecoder.decode(data);
  } catch {
    if (truncated) {
      for (let trim = 1; trim <= 3 && trim < data.length; trim += 1) {
        try {
          return utf8FatalDecoder.decode(data.subarray(0, data.length - trim));
        } catch {
          // Try the previous UTF-8 boundary.
        }
      }
    }
    throw new Error('binary_file');
  }
}

async function hasGitMarker(startDir: string): Promise<boolean> {
  let current = resolve(startDir);
  while (true) {
    try {
      await stat(resolve(current, '.git'));
      return true;
    } catch {
      const parent = dirname(current);
      if (parent === current) return false;
      current = parent;
    }
  }
}
