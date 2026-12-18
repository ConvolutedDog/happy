import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const load = loadHostModules(new Map([['@kit.ArkTS', { JSON }]]));
const { AgentWorkspace } = load('service/AgentWorkspace');
const { AgentApi } = load('service/AgentApi');
const turnMode = { providerId: 'claude', modelId: 'test-model', effort: 'medium', permissionMode: 'auto' };
const thread = { id: 'mythread', title: 'Fixture Agent chat', userVisible: true, canSendMessages: true };
const message = (id, text) => ({
  id, role: 'user', createdAt: 12345, metadata: { userId: 'fixture' }, content: [{ type: 'text', text }],
});
const reply = value => ({ status: 200, body: JSON.stringify(value) });

test('Agent workspace opens actual catalog and history, reconciles optimistic sends and reuses an uncertain ID', async () => {
  let latest;
  const sent = [];
  let history = [];
  const agent = new AgentApi({
    async request(method, route, body) {
      if (route === '/v0/bootstrap/desktop') return reply({ workspaces: [{ id: 'owner', agents: [thread,
        { id: 'hidden', userVisible: false }] }] });
      if (route === '/v0/agents/mythread/bootstrap') return reply({ agent: thread, mode: turnMode,
        draft: { updatedAt: 123, value: { text: 'server draft' } }, pending: [] });
      if (route === '/v0/agents/mythread/messages?limit=100&omitToolData=true') return reply({ runs: [{ id: 'run', messages: history }] });
      assert.equal(method, 'POST');
      assert.equal(route, '/v0/agents/mythread/send');
      const request = JSON.parse(body);
      sent.push(request);
      if (sent.length === 1) throw Error('fixture first result did not arrive');
      return reply({}); // A valid ack need not include a message.
    },
  });
  let ids = 0;
  const workspace = new AgentWorkspace({ load: async () => ({}) }, () => agent,
    () => `afixture${++ids}`, view => { latest = view; });
  await workspace.open('saved', 'Fixture Agent');
  assert.deepEqual(latest.threads.map(row => row.id), ['mythread']);
  await workspace.select(latest.threads[0]);
  assert.equal(latest.draft, 'server draft');
  workspace.edit('hello fixture');
  await workspace.send();
  assert.equal(latest.uncertain, true);
  assert.equal(latest.draft, 'hello fixture');
  workspace.edit('must not change the in-flight message');
  await workspace.send();
  assert.deepEqual(sent.map(row => [row.id, row.text]), [['afixture1', 'hello fixture'], ['afixture1', 'hello fixture']]);
  assert.equal(ids, 1);
  assert.equal(latest.uncertain, false);
  assert.equal(latest.draft, '');
  assert.equal(latest.rows.length, 1);
  assert.equal(latest.rows[0].text, 'hello fixture');
  history = [message(sent[0].id, 'hello fixture')];
  await workspace.refresh();
  assert.equal(latest.rows.length, 1);
  assert.equal(latest.rows[0].serverId, sent[0].id);
});

test('switching a saved Agent connection discards late catalog and no longer retains the old credential in the controller', async () => {
  let latest;
  let release;
  const pause = new Promise(resolve => { release = resolve; });
  const make = account => new AgentApi({ request: async () => {
    if (account.id === 'first') await pause;
    return reply({ projects: [{ id: account.id, agents: [{ id: account.id, title: account.id }] }] });
  } });
  const workspace = new AgentWorkspace({ load: async id => ({ id }) }, make,
    () => 'afixture', view => { latest = view; });
  const first = workspace.open('first', 'First');
  await Promise.resolve();
  await workspace.open('second', 'Second');
  release();
  await first;
  assert.equal(latest.name, 'Second');
  assert.deepEqual(latest.threads.map(row => row.id), ['second']);
  workspace.close();
  assert.equal(latest.name, '');
  assert.deepEqual(latest.threads, []);
});

test('Agent history pages by first run, survives an overlapping refresh, and retries with the same boundary', async () => {
  let latest;
  const calls = [];
  const before = '/v0/agents/mythread/messages?limit=100&before=old%20%2F%26&omitToolData=true';
  const run = (id, when) => ({ id, messages: [{ ...message(id, id), createdAt: when }] });
  let runs = [run('old /&', 2), run('next', 3)];
  let fail = true;
  const api = new AgentApi({
    async request(_method, route) {
      if (route === '/v0/bootstrap/desktop') return reply({ workspaces: [{ id: 'owner', agents: [thread] }] });
      if (route.endsWith('/bootstrap')) return reply({ agent: thread, mode: turnMode });
      if (!route.includes('before=')) return reply({ runs, hasMore: true, cursor: 'not-a-run-id' });
      calls.push(route);
      assert.equal(route, before);
      if (fail) { fail = false; throw Error('offline'); }
      return reply({ runs: [run('earliest', 1), run('old /&', 2)], hasMore: false });
    },
  });
  const workspace = new AgentWorkspace({ load: async () => ({}) }, () => api, () => 'afixture', view => { latest = view; });
  await workspace.open('saved', 'Fixture Agent');
  await workspace.select(latest.threads[0]);
  assert.equal(latest.hasOlder, true);
  await workspace.loadOlder();
  assert.equal(latest.olderFailed, true);
  assert.deepEqual(latest.rows.map(row => row.id), ['old /&', 'next']);
  await workspace.loadOlder();
  assert.equal(latest.hasOlder, false);
  assert.equal(latest.olderFailed, false);
  assert.deepEqual(latest.rows.map(row => row.id), ['earliest', 'old /&', 'next']);
  runs = [run('next', 3), run('newest', 4)];
  await workspace.refresh();
  assert.deepEqual(latest.rows.map(row => row.id), ['earliest', 'old /&', 'next', 'newest']);
  assert.equal(latest.hasOlder, false);
  assert.deepEqual(calls, [before, before]);
  runs = [run('disjoint', 10)];
  await workspace.refresh();
  assert.deepEqual(latest.rows.map(row => row.id), ['disjoint']);
  assert.equal(latest.hasOlder, true);
});
