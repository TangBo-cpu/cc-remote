// With a visualization open in the Android debug app, forward its WebView socket:
// adb forward tcp:9222 localabstract:webview_devtools_remote_<app-pid>
// node tool/verify_visualization.mjs
import assert from 'node:assert/strict';
import { once } from 'node:events';
import WebSocket from 'ws';

const pages = await (await fetch('http://127.0.0.1:9222/json/list')).json();
const page = pages.find(p => p.url === 'https://visualization.invalid/');
assert.ok(page, 'Android WebView failed to load the local visualization document');
const socket = new WebSocket(page.webSocketDebuggerUrl);
try {
  await once(socket, 'open');
  const reply = once(socket, 'message', { signal: AbortSignal.timeout(5000) });
  socket.send(JSON.stringify({
    id: 1, method: 'Runtime.evaluate', params: {
      expression: `(() => {
        const frame = document.querySelector('iframe#codex-visualization');
        return !!frame?.srcdoc && frame.clientHeight > 0 &&
          frame.sandbox.value === 'allow-scripts' && frame.contentDocument === null;
      })()`,
    },
  }));
  const [data] = await reply;
  assert.equal(JSON.parse(data).result?.result?.value, true, 'Expected a visible, isolated preview frame');
  console.log('Android visualization loaded in a sandboxed frame.');
} finally {
  socket.close();
}
