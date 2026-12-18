import '../../../scripts/test-scratch.mjs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createCipheriv, createDecipheriv, createHmac, randomBytes } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const require = createRequire(import.meta.url);
const naclDir = fileURLToPath(new URL('../packages/nacl/', import.meta.url));
const headers = [process.env.HAPPY_NODE_NAPI_INCLUDE, resolve(process.execPath, '../../include/node'),
  '/opt/homebrew/include/node', '/usr/local/include/node', '/usr/include/node']
  .find(path => path && existsSync(join(path, 'node_api.h')));
assert.ok(headers || process.env.HAPPY_NACL_NODE, 'Set HAPPY_NODE_NAPI_INCLUDE or HAPPY_NACL_NODE');
const addon = process.env.HAPPY_NACL_NODE ?? join(process.env.TMPDIR, 'happy_nacl_attachments.node');
if (!process.env.HAPPY_NACL_NODE) {
  const linker = process.platform === 'darwin' ? ['-bundle', '-undefined', 'dynamic_lookup'] : ['-shared'];
  execFileSync(process.env.CLANG ?? 'clang', ['-std=c11', '-O2', '-fPIC', '-DHAPPY_NAPI_HOST', '-I', headers, ...linker,
    join(naclDir, 'src/bridge.c'), join(naclDir, 'vendor/tweetnacl/tweetnacl.c'), '-o', addon], { stdio: 'inherit' });
}
const nacl = require(resolve(addon));
const vectors = JSON.parse(readFileSync(new URL(
  '../../happy-android/crypto/src/test/resources/happy-ts-vectors.json', import.meta.url,
), 'utf8'));
const unhex = value => new Uint8Array(Buffer.from(value, 'hex'));
const hex = value => Buffer.from(value).toString('hex');
const asBuffer = value => new Uint8Array(value).buffer;
const testToken = 'fixture-token';
const sessionId = 'session-fixture';
const attachmentRoute = `/v1/sessions/${sessionId}/attachments/`;
const fixtureRef = 'sessions/' + sessionId + '/attachments/fixture.enc';
const { dataKeyHex, blobKeyHex } = vectors.accountEncryption[0];
const dataKey = unhex(dataKeyHex);
const imageBytes = readFileSync(new URL(
  '../../happy-android/app/src/main/res/drawable-nodpi/onboarding_tools_more.jpg', import.meta.url,
));
const cliImageBytes = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aQn0AAAAASUVORK5CYII=', 'base64');
const imageDraft = (id = 'draft', bytes = imageBytes) =>
  ({ id, bytes, mimeType: 'image/jpeg', name: `${id}.jpg`, width: 1280, height: 704 });

// Host bridge for the SDK only: real loopback TCP and streaming bytes; the actual ETS
// NativeAttachmentTransport configures redirect, limits, timeout and request destination.
let cancellations = 0;
const rcp = {
  Request: class {
    constructor(url, method, headers, body) { Object.assign(this, { url, method, headers, body }); }
  },
  createSession({ requestConfiguration }) {
    assert.equal(requestConfiguration.transfer.autoRedirect, false);
    assert.equal(requestConfiguration.security.remoteValidation, 'system');
    const controller = new AbortController();
    return {
      async fetch(request) {
        const reply = await fetch(request.url, { method: request.method, headers: request.headers, body: request.body,
          redirect: 'manual', signal: controller.signal });
        if (reply.body !== null) for await (const chunk of reply.body) request.destination(asBuffer(chunk));
        return { statusCode: reply.status };
      },
      cancel() { cancellations++; controller.abort(); },
      close() { controller.abort(); },
    };
  },
};
const load = loadHostModules(new Map([
  ['@kit.ArkTS', { JSON, url: { URL: { parseURL: input => new URL(input) } } }],
  ['@kit.RemoteCommunicationKit', { rcp }],
]));
const { RelayAttachments, RelayAttachmentPlainLimit, RelayAttachmentLimit, readRelayAttachment, relayAttachmentPolicy,
  relayAttachmentAllowed, relayAttachmentBlobKey } = load('service/RelayAttachments');
const { NativeAttachmentTransport } = load('api/NativeAttachmentTransport');
const { PortableCrypto } = load('service/PortableCrypto');
const nativeTransport = new NativeAttachmentTransport();
const knownTime = 1797583383579;
const service = new RelayAttachments(nativeTransport, nacl, () => knownTime);
const scope = (serverUrl, options = {}) => ({ serverUrl, token: testToken, sessionId, dataKey, isCurrent: () => true, ...options });

function bytesMatch(actual, expected, what) {
  assert.ok(Buffer.from(actual).equals(Buffer.from(expected)), `${what}: byte mismatch`);
}

async function withServer(handler, work) {
  const errors = [];
  const server = createServer((request, response) => {
    Promise.resolve().then(() => handler(request, response)).catch(error => {
      errors.push(error);
      response.destroy();
    });
  });
  await new Promise((ok, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', ok);
  });
  const port = server.address().port;
  try { await work(`http://127.0.0.1:${port}`); }
  finally {
    await new Promise((done, reject) => server.close(error => error ? reject(error) : done()));
    assert.equal(errors.length, 0, errors[0]?.message ?? 'unexpected fixture failure');
  }
}

async function bodyOf(request) {
  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  return Buffer.concat(chunks);
}

function json(response, data) {
  response.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(data));
}

function bearer(request, expected) {
  assert.ok(request.headers.authorization === expected, 'wrong credential scope');
  assert.equal(request.headers.cookie, undefined);
}

// Independently reproduce the CLI's deriveKey + decryptBlob byte layout.
function referenceKey(key) {
  const chain = createHmac('sha512', 'Happy Blobs Master Seed').update(key).digest().subarray(32);
  return createHmac('sha512', chain).update('\0session').digest().subarray(0, 32);
}
function cliOpenBlob(bundle) {
  return nacl.secretboxOpen(bundle.subarray(24), bundle.subarray(0, 24), referenceKey(dataKey));
}
function cliSealBlob(plain) {
  const nonce = randomBytes(24);
  return Buffer.concat([nonce, nacl.secretboxEasy(plain, nonce, referenceKey(dataKey))]);
}

test('session blob derivation reproduces captured Android/TS vectors', () => {
  for (const entry of vectors.accountEncryption) {
    bytesMatch(relayAttachmentBlobKey(unhex(entry.dataKeyHex), nacl), unhex(entry.blobKeyHex), 'Happy Blobs session key');
  }
  bytesMatch(referenceKey(dataKey), unhex(blobKeyHex), 'CLI session key');
});

test('local PUT forwards authentic bytes and file envelope before an image-only user record', async () => {
  const legs = [];
  let uploaded;
  await withServer(async (req, res) => {
    legs.push(`${req.method} ${req.url}`);
    bearer(req, `Bearer ${testToken}`);
    if (req.url === attachmentRoute + 'request-upload') {
      assert.deepEqual(JSON.parse(await bodyOf(req)), { filename: 'draft.jpg', size: imageBytes.length + 40 });
      json(res, { ref: fixtureRef, uploadUrl: 'http://localhost:1' + attachmentRoute + 'fixture.enc', method: 'PUT' });
    } else if (req.method === 'PUT') {
      assert.equal(req.headers['content-type'], 'application/octet-stream');
      uploaded = await bodyOf(req);
      bytesMatch(cliOpenBlob(uploaded), imageBytes, 'CLI decrypts Harmony upload');
      json(res, { ok: true });
    } else if (req.url === attachmentRoute + 'request-download') {
      assert.deepEqual(JSON.parse(await bodyOf(req)), { ref: fixtureRef });
      json(res, { downloadUrl: 'http://localhost:1' + attachmentRoute + 'fixture.enc' });
    } else {
      assert.equal(req.method, 'GET');
      res.end(uploaded);
    }
  }, async origin => {
    const prepared = await service.prepare(scope(origin), { flavor: 'codex' }, '', [imageDraft()]);
    assert.equal(prepared.send, true);
    assert.deepEqual(prepared.uploadedIds, ['draft']);
    assert.deepEqual(prepared.rejectedIds, []);
    assert.deepEqual(prepared.failedIds, []);
    assert.equal(prepared.records.length, 1);
    const record = prepared.records[0];
    assert.match(record.content.data.id, /^[\da-f]{8}-[\da-f]{4}-4[\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$/);
    assert.deepEqual(record, { role: 'session', content: { type: 'session', data: {
      id: record.content.data.id, time: knownTime, role: 'user',
      ev: { t: 'file', ref: fixtureRef, name: 'draft.jpg', size: imageBytes.length, image: { width: 1280, height: 704 } },
    } } });

    // The blob is secretbox; the *file event* travels through the session's normal AES envelope,
    // ahead of text, instead of transmitting the ref or filename as message plaintext.
    const wireCrypto = { random: randomBytes, aesSeal(key, nonce, plain) {
      const aes = createCipheriv('aes-256-gcm', key, nonce);
      return Buffer.concat([aes.update(plain), aes.final(), aes.getAuthTag()]);
    } };
    const sealed = [...prepared.records, { role: 'user', content: { type: 'text', text: '' } }]
      .map(value => PortableCrypto.sealPayload(dataKey, Buffer.from(JSON.stringify(value)), wireCrypto));
    const cliRecords = sealed.map(content => {
      const bytes = Buffer.from(content, 'base64');
      assert.equal(bytes[0], 0);
      const aes = createDecipheriv('aes-256-gcm', dataKey, bytes.subarray(1, 13));
      aes.setAuthTag(bytes.subarray(-16));
      return JSON.parse(Buffer.concat([aes.update(bytes.subarray(13, -16)), aes.final()]));
    });
    assert.equal(readRelayAttachment(cliRecords[0]).mimeType, 'image/jpeg');
    assert.deepEqual(cliRecords[1], { role: 'user', content: { type: 'text', text: '' } });
    bytesMatch(await service.download(scope(origin), fixtureRef), imageBytes, 'Harmony authenticates local download');
  });
  assert.deepEqual(legs, ['POST ' + attachmentRoute + 'request-upload', 'PUT ' + attachmentRoute + 'fixture.enc',
    'POST ' + attachmentRoute + 'request-download', 'GET ' + attachmentRoute + 'fixture.enc']);
});

test('presigned POST sends S3 fields first and GET decodes a CLI-compatible blob without relay credentials', async () => {
  let uploadSeen = false;
  let corrupted = false;
  const incoming = cliSealBlob(cliImageBytes);
  await withServer(async (req, res) => {
    bearer(req, undefined);
    if (req.method === 'POST') {
      assert.equal(req.url, '/bucket?sig=a%2Bb%2Fc');
      const multipart = await new Response(await bodyOf(req), { headers: { 'Content-Type': req.headers['content-type'] } }).formData();
      assert.deepEqual([...multipart.keys()], ['key', 'policy', 'x-amz-signature', 'file']);
      assert.equal(multipart.get('key'), fixtureRef);
      assert.equal(multipart.get('policy'), 'test-policy==');
      assert.equal(multipart.get('x-amz-signature'), 'test-signature');
      const file = multipart.get('file');
      assert.equal(file.name, 'blob');
      assert.equal(file.type, 'application/octet-stream');
      bytesMatch(cliOpenBlob(new Uint8Array(await file.arrayBuffer())), imageBytes, 'multipart encrypted file part');
      uploadSeen = true;
      res.writeHead(204).end();
    } else {
      assert.equal(req.method, 'GET');
      assert.equal(req.url, '/object?signature=a%2Bb%2Fc');
      const blob = Buffer.from(incoming);
      if (corrupted) blob[24] ^= 1;
      res.end(blob);
    }
  }, async objectStore => {
    await withServer(async (req, res) => {
      bearer(req, `Bearer ${testToken}`);
      if (req.url === attachmentRoute + 'request-upload') {
        assert.deepEqual(JSON.parse(await bodyOf(req)), { filename: 'draft.jpg', size: imageBytes.length + 40 });
        json(res, { ref: fixtureRef, uploadUrl: objectStore + '/bucket?sig=a%2Bb%2Fc', method: 'POST',
          formFields: { key: fixtureRef, policy: 'test-policy==', 'x-amz-signature': 'test-signature' } });
      } else {
        assert.deepEqual(JSON.parse(await bodyOf(req)), { ref: fixtureRef });
        json(res, { downloadUrl: objectStore + '/object?signature=a%2Bb%2Fc' });
      }
    }, async origin => {
      const prepared = await service.prepare(scope(origin), { flavor: 'claude' }, 'check this', [imageDraft()]);
      assert.equal(prepared.records.length, 1);
      assert.equal(uploadSeen, true);
      const remote = { role: 'session', content: { type: 'session', data: { id: 'cli-event', time: knownTime, role: 'user',
        ev: { t: 'file', ref: fixtureRef, name: 'cli.png', size: cliImageBytes.length, mimeType: 'image/png' },
      } } };
      const decoded = readRelayAttachment(remote);
      assert.equal(decoded.mimeType, 'image/png');
      assert.equal(decoded.image, undefined);
      bytesMatch(await service.download(scope(origin), decoded.ref), cliImageBytes, 'Harmony reads CLI-style blob');
      corrupted = true;
      await assert.rejects(service.download(scope(origin), decoded.ref), /^Error: attachment_decrypt_failed$/);
      await assert.rejects(service.download(scope(origin), 'sessions/other/attachments/fixture.enc'), /attachment_ref_invalid/);
    });
  });
});

test('harness policy follows defaults and rig overrides, including exact types, wildcard and byte budget', async () => {
  const policy = (capabilities, version = 1, flavor = 'gemini') => ({ client: { id: 'rig' }, rigMetadataVersion: version,
    flavor, capabilities: { attachments: capabilities } });
  for (const flavor of ['', 'claude', 'codex']) assert.equal(relayAttachmentPolicy({ flavor }).enabled, true);
  for (const flavor of ['gemini', 'openclaw', 'grok', 'custom']) assert.equal(relayAttachmentPolicy({ flavor }).enabled, false);
  assert.equal(relayAttachmentPolicy(null).enabled, true);
  assert.equal(relayAttachmentPolicy(policy(null, 0, 'codex')).enabled, true);
  assert.equal(relayAttachmentPolicy(policy(null, 1, 'codex')).enabled, false);
  assert.equal(relayAttachmentPolicy(policy({ enabled: false, maxBytes: 16, mediaTypes: ['image/*'] }, 1, 'codex')).enabled, false);
  const strict = relayAttachmentPolicy(policy({ enabled: true, maxBytes: 16, mediaTypes: ['image/jpeg'] }));
  assert.equal(relayAttachmentAllowed(strict, 'image/jpeg', 0), true);
  assert.equal(relayAttachmentAllowed(strict, 'image/jpeg', 16), true);
  assert.equal(relayAttachmentAllowed(strict, 'image/jpeg', 17), false);
  assert.equal(relayAttachmentAllowed(strict, 'image/png', 8), false);
  const permissive = relayAttachmentPolicy(policy({ enabled: true, maxBytes: RelayAttachmentLimit, mediaTypes: ['image/*'] }));
  assert.equal(relayAttachmentAllowed(permissive, 'image/png', RelayAttachmentPlainLimit), true);
  assert.equal(relayAttachmentAllowed(permissive, 'image/png', RelayAttachmentPlainLimit + 1), false);
  assert.equal(relayAttachmentAllowed(permissive, 'text/plain', 8), false);
  const noNetwork = { request() { assert.fail('unsupported attachments must not use the network'); } };
  const guarded = new RelayAttachments(noNetwork, nacl);
  const supported = await guarded.prepare(scope('http://127.0.0.1'), { flavor: 'gemini' }, 'keep my text', [imageDraft()]);
  assert.deepEqual(supported, { send: true, records: [], uploadedIds: [], rejectedIds: ['draft'], failedIds: [] });
  const imageOnly = await guarded.prepare(scope('http://127.0.0.1'), { flavor: 'gemini' }, ' ', [imageDraft()]);
  assert.equal(imageOnly.send, false);
});

test('partial upload emits only successful file records; a stale session stops before the next leg', async () => {
  let current = true;
  let postCount = 0;
  let putCount = 0;
  await withServer(async (req, res) => {
    bearer(req, `Bearer ${testToken}`);
    if (req.method === 'POST') {
      postCount++;
      const { filename } = JSON.parse(await bodyOf(req));
      if (filename === 'bad.jpg') res.writeHead(413).end();
      else if (filename === 'invalid-method.jpg') {
        json(res, { ref: fixtureRef, uploadUrl: 'http://localhost:1' + attachmentRoute + 'fixture.enc', method: 'PATCH' });
      } else {
        if (filename === 'stale.jpg') current = false;
        json(res, { ref: fixtureRef, uploadUrl: 'http://localhost:1' + attachmentRoute + 'fixture.enc' });
      }
    } else {
      putCount++;
      bytesMatch(cliOpenBlob(await bodyOf(req)), imageBytes, 'successful upload after failures');
      res.writeHead(200).end();
    }
  }, async origin => {
    const live = scope(origin, { isCurrent: () => current });
    const mixed = await service.prepare(live, { flavor: 'claude' }, '', [imageDraft('bad'), imageDraft('ok'), imageDraft('invalid-method')]);
    assert.equal(mixed.send, true);
    assert.deepEqual(mixed.uploadedIds, ['ok']);
    assert.deepEqual(mixed.failedIds, ['bad', 'invalid-method']);
    const failed = await service.prepare(live, { flavor: 'claude' }, '', [imageDraft('bad')]);
    assert.equal(failed.send, false);
    await assert.rejects(service.prepare(live, { flavor: 'claude' }, 'do not send', [imageDraft('stale')]), /stale_request/);
  });
  assert.equal(postCount, 5);
  assert.equal(putCount, 1);
});

test('redirects are not followed and native transport cancels a download over its byte budget', async () => {
  let followed = 0;
  await withServer((_req, res) => { followed++; res.end(); }, async target => {
    await withServer((req, res) => {
      if (req.url === '/redirect') res.writeHead(307, { Location: target }).end();
      else res.end(Buffer.alloc(9));
    }, async origin => {
      const headers = new Map([['Authorization', 'Bearer ' + testToken]]);
      const redirect = await nativeTransport.request('GET', origin + '/redirect', headers, undefined, 64, 1000);
      assert.equal(redirect.status, 307);
      const previous = cancellations;
      await assert.rejects(nativeTransport.request('GET', origin + '/limit', new Map(), undefined, 8, 1000),
        /attachment_request_failed/);
      assert.equal(cancellations, previous + 1);
    });
  });
  assert.equal(followed, 0);
});
