// Protocol port of happy-android/{auth/AuthApi.kt,auth/AccountLinking.kt}, MIT. Native JSON/wire validation is injected.
import { HttpTransport, HttpResponse, NativeCryptoPrimitives, ServerProbe, bool, decodeBase64, encodeBase64, readBase64Url, str } from './host';
import { strictUtf8 } from './PortableCrypto';
import { PortableCrypto, AppJson } from './PortableCrypto';
import { parse, loadRecord } from './JsonAdapter';

interface AuthSealed { publicKey: string; response: string }
interface AuthPublicKey { publicKey: string }

export interface TokenRequest { readonly publicKey: string; readonly challenge: string; readonly signature: string }
export interface LinkStatus { readonly status: string; readonly supportsV2: boolean }
export class ParsedLink {
  readonly kind: string;
  readonly publicKey: Uint8Array;
  constructor(kind: string, publicKey: Uint8Array) { this.kind = kind; this.publicKey = publicKey; }
}
export class ParsedToken {
  readonly token: string;
  readonly accountId: string;
  constructor(token: string, accountId: string) { this.token = token; this.accountId = accountId; }
}
export class AuthClient {
  private readonly http: HttpTransport;
  private readonly version: string;
  constructor(http: HttpTransport, version: string) { this.http = http; this.version = version; }

  private async request(method: string, url: string, token?: string, body?: Object): Promise<HttpResponse> {
    const headers: Map<string, string> = new Map();
    headers.set('X-Happy-Client', 'harmony/' + this.version);
    headers.set('Accept', 'application/json');
    if (body !== undefined) headers.set('Content-Type', 'application/json');
    if (token !== undefined && token.length > 0) headers.set('Authorization', 'Bearer ' + token);
    return this.http.request(method, url, headers, body === undefined ? undefined : JSON.stringify(body), 12000);
  }
  private async json(response: HttpResponse): Promise<Object | null> {
    if (response.status < 200 || response.status >= 300 || response.body.length > 1048576) return null;
    try { return await AppJson.parse(response.body); } catch (_e) { return null; }
  }
  async probe(serverUrl: string): Promise<ServerProbe> {
    try {
      const response = await this.http.request('GET', serverUrl + '/', new Map<string, string>(), undefined, 12000);
      if (response.status < 200 || response.status >= 300) return { status: 'incompatible' };
      return { status: response.body.includes('Welcome to Happy Server!') ? 'reachable' : 'incompatible' };
    } catch (_e) { return { status: 'unreachable' }; }
  }
  async login(serverUrl: string, secret: Uint8Array, crypto: NativeCryptoPrimitives): Promise<ParsedToken> {
    const key = crypto.signSeedKeypair(secret); const challenge = crypto.random(32);
    let signature: Uint8Array;
    try {
      if (key.publicKey.length !== 32 || key.secretKey.length !== 64 || challenge.length !== 32) throw new Error('crypto_primitives');
      signature = crypto.signDetached(challenge, key.secretKey);
    } finally { key.secretKey.fill(0); }
    if (signature.length !== 64) throw new Error('crypto_primitives');
    const request: TokenRequest = { publicKey: encodeBase64(key.publicKey), challenge: encodeBase64(challenge), signature: encodeBase64(signature) };
    const answer = await this.json(await this.request('POST', serverUrl + '/v1/auth', undefined, request));
    const token = str(answer, 'token');
    if (token.length === 0) throw new Error('authentication_failed');
    return new ParsedToken(token, tokenSubject(token));
  }
  async status(serverUrl: string, publicKeyBase64: string, token?: string): Promise<LinkStatus | null> {
    const url = serverUrl + '/v1/auth/request/status?publicKey=' + encodeURIComponent(publicKeyBase64);
    const answer = await this.json(await this.request('GET', url, token));
    const status = str(answer, 'status'); if (status !== 'pending' && status !== 'not_found' && status !== 'authorized') return null;
    return { status: status, supportsV2: bool(answer, 'supportsV2') };
  }
  async approveTerminal(serverUrl: string, token: string, secret: Uint8Array, publicKeyBase64: string, contentPk: Uint8Array, supportsV2: boolean, crypto: NativeCryptoPrimitives): Promise<boolean> {
    const recipient: Uint8Array | null = decodeBase64(publicKeyBase64);
    if (recipient === null || !isValidPairKey(recipient)) return false;
    const plain: Uint8Array = new Uint8Array(supportsV2 ? 33 : 32);
    if (supportsV2) plain.set(contentPk, 1); else plain.set(secret);
    let response: string;
    try { response = encodeBase64(PortableCrypto.encryptBox(plain, recipient, crypto)); }
    finally { plain.fill(0); }
    const body: AuthSealed = { publicKey: publicKeyBase64, response: response };
    const answer: Object | null = await this.json(await this.request('POST', serverUrl + '/v1/auth/response', token, body));
    return bool(answer, 'success');
  }
  async requestAccountLink(serverUrl: string, publicKeyBase64: string): Promise<Object | null> {
    const body: AuthPublicKey = { publicKey: publicKeyBase64 };
    return this.json(await this.request('POST', serverUrl + '/v1/auth/account/request', undefined, body));
  }
  /** Device approval is distinct from terminal approval: only accept a canonical account-link key. */
  static parseAccountLink(link: string): Uint8Array {
    const compact: string = link.trim();
    const prefix: string = 'happy:///account?';
    if (!compact.startsWith(prefix)) throw new Error('invalid_link');
    const raw: string = compact.substring(prefix.length);
    if (!/^[A-Za-z0-9_-]{43}=?$/.test(raw)) throw new Error('invalid_link');
    const publicKey: Uint8Array | null = readBase64Url(raw.substring(0, 43));
    if (publicKey === null || !isValidPairKey(publicKey)) throw new Error('invalid_link');
    return publicKey;
  }
  async approveAccountLink(serverUrl: string, token: string, secret: Uint8Array, recipientPublicKeyBase64: string, crypto: NativeCryptoPrimitives): Promise<boolean> {
    const key: Uint8Array | null = decodeBase64(recipientPublicKeyBase64);
    if (key === null || !isValidPairKey(key)) return false;
    const sealed: string = encodeBase64(PortableCrypto.encryptBox(secret, key, crypto));
    const body: AuthSealed = { publicKey: recipientPublicKeyBase64, response: sealed };
    return bool(await this.json(await this.request('POST', serverUrl + '/v1/auth/account/response', token, body)), 'success');
  }
}
export function isValidPairKey(key: Uint8Array | null): boolean { return key !== null && key.length === 32 && key.some((byte: number) => byte !== 0); }
export function tokenSubject(token: string): string {
  const parts: string[] = token.split('.'); if (parts.length !== 3) return '';
  try {
    const bytes: Uint8Array | null = readBase64Url(parts[1]); if (bytes === null) return '';
    const decoded: string | null = strictUtf8(bytes); if (decoded === null) return '';
    const raw: Object = loadRecord(parse(decoded));
    return str(raw, 'sub');
  } catch (_e) { return ''; }
}
export function parseLink(link: string, supportedBase64: boolean): ParsedLink {
  const compact = link.trim().replace(/\s+/g, '');
  const terminal = compact.startsWith('happy://terminal?'); const account = compact.startsWith('happy:///account?');
  if (!terminal && !account) throw new Error('invalid_link');
  const raw = compact.substring(terminal ? 'happy://terminal?'.length : 'happy:///account?'.length).replace(/=+$/, '');
  if (raw.length === 0 || raw.length % 4 === 1 || (!terminal && /[+/]/.test(raw))) throw new Error('invalid_link');
  const key: Uint8Array | null = supportedBase64 && terminal && /[+/]/.test(raw)
    ? decodeBase64(raw + '='.repeat((4 - raw.length % 4) % 4))
    : readBase64Url(raw);
  if (!isValidPairKey(key)) throw new Error('invalid_link');
  return new ParsedLink(terminal ? 'terminal' : 'account', key as Uint8Array);
}
