import { OAuthEndpoint, OAuthResponse, OAuthSession, OAuthTransport, oauthEndpoint } from './OAuthWire';

/** One authenticated audience, with a single refresh in flight and no credentials on redirects. */
export class BoundOAuthApi {
  private session: OAuthSession | null;
  private readonly origin: string;
  private readonly transport: OAuthTransport;
  private readonly now: () => number;
  private pendingRefresh: Promise<OAuthSession> | null = null;

  constructor(session: OAuthSession, transport: OAuthTransport, now: () => number = Date.now) {
    const target: OAuthEndpoint | null = oauthEndpoint(session.audience);
    if (target === null || target.href !== target.origin + '/' || !target.origin.startsWith('https://')) {
      throw new Error('oauth_wrong_audience');
    }
    this.origin = target.origin;
    this.session = session;
    this.transport = transport;
    this.now = now;
  }

  close(): void { this.session = null; }

  /** Call after installation/member verification, before handing the API to the workspace. */
  async sessionForStorage(): Promise<OAuthSession> {
    if (this.pendingRefresh !== null) await this.pendingRefresh;
    return this.current();
  }

  async request(method: string, route: string, body: string | null = null, agent: boolean = false): Promise<OAuthResponse> {
    if (!/^\/(v0|v1)\//.test(route) || /[\\#\x00-\x20\x7f]/.test(route)) throw new Error('oauth_invalid_request');
    const target: OAuthEndpoint | null = oauthEndpoint(this.origin + route);
    if (target === null || target.origin !== this.origin || target.href !== this.origin + route) throw new Error('oauth_invalid_request');
    let active: OAuthSession = this.current();
    if (active.expiresAtMs !== null && active.expiresAtMs - this.now() <= 60000 && active.canRefresh) {
      active = await this.renew(active);
    }
    let answer: OAuthResponse = await this.send(active, method, target.href, body, agent);
    if (answer.status === 401 && active.canRefresh) {
      active = await this.renew(active);
      answer = await this.send(active, method, target.href, body, agent);
    }
    if (answer.status === 401) await active.endCloudAccount();
    this.current();
    return answer;
  }

  private async send(session: OAuthSession, method: string, address: string, body: string | null,
    agent: boolean): Promise<OAuthResponse> {
    this.current();
    const headers: Map<string, string> = new Map<string, string>();
    headers.set('Authorization', 'Bearer ' + session.accessToken);
    headers.set('Accept', 'application/json');
    if (agent) headers.set('Happy-Protocol', '35');
    if (body !== null) headers.set('Content-Type', 'application/json');
    const answer: OAuthResponse = await this.transport.sendWithoutRedirect({ method, url: address, headers, body });
    this.current();
    return answer;
  }

  private current(): OAuthSession {
    if (this.session === null) throw new Error('oauth_cancelled');
    this.session.assertUsable();
    return this.session;
  }

  private async renew(old: OAuthSession): Promise<OAuthSession> {
    const active: OAuthSession = this.current();
    if (active !== old) return active;
    if (this.pendingRefresh !== null) return await this.pendingRefresh;
    const refresh: Promise<OAuthSession> = old.refresh().then((next: OAuthSession): OAuthSession => {
      this.current();
      if (next.audience !== old.audience) throw new Error('oauth_wrong_audience');
      this.session = next;
      return next;
    });
    this.pendingRefresh = refresh;
    try { return await refresh; }
    finally { if (this.pendingRefresh === refresh) this.pendingRefresh = null; }
  }
}
