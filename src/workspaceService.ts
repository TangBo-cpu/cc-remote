import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { lstat, open, readdir, readlink, realpath, stat } from 'node:fs/promises';
import { basename, dirname, isAbsolute, relative, resolve, sep } from 'node:path';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const MAX_FILE_BYTES = 768 * 1024;
const MAX_GIT_OUTPUT_BYTES = 8 * 1024 * 1024;
const GIT_TIMEOUT_MS = 8000;
const MAX_FALLBACK_FILES = 5000;
const MAX_FULL_HASH_BYTES = 16 * 1024 * 1024;
const SAMPLE_HASH_BYTES = 64 * 1024;
const FINGERPRINT_CONCURRENCY = 12;
const FINGERPRINT_CACHE_MAX = 2000;
const FINGERPRINT_RACY_NS = 2_000_000_000n;
const BROWSABLE_CACHE_TTL_MS = 5000;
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
  private gitRepositoryPromise?: Promise<boolean>;
  private snapshotPromise?: Promise<WorkspaceSnapshot>;
  private browsableCache?: { files: Set<string>; expiresAt: number };
  private fingerprintCache = new Map<string, FingerprintCacheEntry>();

  constructor(readonly rootDir: string) {}

  snapshot(): Promise<WorkspaceSnapshot> {
    if (this.snapshotPromise) return this.snapshotPromise;
    const pending = this.buildSnapshot().finally(() => {
      if (this.snapshotPromise === pending) this.snapshotPromise = undefined;
    });
    this.snapshotPromise = pending;
    return pending;
  }

  private async buildSnapshot(): Promise<WorkspaceSnapshot> {
    const gitAvailable = await this.isGitRepository();
    if (!gitAvailable) {
      return {
        rootName: basename(this.rootDir),
        gitAvailable: false,
        files: await listFilesFallback(this.rootDir),
        changes: [],
      };
    }

    const [filesRaw, statusRaw, branchRaw] = await Promise.all([
      this.git(['ls-files', '-co', '--exclude-standard', '-z']),
      this.git(['status', '--porcelain=v1', '--untracked-files=all', '-z']),
      this.git(['branch', '--show-current']),
    ]);
    const files = filesRaw.split('\0').filter(Boolean).sort(comparePaths);
    this.browsableCache = {
      files: new Set(files),
      expiresAt: Date.now() + BROWSABLE_CACHE_TTL_MS,
    };
    const changes = parseGitStatus(statusRaw);
    await runBounded(changes, FINGERPRINT_CONCURRENCY, async change => {
      change.fingerprint = await this.changeFingerprint(change.path);
    });

    return {
      rootName: basename(this.rootDir),
      gitAvailable: true,
      branch: branchRaw.trim() || undefined,
      files,
      changes,
    };
  }

  private async changeFingerprint(path: string): Promise<string | undefined> {
    try {
      const normalized = normalizeRelative(path);
      const candidate = resolveWorkspacePath(this.rootDir, normalized);
      const info = await lstat(candidate, { bigint: true });
      const hash = createHash('sha256');
      if (info.isSymbolicLink()) {
        hash.update('symlink\0').update(await readlink(candidate));
        return hash.digest('hex');
      }
      if (!info.isFile()) return undefined;
      const nowNs = BigInt(Date.now()) * 1_000_000n;
      const cached = this.fingerprintCache.get(normalized);
      if (cached
        && cached.ino === info.ino
        && cached.size === info.size
        && cached.mtimeNs === info.mtimeNs
        && cached.ctimeNs === info.ctimeNs
        && nowNs - info.mtimeNs > FINGERPRINT_RACY_NS) {
        return cached.fingerprint;
      }
      const actual = await realpath(candidate);
      assertInsideRoot(this.rootDir, actual);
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
      return fingerprint;
    } catch (error) {
      return (error as NodeJS.ErrnoException).code === 'ENOENT' ? 'deleted' : undefined;
    }
  }

  async readFile(relativePath: string): Promise<WorkspaceFile> {
    const safePath = normalizeRelative(relativePath);
    await this.assertBrowsablePath(safePath);
    const candidate = resolveWorkspacePath(this.rootDir, safePath);
    const actual = await realpath(candidate);
    assertInsideRoot(this.rootDir, actual);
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
    resolveWorkspacePath(this.rootDir, safePath);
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

  private isGitRepository(): Promise<boolean> {
    if (this.gitRepositoryPromise) return this.gitRepositoryPromise;
    const pending = this.git(['rev-parse', '--is-inside-work-tree'])
      .then(output => output.trim() === 'true')
      .catch(async error => {
        if (await hasGitMarker(this.rootDir)) throw error;
        return false;
      })
      .catch(error => {
        if (this.gitRepositoryPromise === pending) this.gitRepositoryPromise = undefined;
        throw error;
      });
    this.gitRepositoryPromise = pending;
    return pending;
  }

  private async assertBrowsablePath(safePath: string): Promise<void> {
    if (safePath === '.git' || safePath.startsWith('.git/')) {
      throw new Error('file_not_browsable');
    }
    if (!(await this.isGitRepository())) {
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
    const output = await this.git([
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
    const result = await execFileAsync('git', ['-C', this.rootDir, ...args], {
      encoding: 'utf8',
      maxBuffer: MAX_GIT_OUTPUT_BYTES,
      timeout: GIT_TIMEOUT_MS,
      killSignal: 'SIGTERM',
      windowsHide: true,
    });
    return result.stdout;
  }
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

function resolveWorkspacePath(rootDir: string, input: string): string {
  const normalized = normalizeRelative(input);
  const candidate = resolve(rootDir, ...normalized.split('/'));
  assertInsideRoot(rootDir, candidate);
  return candidate;
}

function assertInsideRoot(rootDir: string, candidate: string): void {
  const root = resolve(rootDir);
  const child = resolve(candidate);
  const relativePath = relative(root, child);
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
