// Host-only API/boundary regression test; NOT a validation of Harmony NetStack or an installed app.
// Uses TypeScript provided by the local Harmony tools, and an in-memory event recorder (no sockets).
import { mkdirSync, mkdtempSync, writeFileSync, readFileSync, rmSync, existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import vm from 'node:vm';

const repo = resolve(dirname(fileURLToPath(import.meta.url)), '../../..');
const project = join(repo, 'packages/happy-harmony');
// Prefer the SDK discovered in this worktree; override for a newly installed command-line-tools root.
const sdk = process.env.HARMONY_SDK_ROOT || join(repo, '.context/harmony-sdk/cli/command-line-tools/sdk/default/openharmony/ets');
const tscPath = process.env.HARMONY_TSC || join(repo, '.context/harmony-sdk/cli/command-line-tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
assert.ok(existsSync(tscPath), 'Set HARMONY_TSC to local SDK TypeScript.');
assert.ok(existsSync(join(sdk, 'kits/@kit.NetworkKit.d.ts')), 'Set HARMONY_SDK_ROOT to an installed SDK ets directory.');
const ts = createRequire(import.meta.url)(tscPath);

let passed = 0;
async function caseTest(name, callback) { await callback(); passed++; process.stdout.write(`ok ${passed} - ${name}\n`); }
const assertReply = (actual, status, body) => { assert.equal(actual.status, status, JSON.stringify(actual)); assert.equal(actual.body, body, JSON.stringify(actual)); };
function nativeMocks() {
  const options = { http: [], ws: [], close: [] };
  const deferred = () => { let settle; let fail; const promise = new Promise((res, rej) => { settle = res; fail = rej; }); return { promise, settle, fail }; };
  function Http(i) {
    this.i = i; this.events = new Map(); this.disposed = false; this.result = deferred(); options.http.push(this);
    this.on = (k, f) => { this.events.set(k, f); };
    this.off = (k, f) => { if (this.events.get(k) === f) this.events.delete(k); };
    this.requestInStream = (...args) => { this.result.args = args; return this.result.promise; };
    this.destroy = () => { this.disposed = true; };
  }
  class Ws {
    constructor(i) { this.i = i; this.events = new Map(); this.sent = []; this.connectResult = deferred(); this.sendResult = []; this.closeResult = deferred(); this.closed = false; this.connectAttempts = 0; options.ws.push(this); }
    on(k, f) { this.events.set(k, f); }
    off(k, f) { if (this.events.get(k) === f) this.events.delete(k); }
    connect(url, opts) { this.connectAttempts++; this.url = url; this.opts = opts; return this.connectResult.promise; }
    send(text) { const d = deferred(); this.sent.push(text); this.sendResult.push(d); return d.promise; }
    close(opts) { this.closed = true; options.close.push(opts); return this.closeResult.promise; }
    signal(k, ...args) { return this.events.get(k)?.(...args); }
  }
  let next = 0;
  const net = { http: { RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 0, OBJECT: 1, ARRAY_BUFFER: 2 }, createHttp: () => { const task = new Http(next++); if (options.http[options.http.length - 1] !== task) options.http.push(task); return task; } }, webSocket: { createWebSocket: () => new Ws(next++) } };
  return { options, net };
}
const testing = { skipLibCheck: true, strict: true, noImplicitAny: true, noEmit: true, types: [], target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.ES2020, moduleResolution: ts.ModuleResolutionKind.NodeJs, lib: ['lib.es2020.d.ts', 'lib.dom.d.ts'], baseUrl: sdk };
const inputs = [join(sdk, 'kits/@kit.NetworkKit.d.ts'), join(sdk, 'kits/@kit.ArkTS.d.ts'), join(sdk, 'kits/@kit.BasicServicesKit.d.ts'), join(project, 'entry/src/main/ets/service/Boundaries.ets'), join(project, 'entry/src/main/ets/api/NativeHttpTransport.ets'), join(project, 'entry/src/main/ets/api/NativeWebSocketTransport.ets'), join(project, 'entry/src/main/ets/service/NativePlatformAdapters.ets')];
const program = ts.createProgram(inputs, testing);
// Compiler host validates the Harmony declarations used by our strict, JS-emitted units (no sandbox executables).
const own = [join(project, 'entry/src/main/ets/service/Boundaries.ets'), ...inputs.slice(4)].map(filename => ts.createSourceFile(filename, readFileSync(filename, 'utf8'), ts.ScriptTarget.Latest, true));
const allErrors = program.getSemanticDiagnostics().concat(program.getSyntacticDiagnostics());
assert.deepEqual(allErrors.map(d => `${d.file?.fileName || '<global>'}: ${ts.flattenDiagnosticMessageText(d.messageText, '\n')}`), [], 'Strict check on native sources');

mkdirSync(join(repo, '.context'), { recursive: true });
const scratch = mkdtempSync(join(repo, '.context', 'native-network-host-test-'));
const out = join(scratch, 'out');

try {
  const emitOptions = { ...testing, noEmit: false, outDir: out, module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2019, lib: undefined };
  for (const file of own.filter(f => ['Boundaries.ets', 'NativeHttpTransport.ets', 'NativeWebSocketTransport.ets', 'NativePlatformAdapters.ets'].includes(f.fileName.split('/').at(-1)))) {
    const from = file.fileName;
    const relative = from.slice(from.indexOf('entry/'), -'.ets'.length) + '.js';
    const result = ts.transpileModule(readFileSync(from, 'utf8'), { fileName: from, compilerOptions: emitOptions, reportDiagnostics: true });
    const syntaxErrors = (result.diagnostics || []).filter(d => d.category === ts.DiagnosticCategory.Error);
    assert.deepEqual(syntaxErrors.map(d => ts.flattenDiagnosticMessageText(d.messageText, '\n')), [], relative);
    const target = join(out, relative);
    mkdirSync(dirname(target), { recursive: true });
    writeFileSync(target, result.outputText);
    writeFileSync(join(dirname(target), 'package.json'), '{"type":"commonjs"}');
  }
  const clock = { now: 1700000000000, random: 0.71, set: new Map(), next: 0 };
  // Use the host realm so ArrayBuffer payloads constructed by tests match native Uint8Array's realm.
  const sandbox = { Date: { now: () => clock.now }, Uint8Array, ArrayBuffer,
    setTimeout: (cb, delay) => { const id = ++clock.next; clock.set.set(id, { cb, delay }); return id; }, clearTimeout: (id) => clock.set.delete(id) };
  function load(file, mocks, imports = new Map(), cache = new Map()) {
    if (cache.has(file)) return cache.get(file).exports;
    const module = { exports: {} }; cache.set(file, module);
    const realm = vm.createContext(Object.assign({ exports: module.exports, module }, sandbox));
    realm.require = (s) => {
      if (s === '@kit.NetworkKit') return mocks.net;
      if (imports.has(s)) return imports.get(s);
      if (imports.has(s + '.js')) return imports.get(s + '.js');
      if (s.startsWith('./') || s.startsWith('../')) return load(join(dirname(file), s + '.js'), mocks, imports, cache);
      throw Error(`Unexpected import ${s}`);
    };
    new vm.Script(readFileSync(join(out, file), 'utf8'), { filename: file }).runInContext(realm, { timeout: 2000 });
    return module.exports;
  }
  const kit = {
    arkTs: { util: { TextDecoder: { create: (encoding, opts) => { assert.equal(encoding, 'utf-8'); assert.equal(opts.fatal, true); const decoder = new TextDecoder('utf-8', { fatal: true }); return { decodeToString: (bytes, options) => decoder.decode(bytes, options) }; } } } },
    basic: { BusinessError: class extends Error {} }
  };
const resolveImport = (file, mocks, imports = []) => load(file, mocks, new Map([['@kit.ArkTS', kit.arkTs], ['@kit.BasicServicesKit', kit.basic], ...imports.map(([s, v]) => [s.replace(/\.js$/, ''), v])]));
  // Load the real declarations once, but give every adapter its own mock dependencies and module cache.
  const readHttp = (file = 'entry/src/main/ets/api/NativeHttpTransport.js') => {
    const m = nativeMocks();
    return [resolveImport(file, m), m];
  };
  const readWs = (file = 'entry/src/main/ets/api/NativeWebSocketTransport.js') => { const m = nativeMocks(); return [resolveImport(file, m), m]; };
  const readServices = (mocks, imports) => resolveImport('entry/src/main/ets/service/NativePlatformAdapters.js', mocks, imports);

  await caseTest('HTTP waits for both dataEnd and response code', async () => {
    const [mod, m] = readHttp();
    const response = new mod.NativeHttpTransport().request('POST', 'https://example.invalid/a', new Map([['X-Test', 'value']]), 'raw', 12000);
    const task = m.options.http[0];
    assert.equal(task.events.size, 2); assert.equal(task.disposed, false);
    const [url, req] = task.result.args;
    assert.equal(url, 'https://example.invalid/a');
    assert.equal(req.method, 'POST');
    assert.equal(req.header['X-Test'], 'value'); assert.equal(req.extraData, 'raw');
    assert.equal(req.connectTimeout, 12000); assert.equal(req.readTimeout, 12000); assert.equal(req.usingCache, false);
    task.events.get('dataReceive')(new Uint8Array([0x7b, 0x7d]).buffer); task.events.get('dataEnd')();
    await Promise.resolve(); assert.equal(task.disposed, false);
    task.result.settle(502);
    assertReply(await response, 502, '{}');
    assert.equal(task.disposed, true); assert.equal(task.events.size, 0); assert.equal(clock.set.size, 0);
  });
  await caseTest('HTTP concatenates UTF-8 across chunks and allows the final response before stream end', async () => {
    const [mod, m] = readHttp();
    const result = new mod.NativeHttpTransport().request('GET', 'https://example.invalid/', new Map());
    const task = m.options.http[0];
    task.result.settle(200); task.events.get('dataReceive')(new Uint8Array([0xe4, 0xbd]).buffer); task.events.get('dataReceive')(new Uint8Array([0xa0, 0xe5, 0xa5, 0xbd]).buffer);
    await Promise.resolve(); assert.equal(task.disposed, false); task.events.get('dataEnd')();
    assertReply(await result, 200, '\u4f60\u597d');
    assert.equal(task.disposed, true); assert.equal(clock.set.size, 0);
  });
  await caseTest('HTTP fails on invalid UTF8/transport errors/oversized partial body/no synthetic completion', async () => {
    const [mod, m] = readHttp();
    const badText = new mod.NativeHttpTransport().request('GET', 'https://example.invalid/', new Map());
    const bad = m.options.http[0]; bad.events.get('dataReceive')(new Uint8Array([0xc0, 0xaf]).buffer); bad.result.settle(200); bad.events.get('dataEnd')();
    await assert.rejects(badText, /http_request_failed/); assert.equal(bad.events.size, 0);
    const broken = new mod.NativeHttpTransport().request('GET', 'https://example.invalid/', new Map());
    const broke = m.options.http[1]; broke.events.get('dataReceive')(new Uint8Array([1]).buffer); broke.result.fail({ code: 2300005 });
    await assert.rejects(broken); assert.equal(broke.events.size, 0); assert.equal(clock.set.size, 0);
    const large = new mod.NativeHttpTransport().request('GET', 'https://example.invalid/', new Map());
    const big = m.options.http[2]; const lateEnd = big.events.get('dataEnd');
    big.events.get('dataReceive')(new Uint8Array(8 * 1024 * 1024 + 1).buffer); big.result.settle(200); lateEnd();
    await assert.rejects(large); assert.equal(big.disposed, true);
  });
  await caseTest('HTTP native readTimeout is not a total deadline; timer owns complete abort and no late resolve', async () => {
    const [mod, m] = readHttp();
    const result = new mod.NativeHttpTransport().request('GET', 'https://example.invalid/', new Map(), undefined, 30);
    const task = m.options.http[0]; const timer = [...clock.set.values()].at(-1); assert.equal(timer.delay, 30);
    task.events.get('dataEnd')(); assert.equal(task.disposed, false);
    timer.cb(); timer.cb(); task.result.settle(200); await assert.rejects(result); assert.equal(task.disposed, true);
  });
  await caseTest('HTTP rejects remote cleartext and accepts loopback and valid status codes', async () => {
    const [mod, m] = readHttp();
    await assert.rejects(new mod.NativeHttpTransport().request('GET', 'http://example.invalid/', new Map())); assert.equal(m.options.http.length, 0);
    await assert.rejects(new mod.NativeHttpTransport().request('GET', 'http://127.0.0.1@evil.invalid/', new Map())); assert.equal(m.options.http.length, 0);
    const bad = new mod.NativeHttpTransport().request('GET', 'https://example.invalid/', new Map()); m.options.http[0].result.settle(0); m.options.http[0].events.get('dataEnd')();
    await assert.rejects(bad);
    const get = new mod.NativeHttpTransport().request('GET', 'http://127.0.0.1:49152/', new Map([['A', '1']]));
    m.options.http[1].result.settle(204); m.options.http[1].events.get('dataEnd')();
    assertReply(await get, 204, '');
  });
  await caseTest('WS registers listeners before one connect; open->open, text unchanged; code 4001 close passes through', async () => {
    const [mod, m] = readWs();
    const socket = new mod.NativeWebSocketTransport().connect('wss://example.invalid/?EIO=4', new Map([['X-Happy-Client', 'app']]));
    await Promise.resolve();
    const ws = m.options.ws[0]; assert.equal(ws.url, 'wss://example.invalid/?EIO=4'); assert.equal(ws.opts.header['X-Happy-Client'], 'app'); assert.equal(ws.opts.name, undefined);
    const events = []; let disconnected = false; socket.onEvent(e => events.push(e)); socket.onEvent(e => { if (e.kind === 'closed') disconnected = true; });
    socket.send('0'); ws.signal('open', { code: 0, message: '' }, {});
    ws.connectResult.settle(true); assert.deepEqual(ws.sent, ['0']);
    assert.equal(ws.events.get('open')({ code: 1, message: '' }, {}), undefined); assert.equal(ws.sent.length, 1);
    ws.events.get('message')(null, '42["42",42]'); ws.events.get('message')(null, ''); ws.events.get('message')(null, '4001'); ws.events.get('message')({ code: 0, message: '' }, '40');
    assert.equal(ws.closed, false); socket.close(); assert.equal(ws.events.size, 4); assert.equal(ws.closed, true);
    ws.signal('close', null, { code: 4001, reason: 'auth' }); ws.connectResult.settle(true); ws.connectResult.settle(false);
    socket.close();
    assert.deepEqual(events.map(({kind,data,code}) => [kind,data,code]), [['open', '', 0], ['text', '42["42",42]', 0], ['text', '', 0], ['text', '4001', 0], ['text', '40', 0], ['closed', '', 4001]]);
    assert.equal(disconnected, true); assert.equal(ws.events.size, 0); assert.equal(ws.closed, true); assert.equal(m.options.close.length, 1);
  });
  await caseTest('WS buffered send flushed only after open; local close before open never connects again', async () => {
    const [mod, m] = readWs(); const socket = new mod.NativeWebSocketTransport().connect('wss://example.invalid', new Map()); const ws = m.options.ws[0];
    await Promise.resolve();
    socket.send('1'); socket.send('2'); assert.equal(ws.sent.length, 0); ws.connectResult.settle(true); assert.equal(ws.sent.length, 0);
    const events = []; socket.onEvent(e => events.push(e)); ws.signal('open', null, null); assert.deepEqual(ws.sent, ['1', '2']);
    const second = new mod.NativeWebSocketTransport().connect('wss://example.invalid', new Map()); const another = m.options.ws[1]; const seen = []; second.onEvent(e => seen.push(e.kind));
    second.send('never'); second.close(); ws.connectResult.settle(true); another.connectResult.settle(true); another.signal('open', null, null); another.signal('close', null, { code: 1000 });
    await Promise.resolve();
    assert.deepEqual(seen, ['closed']); assert.deepEqual(another.sent, []); assert.equal(another.connectAttempts, 0);
    const connecting = new mod.NativeWebSocketTransport().connect('wss://example.invalid', new Map());
    await Promise.resolve();
    connecting.close();
    assert.equal(m.options.ws[2].closed, true); assert.equal(m.options.ws[2].events.size, 0);
  });
  await caseTest('WS transport failure is reported once, late events/send rejections cannot re-open or double-close', async () => {
    const [mod, m] = readWs(); const socket = new mod.NativeWebSocketTransport().connect('wss://example.invalid', new Map()); const ws = m.options.ws[0]; const events = []; socket.onEvent(e => events.push(e));
    await Promise.resolve();
    ws.signal('open'); socket.send('0'); ws.signal('error', { code: 2302999 }); ws.signal('error', { code: 1 }); ws.signal('close', null, { code: 1006 });
    ws.sendResult[0].settle(false); await Promise.resolve(); socket.send('late'); ws.closeResult.settle(false); await Promise.resolve();
    assert.deepEqual(events.map(e => e.kind), ['open','error','closed']); assert.equal(events[2].code, 1006); assert.equal(ws.events.size, 0); assert.equal(m.options.ws.length, 1); assert.equal(ws.closed, true);
  });
  await caseTest('WS rejected connect/initial native callback error produce one terminal failure; no retry', async () => {
    for (const path of ['reject', 'sync', 'false', 'callback']) {
      const [mod, m] = readWs(); const socket = new mod.NativeWebSocketTransport().connect('wss://example.invalid', new Map()); const ws = m.options.ws[0]; const seen = []; socket.onEvent(e => seen.push(e.kind));
      if (path === 'sync') ws.connect = () => { ws.connectAttempts++; throw { code: 2302001 }; };
      await Promise.resolve();
      if (path === 'false') ws.connectResult.settle(false);
      if (path === 'reject') ws.connectResult.fail({ code: 2302999 });
      if (path === 'callback') ws.signal('error', { code: 2302001 });
      await Promise.resolve(); await Promise.resolve(); ws.connectResult.settle(true); ws.signal('open');
      assert.deepEqual(seen, ['error','closed'], path); assert.equal(m.options.ws.length, 1, path); assert.equal(ws.connectAttempts, 1, path); assert.equal(ws.closed, true, path);
    }
  });
  await caseTest('HostTimer clamps invalid arming at boundary, cancellation is idempotent and callbacks are non-triggerable after clear', async () => {
    const m = nativeMocks(); const mod = readServices(m); const host = new mod.NativeHostServices(() => { throw new Error('not called'); }, () => 0.19); const seen = [];
    const handle = host.setTimeout(() => seen.push('done'), 12);
    const timer = [...clock.set.values()].at(-1); assert.equal(timer.delay, 12);
    host.clearTimeout(handle); assert.equal(clock.set.size, 0); timer.cb(); host.clearTimeout(handle); assert.deepEqual(seen, []);
    clock.now = 1700000000124; assert.equal(host.now(), 1700000000124); assert.equal(host.random(), 0.19);
    assert.throws(() => host.setTimeout(() => {}, -1), /invalid_timeout/); assert.equal(m.options.http.length, 0);
  });
  await caseTest('HostServices crypto provider resolves asynchronously without exposing references or retrying', async () => {
    const m = nativeMocks(); const mod = readServices(m); const crypto = { random: () => new Uint8Array(32) }; const host = new mod.NativeHostServices(async () => crypto);
    assert.throws(() => host.crypto, /crypto_provider_not_ready/); assert.equal(await host.ready(), crypto); assert.equal(await host.ready(), crypto); assert.equal(host.crypto, crypto);
    let calls = 0; const acquired = new mod.NativeHostServices(async () => { calls++; return crypto; });
    const [one, two, three] = await Promise.all([acquired.ready(), acquired.ready(), acquired.ready()]); assert.equal(calls, 1); assert.equal(one, two); assert.equal(two, three);
    let retries = 0; const failing = new mod.NativeHostServices(async () => { retries++; throw new Error('crypto_unavailable'); });
    await Promise.all([assert.rejects(failing.ready(), /crypto_unavailable/), assert.rejects(failing.ready(), /crypto_unavailable/)]); assert.equal(retries, 1); assert.throws(() => failing.crypto, /crypto_provider_not_ready/);
  });
} finally {
  rmSync(scratch, { recursive: true, force: true });
}
