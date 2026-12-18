import '../../../scripts/test-scratch.mjs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { loadHostModules, project } from './host-service-check.mjs';

const headers = [process.env.HAPPY_NODE_NAPI_INCLUDE, resolve(dirname(process.execPath), '../include/node'),
  '/opt/homebrew/include/node', '/usr/local/include/node', '/usr/include/node']
  .find(path => path && existsSync(join(path, 'node_api.h')));
assert.ok(headers, 'Set HAPPY_NODE_NAPI_INCLUDE to Node-API headers.');
const root = join(project, 'packages/nacl');
const addon = join(process.env.TMPDIR, 'link-nacl.node');
const linker = process.platform === 'darwin' ? ['-bundle', '-undefined', 'dynamic_lookup'] : ['-shared'];
execFileSync(process.env.CLANG ?? 'clang', ['-std=c11', '-O2', '-fPIC', '-DHAPPY_NAPI_HOST', '-I', headers,
  ...linker, join(root, 'src/bridge.c'), join(root, 'vendor/tweetnacl/tweetnacl.c'), '-o', addon], { stdio: 'inherit' });
const nacl = createRequire(import.meta.url)(addon);
const load = loadHostModules(new Map([
  ['@kit.ArkTS', { JSON, util: { json: JSON }, url: { URL: { parseURL: input => new URL(input) } } }],
  ['@kit.CryptoArchitectureKit', { cryptoFramework: {} }],
  ['@happy/nacl', { nacl }]
]));
const { HarmonyCrypto } = load('service/HarmonyCrypto');
const { AppServices } = load('service/AppServices');
const { PortableCrypto, SecretKeyBackup } = load('service/PortableCrypto');

const server = 'https://relay.invalid';
const requestPath = '/v1/auth/account/request';
const responsePath = '/v1/auth/account/response';
const secret = Uint8Array.from({ length: 32 }, (_, i) => i + 1);
const accountId = 'synthetic-link-account';
const jwtPart = data => Buffer.from(JSON.stringify(data)).toString('base64url');
const token = `${jwtPart({ alg: 'EdDSA' })}.${jwtPart({ sub: accountId, iss: 'handy' })}.fixture`;
const b64 = data => Buffer.from(data).toString('base64');
const reply = (data, status = 200) => ({ status, body: JSON.stringify(data) });
const pending = () => reply({ state: 'requested' });
const deferred = () => {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
};
const zeroed = bytes => assert.ok(bytes && bytes.every(byte => byte === 0), 'temporary key was not zeroed');

function relay() {
  const requests = [];
  const approvals = new Map();
  const issue = (pk, plain = secret) => reply({
    state: 'authorized', token, response: b64(PortableCrypto.encryptBox(plain, Buffer.from(pk, 'base64'), new HarmonyCrypto()))
  });
  const normal = request => {
    if (request.path === '/') return { status: 200, body: 'Welcome to Happy Server!' };
    if (request.path === requestPath) {
      assert.equal(request.method, 'POST');
      assert.equal(request.auth, undefined);
      assert.deepEqual(Object.keys(request.body), ['publicKey']);
      const { publicKey } = request.body;
      assert.match(publicKey, /^[A-Za-z0-9+/]{43}=$/);
      if (!approvals.has(publicKey)) approvals.set(publicKey, null);
      const response = approvals.get(publicKey);
      return response === null ? pending() : reply({ state: 'authorized', token, response });
    }
    if (request.path === responsePath) {
      assert.equal(request.method, 'POST');
      assert.equal(request.auth, `Bearer ${token}`);
      const { publicKey, response } = request.body;
      assert.equal(Buffer.from(response, 'base64').length, 104);
      if (!approvals.has(publicKey)) return reply({ error: 'Request not found' }, 404);
      if (approvals.get(publicKey) === null) approvals.set(publicKey, response);
      return reply({ success: true });
    }
    throw new Error(`Unexpected host request ${request.path}`);
  };
  const fixture = { requests, issue, next: null };
  fixture.http = { request(method, url, headers, body) {
    const address = new URL(url);
    const request = { method, origin: address.origin, path: address.pathname, auth: headers.get('Authorization'),
      body: body === undefined ? undefined : JSON.parse(body) };
    requests.push(request);
    const next = fixture.next;
    fixture.next = null;
    return next === null ? normal(request) : next(request);
  } };
  return fixture;
}

async function device(t, network, initial = null) {
  const app = new AppServices();
  const crypto = new HarmonyCrypto();
  const newKeys = [];
  const opened = [];
  const writes = [];
  const boxKeypair = crypto.boxKeypair.bind(crypto);
  crypto.boxKeypair = () => {
    const pair = boxKeypair();
    newKeys.push(pair.secretKey);
    return pair;
  };
  const boxOpen = crypto.boxOpenEasy.bind(crypto);
  crypto.boxOpenEasy = (...args) => {
    const plain = boxOpen(...args);
    if (plain !== null) opened.push(plain);
    return plain;
  };
  let credentials = initial;
  let origin = server;
  const storage = {
    beforeSave: null,
    afterSave: null,
    loadServer: async () => origin,
    saveServer: async value => { origin = value; },
    loadCredentials: async () => credentials,
    saveCredentials: async (accountId, serverUrl, token, secret) => {
      const value = { accountId, serverUrl, token, secret };
      writes.push(value);
      await storage.beforeSave?.();
      credentials = value;
      storage.afterSave?.();
    },
    clearCredentials: async () => { credentials = null; },
    clearAccount: async () => { credentials = null; },
    loadCache: async () => null,
    saveCache: async () => {}
  };
  app.initialize({
    crypto, http: network.http, now: () => 0, random: () => 0.5,
    setTimeout: () => ({ id: 1 }), clearTimeout() {},
    ws: { connect() { return { onEvent() {}, send() {}, close() {} }; } }
  }, storage, 'fixture');
  // Isolate linking requests from unrelated signed-in sync traffic.
  app.setNetworkAvailable(false);
  await app.resume();
  t.after(() => app.dispose());
  return { app, storage, newKeys, opened, writes };
}

test('one register/poll sequence signs in with the issued token and restores through secure storage', async t => {
  const network = relay();
  const recipient = await device(t, network);
  const owner = await device(t, network, { accountId, serverUrl: server, token, secret: b64(secret) });
  const invites = await Promise.all([recipient.app.createAccountLink(), recipient.app.createAccountLink()]);
  const invite = invites[0];
  assert.equal(invites[1], invite);
  assert.match(invite, /^happy:\/\/\/account\?[A-Za-z0-9_-]{43}$/);
  assert.equal(network.requests.length, 1);
  const publicKey = network.requests[0].body.publicKey;
  assert.equal(Buffer.from(publicKey, 'base64').toString('base64url'), invite.split('?')[1]);
  assert.deepEqual(await Promise.all([recipient.app.pollAccountLink(invite), recipient.app.pollAccountLink(invite)]), [false, false]);
  assert.equal(network.requests.length, 2);
  assert.equal(recipient.writes.length, 0);
  assert.equal(await owner.app.approveAccountLink(` \n${invite}\n `), true);
  zeroed(owner.newKeys[0]);
  assert.deepEqual(await Promise.all([recipient.app.pollAccountLink(invite), recipient.app.pollAccountLink(invite)]), [true, true]);
  assert.deepEqual(network.requests.map(r => [r.path, r.body.publicKey]), [
    [requestPath, publicKey], [requestPath, publicKey], [responsePath, publicKey], [requestPath, publicKey]
  ]);
  assert.equal(recipient.writes.length, 1);
  const saved = await recipient.storage.loadCredentials();
  assert.deepEqual(saved, { accountId, serverUrl: server, token, secret: b64(secret) });
  assert.equal(recipient.app.model.status.accountId, accountId);
  assert.equal(recipient.app.backupSecret(), SecretKeyBackup.format(secret));
  zeroed(recipient.newKeys[0]);
  zeroed(recipient.opened[0]);
  const reopened = await device(t, network, saved);
  assert.equal(reopened.app.model.status.accountId, accountId);
  assert.equal(reopened.app.backupSecret(), SecretKeyBackup.format(secret));
  assert.equal(await recipient.app.pollAccountLink(invite), false);
  await assert.rejects(recipient.app.createAccountLink(), /already_logged_in/);
});

test('approval rejects terminal, malformed and noncanonical account links without a request', async t => {
  const network = relay();
  const owner = await device(t, network, { accountId, serverUrl: server, token, secret: b64(secret) });
  const urlKey = Buffer.alloc(32, 255).toString('base64url');
  for (const invalid of [
    `happy://terminal?${urlKey}`, `happy://account?${urlKey}`, `happy:///terminal?${urlKey}`,
    `happy:///account?${urlKey}==`, `happy:///account?${urlKey}&x=1`, `happy:///account?${urlKey}#fragment`,
    `happy:///account?${urlKey.slice(0, -1)}9`, `happy:///account?${urlKey.slice(0, 20)} ${urlKey.slice(20)}`,
    `happy:///account?${Buffer.alloc(32, 255).toString('base64')}`, `happy:///account?${'A'.repeat(43)}`,
    `happy:///account?${urlKey.slice(1)}`
  ]) await assert.rejects(owner.app.approveAccountLink(invalid), /invalid_link/);
  assert.equal(network.requests.length, 0);
  assert.equal(owner.newKeys.length, 0);
});

test('cancel/retry during registration ignores the late old result and wipes only its key', async t => {
  const network = relay();
  const { app, newKeys } = await device(t, network);
  const old = deferred();
  network.next = () => old.promise;
  const first = app.createAccountLink();
  app.cancelAccountLink();
  zeroed(newKeys[0]);
  const invite = await app.createAccountLink();
  old.resolve(pending());
  await assert.rejects(first, /stale_request/);
  assert.notEqual(network.requests[0].body.publicKey, network.requests[1].body.publicKey);
  assert.equal(await app.createAccountLink(), invite);
  assert.ok(newKeys[1].some(byte => byte !== 0));
});

test('cancel/retry during a poll discards stale authorization without opening it or clearing the replacement', async t => {
  const network = relay();
  const { app, newKeys, opened, writes } = await device(t, network);
  const invite = await app.createAccountLink();
  const slow = deferred();
  network.next = () => slow.promise;
  const poll = app.pollAccountLink(invite);
  app.cancelAccountLink(invite);
  const replacement = await app.createAccountLink();
  app.cancelAccountLink(invite);
  const requests = network.requests.length;
  assert.equal(await app.pollAccountLink(invite), false);
  assert.equal(network.requests.length, requests);
  slow.resolve(network.issue(network.requests[0].body.publicKey));
  assert.equal(await poll, false);
  assert.equal(opened.length, 0);
  assert.equal(writes.length, 0);
  assert.equal(await app.pollAccountLink(replacement), false);
  zeroed(newKeys[0]);
  assert.ok(newKeys[1].some(byte => byte !== 0));
});

test('failure, wrong plaintext length and a changed server invalidate the attempt', async t => {
  const network = relay();
  const { app, newKeys, opened, writes } = await device(t, network);
  network.next = () => reply({ state: 'nonsense' });
  await assert.rejects(app.createAccountLink(), /server_rejected/);
  zeroed(newKeys[0]);
  const bad = await app.createAccountLink();
  network.next = request => network.issue(request.body.publicKey, new Uint8Array(33).fill(42));
  await assert.rejects(app.pollAccountLink(bad), /decrypt_failed/);
  zeroed(newKeys[1]);
  zeroed(opened[0]);
  assert.equal(writes.length, 0);
  const old = await app.createAccountLink();
  assert.equal(await app.configureServer('https://replacement.invalid'), true);
  await assert.rejects(app.pollAccountLink(old), /stale_request/);
  zeroed(newKeys[2]);
  await app.createAccountLink();
  assert.equal(network.requests.at(-1).origin, 'https://replacement.invalid');
});

test('cancel during secure storage write rolls back and never publishes an account', async t => {
  const network = relay();
  const { app, storage, newKeys, opened } = await device(t, network);
  const invite = await app.createAccountLink();
  const started = deferred();
  const save = deferred();
  storage.beforeSave = () => { started.resolve(); return save.promise; };
  network.next = request => network.issue(request.body.publicKey);
  const poll = app.pollAccountLink(invite);
  await started.promise;
  zeroed(newKeys[0]);
  zeroed(opened[0]);
  app.cancelAccountLink(invite);
  const retry = await app.createAccountLink();
  save.resolve();
  assert.equal(await poll, false);
  assert.equal(await storage.loadCredentials(), null);
  assert.equal(app.model.status.accountId, '');
  assert.equal(await app.pollAccountLink(retry), false);
});

test('secure storage verification failure rolls back the write and requires a fresh invite', async t => {
  const network = relay();
  const { app, storage, newKeys, opened } = await device(t, network);
  const invite = await app.createAccountLink();
  storage.afterSave = () => { throw new Error('test write could not be verified'); };
  network.next = request => network.issue(request.body.publicKey);
  await assert.rejects(app.pollAccountLink(invite), /secure_storage_unavailable/);
  zeroed(newKeys[0]);
  zeroed(opened[0]);
  assert.equal(await storage.loadCredentials(), null);
  assert.equal(app.model.status.accountId, '');
  assert.notEqual(await app.createAccountLink(), invite);
});

test('logout ignores a late poll and its in-flight invite key is wiped', async t => {
  const network = relay();
  const { app, newKeys, opened, writes } = await device(t, network);
  const invite = await app.createAccountLink();
  const slow = deferred();
  network.next = () => slow.promise;
  const poll = app.pollAccountLink(invite);
  await app.logout();
  zeroed(newKeys[0]);
  slow.resolve(network.issue(network.requests[0].body.publicKey));
  assert.equal(await poll, false);
  assert.equal(opened.length, 0);
  assert.equal(writes.length, 0);
});
