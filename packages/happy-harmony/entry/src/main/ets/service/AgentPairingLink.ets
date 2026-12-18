// Happy Agent's direct connection QR, separate from a relay account or a CLI pairing key.
import { url } from '@kit.ArkTS';
import { decodeBase64, encodeBase64, JsonRecord, JsonValue, own } from '@happy/wire';
import { isRecord, parse } from './JsonAdapter';
import { property, str } from './host';
import { AppJson } from './PortableCrypto';

const DirectPrefix: string = 'happy://direct?';
const SharePrefix: string = 'https://link.happy.page/#1/direct?';
const Control: RegExp = /[\u0000-\u001f\u007f-\u009f]/;

export class AgentPairingLink {
  readonly version: number;
  readonly address: string;
  readonly port: number;
  readonly token: Uint8Array;
  readonly name: string;
  readonly expiresAt: number;
  readonly publicOrigin: string;

  constructor(version: number, address: string, port: number, token: Uint8Array,
    name: string, expiresAt: number, publicOrigin: string) {
    this.version = version;
    this.address = address;
    this.port = port;
    this.token = token;
    this.name = name;
    this.expiresAt = expiresAt;
    this.publicOrigin = publicOrigin;
  }

  clear(): void { this.token.fill(0); }
}

export function canonicalAgentBase64(value: string): Uint8Array | null {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) return null;
  const bytes: Uint8Array | null = decodeBase64(value, true);
  return bytes !== null && encodeBase64(bytes, true) === value ? bytes : null;
}

export function canonicalAgentOrigin(value: string): string {
  if (value.length > 8192 || !/^https:\/\/[\x21-\x7e]+$/.test(value)) throw new Error('agent_pair_code_invalid');
  let parsed: url.URL;
  try { parsed = url.URL.parseURL(value); }
  catch (_error) { throw new Error('agent_pair_code_invalid'); }
  if (parsed.protocol !== 'https:' || parsed.origin !== value || parsed.username.length > 0 ||
    parsed.password.length > 0 || parsed.pathname !== '/' || parsed.search.length > 0 || parsed.hash.length > 0) {
    throw new Error('agent_pair_code_invalid');
  }
  return parsed.origin;
}

export function parseAgentPairingLink(input: string, now: number): AgentPairingLink {
  const text: string = input.trim();
  const prefix: string = text.startsWith(SharePrefix) ? SharePrefix : DirectPrefix;
  if (!text.startsWith(prefix) || text.length - prefix.length + DirectPrefix.length > 16384) {
    throw new Error('agent_pair_code_invalid');
  }
  const bytes: Uint8Array | null = canonicalAgentBase64(text.substring(prefix.length));
  if (bytes === null) throw new Error('agent_pair_code_invalid');
  let decoded: JsonValue;
  try {
    const raw: string | null = AppJson.utf8(bytes);
    if (raw === null) throw new Error('agent_pair_code_invalid');
    decoded = parse(raw);
  } catch (_error) { throw new Error('agent_pair_code_invalid'); }
  finally { bytes.fill(0); }
  if (!isRecord(decoded as Object | null)) throw new Error('agent_pair_code_invalid');
  const payload: JsonRecord = decoded as JsonRecord;
  const version: Object | null = property(payload, 'v');
  if (typeof version !== 'number') throw new Error('agent_pair_code_invalid');
  if (version !== 1 && version !== 2) throw new Error('agent_pair_update_required');

  const publicOrigin: string = version === 2 ? canonicalAgentOrigin(str(payload, 'u')) : '';
  const address: string = version === 2 ? publicOrigin : str(payload, 'a');
  const port: Object | null = version === 2 ? Number(url.URL.parseURL(publicOrigin).port || '443') : property(payload, 'p');
  const name: string = str(payload, 'n');
  const expires: Object | null = property(payload, 'e');
  if ((version === 2 && (own(payload, 'a') !== undefined || own(payload, 'p') !== undefined)) ||
    (version === 1 && own(payload, 'u') !== undefined) || address.length === 0 || address.length > 8192 ||
    Control.test(address) || typeof port !== 'number' || !Number.isInteger(port) || port < 1 || port > 65535 ||
    name.length === 0 || Array.from(name).length > 128 || Control.test(name) ||
    typeof expires !== 'number' || !Number.isFinite(expires) || expires <= 0) throw new Error('agent_pair_code_invalid');
  const token: Uint8Array | null = canonicalAgentBase64(str(payload, 't'));
  if (token === null || token.length !== 32) { token?.fill(0); throw new Error('agent_pair_code_invalid'); }
  const expiresAt: number = Math.floor(expires);
  if (expiresAt <= now) { token.fill(0); throw new Error('agent_pair_code_expired'); }
  return new AgentPairingLink(version, address, port, token, name, expiresAt, publicOrigin);
}
