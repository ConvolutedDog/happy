// Happy CLI project conversations only. The account store and encrypted transport stay with the host.
import { isRecord, property, str } from './host';
import { absoluteProjectPath, RelayTarget, validRelayId } from './RelayMachines';
import { isCliSession } from './SessionLifecycle';

export type RelayBranchAgent = 'claude' | 'codex';
export type RelayBranchStage = 'source' | 'rewind' | 'copy' | 'spawn';
export type RelayBranchMethod = 'claude-list-rewind-points' | 'codex-list-rewind-points' |
  'claude-fork-session' | 'codex-fork-thread' | 'claude-duplicate-session' | 'codex-duplicate-thread' | 'spawn-happy-session';
export type RelayBranchErrorCode = 'login_required' | 'session_not_found' | 'branch_not_available' |
  'branch_missing_source' | 'branch_same_machine_only' | 'network_unavailable' | 'machines_not_ready' |
  'machine_offline' | 'machine_key_required' | 'invalid_project_path' | 'invalid_rewind_point' |
  'branch_in_progress' | 'stale_request' | 'branch_unsupported' | 'branch_unconfirmed' |
  'invalid_branch_response' | 'daemon_refused' | 'branch_directory_approval';

export interface RelayBranchScope {
  readonly accountId: string;
  readonly generation: number;
  readonly dial: number;
}

export interface RelayBranchSession {
  readonly id: string;
  readonly wrappedKey: string;
  readonly metadata: Object | null;
}

export interface RelayBranchState {
  readonly scope: RelayBranchScope | null;
  readonly session: RelayBranchSession | null;
  readonly target: RelayTarget | null;
  readonly block?: RelayBranchErrorCode;
}

/** Snapshot of *local* routing identity. Only the typed payload is serialized to the daemon. */
export interface RelayBranchBinding extends RelayBranchScope {
  readonly sessionId: string;
  readonly sessionWrappedKey: string;
  readonly machineId: string;
  readonly machineWrappedKey: string;
  readonly directory: string;
  readonly agent: RelayBranchAgent;
  readonly backendId: string;
}

export interface RelayBranchTranscriptPayload {
  readonly directory: string;
  readonly claudeSessionId?: string;
  readonly codexThreadId?: string;
  readonly cutAfterUuid?: string;
  readonly cutAfterItemId?: string;
}

export interface RelayBranchSpawnPayload {
  readonly type: 'spawn-in-directory';
  readonly directory: string;
  readonly agent: RelayBranchAgent;
  readonly approvedNewDirectoryCreation: false;
  readonly resumeClaudeSessionId?: string;
  readonly resumeCodexThreadId?: string;
  readonly parentSessionId: string;
  readonly forkedFromMessageId?: string;
  readonly isSideChat?: boolean;
}

export type RelayBranchPayload = RelayBranchTranscriptPayload | RelayBranchSpawnPayload;

/** The outer relay acknowledgement is distinct from an opened CLI result. */
export interface RelayBranchRpcReply {
  readonly kind: 'result' | 'unavailable' | 'unconfirmed' | 'machine_key_required';
  readonly value?: Object | null;
}

export interface RelayBranchHost {
  /** Resolve from the open relay account's own store and catalog, even when offline. */
  resolve(sessionId: string): RelayBranchState;
  /**
   * Check the captured account/dial and target again before sending. Use the machine key,
   * `<machineId>:<method>`, and one non-replaying call; open the answer with the same key.
   * Only a definite "RPC method not available" is `unavailable`; lost/invalid acks are `unconfirmed`.
   */
  machineRpc(binding: RelayBranchBinding, method: RelayBranchMethod, payload: RelayBranchPayload): Promise<RelayBranchRpcReply>;
  /** Regular relay sync, never a speculative local insert or a retry of the mutation. */
  refreshSessions(binding: RelayBranchBinding): Promise<void>;
}

export interface RelayRewindPoint {
  readonly id: string;
  readonly text: string;
  readonly timestamp: number;
}

export interface RelayRewindPoints {
  readonly kind: 'points';
  readonly lookupId: number;
  /** Daemon order, oldest first. The picker displays the reverse. */
  readonly points: RelayRewindPoint[];
}

export interface RelayBranchSuccess {
  readonly kind: 'success';
  readonly sessionId: string;
}

export interface RelayBranchFailure {
  readonly kind: 'error';
  readonly error: RelayBranchErrorCode;
  readonly stage: RelayBranchStage;
  readonly message?: string;
  /** A provider copy was confirmed, but starting the new Happy session did not complete here. */
  readonly copyCreated?: boolean;
}

/** Supply only a message of this Happy session whose provider ID is the original preselection. */
export interface RelayBranchLineageHint {
  readonly pointId: string;
  readonly messageId: string;
}

export type RelayRewindResult = RelayRewindPoints | RelayBranchFailure;
export type RelayBranchResult = RelayBranchSuccess | RelayBranchFailure;

interface RelayBranchCapture { binding: RelayBranchBinding | null; error: RelayBranchErrorCode | '' }
interface RelayBranchLookup { id: number; binding: RelayBranchBinding; ids: Set<string> }
interface RelayBranchAnswer { kind: 'answer'; value: Object }
type CheckedAnswer = RelayBranchAnswer | RelayBranchFailure;

const ClaudeUuid: RegExp = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function providerId(agent: RelayBranchAgent, id: string): boolean {
  return agent === 'claude' ? ClaudeUuid.test(id) : id.trim().length > 0;
}

function sameAccount(a: RelayBranchScope, b: RelayBranchScope | null): boolean {
  return b !== null && a.accountId === b.accountId && a.generation === b.generation;
}

function sameBinding(a: RelayBranchBinding, b: RelayBranchBinding): boolean {
  return sameAccount(a, b) && a.dial === b.dial && a.sessionId === b.sessionId && a.sessionWrappedKey === b.sessionWrappedKey &&
    a.machineId === b.machineId && a.machineWrappedKey === b.machineWrappedKey && a.directory === b.directory &&
    a.agent === b.agent && a.backendId === b.backendId;
}

function capture(sessionId: string, state: RelayBranchState): RelayBranchCapture {
  const scope: RelayBranchScope | null = state.scope;
  const session: RelayBranchSession | null = state.session;
  if (scope === null || scope.accountId.length === 0) return { binding: null, error: 'login_required' };
  if (!validRelayId(sessionId) || sessionId === '.' || sessionId === '..' || session === null ||
    session.id !== sessionId || session.wrappedKey.length === 0) return { binding: null, error: 'session_not_found' };
  const meta: Object | null = session.metadata;
  if (meta === null) return { binding: null, error: 'branch_missing_source' };
  if (!isCliSession(meta)) return { binding: null, error: 'branch_not_available' };
  const flavor: Object | null = property(meta, 'flavor');
  // Older Claude metadata could omit flavor. An explicitly different harness is not Claude.
  if (flavor !== 'codex' && flavor !== 'claude' && flavor !== '' && flavor !== null) {
    return { binding: null, error: 'branch_not_available' };
  }
  const agent: RelayBranchAgent = flavor === 'codex' ? 'codex' : 'claude';
  const machineId: string = str(meta, 'machineId');
  const directory: string = str(meta, 'path');
  const backendId: string = str(meta, agent === 'claude' ? 'claudeSessionId' : 'codexThreadId');
  if (!validRelayId(machineId) || directory.trim().length === 0 || !providerId(agent, backendId)) {
    return { binding: null, error: 'branch_missing_source' };
  }
  if (state.block !== undefined) return { binding: null, error: state.block };
  const target: RelayTarget | null = state.target;
  if (target === null || target.machine.id !== machineId) return { binding: null, error: 'branch_same_machine_only' };
  if (!target.machine.online) return { binding: null, error: 'machine_offline' };
  if (target.wrappedKey.length === 0) return { binding: null, error: 'machine_key_required' };
  if (!absoluteProjectPath(directory, target.machine.platform)) return { binding: null, error: 'invalid_project_path' };
  return { binding: { accountId: scope.accountId, generation: scope.generation, dial: scope.dial,
    sessionId, sessionWrappedKey: session.wrappedKey, machineId, machineWrappedKey: target.wrappedKey,
    directory, agent, backendId }, error: '' };
}

function branchError(error: RelayBranchErrorCode, stage: RelayBranchStage,
  copyCreated: boolean = false, message: string = ''): RelayBranchFailure {
  if (copyCreated) return message.length > 0 ? { kind: 'error', stage, error, copyCreated, message } :
    { kind: 'error', stage, error, copyCreated };
  return message.length > 0 ? { kind: 'error', stage, error, message } : { kind: 'error', stage, error };
}

function transcriptPayload(source: RelayBranchBinding, cut: string | null): RelayBranchTranscriptPayload {
  if (source.agent === 'claude') return cut === null ? { directory: source.directory, claudeSessionId: source.backendId } :
    { directory: source.directory, claudeSessionId: source.backendId, cutAfterUuid: cut };
  return cut === null ? { directory: source.directory, codexThreadId: source.backendId } :
    { directory: source.directory, codexThreadId: source.backendId, cutAfterItemId: cut };
}

function rewindPoints(answer: Object, agent: RelayBranchAgent): RelayRewindPoint[] {
  const rows: Object | null = property(answer, 'points');
  const points: RelayRewindPoint[] = [];
  if (!Array.isArray(rows)) return points; // Android treats an omitted list as empty.
  const seen: Set<string> = new Set<string>();
  for (const row of rows as Object[]) {
    const id: string = str(row, agent === 'claude' ? 'uuid' : 'itemId');
    if (!providerId(agent, id) || seen.has(id)) continue;
    seen.add(id);
    const raw: Object | null = property(row, 'timestamp');
    const timestamp: number = typeof raw === 'number' ? raw :
      typeof raw === 'string' && raw.trim().length > 0 ? Number(raw) : 0;
    points.push({ id, text: str(row, 'text'), timestamp: Number.isFinite(timestamp) ? timestamp : 0 });
  }
  return points;
}

export class RelaySessionBranches {
  private readonly host: RelayBranchHost;
  private readonly pending: Map<string, RelayBranchBinding> = new Map<string, RelayBranchBinding>();
  private lookup: RelayBranchLookup | null = null;
  private lookupSequence: number = 0;

  constructor(host: RelayBranchHost) { this.host = host; }

  /** Android additionally hides menu actions unless its continuation experiment is enabled. */
  availability(sessionId: string): RelayBranchErrorCode | '' {
    return capture(sessionId, this.host.resolve(sessionId)).error;
  }

  async listRewindPoints(sessionId: string): Promise<RelayRewindResult> {
    const id: number = ++this.lookupSequence;
    this.lookup = null;
    const current: RelayBranchCapture = capture(sessionId, this.host.resolve(sessionId));
    const source: RelayBranchBinding | null = current.binding;
    if (source === null) return branchError(current.error || 'branch_missing_source', 'source');
    const method: RelayBranchMethod = source.agent === 'claude' ? 'claude-list-rewind-points' : 'codex-list-rewind-points';
    const answer: CheckedAnswer = await this.call(source, method, transcriptPayload(source, null), 'rewind');
    if (id !== this.lookupSequence) return branchError('stale_request', 'rewind');
    if (answer.kind === 'error') return answer;
    if (!this.isCurrent(source)) return branchError('stale_request', 'rewind');
    if (str(answer.value, 'type') !== 'success') return branchError('invalid_branch_response', 'rewind');
    const points: RelayRewindPoint[] = rewindPoints(answer.value, source.agent);
    this.lookup = { id, binding: source, ids: new Set<string>(points.map((point: RelayRewindPoint): string => point.id)) };
    return { kind: 'points', lookupId: id, points };
  }

  discardRewindPoints(lookupId: number): void {
    if (this.lookup?.id === lookupId) this.lookup = null;
  }

  fork(sessionId: string, isSideChat: boolean = false): Promise<RelayBranchResult> {
    return this.branch(sessionId, null, null, isSideChat, undefined);
  }

  duplicate(sessionId: string, lookupId: number, pointId: string, lineage?: RelayBranchLineageHint): Promise<RelayBranchResult> {
    return this.branch(sessionId, lookupId, pointId, false, lineage);
  }

  private isCurrent(source: RelayBranchBinding): boolean {
    const fresh: RelayBranchBinding | null = capture(source.sessionId, this.host.resolve(source.sessionId)).binding;
    return fresh !== null && sameBinding(source, fresh);
  }

  private async branch(sessionId: string, lookupId: number | null, pointId: string | null, sideChat: boolean,
    lineage: RelayBranchLineageHint | undefined): Promise<RelayBranchResult> {
    const current: RelayBranchCapture = capture(sessionId, this.host.resolve(sessionId));
    const source: RelayBranchBinding | null = current.binding;
    if (source === null) return branchError(current.error || 'branch_missing_source', 'source');
    const pending: RelayBranchBinding | undefined = this.pending.get(sessionId);
    if (pending !== undefined && sameAccount(source, pending)) return branchError('branch_in_progress', 'source');
    if (lookupId !== null) {
      const lookup: RelayBranchLookup | null = this.lookup;
      if (lookup === null || lookup.id !== lookupId || !sameBinding(lookup.binding, source) ||
        pointId === null || !lookup.ids.has(pointId)) return branchError('invalid_rewind_point', 'source');
    }

    this.pending.set(sessionId, source);
    try {
      let method: RelayBranchMethod;
      if (source.agent === 'claude') method = pointId === null ? 'claude-fork-session' : 'claude-duplicate-session';
      else method = pointId === null ? 'codex-fork-thread' : 'codex-duplicate-thread';
      const copied: CheckedAnswer = await this.call(source, method, transcriptPayload(source, pointId), 'copy');
      if (copied.kind === 'error') return copied;
      const newId: string = str(copied.value, source.agent === 'claude' ? 'newClaudeSessionId' : 'newCodexThreadId');
      if (str(copied.value, 'type') !== 'success' || !providerId(source.agent, newId) ||
        (source.agent === 'claude' ? newId.toLowerCase() === source.backendId.toLowerCase() : newId === source.backendId)) {
        return branchError('invalid_branch_response', 'copy');
      }

      const body: RelayBranchSpawnPayload = {
        type: 'spawn-in-directory', directory: source.directory, agent: source.agent, approvedNewDirectoryCreation: false,
        resumeClaudeSessionId: source.agent === 'claude' ? newId : undefined,
        resumeCodexThreadId: source.agent === 'codex' ? newId : undefined, parentSessionId: sessionId,
        forkedFromMessageId: pointId !== null && lineage?.pointId === pointId && validRelayId(lineage.messageId) ?
          lineage.messageId : undefined,
        isSideChat: sideChat ? true : undefined
      };
      const spawned: CheckedAnswer = await this.call(source, 'spawn-happy-session', body, 'spawn');
      if (spawned.kind === 'error') return spawned;
      const type: string = str(spawned.value, 'type');
      if (type === 'requestToApproveDirectoryCreation' && str(spawned.value, 'directory') === source.directory) {
        return branchError('branch_directory_approval', 'spawn', true);
      }
      const newSession: string = str(spawned.value, 'sessionId');
      if (type !== 'success' || !validRelayId(newSession) || newSession === sessionId || newSession === '.' || newSession === '..') {
        return branchError('invalid_branch_response', 'spawn', true);
      }
      try { await this.host.refreshSessions(source); } catch (_e) { /* Broadcast or ordinary sync can still bring it in. */ }
      if (!sameAccount(source, this.host.resolve(sessionId).scope)) return branchError('stale_request', 'spawn');
      return { kind: 'success', sessionId: newSession };
    } finally {
      if (this.pending.get(sessionId) === source) this.pending.delete(sessionId);
    }
  }

  private async call(source: RelayBranchBinding, method: RelayBranchMethod, payload: RelayBranchPayload,
    stage: RelayBranchStage): Promise<CheckedAnswer> {
    const copyCreated: boolean = stage === 'spawn';
    if (!this.isCurrent(source)) {
      return branchError('stale_request', stage, copyCreated && sameAccount(source, this.host.resolve(source.sessionId).scope));
    }
    let reply: RelayBranchRpcReply;
    try { reply = await this.host.machineRpc(source, method, payload); }
    catch (_e) { reply = { kind: 'unconfirmed' }; }
    const after: RelayBranchScope | null = this.host.resolve(source.sessionId).scope;
    if (!sameAccount(source, after)) return branchError('stale_request', stage);
    if (after?.dial !== source.dial || reply.kind === 'unconfirmed') return branchError('branch_unconfirmed', stage, copyCreated);
    if (reply.kind === 'unavailable') return branchError('branch_unsupported', stage, copyCreated);
    if (reply.kind === 'machine_key_required') return branchError('machine_key_required', stage, copyCreated);
    const value: Object | null = reply.value ?? null;
    if (!isRecord(value) || value === null) return branchError('invalid_branch_response', stage, copyCreated);
    const type: string = str(value, 'type');
    const thrown: string = str(value, 'error');
    if (type.length === 0 && thrown === 'Method not found') return branchError('branch_unsupported', stage, copyCreated);
    if (type === 'error' || (type.length === 0 && thrown.length > 0)) {
      const message: string = str(value, 'errorMessage') || (stage === 'spawn' ? str(value, 'message') : '') || thrown;
      return branchError('daemon_refused', stage, copyCreated, message);
    }
    if (thrown.length > 0) return branchError('invalid_branch_response', stage, copyCreated);
    return { kind: 'answer', value };
  }
}
