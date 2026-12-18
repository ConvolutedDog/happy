// Regenerate official-schema contract fixtures without installing project dependencies.
// Usage: WIRE_SCHEMA_NODE_MODULES=/absolute/path/to/node_modules node host-tests/fixtures.mjs [--check]
// Import the current happy-wire sources with their real zod and cuid2 dependencies.
import fs from 'node:fs';
import path from 'node:path';
import { registerHooks } from 'node:module';
import { createRequire } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, '../../../../..');
const original = path.join(repo, 'packages/happy-wire/src');
const dependencyRequire = createRequire(path.join(process.env.WIRE_SCHEMA_NODE_MODULES || path.join(original, '..', 'node_modules'), '../package.json'));
const dependencyUrls = new Map(['zod', '@paralleldrive/cuid2'].map(name => [name, pathToFileURL(dependencyRequire.resolve(name)).href]));
registerHooks({
    resolve(specifier, context, next) {
        if (dependencyUrls.has(specifier)) return { shortCircuit: true, url: dependencyUrls.get(specifier) };
        if (specifier.startsWith('.') && context.parentURL?.startsWith('file:') && path.dirname(fileURLToPath(context.parentURL)) === original && !specifier.endsWith('.ts')) {
            const target = path.join(original, specifier + '.ts');
            if (fs.existsSync(target)) return { shortCircuit: true, url: pathToFileURL(target).href };
        }
        return next(specifier, context);
    },
});
const z = await import(dependencyUrls.get('zod'));
const messages = await import(path.join(original, 'messages.ts'));
const legacy = await import(path.join(original, 'legacyProtocol.ts'));
const session = await import(path.join(original, 'sessionProtocol.ts'));
const meta = await import(path.join(original, 'messageMeta.ts'));
const rig = await import(path.join(original, 'rigMetadata.ts'));
const parse = (schema, value) => schema.parse(value);
const verifyOnly = process.argv.includes('--check');
const write = (file, data) => {
    const target = path.join(here, file);
    const text = JSON.stringify(data, null, 2) + '\n';
    if (!verifyOnly) fs.writeFileSync(target, text);
    else if (fs.readFileSync(target, 'utf8') !== text) throw new Error('Outdated wire fixture: ' + file);
};
// Session list response has an inline Fastify schema in sessionRoutes.ts; no happy-wire symbol.
const value = parse(z.object({
    id: z.string(), seq: z.number(), createdAt: z.number(), updatedAt: z.number(), active: z.boolean(), activeAt: z.number(),
    metadata: z.string(), metadataVersion: z.number(), agentState: z.string().nullable().optional(),
    agentStateVersion: z.number(), dataEncryptionKey: z.string().nullable().optional(), projectId: z.string().nullable().optional(),
}), { id: 's2', seq: 2, createdAt: 10, updatedAt: 20, active: true, activeAt: 22, metadata: 'bWV0YQ==', metadataVersion: 3, agentState: null, agentStateVersion: 4, dataEncryptionKey: 'a2V5', projectId: null });
const machineNew = { t: 'new-machine', machineId: 'm2', seq: 3, metadata: 'bWV0YQ==', metadataVersion: 1, daemonState: 'ZGFlbW9u', daemonStateVersion: 2, dataEncryptionKey: 'a2V5', active: false, activeAt: 12, createdAt: 10, updatedAt: 15 };
const machineUpdated = { t: 'update-machine', machineId: 'm1', metadata: null, daemonState: { version: 2, value: 'ZGFlbW9u' }, active: false, activeAt: 17 };
const secondSession = parse(messages.SessionMessageSchema, {
    id: 'msg2', seq: 2, localId: null, createdAt: 12, updatedAt: 13, content: { t: 'encrypted', c: 'cmlh' },
});
const envelopeBase = { id: 'e1', time: 1739000000000, role: 'agent' };
const rawEvents = {
    'text': [{ t: 'text', text: 'Hello, \u4e16\u754c' }, { t: 'text', text: 'Thinking...', thinking: true }, { t: 'text', text: '' }],
    'service': [{ t: 'service', text: 'Model switched' }],
    'tool-call-start': [{ t: 'tool-call-start', call: 't1', name: 'Bash', title: 'Run a command', description: 'Check repository', args: { command: 'ls', options: { n: null, safe: true } } }],
    'tool-call-end': [{ t: 'tool-call-end', call: 't1' }],
    'file': [{ t: 'file', ref: 'file-1', name: 'screenshot.png', size: 3512, mimeType: 'image/png', image: { width: 100, height: 50, thumbhash: '' } }, { t: 'file', ref: 'file-2', name: 'notes.txt', size: 0 }],
    'turn-start': [{ t: 'turn-start' }],
    'start': [{ t: 'start', title: 'Initial prompt' }, { t: 'start' }],
    'turn-end': ['completed', 'failed', 'cancelled'].map(status => ({ t: 'turn-end', status })),
    'stop': [{ t: 'stop' }],
};
const envelopes = Object.fromEntries(Object.entries(rawEvents).map(([key, values]) => [key, values.map(ev => parse(session.sessionEnvelopeSchema, { ...envelopeBase, ev }))]));
const wrongRole = ['service', 'start', 'stop'].map(kind => ({ ...envelopes[kind][0], role: 'user' }));
const invalidEnvelopes = [
    { id: 12, path: '$.id' }, { time: null, path: '$.time' }, { time: undefined, path: '$.time' }, { role: 'system', path: '$.role' }, { role: undefined, path: '$.role' }, { id: undefined, path: '$.id' },
    { ev: { ...envelopes.text[0].ev, t: 'future' }, path: '$.ev.t' }, { ev: { ...envelopes.text[0].ev, text: 2 }, path: '$.ev.text' },
    { ev: { ...envelopes.text[0].ev, thinking: 'true' }, path: '$.ev.thinking' }, { ev: { ...envelopes.service[0].ev, text: 1 }, path: '$.ev.text' },
    { ev: { ...envelopes['tool-call-start'][0].ev, call: 5 }, path: '$.ev.call' }, { ev: { ...envelopes['tool-call-start'][0].ev, name: undefined }, path: '$.ev.name' },
    { ev: { ...envelopes['tool-call-start'][0].ev, title: null }, path: '$.ev.title' }, { ev: { ...envelopes['tool-call-start'][0].ev, description: 2 }, path: '$.ev.description' },
    { ev: { ...envelopes['tool-call-start'][0].ev, args: undefined }, path: '$.ev.args' }, { ev: { ...envelopes['tool-call-start'][0].ev, args: [] }, path: '$.ev.args' },
    { ev: { ...envelopes['tool-call-start'][0].ev, args: 'ls' }, path: '$.ev.args' }, { ev: { ...envelopes.file[0].ev, ref: null }, path: '$.ev.ref' },
    { ev: { ...envelopes.file[0].ev, name: 2 }, path: '$.ev.name' }, { ev: { ...envelopes.file[0].ev, size: '12' }, path: '$.ev.size' },
    { ev: { ...envelopes.file[0].ev, mimeType: 5 }, path: '$.ev.mimeType' },
    { ev: { ...envelopes.file[0].ev, image: { ...envelopes.file[0].ev.image, width: '100' } }, path: '$.ev.image.width' },
    { ev: { ...envelopes.file[0].ev, image: { ...envelopes.file[0].ev.image, height: null } }, path: '$.ev.image.height' },
    { ev: { ...envelopes.file[0].ev, image: { ...envelopes.file[0].ev.image, thumbhash: false } }, path: '$.ev.image.thumbhash' },
    { ev: { ...envelopes.file[0].ev, image: null }, path: '$.ev.image' }, { ev: { ...envelopes.start[0].ev, title: true }, path: '$.ev.title' },
    { ev: { ...envelopes['turn-end'][0].ev, status: 'running' }, path: '$.ev.status' },
    { turn: null, path: '$.turn' }, { subagent: 9, path: '$.subagent' }, { claudeUuid: '', path: '$.claudeUuid' }, { codexItemId: '', path: '$.codexItemId' },
    { usage: { input_tokens: 1.5, output_tokens: 1 }, path: '$.usage.input_tokens' }, { usage: { input_tokens: 1, output_tokens: -1 }, path: '$.usage.output_tokens' },
    { usage: { input_tokens: 1, output_tokens: 1, context_window: 0 }, path: '$.usage.context_window' },
    { usage: { input_tokens: 1, output_tokens: 1, cache_read_input_tokens: null }, path: '$.usage.cache_read_input_tokens' },
    { usage: { input_tokens: 1 }, path: '$.usage.output_tokens' }, { usage: { input_tokens: 1, output_tokens: 1, service_tier: false }, path: '$.usage.service_tier' },
];
const invalidEnvelopeFixtures = invalidEnvelopes.map(({ path, ...overrides }) => ({
    path, value: { ...envelopeBase, ev: envelopes.text[0].ev, ...overrides },
}));
invalidEnvelopeFixtures.push(...wrongRole.map(value => ({ path: '$.role', value })));
for (const kind of ['text', 'tool-call-start', 'file', 'service']) for (const ev of rawEvents[kind]) {
    for (const key of Object.keys(ev)) {
        if (['t', 'args', 'image', 'mimeType', 'thinking'].includes(key)) continue;
        const candidate = { ...ev }; delete candidate[key];
        invalidEnvelopeFixtures.push({ value: { ...envelopeBase, ev: candidate }, path: '$.ev.' + key });
    }
}
for (const fixture of invalidEnvelopeFixtures) {
    if (session.sessionEnvelopeSchema.safeParse(JSON.parse(JSON.stringify(fixture.value))).success) {
        throw new Error('Expected officially invalid envelope at ' + fixture.path);
    }
}
const messagesFixtures = [
    { envelope: parse(messages.SessionMessageSchema, { id: 'msg1', seq: 1, localId: '8f972b020d0b69cb17fd7a023e91c23a', createdAt: 1739000000010, updatedAt: 1739000000011, content: { t: 'encrypted', c: 'Y2lwaGVydGV4dA==' } }), decrypted: parse(messages.MessageContentSchema, { role: 'user', content: { type: 'text', text: 'Hello' }, localKey: 'local' }), content: parse(messages.MessageContentSchema, { role: 'session', content: envelopes.text[0], meta: { sentFrom: 'android', model: null, allowedTools: ['Read'], disallowedTools: null, extra: [1, true] } }) },
    { envelope: secondSession, decrypted: parse(messages.MessageContentSchema, { role: 'user', content: { type: 'text', text: 'Hello' }, meta: { sentFrom: 'test', expectsAcceptance: true, queuedWhileBusy: false, permissionMode: 'yolo', modelProviderId: 'openai' } }), content: parse(messages.MessageContentSchema, { role: 'session', content: envelopes.file[0], meta: { customSystemPrompt: null } }) },
    { envelope: parse(messages.SessionMessageSchema, { id: 'msg3', seq: 3, localId: null, createdAt: 12, updatedAt: 13, content: { t: 'encrypted', c: '' } }), decrypted: parse(messages.MessageContentSchema, { role: 'session', content: { ...envelopes.stop[0], usage: { input_tokens: 0, output_tokens: 0 }, service_tier: 'standard' } }), content: parse(messages.MessageContentSchema, { role: 'session', content: { ...envelopes['tool-call-start'][0], subagent: 'cjld2cjxh0000qzrmn831i7rn', usage: { input_tokens: 43, output_tokens: 10, cache_creation_input_tokens: 0, cache_read_input_tokens: 0, context_window: 1000, futureCounter: 2 } }, meta: { fallbackModel: null } }) },
];
for (const entry of messagesFixtures) {
    entry.update = parse(messages.CoreUpdateContainerSchema, { id: 'u-' + entry.envelope.id, seq: entry.envelope.seq + 10, body: { t: 'new-message', sid: 's1', message: entry.envelope }, createdAt: 6 });
    entry.page = { messages: [entry.envelope], hasMore: entry.envelope.seq < 3 };
    entry.history = { messages: [parse(z.object({ id: z.string(), seq: z.number(), localId: z.string().nullable(), createdAt: z.number(), updatedAt: z.number() }), { ...entry.envelope })] };
    entry.legacyAgent = parse(legacy.AgentMessageSchema, { role: 'agent', content: { type: 'message', message: 'I found the issue in api/session.ts' }, meta: { displayText: 'Found issue' } });
    entry.rebound = parse(messages.MessageContentSchema, { role: 'session', content: { ...envelopes['tool-call-end'][0], id: 'step1a', claudeUuid: 'uuid-1', codexItemId: 'item-1', turn: 'turn-1' } });
}
const updates = [value && {
    id: 'u-session', seq: 2, createdAt: 6, body: parse(messages.CoreUpdateContainerSchema.shape.body, { t: 'update-session', id: 's1', metadata: { version: 7, value: 'bWV0YQ==' }, agentState: { version: 8, value: null } }),
}, value && {
    id: 'u-machine', seq: 3, body: parse(messages.CoreUpdateContainerSchema.shape.body, machineUpdated), createdAt: 7,
}, value && {
    id: 'u-new-machine', seq: 4, body: parse(messages.NewMachineUpdateContainerSchema, { id: 'u-new-machine', seq: 4, body: machineNew, createdAt: 8 }).body, createdAt: 8,
}, value && {
    id: 'u-delete-machine', seq: 6, body: { t: 'delete-machine', machineId: 'm1' }, createdAt: 10,
}];
const activities = z.array(z.union([
    z.object({ type: z.literal('activity'), id: z.string(), active: z.boolean(), activeAt: z.number(), thinking: z.boolean().optional() }),
    z.object({ type: z.literal('machine-activity'), id: z.string(), active: z.boolean(), activeAt: z.number() }),
])).parse([
    { type: 'activity', id: 's1', active: true, activeAt: 1739000000100, thinking: true },
    { type: 'activity', id: 's1', active: false, activeAt: 1739000000101, thinking: false },
    { type: 'machine-activity', id: 'm1', active: false, activeAt: 1739000000102 },
    { type: 'activity', id: 's1', active: true, activeAt: 1739000000103 },
]);
const metaFixtures = parse(meta.MessageMetaSchema, { sentFrom: 'android', expectsAcceptance: true, queuedWhileBusy: false, permissionMode: 'auto', model: null, modelProviderId: 'anthropic', fallbackModel: null, customSystemPrompt: null, appendSystemPrompt: 'Be concise', allowedTools: ['Read'], disallowedTools: null, effort: 'high', displayText: 'Hello' });
const rigs = {
    bot: parse(rig.RigBotSchema, { id: 'bot1', name: 'Name', username: 'example', workspaceId: 'ws1', orderKey: 'a0', systemKey: null, additive: [1] }),
    provider: parse(rig.RigProviderSchema, { id: 'p1', kind: 'api', name: 'Provider', extra: true }),
};
write('official-wire.json', {
    sessions: [{ value }, { value: { ...value, avatar: { url: 'https://www.happy.engineering/avatar', width: 64, height: 64 }, avatarVersion: { opaque: [1, 2, 3] } }, metadata: { path: '/home/example/project', host: 'example', name: 'Project', summary: { text: 'Summary', updatedAt: 123 } } }],
    updates,
    envelopes,
    invalidEnvelopes: invalidEnvelopeFixtures,
    messages: messagesFixtures,
    activities,
    meta: metaFixtures,
    rigs,
    emptyRecords: [
        parse(messages.MessageContentSchema, { role: 'user', content: { type: 'text', text: '' }, localKey: '', meta: { appendSystemPrompt: '' } }),
        parse(messages.MessageContentSchema, { role: 'agent', content: { type: 'output', data: { type: 'message', message: '' } } }),
        parse(messages.MessageContentSchema, { role: 'session', content: { ...envelopeBase, ev: { t: 'file', ref: '', name: '', size: 0, mimeType: '' } } }),
    ],
    agentStates: [
        { controlledByUser: true, requests: ['pending'], completedRequests: ['approved', 'denied', 'canceled', 'legacy', 'both'], value: { controlledByUser: true, requests: { pending: { tool: 'Bash', arguments: { command: 'ls' }, createdAt: 100, toolUseId: 't1' } }, completedRequests: { approved: { tool: 'Edit', arguments: { file: 'a' }, status: 'approved', completedAt: 102, decision: 'approved_for_session', allowedTools: ['Edit'] }, denied: { tool: 'Bash', arguments: null, status: 'denied', reason: 'No', completedAt: 103, decision: 'denied' }, canceled: { tool: 'Read', status: 'canceled', completedAt: 104, decision: 'abort' }, legacy: { tool: 'Bash', status: 'approved', allowTools: ['Bash'], completedAt: 101, decision: 'approved', reason: '' }, both: { tool: 'Read', status: 'approved', allowedTools: ['Read'], allowTools: ['Bash'], completedAt: 99 } }, communications: {}, completedCommunications: {} } },
        { controlledByUser: false, requests: [], completedRequests: [], value: { controlledByUser: false, requests: {}, completedRequests: {}, communications: { question: { kind: 'question', createdAt: 1, text: 'Choose one', form: { questions: [{ id: 'q1', header: 'Format', question: 'Pick output', multiSelect: true, allowCustom: false, required: false, options: [{ label: 'JSON', description: 'Machine-readable' }, { label: 'Text' }] }] } } }, completedCommunications: { answered: { kind: 'question', status: 'answered', completedAt: 2, answers: { q1: { options: ['JSON'], custom: 'YAML' } } } } } },
        {
            aliases: { controlledByUser: false, completedRequests: {
                allowed: { tool: 'Bash', status: 'approved', allowedTools: ['Bash'] },
                allow: { tool: 'Bash', status: 'approved', allowTools: ['Bash'] },
                both: { tool: 'Read', status: 'approved', allowedTools: ['Read'], allowTools: ['Bash'] },
                clear: { tool: 'Bash', status: 'approved', allowedTools: null, allowTools: ['Bash'] },
                none: { tool: 'Bash', status: 'approved' },
                invalid: { tool: 'Bash', status: 'approved', allowedTools: [3] },
                malformedWithFallback: { tool: 'Read', status: 'approved', allowedTools: [3], allowTools: ['Read'] },
                emptyWins: { tool: 'Read', status: 'approved', allowedTools: [], allowTools: ['Read'] },
            } },
            communications: { controlledByUser: false, communications: { question: { kind: 'question', form: { questions: [{ id: 'q1', header: 'H', question: 'Pick', multiSelect: true, options: [{ label: 'A' }] }] } } } },
        },
    ],
});
write('official-routes.json', {
    // Transcribed successful empty/side-effect bodies from sessionRoutes.ts, v3SessionRoutes.ts,
    // authRoutes.ts, and pingHandler.ts. RPC success with no handler result is a separate shape.
    empty: { sessionPage: { sessions: [], nextCursor: null, hasNext: false }, history: { messages: [], hasMore: false }, stored: { messages: [] }, ping: {}, authApproval: { success: true } },
    message: { sid: 's1', message: 'b3BhcXVlCg==', localId: 'local-message-1' },
    updateParams: [
        [true, { sid: 's1', expectedVersion: 7, metadata: 'bWV0YQ==' }, { sid: 's1', expectedVersion: 7, metadata: 'bWV0YQ==' }],
        [false, { sid: 's1', expectedVersion: 8, agentState: 'Y3R4' }, { sid: 's1', expectedVersion: 8, agentState: 'Y3R4' }],
        [false, { sid: 's1', expectedVersion: 8, agentState: null }, { sid: 's1', expectedVersion: 8, agentState: null }],
    ],
    // The following literal ack bodies are based on current server socket handlers.
    acks: [
        { result: 'success', version: 8, metadata: 'bWV0YQ==' }, { result: 'version-mismatch', version: 7, metadata: 'bWV0YQ==' }, { result: 'error' },
        { result: 'success', version: 9, agentState: null }, { result: 'success', version: 10, agentState: 'Y3R4' },
        { result: 'version-mismatch', version: 8, agentState: null }, { result: 'error' },
    ],
    rpc: [
        { ok: true, result: 'Y2lwaGVydGV4dA==' }, { ok: true, result: null }, { ok: true }, { ok: true, result: { ack: 'daemon-owned' } },
        { ok: false, error: 'Invalid parameters: method is required' }, { ok: false, error: 'RPC method not available' },
        { ok: false, error: 'Cannot call RPC on the same socket' }, { ok: false, error: 'RPC target disconnected' },
    ],
});
write('invalid-wire.json', { sessions: [value, value].map((v, i) => i === 0 ? { ...v, active: 'yes' } : { ...v, metadata: null }), messages: messagesFixtures.slice(0, 2).map((m, i) => i === 0 ? { ...m.envelope, id: null } : { ...m.envelope, content: { t: 'plain', c: 'Zx==' } }), updates: updates.map((u, i) => i < 2 ? { ...u, body: { t: 'delete-session', sid: i === 0 ? 8 : null } } : { ...u, body: { t: 'future-unknown' } }), activities: [{ type: 'activity', id: 's1', active: true, activeAt: 1, thinking: null }, { type: 'machine-activity', id: 's1', active: 'again', activeAt: 1 }] });
console.log(`Official-schema fixtures ${verifyOnly ? 'verified' : 'regenerated'}: ${messagesFixtures.length} messages, ${updates.length} updates, ${Object.values(envelopes).flat().length} envelopes, ${invalidEnvelopeFixtures.length} invalid envelopes`);
