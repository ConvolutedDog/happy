// Real Claude permission handler and CLI AES RPC framing, over a synthetic in-process relay.
import '../../../scripts/test-scratch.mjs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import * as nodeCrypto from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { loadHostModules, project, ts } from './host-service-check.mjs';

const headers = [process.env.HAPPY_NODE_NAPI_INCLUDE, resolve(dirname(process.execPath), '../include/node'),
  '/opt/homebrew/include/node', '/usr/local/include/node', '/usr/include/node']
  .find(path => path && existsSync(join(path, 'node_api.h')));
assert.ok(headers, 'Set HAPPY_NODE_NAPI_INCLUDE to Node-API headers.');
const addon = join(process.env.TMPDIR, 'questions-nacl.node');
const naclRoot = join(project, 'packages/nacl');
const linker = process.platform === 'darwin' ? ['-bundle', '-undefined', 'dynamic_lookup'] : ['-shared'];
execFileSync(process.env.CLANG ?? 'clang', ['-std=c11', '-O2', '-fPIC', '-DHAPPY_NAPI_HOST', '-I', headers,
  ...linker, join(naclRoot, 'src/bridge.c'), join(naclRoot, 'vendor/tweetnacl/tweetnacl.c'), '-o', addon], { stdio: 'inherit' });
const nacl = createRequire(import.meta.url)(addon);
const crypto = {
  ...nacl, boxOpenEasy: nacl.boxOpen,
  aesSeal(key, nonce, plaintext) {
    const cipher = nodeCrypto.createCipheriv('aes-256-gcm', key, nonce);
    return Buffer.concat([cipher.update(plaintext), cipher.final(), cipher.getAuthTag()]);
  },
  aesOpen(key, nonce, sealed) {
    try {
      const decipher = nodeCrypto.createDecipheriv('aes-256-gcm', key, nonce);
      decipher.setAuthTag(sealed.subarray(sealed.length - 16));
      return Buffer.concat([decipher.update(sealed.subarray(0, sealed.length - 16)), decipher.final()]);
    } catch { return null; }
  }
};
const logger = { debug() {} };
const cliMocks = new Map([
  ['tweetnacl', { default: { box: Object.assign(nacl.boxEasy, { keyPair: nacl.boxKeypair, nonceLength: 24 }) } }],
  ['node:crypto', nodeCrypto], ['@/ui/logger', { logger }], ['@/lib', { logger }]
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
cliMocks.set('./getToolDescriptor', { getToolDescriptor() { throw new Error('Question must bypass auto-approval'); } });
cliMocks.set('./permissionMode', cliModule('claude/utils/permissionMode.ts'));
const { PermissionHandler } = cliModule('claude/utils/permissionHandler.ts');
const { RpcHandlerManager } = cliModule('api/rpc/RpcHandlerManager.ts');
const load = loadHostModules(new Map([
  ['@kit.ArkTS', { JSON, util: { json: JSON }, url: { URL: { parseURL: input => new URL(input) } } }]
]));
const { AppServices } = load('service/AppServices');
const { selectRelayQuestions, relayQuestionPermission } = load('service/RelayQuestions');

const sid = 'fixture-claude';
const other = 'fixture-other';
const scope = 'subagent-1:toolu_1';
const stamp = 1797583383579;
const key = Buffer.alloc(32, 127);
const otherKey = Buffer.alloc(32, 126);
const prompts = [
  { header: 'Format', question: 'Choose a format?', multiSelect: false,
    options: [{ label: 'JSON', description: 'Machine-readable' }, { label: 'Text' }] },
  { header: 'Targets', question: 'Which **targets**?', multiSelect: true,
    options: [{ label: 'Desktop' }, { label: 'Phone' }, { label: 'Tablet' }] },
];
const input = { questions: prompts, metadata: { source: 'fixture' } };
const selections = [
  { questionId: 'question-0', options: ['JSON'] },
  { questionId: 'question-1', options: ['Tablet', 'Desktop'] }
];
const providerAnswers = { 'Choose a format?': 'JSON', 'Which **targets**?': 'Desktop, Tablet' };
const expected = { id: scope, approved: true, decision: 'approved', updatedInput: { answers: providerAnswers } };
const seal = (value, dataKey = key) => cli.encodeBase64(cli.encryptWithDataKey(value, dataKey));
const pendingState = (arguments_ = input) => ({
  requests: { [scope]: { tool: 'AskUserQuestion', arguments: arguments_, toolUseId: 'toolu_1', createdAt: stamp } }
});

test('only answerable pending Claude requests produce forms; missing/invalid selections cannot make a payload', () => {
  const state = pendingState();
  state.requests.bash = { tool: 'Bash', arguments: input };
  state.communications = { agent: { kind: 'form', toolUseId: 'not-a-cli-request', form: { questions: prompts } } };
  const [form, ...rest] = selectRelayQuestions(state, sid, 1);
  assert.deepEqual(rest, []);
  assert.deepEqual([form.id, form.toolUseId, form.sessionId, form.kind, form.accountEpoch],
    [scope, 'toolu_1', sid, 'AskUserQuestion', 1]);
  assert.deepEqual(form.questions[0].options, [{ label: 'JSON', description: 'Machine-readable' }, { label: 'Text', description: '' }]);
  assert.deepEqual(JSON.parse(JSON.stringify(relayQuestionPermission(form, selections))), expected);
  for (const answers of [[], [selections[0]], [selections[0], selections[0]],
    [selections[0], { questionId: 'other', options: ['Desktop'] }],
    [{ ...selections[0], options: ['Text', 'JSON'] }, selections[1]],
    [selections[0], { ...selections[1], options: ['Desktop', 'Desktop'] }],
    [selections[0], { ...selections[1], options: ['invented'] }]]) {
    assert.throws(() => relayQuestionPermission(form, answers), /invalid_question_answer/);
  }
  for (const args of [null, {}, { questions: [] }, { questions: [prompts[0], null] },
    { questions: [prompts[0], prompts[0]] }, { questions: [{ ...prompts[0], options: [] }] },
    { questions: [{ ...prompts[0], question: '__proto__' }] }]) {
    assert.deepEqual(selectRelayQuestions(pendingState(args), sid, 1), []);
  }
  state.completedRequests = { [scope]: { ...state.requests[scope], status: 'canceled' } };
  assert.deepEqual(selectRelayQuestions(state, sid, 1), [], 'completed state wins over lingering pending state');
});

async function setup(t) {
  const app = new AppServices();
  const secret = Buffer.alloc(32, 77);
  const accountId = 'synthetic-questions';
  const encoded = obj => Buffer.from(JSON.stringify(obj)).toString('base64url');
  const token = `${encoded({ alg: 'fixture' })}.${encoded({ sub: accountId })}.fixture`;
  const credentials = { token, accountId, serverUrl: 'https://relay.invalid', secret: secret.toString('base64') };
  const { HostKeyStore } = load('service/NativeAccountAccess');
  const holder = new HostKeyStore(secret, crypto);
  const rows = [[sid, key], [other, otherKey]].map(([id, dataKey]) => ({
    id, seq: 0, createdAt: stamp, updatedAt: stamp, activeAt: stamp, active: true,
    metadataVersion: 1, metadata: seal({ path: '/fixture', host: 'Test', flavor: 'claude' }, dataKey),
    agentState: null, agentStateVersion: 0,
    dataEncryptionKey: Buffer.concat([Buffer.of(0), cli.libsodiumEncryptForPublicKey(dataKey, holder.contentPk)]).toString('base64')
  }));
  holder.clear();
  let state = {};
  const createManager = () => new RpcHandlerManager({ scopePrefix: sid, encryptionKey: key, encryptionVariant: 'dataKey', logger() {} });
  const daemon = createManager();
  const unsupported = createManager();
  const permission = new PermissionHandler({
    client: { sessionId: sid, rpcHandlerManager: daemon, getMetadata: () => ({}), updateAgentState: update => { state = update(state); } },
    api: { push: () => ({ sendSessionNotification() {} }) }
  });
  const abort = new AbortController();
  const begin = () => permission.handleToolCall('AskUserQuestion', input, {}, {
    agentID: 'subagent-1', toolUseID: 'toolu_1', signal: abort.signal
  });
  let receive, receiver, timerID = 0, seq = 0;
  const calls = [];
  const replies = [];
  const timers = new Map();
  const packet = data => receive({ kind: 'text', data, code: 0 });
  const update = (agentState = state, index = 0) => {
    const row = rows[index];
    row.agentState = seal(agentState, index === 0 ? key : otherKey);
    row.agentStateVersion++;
    packet(`42${JSON.stringify(['update', { id: `relay-${++seq}`, seq, createdAt: stamp + seq,
      body: { t: 'update-session', id: row.id, agentState: { version: row.agentStateVersion, value: row.agentState } } }])}`);
  };
  const forward = async payload => ({ ok: true, result: await daemon.handleRequest(payload) });
  receiver = forward;
  const answer = value => ({ status: 200, body: JSON.stringify(value) });
  const host = {
    crypto, now: () => stamp, random: () => 0.5,
    setTimeout(cb, delay) { const id = ++timerID; timers.set(id, { cb, delay }); return { id }; },
    clearTimeout({ id }) { timers.delete(id); },
    ws: { connect(url) {
      assert.equal(url, 'wss://relay.invalid/v1/updates/?EIO=4&transport=websocket');
      return {
        onEvent(fn) { receive = fn; },
        send(frame) {
          if (frame.startsWith('40')) assert.equal(JSON.parse(frame.slice(2)).token, token);
          const call = /^42(\d+)(.*)$/.exec(frame);
          if (!call) return;
          const [event, payload] = JSON.parse(call[2]);
          assert.equal(event, 'rpc-call');
          calls.push(payload);
          const endpoint = receive;
          void Promise.resolve(receiver(payload)).then(result => {
            replies.push(result);
            endpoint({ kind: 'text', data: `43${call[1]}${JSON.stringify([result])}`, code: 0 });
          });
        },
        close() {}
      };
    } },
    http: { async request(method, uri, headers) {
      assert.equal(headers.get('Authorization'), `Bearer ${token}`);
      assert.equal(method, 'GET');
      const pathname = new URL(uri).pathname;
      if (pathname === '/v1/machines') return answer([]);
      if (pathname === '/v2/sessions') return answer({ sessions: rows, hasNext: false });
      if (pathname === `/v3/sessions/${sid}/messages` || pathname === `/v3/sessions/${other}/messages`) {
        return answer({ messages: [], hasMore: false });
      }
      throw new Error('unexpected_http_request');
    } }
  };
  app.initialize(host, {
    async loadServer() { return credentials.serverUrl; }, async loadCredentials() { return credentials; },
    async loadCache() { return null; }, async saveCache() {}, async clearAccount() {}
  }, 'fixture');
  t.after(() => app.dispose());
  const connect = async () => {
    packet('0{"sid":"fixture-engine","pingInterval":25000,"pingTimeout":20000}');
    packet('40');
    await app.syncNow();
  };
  await app.resume();
  await connect();
  await app.openSession(sid);
  assert.equal(app.model.syncReady, true);
  return { app, begin, update, connect, calls, replies, forward, cancel: () => permission.reset(),
    rpc: fn => { receiver = fn; },
    unknownMethod: async payload => ({ ok: true, result: await unsupported.handleRequest(payload) }),
    timeout() {
      const timer = [...timers.values()].find(entry => entry.delay === 50000);
      assert.ok(timer, 'RPC uses the official 50s ack deadline');
      timer.cb();
    }
  };
}

test('Harmony sends exact encrypted question answers and the official CLI resumes its blocked SDK call', async t => {
  const { app, begin, update, calls, replies } = await setup(t);
  const blocked = begin();
  update();
  const [form] = app.model.questions;
  assert.equal(form.id, scope);
  assert.equal(form.toolUseId, 'toolu_1');
  assert.equal(app.model.pending.length, 0, 'not a generic permission');
  await assert.rejects(app.decision(scope, 'approved'), /rpc_refused/);
  await assert.rejects(app.answerQuestion(form, []), /invalid_question_answer/);
  assert.equal(calls.length, 0);

  await app.answerQuestion(form, selections);
  assert.deepEqual(await blocked, { behavior: 'allow', updatedInput: { ...input, answers: providerAnswers } });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].method, `${sid}:permission`);
  assert.deepEqual(cli.decryptWithDataKey(cli.decodeBase64(calls[0].params), key), expected);
  assert.equal(cli.decryptWithDataKey(cli.decodeBase64(calls[0].params), otherKey), null);
  assert.equal(cli.decodeBase64(replies[0].result).length, 29, 'void CLI response is a sealed empty plaintext');
  assert.equal(app.model.questions.length, 1, 'ack alone cannot settle a form');
  update();
  assert.deepEqual(app.model.questions, []);
  assert.equal(app.model.approvals[0].status, 'approved');
  await assert.rejects(app.answerQuestion(form, selections), /stale_request/);
  assert.equal(calls.length, 1);
});

test('offline and stale forms never send; refused or timed-out replies leave the question retryable', async t => {
  const relay = await setup(t);
  const { app, begin, update, calls } = relay;
  const blocked = begin();
  update();
  const [form] = app.model.questions;
  await app.openSession(other);
  await assert.rejects(app.answerQuestion(form, selections), /stale_request/);
  await app.openSession(sid);
  update(pendingState({ questions: [{ ...prompts[0], question: 'A new prompt?' }] }));
  await assert.rejects(app.answerQuestion(form, selections), /stale_request/);
  update();
  app.setNetworkAvailable(false);
  await assert.rejects(app.answerQuestion(form, selections), /network_unavailable/);
  assert.deepEqual(calls, []);
  app.setNetworkAvailable(true);
  await relay.connect();

  relay.rpc(() => ({ ok: false, error: 'No route' }));
  await assert.rejects(app.answerQuestion(form, selections), /rpc_refused/);
  assert.equal(app.model.questions[0].id, scope);
  relay.rpc(relay.unknownMethod);
  await assert.rejects(app.answerQuestion(form, selections), /rpc_refused/);
  assert.equal(app.model.questions[0].id, scope);

  let lateReply;
  relay.rpc(() => new Promise(resolve => { lateReply = resolve; }));
  const waiting = app.answerQuestion(form, selections);
  await assert.rejects(app.answerQuestion(form, selections), /rpc_refused/);
  assert.equal(calls.length, 3, 'only one response can be in flight for a request');
  relay.timeout();
  await assert.rejects(waiting, /rpc_timeout/);
  lateReply({ ok: true });
  assert.equal(app.model.questions[0].id, scope);

  relay.rpc(() => new Promise(resolve => { lateReply = resolve; }));
  const switched = app.answerQuestion(form, selections);
  await app.openSession(other);
  lateReply({ ok: true });
  await assert.rejects(switched, /stale_request/);
  assert.deepEqual(app.model.questions, []);
  await app.openSession(sid);
  relay.rpc(relay.forward);
  await app.answerQuestion(form, selections);
  assert.equal((await blocked).updatedInput.answers[prompts[1].question], 'Desktop, Tablet');
  update();
  assert.deepEqual(app.model.questions, []);
});

test('a remote cancellation remains authoritative even if the CLI silently acknowledges an old answer', async t => {
  const { app, begin, cancel, update, calls } = await setup(t);
  const blocked = begin();
  update();
  const [form] = app.model.questions;
  const canceled = assert.rejects(blocked, /Session reset/);
  cancel();
  await canceled;

  // The terminal canceled before Harmony received the update. A void ack cannot tell the two cases apart.
  await app.answerQuestion(form, selections);
  assert.equal(app.model.questions.length, 1);
  update();
  assert.deepEqual(app.model.questions, []);
  assert.equal(app.model.approvals[0].status, 'canceled');
  await assert.rejects(app.answerQuestion(form, selections), /stale_request/);
  assert.equal(calls.length, 1);
});
