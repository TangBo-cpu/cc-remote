import assert from 'node:assert/strict';
import { spawn, type ChildProcessWithoutNullStreams } from 'node:child_process';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test, { after, before } from 'node:test';
import WebSocket from 'ws';

type RunningDaemon = {
  baseUrl: string;
  child: ChildProcessWithoutNullStreams;
  nonce: string;
  root: string;
};

let daemon: RunningDaemon;
let pairedToken: string | undefined;

before(async () => {
  daemon = await startBusyDaemon();
});

after(async () => {
  daemon.child.kill();
  await Promise.race([
    once(daemon.child, 'exit'),
    new Promise(resolveTimeout => setTimeout(resolveTimeout, 2_000)),
  ]);
  await rm(daemon.root, { recursive: true, force: true, maxRetries: 3, retryDelay: 50 });
});

test('running task recovers across reconnect and stops after the process exits', async () => {
  const { token, sessionId, socket, inbox } = await pairAndConnect();
  const promptId = 'prompt-reconnect-1';
  let activeSocket = socket;
  try {
    activeSocket.send(JSON.stringify({
      type: 'prompt',
      promptId,
      sessionId,
      text: 'hang please',
    }));
    const accepted = await inbox.next(message =>
      message.type === 'prompt_accepted' && message.promptId === promptId, 'accepted');
    assert.equal(typeof accepted.runId, 'string');
    const started = await inbox.next(message => message.type === 'status' && message.running === true, 'running');
    assert.equal(started.runId, accepted.runId);
    assert.equal(typeof started.startedAt, 'number');
    assert.equal(started.stopping, false);

    activeSocket.send(JSON.stringify({
      type: 'prompt',
      sessionId,
      text: 'should be busy',
    }));
    const busy = await inbox.next(message =>
      message.type === 'error' && String(message.message || '').includes('session_busy'), 'busy');
    assert.equal(busy.type, 'error');


    const localControl = JSON.parse(await readFile(join(daemon.root, '.data', 'local-control.json'), 'utf8')) as { token: string };
    const shutdownResponse = await fetch(`${daemon.baseUrl}/api/local/shutdown`, {
      method: 'POST',
      headers: { 'x-cc-remote-local-token': localControl.token },
    });
    assert.equal(shutdownResponse.status, 409);
    assert.deepEqual(await shutdownResponse.json(), { error: 'session_busy' });

    activeSocket.close();
    await once(activeSocket, 'close');

    const reconnected = await connectWithToken(token);
    activeSocket = reconnected.socket;
    const recoveredStatus = await reconnected.inbox.next(message =>
      message.type === 'status' && message.authenticated === true, 'recoveredStatus');
    assert.equal(recoveredStatus.running, true);
    assert.equal(recoveredStatus.stopping, false);
    assert.equal(recoveredStatus.runId, started.runId);
    assert.equal(recoveredStatus.startedAt, started.startedAt);

    const recoveredSnapshot = await reconnected.inbox.next(message =>
      message.type === 'transcript_snapshot', 'recoveredSnapshot');
    assert.equal(recoveredSnapshot.running, true);
    assert.equal(recoveredSnapshot.stopping, false);
    assert.equal(recoveredSnapshot.runId, started.runId);
    assert.equal(recoveredSnapshot.startedAt, started.startedAt);

    activeSocket.send(JSON.stringify({
      type: 'prompt',
      promptId,
      sessionId,
      text: 'hang please',
    }));
    const duplicateAccepted = await reconnected.inbox.next(message =>
      message.type === 'prompt_accepted' && message.promptId === promptId, 'duplicateAccepted');
    assert.equal(duplicateAccepted.runId, started.runId);

    const stopResponse = await fetch(`${daemon.baseUrl}/api/stop`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        Origin: daemon.baseUrl,
      },
    });
    assert.equal(stopResponse.status, 200);
    assert.deepEqual(await stopResponse.json(), { stopped: true });

    const stopping = await reconnected.inbox.next(message =>
      message.type === 'status' && message.stopping === true, 'stopping');
    assert.equal(stopping.running, true);
    assert.equal(stopping.runId, started.runId);
    assert.equal(stopping.startedAt, started.startedAt);

    const stopped = await reconnected.inbox.next(message => message.type === 'stopped', 'stopped');
    assert.equal(stopped.runId, started.runId);
    const finished = await reconnected.inbox.next(message =>
      message.type === 'status' && message.running === false, 'finished');
    assert.equal(finished.stopping, false);
    assert.equal(finished.runId, started.runId);

    const finalStatus = await statusBody(token);
    assert.equal(finalStatus.running, false);
    assert.equal(finalStatus.stopping, false);
  } finally {
    activeSocket.close();
  }
});

test('two Codex sessions stream independently and can be selected, resumed and stopped', async () => {
  const { token, socket, inbox } = await pairAndConnect();
  const { activeProjectId } = await statusBody(token);
  const headers = { Authorization: `Bearer ${token}`, Origin: daemon.baseUrl, 'Content-Type': 'application/json' };
  let reconnected: Awaited<ReturnType<typeof connectWithToken>> | undefined;
  const request = (path: string, options?: RequestInit) => fetch(`${daemon.baseUrl}${path}`, { headers, ...options });
  const create = async () => {
    const response = await request(`/api/projects/${activeProjectId}/sessions`, {
      method: 'POST', body: JSON.stringify({ engine: 'codex' }),
    });
    assert.equal(response.status, 201);
    return (await response.json() as { sessionId: string }).sessionId;
  };
  const send = (message: Record<string, unknown>) => (reconnected?.socket ?? socket).send(JSON.stringify(message));
  const prompt = (sessionId: string, text: string) => send({ type: 'prompt', engine: 'codex', sessionId, text, promptId: text });
  const event = (sessionId: string, type: string, extra: (message: Record<string, unknown>) => boolean = () => true) =>
    (reconnected?.inbox ?? inbox).next(message => message.sessionId === sessionId && message.type === type && extra(message), `${type} ${sessionId}`);
  try {
    const a = await create();
    prompt(a, 'A');
    const startedA = await event(a, 'text', message => message.text === 'A started');
    const b = await create();
    prompt(b, 'B');
    const startedB = await event(b, 'text', message => message.text === 'B started');
    const question = await event(b, 'codex_question');
    const needsAnswer = async () => {
      const catalog = await (await request('/api/projects')).json() as { sessions: { id: string; needsAttention: boolean }[] };
      return catalog.sessions.find(session => session.id === b)?.needsAttention;
    };
    assert.equal(await needsAnswer(), true);
    assert.deepEqual(question, {
      type: 'codex_question', sessionId: b, projectId: activeProjectId, engine: 'codex',
      runId: startedB.runId, questionId: 'question-b', question: '选择哪个方案？',
      questions: [{ title: '选择哪个方案？', options: [{ label: '一' }, { label: '二' }] }],
    });
    assert.notEqual(startedA.runId, startedB.runId);
    prompt(a, 'repeated-A');
    assert.equal((await event(a, 'error')).message, 'session_busy');

    const c = await create();
    prompt(c, 'C');
    assert.equal((await event(c, 'error')).message, 'codex_concurrency_limit');
    const idle = await statusBody(token);
    assert.equal(idle.activeSessionId, c);
    assert.equal(idle.running, false);
    assert.equal((await request('/api/stop', { method: 'POST' })).status, 400);
    assert.equal((await request(`/api/sessions/${a}/archive`, { method: 'POST' })).status, 409);
    assert.equal((await request(`/api/sessions/${b}`, { method: 'DELETE' })).status, 409);

    send({ type: 'select_session', sessionId: a });
    await event(a, 'status', message => message.selection === true && message.runId === startedA.runId);
    socket.close();
    await once(socket, 'close');
    reconnected = await connectWithToken(token);
    const snapshotA = await event(a, 'transcript_snapshot');
    assert.deepEqual(await event(b, 'codex_question'), question);
    assert.equal(snapshotA.runId, startedA.runId);
    assert.equal(snapshotA.running, true);
    send({ type: 'get_transcript', sessionId: b });
    const snapshotB = await event(b, 'transcript_snapshot');
    assert.equal(snapshotB.runId, startedB.runId);
    assert.equal(snapshotB.running, true);
    assert.match(JSON.stringify(snapshotA.messages), /A started/);
    assert.doesNotMatch(JSON.stringify(snapshotA.messages), /B started/);
    assert.match(JSON.stringify(snapshotB.messages), /B started/);
    assert.match(JSON.stringify(snapshotB.messages), /选择哪个方案/);
    assert.doesNotMatch(JSON.stringify(snapshotB.messages), /A started/);

    const answer = { type: 'codex_answer', sessionId: b, runId: startedB.runId,
      questionId: question.questionId, answers: ['用第三个方案'] };
    send({ ...answer, runId: startedA.runId });
    assert.equal((await event(b, 'codex_question_result')).status, 'expired');
    send({ ...answer, answers: ['拒绝'] });
    assert.equal((await event(b, 'codex_question_result')).status, 'failed');
    send(answer);
    assert.equal((await event(b, 'codex_question_result')).status, 'answered');
    send(answer);
    assert.equal((await event(b, 'codex_question_result')).status, 'expired');
    const followup = await event(b, 'codex_question');
    assert.equal(followup.questionId, 'tool-b');
    assert.doesNotMatch(JSON.stringify(followup), /private question|requestId/);
    send({ ...answer, questionId: 'tool-b' });
    assert.equal((await event(b, 'codex_question_result')).status, 'failed');
    send({ ...answer, questionId: 'tool-b', answers: ['蓝色', 'private answer'] });
    assert.equal((await event(b, 'codex_question_result')).status, 'answered');
    await event(b, 'text', message => message.text === '已收到两项回答');
    send({ type: 'get_transcript', sessionId: b });
    const answered = await event(b, 'transcript_snapshot', m => JSON.stringify(m.messages).includes('已收到两项回答'));
    assert.match(JSON.stringify(answered.messages), /用第三个方案/);
    assert.doesNotMatch(JSON.stringify(answered.messages), /private answer/);
    assert.equal(answered.running, true);
    assert.equal((await event(b, 'codex_question')).questionId, 'auto-b');
    assert.equal((await event(b, 'codex_question_result', m => m.questionId === 'auto-b')).status, 'expired');
    assert.equal(await needsAnswer(), false);
    const observer = await connectWithToken(token);
    try {
      const first = await observer.inbox.next(m => m.type === 'codex_question' || m.type === 'commands', 'question replay');
      assert.equal(first.type, 'commands');
    } finally {
      observer.socket.close();
    }

    const staleStop = await request(`/api/stop?sessionId=${a}&runId=${startedB.runId}`, { method: 'POST' });
    assert.deepEqual(await staleStop.json(), { stopped: false });
    send({ type: 'select_session', sessionId: b });
    await event(b, 'status', message => message.selection === true && message.runId === startedB.runId);
    send({ type: 'stop', sessionId: a, runId: startedA.runId });
    assert.equal((await event(a, 'stopped')).runId, startedA.runId);
    await writeFile(join(daemon.root, 'B.finish'), '', 'utf8');
    assert.equal((await event(b, 'text', message => message.text === ' B finished')).runId, startedB.runId);
    assert.equal((await event(b, 'done')).exitCode, 0);
    send({ type: 'get_transcript', sessionId: b });
    const completed = await event(b, 'transcript_snapshot', m => !m.running);
    assert.match(JSON.stringify(completed.messages), /B started B finished/);
    const catalog = await (await request('/api/projects')).json() as { sessions: Array<{ id: string; title: string; running: boolean }> };
    assert.equal(catalog.sessions.find(session => session.id === a)?.title, 'A');
    assert.equal(catalog.sessions.find(session => session.id === b)?.title, 'B');
    assert.equal(catalog.sessions.some(session => session.running), false);
  } finally {
    reconnected?.socket.close();
    socket.close();
  }
});

async function pairAndConnect(): Promise<{
  token: string;
  sessionId: string;
  socket: WebSocket;
  inbox: WsInbox;
}> {
  if (!pairedToken) {
    const pairResponse = await fetch(`${daemon.baseUrl}/api/pair`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Origin: daemon.baseUrl,
      },
      body: JSON.stringify({ nonce: daemon.nonce }),
    });
    assert.equal(pairResponse.status, 200);
    pairedToken = (await pairResponse.json() as { token: string }).token;
  }
  const token = pairedToken;
  const status = await statusBody(token);
  const { socket, inbox } = await connectWithToken(token);
  return { token, sessionId: status.activeSessionId, socket, inbox };
}

async function connectWithToken(token: string): Promise<{
  socket: WebSocket;
  inbox: WsInbox;
}> {
  const socket = new WebSocket(daemon.baseUrl.replace('http:', 'ws:') + '/ws', {
    headers: { Origin: daemon.baseUrl },
  });
  const inbox = new WsInbox(socket);
  await once(socket, 'open');
  socket.send(JSON.stringify({ type: 'auth', token }));
  return { socket, inbox };
}

async function statusBody(token: string): Promise<{
  activeSessionId: string;
  activeProjectId: string;
  running: boolean;
  stopping: boolean;
}> {
  const response = await fetch(`${daemon.baseUrl}/api/status`, {
    headers: { Authorization: `Bearer ${token}` },
  });
  assert.equal(response.status, 200);
  return await response.json() as {
    activeSessionId: string;
    activeProjectId: string;
    running: boolean;
    stopping: boolean;
  };
}

async function startBusyDaemon(): Promise<RunningDaemon> {
  const root = await mkdtemp(join(tmpdir(), 'cc-remote-daemon-busy-'));
  await writeFile(join(root, 'README.md'), '# fixture\n', 'utf8');
  const port = await findFreePort();
  const baseUrl = `http://127.0.0.1:${port}`;
  const daemonPath = resolve('src/daemon.ts');
  const codexFixture = resolve('tests/fixtures/fakeCodex.mjs');
  const tsxImport = import.meta.resolve('tsx');
  const child = spawn(process.execPath, ['--import', tsxImport, daemonPath], {
    cwd: root,
    env: {
      ...process.env,
      HOST: '127.0.0.1',
      PORT: String(port),
      PUBLIC_ORIGIN: baseUrl,
      WORKSPACE_DIR: root,
      CODEX_BIN: process.execPath,
      CODEX_ARGS: `${codexFixture}|--fake-mode=parallel`,
      DEVICE_NAME: 'busy-host',
    },
    stdio: ['pipe', 'pipe', 'pipe'],
    windowsHide: true,
  });

  let stdout = '';
  let stderr = '';
  child.stdout.on('data', chunk => {
    stdout += chunk.toString('utf8');
  });
  child.stderr.on('data', chunk => {
    stderr += chunk.toString('utf8');
  });

  const deadline = Date.now() + 10_000;
  while (Date.now() < deadline) {
    const payloadLine = stdout
      .split(/\r?\n/)
      .find(line => line.startsWith('{"type":"cc-remote-pair"'));
    if (payloadLine) {
      const payload = JSON.parse(payloadLine) as { nonce: string };
      return { baseUrl, child, nonce: payload.nonce, root };
    }
    if (child.exitCode !== null) {
      throw new Error(`daemon exited early (${child.exitCode}): ${stderr || stdout}`);
    }
    await new Promise(resolveTimeout => setTimeout(resolveTimeout, 25));
  }

  child.kill();
  throw new Error(`daemon did not start in time: ${stderr || stdout}`);
}

async function findFreePort(): Promise<number> {
  const server = createServer();
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const address = server.address();
  if (!address || typeof address === 'string') throw new Error('free_port_not_found');
  const port = address.port;
  server.close();
  await once(server, 'close');
  return port;
}

class WsInbox {
  private readonly queue: Record<string, unknown>[] = [];
  private readonly waiters: Array<{
    predicate: (message: Record<string, unknown>) => boolean;
    resolve: (message: Record<string, unknown>) => void;
    reject: (error: Error) => void;
    timer: NodeJS.Timeout;
  }> = [];

  constructor(private readonly socket: WebSocket) {
    socket.on('message', data => {
      const message = JSON.parse(data.toString()) as Record<string, unknown>;
      const index = this.waiters.findIndex(waiter => waiter.predicate(message));
      if (index >= 0) {
        const [waiter] = this.waiters.splice(index, 1);
        clearTimeout(waiter.timer);
        waiter.resolve(message);
        return;
      }
      this.queue.push(message);
    });
    socket.on('close', () => {
      for (const waiter of this.waiters.splice(0)) {
        clearTimeout(waiter.timer);
        waiter.reject(new Error('websocket_closed_before_message'));
      }
    });
  }

  next(predicate: (message: Record<string, unknown>) => boolean, label = 'unlabeled'): Promise<Record<string, unknown>> {
    const queuedIndex = this.queue.findIndex(predicate);
    if (queuedIndex >= 0) {
      const [message] = this.queue.splice(queuedIndex, 1);
      return Promise.resolve(message);
    }
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const index = this.waiters.findIndex(item => item.timer === timer);
        if (index >= 0) this.waiters.splice(index, 1);
        reject(new Error(`websocket_message_timeout label=${label} queue=[${this.queue.map(message => String(message.type) + (message.running !== undefined ? `:${message.running}:${message.stopping}` : '')).join(',')}]`));
      }, 15_000);
      this.waiters.push({ predicate, resolve, reject, timer });
    });
  }
}
