import { rcp } from '@kit.RemoteCommunicationKit';
import { decodeUtf8 } from '@happy/wire';
import { OAuthEndpoint, OAuthRequest, OAuthResponse, OAuthTransport, oauthEndpoint } from '../service/OAuthWire';

const ReplyLimit: number = 1024 * 1024;
const RequestLimit: number = 128 * 1024;

/** OAuth discovery and authenticated API requests; redirects never receive credentials. */
export class NativeOAuthTransport implements OAuthTransport {
  async sendWithoutRedirect(input: OAuthRequest): Promise<OAuthResponse> {
    const target: OAuthEndpoint | null = oauthEndpoint(input.url);
    if (target === null || (input.method !== 'GET' && input.method !== 'POST' && input.method !== 'PATCH') ||
      (input.method === 'GET') !== (input.body === null) || (input.body?.length ?? 0) > RequestLimit) {
      throw new Error('oauth_unreachable');
    }
    return oauthHttpsRequest(target, input.method, input.headers, input.body);
  }
}

/** Cloud/team API callers must validate their audience before supplying a bearer header. */
export async function oauthHttpsRequest(target: OAuthEndpoint, method: string, input: Map<string, string>,
  body: string | null): Promise<OAuthResponse> {
  const headers: rcp.RequestHeaders = {};
  input.forEach((value: string, key: string): void => { headers[key] = value; });
  const request: rcp.Request = new rcp.Request(target.href, method, headers, body ?? undefined);
  const session: rcp.Session = rcp.createSession({
    requestConfiguration: {
      transfer: { autoRedirect: false, timeout: { connectMs: 12000, transferMs: 30000 } },
      security: { remoteValidation: 'system' }
    }
  });
  const chunks: Uint8Array[] = [];
  let length: number = 0;
  let oversized: boolean = false;
  request.destination = (part: ArrayBuffer): void => {
    if (oversized || part.byteLength === 0) return;
    if (length + part.byteLength > ReplyLimit) {
      oversized = true;
      try { session.cancel(request); } catch (_error) {}
      return;
    }
    length += part.byteLength;
    chunks.push(new Uint8Array(part).slice());
  };
  let combined: Uint8Array | null = null;
  try {
    const response: rcp.Response = await session.fetch(request);
    if (oversized) throw new Error('oauth_unreachable');
    combined = new Uint8Array(length);
    let offset: number = 0;
    for (const chunk of chunks) { combined.set(chunk, offset); offset += chunk.length; }
    const header: string | string[] | undefined = response.headers['content-type'];
    let contentType: string | undefined;
    if (typeof header === 'string') contentType = header;
    else if (header !== undefined) {
      const values: string[] = header as string[];
      if (values.length > 0) contentType = values[0];
    }
    const text: string | null = decodeUtf8(combined);
    return { status: response.statusCode, body: text ?? '', contentType };
  } catch (_error) { throw new Error('oauth_unreachable'); }
  finally {
    combined?.fill(0);
    for (const chunk of chunks) chunk.fill(0);
    try { session.close(); } catch (_error) {}
  }
}
