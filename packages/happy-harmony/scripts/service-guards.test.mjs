// Host tests for pure connection/identity/error projection, outside the HAP source tree.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const load = loadHostModules(new Map([['@kit.ArkTS', { url: { URL: { parseURL: input => new URL(input) } } }]]));
const { parseEndpoint, transientSynchronization, deepLinkTarget, updateIdentity } = load('service/ServiceGuards');

test('requires HTTPS except on loopback; rejects URL credentials, paths and queries', () => {
  assert.equal(parseEndpoint(' http://127.0.0.1:3005/ ')?.httpUrl, 'http://127.0.0.1:3005');
  assert.equal(parseEndpoint(' http://127.0.0.1:3005/ ')?.socketUrl, 'ws://127.0.0.1:3005/v1/updates/?EIO=4&transport=websocket');
  assert.equal(parseEndpoint('http://example.test'), null);
  assert.equal(parseEndpoint('https://example.test')?.socketUrl, 'wss://example.test/v1/updates/?EIO=4&transport=websocket');
  for (const v of ['https://tok@example.test', 'https://example.test/?token=x', 'https://example.test/#secret',
    'https://example.test/subpath', 'ftp://example.test', '', 'javascript:alert(1)']) assert.equal(parseEndpoint(v), null);
  assert.equal(parseEndpoint('https://example.test:8443')?.httpUrl, 'https://example.test:8443');
  assert.equal(parseEndpoint('https://[::1]:3005')?.httpUrl, 'https://[::1]:3005');
});

test('rejects stale generations and distinguishes terminal and account links', () => {
  assert.equal(transientSynchronization(2, () => 2, () => false), true);
  assert.equal(transientSynchronization(2, () => 3, () => false), false);
  assert.equal(transientSynchronization(2, () => 2, () => true), false);
  const key = new Uint8Array(32).fill(1);
  assert.notEqual(updateIdentity('tokenA', 'https://a.test', key), updateIdentity('tokenA', 'https://b.test', key));
  assert.equal(deepLinkTarget('happy://terminal?AAAA'), 'terminal');
  assert.equal(deepLinkTarget('happy:///account?AAAA'), 'account');
  assert.equal(deepLinkTarget('https://host'), '');
});
