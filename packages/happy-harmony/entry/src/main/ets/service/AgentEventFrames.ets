import { decodeUtf8, JsonRecord, JsonValue, own } from '@happy/wire';
import { isRecord, nestedRecord, parse } from './JsonAdapter';

// Inline images can exceed 8 MiB even with image references requested. Bound
// a frame, not the stream, and discard an oversized frame through its delimiter.
const FrameLimit: number = 32 * 1024 * 1024;
const Type: RegExp = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$/;

/** Journal cursors are opaque strings, but must be safe in an HTTP header. */
export function validAgentEventCursor(cursor: string): boolean {
  return cursor.length > 0 && cursor.length <= 1024 && !/[^\x21-\x7e]/.test(cursor);
}

export interface AgentStreamHello {
  readonly cursor: string | null;
  readonly daemonId: string | null;
  readonly streamId: string | null;
  readonly resumed: boolean;
  readonly gap: boolean;
  readonly draining: boolean;
  readonly continued: boolean;
}

export interface AgentStreamEvent {
  readonly cursor: string;
  readonly type: string;
  readonly data: JsonRecord;
  readonly agentId: string | null;
}

export interface AgentEventFrame {
  readonly event: string;
  readonly id: string | null;
  readonly data: string;
}

/** Byte-first SSE framing; trailing incomplete frames never dispatch at EOF. */
export class AgentEventFrames {
  private line: Uint8Array = new Uint8Array(1024);
  private size: number = 0;
  private frameSize: number = 0;
  private afterCr: boolean = false;
  private firstLine: boolean = true;
  private invalid: boolean = false;
  private id: string | null = null;
  private event: string = '';
  private data: string[] = [];

  append(chunk: Uint8Array, receive: (frame: AgentEventFrame) => boolean, invalid: () => boolean): void {
    for (let i: number = 0; i < chunk.length; i++) {
      const byte: number = chunk[i];
      if (byte === 10 && this.afterCr) { this.afterCr = false; continue; }
      this.afterCr = byte === 13;
      if (byte === 10 || byte === 13) {
        if (!this.finishLine(receive, invalid)) return;
      } else {
        if (this.size < FrameLimit) {
          if (!this.invalid && this.frameSize + this.size < FrameLimit) {
            if (this.size === this.line.length) {
              const next: Uint8Array = new Uint8Array(this.line.length * 2);
              next.set(this.line);
              this.line = next;
            }
            this.line[this.size] = byte;
          } else this.invalid = true;
          this.size++;
        } else this.invalid = true;
      }
    }
  }

  private finishLine(receive: (frame: AgentEventFrame) => boolean, invalid: () => boolean): boolean {
    let text: string | null = this.invalid ? null : decodeUtf8(this.line.subarray(0, this.size));
    if (this.firstLine && text?.charCodeAt(0) === 0xfeff) text = text.slice(1);
    this.firstLine = false;
    const blank: boolean = this.size === 0 || text === '';
    this.frameSize += this.size + 1;
    this.size = 0;
    if (this.line.length > 65536) this.line = new Uint8Array(1024);
    if (blank) {
      const dropped: boolean = this.invalid;
      const frame: AgentEventFrame | null = !dropped && this.data.length > 0 ?
        { id: this.id, event: this.event || 'message', data: this.data.join('\n') } : null;
      this.frameSize = 0;
      this.invalid = false;
      this.event = '';
      // Unlike EventSource's reconnect id, this is only this frame's raw id.
      // The protocol cursor comes from a validated journal envelope.
      this.id = null;
      this.data = [];
      if (dropped) return invalid();
      return frame === null || receive(frame);
    }
    if (text === null) { this.invalid = true; return true; }
    if (text.startsWith(':')) {
      if (this.event === '' && this.id === null && this.data.length === 0) this.frameSize = 0;
      return true;
    }
    const colon: number = text.indexOf(':');
    const field: string = colon < 0 ? text : text.slice(0, colon);
    let value: string = colon < 0 ? '' : text.slice(colon + 1);
    if (value.startsWith(' ')) value = value.slice(1);
    if (field === 'event') this.event = value;
    else if (field === 'id' && !value.includes('\u0000')) this.id = value;
    else if (field === 'data') this.data.push(value);
    return true;
  }
}

function frameObject(frame: AgentEventFrame): JsonRecord | null {
  try {
    const body: JsonValue = parse(frame.data);
    return isRecord(body as Object | null) ? body as JsonRecord : null;
  } catch (_error) { return null; }
}

function optionalText(root: JsonRecord, key: string): string | null {
  const value: JsonValue | undefined = own(root, key);
  return typeof value === 'string' && value.length > 0 ? value : null;
}

export function decodeAgentStreamHello(frame: AgentEventFrame, requested: string | null,
  previousDaemon: string | null): AgentStreamHello | null {
  const body: JsonRecord | null = frameObject(frame);
  if (body === null || frame.event !== 'hello' || (frame.id !== null && frame.id !== '')) return null;
  const rawCursor: JsonValue | undefined = own(body, 'cursor');
  const cursor: string | null = optionalText(body, 'cursor');
  const daemonId: string | null = optionalText(body, 'daemonId');
  const streamId: string | null = optionalText(body, 'streamId');
  if ((rawCursor !== null && rawCursor !== undefined && rawCursor !== '' && cursor === null) ||
    (cursor !== null && !validAgentEventCursor(cursor))) return null;
  for (const key of ['gap', 'resumed', 'draining']) {
    const value: JsonValue | undefined = own(body, key);
    if (value !== undefined && typeof value !== 'boolean') return null;
  }
  const resumed: boolean = own(body, 'resumed') === true;
  const gap: boolean = own(body, 'gap') === true;
  const continued: boolean = requested !== null && resumed && !gap && daemonId !== null && daemonId === previousDaemon &&
    (cursor === null || cursor >= requested);
  return { cursor, daemonId, streamId, resumed, gap, draining: own(body, 'draining') === true, continued };
}

/** These unjournaled frames do not have a replay cursor and do not belong in the journal. */
export function isAgentStreamSideband(event: string): boolean {
  return event === 'viewers.updated' || event === 'document.update' || event === 'document.resync';
}

export function decodeAgentStreamEvent(frame: AgentEventFrame): AgentStreamEvent | null {
  const body: JsonRecord | null = frameObject(frame);
  if (body === null) return null;
  const cursor: string | null = optionalText(body, 'cursor');
  const type: string | null = optionalText(body, 'type');
  const data: JsonRecord | null = nestedRecord(body, 'payload');
  if (cursor === null || !validAgentEventCursor(cursor) || type === null || !Type.test(type) ||
    type === 'hello' || data === null || (frame.event !== 'message' && frame.event !== type) ||
    (frame.id !== null && frame.id !== '' && frame.id !== cursor)) return null;
  let agentId: string | null = optionalText(data, 'agentId');
  for (const key of ['agent', 'question', 'process', 'message']) {
    if (agentId !== null) break;
    const nested: JsonRecord | null = nestedRecord(data, key);
    if (nested !== null) agentId = optionalText(nested, key === 'agent' ? 'id' : 'agentId');
  }
  return { cursor, type, data, agentId };
}
