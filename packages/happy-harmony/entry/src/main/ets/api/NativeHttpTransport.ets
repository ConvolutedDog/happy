// Native HTTP/1.1 buffered adapter, for API 12+ (project target: 15). No retries, auth or logs.
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { HttpReply, HttpTransport } from '../service/Boundaries';

interface BufferedReply {
  readonly reply: HttpReply | null;
  readonly failure: boolean;
}

class StreamedResponse {
  private readonly task: http.HttpRequest;
  private readonly limit: number = 8388608;
  private readonly decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: true });
  private fragments: Uint8Array[] = [];
  private size: number = 0;
  private status: number | null = null;
  private ended: boolean = false;
  private finished: boolean = false;
  private timer: number = -1;
  private ready: (result: BufferedReply) => void = (_result: BufferedReply) => {};
  readonly done: Promise<BufferedReply>;
  private readonly dataListener: (chunk: ArrayBuffer) => void = (chunk: ArrayBuffer): void => {
    if (this.ended || this.finished) return;
    if (chunk === null || chunk === undefined || chunk.byteLength === 0) return;
    if (this.size + chunk.byteLength > this.limit) { this.finish(false); return; }
    this.fragments.push(new Uint8Array(chunk).slice());
    this.size += chunk.byteLength;
  };
  private readonly endListener: () => void = (): void => {
    if (this.finished || this.ended) return;
    this.ended = true;
    this.complete();
  };

  constructor() {
    this.done = new Promise<BufferedReply>((resolve: (value: BufferedReply) => void): void => {
      this.ready = resolve;
    });
    this.task = http.createHttp();
  }

  start(url: string, options: http.HttpRequestOptions, timeoutMs: number): void {
    try {
      this.task.on('dataReceive', this.dataListener);
      this.task.on('dataEnd', this.endListener);
      // Native readTimeout does not cover a continuously trickling server; enforce this bound locally.
      this.timer = setTimeout((): void => { this.finish(false); }, timeoutMs) as number;
      this.task.requestInStream(url, options).then((code: number): void => {
        if (this.finished) return;
        if (!Number.isInteger(code) || code < 100 || code > 599) { this.finish(false); return; }
        this.status = code;
        this.complete();
      }).catch((_error: BusinessError): void => { this.finish(false); });
    } catch (_error) { this.finish(false); }
  }

  private complete(): void {
    if (this.ended && this.status !== null) this.finish(true);
  }

  // Stream events are not completion notifications: wait for dataEnd and a successful response code.
  private finish(valid: boolean): void {
    if (this.finished) return;
    this.finished = true;
    if (this.timer !== -1) { clearTimeout(this.timer); this.timer = -1; }
    try { this.task.off('dataReceive', this.dataListener); } catch (_error) {}
    try { this.task.off('dataEnd', this.endListener); } catch (_error) {}
    try { this.task.destroy(); } catch (_error) {}
    const status: number | null = this.status;
    if (!valid || status === null) { this.fragments = []; this.ready({ reply: null, failure: true }); return; }
    try {
      let body: string = '';
      for (let i: number = 0; i < this.fragments.length; i++) {
        body += this.decoder.decodeToString(this.fragments[i], { stream: true });
      }
      body += this.decoder.decodeToString(new Uint8Array(0));
      const reply: HttpReply = { status: status, body: body };
      this.fragments = [];
      this.ready({ reply: reply, failure: false });
    } catch (_error) {
      this.fragments = [];
      this.ready({ reply: null, failure: true });
    }
  }
}

/** One native task per request. Invalid text, aborted transfers, byte limit and timeout reject rather than return partial data. */
export class NativeHttpTransport implements HttpTransport {
  async request(method: string, url: string, headers: Map<string, string>,
    body?: string, timeoutMs: number = 12000): Promise<HttpReply> {
    if (!Number.isFinite(timeoutMs) || timeoutMs <= 0 || timeoutMs > 2147483647) throw new Error('invalid_timeout');
    if (!/^https:\/\//i.test(url) && !/^http:\/\/(?:localhost|127\.0\.0\.1|\[::1\])(?::[0-9]+)?(?:\/|$)/i.test(url)) {
      throw new Error('invalid_server');
    }
    const header: Record<string, string> = {};
    headers.forEach((value: string, key: string): void => { header[key] = value; });
    const options: http.HttpRequestOptions = {
      method: method as http.RequestMethod,
      header: header,
      extraData: body,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: timeoutMs,
      readTimeout: timeoutMs,
      usingCache: false,
      maxLimit: 8388608
    };
    const response: StreamedResponse = new StreamedResponse();
    response.start(url, options, timeoutMs);
    const result: BufferedReply = await response.done;
    if (result.failure || result.reply === null) throw new Error('http_request_failed');
    return result.reply;
  }
}
