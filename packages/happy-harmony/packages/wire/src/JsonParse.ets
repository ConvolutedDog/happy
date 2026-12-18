import { JSON as ArkJSON } from '@kit.ArkTS';
import { JsonValue, WireError } from './Types';
import { validatedJson } from './Json';

/**
 * Boundary used by services after reading an HTTP body or framing a Socket.IO payload.
 * Accept arrays, objects and JSON primitives, including a decrypted literal `null`.
 */
export function parseJson(text: string): JsonValue {
  try {
    const parsed: Object | null = ArkJSON.parse(text);
    return validatedJson(parsed === null ? null : parsed as JsonValue);
  } catch (error) {
    if (error instanceof WireError) throw error;
    // Platform syntax error messages can include decrypted input; do not propagate them.
    throw new WireError('$', 'malformed JSON');
  }
}
