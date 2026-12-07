type ServerMessage = { sessionId?: string; runId?: string } & (
  | { type: 'status'; running: boolean; hasClaudeSessionId: boolean; hasEngineSessionId?: boolean; engine?: string; selection?: boolean }
  | { type: 'transcript_snapshot'; messages: Array<{ role: 'user' | 'assistant' | 'system' | 'activity'; text: string; messageId?: string }> }
  | { type: 'text'; text: string; messageId?: string; replace?: boolean }
  | { type: 'done'; exitCode: number | null; claudeSessionId?: string }
  | { type: 'stopped' }
  | { type: 'error'; message: string }
  | { type: 'claude_event'; event: unknown });

const statusEl = mustGet('status');
const transcriptEl = mustGet('transcript');
const form = mustGet('prompt-form') as HTMLFormElement;
const promptEl = mustGet('prompt') as HTMLTextAreaElement;
const sendButton = mustGet('send') as HTMLButtonElement;
const stopButton = mustGet('stop') as HTMLButtonElement;
const logoutButton = mustGet('logout') as HTMLButtonElement;
const TOKEN_KEY = 'cc_remote_token';

let ws: WebSocket | undefined;
let running = false;
let sessionId: string | undefined;
let runId: string | undefined;
let assistantBubble: HTMLElement | undefined;
const assistantMessages = new Map<string, HTMLElement>();
const bubbleTextCache = new WeakMap<HTMLElement, string>();
let scrollScheduled = false;

void boot();

form.addEventListener('submit', event => {
  event.preventDefault();
  const text = promptEl.value.trim();
  if (!text || !sessionId || !ws || ws.readyState !== WebSocket.OPEN || running) return;
  appendBubble('user', text);
  promptEl.value = '';
  assistantBubble = undefined;
  assistantMessages.clear();
  ws.send(JSON.stringify({ type: 'prompt', text, sessionId }));
});

stopButton.addEventListener('click', () => {
  if (!sessionId || !runId) return;
  if (ws && ws.readyState === WebSocket.OPEN) {
    ws.send(JSON.stringify({ type: 'stop', sessionId, runId }));
  } else {
    void fetch(`/api/stop?${new URLSearchParams({ sessionId, runId })}`, {
      method: 'POST',
      credentials: 'same-origin',
      headers: authHeaders(),
    });
  }
});

logoutButton.addEventListener('click', async () => {
  await fetch('/api/logout', {
    method: 'POST',
    credentials: 'same-origin',
    headers: authHeaders(),
  });
  localStorage.removeItem(TOKEN_KEY);
  location.reload();
});

promptEl.addEventListener('keydown', event => {
  if ((event.metaKey || event.ctrlKey) && event.key === 'Enter') form.requestSubmit();
});

async function boot(): Promise<void> {
  if ('serviceWorker' in navigator) void navigator.serviceWorker.register('/sw.js');

  if (location.pathname === '/pair') {
    await pairFromHash();
    return;
  }

  const ok = await refreshStatus();
  if (ok) connect();
}

async function pairFromHash(): Promise<void> {
  const nonce = nonceFromHash();
  if (!nonce) {
    setStatus('配对链接缺少验证码');
    return;
  }

  setStatus('正在配对…');
  const res = await fetch('/api/pair', {
    method: 'POST',
    credentials: 'same-origin',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ nonce }),
  });

  if (!res.ok) {
    setStatus('配对失败，二维码可能已过期');
    return;
  }

  const data = await res.json() as { token?: string };
  if (!data.token) {
    setStatus('配对失败，服务端没有返回 token');
    return;
  }

  localStorage.setItem(TOKEN_KEY, data.token);
  history.replaceState(null, '', '/');
  appendBubble('system', '配对成功');
  connect();
}

async function refreshStatus(): Promise<boolean> {
  const res = await fetch('/api/status', {
    credentials: 'same-origin',
    cache: 'no-store',
    headers: authHeaders(),
  });
  if (res.status === 401) {
    localStorage.removeItem(TOKEN_KEY);
    setStatus('未配对：请扫描 daemon 终端里的二维码');
    setControls(false);
    return false;
  }
  if (!res.ok) {
    setStatus('状态读取失败');
    setControls(false);
    return false;
  }
  const data = await res.json() as {
    activeSessionId: string; runId?: string; running: boolean; hasEngineSessionId?: boolean;
    hasClaudeSessionId: boolean; engine?: string;
  };
  sessionId = data.activeSessionId;
  runId = data.runId;
  applyStatus(data.running, data.hasEngineSessionId ?? data.hasClaudeSessionId, data.engine);
  return true;
}

function connect(): void {
  const token = localStorage.getItem(TOKEN_KEY);
  if (!token) {
    setStatus('未配对：请扫描 daemon 终端里的二维码');
    setControls(false);
    return;
  }

  const scheme = location.protocol === 'https:' ? 'wss:' : 'ws:';
  ws = new WebSocket(`${scheme}//${location.host}/ws`);
  setStatus('正在连接…');

  ws.addEventListener('open', () => {
    setStatus('正在鉴权…');
    ws?.send(JSON.stringify({ type: 'auth', token }));
  });
  ws.addEventListener('close', event => {
    if (event.code === 1008) {
      localStorage.removeItem(TOKEN_KEY);
      setStatus('授权已失效，请重新配对');
      setControls(false);
      return;
    }
    setStatus('连接已断开，3 秒后重连');
    setControls(false);
    setTimeout(connect, 3_000);
  });
  ws.addEventListener('message', event => handleServerMessage(JSON.parse(event.data) as ServerMessage));
}

function handleServerMessage(message: ServerMessage): void {
  if (message.type === 'status') {
    if (message.selection || !sessionId) sessionId = message.sessionId;
    if (message.sessionId !== sessionId) return;
    runId = message.running ? message.runId : undefined;
    applyStatus(message.running, message.hasEngineSessionId ?? message.hasClaudeSessionId, message.engine);
    return;
  }
  if (message.sessionId !== sessionId) return;
  if (message.type === 'transcript_snapshot') {
    transcriptEl.replaceChildren();
    assistantBubble = undefined;
    assistantMessages.clear();
    const fragment = typeof document.createDocumentFragment === 'function'
      ? document.createDocumentFragment()
      : undefined;
    for (const { role, text, messageId } of message.messages) {
      if (role === 'activity') continue;
      const bubble = createBubble(role, text);
      if (fragment) fragment.append(bubble);
      else transcriptEl.append(bubble);
      assistantBubble = role === 'assistant' ? bubble : undefined;
      if (role === 'assistant' && messageId) assistantMessages.set(messageId, bubble);
    }
    if (fragment) transcriptEl.append(fragment);
    scrollToBottom();
    return;
  }
  if (message.runId && runId && message.runId !== runId) return;
  if (message.type === 'text') {
    appendAssistantText(message.text, message.messageId, message.replace);
    return;
  }
  if (message.type === 'done') {
    running = false;
    assistantBubble = undefined;
    assistantMessages.clear();
    appendBubble('system', `完成，退出码 ${message.exitCode ?? 'unknown'}`);
    setControls(true);
    return;
  }
  if (message.type === 'stopped') {
    running = false;
    assistantBubble = undefined;
    assistantMessages.clear();
    appendBubble('system', '已停止');
    setControls(true);
    return;
  }
  if (message.type === 'error') {
    appendBubble('system', `错误：${message.message}`);
  }
}

function applyStatus(isRunning: boolean, hasSession: boolean, engine?: string): void {
  running = isRunning;
  setStatus(`${isRunning ? `${engine === 'codex' ? 'Codex' : 'Claude'} 正在运行` : '已连接'} · ${hasSession ? '已续接会话' : '新会话'}`);
  setControls(true);
}

function setControls(connected: boolean): void {
  promptEl.disabled = !connected || running;
  sendButton.disabled = !connected || running;
  stopButton.disabled = !connected || !running;
}

function nonceFromHash(): string {
  const raw = decodeURIComponent(location.hash.slice(1)).trim();
  if (!raw) return '';
  try {
    const parsed = JSON.parse(raw) as { nonce?: unknown };
    return typeof parsed.nonce === 'string' ? parsed.nonce.trim() : raw;
  } catch {
    return raw;
  }
}

function authHeaders(): Record<string, string> {
  const token = localStorage.getItem(TOKEN_KEY);
  return token ? { Authorization: `Bearer ${token}` } : {};
}

function appendAssistantText(text: string, messageId?: string, replace = false): void {
  const bubble = (messageId ? assistantMessages.get(messageId) : assistantBubble)
    ?? appendBubble('assistant', '');
  if (messageId) assistantMessages.set(messageId, bubble);
  assistantBubble = bubble;
  const nextText = replace ? text : (bubbleTextCache.get(bubble) ?? bubble.textContent ?? '') + text;
  bubbleTextCache.set(bubble, nextText);
  bubble.textContent = nextText;
  scrollToBottom();
}

function createBubble(kind: 'user' | 'assistant' | 'system', text: string): HTMLElement {
  const el = document.createElement('div');
  el.className = `bubble ${kind}`;
  el.textContent = text;
  bubbleTextCache.set(el, text);
  return el;
}

function appendBubble(kind: 'user' | 'assistant' | 'system', text: string): HTMLElement {
  const el = createBubble(kind, text);
  transcriptEl.append(el);
  scrollToBottom();
  return el;
}

function setStatus(text: string): void {
  statusEl.textContent = text;
}

function scrollToBottom(): void {
  if (typeof requestAnimationFrame !== 'function') {
    transcriptEl.scrollTop = transcriptEl.scrollHeight;
    return;
  }
  if (scrollScheduled) return;
  scrollScheduled = true;
  requestAnimationFrame(() => {
    scrollScheduled = false;
    transcriptEl.scrollTop = transcriptEl.scrollHeight;
  });
}

function mustGet(id: string): HTMLElement {
  const el = document.getElementById(id);
  if (!el) throw new Error(`Missing #${id}`);
  return el;
}
