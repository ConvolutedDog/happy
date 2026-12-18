// Off-device contract checks. Not part of the HAR and not an ArkTS compiler.
import assert from 'node:assert/strict';

export async function verify({ load, fixture, assert: suppliedAssert }) {
    assert.equal(suppliedAssert, assert);
    const W = load('Index.ets');

    const official = fixture('official-wire.json');
    const routes = fixture('official-routes.json');
    let checks = 0;
    const failures = [];
    function check(fn) {
        try { fn(); checks++; } catch (error) { failures.push(error.stack); }
    }
    const rejects = (fn, where) => {
        assert.throws(fn, error => error instanceof W.WireError && (where === undefined || error.path === where));
    };
    const parse = value => W.parseJson(JSON.stringify(value));
    const stable = value => {
        if (Array.isArray(value)) return '[' + value.map(stable).join(',') + ']';
        if (value !== null && typeof value === 'object') return '{' + Object.keys(value).filter(k => value[k] !== undefined).sort().map(k => JSON.stringify(k) + ':' + stable(value[k])).join(',') + '}';
        return JSON.stringify(value);
    };
    const same = (actual, expected) => assert.equal(stable(actual), stable(expected));

    for (const message of official.messages) {
        check(() => {
            same(W.parseMessage(message.envelope, '$'), message.envelope);
            same(W.parseMessage(message.update.body.message, '$'), message.update.body.message);
            same(W.parseUpdate(message.update), message.update);
            same(W.parseMessageContent(message.decrypted), message.decrypted);
            same(W.parseMessageContent(message.legacyAgent, 'body'), message.legacyAgent);
            if (message.content.role === 'session') {
                same(W.parseEnvelope(message.content.content), message.content.content);
                same(W.parseMessageContent(message.content), message.content);
            }
            same(W.parseMessagePage(message.page), message.page);
            same(W.parseStoredMessages(message.history), message.history);
            same(W.parseMessageContent(message.rebound), message.rebound);
        });
    }

    const allEnvelopes = official.envelopes;
    for (const values of Object.values(allEnvelopes)) {
        for (const entry of values) check(() => {
            const parsed = W.parseEnvelope(parse(entry));
            assert.equal(parsed.role, entry.role);
            assert.equal(parsed.ev.t, entry.ev.t);
            same(parsed, entry);
        });
    }
    const text = official.messages[0].content.content;
    assert.ok(text, 'checked official session text fixture');
    for (const { value, path } of official.invalidEnvelopes) check(() => rejects(() => W.parseEnvelope(parse(value)), path));
    for (const value of official.emptyRecords) check(() => same(W.parseMessageContent(parse(value)), value));
    for (const update of official.updates) check(() => same(W.parseUpdate(parse(update)), update));
    check(() => {
        rejects(() => W.parseMessageContent({ role: 'session', content: { ...text, role: 'system' } }));
        rejects(() => W.parseMessageContent({ role: 'system', content: { type: 'output' } }));
        rejects(() => W.parseMessageContent({ role: 'user', content: { type: 'text', text: 3 } }));
        rejects(() => W.parseEnvelope({ ...text, ev: { ...text.ev, t: 'rejected' } }));
    });

    for (const entry of official.sessions) check(() => {
        same(W.parseSession(entry.value), entry.value);
        if (entry.metadata !== undefined) {
            const m = W.parseSessionMetadata(entry.metadata);
            assert.equal(m.name, entry.metadata.name);
            same(m.summary, entry.metadata.summary);
        }
    });
    for (const key of ['id', 'metadata', 'metadataVersion', 'agentStateVersion', 'active', 'seq']) check(() => {
        const candidate = { ...official.sessions[0].value };
        delete candidate[key];
        rejects(() => W.parseSession(candidate), '$.' + key);
    });
    check(() => {
        const bad = fixture('invalid-wire.json');
        for (const entry of bad.sessions) rejects(() => W.parseSession(entry));
        for (const entry of bad.messages) rejects(() => W.parseMessage(entry));
        for (const entry of bad.updates) rejects(() => W.parseUpdate(entry));
        for (const entry of bad.activities) rejects(() => W.parseActivity(entry));
        rejects(() => W.parseActivity({ type: 'activity', id: 's', active: false, activeAt: 1, thinking: null }));
        rejects(() => W.parseActivityEvent('activity', { type: 'machine-activity', id: 's', active: false, activeAt: 1 }));
        rejects(() => W.parseUpdate({ ...official.updates[0], body: { t: 'future-unknown' } }), '$.body.t');
        rejects(() => W.parseActivityEvent('usage', { type: 'usage', id: 's', active: false, activeAt: 1 }));
        const record = W.parseMessageContent({ role: 'session', content: { ...text, usage: { input_tokens: 0, output_tokens: 2, service_tier: 'standard' } }, meta: { unknown: 'future-readable-extension', model: null } });
        assert.equal(record.meta.unknown, 'future-readable-extension');
        assert.equal(record.content.usage.service_tier, 'standard');
        assert.equal(W.parseMessageContent({ ...text, role: 'agent', content: { type: 'future-agent-output' }, meta: { model: null, extra: { enabled: true } } }).content.type, 'future-agent-output');
        rejects(() => W.parseMessageContent({ role: 'session', content: { ...text, ev: { t: 'stop' }, role: 'user' } }), '$.content.role');
        rejects(() => W.parseMessageContent({ role: 'user', content: { type: 'text', text: 'hi' }, meta: { model: 1 } }));
        rejects(() => W.parseMessageContent({ role: 'agent', content: { type: 'message' }, meta: { allowedTools: [2] } }), '$.meta.allowedTools[0]');
        rejects(() => W.parseMessageMeta({ model: 3 }));
        assert.equal(W.parseMessageMeta({ unknown: 'future-readable-extension', model: null }).unknown, 'future-readable-extension');
        same(W.parseMessageMeta(official.meta), official.meta);
        for (const value of [null, 'top-level', [], true, 3]) same(W.parseJson(JSON.stringify(value)), value);
        assert.throws(() => W.parseJson('{synthetic-parser-input'), error => error instanceof W.WireError && error.message === '$: malformed JSON');
        rejects(() => W.parseJson('{"__proto__":{"polluted":true}}'), '$');
        rejects(() => W.parseEnvelope({ ...text, time: null }), '$.time');
        rejects(() => W.parseEnvelope({ ...text, turn: null }), '$.turn');
        rejects(() => W.parseEnvelope({ ...text, usage: { input_tokens: 1, output_tokens: 2, context_window: 0 } }), '$.usage.context_window');
        rejects(() => W.parseEnvelope({ ...text, usage: { input_tokens: 1, output_tokens: 2, context_window: 8, cache_read_input_tokens: null } }), '$.usage.cache_read_input_tokens');
        rejects(() => W.parseMessage({ ...official.messages[0].envelope, content: { t: 'plain', c: 'x' } }), '$.content.t');
        rejects(() => W.parseMessage({ ...official.messages[0].envelope, content: { t: 'encrypted', c: null } }), '$.content.c');
        assert.equal(W.parseMessageMeta({ model: 'x', customSystemPrompt: 'y' }).customSystemPrompt, 'y');
        assert.equal(W.parseMessageMeta({ model: 'x', expectAcceptance: true }).expectAcceptance, true);
    });
    check(() => same(W.parseSessionPage(parse(routes.empty.sessionPage)), routes.empty.sessionPage));
    check(() => same(W.parseMessagePage(parse(routes.empty.history)), routes.empty.history));
    check(() => same(W.parseStoredMessages(parse(routes.empty.stored)), routes.empty.stored));
    check(() => same(W.parseStoredMessages(parse({})), routes.empty.stored)); // Android ApiStoredMessages default.
    check(() => same(W.parseAcknowledgedEvent(parse(routes.empty.ping)), routes.empty.ping));
    check(() => same(W.parseAcknowledgedEvent(parse(routes.empty.authApproval)), routes.empty.authApproval));
    check(() => {
        const session = { ...official.sessions[0].value, avatar: null, avatarVersion: 0, agentState: '', metadata: '' };
        same(W.parseSession(parse(session)), session);
        const update = { t: 'update-session', id: 's1', metadata: { version: 1, value: '' }, agentState: { version: 1, value: '' }, avatar: null, avatarVersion: 0 };
        same(W.parseUpdateBody(parse(update)), update);
        assert.deepEqual(W.parseUpdateBody({ t: 'update-session', id: 's1', agentState: null }), { t: 'update-session', id: 's1', agentState: null });
        rejects(() => W.parseUpdateBody({ ...update, agentState: { version: 1 } }), '$.agentState.value');
    });
    check(() => {
        const agent = W.parseMessageContent({ role: 'agent', content: { type: 'message', message: 'I found the issue in api/session.ts' }, meta: { displayText: 'Found issue' } });
        assert.equal(agent.content.type, 'message');
        assert.equal(W.parseLegacyOutput(agent.content).message, agent.content.message);
        assert.equal(W.parseLegacyOutput({ type: 'future-custom', payload: 3 }).payload, 3);
        rejects(() => W.parseLegacyOutput({ type: 'message' }));
        rejects(() => W.parseLegacyOutput({ type: 'message', message: 1 }));
        rejects(() => W.parseMessageContent({ role: 'agent', content: { type: 'output', data: {} }, meta: [] }));
        rejects(() => W.parseMessageContent({ role: 'user', content: { type: 'text', text: 'hi' }, localKey: 3 }));
    });

    for (const entry of official.agentStates) {
        if (entry.value !== undefined) check(() => {
            const state = W.parseAgentState(entry.value);
            assert.equal(state.controlledByUser, entry.controlledByUser);
            assert.deepEqual(Object.keys(state.requests), entry.requests);
            assert.deepEqual(Object.keys(state.completedRequests), entry.completedRequests);
            if (entry.completedRequests.length > 0) {
                assert.equal(state.completedRequests.denied?.allowedTools, undefined);
                assert.equal(state.completedRequests.denied?.status, 'denied');
                assert.equal(state.completedRequests.legacy?.allowedTools?.[0], 'Bash');
                assert.equal(state.completedRequests.approved?.decision, 'approved_for_session');
                assert.equal(state.completedRequests.canceled?.decision, 'abort');
                assert.deepEqual(state.completedRequests.both?.allowedTools, ['Read']);
                assert.equal(state.requests.pending.toolUseId, 't1');
            }
        });
        if (entry.aliases !== undefined) {
            const expected = { allow: ['Bash'], allowed: ['Bash'], both: ['Read'], clear: ['Bash'], none: undefined, invalid: undefined, malformedWithFallback: ['Read'], emptyWins: [] };
            const completed = W.parseAgentState(entry.aliases).completedRequests;
            for (const [key, tools] of Object.entries(expected)) check(() => {
                assert.ok(completed[key], 'preserve completed request ' + key);
                assert.deepEqual(completed[key].allowedTools, tools);
                assert.deepEqual(W.resolvedAllowedTools(entry.aliases.completedRequests[key]), tools);
            });
        }
        if (entry.communications !== undefined) check(() => {
            const parsed = W.parseAgentState(entry.communications).communications;
            assert.equal(parsed.question?.form?.questions[0]?.multiSelect, true);
        });
    }
    check(() => {
        const s = W.parseAgentState({ controlledByUser: false, requests: { broken: { tool: 1, arguments: null }, good: { tool: 'Bash', arguments: null } } });
        assert.deepEqual(Object.keys(s.requests), ['good']);
        assert.equal(W.parseAgentState({}).controlledByUser, false);
        assert.equal(W.parseAgentState({ controlledByUser: 'true' }).controlledByUser, false);
        const decisions = W.parseAgentState({ completedRequests: { x: { tool: 'Read', status: 'unknown' }, y: { tool: 'Read', status: 'approved', decision: 'future', createdAt: null, toolUseId: 0 } } }).completedRequests;
        assert.deepEqual(Object.keys(decisions), ['y']);
        assert.equal(decisions.y.decision, undefined);
        assert.deepEqual(W.parseAgentState({ requests: [], communications: [] }).requests, {});
        const form = W.parseAgentState({ controlledByUser: false, communications: { x: { kind: 'question', form: { questions: [{ id: 'q', header: 'H', question: 'Pick', options: [{ label: 'A', description: 'one' }], allowCustom: false, required: true }] } } } });
        assert.equal(form.communications.x?.form?.questions[0]?.allowCustom, false);
        assert.equal(form.communications.x?.form?.questions[0]?.required, true);
    });

    for (const entry of official.activities) check(() => {
        const isMachine = entry.type === 'machine-activity';
        const standalone = W.parseActivity(entry);
        const named = W.parseActivityEvent(entry.type, entry);
        same(standalone, named);
        assert.equal(W.activityKind(standalone), entry.type);
        if (isMachine) assert.equal('thinking' in standalone, false);
        else if (entry.thinking !== undefined) assert.equal(standalone.thinking, entry.thinking);
        else assert.equal('thinking' in standalone, false);
    });
    check(() => {
        const req = W.parseOutgoingMessage(routes.message);
        assert.equal(req.sid, routes.message.sid);
        assert.equal(req.message, routes.message.message);
        assert.equal(req.localId, routes.message.localId);
        assert.equal(W.parseOutgoingMessage({ sid: 's', message: 'opaque' }).localId, undefined);
        rejects(() => W.parseOutgoingMessage({ sid: 's', message: 1 }), '$.message');
    });

    for (const entry of routes.rpc) check(() => {
        same(W.parseRpcAck(entry), entry);
        same(W.parseAcknowledgedEvent(entry), entry);
    });
    check(() => {
        rejects(() => W.parseRpcAck({ ok: 'true' }), '$.ok');
        rejects(() => W.parseRpcAck({ ok: 1 }), '$.ok');
        rejects(() => W.parseRpcAck({ ok: false, error: null }), '$.error');
        same(W.parseRpcAck({ ok: false, error: '' }), { ok: false, error: '' });
        same(W.parseRpcAck({ ok: true, error: 'diagnostic' }), { ok: true, error: 'diagnostic' });
        same(W.parseRpcAck({ ok: false, result: false }), { ok: false, result: false });
        assert.deepEqual(W.parseRpcAck({ ok: true }), { ok: true });
        rejects(() => W.parseRpcAck(null));
        rejects(() => W.parseAcknowledgedEvent([]));
        const request = { method: 's:permission', params: 'sealed' };
        for (const eventName of ['rpc-call', 'rpc-request']) check(() => {
            const parsed = W.parseRpcRouteRequest(eventName, request);
            assert.equal(parsed.event, eventName);
            assert.equal(parsed.method, request.method);
            assert.equal(parsed.params, request.params);
        });
        rejects(() => W.parseRpcRouteRequest('rpc-ack', request));
        rejects(() => W.parseRpcRouteRequest('rpc-call', { method: '' }), '$.method');
        rejects(() => W.parseRpcRouteRequest('rpc-request', { params: 'sealed' }), '$.method');
        for (const eventName of ['rpc-registered', 'rpc-unregistered']) check(() => {
            const response = { method: 's:abort' };
            assert.equal(stable(W.parseRpcRouteResponse(eventName, response)), stable({ ...response, event: eventName }));
        });
        for (const type of ['register', 'unregister']) check(() => {
            const response = { type, error: 'Invalid method name' };
            same(W.parseRpcRouteResponse('rpc-error', response), { ...response, event: 'rpc-error', errorType: type });
        });
        rejects(() => W.parseRpcRouteResponse('rpc-error', { type: 'call', error: 'bad' }));
        rejects(() => W.parseRpcRouteResponse('rpc-call', { ok: true }));
        const p = W.permissionParams('x', true, 'acceptEdits', ['Read'], 'approved', { file: 'x' });
        const expected = { id: 'x', approved: true, mode: 'acceptEdits', allowTools: ['Read'], decision: 'approved', updatedInput: { file: 'x' } };
        same(p, expected);
        same(W.parsePermissionRpcParams(parse(p)), expected);
        for (const [decision, approved] of [['approved', true], ['approved_for_session', true], ['denied', false], ['abort', false]]) {
            const params = { id: 'composite:toolUse', approved, decision };
            same(W.permissionParams(params.id, approved, undefined, undefined, decision), params);
            same(W.parsePermissionRpcParams(parse(params)), params);
        }
        rejects(() => W.parsePermissionRpcParams({ id: 'x', approved: true, decision: 'write' }));
        rejects(() => W.parsePermissionRpcParams({ id: 'x', approved: 'true' }));
        rejects(() => W.parsePermissionRpcParams({ id: 'x', approved: true, allowTools: [3] }));
        const call = W.rpcCall('s', 'permission', 'encrypted');
        assert.equal(call.method, 's:permission');
        assert.equal(W.permissionMethod('s'), 's:permission');
        assert.equal(W.abortMethod('s'), 's:abort');
        assert.equal(W.abortParams(false).reason, W.ABORT_REASON);
        assert.equal(stable(W.abortParams(true)), '{}');
    });

    for (const entry of routes.acks) check(() => {
        const parsed = W.parseUpdateStateAck(parse(entry));
        assert.equal(stable(parsed), stable(entry));
        assert.equal(stable(W.parseUpdateStateAck(parse(parsed))), stable(entry));
    });
    check(() => {
        for (const [isMetadata, input, expected] of routes.updateParams) {
            const parsed = isMetadata ? W.parseUpdateSessionParams(parse(input)) : W.parseUpdateAgentStateParams(parse(input));
            assert.equal(stable(parsed), stable(expected));
        }
        rejects(() => W.parseUpdateSessionParams({ sid: 's', expectedVersion: 0, metadata: null }));
        rejects(() => W.parseUpdateAgentStateParams({ sid: 's', expectedVersion: 0 }));
        rejects(() => W.parseUpdateAgentStateParams({ sid: 's', expectedVersion: 0, agentState: 3 }));
        rejects(() => W.parseUpdateStateAck({ result: 'error', message: null }));
        rejects(() => W.parseUpdateStateAck({ result: 'failed' }));
        rejects(() => W.parseVersionedState({ version: NaN }));
    });

    // RFC 4648 §10 vectors plus explicit standard/URL-only alphabet bytes below.
    for (const fixtureData of [['', ''], ['f', 'Zg=='], ['fo', 'Zm8='], ['foo', 'Zm9v'], ['foob', 'Zm9vYg=='], ['fooba', 'Zm9vYmE='], ['foobar', 'Zm9vYmFy']]) check(() => {
        const [plaintext, encoded] = fixtureData;
        const bytes = W.encodeUtf8(plaintext);
        assert.equal(W.encodeBase64(bytes), encoded);
        assert.equal(W.decodeUtf8(W.decodeStandardBytes(encoded)), plaintext);
        const url = W.encodeBase64(bytes, true);
        assert.equal(url.includes('='), false);
        assert.equal(W.normalizeBase64Url(encoded), url);
        assert.equal(W.normalizeBase64Url(url), url);
        assert.deepEqual(W.decodeBase64Url(url), bytes);
        assert.deepEqual(W.decodeBase64(encoded), bytes);
        assert.deepEqual(W.decodeBase64(url), bytes);
        const needsPadding = url !== encoded;
        assert.equal(W.isCanonicalBase64(encoded), true);
        assert.equal(W.isCanonicalBase64(url), !needsPadding);
        assert.equal(W.isCanonicalBase64(encoded, false), !needsPadding);
        assert.equal(W.isCanonicalBase64(url, false), true);
        assert.equal(W.isCanonicalBase64Url(encoded), !needsPadding);
        assert.equal(W.isCanonicalBase64Url(url), true);
        assert.equal(W.isCanonicalBase64Url(url, true), !needsPadding);
        assert.equal(W.isCanonicalBase64Url(W.encodeBase64(bytes, true, true), true), true);
        assert.deepEqual(W.decodeBase64Url(encoded, true), bytes);
        assert.deepEqual(W.decodeBase64Url(encoded), needsPadding ? null : bytes);
        assert.deepEqual(W.decodeStandardBytes(url), needsPadding ? null : bytes);
    });
    check(() => {
        for (const invalid of ['A', 'A=', 'Zh==', 'Zg=', 'Zg===', 'Z===', '====', 'Zg==Zg==', ' Zg==', 'Zg==\n', 'Z_==', 'Zf', 'Zm9=']) assert.equal(W.decodeBase64(invalid), null, invalid);
        for (const invalid of ['Zg+/', 'Zg+_', 'Zg-/', 'Zg==', 'A=', 'Zg+', 'Z_', '====']) assert.equal(W.decodeBase64Url(invalid), null, invalid);
        for (const invalid of ['Zh', 'Zh==', 'A=', 'Zg=', 'Zg', 'Zm9=']) assert.equal(W.decodeBase64Url(invalid, true), null, invalid);
        assert.deepEqual(W.decodeBase64('Zg+/'), new Uint8Array([0x66, 0x0f, 0xbf]));
        assert.deepEqual(W.decodeBase64Url('Zg-_'), new Uint8Array([0x66, 0x0f, 0xbf]));
        assert.equal(W.isCanonicalBase64('+/8', false), true);
        assert.equal(W.isCanonicalBase64('-_8', false), false);
        assert.equal(W.isCanonicalBase64Url('+//8'), false);
        assert.equal(W.isCanonicalBase64Url('-_8'), true);
        assert.equal(W.normalizeBase64Url('-_8='), '-_8');
        assert.equal(W.normalizeBase64Url('+_8='), null);
    });
    for (const width of [1, 2, 3, 32, 33, 64, 129]) check(() => {
        for (let value = 0; value < 256; value++) {
            const payload = Uint8Array.from({ length: width }, (_, index) => (value + index * 31) & 255);
            assert.equal(W.encodeBase64(payload), Buffer.from(payload).toString('base64'));
            assert.equal(W.encodeBase64(payload, true), Buffer.from(payload).toString('base64url'));
            assert.deepEqual(W.decodeStandardBytes(W.encodeBase64(payload)), payload);
            assert.deepEqual(W.decodeBase64Url(W.encodeBase64(payload, true)), payload);
        }
    });
    check(() => {
        const sample = '\u4f60\u597d\u{1f600}\u0000';
        const unicode = W.encodeUtf8(sample); assert.notEqual(unicode, null);
        assert.equal(W.decodeUtf8(W.decodeBase64(W.encodeBase64(unicode))), sample);
        assert.equal(W.encodeUtf8('\ud800'), null);
        assert.equal(W.encodeUtf8('\udc00'), null);
        for (const invalid of [[0x80], [0xc0, 0x80], [0xe0, 0x80, 0x80], [0xf4, 0x90, 0x80, 0x80], [0xed, 0xa0, 0x80], [0xf0, 0x9f, 0x98], [0xff]]) assert.equal(W.decodeUtf8(new Uint8Array(invalid)), null);
    });

    for (const failure of failures.slice(0, 40)) console.info('FAILED ' + failure.split('\n').slice(0, 5).join('\n     '));
    console.info(`Checked ${checks} fixture groups / assertions; ${failures.length} failing groups; ${official.messages.length} encrypted/decrypted messages; ${official.sessions.length} sessions; ${official.agentStates.length} agent-state cases; ${routes.acks.length} update responses.`);
    if (failures.length) throw failures[0];
}
