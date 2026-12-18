import { rcp } from '@kit.RemoteCommunicationKit';
import { decodeUtf8 } from '@happy/wire';
import { canonicalAgentOrigin } from '../service/AgentPairingLink';
import { AgentPairingReply, AgentPairingTransport } from '../service/AgentPairingSession';

const Route: string = '/v0/mobile-connector/handshake';
const Protocol: string = '35';
const MaxReply: number = 65536;

/** Pairing credentials never leave the QR's HTTPS origin. Uses the system TLS trust store. */
export class NativeAgentHttps implements AgentPairingTransport {
  private readonly origin: string;

  constructor(origin: string) { this.origin = canonicalAgentOrigin(origin); }

  async request(method: string, route: string, bearer: string, body: string | undefined, deadlineMs: number): Promise<AgentPairingReply> {
    const valid: boolean = method === 'POST' && (route === Route || route === Route + '/reveal' ||
      route === Route + '/confirm' || route === Route + '/reject') || method === 'GET' && route === Route + '?wait=25';
    if (!valid || !/^[A-Za-z0-9_-]{43}$/.test(bearer) || !Number.isInteger(deadlineMs) || deadlineMs < 1 ||
      deadlineMs > 28000 || (body?.length ?? 0) > 65536) throw new Error('agent_pair_request_invalid');
    const headers: rcp.RequestHeaders = {
      'Authorization': 'Bearer ' + bearer, 'Accept': 'application/json', 'Happy-Protocol': Protocol
    };
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const request: rcp.Request = new rcp.Request(this.origin + route, method, headers, body);
    const session: rcp.Session = rcp.createSession({
      requestConfiguration: {
        transfer: { autoRedirect: false, timeout: { connectMs: Math.min(deadlineMs, 8000), transferMs: deadlineMs } },
        security: { remoteValidation: 'system' }
      }
    });
    try {
      const response: rcp.Response = await session.fetch(request);
      if (response.body === undefined) return { status: response.statusCode, body: '' };
      if (response.body.byteLength > MaxReply) throw new Error('agent_pair_response_invalid');
      const text: string | null = decodeUtf8(new Uint8Array(response.body));
      if (text === null) throw new Error('agent_pair_response_invalid');
      return { status: response.statusCode, body: text };
    } finally { session.close(); }
  }
}
