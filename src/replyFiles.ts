import { open, realpath } from 'node:fs/promises';
import { homedir } from 'node:os';
import { basename, extname, isAbsolute, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { AttachmentStore, attachmentDescriptor, MAX_ATTACHMENT_BYTES, type AttachmentDescriptor } from './attachmentStore.js';

const deliveryTypes: Record<string, string> = {
  '.pdf': 'application/pdf',
  '.doc': 'application/msword',
  '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  '.xls': 'application/vnd.ms-excel',
  '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  '.ppt': 'application/vnd.ms-powerpoint',
  '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  '.csv': 'text/csv', '.tsv': 'text/tab-separated-values',
  '.md': 'text/markdown', '.markdown': 'text/markdown', '.txt': 'text/plain',
  '.html': 'text/html', '.htm': 'text/html', '.svg': 'image/svg+xml',
  '.zip': 'application/zip', '.7z': 'application/x-7z-compressed',
  '.tar': 'application/x-tar', '.gz': 'application/gzip',
  '.apk': 'application/vnd.android.package-archive',
  '.mp3': 'audio/mpeg', '.wav': 'audio/wav', '.m4a': 'audio/mp4',
  '.mp4': 'video/mp4', '.webm': 'video/webm',
};
const bitmapExtension = /\.(png|jpe?g|gif|webp)$/i;

const PNG_SIGNATURE = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

export type ReplyFileRoots = {
  roots: string[];
  uploadRoot: string;
  generatedImagesDir?: string;
  visualizationsDir?: string;
};

export async function resolveReplyFileRoots(options: {
  store: AttachmentStore;
  projectId: string;
  sessionId: string;
  workspaceDir: string;
  codexSessionId?: string;
}): Promise<ReplyFileRoots> {
  const codexHome = process.env.CODEX_HOME || join(homedir(), '.codex');
  const validThread = Boolean(options.codexSessionId && /^[a-z\d-]+$/i.test(options.codexSessionId));
  const [workspaceRoot, sessionRoot, uploadRoot, generatedImagesDir, visualizationsDir] = await Promise.all([
    realpath(options.workspaceDir).catch(() => resolve(options.workspaceDir)),
    realpath(options.store.sessionDirectory(options.projectId, options.sessionId))
      .catch(() => resolve(options.store.sessionDirectory(options.projectId, options.sessionId))),
    realpath(options.store.rootDir).catch(() => resolve(options.store.rootDir)),
    validThread ? realpath(join(codexHome, 'generated_images')).catch(() => undefined) : Promise.resolve(undefined),
    validThread ? realpath(join(codexHome, 'visualizations')).catch(() => undefined) : Promise.resolve(undefined),
  ]);
  return {
    roots: [workspaceRoot, sessionRoot],
    uploadRoot,
    generatedImagesDir,
    visualizationsDir,
  };
}

function replyFileReferences(text: string): Array<{ source: string; visualization: boolean }> {
  if (!text.includes('](') && !text.includes('visualize')) return [];
  let fence = '';
  const prose = text.split(/\r?\n/).filter(line => {
    const marker = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line);
    if (fence) {
      if (marker && marker[1][0] === fence[0] && marker[1].length >= fence.length && !marker[2].trim()) fence = '';
      return false;
    }
    if (marker) {
      fence = marker[1];
      return false;
    }
    return true;
  }).join('\n').replace(/(`+)[^\n]*?\1/g, '');
  // shortcut: inline Markdown links only; add reference-style links when replies use them.
  const links = /!?\[[^\]\r\n]*\]\(\s*(?:<([^>\r\n]+)>|((?:\\.|[^()\s\\]|\([^()\r\n]*\))+))(?:\s+(?:"[^"\r\n]*"|'[^'\r\n]*'))?\s*\)/g;
  const references: Array<{ source: string; visualization: boolean }> = [];
  for (const match of prose.matchAll(/visualize([^]*)/g)) {
    try {
      const value: unknown = JSON.parse(match[1]);
      if (value && typeof value === 'object' && 'path' in value
        && typeof value.path === 'string' && /\.html?$/i.test(value.path)) {
        references.push({ source: value.path, visualization: true });
      }
    } catch {
      // Ignore malformed references without hiding other files.
    }
  }
  // Marker paths must win over Markdown aliases so the inline preview can find its attachment.
  references.push(...[...prose.matchAll(links)].map(match => ({ source: match[1] ?? match[2], visualization: false })));
  return references.filter(({ source, visualization }) => {
    if (/^(https?:|data:|\/\/|\\\\)/i.test(source)) return false;
    try {
      const path = visualization ? source : decodeURIComponent(source.split(/[?#]/)[0]);
      return bitmapExtension.test(path) || Object.hasOwn(deliveryTypes, extname(path).toLowerCase());
    } catch {
      return false;
    }
  });
}

export function replyFileSources(text: string): string[] {
  return [...new Set(replyFileReferences(text).map(file => file.source))];
}

export async function collectReplyFiles(options: {
  store: AttachmentStore;
  projectId: string;
  sessionId: string;
  workspaceDir: string;
  codexSessionId?: string;
  text: string;
  existing?: AttachmentDescriptor[];
  resolvedRoots?: ReplyFileRoots;
}): Promise<AttachmentDescriptor[]> {
  const files: AttachmentDescriptor[] = (options.existing ?? []).filter(file => !file.source);
  const references = replyFileReferences(options.text);
  if (!references.length) return files;
  let resolvedRoots = options.resolvedRoots;
  const getRoots = async () => resolvedRoots ??= await resolveReplyFileRoots(options);
  const existingBySource = new Map<string, AttachmentDescriptor>();
  for (const file of options.existing ?? []) {
    if (file.source && !existingBySource.has(file.source)) existingBySource.set(file.source, file);
  }
  const seenPaths = new Set<string>();
  const addedIds = new Set<string>(files.map(file => file.id));
  for (const { source, visualization } of references) {
    const existing = existingBySource.get(source);
    let path: string;
    try {
      let local = visualization ? source : source.replace(/\\([()\\ ])/g, '$1').split(/[?#]/)[0];
      if (local.startsWith('file:')) {
        const url = new URL(local);
        if (url.hostname && url.hostname !== 'localhost') continue;
        local = fileURLToPath(url);
      } else {
        if (!visualization) local = decodeURIComponent(local);
        if (process.platform === 'win32') local = local.replace(/^\/([a-z]:[\\/])/i, '$1');
        if (/^[a-z][a-z\d+.-]*:/i.test(local) && !/^[a-z]:[\\/]/i.test(local)) continue;
      }
      if (/^[\\/]{2}/.test(local)) continue;
      path = await realpath(resolve(options.workspaceDir, local));
    } catch {
      if (existing && !addedIds.has(existing.id)) {
        files.push(existing);
        addedIds.add(existing.id);
      }
      continue;
    }
    const key = process.platform === 'win32' ? path.toLowerCase() : path;
    if (seenPaths.has(key)) continue;
    if (existing) {
      seenPaths.add(key);
      if (!addedIds.has(existing.id)) {
        files.push(existing);
        addedIds.add(existing.id);
      }
      continue;
    }
    const { roots, uploadRoot, generatedImagesDir, visualizationsDir } = await getRoots();
    const inside = (root: string) => {
      const child = relative(root, path);
      return child !== '' && child !== '..' && !child.startsWith('..' + sep) && !isAbsolute(child);
    };
    // Only this thread's generated outputs may be read outside the workspace.
    const generatedImage = generatedImagesDir && bitmapExtension.test(path)
      && inside(join(generatedImagesDir, options.codexSessionId!));
    const visualizationPath = visualizationsDir ? relative(visualizationsDir, path).split(sep) : [];
    const generatedVisualization = visualization && visualizationsDir && /\.html?$/i.test(path)
      && /^\d{4}$/.test(visualizationPath[0]) && /^\d{2}$/.test(visualizationPath[1])
      && /^\d{2}$/.test(visualizationPath[2]) && visualizationPath[3] === options.codexSessionId
      && visualizationPath.length >= 5;
    if ((!roots.some(inside) && !generatedImage && !generatedVisualization)
      || (inside(uploadRoot) && !inside(roots[1]))
      || (visualizationsDir && inside(visualizationsDir) && !generatedVisualization)
      || (generatedImagesDir && inside(generatedImagesDir) && !generatedImage)) continue;
    seenPaths.add(key);

    const file = await open(path, 'r').catch(() => undefined);
    if (!file) continue;
    try {
      const stat = await file.stat();
      if (!stat.isFile() || stat.size === 0 || stat.size > (visualization ? 1_000_000 : MAX_ATTACHMENT_BYTES)) continue;
      const header = Buffer.allocUnsafe(12);
      const { bytesRead } = await file.read(header, 0, header.length, 0);
      const headerSlice = bytesRead < 12 ? header.subarray(0, bytesRead) : header;
      const mimeType = bitmapExtension.test(path)
        ? imageMimeType(headerSlice)
        : deliveryTypes[extname(path).toLowerCase()];
      if (!mimeType) continue;
      const saved = await options.store.save({
        projectId: options.projectId,
        sessionId: options.sessionId,
        name: basename(path),
        mimeType,
        input: file.createReadStream({ start: 0, autoClose: false }),
      });
      files.push({ ...attachmentDescriptor(saved), source });
      addedIds.add(saved.id);
    } catch {
      // A file removed or changed during collection must not hide other deliveries.
      continue;
    } finally {
      await file.close();
    }
  }
  return files;
}

function imageMimeType(header: Buffer): string | undefined {
  if (header.length >= 8 && header.subarray(0, 8).equals(PNG_SIGNATURE)) return 'image/png';
  if (header.length >= 3 && header[0] === 0xff && header[1] === 0xd8 && header[2] === 0xff) return 'image/jpeg';
  if (header.length >= 6 && /^GIF8[79]a$/.test(header.toString('ascii', 0, 6))) return 'image/gif';
  if (header.length >= 12 && header.toString('ascii', 0, 4) === 'RIFF' && header.toString('ascii', 8, 12) === 'WEBP') return 'image/webp';
  return undefined;
}
