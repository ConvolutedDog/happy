// Host smoke: pure projections and HarmonyHome's controller with a fake service.
// ArkUI builders, native keyboard/scroll behavior and device execution are not tested here.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import vm from 'node:vm';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const base = new URL('../entry/src/main/ets/pages/', import.meta.url);
const readSource = (name) => readFileSync(new URL(name, base), 'utf8');
const home = readSource('HarmonyHome.ets');
const readCatalog = (locale) => JSON.parse(readFileSync(
  new URL(`../entry/src/main/resources/${locale}/element/string.json`, import.meta.url), 'utf8')).string;
const english = new Map(readCatalog('base').map(({ name, value }) => [name, value]));
const chinese = new Map(readCatalog('zh_CN').map(({ name, value }) => [name, value]));

function load(name, bindings = {}, source = readSource(name)) {
  const exported = [...source.matchAll(/^export\s+(?:const|class|enum|function)\s+(\w+)/gm)].map(match => match[1]);
  const js = stripTypeScriptTypes(source
    .replace(/^import\s*\{[^}]*\}\s+from\s+['"][^'"]+['"];?/gm, '')
    .replace(/^export\s+/gm, '')
    .replace(/^enum Page \{([A-Za-z,\s]+)\}/m, (_, members) => 'const Page = {' +
      members.split(',').map((name, index) => `${name.trim()}: ${index}`).join(',') + '};'), { mode: 'strip' });
  return vm.runInNewContext(js + '\n({' + exported.join(',') + '})', bindings, { filename: name });
}

const ui = load('UiModel.ets');
const f = load('UiFormatter.ets', { ...ui, parseJson: JSON.parse });
const { absoluteProjectPath } = load('../service/RelayMachines.ets');
const { deepLinkTarget } = load('../service/ServiceGuards.ets');
const { UiLocalization, LanguageOptions, formatText } = load('UiLocalization.ets', {
  intl: Intl, preferences: { getPreferencesSync: context => context.preferences },
});
const ColorMode = { COLOR_MODE_LIGHT: 1, COLOR_MODE_DARK: 0, COLOR_MODE_NOT_SET: -1 };
const { UiPreferences } = load('UiPreferences.ets', {
  ConfigurationConstant: { ColorMode }, preferences: { getPreferencesSync: context => context.preferences },
});
const projects = load('ProjectHome.ets');
const services = loadHostModules(new Map([['@kit.ArkTS', { JSON, url: { URL: { parseURL: input => new URL(input) } } }]]));
const { parseAgentPairingLink } = services('service/AgentPairingLink');
const { SystemDeepLinkInbox } = load('../platform/SystemDeepLinks.ets', {
  decodeBase64: (value, urlSafe) => Uint8Array.from(Buffer.from(value, urlSafe ? 'base64url' : 'base64')),
  encodeBase64: (value, urlSafe) => Buffer.from(value).toString(urlSafe ? 'base64url' : 'base64'),
  parseAgentPairingLink,
});
const { AgentEnrollment, emptyEnrollment } = services('service/AgentEnrollment');
const { AgentAccountStore } = services('service/AgentAccountStore');
const { workspaceDiffRows } = services('service/RelayWorkspace');
const { AgentWorkspace, emptyAgentWorkspace } = services('service/AgentWorkspace');
const { ServerConnect, emptyServerConnect } = services('service/ServerConnect');
const { validCloudName } = services('service/CloudDirectory');
const { OAuthCallbackInbox } = services('platform/OAuthCallbackInbox');
class NativeOAuthTransport {
  async request() { throw new Error('test_missing_oauth_response'); }
}
class HarmonyAssetCustody {
  records = new Map();
  async listAliases() { return Array.from(this.records.keys()); }
  async read(id) { return this.records.get(id)?.slice() ?? null; }
  async write(id, bytes) { this.records.set(id, bytes.slice()); }
  async remove(id) { this.records.delete(id); }
}
class NativeAgentPairingCrypto {
  sha256(bytes) { return Uint8Array.from(createHash('sha256').update(bytes).digest()); }
}
const controller = home.slice(0, home.indexOf('  @Builder'))
  .replace('@Entry\n@Component\nstruct HarmonyHome', 'export class HarmonyHome')
  .replace(/@State\s+|@StorageProp\('[^']+'\)\s+|@Watch\('[^']+'\)\s+/g, '') + '\n}';

function platformLocale(locale = 'en-US', settings = new Map(), failWrite = false) {
  const resources = (language) => ({
    getConfigurationSync: () => ({ locale: language }),
    getOverrideResourceManager: config => resources(config.locale),
    getStringByNameSync(key) {
      const value = (language === 'zh-CN' ? chinese.get(key) : undefined) ?? english.get(key);
      if (value === undefined) throw new Error('resource_missing');
      return value;
    },
  });
  return {
    resourceManager: resources(locale),
    colorModes: [],
    getApplicationContext() { return { setColorMode: (mode) => this.colorModes.push(mode) }; },
    preferences: {
      getSync(key, fallback) { return settings.get(key) ?? fallback; },
      putSync(key, value) { settings.set(key, value); },
      async flush() { if (failWrite) throw Error('preference_write_failed'); },
    },
  };
}
const en = UiLocalization.open(platformLocale());
const zh = UiLocalization.open(platformLocale('zh-CN'));
en.use('system', '');
zh.use('system', '');
const t = (...args) => en.text(...args);
const tZh = (...args) => zh.text(...args);

function serviceModel(saved = false, tokenExpired = false) {
  return {
    version: 'test', status: { saved, accountId: saved ? 'test-account' : '', tokenExpired, loaded: true,
      serverUrl: 'https://test.invalid', error: '', connection: 'connected' },
    sessions: [], machines: [], machinesReady: true, outbox: [], pending: [], questions: [], activities: [],
    conversation: { messages: [], hasMoreOlder: true },
  };
}

function setup(initial = serviceModel(), context = platformLocale()) {
  let listener;
  const inbox = new SystemDeepLinkInbox();
  const oauthCallbackInbox = new OAuthCallbackInbox();
  const timers = new Map();
  let nextTimer = 0;
  const tick = () => {
    for (const [id, task] of [...timers]) {
      if (timers.delete(id)) task();
    }
  };
  const calls = [];
  const service = {
    model: initial,
    subscribe(update) { listener = update; return () => { listener = undefined; }; },
    publish(model) { this.model = model; listener?.(model); },
    async configureServer(url) { calls.push(['configureServer', url]); return true; },
    async login(value) { calls.push(['login', value]); this.publish(serviceModel(true)); return true; },
    async createAccount() { this.publish(serviceModel(true)); return 'TEST-ONLY-BACKUP'; },
    async approveTerminal(url) { calls.push(['approveTerminal', url]); return true; },
    async approveAccountLink(url) { calls.push(['approveAccountLink', url]); return true; },
    async createAccountLink() { calls.push(['createAccountLink']); return 'happy:///account?synthetic'; },
    cancelAccountLink() { calls.push(['cancelAccountLink']); },
    async pollAccountLink(invite) { calls.push(['pollAccountLink', invite]); return false; },
    async syncNow() { calls.push(['syncNow']); },
    async refreshMachines() {},
    async spawnCliSession(request) { calls.push(['spawnCliSession', request]); return { kind: 'success', sessionId: 'new-id' }; },
    async approveCliDirectoryCreation(id) { calls.push(['approveCliDirectoryCreation', id]); return { kind: 'success', sessionId: 'new-id' }; },
    cancelCliDirectoryCreation(id) { calls.push(['cancelCliDirectoryCreation', id]); },
    async openSession(id) { calls.push(['openSession', id]); this.publish(this.model); },
    async loadOlder() { calls.push(['loadOlder']); },
    async send(text) { calls.push(['send', text]); },
    async decision(id, decision, mode, tools) { calls.push(['decision', id, decision, mode, ...tools]); },
    async abort() { calls.push(['abort']); },
    async archiveCliSession(id) { calls.push(['archiveCliSession', id]); return { kind: 'archived' }; },
    async resumeCliSession(id) { calls.push(['resumeCliSession', id]); return { kind: 'resumed' }; },
    async answerQuestion(form, answers) { calls.push(['answerQuestion', form.id, answers]); },
  };
  class Scroller { scrollEdge() {} }
  const { HarmonyHome } = load('HarmonyHome controller', {
    ...ui, ...f, ...projects, UiLocalization, LanguageOptions, UiPreferences, systemDeepLinkInbox: inbox,
    AgentEnrollment, emptyEnrollment, AgentAccountStore, HarmonyAssetCustody, NativeAgentPairingCrypto, workspaceDiffRows,
    AgentWorkspace, emptyAgentWorkspace, newAgentMessageId: () => 'afixtureid',
    ServerConnect, emptyServerConnect, validCloudName, NativeOAuthTransport, oauthCallbackInbox,
    appServices: service, Scroller, Edge: { Bottom: 1 }, KeyboardAvoidMode: { RESIZE: 1 },
    absoluteProjectPath, deepLinkTarget, scanQrCode: async () => ({ status: 'scanned', value: 'happy://terminal?synthetic' }),
    setTimeout: (callback) => { timers.set(++nextTimer, callback); return nextTimer; },
    clearTimeout: (id) => timers.delete(id),
  }, controller);
  const page = new HarmonyHome();
  page.getUIContext = () => ({ getHostContext: () => context, setKeyboardAvoidMode() {} });
  page.aboutToAppear();
  return { page, service, calls, inbox, tick };
}

const legacyUser = (text) => ({ role: 'user', content: { type: 'text', text } });
const modern = (event, turn = 'turn-1', subagent) => ({
  role: 'session', content: { id: 'envelope', role: 'agent', time: 1000, turn, subagent, ev: event },
});
const row = (id, seq, body, localId = '') => ({ id, seq, localId, plain: body === null ? '' : JSON.stringify(body) });
const outbox = (localId, text, state = 'queued', sessionId = 'chat') => ({
  localId, text: JSON.stringify(legacyUser(text)), state, sessionId,
});

test('system Agent links require review even signed out and never overwrite a relay chat', () => {
  const { page, inbox, tick, calls } = setup();
  const link = 'happy://direct?' + Buffer.from(JSON.stringify({
    v: 2, u: 'https://agent.example.com', n: 'Fixture Agent', e: 1000, t: Buffer.alloc(32, 7).toString('base64url')
  })).toString('base64url');
  assert.equal(inbox.offer(link), true);
  tick();
  assert.equal(page.page, ui.Page.AgentEnroll);
  assert.equal(page.externalAgentReady, true);
  assert.equal(page.agentLinkDraft, '');
  assert.equal(page.agentView.phase, 'input');
  page.onPageHide();
  page.onPageShow();
  assert.equal(page.externalAgentReady, true);
  page.submitReviewedAgentLink();
  assert.equal(page.agentView.error, 'agent_pair_code_expired');
  assert.equal(page.externalAgentReady, false);
  assert.deepEqual(calls, []);

  const signedIn = setup(serviceModel(true));
  signedIn.page.page = ui.Page.Chat;
  signedIn.page.chatDraft = 'Unsent relay text';
  assert.equal(signedIn.inbox.offer(link), true);
  signedIn.tick();
  assert.equal(signedIn.page.page, ui.Page.Chat);
  assert.equal(signedIn.page.chatDraft, 'Unsent relay text');
  assert.equal(signedIn.inbox.pendingKind(), 'agent');
});

test('labels never inject newline through message preview', () => {
  assert.equal(f.oneLine('  hello\n\nworld  ', 20), 'hello world');
  assert.equal(f.oneLine('1234567890', 5), '1234…');
});
test('file sizes are readable', () => {
  assert.equal(f.fileSize(-1), '—'); assert.equal(f.fileSize(0), '0 B');
  assert.equal(f.fileSize(1024), '1.0 KB'); assert.equal(f.fileSize(4 * 1024 * 1024), '4.0 MB');
});
test('age labels use current snapshot, keeping clock presentation separate', () => {
  assert.equal(en.age(0, 1000), '');
  assert.equal(en.age(999000, 1000000), 'Just now');
  assert.equal(en.age(1000000 - 120 * 1000, 1000000), '2 minutes ago');
  assert.equal(en.age(1000000 - 3600 * 1000, 1000000), '');
  const hour = 3600 * 1000;
  assert.equal(en.age(hour, 2 * hour), '1 hour ago');
  assert.equal(zh.age(hour, 2 * hour), new Intl.RelativeTimeFormat('zh-CN').format(-1, 'hour'));
});
test('active tab filters without mutating session list', () => {
  const a = { id: 'a', active: true }; const b = { id: 'b', active: false };
  assert.equal(f.activeFilter([a, b], true)[0].id, 'a');
  assert.equal(f.activeFilter([a, b], false).length, 2);
});
test('server history sorts by seq; the current outbox follows in enqueue order', () => {
  const earlier = row('first', 10, legacyUser('same text'));
  const echoed = row('echo', 12, legacyUser('same text'), 'one');
  const queued = outbox('two', 'same text', 'sending');
  const other = outbox('another', 'same text', 'queued', 'elsewhere');
  const pending = [outbox('one', 'same text', 'sent'), queued, outbox('three', 'later', 'failed'), other];
  assert.equal(f.chatRows([echoed, earlier], pending, 'chat', t).map(item => item.id).join(','),
    'first,echo,local:two,local:three');
  assert.equal(f.chatRows([earlier], pending, 'chat', t).map(item => item.id).join(','),
    'first,local:one,local:two,local:three');
  assert.equal(f.chatRows([earlier], [], 'chat', t).map(item => item.id).join(','), 'first');
  assert.equal(f.outboxLabel('sent', t), 'Received by server, waiting to sync');
});

test('modern/legacy views distinguish decrypt failures, unknown messages, and thinking', () => {
  assert.equal(f.messageView(row('a', 1, legacyUser('example')), t).sender, 'user');
  assert.equal(f.messageView(row('b', 2, modern({ t: 'text', text: 'reasoning', thinking: true })), t).kind, 'thinking');
  assert.equal(f.messageView(row('c', 3, { role: 'agent', content: { type: 'output', data: {
    type: 'message', message: '**answer**',
  } } }), t).lines[0].runs[0].kind, 'bold');
  assert.equal(f.messageView(row('d', 4, null), t).text, 'This message could not be decrypted.');
  assert.equal(f.messageView(row('e', 5, modern({ t: 'future-extension' })), t).text,
    'This version does not support the message format.');
});

test('tool completion resolves the exact turn/subagent call; files show metadata, not URLs', () => {
  const start = { t: 'tool-call-start', call: 'tool-1', title: 'Inspect', description: 'Reading `notes`' };
  const end = { t: 'tool-call-end', call: 'tool-1' };
  const file = { t: 'file', ref: 'private-id', name: 'capture.png', size: 1024, image: { width: 20, height: 20 } };
  const items = f.chatRows([
    row('a', 1, modern(start)), row('b', 2, modern(start, 'turn-2', 'sub')),
    row('c', 3, modern(end, 'turn-2', 'sub')), row('d', 4, modern(file)),
  ], [], 'chat', t);
  assert.equal(items.map(item => item.kind).join(','), 'tool,tool,file');
  assert.equal(items[0].status, 'In progress');
  assert.equal(items[1].status, 'Finished');
  assert.equal(items[2].title, 'Image · capture.png');
  assert.equal(items[2].text, 'Size: 1.0 KB');
});

test('basic Markdown preserves code and restricts link launching to HTTP(S) without userinfo', () => {
  const lines = f.markdownLines('# Title\n- `sample` **bold**\n[docs](https://test.invalid) [bad](file:///test)\n'
    + '[userinfo](https://someone@test.invalid)\n```ts\n**literal**\n```');
  assert.equal(lines[0].kind, 'heading');
  assert.equal(lines[1].runs.map(item => item.kind).join(','), 'text,code,text,bold');
  assert.equal(lines[2].runs.map(item => item.link).filter(Boolean).join(','), 'https://test.invalid');
  assert.equal(lines[3].runs[0].link, '');
  assert.equal(lines[4].runs[0].text, '**literal**');
});

test('session approvals grant only the reviewed Bash command or let Codex handle the decision', () => {
  assert.equal(f.sessionGrant('Bash', '{"command":"example-command --flag"}').join(','), 'Bash(example-command --flag)');
  assert.equal(f.sessionGrant('Bash', '{"command":"example-command:*"}').length, 0);
  assert.equal(f.sessionGrant('Bash', '{}').length, 0);
  assert.equal(f.sessionGrant('CodexCommandExecution', '{}').length, 0);
  assert.equal(f.sessionGrant('Read', '{}').join(','), 'Read');
});

test('server failure stays on the form, successful probe returns, and login clears the input', async () => {
  const { page, service, calls } = setup();
  page.editServer(ui.Page.Home);
  page.serverDraft = ' https://test.invalid ';
  const accepted = service.configureServer;
  service.configureServer = async () => {
    service.publish({ ...service.model, status: { ...service.model.status, error: 'not_happy_server' } });
    return false;
  };
  await page.saveServer();
  assert.equal(page.page, ui.Page.Server);
  assert.match(page.issue, /Happy Server/);
  service.configureServer = accepted;
  await page.saveServer();
  assert.equal(page.page, ui.Page.Home);
  page.secretDraft = ' TEST-ONLY-INPUT ';
  await page.signIn();
  assert.deepEqual(calls, [['configureServer', 'https://test.invalid'], ['login', 'TEST-ONLY-INPUT']]);
  assert.equal(page.secretDraft, '');
  assert.equal(page.signedIn(), true);
});

test('create reveals backup explicitly and clears it on leave or background', async () => {
  const { page } = setup();
  await page.createAccount();
  assert.equal(page.page, ui.Page.Backup);
  assert.equal(page.backup, 'TEST-ONLY-BACKUP');
  page.onPageHide();
  assert.equal(page.backup, '');
  assert.equal(page.page, ui.Page.Home);
  const another = setup();
  const creating = another.page.createAccount();
  another.page.onPageHide();
  await creating;
  assert.equal(another.page.backup, '');
  assert.equal(another.page.page, ui.Page.Home);
});

test('setup preserves the connection route after server setup, restore and backup', async () => {
  const { page, service } = setup();
  page.openPair(ui.Page.Home);
  page.editServer(ui.Page.Pair);
  page.serverDraft = 'https://test.invalid';
  await page.saveServer();
  assert.equal(page.page, ui.Page.Pair);
  await page.createAccount();
  assert.equal(page.page, ui.Page.Backup);
  assert.equal(page.goBack(), true);
  assert.equal(page.page, ui.Page.Pair);
  assert.equal(page.backup, '');
  service.publish(serviceModel());
  page.openPair(ui.Page.Home);
  page.openRestore(ui.Page.Pair);
  page.secretDraft = 'TEST-ONLY-KEY';
  await page.signIn();
  assert.equal(page.page, ui.Page.Pair);
  assert.equal(page.signedIn(), true);
});

test('scan fills in the link for explicit approval; cancellation invalidates late account linking', async () => {
  const first = setup(serviceModel(true));
  first.page.openPair(ui.Page.Home);
  await first.page.scanPairCode();
  assert.equal(first.page.terminalDraft, 'happy://terminal?synthetic');
  assert.equal(first.page.scannedLink, true);
  assert.deepEqual(first.calls, []);
  await first.page.pairTerminal();
  assert.equal(first.page.terminalDraft, '');
  assert.deepEqual(first.calls, [['approveTerminal', 'happy://terminal?synthetic'], ['syncNow']]);

  const second = setup();
  second.page.openRestore(ui.Page.Home);
  await second.page.beginAccountLink();
  assert.equal(second.page.page, ui.Page.AccountLink);
  assert.equal(second.page.accountLinkCode, 'happy:///account?synthetic');
  let resolvePoll;
  second.service.pollAccountLink = () => new Promise(resolve => { resolvePoll = resolve; });
  const polling = second.page.checkAccountLink();
  assert.equal(second.page.goBack(), true);
  resolvePoll(true);
  await polling;
  assert.equal(second.page.page, ui.Page.Restore);
  assert.equal(second.page.accountLinkCode, '');
  assert.ok(!second.calls.some(([name]) => name === 'login'));

  const third = setup();
  third.page.openPair(ui.Page.Home);
  third.page.openRestore(ui.Page.Pair);
  await third.page.beginAccountLink();
  third.service.pollAccountLink = async invite => {
    assert.equal(invite, 'happy:///account?synthetic');
    third.service.publish(serviceModel(true));
    return true;
  };
  await third.page.checkAccountLink();
  assert.equal(third.page.page, ui.Page.Pair);
  assert.equal(third.page.signedIn(), true);
  assert.equal(third.page.accountLinkCode, '');
});

test('new session requires a real online selection, confirms directory creation once, and opens the synced session', async () => {
  const model = serviceModel(true);
  model.machines = [
    { id: 'm1', name: 'Workstation', online: true, canSpawn: true, platform: 'darwin', harnesses: ['claude', 'codex'] },
    { id: 'm2', name: 'Offline', online: false, canSpawn: false, platform: 'win32', harnesses: ['codex'] },
  ];
  const { page, service, calls } = setup(model);
  page.openNewSession();
  assert.equal(page.spawnMachine, 'm1');
  page.spawnPath = '../relative';
  await page.startSession();
  assert.deepEqual(calls, []);
  service.spawnCliSession = async request => {
    calls.push(['spawnCliSession', request.machineId, request.directory, request.harness]);
    return { kind: 'needs_directory_approval', directory: request.directory, approvalId: 'approval-1' };
  };
  page.spawnPath = '/projects/example';
  await page.startSession();
  assert.equal(page.spawnApproval, 'approval-1');
  await page.startSession('invalid-approval');
  assert.equal(calls.length, 1);
  await page.startSession('approval-1');
  assert.equal(page.announcedSession, 'new-id');
  const session = { id: 'new-id', title: 'New session', summary: '', host: '', updatedAt: 0, active: true };
  service.publish({ ...service.model, sessions: [session] });
  assert.equal(page.page, ui.Page.Chat);
  assert.equal(page.chatId, 'new-id');
  assert.deepEqual(calls, [
    ['spawnCliSession', 'm1', '/projects/example', 'claude'],
    ['approveCliDirectoryCreation', 'approval-1'],
    ['openSession', 'new-id'],
  ]);
});

test('pairing, paging, send, decisions, abort, and expired authentication follow the service', async () => {
  const { page, service, calls } = setup(serviceModel(true));
  page.navigate(ui.Page.Settings);
  page.openPair(ui.Page.Settings);
  assert.equal(page.onBackPress(), true);
  assert.equal(page.page, ui.Page.Settings);
  page.openPair(ui.Page.Settings);
  page.terminalDraft = 'happy://terminal?test-only';
  await page.pairTerminal();
  assert.deepEqual(calls.slice(0, 2), [['approveTerminal', 'happy://terminal?test-only'], ['syncNow']]);
  assert.equal(page.terminalDraft, '');
  service.publish({ ...service.model, sessions: [{ id: 'chat', title: 'Example' }],
    pending: [{ id: 'request', tool: 'Read', args: '{}' }] });
  await page.openChat({ id: 'chat', name: 'Example' });
  await page.loadOlder();
  page.chatDraft = 'test only';
  const send = service.send;
  service.send = async () => { throw Error('private-service-error'); };
  await page.send();
  assert.equal(page.chatDraft, 'test only');
  assert.doesNotMatch(page.issue, /private-service-error/);
  service.send = send;
  await page.send();
  assert.equal(page.chatDraft, '');
  await page.answer(service.model.pending[0], 'approved_for_session');
  await page.answer(service.model.pending[0], 'denied'); // No second response before agent state settles.
  await page.abort();
  assert.deepEqual(calls.slice(2), [
    ['openSession', 'chat'], ['loadOlder'], ['send', 'test only'],
    ['decision', 'request', 'approved_for_session', '', 'Read'], ['abort'],
  ]);
  service.publish(serviceModel(true, true));
  assert.equal(page.page, ui.Page.Home);
  assert.equal(page.signedIn(), false);
  assert.equal(page.chatId, '');
});

test('switches languages immediately and persists the selection without changing chat content', async () => {
  const saved = new Map();
  const context = platformLocale('en-US', saved);
  const initial = serviceModel(true);
  initial.sessions = [{ id: 'chat', title: 'chat' }];
  initial.conversation.messages = [row('unreadable', 1, null), row('user', 2, legacyUser('Original message {0}'))];
  const { page } = setup(initial, context);
  await page.openChat({ id: 'chat', name: 'chat' });
  assert.equal(page.chatTitle, 'Untitled session');
  assert.equal(page.rows[0].text, t('message_unreadable'));
  await page.changeLanguage(2);
  assert.equal(page.statusText(), tZh('connection_connected'));
  assert.equal(page.rows[0].text, tZh('message_unreadable'));
  assert.equal(page.rows[1].text, 'Original message {0}');
  assert.equal(setup(initial, context).page.language, 'zh-CN');
  await page.changeLanguage(0);
  assert.equal(page.rows[0].text, t('message_unreadable'));
  page.systemLocale = 'zh-CN';
  page.onSystemLocaleChanged();
  assert.equal(page.rows[0].text, tZh('message_unreadable'));
});

test('unknown device languages fall back to English; an unsaved preference does not change the UI', async () => {
  const prefs = new Map([['language', 'obsolete-language']]);
  const { page } = setup(serviceModel(), platformLocale('fr-FR', prefs, true));
  assert.equal(page.language, 'system');
  assert.equal(page.statusText(), 'Connected');
  await page.changeLanguage(2);
  assert.equal(page.language, 'system');
  assert.equal(page.issue, t('language_save_failed'));
  assert.equal(setup(serviceModel(), platformLocale('fr-FR', prefs)).page.language, 'system');
  assert.equal(f.errorLabel('Bearer private-token', t('error_generic'), t), t('error_generic'));
});

test('a resource override failure still lets the app read its base catalog', () => {
  const context = platformLocale('en-US', new Map([['language', 'zh-CN']]));
  context.resourceManager.getOverrideResourceManager = () => { throw Error('override_unavailable'); };
  const { page } = setup(serviceModel(), context);
  assert.equal(page.statusText(), 'Connected');
});

const sessionRow = (id, fields = {}) => ({
  id, title: id, name: id, key: id, summary: '', preview: '', host: '', active: true,
  updatedAt: 0, createdAt: 0, path: '', homeDir: '', machineId: '', harness: '',
  ...fields,
});
const plain = (value) => JSON.parse(JSON.stringify(value));

test('project list keeps the original chat first, separates computers, and reveals all matching worktrees', () => {
  const rows = [
    sessionRow('second', { path: '/work/repo', machineId: 'm1', updatedAt: 20, createdAt: 2 }),
    sessionRow('different', { path: '/work/repo', machineId: 'm2', updatedAt: 19 }),
    ...[1, 2, 3, 4].map(number => sessionRow(`branch${number}`, {
      path: `/work/repo/.dev/worktree/branch${number}`, machineId: 'm1',
    })),
    sessionRow('first', { path: '/work/repo', machineId: 'm1', createdAt: 1 }),
    sessionRow('original-win', { path: 'C:\\Users\\me', homeDir: 'C:\\Users\\me', host: 'Legacy PC' }),
  ];
  const group = (input) => projects.groupRelaySessions(input, new Map([['m1', 'Desktop'], ['m2', 'Laptop']]), 'Unknown', 'Home');
  const groups = group(rows);
  assert.deepEqual(plain(groups.map(machine => machine.name)), ['Desktop', 'Laptop', 'Legacy PC']);
  const id = groups[0].projects[0].id;
  assert.notEqual(id, groups[1].projects[0].id);
  assert.equal(groups[2].projects[0].name, 'Home');
  const flattened = projects.projectListRows(groups, [], false);
  assert.deepEqual(plain(flattened.slice(1, 3).map(entry => [entry.title, entry.session.id])),
    [['repo', 'first'], ['second', 'second']]);
  assert.ok(flattened.some(entry => entry.kind === 'toggle' && entry.worktreeCount === 4));
  assert.ok(!flattened.some(entry => entry.session?.id === 'branch4'));
  const expanded = projects.projectListRows(groups, [id], false);
  assert.deepEqual(plain(expanded.flatMap(entry => entry.session ? [entry.session.id] : []).sort()),
    rows.map(entry => entry.id).sort());
  const filtered = projects.searchSessions(rows, ' RePo   BRANCH4 ');
  assert.deepEqual(plain(projects.projectListRows(group(filtered), [], true).map(entry => entry.kind)), ['machine', 'worktree']);
  assert.equal(filtered[0].id, 'branch4');
});

test('appearance, grouping and archive visibility persist, and failed theme writes roll back', async () => {
  const settings = new Map();
  const context = platformLocale('en-US', settings);
  const { page } = setup(serviceModel(true), context);
  await page.changeTheme(2);
  await page.changeGrouping(1);
  await page.toggleArchive();
  assert.deepEqual(context.colorModes, [ColorMode.COLOR_MODE_DARK]);
  const reloaded = setup(serviceModel(true), context).page;
  reloaded.onPageShow();
  assert.equal(reloaded.theme, 'dark');
  assert.equal(reloaded.grouping, 'project');
  assert.equal(reloaded.archiveVisible, true);
  assert.deepEqual(context.colorModes, [ColorMode.COLOR_MODE_DARK, ColorMode.COLOR_MODE_DARK]);
  const failing = platformLocale('en-US', settings, true);
  const failingPage = setup(serviceModel(), failing).page;
  await failingPage.changeTheme(1);
  assert.equal(failingPage.theme, 'dark');
  assert.equal(settings.get('theme'), 'dark');
  assert.deepEqual(failing.colorModes, [ColorMode.COLOR_MODE_LIGHT, ColorMode.COLOR_MODE_DARK]);
});

test('checkout tabs exclude other computers, other worktrees and the archive, and keep each chat draft separate', async () => {
  const model = serviceModel(true);
  const common = { machineId: 'original', path: '/repo' };
  model.sessions = [
    sessionRow('second', { ...common, createdAt: 2, updatedAt: 10 }),
    sessionRow('branch', { ...common, path: '/repo/.dev/worktree/a' }),
    sessionRow('other', { ...common, machineId: 'different' }),
    sessionRow('closed', { ...common, archived: true }),
    sessionRow('first', { ...common, createdAt: 1 }),
  ];
  const { page, service } = setup(model);
  await page.openChat(page.visibleSessions().find(row => row.id === 'first'));
  assert.deepEqual(plain(page.chatTabs().map(row => row.id)), ['first', 'second']);
  page.chatDraft = 'draft for the first chat';
  await page.openChat(page.chatTabs()[1]);
  assert.equal(page.chatDraft, '');
  page.chatDraft = 'draft for the second chat';
  await page.openChat(page.chatTabs()[0]);
  assert.equal(page.chatDraft, 'draft for the first chat');
  service.publish(serviceModel(true, true));
  assert.equal(page.chatDrafts.size, 0);
});

test('archived sessions cannot appear online after stale activity and open without losing their conversation', async () => {
  const model = serviceModel(true);
  model.sessions = [sessionRow('closed', { archived: true, active: true, canShowResume: true }), sessionRow('online')];
  model.activities = [{ id: 'closed', active: true, thinking: true }];
  const { page, calls } = setup(model);
  assert.equal(page.visibleSessions()[0].active, false);
  page.onlyActive = true;
  assert.deepEqual(plain(page.visibleSessions().map(row => row.id)), ['online']);
  page.onlyActive = false;
  await page.openChat(page.visibleSessions()[0]);
  page.chatDraft = 'unsent';
  page.navigate(ui.Page.SessionInfo);
  await page.runLifecycle('closed', true);
  assert.equal(page.notice, t('resume_requested'));
  page.goBack();
  assert.equal(page.chatId, 'closed');
  assert.equal(page.chatDraft, 'unsent');
  assert.deepEqual(calls, [['openSession', 'closed'], ['resumeCliSession', 'closed']]);
});

test('system links wait for authentication, never auto-approve, and remain reviewable across foregrounding', async () => {
  const { page, inbox, calls, tick } = setup(serviceModel());
  const link = 'happy:///account?' + Buffer.alloc(32, 4).toString('base64url');
  assert.equal(inbox.offer(link), true);
  tick();
  assert.equal(page.page, ui.Page.Pair);
  assert.equal(page.terminalDraft, '');
  assert.deepEqual(calls, []);
  page.openRestore(ui.Page.Pair);
  page.secretDraft = 'fixture';
  await page.signIn();
  tick();
  assert.equal(page.page, ui.Page.Pair);
  assert.equal(page.terminalDraft, link);
  assert.deepEqual(calls, [['login', 'fixture']]);
  page.onPageHide();
  assert.equal(page.terminalDraft, '');
  page.onPageShow();
  tick();
  assert.equal(page.terminalDraft, link);
  page.goBack();
  tick();
  assert.equal(page.page, ui.Page.Home);
  assert.equal(page.terminalDraft, '');
});

test('warm system link leaves an unsent chat alone and canceled pre-login review is not replayed', async () => {
  const link = 'happy://terminal?' + Buffer.alloc(32, 6).toString('base64url');
  const cold = setup(serviceModel());
  cold.inbox.offer(link);
  cold.tick();
  cold.page.goBack();
  cold.tick();
  assert.equal(cold.page.page, ui.Page.Home);
  assert.equal(cold.inbox.hasPending(), false);
  const model = serviceModel(true);
  model.sessions = [sessionRow('chat')];
  const warm = setup(model);
  await warm.page.openChat({ id: 'chat', name: 'Chat' });
  warm.page.chatDraft = 'unsent';
  warm.inbox.offer(link);
  warm.tick();
  assert.equal(warm.page.page, ui.Page.Chat);
  assert.equal(warm.page.chatDraft, 'unsent');
  warm.page.goBack();
  warm.tick();
  assert.equal(warm.page.page, ui.Page.Pair);
  assert.equal(warm.page.terminalDraft, link);
  assert.deepEqual(warm.calls, [['openSession', 'chat']]);
});

test('structured question submits once until the authoritative agent state clears it', async () => {
  const initial = serviceModel(true);
  initial.sessions = [sessionRow('chat')];
  const form = { id: 'approval', sessionId: 'chat', accountEpoch: 5 };
  initial.questions = [form];
  const { page, service, calls } = setup(initial);
  await page.openChat({ id: 'chat', name: 'Chat' });
  const answers = [{ questionId: 'question-0', options: ['First'] }];
  await page.submitQuestion(form, answers);
  await page.submitQuestion(form, answers);
  assert.deepEqual(calls, [['openSession', 'chat'], ['answerQuestion', 'approval', answers]]);
  service.publish({ ...initial, questions: [] });
  assert.equal(page.acknowledged.length, 0);
});

test('workspace viewing preserves the chat draft and discards results from a departed file or account', async () => {
  const initial = serviceModel(true);
  initial.sessions = [sessionRow('chat', { path: '/test/workspace' })];
  const { page, service } = setup(initial);
  let resolveFile;
  service.listWorkspace = async (_id, path) => [{ name: path === '.' ? 'src' : 'hello.txt', kind: 'file' }];
  service.readWorkspaceFile = () => new Promise(resolve => { resolveFile = resolve; });
  await page.openChat(page.visibleSessions()[0]);
  page.chatDraft = 'unfinished';
  page.navigate(ui.Page.SessionInfo);
  page.openWorkspace('files', ui.Page.SessionInfo);
  await page.loadWorkspace('files', 'src');
  const pending = page.loadWorkspace('file', 'src/hello.txt');
  page.goBack();
  resolveFile({ kind: 'text', value: 'must not render after returning' });
  await pending;
  assert.equal(page.fileView, null);
  assert.equal(page.workspacePath, 'src');
  page.goBack();
  assert.equal(page.workspacePath, '.');
  page.goBack();
  assert.equal(page.page, ui.Page.SessionInfo);
  page.goBack();
  assert.equal(page.chatDraft, 'unfinished');

  page.openWorkspace('files', ui.Page.Chat);
  const expired = page.loadWorkspace('file', 'hello.txt');
  service.publish(serviceModel(true, true));
  resolveFile({ kind: 'text', value: 'must not render after expiration' });
  await expired;
  assert.equal(page.page, ui.Page.Home);
  assert.equal(page.fileView, null);
});

test('opening a changed file isolates its patch and a late patch cannot replace the change list', async () => {
  const initial = serviceModel(true);
  initial.sessions = [sessionRow('chat', { path: '/test/workspace' })];
  const { page, service } = setup(initial);
  const changed = { path: 'file.txt', previous: '', status: '??' };
  service.workspaceChanges = async () => ({ files: [changed], branch: 'fixture' });
  service.workspaceChange = async (id, file) => {
    assert.equal(id, 'chat');
    assert.equal(file, changed);
    return { kind: 'text', value: 'new line\n' };
  };
  await page.openChat(page.visibleSessions()[0]);
  page.openWorkspace('changes', ui.Page.SessionInfo);
  await page.loadWorkspace('change', changed.path, changed);
  assert.equal(page.patchRows[0].text, '+new line');
  assert.equal(page.patchRows[0].kind, 'add');
  let release;
  service.workspaceChange = () => new Promise(resolve => { release = resolve; });
  const pending = page.loadWorkspace('change', changed.path, changed);
  page.goBack();
  release({ kind: 'text', value: 'stale change\n' });
  await pending;
  assert.equal(page.workspaceMode, 'changes');
  assert.equal(page.workspaceChanges[0], changed);
  assert.equal(page.patchRows.length, 0);
});

test('English and Chinese catalogs contain every application key and the same placeholders', () => {
  for (const [locale, catalog] of [['base', english], ['zh_CN', chinese]]) {
    assert.equal(catalog.size, readCatalog(locale).length, `${locale} duplicate keys`);
  }
  assert.deepEqual([...english.keys()].sort(), [...chinese.keys()].sort());
  const placeholders = value => value.match(/\{\d+\}/g)?.sort() ?? [];
  for (const [key, value] of english) {
    assert.ok(value.trim() && chinese.get(key).trim(), `${key} has a missing translation`);
    assert.deepEqual(placeholders(value), placeholders(chinese.get(key)), key);
  }
  const sources = ['HarmonyHome.ets', 'AboutPage.ets', 'UiFormatter.ets', 'UiLocalization.ets'].map(readSource);
  for (const source of sources) {
    assert.doesNotMatch(source, /\p{Script=Han}/u);
    assert.doesNotMatch(source, /\b(?:private|public|protected)?\s*get\s+\w+\s*\(/);
    for (const [, key] of source.matchAll(/(?:\bt\('|\btext\('|\$r\('app\.string\.)([a-z][a-z0-9_]+)'/g)) {
      assert.ok(english.has(key), `Missing resource: ${key}`);
    }
  }
  assert.equal(formatText('{1} / {0}', ['literal {1}', 'second']), 'second / literal {1}');
});

test('page registry resolves and HarmonyHome colors exist in both light and dark', () => {
  const profile = JSON.parse(readFileSync(new URL('../entry/src/main/resources/base/profile/main_pages.json', import.meta.url), 'utf8'));
  assert.ok(profile.src.includes('pages/HarmonyHome'));
  for (const page of profile.src) assert.ok(readFileSync(new URL('../entry/src/main/ets/' + page + '.ets', import.meta.url), 'utf8'));
  for (const variant of ['base', 'dark']) {
    const palette = JSON.parse(readFileSync(new URL(`../entry/src/main/resources/${variant}/element/color.json`, import.meta.url), 'utf8'));
    const names = new Set(palette.color.map(color => color.name));
    for (const match of home.matchAll(/app\.color\.(\w+)/g)) assert.ok(names.has(match[1]), `${variant}/${match[1]}`);
  }
  for (const name of ['HarmonyHome.ets', 'UiModel.ets', 'UiFormatter.ets']) {
    const src = readSource(name);
    assert.equal(/\b(?:fetch|XMLHttpRequest|console|print|atob)\b/.test(src), false);
    assert.doesNotMatch(src, /Bearer |status\.token\b/);
  }
});
