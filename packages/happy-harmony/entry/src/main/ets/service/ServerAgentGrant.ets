import { JsonRecord, JsonValue, own } from '@happy/wire';
import { AgentApiReply, AgentApiTransport } from './AgentApi';
import { BoundOAuthApi } from './BoundOAuthApi';
import { OAuthResponse, oauthObject, oauthText } from './OAuthWire';

export interface ServerProfileSuggestion { name: string; email: string }

/** Team and Cloud grants are not interchangeable with direct device tokens or relay keys. */
export class ServerAgentGrant implements AgentApiTransport {
  private readonly api: BoundOAuthApi;

  constructor(api: BoundOAuthApi) { this.api = api; }

  async request(method: string, route: string, body?: string): Promise<AgentApiReply> {
    const response: OAuthResponse = await this.api.request(method, route, body ?? null, true);
    return { status: response.status, body: response.body };
  }

  async verifyInstallation(expected: string, beforeProfile: boolean = false): Promise<boolean> {
    const reply: OAuthResponse = await this.api.request('GET', '/v0/health', null, true);
    const health: JsonRecord | null = oauthObject(reply.body);
    if (beforeProfile && (reply.status === 401 ||
      (reply.status === 403 && health !== null && oauthText(health, 'code') === 'profile_required'))) return false;
    if (reply.status === 401) throw new Error('oauth_denied');
    if (reply.status === 429 || reply.status >= 500) throw new Error('oauth_unreachable');
    if (reply.status !== 200 || health === null) throw new Error('team_server_health_failed');
    const installed: string | null = oauthText(health, 'instanceId');
    if (installed === null || (expected.length > 0 && installed !== expected)) throw new Error('team_server_wrong_installation');
    return true;
  }

  async profileRequired(): Promise<boolean> {
    const reply: OAuthResponse = await this.api.request('GET', '/v0/authentication', null, true);
    const auth: JsonRecord | null = oauthObject(reply.body);
    if (reply.status === 429 || reply.status >= 500) throw new Error('oauth_unreachable');
    if (reply.status !== 200 || auth === null || own(auth, 'authenticated') !== true) throw new Error('oauth_denied');
    return (oauthText(auth, 'userId') ?? '').length === 0;
  }

  async suggestedProfile(): Promise<ServerProfileSuggestion> {
    try {
      const reply: OAuthResponse = await this.api.request('GET', '/v0/profile', null, true);
      const root: JsonRecord | null = oauthObject(reply.body);
      const nested: JsonValue | undefined = root === null ? undefined : own(root, 'profile');
      if (reply.status === 200 && nested !== undefined && nested !== null && typeof nested === 'object' && !Array.isArray(nested)) {
        const profile: JsonRecord = nested as JsonRecord;
        return { name: (oauthText(profile, 'name') ?? '').trim().slice(0, 100),
          email: (oauthText(profile, 'email') ?? '').trim().slice(0, 254) };
      }
    } catch (_error) {}
    return { name: '', email: '' };
  }

  async saveName(name: string, email: string): Promise<void> {
    const value: string = name.trim();
    if (value.length === 0 || value.length > 100 || /[\u0000-\u001f\u007f]/.test(value)) throw new Error('team_profile_name_invalid');
    const fields: JsonRecord = { name: value };
    if (email.length > 0) fields['email'] = email;
    const reply: OAuthResponse = await this.api.request('PATCH', '/v0/profile', JSON.stringify(fields), true);
    if (reply.status === 401) throw new Error('oauth_denied');
    if (reply.status === 429 || reply.status >= 500) throw new Error('oauth_unreachable');
    if (reply.status !== 200) throw new Error('team_profile_save_failed');
  }

  close(): void { this.api.close(); }
}
