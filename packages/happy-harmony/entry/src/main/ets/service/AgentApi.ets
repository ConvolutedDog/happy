import { JsonRecord, JsonValue, own } from '@happy/wire';
import { parse } from './JsonAdapter';
import {
  AgentCapabilities, AgentCatalog, AgentConversationBootstrap, AgentMessage, AgentMessagesPage, AgentMode,
  agentConversationBootstrap, agentDefaultMode, agentMessage, agentMessagesPage, agentObject, agentPermission, agentString
} from './AgentApiWire';
import { agentMentionIds } from './AgentMentions';

export { AgentCapabilities, AgentCatalog };
export type { AgentConversationBootstrap, AgentMessage, AgentMessagesPage, AgentMode, AgentRun, AgentThread } from './AgentApiWire';

export interface AgentApiReply {
  readonly status: number;
  readonly body: string;
}

/** One account's already-authorized HTTPS link; no redirects or automatic replay. */
export interface AgentApiTransport {
  request(method: string, route: string, body?: string): Promise<AgentApiReply>;
}

export type AgentApiFailure = 'invalid_request' | 'unavailable' | 'invalid_response' | 'revoked' | 'http';

/** Never put remote error text, account details, or the request URL into the exception message. */
export class AgentApiError extends Error {
  readonly reason: AgentApiFailure;
  readonly status: number;
  readonly code: string | null;

  constructor(reason: AgentApiFailure, status: number = 0, code: string | null = null) {
    super('agent_api_' + reason);
    this.reason = reason;
    this.status = status;
    this.code = code;
  }
}

export interface AgentConversation {
  readonly bootstrap: AgentConversationBootstrap;
  readonly history: AgentMessagesPage;
}

function agentEscapeId(id: string): string {
  if (!id || id === '.' || id === '..') throw new AgentApiError('invalid_request');
  try {
    // Match Android's URLEncoder (space as %20), with exactly one path segment.
    return encodeURIComponent(id).replace(/[!'()~]/g, (c: string): string => '%' + c.charCodeAt(0).toString(16).toUpperCase());
  } catch (_error) { throw new AgentApiError('invalid_request'); }
}

function agentPath(id: string): string { return '/v0/agents/' + agentEscapeId(id); }

function replyObject(body: string): JsonRecord | null {
  try { return agentObject(parse(body)); } catch (_error) { return null; }
}

/** Device-token API for a single saved Happy Agent connection. Create a new client when the account changes. */
export class AgentApi {
  private readonly transport: AgentApiTransport;
  private features: AgentCapabilities = new AgentCapabilities(null);
  private catalogRequested: number = 0;
  private catalogApplied: number = 0;

  constructor(transport: AgentApiTransport) { this.transport = transport; }

  async loadCatalog(): Promise<AgentCatalog> {
    const request: number = ++this.catalogRequested;
    const snapshot: AgentCatalog = new AgentCatalog(await this.call('GET', '/v0/bootstrap/desktop'));
    if (request > this.catalogApplied) {
      this.catalogApplied = request;
      this.features = snapshot.capabilities;
    }
    return snapshot;
  }

  /** Optional configuration read if neither the conversation nor desktop bootstrap provided a mode. */
  async loadDefaultMode(): Promise<AgentMode | null> {
    return agentDefaultMode(await this.call('GET', '/v0/config'));
  }

  async loadConversation(agentId: string): Promise<AgentConversation> {
    const route: string = agentPath(agentId);
    // Neither response substitutes for the other: pending sends and the draft are in bootstrap,
    // while the completed/active runs are in the latest page. Both keep their own cursors.
    const replies: JsonRecord[] = await Promise.all([
      this.call('GET', route + '/bootstrap'), this.call('GET', route + '/messages?limit=100&omitToolData=true')
    ]);
    const bootstrap: AgentConversationBootstrap | null = agentConversationBootstrap(replies[0]);
    const history: AgentMessagesPage | null = agentMessagesPage(replies[1]);
    if (bootstrap === null || bootstrap.agent.id !== agentId || history === null) throw new AgentApiError('invalid_response');
    return { bootstrap, history };
  }

  async loadHistory(agentId: string, before: string | null = null): Promise<AgentMessagesPage> {
    const path: string = agentPath(agentId) + '/messages?limit=100' +
      (before === null ? '' : '&before=' + agentEscapeId(before)) + '&omitToolData=true';
    const page: AgentMessagesPage | null = agentMessagesPage(await this.call('GET', path));
    if (page === null) throw new AgentApiError('invalid_response');
    return page;
  }

  /** Send plain text. On retry after an uncertain result, reuse the same client-chosen id. */
  async send(agentId: string, id: string, text: string, mode: AgentMode): Promise<AgentMessage | null> {
    const route: string = agentPath(agentId);
    if (!/^[a-z][a-z0-9]+$/.test(id) || text.trim().length === 0 || !mode.providerId || !mode.modelId || !mode.effort) {
      throw new AgentApiError('invalid_request');
    }
    const metadata: JsonRecord = { composer: 'mobile' };
    const wireMode: JsonRecord = {
      providerId: mode.providerId, modelId: mode.modelId, effort: mode.effort,
      serviceTier: mode.serviceTier ?? null, permissionMode: agentPermission(mode.permissionMode)
    };
    const payload: JsonRecord = { id, text, delivery: 'steer', clientMetadata: metadata, mode: wireMode };
    // deviceId is added by Android only after /v0/environment succeeds. This
    // client does not report an environment yet, so never send a stored deviceId here.
    if (this.features.mentions) {
      const mentions: string[] = agentMentionIds(text);
      if (mentions.length > 0) payload['mentions'] = mentions;
    }
    const reply: JsonRecord = await this.call('POST', route + '/send', JSON.stringify(payload));
    const message: JsonValue | undefined = own(reply, 'message');
    if (message === undefined || message === null) return null;
    const decoded: AgentMessage = agentMessage(message, id);
    if (decoded.serverId !== null && decoded.serverId !== id) throw new AgentApiError('invalid_response');
    return decoded;
  }

  private async call(method: string, route: string, body?: string): Promise<JsonRecord> {
    let response: AgentApiReply;
    try { response = await this.transport.request(method, route, body); }
    catch (error) {
      if (error instanceof AgentApiError) throw error;
      throw new AgentApiError('unavailable');
    }
    if (response.status === 401) throw new AgentApiError('revoked', 401);
    if (response.status < 200 || response.status >= 300) {
      const problem: JsonRecord | null = replyObject(response.body);
      const code: string | null = problem === null ? null : agentString(problem, 'code');
      throw new AgentApiError('http', response.status, code !== null && /^[A-Za-z0-9_-]{1,40}$/.test(code) ? code : null);
    }
    if (method === 'POST' && response.body.length === 0) return {};
    const json: JsonRecord | null = replyObject(response.body);
    if (json === null) throw new AgentApiError('invalid_response', response.status);
    return json;
  }
}
