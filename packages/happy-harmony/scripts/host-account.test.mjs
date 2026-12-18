// Uses the real Node-API HAR implementation, Node AES as a CryptoFramework test double, and an in-process relay.
// Device DNS/TLS/NetStack, Asset and ArkTS code generation are outside these tests.
import '../../../scripts/test-scratch.mjs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createCipheriv, createDecipheriv } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { loadHostModules, project } from './host-service-check.mjs';

const headers = [process.env.HAPPY_NODE_NAPI_INCLUDE, resolve(dirname(process.execPath), '../include/node'),
  '/opt/homebrew/include/node', '/usr/local/include/node', '/usr/include/node']
  .find(path => path && existsSync(join(path, 'node_api.h')));
assert.ok(headers, 'Set HAPPY_NODE_NAPI_INCLUDE to Node-API headers.');
const addon = join(process.env.TMPDIR, 'account-nacl.node');
const naclRoot = join(project, 'packages/nacl');
const linker = process.platform === 'darwin' ? ['-bundle', '-undefined', 'dynamic_lookup'] : ['-shared'];
execFileSync(process.env.CLANG ?? 'clang', ['-std=c11', '-O2', '-fPIC', '-DHAPPY_NAPI_HOST', '-I', headers,
  ...linker, join(naclRoot, 'src/bridge.c'), join(naclRoot, 'vendor/tweetnacl/tweetnacl.c'), '-o', addon], { stdio: 'inherit' });
const nacl = createRequire(import.meta.url)(addon);
const cryptoFramework = {
  CryptoMode: { ENCRYPT_MODE: 0, DECRYPT_MODE: 1 },
  createSymKeyGenerator(algorithm) {
    assert.equal(algorithm, 'AES256');
    return { convertKeySync: value => ({ key: value.data.slice(), clearMem() { this.key.fill(0); } }) };
  },
  createCipher(algorithm) {
    assert.equal(algorithm, 'AES256|GCM|NoPadding');
    return {
      initSync(mode, key, spec) {
        assert.equal(spec.algName, 'GcmParamsSpec');
        this.encode = mode === 0;
        this.cipher = (this.encode ? createCipheriv : createDecipheriv)('aes-256-gcm', key.key, spec.iv.data);
        this.cipher.setAAD(spec.aad.data);
        if (!this.encode) this.cipher.setAuthTag(spec.authTag.data);
      },
      doFinalSync(input) {
        const data = Buffer.concat([this.cipher.update(input?.data ?? new Uint8Array()), this.cipher.final()]);
        return { data: new Uint8Array(this.encode ? Buffer.concat([data, this.cipher.getAuthTag()]) : data) };
      }
    };
  }
};
const load = loadHostModules(new Map([
  ['@kit.ArkTS', { JSON, util: { json: JSON }, url: { URL: { parseURL: input => new URL(input) } } }],
  ['@kit.CryptoArchitectureKit', { cryptoFramework }],
  ['@happy/nacl', { nacl }]
]));
const { HarmonyCrypto } = load('service/HarmonyCrypto');
const { PortableCrypto, SecretKeyBackup } = load('service/PortableCrypto');
const { HostKeyStore } = load('service/NativeAccountAccess');
const { AppServices } = load('service/AppServices');
const vectors = JSON.parse(readFileSync(new URL(
  '../../happy-android/crypto/src/test/resources/happy-ts-vectors.json', import.meta.url), 'utf8'));
const bytes = hex => new Uint8Array(Buffer.from(hex, 'hex'));
const utf8 = text => new TextEncoder().encode(text);
const text = data => new TextDecoder().decode(data);
const equalBytes = (a, b) => assert.ok(a && b && Buffer.from(a).equals(Buffer.from(b)), 'byte mismatch');
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');
const crypto = new HarmonyCrypto();

test('service key tree, wrapped data keys and backup decoding use the official Android vectors', () => {
  for (const v of vectors.deriveKey) {
    equalBytes(PortableCrypto.derive(bytes(v.seedHex), v.usage, v.path, crypto), bytes(v.keyHex));
  }
  for (const v of vectors.accountEncryption) {
    const keys = new HostKeyStore(bytes(v.masterSecretHex), crypto);
    equalBytes(keys.contentPk, bytes(v.contentPublicKeyHex));
    equalBytes(keys.unwrap('fixture', v.wrappedDataKeyBase64), bytes(v.dataKeyHex));
    const anon = PortableCrypto.derive(bytes(v.masterSecretHex), 'Happy Coder', ['analytics', 'id'], crypto);
    assert.ok(Buffer.from(anon).toString('hex').startsWith(v.anonId), 'anonymous identifier mismatch');
    keys.clear();
  }
  for (const v of vectors.secretKeyBackup) {
    const expected = new Uint8Array(Buffer.from(v.base64url, 'base64url'));
    equalBytes(SecretKeyBackup.normalize(v.base64url), expected);
    equalBytes(SecretKeyBackup.normalize(v.formatted), expected);
    assert.ok(SecretKeyBackup.format(expected) === v.formatted, 'backup format mismatch');
    if (v.messy) assert.ok(SecretKeyBackup.rawKey(SecretKeyBackup.normalize(v.messy)) === v.normalizedMessy, 'backup transcription mismatch');
  }
  for (const invalid of ['', 'ABC', '*', 'A'.repeat(44)]) assert.throws(() => SecretKeyBackup.normalize(invalid), /invalid_secret/);
});

test('service AES-GCM matches official payload bytes, and never opens a bad tag or version', () => {
  for (const v of vectors.aes256) {
    const key = bytes(v.keyHex);
    const fixed = Object.create(crypto);
    fixed.random = () => bytes(v.ivHex);
    const encrypted = PortableCrypto.sealPayload(key, utf8(v.json), fixed);
    assert.ok(encrypted === v.bundleBase64, 'official ciphertext mismatch');
    assert.ok(text(PortableCrypto.openPayload(key, encrypted, crypto)) === v.json, 'official decrypt mismatch');
    const corrupt = Buffer.from(encrypted, 'base64');
    corrupt[corrupt.length - 1] ^= 1;
    assert.equal(PortableCrypto.openPayload(key, corrupt.toString('base64'), crypto), null);
    corrupt[0] = 1;
    assert.equal(PortableCrypto.openPayload(key, corrupt.toString('base64'), crypto), null);
  }
  const key = crypto.random(32);
  equalBytes(PortableCrypto.openPayload(key, PortableCrypto.sealPayload(key, new Uint8Array(), crypto), crypto), new Uint8Array());
});

test('login, terminal pairing, encrypted chat, approval/abort, durable send and offline restore', async () => {
  const app = new AppServices();
  const v = vectors.accountEncryption[0];
  const secret = bytes(v.masterSecretHex);
  const dataKey = bytes(v.dataKeyHex);
  const accountId = 'fixture-account';
  const sid = 'fixture-session';
  const token = `${encode({ alg: 'fixture' })}.${encode({ sub: accountId })}.fixture`;
  const pairing = nacl.boxKeypair();
  const pairingBase64 = Buffer.from(pairing.publicKey).toString('base64');
  const pairingLink = `happy://terminal?${Buffer.from(pairing.publicKey).toString('base64url')}`;
  let pairingV2 = true;
  let pairingStatus = 200;
  const rpcCalls = [];
  let abortAck = { ok: true };
  const stamp = 1797583383579;
  const seal = data => PortableCrypto.sealPayload(dataKey, utf8(JSON.stringify(data)), crypto);
  const session = {
    id: sid, seq: 3, createdAt: stamp, updatedAt: stamp, activeAt: stamp, active: true,
    metadata: seal({ path: '/test/fixture', host: 'fixture-host', homeDir: '/test', summary: { text: 'fixture-summary', updatedAt: stamp } }),
    metadataVersion: 1,
    agentState: seal({ controlledByUser: false, requests: { request: { tool: 'FixtureTool', arguments: {}, createdAt: stamp } } }),
    agentStateVersion: 1, dataEncryptionKey: v.wrappedDataKeyBase64
  };
  let credentials = null;
  let cached = null;
  let handler;
  let timers = new Map();
  let next = 0;
  let postCount = 0;
  const outgoingBatches = [];
  let sentPacket;
  let now = stamp;
  let listing = 'normal';
  const changes = [];
  const messages = [1, 2, 3].map(seq => ({
    id: `m${seq}`, seq, localId: null, createdAt: stamp, updatedAt: stamp,
    content: { t: 'encrypted', c: seal({ role: 'user', content: { type: 'text', text: 'synthetic fixture' } }) }
  }));
  const answer = value => ({ status: 200, body: JSON.stringify(value) });
  const storage = {
    async loadServer() { return 'https://relay.invalid'; },
    async saveServer() {},
    async saveCredentials(id, serverUrl, token, secret) { credentials = { accountId: id, serverUrl, token, secret }; },
    async loadCredentials() { return credentials; },
    async loadCache() { return cached; },
    async saveCache(_id, state) { cached = structuredClone(state); },
    async clearCredentials() { credentials = null; },
    async clearAccount() { credentials = null; cached = null; }
  };
  const host = {
    crypto, now: () => now, random: () => 0.5,
    setTimeout(cb, delay) { const id = ++next; timers.set(id, { cb, delay }); return { id }; },
    clearTimeout({ id }) { timers.delete(id); },
    ws: { connect(address) {
      assert.equal(address, 'wss://relay.invalid/v1/updates/?EIO=4&transport=websocket');
      return {
        onEvent(fn) { handler = fn; },
        send(frame) {
          if (frame.startsWith('40')) assert.ok(JSON.parse(frame.slice(2)).token === token, 'wrong handshake token');
          else if (frame.startsWith('42') && frame.includes('rpc-call')) {
            const [, ack, json] = /^42(\d+)(.*)$/.exec(frame);
            const [, payload] = JSON.parse(json);
            const data = JSON.parse(text(PortableCrypto.openPayload(dataKey, payload.params, crypto)));
            rpcCalls.push([payload.method, data]);
            const result = payload.method === `${sid}:abort` ? abortAck : { ok: true, result: seal(null) };
            handler({ kind: 'text', data: `43${ack}${JSON.stringify([result])}`, code: 0 });
          } else sentPacket = frame;
        },
        close() {}
      };
    } },
    http: { async request(method, url, headers, body) {
      const { pathname, searchParams } = new URL(url);
      if (pathname === '/') return { status: 200, body: 'Welcome to Happy Server!' };
      if (pathname === '/v1/auth') {
        const auth = JSON.parse(body);
        assert.ok(nacl.signVerify(...['challenge', 'signature', 'publicKey'].map(k => Buffer.from(auth[k], 'base64'))), 'invalid auth signature');
        return answer({ token });
      }
      if (pathname === '/v1/auth/request/status') {
        assert.equal(searchParams.get('publicKey'), pairingBase64);
        return answer({ status: 'pending', supportsV2: pairingV2 });
      }
      assert.ok(headers.get('Authorization') === `Bearer ${token}`, 'request not authenticated');
      if (pathname === '/v1/auth/response') {
        const approval = JSON.parse(body);
        assert.equal(approval.publicKey, pairingBase64);
        equalBytes(PortableCrypto.decryptBox(Buffer.from(approval.response, 'base64'), pairing.secretKey, crypto),
          pairingV2 ? Buffer.concat([Buffer.of(0), bytes(v.contentPublicKeyHex)]) : secret);
        return { status: pairingStatus, body: JSON.stringify({ success: true }) };
      }
      if (pathname === '/v2/sessions') {
        changes.push(searchParams.get('changedSince'));
        if (listing === 'truncated') {
          return answer({ sessions: [], hasNext: true, nextCursor: null });
        }
        if (listing === 'deleted') return answer({ sessions: [], hasNext: false, nextCursor: null });
        if (listing === 'socket-delete') {
          frame('42' + JSON.stringify(['update', {
            id: 'relay-delete', seq: 1, createdAt: now, body: { t: 'delete-session', sid }
          }]));
        }
        return answer({ sessions: [session, { ...session, id: 'legacy', dataEncryptionKey: null }], hasNext: false, nextCursor: null });
      }
      assert.equal(pathname, `/v3/sessions/${sid}/messages`);
      if (method === 'POST') {
        const batch = JSON.parse(body).messages;
        outgoingBatches.push(batch);
        postCount++;
        const result = batch.map(item => {
          assert.ok(cached.outbox.some(entry => entry.localId === item.localId && entry.cipher === item.content), 'send was not persisted first');
          const current = messages.find(row => row.localId === item.localId);
          if (current) return current;
          const seq = messages.length + 1;
          const row = { id: `m${seq}`, seq, localId: item.localId, createdAt: stamp, updatedAt: stamp,
            content: { t: 'encrypted', c: item.content } };
          messages.push(row);
          return row;
        });
        return answer({ messages: result.map(({ content, ...meta }) => meta) });
      }
      if (searchParams.has('before_seq')) {
        const before = Number(searchParams.get('before_seq'));
        const rows = messages.filter(row => row.seq < before).reverse();
        return answer({ messages: rows.slice(0, 2), hasMore: rows.length > 2 });
      }
      return answer({ messages: messages.filter(row => row.seq > Number(searchParams.get('after_seq'))), hasMore: false });
    } }
  };
  function frame(data) { handler({ kind: 'text', data, code: 0 }); }
  function drainOutboxTimer() {
    for (const [id, timer] of timers) {
      if (timer.delay !== 0) continue;
      timers.delete(id); timer.cb();
    }
  }
  app.initialize(host, storage, 'fixture');
  await app.resume();
  assert.equal(await app.configureServer('https://relay.invalid'), true);
  assert.equal(await app.login(SecretKeyBackup.format(secret)), true);
  assert.equal(await app.approveTerminal(pairingLink), true);
  pairingV2 = false;
  assert.equal(await app.approveTerminal(pairingLink), true);
  pairingStatus = 500;
  assert.equal(await app.approveTerminal(pairingLink), false);
  frame('0{"sid":"fixture-engine","pingInterval":25000,"pingTimeout":20000}');
  frame('40');
  frame('2');
  assert.equal(sentPacket, '3');
  await app.syncNow();
  assert.deepEqual(app.model.sessions.map(row => row.id), [sid]);
  assert.equal(changes[0], null);
  assert.equal(changes.at(-1), String(stamp - 1));
  await app.openSession(sid);
  assert.deepEqual(app.model.conversation.messages.map(row => row.seq), [2, 3]);
  assert.equal(app.model.conversation.hasMoreOlder, true);
  await app.loadOlder();
  assert.deepEqual(app.model.conversation.messages.map(row => row.seq), [1, 2, 3]);
  await assert.rejects(app.decision('gone', 'approved'), /rpc_refused/);
  await app.decision('request', 'approved', 'default');
  await app.decision('request', 'denied');
  await app.abort();
  abortAck = { ok: true, result: 'invalid-ciphertext' };
  await assert.rejects(app.abort(), /decrypt_failed/);
  abortAck = { ok: false };
  await assert.rejects(app.abort(), /rpc_refused/);
  assert.deepEqual(rpcCalls.slice(0, 2), [
    [`${sid}:permission`, { id: 'request', approved: true, decision: 'approved', allowTools: [], mode: 'default' }],
    [`${sid}:permission`, { id: 'request', approved: false, decision: 'denied', allowTools: [] }],
  ]);
  assert.equal(rpcCalls[2][0], `${sid}:abort`);
  assert.match(rpcCalls[2][1].reason, /STOP what you are doing/);
  app.setNetworkAvailable(false);
  const localId = await app.send('synthetic outbound');
  assert.match(localId, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
  assert.equal(postCount, 0);
  assert.ok(cached.chats.every(chat => chat.messages.every(row => row.plain === '')), 'stored plaintext');
  app.dispose();
  app.initialize(host, storage, 'fixture');
  await app.resume();
  await app.openSession(sid);
  assert.equal(app.model.outbox.length, 1);
  assert.match(app.model.conversation.messages[0].plain, /synthetic fixture/);
  drainOutboxTimer();
  await new Promise(resolve => setImmediate(resolve));
  await app.syncNow();
  assert.equal(app.model.outbox.length, 0);
  assert.equal(postCount, 1);
  assert.deepEqual(app.model.conversation.messages.map(row => row.seq), [1, 2, 3, 4]);
  // The attachment service's HTTP/secretbox is tested separately; this verifies an image-only
  // submission is persisted and sent as a single ordered relay transaction, then received by id.
  const attachmentId = 'c77ad710-afa0-4c8f-a821-b73f3d9ae178';
  const fixtureBytes = Uint8Array.of(0xff, 0xd8, 0xff, 0xd9);
  const file = { t: 'file', ref: `sessions/${sid}/attachments/fixture.jpg`, name: 'fixture.jpg', size: fixtureBytes.length,
    mimeType: 'image/jpeg', image: { width: 1, height: 1 } };
  const attachments = {
    async prepare(scope, _meta, text, drafts) {
      assert.equal(scope.sessionId, sid);
      assert.equal(scope.isCurrent(), true);
      assert.equal(text, '');
      return { send: true, records: [{ role: 'session', content: { type: 'session',
        data: { id: attachmentId, time: stamp, role: 'user', ev: file } } }],
        uploadedIds: [drafts[0].id], rejectedIds: [], failedIds: [] };
    },
    async download(scope, ref) {
      assert.equal(scope.isCurrent(), true);
      assert.equal(ref, file.ref);
      return fixtureBytes.slice();
    },
  };
  app.dispose();
  app.initialize(host, storage, 'fixture', attachments);
  await app.resume();
  await app.openSession(sid);
  await app.sendAttachments('', [{ id: 'photo-fixture', bytes: fixtureBytes }]);
  assert.equal(app.model.outbox.length, 2);
  assert.equal(cached.outbox[0].original, cached.outbox[1].localId);
  drainOutboxTimer();
  await new Promise(resolve => setImmediate(resolve));
  await app.syncNow();
  assert.equal(app.model.outbox.length, 0);
  const last = outgoingBatches.at(-1);
  assert.equal(last.length, 2);
  assert.equal(last[0].localId, attachmentId);
  const decoded = last.map(row => JSON.parse(text(PortableCrypto.openPayload(dataKey, row.content, crypto))));
  assert.deepEqual(decoded[0].content.data.ev, file);
  assert.equal(decoded[1].content.text, '');
  const received = await app.receiveAttachment('m5');
  assert.deepEqual(received.bytes, fixtureBytes);
  assert.equal(received.name, file.name);
  // Retry an incomplete daily full listing without interpreting missing entries as deletes.
  now += 86_400_000;
  listing = 'truncated';
  await assert.rejects(app.syncNow(), /invalid_response/);
  assert.equal(changes.at(-1), null);
  assert.deepEqual(app.model.sessions.map(row => row.id), [sid]);
  listing = 'deleted';
  await app.syncNow();
  assert.equal(changes.at(-1), null);
  assert.equal(app.model.sessions.length, 0);
  assert.equal(cached.chats.length, 0);
  // A stale HTTP page already in flight must not resurrect a session the socket just removed.
  listing = 'normal';
  await app.syncNow();
  frame('0{"sid":"fixture-engine","pingInterval":25000,"pingTimeout":20000}');
  frame('40');
  await app.syncNow();
  assert.equal(app.model.sessions.length, 1);
  listing = 'socket-delete';
  await app.syncNow();
  assert.equal(app.model.sessions.length, 0);
  await app.logout();
  assert.equal(app.model.status.saved, false);
  assert.equal(app.model.sessions.length, 0);
  assert.ok(credentials === null && cached === null, 'logout left a stored account');
  app.dispose();
});

test('an empty local session list forces a full listing even when the cache watermark is current', async () => {
  const app = new AppServices();
  const v = vectors.accountEncryption[0];
  const secret = bytes(v.masterSecretHex);
  const dataKey = bytes(v.dataKeyHex);
  const accountId = 'fixture-account';
  const sid = 'fixture-session';
  const token = `${encode({ alg: 'fixture' })}.${encode({ sub: accountId })}.fixture`;
  const stamp = 1797583383579;
  const seal = data => PortableCrypto.sealPayload(dataKey, utf8(JSON.stringify(data)), crypto);
  const session = {
    id: sid, seq: 1, createdAt: stamp, updatedAt: stamp, activeAt: stamp, active: true,
    metadata: seal({ path: '/test/fixture', host: 'fixture-host' }), metadataVersion: 1,
    agentState: null, agentStateVersion: 0, dataEncryptionKey: v.wrappedDataKeyBase64
  };
  const changes = [];
  let cached = {
    version: 1, accountId, lastSeq: 0, sessionsUpdatedAt: stamp, sessionsFullAt: stamp,
    sessions: [], chats: [], outbox: [], activity: []
  };
  let credentials = { accountId, serverUrl: 'https://relay.invalid', token, secret: Buffer.from(secret).toString('base64') };
  const storage = {
    async loadServer() { return 'https://relay.invalid'; },
    async saveServer() {},
    async saveCredentials() {},
    async loadCredentials() { return credentials; },
    async loadCache() { return cached; },
    async saveCache(_id, state) { cached = structuredClone(state); },
    async clearCredentials() { credentials = null; },
    async clearAccount() { credentials = null; cached = null; }
  };
  const host = {
    crypto, now: () => stamp, random: () => 0.5,
    setTimeout() { return { id: 1 }; }, clearTimeout() {},
    ws: { connect() { return { onEvent() {}, send() {}, close() {} }; } },
    http: { async request(_method, url) {
      const { pathname, searchParams } = new URL(url);
      if (pathname === '/') return { status: 200, body: 'Welcome to Happy Server!' };
      if (pathname === '/v2/sessions') {
        changes.push(searchParams.get('changedSince'));
        return { status: 200, body: JSON.stringify({ sessions: [session], hasNext: false }) };
      }
      if (pathname === '/v1/machines') return { status: 200, body: JSON.stringify({ machines: [] }) };
      throw new Error(pathname);
    } }
  };
  app.initialize(host, storage, 'fixture');
  await app.resume();
  await app.syncNow();
  assert.equal(changes[0], null);
  assert.deepEqual(app.model.sessions.map(row => row.id), [sid]);
  app.dispose();
});
