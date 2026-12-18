// Public boundary for Happy Harmony: native composition injects transport, crypto and storage. No UI or logging dependency.
// A snapshot can be used immediately to draw persisted data and later to update state; all saved data is ciphertext,
// and commands authenticate the account/epoch before committing results. Native runtime status must be validated on device.
import { CryptoPrimitives, HostServices, HostTimer, HttpReply, SocketEvent, SocketTransport } from './Boundaries';
import { AppJson, PortableCrypto } from './PortableCrypto';
import { AuthClient, ParsedLink, ParsedToken, parseLink, tokenSubject } from './AuthClient';
import { backoffDelay, decodeEngineFrame, encodeSocketEvent, EvtOpen, EvtPacket } from './SyncProtocol';
import { parse, jsonObject, strRecord } from './JsonAdapter';
import { parseSessionMetadata, parseAgentState, JsonValue, JsonRecord, own, permissionParams, rpcCall, abortParams, ABORT_REASON, RPC_ACK_TIMEOUT_MS } from '@happy/wire';
import { ChatMessage, CachedAccount, CachedChat, CachedOutbox, CachedSession, ActivityView, NativeCredentials, NativeAccountPersistence, HostAccountAccess, HostKeyStore, DefaultServerUrl } from './NativeAccountAccess';
import { decodeAccountCache } from './CacheDecoder';
import { isRecord, property, str, num, bool, encodeBase64, decodeBase64, readBase64Url } from './host';
import { SecretKeyBackup } from './PortableCrypto';
import { utf8Bytes } from './JsonAdapter';
import { ParsedEndpoint, parseEndpoint } from './ServiceGuards';
import { CliMachine, CliSpawnRequest, CliSpawnResult, RelayMachines, RelayTarget, absoluteProjectPath, validRelayId } from './RelayMachines';
import { RELAY_QUESTION_TOOL, RelayQuestionAnswer, RelayQuestionForm, relayQuestionForm, relayQuestionPermission, sameRelayQuestion, selectRelayQuestions } from './RelayQuestions';
import { CliLifecycleResult, SessionLifecyclePending, isArchived, isCliSession, killDisposition, lifecycleError, mergeSessionPresence } from './SessionLifecycle';
import { RelayChange, RelayFileEntry, RelayFileView, RelayGitStatus, workspaceRelativePath, workspaceEntries, workspacePreview,
  workspaceGitStatus, WorkspaceGitStatus, workspaceGitDiffCommand, windowsWorkspace } from './RelayWorkspace';
import { RelayAttachmentDraft, RelayAttachmentEvent, RelayAttachmentRecord, RelayAttachments, RelayAttachmentScope,
  RelayAttachmentSend, readRelayAttachment, relayAttachmentPolicy } from './RelayAttachments';
import { RelayBranchBinding, RelayBranchErrorCode, RelayBranchHost, RelayBranchMethod, RelayBranchPayload,
  RelayBranchResult, RelayBranchRpcReply, RelayBranchScope, RelayBranchSession, RelayBranchState,
  RelayRewindResult, RelaySessionBranches } from './RelaySessionBranches';
export type { RelayBranchResult, RelayRewindPoint, RelayRewindResult } from './RelaySessionBranches';

export type { CliHarness, CliMachine, CliSpawnRequest, CliSpawnResult } from './RelayMachines';
export type { RelayQuestionAnswer, RelayQuestionForm, RelayQuestionOption, RelayQuestionPrompt } from './RelayQuestions';
export type { CliLifecycleResult, SessionLifecyclePending } from './SessionLifecycle';

export interface ServiceStatus {
  readonly accountId: string; readonly serverUrl: string; readonly saved: boolean; readonly tokenExpired: boolean;
  readonly error: string; readonly connection: string; readonly loaded: boolean; readonly syncReady: boolean;
}
export interface SessionSummary {
  readonly id: string; readonly seq: number; readonly title: string; readonly summary: string; readonly host: string; readonly updatedAt: number;
  readonly active: boolean; readonly metadataVersion: number; readonly metadata: string; readonly agentState: string; readonly agentStateVersion: number; readonly key: string;
  readonly path?: string; readonly homeDir?: string; readonly machineId?: string; readonly harness?: string; readonly createdAt?: number;
  readonly archived?: boolean; readonly lifecyclePending?: SessionLifecyclePending;
  readonly canArchive?: boolean; readonly canShowResume?: boolean; readonly canResume?: boolean; readonly resumeBlock?: string;
  readonly canAttach?: boolean; readonly canBranch?: boolean; readonly parentSessionId?: string;
}
export interface ApprovalView { readonly id: string; readonly tool: string; readonly args: string; readonly status: string }
export interface ParsedApproval { readonly secret: string; readonly token: string }
interface AccountLinkKey { readonly slot: string; readonly secretKey: Uint8Array }
export interface ConversationModel {
  readonly messages: ChatMessage[]; readonly oldestSeq: number; readonly newestSeq: number; readonly hasMoreOlder: boolean; readonly loading: boolean;
}
export interface OutboxView { readonly localId: string; readonly sessionId: string; readonly state: string; readonly text: string; readonly error: string }
export interface ServiceModel {
  readonly version: string; readonly status: ServiceStatus; readonly syncReady: boolean; readonly loading: boolean;
  readonly sessions: SessionSummary[]; readonly messages: ChatMessage[]; readonly conversation: ConversationModel;
  readonly machines: CliMachine[]; readonly machinesReady: boolean;
  readonly outbox: OutboxView[]; readonly activities: ActivityView[]; readonly typing: boolean; readonly error: string;
  readonly approvals: ApprovalView[]; readonly pending: PendingApproval[]; readonly agentState: JsonRecord | null;
  readonly questions: RelayQuestionForm[];
}
export interface PendingApproval { readonly id: string; readonly tool: string; readonly args: string }
export interface RelayReceivedAttachment { name: string; mimeType: string; bytes: Uint8Array }
type OutboxRow = CachedOutbox;
interface MutableChat { messages: ChatMessage[]; hasMoreOlder: boolean; loaded: boolean }
interface SocketAuth { token: string; clientType: string; happyClient: string; appState: string }
interface SocketAppState { state: string }
interface NewMessageContent { type: string; text: string }
interface NewMessageMeta { sentFrom: string; appendSystemPrompt: string }
interface NewMessageRecord { role: string; content: NewMessageContent; meta: NewMessageMeta }
interface OutgoingMessageItem { localId: string; content: string }
interface OutgoingMessageBody { messages: OutgoingMessageItem[] }
interface CliSpawnPayload { type: string; directory: string; approvedNewDirectoryCreation: boolean; agent: string }
interface WorkspacePathRequest { path: string }
interface WorkspaceGitRequest { cwd: string; command: string; timeout: number }
interface CliDirectoryApproval { id: string; request: CliSpawnRequest; wrappedKey: string }
interface CliResumeAvailability { show: boolean; block: string }
interface CliResumeFallback {
  metadata: JsonRecord; metadataVersion: number; agentStateVersion: number; seq: number;
  encryptionKey: string; encryptionVariant: string;
}
interface CliResumePayload { sessionId: string; fallback: CliResumeFallback; fallbackReason: string }
interface LifecycleRpcResult { kind: string; value: Object | null }

export class AppServices {
  private accountLink: AccountLinkKey | null = null;
  // Server origin, in-flight registration and in-flight poll for the current link.
  private accountLinkWork: [string, Promise<string> | null, Promise<boolean> | null] | null = null;
  private transport: HostServices | null = null;
  private auth: AuthClient | null = null;
  private storage: NativeAccountPersistence | null = null;
  private attachments: RelayAttachments | null = null;
  private version: string = '';
  private keys: HostKeyStore | null = null;
  private token: string = '';
  private accountId: string = '';
  private serverUrl: string = DefaultServerUrl;
  private saved: boolean = false;
  private expired: boolean = false;
  private error: string = '';
  private probeStatus: string = '';
  private connection: string = 'disconnected';
  private socket: SocketTransport | null = null;
  private socketDial: number = 0;
  private socketOnline: boolean = false;
  private socketAcknowledged: boolean = false;
  private lastPacket: number = 0;
  private pingWindow: number = 9000;
  private socketPermit: HostTimer | null = null;
  private watchdog: HostTimer | null = null;
  private reconnectAttempt: number = 0;
  private ackSequence: number = 0;
  private acks: Map<number, (args: Object[] | null, timedOut: boolean) => void> = new Map();
  private generation: number = 0;
  private background: boolean = false;
  private networkAvailable: boolean = true;
  private loaded: boolean = false;
  private synced: boolean = false;
  private syncing: Promise<void> | null = null;
  private refreshQueued: boolean = false;
  private readonly relayMachines: RelayMachines = new RelayMachines(
    (id: string, wire: string): Uint8Array | null => this.keys?.unwrap(id, wire) ?? null,
    (key: Uint8Array, wire: string): string | null => this.decryptWith(key, wire));
  private machinesRefreshing: Promise<void> | null = null;
  private cliApproval: CliDirectoryApproval | null = null;
  private cliLaunchCounter: number = 0;
  private cliLaunchPending: boolean = false;
  private lifecycleActions: Map<string, SessionLifecyclePending> = new Map();
  private sessions: Map<string, CachedSession> = new Map();
  private chats: Map<string, MutableChat> = new Map();
  private activities: Map<string, ActivityView> = new Map();
  private outbox: OutboxRow[] = [];
  private selected: string = '';
  private cursor: number = 0;
  private sessionWatermark: number = 0;
  private sessionsFullAt: number = 0;
  private listingDeletes: Set<string> | null = null;
  private listeners: ((value: ServiceModel) => void)[] = [];
  private pendingOutbox: HostTimer | null = null;
  private flushing: boolean = false;
  private opened: Map<string, number> = new Map();
  private persistChain: Promise<void> = Promise.resolve();
  private seenUpdates: Map<string, boolean> = new Map();
  private loadedKeys: Map<string, Uint8Array> = new Map();
  private loadingOlder: boolean = false;
  private openingLatest: boolean = false;
  private titleCache: Map<string, Object[] > = new Map();
  private approvalCache: Map<string, Object[]> = new Map();
  private readonly questionsInFlight: Set<string> = new Set<string>();
  private readonly branches: RelaySessionBranches = new RelaySessionBranches(this.branchHost());

  /** Set an application version string once, then supply platform session credentials and transports. Never logs inputs. */
  initialize(host: HostServices, storage: NativeAccountPersistence, version: string, attachments: RelayAttachments | null = null): void {
    if (this.transport !== null) throw new Error('already_initialized');
    this.transport = host; this.storage = storage; this.version = version; this.auth = new AuthClient(host.http, version);
    this.attachments = attachments;
    this.scheduleWatchdog();
  }
  subscribe(listener: (value: ServiceModel) => void): () => void {
    this.listeners.push(listener);
    return () => { const at: number = this.listeners.indexOf(listener); if (at >= 0) this.listeners.splice(at, 1); };
  }
  reportStartupFailure(): void { this.error = 'secure_storage_unavailable'; this.loaded = true; this.publish(); }
  private timer(callback: () => void, ms: number): HostTimer { if (this.transport === null) throw new Error('not_initialized'); return this.transport.setTimeout(callback, ms); }
  private forget(handle: HostTimer | null): void { if (handle !== null && this.transport !== null) this.transport.clearTimeout(handle); }
  private now(): number { return this.transport === null ? 0 : this.transport.now(); }
  private crypto(): CryptoPrimitives { if (this.transport === null) throw new Error('not_initialized'); return this.transport.crypto; }
  private publish(): void {
    let value: ServiceModel;
    try { value = this.model; }
    catch (_e) {
      this.error = 'invalid_response';
      return;
    }
    for (const listener of this.listeners.slice()) { try { listener(value); } catch (_e) { } }
  }
  get model(): ServiceModel {
    const sessions: SessionSummary[] = []; let approvals: ApprovalView[] = []; const pending: PendingApproval[] = []; let agentState: JsonRecord | null = null;
    this.sessions.forEach((s: CachedSession, id: string) => {
      try {
      let title: string = id; let summary: string = ''; let host: string = '';
      const meta: Object | null = this.metadataFor(s);
      const name: string = str(meta, 'name'); const dir: string = str(meta, 'path');
      if (name.length > 0) title = name;
      else if (dir.length > 0) title = dir.replace(/[\\/]+$/, '').split(/[\\/]/).pop() || dir;
      summary = str(property(meta, 'summary'), 'text'); host = str(meta, 'host');
      const archived: boolean = isArchived(s, meta);
      const lifecyclePending: SessionLifecyclePending = this.lifecycleActions.get(id) ?? '';
      const resume: CliResumeAvailability = this.resumeAvailability(s, meta);
      if (id === this.selected) {
        const state: JsonRecord | null = this.approvalFor(id, s);
        agentState = state;
        const requests: JsonRecord | null = state === null ? null : jRecord(own(state, 'requests'));
        const completed: JsonRecord | null = state === null ? null : jRecord(own(state, 'completedRequests'));
        if (requests !== null) for (const key of Object.keys(requests)) {
          const info: JsonRecord | null = jRecord(own(requests, key));
          if (info !== null && strRecord(info, 'tool') !== RELAY_QUESTION_TOOL) {
            pending.push({ id: key, tool: strRecord(info, 'tool'), args: JSON.stringify(own(info, 'arguments') ?? '') });
          }
        }
        if (completed !== null) for (const key of Object.keys(completed)) {
          const info: JsonRecord | null = jRecord(own(completed, key));
          if (info !== null) approvals.push({ id: key, tool: strRecord(info, 'tool'), args: JSON.stringify(own(info, 'arguments') ?? ''), status: strRecord(info, 'status') });
        }
      }
      sessions.push({ id, seq: s.seq, title, summary, host, updatedAt: s.updatedAt, active: s.active,
        metadataVersion: s.metadataVersion, metadata: s.metadata, agentState: s.agentState ?? '', agentStateVersion: s.agentStateVersion,
        key: s.wrappedKey ?? '', path: dir, homeDir: str(meta, 'homeDir'), machineId: str(meta, 'machineId'),
        harness: str(meta, 'flavor'), createdAt: s.createdAt, archived, lifecyclePending, canArchive: isCliSession(meta) && !archived && lifecyclePending === '',
        canShowResume: resume.show, canResume: resume.show && resume.block.length === 0 && lifecyclePending === '', resumeBlock: resume.block,
        canAttach: this.attachments !== null && !archived && isCliSession(meta) && relayAttachmentPolicy(meta).enabled,
        canBranch: false, parentSessionId: str(meta, 'parentSessionId') });
      } catch (_e) {
        sessions.push({ id, seq: s.seq, title: id, summary: '', host: '', updatedAt: s.updatedAt, active: s.active,
          metadataVersion: s.metadataVersion, metadata: s.metadata, agentState: s.agentState ?? '', agentStateVersion: s.agentStateVersion,
          key: s.wrappedKey ?? '', path: '', homeDir: '', machineId: '', harness: '', createdAt: s.createdAt, archived: !s.active,
          lifecyclePending: '', canArchive: false, canShowResume: false, canResume: false, resumeBlock: '',
          canAttach: false, canBranch: false, parentSessionId: '' });
      }
    });
    sessions.sort((a: SessionSummary, b: SessionSummary) => b.updatedAt - a.updatedAt);
    const show: ChatMessage[] = (this.chats.get(this.selected)?.messages ?? []).slice();
    const outbox: OutboxView[] = this.outbox.map((r: OutboxRow): OutboxView => ({ localId: r.localId, sessionId: r.sessionId, state: r.state, text: this.safePlain(r.sessionId, r.cipher), error: r.error }));
    return {
      version: this.version, loading: this.syncing !== null, syncReady: this.synced && this.connection === 'connected', approvals: approvals, agentState: agentState, pending: pending,
      questions: selectRelayQuestions(agentState, this.selected, this.generation),
      status: { accountId: this.accountId, serverUrl: this.serverUrl, saved: this.saved, tokenExpired: this.expired, error: this.error || this.probeStatus, connection: this.connection, loaded: this.loaded, syncReady: this.synced && this.connection === 'connected' },
      machines: this.relayMachines.list(), machinesReady: this.relayMachines.loaded,
      sessions, messages: this.outbox.filter((r: OutboxRow) => r.sessionId === this.selected).map((r: OutboxRow): ChatMessage => ({ id: 'local:' + r.localId, seq: 0, localId: r.localId, createdAt: r.createdAt, updatedAt: r.createdAt, ciphertext: r.cipher, plain: this.safePlain(r.sessionId, r.cipher), messageId: '', metadata: '' })),
      conversation: { messages: show, oldestSeq: show.length > 0 ? show[0].seq : 0, newestSeq: show.length > 0 ? show[show.length - 1].seq : 0, hasMoreOlder: this.chats.get(this.selected)?.hasMoreOlder ?? false, loading: this.loadingOlder || this.openingLatest || this.opened.has(this.selected) },
      outbox, activities: sessions.map((s: SessionSummary): ActivityView => this.activityFor(s.id)),
      typing: this.activityFor(this.selected).thinking, error: this.error
    };
  }
  private decryptWith(key: Uint8Array | null, wire: string): string | null {
    if (key === null || wire.length === 0) return null; const bytes: Uint8Array | null = PortableCrypto.openPayload(key, wire, this.crypto());
    if (bytes === null) return null;
    try { return AppJson.utf8(bytes); } finally { bytes.fill(0); }
  }
  private safePlain(session: string, cipher: string): string {
    const text: string | null = this.decryptWith(this.loadedKeys.get(session) ?? null, cipher); if (text === null) return '';
    try { parse(text); return text; } catch (_e) { return ''; }
  }
  private sealWith(key: Uint8Array, raw: string): string {
    const bytes: Uint8Array = utf8Bytes(raw);
    try { return PortableCrypto.sealPayload(key, bytes, this.crypto()); } finally { bytes.fill(0); }
  }
  private seal(session: string, raw: string): string {
    const key: Uint8Array | null = this.loadedKeys.get(session) ?? null; if (key === null) throw new Error('session_key_required'); return this.sealWith(key, raw);
  }
  private sessionKey(session: string): Uint8Array {
    const old: Uint8Array | undefined = this.loadedKeys.get(session); if (old !== undefined) return old;
    const row: CachedSession | undefined = this.sessions.get(session); if (row === undefined || row.wrappedKey === null || this.keys === null) throw new Error('session_key_required');
    const key: Uint8Array | null = this.keys.unwrap(session, row.wrappedKey); if (key === null) throw new Error('session_key_required');
    this.loadedKeys.set(session, key); return key;
  }

  /** Probe before persisting. HTTPS is mandatory except local loopback; never accepts URL credentials/queries/paths. */
  async configureServer(raw: string): Promise<boolean> {
    if (this.storage === null || this.auth === null) throw new Error('not_initialized');
    const endpoint: ParsedEndpoint | null = parseEndpoint(raw);
    if (endpoint === null) { this.probeStatus = 'invalid_server'; this.publish(); return false; }
    const gen: number = this.generation;
    const status = await this.auth.probe(endpoint.httpUrl);
    if (gen !== this.generation) throw new Error('stale_request');
    if (status.status !== 'reachable') { this.probeStatus = status.status === 'incompatible' ? 'not_happy_server' : 'server_unreachable'; this.publish(); return false; }
    if (this.token.length > 0 && endpoint.httpUrl !== this.serverUrl) await this.logout();
    await this.storage.saveServer(endpoint.httpUrl);
    this.serverUrl = endpoint.httpUrl; this.probeStatus = ''; this.publish(); return true;
  }
  /** Validate the secret and issue a token, then save both in platform credentials. Never returns the secret. */
  async login(pastedSecret: string): Promise<boolean> {
    if (this.transport === null || this.storage === null || this.auth === null || this.serverUrl.length === 0) throw new Error('server_not_configured');
    const secret: Uint8Array = SecretKeyBackup.normalize(pastedSecret);
    const server: string = this.serverUrl;
    const start: number = this.generation;
    try {
      const parsed: ParsedToken = await this.auth.login(server, secret, this.crypto());
      if (start !== this.generation || server !== this.serverUrl) return false;
      if (parsed.accountId.length === 0) throw new Error('invalid_token');
      if (this.accountId.length > 0 && this.accountId !== parsed.accountId) await this.logout();
      const gen: number = this.generation;
      const keys: HostKeyStore = new HostKeyStore(secret, this.crypto());
      try { await this.storage.saveCredentials(parsed.accountId, server, parsed.token, encodeBase64(secret)); }
      catch (_e) { keys.clear(); throw new Error('secure_storage_unavailable'); }
      if (gen !== this.generation || server !== this.serverUrl) { keys.clear(); return false; }
      this.dropSocket();
      this.keys?.clear(); this.keys = keys;
      this.token = parsed.token; this.accountId = parsed.accountId;
      this.saved = true; this.expired = false; this.error = '';
      if (!this.loaded) await this.loadCached();
      if (gen !== this.generation) return false;
      this.connect(gen); this.scheduleSync(); this.publish(); return true;
    } finally { secret.fill(0); }
  }
  /** Returns the pending account secret for explicit backup; throws when it is unavailable or already cleared. */
  backupSecret(): string { const value: Uint8Array | null = this.keys?.secretSnapshotForApproval() ?? null; if (value === null) throw new Error('login_required'); try { return SecretKeyBackup.format(value); } finally { value.fill(0); } }
  /** One-time export: memory only, no automatic storage. UI must ask the user to back it up securely. */
  async createAccount(): Promise<string> {
    if (this.transport === null) throw new Error('not_initialized');
    const secret: Uint8Array = this.crypto().random(32); if (secret.length !== 32) throw new Error('crypto_primitives');
    try {
      const formatted: string = SecretKeyBackup.format(secret);
      if (!(await this.login(formatted))) throw new Error('authentication_failed');
      return formatted;
    } finally { secret.fill(0); }
  }
  async loginWithServer(raw: string, pasted: string): Promise<boolean> {
    if (!(await this.configureServer(raw))) return false; return this.login(pasted);
  }

  async resume(): Promise<void> {
    if (this.transport === null || this.storage === null || this.auth === null) throw new Error('not_initialized');
    const gen: number = this.generation;
    const config: string | null = await this.storage.loadServer();
    const c: NativeCredentials | null = await this.storage.loadCredentials();
    if (gen !== this.generation) return;
    this.serverUrl = parseEndpoint(config ?? DefaultServerUrl)?.httpUrl ?? DefaultServerUrl;
    if (c === null) { this.loaded = true; this.publish(); return; }
    const secret: Uint8Array | null = decodeBase64(c.secret);
    try {
      if (secret === null || secret.length !== 32 || c.serverUrl !== this.serverUrl ||
        c.accountId.length === 0 || tokenSubject(c.token) !== c.accountId) throw new Error('invalid_credentials');
      this.keys = new HostKeyStore(secret, this.crypto());
      this.token = c.token; this.accountId = c.accountId; this.saved = true; this.expired = false;
    } finally { secret?.fill(0); }
    await this.loadCached();
    if (gen !== this.generation) return;
    this.connect(gen); this.scheduleSync(); this.publish();
  }
  private async loadCached(): Promise<void> {
    if (this.storage === null) return; const gen: number = this.generation;
    let state: CachedAccount | null = null;
    try {
      const cached: CachedAccount | null = await this.storage.loadCache(this.accountId);
      if (cached !== null) state = decodeAccountCache(cached);
    } catch (_e) { /* A damaged cache does not invalidate authenticated credentials. */ }
    if (gen !== this.generation) return;
    this.loaded = true;
    if (state === null || state.accountId !== this.accountId) return;
    this.sessions.clear(); this.chats.clear(); this.activities.clear(); this.outbox = []; this.loadedKeys.clear(); this.titleCache.clear(); this.cursor = state.lastSeq;
    this.sessionWatermark = state.sessionsUpdatedAt ?? 0;
    this.sessionsFullAt = state.sessionsFullAt ?? 0;
    for (const row of state.sessions) {
      if (row.wrappedKey === null) continue;
      try { this.sessionKeyFor(row.id, row.wrappedKey); this.sessions.set(row.id, row); } catch (_e) {}
    }
    for (const row of state.chats) {
      if (!this.sessions.has(row.sessionId)) continue;
      this.chats.set(row.sessionId, { messages: [], hasMoreOlder: row.hasMoreOlder, loaded: row.loaded });
      this.storeMessages(row.sessionId, row.messages, row.loaded);
    }
    for (const row of state.outbox) {
      if (row.state === 'sending') row.state = 'queued';
      if (this.sessions.has(row.sessionId)) this.outbox.push(row);
    }
    this.publish();
  }
  private persist(enqueue: OutboxRow[] = []): Promise<void> {
    if (this.storage === null || this.accountId.length === 0) return Promise.resolve(); const gen: number = this.generation; const storage: NativeAccountPersistence = this.storage; const account: string = this.accountId;
    this.persistChain = this.persistChain.catch((_e: Error) => { }).then(async (): Promise<void> => {
      if (gen !== this.generation) return;
      if (enqueue.some((row: OutboxRow): boolean => !this.sessions.has(row.sessionId))) throw new Error('stale_request');
      const state: CachedAccount = { version: 1, accountId: account, lastSeq: this.cursor,
      sessionsUpdatedAt: this.sessionWatermark, sessionsFullAt: this.sessionsFullAt,
      sessions: Array.from(this.sessions.values()).map((row: CachedSession): CachedSession => ({
        id: row.id, seq: row.seq, metadataVersion: row.metadataVersion, agentStateVersion: row.agentStateVersion,
        updatedAt: row.updatedAt, createdAt: row.createdAt, active: row.active, activeAt: row.activeAt, metadata: row.metadata,
        agentState: row.agentState, wrappedKey: row.wrappedKey, archiveAcceptedAt: row.archiveAcceptedAt
      })),
      chats: Array.from(this.chats.entries()).map((entry: [string, MutableChat]): CachedChat => ({
        sessionId: entry[0], messages: entry[1].messages.map((row: ChatMessage): ChatMessage => ({
          id: row.id, seq: row.seq, localId: row.localId, createdAt: row.createdAt, updatedAt: row.updatedAt,
          ciphertext: row.ciphertext, plain: '', messageId: '', metadata: ''
        })), hasMoreOlder: entry[1].hasMoreOlder, loaded: entry[1].loaded
      })),
      activity: [],
      outbox: this.outbox.concat(enqueue).map((row: OutboxRow): OutboxRow => ({
        localId: row.localId, original: row.original, sessionId: row.sessionId, cipher: row.cipher, state: row.state,
        attempts: row.attempts, nextAt: row.nextAt, error: row.error, createdAt: row.createdAt,
        serverId: row.serverId, serverSeq: row.serverSeq
      })) };
      await storage.saveCache(account, state);
      if (gen === this.generation) {
        for (const row of enqueue) if (this.sessions.has(row.sessionId)) this.outbox.push(row);
      }
    });
    this.persistChain.catch((_e: Error): void => {
      if (gen === this.generation) { this.error = 'secure_storage_unavailable'; this.publish(); }
    });
    return this.persistChain;
  }
  private dropSocket(): void {
    this.socketDial++; this.forget(this.socketPermit); this.socketPermit = null;
    const old: SocketTransport | null = this.socket; this.socket = null; this.socketOnline = false; this.socketAcknowledged = false;
    this.relayMachines.disconnect(); this.machinesRefreshing = null; this.cliApproval = null; this.cliLaunchPending = false;
    if (old !== null) { try { old.close(); } catch (_e) { } }
    for (const done of Array.from(this.acks.values())) done(null, false); this.acks.clear();
  }
  private connect(gen: number): void {
    if (gen !== this.generation || this.transport === null || this.token.length === 0 || this.expired || !this.networkAvailable || this.socket !== null) return;
    const endpoint: ParsedEndpoint | null = parseEndpoint(this.serverUrl);
    if (endpoint === null) { this.connection = 'disconnected'; this.error = 'invalid_server'; this.publish(); return; }
    const dial: number = ++this.socketDial; const headers: Map<string, string> = new Map(); headers.set('X-Happy-Client', 'harmony/' + this.version);
    this.connection = this.reconnectAttempt > 0 ? 'reconnecting' : 'connecting';
    this.socketAcknowledged = false; this.lastPacket = this.now(); this.pingWindow = 15000; this.publish();
    try {
      const socket: SocketTransport = this.transport.ws.connect(endpoint.socketUrl, headers); this.socket = socket;
      socket.onEvent((event: SocketEvent) => this.socketEvent(gen, dial, event));
    } catch (_e) { this.dropSocket(); this.offline(gen, true); }
  }
  private socketEvent(gen: number, dial: number, event: SocketEvent): void {
    if (gen !== this.generation || dial !== this.socketDial || this.socket === null) return;
    if (event.kind === 'closed') {
      if (event.code === 4001) this.expireLogin();
      else this.offline(gen, true);
      return;
    }
    if (event.kind !== 'text') return;
    try {
      const frame = decodeEngineFrame(event.data, (text: string): Object | null => parse(text) as Object | null); if (frame === null) return;
      if (frame.kind === 'open') {
        if (this.socketAcknowledged) return;
        const open: EvtOpen = frame as EvtOpen; this.pingWindow = open.pingInterval + open.pingTimeout; this.socketAcknowledged = true;
        this.lastPacket = this.now();
        const auth: SocketAuth = { token: this.token, clientType: 'user-scoped', happyClient: 'harmony/' + this.version, appState: this.background ? 'background' : 'active' };
        this.socket?.send('40' + JSON.stringify(auth)); return;
      }
      if (frame.kind === 'disconnect') { this.offline(gen, true); return; }
      if (!this.socketAcknowledged) return;
      const packet: EvtPacket = frame as EvtPacket;
      if (packet.kind === 'ping') {
        this.lastPacket = this.now();
        this.socket?.send('3' + packet.name);
      } else if (packet.kind === 'connect' && !this.socketOnline) {
        this.socketOnline = true; this.connection = 'connected'; this.reconnectAttempt = 0; this.publish();
        this.sendAppState();
        this.refreshMachinesInBackground();
        this.scheduleSync(); this.flushOutbox();
      } else if (packet.kind === 'ack' && this.socketOnline) { const done: ((args: Object[] | null, timedOut: boolean) => void) | undefined = this.acks.get(packet.ackId); if (done !== undefined) { this.acks.delete(packet.ackId); done(packet.args, false); } }
      else if (packet.kind === 'event' && this.socketOnline && packet.args.length > 0) this.onSocketEvent(packet.name, packet.args[0]);
      else if (packet.kind === 'error') {
        if (str(packet.payload, 'message') === 'Invalid authentication token' ||
          num(property(packet.payload, 'data'), 'code') === 401) this.expireLogin();
        else this.offline(gen, true);
      }
    } catch (_e) { }
  }
  private offline(gen: number, retry: boolean): void {
    if (gen !== this.generation) return; this.dropSocket();
    if (!retry || !this.networkAvailable || this.token.length === 0 || this.expired) { this.connection = 'disconnected'; this.publish(); return; }
    this.connection = 'reconnecting'; this.reconnectAttempt++; const attempt: number = this.reconnectAttempt;
    const delay: number = backoffDelay(attempt, this.transport === null ? 0.5 : this.transport.random());
    this.socketPermit = this.timer(() => { this.socketPermit = null; if (gen === this.generation) this.connect(gen); }, delay); this.publish();
  }
  private expireLogin(): void {
    this.expired = true; this.error = 'login_required'; this.dropSocket();
    this.connection = 'disconnected'; this.publish();
  }
  private onSocketEvent(name: string, payload: Object): void {
    if (name === 'update') { if (!this.acceptUpdate(payload)) { this.scheduleSync(); } this.publish(); }
    else if (name === 'ephemeral') {
      const data: Object = payload; const account: HostAccountAccess = this.requireAccount(); if (!account.parseActivity(data)) return;
      if (str(data, 'type') === 'activity') {
        const id: string = str(data, 'id'); const a: ActivityView = { id, active: bool(data, 'active'), activeAt: num(data, 'activeAt'), thinking: bool(data, 'thinking') };
        const row: CachedSession | undefined = this.sessions.get(id);
        const old: ActivityView | undefined = this.activities.get(id);
        if (row === undefined) {
          if (old === undefined || a.activeAt > old.activeAt || (a.activeAt === old.activeAt && (old.active || !a.active))) this.activities.set(id, a);
        } else {
          const wasActive: boolean = row.active;
          const acceptedAt: number | undefined = row.archiveAcceptedAt;
          if (!mergeSessionPresence(row, a)) return;
          this.activities.set(id, a);
          if (wasActive !== row.active || acceptedAt !== row.archiveAcceptedAt) this.persist();
        }
        this.publish();
      } else if (str(data, 'type') === 'machine-activity') {
        if (this.relayMachines.accept('machine-activity', data, 0)) this.publish();
        else if (!this.relayMachines.loaded) this.refreshMachinesInBackground();
      }
    }
  }
  private requireAccount(): HostAccountAccess { if (this.transport === null) throw new Error('not_initialized'); return new HostAccountAccess(); }
  private acceptUpdate(payload: Object | null): boolean {
    if (payload === null || !this.requireAccount().parseUpdateRoot(payload)) return false;
    const id: string = str(payload, 'id'); const seq: number = num(payload, 'seq'); if (id.length === 0 || !Number.isSafeInteger(seq) || seq <= 0) return false;
    if (this.seenUpdates.has(id)) return true;
    const body: Object | null = property(payload, 'body'); if (body === null || !isRecord(body)) return false; const kind: string = str(body, 't');
    if (kind === 'delete-session') {
      const sid: string = str(body, 'sid');
      this.listingDeletes?.add(sid);
      this.forgetSession(sid);
    } else if (kind === 'new-message') {
      const sid: string = str(body, 'sid'); const message: Object | null = property(body, 'message'); const account: HostAccountAccess = this.requireAccount();
      if (message === null || !account.parseMessage(message)) return false;
      const msg: ChatMessage = this.messageFrom(message);
      const chat: MutableChat | undefined = this.chats.get(sid);
      if (chat?.loaded === true && !this.openingLatest &&
        msg.seq <= (chat.messages[chat.messages.length - 1]?.seq ?? 0) + 1) {
        if (sid === this.selected) this.decryptRows(sid, [msg]);
        this.storeMessages(sid, [msg], true);
      } else if (sid === this.selected || this.outbox.some((row: OutboxRow) => row.sessionId === sid)) {
        this.scheduleSync();
      }
    } else if (kind === 'new-session') {
      if (property(body, 'dataEncryptionKey') === null) return true;
      const session: CachedSession | null = this.toSession(body); if (session === null) return false;
      this.mergeSession(session);
    } else if (kind === 'update-session') {
      const sid: string = str(body, 'id'); const existing: CachedSession | undefined = this.sessions.get(sid);
      if (existing === undefined) return false;
      this.updateSession(existing, body);
    } else if (kind === 'new-machine' || kind === 'update-machine' || kind === 'delete-machine') {
      if (!this.relayMachines.accept(kind, body, num(payload, 'createdAt', -1))) this.refreshMachinesInBackground();
      if (kind === 'delete-machine' && this.cliApproval?.request.machineId === str(body, 'machineId')) this.cliApproval = null;
    }
    else { this.seenUpdates.delete(id); return false; }
    this.seenUpdates.set(id, true); this.cursor = Math.max(this.cursor, seq);
    if (this.seenUpdates.size > 1024) this.seenUpdates.delete(Array.from(this.seenUpdates.keys())[0]);
    this.persist(); return true;
  }
  private loadMetadata(session: CachedSession): void {
    const plain: string | null = this.decryptWith(this.loadedKeys.get(session.id) ?? null, session.metadata);
    if (plain !== null) { try { this.titleCache.set(session.id, [parseSessionMetadata(parse(plain))]); } catch (_e) { } }
  }
  private metadataFor(row: CachedSession): Object | null {
    if (!this.titleCache.has(row.id)) this.loadMetadata(row);
    return this.titleCache.get(row.id)?.[0] ?? null;
  }
  private activityFor(id: string): ActivityView {
    const row: CachedSession | undefined = this.sessions.get(id);
    const live: ActivityView | undefined = this.activities.get(id);
    if (row !== undefined && live !== undefined && live.activeAt === row.activeAt && live.active === row.active) return live;
    return { id, active: row?.active ?? false, activeAt: row?.activeAt ?? 0, thinking: false };
  }
  private approvalFor(sessionId: string, row: CachedSession): JsonRecord | null {
    const cached: Object[] | undefined = this.approvalCache.get(sessionId);
    if (cached !== undefined && cached[0] === (row.agentState ?? '')) return cached.length > 1 ? cached[1] as JsonRecord : null;
    let state: JsonRecord | null = null;
    const plain: string | null = this.decryptWith(this.loadedKeys.get(sessionId) ?? null, row.agentState ?? '');
    if (plain !== null && plain !== 'null') {
      try { state = jsonObject(parseAgentState(parse(plain))); } catch (_e) { state = null; }
    }
    this.approvalCache.set(sessionId, state === null ? [row.agentState ?? ''] : [row.agentState ?? '', state]);
    return state;
  }
  private updateSession(row: CachedSession, incoming: Object): void {
    const meta: Object | null = property(incoming, 'metadata'); const version: number = num(meta, 'version', -1); if (version > row.metadataVersion && typeof property(meta, 'value') === 'string') { row.metadata = str(meta, 'value'); row.metadataVersion = version; this.titleCache.delete(row.id); }
    const state: Object | null = property(incoming, 'agentState'); const sv: number = num(state, 'version', -1);
    if (state !== null && Number.isFinite(sv) && sv >= row.agentStateVersion && (typeof property(state, 'value') === 'string' || property(state, 'value') === null)) { const value: Object | null = property(state, 'value'); row.agentState = typeof value === 'string' ? value : null; row.agentStateVersion = sv; }
    this.loadMetadata(row);
  }
  private mergeSession(row: CachedSession): void {
    const old: CachedSession | undefined = this.sessions.get(row.id);
    if (old !== undefined) {
      if (old.metadataVersion > row.metadataVersion) { row.metadataVersion = old.metadataVersion; row.metadata = old.metadata; }
      if (old.agentStateVersion > row.agentStateVersion) { row.agentStateVersion = old.agentStateVersion; row.agentState = old.agentState; }
      const listingPresence: ActivityView = { id: row.id, activeAt: row.activeAt, active: row.active, thinking: false };
      row.activeAt = old.activeAt; row.active = old.active; row.archiveAcceptedAt = old.archiveAcceptedAt;
      row.createdAt = row.createdAt ?? old.createdAt;
      mergeSessionPresence(row, listingPresence);
      row.seq = Math.max(row.seq, old.seq); row.updatedAt = Math.max(row.updatedAt, old.updatedAt);
    }
    const live: ActivityView | undefined = this.activities.get(row.id);
    if (live !== undefined) mergeSessionPresence(row, live);
    this.sessions.set(row.id, row);
    this.titleCache.delete(row.id); this.approvalCache.delete(row.id); this.loadMetadata(row);
  }
  private forgetSession(sid: string): void {
    this.sessions.delete(sid); this.chats.delete(sid); this.activities.delete(sid);
    this.loadedKeys.get(sid)?.fill(0); this.loadedKeys.delete(sid);
    this.titleCache.delete(sid); this.approvalCache.delete(sid);
    this.outbox = this.outbox.filter((row: OutboxRow) => row.sessionId !== sid);
    if (sid === this.selected) this.selected = '';
  }
  private toSession(item: Object): CachedSession | null {
    if (!this.requireAccount().parseSession(item)) return null;
    const id: string = str(item, 'id'); const wrapped: Object | null = property(item, 'dataEncryptionKey');
    if (id.length === 0 || typeof wrapped !== 'string' || (wrapped as string).length === 0) return null;
    const key: string = wrapped as string;
    if (this.sessions.get(id)?.wrappedKey !== key || !this.loadedKeys.has(id)) {
      try { this.sessionKeyFor(id, key); } catch (_e) { return null; }
    }
    const createdAt: number = num(item, 'createdAt');
    return { id, seq: num(item, 'seq'), metadataVersion: num(item, 'metadataVersion'), agentStateVersion: num(item, 'agentStateVersion'), updatedAt: num(item, 'updatedAt'), createdAt: createdAt > 0 ? createdAt : undefined, active: bool(item, 'active'), activeAt: num(item, 'activeAt'), metadata: str(item, 'metadata'), agentState: typeof property(item, 'agentState') === 'string' ? str(item, 'agentState') : null, wrappedKey: key };
  }
  private sessionKeyFor(id: string, wrapped: string): Uint8Array {
    if (this.keys === null) throw new Error('login_required'); const key: Uint8Array | null = this.keys.unwrap(id, wrapped); if (key === null) throw new Error('session_key_required');
    this.loadedKeys.get(id)?.fill(0); this.loadedKeys.set(id, key); return key;
  }
  private messageFrom(value: Object): ChatMessage {
    const content: Object | null = property(value, 'content'); const local: Object | null = property(value, 'localId');
    return { id: str(value, 'id'), seq: num(value, 'seq'), localId: typeof local === 'string' ? local as string : '', createdAt: num(value, 'createdAt'), updatedAt: num(value, 'updatedAt'), ciphertext: str(content, 'c'), plain: '', messageId: '', metadata: '' };
  }
  private decryptRows(session: string, rows: ChatMessage[]): void {
    const key: Uint8Array | undefined = this.loadedKeys.get(session); if (key === undefined) return;
    for (const row of rows) {
      if (row.plain.length > 0) continue;
      const plain: string | null = this.decryptWith(key, row.ciphertext); if (plain === null) continue;
      try { const root: JsonRecord | null = jRecord(parse(plain));
        if (root !== null && strRecord(root, 'role') !== 'session') {
          const metadata: JsonRecord | null = jRecord(own(root, 'meta'));
          const event: JsonRecord | null = metadata === null ? null : jRecord(own(metadata, 'event'));
          if (event !== null) {
            const child: JsonRecord | null = jRecord(own(event, 'metadata'));
            if (child !== null) { row.metadata = strRecord(child, 'value'); row.messageId = strRecord(event, 'id'); }
          }
        }
      } catch (_e) { continue; } row.plain = plain;
    }
  }
  private storeMessages(sid: string, incoming: ChatMessage[], load: boolean): void {
    const chat: MutableChat = this.chat(sid);
    const ids: Map<string, ChatMessage> = new Map<string, ChatMessage>();
    for (const row of chat.messages) ids.set(row.id, row);
    for (const row of incoming) {
      const old: ChatMessage | undefined = ids.get(row.id);
      if (old === undefined || row.updatedAt > old.updatedAt || (row.updatedAt === old.updatedAt && old.plain.length === 0)) ids.set(row.id, row);
      if (row.localId.length > 0) this.outbox = this.outbox.filter((entry: OutboxRow) => entry.sessionId !== sid || entry.localId !== row.localId);
    }
    chat.messages = Array.from(ids.values()).sort((a: ChatMessage, b: ChatMessage) => a.seq - b.seq || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)); if (load) chat.loaded = true;
    this.chats.set(sid, chat);
  }
  private chat(sid: string): MutableChat {
    const existing: MutableChat | undefined = this.chats.get(sid);
    if (existing !== undefined) return existing;
    const chat: MutableChat = { messages: [], hasMoreOlder: true, loaded: false };
    this.chats.set(sid, chat);
    return chat;
  }
  private async http(method: string, path: string, body?: Object, timeoutMs: number = 15000, allowArray: boolean = false): Promise<Object | null> {
    if (this.transport === null) throw new Error('not_initialized'); const gen: number = this.generation;
    const headers: Map<string, string> = new Map(); headers.set('X-Happy-Client', 'harmony/' + this.version); headers.set('Accept', 'application/json');
    if (body !== undefined) headers.set('Content-Type', 'application/json'); if (this.token.length > 0) headers.set('Authorization', 'Bearer ' + this.token);
    let response: HttpReply; try { response = await this.transport.http.request(method, this.serverUrl + path, headers, body === undefined ? undefined : JSON.stringify(body), timeoutMs); }
    catch (_e) { throw new Error('server_unreachable'); }
    if (gen !== this.generation) throw new Error('stale_request');
    if (response.status === 401) { this.expireLogin(); throw new Error('login_required'); }
    if (response.status < 200 || response.status >= 300 || response.body.length > 8388608) throw new Error(response.status === 404 ? 'not_found' : response.status === 429 ? 'rate_limited' : 'server_rejected');
    return allowArray ? parse(response.body) as Object | null : AppJson.parse(response.body);
  }

  /** Refreshes the authenticated machine listing, independently of session/draft/history sync. */
  async refreshMachines(): Promise<void> {
    if (!this.saved || this.expired || this.keys === null) throw new Error('login_required');
    if (!this.socketOnline || !this.networkAvailable) throw new Error('network_unavailable');
    if (this.machinesRefreshing !== null) return this.machinesRefreshing;
    const dial: number = this.socketDial;
    this.relayMachines.beginSnapshot();
    const refresh: Promise<void> = this.http('GET', '/v1/machines', undefined, 15000, true).then((answer: Object | null): void => {
      if (dial !== this.socketDial) throw new Error('stale_request');
      if (!this.relayMachines.applySnapshot(answer)) throw new Error('invalid_response');
    }).finally((): void => {
      if (dial === this.socketDial) {
        this.relayMachines.cancelSnapshot(); this.machinesRefreshing = null; this.publish();
      }
    });
    this.machinesRefreshing = refresh;
    return refresh;
  }
  private refreshMachinesInBackground(): void {
    this.refreshMachines().catch((_e: Error): void => { /* The picker can retry without failing session sync. */ });
  }
  private scheduleSync(): void {
    if (!this.saved || this.expired || !this.networkAvailable) return; if (this.syncing !== null) { this.refreshQueued = true; return; } const gen: number = this.generation;
    const run: Promise<void> = this.cycle(gen).catch((e: Error) => { this.onFailure(e); }).then(async (): Promise<void> => {
      if (gen !== this.generation) return; await this.persistChain.catch((_e: Error) => { }); if (gen !== this.generation) return; this.syncing = null;
      if (this.refreshQueued && this.networkAvailable) this.scheduleSync(); else this.publish();
    });
    this.syncing = run;
  }
  private async cycle(gen: number): Promise<void> {
    this.refreshQueued = false; this.publish();
    try {
      await this.syncSessions(gen); if (gen !== this.generation) return;
      const catchup: Set<string> = new Set<string>();
      if (this.selected.length > 0) catchup.add(this.selected);
      for (const pending of this.outbox) if (pending.state === 'sent') catchup.add(pending.sessionId);
      for (const sid of catchup) { await this.syncMessages(sid, gen, false); if (gen !== this.generation) return; }
      if (this.error !== 'secure_storage_unavailable') this.error = '';
      this.loaded = true; this.synced = true; this.publish(); this.flushOutbox();
    } catch (e) { if (gen === this.generation && e instanceof Error) this.onFailure(e); }
  }
  private onFailure(error: Object): void {
    const message: string = error instanceof Error ? error.message : 'server_rejected';
    if (message !== 'stale_request') { this.error = message; this.publish(); }
  }
  private async syncSessions(gen: number): Promise<void> {
    // Delta listings have no deletion tombstones. Reconcile only after a complete full listing;
    // the initial snapshot excludes sessions which arrive over the socket during pagination.
    const started: number = this.now();
    // An empty local list cannot be repaired by a delta listing: the watermark may
    // already be current while cached rows failed to restore or never arrived.
    const full: boolean = this.sessions.size === 0 || this.sessionsFullAt === 0 || started < this.sessionsFullAt ||
      started - this.sessionsFullAt >= 86400000;
    const missing: Set<string> = new Set<string>();
    if (full) for (const id of this.sessions.keys()) missing.add(id);
    const deleted: Set<string> = new Set<string>();
    this.listingDeletes = deleted;
    let newest: number = this.sessionWatermark;
    let next: string = '';
    try {
      for (let i: number = 0; i < 64; i++) {
        const path: string = '/v2/sessions?limit=100' + (!full && this.sessionWatermark > 1 ? '&changedSince=' + (this.sessionWatermark - 1) : '') +
          (next.length > 0 ? '&cursor=' + encodeURIComponent(next) : '');
        const data: Object | null = await this.http('GET', path);
        if (gen !== this.generation) return;
        const items: Object[] = rawArray(data, 'sessions', 100);
        const hasNext: Object | null = property(data, 'hasNext');
        if (typeof hasNext !== 'boolean') throw new Error('invalid_response');
        for (const item of items) {
          if (!this.requireAccount().parseSession(item)) throw new Error('invalid_response');
          const id: string = str(item, 'id');
          newest = Math.max(newest, num(item, 'updatedAt'));
          missing.delete(id);
          if (deleted.has(id)) continue;
          const row: CachedSession | null = this.toSession(item);
          if (row !== null) this.mergeSession(row);
        }
        if (!hasNext) {
          if (full) {
            for (const id of missing) this.forgetSession(id);
            this.sessionsFullAt = started;
          }
          this.sessionWatermark = newest;
          this.persist();
          return;
        }
        const nextCursor: string = str(data, 'nextCursor');
        if (nextCursor.length === 0 || nextCursor === next) throw new Error('invalid_response');
        next = nextCursor;
      }
      throw new Error('invalid_response');
    } finally {
      if (this.listingDeletes === deleted) this.listingDeletes = null;
    }
  }
  private async syncMessages(sid: string, gen: number, older: boolean): Promise<void> {
    if (gen !== this.generation || this.token.length === 0 || this.saved === false) return;
    try { this.sessionKey(sid); } catch (_e) { return; }
    const chat: MutableChat = this.chat(sid);
    if (this.loadingOlder || this.openingLatest || (older && (!chat.loaded || !chat.hasMoreOlder))) return;
    if (older) this.loadingOlder = true; else this.openingLatest = true; this.publish();
    try {
      for (let i: number = 0; i < 64; i++) {
        if (gen !== this.generation || !this.networkAvailable) return;
        const current: MutableChat | undefined = this.chats.get(sid);
        if (current === undefined || !this.sessions.has(sid)) return;
        const cursor: number = current.messages[0]?.seq ?? 0;
        const newest: number = current.messages[current.messages.length - 1]?.seq ?? 0;
        if (older && cursor <= 1) { current.hasMoreOlder = false; break; }
        const backward: boolean = older || !current.loaded;
        const path: string = '/v3/sessions/' + encodeURIComponent(sid) + '/messages?' +
          (backward ? 'before_seq=' + (older ? cursor : 2147483647) : 'after_seq=' + newest) + '&limit=100';
        const answer: Object | null = await this.http('GET', path); if (gen !== this.generation || !this.sessions.has(sid)) return;
        const list: Object[] = rawArray(answer, 'messages', 100); const more: boolean = bool(answer, 'hasMore');
        const rows: ChatMessage[] = []; for (const item of list) { if (this.requireAccount().parseMessage(item)) rows.push(this.messageFrom(item)); }
        if (sid === this.selected) this.decryptRows(sid, rows);
        this.storeMessages(sid, rows, true);
        if (backward) current.hasMoreOlder = more && rows.length > 0;
        if (older || (!backward && (!more || rows.length === 0 || current.messages[current.messages.length - 1].seq <= newest))) break;
      }
      this.persist();
    } catch (e) {
      if (gen !== this.generation) return;
      if (e instanceof Error && e.message === 'not_found') { this.forgetSession(sid); this.persist(); }
      else if (e instanceof Error) throw e;
      else throw new Error('invalid_response');
    } finally { if (gen === this.generation) { if (older) this.loadingOlder = false; else this.openingLatest = false; this.publish(); } }
  }
  async syncNow(): Promise<void> {
    if (!this.saved) throw new Error('login_required'); if (!this.networkAvailable) throw new Error('network_unavailable');
    if (this.syncing === null) this.scheduleSync(); else { this.refreshQueued = true; }
    while (this.syncing !== null) { const job: Promise<void> = this.syncing; await job; if (this.refreshQueued && this.networkAvailable) this.scheduleSync(); }
    if (this.error.length > 0) throw new Error(this.error);
  }
  /** Loads oldest history by seq; reconnect always refreshes only the forward cursor and newest gaps. */
  async loadOlder(): Promise<void> {
    const sid: string = this.selected; if (sid.length === 0 || !this.networkAvailable) return;
    try { await this.syncMessages(sid, this.generation, true); } catch (e) { if (e instanceof Error) this.onFailure(e); }
  }
  async openSession(sessionId: string): Promise<void> {
    if (!this.sessions.has(sessionId)) throw new Error('session_not_found'); this.selected = sessionId; this.publish();
    const gen: number = this.generation; const chat: MutableChat | undefined = this.chats.get(sessionId);
    if (chat !== undefined) { this.decryptRows(sessionId, chat.messages); this.publish(); }
    if (this.opened.has(sessionId)) return; if (!this.networkAvailable || !this.saved) return;
    this.opened.set(sessionId, gen); this.publish();
    try {
      if (this.syncing !== null) await this.syncing;
      await this.syncMessages(sessionId, gen, false); if (gen !== this.generation) return;
    } catch (e) { if (gen === this.generation && e instanceof Error) this.onFailure(e); } finally { if (gen === this.generation) { this.opened.delete(sessionId); this.publish(); } }
  }
  closeSession(): void { this.selected = ''; this.publish(); }
  /** Queues ciphertext before network I/O; retries retain the exact encrypted body and localId. */
  async send(text: string): Promise<string> {
    if (text.trim().length === 0) throw new Error('empty_message');
    if (!this.saved || this.expired) throw new Error('login_required');
    const sid: string = this.selected;
    if (!this.sessions.has(sid)) throw new Error('session_not_found');
    return await this.queueRelaySend(sid, text, [], this.sessionKey(sid));
  }

  async sendAttachments(text: string, drafts: RelayAttachmentDraft[]): Promise<RelayAttachmentSend> {
    const attachments: RelayAttachments | null = this.attachments;
    if (attachments === null) throw new Error('attachment_unavailable');
    const sid: string = this.selected;
    const scope: RelayAttachmentScope = this.attachmentScope(sid, true);
    const meta: Object | null = this.metadataFor(this.sessions.get(sid) as CachedSession);
    const prepared: RelayAttachmentSend = await attachments.prepare(scope, meta, text, drafts);
    if (!scope.isCurrent()) throw new Error('stale_request');
    if (prepared.send) await this.queueRelaySend(sid, text, prepared.records, scope.dataKey);
    return prepared;
  }

  async receiveAttachment(messageId: string): Promise<RelayReceivedAttachment> {
    const attachments: RelayAttachments | null = this.attachments;
    if (attachments === null) throw new Error('attachment_unavailable');
    const sid: string = this.selected;
    const scope: RelayAttachmentScope = this.attachmentScope(sid, false);
    const row: ChatMessage | undefined = this.chats.get(sid)?.messages.find((message: ChatMessage): boolean => message.id === messageId);
    let file: RelayAttachmentEvent | null = null;
    if (row !== undefined && row.plain.length > 0) {
      try { file = readRelayAttachment(parse(row.plain) as Object | null); } catch (_error) {}
    }
    if (file === null || !/^image\/[a-z0-9][a-z0-9.+-]{0,62}$/.test(file.mimeType ?? '')) {
      throw new Error('attachment_unavailable');
    }
    const bytes: Uint8Array = await attachments.download(scope, file.ref);
    if (!scope.isCurrent() || bytes.length !== file.size) {
      bytes.fill(0);
      throw new Error('attachment_download_failed');
    }
    return { name: file.name, mimeType: file.mimeType ?? 'image/jpeg', bytes };
  }

  private attachmentScope(sid: string, sending: boolean): RelayAttachmentScope {
    if (!this.saved || this.expired) throw new Error('login_required');
    if (!this.networkAvailable) throw new Error('network_unavailable');
    const row: CachedSession | undefined = this.sessions.get(sid);
    if (row === undefined) throw new Error('session_not_found');
    const generation: number = this.generation;
    const key: Uint8Array = this.sessionKey(sid);
    const version: number = row.metadataVersion;
    return { serverUrl: this.serverUrl, token: this.token, sessionId: sid, dataKey: key,
      isCurrent: (): boolean => {
        const current: CachedSession | undefined = this.sessions.get(sid);
        return generation === this.generation && sid === this.selected && !this.expired && current !== undefined &&
          key === this.loadedKeys.get(sid) &&
          (!sending || (version === current.metadataVersion && !isArchived(current, this.metadataFor(current))));
      } };
  }

  private newOutboxId(): string {
    const bytes: Uint8Array = this.crypto().random(16);
    if (bytes.length !== 16) throw new Error('crypto_primitives');
    bytes[6] = (bytes[6] & 15) | 64; bytes[8] = (bytes[8] & 63) | 128;
    const hex: string = bytes.reduce((out: string, b: number): string => out + b.toString(16).padStart(2, '0'), '');
    bytes.fill(0);
    return hex.slice(0, 8) + '-' + hex.slice(8, 12) + '-' + hex.slice(12, 16) + '-' + hex.slice(16, 20) + '-' + hex.slice(20);
  }

  private async queueRelaySend(sid: string, text: string, files: RelayAttachmentRecord[], key: Uint8Array): Promise<string> {
    const id: string = this.newOutboxId();
    const record: NewMessageRecord = { role: 'user', content: { type: 'text', text: text }, meta: { sentFrom: 'harmony', appendSystemPrompt: SystemPrompt } };
    const rows: OutboxRow[] = files.map((file: RelayAttachmentRecord): OutboxRow =>
      this.queuedRelayRow(sid, file.content.data.id, id, key, file));
    rows.push(this.queuedRelayRow(sid, id, id, key, record));
    const gen: number = this.generation;
    try { await this.persist(rows); } catch (_e) {
      throw new Error('secure_storage_unavailable');
    }
    if (gen !== this.generation || !this.sessions.has(sid)) throw new Error('stale_request');
    this.publish(); this.flushOutbox(); return id;
  }

  private queuedRelayRow(sid: string, id: string, original: string, key: Uint8Array, value: Object): OutboxRow {
    return { localId: id, original, sessionId: sid, cipher: this.sealWith(key, JSON.stringify(value)), state: 'queued',
      attempts: 0, nextAt: 0, error: '', createdAt: this.now(), serverId: '', serverSeq: 0 };
  }
  private flushOutbox(): void {
    if (!this.networkAvailable || this.token.length === 0 || !this.saved || this.expired || this.pendingOutbox !== null || this.flushing) return;
    const gen: number = this.generation;
    this.pendingOutbox = this.timer(() => { this.pendingOutbox = null; if (gen === this.generation) this.flushOnce(gen).catch((e: Error) => this.onFailure(e)); }, 0);
  }
  private async flushOnce(gen: number): Promise<void> {
    if (this.flushing) return;
    this.flushing = true;
    try { while (gen === this.generation && this.networkAvailable && !this.expired) {
      const row: OutboxRow | undefined = this.outbox.find((r: OutboxRow) => r.state === 'queued' && r.nextAt <= this.now());
      if (row === undefined) { const queued: OutboxRow[] = this.outbox.filter((r: OutboxRow) => r.state === 'queued'); if (queued.length > 0) {
          const soon: number = queued.reduce((a: number, r: OutboxRow) => Math.min(a, r.nextAt), Number.MAX_SAFE_INTEGER);
          this.pendingOutbox = this.timer(() => { this.pendingOutbox = null; if (gen === this.generation) this.flushOutbox(); }, Math.max(100, soon - this.now()));
        } return; }
      const batch: OutboxRow[] = this.outbox.filter((item: OutboxRow): boolean => item.state === 'queued' &&
        item.sessionId === row.sessionId && item.original === row.original);
      for (const item of batch) { item.state = 'sending'; item.attempts++; }
      this.publish();
      try { await this.persist(); } catch (_e) {
        if (gen === this.generation) {
          for (const item of batch) { item.state = 'failed'; item.error = 'secure_storage_unavailable'; }
          this.publish();
        }
        return;
      }
      if (gen !== this.generation) return;
      const current: OutboxRow[] = batch.filter((item: OutboxRow): boolean => this.outbox.includes(item));
      if (current.length === 0) continue;
      try {
        // The relay assigns sequence numbers in array order. A file envelope always precedes its user turn.
        const request: OutgoingMessageBody = { messages: current.map((item: OutboxRow): OutgoingMessageItem =>
          ({ localId: item.localId, content: item.cipher })) };
        const answer: Object | null = await this.http('POST', '/v3/sessions/' + encodeURIComponent(row.sessionId) + '/messages', request);
        if (gen !== this.generation) return; if (answer === null || !this.requireAccount().parseStoredMessages(answer)) throw new Error('invalid_response');
        const arrivals: Object[] = property(answer, 'messages') as Object[] | null ?? [];
        for (const item of current) {
          const echo: Object | undefined = arrivals.find((message: Object): boolean => str(message, 'localId') === item.localId);
          if (echo !== undefined) {
            item.serverId = str(echo, 'id'); item.serverSeq = num(echo, 'seq'); item.state = 'sent'; this.scheduleSync();
          } else {
            item.state = 'queued'; item.nextAt = this.now() + Math.min(15000, 500 * 2 ** Math.min(5, item.attempts)); item.error = 'unconfirmed';
          }
        }
      } catch (e) {
        if (gen !== this.generation) return;
        const error: string = e instanceof Error ? e.message : 'server_rejected';
        for (const item of current) {
          item.error = error;
          if (error === 'login_required' || error === 'server_rejected' || error === 'not_found') item.state = 'failed';
          else { item.state = 'queued'; item.nextAt = this.now() + Math.min(20000, 500 * 2 ** Math.min(6, item.attempts)); }
        }
        if (error === 'login_required') { this.persist(); this.publish(); return; }
      }
      this.persist(); this.publish();
    } } finally { if (gen === this.generation) this.flushing = false; }
  }
  async retryOutbox(localId: string): Promise<void> {
    const row: OutboxRow | undefined = this.outbox.find((r: OutboxRow): boolean => r.localId === localId);
    if (row === undefined || row.state !== 'failed') return;
    for (const item of this.outbox) if (item.sessionId === row.sessionId && item.original === row.original && item.state === 'failed') {
      item.state = 'queued'; item.error = ''; item.nextAt = 0;
    }
    this.persist(); this.publish(); this.flushOutbox();
  }
  async discardOutbox(localId: string): Promise<void> {
    const row: OutboxRow | undefined = this.outbox.find((r: OutboxRow): boolean => r.localId === localId);
    if (row === undefined || row.state === 'sending') return;
    this.outbox = this.outbox.filter((item: OutboxRow): boolean => item.sessionId !== row.sessionId ||
      item.original !== row.original || (item.localId !== localId && (item.state === 'sending' || item.state === 'sent')));
    this.persist(); this.publish();
  }

  /** Call after the user picks a CLI daemon, harness and exact absolute path and chooses Start. */
  async spawnCliSession(request: CliSpawnRequest): Promise<CliSpawnResult> {
    if (this.cliLaunchPending) return cliSpawnError('spawn_in_progress');
    this.cliApproval = null;
    // Capture the selection; the confirmation never takes a path, machine or harness from its caller.
    const selection: CliSpawnRequest = { machineId: request.machineId, directory: request.directory, harness: request.harness };
    return this.launchCli(selection, null);
  }
  async approveCliDirectoryCreation(approvalId: string): Promise<CliSpawnResult> {
    const pending: CliDirectoryApproval | null = this.cliApproval;
    if (pending === null || pending.id !== approvalId) return cliSpawnError('invalid_directory_approval');
    this.cliApproval = null;
    return this.launchCli(pending.request, pending.wrappedKey);
  }
  cancelCliDirectoryCreation(approvalId: string): void {
    if (this.cliApproval?.id === approvalId) this.cliApproval = null;
  }
  private async launchCli(request: CliSpawnRequest, approvedKey: string | null): Promise<CliSpawnResult> {
    if (!this.saved || this.expired || this.keys === null) return cliSpawnError('login_required');
    if (!this.socketOnline || !this.networkAvailable) return cliSpawnError('network_unavailable');
    if (!this.relayMachines.loaded) return cliSpawnError('machines_not_ready');
    const target: RelayTarget | null = this.relayMachines.target(request.machineId);
    if (target === null || (approvedKey !== null && target.wrappedKey !== approvedKey)) return cliSpawnError('machine_not_eligible');
    if (!target.machine.online) return cliSpawnError('machine_offline');
    if (!target.machine.canSpawn) return cliSpawnError('machine_not_eligible');
    if (!target.machine.harnesses.includes(request.harness)) return cliSpawnError('harness_unavailable');
    if (!absoluteProjectPath(request.directory, target.machine.platform)) return cliSpawnError('invalid_project_path');
    const dial: number = this.socketDial;
    const gen: number = this.generation;
    this.cliLaunchPending = true;
    try {
      const key: Uint8Array | null = this.keys.unwrap(request.machineId, target.wrappedKey);
      if (key === null) return cliSpawnError('machine_key_required');
      try {
        const requestBody: CliSpawnPayload = { type: 'spawn-in-directory', directory: request.directory,
          approvedNewDirectoryCreation: approvedKey !== null, agent: request.harness };
        const sealed: string = this.sealWith(key, JSON.stringify(requestBody));
        const answer: Object[] | null = await this.emitWithAck('rpc-call',
          rpcCall(request.machineId, 'spawn-happy-session', sealed), RPC_ACK_TIMEOUT_MS, false);
        if (gen !== this.generation || this.expired) return cliSpawnError('stale_request');
        // The daemon may already have launched after a dropped or timed-out ack. Never replay a spawn.
        if (dial !== this.socketDial || answer === null) {
          if (this.socketOnline) this.scheduleSync();
          return cliSpawnError('spawn_unconfirmed');
        }
        if (answer.length === 0 || !this.requireAccount().parseRpcAck(answer[0])) return cliSpawnError('invalid_spawn_response');
        const ack: Object = answer[0];
        if (!bool(ack, 'ok')) return cliSpawnError('rpc_refused', str(ack, 'error'));
        const raw: string | null = this.decryptWith(key, str(ack, 'result'));
        if (raw === null) return cliSpawnError('invalid_spawn_response');
        const result: Object | null = parse(raw) as Object | null;
        const kind: string = str(result, 'type');
        if (kind === 'success') {
          const sessionId: string = str(result, 'sessionId');
          if (!validRelayId(sessionId)) return cliSpawnError('invalid_spawn_response');
          this.scheduleSync();
          return { kind: 'success', sessionId };
        }
        if (kind === 'requestToApproveDirectoryCreation') {
          if (approvedKey !== null || str(result, 'directory') !== request.directory) return cliSpawnError('invalid_spawn_response');
          const approvalId: string = dial.toString() + ':' + (++this.cliLaunchCounter).toString();
          this.cliApproval = { id: approvalId, request, wrappedKey: target.wrappedKey };
          return { kind: 'needs_directory_approval', directory: request.directory, approvalId };
        }
        // Happy CLI throws through RpcHandlerManager as encrypted {error}; some daemons return typed errors.
        const daemonError: string = str(result, 'errorMessage') || str(result, 'message') || str(result, 'error');
        if (kind === 'error' || (kind.length === 0 && str(result, 'error').length > 0)) return cliSpawnError('daemon_refused', daemonError);
        return cliSpawnError('invalid_spawn_response');
      } finally { key.fill(0); }
    } catch (_e) { return cliSpawnError('invalid_spawn_response'); }
    finally { if (dial === this.socketDial) this.cliLaunchPending = false; }
  }

  private resumeAvailability(row: CachedSession, metadata: Object | null): CliResumeAvailability {
    if (!isCliSession(metadata) || property(property(metadata, 'capabilities'), 'resume') === false || row.active) {
      return { show: false, block: 'resume_not_available' };
    }
    const machineId: string = str(metadata, 'machineId');
    if (!validRelayId(machineId)) return { show: true, block: 'resume_missing_machine' };
    if (str(metadata, 'claudeSessionId').length === 0 && str(metadata, 'codexThreadId').length === 0) {
      return { show: true, block: 'resume_missing_backend' };
    }
    if (!this.socketOnline || !this.networkAvailable || this.expired) return { show: true, block: 'network_unavailable' };
    if (!this.relayMachines.loaded) return { show: true, block: 'machines_not_ready' };
    const target: RelayTarget | null = this.relayMachines.target(machineId);
    if (target === null) return { show: true, block: 'resume_same_machine_only' };
    if (!target.machine.online) return { show: true, block: 'machine_offline' };
    return target.resumeAvailable ? { show: true, block: '' } : { show: false, block: 'resume_not_available' };
  }

  /** Archive a running CLI session. Never delete its row, history, key or unsent messages. */
  async archiveCliSession(sessionId: string): Promise<CliLifecycleResult> {
    if (!this.saved || this.expired || this.keys === null) return lifecycleError('login_required');
    const row: CachedSession | undefined = this.sessions.get(sessionId);
    if (row === undefined || !validRelayId(sessionId) || sessionId === '.' || sessionId === '..') return lifecycleError('session_not_found');
    if (this.lifecycleActions.has(sessionId)) return lifecycleError('lifecycle_in_progress');
    const metadata: Object | null = this.metadataFor(row);
    if (!isCliSession(metadata)) return lifecycleError('archive_not_available');
    if (isArchived(row, metadata)) return { kind: 'archived', sessionId };
    if (!this.socketOnline || !this.networkAvailable) return lifecycleError('network_unavailable');
    const gen: number = this.generation;
    const dial: number = this.socketDial;
    const activeAt: number = row.activeAt;
    const machineId: string = str(metadata, 'machineId');
    let askedRelay: boolean = false;
    this.lifecycleActions.set(sessionId, 'archiving');
    this.publish();
    try {
      if (gen !== this.generation || dial !== this.socketDial || this.expired) return lifecycleError('stale_request');
      const key: Uint8Array = this.sessionKey(sessionId).slice();
      let disposition: string;
      try {
        const reply: LifecycleRpcResult = await this.lifecycleRpc(sessionId, 'killSession', '{}', key, gen, dial);
        disposition = reply.kind === 'result' ? killDisposition(reply.value) : reply.kind;
      } finally { key.fill(0); }
      if (gen !== this.generation || this.expired) return lifecycleError('stale_request');
      const current: CachedSession | undefined = this.sessions.get(sessionId);
      if (current === undefined) return lifecycleError('session_not_found');
      const currentMetadata: Object | null = this.metadataFor(current);
      if (!isCliSession(currentMetadata) || str(currentMetadata, 'machineId') !== machineId || row.wrappedKey !== current.wrappedKey) {
        return lifecycleError('session_activity_changed');
      }
      if (isArchived(current, currentMetadata)) return { kind: 'archived', sessionId };
      if (disposition === 'unavailable') {
        // Only a definitive negative kill reply qualifies for the relay fallback. A lost
        // acknowledgement can mean the process already started shutting down.
        if (dial !== this.socketDial || !this.socketOnline || !this.networkAvailable) return lifecycleError('archive_unconfirmed');
        if (current.activeAt !== activeAt) return lifecycleError('session_activity_changed');
        askedRelay = true;
        const answer: Object | null = await this.http('POST', '/v1/sessions/' + encodeURIComponent(sessionId) + '/archive');
        if (gen !== this.generation || this.expired) return lifecycleError('stale_request');
        if (!bool(answer, 'success')) {
          this.scheduleSync();
          return lifecycleError('archive_unconfirmed');
        }
      } else if (disposition !== 'accepted') {
        this.scheduleSync();
        return lifecycleError('archive_unconfirmed');
      }
      const latest: CachedSession | undefined = this.sessions.get(sessionId);
      if (latest === undefined) return lifecycleError('session_not_found');
      const latestMetadata: Object | null = this.metadataFor(latest);
      if (!isCliSession(latestMetadata) || str(latestMetadata, 'machineId') !== machineId || latest.wrappedKey !== row.wrappedKey) {
        return lifecycleError('session_activity_changed');
      }
      if (!isArchived(latest, latestMetadata)) {
        // A newer presence (including a restart from another client) owns the row now.
        if (latest.activeAt !== activeAt) return lifecycleError('session_activity_changed');
        latest.archiveAcceptedAt = activeAt;
        await this.persist().catch((_e: Error): void => {});
      }
      if (gen !== this.generation || this.expired) return lifecycleError('stale_request');
      this.scheduleSync();
      return { kind: 'archived', sessionId };
    } catch (e) {
      if (gen !== this.generation || this.expired) return lifecycleError('stale_request');
      const code: string = e instanceof Error ? e.message : '';
      if (code === 'not_found') return lifecycleError('archive_not_found');
      if (code === 'rate_limited') return lifecycleError(code);
      if (askedRelay) {
        this.scheduleSync();
        return lifecycleError('archive_unconfirmed');
      }
      return lifecycleError('archive_failed');
    } finally {
      if (gen === this.generation) { this.lifecycleActions.delete(sessionId); this.publish(); }
    }
  }

  /** Android's resume-happy-session, not a local unarchive toggle or a new spawn. */
  async resumeCliSession(sessionId: string): Promise<CliLifecycleResult> {
    const keys: HostKeyStore | null = this.keys;
    if (!this.saved || this.expired || keys === null) return lifecycleError('login_required');
    const row: CachedSession | undefined = this.sessions.get(sessionId);
    if (row === undefined || !validRelayId(sessionId)) return lifecycleError('session_not_found');
    if (this.lifecycleActions.has(sessionId)) return lifecycleError('lifecycle_in_progress');
    const metadata: Object | null = this.metadataFor(row);
    const availability: CliResumeAvailability = this.resumeAvailability(row, metadata);
    if (!availability.show || availability.block.length > 0) return lifecycleError(availability.block);
    const machineId: string = str(metadata, 'machineId');
    const target: RelayTarget | null = this.relayMachines.target(machineId);
    if (target === null) return lifecycleError('resume_same_machine_only');
    const lastActiveAt: number = row.activeAt;
    const gen: number = this.generation;
    const dial: number = this.socketDial;
    this.lifecycleActions.set(sessionId, 'resuming');
    this.publish();
    try {
      if (gen !== this.generation || dial !== this.socketDial || this.expired) return lifecycleError('stale_request');
      const sessionKey: Uint8Array = this.sessionKey(sessionId);
      const raw: string | null = this.decryptWith(sessionKey, row.metadata);
      const exact: JsonRecord | null = raw === null ? null : jsonObject(parse(raw) as Object);
      if (exact === null || str(exact, 'machineId') !== machineId) return lifecycleError('resume_same_machine_only');
      const machineKey: Uint8Array | null = keys.unwrap(machineId, target.wrappedKey);
      if (machineKey === null) return lifecycleError('machine_key_required');
      let reply: LifecycleRpcResult;
      try {
        const fallback: CliResumeFallback = {
          metadata: exact, metadataVersion: row.metadataVersion, agentStateVersion: row.agentStateVersion, seq: row.seq,
          encryptionKey: encodeBase64(sessionKey), encryptionVariant: 'dataKey'
        };
        const body: CliResumePayload = { sessionId, fallback, fallbackReason: 'ok' };
        reply = await this.lifecycleRpc(machineId, 'resume-happy-session', JSON.stringify(body), machineKey, gen, dial);
      } finally { machineKey.fill(0); }
      if (gen !== this.generation || this.expired) return lifecycleError('stale_request');
      if (reply.kind === 'unavailable') return lifecycleError('resume_not_available');
      if (reply.kind !== 'result') return await this.confirmResumedRow(sessionId, machineId, row.wrappedKey, lastActiveAt, gen);
      const result: Object | null = reply.value;
      const type: string = str(result, 'type');
      if (type === 'requestToApproveDirectoryCreation') return lifecycleError('resume_unexpected_directory');
      if (type === 'error' || str(result, 'error').length > 0) return lifecycleError('resume_refused');
      const resumed: string = str(result, 'sessionId');
      if (type !== 'success' || !validRelayId(resumed)) {
        return await this.confirmResumedRow(sessionId, machineId, row.wrappedKey, lastActiveAt, gen);
      }
      // Only a relay listing or activity can bring the row back to Active. The
      // daemon can return a different session ID; don't rewrite the old row.
      await this.syncNow().catch((_e: Error): void => {});
      return gen === this.generation && !this.expired ? { kind: 'resumed', sessionId: resumed } : lifecycleError('stale_request');
    } catch (_e) {
      return lifecycleError(gen !== this.generation || this.expired ? 'stale_request' : 'resume_failed');
    } finally {
      if (gen === this.generation) { this.lifecycleActions.delete(sessionId); this.publish(); }
    }
  }

  private async confirmResumedRow(sessionId: string, machineId: string, wrappedKey: string | null,
    lastActiveAt: number, gen: number): Promise<CliLifecycleResult> {
    // The daemon can start the process even if the caller loses its reply.
    // Reconcile against a fresh listing or presence; never send a second start.
    await this.syncNow().catch((_error: Error): void => {});
    if (gen !== this.generation || this.expired) return lifecycleError('stale_request');
    const live: CachedSession | undefined = this.sessions.get(sessionId);
    if (live !== undefined && live.active && live.activeAt > lastActiveAt && live.wrappedKey === wrappedKey) {
      const metadata: Object | null = this.metadataFor(live);
      if (isCliSession(metadata) && str(metadata, 'machineId') === machineId && !isArchived(live, metadata)) {
        return { kind: 'resumed', sessionId };
      }
    }
    return lifecycleError('resume_unconfirmed');
  }

  /** Android shows fork and duplicate by default when the owning CLI machine can branch this session. */
  canBranchSession(sessionId: string): boolean { return this.branchAvailable(sessionId); }
  /** Session listing must still publish when branch routing cannot be resolved. */
  private branchAvailable(sessionId: string): boolean {
    try { return this.branches.availability(sessionId).length === 0; }
    catch (_e) { return false; }
  }
  listRewindPoints(sessionId: string): Promise<RelayRewindResult> { return this.branches.listRewindPoints(sessionId); }
  discardRewindPoints(lookupId: number): void { this.branches.discardRewindPoints(lookupId); }
  forkCliSession(sessionId: string): Promise<RelayBranchResult> { return this.branches.fork(sessionId); }
  duplicateCliSession(sessionId: string, lookupId: number, pointId: string): Promise<RelayBranchResult> {
    return this.branches.duplicate(sessionId, lookupId, pointId);
  }
  private branchHost(): RelayBranchHost { return new AppBranchHost(this); }
  branchState(sessionId: string): RelayBranchState {
    const scope: RelayBranchScope | null = this.saved && !this.expired && this.accountId.length > 0 ?
      new AppBranchScope(this.accountId, this.generation, this.socketDial) : null;
    const row: CachedSession | undefined = this.sessions.get(sessionId);
    const session: RelayBranchSession | null = row === undefined || row.wrappedKey === null ? null :
      new AppBranchSession(row.id, row.wrappedKey, this.metadataFor(row));
    const machineId: string = str(session === null ? null : session.metadata, 'machineId');
    const target: RelayTarget | null = machineId.length > 0 ? this.relayMachines.target(machineId) : null;
    if (!this.socketOnline || !this.networkAvailable) {
      return new AppBranchState(scope, session, target, 'network_unavailable');
    }
    if (!this.relayMachines.loaded) return new AppBranchState(scope, session, target, 'machines_not_ready');
    return new AppBranchState(scope, session, target);
  }
  async branchRpc(machineId: string, wrappedKey: string, method: RelayBranchMethod,
    payload: RelayBranchPayload): Promise<RelayBranchRpcReply> {
    const keys: HostKeyStore | null = this.keys;
    if (keys === null) return new AppBranchReply('unconfirmed');
    const key: Uint8Array | null = keys.unwrap(machineId, wrappedKey);
    if (key === null) return new AppBranchReply('machine_key_required');
    const gen: number = this.generation;
    const dial: number = this.socketDial;
    try {
      const reply: LifecycleRpcResult = await this.lifecycleRpc(machineId, method, JSON.stringify(payload), key, gen, dial);
      if (reply.kind === 'unavailable') return new AppBranchReply('unavailable');
      if (reply.kind === 'result') return new AppBranchReply('result', reply.value);
      return new AppBranchReply('unconfirmed');
    } finally { key.fill(0); }
  }
  async branchRefresh(): Promise<void> { await this.syncNow().catch((_e: Error): void => {}); }

  private async lifecycleRpc(scope: string, method: string, payload: string, key: Uint8Array, gen: number, dial: number): Promise<LifecycleRpcResult> {
    const sealed: string = this.sealWith(key, payload);
    const answer: Object[] | null = await this.emitWithAck('rpc-call', rpcCall(scope, method, sealed), RPC_ACK_TIMEOUT_MS, false);
    if (gen !== this.generation || dial !== this.socketDial || this.expired || answer === null ||
      answer.length === 0 || !this.requireAccount().parseRpcAck(answer[0])) return { kind: 'unconfirmed', value: null };
    const ack: Object = answer[0];
    if (!bool(ack, 'ok')) return { kind: str(ack, 'error') === 'RPC method not available' ? 'unavailable' : 'unconfirmed', value: null };
    const raw: string | null = this.decryptWith(key, str(ack, 'result'));
    if (raw === null) return { kind: 'unconfirmed', value: null };
    try { return { kind: 'result', value: parse(raw) as Object | null }; }
    catch (_e) { return { kind: 'unconfirmed', value: null }; }
  }

  private workspaceRoot(sessionId: string): string {
    const row: CachedSession | undefined = this.sessions.get(sessionId);
    if (row === undefined || sessionId !== this.selected) throw new Error('session_not_found');
    const meta: Object | null = this.metadataFor(row);
    const root: string = str(meta, 'path');
    if (!isCliSession(meta) || !absoluteProjectPath(root, windowsWorkspace(root) ? 'win32' : '') || root === '/') {
      throw new Error('workspace_unavailable');
    }
    if (isArchived(row, meta) || !this.socketOnline || !this.synced) throw new Error('network_unavailable');
    return root;
  }

  private async workspaceRpc(sessionId: string, method: string, body: Object): Promise<Object | null> {
    const gen: number = this.generation;
    const dial: number = this.socketDial;
    const key: Uint8Array = this.sessionKey(sessionId);
    const answer: LifecycleRpcResult = await this.lifecycleRpc(sessionId, method, JSON.stringify(body), key, gen, dial);
    if (gen !== this.generation || dial !== this.socketDial || this.expired || this.selected !== sessionId ||
      key !== this.loadedKeys.get(sessionId)) throw new Error('stale_request');
    if (answer.kind !== 'result') throw new Error(answer.kind === 'unavailable' ? 'workspace_unavailable' : 'workspace_request_failed');
    return answer.value;
  }

  async listWorkspace(sessionId: string, path: string): Promise<RelayFileEntry[]> {
    const root: string = this.workspaceRoot(sessionId);
    const windows: boolean = windowsWorkspace(root);
    const request: WorkspacePathRequest = { path: workspaceRelativePath(path, windows) };
    return workspaceEntries(await this.workspaceRpc(sessionId, 'listDirectory', request), windows);
  }

  async readWorkspaceFile(sessionId: string, path: string): Promise<RelayFileView> {
    const root: string = this.workspaceRoot(sessionId);
    const request: WorkspacePathRequest = { path: workspaceRelativePath(path, windowsWorkspace(root)) };
    if (request.path === '.') throw new Error('workspace_path_invalid');
    return workspacePreview(path, await this.workspaceRpc(sessionId, 'readFile', request));
  }

  async workspaceChanges(sessionId: string): Promise<RelayGitStatus> {
    const request: WorkspaceGitRequest = { cwd: this.workspaceRoot(sessionId), command: WorkspaceGitStatus, timeout: 10000 };
    const reply: Object | null = await this.workspaceRpc(sessionId, 'bash', request);
    if (!bool(reply, 'success') || num(reply, 'exitCode', -1) !== 0) throw new Error('workspace_git_unavailable');
    return workspaceGitStatus(str(reply, 'stdout'));
  }

  async workspaceDiff(sessionId: string, change: RelayChange | null = null): Promise<string> {
    const cwd: string = this.workspaceRoot(sessionId);
    const windows: boolean = windowsWorkspace(cwd);
    const request: WorkspaceGitRequest = { cwd, command: workspaceGitDiffCommand(change, windows), timeout: 10000 };
    let reply: Object | null = await this.workspaceRpc(sessionId, 'bash', request);
    if (!bool(reply, 'success') && num(reply, 'exitCode', -1) === 128) {
      const head: WorkspaceGitRequest = { cwd, command: 'git rev-parse --verify --quiet HEAD', timeout: 5000 };
      const status: Object | null = await this.workspaceRpc(sessionId, 'bash', head);
      if (num(status, 'exitCode', -1) === 1) {
        request.command = workspaceGitDiffCommand(change, windows, true);
        reply = await this.workspaceRpc(sessionId, 'bash', request);
      }
    }
    if (!bool(reply, 'success') || num(reply, 'exitCode', -1) !== 0) throw new Error('workspace_git_unavailable');
    return str(reply, 'stdout');
  }

  async workspaceChange(sessionId: string, change: RelayChange): Promise<RelayFileView> {
    if (change.status === '??') return await this.readWorkspaceFile(sessionId, change.path);
    return { kind: 'text', value: await this.workspaceDiff(sessionId, change) };
  }

  /** Explicit user action. RPC payload is sealed directly (not a string containing JSON), matching SessionOps.kt. */
  async decision(id: string, decision: 'approved' | 'approved_for_session' | 'denied' | 'abort', mode: string = '', allowTools: string[] = []): Promise<void> {
    const row: CachedSession | undefined = this.sessions.get(this.selected);
    const state: JsonRecord | null = row === undefined ? null : this.approvalFor(this.selected, row);
    const requests: JsonRecord | null = state === null ? null : jRecord(own(state, 'requests'));
    const request: JsonRecord | null = requests === null ? null : jRecord(own(requests, id));
    if (id.length === 0 || request === null || strRecord(request, 'tool') === RELAY_QUESTION_TOOL) throw new Error('rpc_refused');
    const approved: boolean = decision === 'approved' || decision === 'approved_for_session';
    await this.performRpc('permission', permissionParams(id, approved, mode.length > 0 ? mode : undefined, allowTools, decision));
  }
  /** Answer the currently shown form. A relay ack is not completion; agent state controls pending forms. */
  async answerQuestion(form: RelayQuestionForm, answers: RelayQuestionAnswer[]): Promise<void> {
    const sid: string = this.selected;
    const row: CachedSession | undefined = this.sessions.get(sid);
    if (form.sessionId !== sid || form.accountEpoch !== this.generation || row === undefined) throw new Error('stale_request');
    const current: RelayQuestionForm | null = relayQuestionForm(this.approvalFor(sid, row), sid, this.generation, form.id);
    if (current === null || !sameRelayQuestion(current, form)) throw new Error('stale_request');
    if (!this.socketOnline || !this.synced) throw new Error('network_unavailable');
    const key: string = JSON.stringify([this.generation, this.socketDial, sid, form.id]);
    if (this.questionsInFlight.has(key)) throw new Error('rpc_refused');
    const body = relayQuestionPermission(current, answers);
    this.questionsInFlight.add(key);
    try { await this.performRpc('permission', body, sid); }
    finally { this.questionsInFlight.delete(key); }
  }
  async abort(): Promise<void> { await this.performRpc('abort', abortParams(false)); }
  /** Register once per attempt before showing the public link. The private key never leaves the service. */
  async createAccountLink(): Promise<string> {
    const auth: AuthClient | null = this.auth;
    if (this.transport === null || auth === null || this.storage === null) throw new Error('not_initialized');
    const server: string = this.serverUrl;
    if (server.length === 0) throw new Error('server_not_configured');
    if (this.token.length > 0) { this.cancelAccountLink(); throw new Error('already_logged_in'); }
    const prior = this.accountLinkWork;
    if (this.accountLink !== null && prior !== null && prior[0] === server) {
      return prior[1] ?? ('happy:///account?' + this.accountLink.slot);
    }
    this.cancelAccountLink();

    const pair = this.crypto().boxKeypair();
    if (pair.publicKey.length !== 32 || pair.secretKey.length !== 32 || !pair.publicKey.some((byte: number): boolean => byte !== 0)) {
      pair.secretKey.fill(0);
      throw new Error('crypto_primitives');
    }
    const publicKey: string = encodeBase64(pair.publicKey);
    const slot: string = publicKey.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    const link: AccountLinkKey = { slot, secretKey: pair.secretKey };
    const invite: string = 'happy:///account?' + slot;
    const gen: number = this.generation;
    const work: [string, Promise<string> | null, Promise<boolean> | null] = [server, null, null];
    this.accountLink = link;
    this.accountLinkWork = work;
    const register: (() => Promise<string>) = async (): Promise<string> => {
      try {
        const answer: Object | null = await auth.requestAccountLink(server, publicKey).catch((_e: Error): null => null);
        if (this.accountLink !== link || gen !== this.generation || server !== this.serverUrl || this.token.length > 0) throw new Error('stale_request');
        const state: string = str(answer, 'state');
        if (state !== 'requested' && state !== 'pending' && state !== 'authorized') throw new Error('server_rejected');
        return invite;
      } catch (e) {
        if (this.accountLink === link) this.cancelAccountLink(invite);
        throw e as Error;
      } finally { work[1] = null; }
    };
    const request: Promise<string> = register();
    work[1] = request;
    return request;
  }
  /** One poll for this exact invite. False means pending/canceled; true means signed in with the issued token. */
  async pollAccountLink(invite: string): Promise<boolean> {
    const link: AccountLinkKey | null = this.accountLink;
    const work = this.accountLinkWork;
    if (link === null || work === null || invite !== 'happy:///account?' + link.slot) return false;
    const auth: AuthClient | null = this.auth;
    const storage: NativeAccountPersistence | null = this.storage;
    const server: string = work[0];
    const gen: number = this.generation;
    if (auth === null || storage === null || this.token.length > 0 || server !== this.serverUrl) {
      this.cancelAccountLink(invite);
      throw new Error('stale_request');
    }
    if (work[2] !== null) return work[2];
    if (work[1] !== null) throw new Error('link_not_started');

    const current: (() => boolean) = (): boolean =>
      this.accountLink === link && this.generation === gen && this.serverUrl === server && this.token.length === 0;
    const run: (() => Promise<boolean>) = async (): Promise<boolean> => {
      let candidate: HostKeyStore | null = null;
      try {
        const pk: Uint8Array | null = readBase64Url(link.slot);
        if (pk === null) throw new Error('invalid_link');
        const answer: Object | null = await auth.requestAccountLink(server, encodeBase64(pk)).catch((_e: Error): null => null);
        if (this.accountLink !== link) return false;
        if (!current()) throw new Error('stale_request');
        if (answer === null) throw new Error('server_rejected');
        const state: string = str(answer, 'state');
        if (state === 'requested' || state === 'pending') return false;
        if (state !== 'authorized') throw new Error('link_rejected');
        const token: string = str(answer, 'token');
        const accountId: string = tokenSubject(token);
        const wrapped: Uint8Array | null = decodeBase64(str(answer, 'response'));
        if (!/^[A-Za-z0-9_-]{1,128}$/.test(accountId) || wrapped === null) throw new Error('invalid_response');
        let secret: Uint8Array | null = null;
        let encodedSecret: string;
        try {
          secret = PortableCrypto.decryptBox(wrapped, link.secretKey, this.crypto());
          if (secret === null || secret.length !== 32) throw new Error('decrypt_failed');
          candidate = new HostKeyStore(secret, this.crypto());
          encodedSecret = encodeBase64(secret);
        } finally {
          secret?.fill(0);
          link.secretKey.fill(0);
        }
        // Serialize with logout and a replacement link. If canceled during an uninterruptible
        // storage write, remove only the credentials that this attempt wrote.
        const signedIn: Promise<boolean> = this.persistChain.catch((_e: Error): void => {}).then(async (): Promise<boolean> => {
          if (!current()) return false;
          let stored: boolean = false;
          try { await storage.saveCredentials(accountId, server, token, encodedSecret); stored = true; }
          catch (_e) { /* Platform write verification can fail after credentials were written. */ }
          if (!stored || !current()) {
            try {
              const saved: NativeCredentials | null = await storage.loadCredentials();
              if (saved?.token === token && saved.accountId === accountId && saved.serverUrl === server && this.token.length === 0) {
                await storage.clearCredentials();
              }
            } catch (_e) { throw new Error('secure_storage_unavailable'); }
            if (!stored && current()) throw new Error('secure_storage_unavailable');
            return false;
          }
          this.cancelAccountLink(invite);
          this.dropSocket();
          this.keys?.clear(); this.keys = candidate; candidate = null;
          this.token = token; this.accountId = accountId;
          this.saved = true; this.expired = false; this.error = '';
          return true;
        });
        this.persistChain = signedIn.then((): void => {}, (): void => {});
        if (!(await signedIn)) {
          if (this.accountLink === link && !current()) throw new Error('stale_request');
          return false;
        }
        if (!this.loaded) await this.loadCached();
        if (gen !== this.generation || this.token !== token || server !== this.serverUrl) return false;
        this.connect(gen); this.scheduleSync(); this.publish();
        return gen === this.generation && this.token === token && server === this.serverUrl;
      } catch (e) {
        if (this.accountLink === link) this.cancelAccountLink(invite);
        throw e as Error;
      } finally {
        candidate?.clear();
        work[2] = null;
      }
    };
    const poll: Promise<boolean> = run();
    work[2] = poll;
    return poll;
  }
  /** Cancel by QR identity when known; omit it to cancel a registration that has not returned a QR yet. */
  cancelAccountLink(invite: string = ''): void {
    const link: AccountLinkKey | null = this.accountLink;
    if (invite.length > 0 && (link === null || invite !== 'happy:///account?' + link.slot)) return;
    this.accountLink = null;
    this.accountLinkWork = null;
    link?.secretKey.fill(0);
  }
  private async performRpc(method: string, body: Object, questionSession: string = ''): Promise<void> {
    const question: boolean = questionSession.length > 0;
    const sid: string = question ? questionSession : this.selected;
    if (!this.sessions.has(sid)) throw new Error('session_not_found'); const key: Uint8Array = this.sessionKey(sid);
    const sealed: string = this.sealWith(key, JSON.stringify(body)); const gen: number = this.generation;
    const dial: number = this.socketDial;
    const answer: Object[] | null = await this.emitWithAck('rpc-call', rpcCall(sid, method, sealed), RPC_ACK_TIMEOUT_MS, !question);
    if (question && (dial !== this.socketDial || sid !== this.selected || key !== this.loadedKeys.get(sid))) throw new Error('stale_request');
    if (gen !== this.generation) throw new Error('stale_request'); if (answer === null || answer.length === 0 || !isRecord(answer[0])) throw new Error('rpc_timeout');
    const ack: Object = answer[0]; if (!this.requireAccount().parseRpcAck(ack)) throw new Error('rpc_failed'); if (!bool(ack, 'ok')) throw new Error('rpc_refused');
    // Permission and abort are void commands. Android accepts a successful ack without a result.
    const result: Object | null = property(ack, 'result');
    if (result === null) return;
    if (typeof result !== 'string') throw new Error('decrypt_failed');
    const raw: string | null = this.decryptWith(key, result as string);
    if (raw === null) throw new Error('decrypt_failed');
    // The CLI's void handler encrypts zero plaintext bytes. Its failures are encrypted JSON, even on an ok relay ack.
    if (question && raw.length === 0) return;
    let response: JsonValue;
    try { response = parse(raw); } catch (_e) { throw new Error('decrypt_failed'); }
    if (question && response !== null) throw new Error('rpc_refused');
  }
  private emitWithAck(name: string, payload: Object, timeout: number, publishTimeout: boolean = true): Promise<Object[] | null> {
    return new Promise<Object[] | null>((resolve: (args: Object[] | null) => void) => {
      if (!this.socketOnline || this.socket === null) { resolve(null); return; }
      const gen: number = this.generation; const id: number = this.ackSequence++; let alarm: HostTimer | null = null;
      const done: (args: Object[] | null, timed: boolean) => void = (args: Object[] | null, timed: boolean): void => {
        if (alarm !== null) this.forget(alarm); if (timed && publishTimeout) { this.error = 'rpc_timeout'; this.publish(); } resolve(timed ? null : args);
      };
      alarm = this.timer(() => { if (gen === this.generation && this.acks.delete(id)) done(null, true); }, timeout);
      this.acks.set(id, done);
      try { this.socket.send(encodeSocketEvent(name, payload, id)); }
      catch (_e) { this.acks.delete(id); done(null, false); }
    });
  }
  private scheduleWatchdog(): void {
    this.forget(this.watchdog);
    this.watchdog = this.timer(() => {
      if (this.transport === null) return; this.scheduleWatchdog();
      const gen: number = this.generation;
      if (this.socket !== null && this.now() - this.lastPacket >= this.pingWindow) this.offline(gen, true);
    }, 1000);
  }
  setBackground(active: boolean): void {
    if (this.background === active) return; this.background = active;
    this.sendAppState();
    if (!active && this.saved && this.networkAvailable) { const gen: number = this.generation; if (!this.socketOnline) { this.forget(this.socketPermit); this.socketPermit = null; this.connect(gen); } else this.refreshMachinesInBackground(); this.scheduleSync(); }
  }
  private sendAppState(): void {
    if (!this.socketOnline) return;
    const payload: SocketAppState = { state: this.background ? 'background' : 'active' };
    try { this.socket?.send(encodeSocketEvent('app-state', payload)); } catch (_e) {}
  }
  setNetworkAvailable(available: boolean): void {
    if (available === this.networkAvailable) return; this.networkAvailable = available; const gen: number = this.generation;
    if (!available) { this.dropSocket(); if (this.connection !== 'disconnected') { this.connection = 'disconnected'; this.publish(); } return; }
    if (this.token.length > 0 && !this.expired) { this.forget(this.socketPermit); this.socketPermit = null; this.connect(gen); }
    if (this.saved && !this.expired) { this.scheduleSync(); this.flushOutbox(); }
  }
  /** Clears credentials, in-memory keys, caches/outbox and encrypted local records; keeps only the server preference. */
  async logout(): Promise<void> {
    const storage: NativeAccountPersistence | null = this.storage; const account: string = this.accountId; const server: string = this.serverUrl;
    const persist: Promise<void> = this.persistChain.catch((_e: Error) => { }); this.generation++;
    this.clearLiveState(); this.loaded = true; this.publish();
    await persist; if (storage !== null) await storage.clearAccount(account, server);
  }
  private clearLiveState(): void {
    this.dropSocket(); this.forget(this.pendingOutbox); this.pendingOutbox = null;
    this.relayMachines.clear();
    this.lifecycleActions.clear();
    this.syncing = null; this.refreshQueued = false; this.synced = false;
    this.loadingOlder = false; this.openingLatest = false; this.flushing = false;
    this.token = ''; this.accountId = ''; this.keys?.clear(); this.keys = null;
    this.accountLink?.secretKey.fill(0); this.accountLink = null;
    for (const key of this.loadedKeys.values()) key.fill(0);
    this.sessions.clear(); this.chats.clear(); this.activities.clear(); this.outbox = []; this.opened.clear(); this.loadedKeys.clear(); this.titleCache.clear(); this.approvalCache.clear(); this.seenUpdates.clear(); this.cursor = 0; this.sessionWatermark = 0; this.selected = '';
    this.sessionsFullAt = 0; this.listingDeletes = null;
    this.saved = false; this.expired = false; this.error = ''; this.probeStatus = ''; this.connection = 'disconnected'; this.reconnectAttempt = 0;
  }
  /** Use only after validating that the platform crypto adapter is installed; backup remains encrypted at rest. */
  nativeCryptoAdapter(): CryptoPrimitives { return this.crypto(); }
  async approveTerminal(raw: string): Promise<boolean> {
    if (this.auth === null || this.token.length === 0 || this.expired) throw new Error('login_required');
    const link: ParsedLink = parseLink(raw, true); if (link.kind !== 'terminal') return false;
    const gen: number = this.generation; const token: string = this.token; const server: string = this.serverUrl;
    const pk: string = encodeBase64(link.publicKey); const status = await this.auth.status(server, pk);
    if (gen !== this.generation || this.token !== token || this.serverUrl !== server || this.expired) throw new Error('stale_request');
    if (status === null || status.status !== 'pending') return status?.status === 'authorized';
    const master: Uint8Array | null = this.keys?.secretSnapshotForApproval() ?? null; if (master === null || this.keys === null) throw new Error('login_required');
    try {
      const approved: boolean = await this.auth.approveTerminal(server, token, master, pk, this.keys.contentPk, status.supportsV2, this.crypto());
      if (gen !== this.generation || this.token !== token || this.serverUrl !== server) throw new Error('stale_request');
      return approved;
    }
    finally { master.fill(0); }
  }
  async approveAccountLink(raw: string): Promise<boolean> {
    if (this.auth === null || this.token.length === 0 || this.expired) throw new Error('login_required');
    const publicKey: Uint8Array = AuthClient.parseAccountLink(raw);
    const token: string = this.token;
    const server: string = this.serverUrl;
    const gen: number = this.generation;
    const master: Uint8Array | null = this.keys?.secretSnapshotForApproval() ?? null;
    if (master === null) throw new Error('login_required');
    let response: Promise<boolean>;
    try { response = this.auth.approveAccountLink(server, token, master, encodeBase64(publicKey), this.crypto()); }
    finally { master.fill(0); }
    const approved: boolean = await response.catch((_e: Error): boolean => false);
    if (gen !== this.generation || token !== this.token || server !== this.serverUrl || this.expired) throw new Error('stale_request');
    return approved;
  }
  dispose(): void {
    this.generation++; this.clearLiveState(); this.forget(this.watchdog); this.watchdog = null;
    this.listeners = []; this.transport = null; this.auth = null; this.storage = null; this.loaded = false;
    this.background = false; this.networkAvailable = true;
  }
}

// Pure helpers; no unknown, no unchecked cast. The same public JSON rules are applied by the wire module at its call sites.
function rawArray(data: Object | null, key: string, max: number): Object[] {
  const value: Object | null = property(data, key); if (!Array.isArray(value) || (value as Object[]).length > max) throw new Error('invalid_response'); return value as Object[];
}
function jRecord(raw: JsonValue | undefined): JsonRecord | null { return isRecord(raw) ? raw as JsonRecord : null; }
function cliSpawnError(error: string, message: string = ''): CliSpawnResult {
  return message.length === 0 ? { kind: 'error', error } : { kind: 'error', error, message: message.slice(0, 2048) };
}
class AppBranchScope implements RelayBranchScope {
  readonly accountId: string;
  readonly generation: number;
  readonly dial: number;
  constructor(accountId: string, generation: number, dial: number) {
    this.accountId = accountId; this.generation = generation; this.dial = dial;
  }
}
class AppBranchSession implements RelayBranchSession {
  readonly id: string;
  readonly wrappedKey: string;
  readonly metadata: Object | null;
  constructor(id: string, wrappedKey: string, metadata: Object | null) {
    this.id = id; this.wrappedKey = wrappedKey; this.metadata = metadata;
  }
}
class AppBranchState implements RelayBranchState {
  readonly scope: RelayBranchScope | null;
  readonly session: RelayBranchSession | null;
  readonly target: RelayTarget | null;
  readonly block?: RelayBranchErrorCode;
  constructor(scope: RelayBranchScope | null, session: RelayBranchSession | null, target: RelayTarget | null,
    block?: RelayBranchErrorCode) {
    this.scope = scope; this.session = session; this.target = target;
    if (block !== undefined) this.block = block;
  }
}
class AppBranchReply implements RelayBranchRpcReply {
  readonly kind: 'result' | 'unavailable' | 'unconfirmed' | 'machine_key_required';
  readonly value?: Object | null;
  constructor(kind: 'result' | 'unavailable' | 'unconfirmed' | 'machine_key_required', value: Object | null = null) {
    this.kind = kind;
    if (kind === 'result') this.value = value;
  }
}
class AppBranchHost implements RelayBranchHost {
  private readonly app: AppServices;
  constructor(app: AppServices) { this.app = app; }
  resolve(sessionId: string): RelayBranchState { return this.app.branchState(sessionId); }
  machineRpc(binding: RelayBranchBinding, method: RelayBranchMethod, payload: RelayBranchPayload): Promise<RelayBranchRpcReply> {
    return this.app.branchRpc(binding.machineId, binding.machineWrappedKey, method, payload);
  }
  refreshSessions(_binding: RelayBranchBinding): Promise<void> { return this.app.branchRefresh(); }
}

export const AbortReason: string = ABORT_REASON;
export const SystemPrompt: string = [
  '# Options', '',
  'You have a way to give a user a easy way to answer your questions if you know possible answers. To provide this, you need to output in your final response an XML:', '',
  '<options>', '    <option>Option 1</option>', '    ...', '    <option>Option N</option>', '</options>', '',
  'You must output this in the very end of your response, not inside of any other text. Do not wrap it into a codeblock. Always dedicate "<options>" and "</options>" to a dedicated line. Never output anything like "custom", user always have an option to send a custom message. Do not enumerate options in both text and options block.',
  'Always prefer to use the options mode to the text mode. Try to keep options minimal, better to clarify in a next steps.', '',
  '# Plan mode with options', '',
  'When you are in the plan mode, you must use the options mode to give the user a easy way to answer your questions if you know possible answers. Do not assume what is needed, when there is discrepancy between what you need and what you have, you must use the options mode.'
].join('\n');
