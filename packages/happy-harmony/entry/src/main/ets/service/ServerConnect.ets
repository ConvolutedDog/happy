import { BoundOAuthApi } from './BoundOAuthApi';
import { CloudAdmission, CloudDirectory, CloudNameAvailability, CloudServerEntry, CloudServerList, cloudAdmission } from './CloudDirectory';
import { HappyCloudOAuth, HappyCloudOAuthAttempt } from './HappyCloudOAuth';
import { OAuthCrypto, OAuthMethod, OAuthSession, OAuthTransport } from './OAuthWire';
import { ServerAgentGrant, ServerProfileSuggestion } from './ServerAgentGrant';
import { ServerOAuth, ServerOAuthAttempt } from './ServerOAuth';
import { scannedTeamServer, TeamServerLink } from './TeamServerLink';

export type ServerConnectPhase = 'start' | 'methods' | 'browser' | 'working' | 'servers' | 'waiting' | 'banned' | 'profile' | 'failed';

export interface ServerConnectView {
  phase: ServerConnectPhase;
  mode: 'cloud' | 'team';
  error: string;
  name: string;
  methods: OAuthMethod[];
  servers: CloudServerEntry[];
  waitlist: boolean;
  suggestedName: string;
}

export function emptyServerConnect(): ServerConnectView {
  return { phase: 'start', mode: 'cloud', error: '', name: '', methods: [], servers: [], waitlist: false, suggestedName: '' };
}

/** Drive the UI without keeping browser codes, grants, or profile email in a view model. */
export class ServerConnect {
  private readonly oauth: ServerOAuth;
  private readonly cloudOAuth: HappyCloudOAuth;
  private readonly transport: OAuthTransport;
  private readonly publish: (view: ServerConnectView) => void;
  private readonly enter: (name: string, grant: ServerAgentGrant) => void;
  private cloudAttempt: HappyCloudOAuthAttempt | null = null;
  private teamAttempt: ServerOAuthAttempt | null = null;
  private directory: CloudDirectory | null = null;
  private team: TeamServerLink | null = null;
  private pending: BoundOAuthApi | null = null;
  private profile: ServerProfileSuggestion | null = null;
  private verified: boolean = false;
  private view: ServerConnectView = emptyServerConnect();
  private generation: number = 0;
  private checkingWaitlist: boolean = false;

  constructor(transport: OAuthTransport, crypto: OAuthCrypto, publish: (view: ServerConnectView) => void,
    enter: (name: string, grant: ServerAgentGrant) => void) {
    this.transport = transport;
    this.oauth = new ServerOAuth(transport, crypto);
    this.cloudOAuth = new HappyCloudOAuth(transport, crypto);
    this.publish = publish;
    this.enter = enter;
  }

  reset(): void {
    this.generation++;
    this.teamAttempt?.cancel();
    this.cloudAttempt?.cancel();
    this.teamAttempt = null;
    this.cloudAttempt = null;
    this.pending?.close();
    this.pending = null;
    this.directory?.close();
    this.directory = null;
    this.team = null;
    this.profile = null;
    this.verified = false;
    this.checkingWaitlist = false;
    this.view = emptyServerConnect();
    this.emit();
  }

  beginCloud(): string {
    this.reset();
    try {
      const attempt: HappyCloudOAuthAttempt = this.cloudOAuth.beginGitHub();
      this.cloudAttempt = attempt;
      this.show('browser');
      return attempt.authorizationUrl;
    } catch (error) {
      this.failed(error as Error);
      return '';
    }
  }

  async scanTeam(input: string): Promise<void> {
    this.reset();
    this.view.mode = 'team';
    const generation: number = this.generation;
    try {
      const selected: TeamServerLink = scannedTeamServer(input);
      this.team = selected;
      this.view.name = selected.origin;
      await this.discoverTeam(selected, generation);
    } catch (error) {
      if (generation === this.generation) this.failed(error as Error);
    }
  }

  beginTeam(method: OAuthMethod): string {
    const team: TeamServerLink | null = this.team;
    const advertised: OAuthMethod | undefined = this.view.methods.find((item: OAuthMethod): boolean => item.id === method.id);
    if (this.view.phase !== 'methods' || team === null || advertised === undefined) return '';
    try {
      const attempt: ServerOAuthAttempt = this.oauth.begin(team.origin, advertised);
      this.teamAttempt = attempt;
      this.show('browser');
      return attempt.authorizationUrl;
    } catch (error) {
      this.failed(error as Error);
      return '';
    }
  }

  cancelBrowser(): void {
    if (this.view.phase !== 'browser') return;
    this.generation++;
    this.teamAttempt?.cancel();
    this.cloudAttempt?.cancel();
    this.teamAttempt = null;
    this.cloudAttempt = null;
    this.show(this.view.mode === 'team' ? 'methods' : 'start');
  }

  async retry(): Promise<void> {
    if (this.view.phase !== 'failed') return;
    this.pending?.close();
    this.pending = null;
    this.profile = null;
    this.verified = false;
    this.cloudAttempt = null;
    this.teamAttempt = null;
    const generation: number = ++this.generation;
    if (this.view.mode === 'team' && this.team !== null) {
      try { await this.discoverTeam(this.team, generation); }
      catch (error) { if (generation === this.generation) this.failed(error as Error); }
    } else if (this.directory !== null && this.view.error !== 'cloud_session_ended' && this.view.error !== 'oauth_denied') {
      await this.refreshServers();
    } else this.reset();
  }

  browserFailed(): void {
    if (this.view.phase !== 'browser') return;
    this.teamAttempt?.cancel();
    this.cloudAttempt?.cancel();
    this.teamAttempt = null;
    this.cloudAttempt = null;
    this.failed(new Error('oauth_browser_failed'));
  }

  async callback(uri: string): Promise<void> {
    if (this.view.phase !== 'browser') return;
    const cloud: HappyCloudOAuthAttempt | null = this.cloudAttempt;
    const teamAttempt: ServerOAuthAttempt | null = this.teamAttempt;
    const team: TeamServerLink | null = this.team;
    const generation: number = this.generation;
    this.show('working');
    try {
      if (cloud !== null) {
        const session: OAuthSession = await cloud.complete(uri);
        if (generation !== this.generation) return;
        this.cloudAttempt = null;
        this.directory = new CloudDirectory(session, this.transport);
        await this.readList(generation);
      } else if (teamAttempt !== null && team !== null) {
        const session: OAuthSession = await teamAttempt.complete(uri);
        if (generation !== this.generation) return;
        this.teamAttempt = null;
        const api: BoundOAuthApi = new BoundOAuthApi(session, this.transport);
        this.pending = api;
        await this.profileOrOpen(api, generation);
      }
    } catch (error) {
      if (generation !== this.generation) return;
      if ((error as Error).message === 'oauth_callback_mismatch') {
        this.view.error = 'oauth_callback_mismatch';
        this.show('browser', false);
      } else {
        this.pending?.close();
        this.pending = null;
        this.failed(error as Error);
      }
    }
  }

  async refreshServers(): Promise<void> {
    if (this.directory === null || this.view.phase === 'working') return;
    const generation: number = this.generation;
    this.pending?.close();
    this.pending = null;
    this.profile = null;
    this.show('working');
    try { await this.readList(generation); }
    catch (error) { if (generation === this.generation) this.failed(error as Error); }
  }

  async checkName(value: string): Promise<CloudNameAvailability> {
    const directory: CloudDirectory | null = this.directory;
    if (directory === null) return 'invalid';
    return await directory.availability(value);
  }

  async createServer(name: string): Promise<void> {
    if (this.view.phase !== 'servers' || this.directory === null) return;
    const generation: number = this.generation;
    this.show('working');
    try {
      const server: CloudServerEntry = await this.directory.create(name);
      if (generation !== this.generation) return;
      this.view.servers = this.view.servers.concat([server]);
      await this.openServer(server, generation);
    } catch (error) { if (generation === this.generation) this.failed(error as Error); }
  }

  async selectServer(server: CloudServerEntry): Promise<void> {
    const listed: CloudServerEntry | undefined = this.view.servers.find((item: CloudServerEntry): boolean => item.id === server.id);
    if (this.view.phase !== 'servers' || this.directory === null || listed === undefined) return;
    const generation: number = this.generation;
    this.show('working');
    try { await this.openServer(listed, generation); }
    catch (error) { if (generation === this.generation) this.failed(error as Error); }
  }

  async recheckWaitlist(): Promise<void> {
    const api: BoundOAuthApi | null = this.pending;
    if (api === null || this.view.phase !== 'waiting' || this.checkingWaitlist) return;
    this.checkingWaitlist = true;
    const generation: number = this.generation;
    try { await this.admit(api, generation); }
    catch (error) {
      if (generation === this.generation && api === this.pending) {
        this.view.error = this.errorKey(error as Error);
        this.emit();
      }
    } finally { if (generation === this.generation) this.checkingWaitlist = false; }
  }

  async saveProfile(name: string): Promise<void> {
    const api: BoundOAuthApi | null = this.pending;
    if (this.view.phase !== 'profile' || api === null) return;
    const generation: number = this.generation;
    const grant: ServerAgentGrant = new ServerAgentGrant(api);
    this.show('working');
    try {
      await grant.saveName(name, this.profile?.email ?? '');
      if (generation !== this.generation || this.pending !== api) return;
      if (!this.verified) await grant.verifyInstallation(this.team?.instanceId ?? '');
      if (generation === this.generation && this.pending === api) this.open(grant);
    } catch (error) {
      if (generation !== this.generation || this.pending !== api) return;
      const key: string = this.errorKey(error as Error);
      if (key === 'team_server_wrong_installation' || key === 'oauth_denied') {
        this.pending.close();
        this.pending = null;
        this.failed(error as Error);
      } else {
        this.view.error = key;
        this.show('profile', false);
      }
    }
  }

  private async readList(generation: number): Promise<void> {
    if (this.directory === null) throw new Error('cloud_session_ended');
    const listing: CloudServerList = await this.directory.list();
    if (generation !== this.generation) return;
    this.view.servers = listing.servers;
    this.view.waitlist = listing.waitlist;
    this.show('servers');
  }

  private async discoverTeam(selected: TeamServerLink, generation: number): Promise<void> {
    this.show('working');
    const methods: OAuthMethod[] = await this.oauth.discover(selected.origin);
    if (generation !== this.generation) return;
    this.view.methods = methods;
    this.show('methods');
  }

  private async openServer(server: CloudServerEntry, generation: number): Promise<void> {
    const directory: CloudDirectory | null = this.directory;
    if (directory === null) throw new Error('cloud_session_ended');
    this.view.name = server.displayName;
    this.emit();
    const session: OAuthSession = await directory.serverSession(server);
    if (generation !== this.generation) return;
    const api: BoundOAuthApi = new BoundOAuthApi(session, this.transport);
    this.pending?.close();
    this.pending = api;
    this.verified = false;
    await this.admit(api, generation);
  }

  private async admit(api: BoundOAuthApi, generation: number): Promise<void> {
    const access: CloudAdmission = await cloudAdmission(api);
    if (generation !== this.generation || api !== this.pending) return;
    if (access === 'active') await this.profileOrOpen(api, generation);
    else this.show(access === 'waitlisted' ? 'waiting' : 'banned');
  }

  private async profileOrOpen(api: BoundOAuthApi, generation: number): Promise<void> {
    if (generation !== this.generation || api !== this.pending) return;
    const grant: ServerAgentGrant = new ServerAgentGrant(api);
    const profileRequired: boolean = await grant.profileRequired();
    if (generation !== this.generation || api !== this.pending) return;
    const verified: boolean = await grant.verifyInstallation(this.team?.instanceId ?? '', profileRequired);
    if (generation !== this.generation || api !== this.pending) return;
    this.verified = verified;
    if (!profileRequired) { this.open(grant); return; }
    const suggestion: ServerProfileSuggestion = await grant.suggestedProfile();
    if (generation !== this.generation || api !== this.pending) return;
    this.profile = suggestion;
    this.view.suggestedName = suggestion.name;
    this.show('profile');
  }

  private open(grant: ServerAgentGrant): void {
    this.pending = null; // Ownership passes to the workspace.
    this.profile = null;
    this.verified = false;
    this.show(this.view.mode === 'cloud' ? 'servers' : 'methods');
    this.enter(this.view.name, grant);
  }

  private errorKey(error: Error): string {
    return /^(oauth_|cloud_|team_)[a-z_]+$/.test(error.message) ? error.message : 'oauth_unreachable';
  }

  private failed(error: Error): void {
    this.view.error = this.errorKey(error);
    this.show('failed', false);
  }

  private show(phase: ServerConnectPhase, clear: boolean = true): void {
    if (clear) this.view.error = '';
    this.view.phase = phase;
    this.emit();
  }

  private emit(): void {
    this.publish({ phase: this.view.phase, mode: this.view.mode, error: this.view.error, name: this.view.name,
      methods: this.view.methods, servers: this.view.servers, waitlist: this.view.waitlist, suggestedName: this.view.suggestedName });
  }
}
