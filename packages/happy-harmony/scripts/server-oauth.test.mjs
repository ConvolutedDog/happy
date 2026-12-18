import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const load = loadHostModules(new Map([['@kit.ArkTS', { JSON, url: { URL: { parseURL: input => new URL(input) } } }]]));
const { OAuthMethod, OAuthRedirectUri } = load('service/OAuthWire');
const { ServerOAuth } = load('service/ServerOAuth');
const { HappyCloudOAuth, HappyCloudAccountsOrigin, HappyCloudApiOrigin, HappyCloudServerBase } = load('service/HappyCloudOAuth');
const now = () => 1_000_000;
const server = 'https://happy.acme.example';
const idp = 'https://sso.acme.example';
const method = new OAuthMethod('jwt', 'Acme SSO', `${idp}/oauth/authorize?tenant=acme`, `${idp}/oauth/token`,
  'happy', `${idp}/oauth/refresh`, 'happy offline_access', server);
const crypto = { random: randomBytes, sha256: value => createHash('sha256').update(value).digest() };
const json = (body, status = 200) => ({ status, contentType: 'application/json; charset=utf-8', body: JSON.stringify(body) });
const jwt = aud => ['eyJhbGciOiJSUzI1NiJ9', Buffer.from(JSON.stringify({ aud })).toString('base64url'), 'fixture'].join('.');
const state = attempt => new URL(attempt.authorizationUrl).searchParams.get('state');
const callback = (attempt, code = 'a+b /?&') => `${OAuthRedirectUri}?code=${encodeURIComponent(code)}&state=${state(attempt)}`;
const headers = req => Object.fromEntries(req.headers);
const form = req => Object.fromEntries(new URLSearchParams(req.body));

function fixture() {
  const calls = [];
  const next = [];
  const transport = {
    async sendWithoutRedirect(req) {
      calls.push(req);
      if (next.length === 0) throw new Error('unexpected network request');
      const answer = next.shift();
      if (answer instanceof Error) throw answer;
      return answer;
    },
  };
  return { calls, next, transport, team: new ServerOAuth(transport, crypto, now), cloud: new HappyCloudOAuth(transport, crypto, now) };
}

test('discovers the official Acme example without credentials, in advertised order', async () => {
  const f = fixture();
  const official = {
    type: 'oauth', id: 'jwt', name: 'Acme SSO', authorizationUrl: `${idp}/oauth/authorize`,
    tokenUrl: `${idp}/oauth/token`, refreshUrl: `${idp}/oauth/token`, clientId: 'happy', scope: 'happy', resource: server,
  };
  f.next.push(json({ authenticated: false, userId: null, methods: [
    { type: 'saml', id: 'x', name: 'Unknown' }, null,
    { ...official, authorizationUrl: 'http://sso.acme.example/authorize' },
    { ...official, tokenUrl: 'https://@sso.acme.example/token' },
    { ...official, refreshUrl: `${idp}/token#frag` },
    { ...official, resource: `${server}/#frag` },
    { ...official, resource: 'https://' },
    { ...official, clientId: 7 },
    official, { ...official, id: 'no-refresh', refreshUrl: null },
  ] }));
  const results = await f.team.discover(`${server}/`);
  assert.deepEqual(results.map(item => item.id), ['jwt', 'no-refresh']);
  assert.equal(results[0].resource, server);
  assert.equal(results[1].refreshUrl, null);
  assert.equal(f.team.begin(server, results[0]).authorizationHost, 'sso.acme.example');
  assert.equal(f.calls.length, 1);
  assert.deepEqual([f.calls[0].method, f.calls[0].url, headers(f.calls[0]), f.calls[0].body],
    ['GET', `${server}/v0/authentication`, { Accept: 'application/json' }, null]);
  for (const address of ['http://127.0.0.1', `${server}/team/`, `${server}/%2e`, `${server}?`, `${server}#`,
    'https://someone@happy.acme.example', 'https://happy.acme.example:0']) {
    await assert.rejects(f.team.discover(address), /oauth_invalid_origin/);
  }
  assert.equal(f.calls.length, 1);
});

test('discovery never follows redirects and distinguishes edge interception from no OAuth', async () => {
  const f = fixture();
  for (const [response, expected] of [
    [{ status: 302, body: '', location: `${idp}/login` }, 'oauth_discovery_blocked'],
    [{ status: 307, body: '', location: `${server}/other` }, 'oauth_discovery_blocked'],
    [{ status: 200, body: '<html>SSO</html>' }, 'oauth_discovery_blocked'],
    [json({ error: 'Auth required', code: 'unauthorized' }, 401), 'oauth_discovery_blocked'],
    [{ status: 403, body: 'Forbidden' }, 'oauth_discovery_blocked'],
    [json({ error: 'Not found', code: 'not_found' }, 404), 'oauth_no_sign_in'],
    [json({ authenticated: false, methods: [{ type: 'other' }] }), 'oauth_no_sign_in'],
    [{ status: 304, body: '' }, 'oauth_unreachable'],
  ]) {
    const count = f.calls.length;
    f.next.push(response);
    await assert.rejects(f.team.discover(server), { message: expected });
    assert.equal(f.calls.length, count + 1);
  }
});

test('authorization parameters reproduce RFC 7636 Appendix B without leaking the verifier', () => {
  const f = fixture();
  const verifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
  const team = new ServerOAuth(f.transport, {
    ...crypto, random: n => n === 32 ? Buffer.from(verifier, 'base64url') : Buffer.alloc(n, 5),
  });
  const queryMethod = new OAuthMethod('jwt', 'Acme', `${idp}/authorize?tenant=a%2Bb&%73tate=wrong&code_challenge=wrong&code_verifier=ignore`,
    'https://SSO.acme.example:443/token', 'happy', null, 'happy offline_access', server);
  const attempt = team.begin(server, queryMethod);
  assert.equal(OAuthRedirectUri, 'happy://oauth/callback');
  assert.deepEqual(Object.fromEntries(new URL(attempt.authorizationUrl).searchParams), {
    tenant: 'a+b', response_type: 'code', client_id: 'happy', redirect_uri: 'happy://oauth/callback',
    state: Buffer.alloc(16, 5).toString('base64url'), code_challenge_method: 'S256',
    code_challenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    scope: 'happy offline_access', resource: server,
  });
  assert.ok(!attempt.authorizationUrl.includes(verifier));
  assert.notEqual(state(f.team.begin(server, method)), state(f.team.begin(server, method)));
  assert.equal(f.calls.length, 0);
});

test('a correct callback dispatches once to the frozen token URL; invalid callbacks dispatch nothing', async () => {
  const f = fixture();
  const offered = { ...method };
  const attempt = f.team.begin(server, offered);
  const other = f.team.begin(server, method);
  offered.tokenUrl = 'https://elsewhere.example/token';
  offered.refreshUrl = 'https://elsewhere.example/refresh';
  offered.clientId = 'changed';
  offered.resource = 'https://elsewhere.example/';
  for (const url of [callback(other), `happy://oauth/callback/?code=x&state=${state(attempt)}`,
    `happy://other/callback?code=x&state=${state(attempt)}`, `evil://oauth/callback?code=x&state=${state(attempt)}`,
    `${OAuthRedirectUri}?code=x&state=%ff`, `${callback(attempt)}&st%61te=${state(attempt)}`,
    `${callback(attempt)}#ignored`]) {
    await assert.rejects(attempt.complete(url), /oauth_callback_mismatch/);
  }
  assert.equal(f.calls.length, 0);
  const access = jwt([17, 'https://other.example/', `${server}/`]);
  f.next.push(json({ access_token: access, token_type: 'bEaReR', expires_in: 300, refresh_token: 'refresh+ /&' }));
  const receipt = callback(attempt);
  const exchange = attempt.complete(receipt);
  await assert.rejects(attempt.complete(receipt), /oauth_callback_mismatch/);
  const session = await exchange;
  assert.equal(session.accessToken, access);
  assert.equal(session.expiresAtMs, 1_300_000);
  assert.equal(session.audience, `${server}/`);
  assert.equal(f.calls.length, 1);
  const req = f.calls[0];
  assert.equal(req.method, 'POST');
  assert.equal(req.url, `${idp}/oauth/token`);
  assert.deepEqual(headers(req), { Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' });
  const actual = form(req);
  const { code_verifier: verifier, ...remaining } = actual;
  assert.deepEqual(remaining, { grant_type: 'authorization_code', code: 'a+b /?&', redirect_uri: OAuthRedirectUri,
    client_id: 'happy', resource: server });
  assert.match(verifier, /^[A-Za-z0-9_-]{43}$/);
  assert.equal(crypto.sha256(verifier).toString('base64url'), new URL(attempt.authorizationUrl).searchParams.get('code_challenge'));
  f.next.push(json({ access_token: jwt(server), token_type: 'bearer' }));
  await session.refresh();
  assert.equal(f.calls[1].url, `${idp}/oauth/refresh`);
  assert.equal(form(f.calls[1]).client_id, 'happy');
  assert.equal(form(f.calls[1]).resource, server);
});

test('OAuth denial, ambiguous codes and cancellation consume or invalidate the pending attempt', async () => {
  const f = fixture();
  for (const response of ['error=access_denied', 'code=x&error=access_denied', 'code=x&code=y', 'code=']) {
    const pending = f.team.begin(server, method);
    await assert.rejects(pending.complete(`${OAuthRedirectUri}?${response}&state=${state(pending)}`), /oauth_denied/);
    await assert.rejects(pending.complete(callback(pending)), /oauth_callback_mismatch/);
  }
  const pending = f.team.begin(server, method);
  pending.cancel();
  await assert.rejects(pending.complete(callback(pending)), /oauth_callback_mismatch/);
  assert.equal(f.calls.length, 0);
});

test('cancelling while the Cloud identity exchange is in flight drops the result before session creation', async () => {
  const f = fixture();
  const pending = f.cloud.beginGitHub();
  f.next.push(json({ id_token: jwt('happy') }));
  const completing = pending.complete(callback(pending));
  assert.equal(f.calls.length, 1);
  pending.cancel();
  await assert.rejects(completing, /oauth_cancelled/);
  assert.deepEqual(f.calls.map(req => req.url), [`${HappyCloudAccountsOrigin}/token`]);
});

test('code, verifier and refresh token never go to an off-origin endpoint or redirect target', async () => {
  const f = fixture();
  for (const bad of [{ tokenUrl: 'https://sso.acme.example.evil.example/token' },
    { refreshUrl: 'https://happy.acme.example/collector' }, { tokenUrl: `${idp}:8443/token` }]) {
    assert.throws(() => f.team.begin(server, { ...method, ...bad }), /oauth_cross_origin/);
  }
  assert.throws(() => f.team.begin(server, { ...method, tokenUrl: 'http://sso.acme.example/token' }), /oauth_invalid_method/);
  assert.doesNotThrow(() => f.team.begin(server, { ...method, authorizationUrl: 'http://127.0.0.1:8123/authorize',
    tokenUrl: 'http://127.0.0.1:8123/token', refreshUrl: null }));
  assert.equal(f.calls.length, 0);
  for (const status of [301, 302, 307, 308]) {
    const attempt = f.team.begin(server, method);
    f.next.push({ status, location: `${idp}/trap`, body: '' });
    await assert.rejects(attempt.complete(callback(attempt)), /oauth_redirect/);
  }
  const pending = f.team.begin(server, method);
  f.next.push(json({ access_token: jwt(server), token_type: 'bearer', refresh_token: 'keep' }));
  const session = await pending.complete(callback(pending));
  f.next.push({ status: 307, location: `${server}/trap`, body: '' });
  await assert.rejects(session.refresh(), /oauth_redirect/);
  assert.deepEqual(f.calls.map(req => req.url), Array(5).fill(`${idp}/oauth/token`).concat(`${idp}/oauth/refresh`));
  for (const req of f.calls) assert.equal(req.headers.has('Authorization') || req.headers.has('Cookie'), false);
});

test('bearer and JWT audience validation apply on both initial exchange and refresh', async () => {
  const f = fixture();
  for (const [access, type, reason] of [[jwt(server), 'MAC', 'oauth_invalid_token'], [jwt(server), undefined, 'oauth_invalid_token'],
    ['opaque', 'bearer', 'oauth_wrong_audience'], [jwt(`${server}:444`), 'bearer', 'oauth_wrong_audience'],
    [jwt(`${server}.evil.example/`), 'bearer', 'oauth_wrong_audience'], [jwt(`${server}/tenant/`), 'bearer', 'oauth_wrong_audience'],
    [jwt(`${server}/%2e`), 'bearer', 'oauth_wrong_audience'], [jwt('http://happy.acme.example/'), 'bearer', 'oauth_wrong_audience']]) {
    const pending = f.team.begin(server, method);
    f.next.push(json({ access_token: access, token_type: type, refresh_token: 'drop-this' }));
    await assert.rejects(pending.complete(callback(pending)), { message: reason });
  }
  const attempt = f.team.begin(server, method);
  f.next.push(json({ access_token: jwt(server), token_type: 'Bearer', refresh_token: 'original' }));
  const session = await attempt.complete(callback(attempt));
  f.next.push(json({ access_token: jwt(`${idp}/`), token_type: 'Bearer', refresh_token: 'rejected' }));
  await assert.rejects(session.refresh(), /oauth_wrong_audience/);
  assert.equal(form(f.calls.at(-1)).refresh_token, 'original');
});

test('refresh rotation, omission and transient failures preserve the recorded grant binding', async () => {
  const f = fixture();
  const pending = f.team.begin(server, method);
  const access = jwt('https://HAPPY.acme.example:443/');
  f.next.push(json({ access_token: access, token_type: 'bearer', refresh_token: 'first+ token' }));
  let session = await pending.complete(callback(pending));
  for (const response of [new Error('TLS failure'), { status: 429, body: '<html>edge</html>' }, { status: 503, body: '' },
    json({ error: 'temporarily_unavailable' }, 400)]) {
    f.next.push(response);
    await assert.rejects(session.refresh(), /oauth_unreachable/);
  }
  f.next.push(json({ access_token: access, token_type: 'bearer', refresh_token: 'second' }));
  session = await session.refresh();
  f.next.push(json({ access_token: access, token_type: 'bearer' }));
  session = await session.refresh();
  f.next.push(json({ error: 'invalid_grant' }, 400));
  await assert.rejects(session.refresh(), /oauth_denied/);
  assert.deepEqual(f.calls.slice(1).map(req => form(req).refresh_token), [...Array(5).fill('first+ token'), 'second', 'second']);
  for (const req of f.calls.slice(1)) {
    assert.equal(req.url, `${idp}/oauth/refresh`);
    assert.deepEqual(Object.keys(form(req)), ['grant_type', 'refresh_token', 'client_id', 'resource']);
    assert.equal(req.headers.has('Authorization'), false);
  }
  const noRefresh = f.team.begin(server, { ...method, refreshUrl: null, resource: null, scope: null });
  f.next.push(json({ access_token: access, token_type: 'bearer' }));
  const short = await noRefresh.complete(callback(noRefresh));
  assert.equal(short.canRefresh, false);
  assert.ok(!('resource' in form(f.calls.at(-1))));
  await assert.rejects(short.refresh(), /oauth_refresh_unavailable/);
});

test('official Cloud GitHub and account-session endpoints keep identity and API credentials separate', async () => {
  const f = fixture();
  assert.equal(HappyCloudAccountsOrigin, 'https://auth.happy.engineering');
  assert.equal(HappyCloudServerBase, 'happy-clusters.com');
  assert.equal(HappyCloudApiOrigin, 'https://api.happy-clusters.com');
  const pending = f.cloud.beginGitHub();
  const page = new URL(pending.authorizationUrl);
  assert.equal(page.origin + page.pathname, 'https://auth.happy.engineering/authorize');
  assert.equal(page.searchParams.get('provider'), 'github');
  assert.equal(page.searchParams.get('scope'), 'openid');
  assert.equal(page.searchParams.get('resource'), null);
  assert.equal(page.searchParams.get('client_id'), 'happy');
  const identity = jwt(['happy', 'other-client']);
  const apiToken = jwt(`${HappyCloudApiOrigin}/`);
  f.next.push(json({ id_token: identity, expires_in: 300 }), json({ access_token: apiToken, refresh_token: 'api-refresh' }));
  const session = await pending.complete(callback(pending));
  f.next.push(json({ access_token: apiToken, token_type: 'Bearer' }));
  await session.refresh();
  assert.equal(session.audience, `${HappyCloudApiOrigin}/`);
  assert.deepEqual(f.calls.map(req => req.url), [
    'https://auth.happy.engineering/token', 'https://api.happy-clusters.com/v1/session', 'https://api.happy-clusters.com/token',
  ]);
  assert.ok(!('resource' in form(f.calls[0])));
  assert.deepEqual(JSON.parse(f.calls[1].body), { id_token: identity });
  assert.deepEqual(form(f.calls[2]), { grant_type: 'refresh_token', refresh_token: 'api-refresh', client_id: 'happy',
    resource: 'https://api.happy-clusters.com/' });
  for (const req of f.calls) assert.equal(req.headers.has('Authorization') || req.headers.has('Cookie'), false);

  const wrongIdentity = f.cloud.beginGitHub();
  f.next.push(json({ id_token: jwt('another-client') }));
  await assert.rejects(wrongIdentity.complete(callback(wrongIdentity)), /oauth_wrong_audience/);
  assert.equal(f.calls.length, 4);
  const wrongSession = f.cloud.beginGitHub();
  f.next.push(json({ id_token: identity }), json({ access_token: jwt('https://acme.happy-clusters.com/'), refresh_token: 'drop' }));
  await assert.rejects(wrongSession.complete(callback(wrongSession)), /oauth_wrong_audience/);
  assert.equal(f.calls.length, 6);
});
