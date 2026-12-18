import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const viewData = 'ohos.want.action.viewData';
// CLI mobile code and iOS account code from HappyWireTests/HappyCodeProducerTests.swift.
const cliKey = '901ba45c19f0ff760913b944a4afa290bd44b9219f720bd1f96e96a4eb032937';
const iosKey = '99fbff76ae03bc916b3252ea2d1d1c4362603c39ffb60fdbe03faffc66a9d57d';
const terminal = 'happy://terminal?kBukXBnw_3YJE7lEpK-ikL1EuSGfcgvR-W6WpOsDKTc';
const account = 'happy:///account?mfv_dq4DvJFrMlLqLR0cQ2JgPDn_tg_b4D-v_Gap1X0';
const android = JSON.parse(readFileSync(new URL(
  '../../happy-android/crypto/src/test/resources/happy-ts-vectors.json', import.meta.url
), 'utf8')).accountLink;
const arkTS = ['@kit.ArkTS', { JSON, url: { URL: { parseURL: input => new URL(input) } } }];
const load = loadHostModules(new Map([arkTS]));
const { parseSystemDeepLink, SystemDeepLinkInbox } = load('platform/SystemDeepLinks');
const { AuthClient, parseLink } = load('service/AuthClient');

test('passes official CLI, iOS and Android fixtures to the existing approval parsers unchanged', () => {
  const parsedTerminal = parseSystemDeepLink(terminal);
  assert.deepEqual(parsedTerminal, { kind: 'terminal', uri: terminal });
  assert.equal(Buffer.from(parseLink(parsedTerminal.uri, true).publicKey).toString('hex'), cliKey);
  for (const { url, publicKeyHex } of [{ url: account, publicKeyHex: iosKey }, ...android]) {
    const parsedAccount = parseSystemDeepLink(url);
    assert.deepEqual(parsedAccount, { kind: 'account', uri: url });
    assert.equal(Buffer.from(AuthClient.parseAccountLink(parsedAccount.uri)).toString('hex'), publicKeyHex);
  }
});

test('accepts exact optional padding and the existing terminal standard-base64 variant', () => {
  for (const [kind, uri] of [['terminal', terminal], ['account', account]]) {
    assert.deepEqual(parseSystemDeepLink(`${uri}=`), { kind, uri });
  }
  const standardTerminal = 'happy://terminal?' + Buffer.from(cliKey, 'hex').toString('base64');
  for (const raw of [standardTerminal, standardTerminal.slice(0, -1)]) {
    assert.deepEqual(parseSystemDeepLink(raw), { kind: 'terminal', uri: terminal });
  }
});

test('Agent links are scoped to their official schemes and never displace another kind', () => {
  const inbox = new SystemDeepLinkInbox();
  const payload = { v: 2, u: 'https://agent.example.com', n: 'Fixture Agent', e: 1000, t: Buffer.alloc(32, 7).toString('base64url') };
  const suffix = Buffer.from(JSON.stringify(payload)).toString('base64url');
  for (const prefix of ['happy://direct?', 'https://link.happy.page/#1/direct?']) {
    const uri = prefix + suffix;
    assert.deepEqual(parseSystemDeepLink(uri), { kind: 'agent', uri });
    assert.equal(parseSystemDeepLink(uri + '\n'), null);
    assert.equal(inbox.offer(uri, viewData), true);
    assert.equal(inbox.pendingKind(), 'agent');
    assert.equal(inbox.offer(account, viewData), false);
    assert.deepEqual(inbox.claim(), { kind: 'agent', uri });
  }
  assert.equal(parseSystemDeepLink('https://example.com/#1/direct?' + suffix), null);
});

test('rejects alternate URI shapes, unrelated routes, and malformed or credential-bearing payloads', () => {
  const key = terminal.split('?')[1];
  const accountKey = account.split('?')[1];
  const wrongShapes = [
    undefined, null, 0, '', ` ${terminal}`, `${terminal}\u0000`, `${terminal}\n`,
    `happy:terminal?${key}`, `HAPPY://terminal?${key}`, `happy://Terminal?${key}`,
    `happy:///terminal?${key}`, `happy://terminal/?${key}`, `happy://terminal:443?${key}`,
    `happy://user@terminal?${key}`, `happy://terminal@elsewhere?${key}`, `happy://term%69nal?${key}`,
    `happy://account?${accountKey}`, `happy:/account?${accountKey}`, `happy:////account?${accountKey}`,
    `happy://direct?${key}`, `happy://agents/${key}`, `happy://cloud/join#${key}`,
    `happy://oauth/callback?token=${key}`, `https://app.happy.engineering/terminal/connect#key=${key}`,
  ];
  const badPayloads = [
    '', key.slice(1), `${key}A`, `${key}==`, `${key}&extra=1`, `${key}#fragment`,
    `key=${key}`, `token=${key}`, `${key.slice(0, -1)}%63`, `${key.slice(0, -1)}d`,
    `${key.slice(0, 20)} ${key.slice(21)}`, 'A'.repeat(43), 'a'.repeat(100_000)
  ];
  for (const uri of [
    ...wrongShapes,
    ...badPayloads.flatMap(payload => [`happy://terminal?${payload}`, `happy:///account?${payload}`]),
    `happy:///account?${Buffer.from(iosKey, 'hex').toString('base64')}`,
    `happy://terminal?${key.replace('_', '/')}` // Mixed standard and URL-safe alphabets.
  ]) {
    assert.equal(parseSystemDeepLink(uri), null, typeof uri === 'string' ? uri.slice(0, 100) : String(uri));
  }
});

test('keeps the first pending link without exposing it until a consumer claims it once', () => {
  const inbox = new SystemDeepLinkInbox();
  assert.equal(inbox.offer(account, viewData), true); // Arrived before the UI or sign-in.
  let notices = 0;
  const stop = inbox.subscribe((...args) => { assert.deepEqual(args, []); notices++; });
  assert.equal(inbox.offer('happy://cloud/servers', viewData), false);
  assert.equal(inbox.offer(terminal, viewData), false); // Cannot evict the signed-out account link.
  assert.equal(notices, 0);
  assert.equal(new SystemDeepLinkInbox().claim(), null);
  assert.deepEqual(inbox.claim(), { kind: 'account', uri: account });
  assert.equal(inbox.claim(), null);
  assert.equal(inbox.offer(terminal, viewData), true);
  assert.equal(notices, 1);
  stop();
  assert.deepEqual(inbox.claim(), { kind: 'terminal', uri: terminal });
  assert.equal(inbox.offer(account, viewData), true);
  assert.equal(notices, 1);
});

test('EntryAbility queues cold and warm Wants without reading extras or starting the runtime twice', () => {
  const calls = [];
  const loadAbility = loadHostModules(new Map([
    arkTS,
    ['@kit.AbilityKit', { UIAbility: class { context = 'test context'; } }],
    ['../service/AppRuntime', { startAppRuntime: context => calls.push(['runtime', context]) }]
  ]));
  const ability = new (loadAbility('entryability/EntryAbility').default)();
  const { systemDeepLinkInbox: inbox } = loadAbility('platform/SystemDeepLinks');
  ability.onCreate({ action: viewData, uri: terminal }, {});
  assert.deepEqual(inbox.claim(), { kind: 'terminal', uri: terminal });
  ability.onWindowStageCreate({ loadContent: page => calls.push(['page', page]) });
  const stop = inbox.subscribe(() => calls.push(['arrival']));
  ability.onNewWant({ action: 'ohos.want.action.home', uri: account }, {});
  ability.onNewWant({ action: viewData, parameters: { uri: account, url: account } }, {});
  ability.onNewWant({ action: viewData, uri: 'happy://direct?ignored' }, {});
  assert.equal(inbox.claim(), null);
  ability.onNewWant({ action: viewData, uri: account }, {});
  assert.deepEqual(inbox.claim(), { kind: 'account', uri: account });
  ability.onNewWant({ uri: terminal }, {}); // Explicit Wants can omit action.
  assert.deepEqual(inbox.claim(), { kind: 'terminal', uri: terminal });
  assert.equal(inbox.claim(), null);
  assert.deepEqual(calls, [['runtime', 'test context'], ['page', 'pages/HarmonyHome'], ['arrival'], ['arrival']]);
  stop();
});

test('declares singleton browser routing only for the custom scheme and preserves the launcher skill', () => {
  // API 14 Skill::MatchUri ignores path fields for an empty host. A scheme-only
  // skill is required for happy:///account; the parser tests above own route scope.
  const { module } = JSON.parse(readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8'));
  const entry = module.abilities.find(ability => ability.name === module.mainElement);
  assert.equal(entry.launchType, 'singleton');
  assert.equal(entry.exported, true);
  assert.deepEqual(entry.skills, [
    { entities: ['entity.system.home'], actions: ['ohos.want.action.home'] },
    { entities: ['entity.system.browsable'], actions: [viewData], uris: [{ scheme: 'happy' }] }
  ]);
});
