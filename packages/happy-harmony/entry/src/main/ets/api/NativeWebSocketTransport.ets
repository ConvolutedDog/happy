// Native text WebSocket transport. Socket.IO framing/auth remains in the service layer. No retries or logs.
import { webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { SocketEvent, SocketTransport, WebSocketTransport } from '../service/Boundaries';

type SocketHandler = (event: SocketEvent) => void;

/** API 6+ Promise connect(url, { header }) avoids the incompatible direct-headers overload. */
class NativeSocketSession implements SocketTransport {
  private readonly socket: webSocket.WebSocket;
  private readonly handlers: SocketHandler[] = [];
  private readonly pending: string[] = [];
  private readonly url: string;
  private readonly headers: Map<string, string>;
  private attempted: boolean = false;
  private opened: boolean = false;
  private terminated: boolean = false;
  private closing: boolean = false;

  private readonly openListener: (error: BusinessError, _data: Object) => void =
    (_error: BusinessError, _data: Object): void => {
      if (this.terminated || this.closing || this.opened || errorPresent(_error)) return;
      this.opened = true;
      const queued: string[] = this.pending.splice(0);
      for (let i: number = 0; i < queued.length; i++) {
        if (this.terminated || this.closing || !this.opened) break;
        this.transmit(queued[i]);
      }
      this.publish({ kind: 'open', data: '', code: 0 });
    };
  private readonly messageListener: (error: BusinessError, value: string | ArrayBuffer) => void =
    (error: BusinessError, value: string | ArrayBuffer): void => {
      if (this.terminated || !this.opened || this.closing || errorPresent(error)) return;
      // Keep protocol text intact, including empty Engine.IO frames. Refuse binary frames without decoding.
      if (typeof value === 'string') this.publish({ kind: 'text', data: value, code: 0 });
      else this.lose('binary_frame');
    };
  private readonly closeListener: (error: BusinessError, value: webSocket.CloseResult) => void =
    (error: BusinessError, value: webSocket.CloseResult): void => {
      if (this.terminated) return;
      const local: boolean = this.closing;
      const normal: boolean = value !== null && value !== undefined && value.code === 1000;
      const code: number = value !== null && value !== undefined ? value.code : 1006;
      if (!local && !normal && errorPresent(error)) {
        this.lose('transport_error');
        return;
      }
      this.finish(code);
    };
  private readonly errorListener: (error: BusinessError) => void =
    (error: BusinessError): void => {
      if (this.terminated || this.closing) return;
      this.lose('transport_error');
    };
  private readonly connectResult: (opened: boolean) => void = (opened: boolean): void => {
    if (this.terminated || this.closing) return;
    if (!this.opened && !opened) { this.lose('connect_failed'); return; }
    // Promise resolution is not an open frame acknowledgement. Native 'open' becomes the only open event.
  };

  constructor(url: string, headers: Map<string, string>) {
    this.url = url;
    this.headers = new Map<string, string>();
    headers.forEach((value: string, key: string): void => { this.headers.set(key, value); });
    this.socket = webSocket.createWebSocket();
    // Let the caller subscribe before the first (possibly synchronous) native failure.
    Promise.resolve().then((): void => this.dial());
  }

  private dial(): void {
    if (this.terminated || this.closing || this.attempted) return;
    this.attempted = true;
    const header: Record<string, string> = {};
    this.headers.forEach((value: string, key: string): void => { header[key] = value; });
    const options: webSocket.WebSocketRequestOptions = { header: header };
    try {
      this.socket.on('open', this.openListener);
      this.socket.on('message', this.messageListener);
      this.socket.on('close', this.closeListener);
      this.socket.on('error', this.errorListener);
      const pending: Promise<boolean> = this.socket.connect(this.url, options);
      pending.then(this.connectResult, (_error: BusinessError): void => {
        if (this.terminated || this.closing) return;
        if (!this.opened) this.lose('connect_failed');
      });
    } catch (_error) {
      this.lose('connect_failed');
    }
  }

  private transmit(text: string): void {
    if (!this.opened || this.terminated || this.closing) return;
    try {
      const pending: Promise<boolean> = this.socket.send(text);
      pending.then((sent: boolean): void => {
        if (!sent && !this.terminated && !this.closing) this.lose('send_failed');
      }, (_error: BusinessError): void => {
        if (!this.terminated && !this.closing) this.lose('send_failed');
      });
    } catch (_error) {
      this.lose('send_failed');
    }
  }

  private publish(event: SocketEvent): void {
    if (this.terminated) return;
    const current: SocketHandler[] = this.handlers.slice();
    for (let i: number = 0; i < current.length; i++) {
      try { current[i](event); } catch (_e) { /* A consumer cannot break connection accounting. */ }
    }
  }

  private lose(reason: string): void {
    if (this.terminated) return;
    // Keep the session terminal; neither error nor late completion may redial or flush buffered frames.
    this.closing = true;
    this.publish({ kind: 'error', data: reason, code: 0 });
    this.finish(1006);
    try {
      this.socket.close({ code: 1000, reason: 'client_error' }).then((_closed: boolean): void => {}, (_error: BusinessError): void => {});
    } catch (_error) {}
  }

  private finish(code: number): void {
    if (this.terminated) return;
    this.terminated = true;
    this.closing = true;
    this.pending.splice(0);
    try { this.socket.off('open', this.openListener); } catch (_error) {}
    try { this.socket.off('message', this.messageListener); } catch (_error) {}
    try { this.socket.off('close', this.closeListener); } catch (_error) {}
    try { this.socket.off('error', this.errorListener); } catch (_error) {}
    const reportCode: number = this.opened ? code : 0;
    // Retain the active subscriber snapshot so the terminal notification still reaches them after termination.
    const clientListeners: SocketHandler[] = this.handlers.slice();
    this.handlers.splice(0);
    for (let i: number = 0; i < clientListeners.length; i++) {
      try { clientListeners[i]({ kind: 'closed', data: '', code: reportCode }); } catch (_e) {}
    }
  }

  onEvent(handler: SocketHandler): void {
    if (this.terminated) return;
    this.handlers.push(handler);
  }

  /** Queue only until the WebSocket is open; a peer cannot receive a send before headers were accepted. */
  send(text: string): void {
    if (this.terminated || this.closing) return;
    if (this.opened) { this.transmit(text); return; }
    this.pending.push(text);
  }

  close(): void {
    if (this.terminated || this.closing) return;
    this.closing = true;
    this.pending.splice(0);
    if (!this.attempted) { this.finish(0); return; }
    try {
      this.socket.close({ code: 1000, reason: 'client_close' }).then((closed: boolean): void => {
        if (!closed && !this.terminated) this.finish(1006);
      }, (_error: BusinessError): void => {
        if (!this.terminated) this.finish(1006);
      });
    } catch (_error) { this.finish(1006); }
    if (!this.opened) this.finish(0);
  }
}

function errorPresent(error: BusinessError): boolean {
  if (error === undefined || error === null) return false;
  return error.code !== undefined && error.code !== 0 || error.message !== undefined && error.message.length > 0;
}

export class NativeWebSocketTransport implements WebSocketTransport {
  connect(url: string, headers: Map<string, string>): SocketTransport {
    return new NativeSocketSession(url, headers);
  }
}
