// Host contract test: the Harmony service talks through Socket.IO frames to the actual CLI RPC manager
// and its AES codec. The relay and the final daemon process spawn are fixtures; no real accounts are read.
import '../../../scripts/test-scratch.mjs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import * as nodeCrypto from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { loadHostModules, project, ts } from './host-service-check.mjs';

const require = createRequire(import.meta.url);
const headers = [process.env.HAPPY_NODE_NAPI_INCLUDE, resolve(dirname(process.execPath), '../include/node'),
  '/opt/homebrew/include/node', '/usr/local/include/node', '/usr/include/node']
  .find(path => path && existsSync(join(path, 'node_api.h')));
assert.ok(headers, 'Set HAPPY_NODE_NAPI_INCLUDE to Node-API headers.');
const addon = join(process.env.TMPDIR, 'spawn-nacl.node');
const naclRoot = join(project, 'packages/nacl');
const linker = process.platform === 'darwin' ? ['-bundle', '-undefined', 'dynamic_lookup'] : ['-shared'];
execFileSync(process.env.CLANG ?? 'clang', ['-std=c11', '-O2', '-fPIC', '-DHAPPY_NAPI_HOST', '-I', headers,
  ...linker, join(naclRoot, 'src/bridge.c'), join(naclRoot, 'vendor/tweetnacl/tweetnacl.c'), '-o', addon], { stdio: 'inherit' });
const nacl = require(addon);
const box = Object.assign(nacl.boxEasy, { keyPair: nacl.boxKeypair, nonceLength: 24 });
const cliMocks = new Map([
  ['tweetnacl', { default: { box } }], ['node:crypto', nodeCrypto], ['@/ui/logger', { logger: { debug() {} } }]
]);
function cliModule(relativePath) {
  const file = resolve(project, '../happy-cli/src', relativePath);
  const source = ts.transpileModule(readFileSync(file, 'utf8'), {
    fileName: file, compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
  }).outputText;
  const exports = {};
  new Function('exports', 'require', source)(exports, name => {
    assert.ok(cliMocks.has(name), `Unexpected CLI test import: ${name}`);
    return cliMocks.get(name);
  });
  return exports;
}
const cli = cliModule('api/encryption.ts');
cliMocks.set('@/api/encryption', cli);
cliMocks.set('@/lib', { logger: { debug() {} } });
const { RpcHandlerManager } = cliModule('api/rpc/RpcHandlerManager.ts');
const { registerKillSessionHandler } = cliModule('claude/registerKillSessionHandler.ts');

const cryptoFramework = {
  CryptoMode: { ENCRYPT_MODE: 0, DECRYPT_MODE: 1 },
  createSymKeyGenerator() {
    return { convertKeySync: value => ({ key: value.data.slice(), clearMem() { this.key.fill(0); } }) };
  },
  createCipher(algorithm) {
    assert.equal(algorithm, 'AES256|GCM|NoPadding');
    return {
      initSync(mode, key, spec) {
        this.encode = mode === 0;
        this.cipher = (this.encode ? nodeCrypto.createCipheriv : nodeCrypto.createDecipheriv)('aes-256-gcm', key.key, spec.iv.data);
        this.cipher.setAAD(spec.aad.data);
        if (!this.encode) this.cipher.setAuthTag(spec.authTag.data);
      },
      doFinalSync(input) {
        const result = Buffer.concat([this.cipher.update(input.data), this.cipher.final()]);
        return { data: new Uint8Array(this.encode ? Buffer.concat([result, this.cipher.getAuthTag()]) : result) };
      }
    };
  }
};
const load = loadHostModules(new Map([
  ['@kit.ArkTS', { JSON, util: { json: JSON }, url: { URL: { parseURL: input => new URL(input) } } }],
  ['@kit.CryptoArchitectureKit', { cryptoFramework }], ['@happy/nacl', { nacl }]
]));
const { HarmonyCrypto } = load('service/HarmonyCrypto');
const { AppServices } = load('service/AppServices');
const { absoluteProjectPath } = load('service/RelayMachines');
const { accountEncryption: [vector] } = JSON.parse(readFileSync(new URL(
  '../../happy-android/crypto/src/test/resources/happy-ts-vectors.json', import.meta.url), 'utf8'));
const machineKey = Buffer.from(vector.dataKeyHex, 'hex');
const sessionKey = Buffer.alloc(32, 127);
const cliSeal = (value, key = machineKey) => cli.encodeBase64(cli.encryptWithDataKey(value, key));
const cliWrap = key => Buffer.concat([Buffer.of(0), cli.libsodiumEncryptForPublicKey(key,
  Buffer.from(vector.contentPublicKeyHex, 'hex'))]).toString('base64');
const accountId = 'synthetic-account';
const jwtPart = val => Buffer.from(JSON.stringify(val)).toString('base64url');
const token = `${jwtPart({ alg: 'fixture' })}.${jwtPart({ sub: accountId })}.fixture`;
const stamp = 1797583383579;
const meta = {
  host: 'Laptop', platform: 'darwin', happyCliVersion: '1.0.0', homeDir: '/Users/fixture', happyHomeDir: '/Users/fixture/.happy',
  cliAvailability: { claude: true, codex: true, agy: false, gemini: true, openclaw: true, detectedAt: stamp }
};
const machine = (id, metadata = meta, fields = {}) => ({
  id, active: true, activeAt: stamp, metadata: cliSeal(metadata), metadataVersion: 1,
  daemonState: cliSeal({ status: 'running' }), daemonStateVersion: 1,
  dataEncryptionKey: vector.wrappedDataKeyBase64, seq: 1, createdAt: stamp, updatedAt: stamp, ...fields
});
const selection = { machineId: 'laptop', directory: '/Users/fixture/my project', harness: 'codex' };
const success = { type: 'success', sessionId: 'daemon-session' };
const requiresDirectory = request => ({ type: 'requestToApproveDirectoryCreation', directory: request.directory });
const answer = data => ({ status: 200, body: JSON.stringify(data) });
const activeCliRow = () => ({
  id: success.sessionId, seq: 0, createdAt: stamp, updatedAt: stamp, activeAt: stamp, active: true, metadataVersion: 1,
  metadata: cliSeal({ host: meta.host, homeDir: meta.homeDir, path: selection.directory,
    machineId: 'laptop', flavor: 'codex', codexThreadId: 'thread', lifecycleState: 'running' }, sessionKey),
  agentState: null, agentStateVersion: 0, dataEncryptionKey: cliWrap(sessionKey)
});

async function setup(t, initialMachines, initialCache = null) {
  const app = new AppServices();
  const daemons = new Map();
  const timers = new Map();
  const outgoing = [];
  const calls = [];
  const http = [];
  let handler, ackOverride, machineReply, archiveReply, timerID = 0, seq = 0;
  let cache = initialCache;
  let machines = initialMachines;
  let sessions = [];
  let dispatch = () => success;
  const credentials = { token, accountId, serverUrl: 'https://relay.invalid', secret: Buffer.from(vector.masterSecretHex, 'hex').toString('base64') };
  const packet = data => handler({ kind: 'text', data, code: 0 });
  const socketEvent = (name, data) => packet(`42${JSON.stringify([name, data])}`);
  const update = (body, createdAt = stamp + 1) => socketEvent('update', { id: `relay-${++seq}`, seq, body, createdAt });
  const presence = (id, active, activeAt) => socketEvent('ephemeral', { type: 'machine-activity', id, active, activeAt });
  const activity = (id, active, activeAt) => socketEvent('ephemeral', { type: 'activity', id, active, activeAt, thinking: false });
  const sessionRow = activeCliRow();
  const host = {
    crypto: new HarmonyCrypto(), now: () => stamp, random: () => 0.5,
    setTimeout(cb, delay) { const id = ++timerID; timers.set(id, { cb, delay }); return { id }; },
    clearTimeout({ id }) { timers.delete(id); },
    ws: { connect(url) {
      assert.equal(url, 'wss://relay.invalid/v1/updates/?EIO=4&transport=websocket');
      return {
        onEvent(fn) { handler = fn; },
        send(frame) {
          if (frame.startsWith('40')) {
            assert.equal(JSON.parse(frame.slice(2)).clientType, 'user-scoped');
            assert.equal(JSON.parse(frame.slice(2)).token, token);
          }
          const call = /^42(\d+)(.*)$/.exec(frame);
          if (!call) return;
          const [event, payload] = JSON.parse(call[2]);
          outgoing.push({ event, ...payload });
          // Server passes only the opaque ciphertext to the RPC manager that registered the qualified method.
          const daemon = daemons.get(payload.method);
          const override = ackOverride;
          if (override === 'silent') return;
          const response = override === undefined
            ? daemon === undefined ? Promise.resolve({ ok: false, error: 'RPC method not available' })
              : daemon.handleRequest(payload).then(result => ({ ok: true, result }))
            : Promise.resolve(override);
          response.then(ack => packet(`43${call[1]}${JSON.stringify([ack])}`));
        },
        close() {}
      };
    } },
    http: { async request(method, uri, headers) {
      assert.equal(headers.get('Authorization'), `Bearer ${token}`);
      const { pathname } = new URL(uri);
      http.push(`${method} ${pathname}`);
      if (archiveReply !== undefined && method === 'POST' && pathname === `/v1/sessions/${sessionRow.id}/archive`) return archiveReply;
      assert.equal(method, 'GET', 'Harmony may not create or delete a session record over HTTP');
      if (pathname === '/v1/machines') return machineReply ?? answer(machines);
      if (pathname === '/v2/sessions') return answer({ sessions, hasNext: false });
      if (pathname === `/v3/sessions/${success.sessionId}/messages`) return answer({ messages: [], hasMore: false });
      throw new Error('unexpected_http_request');
    } }
  };
  const storage = {
    async loadServer() { return credentials.serverUrl; }, async loadCredentials() { return credentials; },
    async loadCache() { return cache; }, async saveCache(_id, state) { cache = JSON.parse(JSON.stringify(state)); }, async clearAccount() { cache = null; }
  };
  app.initialize(host, storage, 'fixture');
  t.after(() => app.dispose());
  for (const id of ['laptop', 'windows', 'old', 'arrived']) {
    const daemon = new RpcHandlerManager({ scopePrefix: id, encryptionKey: machineKey, encryptionVariant: 'dataKey', logger() {} });
    daemon.registerHandler('spawn-happy-session', payload => {
      calls.push({ id, payload });
      return dispatch(payload);
    });
    daemons.set(`${id}:spawn-happy-session`, daemon);
  }
  await app.resume();
  const connect = () => { packet(`0${JSON.stringify({ sid: 'transport', pingInterval: 25000, pingTimeout: 20000 })}`); packet('40'); };
  return { app, calls, outgoing, http, update, presence, activity, connect, sessionRow,
    dispatch: fn => { dispatch = fn; },
    publishSession: () => { sessions = [sessionRow]; },
    setSessions: value => { sessions = value; },
    setArchiveReply: value => { archiveReply = value; },
    cache: () => cache,
    register: (id, method, key, handler) => {
      const daemon = new RpcHandlerManager({ scopePrefix: id, encryptionKey: key, encryptionVariant: 'dataKey', logger() {} });
      daemon.registerHandler(method, handler);
      daemons.set(`${id}:${method}`, daemon);
    },
    registerKill: onKill => {
      const daemon = new RpcHandlerManager({ scopePrefix: sessionRow.id, encryptionKey: sessionKey, encryptionVariant: 'dataKey', logger() {} });
      registerKillSessionHandler(daemon, onKill);
      daemons.set(`${sessionRow.id}:killSession`, daemon);
    },
    setMachines: value => { machines = value; },
    setMachineReply: value => { machineReply = value; },
    ack: value => { ackOverride = value; },
    timeout: () => {
      const timer = [...timers.values()].find(entry => entry.delay === 50000);
      assert.ok(timer, 'RPC uses the official 50s ack deadline');
      timer.cb();
    }
  };
}

test('real CLI RPC manager opens the machine ciphertext, requires exact-path consent and returns a real session id', async t => {
  const relay = await setup(t, [machine('laptop')]);
  const { app, calls, outgoing } = relay;
  relay.connect();
  await app.refreshMachines();
  assert.deepEqual(app.model.machines[0], { id: 'laptop', name: 'Laptop', platform: 'darwin', homeDir: '/Users/fixture',
    online: true, activeAt: stamp, canSpawn: true, harnesses: ['claude', 'codex'] });
  // Use a literal with quoting characters: the approved path is a typed RPC argument, not shell text.
  const choice = { ...selection, directory: "/Users/fixture/O'Reilly Project" };
  const replyWithMissing = first => first.approvedNewDirectoryCreation ? success : requiresDirectory(first);
  relay.dispatch(replyWithMissing);
  const first = await app.spawnCliSession(choice);
  assert.equal(first.kind, 'needs_directory_approval');
  assert.equal(first.directory, choice.directory);
  assert.deepEqual(calls, [{ id: 'laptop', payload: {
    type: 'spawn-in-directory', directory: choice.directory, approvedNewDirectoryCreation: false, agent: 'codex'
  } }]);
  assert.equal((await app.approveCliDirectoryCreation('unknown')).error, 'invalid_directory_approval');
  choice.directory = '/different';
  choice.harness = 'claude';
  relay.publishSession();
  assert.deepEqual(await app.approveCliDirectoryCreation(first.approvalId), { kind: 'success', sessionId: success.sessionId });
  assert.deepEqual(calls[1].payload, { ...calls[0].payload, approvedNewDirectoryCreation: true });
  assert.equal((await app.approveCliDirectoryCreation(first.approvalId)).error, 'invalid_directory_approval');
  assert.equal(outgoing.length, 2);
  for (const frame of outgoing) {
    assert.deepEqual(Object.keys(frame).sort(), ['event', 'method', 'params']);
    assert.equal(frame.event, 'rpc-call');
    assert.equal(frame.method, 'laptop:spawn-happy-session');
    const ciphertext = cli.decodeBase64(frame.params);
    assert.equal(ciphertext[0], 0);
    assert.equal(cli.decryptWithDataKey(ciphertext, sessionKey), null, 'must not use a session key');
  }
  await app.syncNow();
  assert.equal(app.model.sessions[0].id, success.sessionId);
  await app.openSession(success.sessionId);
  assert.ok(relay.http.includes(`GET /v3/sessions/${success.sessionId}/messages`));
  assert.ok(relay.http.every(request => request.startsWith('GET ')));
  relay.dispatch(() => success);
  assert.equal((await app.spawnCliSession(selection)).kind, 'success');
  assert.equal(calls.at(-1).payload.approvedNewDirectoryCreation, false);
});

test('machine presence, capability and deletion win over a stale in-flight machine listing', async t => {
  const oldSnapshot = [
    machine('laptop'), machine('windows', { ...meta, platform: 'win32' }),
    machine('old', { ...meta, cliAvailability: undefined }), machine('rig', { ...meta, client: { id: 'rig' } }),
    machine('foreign', meta, { dataEncryptionKey: cliWrap(sessionKey) }),
    machine('no-key', meta, { dataEncryptionKey: null }), machine('blocked', { ...meta, capabilities: { newSession: false } }),
    machine('corrupt', meta, { daemonState: 'AA==' })
  ];
  const relay = await setup(t, oldSnapshot);
  const { app, outgoing } = relay;
  let release;
  relay.setMachineReply(new Promise(resolve => { release = resolve; }));
  relay.connect();
  const refreshing = app.refreshMachines();
  assert.equal((await app.spawnCliSession(selection)).error, 'machines_not_ready');
  relay.presence('laptop', false, stamp + 10);
  relay.update({ t: 'update-machine', machineId: 'laptop', metadata: { version: 2, value: cliSeal({
    ...meta, cliAvailability: { ...meta.cliAvailability, codex: false, agy: true }
  }) } });
  const { id, ...newMachine } = machine('arrived');
  relay.update({ t: 'new-machine', machineId: id, ...newMachine });
  relay.update({ t: 'delete-machine', machineId: 'windows' });
  release(answer(oldSnapshot));
  await refreshing;
  relay.setMachineReply(undefined);
  assert.deepEqual(app.model.machines.map(row => row.id).sort(), ['arrived', 'blocked', 'corrupt', 'laptop', 'old']);
  const laptop = () => app.model.machines.find(row => row.id === 'laptop');
  assert.deepEqual(laptop().harnesses, ['claude', 'agy']);
  assert.equal(laptop().online, false);
  relay.presence('laptop', true, stamp + 8);
  assert.equal(laptop().online, false);
  assert.equal((await app.spawnCliSession(selection)).error, 'machine_offline');
  relay.presence('laptop', true, stamp + 11);
  assert.equal((await app.spawnCliSession(selection)).error, 'harness_unavailable');
  assert.equal((await app.spawnCliSession({ ...selection, harness: 'gemini' })).error, 'harness_unavailable');
  assert.equal((await app.spawnCliSession({ ...selection, machineId: 'old', harness: 'agy' })).error, 'harness_unavailable');
  assert.equal((await app.spawnCliSession({ ...selection, machineId: 'rig' })).error, 'machine_not_eligible');
  assert.equal((await app.spawnCliSession({ ...selection, machineId: 'blocked' })).error, 'machine_not_eligible');
  assert.equal((await app.spawnCliSession({ ...selection, machineId: 'corrupt' })).error, 'machine_not_eligible');
  assert.equal((await app.spawnCliSession({ ...selection, harness: 'agy', directory: '~/project' })).error, 'invalid_project_path');
  relay.update({ t: 'update-machine', machineId: 'laptop', daemonState: { version: 2, value: cliSeal({ status: 'shutting-down' }) } }, stamp + 12);
  assert.equal((await app.spawnCliSession({ ...selection, harness: 'agy' })).error, 'machine_not_eligible');
  assert.equal(outgoing.length, 0);
  assert.equal(absoluteProjectPath('C:\\a plan\\repo', 'win32'), true);
  assert.equal(absoluteProjectPath('\\\\server\\share\\repo', 'win32'), true);
  for (const dir of ['C:repo', '\\repo', '\\\\?\\C:\\repo', '/repo']) assert.equal(absoluteProjectPath(dir, 'win32'), false);
});

test('daemon failures, swapped paths, unavailable machines and missing acks cannot authorize or replay a launch', async t => {
  const relay = await setup(t, [machine('laptop')]);
  const { app, outgoing } = relay;
  relay.connect();
  await app.refreshMachines();
  relay.dispatch(() => { throw new Error('Fixture daemon refused'); });
  assert.deepEqual(await app.spawnCliSession(selection), { kind: 'error', error: 'daemon_refused', message: 'Fixture daemon refused' });
  relay.ack({ ok: false, error: 'RPC method not available' });
  assert.equal((await app.spawnCliSession(selection)).error, 'rpc_refused');
  relay.ack({ ok: true, result: cliSeal(success, sessionKey) });
  assert.equal((await app.spawnCliSession(selection)).error, 'invalid_spawn_response');
  relay.ack(undefined);
  relay.dispatch(() => requiresDirectory({ directory: '/an/unapproved/path' }));
  assert.equal((await app.spawnCliSession(selection)).error, 'invalid_spawn_response');
  relay.dispatch(requiresDirectory);
  let approval = await app.spawnCliSession(selection);
  app.cancelCliDirectoryCreation(approval.approvalId);
  assert.equal((await app.approveCliDirectoryCreation(approval.approvalId)).error, 'invalid_directory_approval');
  approval = await app.spawnCliSession(selection);
  relay.presence('laptop', false, stamp + 1);
  const afterChallenge = outgoing.length;
  assert.equal((await app.approveCliDirectoryCreation(approval.approvalId)).error, 'machine_offline');
  assert.equal(outgoing.length, afterChallenge);
  relay.presence('laptop', true, stamp + 2);
  approval = await app.spawnCliSession(selection);
  relay.update({ t: 'update-machine', machineId: 'laptop', metadata: { version: 2, value: cliSeal({
    ...meta, cliAvailability: { ...meta.cliAvailability, codex: false }
  }) } }, stamp + 3);
  assert.equal((await app.approveCliDirectoryCreation(approval.approvalId)).error, 'harness_unavailable');
  relay.update({ t: 'update-machine', machineId: 'laptop', metadata: { version: 3, value: cliSeal(meta) } }, stamp + 4);
  approval = await app.spawnCliSession(selection);
  app.setNetworkAvailable(false);
  assert.equal(app.model.machines[0].online, false);
  assert.equal((await app.approveCliDirectoryCreation(approval.approvalId)).error, 'invalid_directory_approval');
  app.setNetworkAvailable(true);
  relay.connect();
  await app.refreshMachines();
  relay.ack('silent');
  const beforeTimeout = outgoing.length;
  const pending = app.spawnCliSession(selection);
  assert.equal((await app.spawnCliSession(selection)).error, 'spawn_in_progress');
  relay.timeout();
  assert.equal((await pending).error, 'spawn_unconfirmed');
  assert.equal(outgoing.length, beforeTimeout + 1);
  const inFlight = app.spawnCliSession(selection);
  await app.logout();
  assert.equal((await inFlight).error, 'stale_request');
  assert.deepEqual(app.model.machines, []);
  assert.equal(app.model.machinesReady, false);
});

test('CLI archive uses session-key kill, retains the row, and persists the ack without clearing encrypted history', async t => {
  const cachedMessage = {
    id: 'm1', seq: 1, localId: '', createdAt: stamp, updatedAt: stamp,
    ciphertext: cliSeal({ role: 'user', content: { type: 'text', text: 'keep this byte for byte' } }, sessionKey),
    plain: '', messageId: '', metadata: ''
  };
  const sessionRow = activeCliRow();
  const oldCache = {
    version: 1, accountId, lastSeq: 0, sessionsFullAt: stamp, sessionsUpdatedAt: stamp, activity: [],
    sessions: [{
      ...sessionRow, wrappedKey: sessionRow.dataEncryptionKey
    }],
    chats: [{ sessionId: sessionRow.id, messages: [cachedMessage], hasMoreOlder: false, loaded: true }],
    outbox: [{
      localId: 'offline-send', original: 'offline-send', sessionId: sessionRow.id, cipher: cachedMessage.ciphertext,
      state: 'failed', attempts: 1, nextAt: 0, error: 'server_rejected', createdAt: stamp, serverId: '', serverSeq: 0
    }]
  };
  const fixture = await setup(t, [], oldCache);
  const live = fixture.app;
  await live.openSession(sessionRow.id);
  assert.equal(live.model.sessions[0].archived, false, 'v1 cache without an archive acknowledgement is still readable');
  assert.equal((await live.archiveCliSession(sessionRow.id)).error, 'network_unavailable');
  assert.equal(fixture.outgoing.length, 0);
  fixture.publishSession();
  fixture.connect();
  await live.syncNow();
  let kills = 0;
  fixture.registerKill(async () => { kills++; });
  const archiving = live.archiveCliSession(sessionRow.id);
  assert.equal(live.model.sessions[0].lifecyclePending, 'archiving');
  assert.equal((await live.archiveCliSession(sessionRow.id)).error, 'lifecycle_in_progress');
  assert.equal((await live.resumeCliSession(sessionRow.id)).error, 'lifecycle_in_progress');
  assert.deepEqual(await archiving, { kind: 'archived', sessionId: sessionRow.id });
  assert.equal(kills, 1);
  assert.deepEqual(cli.decryptWithDataKey(cli.decodeBase64(fixture.outgoing[0].params), sessionKey), {});
  assert.equal(cli.decryptWithDataKey(cli.decodeBase64(fixture.outgoing[0].params), machineKey), null);
  assert.equal(live.model.sessions[0].archived, true);
  assert.equal(live.model.conversation.messages[0].seq, 1);
  assert.equal(fixture.cache().chats[0].messages[0].ciphertext, cachedMessage.ciphertext);
  assert.equal(fixture.cache().chats[0].messages[0].plain, '');
  assert.equal(fixture.cache().outbox[0].cipher, cachedMessage.ciphertext);
  assert.ok(fixture.http.every(request => request.startsWith('GET ')));
  const restarted = await setup(t, [], fixture.cache());
  assert.equal(restarted.app.model.sessions[0].archived, true);
  assert.equal(restarted.app.model.sessions[0].lifecyclePending, '');
  assert.equal(restarted.outgoing.length, 0, 'restart never replays an acknowledged kill');
  await restarted.app.openSession(sessionRow.id);
  assert.match(restarted.app.model.conversation.messages[0].plain, /keep this byte for byte/);
  fixture.activity(sessionRow.id, false, stamp + 1);
  fixture.activity(sessionRow.id, true, stamp);
  await live.syncNow(); // The fixture still returns the pre-kill active row.
  assert.equal(live.model.sessions[0].active, false);
  fixture.activity(sessionRow.id, true, stamp + 2);
  await live.syncNow();
  assert.equal(live.model.sessions[0].archived, false, 'newer activity can return the same row to Active');
});

test('CLI fallback only follows a definite negative kill and never overrides newer presence or repeats a lost call', async t => {
  const relay = await setup(t, []);
  const { app, sessionRow } = relay;
  relay.publishSession();
  relay.connect();
  await app.syncNow();
  relay.ack('silent');
  const timedOut = app.archiveCliSession(sessionRow.id);
  relay.timeout();
  assert.equal((await timedOut).error, 'archive_unconfirmed');
  assert.equal(relay.outgoing.length, 1);
  assert.ok(relay.http.every(request => request.startsWith('GET ')));
  assert.equal(app.model.sessions[0].archived, false);
  relay.ack({ ok: false, error: 'RPC target disconnected' });
  assert.equal((await app.archiveCliSession(sessionRow.id)).error, 'archive_unconfirmed');
  relay.ack(undefined); // No registered kill handler for this session: definitive relay refusal.
  relay.setArchiveReply({ status: 404, body: '{"error":"Session not found"}' });
  assert.equal((await app.archiveCliSession(sessionRow.id)).error, 'archive_not_found');
  assert.equal(app.model.sessions.length, 1, 'archive 404 cannot erase this device’s history');
  let releaseArchive, entered;
  const posting = new Promise(resolve => { entered = resolve; });
  relay.setArchiveReply({ then(resolve) { releaseArchive = resolve; entered(); } });
  const archive = app.archiveCliSession(sessionRow.id);
  await posting;
  relay.activity(sessionRow.id, false, stamp + 1);
  relay.activity(sessionRow.id, true, stamp + 2);
  releaseArchive(answer({ success: true }));
  assert.equal((await archive).error, 'session_activity_changed');
  assert.equal(app.model.sessions[0].archived, false);
  relay.setArchiveReply(answer({ success: true }));
  assert.equal((await app.archiveCliSession(sessionRow.id)).kind, 'archived');
  assert.equal(app.model.sessions[0].archived, true);
  assert.deepEqual(relay.http.filter(request => request.startsWith('POST ')), Array(3).fill(`POST /v1/sessions/${sessionRow.id}/archive`));
});

test('CLI resume uses the owning machine key and exact official fallback, without locally unarchiving or mutating another session', async t => {
  const relay = await setup(t, [machine('laptop', { ...meta, resumeSupport: { rpcAvailable: true } }),
    machine('other', { ...meta, resumeSupport: { rpcAvailable: true } })]);
  const { app, sessionRow } = relay;
  const original = {
    path: selection.directory, machineId: 'laptop', codexThreadId: 'thread', flavor: 'codex',
    lifecycleState: 'archived', downstream: { exact: 123 }
  };
  Object.assign(sessionRow, {
    active: false, seq: 11, metadataVersion: 3, agentStateVersion: 4, metadata: cliSeal(original, sessionKey)
  });
  relay.publishSession();
  relay.connect();
  await app.refreshMachines();
  await app.syncNow();
  assert.equal(app.model.sessions[0].archived, true);
  assert.equal(app.model.sessions[0].canResume, true);
  relay.presence('laptop', false, stamp + 1);
  assert.equal(app.model.sessions[0].resumeBlock, 'machine_offline');
  assert.equal((await app.resumeCliSession(sessionRow.id)).error, 'machine_offline');
  relay.presence('laptop', true, stamp + 2);
  assert.equal(relay.outgoing.length, 0, 'the other online daemon must not receive the session key');
  relay.register('laptop', 'resume-happy-session', machineKey, body => {
    assert.deepEqual(body, { sessionId: sessionRow.id, fallbackReason: 'ok', fallback: {
      metadata: original, metadataVersion: 3, agentStateVersion: 4, seq: 11,
      encryptionKey: sessionKey.toString('base64'), encryptionVariant: 'dataKey'
    } });
    return { type: 'success', sessionId: 'resumed-id' };
  });
  const resumed = await app.resumeCliSession(sessionRow.id);
  assert.deepEqual(resumed, { kind: 'resumed', sessionId: 'resumed-id' });
  assert.equal(relay.outgoing[0].method, 'laptop:resume-happy-session');
  assert.equal(cli.decryptWithDataKey(cli.decodeBase64(relay.outgoing[0].params), sessionKey), null);
  assert.equal(app.model.sessions[0].archived, true, 'the old row remains in the archive when the daemon gives a new ID');
  assert.ok(relay.http.every(request => request.startsWith('GET ')));
  relay.update({ t: 'update-session', id: sessionRow.id, metadata: {
    version: 4, value: cliSeal({ ...original, lifecycleState: 'running' }, sessionKey)
  } });
  relay.activity(sessionRow.id, true, stamp + 3);
  await app.syncNow();
  assert.equal(app.model.sessions[0].archived, false);
  assert.equal(app.model.sessions[0].metadataVersion, 4);
});

test('Rig disconnection is not a CLI archive; resume fails closed on capability, refusal, lost reply and logout', async t => {
  const relay = await setup(t, [machine('laptop')]);
  const { app, sessionRow } = relay;
  const rig = { ...sessionRow, id: 'rig-session', active: false, metadata: cliSeal({ client: { id: 'rig' } }, sessionKey) };
  const bot = { ...sessionRow, id: 'bot-session', metadata: cliSeal({ bot: { id: 'bot' } }, sessionKey) };
  sessionRow.active = false;
  relay.setSessions([sessionRow, rig, bot]);
  relay.connect();
  await app.refreshMachines();
  await app.syncNow();
  assert.equal(app.model.sessions.find(row => row.id === rig.id).archived, false);
  assert.equal((await app.archiveCliSession(rig.id)).error, 'archive_not_available');
  assert.equal((await app.archiveCliSession(bot.id)).error, 'archive_not_available');
  assert.equal((await app.resumeCliSession(sessionRow.id)).error, 'resume_not_available');
  relay.update({ t: 'update-machine', machineId: 'laptop', metadata: {
    version: 2, value: cliSeal({ ...meta, resumeSupport: { rpcAvailable: true } })
  } });
  relay.ack({ ok: true, result: cliSeal({ error: 'private daemon diagnostics' }) });
  assert.deepEqual(await app.resumeCliSession(sessionRow.id), { kind: 'error', error: 'resume_refused' });
  relay.ack('silent');
  const pending = app.resumeCliSession(sessionRow.id);
  assert.equal((await app.resumeCliSession(sessionRow.id)).error, 'lifecycle_in_progress');
  relay.timeout();
  assert.equal((await pending).error, 'resume_unconfirmed');
  assert.equal(relay.outgoing.length, 2, 'no repeat wire mutation on timeout');
  const logoutRace = app.resumeCliSession(sessionRow.id);
  await app.logout();
  assert.equal((await logoutRace).error, 'stale_request');
  assert.deepEqual(app.model.sessions, []);
});

test('resume with a lost reply opens only a newer live row of the same session and owning machine', async t => {
  const relay = await setup(t, [machine('laptop', { ...meta, resumeSupport: { rpcAvailable: true } })]);
  const { app, sessionRow } = relay;
  const original = { path: selection.directory, machineId: 'laptop', codexThreadId: 'thread', flavor: 'codex' };
  Object.assign(sessionRow, { active: false, metadata: cliSeal(original, sessionKey) });
  relay.publishSession();
  relay.connect();
  await app.refreshMachines();
  await app.syncNow();
  relay.ack('silent');
  const first = app.resumeCliSession(sessionRow.id);
  relay.activity(sessionRow.id, true, sessionRow.activeAt); // Stale activity cannot undo the archive.
  relay.timeout();
  assert.equal((await first).error, 'resume_unconfirmed');
  const second = app.resumeCliSession(sessionRow.id);
  relay.activity(sessionRow.id, true, sessionRow.activeAt + 1);
  relay.timeout();
  assert.deepEqual(await second, { kind: 'resumed', sessionId: sessionRow.id });
  assert.equal(app.model.sessions[0].archived, false);
  assert.equal(relay.outgoing.length, 2, 'one mutation for each explicit request');
});

test('CLI fork copies the Claude transcript on the owning machine and spawns the resumed session once', async t => {
  const relay = await setup(t, [machine('laptop')]);
  const { app, sessionRow } = relay;
  const sourceUuid = '11111111-1111-4111-8111-111111111111';
  const forkedUuid = '22222222-2222-4222-8222-222222222222';
  Object.assign(sessionRow, { metadata: cliSeal({
    host: meta.host, homeDir: meta.homeDir, path: selection.directory, machineId: 'laptop',
    flavor: 'claude', claudeSessionId: sourceUuid, lifecycleState: 'running'
  }, sessionKey) });
  relay.publishSession();
  relay.connect();
  await app.refreshMachines();
  await app.syncNow();
  assert.equal(app.canBranchSession(sessionRow.id), true);
  const copies = [];
  relay.register('laptop', 'claude-fork-session', machineKey, payload => {
    copies.push(payload);
    return { type: 'success', newClaudeSessionId: forkedUuid };
  });
  relay.dispatch(request => {
    assert.equal(request.resumeClaudeSessionId, forkedUuid);
    assert.equal(request.parentSessionId, sessionRow.id);
    assert.equal(request.directory, selection.directory);
    relay.setSessions([{ ...sessionRow, id: 'forked-session', metadata: cliSeal({
      host: meta.host, homeDir: meta.homeDir, path: selection.directory, machineId: 'laptop',
      flavor: 'claude', claudeSessionId: forkedUuid, parentSessionId: sessionRow.id, lifecycleState: 'running'
    }, sessionKey) }]);
    return { type: 'success', sessionId: 'forked-session' };
  });
  assert.deepEqual(await app.forkCliSession(sessionRow.id), { kind: 'success', sessionId: 'forked-session' });
  assert.deepEqual(copies, [{ directory: selection.directory, claudeSessionId: sourceUuid }]);
  assert.equal(app.model.sessions.some(row => row.id === 'forked-session' && row.parentSessionId === sessionRow.id), true);

  relay.ack('silent');
  const before = relay.outgoing.length;
  const lost = app.forkCliSession(sessionRow.id);
  relay.timeout();
  assert.equal((await lost).error, 'branch_unconfirmed');
  assert.equal(relay.outgoing.length, before + 1, 'a lost fork acknowledgement is not replayed');
  assert.equal(copies.length, 1);
});
