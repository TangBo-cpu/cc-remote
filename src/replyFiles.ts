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
const INLINE_CODE_RE = /(`+)[^\n]*?\1/g;
const MARKDOWN_LINK_RE = /!?\[[^\]\r\n]*\]\(\s*(?:<([^>\r\n]+)>|((?:\\.|[^()\s\\]|\([^()\r\n]*\))+))(?:\s+(?:"[^"\r\n]*"|'[^'\r\n]*'))?\s*\)/g;
const VISUALIZE_MARKER_RE = /visualize([^]*)/g;
const HTML_EXTENSION_RE = /\.html?$/i;
const EXTERNAL_SCHEME_RE = /^(?:https?:|data:|\/\/|\\\\)/i;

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

function stripFencedCodeBlocks(text: string): string {
  if (!text.includes('```') && !text.includes('~~~')) return text;
  let fenceChar = 0;
  let fenceLen = 0;
  let out = '';
  let keptStart = 0;
  let start = 0;
  const len = text.length;
  while (start < len) {
    let end = text.indexOf('\n', start);
    const nextStart = end < 0 ? len : end + 1;
    if (end < 0) end = len;
    const lineEnd = end > start && text.charCodeAt(end - 1) === 13 ? end - 1 : end;
    // Count up to 3 leading spaces without allocating substrings for normal lines.
    let pos = start;
    while (pos < lineEnd && pos - start < 3 && text.charCodeAt(pos) === 32) pos += 1;
    const ch = pos < lineEnd ? text.charCodeAt(pos) : 0;
    let isFence = false;
    let runLen = 0;
    if (ch === 96 || ch === 126) { // '`' or '~'
      let runEnd = pos;
      while (runEnd < lineEnd && text.charCodeAt(runEnd) === ch) runEnd += 1;
      runLen = runEnd - pos;
      if (runLen >= 3) {
        if (fenceLen === 0) {
          isFence = true;
        } else if (ch === fenceChar && runLen >= fenceLen) {
          let trailingWhitespace = true;
          for (let k = runEnd; k < lineEnd; k += 1) {
            const code = text.charCodeAt(k);
            if (code !== 32 && code !== 9) { trailingWhitespace = false; break; }
          }
          if (trailingWhitespace) isFence = true;
        }
      }
    }
    if (isFence) {
      if (fenceLen === 0) {
        if (start > keptStart) out += text.slice(keptStart, start);
        fenceChar = ch;
        fenceLen = runLen;
      } else {
        fenceChar = 0;
        fenceLen = 0;
        keptStart = nextStart;
      }
    }
    start = nextStart;
  }
  if (fenceLen === 0 && keptStart < len) {
    out += keptStart === 0 ? text : text.slice(keptStart);
  }
  return out;
}

function isDeliverableReference(source: string, visualization: boolean): boolean {
  if (EXTERNAL_SCHEME_RE.test(source)) return false;
  try {
    let raw = source;
    if (!visualization) {
      const q = raw.indexOf('?');
      const h = raw.indexOf('#');
      const cut = q >= 0 && h >= 0 ? Math.min(q, h) : q >= 0 ? q : h;
      if (cut >= 0) raw = raw.slice(0, cut);
      if (raw.includes('%')) raw = decodeURIComponent(raw);
    }
    return bitmapExtension.test(raw) || Object.hasOwn(deliveryTypes, extname(raw).toLowerCase());
  } catch {
    return false;
  }
}

function replyFileReferences(text: string): Array<{ source: string; visualization: boolean }> {
  const hasLinks = text.includes('](');
  const hasVisualize = text.includes('visualize');
  if (!hasLinks && !hasVisualize) return [];
  let prose = stripFencedCodeBlocks(text);
  if (prose.includes('`')) prose = prose.replace(INLINE_CODE_RE, '');
  const references: Array<{ source: string; visualization: boolean }> = [];
  if (hasVisualize) {
    VISUALIZE_MARKER_RE.lastIndex = 0;
    for (let match = VISUALIZE_MARKER_RE.exec(prose); match !== null; match = VISUALIZE_MARKER_RE.exec(prose)) {
      try {
        const value: unknown = JSON.parse(match[1]);
        if (value && typeof value === 'object' && 'path' in value
          && typeof value.path === 'string' && HTML_EXTENSION_RE.test(value.path)
          && isDeliverableReference(value.path, true)) {
          references.push({ source: value.path, visualization: true });
        }
      } catch {
        // Ignore malformed references without hiding other files.
      }
    }
  }
  if (hasLinks) {
    // Marker paths must win over Markdown aliases so the inline preview can find its attachment.
    MARKDOWN_LINK_RE.lastIndex = 0;
    for (let match = MARKDOWN_LINK_RE.exec(prose); match !== null; match = MARKDOWN_LINK_RE.exec(prose)) {
      const source = match[1] ?? match[2];
      if (isDeliverableReference(source, false)) {
        references.push({ source, visualization: false });
      }
    }
  }
  return references;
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
