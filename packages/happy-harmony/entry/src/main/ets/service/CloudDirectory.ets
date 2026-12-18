import { JsonRecord, JsonValue, own } from '@happy/wire';
import { BoundOAuthApi } from './BoundOAuthApi';
import { HappyCloudApiOrigin, HappyCloudServerBase } from './HappyCloudOAuth';
import { isRecord } from './JsonAdapter';
import { OAuthResponse, OAuthSession, OAuthTransport, oauthObject, oauthText } from './OAuthWire';

export interface CloudServerEntry {
  id: string;
  name: string;
  displayName: string;
  origin: string;
}

export interface CloudServerList {
  servers: CloudServerEntry[];
  waitlist: boolean;
}

export type CloudNameAvailability = 'available' | 'taken' | 'reserved' | 'invalid';
export type CloudAdmission = 'active' | 'waitlisted' | 'banned';

export function validCloudName(value: string): boolean {
  return /^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$/.test(value);
}

function serverFrom(value: JsonValue | undefined): CloudServerEntry | null {
  if (!isRecord(value as Object | null)) return null;
  const record: JsonRecord = value as JsonRecord;
  const id: string = oauthText(record, 'id') ?? '';
  const name: string = oauthText(record, 'name') ?? '';
  if (!/^[A-Za-z0-9_-]{1,128}$/.test(id) || !validCloudName(name)) return null;
  const displayName: string = (oauthText(record, 'displayName') ?? '').trim().slice(0, 120);
  // The account API's listed URL is not the authority for a server's authentication audience.
  return { id, name, displayName: displayName || name, origin: 'https://' + name + '.' + HappyCloudServerBase };
}

function checkedReply(answer: OAuthResponse): JsonRecord {
  if (answer.status === 401) throw new Error('cloud_session_ended');
  if (answer.status === 429 || answer.status >= 500) throw new Error('oauth_unreachable');
  const root: JsonRecord | null = oauthObject(answer.body);
  if (root === null || answer.status < 200 || answer.status >= 300) throw new Error('cloud_request_failed');
  return root;
}

/** Cloud account credentials go only to the API; each server gets a separate audience-bound credential. */
export class CloudDirectory {
  private readonly account: BoundOAuthApi;
  private readonly transport: OAuthTransport;
  private readonly now: () => number;

  constructor(session: OAuthSession, transport: OAuthTransport, now: () => number = Date.now) {
    if (session.audience !== HappyCloudApiOrigin + '/') throw new Error('oauth_wrong_audience');
    this.account = new BoundOAuthApi(session, transport, now);
    this.transport = transport;
    this.now = now;
  }

  close(): void { this.account.close(); }

  async list(): Promise<CloudServerList> {
    const root: JsonRecord = checkedReply(await this.account.request('GET', '/v1/servers'));
    const rows: JsonValue | undefined = own(root, 'servers');
    if (!Array.isArray(rows)) throw new Error('cloud_request_failed');
    const servers: CloudServerEntry[] = [];
    const ids: Set<string> = new Set<string>();
    for (const row of rows) {
      const server: CloudServerEntry | null = serverFrom(row);
      if (server === null || ids.has(server.id)) continue;
      ids.add(server.id);
      servers.push(server);
    }
    return { servers, waitlist: own(root, 'server_waitlist') === true };
  }

  async availability(name: string): Promise<CloudNameAvailability> {
    if (!validCloudName(name)) return 'invalid';
    const root: JsonRecord = checkedReply(await this.account.request('GET', '/v1/servers/availability?name=' + name));
    if (own(root, 'available') === true) return 'available';
    const reason: string | null = oauthText(root, 'reason');
    if (reason === 'taken' || reason === 'reserved') return reason;
    return 'invalid';
  }

  async create(name: string): Promise<CloudServerEntry> {
    if (!validCloudName(name)) throw new Error('cloud_name_invalid');
    const answer: OAuthResponse = await this.account.request('POST', '/v1/servers', JSON.stringify({ name }));
    if (answer.status === 409) throw new Error('cloud_name_taken');
    const root: JsonRecord = checkedReply(answer);
    const server: CloudServerEntry | null = serverFrom(own(root, 'server'));
    if (server === null || server.name !== name) throw new Error('cloud_request_failed');
    return server;
  }

  async serverSession(server: CloudServerEntry): Promise<OAuthSession> {
    if (!validCloudName(server.name) || !/^[A-Za-z0-9_-]{1,128}$/.test(server.id)) throw new Error('cloud_request_failed');
    const origin: string = 'https://' + server.name + '.' + HappyCloudServerBase;
    const root: JsonRecord = checkedReply(await this.account.request('POST', '/v1/servers/' + server.id + '/token', '{}'));
    return OAuthSession.accept(root, origin, HappyCloudApiOrigin + '/token', 'happy', origin + '/',
      this.transport, this.now, false);
  }
}

export async function cloudAdmission(api: BoundOAuthApi): Promise<CloudAdmission> {
  const answer: OAuthResponse = await api.request('GET', '/v0/server/access', null, true);
  if (answer.status === 404) return 'active';
  const body: JsonRecord = checkedReply(answer);
  const value: string | null = oauthText(body, 'access');
  return value === 'active' || value === 'banned' ? value : 'waitlisted';
}
