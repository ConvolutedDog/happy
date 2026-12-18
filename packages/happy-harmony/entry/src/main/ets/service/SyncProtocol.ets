// Engine.IO v4 and the Socket.IO default namespace, matching happy-android/net/SocketIoProtocol.kt.
import { num, str } from './host';

export interface EvtOpen {
  readonly kind: string;
  readonly pingInterval: number;
  readonly pingTimeout: number;
}

export interface EvtPacket {
  readonly kind: string;
  readonly ackId: number;
  readonly name: string;
  readonly args: Object[];
  readonly payload: Object | null;
}

function packet(kind: string, ackId: number = -1, name: string = '', args: Object[] = [],
  payload: Object | null = null): EvtPacket {
  return { kind, ackId, name, args, payload };
}

export function decodeEngineFrame(frame: string, parse: (text: string) => Object | null): EvtOpen | EvtPacket | null {
  if (frame.length === 0 || frame.length > 8388608) return null;
  const body: string = frame.slice(1);
  switch (frame.charAt(0)) {
    case '0': {
      const value: Object | null = parse(body);
      if (value === null || typeof value !== 'object' || Array.isArray(value)) return null;
      const interval: number = num(value, 'pingInterval');
      const timeout: number = num(value, 'pingTimeout');
      if (str(value, 'sid').length === 0 || !Number.isSafeInteger(interval) || !Number.isSafeInteger(timeout) ||
        interval <= 0 || timeout <= 0 || interval + timeout > 2147483647) return null;
      const opened: EvtOpen = { kind: 'open', pingInterval: interval, pingTimeout: timeout };
      return opened;
    }
    case '1': return packet('disconnect');
    case '2': return packet('ping', -1, body);
    case '4': break;
    default: return null;
  }
  const mode: string = body.charAt(0);
  const rest: string = body.slice(1);
  if (rest.startsWith('/')) return null;
  if (mode === '0') return packet('connect');
  if (mode === '1') return packet('disconnect');
  if (mode === '4') return packet('error', -1, '', [], parse(rest));
  if (mode !== '2' && mode !== '3') return null;
  let end: number = 0;
  while (end < rest.length && rest.charCodeAt(end) >= 48 && rest.charCodeAt(end) <= 57) end++;
  const ack: number = end > 0 ? Number(rest.slice(0, end)) : -1;
  if (!Number.isSafeInteger(ack) || (mode === '3' && ack < 0)) return null;
  const decoded: Object | null = parse(rest.slice(end));
  if (!Array.isArray(decoded)) return null;
  const args: Object[] = decoded as Object[];
  if (mode === '3') return packet('ack', ack, '', args);
  if (args.length === 0 || typeof args[0] !== 'string' || (args[0] as string).length === 0) return null;
  return packet('event', ack, args[0] as string, args.slice(1));
}

export function encodeSocketEvent(name: string, payload: Object, ackId: number = -1): string {
  const args: Object[] = [name, payload];
  return '42' + (ackId < 0 ? '' : ackId.toString()) + JSON.stringify(args);
}

export function backoffDelay(attempt: number, random: number): number {
  const base: number = Math.min(30000, 1000 * 2 ** Math.max(0, Math.min(15, attempt - 1)));
  return Math.min(30000, Math.round(base * (0.75 + 0.5 * Math.max(0, Math.min(1, random)))));
}
