import { rcp } from '@kit.RemoteCommunicationKit';
import { nacl } from '@happy/nacl';
import { decodeUtf8 } from '@happy/wire';
import { AgentApiError, AgentApiReply, AgentApiTransport } from '../service/AgentApi';
import { canonicalAgentBase64, canonicalAgentOrigin } from '../service/AgentPairingLink';

const Protocol: string = '35';
const AgentQuery: RegExp = /^\/v0\/agents\/((?:[A-Za-z0-9._*-]|%[0-9A-F]{2})+)\/(bootstrap|messages\?limit=100&omitToolData=true|send)$/;
const Alphabet: string = 'abcdefghijklmnopqrstuvwxyz0123456789';

/** Android's client-chosen id shape; generate once for a message and reuse on retry. */
export function newAgentMessageId(): string {
  let id: string = '';
  while (id.length < 24) {
    const bytes: Uint8Array = nacl.random(24);
    try {
      for (let i: number = 0; i < bytes.length && id.length < 24; i++) {
        const range: number = id.length === 0 ? 26 : 36;
        if (bytes[i] < 256 - 256 % range) id += Alphabet.charAt(bytes[i] % range);
      }
    } finally { bytes.fill(0); }
  }
  return id;
}

/** Separate from pairing: credentials are a paired device's, locked to the saved HTTPS origin. */
export class NativeAgentApiHttps implements AgentApiTransport {
  private readonly origin: string;
  private readonly bearer: string;

  constructor(origin: string, bearer: string) {
    try { this.origin = canonicalAgentOrigin(origin); }
    catch (_error) { throw new AgentApiError('invalid_request'); }
    const decoded: Uint8Array | null = canonicalAgentBase64(bearer);
    const valid: boolean = decoded?.length === 32;
    decoded?.fill(0);
    if (!valid) throw new AgentApiError('invalid_request');
    this.bearer = bearer;
  }

  async request(method: string, route: string, body?: string): Promise<AgentApiReply> {
    if (!this.permitted(method, route, body)) throw new AgentApiError('invalid_request');
    const headers: rcp.RequestHeaders = {
      'Authorization': 'Bearer ' + this.bearer, 'Accept': 'application/json', 'Happy-Protocol': Protocol
    };
    if (route !== '/v0/config') headers['X-Happy-Image-Refs'] = '1';
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const request: rcp.Request = new rcp.Request(this.origin + route, method, headers, body);
    const session: rcp.Session = rcp.createSession({
      requestConfiguration: {
        transfer: { autoRedirect: false, timeout: { connectMs: 20000, transferMs: 35000 } },
        security: { remoteValidation: 'system' }
      }
    });
    try {
      const response: rcp.Response = await session.fetch(request);
      const status: number = response.statusCode;
      if (response.body === undefined) return { status, body: '' };
      const text: string | null = decodeUtf8(new Uint8Array(response.body));
      if (text === null && status >= 200 && status < 300) throw new AgentApiError('invalid_response', status);
      return { status, body: text ?? '' };
    } finally { session.close(); }
  }

  private permitted(method: string, route: string, body: string | undefined): boolean {
    if (route === '/v0/config' || route === '/v0/bootstrap/desktop') return method === 'GET' && body === undefined;
    const match: RegExpExecArray | null = AgentQuery.exec(route);
    if (match === null || match[0] !== route) return false;
    try {
      const id: string = decodeURIComponent(match[1]);
      if (id === '.' || id === '..') return false;
    } catch (_error) { return false; }
    if (match[2] === 'send') return method === 'POST' && body !== undefined;
    return method === 'GET' && body === undefined;
  }
}
