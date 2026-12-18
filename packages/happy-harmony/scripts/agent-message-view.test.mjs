import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const load = loadHostModules(new Map([['@kit.ArkTS', { JSON }]]));
const { agentMessage } = load('service/AgentApiWire');
const { agentBlockViews, agentMessageRevision } = load('pages/AgentMessageView');
const from = content => agentMessage({ id: 'm', createdAt: 123, role: 'agent', metadata: {}, content }, 'fallback');

test('Agent content keeps the official interleaved blocks and suppresses raw results and file capabilities', () => {
  const content = [
    { type: 'text', text: 'Start **here**' },
    { type: 'reasoning', text: 'Reasoning' },
    { type: 'tool_call', name: 'exec_command', arguments: { secret: 'raw-secret' },
      status: 'running', presentation: { type: 'exec_command', command: 'print fixture' } },
    { type: 'file', name: 'fixture.pdf', attachment: 'capability-token', size: 1024 },
    { type: 'image', data: 'untrusted-image-data', mimeType: 'image/jpeg' },
    { type: 'text', text: 'Now done' },
  ];
  const message = from(content);
  const views = agentBlockViews(message);
  assert.deepEqual(views.map(block => block.kind), ['text', 'reasoning', 'tool', 'file', 'image', 'text']);
  assert.equal(views[0].text, 'Start **here**');
  assert.equal(views[2].text, 'print fixture');
  assert.equal(views[3].label, 'fixture.pdf');
  assert.doesNotMatch(JSON.stringify(views), /raw-secret|capability-token|untrusted-image-data/);
  content[2] = { ...content[2], status: 'completed', presentation: { ...content[2].presentation, output: 'fixture output' } };
  const completed = from(content);
  assert.equal(agentBlockViews(completed)[2].details, 'fixture output');
  assert.equal(completed.text, message.text);
  assert.notEqual(agentMessageRevision(completed), agentMessageRevision(message));
});
