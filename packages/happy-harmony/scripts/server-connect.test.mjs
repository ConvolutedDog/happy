import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const load = loadHostModules(new Map([['@kit.ArkTS', { JSON, url: { URL: { parseURL: input => new URL(input) } } }]]));
const { ServerConnect } = load('service/ServerConnect');
const { OAuthCallbackInbox } = load('platform/OAuthCallbackInbox');
const { HappyCloudAccountsOrigin: accounts, HappyCloudApiOrigin: cloud, HappyCloudServerBase: base } =
  load('service/HappyCloudOAuth');
const crypto = { random: randomBytes, sha256: value => createHash('sha256').update(value).digest() };
const jwt = aud => ['eyJhbGciOiJSUzI1NiJ9', Buffer.from(JSON.stringify({ aud })).toString('base64url'), 'fixture'].join('.');
const json = (body, status = 200) => ({ status, body: JSON.stringify(body), contentType: 'application/json' });
const receipt = url => `happy://oauth/callback?code=fixture&state=${new URL(url).searchParams.get('state')}`;
const team = 'https://team.example.test';
const idp = 'https://identity.example.test';
const instance = 'c01234567890123456789012';
const code = `happy://${instance}/server?url=${encodeURIComponent(team + '/')}`;
const teamMethods = { authenticated: false, methods: [{ type: 'oauth', id: 'sso', name: 'Team SSO',
  authorizationUrl: idp + '/authorize', tokenUrl: idp + '/token', clientId: 'happy', resource: team + '/' }] };

function fixture() {
  const outbound = [], views = [], entered = [], responses = [];
  const connect = new ServerConnect({
    async sendWithoutRedirect(req) {
      outbound.push(req);
      assert.ok(responses.length, `Unexpected request to ${req.url}`);
      return await responses.shift();
    },
  }, crypto, view => views.push(view), (name, grant) => entered.push({ name, grant }));
  return { outbound, views, entered, responses, connect, view: () => views.at(-1) };
}

test('Cloud callback opens a waitlisted server using only its canonical, server-specific token', async () => {
  const f = fixture();
  const selected = `https://fixture-name.${base}`;
  const accountToken = jwt(cloud + '/');
  const serverToken = jwt([selected + '/', `https://${base}/`]);
  const start = f.connect.beginCloud();
  await f.connect.callback('happy://oauth/callback?code=fixture&state=unused');
  assert.equal(f.view().phase, 'browser');
  assert.equal(f.view().error, 'oauth_callback_mismatch');
  assert.equal(f.outbound.length, 0);
  f.responses.push(json({ id_token: jwt('happy') }), json({ access_token: accountToken, token_type: 'Bearer' }),
    json({ servers: [{ id: 'fixture', name: 'fixture-name', displayName: 'Fixture', url: 'https://other.example.test/' }],
      server_waitlist: true }));
  await f.connect.callback(receipt(start));
  assert.equal(f.view().phase, 'servers');
  assert.equal(f.view().servers[0].origin, selected);
  assert.equal(f.view().waitlist, true);

  f.responses.push(json({ available: true }));
  assert.equal(await f.connect.checkName('fixture-name'), 'available');
  f.responses.push(json({ access_token: serverToken, token_type: 'Bearer' }), json({ access: 'waitlisted' }));
  // Use only the ID from the selected row to look up the canonical record.
  await f.connect.selectServer({ ...f.view().servers[0], origin: 'https://other.example.test/' });
  assert.equal(f.view().phase, 'waiting');
  assert.equal(f.entered.length, 0);
  f.responses.push(json({}, 503));
  await f.connect.recheckWaitlist();
  assert.equal(f.view().phase, 'waiting');
  assert.equal(f.view().error, 'oauth_unreachable');

  f.responses.push(json({ access: 'active' }), json({ authenticated: true, userId: 'member' }), json({ instanceId: instance }));
  await f.connect.recheckWaitlist();
  assert.equal(f.view().phase, 'servers');
  assert.equal(f.entered[0].name, 'Fixture');
  assert.equal(f.responses.length, 0);
  assert.deepEqual(f.outbound.map(req => [req.url, req.headers.get('Authorization')]), [
    [accounts + '/token', undefined], [cloud + '/v1/session', undefined],
    [cloud + '/v1/servers', 'Bearer ' + accountToken],
    [cloud + '/v1/servers/availability?name=fixture-name', 'Bearer ' + accountToken],
    [cloud + '/v1/servers/fixture/token', 'Bearer ' + accountToken],
    ...Array(3).fill([selected + '/v0/server/access', 'Bearer ' + serverToken]),
    [selected + '/v0/authentication', 'Bearer ' + serverToken],
    [selected + '/v0/health', 'Bearer ' + serverToken],
  ]);
});

test('team profile onboarding defers a gated health check, then verifies installation before opening', async () => {
  const f = fixture();
  f.responses.push(json(teamMethods));
  await f.connect.scanTeam(code);
  assert.equal(f.view().phase, 'methods');
  const start = f.connect.beginTeam({ ...f.view().methods[0], tokenUrl: 'https://other.example.test/token' });
  f.responses.push(json({ access_token: jwt(team), token_type: 'bearer' }),
    json({ authenticated: true, userId: null }), json({ code: 'profile_required' }, 403),
    json({ profile: { name: 'Suggested', email: 'member@example.test' } }));
  await f.connect.callback(receipt(start));
  assert.equal(f.view().phase, 'profile');
  assert.equal(f.view().suggestedName, 'Suggested');
  assert.ok(!JSON.stringify(f.view()).includes('member@example.test'));
  f.responses.push(json({}), json({ instanceId: instance }));
  await f.connect.saveProfile(' New member ');
  assert.equal(f.entered.length, 1);
  assert.deepEqual(f.outbound.map(req => req.url), [team + '/v0/authentication', idp + '/token',
    team + '/v0/authentication', team + '/v0/health', team + '/v0/profile', team + '/v0/profile', team + '/v0/health']);
  assert.deepEqual(JSON.parse(f.outbound.at(-2).body), { name: 'New member', email: 'member@example.test' });
});

test('rejects a team installation mismatch before any profile writes', async () => {
  const f = fixture();
  await f.connect.scanTeam('happy://oauth/callback?xyz');
  assert.equal(f.view().error, 'team_server_code_invalid');
  assert.equal(f.outbound.length, 0);
  f.responses.push(json(teamMethods));
  await f.connect.scanTeam(code);
  const start = f.connect.beginTeam(f.view().methods[0]);
  f.responses.push(json({ access_token: jwt(team), token_type: 'bearer' }),
    json({ authenticated: true, userId: null }), json({ instanceId: 'different' }));
  await f.connect.callback(receipt(start));
  assert.equal(f.view().error, 'team_server_wrong_installation');
  assert.equal(f.entered.length, 0);
  await f.connect.saveProfile('Member');
  assert.equal(f.outbound.length, 4);
});

test('cancelled callbacks never update a later screen or exchange Cloud identity', async () => {
  const f = fixture();
  let release;
  f.responses.push(new Promise(resolve => { release = resolve; }));
  const started = f.connect.beginCloud();
  const request = f.connect.callback(receipt(started));
  f.connect.reset();
  const next = f.connect.beginCloud();
  release(json({ id_token: jwt('happy') }));
  await request;
  assert.equal(f.view().phase, 'browser');
  assert.equal(f.view().error, '');
  await f.connect.callback(receipt(started));
  assert.equal(f.outbound.length, 1);
  f.connect.cancelBrowser();
  await f.connect.callback(receipt(next));
  assert.equal(f.view().phase, 'start');
  assert.equal(f.outbound.length, 1);
});

test('native callback inbox consumes only the OAuth namespace and does not replay a cold or removed callback', () => {
  const inbox = new OAuthCallbackInbox();
  const seen = [];
  assert.equal(inbox.offer('happy://oauth/callback?state=cold'), true);
  const stop = inbox.listen(uri => seen.push(uri));
  assert.equal(inbox.offer('happy://oauth/callback?state=warm', 'ohos.want.action.viewData'), true);
  assert.equal(inbox.offer('happy://oauth/callback?state=fragment#value'), true);
  assert.equal(inbox.offer('happy://oauth/callback?state=action', 'external.unknown'), true);
  assert.equal(inbox.offer('happy://direct?payload'), false);
  stop();
  inbox.offer('happy://oauth/callback?state=removed');
  assert.deepEqual(seen, ['happy://oauth/callback?state=warm']);
});
