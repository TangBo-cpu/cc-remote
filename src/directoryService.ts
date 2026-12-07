import { opendir, readdir, realpath, stat } from 'node:fs/promises';
import { homedir } from 'node:os';
import { dirname, isAbsolute, join, parse } from 'node:path';

const dirCollator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });
const ROOT_CACHE_TTL_MS = 15_000;
const ROOT_PROBE_TIMEOUT_MS = 1_500;
const SYMLINK_STAT_CONCURRENCY = 12;

let cachedRoots: { roots: DirectoryEntry[]; expiresAt: number } | undefined;

async function withTimeout<T>(promise: Promise<T>, timeoutMs: number): Promise<T | undefined> {
  let timer: NodeJS.Timeout | undefined;
  try {
    return await Promise.race([
      promise,
      new Promise<undefined>(resolve => {
        timer = setTimeout(() => resolve(undefined), timeoutMs);
        timer.unref();
      }),
    ]);
  } finally {
    if (timer) clearTimeout(timer);
  }
}

export type DirectoryEntry = { name: string; path: string };
export type DirectoryListing = {
  path: string | null;
  parentPath: string | null;
  roots: DirectoryEntry[];
  directories: DirectoryEntry[];
  truncated: boolean;
};

export class DirectoryError extends Error {
  constructor(readonly code: string, readonly status: number) {
    super(code);
  }
}

function directoryFailure(error: unknown): DirectoryError {
  if (error instanceof DirectoryError) return error;
  const code = (error as NodeJS.ErrnoException)?.code;
  if (code === 'ENOENT') return new DirectoryError('directory_not_found', 404);
  if (code === 'ENOTDIR') return new DirectoryError('directory_not_directory', 400);
  if (code === 'EACCES' || code === 'EPERM') return new DirectoryError('directory_access_denied', 403);
  if (code === 'EINVAL' || code === 'ENAMETOOLONG' || code === 'ELOOP') {
    return new DirectoryError('directory_path_invalid', 400);
  }
  return new DirectoryError('directory_read_failed', 500);
}

async function canonicalDirectoryInternal(raw: unknown, checkReadable: boolean): Promise<string> {
  if (typeof raw !== 'string' || !raw.trim() || raw.includes('\0') || raw.length > 32768
    || !isAbsolute(raw.trim())
    || (process.platform === 'win32' && !/^(?:[a-z]:[\\/]|\\\\[^\\]+\\[^\\]+)/i.test(raw.trim()))) {
    throw new DirectoryError('directory_path_invalid', 400);
  }
  try {
    const path = await realpath(raw.trim());
    if (!(await stat(path)).isDirectory()) throw new DirectoryError('directory_not_directory', 400);
    if (checkReadable) {
      const directory = await opendir(path);
      await directory.close();
    }
    return path;
  } catch (error) {
    throw directoryFailure(error);
  }
}

export async function canonicalDirectory(raw: unknown): Promise<string> {
  return canonicalDirectoryInternal(raw, true);
}

export async function browseDirectories(raw?: unknown): Promise<DirectoryListing> {
  if (raw === undefined) {
    if (cachedRoots && Date.now() < cachedRoots.expiresAt) {
      return {
        path: null,
        parentPath: null,
        roots: cachedRoots.roots.map(entry => ({ ...entry })),
        directories: [],
        truncated: false,
      };
    }
    const candidates: DirectoryEntry[] = process.platform === 'win32'
      ? Array.from({ length: 26 }, (_, index) => ({
        name: `${String.fromCharCode(65 + index)}:`,
        path: `${String.fromCharCode(65 + index)}:\\`,
      }))
      : [{ name: '/', path: '/' }];
    candidates.push({ name: 'Home', path: homedir() });
    const available = await Promise.all(candidates.map(async entry => {
      try {
        const resolved = await withTimeout(canonicalDirectory(entry.path), ROOT_PROBE_TIMEOUT_MS);
        return resolved ? { name: entry.name, path: resolved } : undefined;
      } catch {
        return undefined;
      }
    }));
    const roots = available.filter((entry): entry is DirectoryEntry => entry !== undefined);
    cachedRoots = { roots, expiresAt: Date.now() + ROOT_CACHE_TTL_MS };
    return {
      path: null,
      parentPath: null,
      roots: roots.map(entry => ({ ...entry })),
      directories: [],
      truncated: false,
    };
  }

  const path = await canonicalDirectoryInternal(raw, false);
  try {
    const entries = (await readdir(path, { withFileTypes: true }))
      .filter(entry => entry.isDirectory() || entry.isSymbolicLink())
      .sort((left, right) => dirCollator.compare(left.name, right.name));
    const directories: DirectoryEntry[] = [];
    let truncated = false;
    for (let i = 0; i < entries.length && !truncated; i += SYMLINK_STAT_CONCURRENCY) {
      const batch = entries.slice(i, i + SYMLINK_STAT_CONCURRENCY);
      const checked = await Promise.all(batch.map(async entry => {
        const childPath = join(path, entry.name);
        if (!entry.isSymbolicLink()) return { name: entry.name, path: childPath };
        try {
          return (await stat(childPath)).isDirectory() ? { name: entry.name, path: childPath } : null;
        } catch {
          return null;
        }
      }));
      for (const item of checked) {
        if (!item) continue;
        if (directories.length >= 500) { truncated = true; break; }
        directories.push(item);
      }
    }
    return {
      path,
      parentPath: path === parse(path).root ? null : dirname(path),
      roots: [], directories, truncated,
    };
  } catch (error) {
    throw directoryFailure(error);
  }
}
