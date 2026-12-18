import { isRecord } from './JsonAdapter';
import { JsonRecord, JsonValue, own as ownJson } from '@happy/wire';
import {
  CachedAccount, CachedChat, CachedOutbox, CachedSession, ChatMessage, ActivityView
} from './NativeAccountAccess';

// The cache is an untrusted input even after transport authentication. Unknown/corrupted rows are discarded.
function asList(raw: Object | null | undefined): Object[] { return Array.isArray(raw) ? raw as Object[] : []; }
function own(raw: Object | null | undefined, key: string): Object | undefined {
  if (!isRecord(raw)) return undefined;
  const value: JsonValue | undefined = ownJson(raw as JsonRecord, key);
  return value as Object | undefined;
}
function text(raw: Object | null | undefined, key: string): string { const v = own(raw, key); return typeof v === 'string' ? v as string : ''; }
function nullableText(raw: Object | null | undefined, key: string): string | null { return own(raw, key) === null ? null : text(raw, key); }
function number(raw: Object | null | undefined, key: string): number { const v = own(raw, key); return typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v as number : -1; }
function flag(raw: Object | null | undefined, key: string): boolean { return own(raw, key) === true; }
function validState(value: string): boolean { return value === 'queued' || value === 'sending' || value === 'sent' || value === 'failed'; }

export function decodeAccountCache(value: Object): CachedAccount | null {
  const root = value as Object; if (!isRecord(root) || number(root, 'version') !== 1) return null;
  const accountId = text(root, 'accountId'); const lastSeq = number(root, 'lastSeq'); if (accountId.length === 0 || lastSeq < 0) return null;
  const sessions: CachedSession[] = []; const chats: CachedChat[] = []; const activity: ActivityView[] = []; const outbox: CachedOutbox[] = [];
  for (const raw of asList(own(root, 'sessions'))) {
    const id = text(raw, 'id'); const seq = number(raw, 'seq'); const mv = number(raw, 'metadataVersion'); const av = number(raw, 'agentStateVersion');
    const updated = number(raw, 'updatedAt'); const activeAt = number(raw, 'activeAt'); const agent = nullableText(raw, 'agentState'); const key = nullableText(raw, 'wrappedKey');
    if (id.length === 0 || [seq, mv, av, updated, activeAt].some((v: number) => v < 0) || (own(raw, 'agentState') !== null && agent === null) || (own(raw, 'wrappedKey') !== null && key === null)) continue;
    const archiveAcceptedAt: number = number(raw, 'archiveAcceptedAt');
    const createdAt: number = number(raw, 'createdAt');
    const active: boolean = flag(raw, 'active');
    sessions.push({ id, seq, metadataVersion: mv, agentStateVersion: av, updatedAt: updated, active, activeAt, metadata: text(raw, 'metadata'), agentState: agent, wrappedKey: key,
      createdAt: createdAt > 0 ? createdAt : undefined,
      archiveAcceptedAt: active && Number.isSafeInteger(archiveAcceptedAt) && archiveAcceptedAt === activeAt ? archiveAcceptedAt : undefined });
  }
  for (const raw of asList(own(root, 'chats'))) {
    const sessionId = text(raw, 'sessionId'); if (sessionId.length === 0) continue; const messages: ChatMessage[] = [];
    for (const item of asList(own(raw, 'messages'))) {
      const id = text(item, 'id'); const seq = number(item, 'seq'); const createdAt = number(item, 'createdAt'); const updatedAt = number(item, 'updatedAt');
      const cipher = text(item, 'ciphertext');
      if (id.length === 0 || seq <= 0 || createdAt < 0 || updatedAt < 0 || cipher.length === 0) continue;
      messages.push({ id, seq, localId: text(item, 'localId'), createdAt, updatedAt, ciphertext: cipher, plain: '', messageId: '', metadata: '' });
    }
    chats.push({ sessionId, messages, hasMoreOlder: flag(raw, 'hasMoreOlder'), loaded: flag(raw, 'loaded') });
  }
  for (const raw of asList(own(root, 'activity'))) {
    const id = text(raw, 'id'); const activeAt = number(raw, 'activeAt'); if (id.length > 0 && activeAt >= 0)
      activity.push({ id, active: flag(raw, 'active'), activeAt, thinking: flag(raw, 'thinking') });
  }
  for (const raw of asList(own(root, 'outbox'))) {
    const state = text(raw, 'state'); const id = text(raw, 'localId'); const original = text(raw, 'original'); const sid = text(raw, 'sessionId'); const cipher = text(raw, 'cipher');
    const attempts = number(raw, 'attempts'); const nextAt = number(raw, 'nextAt'); const createdAt = number(raw, 'createdAt'); const seq = number(raw, 'serverSeq');
    if (!validState(state) || id.length === 0 || original.length === 0 || sid.length === 0 || cipher.length === 0 || [attempts, nextAt, createdAt, seq].some((v: number) => v < 0)) continue;
    outbox.push({ localId: id, original, sessionId: sid, cipher, state, attempts, nextAt, error: text(raw, 'error'), createdAt, serverId: text(raw, 'serverId'), serverSeq: seq });
  }
  return { version: 1, accountId, sessions, chats, activity, lastSeq,
    sessionsUpdatedAt: Math.max(0, number(root, 'sessionsUpdatedAt')),
    sessionsFullAt: Math.max(0, number(root, 'sessionsFullAt')), outbox };
}
