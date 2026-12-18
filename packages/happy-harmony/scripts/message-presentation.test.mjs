import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import vm from 'node:vm';

const app = new URL('../entry/src/main/', import.meta.url);
const source = readFileSync(new URL('ets/pages/UiFormatter.ets', app), 'utf8')
  .replace(/^import\s*\{[^}]*\}\s+from\s+['"][^'"]+['"];?/gm, '')
  .replace(/^export\s+/gm, '');
const { chatRows, messageView } = vm.runInNewContext(
  stripTypeScriptTypes(source, { mode: 'strip' }) + '\n({ chatRows, messageView })',
  { parseJson: JSON.parse }, { filename: 'UiFormatter.ets' },
);

function translator(locale) {
  const { string } = JSON.parse(readFileSync(new URL(`resources/${locale}/element/string.json`, app), 'utf8'));
  const catalog = new Map(string.map(({ name, value }) => [name, value]));
  return (key, ...args) => {
    assert.ok(catalog.has(key), `${locale}: missing ${key}`);
    return catalog.get(key).replace(/\{(\d+)\}/g, (_, index) => args[index]);
  };
}
const en = translator('base');
const zh = translator('zh_CN');
const row = (body, id = 'server-row', seq = 1, localId = '') => ({ id, seq, localId, plain: JSON.stringify(body) });
const userText = text => ({ role: 'user', content: { type: 'text', text } });
const agentEvent = data => ({ role: 'agent', content: { id: 'cli-event', type: 'event', data } });
const gemini = data => ({ role: 'agent', content: { type: 'acp', provider: 'gemini', data } });
const envelope = (ev, fields = {}) => ({ id: 'protocol-event', time: 1000, role: 'agent', turn: 't1', ev, ...fields });
const asSession = content => ({ role: 'session', content });
const wrapped = (role, data) => ({ role, content: { type: 'session', data } });
const project = (body, t = en) => messageView(row(body), t);

test('CLI switch events are localized notices and real agent event messages stay visible', () => {
  for (const mode of ['local', 'remote']) {
    const body = agentEvent({ type: 'switch', mode });
    const result = project(body);
    assert.equal(result.kind, 'notice');
    assert.equal(result.sender, 'agent');
    assert.equal(result.text, `Switched to ${mode} mode`);
    assert.equal(project(body, zh).text, `已切换到 ${mode} 模式`);
  }
  const text = 'Codex error: Retry **once** {0}';
  const message = project(agentEvent({ type: 'message', message: text }), zh);
  assert.equal(message.kind, 'notice');
  assert.equal(message.text, text);
  assert.equal(message.lines.length, 0);
  assert.equal(project(agentEvent({ type: 'message', message: 'Turn started again' })).text, 'Turn started again');
});

test('ready, the exact old turn-start sentinel, permission transitions, and agent receipts have no row', () => {
  for (const data of [
    { type: 'ready' },
    { type: 'message', message: 'Turn started' },
    ...['default', 'acceptEdits', 'bypassPermissions', 'plan'].map(mode => ({ type: 'permission-mode-changed', mode })),
    { type: 'user-message-accepted', ref: 'user-message' },
    { type: 'user-message-rejected', ref: 'user-message', reason: 'Unsupported model' },
  ]) {
    assert.equal(project(agentEvent(data)), null, data.type);
  }
});

test('session control records are invisible in direct and both wrapped forms', () => {
  const controls = [
    envelope({ t: 'turn-start' }),
    ...['completed', 'failed', 'cancelled'].map(status => envelope({ t: 'turn-end', status })),
    envelope({ t: 'start', title: 'Search agent' }, { subagent: 'sub' }),
    envelope({ t: 'stop' }, { subagent: 'sub' }),
    envelope({ t: 'user-message-accepted', ref: 'msg', id: 'receipt', runId: 'run' }, { turn: undefined }),
    envelope({ t: 'user-message-rejected', ref: 'msg', reason: 'Unsupported model' }, { turn: undefined }),
    envelope({ t: 'service', text: '' }, { turn: undefined, usage: { input_tokens: 40, output_tokens: 10 } }),
    envelope({ t: 'service', text: ' \n' }, { usage: { input_tokens: 0, output_tokens: 0 } }),
  ];
  for (const control of controls) {
    assert.equal(project(asSession(control)), null, control.ev.t);
    assert.equal(project(wrapped('session', control)), null, control.ev.t);
    assert.equal(project(wrapped('agent', control)), null, control.ev.t);
  }
  const visible = envelope({ t: 'service', text: 'Service restored' }, { usage: { input_tokens: 40, output_tokens: 10 } });
  assert.equal(project(wrapped('agent', visible)).text, 'Service restored');
  assert.equal(project(wrapped('session', visible)).kind, 'service');
  assert.equal(project(wrapped('agent', envelope({ t: 'text', text: '**answer**' }))).lines[0].runs[0].kind, 'bold');
  assert.equal(project(wrapped('session', envelope({ t: 'text', text: 'user text' },
    { role: 'user', turn: undefined }))).sender, 'user');
});

test('only the known Gemini ACP control variants are hidden', () => {
  for (const type of ['task_started', 'task_complete', 'turn_aborted', 'token_count', 'token-count']) {
    assert.equal(project(gemini({ type, id: 'gemini-event' })), null, type);
  }
  assert.equal(project(gemini({ type: 'token_count', total_tokens: 10 })), null);
});

test('unknown, retired, and malformed records still have a placeholder', () => {
  for (const body of [
    { role: 'agent', content: { type: 'codex', data: { type: 'task_started', id: 'old' } } },
    { role: 'agent', content: { type: 'output', data: { type: 'tool_use' } } },
    { role: 'agent', content: { type: 'acp', provider: 'codex', data: { type: 'task_started', id: 'old' } } },
    { role: 'user', content: { type: 'event', id: 'x', data: { type: 'switch', mode: 'remote' } } },
    { role: 'agent', content: { type: 'event', data: { type: 'switch', mode: 'remote' } } },
    agentEvent({ type: 'switch', mode: 'future' }),
    agentEvent({ type: 'switch', mode: 1 }),
    agentEvent({ type: 'message', message: false }),
    agentEvent({ type: 'permission-mode-changed', mode: 'future' }),
    agentEvent({ type: 'user-message-accepted', ref: 1 }),
    agentEvent({ type: 'user-message-rejected', ref: 'msg' }),
    agentEvent({ type: 'future-event' }),
    asSession(envelope({ t: 'future-event' })),
    wrapped('agent', { ev: { t: 'text', text: 'missing envelope header' } }),
    wrapped('session', envelope({ t: 'text', text: 1 })),
    asSession(envelope({ t: 'text', text: 'no turn' }, { turn: undefined })),
    asSession(envelope({ t: 'turn-start' }, { turn: undefined })),
    asSession(envelope({ t: 'turn-end' })),
    asSession(envelope({ t: 'turn-end', status: 'canceled' })),
    asSession(envelope({ t: 'start', title: 1 })),
    asSession(envelope({ t: 'stop' }, { role: 'user' })),
    asSession(envelope({ t: 'stop' }, { subagent: 1 })),
    asSession(envelope({ t: 'user-message-accepted', ref: 'msg', id: 'receipt' })),
    asSession(envelope({ t: 'user-message-rejected', ref: 'msg', reason: false })),
    asSession(envelope({ t: 'service', text: '' }, { usage: { input_tokens: 1 } })),
    asSession(envelope({ t: 'service', text: 'wrong sender' }, { role: 'user' })),
    asSession(envelope({ t: 'tool-call-start', call: 'call', title: 1 })),
    asSession(envelope({ t: 'tool-call-end', call: 1 })),
    asSession(envelope({ t: 'tool-call-end', call: 'call', isError: 'true' })),
    gemini({ type: 'task_started' }),
    gemini({ type: 'token_count', id: 1 }),
    gemini({ type: 'future-event', id: 'gemini-event' }),
  ]) {
    assert.equal(project(body)?.text, 'This version does not support the message format.', JSON.stringify(body));
  }
  assert.equal(messageView({ ...row({}), plain: '{' }, en).text, en('message_unsupported'));
  assert.equal(messageView({ ...row({}), plain: '' }, en).text, en('message_unreadable'));
  assert.equal(project({ role: 'agent', content: { type: 'output', data: { type: 'message', message: 'Old reply' } } }).text,
    'Old reply');
});

test('hidden events preserve sorted messages, exact tool joins, and outbox echo by localId', () => {
  const start = (turn, subagent) => asSession(envelope(
    { t: 'tool-call-start', call: 'call', name: 'Read', title: 'Read', description: 'Reading', args: {} },
    { turn, subagent },
  ));
  const end = (turn, subagent) => asSession(envelope({ t: 'tool-call-end', call: 'call' }, { turn, subagent }));
  const pending = localId => ({ localId, text: JSON.stringify(userText('Same text')), sessionId: 'chat', state: 'sent' });
  const result = chatRows([
    row(end('t1', 'sub'), 'matched', 6),
    row(end('t2', 'sub'), 'unmatched', 8),
    row(end('t3'), 'other-turn', 9),
    row(start('t1'), 'main', 1),
    row(start('t1', 'sub'), 'sub', 3),
    row(agentEvent({ type: 'ready' }), 'ready', 4, 'echoed-id'),
    row(userText('Same text'), 'user', 5),
  ], [pending('echoed-id'), pending('unsent-id')], 'chat', en);
  assert.deepEqual(Array.from(result, item => [item.id, item.status]), [
    ['main', 'In progress'], ['sub', 'Finished'], ['user', ''], ['local:unsent-id', 'sent'],
  ]);
});

test('common tool names have localized default titles without overriding provider titles or unknown tool names', () => {
  const tool = (name, title) => asSession(envelope({ t: 'tool-call-start', call: 'c', name, title, description: 'Details {0}', args: {} }));
  for (const [name, english, chinese] of [
    ['CodexBash', 'Ran', '已执行'],
    ['apply_patch', 'Edited', '已编辑'],
    ['Read', 'Read', '已读取'],
    ['Grep', 'Searched', '已搜索'],
    ['WebFetch', 'Fetched', '已获取'],
    ['Task', 'Ran task', '已执行任务'],
    ['', 'Tool', '工具'],
    ['my_custom_tool', 'my_custom_tool', 'my_custom_tool'],
  ]) {
    assert.equal(project(tool(name, '')).title, english);
    assert.equal(project(tool(name, '   '), zh).title, chinese);
  }
  const result = project(tool('Read', 'Inspect {0}'), zh);
  assert.equal(result.title, 'Inspect {0}');
  assert.equal(result.text, 'Details {0}');
  assert.equal(result.status, zh('tool_running'));
});
