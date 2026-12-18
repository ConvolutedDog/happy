// Only ArkTS JSON is exposed; service code never touches Web/Node globals.
import { JsonValue, JsonRecord, parseJson, validatedJson, encodeUtf8, own } from '@happy/wire';
export { JsonValue };
export { validatedJson };
export function parse(text: string): JsonValue { return validatedJson(parseJson(text)); }
export function stringify(value: Object): string {
  // Round-trip through the validated JSON AST keeps only plain JSON types and refuses invalid fields.
  const raw: string | undefined = JSON.stringify(value);
  if (raw === undefined) throw new Error('invalid_json');
  const encoded: string | undefined = JSON.stringify(parse(raw));
  if (encoded === undefined) throw new Error('invalid_json');
  return encoded;
}
export function isRecord(value: Object | null | undefined): boolean {
  return value !== null && value !== undefined && !Array.isArray(value) && typeof value === 'object';
}
export function record(value: Object): JsonRecord { return value as JsonRecord; }
export function strRecord(value: JsonRecord, key: string): string {
  const item: JsonValue | undefined = own(value, key); return typeof item === 'string' ? item : '';
}
export function numberRecord(value: JsonRecord, key: string, fallback: number = 0): number {
  const item: JsonValue | undefined = own(value, key); return typeof item === 'number' && Number.isFinite(item) ? item : fallback;
}
export function boolRecord(value: JsonRecord, key: string): boolean { return own(value, key) === true; }
export function nestedRecord(value: JsonRecord, key: string): JsonRecord | null {
  const item: JsonValue | undefined = own(value, key); return isRecord(item) ? item as JsonRecord : null;
}
export function jsonObject(value: Object): JsonRecord | null {
  if (!isRecord(value)) return null;
  const encoded: string | undefined = JSON.stringify(value); if (encoded === undefined) return null;
  try { const verified: JsonValue = parseJson(encoded); return isRecord(verified) ? verified as JsonRecord : null; } catch (_e) { return null; }
}
export function loadRecord(value: JsonValue): Object {
  const item: Object = value as Object;
  if (item === null || typeof item !== 'object') throw new Error('invalid_json');
  return item;
}
export function decodePayload(value: Object): JsonValue | null {
  if (!isRecord(value)) return null; const encoded: string | undefined = JSON.stringify(value);
  if (encoded === undefined) return null; try { return parseJson(encoded); } catch (_e) { return null; }
}
export function encodeBytesHex(value: Uint8Array): string { let out: string = ''; for (let i: number = 0; i < value.length; i++) out += value[i].toString(16).padStart(2, '0'); return out; }
export function bytesRecord(value: JsonValue): Uint8Array | null { return Array.isArray(value) ? new Uint8Array(value as number[]) : null; }
export function utf8Bytes(input: string): Uint8Array { return encodeUtf8(input) ?? new Uint8Array(); }
