/*
  Draws scene.html as pictures, with a browser that has no window.

      node design/home-clip/render.mjs path/to/chrome folder            all of it, 30 a second
      node design/home-clip/render.mjs path/to/chrome folder 0.5 2 7.6  only these seconds

  Needs Node 22 or newer, any Chrome or Edge, and the internet for the 3D library.
  To look at the clip while changing it, open scene.html#play from a small web server.
*/
import { spawn } from 'node:child_process';
import { createReadStream, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join, normalize, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const FPS = 30;
const [chrome, folder, ...seconds] = process.argv.slice(2);
const root = fileURLToPath(new URL('../../', import.meta.url));
const types = { html: 'text/html; charset=utf-8', ttf: 'font/ttf' };

// Only the scene and the fonts, and only for this computer.
const server = createServer((req, res) => {
  const path = normalize(join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname)));
  const type = types[path.split('.').pop()];
  if (!type || !(path + sep).startsWith(root)) return res.writeHead(404).end();
  createReadStream(path).on('error', () => res.writeHead(404).end()).once('open', () => res.setHeader('Content-Type', type)).pipe(res);
});
await new Promise(done => server.listen(0, '127.0.0.1', done));

const profile = mkdtempSync(join(tmpdir(), 'scandoc-clip-'));
const browser = spawn(chrome, ['--headless', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--no-first-run',
  '--ignore-gpu-blocklist', '--enable-unsafe-swiftshader', '--window-size=960,540', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
try {
  const address = await new Promise((done, fail) => {
    let said = '';
    browser.stderr.on('data', d => { const found = (said += d).match(/ws:\/\/([^/\s]+)\//); if (found) done(found[1]); });
    browser.on('exit', () => fail(Error('The browser stopped.\n' + said)));
    setTimeout(() => fail(Error('The browser did not start.\n' + said)), 30000).unref();
  });
  const page = (await (await fetch(`http://${address}/json`)).json()).find(t => t.type === 'page');
  const socket = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise(done => socket.addEventListener('open', done));
  const waiting = new Map();
  let last = 0;
  socket.addEventListener('message', ({ data }) => {
    const m = JSON.parse(data);
    if (m.method === 'Runtime.exceptionThrown') console.error(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    if (m.method === 'Runtime.consoleAPICalled') console.error(...m.params.args.map(a => a.value ?? a.description));
    waiting.get(m.id)?.(m);
    waiting.delete(m.id);
  });
  const call = (method, params = {}) => new Promise(done => { waiting.set(++last, done); socket.send(JSON.stringify({ id: last, method, params })); });
  const js = async expression => {
    const { result } = await call('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
    if (result.exceptionDetails) throw Error(result.exceptionDetails.exception?.description ?? result.exceptionDetails.text);
    return result.result.value;
  };
  await call('Runtime.enable');
  await call('Page.navigate', { url: `http://127.0.0.1:${server.address().port}/design/home-clip/scene.html` });
  for (let i = 0; !(await js('window.ready')); i++) {
    if (i > 200) throw Error('The scene did not start.');
    await new Promise(done => setTimeout(done, 200));
  }
  const times = seconds.length ? seconds.map(Number) : Array.from({ length: Math.round((await js('length_')) * FPS) }, (_, i) => i / FPS);
  console.log(await js('window.ready'), '-', times.length, 'pictures');
  mkdirSync(folder, { recursive: true });
  const start = Date.now();
  for (const [i, t] of times.entries()) {
    writeFileSync(join(folder, String(i).padStart(4, '0') + '.png'), Buffer.from(await js(`picture(${t})`), 'base64'));
  }
  console.log(((Date.now() - start) / 1000).toFixed(0), 'seconds');
  socket.close();
} finally {
  server.close();
  const over = new Promise(done => browser.once('exit', done));
  browser.kill();
  await over;
  rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 300 });
}
process.exit(0);
