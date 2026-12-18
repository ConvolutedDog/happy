import { JsonRecord, JsonValue, own } from '@happy/wire';
import { isRecord } from './JsonAdapter';

export function agentObject(value: JsonValue | undefined): JsonRecord | null {
  return isRecord(value) ? value as JsonRecord : null;
}

function objectAt(value: JsonRecord, key: string): JsonRecord | null {
  return agentObject(own(value, key));
}

function arrayAt(value: JsonRecord, key: string): JsonValue[] | null {
  const field: JsonValue | undefined = own(value, key);
  return Array.isArray(field) ? field as JsonValue[] : null;
}

function objectsAt(value: JsonRecord, key: string): JsonRecord[] {
  const out: JsonRecord[] = [];
  for (const item of arrayAt(value, key) ?? []) {
    const object: JsonRecord | null = agentObject(item);
    if (object !== null) out.push(object);
  }
  return out;
}

export function agentString(value: JsonRecord, key: string): string | null {
  const field: JsonValue | undefined = own(value, key);
  return typeof field === 'string' ? field : null;
}

function timeAt(value: JsonRecord, key: string): number | null {
  const field: JsonValue | undefined = own(value, key);
  return typeof field === 'number' && Number.isSafeInteger(field) ? field : null;
}

function flagAt(value: JsonRecord, key: string): boolean | null {
  const field: JsonValue | undefined = own(value, key);
  return typeof field === 'boolean' ? field : null;
}

export class AgentCapabilities {
  readonly messageWindow: boolean;
  readonly reactions: boolean;
  readonly pins: boolean;
  readonly typing: boolean;
  readonly reads: boolean;
  readonly mentions: boolean;
  readonly searchV2: boolean;
  readonly inbox: boolean;
  readonly readReceipts: boolean;
  readonly search: boolean;
  readonly messagePartials: boolean;
  readonly taskDrafts: boolean;

  constructor(health: JsonRecord | null) {
    const flags: JsonRecord = health === null ? {} : objectAt(health, 'capabilities') ?? {};
    this.messageWindow = flagAt(flags, 'messageWindow') === true;
    this.reactions = flagAt(flags, 'reactions') === true;
    this.pins = flagAt(flags, 'messagePins') === true;
    this.typing = flagAt(flags, 'typing') === true;
    this.reads = flagAt(flags, 'conversationReads') === true;
    this.mentions = flagAt(flags, 'conversationMentions') === true;
    this.searchV2 = flagAt(flags, 'searchV2') === true;
    this.inbox = flagAt(flags, 'inbox') === true;
    this.readReceipts = flagAt(flags, 'readReceipts') === true;
    this.search = flagAt(flags, 'search') === true;
    this.messagePartials = flagAt(flags, 'messagePartials') === true;
    this.taskDrafts = flagAt(flags, 'taskDrafts') === true;
  }
}

export interface AgentMode {
  readonly providerId: string;
  readonly modelId: string;
  readonly effort: string;
  readonly serviceTier: string | null;
  readonly permissionMode: string;
}

export function agentPermission(mode: string | null): string {
  return mode === 'full_access' ? 'full_access' : 'auto';
}

function modeOf(object: JsonRecord | null): AgentMode | null {
  if (object === null) return null;
  const providerId: string | null = agentString(object, 'providerId');
  const modelId: string | null = agentString(object, 'modelId');
  const effort: string | null = agentString(object, 'effort');
  const permission: string | null = agentString(object, 'permissionMode');
  if (!providerId || !modelId || !effort || permission === null) return null;
  return { providerId, modelId, effort, serviceTier: agentString(object, 'serviceTier'), permissionMode: agentPermission(permission) };
}

/** Defaults from bootstrap config (or the standalone config response), without inventing a model. */
export function agentDefaultMode(config: JsonRecord | null): AgentMode | null {
  if (config === null) return null;
  const root: JsonRecord = objectAt(config, 'config') ?? config;
  const defaults: JsonRecord | null = objectAt(root, 'defaults');
  if (defaults === null) return null;
  const providerId: string | null = agentString(defaults, 'providerId');
  const modelId: string | null = agentString(defaults, 'modelId');
  if (!providerId || !modelId) return null;
  const models: JsonRecord = objectAt(root, 'models') ?? {};
  const model: JsonRecord = objectAt(models, modelId) ?? {};
  return { providerId, modelId, effort: agentString(defaults, 'effort') ?? agentString(model, 'defaultEffort') ?? 'medium',
    serviceTier: agentString(defaults, 'serviceTier'), permissionMode: agentPermission(agentString(defaults, 'permissionMode')) };
}

export interface AgentThread {
  readonly id: string;
  readonly version: string | null;
  readonly title: string | null;
  readonly status: string;
  readonly workspaceId: string | null;
  readonly parentAgentId: string | null;
  readonly rootAgentId: string | null;
  readonly subtask: boolean;
  readonly visible: boolean;
  readonly archived: boolean;
  readonly sendable: boolean;
  readonly working: boolean;
  readonly pendingQuestionId: string | null;
  readonly unread: JsonRecord | null;
  readonly orderKey: string | null;
  readonly createdAt: number | null;
  readonly updatedAt: number | null;
  readonly raw: JsonRecord;
}

function threadOf(raw: JsonRecord, conversation: boolean): AgentThread | null {
  const id: string | null = agentString(raw, 'id');
  if (!id) return null;
  const status: string = agentString(raw, 'status') ?? 'idle';
  const parentAgentId: string | null = agentString(raw, 'parentAgentId');
  const archived: boolean = timeAt(raw, 'archivedAt') !== null || timeAt(raw, 'archivingAt') !== null;
  const subtask: boolean = flagAt(raw, 'subtask') === true;
  return {
    id, version: agentString(raw, 'version'), title: agentString(raw, 'title'), status, parentAgentId, archived, subtask,
    workspaceId: agentString(raw, 'workspaceId'), rootAgentId: agentString(raw, 'rootAgentId'),
    visible: flagAt(raw, 'userVisible') ?? parentAgentId === null,
    sendable: flagAt(raw, 'canSendMessages') ?? ((parentAgentId === null || (conversation && subtask)) && !archived),
    working: status !== 'idle', pendingQuestionId: agentString(raw, 'pendingQuestionId'), unread: objectAt(raw, 'unread'),
    orderKey: agentString(raw, 'orderKey'), createdAt: timeAt(raw, 'createdAt'), updatedAt: timeAt(raw, 'updatedAt'), raw
  };
}

/** Catalog owners keep their full objects; repeated embedded agents are indexed by newest version. */
export class AgentCatalog {
  readonly raw: JsonRecord;
  readonly projects: JsonRecord[];
  readonly workspaces: JsonRecord[];
  readonly bots: JsonRecord[];
  readonly tasks: JsonRecord[];
  readonly taskMemberships: JsonRecord[];
  readonly surfaces: JsonRecord[] | null;
  readonly profile: JsonRecord | null;
  readonly config: JsonRecord | null;
  readonly health: JsonRecord | null;
  readonly cursor: string | null;
  readonly capabilities: AgentCapabilities;
  readonly defaultMode: AgentMode | null;
  readonly agents: Map<string, AgentThread> = new Map<string, AgentThread>();
  private readonly rootOwners: Map<string, string> = new Map<string, string>();

  constructor(raw: JsonRecord) {
    this.raw = raw;
    this.projects = objectsAt(raw, 'projects');
    this.workspaces = objectsAt(raw, 'workspaces');
    this.bots = objectsAt(raw, 'bots');
    this.tasks = objectsAt(raw, 'tasks');
    this.taskMemberships = objectsAt(raw, 'taskMemberships');
    this.surfaces = arrayAt(raw, 'surfaces') === null ? null : objectsAt(raw, 'surfaces');
    this.profile = objectAt(raw, 'profile');
    this.config = objectAt(raw, 'config');
    this.health = objectAt(raw, 'health');
    this.cursor = agentString(raw, 'cursor') || null;
    this.capabilities = new AgentCapabilities(this.health);
    this.defaultMode = agentDefaultMode(this.config);
    const groups: JsonRecord[][] = [this.projects, this.workspaces, this.bots, this.tasks];
    for (const group of groups) {
      for (const owner of group) {
        if (!agentString(owner, 'id')) continue;
        for (const agent of objectsAt(owner, 'agents')) this.index(agent);
        const one: JsonRecord | null = objectAt(owner, 'agent');
        if (one !== null) this.index(one);
      }
    }
    for (const owner of this.bots.concat(this.tasks)) {
      const ownerId: string | null = agentString(owner, 'id');
      const agent: JsonRecord | null = objectAt(owner, 'agent');
      const agentId: string | null = agent === null ? null : agentString(agent, 'id');
      if (ownerId && agentId) this.rootOwners.set(agentId, ownerId);
    }
  }

  /** Workspace on a paired daemon, or on a workspaceless server the root's owner (or root id). */
  conversationId(agent: AgentThread): string {
    const root: string = agent.rootAgentId ?? agent.id;
    return agent.workspaceId ?? this.rootOwners.get(root) ?? root;
  }

  private index(raw: JsonRecord): void {
    const agent: AgentThread | null = threadOf(raw, false);
    if (agent === null) return;
    for (const subtask of objectsAt(raw, 'subtasks')) this.index(subtask);
    const current: AgentThread | undefined = this.agents.get(agent.id);
    const version: string | null = current?.version ?? null;
    if (version === null || (agent.version !== null && agent.version >= version)) this.agents.set(agent.id, agent);
  }
}

export interface AgentMessage {
  readonly id: string;
  readonly serverId: string | null;
  readonly role: string;
  readonly createdAt: number;
  readonly content: JsonRecord[];
  readonly text: string;
  readonly status: string | null;
  readonly runId: string | null;
  readonly userId: string | null;
  readonly undisplayable: string | null;
  readonly raw: JsonRecord | null;
}

/** Keep a bad row in place without exposing its contents or losing the rest of the history. */
export function agentMessage(value: JsonValue | undefined, fallbackId: string): AgentMessage {
  const raw: JsonRecord = agentObject(value) ?? {};
  const serverId: string | null = agentString(raw, 'id');
  const role: string | null = agentString(raw, 'role');
  const createdAt: number | null = timeAt(raw, 'createdAt');
  const metadata: JsonRecord | null = objectAt(raw, 'metadata');
  const blocks: JsonValue[] | null = arrayAt(raw, 'content');
  const content: JsonRecord[] = [];
  const text: string[] = [];
  let problem: string | null = null;
  if (serverId === null || role === null || !['user', 'agent', 'system', 'service'].includes(role) ||
    createdAt === null || metadata === null || blocks === null) problem = 'message_shape';
  if (problem === null && blocks !== null) {
    for (const item of blocks) {
      const block: JsonRecord | null = agentObject(item);
      const type: string | null = block === null ? null : agentString(block, 'type');
      if (block === null || type === null) { problem = 'message_block'; break; }
      if (type === 'text') {
        const words: string | null = agentString(block, 'text');
        if (words === null) { problem = 'message_block'; break; }
        text.push(words);
      }
      content.push(block);
    }
  }
  return {
    id: serverId ?? fallbackId, serverId, role: role ?? 'agent', createdAt: createdAt ?? 0,
    content: problem === null ? content : [], text: problem === null ? text.join('\n') : '',
    status: agentString(raw, 'status'), runId: agentString(raw, 'runId'),
    userId: problem === null && metadata !== null ? agentString(metadata, 'userId') : null,
    undisplayable: problem, raw: problem === null ? raw : null
  };
}

export interface AgentRun {
  readonly id: string;
  readonly status: string;
  readonly startedAt: number | null;
  readonly endedAt: number | null;
  readonly reason: string | null;
  readonly standalone: boolean;
  readonly messages: AgentMessage[];
}

export interface AgentMessagesPage {
  readonly runs: AgentRun[];
  readonly hasMore: boolean;
  readonly cursor: string | null;
}

function messageList(values: JsonValue[], prefix: string): AgentMessage[] {
  return values.map((value: JsonValue, index: number): AgentMessage => agentMessage(value, prefix + ':' + index.toString()));
}

export function agentMessagesPage(root: JsonRecord): AgentMessagesPage | null {
  if (arrayAt(root, 'runs') === null) return null;
  const runs: AgentRun[] = [];
  for (const value of objectsAt(root, 'runs')) {
    const id: string | null = agentString(value, 'id');
    if (id === null) continue;
    runs.push({ id, status: agentString(value, 'status') ?? 'completed', startedAt: timeAt(value, 'startedAt'),
      endedAt: timeAt(value, 'endedAt'), reason: agentString(value, 'reason'), standalone: agentString(value, 'kind') === 'standalone',
      messages: messageList(arrayAt(value, 'messages') ?? [], id) });
  }
  return { runs, hasMore: flagAt(root, 'hasMore') === true, cursor: agentString(root, 'cursor') };
}

export interface AgentDraft {
  readonly text: string | null;
  readonly mode: AgentMode | null;
  readonly updatedAt: number | null;
}

export interface AgentConversationBootstrap {
  readonly agent: AgentThread;
  readonly mode: AgentMode | null;
  readonly draft: AgentDraft | null;
  readonly pending: AgentMessage[];
  readonly cursor: string | null;
  readonly slashCommands: JsonRecord[] | null;
  readonly context: JsonRecord | null;
}

export function agentConversationBootstrap(root: JsonRecord): AgentConversationBootstrap | null {
  const raw: JsonRecord | null = objectAt(root, 'agent');
  const agent: AgentThread | null = raw === null ? null : threadOf(raw, true);
  if (agent === null) return null;
  const entry: JsonRecord | null = objectAt(root, 'draft');
  const value: JsonRecord | null = entry === null ? null : objectAt(entry, 'value');
  const draft: AgentDraft | null = entry === null ? null : {
    text: value === null ? null : agentString(value, 'text'), mode: modeOf(value), updatedAt: timeAt(entry, 'updatedAt')
  };
  return { agent, mode: modeOf(objectAt(root, 'mode')), draft, pending: messageList(arrayAt(root, 'pending') ?? [], 'pending'),
    cursor: agentString(root, 'cursor'), slashCommands: arrayAt(root, 'slashCommands') === null ? null : objectsAt(root, 'slashCommands'),
    context: objectAt(root, 'context') };
}
