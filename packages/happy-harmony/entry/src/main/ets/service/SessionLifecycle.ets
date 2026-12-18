import { ActivityView, CachedSession } from './NativeAccountAccess';
import { bool, isRecord, property, str } from './host';

export type SessionLifecyclePending = '' | 'archiving' | 'resuming';
export interface CliLifecycleResult {
  readonly kind: 'archived' | 'resumed' | 'error';
  readonly sessionId?: string;
  readonly error?: string;
}

export function lifecycleError(error: string): CliLifecycleResult { return { kind: 'error', error }; }

export function isCliSession(metadata: Object | null): boolean {
  return metadata !== null && str(property(metadata, 'client'), 'id') !== 'rig' &&
    property(metadata, 'bot') === null && property(metadata, 'task') === null;
}

/** Android distinguishes an ended CLI process from a Rig session that only lost its connection. */
export function isArchived(row: CachedSession, metadata: Object | null): boolean {
  return str(metadata, 'lifecycleState') === 'archived' ||
    (str(property(metadata, 'client'), 'id') !== 'rig' && (!row.active || row.archiveAcceptedAt !== undefined));
}

/** A persisted acknowledgement never substitutes a client timestamp for the relay's presence clock. */
export function mergeSessionPresence(row: CachedSession, event: ActivityView): boolean {
  if (!Number.isSafeInteger(event.activeAt) || event.activeAt < row.activeAt ||
    (event.activeAt === row.activeAt && event.active && !row.active)) return false;
  row.active = event.active;
  row.activeAt = event.activeAt;
  if (row.archiveAcceptedAt !== undefined && (!event.active || event.activeAt > row.archiveAcceptedAt)) {
    row.archiveAcceptedAt = undefined;
  }
  return true;
}

/** Android's OpResult for an encrypted killSession reply, including the CLI RPC manager's {error}. */
export function killDisposition(result: Object | null): string {
  if (!isRecord(result)) return 'unconfirmed';
  if (bool(result, 'success')) return 'accepted';
  if (property(result, 'success') === false || str(result, 'error').length > 0) return 'unavailable';
  return 'unconfirmed';
}
