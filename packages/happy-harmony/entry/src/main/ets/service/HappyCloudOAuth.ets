// Happy Cloud accounts split: accounts issues identity; only the API issues/refreshes the session.
import { JsonRecord } from '@happy/wire';
import { OAuthCodeAttempt, OAuthCrypto, OAuthMethod, OAuthSession, OAuthTransport, oauthIdentityToken, oauthPost } from './OAuthWire';

export const HappyCloudAccountsOrigin: string = 'https://auth.happy.engineering';
export const HappyCloudServerBase: string = 'happy-clusters.com';
export const HappyCloudApiOrigin: string = 'https://api.' + HappyCloudServerBase;
const CloudClient: string = 'happy';

interface CloudIdentityExchange {
  readonly id_token: string;
}

/** GitHub's browser path from SERVER-SIGN-IN.md; native providers and tenant issuance are separate flows. */
export class HappyCloudOAuth {
  private readonly transport: OAuthTransport;
  private readonly crypto: OAuthCrypto;
  private readonly now: () => number;

  constructor(transport: OAuthTransport, crypto: OAuthCrypto, now: () => number = Date.now) {
    this.transport = transport;
    this.crypto = crypto;
    this.now = now;
  }

  beginGitHub(): HappyCloudOAuthAttempt { return new HappyCloudOAuthAttempt(this.transport, this.crypto, this.now); }
}

export class HappyCloudOAuthAttempt {
  private readonly code: OAuthCodeAttempt;
  private readonly transport: OAuthTransport;
  private readonly now: () => number;

  constructor(transport: OAuthTransport, crypto: OAuthCrypto, now: () => number) {
    this.transport = transport;
    this.now = now;
    this.code = new OAuthCodeAttempt(new OAuthMethod('accounts', 'Happy Cloud',
      HappyCloudAccountsOrigin + '/authorize?provider=github', HappyCloudAccountsOrigin + '/token',
      CloudClient, null, 'openid'), crypto);
  }

  get authorizationUrl(): string { return this.code.authorizationUrl; }
  cancel(): void { this.code.cancel(); }

  async complete(callback: string): Promise<OAuthSession> {
    const identity: string = oauthIdentityToken(await this.code.exchange(this.transport, callback), CloudClient);
    this.code.assertNotCancelled();
    const body: CloudIdentityExchange = { id_token: identity };
    const answer: JsonRecord = await oauthPost(this.transport, HappyCloudApiOrigin + '/v1/session',
      JSON.stringify(body), 'application/json');
    this.code.assertNotCancelled();
    return OAuthSession.accept(answer, HappyCloudApiOrigin, HappyCloudApiOrigin + '/token', CloudClient,
      HappyCloudApiOrigin + '/', this.transport, this.now, false);
  }
}
