// From repo root: node --import ./scripts/test-scratch.mjs --test packages/happy-harmony/scripts/storage-check.mjs
// Runs the production .ets modules with strict API15-shaped doubles, real AES-GCM and real sandboxed files.
import assert from 'node:assert/strict';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { constants, existsSync } from 'node:fs';
import { mkdir, readFile, readdir, rename, open, unlink, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const repo = fileURLToPath(new URL('../../../', import.meta.url));
const project = path.join(repo, 'packages/happy-harmony');
const require = createRequire(import.meta.url);
const ts = require(process.env.HARMONY_TSC ?? path.join(repo,
  '.context/harmony-sdk/cli/command-line-tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js'));
const scratch = process.env.TMPDIR;
assert.ok(scratch && path.dirname(scratch) === path.join(repo, '.context'),
  'Use --import ./scripts/test-scratch.mjs to prepare isolated scratch before running this test.');

const code = value => Object.assign(new Error('platform_failure'), { code: value });
const ALIAS = 'happy-harmony.credentials.v1.active';
const KEY = 'happy-harmony.cache.v2.key';
const CACHE = 'happy-account-cache-v2';
const SERVER = 'https://storage.example';
const OTHER = 'https://other.example';
const marker = 'synthetic-cache-marker-🧪';
const version = 1;
const cache = (accountId, lastSeq = 1, plain = marker) => ({
  version, accountId, lastSeq, activity: [], sessions: [],
  chats: [{ sessionId: 'session', hasMoreOlder: true, loaded: true, messages: [{
    id: 'm', seq: 1, localId: '', ciphertext: 'mock-ciphertext', plain, createdAt: 1, updatedAt: 1,
    messageId: '', metadata: '',
  }] }],
  outbox: [{
    localId: 'local', original: marker, sessionId: 'session', cipher: 'mock-ciphertext', state: 'queued',
    attempts: 0, nextAt: 0, error: '', createdAt: 1, serverId: '', serverSeq: 0,
  }],
});

function platform() {
  const rows = new Map(), prefs = new Map();
  const fault = { rename: false, keyRemoval: false, readback: false, shortIo: false, crypto: false };
  const Tag = Object.fromEntries([
    'ALIAS', 'SECRET', 'RETURN_TYPE', 'ACCESSIBILITY', 'SYNC_TYPE', 'IS_PERSISTENT',
    'CONFLICT_RESOLUTION', 'RETURN_LIMIT', 'RETURN_OFFSET',
  ].map(name => [name, name]));
  const ReturnType = { ALL: 0, ATTRIBUTES: 1 };
  const checkAlias = query => {
    const alias = query.get(Tag.ALIAS);
    assert.ok(alias instanceof Uint8Array && alias.length > 0 && alias.length <= 256, 'Asset alias is binary');
    return Buffer.from(alias).toString('utf8');
  };
  const selectorsOnly = query => {
    assert.ok(query.size === 1 && query.has(Tag.ALIAS), 'write/remove selector has only alias');
    return checkAlias(query);
  };
  const checkSecret = value => {
    assert.ok(value instanceof Uint8Array && value.length > 0 && value.length <= 1024, 'Asset secret fits API15');
    return Uint8Array.from(value);
  };
  const asset = {
    Tag, ReturnType, Accessibility: { DEVICE_FIRST_UNLOCKED: 1 }, SyncType: { NEVER: 0 },
    ConflictResolution: { THROW_ERROR: 1 }, ErrorCode: { NOT_FOUND: 24000002 },
    async query(q) {
      const byAlias = q.has(Tag.ALIAS);
      if (q.get(Tag.RETURN_TYPE) === ReturnType.ALL) assert.ok(byAlias, 'no batch secret query');
      const found = byAlias ? [checkAlias(q)].filter(a => rows.has(a))
        : [...rows.keys()].slice(q.get(Tag.RETURN_OFFSET), q.get(Tag.RETURN_OFFSET) + q.get(Tag.RETURN_LIMIT));
      if (found.length === 0) throw code(24000002);
      return found.map(a => {
        const row = new Map([[Tag.ALIAS, Buffer.from(a)]]);
        if (q.get(Tag.RETURN_TYPE) === ReturnType.ALL) {
          if (fault.readback === true) { fault.readback = false; throw code(24000010); }
          row.set(Tag.SECRET, Uint8Array.from(rows.get(a)));
        }
        return row;
      });
    },
    async add(attrs) {
      const a = checkAlias(attrs);
      assert.equal(attrs.get(Tag.ACCESSIBILITY), 1);
      assert.equal(attrs.get(Tag.SYNC_TYPE), 0);
      assert.ok(!attrs.has(Tag.IS_PERSISTENT));
      assert.ok(!rows.has(a));
      rows.set(a, checkSecret(attrs.get(Tag.SECRET)));
    },
    async update(q, attrs) {
      const a = selectorsOnly(q);
      assert.ok(attrs.size === 1 && attrs.has(Tag.SECRET));
      assert.ok(rows.has(a));
      rows.set(a, checkSecret(attrs.get(Tag.SECRET)));
      if (fault.readback === 'update') fault.readback = true;
    },
    async remove(q) {
      const a = selectorsOnly(q);
      if (a === KEY && fault.keyRemoval) throw code(24000010);
      if (!rows.delete(a)) throw code(24000002);
    },
  };
  const nativeFile = async action => {
    try { return await action(); } catch (error) {
      if (error.code === 'ENOENT') throw code(13900002);
      throw error;
    }
  };
  const files = new Map();
  const fileIo = {
    OpenMode: {
      READ_ONLY: constants.O_RDONLY, WRITE_ONLY: constants.O_WRONLY, CREATE: constants.O_CREAT, TRUNC: constants.O_TRUNC,
    },
    open: (name, flags) => nativeFile(async () => {
      const handle = await open(name, flags);
      files.set(handle.fd, handle);
      return handle;
    }),
    async close(file) { files.delete(file.fd); await file.close(); },
    stat: fd => files.get(fd).stat(),
    fsync: fd => files.get(fd).sync(),
    read: async (fd, out, { offset }) =>
      (await files.get(fd).read(Buffer.from(out), 0, fault.shortIo ? Math.min(out.byteLength, 64) : out.byteLength, offset)).bytesRead,
    write: async (fd, bytes, { offset }) =>
      (await files.get(fd).write(Buffer.from(bytes), 0, fault.shortIo ? Math.min(bytes.byteLength, 64) : bytes.byteLength, offset)).bytesWritten,
    rename: async (from, to) => {
      if (fault.rename) throw code(13900042);
      await rename(from, to);
    },
    unlink: name => nativeFile(() => unlink(name)),
  };
  const cryptoFramework = {
    CryptoMode: { ENCRYPT_MODE: 0, DECRYPT_MODE: 1 },
    createRandom: () => ({ generateRandom: async n => ({ data: randomBytes(n) }) }),
    createSymKeyGenerator(alg) {
      assert.equal(alg, 'AES256');
      return { convertKey: async raw => {
        assert.equal(raw.data.length, 32);
        const key = Buffer.from(raw.data);
        return { key, clearMem: () => key.fill(0) };
      } };
    },
    createCipher(alg) {
      assert.equal(alg, 'AES256|GCM|NoPadding');
      let engine, encrypt;
      return {
        async init(mode, { key }, { algName, iv, aad, authTag }) {
          assert.equal(algName, 'GcmParamsSpec');
          assert.equal(iv.data.length, 12);
          assert.equal(authTag.data.length, 16);
          encrypt = mode === 0;
          engine = (encrypt ? createCipheriv : createDecipheriv)('aes-256-gcm', key, iv.data);
          engine.setAAD(aad.data);
          if (!encrypt) engine.setAuthTag(authTag.data);
        },
        async update({ data }) { return { data: engine.update(data) }; },
        async doFinal(last) {
          assert.equal(last, null);
          if (fault.crypto) throw code(17620001);
          assert.equal(engine.final().length, 0);
          return encrypt ? { data: engine.getAuthTag() } : null;
        },
      };
    },
  };
  const kits = {
    '@kit.AbilityKit': {}, '@kit.BasicServicesKit': {}, '@kit.AssetStoreKit': { asset },
    '@kit.ArkTS': { JSON, util: { TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } },
      TextDecoder: class extends TextDecoder { decodeToString(value) { return this.decode(value); } } },
      url: { URL: { parseURL: input => new URL(input) } } },
    '@kit.ArkData': { preferences: { getPreferences: async () => ({
      get: async (key, fallback) => prefs.get(key) ?? fallback,
      put: async (key, value) => prefs.set(key, value),
      flush: async () => {},
    }) } },
    '@kit.CryptoArchitectureKit': { cryptoFramework }, '@kit.CoreFileKit': { fileIo },
  };
  return { rows, prefs, fault, kits };
}

async function loadProduction(kits) {
  // Reuse preloaded source text and replace the independent module cache to simulate process restart.
  const sources = new Map(), modules = new Map();
  const wire = path.join(project, 'packages/wire/Index.ets');
  const start = path.join(project, 'entry/src/main/ets/service/NativeAccountStore.ets');
  const resolve = (id, file) => {
    if (id === '@happy/wire') return wire;
    const root = path.resolve(path.dirname(file), id);
    if (/\.[et]ts$/.test(root)) return root;
    return existsSync(root + '.ets') ? root + '.ets' : root + '.ts';
  };
  const es = text => ts.transpileModule(text, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } }).outputText;
  async function preload(file) {
    if (sources.has(file)) return;
    const js = es(await readFile(file, 'utf8'));
    sources.set(file, js);
    for (const [, id] of js.matchAll(/require\("([^"]+)"\)/g)) if (!(id in kits)) await preload(resolve(id, file));
  }
  function load(file) {
    if (modules.has(file)) return modules.get(file);
    const exports = {};
    modules.set(file, exports);
    new Function('require', 'exports', sources.get(file))(id => kits[id] ?? load(resolve(id, file)), exports);
    return exports;
  }
  await preload(start);
  return load(start);
}

async function setup(name) {
  const filesDir = path.join(scratch, name);
  await mkdir(filesDir);
  const p = platform();
  const restart = async () => (await loadProduction(p.kits)).createNativeAccountStore({ filesDir });
  const mod = await loadProduction(p.kits);
  const make = async () => mod.createNativeAccountStore({ filesDir });
  return { ...p, filesDir, restart, make, store: await make(), file: path.join(filesDir, CACHE) };
}
const signIn = (store, account = 'test-account', server = SERVER) =>
  store.saveCredentials(account, server, 'synthetic-token', 'synthetic-secret');

test('empty clear completes; preferences contain only a validated origin', { timeout: 5000 }, async () => {
  const { store, prefs } = await setup('empty');
  assert.equal(await store.loadCredentials(), null);
  await store.clearAccount('', SERVER);
  assert.deepEqual([...prefs.entries()], [['happy.server', SERVER]]);
  await assert.rejects(store.saveServer('https://name:password@storage.example'), /^Error: invalid_server$/);
  await assert.rejects(store.saveServer(`${SERVER}?token=example`), /^Error: invalid_server$/);
  assert.equal(await store.loadServer(), SERVER);
});

test('multi-KiB UTF-8 snapshot and outbox survive restart; tampering and missing keys fail closed', async () => {
  const { store, file, rows, prefs, restart, fault } = await setup('restart');
  await store.saveServer(SERVER);
  await signIn(store);
  const snapshot = cache('test-account', 71, marker.repeat(1024));
  fault.shortIo = true;
  await store.saveCache('test-account', snapshot);
  const encrypted = await readFile(file);
  assert.ok(encrypted.length > 1024 && !encrypted.includes(Buffer.from(marker)));
  assert.equal(rows.size, 2);
  assert.equal(rows.get(KEY).length, 32);
  assert.deepEqual([...prefs.values()], [SERVER]);
  const resumed = await restart();
  assert.equal((await resumed.loadCredentials()).accountId, 'test-account');
  assert.ok(JSON.stringify(await resumed.loadCache('test-account')) === JSON.stringify(snapshot), 'round trip matches');
  assert.equal(await resumed.loadCache('different-account'), null);
  encrypted[encrypted.length - 1] ^= 1;
  await writeFile(file, encrypted);
  await assert.rejects(resumed.loadCache('test-account'), /^Error: cache_open_failed$/);
  rows.delete(KEY);
  await assert.rejects(resumed.loadCache('test-account'), /^Error: cache_key_missing$/);
});

test('interrupted replacement, failed crypto and multibyte overflow preserve last committed snapshot', async () => {
  const { store, file, fault, restart, rows } = await setup('replace');
  await signIn(store);
  await store.saveCache('test-account', cache('test-account', 1));
  fault.crypto = true;
  await assert.rejects(store.saveCache('test-account', cache('test-account', 2)));
  fault.crypto = false;
  fault.rename = true;
  await assert.rejects(store.saveCache('test-account', cache('test-account', 2)), /^Error: cache_write_failed$/);
  assert.ok(!(await readFile(`${file}.pending`)).includes(Buffer.from(marker)));
  const resumed = await restart();
  assert.equal((await resumed.loadCache('test-account')).lastSeq, 1);
  const oversizedOutbox = cache('test-account', 2);
  oversizedOutbox.outbox[0].cipher = '🧪'.repeat(1048576);
  await assert.rejects(resumed.saveCache('test-account', oversizedOutbox), /^Error: cache_too_large$/);
  await assert.rejects(resumed.saveCredentials('other', OTHER, '🧪'.repeat(256), 'x'), /^Error: credentials_too_large$/);
  assert.ok(rows.has(ALIAS));
  fault.rename = false;
  await resumed.saveCache('test-account', cache('test-account', 3));
  assert.equal((await resumed.loadCache('test-account')).lastSeq, 3);
});

test('a large chat does not crowd durable pending sends out of the cache', async () => {
  const { store, restart } = await setup('large-chat');
  await signIn(store);
  const snapshot = cache('test-account', 9, '');
  snapshot.chats[0].messages[0].ciphertext = 'A'.repeat(4 * 1024 * 1024);
  snapshot.sessionsUpdatedAt = 42;
  snapshot.sessionsFullAt = 43;
  await store.saveCache('test-account', snapshot);
  const restored = await (await restart()).loadCache('test-account');
  assert.deepEqual(restored.chats, []);
  assert.deepEqual(restored.outbox, snapshot.outbox);
  assert.equal(restored.lastSeq, 9);
  assert.equal(restored.sessionsUpdatedAt, 42);
  assert.equal(restored.sessionsFullAt, 43);
});

test('save and logout queue across instances; late writes cannot recreate a logged-out snapshot', { timeout: 5000 }, async () => {
  const { store, make, rows, filesDir } = await setup('race');
  const second = await make();
  await signIn(store);
  const saving = store.saveCache('test-account', cache('test-account'));
  const clearing = second.clearAccount('test-account', SERVER);
  const late = assert.rejects(store.saveCache('test-account', cache('test-account', 2)), /^Error: cache_account_inactive$/);
  await Promise.all([saving, clearing, late]);
  assert.equal(await second.loadCredentials(), null);
  assert.equal(await second.loadCache('test-account'), null);
  assert.equal(rows.size, 0);
  assert.deepEqual(await readdir(filesDir), []);
  await signIn(second, 'different-account', OTHER);
  await store.clearAccount('test-account', SERVER);
  assert.equal((await second.loadCredentials()).accountId, 'different-account');
});

test('partial logout retires credentials immediately and restart retries key cleanup', async () => {
  const { store, rows, filesDir, fault, restart } = await setup('clear-retry');
  await signIn(store);
  await store.saveCache('test-account', cache('test-account'));
  fault.keyRemoval = true;
  await assert.rejects(store.clearAccount('', SERVER), /^Error: account_delete_failed$/);
  assert.ok(!rows.has(ALIAS) && rows.has(KEY));
  assert.deepEqual(await readdir(filesDir), []);
  assert.equal(await store.loadCache('test-account'), null);
  fault.keyRemoval = false;
  const resumed = await restart();
  assert.equal(await resumed.loadCredentials(), null);
  assert.equal(rows.size, 0);
});

test('same account on another server cannot inherit its old cache', async () => {
  const { store, rows } = await setup('servers');
  await signIn(store);
  await store.saveCache('test-account', cache('test-account'));
  await signIn(store, 'test-account', OTHER);
  assert.ok(!rows.has(KEY));
  assert.equal(await store.loadCache('test-account'), null);
  await store.saveCache('test-account', cache('test-account', 2));
  await store.saveServer(SERVER);
  assert.equal(await store.loadCredentials(), null);
  assert.equal(await store.loadCache('test-account'), null);
});

test('a same-account cache replay on a different server fails GCM authentication', async () => {
  const { store, rows, restart } = await setup('server-aad');
  await signIn(store);
  await store.saveCache('test-account', cache('test-account'));
  // Force mismatched secure metadata without going through the normal server switch, which wipes the key.
  const old = Buffer.from(rows.get(ALIAS)).toString('utf8');
  rows.set(ALIAS, Buffer.from(old.replace(SERVER, OTHER)));
  const resumed = await restart();
  await assert.rejects(resumed.loadCache('test-account'), /^Error: cache_open_failed$/);
});

test('legacy credentials survive but server-unbound cache and orphaned Asset slots are purged', async () => {
  const { store, rows, filesDir } = await setup('legacy');
  const scope = 'happy-harmony.cache.v1.test-account.';
  rows.set(ALIAS, Buffer.from('happy-credentials-v1:' + JSON.stringify({
    v: 1, accountId: 'test-account', serverUrl: SERVER, token: 'fixture-token', secret: 'fixture-secret',
  })));
  rows.set('happy-harmony.credentials.v1.test-account', rows.get(ALIAS));
  rows.set(scope + 'index', Buffer.from('happy-index-v1:' + JSON.stringify({
    v: 1, accountId: 'test-account', g: 2, slot: scope + '2',
  })));
  rows.set(scope + '2', Buffer.from('happy-cache-v1:test-account\n' + JSON.stringify(cache('test-account', 12))));
  for (let i = 3; i < 80; i++) rows.set(scope + i, Buffer.from('uncommitted'));
  rows.set('unrelated-asset', Buffer.from('untouched'));
  assert.equal((await store.loadCredentials()).accountId, 'test-account');
  assert.equal(await store.loadCache('test-account'), null);
  assert.deepEqual([...rows.keys()].sort(), [ALIAS, 'unrelated-asset'].sort());
  assert.deepEqual(await readdir(filesDir), []);
});

test('asset readback uncertainty does not destroy a committed credential', async () => {
  const { store, fault } = await setup('readback');
  await signIn(store);
  fault.readback = 'update';
  await assert.rejects(store.saveCredentials('test-account', SERVER, 'replacement-token', 'mock-secret'));
  assert.ok((await store.loadCredentials())?.token === 'replacement-token');
});

test('an Asset query error is not an absent account and empty logout can delete corrupt records', async () => {
  const { store, fault, rows } = await setup('unavailable');
  await signIn(store);
  fault.readback = true;
  await assert.rejects(store.loadCredentials(), /^Error: secure_storage_unavailable$/);
  assert.ok((await store.loadCredentials()) !== null);
  rows.set(ALIAS, Buffer.of(0xff));
  await assert.rejects(store.loadCredentials(), /^Error: secure_storage_malformed$/);
  await store.clearAccount('', SERVER);
  assert.equal(await store.loadCredentials(), null);
});
