// ArkTS calls this small TypeScript boundary for operations on dynamic JSON
// keys. Fixed-shape protocol types and their parsers remain in ArkTS.
export type JsonScalar = string | number | boolean | null;
export type JsonValue = JsonScalar | JsonValue[] | JsonRecord;
export interface JsonRecord { [key: string]: JsonValue | undefined }

export function emptyRecord<T>(): Record<string, T> {
  return {};
}

export function ownKey<T>(record: Record<string, T>, key: string): T | undefined {
  return Object.prototype.hasOwnProperty.call(record, key) ? record[key] : undefined;
}

export function writeKey<T>(record: Record<string, T>, key: string, value: T): void {
  if (key === '__proto__' || key === 'constructor' || key === 'prototype') return;
  record[key] = value;
}

export function hasPlainPrototype(record: object): boolean {
  return Object.getPrototypeOf(record) === Object.prototype;
}

/** Strip undefined optional own fields from newly constructed wire response objects. */
export function omitUndefined<T extends object>(record: T): T {
  for (const key of Object.keys(record) as (keyof T)[]) {
    if (record[key] === undefined) delete record[key];
  }
  return record;
}
