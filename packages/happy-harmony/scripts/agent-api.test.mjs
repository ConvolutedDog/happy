import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const tokens = [Buffer.alloc(32, 3).toString('base64url'), Buffer.alloc(32, 7).toString('base64url')];
const desktop = '/v0/bootstrap/desktop';
const mode = { providerId: 'codex', modelId: 'openai/gpt-5.6-sol', effort: 'low', serviceTier: null, permissionMode: 'auto' };
const message = (id, text, fields = {}) => ({ id, role: 'agent', createdAt: 123, content: [{ type: 'text', text }], metadata: {}, ...fields });
const catalog = (name, flags) => ({
  health: { capabilities: flags },
  config: { node: { name }, defaults: { providerId: mode.providerId, modelId: mode.modelId },
    models: { [mode.modelId]: { defaultEffort: mode.effort } } },
  projects: [{ id: 'p1', version: 'a', agents: [{ id: 'a1', version: 'b', title: 'stale' }] }],
  workspaces: [{ id: 'w1', version: 'a', agents: [{ id: 'a1', version: 'a', title: 'older' }] }],
  tasks: [{ id: 't1', version: 'c', agent: { id: 'a1', rootAgentId: 'a1', version: 'c', title: name,
    subtasks: [{ id: 'child', rootAgentId: 'a1', parentAgentId: 'a1', version: 'c', subtask: true }] } }],
  bots: [{ id: 'b1', version: 'a', agent: { id: 'a2', version: 'a', archivingAt: 123 } }],
  taskMemberships: [{ taskId: 't1', orderKey: 'b' }],
  cursor: 'desktop-cursor',
});

function platform(mocks = {}) {
  const sessions = [];
  const rcp = {
    Request: class {
      constructor(url, method, headers, body) { Object.assign(this, { url, method, headers, body }); }
    },
    createSession(options) {
      const state = { options, closed: false };
      sessions.push(state);
      return {
        async fetch(req) {
          assert.equal(options.requestConfiguration.security.remoteValidation, 'system');
          assert.equal(options.requestConfiguration.transfer.autoRedirect, false);
          const target = new URL(req.url);
          assert.equal(target.protocol, 'https:');
          assert.equal(target.hostname, '127.0.0.1');
          // RCP is native. The host mock forwards only to its loopback fixture over TCP;
          // the production adapter above is still responsible for configuring system TLS.
          const response = await fetch(`http://${target.host}${target.pathname}${target.search}`, {
            method: req.method, headers: req.headers, body: req.body, redirect: 'manual'
          });
          return { statusCode: response.status, body: await response.arrayBuffer() };
        },
        close() { state.closed = true; },
      };
    },
    ...mocks
  };
  const load = loadHostModules(new Map([
    ['@kit.ArkTS', { JSON, url: { URL: { parseURL: input => new URL(input) } } }],
    ['@kit.RemoteCommunicationKit', { rcp }],
    ['@happy/nacl', { nacl: { random: randomBytes } }],
  ]));
  return { ...load('service/AgentApi'), ...load('api/NativeAgentApiHttps'), sessions };
}

async function fixture(t, routes) {
  const calls = [];
  const server = createServer(async (req, res) => {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const call = { path: req.url, method: req.method, headers: req.headers, text: Buffer.concat(chunks).toString('utf8') };
    calls.push(call);
    const route = routes[`${req.method} ${req.url}`];
    const answer = route ? route(call) : { status: 404, json: { code: 'not_found' } };
    res.writeHead(answer.status ?? 200, { 'Content-Type': 'application/json', ...answer.headers });
    res.end(answer.bytes ?? (answer.json === undefined ? '' : JSON.stringify(answer.json)));
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise(resolve => {
    server.close(resolve);
    server.closeAllConnections();
  }));
  return { origin: `https://127.0.0.1:${server.address().port}`, calls };
}

test('desktop bootstrap indexes versioned nested agents and isolates catalog, token, and capabilities', async t => {
  const routes = name => ({
    [`GET ${desktop}`]: () => ({ json: catalog(name, { conversationMentions: name === 'First' ? true : 'true', search: true }) }),
    'POST /v0/agents/a1/send': () => ({ status: 202, json: {} }),
  });
  const a = await fixture(t, routes('First'));
  const b = await fixture(t, routes('Second'));
  const { AgentApi, NativeAgentApiHttps, sessions } = platform();
  const first = new AgentApi(new NativeAgentApiHttps(a.origin, tokens[0]));
  const second = new AgentApi(new NativeAgentApiHttps(b.origin, tokens[1]));
  const [x, y] = await Promise.all([first.loadCatalog(), second.loadCatalog()]);
  assert.equal(x.agents.get('a1').title, 'First');
  assert.equal(y.agents.get('a1').title, 'Second');
  assert.equal(x.agents.get('a2').archived, true);
  assert.equal(x.agents.get('a2').sendable, false);
  assert.equal(x.agents.get('child').visible, false);
  assert.equal(x.agents.get('child').sendable, false);
  assert.equal(x.conversationId(x.agents.get('child')), 't1');
  assert.equal(x.taskMemberships[0].taskId, 't1');
  assert.equal(x.cursor, 'desktop-cursor');
  assert.equal(x.surfaces, null);
  assert.deepEqual(x.defaultMode, mode);
  assert.equal(x.capabilities.mentions, true);
  assert.equal(y.capabilities.mentions, false);
  assert.equal(y.capabilities.search, true);

  const text = '[Ann](happy://users/ann) [Ann again](happy://users/ann) [Bo](<happy://users/bo> "title") ' +
    '![Z](happy://users/z) `[Code](happy://users/code)` \\[Escaped](happy://users/escape)\n' +
    '~~~\n[Fenced](happy://users/fenced)\n~~~\n';
  assert.equal(await first.send('a1', 'idone', text, x.defaultMode), null);
  assert.equal(await second.send('a1', 'idtwo', text, y.defaultMode), null);
  for (const [server, token] of [[a, tokens[0]], [b, tokens[1]]]) {
    for (const call of server.calls) {
      assert.equal(call.headers.authorization, `Bearer ${token}`);
      assert.equal(call.headers['happy-protocol'], '35');
      assert.equal(call.headers['x-happy-image-refs'], '1');
    }
    assert.equal(server.calls[0].headers['content-type'], undefined);
    assert.equal(server.calls[1].headers['content-type'], 'application/json');
  }
  assert.deepEqual(JSON.parse(a.calls[1].text), {
    id: 'idone', text, delivery: 'steer', clientMetadata: { composer: 'mobile' }, mode, mentions: ['ann', 'bo']
  });
  assert.deepEqual(JSON.parse(b.calls[1].text), { id: 'idtwo', text, delivery: 'steer', clientMetadata: { composer: 'mobile' }, mode });
  assert.equal(sessions.every(session => session.closed), true);
});

test('conversation reads the official bootstrap and newest run page, with unknown and omitted data', async t => {
  const agentId = 'c ü/?';
  const path = '/v0/agents/c%20%C3%BC%2F%3F';
  const pending = message('pending', 'Waiting', { role: 'user', status: 'pending', delivery: 'steer', mode, runId: null });
  const server = await fixture(t, {
    [`GET ${path}/bootstrap`]: () => ({ json: {
      agent: { id: agentId, parentAgentId: 'a1', subtask: true },
      cursor: 'bootstrap-cursor', mode: { ...mode, permissionMode: 'workspace_write' },
      draft: { value: { text: 'a draft', ...mode }, updatedAt: 44 }, pending: [pending]
    } }),
    [`GET ${path}/messages?limit=100&omitToolData=true`]: () => ({ json: {
      hasMore: true, cursor: 'history-cursor', runs: [
        { id: 'r1', kind: 'standalone', messages: [message('m1', 'Hi', { content: [
          { type: 'text', text: 'Hi' }, { type: 'future', extra: 1 }, { type: 'text', text: '世界' }
        ] }), { role: 'agent', content: 'bad' }] },
        { id: 'r2', status: 'running', messages: [] }
      ]
    } }),
  });
  const { AgentApi, NativeAgentApiHttps } = platform();
  const result = await new AgentApi(new NativeAgentApiHttps(server.origin, tokens[0])).loadConversation(agentId);
  assert.deepEqual(server.calls.map(call => call.path).sort(), [
    `${path}/bootstrap`, `${path}/messages?limit=100&omitToolData=true`,
  ]);
  assert.equal(result.bootstrap.agent.sendable, true);
  assert.equal(result.bootstrap.agent.status, 'idle');
  assert.equal(result.bootstrap.draft.text, 'a draft');
  assert.deepEqual(result.bootstrap.mode, mode);
  assert.equal(result.bootstrap.pending[0].text, 'Waiting');
  assert.equal(result.bootstrap.slashCommands, null);
  assert.equal(result.bootstrap.cursor, 'bootstrap-cursor');
  assert.equal(result.history.cursor, 'history-cursor');
  assert.equal(result.history.hasMore, true);
  const [first, second] = result.history.runs;
  assert.equal(first.standalone, true);
  assert.equal(second.status, 'running');
  assert.equal(first.messages[0].text, 'Hi\n世界');
  assert.equal(first.messages[0].content[1].type, 'future');
  assert.equal(first.messages[1].id, 'r1:1');
  assert.equal(first.messages[1].serverId, null);
  assert.equal(first.messages[1].undisplayable, 'message_shape');
});

test('send uses a stable caller id and mode, keeps a typed acknowledgment and never assumes device reporting', async t => {
  const server = await fixture(t, {
    [`GET ${desktop}`]: () => ({ json: {} }),
    'GET /v0/config': () => ({ json: { config: { defaults: { ...mode, serviceTier: 'fast', permissionMode: 'full_access' } } } }),
    'POST /v0/agents/a1/send': call => {
      const body = JSON.parse(call.text);
      return { status: 202, json: { message: message(body.id, body.text, {
        role: 'user', status: 'pending', runId: null, mode: body.mode, delivery: body.delivery
      }) } };
    },
  });
  const { AgentApi, NativeAgentApiHttps, newAgentMessageId } = platform();
  const api = new AgentApi(new NativeAgentApiHttps(server.origin, tokens[0]));
  const empty = await api.loadCatalog();
  assert.equal(empty.agents.size, 0);
  assert.deepEqual(empty.projects, []);
  assert.equal(empty.defaultMode, null);
  const configured = await api.loadDefaultMode();
  assert.deepEqual(configured, { ...mode, serviceTier: 'fast', permissionMode: 'full_access' });
  assert.equal(server.calls[1].headers['x-happy-image-refs'], undefined);
  const id = newAgentMessageId();
  assert.match(id, /^[a-z][a-z0-9]{23}$/);
  const text = '  Actual text\n  ';
  for (let i = 0; i < 2; i++) {
    const sent = await api.send('a1', id, text, configured);
    assert.equal(sent.id, id);
    assert.equal(sent.text, text);
    assert.equal(sent.status, 'pending');
  }
  assert.deepEqual(JSON.parse(server.calls[2].text), {
    id, text, delivery: 'steer', clientMetadata: { composer: 'mobile' }, mode: configured
  });
  assert.equal(server.calls[2].text, server.calls[3].text);
});

test('a late bootstrap cannot re-enable mentions after an omitted-capabilities refresh', async () => {
  const { AgentApi } = platform();
  const reads = [];
  const writes = [];
  const api = new AgentApi({
    request(method, path, body) {
      if (method === 'GET') return new Promise(resolve => reads.push(resolve));
      writes.push(JSON.parse(body));
      return Promise.resolve({ status: 204, body: '' });
    }
  });
  const old = api.loadCatalog();
  const current = api.loadCatalog();
  reads[1]({ status: 200, body: '{}' });
  await current;
  reads[0]({ status: 200, body: JSON.stringify({ health: { capabilities: { conversationMentions: true } } }) });
  await old;
  assert.equal(await api.send('a1', 'idone', '[Ann](happy://users/ann)', mode), null);
  assert.equal(Object.hasOwn(writes[0], 'mentions'), false);
});

test('401, daemon refusals, malformed replies, mismatched ids and unsupported routes fail distinctly', async t => {
  const server = await fixture(t, {
    [`GET ${desktop}`]: () => ({ status: 401, bytes: Buffer.from([255]) }),
    'GET /v0/config': () => ({ bytes: '{bad' }),
    'GET /v0/agents/mismatch/bootstrap': () => ({ json: { agent: { id: 'other' } } }),
    'GET /v0/agents/mismatch/messages?limit=100&omitToolData=true': () => ({ json: { runs: [] } }),
    'GET /v0/agents/invalid/bootstrap': () => ({ json: { agent: { id: 'invalid' } } }),
    'GET /v0/agents/invalid/messages?limit=100&omitToolData=true': () => ({ json: {} }),
    'POST /v0/agents/a1/send': () => ({ status: 503, json: { code: 'draining', error: 'Fixture account content' } }),
    'POST /v0/agents/a2/send': () => ({ status: 200, bytes: Buffer.from([255]) }),
    'POST /v0/agents/a3/send': () => ({ status: 202, json: { message: message('another', 'wrong id') } }),
  });
  const { AgentApi, AgentApiError, NativeAgentApiHttps, sessions } = platform();
  const transport = new NativeAgentApiHttps(server.origin, tokens[0]);
  const api = new AgentApi(transport);
  const fails = (reason, status, code = null) => err => err instanceof AgentApiError && err.reason === reason &&
    err.status === status && err.code === code && err.message === `agent_api_${reason}`;
  await assert.rejects(api.loadCatalog(), fails('revoked', 401));
  await assert.rejects(api.loadDefaultMode(), fails('invalid_response', 200));
  await assert.rejects(api.loadConversation('mismatch'), fails('invalid_response', 0));
  await assert.rejects(api.loadConversation('invalid'), fails('invalid_response', 0));
  await assert.rejects(api.send('a1', 'idone', 'hello', mode), fails('http', 503, 'draining'));
  await assert.rejects(api.send('a2', 'idone', 'hello', mode), fails('invalid_response', 200));
  await assert.rejects(api.send('a3', 'idone', 'hello', mode), fails('invalid_response', 0));
  const count = server.calls.length;
  for (const route of ['/v0/mobile-connector/handshake', '//other.example/v0/config', '/v0/agents/%2E%2E/bootstrap',
    '/v0/agents/a1/bootstrap\n', '/v0/agents/id/messages?limit=999']) {
    await assert.rejects(transport.request('GET', route), fails('invalid_request', 0));
  }
  await assert.rejects(api.send('a1', 'idone', ' ', mode), fails('invalid_request', 0));
  await assert.rejects(api.loadConversation('..'), fails('invalid_request', 0));
  assert.throws(() => new NativeAgentApiHttps(server.origin + '/', tokens[0]), fails('invalid_request', 0));
  assert.throws(() => new NativeAgentApiHttps(server.origin, tokens[0] + '\n'), fails('invalid_request', 0));
  assert.equal(server.calls.length, count);
  assert.equal(sessions.every(session => session.closed), true);
});

test('redirect refuses without touching the destination and network failures redact underlying errors', async t => {
  const target = await fixture(t, { [`GET ${desktop}`]: () => ({ json: {} }) });
  const server = await fixture(t, {
    [`GET ${desktop}`]: () => ({ status: 302, headers: { Location: `http://${new URL(target.origin).host}${desktop}` },
      bytes: '<html>Moved</html>' }),
  });
  const { AgentApi, NativeAgentApiHttps, sessions } = platform();
  const api = new AgentApi(new NativeAgentApiHttps(server.origin, tokens[0]));
  await assert.rejects(api.loadCatalog(), { reason: 'http', status: 302, code: null });
  assert.equal(target.calls.length, 0);
  assert.equal(sessions[0].closed, true);
  const offline = new AgentApi({ request: async () => { throw new Error('contents of a platform diagnostic'); } });
  await assert.rejects(offline.loadCatalog(), { reason: 'unavailable', status: 0, message: 'agent_api_unavailable' });
});
