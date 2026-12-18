import assert from 'node:assert/strict';
import { createHash, createHmac, createPrivateKey, createPublicKey, diffieHellman, randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const load = loadHostModules(new Map([['@kit.ArkTS', { JSON, url: { URL: { parseURL: input => new URL(input) } } }]]));
const { parseAgentPairingLink } = load('service/AgentPairingLink');
const { AgentPairingExchange, pairingEmojiIndices } = load('service/AgentPairingCrypto');
const { AgentPairingSession } = load('service/AgentPairingSession');
const { agentPairingEmoji } = load('service/AgentPairingEmoji');
const { AgentAccountStore } = load('service/AgentAccountStore');
const { AgentEnrollment } = load('service/AgentEnrollment');
const emoji = readFileSync(new URL('../../happy-android/crypto/src/main/resources/pairing/emoji.txt', import.meta.url), 'utf8').split('\n');
const pkcs8 = Buffer.from('302e020100300506032b656e04220420', 'hex');
const spki = Buffer.from('302a300506032b656e032100', 'hex');
const privateKey = bytes => createPrivateKey({ key: Buffer.concat([pkcs8, bytes]), format: 'der', type: 'pkcs8' });
const crypto = {
  random: randomBytes,
  scalarMultBase: bytes => createPublicKey(privateKey(bytes)).export({ type: 'spki', format: 'der' }).subarray(-32),
  scalarMult(secret, peer) {
    try {
      return diffieHellman({ privateKey: privateKey(secret),
        publicKey: createPublicKey({ key: Buffer.concat([spki, peer]), format: 'der', type: 'spki' }) });
    } catch { return new Uint8Array(32); }
  },
  sha256: value => createHash('sha256').update(value).digest(),
  hmacSha256: (key, value) => createHmac('sha256', key).update(value).digest(),
};

const now = 1797583383579;
const token = Buffer.alloc(32, 3);
const body = { v: 2, u: 'https://agent.example.com', n: 'Happy Agent', e: now + 12345, t: token.toString('base64url') };
const encode = (value, prefix = 'happy://direct?') => prefix + Buffer.from(JSON.stringify(value)).toString('base64url');
const hex = value => Buffer.from(value).toString('hex');
const decodeHex = value => Buffer.from(value, 'hex');

test('agent direct QR parses canonical HTTPS and legacy Tailcat fields without mixing modes', () => {
  const link = parseAgentPairingLink(encode(body, 'https://link.happy.page/#1/direct?'), now);
  assert.equal(link.port, 443);
  assert.equal(link.publicOrigin, 'https://agent.example.com');
  assert.equal(hex(link.token), hex(token));
  assert.equal(parseAgentPairingLink(encode({ ...body, u: 'https://[::1]:8443' }), now).port, 8443);
  const { u, ...other } = body;
  const legacy = parseAgentPairingLink(encode({ ...other, v: 1, a: 'tcFixedVectorAddress', p: 24781 }), now);
  assert.equal(legacy.port, 24781);
  assert.equal(legacy.publicOrigin, '');
  link.clear();
  assert.equal(hex(link.token), '00'.repeat(32));
});

test('agent direct QR refuses ambiguous origins, malformed tokens, unsupported versions and expired offers', () => {
  for (const u of ['http://127.0.0.1', 'https://agent.example.com/', 'https://AGENT.example.com',
    'https://agent.example.com:443', 'https://0127.0.0.1', 'https://x@y.example.com',
    'https://agent.example.com/path', 'https://agent.example.com?key=x', 'https://agent.example.com#x',
    'https://agent.example.com\\', 'https://example.com:0']) {
    assert.throws(() => parseAgentPairingLink(encode({ ...body, u }), now), /agent_pair_code_invalid/, u);
  }
  for (const fields of [{ a: null }, { p: 443 }, { n: 'x\n' }, { t: body.t + '=' }, { e: undefined }]) {
    assert.throws(() => parseAgentPairingLink(encode({ ...body, ...fields }), now), /agent_pair_code_invalid/);
  }
  assert.throws(() => parseAgentPairingLink(encode({ ...body, e: now }), now), /agent_pair_code_expired/);
  assert.throws(() => parseAgentPairingLink(encode({ ...body, v: 3 }), now), /agent_pair_update_required/);
});

test('pairing crypto matches official direct and Tailcat vectors and checks the daemon proof', () => {
  const fixed = [
    { address: 'tcFixedVectorAddress', port: 24781, names: ['🌀', '👗', '⏳', '👟'],
      transcript: '919140a78d542ec0999e8b045e9b368c94a5cc2d90d6c92e7f14e8d6d302eb08',
      mobile: '56562cd319819213d10c33fd9e508fffb19343d84b14882ecfc550c058181d85',
      daemon: '81fa0f2f506f539f4ca3f22eeeac675850f3cd902719f14799fc6519266893c9',
      device: '05bf38156a0b81046b4e15f584760e0e8996efe81239e5efe4560fef29c20aeb' },
    { address: 'https://agent.example.com', port: 443, names: ['🌎', '🍞', '🔴', '🏆'],
      transcript: '8a1f7f7897aea5036ac00ffc02588c564eeb7e62fb7b526cce3510480e32358b',
      mobile: 'c5831f3f84beb716dd93db6eb9dc4161f2d12330e57100ed0fd032a88f5ab8ab',
      daemon: 'ccc53b9465872a38e8f1b918971a5c2ea40ca498434704dbe51838a6f9d0cafb',
      device: '3fe98bcd45388b9180b5de36c4dfb094ee89d7a86b4c0e78d2bb394a2a5e2132' },
  ];
  assert.equal(emoji.length, 333);
  assert.deepEqual(pairingEmojiIndices(Buffer.from([...Array(32).keys()])).map(index => emoji[index]), ['💍', '☔️', '📅', '🍞']);
  const daemonKey = crypto.scalarMultBase(Buffer.alloc(32, 2));
  for (const vector of fixed) {
    const phone = new AgentPairingExchange(crypto, Buffer.alloc(32, 1), Buffer.alloc(32, 4));
    assert.equal(hex(phone.commitment), 'ae75325169fe3b8d8571df1c5fd015ef9989051a0363e780322a09ebf2430caf');
    const secrets = phone.derive(daemonKey, Buffer.alloc(32, 5), token, vector.address, vector.port);
    assert.equal(hex(secrets.transcriptHash), vector.transcript);
    assert.equal(hex(secrets.mobileProof()), vector.mobile);
    assert.equal(hex(secrets.acceptDaemonProof(decodeHex(vector.daemon))), vector.device);
    assert.equal(secrets.acceptDaemonProof(secrets.mobileProof()), null);
    assert.deepEqual(secrets.indices().map(index => emoji[index]), vector.names);
    assert.equal(phone.derive(daemonKey, Buffer.alloc(32), token, vector.address, vector.port), null);
    secrets.clear();
    assert.throws(() => secrets.mobileProof(), /agent_pair_cancelled/);
  }
  const bad = new AgentPairingExchange(crypto);
  assert.equal(bad.derive(Buffer.alloc(32), Buffer.alloc(32), token, 'tc', 1), null);
});

function handshakeFixture(mode = 'match', offer = parseAgentPairingLink(encode(body), now)) {
  const route = '/v0/mobile-connector/handshake';
  const handshake = Buffer.alloc(32, 6).toString('base64url');
  const calls = [];
  let release;
  const postponed = new Promise(resolve => { release = resolve; });
  let next = 0;
  const session = new AgentPairingSession(offer, {
    async request(method, url, bearer, body, timeout) {
      calls.push([method, url]);
      assert.ok(timeout > 0 && timeout <= 28000);
      if (url === route) {
        assert.equal(bearer, token.toString('base64url'));
        const request = JSON.parse(body);
        assert.equal(hex(Buffer.from(request.commitment, 'base64url')),
          'ae75325169fe3b8d8571df1c5fd015ef9989051a0363e780322a09ebf2430caf');
        if (mode === 'cancel_during_start') await postponed;
        if (mode === 'redirect') return { status: 307, body: '{}' };
        return { status: 200, body: JSON.stringify({
          handshakeId: handshake, publicKey: Buffer.from(crypto.scalarMultBase(Buffer.alloc(32, 2))).toString('base64url'),
          nonce: Buffer.alloc(32, 5).toString('base64url'), expiresAt: now + 10000,
        }) };
      }
      assert.equal(bearer, handshake);
      if (url.endsWith('/reject')) return { status: 200, body: '{}' };
      if (url.endsWith('/reveal')) {
        assert.equal(hex(Buffer.from(JSON.parse(body).nonce, 'base64url')), '04'.repeat(32));
        return { status: 200, body: '{"status":"verifying"}' };
      }
      if (url.endsWith('/confirm')) {
        assert.equal(hex(Buffer.from(JSON.parse(body).mac, 'base64url')),
          'c5831f3f84beb716dd93db6eb9dc4161f2d12330e57100ed0fd032a88f5ab8ab');
        return { status: 200, body: '{"status":"verifying"}' };
      }
      assert.equal(url, route + '?wait=25');
      const daemonProof = mode === 'match' ? 'ccc53b9465872a38e8f1b918971a5c2ea40ca498434704dbe51838a6f9d0cafb'
        : '00'.repeat(32);
      return { status: 200, body: JSON.stringify({ status: 'completed', deviceId: 'fixture-device',
        mac: Buffer.from(daemonProof, 'hex').toString('base64url') }) };
    },
  }, { ...crypto, random: () => Buffer.alloc(32, ++next === 1 ? 1 : 4) }, () => now);
  return { session, calls, route, release };
}

test('Agent handshake waits for explicit confirmation and returns credentials only after valid daemon proof', async () => {
  const ok = handshakeFixture();
  assert.deepEqual((await ok.session.start('Test phone')).map(index => emoji[index]), ['🌎', '🍞', '🔴', '🏆']);
  assert.deepEqual(ok.calls, [['POST', ok.route], ['POST', ok.route + '/reveal']]);
  const device = await ok.session.confirm();
  assert.equal(device.deviceId, 'fixture-device');
  assert.equal(hex(Buffer.from(device.deviceToken, 'base64url')),
    '3fe98bcd45388b9180b5de36c4dfb094ee89d7a86b4c0e78d2bb394a2a5e2132');
  assert.deepEqual(ok.calls.slice(2), [['POST', ok.route + '/confirm'], ['GET', ok.route + '?wait=25']]);
  await ok.session.cancel();
  assert.equal(ok.calls.length, 4);
  const wrong = handshakeFixture('mismatch');
  await wrong.session.start('Test phone');
  await assert.rejects(() => wrong.session.confirm(), /agent_pair_proof_invalid/);
  assert.equal(wrong.calls.at(-1)[1], wrong.route + '/reject');
});

test('Agent handshake rejects late starts after cancellation and does not continue on a redirect', async () => {
  const pending = handshakeFixture('cancel_during_start');
  const start = pending.session.start('Test phone');
  await pending.session.cancel();
  pending.release();
  await assert.rejects(start, /agent_pair_cancelled/);
  assert.deepEqual(pending.calls, [['POST', pending.route], ['POST', pending.route + '/reject']]);
  const redirect = handshakeFixture('redirect');
  await assert.rejects(() => redirect.session.start('Test phone'), /agent_pair_response_invalid/);
  assert.equal(redirect.calls.length, 1);
});

function custodyFixture() {
  const records = new Map([['happy-harmony.credentials.v1.active', Buffer.from('unrelated relay account')]]);
  const read = [];
  return {
    records, read, failWrite: false,
    async readValue(alias) { read.push(alias); return records.has(alias) ? Uint8Array.from(records.get(alias)) : null; },
    store() {
      return new AgentAccountStore({
        read: alias => this.readValue(alias),
        write: async (alias, value) => {
          if (this.failWrite) throw Error('fixture write interrupted');
          records.set(alias, Uint8Array.from(value));
        },
        remove: async alias => { records.delete(alias); },
        listAliases: async () => Array.from(records.keys()),
      }, crypto.sha256);
    }
  };
}

test('Harmony displays the full official verified pairing emoji table in the same order', () => {
  const official = emoji.filter(Boolean);
  assert.equal(official.length, 333);
  for (let i = 0; i < official.length; i++) {
    assert.deepEqual(agentPairingEmoji([i, 0, i, 0]), [official[i], official[0], official[i], official[0]]);
  }
  assert.throws(() => agentPairingEmoji([0, 1, 2, 333]), /agent_pair_response_invalid/);
});

test('Agent enrollment compares emoji, confirms proof, retries custody without replaying pairing, and isolates relay storage', async () => {
  const custody = custodyFixture();
  const events = [];
  let fixture;
  const enrollment = new AgentEnrollment(custody.store(), link => {
    fixture = handshakeFixture('match', link);
    return fixture.session;
  }, view => events.push(view), () => now);
  await enrollment.begin(encode(body));
  assert.equal(events.at(-1).phase, 'compare');
  assert.deepEqual(events.at(-1).emoji, ['🌎', '🍞', '🔴', '🏆']);
  assert.equal(custody.records.size, 1);
  assert.equal(fixture.calls.length, 2);

  custody.failWrite = true;
  await enrollment.confirm();
  assert.equal(events.at(-1).phase, 'saveFailed');
  assert.equal(custody.records.size, 1);
  assert.equal(fixture.calls.length, 4);
  custody.failWrite = false;
  await enrollment.retrySave();
  assert.equal(fixture.calls.length, 4);
  assert.equal(events.at(-1).phase, 'paired');
  assert.ok(!JSON.stringify(events).includes('deviceToken'));

  const reopened = custody.store();
  const [account] = await reopened.list();
  assert.deepEqual(account, events.at(-1).account);
  const saved = await reopened.load(account.id);
  assert.equal(saved.connection.publicOrigin, body.u);
  assert.equal(saved.connection.deviceId, 'fixture-device');
  const relayAlias = 'happy-harmony.credentials.v1.active';
  assert.equal(await reopened.load(relayAlias), null);
  await assert.rejects(() => reopened.remove(relayAlias), /agent_account_invalid/);
  assert.ok(!custody.read.includes(relayAlias));
  await reopened.remove(account.id);
  assert.equal((await reopened.list()).length, 0);
  assert.ok(custody.records.has(relayAlias));
});

test('Agent enrollment rejects mismatches and invalid proofs without storing a connection', async () => {
  for (const rejectLocally of [true, false]) {
    const custody = custodyFixture();
    const events = [];
    let fixture;
    const enrollment = new AgentEnrollment(custody.store(), link => {
      fixture = handshakeFixture('mismatch', link);
      return fixture.session;
    }, view => events.push(view), () => now);
    await enrollment.begin(encode(body));
    if (rejectLocally) enrollment.reject();
    else await enrollment.confirm();
    assert.equal(events.at(-1).phase, 'failed');
    assert.equal(events.at(-1).error, rejectLocally ? 'agent_pair_mismatch' : 'agent_pair_proof_invalid');
    assert.equal(fixture.calls.at(-1)[1], fixture.route + '/reject');
    assert.deepEqual(await custody.store().list(), []);
  }
});

test('native HTTPS pairing adapter requests system certificate validation and never follows a redirect', async () => {
  const requests = [];
  let closed = 0;
  const { NativeAgentHttps } = loadHostModules(new Map([
    ['@kit.ArkTS', { JSON, url: { URL: { parseURL: input => new URL(input) } } }],
    ['@kit.RemoteCommunicationKit', { rcp: {
      Request: class {
        constructor(url, method, headers, body) { Object.assign(this, { url, method, headers, body }); }
      },
      createSession(config) {
        assert.equal(config.requestConfiguration.transfer.autoRedirect, false);
        assert.equal(config.requestConfiguration.security.remoteValidation, 'system');
        return {
          async fetch(request) { requests.push(request); return { statusCode: 307 }; },
          close() { closed++; },
        };
      },
    } }],
  ]))('api/NativeAgentHttps');
  const transport = new NativeAgentHttps('https://agent.example.com');
  const bearer = token.toString('base64url');
  for (const route of ['//unrelated.example/v0/mobile-connector/handshake', '/v0/mobile-connector/../auth']) {
    await assert.rejects(() => transport.request('POST', route, bearer, '{}', 1000), /agent_pair_request_invalid/);
  }
  assert.equal(requests.length, 0);
  const reply = await transport.request('POST', '/v0/mobile-connector/handshake', bearer, '{}', 1000);
  assert.equal(reply.status, 307);
  assert.equal(requests[0].url, 'https://agent.example.com/v0/mobile-connector/handshake');
  assert.equal(requests[0].headers.Authorization, 'Bearer ' + bearer);
  assert.equal(closed, 1);
});
