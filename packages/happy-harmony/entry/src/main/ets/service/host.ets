// Native service imports share wire helpers and explicit boundary types. No fallback crypto is supplied.
import { JsonRecord, JsonValue, own } from '@happy/wire';
import type { CryptoPrimitives as NativeCryptoPrimitives, Pair as NativeKeyPair } from './Boundaries';
export { decodeBase64, encodeBase64, decodeBase64Url as readBase64Url } from '@happy/wire';
export { isRecord } from './JsonAdapter';
export type { NativeCryptoPrimitives, NativeKeyPair };
export type { HttpTransport } from './Boundaries';

export interface HttpResponse {
  readonly status: number;
  readonly body: string;
}

export interface ServerProbe {
  readonly status: string;
}

export function property(value: Object | null, key: string): Object | null {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) return null;
  const result: JsonValue | undefined = own(value as JsonRecord, key);
  return result === undefined || result === null ? null : result as Object;
}

export function str(value: Object | null, key: string): string {
  const text: Object | null = property(value, key);
  return typeof text === 'string' ? text : '';
}

export function num(value: Object | null, key: string, fallback: number = 0): number {
  const number: Object | null = property(value, key);
  return typeof number === 'number' && Number.isFinite(number) ? number : fallback;
}

export function bool(value: Object | null, key: string): boolean {
  return property(value, key) === true;
}
