import { JsonRecord, JsonValue } from './JsonObject';
export { JsonScalar, JsonValue, JsonRecord } from './JsonObject';

export class WireError extends Error {
  readonly path: string;
  constructor(path: string, message: string) {
    super(path + ': ' + message);
    this.name = 'WireError';
    this.path = path;
  }
}

export interface SessionAvatar extends JsonRecord { readonly url?: string; readonly path?: string; readonly ref?: string; readonly width?: number; readonly height?: number }
export interface ApiSession {
  readonly id: string;
  readonly seq: number;
  readonly createdAt: number;
  readonly updatedAt: number;
  readonly active: boolean;
  readonly activeAt: number;
  readonly metadata: string;
  readonly metadataVersion: number;
  readonly agentState?: string | null;
  readonly agentStateVersion: number;
  readonly dataEncryptionKey?: string | null;
  readonly projectId?: string | null;
  readonly avatar?: JsonValue | null;
  readonly avatarVersion?: JsonValue | null;
}
export interface SessionPage { readonly sessions: ApiSession[]; readonly nextCursor?: string | null; readonly hasNext: boolean }
export interface EncryptedContent { readonly c: string; readonly t: 'encrypted' }
export interface SessionMessage {
  readonly id: string;
  readonly seq: number;
  readonly localId?: string | null;
  readonly content: EncryptedContent;
  readonly createdAt: number;
  readonly updatedAt: number;
}
export interface MessagePage { readonly messages: SessionMessage[]; readonly hasMore: boolean }
export interface StoredMessage { readonly id: string; readonly seq: number; readonly localId?: string | null; readonly createdAt: number; readonly updatedAt: number }
export interface StoredMessages { readonly messages: StoredMessage[] }
export interface OutgoingMessage { readonly sid: string; readonly message: string; readonly localId?: string }
export interface VersionedEncryptedValue { readonly version: number; readonly value: string }
export interface VersionedNullableEncryptedValue { readonly version: number; readonly value: string | null }
export interface NewMessageUpdate { readonly t: 'new-message'; readonly sid: string; readonly message: SessionMessage }
export interface UpdateSession { readonly t: 'update-session'; readonly id: string; readonly metadata?: VersionedEncryptedValue | null; readonly agentState?: VersionedNullableEncryptedValue | null; readonly projectId?: string | null; readonly avatar?: JsonValue | null; readonly avatarVersion?: JsonValue | null }
export interface DeleteSession { readonly t: 'delete-session'; readonly sid: string }
export interface UpdateMachine { readonly t: 'update-machine'; readonly machineId: string; readonly metadata?: VersionedEncryptedValue | null; readonly daemonState?: VersionedEncryptedValue | null; readonly active?: boolean; readonly activeAt?: number }
export interface NewMachine { readonly t: 'new-machine'; readonly machineId: string; readonly seq: number; readonly metadata: string; readonly metadataVersion: number; readonly daemonState?: string | null; readonly daemonStateVersion: number; readonly dataEncryptionKey?: string | null; readonly active: boolean; readonly activeAt: number; readonly createdAt: number; readonly updatedAt: number }
export interface DeleteMachine { readonly t: 'delete-machine'; readonly machineId: string }
export interface NewSession extends ApiSession { readonly t: 'new-session' }
export type UpdateBody = NewMessageUpdate | NewSession | UpdateSession | DeleteSession | UpdateMachine | NewMachine | DeleteMachine;
export interface WireUpdate { readonly id: string; readonly seq: number; readonly body: UpdateBody; readonly createdAt: number }
export interface SessionActivity { readonly type: 'activity'; readonly id: string; readonly active: boolean; readonly activeAt: number; readonly thinking?: boolean }
export interface MachineActivity { readonly type: 'machine-activity'; readonly id: string; readonly active: boolean; readonly activeAt: number }

/** Preserve additive fields; validate known fields per entry where typed by the wire. */
export type MessageMeta = JsonRecord;
export interface SessionMetadata extends JsonRecord {
  readonly path: string;
  readonly host: string;
  readonly name?: string;
  readonly homeDir?: string;
  readonly os?: string;
  readonly version?: string;
  readonly machineId?: string;
  readonly claudeSessionId?: string;
  readonly codexThreadId?: string;
  readonly summary?: JsonRecord;
}
export interface TextEvent { readonly t: 'text'; readonly text: string; readonly thinking?: boolean }
export interface ServiceEvent { readonly t: 'service'; readonly text: string }
export interface ToolCallStartEvent { readonly t: 'tool-call-start'; readonly call: string; readonly name: string; readonly title: string; readonly description: string; readonly args: JsonRecord }
export interface ToolCallEndEvent { readonly t: 'tool-call-end'; readonly call: string }
export interface FileImage { readonly width: number; readonly height: number; readonly thumbhash: string }
export interface FileEvent { readonly t: 'file'; readonly ref: string; readonly name: string; readonly size: number; readonly mimeType?: string; readonly image?: FileImage }
export interface TurnStartEvent { readonly t: 'turn-start' }
export interface StartEvent { readonly t: 'start'; readonly title?: string }
export interface TurnEndEvent { readonly t: 'turn-end'; readonly status: 'completed' | 'failed' | 'cancelled' }
export interface StopEvent { readonly t: 'stop' }
export type SessionEvent = TextEvent | ServiceEvent | ToolCallStartEvent | ToolCallEndEvent | FileEvent | TurnStartEvent | StartEvent | TurnEndEvent | StopEvent;
export interface SessionUsage extends JsonRecord {
  readonly input_tokens: number;
  readonly output_tokens: number;
  readonly cache_creation_input_tokens?: number;
  readonly cache_read_input_tokens?: number;
  readonly context_window?: number;
  readonly service_tier?: string;
}
export interface SessionEnvelope {
  readonly id: string;
  readonly time: number;
  readonly role: 'user' | 'agent';
  readonly turn?: string;
  readonly subagent?: string;
  readonly claudeUuid?: string;
  readonly codexItemId?: string;
  readonly usage?: SessionUsage;
  readonly ev: SessionEvent;
}
export interface LegacyUserText { readonly type: 'text'; readonly text: string }
export interface LegacyUserMessage { readonly role: 'user'; readonly content: LegacyUserText; readonly localKey?: string; readonly meta?: MessageMeta }
export interface LegacyAgentMessage { readonly role: 'agent'; readonly content: JsonRecord; readonly meta?: MessageMeta }
export interface SessionProtocolMessage { readonly role: 'session'; readonly content: SessionEnvelope; readonly meta?: MessageMeta }
export type MessageContent = LegacyUserMessage | LegacyAgentMessage | SessionProtocolMessage;
/** `type: 'message'` is the documented current output view; other legacy variants retain extras. */
export interface LegacyOutputMessage extends JsonRecord { readonly type: 'message'; readonly message: string }
export interface LegacyOutputData extends JsonRecord { readonly type: string }
export interface AgentQuestionForm { readonly questions: AgentQuestion[] }
export interface AgentCommunication {
  readonly kind: string;
  readonly createdAt?: number;
  readonly toolUseId?: string;
  readonly title?: string;
  readonly form?: AgentQuestionForm;
}
export interface AgentQuestion {
  readonly id: string;
  readonly header: string;
  readonly question: string;
  readonly options: AgentQuestionOption[];
  readonly multiSelect: boolean;
  readonly allowCustom?: boolean;
  readonly required?: boolean;
}
export interface AgentQuestionOption { readonly label: string; readonly description?: string }
export interface AgentQuestionAnswer { readonly options: string[]; readonly custom?: string }
export interface CompletedAgentCommunication extends AgentCommunication {
  readonly status: 'answered' | 'cancelled';
  readonly completedAt?: number;
  readonly answers?: Record<string, AgentQuestionAnswer>;
}
export type PermissionStatus = 'pending' | 'approved' | 'denied' | 'canceled';
export type PermissionDecision = 'approved' | 'approved_for_session' | 'denied' | 'abort';
export interface PermissionRequest { readonly tool: string; readonly arguments?: JsonValue; readonly createdAt?: number; readonly toolUseId?: string }
export interface CompletedPermissionRequest extends PermissionRequest {
  readonly status: 'approved' | 'denied' | 'canceled';
  readonly completedAt?: number;
  readonly reason?: string;
  readonly mode?: string;
  readonly allowedTools?: string[];
  readonly decision?: PermissionDecision;
}
export interface AgentState {
  readonly controlledByUser: boolean;
  readonly requests: Record<string, PermissionRequest>;
  readonly completedRequests: Record<string, CompletedPermissionRequest>;
  readonly communications: Record<string, AgentCommunication>;
  readonly completedCommunications: Record<string, CompletedAgentCommunication>;
}
export interface PermissionRpcParams {
  readonly id: string;
  readonly approved: boolean;
  readonly mode?: string;
  allowTools?: string[];
  readonly decision?: PermissionDecision;
  updatedInput?: JsonRecord;
}
export interface AbortRpcParams extends JsonRecord { readonly reason: string }
export interface RpcCall { readonly method: string; readonly params: string }
export interface RpcAck { readonly ok: boolean; readonly result?: JsonValue; readonly error?: string }
export interface RpcRouteRequest { readonly event: 'rpc-call' | 'rpc-request'; readonly method: string; readonly params?: JsonValue }
export interface RpcRouteResponse { readonly event: 'rpc-registered' | 'rpc-unregistered' | 'rpc-error'; readonly method?: string; readonly type?: 'register' | 'unregister'; readonly errorType?: 'register' | 'unregister'; readonly error?: string }
export interface AcknowledgedEvent extends JsonRecord { readonly success?: boolean; readonly error?: string }
export interface VersionedState { readonly version: number; readonly value?: string | null }
export interface UpdateStateAck { readonly result: 'success' | 'version-mismatch' | 'error'; readonly version?: number; readonly metadata?: string; readonly agentState?: string | null; readonly message?: string }
export interface UpdateSessionParams { readonly sid: string; readonly expectedVersion: number; readonly metadata: string }
export interface UpdateAgentStateParams { readonly sid: string; readonly expectedVersion: number; readonly agentState: string | null }
