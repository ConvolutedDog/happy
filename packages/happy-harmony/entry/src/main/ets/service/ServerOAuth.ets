// Team-server sign-in, per Android ServerAuth.kt and iOS docs/SERVER-SIGN-IN.md.
import { JsonRecord, JsonValue, own } from '@happy/wire';
import { isRecord } from './JsonAdapter';
import { OAuthCodeAttempt, OAuthCrypto, OAuthEndpoint, OAuthMethod, OAuthResponse, OAuthSession, OAuthTransport,
  oauthEndpoint, oauthObject, oauthOrigin, oauthSend, oauthText, validateOAuthMethod } from './OAuthWire';

/** Unauthenticated discovery offers only; a method isn't trusted until begin binds its endpoints. */
export class ServerOAuth {
  private readonly transport: OAuthTransport;
  private readonly crypto: OAuthCrypto;
  private readonly now: () => number;

  constructor(transport: OAuthTransport, crypto: OAuthCrypto, now: () => number = Date.now) {
    this.transport = transport;
    this.crypto = crypto;
    this.now = now;
  }

  async discover(server: string): Promise<OAuthMethod[]> {
    const origin: string = oauthOrigin(server);
    const headers: Map<string, string> = new Map<string, string>();
    headers.set('Accept', 'application/json');
    const reply: OAuthResponse = await oauthSend(this.transport, { method: 'GET', url: origin + '/v0/authentication',
      headers: headers, body: null });
    const root: JsonRecord | null = oauthObject(reply.body);
    const happyError: boolean = reply.contentType?.split(';')[0].trim().toLowerCase() === 'application/json' &&
      root !== null && oauthText(root, 'error') !== null && oauthText(root, 'code') !== null;
    if ((reply.status >= 300 && reply.status < 400 && reply.status !== 304) || reply.status === 401 ||
      ((reply.status === 403 || reply.status === 404) && !happyError)) throw new Error('oauth_discovery_blocked');
    if (reply.status === 404) throw new Error('oauth_no_sign_in');
    if (reply.status !== 200) throw new Error('oauth_unreachable');
    if (root === null || typeof own(root, 'authenticated') !== 'boolean') throw new Error('oauth_discovery_blocked');
    const methods: JsonValue | undefined = own(root, 'methods');
    if (!Array.isArray(methods)) throw new Error('oauth_discovery_blocked');
    const supported: OAuthMethod[] = [];
    for (const value of methods) {
      if (!isRecord(value)) continue;
      const method: OAuthMethod | null = readMethod(value as JsonRecord);
      if (method !== null) supported.push(method);
    }
    if (supported.length === 0) throw new Error('oauth_no_sign_in');
    return supported;
  }

  /** Begin only after the person selected the discovered method for their intended server. */
  begin(server: string, method: OAuthMethod): ServerOAuthAttempt {
    return new ServerOAuthAttempt(server, method, this.transport, this.crypto, this.now);
  }
}

function readMethod(value: JsonRecord): OAuthMethod | null {
  if (oauthText(value, 'type') !== 'oauth') return null;
  const optional: string[] = ['refreshUrl', 'scope', 'resource'];
  for (const key of optional) {
    const item: JsonValue | undefined = own(value, key);
    if (item !== undefined && item !== null && typeof item !== 'string') return null;
  }
  const method: OAuthMethod = new OAuthMethod(oauthText(value, 'id') ?? '', oauthText(value, 'name') ?? '',
    oauthText(value, 'authorizationUrl') ?? '', oauthText(value, 'tokenUrl') ?? '', oauthText(value, 'clientId') ?? '',
    oauthText(value, 'refreshUrl'), oauthText(value, 'scope'), oauthText(value, 'resource'));
  return validateOAuthMethod(method) ? method : null;
}

export class ServerOAuthAttempt {
  private readonly code: OAuthCodeAttempt;
  private readonly origin: string;
  private readonly transport: OAuthTransport;
  private readonly now: () => number;
  private readonly refresh: string | null;
  private readonly clientId: string;
  private readonly resource: string | null;
  readonly authorizationHost: string;

  constructor(origin: string, method: OAuthMethod, transport: OAuthTransport, crypto: OAuthCrypto, now: () => number) {
    this.origin = oauthOrigin(origin);
    this.transport = transport;
    this.now = now;
    this.code = new OAuthCodeAttempt(method, crypto);
    const endpoint: OAuthEndpoint = oauthEndpoint(method.authorizationUrl)!;
    this.authorizationHost = endpoint.hostname;
    this.refresh = method.refreshUrl === null ? null : oauthEndpoint(method.refreshUrl)!.href;
    this.clientId = method.clientId;
    this.resource = method.resource;
  }

  get authorizationUrl(): string { return this.code.authorizationUrl; }
  cancel(): void { this.code.cancel(); }

  async complete(callback: string): Promise<OAuthSession> {
    const result: JsonRecord = await this.code.exchange(this.transport, callback);
    this.code.assertNotCancelled();
    return OAuthSession.accept(result, this.origin, this.refresh, this.clientId, this.resource, this.transport, this.now, true);
  }
}
