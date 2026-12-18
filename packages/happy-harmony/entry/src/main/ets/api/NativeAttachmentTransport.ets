import { rcp } from '@kit.RemoteCommunicationKit';
import { RelayAttachmentHttp, RelayAttachmentHttpReply, RelayAttachmentLimit } from '../service/RelayAttachments';

/** Separate binary transport; caps response streams and never follows a redirect with account auth. */
export class NativeAttachmentTransport implements RelayAttachmentHttp {
  async request(method: string, address: string, headers: Map<string, string>, body: string | ArrayBuffer | undefined,
    maxReplyBytes: number, timeoutMs: number): Promise<RelayAttachmentHttpReply> {
    if ((method !== 'POST' && method !== 'PUT' && method !== 'GET') || !Number.isSafeInteger(maxReplyBytes) ||
      maxReplyBytes < 0 || maxReplyBytes > RelayAttachmentLimit || !Number.isSafeInteger(timeoutMs) ||
      timeoutMs <= 0 || timeoutMs > 60000) throw new Error('attachment_request_invalid');

    const requestHeaders: rcp.RequestHeaders = {};
    headers.forEach((value: string, key: string): void => { requestHeaders[key] = value; });
    const request: rcp.Request = new rcp.Request(address, method, requestHeaders, body);
    const session: rcp.Session = rcp.createSession({
      requestConfiguration: {
        transfer: { autoRedirect: false, timeout: { connectMs: Math.min(timeoutMs, 10000), transferMs: timeoutMs } },
        security: { remoteValidation: 'system' }
      }
    });
    const chunks: Uint8Array[] = [];
    let size: number = 0;
    let oversized: boolean = false;
    request.destination = (data: ArrayBuffer): void => {
      if (oversized || data.byteLength === 0) return;
      if (size + data.byteLength > maxReplyBytes) {
        oversized = true;
        try { session.cancel(request); } catch (_e) {}
        return;
      }
      size += data.byteLength;
      chunks.push(new Uint8Array(data).slice());
    };
    try {
      const response: rcp.Response = await session.fetch(request);
      if (oversized || !Number.isInteger(response.statusCode)) throw new Error('attachment_request_failed');
      const bytes: Uint8Array = new Uint8Array(size);
      let offset: number = 0;
      for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
      return { status: response.statusCode, body: bytes };
    } catch (_e) { throw new Error('attachment_request_failed'); }
    finally {
      chunks.forEach((chunk: Uint8Array): void => { chunk.fill(0); });
      try { session.close(); } catch (_e) {}
    }
  }
}
