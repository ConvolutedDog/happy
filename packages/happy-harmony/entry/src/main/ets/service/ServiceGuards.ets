// Bounded identity / URL / timer guards for the ArkTS native services. Pure, no module-level state or side effects.
import { url } from '@kit.ArkTS';

export class ParsedEndpoint {
  readonly httpUrl: string;
  readonly socketUrl: string;
  constructor(httpUrl: string, socketUrl: string) { this.httpUrl = httpUrl; this.socketUrl = socketUrl; }
}
export function parseEndpoint(raw: string): ParsedEndpoint | null {
  const value: string = raw.trim().replace(/\/+$/, ''); if (value.length === 0 || value.length > 2048) return null;
  if (!/^https?:\/\//i.test(value) || /[?#\\\s]/.test(value)) return null;
  let parsed: url.URL; try { parsed = url.URL.parseURL(value); } catch (_e) { return null; }
  const loopback: boolean = parsed.hostname === 'localhost' || parsed.hostname === '127.0.0.1' || parsed.hostname === '[::1]';
  if ((parsed.protocol !== 'https:' && !(parsed.protocol === 'http:' && loopback)) || parsed.username.length > 0 || parsed.password.length > 0 ||
    parsed.search.length > 0 || parsed.hash.length > 0 || parsed.pathname !== '/') return null;
  const scheme: string = parsed.protocol === 'http:' ? 'ws:' : 'wss:';
  return new ParsedEndpoint(parsed.origin, scheme + parsed.origin.slice(parsed.protocol.length) + '/v1/updates/?EIO=4&transport=websocket');
}
export function updateIdentity(token: string, endpoint: string, secret: Uint8Array): string {
  let hex: string = ''; for (let i: number = 0; i < secret.length; i++) hex += secret[i].toString(16).padStart(2, '0');
  return `${endpoint}\n${token}\n${hex}`;
}
export function deepLinkTarget(raw: string): string {
  const compact: string = raw.trim().replace(/\s+/g, '');
  if (compact.startsWith('happy://terminal?')) return 'terminal';
  if (compact.startsWith('happy:///account?')) return 'account';
  return '';
}
export function transientSynchronization(gen: number, current: () => number, offline: () => boolean): boolean {
  return gen > 0 && gen === current() && !offline();
}
export function protocolCloseCode(value: number): string {
  return value === 4001 ? 'login_required' : value === 1000 ? 'disconnected' : 'transport_error';
}
