// Shared by team-server OAuth and Happy Cloud OAuth, not by pairing or relay auth.
import { url } from '@kit.ArkTS';
import { decodeBase64, decodeUtf8, encodeBase64, encodeUtf8, JsonRecord, JsonValue, own } from '@happy/wire';
import { isRecord, parse } from './JsonAdapter';

export const OAuthRedirectUri: string = 'happy://oauth/callback';
const MaxBodyLength: number = 1024 * 1024;
const MaxTokenLength: number = 16384;
const BrowserFields: string[] = ['response_type', 'client_id', 'redirect_uri', 'state', 'code_challenge',
  'code_challenge_method', 'code_verifier', 'scope', 'resource'];

export interface OAuthCrypto {
  /** Cryptographically secure random bytes, freshly generated per call. */
  random(length: number): Uint8Array;
  sha256(value: Uint8Array): Uint8Array;
}

export interface OAuthRequest {
  readonly method: string;
  readonly url: string;
  readonly headers: Map<string, string>;
  readonly body: string | null;
}

export interface OAuthResponse {
  readonly status: number;
  readonly body: string;
  readonly contentType?: string;
}

export interface OAuthTransport {
  // Return the first response, never follow Location (even on the same origin).
  // Verify TLS normally; don't add cookies, app credentials or automatic retries.
  sendWithoutRedirect(request: OAuthRequest): Promise<OAuthResponse>;
}

export class OAuthMethod {
  readonly id: string;
  readonly name: string;
  readonly authorizationUrl: string;
  readonly tokenUrl: string;
  readonly clientId: string;
  readonly refreshUrl: string | null;
  readonly scope: string | null;
  readonly resource: string | null;
  constructor(id: string, name: string, authorizationUrl: string, tokenUrl: string,
    clientId: string, refreshUrl: string | null = null, scope: string | null = null, resource: string | null = null) {
    this.id = id;
    this.name = name;
    this.authorizationUrl = authorizationUrl;
    this.tokenUrl = tokenUrl;
    this.clientId = clientId;
    this.refreshUrl = refreshUrl;
    this.scope = scope;
    this.resource = resource;
  }
}

export class OAuthEndpoint {
  readonly href: string;
  readonly origin: string;
  readonly hostname: string;
  readonly path: string;
  readonly query: string | null;
  constructor(href: string, origin: string, hostname: string, path: string, query: string | null) {
    this.href = href;
    this.origin = origin;
    this.hostname = hostname;
    this.path = path;
    this.query = query;
  }
}

// Reject ambiguous authorities before URL normalization. Use ASCII DNS names (including
// A-labels); mixed Unicode/ASCII spellings must not silently compare as the same host.
export function oauthEndpoint(value: string): OAuthEndpoint | null {
  if (value.length > 8192 || /[^\x21-\x7e]|[\\#]|%(?![0-9a-f]{2})/i.test(value)) return null;
  const raw: RegExpMatchArray | null = value.match(/^(https?):\/\/([^/?]+)([^?]*)(?:\?(.*))?$/i);
  if (raw === null || !/^(?:[a-z0-9.-]+|\[[0-9a-f:.]+\])(?::[0-9]+)?$/i.test(raw[2])) return null;
  try {
    const parsed: url.URL = url.URL.parseURL(value);
    if (parsed.hostname.length === 0 || parsed.port === '0') return null;
    if (parsed.protocol !== 'https:' && !(parsed.protocol === 'http:' &&
      /^(?:localhost|127(?:\.[0-9]{1,3}){3}|\[::1\])(?::[0-9]+)?$/i.test(raw[2]))) return null;
    return new OAuthEndpoint(parsed.href, parsed.origin, parsed.hostname, raw[3], raw[4] ?? null);
  } catch (_error) { return null; }
}

export function oauthOrigin(value: string): string {
  const endpoint: OAuthEndpoint | null = oauthEndpoint(value);
  if (endpoint === null || !endpoint.origin.startsWith('https://') ||
    (endpoint.path !== '' && endpoint.path !== '/') || endpoint.query !== null) throw new Error('oauth_invalid_origin');
  return endpoint.origin;
}

export function oauthText(root: JsonRecord, key: string): string | null {
  const value: JsonValue | undefined = own(root, key);
  return typeof value === 'string' ? value : null;
}

export function oauthObject(body: string): JsonRecord | null {
  if (body.length > MaxBodyLength) return null;
  try {
    const value: JsonValue = parse(body);
    return isRecord(value) ? value as JsonRecord : null;
  } catch (_error) { return null; }
}

function validResource(resource: string): boolean {
  if (resource.length > 2048 || !/^[a-z][a-z0-9+.-]*:[^\x00-\x20\x7f\\#]+$/i.test(resource) ||
    /%(?![0-9a-f]{2})/i.test(resource) || encodeUtf8(resource) === null) return false;
  if (!/^https?:/i.test(resource)) return true;
  // The resource is an identifier, not a request destination; even an HTTP URI can be an identifier.
  if (!/^https?:\/\/[^/?]+/i.test(resource)) return false;
  try { return url.URL.parseURL(resource).hostname.length > 0; }
  catch (_error) { return false; }
}

export function validateOAuthMethod(method: OAuthMethod): boolean {
  return method.id.length > 0 && method.name.length > 0 && method.name.length <= 64 &&
    method.clientId.length > 0 && method.clientId.length <= 256 && encodeUtf8(method.clientId) !== null &&
    oauthEndpoint(method.authorizationUrl) !== null && oauthEndpoint(method.tokenUrl) !== null &&
    (method.refreshUrl === null || oauthEndpoint(method.refreshUrl) !== null) &&
    (method.scope === null || (method.scope.length > 0 && method.scope.length <= 1024 && encodeUtf8(method.scope) !== null)) &&
    (method.resource === null || validResource(method.resource));
}

class OAuthField {
  readonly name: string;
  readonly value: string;
  constructor(name: string, value: string) { this.name = name; this.value = value; }
}

function queryFields(query: string): OAuthField[] | null {
  const fields: OAuthField[] = [];
  try {
    for (const pair of query.split('&')) {
      if (pair.length === 0) continue;
      const equals: number = pair.indexOf('=');
      const key: string = equals < 0 ? pair : pair.substring(0, equals);
      const value: string = equals < 0 ? '' : pair.substring(equals + 1);
      fields.push(new OAuthField(decodeURIComponent(key.replace(/\+/g, ' ')), decodeURIComponent(value.replace(/\+/g, ' '))));
    }
    return fields;
  } catch (_error) { return null; }
}

function escapeField(value: string): string {
  return encodeURIComponent(value).replace(/[!'()*]/g, (c: string): string => '%' + c.charCodeAt(0).toString(16).toUpperCase());
}

function encodeForm(fields: OAuthField[]): string {
  return fields.map((item: OAuthField): string => `${escapeField(item.name)}=${escapeField(item.value)}`).join('&');
}

function randomToken(crypto: OAuthCrypto, count: number): string {
  const bytes: Uint8Array = crypto.random(count);
  try {
    if (bytes.length !== count) throw new Error('oauth_crypto');
    return encodeBase64(bytes, true);
  } finally { bytes.fill(0); }
}

/** One in-memory PKCE attempt, shared by the two flows. Never persist or log it. */
export class OAuthCodeAttempt {
  readonly authorizationUrl: string;
  private readonly tokenUrl: string;
  private readonly clientId: string;
  private readonly resource: string | null;
  private state: string;
  private verifier: string;
  private cancelled: boolean = false;

  constructor(method: OAuthMethod, crypto: OAuthCrypto) {
    if (!validateOAuthMethod(method)) throw new Error('oauth_invalid_method');
    const page: OAuthEndpoint = oauthEndpoint(method.authorizationUrl)!;
    const token: OAuthEndpoint = oauthEndpoint(method.tokenUrl)!;
    if (token.origin !== page.origin ||
      (method.refreshUrl !== null && oauthEndpoint(method.refreshUrl)?.origin !== page.origin)) throw new Error('oauth_cross_origin');
    const query: OAuthField[] | null = queryFields(page.query ?? '');
    if (query === null) throw new Error('oauth_invalid_method');
    this.tokenUrl = token.href;
    this.clientId = method.clientId;
    this.resource = method.resource;
    this.state = randomToken(crypto, 16);
    this.verifier = randomToken(crypto, 32);
    const verifierBytes: Uint8Array = encodeUtf8(this.verifier)!;
    let challenge: string;
    try {
      const digest: Uint8Array = crypto.sha256(verifierBytes);
      if (digest.length !== 32) throw new Error('oauth_crypto');
      challenge = encodeBase64(digest, true);
    } finally { verifierBytes.fill(0); }
    const fields: OAuthField[] = query.filter((item: OAuthField): boolean => !BrowserFields.includes(item.name));
    fields.push(new OAuthField('response_type', 'code'), new OAuthField('client_id', this.clientId),
      new OAuthField('redirect_uri', OAuthRedirectUri), new OAuthField('state', this.state),
      new OAuthField('code_challenge', challenge), new OAuthField('code_challenge_method', 'S256'));
    if (method.scope !== null) fields.push(new OAuthField('scope', method.scope));
    if (this.resource !== null) fields.push(new OAuthField('resource', this.resource));
    this.authorizationUrl = page.href.split('?')[0] + '?' + encodeForm(fields);
  }

  cancel(): void { this.cancelled = true; this.forget(); }

  assertNotCancelled(): void { if (this.cancelled) throw new Error('oauth_cancelled'); }

  private forget(): void { this.state = ''; this.verifier = ''; }

  async exchange(transport: OAuthTransport, callback: string): Promise<JsonRecord> {
    if (this.state.length === 0 || !callback.startsWith(OAuthRedirectUri + '?') || /[\x00-\x20\x7f#]/.test(callback) ||
      callback.length > MaxTokenLength) throw new Error('oauth_callback_mismatch');
    const fields: OAuthField[] | null = queryFields(callback.substring(OAuthRedirectUri.length + 1));
    if (fields === null) throw new Error('oauth_callback_mismatch');
    const states: OAuthField[] = fields.filter((item: OAuthField): boolean => item.name === 'state');
    if (states.length !== 1 || states[0].value !== this.state) throw new Error('oauth_callback_mismatch');
    const verifier: string = this.verifier;
    this.forget(); // Consume a correlated callback before dispatch, including OAuth refusal.
    const errors: OAuthField[] = fields.filter((item: OAuthField): boolean => item.name === 'error');
    const codes: OAuthField[] = fields.filter((item: OAuthField): boolean => item.name === 'code');
    if (errors.length !== 0 || codes.length !== 1 || !/^[\x20-\x7e]+$/.test(codes[0].value)) throw new Error('oauth_denied');
    const form: OAuthField[] = [new OAuthField('grant_type', 'authorization_code'), new OAuthField('code', codes[0].value),
      new OAuthField('redirect_uri', OAuthRedirectUri), new OAuthField('client_id', this.clientId),
      new OAuthField('code_verifier', verifier)];
    if (this.resource !== null) form.push(new OAuthField('resource', this.resource));
    const result: JsonRecord = await oauthPost(transport, this.tokenUrl, encodeForm(form), 'application/x-www-form-urlencoded');
    this.assertNotCancelled();
    return result;
  }
}

export async function oauthSend(transport: OAuthTransport, request: OAuthRequest): Promise<OAuthResponse> {
  try {
    const reply: OAuthResponse = await transport.sendWithoutRedirect(request);
    if (!Number.isInteger(reply.status) || reply.status < 100 || reply.status > 599) throw new Error('oauth_unreachable');
    return reply;
  }
  catch (_error) { throw new Error('oauth_unreachable'); }
}

export async function oauthPost(transport: OAuthTransport, target: string, body: string, contentType: string): Promise<JsonRecord> {
  const headers: Map<string, string> = new Map<string, string>();
  headers.set('Accept', 'application/json');
  headers.set('Content-Type', contentType);
  const response: OAuthResponse = await oauthSend(transport, { method: 'POST', url: target, headers: headers, body: body });
  if (response.status >= 300 && response.status < 400) throw new Error('oauth_redirect');
  if (response.status === 408 || response.status === 429 || response.status >= 500) throw new Error('oauth_unreachable');
  const record: JsonRecord | null = oauthObject(response.body);
  if (response.status >= 400 && response.status < 500) {
    const failure: string | null = record === null ? null : oauthText(record, 'error');
    if (failure === 'server_error' || failure === 'temporarily_unavailable') throw new Error('oauth_unreachable');
    throw new Error('oauth_denied');
  }
  if (response.status < 200 || response.status >= 300 || record === null) throw new Error('oauth_invalid_token');
  return record;
}

// Deliberately only an audience check. The receiving API validates the JWT signature and claims.
function jwtAudiences(token: string): string[] {
  const parts: string[] = token.split('.');
  if (parts.length !== 3 || !/^[A-Za-z0-9_-]+$/.test(parts[0]) ||
    !/^[A-Za-z0-9_-]+$/.test(parts[1]) || !/^[A-Za-z0-9_-]+$/.test(parts[2])) return [];
  const bytes: Uint8Array | null = decodeBase64(parts[1], true);
  const text: string | null = bytes === null ? null : decodeUtf8(bytes);
  const root: JsonRecord | null = text === null ? null : oauthObject(text);
  if (root === null) return [];
  const aud: JsonValue | undefined = own(root, 'aud');
  if (typeof aud === 'string') return [aud];
  if (!Array.isArray(aud)) return [];
  const result: string[] = [];
  for (const entry of aud) { if (typeof entry === 'string') result.push(entry); }
  return result;
}

function tokenText(root: JsonRecord, key: string): string {
  const token: string | null = oauthText(root, key);
  if (token === null || token.length === 0 || token.length > MaxTokenLength || /[^\x21-\x7e]/.test(token)) {
    throw new Error('oauth_invalid_token');
  }
  return token;
}

export function oauthIdentityToken(root: JsonRecord, clientId: string): string {
  const token: string = tokenText(root, 'id_token');
  if (!jwtAudiences(token).includes(clientId)) throw new Error('oauth_wrong_audience');
  return token;
}

/** Only this frozen binding is eligible for durable custody, never the session or token response. */
export interface OAuthRefreshCredential {
  readonly audience: string;
  readonly refreshUrl: string;
  readonly refreshToken: string;
  readonly clientId: string;
  readonly resource: string | null;
}

function validRefreshToken(token: string): boolean {
  return token.length > 0 && token.length <= MaxTokenLength && !/[^\x20-\x7e]/.test(token);
}

export function validOAuthRefreshCredential(credential: OAuthRefreshCredential): boolean {
  const audience: OAuthEndpoint | null = oauthEndpoint(credential.audience);
  const refresh: OAuthEndpoint | null = oauthEndpoint(credential.refreshUrl);
  return audience !== null && audience.origin.startsWith('https://') &&
    credential.audience === audience.origin + '/' &&
    refresh !== null && refresh.origin.startsWith('https://') && refresh.href === credential.refreshUrl &&
    validRefreshToken(credential.refreshToken) &&
    credential.clientId.length > 0 && credential.clientId.length <= 256 && encodeUtf8(credential.clientId) !== null &&
    (credential.resource === null || validResource(credential.resource));
}

/** A store-owned lease coordinates refresh, retirement and mutation of the accompanying record. */
export interface OAuthSessionCustody {
  readonly cloudAccount: boolean;
  assertUsable(): void;
  refresh(old: OAuthSession, exchange: () => Promise<OAuthSession>): Promise<OAuthSession>;
  end(): Promise<void>;
}

/** In-memory only. Send accessToken only to audience, in Authorization, over verified TLS without redirects. */
export class OAuthSession {
  readonly accessToken: string;
  readonly expiresAtMs: number | null;
  readonly audience: string;
  private readonly refreshToken: string | null;
  private readonly refreshUrl: string | null;
  private readonly clientId: string;
  private readonly resource: string | null;
  private readonly transport: OAuthTransport;
  private readonly now: () => number;
  private custody: OAuthSessionCustody | null = null;

  private constructor(accessToken: string, expiresAtMs: number | null, audience: string,
    refreshToken: string | null, refreshUrl: string | null, clientId: string, resource: string | null,
    transport: OAuthTransport, now: () => number) {
    this.accessToken = accessToken;
    this.expiresAtMs = expiresAtMs;
    this.audience = audience;
    this.refreshToken = refreshToken;
    this.refreshUrl = refreshUrl;
    this.clientId = clientId;
    this.resource = resource;
    this.transport = transport;
    this.now = now;
  }

  get canRefresh(): boolean { return this.refreshUrl !== null && this.refreshToken !== null; }

  credential(): OAuthRefreshCredential | null {
    if (this.refreshUrl === null || this.refreshToken === null) return null;
    return { audience: this.audience, refreshUrl: this.refreshUrl, refreshToken: this.refreshToken,
      clientId: this.clientId, resource: this.resource };
  }

  attachCustody(custody: OAuthSessionCustody): void {
    if (this.custody !== null && this.custody !== custody) throw new Error('oauth_storage_conflict');
    this.custody = custody;
  }

  assertUsable(): void { this.custody?.assertUsable(); }

  async endCloudAccount(): Promise<void> {
    if (this.custody?.cloudAccount) {
      await this.custody.end();
      throw new Error('cloud_session_ended');
    }
  }

  static accept(root: JsonRecord, origin: string, refreshUrl: string | null, clientId: string, resource: string | null,
    transport: OAuthTransport, now: () => number, typed: boolean, previous: string | null = null): OAuthSession {
    const token: string = tokenText(root, 'access_token');
    const type: JsonValue | undefined = own(root, 'token_type');
    if ((typed || (type !== undefined && type !== null)) && (typeof type !== 'string' || type.toLowerCase() !== 'bearer')) {
      throw new Error('oauth_invalid_token');
    }
    const expires: JsonValue | undefined = own(root, 'expires_in');
    let expiry: number | null = null;
    if (expires !== undefined && expires !== null) {
      const seconds: number = typeof expires === 'number' ? expires :
        typeof expires === 'string' && /^\d+$/.test(expires) ? Number(expires) : NaN;
      expiry = now() + seconds * 1000;
      if (!Number.isFinite(seconds) || seconds < 0 || !Number.isFinite(expiry) || expiry > Number.MAX_SAFE_INTEGER) {
        throw new Error('oauth_invalid_token');
      }
    }
    const refresh: JsonValue | undefined = own(root, 'refresh_token');
    let next: string | null = previous;
    if (refresh !== undefined && refresh !== null) {
      if (typeof refresh !== 'string' || !validRefreshToken(refresh)) {
        throw new Error('oauth_invalid_token');
      }
      next = refresh;
    }
    const matches: boolean = jwtAudiences(token).some((value: string): boolean => {
      const endpoint: OAuthEndpoint | null = oauthEndpoint(value);
      return endpoint !== null && endpoint.origin === origin && endpoint.query === null &&
        (endpoint.path === '' || endpoint.path === '/');
    });
    if (!matches) throw new Error('oauth_wrong_audience');
    return new OAuthSession(token, expiry, origin + '/', next, refreshUrl, clientId, resource, transport, now);
  }

  /** Returns a replacement; on network/rate-limit failure the old grant is untouched. */
  async refresh(): Promise<OAuthSession> {
    const credential: OAuthRefreshCredential | null = this.credential();
    if (credential === null) throw new Error('oauth_refresh_unavailable');
    const exchange = (): Promise<OAuthSession> => OAuthSession.resume(credential, this.transport, this.now);
    return this.custody === null ? exchange() : this.custody.refresh(this, exchange);
  }

  static async resume(credential: OAuthRefreshCredential, transport: OAuthTransport, now: () => number): Promise<OAuthSession> {
    if (!validOAuthRefreshCredential(credential)) throw new Error('oauth_invalid_token');
    const form: OAuthField[] = [new OAuthField('grant_type', 'refresh_token'), new OAuthField('refresh_token', credential.refreshToken),
      new OAuthField('client_id', credential.clientId)];
    if (credential.resource !== null) form.push(new OAuthField('resource', credential.resource));
    const root: JsonRecord = await oauthPost(transport, credential.refreshUrl, encodeForm(form), 'application/x-www-form-urlencoded');
    return OAuthSession.accept(root, credential.audience.slice(0, -1), credential.refreshUrl, credential.clientId,
      credential.resource, transport, now, true, credential.refreshToken);
  }
}
