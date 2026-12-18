import { JsonRecord, JsonValue, WireError } from './Types';
import { emptyRecord, hasPlainPrototype, ownKey, writeKey } from './JsonObject';

/** Structural guards over @ohos.util.json.parse output; no unchecked casts. */
const MAX_DEPTH: number = 128;

function plain(value: JsonValue, path: string, depth: number = 0): JsonValue {
  if (depth > MAX_DEPTH) throw new WireError(path, 'JSON nesting exceeds ' + MAX_DEPTH);
  if (value === null || typeof value === 'string' || typeof value === 'number' || typeof value === 'boolean') {
    if (typeof value === 'number' && !isFinite(value)) throw new WireError(path, 'number must be finite');
    return value;
  }
  if (Array.isArray(value)) {
    const result: JsonValue[] = [];
    for (let i: number = 0; i < (value as JsonValue[]).length; i++) {
      result.push(plain((value as JsonValue[])[i], path + '[' + i + ']', depth + 1));
    }
    return result;
  }
  if (typeof value === 'object') {
    if (!hasPlainPrototype(value)) throw new WireError(path, 'expected plain JSON object');
    const result: JsonRecord = emptyRecord<JsonValue | undefined>();
    const keys: string[] = Object.keys(value);
    for (let i: number = 0; i < keys.length; i++) {
      const key: string = keys[i];
      if (key === '__proto__' || key === 'constructor' || key === 'prototype') throw new WireError(path, 'unsafe object key');
      const item: JsonValue | undefined = own(value as JsonRecord, key);
      if (item !== undefined) {
        const cleaned: JsonValue = plain(item, path + '.' + key, depth + 1);
        writeKey(result, key, cleaned);
      }
    }
    return result;
  }
  throw new WireError(path, 'expected JSON value');
}

/** Call on the result of @ohos.util.json.parse, which may return null/undefined/number/boolean. */
export function validatedJson(input: JsonValue | null | undefined): JsonValue {
  if (input === undefined) throw new WireError('$', 'expected JSON value');
  return plain(input, '$');
}

export function objectValue(input: JsonValue, path: string): JsonRecord {
  if (input === null || input === undefined || Array.isArray(input) || typeof input !== 'object') throw new WireError(path, 'expected object');
  return plain(input, path) as JsonRecord;
}

export function arrayValue(input: JsonValue, path: string): JsonValue[] {
  if (input === null || input === undefined || !Array.isArray(input)) throw new WireError(path, 'expected array');
  return plain(input, path) as JsonValue[];
}

export function own(input: JsonRecord, key: string): JsonValue | undefined {
  return ownKey(input, key);
}

/** Members of an already validated object, preserving the three-way absent/null/value distinction. */
export function requiredValue(input: JsonRecord, key: string, path: string): JsonValue {
  const item: JsonValue | undefined = own(input, key);
  if (item === undefined) throw new WireError(path + '.' + key, 'expected JSON value');
  return item;
}

export function stringField(input: JsonRecord, key: string, path: string, nonEmpty: boolean = false): string {
  const item: JsonValue | undefined = own(input, key);
  if (typeof item !== 'string' || (nonEmpty && item.length === 0)) throw new WireError(path + '.' + key, nonEmpty ? 'expected nonempty string' : 'expected string');
  return item;
}

export function optionalString(input: JsonRecord, key: string, path: string, nullable: boolean = false): string | null | undefined {
  const item: JsonValue | undefined = own(input, key);
  if (item === undefined) return undefined;
  if (nullable && item === null) return null;
  if (typeof item !== 'string') throw new WireError(path + '.' + key, nullable ? 'expected string or null' : 'expected string');
  return item;
}

export function numberField(input: JsonRecord, key: string, path: string): number {
  const item: JsonValue | undefined = own(input, key);
  if (typeof item !== 'number' || !isFinite(item)) throw new WireError(path + '.' + key, 'expected finite number');
  return item;
}

export function optionalInteger(input: JsonRecord, key: string, path: string, positive: boolean = false): number | undefined {
  if (own(input, key) === undefined) return undefined;
  return integerField(input, key, path, positive);
}

export function optionalNumber(input: JsonRecord, key: string, path: string): number | undefined {
  if (own(input, key) === undefined) return undefined;
  return numberField(input, key, path);
}

export function integerField(input: JsonRecord, key: string, path: string, positive: boolean = false): number {
  const item: number = numberField(input, key, path);
  if (!Number.isSafeInteger(item) || item < 0 || (positive && item === 0)) throw new WireError(path + '.' + key, positive ? 'expected positive integer' : 'expected nonnegative integer');
  return item;
}

export function booleanField(input: JsonRecord, key: string, path: string): boolean {
  const item: JsonValue | undefined = own(input, key);
  if (typeof item !== 'boolean') throw new WireError(path + '.' + key, 'expected boolean');
  return item;
}

export function optionalObject(input: JsonRecord, key: string, path: string, nullable: boolean = false): JsonRecord | null | undefined {
  const item: JsonValue | undefined = own(input, key);
  if (item === undefined) return undefined;
  if (nullable && item === null) return null;
  return objectValue(item, path + '.' + key);
}

export function optionalStrings(input: JsonRecord, key: string, path: string, nullable: boolean = false): string[] | null | undefined {
  const item: JsonValue | undefined = own(input, key);
  if (item === undefined) return undefined;
  if (nullable && item === null) return null;
  const values: JsonValue[] = arrayValue(item, path + '.' + key);
  const result: string[] = [];
  for (let i: number = 0; i < values.length; i++) {
    if (typeof values[i] !== 'string') throw new WireError(path + '.' + key + '[' + i + ']', 'expected string');
    result.push(values[i] as string);
  }
  return result;
}

export function enumField<T extends string>(input: JsonRecord, key: string, path: string, allowed: readonly T[]): T {
  const item: string = stringField(input, key, path);
  for (let i: number = 0; i < allowed.length; i++) if (allowed[i] === item) return item as T;
  throw new WireError(path + '.' + key, 'unsupported value');
}

/** Literal object keys; null is valid JSON object data, never a valid request body. */
export function hasKey(input: JsonRecord, key: string): boolean {
  return own(input, key) !== undefined;
}

export function jsonEqual(left: JsonValue, right: JsonValue): boolean {
  if (left === right) return true;
  if (Array.isArray(left) && Array.isArray(right)) {
    if (left.length !== right.length) return false;
    for (let i: number = 0; i < left.length; i++) if (!jsonEqual(left[i], right[i])) return false;
    return true;
  }
  if (typeof left === 'object' && left !== null && typeof right === 'object' && right !== null && !Array.isArray(right)) {
    const a: JsonRecord = left as JsonRecord;
    const b: JsonRecord = right as JsonRecord;
    const ak: string[] = Object.keys(a);
    const bk: string[] = Object.keys(b);
    if (ak.length !== bk.length) return false;
    for (let i: number = 0; i < ak.length; i++) {
      if (own(b, ak[i]) === undefined || !jsonEqual(requiredValue(a, ak[i], '$'), requiredValue(b, ak[i], '$'))) return false;
    }
    return true;
  }
  return false;
}
