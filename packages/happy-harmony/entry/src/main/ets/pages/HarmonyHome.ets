
import { common } from '@kit.AbilityKit';
import { KeyboardAvoidMode, LengthMetrics } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { appServices } from '../service/AppRuntime';
import { PendingApproval, RelayReceivedAttachment, RelayRewindPoint, ServiceModel, SessionSummary } from '../service/AppServices';
import { absoluteProjectPath, CliHarness, CliMachine, CliSpawnResult } from '../service/RelayMachines';
import { deepLinkTarget } from '../service/ServiceGuards';
import { QrScanResult, scanQrCode } from '../platform/NativeQrScanner';
import { SystemDeepLink, systemDeepLinkInbox } from '../platform/SystemDeepLinks';
import { RelayQuestionAnswer, RelayQuestionForm } from '../service/RelayQuestions';
import { CliLifecycleResult } from '../service/SessionLifecycle';
import { DEFAULT_SERVER, Page, UiChatItem, UiMarkdownLine, UiMarkdownRun, UiSessionRow } from './UiModel';
import { activeFilter, chatRows, connectionLabel, errorLabel, markdownLines, oneLine, outboxLabel, sessionRows,
  sessionGrant, textRevision } from './UiFormatter';
import { FormatAge, LanguageOption, LanguageOptions, Translate, UiLocalization } from './UiLocalization';
import { ArchiveRow, archiveListRows, checkoutTabs, groupRelaySessions, ProjectListRow, projectListRows, searchSessions } from './ProjectHome';
import { SessionGrouping, ThemeChoice, UiPreferences } from './UiPreferences';
import { RelayQuestionCard } from './RelayQuestionCard';
import { RelayChange, RelayDiffRow, RelayFileEntry, RelayFileView, workspaceDiffRows } from '../service/RelayWorkspace';
import { AgentAccountStore, SavedAgent, SavedAgentSummary } from '../service/AgentAccountStore';
import { NativeAgentPairingCrypto } from '../service/NativeAgentPairingCrypto';
import { AgentEnrollment, emptyEnrollment, EnrollmentView } from '../service/AgentEnrollment';
import { AgentPairingLink } from '../service/AgentPairingLink';
import { AgentPairingSession } from '../service/AgentPairingSession';
import { NativeAgentHttps } from '../api/NativeAgentHttps';
import { NativeAgentApiHttps, newAgentMessageId } from '../api/NativeAgentApiHttps';
import { AgentApi, AgentMessage, AgentThread } from '../service/AgentApi';
import { AgentWorkspace, AgentWorkspaceView, emptyAgentWorkspace } from '../service/AgentWorkspace';
import { HarmonyAssetCustody } from '../store/AssetCustody';
import { RelayAttachmentCountLimit, RelayAttachmentDraft, RelayAttachmentSend } from '../service/RelayAttachments';
import { PickRelayImagesResult, pickRelayImages } from '../platform/NativeAttachmentPicker';
import { decodeAttachmentPreview } from '../platform/NativeAttachmentPreview';
import { NativeOAuthTransport } from '../api/NativeOAuthTransport';
import { oauthCallbackInbox } from '../platform/OAuthCallbackInbox';
import { OAuthMethod, oauthEndpoint } from '../service/OAuthWire';
import { CloudNameAvailability, CloudServerEntry, validCloudName } from '../service/CloudDirectory';
import { emptyServerConnect, ServerConnect, ServerConnectView } from '../service/ServerConnect';
import { ServerAgentGrant } from '../service/ServerAgentGrant';
import { AgentBlockView, agentBlockViews, agentMessageRevision } from './AgentMessageView';

const ThemeChoices: ThemeChoice[] = ['system', 'light', 'dark'];
type WorkspaceMode = 'files' | 'file' | 'changes' | 'diff' | 'change';

interface HomeAction {
  label: string;
  run: () => void;
  enabled?: boolean;
  primary?: boolean;
  wide?: boolean;
}

interface HomeHeading {
  title: string;
  detail: string;
}

@Entry
@Component
struct HarmonyHome {
  @State private model: ServiceModel | undefined = undefined;
  @State private page: Page = Page.Home;
  @State private serverReturn: Page = Page.Home;
  @State private pairReturn: Page = Page.Home;
  @State private restoreReturn: Page = Page.Home;
  @State private serverDraft: string = '';
  @State private secretDraft: string = '';
  @State private backup: string = '';
  @State private backupReturn: Page = Page.Home;
  @State private terminalDraft: string = '';
  @State private chatDraft: string = '';
  @State private photoDrafts: RelayAttachmentDraft[] = [];
  @State private previewImage: image.PixelMap | null = null;
  @State private previewTitle: string = '';
  @State private previewLoading: boolean = false;
  @State private chatId: string = '';
  @State private chatTitle: string = '';
  @State private rows: UiChatItem[] = [];
  @State private expanded: string[] = [];
  @State private acknowledged: string[] = [];
  @State private approving: string = '';
  @State @Watch('retrySystemLink') private busy: string = '';
  @State private issue: string = '';
  @State private notice: string = '';
  @State private onlyActive: boolean = false;
  @State private sessionSearch: string = '';
  @State private searchVisible: boolean = false;
  @State private grouping: SessionGrouping = 'flat';
  @State private theme: ThemeChoice = 'system';
  @State private archiveVisible: boolean = false;
  @State private expandedProjects: string[] = [];
  @State private refreshing: boolean = false;
  @State private rewindPoints: RelayRewindPoint[] = [];
  @State private rewindLookup: number = 0;
  @State private rewindSelected: string = '';
  @State private rewindLoading: boolean = false;
  @State private followsLatest: boolean = true;
  @State private language: string = 'system';
  @State private spawnMachine: string = '';
  @State private spawnPath: string = '';
  @State private spawnHarness: CliHarness = 'claude';
  @State private spawnApproval: string = '';
  @State private announcedSession: string = '';
  @State private uncertainSpawn: boolean = false;
  @State private scannedLink: boolean = false;
  @State private accountLinkCode: string = '';
  @State private accountLinkLoading: boolean = false;
  @State private externalLinkWaiting: boolean = false;
  @State private workspaceMode: WorkspaceMode = 'files';
  @State private workspacePath: string = '.';
  @State private workspaceEntries: RelayFileEntry[] = [];
  @State private workspaceChanges: RelayChange[] = [];
  @State private workspaceBranch: string = '';
  @State private fileView: RelayFileView | null = null;
  @State private patchRows: RelayDiffRow[] = [];
  @State private changedFile: RelayChange | null = null;
  @State private workspaceLoading: boolean = false;
  @State private agentView: EnrollmentView = emptyEnrollment();
  @State private agentLinkDraft: string = '';
  @State private externalAgentReady: boolean = false;
  @State private agentAccounts: SavedAgentSummary[] = [];
  @State private agentListLoading: boolean = false;
  @State private agentWorkspaceView: AgentWorkspaceView = emptyAgentWorkspace();
  @State private serverConnectView: ServerConnectView = emptyServerConnect();
  @State private cloudCreateVisible: boolean = false;
  @State private cloudName: string = '';
  @State private cloudNameStatus: CloudNameAvailability | '' = '';
  @State private cloudNameChecking: boolean = false;
  @State private teamProfileName: string = '';
  private readonly agentCrypto: NativeAgentPairingCrypto = new NativeAgentPairingCrypto();
  private readonly agentStore: AgentAccountStore = new AgentAccountStore(new HarmonyAssetCustody(),
    (bytes: Uint8Array): Uint8Array => this.agentCrypto.sha256(bytes));
  private readonly enrollment: AgentEnrollment = new AgentEnrollment(this.agentStore,
    (link: AgentPairingLink): AgentPairingSession => {
      if (link.publicOrigin.length === 0) throw new Error('agent_pair_tailcat_required');
      return new AgentPairingSession(link, new NativeAgentHttps(link.publicOrigin), this.agentCrypto,
        (): number => Date.now());
    }, (view: EnrollmentView): void => { this.onAgentEnrollment(view); }, (): number => Date.now());
  private readonly agentWorkspace: AgentWorkspace = new AgentWorkspace(this.agentStore,
    (account: SavedAgent): AgentApi => new AgentApi(new NativeAgentApiHttps(account.connection.publicOrigin,
      account.connection.deviceToken)),
    newAgentMessageId, (view: AgentWorkspaceView): void => { this.updateAgentWorkspace(view); });
  private readonly serverConnect: ServerConnect = new ServerConnect(new NativeOAuthTransport(), this.agentCrypto,
    (view: ServerConnectView): void => { this.updateServerConnect(view); },
    (name: string, grant: ServerAgentGrant): void => { this.openAuthorizedAgent(name, grant); });
  private serverConnectReturn: Page = Page.Home;
  private agentWorkspaceReturn: Page = Page.AgentConnections;
  private liveServerGrant: ServerAgentGrant | null = null;
  private detachOAuth: (() => void) | null = null;
  private cloudWaitPoll: number = -1;
  private cloudNameTimer: number = -1;
  private cloudNameEpoch: number = 0;
  private serverConnectEpoch: number = 0;
  private agentReturn: Page = Page.Home;
  private agentListEpoch: number = 0;
  private agentScanEpoch: number = 0;
  private agentPoll: number = -1;
  private systemAgentLink: SystemDeepLink | null = null;
  private readonly agentScroller: Scroller = new Scroller();
  private agentFollow: boolean = true;
  private workspaceEpoch: number = 0;
  private workspaceReturn: Page = Page.Chat;
  @StorageProp('happySystemLocale') @Watch('onSystemLocaleChanged') private systemLocale: string = '';
  private localization: UiLocalization | undefined = undefined;
  private preferences: UiPreferences | undefined = undefined;
  private initialThemeApplied: boolean = false;
  private readonly chatScroller: Scroller = new Scroller();
  private readonly chatDrafts: Map<string, string> = new Map<string, string>();
  private readonly chatPhotos: Map<string, RelayAttachmentDraft[]> = new Map<string, RelayAttachmentDraft[]>();
  private previewEpoch: number = 0;
  private previewMessage: string = '';
  private readonly localText: Translate = (key: string, ...args: string[]): string => this.t(key, ...args);
  private readonly formatAge: FormatAge = (at: number, now: number): string =>
    this.localized()?.age(at, now) ?? '';
  private readonly formatDay: (at: number) => string = (at: number): string => this.localized()?.day(at) ?? '';
  private detach: (() => void) | undefined = undefined;
  private detachLinks: (() => void) | undefined = undefined;
  private externalLinkTimer: number = -1;
  private systemPairLink: SystemDeepLink | null = null;
  private followTimer: number = -1;
  private visibilityEpoch: number = 0;
  private visible: boolean = true;
  private linkTimer: number = -1;
  private linkEpoch: number = 0;
  private linkPollActive: boolean = false;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      this.localization = UiLocalization.open(context);
      this.language = this.localization.restore();
      this.preferences = UiPreferences.open(context);
      this.theme = this.preferences.theme();
      this.grouping = this.preferences.grouping();
      this.archiveVisible = this.preferences.archiveVisible();
    }
    this.detach = appServices.subscribe((model: ServiceModel): void => this.receive(model));
    this.detachLinks = systemDeepLinkInbox.subscribe((): void => this.retrySystemLink());
    this.detachOAuth = oauthCallbackInbox.listen((uri: string): void => {
      if (this.page === Page.ConnectServer) this.serverConnect.callback(uri);
    });
    this.receive(appServices.model);
  }

  aboutToDisappear(): void {
    this.detach?.();
    this.detach = undefined;
    this.detachLinks?.();
    this.detachLinks = undefined;
    this.detachOAuth?.();
    this.detachOAuth = null;
    this.systemPairLink = null;
    this.systemAgentLink = null;
    this.onPageHide();
    this.clearAttachmentPreview();
    this.wipeChatPhotos();
    this.enrollment.reset();
    this.agentWorkspace.close();
    this.liveServerGrant?.close();
    this.liveServerGrant = null;
    this.serverConnect.reset();
    this.agentListEpoch++;
    if (this.page === Page.AccountLink) this.clearAccountLink();
    this.stopFollowingTimer();
  }

  onPageShow(): void {
    this.visible = true;
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    if (!this.initialThemeApplied) {
      this.initialThemeApplied = true;
      if (this.theme !== 'system') {
        try { this.preferences?.applyTheme(this.theme); } catch (_error) { this.issue = this.t('appearance_save_failed'); }
      }
    }
    this.scheduleAccountLinkPoll();
    this.scheduleAgentPoll();
    if (this.page === Page.ConnectServer && this.serverConnectView.phase === 'waiting') {
      this.serverConnect.recheckWaitlist();
      this.scheduleCloudWait();
    }
    this.retrySystemLink();
  }

  onPageHide(): void {
    this.visible = false;
    this.visibilityEpoch++;
    this.secretDraft = '';
    this.terminalDraft = '';
    this.agentLinkDraft = '';
    this.scannedLink = false;
    this.backup = '';
    if (this.externalLinkTimer !== -1) clearTimeout(this.externalLinkTimer);
    this.externalLinkTimer = -1;
    this.stopAccountLinkTimer();
    this.stopAgentPoll();
    this.stopCloudWait();
    if (this.page === Page.Backup) this.navigate(this.backupReturn);
  }

  onBackPress(): boolean {
    return this.goBack();
  }

  private localized(): UiLocalization | undefined {
    this.localization?.use(this.language, this.systemLocale);
    return this.localization;
  }

  private t(key: string, ...args: string[]): string {
    return this.localized()?.text(key, ...args) ?? key;
  }

  private languageIndex(): number {
    return Math.max(0, LanguageOptions.findIndex(option => option.id === this.language));
  }

  private languageChoices(): SelectOption[] {
    return LanguageOptions.map((option: LanguageOption): SelectOption => ({ value: this.t(option.label) }));
  }

  private onSystemLocaleChanged(): void {
    if (this.language === 'system') this.refreshLocalizedView();
  }

  private refreshLocalizedView(): void {
    this.issue = '';
    this.notice = '';
    if (this.model !== undefined) this.receive(this.model);
  }

  private async changeLanguage(index: number): Promise<void> {
    const value: string | undefined = LanguageOptions[index]?.id;
    if (value === undefined || value === this.language || this.localization === undefined || this.busy.length > 0) return;
    this.busy = 'language';
    try {
      await this.localization.save(value);
      this.language = value;
      this.refreshLocalizedView();
    } catch (_error) {
      this.issue = this.t('language_save_failed');
    } finally { this.busy = ''; }
  }

  private async changeTheme(index: number): Promise<void> {
    const value: ThemeChoice | undefined = ThemeChoices[index];
    if (value === undefined || value === this.theme || this.preferences === undefined || this.busy.length > 0) return;
    this.busy = 'appearance';
    this.issue = '';
    try {
      await this.preferences.saveTheme(value);
      this.theme = value;
    } catch (_error) { this.issue = this.t('appearance_save_failed'); }
    finally { this.busy = ''; }
  }

  private async changeGrouping(index: number): Promise<void> {
    const value: SessionGrouping = index === 1 ? 'project' : 'flat';
    if (value === this.grouping || this.preferences === undefined || this.busy.length > 0) return;
    this.busy = 'appearance';
    this.issue = '';
    try {
      await this.preferences.saveGrouping(value);
      this.grouping = value;
    } catch (_error) { this.issue = this.t('appearance_save_failed'); }
    finally { this.busy = ''; }
  }

  private async toggleArchive(): Promise<void> {
    if (this.busy.length > 0 || this.preferences === undefined) return;
    this.busy = 'appearance';
    const show: boolean = !this.archiveVisible;
    try {
      await this.preferences.saveArchiveVisible(show);
      this.archiveVisible = show;
    } catch (_error) { this.issue = this.t('appearance_save_failed'); }
    finally { this.busy = ''; }
  }

  private receive(model: ServiceModel): void {
    const previous: ServiceModel | undefined = this.model;
    this.model = model;
    if ((previous?.status.saved && !model.status.saved) || (!previous?.status.tokenExpired && model.status.tokenExpired) ||
      (previous?.status.saved && previous.status.accountId !== model.status.accountId)) {
      if (this.isChatPage(this.page) || this.page === Page.Pair || this.page === Page.Backup ||
        this.page === Page.NewSession) this.navigate(Page.Home);
      this.terminalDraft = '';
      this.sessionSearch = '';
      this.searchVisible = false;
      this.expandedProjects = [];
      this.clearChat();
      this.chatDrafts.clear();
      this.wipeChatPhotos();
    }
    if (this.isChatPage(this.page)) {
      const current = model.sessions.find(item => item.id === this.chatId);
      if (current === undefined) {
        this.navigate(Page.Home);
        this.issue = this.t('error_session_missing');
        return;
      }
      this.chatTitle = current.title === current.id || current.title.length === 0 ? this.t('session_untitled') : current.title;
      this.acknowledged = this.acknowledged.filter((id: string): boolean =>
        model.pending.some((item: PendingApproval): boolean => item.id === id) ||
        model.questions.some((form: RelayQuestionForm): boolean => form.id === id));
      const next: UiChatItem[] = chatRows(model.conversation.messages, model.outbox, this.chatId, this.localText);
      const latestChanged: boolean = next[next.length - 1]?.id !== this.rows[this.rows.length - 1]?.id;
      this.rows = next;
      if (this.followsLatest && (latestChanged || this.pendingCount() !==
        (previous?.pending.length ?? 0) + (previous?.questions.length ?? 0))) this.followEnd();
    }
    if (this.page === Page.NewSession && this.announcedSession.length > 0) this.openAnnouncedSession();
    this.retrySystemLink();
  }

  private pendingCount(): number {
    return (this.model?.pending.length ?? 0) + (this.model?.questions.length ?? 0);
  }

  private retrySystemLink(): void {
    if (!this.visible || this.externalLinkTimer !== -1 ||
      (!systemDeepLinkInbox.hasPending() && this.systemPairLink === null && !this.externalLinkWaiting)) return;
    this.externalLinkTimer = setTimeout((): void => {
      this.externalLinkTimer = -1;
      this.reviewSystemLink();
    }, 0);
  }

  private reviewSystemLink(): void {
    if (!this.visible || !this.model?.status.loaded || this.busy.length !== 0) return;
    const pending: boolean = systemDeepLinkInbox.hasPending();
    this.externalLinkWaiting = pending;
    if (this.page === Page.Pair && this.systemPairLink !== null) {
      if (this.signedIn() && this.terminalDraft.length === 0) this.terminalDraft = this.systemPairLink.uri;
      return;
    }
    if (!pending) return;
    if (systemDeepLinkInbox.pendingKind() === 'agent') {
      this.reviewAgentSystemLink();
      return;
    }
    if (this.page !== Page.Home && this.page !== Page.Settings && this.page !== Page.Pair &&
      !(this.page === Page.Chat && this.chatDraft.trim().length === 0 && this.approving.length === 0)) return;
    if (this.page === Page.Pair && this.terminalDraft.trim().length > 0) return;
    if (this.page !== Page.Pair) this.openPair(this.page);
    if (!this.signedIn()) return;
    this.systemPairLink = systemDeepLinkInbox.claim();
    this.externalLinkWaiting = false;
    if (this.systemPairLink !== null) this.terminalDraft = this.systemPairLink.uri;
  }

  private reviewAgentSystemLink(): void {
    if (this.page !== Page.Home && this.page !== Page.Settings && this.page !== Page.AgentConnections &&
      !(this.page === Page.AgentEnroll && this.agentView.phase === 'input' &&
        this.agentLinkDraft.trim().length === 0 && this.systemAgentLink === null)) return;
    if (this.page === Page.Home || this.page === Page.Settings) this.agentReturn = this.page;
    const link: SystemDeepLink | null = systemDeepLinkInbox.claim();
    this.externalLinkWaiting = false;
    if (link === null) return;
    if (this.page !== Page.AgentEnroll) this.navigate(Page.AgentEnroll);
    this.systemAgentLink = link;
    this.externalAgentReady = true;
  }

  private server(): string {
    return this.model?.status.serverUrl || DEFAULT_SERVER;
  }

  private signedIn(): boolean {
    return this.model?.status.saved === true && !this.model.status.tokenExpired;
  }

  private connected(): boolean {
    return this.model?.status.connection === 'connected';
  }

  private statusText(): string {
    return connectionLabel(this.model?.status.connection ?? 'disconnected', this.localText);
  }

  private visibleSessions(): UiSessionRow[] {
    return searchSessions(activeFilter(this.sessionRows(), this.onlyActive), this.sessionSearch);
  }

  private sessionRows(): UiSessionRow[] {
    return sessionRows(this.model?.sessions ?? [], this.model?.activities ?? [], Date.now(), this.localText, this.formatAge);
  }

  private chatTabs(): UiSessionRow[] {
    return checkoutTabs(this.sessionRows(), this.chatId);
  }

  private groupedSessions(rows: UiSessionRow[]): ProjectListRow[] {
    const names: Map<string, string> = new Map();
    for (const machine of this.model?.machines ?? []) names.set(machine.id, machine.name);
    return projectListRows(groupRelaySessions(rows, names, this.t('project_unknown_machine'), this.t('project_home')),
      this.expandedProjects, this.sessionSearch.trim().length > 0);
  }

  private toggleWorktrees(id: string): void {
    this.expandedProjects = this.expandedProjects.includes(id) ?
      this.expandedProjects.filter((item: string): boolean => item !== id) : this.expandedProjects.concat([id]);
  }

  private currentSession(): SessionSummary | undefined {
    return this.model?.sessions.find((session: SessionSummary): boolean => session.id === this.chatId);
  }

  private canBranchCurrent(): boolean {
    return this.chatId.length > 0 && appServices.canBranchSession(this.chatId);
  }

  private confirmArchive(sessionId: string): void {
    if (!this.connected() || this.busy.length > 0) return;
    const session: SessionSummary | undefined = this.model?.sessions.find((row: SessionSummary): boolean => row.id === sessionId);
    if (!session?.canArchive) return;
    const accountId: string = this.model?.status.accountId ?? '';
    AlertDialog.show({
      title: this.t('archive_confirm_title'),
      message: this.t('archive_confirm_detail'),
      primaryButton: { value: this.t('action_cancel'), action: (): void => {} },
      secondaryButton: { value: this.t('archive_action'), action: (): void => {
        if (this.model?.status.accountId === accountId) this.runLifecycle(sessionId, false);
      } }
    });
  }

  private async runLifecycle(sessionId: string, resume: boolean): Promise<void> {
    if (this.busy.length > 0 || !this.signedIn()) return;
    this.busy = 'lifecycle';
    this.issue = '';
    this.notice = '';
    const origin: Page = this.page;
    const account: string = this.model?.status.accountId ?? '';
    try {
      const result: CliLifecycleResult = resume ? await appServices.resumeCliSession(sessionId) :
        await appServices.archiveCliSession(sessionId);
      if (this.page !== origin || !this.signedIn() || this.model?.status.accountId !== account) return;
      if (result.kind === 'error') {
        const code: string = result.error ?? '';
        const direct: string = this.t(code);
        this.issue = errorLabel(code, direct !== code ? direct : this.t(resume ? 'resume_failed' : 'archive_failed'),
          this.localText);
      } else {
        this.notice = this.t(resume ? 'resume_requested' : 'archive_done');
      }
    } catch (error) { this.fail(error as Error, this.t(resume ? 'resume_failed' : 'archive_failed')); }
    finally { this.busy = ''; }
  }

  private isChatPage(page: Page): boolean {
    return page === Page.Chat || page === Page.SessionInfo || page === Page.Workspace || page === Page.Attachment;
  }

  private shownIssue(): string {
    if (this.issue.length > 0) return this.issue;
    const code: string = this.model?.status.error ?? '';
    if (this.page === Page.Server && code !== 'invalid_server' && code !== 'not_happy_server' &&
      code !== 'server_unreachable') return '';
    return errorLabel(code, code.length > 0 ? this.t('error_generic') : '', this.localText);
  }

  private fail(error: Error, fallback: string): void {
    this.issue = errorLabel(error.message, fallback, this.localText);
  }

  private navigate(next: Page): void {
    const preserveChat: boolean = this.page === Page.Chat && next === Page.Pair && this.pairReturn === Page.Chat;
    if (this.isChatPage(this.page) && !this.isChatPage(next) && !preserveChat) {
      this.keepChatDraft();
      this.clearChat();
    }
    if (this.page === Page.Pair && next !== Page.Pair) {
      this.systemPairLink = null;
      if (this.pairReturn === Page.Chat && next !== Page.Chat) {
        this.keepChatDraft();
        this.clearChat();
      }
    }
    if (this.page === Page.Workspace && next !== Page.Workspace) this.resetWorkspace();
    if (this.page === Page.Attachment && next !== Page.Attachment) this.clearAttachmentPreview();
    if (this.page === Page.AgentEnroll && next !== Page.AgentEnroll) {
      this.agentScanEpoch++;
      this.enrollment.reset();
      this.agentLinkDraft = '';
      this.systemAgentLink = null;
      this.externalAgentReady = false;
    }
    if (this.page === Page.AgentConnections && next !== Page.AgentConnections) {
      this.agentListEpoch++;
      this.agentListLoading = false;
      this.agentAccounts = [];
    }
    if (this.page === Page.AgentWorkspace && next !== Page.AgentWorkspace) {
      this.stopAgentPoll();
      this.agentWorkspace.close();
      this.liveServerGrant?.close();
      this.liveServerGrant = null;
    }
    if (this.page === Page.ConnectServer && next !== Page.ConnectServer) {
      this.serverConnectEpoch++;
      this.stopCloudWait();
      this.changeCloudName('');
      this.teamProfileName = '';
      this.cloudCreateVisible = false;
      if (next !== Page.AgentWorkspace) this.serverConnect.reset();
    }
    if (this.page === Page.NewSession && next !== Page.NewSession) {
      if (this.spawnApproval.length > 0) appServices.cancelCliDirectoryCreation(this.spawnApproval);
      this.announcedSession = '';
      this.spawnApproval = '';
      this.uncertainSpawn = false;
    }
    if (this.page === Page.AccountLink && next !== Page.AccountLink) this.clearAccountLink();
    if (this.page !== next) {
      this.secretDraft = '';
      this.terminalDraft = '';
      this.scannedLink = false;
      this.backup = '';
    }
    this.issue = '';
    this.notice = '';
    this.page = next;
    this.retrySystemLink();
  }

  private goBack(): boolean {
    if (this.page === Page.Home) {
      if (!this.searchVisible) return false;
      this.searchVisible = false;
      this.sessionSearch = '';
      return true;
    }
    if (!this.canGoBack()) return true;
    if (this.page === Page.Server) this.navigate(this.serverReturn);
    else if (this.page === Page.Backup) this.navigate(this.backupReturn);
    else if (this.page === Page.Pair) {
      if (this.systemPairLink === null && systemDeepLinkInbox.hasPending() && systemDeepLinkInbox.pendingKind() !== 'agent') {
        systemDeepLinkInbox.claim();
        this.externalLinkWaiting = false;
      }
      this.navigate(this.pairReturn);
      if (this.pairReturn === Page.Chat && this.model !== undefined) this.receive(this.model);
    }
    else if (this.page === Page.Restore) this.navigate(this.restoreReturn);
    else if (this.page === Page.AccountLink) this.navigate(Page.Restore);
    else if (this.page === Page.Appearance) this.navigate(Page.Settings);
    else if (this.page === Page.AgentEnroll) this.showAgentConnections();
    else if (this.page === Page.AgentConnections) this.navigate(this.agentReturn);
    else if (this.page === Page.AgentWorkspace) {
      if (this.agentWorkspaceView.thread !== null) {
        this.stopAgentPoll();
        this.agentWorkspace.showList();
      } else if (this.agentWorkspaceReturn === Page.ConnectServer) {
        this.navigate(Page.ConnectServer);
        this.serverConnect.refreshServers();
      } else this.showAgentConnections();
    }
    else if (this.page === Page.ConnectServer) this.serverConnectBack();
    else if (this.page === Page.Workspace) this.workspaceBack();
    else if (this.page === Page.Attachment) this.navigate(Page.Chat);
    else if (this.page === Page.Duplicate) {
      appServices.discardRewindPoints(this.rewindLookup);
      this.rewindLookup = 0;
      this.rewindPoints = [];
      this.navigate(Page.SessionInfo);
    }
    else if (this.page === Page.SessionInfo) {
      this.navigate(Page.Chat);
      if (this.followsLatest) this.followEnd();
    }
    else this.navigate(Page.Home);
    return true;
  }

  private rewindChoices(): RelayRewindPoint[] {
    return this.rewindPoints.slice().reverse();
  }

  private branchIssue(code: string, message: string = ''): string {
    if (code === 'machine_offline' || code === 'network_unavailable') return this.t('session_fork_offline');
    if (code === 'branch_missing_source' || code === 'invalid_rewind_point') return this.t('session_fork_missing');
    if (code === 'branch_unconfirmed') return this.t('session_fork_unconfirmed');
    if (code === 'branch_unsupported') return this.t('session_fork_unsupported');
    if (code === 'daemon_refused' && message.trim().length > 0) return message.trim().slice(0, 240);
    return this.t('session_fork_failed');
  }

  private async openBranchedSession(sessionId: string): Promise<void> {
    const row: SessionSummary | undefined = this.model?.sessions.find((item: SessionSummary): boolean => item.id === sessionId);
    if (row === undefined) {
      await appServices.syncNow().catch((_e: Error): void => {});
    }
    const ready: SessionSummary | undefined = (this.model?.sessions ?? appServices.model.sessions)
      .find((item: SessionSummary): boolean => item.id === sessionId);
    if (ready === undefined) {
      this.issue = this.t('session_fork_unconfirmed');
      return;
    }
    const opened: UiSessionRow = { id: ready.id, key: ready.id, name: ready.title, preview: '', host: ready.host, time: '',
      active: ready.active, thinking: false, archived: ready.archived === true, path: ready.path ?? '',
      homeDir: ready.homeDir ?? '', machineId: ready.machineId ?? '', createdAt: ready.createdAt ?? 0,
      updatedAt: ready.updatedAt, harness: ready.harness ?? '' };
    this.openChat(opened);
  }

  private async forkCurrent(): Promise<void> {
    if (this.busy.length > 0 || !this.signedIn() || this.chatId.length === 0) return;
    this.busy = 'branch';
    this.issue = '';
    const origin: Page = this.page;
    const account: string = this.model?.status.accountId ?? '';
    const source: string = this.chatId;
    try {
      const result = await appServices.forkCliSession(source);
      if (this.page !== origin || !this.signedIn() || this.model?.status.accountId !== account) return;
      if (result.kind === 'error') this.issue = this.branchIssue(result.error, result.message ?? '');
      else {
        this.busy = '';
        await this.openBranchedSession(result.sessionId);
      }
    } catch (error) { this.fail(error as Error, this.t('session_fork_failed')); }
    finally { this.busy = ''; }
  }

  private async openDuplicate(): Promise<void> {
    if (this.busy.length > 0 || !this.signedIn() || this.chatId.length === 0) return;
    this.navigate(Page.Duplicate);
    this.rewindLoading = true;
    this.rewindPoints = [];
    this.rewindSelected = '';
    this.issue = '';
    const source: string = this.chatId;
    try {
      const result = await appServices.listRewindPoints(source);
      if (this.page !== Page.Duplicate || this.chatId !== source) return;
      if (result.kind === 'error') {
        this.issue = this.branchIssue(result.error, result.message ?? '');
        this.rewindLookup = 0;
      } else {
        this.rewindLookup = result.lookupId;
        this.rewindPoints = result.points;
      }
    } catch (error) { this.fail(error as Error, this.t('session_fork_failed')); }
    finally { this.rewindLoading = false; }
  }

  private async duplicateCurrent(): Promise<void> {
    if (this.busy.length > 0 || this.rewindSelected.length === 0 || this.rewindLookup === 0) return;
    this.busy = 'branch';
    this.issue = '';
    const source: string = this.chatId;
    const lookup: number = this.rewindLookup;
    const point: string = this.rewindSelected;
    try {
      const result = await appServices.duplicateCliSession(source, lookup, point);
      if (this.page !== Page.Duplicate || this.chatId !== source) return;
      if (result.kind === 'error') this.issue = this.branchIssue(result.error, result.message ?? '');
      else {
        this.rewindLookup = 0;
        this.rewindPoints = [];
        this.busy = '';
        await this.openBranchedSession(result.sessionId);
      }
    } catch (error) { this.fail(error as Error, this.t('session_fork_failed')); }
    finally { this.busy = ''; }
  }

  private openParentSession(): void {
    const parent: string = this.currentSession()?.parentSessionId ?? '';
    const row: UiSessionRow | undefined = this.sessionRows().find((item: UiSessionRow): boolean => item.id === parent);
    if (row === undefined) { this.issue = this.t('error_session_missing'); return; }
    this.openChat(row);
  }

  private openWorkspace(mode: WorkspaceMode, from: Page): void {
    if ((this.currentSession()?.path ?? '').length === 0 || !this.signedIn()) return;
    this.workspaceReturn = from;
    this.navigate(Page.Workspace);
    this.loadWorkspace(mode, '.');
  }

  private resetWorkspace(): void {
    this.workspaceEpoch++;
    this.workspaceLoading = false;
    this.workspaceEntries = [];
    this.workspaceChanges = [];
    this.workspaceBranch = '';
    this.fileView = null;
    this.patchRows = [];
    this.changedFile = null;
  }

  private async loadWorkspace(mode: WorkspaceMode, path: string, change: RelayChange | null = null): Promise<void> {
    this.resetWorkspace();
    this.issue = '';
    this.workspaceMode = mode;
    this.workspacePath = path;
    this.changedFile = change;
    this.workspaceLoading = true;
    const request: number = this.workspaceEpoch;
    const sessionId: string = this.chatId;
    try {
      if (mode === 'files') {
        const entries: RelayFileEntry[] = await appServices.listWorkspace(sessionId, path);
        if (request === this.workspaceEpoch) this.workspaceEntries = entries;
      } else if (mode === 'changes') {
        const result = await appServices.workspaceChanges(sessionId);
        if (request === this.workspaceEpoch) {
          this.workspaceChanges = result.files;
          this.workspaceBranch = result.branch;
        }
      } else if (mode === 'file') {
        const file: RelayFileView = await appServices.readWorkspaceFile(sessionId, path);
        if (request === this.workspaceEpoch) this.fileView = file;
      } else if (mode === 'change' && change !== null) {
        const file: RelayFileView = await appServices.workspaceChange(sessionId, change);
        if (request === this.workspaceEpoch) {
          this.fileView = file;
          if (file.kind === 'text') this.patchRows = workspaceDiffRows(file.value.slice(0, 100000), change.status === '??');
        }
      } else {
        const patch: string = await appServices.workspaceDiff(sessionId);
        if (request === this.workspaceEpoch) {
          this.fileView = { kind: 'text', value: patch };
          this.patchRows = workspaceDiffRows(patch.slice(0, 100000), false);
        }
      }
    } catch (error) {
      if (request === this.workspaceEpoch) {
        const code: string = (error as Error).message;
        const detail: string = this.t(code);
        this.issue = errorLabel(code, detail !== code ? detail : this.t('workspace_request_failed'), this.localText);
      }
    } finally { if (request === this.workspaceEpoch) this.workspaceLoading = false; }
  }

  private workspaceBack(): void {
    if (this.workspaceMode === 'diff' || this.workspaceMode === 'change') { this.loadWorkspace('changes', '.'); return; }
    if (this.workspacePath !== '.') {
      const split: number = this.workspacePath.lastIndexOf('/');
      this.loadWorkspace('files', split === -1 ? '.' : this.workspacePath.substring(0, split));
      return;
    }
    this.navigate(this.workspaceReturn);
    if (this.workspaceReturn === Page.Chat && this.followsLatest) this.followEnd();
  }

  private canGoBack(): boolean {
    return this.busy !== 'server' && this.busy !== 'logout' && this.busy !== 'pair' &&
      this.busy !== 'send' && this.busy !== 'login' && this.busy !== 'create' && this.busy !== 'spawn' &&
      this.busy !== 'appearance' && this.busy !== 'lifecycle' && this.busy !== 'agent_remove' &&
      !(this.page === Page.AgentEnroll && this.agentView.phase === 'saving') &&
      !(this.page === Page.AgentWorkspace && this.agentWorkspaceView.sending);
  }

  private editServer(from: Page): void {
    this.serverDraft = this.server();
    this.serverReturn = from;
    this.navigate(Page.Server);
  }

  private openPair(from: Page): void {
    this.pairReturn = from;
    this.navigate(Page.Pair);
  }

  private openRestore(from: Page): void {
    this.restoreReturn = from;
    this.navigate(Page.Restore);
  }

  private showAgentConnections(from?: Page): void {
    if (from !== undefined) this.agentReturn = from;
    this.navigate(Page.AgentConnections);
    this.reloadAgentAccounts();
  }

  private async reloadAgentAccounts(): Promise<void> {
    const epoch: number = ++this.agentListEpoch;
    this.agentListLoading = true;
    try {
      const accounts: SavedAgentSummary[] = await this.agentStore.list();
      if (this.page === Page.AgentConnections && epoch === this.agentListEpoch) this.agentAccounts = accounts;
    } catch (_error) {
      if (epoch === this.agentListEpoch) this.issue = this.t('agent_connections_load_failed');
    } finally { if (epoch === this.agentListEpoch) this.agentListLoading = false; }
  }

  private onAgentEnrollment(view: EnrollmentView): void {
    this.agentView = view;
    if (view.phase === 'paired' && view.account !== null && this.page === Page.AgentEnroll) this.openAgentWorkspace(view.account);
  }

  private openAgentWorkspace(account: SavedAgentSummary): void {
    this.agentWorkspaceReturn = Page.AgentConnections;
    this.navigate(Page.AgentWorkspace);
    this.agentWorkspace.open(account.id, account.name);
  }

  private openAuthorizedAgent(name: string, grant: ServerAgentGrant): void {
    if (this.page !== Page.ConnectServer) { grant.close(); return; }
    this.agentWorkspaceReturn = Page.ConnectServer;
    this.liveServerGrant = grant;
    this.navigate(Page.AgentWorkspace);
    this.agentWorkspace.openAuthorized(name, new AgentApi(grant));
  }

  private showServerConnect(from: Page): void {
    this.serverConnectReturn = from;
    this.navigate(Page.ConnectServer);
  }

  private updateServerConnect(view: ServerConnectView): void {
    if (view.phase === 'profile' && this.serverConnectView.phase !== 'profile' && view.error.length === 0) {
      this.teamProfileName = view.suggestedName;
    }
    this.serverConnectView = view;
    if (view.phase === 'waiting') this.scheduleCloudWait();
    else this.stopCloudWait();
  }

  private serverConnectBack(): void {
    const phase: string = this.serverConnectView.phase;
    if (phase === 'browser') this.serverConnect.cancelBrowser();
    else if (this.serverConnectView.mode === 'cloud' && (phase === 'waiting' || phase === 'banned' || phase === 'profile')) {
      this.changeCloudName('');
      this.cloudCreateVisible = false;
      this.serverConnect.refreshServers();
    } else {
      this.navigate(this.serverConnectReturn);
      if (this.serverConnectReturn === Page.AgentConnections) this.reloadAgentAccounts();
    }
  }

  private async scanTeamServer(): Promise<void> {
    if (this.busy.length > 0) return;
    const epoch: number = ++this.serverConnectEpoch;
    this.busy = 'team_scan';
    this.issue = '';
    try {
      const read: QrScanResult = await scanQrCode(this.getUIContext().getHostContext());
      if (this.page !== Page.ConnectServer || epoch !== this.serverConnectEpoch) return;
      if (read.status === 'scanned') await this.serverConnect.scanTeam(read.value);
      else if (read.status === 'failed') this.issue = this.t('scan_failed');
      else if (read.status === 'unavailable') this.issue = this.t('scan_unavailable');
    } finally { this.busy = ''; }
  }

  private async openSignInBrowser(url: string): Promise<void> {
    if (url.length === 0) return;
    const context: common.UIAbilityContext | undefined = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    try {
      if (context === undefined) throw new Error('oauth_browser_failed');
      await context.startAbility({ action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: url });
    } catch (_error) { this.serverConnect.browserFailed(); }
  }

  private changeCloudName(value: string): void {
    const epoch: number = ++this.cloudNameEpoch;
    if (this.cloudNameTimer !== -1) clearTimeout(this.cloudNameTimer);
    this.cloudNameTimer = -1;
    this.cloudName = value.toLowerCase();
    this.cloudNameStatus = '';
    this.cloudNameChecking = validCloudName(this.cloudName);
    if (this.cloudNameChecking) {
      const normalized: string = this.cloudName;
      this.cloudNameTimer = setTimeout((): void => { this.checkCloudName(normalized, epoch); }, 350);
    }
  }

  private async checkCloudName(value: string, epoch: number): Promise<void> {
    this.cloudNameTimer = -1;
    try {
      const status: CloudNameAvailability = await this.serverConnect.checkName(value);
      if (epoch === this.cloudNameEpoch) this.cloudNameStatus = status;
    } catch (_error) {
      if (epoch === this.cloudNameEpoch) this.issue = this.t('cloud_name_check_failed');
    } finally {
      if (epoch === this.cloudNameEpoch) this.cloudNameChecking = false;
    }
  }

  private scheduleCloudWait(): void {
    if (this.cloudWaitPoll !== -1 || !this.visible || this.page !== Page.ConnectServer) return;
    this.cloudWaitPoll = setTimeout((): void => {
      this.cloudWaitPoll = -1;
      this.serverConnect.recheckWaitlist().finally((): void => {
        if (this.serverConnectView.phase === 'waiting') this.scheduleCloudWait();
      });
    }, 5000);
  }

  private stopCloudWait(): void {
    if (this.cloudWaitPoll !== -1) clearTimeout(this.cloudWaitPoll);
    this.cloudWaitPoll = -1;
  }

  private updateAgentWorkspace(view: AgentWorkspaceView): void {
    const before: AgentMessage[] = this.agentWorkspaceView.rows;
    const after: AgentMessage[] = view.rows;
    this.agentWorkspaceView = view;
    if (this.agentFollow && view.thread !== null &&
      (before.length !== after.length || before[before.length - 1]?.id !== after[after.length - 1]?.id)) {
      const threadId: string = view.thread.id;
      setTimeout((): void => {
        if (this.page === Page.AgentWorkspace && this.agentWorkspaceView.thread?.id === threadId && this.agentFollow) {
          this.agentScroller.scrollEdge(Edge.Bottom);
        }
      }, 40);
    }
    this.scheduleAgentPoll();
  }

  private scheduleAgentPoll(): void {
    if (!this.visible || this.agentPoll !== -1 || this.page !== Page.AgentWorkspace ||
      this.agentWorkspaceView.thread === null || this.agentWorkspaceView.error === 'agent_api_revoked') return;
    this.agentPoll = setTimeout((): void => { this.pollAgentWorkspace(); }, 2500);
  }

  private stopAgentPoll(): void {
    if (this.agentPoll !== -1) clearTimeout(this.agentPoll);
    this.agentPoll = -1;
  }

  private async pollAgentWorkspace(): Promise<void> {
    this.agentPoll = -1;
    if (!this.visible || this.page !== Page.AgentWorkspace || this.agentWorkspaceView.thread === null) return;
    await this.agentWorkspace.refresh(true);
    this.scheduleAgentPoll();
  }

  private confirmForgetAgent(account: SavedAgentSummary): void {
    AlertDialog.show({
      title: this.t('agent_forget'), message: this.t('agent_forget_detail', account.name),
      primaryButton: { value: this.t('action_cancel'), action: (): void => {} },
      secondaryButton: { value: this.t('agent_forget'), action: (): void => { this.forgetAgent(account.id); } }
    });
  }

  private async forgetAgent(id: string): Promise<void> {
    if (this.page !== Page.AgentConnections || this.busy.length > 0) return;
    this.busy = 'agent_remove';
    this.issue = '';
    try { await this.agentStore.remove(id); await this.reloadAgentAccounts(); }
    catch (_error) { this.issue = this.t('agent_forget_failed'); }
    finally { this.busy = ''; }
  }

  private submitAgentLink(link: string): void {
    if (this.page !== Page.AgentEnroll) return;
    this.issue = '';
    this.agentLinkDraft = '';
    this.systemAgentLink = null;
    this.externalAgentReady = false;
    this.enrollment.begin(link);
  }

  private submitReviewedAgentLink(): void {
    if (this.systemAgentLink !== null) this.submitAgentLink(this.systemAgentLink.uri);
  }

  private async scanAgent(): Promise<void> {
    if (this.page !== Page.AgentEnroll || this.busy.length > 0) return;
    const epoch: number = ++this.agentScanEpoch;
    this.busy = 'agent_scan';
    this.issue = '';
    this.agentLinkDraft = '';
    try {
      const result: QrScanResult = await scanQrCode(this.getUIContext().getHostContext());
      if (this.page !== Page.AgentEnroll || epoch !== this.agentScanEpoch) return;
      if (result.status === 'scanned') this.submitAgentLink(result.value);
      else if (result.status === 'unavailable') this.issue = this.t('scan_unavailable');
      else if (result.status === 'failed') this.issue = this.t('scan_failed');
    } finally { this.busy = ''; }
  }

  private async saveServer(): Promise<void> {
    if (this.busy.length > 0) return;
    this.busy = 'server';
    this.issue = '';
    const draft: string = this.serverDraft.trim();
    const wasSignedIn: boolean = this.signedIn();
    try {
      if (!await appServices.configureServer(draft)) {
        this.issue = errorLabel(appServices.model.status.error, this.t('error_server_verify'), this.localText);
        return;
      }
      this.navigate(wasSignedIn && !this.signedIn() ? Page.Home : this.serverReturn);
      this.notice = this.t('notice_server_saved');
    } catch (error) {
      this.fail(error as Error, this.t('error_server_save'));
    } finally {
      this.busy = '';
    }
  }

  private async signIn(): Promise<void> {
    if (this.busy.length > 0 || this.secretDraft.trim().length === 0) return;
    let input: string = this.secretDraft.trim();
    this.secretDraft = '';
    if (!this.model?.status.serverUrl) {
      input = '';
      this.editServer(this.page);
      this.issue = this.t('error_server_setup_required');
      return;
    }
    this.busy = 'login';
    this.issue = '';
    try {
      const result: Promise<boolean> = appServices.login(input);
      input = '';
      if (!await result) this.issue = this.t('error_login_incomplete');
      else this.navigate(this.restoreReturn === Page.Pair ? Page.Pair : Page.Home);
    } catch (error) {
      this.fail(error as Error, this.t('error_login_retry'));
    } finally {
      input = '';
      this.busy = '';
    }
  }

  private async createAccount(): Promise<void> {
    if (this.busy.length > 0) return;
    this.secretDraft = '';
    if (!this.model?.status.serverUrl) {
      this.editServer(this.page);
      this.issue = this.t('error_server_setup_required');
      return;
    }
    this.busy = 'create';
    this.issue = '';
    const visibility: number = this.visibilityEpoch;
    const next: Page = this.page === Page.Pair ? Page.Pair : Page.Home;
    try {
      const backup: string = await appServices.createAccount();
      if (this.visible && visibility === this.visibilityEpoch && this.signedIn()) this.showBackup(backup, next);
    } catch (error) {
      this.fail(error as Error, this.t('error_account_create'));
    } finally {
      this.busy = '';
    }
  }

  private showBackup(secret: string, from: Page): void {
    this.backupReturn = from;
    this.navigate(Page.Backup);
    this.backup = secret;
  }

  private confirmBackup(): void {
    AlertDialog.show({
      title: this.t('backup_confirm_title'),
      message: this.t('backup_confirm_detail'),
      primaryButton: { value: this.t('action_cancel'), action: (): void => {} },
      secondaryButton: { value: this.t('action_show'), action: (): void => {
        try {
          this.showBackup(appServices.backupSecret(), Page.Settings);
        } catch (_e) {
          this.issue = this.t('error_backup_unavailable');
        }
      } }
    });
  }

  private async signOut(): Promise<void> {
    if (this.busy.length > 0) return;
    this.busy = 'logout';
    this.issue = '';
    try {
      await appServices.logout();
      this.clearChat();
      this.onlyActive = false;
      this.navigate(Page.Home);
      this.notice = this.t('notice_signed_out');
    } catch (error) {
      this.fail(error as Error, this.t('error_sign_out'));
    } finally {
      this.busy = '';
    }
  }

  private async pairTerminal(): Promise<void> {
    if (this.busy.length > 0 || !this.signedIn() || this.terminalDraft.trim().length === 0) return;
    this.busy = 'pair';
    this.issue = '';
    this.notice = '';
    try {
      if (await appServices.approveTerminal(this.terminalDraft)) {
        this.terminalDraft = '';
        this.navigate(Page.Home);
        this.notice = this.t('notice_terminal_paired');
        await this.refresh(false);
      } else {
        this.issue = this.t('error_terminal_server');
      }
    } catch (error) {
      this.fail(error as Error, this.t('error_terminal_pair'));
    } finally {
      this.busy = '';
    }
  }

  private async scanPairCode(): Promise<void> {
    if (!this.signedIn() || this.busy.length > 0) return;
    this.busy = 'scan';
    this.issue = '';
    try {
      const result: QrScanResult = await scanQrCode(this.getUIContext().getHostContext());
      if (this.page !== Page.Pair || !this.signedIn()) return;
      if (result.status === 'scanned') {
        if (deepLinkTarget(result.value).length === 0 || result.value.length > 2048) {
          this.issue = this.t('scan_invalid_pairing');
        } else {
          this.systemPairLink = null;
          this.terminalDraft = result.value;
          this.scannedLink = true;
        }
      } else if (result.status === 'unavailable') {
        this.issue = this.t('scan_unavailable');
      } else if (result.status === 'failed') {
        this.issue = this.t('scan_failed');
      }
    } finally { this.busy = ''; }
  }

  private submitPairCode(): void {
    if (this.busy.length > 0 || !this.signedIn()) return;
    if (deepLinkTarget(this.terminalDraft) !== 'account') {
      this.pairTerminal();
      return;
    }
    const link: string = this.terminalDraft;
    const account: string = this.model?.status.accountId ?? '';
    const server: string = this.server();
    AlertDialog.show({
      title: this.t('account_link_approve_title'),
      message: this.t('account_link_approve_detail'),
      primaryButton: { value: this.t('action_cancel'), action: (): void => {} },
      secondaryButton: { value: this.t('account_link_approve_action'), action: (): void => {
        if (this.page === Page.Pair && this.visible && this.model?.status.accountId === account && this.server() === server) {
          this.approveDevice(link);
        }
      } }
    });
  }

  private async approveDevice(link: string): Promise<void> {
    if (this.busy.length > 0 || !this.signedIn()) return;
    this.busy = 'pair';
    this.issue = '';
    try {
      if (await appServices.approveAccountLink(link)) {
        if (this.page === Page.Pair) {
          this.terminalDraft = '';
          this.scannedLink = false;
          this.notice = this.t('account_link_approved');
        }
      } else if (this.page === Page.Pair) {
        this.issue = this.t('account_link_failed');
      }
    } catch (error) {
      if (this.page === Page.Pair) this.fail(error as Error, this.t('account_link_failed'));
    } finally { this.busy = ''; }
  }

  private stopAccountLinkTimer(): void {
    if (this.linkTimer !== -1) clearTimeout(this.linkTimer);
    this.linkTimer = -1;
  }

  private clearAccountLink(): void {
    this.linkEpoch++;
    this.stopAccountLinkTimer();
    this.accountLinkCode = '';
    this.accountLinkLoading = false;
    appServices.cancelAccountLink();
  }

  private async beginAccountLink(): Promise<void> {
    if (this.signedIn() || this.accountLinkLoading) return;
    this.navigate(Page.AccountLink);
    this.clearAccountLink();
    const epoch: number = this.linkEpoch;
    this.accountLinkLoading = true;
    try {
      const code: string = await appServices.createAccountLink();
      if (this.page === Page.AccountLink && epoch === this.linkEpoch) this.accountLinkCode = code;
    } catch (_error) {
      if (this.page === Page.AccountLink && epoch === this.linkEpoch) this.issue = this.t('account_link_failed');
    } finally {
      if (epoch === this.linkEpoch) {
        this.accountLinkLoading = false;
        this.scheduleAccountLinkPoll();
      }
    }
  }

  private scheduleAccountLinkPoll(): void {
    this.stopAccountLinkTimer();
    if (this.page !== Page.AccountLink || !this.visible || this.accountLinkCode.length === 0 || this.linkPollActive) return;
    this.linkTimer = setTimeout((): void => {
      this.linkTimer = -1;
      this.checkAccountLink();
    }, 2000);
  }

  private async checkAccountLink(): Promise<void> {
    if (this.page !== Page.AccountLink || !this.visible || this.linkPollActive || this.accountLinkCode.length === 0) return;
    const epoch: number = this.linkEpoch;
    this.linkPollActive = true;
    try {
      const signedIn: boolean = await appServices.pollAccountLink(this.accountLinkCode);
      if (epoch !== this.linkEpoch || this.page !== Page.AccountLink) return;
      if (signedIn) this.navigate(this.restoreReturn === Page.Pair ? Page.Pair : Page.Home);
    } catch (_error) {
      if (epoch === this.linkEpoch && this.page === Page.AccountLink) {
        this.clearAccountLink();
        this.issue = this.t('account_link_failed');
      }
    } finally {
      this.linkPollActive = false;
      this.scheduleAccountLinkPoll();
    }
  }

  private async refresh(clearNotice: boolean = true): Promise<void> {
    if (!this.signedIn() || this.refreshing) return;
    this.refreshing = true;
    this.issue = '';
    if (clearNotice) this.notice = '';
    try {
      await appServices.syncNow();
    } catch (error) {
      this.fail(error as Error, this.t('error_refresh'));
    } finally {
      this.refreshing = false;
    }
  }

  private machineChoices(): CliMachine[] {
    return this.model?.machines ?? [];
  }

  private selectedMachine(): CliMachine | undefined {
    return this.machineChoices().find((machine: CliMachine): boolean => machine.id === this.spawnMachine);
  }

  private selectMachine(machine: CliMachine): void {
    if (this.spawnMachine !== machine.id) this.spawnPath = '';
    this.spawnMachine = machine.id;
    if (!machine.harnesses.includes(this.spawnHarness)) this.spawnHarness = machine.harnesses[0] ?? 'claude';
    this.issue = '';
  }

  private harnessLabel(value: CliHarness): string {
    if (value === 'codex') return 'Codex';
    if (value === 'agy') return 'Antigravity';
    return 'Claude Code';
  }

  private openNewSession(): void {
    if (!this.signedIn()) return;
    this.navigate(Page.NewSession);
    if (this.selectedMachine() === undefined) {
      const machine: CliMachine | undefined = this.machineChoices().find((item: CliMachine): boolean => item.canSpawn);
      if (machine !== undefined) this.selectMachine(machine);
    }
    appServices.refreshMachines().catch((): void => {
      if (this.page === Page.NewSession) this.issue = this.t('new_machine_refresh_failed');
    });
  }

  private canSpawn(): boolean {
    const machine: CliMachine | undefined = this.selectedMachine();
    return this.busy.length === 0 && this.connected() && !this.uncertainSpawn && this.announcedSession.length === 0 &&
      this.spawnApproval.length === 0 && machine?.canSpawn === true && machine.harnesses.includes(this.spawnHarness) &&
      absoluteProjectPath(this.spawnPath, machine.platform);
  }

  private openAnnouncedSession(): void {
    if (this.page !== Page.NewSession || this.busy.length > 0 || !this.signedIn()) return;
    const row: UiSessionRow | undefined = sessionRows(this.model?.sessions ?? [], this.model?.activities ?? [], Date.now(),
      this.localText, this.formatAge).find((item: UiSessionRow): boolean => item.id === this.announcedSession);
    if (row !== undefined) this.openChat(row);
  }

  private async startSession(approved: string = ''): Promise<void> {
    if (approved.length > 0 ? this.busy.length > 0 || this.spawnApproval !== approved : !this.canSpawn()) return;
    this.busy = 'spawn';
    this.issue = '';
    this.notice = '';
    this.spawnApproval = '';
    try {
      const result: CliSpawnResult = approved.length > 0 ? await appServices.approveCliDirectoryCreation(approved) :
        await appServices.spawnCliSession({
          machineId: this.spawnMachine, directory: this.spawnPath, harness: this.spawnHarness
        });
      if (this.page !== Page.NewSession) {
        if (result.approvalId !== undefined) appServices.cancelCliDirectoryCreation(result.approvalId);
        return;
      }
      if (result.kind === 'success' && result.sessionId !== undefined) {
        this.announcedSession = result.sessionId;
        this.notice = this.t('new_session_syncing');
      } else if (result.kind === 'needs_directory_approval' && result.approvalId !== undefined) {
        this.spawnApproval = result.approvalId;
      } else if (result.error === 'spawn_unconfirmed') {
        this.uncertainSpawn = true;
        this.issue = this.t('new_session_unconfirmed');
      } else {
        this.issue = errorLabel(result.error ?? '', this.t('new_session_failed'), this.localText);
      }
    } catch (error) {
      if (this.page === Page.NewSession) this.fail(error as Error, this.t('new_session_failed'));
    } finally {
      this.busy = '';
      if (this.announcedSession.length > 0) this.openAnnouncedSession();
    }
  }

  private clearChat(): void {
    this.chatId = '';
    this.chatTitle = '';
    this.chatDraft = '';
    this.photoDrafts = [];
    this.rows = [];
    this.expanded = [];
    this.acknowledged = [];
    this.approving = '';
    this.stopFollowingTimer();
  }

  private keepChatDraft(): void {
    if (this.chatId.length === 0) return;
    this.chatDrafts.delete(this.chatId);
    if (this.chatDraft.length > 0) {
      this.chatDrafts.set(this.chatId, this.chatDraft);
      if (this.chatDrafts.size > 64) {
        const oldest: string | undefined = this.chatDrafts.keys().next().value;
        if (oldest !== undefined) this.chatDrafts.delete(oldest);
      }
    }
  }

  private async openChat(row: UiSessionRow): Promise<void> {
    if (this.busy.length > 0 || this.approving.length > 0 || !this.signedIn() ||
      (this.page === Page.Chat && row.id === this.chatId)) return;
    this.keepChatDraft();
    this.clearChat();
    this.chatId = row.id;
    this.chatTitle = row.name;
    this.chatDraft = this.chatDrafts.get(row.id) ?? '';
    this.photoDrafts = this.chatPhotos.get(row.id) ?? [];
    this.followsLatest = true;
    this.navigate(Page.Chat);
    try {
      await appServices.openSession(row.id);
    } catch (error) {
      if (this.chatId === row.id) this.fail(error as Error, this.t('error_session_open'));
    }
  }

  private stopFollowingTimer(): void {
    if (this.followTimer !== -1) clearTimeout(this.followTimer);
    this.followTimer = -1;
  }

  private followEnd(): void {
    this.stopFollowingTimer();
    if (this.page !== Page.Chat) return;
    this.followTimer = setTimeout((): void => {
      this.followTimer = -1;
      if (this.page === Page.Chat && this.followsLatest) this.chatScroller.scrollEdge(Edge.Bottom);
    }, 40);
  }

  private async loadOlder(): Promise<void> {
    if (this.busy.length > 0 || this.model?.conversation.loading || !this.model?.conversation.hasMoreOlder) return;
    const chat: string = this.chatId;
    this.busy = 'history';
    this.followsLatest = false;
    this.issue = '';
    try {
      await appServices.loadOlder();
    } catch (error) {
      if (this.chatId === chat) this.fail(error as Error, this.t('error_history_load'));
    } finally {
      this.busy = '';
    }
  }

  private setChatPhotos(photos: RelayAttachmentDraft[]): void {
    if (this.chatId.length === 0) return;
    if (photos.length === 0) this.chatPhotos.delete(this.chatId);
    else this.chatPhotos.set(this.chatId, photos);
    this.photoDrafts = photos;
  }

  private wipeChatPhotos(): void {
    for (const photos of this.chatPhotos.values()) for (const photo of photos) photo.bytes.fill(0);
    this.chatPhotos.clear();
    this.photoDrafts = [];
  }

  private removePhoto(id: string): void {
    if (this.busy.length > 0) return;
    this.photoDrafts.find((photo: RelayAttachmentDraft): boolean => photo.id === id)?.bytes.fill(0);
    this.setChatPhotos(this.photoDrafts.filter((photo: RelayAttachmentDraft): boolean => photo.id !== id));
  }

  private async pickPhotos(): Promise<void> {
    if (this.busy.length > 0 || !this.currentSession()?.canAttach) return;
    const sid: string = this.chatId;
    const account: string = this.model?.status.accountId ?? '';
    this.busy = 'attach_picker';
    this.issue = '';
    const current: () => boolean = (): boolean => this.page === Page.Chat && this.signedIn() &&
      this.chatId === sid && this.model?.status.accountId === account;
    try {
      const result: PickRelayImagesResult = await pickRelayImages(RelayAttachmentCountLimit - this.photoDrafts.length, current);
      if (!current()) {
        for (const draft of result.drafts) draft.bytes.fill(0);
        return;
      }
      if (result.drafts.length > 0) this.setChatPhotos(this.photoDrafts.concat(result.drafts));
      if (result.status === 'unavailable') this.issue = this.t('attachment_unavailable');
      if (result.status === 'failed' || result.failed > 0) this.issue = this.t('attachment_picker_failed');
    } finally { this.busy = ''; }
  }

  private clearAttachmentPreview(): void {
    this.previewEpoch++;
    const held: image.PixelMap | null = this.previewImage;
    this.previewImage = null;
    this.previewTitle = '';
    this.previewMessage = '';
    this.previewLoading = false;
    if (held !== null) held.release().catch((_error: Error): void => {});
  }

  private openAttachment(row: UiChatItem): void {
    if (!row.picture || !this.signedIn() || this.busy.length > 0 || row.seq === 0) return;
    this.navigate(Page.Attachment);
    this.previewTitle = row.title;
    this.previewMessage = row.id;
    this.loadAttachmentPreview();
  }

  private async loadAttachmentPreview(): Promise<void> {
    const request: number = ++this.previewEpoch;
    this.previewLoading = true;
    this.issue = '';
    let received: RelayReceivedAttachment | null = null;
    try {
      received = await appServices.receiveAttachment(this.previewMessage);
      if (request !== this.previewEpoch) return;
      const picture: image.PixelMap = await decodeAttachmentPreview(received.bytes);
      if (request !== this.previewEpoch) { await picture.release(); return; }
      this.previewTitle = received.name;
      this.previewImage = picture;
    } catch (error) {
      if (request === this.previewEpoch) this.fail(error as Error, this.t('attachment_preview_failed'));
    } finally {
      received?.bytes.fill(0);
      if (request === this.previewEpoch) this.previewLoading = false;
    }
  }

  private async send(): Promise<void> {
    if (this.busy.length > 0 || (this.chatDraft.trim().length === 0 && this.photoDrafts.length === 0) || !this.signedIn()) return;
    this.busy = 'send';
    this.issue = '';
    this.notice = '';
    const draft: string = this.chatDraft;
    const chat: string = this.chatId;
    try {
      if (this.photoDrafts.length > 0) {
        if (!this.currentSession()?.canAttach) { this.issue = this.t('attachment_unavailable'); return; }
        const result: RelayAttachmentSend = await appServices.sendAttachments(draft, this.photoDrafts);
        if (chat !== this.chatId) return;
        const sentPhotos: Set<string> = new Set<string>(result.uploadedIds);
        for (const photo of this.photoDrafts) if (sentPhotos.has(photo.id)) photo.bytes.fill(0);
        this.setChatPhotos(this.photoDrafts.filter((photo: RelayAttachmentDraft): boolean => !sentPhotos.has(photo.id)));
        const count: number = result.rejectedIds.length + result.failedIds.length;
        if (count > 0) this.issue = this.t('attachment_send_incomplete', count.toString());
        if (!result.send) return;
      } else {
        await appServices.send(draft);
      }
      if (chat === this.chatId && draft === this.chatDraft) this.chatDraft = '';
      this.followsLatest = true;
      this.followEnd();
    } catch (error) {
      if (chat === this.chatId) this.fail(error as Error, this.t('error_send_queue'));
    } finally {
      this.busy = '';
    }
  }

  private async changeOutbox(localId: string, discard: boolean): Promise<void> {
    if (this.busy.length > 0 || !this.signedIn()) return;
    this.busy = 'outbox';
    this.issue = '';
    try {
      if (discard) await appServices.discardOutbox(localId);
      else await appServices.retryOutbox(localId);
    } catch (error) {
      this.fail(error as Error, discard ? this.t('error_discard') : this.t('error_send_retry'));
    } finally {
      this.busy = '';
    }
  }

  private async answer(request: PendingApproval, decision: 'approved' | 'approved_for_session' | 'denied' | 'abort'): Promise<void> {
    if (this.approving.length > 0 || !this.connected() || this.acknowledged.includes(request.id) ||
      !this.model?.pending.some((item: PendingApproval): boolean => item.id === request.id)) return;
    const chat: string = this.chatId;
    this.approving = request.id;
    this.issue = '';
    this.notice = '';
    try {
      await appServices.decision(request.id, decision, '',
        decision === 'approved_for_session' ? sessionGrant(request.tool, request.args) : []);
      if (this.chatId === chat && this.model?.pending.some((item: PendingApproval): boolean => item.id === request.id)) {
        this.acknowledged = this.acknowledged.concat(request.id);
      }
    } catch (error) {
      if (this.chatId === chat) this.fail(error as Error, this.t('error_permission'));
    } finally {
      if (this.chatId === chat) this.approving = '';
    }
  }

  private async submitQuestion(form: RelayQuestionForm, answers: RelayQuestionAnswer[]): Promise<void> {
    if (this.page !== Page.Chat || !this.connected() || this.approving.length > 0 ||
      this.acknowledged.includes(form.id)) return;
    this.approving = form.id;
    this.issue = '';
    try {
      await appServices.answerQuestion(form, answers);
      if (this.isChatPage(this.page) && this.chatId === form.sessionId &&
        this.model?.questions.some((current: RelayQuestionForm): boolean =>
          current.accountEpoch === form.accountEpoch && current.id === form.id)) {
        this.acknowledged = this.acknowledged.concat([form.id]);
      }
    } catch (error) {
      if (this.chatId === form.sessionId) this.fail(error as Error, this.t('question_send_failed'));
    } finally { if (this.approving === form.id) this.approving = ''; }
  }

  private confirmAbort(): void {
    if (!this.connected() || this.approving.length > 0) return;
    const chat: string = this.chatId;
    AlertDialog.show({
      title: this.t('abort_confirm_title'),
      message: this.t('abort_confirm_detail'),
      primaryButton: { value: this.t('action_cancel'), action: (): void => {} },
      secondaryButton: { value: this.t('action_abort'), action: (): void => {
        if (this.chatId === chat) this.abort();
      } }
    });
  }

  private async abort(): Promise<void> {
    if (!this.connected() || this.approving.length > 0) return;
    const chat: string = this.chatId;
    this.approving = 'abort';
    this.issue = '';
    this.notice = '';
    try {
      await appServices.abort();
      if (this.chatId === chat) this.notice = this.t('notice_abort');
    } catch (error) {
      if (this.chatId === chat) this.fail(error as Error, this.t('error_abort'));
    } finally {
      if (this.chatId === chat) this.approving = '';
    }
  }

  private toggle(id: string): void {
    this.expanded = this.expanded.includes(id) ? this.expanded.filter((item: string): boolean => item !== id)
      : this.expanded.concat(id);
  }

  private openLink(link: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (context === undefined) return;
    context.startAbility({ action: 'ohos.want.action.viewData', uri: link })
      .catch((): void => { this.issue = this.t('error_open_link'); });
  }

  @Builder
  private action($$: HomeAction) {
    Button($$.label, { type: ButtonType.Capsule })
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .fontColor($$.primary ? $r('app.color.brandText') : $r('app.color.textPrimary'))
      .backgroundColor($$.primary ? $r('app.color.brand') : $r('app.color.buttonSecondary'))
      .enabled($$.enabled !== false)
      .width($$.wide ? '100%' : undefined)
      .constraintSize({ minHeight: 44 })
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .opacity($$.enabled !== false ? 1 : 0.55)
      .onClick($$.run)
  }

  @Builder
  private heading($$: HomeHeading) {
    Column({ space: 6 }) {
      Text($$.title).width('100%').fontSize(28).fontWeight(FontWeight.Bold).fontColor($r('app.color.textPrimary'))
      if ($$.detail.length > 0) {
        Text($$.detail).width('100%').fontSize(14).fontColor($r('app.color.textSecondary'))
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  private feedback() {
    if (this.shownIssue().length > 0) {
      Text(this.shownIssue()).width('100%').fontSize(14).fontColor($r('app.color.warningText'))
        .backgroundColor($r('app.color.warningSurface')).padding(10).borderRadius(10)
    } else if (this.notice.length > 0) {
      Text(this.notice).width('100%').fontSize(14).fontColor($r('app.color.textPrimary'))
        .backgroundColor($r('app.color.chipBackground')).padding(10).borderRadius(10)
    }
  }

  @Builder
  private languagePicker() {
    Column({ space: 4 }) {
      Text(this.t('settings_language')).fontSize(13).fontColor($r('app.color.textSecondary'))
      Select(this.languageChoices())
        .selected(this.languageIndex())
        .value(this.t(LanguageOptions[this.languageIndex()].label))
        .enabled(this.busy.length === 0)
        .onSelect((index: number): void => { this.changeLanguage(index); })
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  private welcomePage() {
    if (this.model?.status.error === 'secure_storage_unavailable' && !this.model.status.serverUrl) {
      Column({ space: 14 }) {
        this.heading({ title: this.t('startup_failed'), detail: this.t('startup_failed_detail') })
      }.padding(24).width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else if (this.model === undefined || (!this.model.status.loaded && !this.model.status.serverUrl)) {
      Column({ space: 14 }) {
        LoadingProgress().width(28).height(28).color($r('app.color.brand'))
        Text(this.t('startup_loading')).fontSize(15).fontColor($r('app.color.textSecondary'))
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else {
      Scroll() {
        Column({ space: 20 }) {
          Row() {
            Blank()
            this.action({ label: this.t('settings_title'), run: () => this.navigate(Page.Settings) })
          }.width('100%')
          Column({ space: 16 }) {
            Image($r('app.media.happy_wordmark')).width(156).height(92).objectFit(ImageFit.Contain)
              .accessibilityText('Happy')
            Text(this.t('welcome_title')).fontSize(32).fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.welcomeText')).textAlign(TextAlign.Center).width('100%')
            Text(this.t('welcome_detail')).fontSize(16).fontColor($r('app.color.welcomeText'))
              .textAlign(TextAlign.Center).width('100%')
          }.width('100%').constraintSize({ maxWidth: 420 }).padding({ top: 38, bottom: 38 })
          Column({ space: 12 }) {
            this.feedback()
            this.action({ label: this.t('welcome_pair'), run: () => this.openPair(Page.Home), primary: true, wide: true })
            this.action({ label: this.t('welcome_restore'), run: () => this.openRestore(Page.Home), wide: true })
            this.action({ label: this.t('agent_connections_title'), run: () => this.showAgentConnections(Page.Home), wide: true })
            this.action({ label: this.t('cloud_connect'), run: () => this.showServerConnect(Page.Home), wide: true })
          }.width('100%').constraintSize({ maxWidth: 420 })
        }.width('100%').constraintSize({ minHeight: '100%' }).justifyContent(FlexAlign.SpaceBetween)
        .padding({ left: 24, right: 24, top: 8, bottom: 26 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
      .linearGradient({ angle: 150, colors: [[$r('app.color.welcomeBase'), 0], [$r('app.color.welcomeTint'), 0.6],
        [$r('app.color.welcomeBase'), 1]] })
    }
  }

  @Builder
  private loginPage() {
    this.heading({ title: this.t('welcome_restore'), detail: this.t('restore_detail') })
    this.feedback()
    Text(this.t('account_key')).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.textPrimary'))
    TextInput({ text: this.secretDraft, placeholder: this.t('backup_paste') })
      .type(InputType.Password)
      .showPasswordIcon(false)
      .maxLength(512)
      .width('100%').fontColor($r('app.color.textPrimary'))
      .placeholderColor($r('app.color.textSecondary')).backgroundColor($r('app.color.inputBackground'))
      .onChange((value: string): void => { this.secretDraft = value; this.issue = ''; })
    this.action({ label: this.busy === 'login' ? this.t('login_pending') : this.t('action_sign_in'), run: () => { this.signIn(); },
      enabled: this.busy.length === 0 && this.secretDraft.trim().length > 0, primary: true, wide: true })
    if (!this.model?.status.saved) {
      this.action({ label: this.t('account_link_restore'), run: () => { this.beginAccountLink(); },
        enabled: this.busy.length === 0, wide: true })
    }
    Text(this.t('server_label', this.server())).fontSize(14).fontColor($r('app.color.textSecondary'))
    this.action({ label: this.t('action_configure_server'), run: () => this.editServer(Page.Restore), enabled: this.busy.length === 0 })
  }

  @Builder
  private serverPage() {
    this.heading({ title: this.t('server_title'), detail: this.t('server_detail') })
    TextInput({ text: this.serverDraft, placeholder: DEFAULT_SERVER })
      .type(InputType.URL).maxLength(2048).width('100%')
      .fontColor($r('app.color.textPrimary')).placeholderColor($r('app.color.textSecondary'))
      .backgroundColor($r('app.color.inputBackground')).enabled(this.busy !== 'server')
      .onChange((value: string): void => { this.serverDraft = value; this.issue = ''; })
    if (this.model?.status.saved) {
      Text(this.t('server_switch_warning'))
        .fontSize(14).fontColor($r('app.color.textSecondary'))
    }
    this.feedback()
    this.action({ label: this.busy === 'server' ? this.t('server_check_pending') : this.t('action_test_save_server'), run: () => { this.saveServer(); },
      enabled: this.busy.length === 0 && this.serverDraft.trim().length > 0, primary: true })
  }

  @Builder
  private settingsPage() {
    this.heading({ title: this.t('settings_title'), detail: 'Happy ' + (this.model?.version ?? '') })
    this.feedback()
    this.action({ label: this.t('appearance_title'), run: () => this.navigate(Page.Appearance),
      enabled: this.busy.length === 0, wide: true })
    this.action({ label: this.t('agent_connections_title'), run: () => this.showAgentConnections(Page.Settings),
      enabled: this.busy.length === 0, wide: true })
    this.action({ label: this.t('cloud_connect'), run: () => this.showServerConnect(Page.Settings),
      enabled: this.busy.length === 0, wide: true })
    Column({ space: 8 }) {
      Text(this.t('account_id')).fontSize(13).fontColor($r('app.color.textSecondary'))
      Text(this.model?.status.accountId || this.t('account_signed_out')).fontSize(16).fontColor($r('app.color.textPrimary'))
      Divider().color($r('app.color.line'))
      Text(this.t('server_label', this.statusText())).fontSize(13).fontColor($r('app.color.textSecondary'))
      Text(this.server()).fontSize(16).fontColor($r('app.color.textPrimary'))
      this.action({ label: this.t('action_configure_server'), run: () => this.editServer(Page.Settings), enabled: this.busy.length === 0 })
    }.alignItems(HorizontalAlign.Start).width('100%').padding(14).backgroundColor($r('app.color.card')).borderRadius(14)
    if (this.signedIn()) {
      this.action({ label: this.t('action_pair_terminal'), run: () => this.openPair(Page.Settings), enabled: this.busy.length === 0 })
      this.action({ label: this.t('action_show_backup'), run: () => this.confirmBackup(), enabled: this.busy.length === 0 })
    }
    if (this.model?.status.saved) {
      this.action({ label: this.busy === 'logout' ? this.t('sign_out_pending') : this.t('action_sign_out'), enabled: this.busy.length === 0, run: () => {
        AlertDialog.show({
          title: this.t('sign_out_confirm_title'),
          message: this.t('sign_out_confirm_detail'),
          primaryButton: { value: this.t('action_cancel'), action: (): void => {} },
          secondaryButton: { value: this.t('action_sign_out'), action: (): void => { this.signOut(); } }
        });
      } })
    }
  }

  private agentError(): string {
    switch (this.agentView.error) {
      case 'agent_pair_code_invalid':
      case 'agent_pair_code_expired':
      case 'agent_pair_update_required':
      case 'agent_pair_code_used':
      case 'agent_pair_mismatch':
      case 'agent_pair_disabled':
      case 'agent_pair_tailcat_required':
      case 'agent_pair_rejected':
      case 'agent_pair_proof_invalid':
      case 'agent_pair_unreachable':
      case 'agent_pair_save_failed': return this.t(this.agentView.error);
      default: return this.t('agent_pair_response_invalid');
    }
  }

  @Builder
  private agentConnectionsPage() {
    this.heading({ title: this.t('agent_connections_title'), detail: this.t('agent_connections_detail') })
    this.feedback()
    if (this.agentListLoading) {
      LoadingProgress().width(24).height(24).color($r('app.color.brand'))
    } else {
      ForEach(this.agentAccounts, (account: SavedAgentSummary) => {
        Row({ space: 12 }) {
          Button(account.name, { type: ButtonType.Normal }).layoutWeight(1)
            .fontSize(16).fontColor($r('app.color.textPrimary')).backgroundColor($r('app.color.buttonSecondary'))
            .enabled(this.busy.length === 0)
            .onClick((): void => this.openAgentWorkspace(account))
          this.action({ label: this.t('agent_forget'), run: () => this.confirmForgetAgent(account),
            enabled: this.busy.length === 0 })
        }.width('100%').padding(12).backgroundColor($r('app.color.card')).borderRadius(14)
      }, (account: SavedAgentSummary): string => account.id + ':' + account.name)
      if (this.issue.length > 0) {
        this.action({ label: this.t('action_retry'), run: () => { this.issue = ''; this.reloadAgentAccounts(); } })
      }
    }
    this.action({ label: this.t('agent_pair_title'), run: () => this.navigate(Page.AgentEnroll),
      enabled: this.busy.length === 0, primary: true, wide: true })
    this.action({ label: this.t('cloud_connect'), run: () => this.showServerConnect(Page.AgentConnections),
      enabled: this.busy.length === 0, wide: true })
  }

  private serverConnectError(): string {
    const key: string = this.serverConnectView.error;
    const detail: string = this.t(key);
    return detail === key ? this.t('cloud_request_failed') : detail;
  }

  @Builder
  private cloudNameForm() {
    this.heading({ title: this.t(this.serverConnectView.waitlist ? 'cloud_reserve_title' : 'cloud_create_title'),
      detail: this.t('cloud_name_rules') })
    TextInput({ text: this.cloudName, placeholder: this.t('cloud_name_placeholder') })
      .maxLength(32).type(InputType.Normal).width('100%').fontColor($r('app.color.textPrimary'))
      .backgroundColor($r('app.color.inputBackground'))
      .onChange((value: string): void => { this.issue = ''; this.changeCloudName(value); })
    if (this.cloudNameChecking || this.cloudNameStatus.length > 0) {
      Text(this.t(this.cloudNameChecking ? 'cloud_name_checking' : 'cloud_name_' + this.cloudNameStatus))
        .width('100%').fontSize(13).fontColor($r('app.color.textSecondary'))
    }
    this.action({ label: this.t(this.serverConnectView.waitlist ? 'cloud_reserve_title' : 'cloud_create_title'),
      enabled: this.cloudNameStatus === 'available' && !this.cloudNameChecking,
      run: () => { this.serverConnect.createServer(this.cloudName); }, primary: true, wide: true })
    if (this.serverConnectView.servers.length > 0) {
      this.action({ label: this.t('cloud_servers_title'), run: () => { this.cloudCreateVisible = false; this.changeCloudName(''); },
        wide: true })
    }
  }

  @Builder
  private serverConnectPage() {
    this.feedback()
    if (this.serverConnectView.error.length > 0) {
      Text(this.serverConnectError()).width('100%').fontSize(14).padding(10).borderRadius(10)
        .backgroundColor($r('app.color.warningSurface')).fontColor($r('app.color.warningText'))
    }
    if (this.serverConnectView.phase === 'start') {
      this.heading({ title: 'Happy Cloud', detail: this.t('cloud_welcome_detail') })
      this.action({ label: this.t('cloud_sign_in_github'), run: () => { this.openSignInBrowser(this.serverConnect.beginCloud()); },
        enabled: this.busy.length === 0, primary: true, wide: true })
      this.action({ label: this.t('team_scan'), run: () => { this.scanTeamServer(); }, enabled: this.busy.length === 0, wide: true })
    } else if (this.serverConnectView.phase === 'methods') {
      this.heading({ title: this.t('team_sign_in_title'), detail: this.serverConnectView.name })
      ForEach(this.serverConnectView.methods, (method: OAuthMethod) => {
        this.action({ label: this.t('team_sign_in_method', method.name, oauthEndpoint(method.authorizationUrl)?.hostname ?? ''),
          enabled: this.busy.length === 0, wide: true,
          run: () => { this.openSignInBrowser(this.serverConnect.beginTeam(method)); } })
      }, (method: OAuthMethod): string => method.id)
    } else if (this.serverConnectView.phase === 'browser' || this.serverConnectView.phase === 'working') {
      this.heading({ title: this.t(this.serverConnectView.phase === 'browser' ? 'oauth_finish_browser' : 'cloud_connecting'),
        detail: this.serverConnectView.name })
      LoadingProgress().width(24).height(24).color($r('app.color.brand'))
    } else if (this.serverConnectView.phase === 'servers') {
      if (this.cloudCreateVisible || this.serverConnectView.servers.length === 0) {
        this.cloudNameForm()
      } else {
        this.heading({ title: this.t('cloud_servers_title'), detail: this.t('cloud_servers_detail') })
        ForEach(this.serverConnectView.servers, (server: CloudServerEntry) => {
          this.action({ label: server.displayName + ' · @' + server.name, enabled: this.busy.length === 0, wide: true,
            run: () => { this.serverConnect.selectServer(server); } })
        }, (server: CloudServerEntry): string => server.id)
        this.action({ label: this.t(this.serverConnectView.waitlist ? 'cloud_reserve_title' : 'cloud_create_title'), wide: true,
          run: () => { this.cloudCreateVisible = true; } })
        this.action({ label: this.t('action_refresh'), run: () => { this.serverConnect.refreshServers(); }, wide: true })
        this.action({ label: this.t('cloud_change_account'), run: () => this.serverConnect.reset(), wide: true })
      }
    } else if (this.serverConnectView.phase === 'waiting' || this.serverConnectView.phase === 'banned') {
      this.heading({ title: this.t(this.serverConnectView.phase === 'waiting' ? 'cloud_waiting_title' : 'cloud_banned_title'),
        detail: this.serverConnectView.name })
      if (this.serverConnectView.phase === 'waiting') {
        this.action({ label: this.t('action_refresh'), run: () => { this.serverConnect.recheckWaitlist(); }, wide: true })
      }
    } else if (this.serverConnectView.phase === 'profile') {
      this.heading({ title: this.t('team_profile_title'), detail: this.serverConnectView.name })
      TextInput({ text: this.teamProfileName, placeholder: this.t('team_profile_placeholder') }).maxLength(100).width('100%')
        .fontColor($r('app.color.textPrimary')).backgroundColor($r('app.color.inputBackground'))
        .onChange((value: string): void => { this.teamProfileName = value; })
      this.action({ label: this.t('team_profile_save'), enabled: this.teamProfileName.trim().length > 0,
        run: () => { this.serverConnect.saveProfile(this.teamProfileName); }, primary: true, wide: true })
    } else {
      this.heading({ title: this.t('cloud_connect_failed'), detail: this.serverConnectView.name })
      this.action({ label: this.t('action_retry'), run: () => { this.serverConnect.retry(); }, primary: true, wide: true })
    }
  }

  @Builder
  private agentWorkspacePage() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text(this.agentWorkspaceView.thread === null ? this.agentWorkspaceView.name :
            (this.agentWorkspaceView.thread.title || this.t('agent_workspace_untitled')))
            .width('100%').fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.textPrimary')).maxLines(2)
          if (this.agentWorkspaceView.thread?.working) {
            Text(this.t('agent_workspace_working')).width('100%').fontSize(13).fontColor($r('app.color.textSecondary'))
          }
        }.layoutWeight(1)
        this.action({ label: this.t(this.agentWorkspaceView.refreshing ? 'refresh_pending' : 'action_refresh'),
          enabled: !this.agentWorkspaceView.refreshing && !this.agentWorkspaceView.loading && !this.agentWorkspaceView.sending,
          run: () => { this.agentWorkspace.refresh(); } })
      }.width('100%')
      if (this.agentWorkspaceView.error.length > 0) {
        Text(this.t(this.agentWorkspaceView.error)).width('100%').fontSize(14).padding(10).borderRadius(10)
          .backgroundColor($r('app.color.warningSurface')).fontColor($r('app.color.warningText'))
      }
      if (this.agentWorkspaceView.loading) {
        LoadingProgress().width(24).height(24).color($r('app.color.brand'))
      } else if (this.agentWorkspaceView.thread === null) {
        if (this.agentWorkspaceView.threads.length === 0 && this.agentWorkspaceView.error.length === 0) {
          Text(this.t('agent_workspace_empty')).fontSize(15).fontColor($r('app.color.textSecondary'))
        }
        List({ space: 4 }) {
          ForEach(this.agentWorkspaceView.threads, (thread: AgentThread) => {
            ListItem() {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  Text(thread.title || this.t('agent_workspace_untitled')).layoutWeight(1)
                    .maxLines(2).fontSize(16).fontColor($r('app.color.textPrimary'))
                  if (thread.archived || thread.working) {
                    Text(this.t(thread.archived ? 'agent_workspace_archived' : 'agent_workspace_working'))
                      .fontSize(12).fontColor($r('app.color.textSecondary'))
                  }
                }.width('100%')
              }.width('100%').padding(10).borderRadius(10).backgroundColor($r('app.color.card'))
              .onClick((): void => { this.agentFollow = true; this.agentWorkspace.select(thread); })
            }
          }, (thread: AgentThread): string => JSON.stringify([thread.id, thread.title, thread.status, thread.archived]))
        }.width('100%').layoutWeight(1)
      } else {
        List({ scroller: this.agentScroller, space: 8 }) {
          ListItem() {
            if (this.agentWorkspaceView.hasOlder) {
              this.action({ label: this.t(this.agentWorkspaceView.loadingOlder ? 'history_pending' :
                this.agentWorkspaceView.olderFailed ? 'action_retry' : 'action_load_older'),
                enabled: !this.agentWorkspaceView.loadingOlder && !this.agentWorkspaceView.refreshing &&
                  !this.agentWorkspaceView.sending && this.agentWorkspaceView.error !== 'agent_api_revoked',
                run: () => { this.agentFollow = false; this.agentWorkspace.loadOlder(); } })
            }
          }
          ForEach(this.agentWorkspaceView.rows, (message: AgentMessage) => {
            ListItem() { this.agentMessageBubble(message) }
          }, (message: AgentMessage): string => message.id + ':' + agentMessageRevision(message))
        }.width('100%').layoutWeight(1).maintainVisibleContentPosition(true)
        .onScrollFrameBegin((offset: number, state: ScrollState) => {
          if (state === ScrollState.Scroll) this.agentFollow = false;
          return { offsetRemain: offset };
        })
        .onReachEnd((): void => { this.agentFollow = true; })
        if (!this.agentFollow && this.agentWorkspaceView.rows.length > 0) {
          this.action({ label: this.t('action_back_to_latest'), run: () => {
            this.agentFollow = true;
            this.agentScroller.scrollEdge(Edge.Bottom);
          } })
        }
        if (this.agentWorkspaceView.thread.sendable && this.agentWorkspaceView.error !== 'agent_api_revoked') {
          if (this.agentWorkspaceView.mode !== null) {
            Text(this.t(this.agentWorkspaceView.mode.permissionMode === 'full_access' ? 'agent_workspace_full_access' :
              'agent_workspace_auto', this.agentWorkspaceView.mode.modelId)).fontSize(13).fontColor($r('app.color.textSecondary'))
          }
          if (this.agentWorkspaceView.uncertain) {
            Text(this.t('agent_workspace_send_uncertain')).fontSize(13).fontColor($r('app.color.warningText'))
          }
          Row({ space: 8 }) {
            TextArea({ text: this.agentWorkspaceView.draft, placeholder: this.t('chat_placeholder') })
              .layoutWeight(1).height(60).maxLength(24000)
              .fontColor($r('app.color.textPrimary')).backgroundColor($r('app.color.inputBackground'))
              .enabled(!this.agentWorkspaceView.sending && !this.agentWorkspaceView.uncertain)
              .onChange((text: string): void => this.agentWorkspace.edit(text))
            this.action({ label: this.t(this.agentWorkspaceView.sending ? 'send_pending' :
              this.agentWorkspaceView.uncertain ? 'action_retry' : 'action_send'),
              enabled: !this.agentWorkspaceView.sending && (this.agentWorkspaceView.uncertain ||
                (this.agentWorkspaceView.mode !== null && this.agentWorkspaceView.draft.trim().length > 0)), primary: true,
              run: () => { this.agentFollow = true; this.agentWorkspace.send(); } })
          }.width('100%')
          if (this.agentWorkspaceView.uncertain) {
            this.action({ label: this.t('agent_workspace_keep_draft'), enabled: !this.agentWorkspaceView.sending,
              run: () => this.agentWorkspace.abandonRetry() })
          }
        }
      }
    }.width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private agentMessageBubble(message: AgentMessage) {
    Row() {
      Column({ space: 6 }) {
        ForEach(agentBlockViews(message), (block: AgentBlockView) => {
          this.agentMessageBlock(block, 'agent:' + (this.agentWorkspaceView.thread?.id ?? '') + ':' + message.id + ':' + block.id)
        }, (block: AgentBlockView): string => block.id)
      }.width(message.role === 'user' ? '86%' : '100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(16)
        .backgroundColor(message.role === 'user' ? $r('app.color.chipBackground') : Color.Transparent)
    }.width('100%').justifyContent(message.role === 'user' ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  private agentMessageBlock(block: AgentBlockView, key: string) {
    if (block.kind === 'text') {
      this.richText(markdownLines(block.text))
    } else if (block.kind === 'reasoning') {
      this.action({ label: this.t(this.expanded.includes(key) ? 'action_hide_thinking' : 'action_show_thinking'),
        run: () => this.toggle(key) })
      if (this.expanded.includes(key)) {
        this.richText(markdownLines(block.text))
      }
    } else if (block.kind === 'tool' || block.kind === 'compaction') {
      Column({ space: 5 }) {
        Text(block.kind === 'compaction' ? this.t('agent_history_compaction') : (block.label || this.t('tool_generic')))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.textPrimary'))
        if (block.text.length > 0) {
          Text(block.text).fontSize(13).fontColor($r('app.color.textPrimary')).copyOption(CopyOptions.LocalDevice)
        }
        Text(this.t(block.status === 'running' ? 'tool_running' : block.status === 'failed' || block.status === 'error' ?
          'agent_tool_failed' : 'tool_call_finished')).fontSize(12).fontColor($r('app.color.textSecondary'))
        if (block.details.length > 0) {
          this.action({ label: this.t(this.expanded.includes(key) ? 'agent_hide_tool_details' : 'agent_show_tool_details'),
            run: () => this.toggle(key) })
          if (this.expanded.includes(key)) {
            Text(block.details).fontSize(13).fontFamily('monospace').fontColor($r('app.color.textPrimary'))
              .copyOption(CopyOptions.LocalDevice)
          }
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding(10).borderRadius(10).backgroundColor($r('app.color.card'))
    } else if (block.kind === 'file' || block.kind === 'image') {
      Text(block.kind === 'image' ? this.t('agent_image_placeholder') :
        this.t('file_attachment', block.label || this.t('file_untitled')) + (block.text.length > 0 ? ' · ' + block.text : ''))
        .width('100%').fontSize(14).fontColor($r('app.color.textSecondary'))
    } else {
      Text(this.t('message_unsupported')).fontSize(13).fontColor($r('app.color.textSecondary'))
    }
  }

  @Builder
  private agentEnrollPage() {
    if (this.agentView.phase === 'input') {
      this.heading({ title: this.t('agent_pair_title'), detail: this.t('agent_pair_instructions') })
      this.feedback()
      if (this.externalAgentReady) {
        Text(this.t('agent_pair_review')).width('100%').fontSize(15).fontColor($r('app.color.textSecondary'))
        this.action({ label: this.t('agent_pair_link_action'), run: () => this.submitReviewedAgentLink(),
          enabled: this.busy.length === 0, wide: true })
      }
      this.action({ label: this.t('scan_qr_action'), run: () => { this.scanAgent(); },
        enabled: this.busy.length === 0, primary: true, wide: true })
      TextInput({ text: this.agentLinkDraft, placeholder: this.t('agent_pair_paste') })
        .type(InputType.Password).showPasswordIcon(false).maxLength(16416).width('100%')
        .fontColor($r('app.color.textPrimary')).placeholderColor($r('app.color.textSecondary'))
        .backgroundColor($r('app.color.inputBackground')).enabled(this.busy.length === 0)
        .onChange((value: string): void => { this.agentLinkDraft = value; this.issue = ''; })
      if (!this.externalAgentReady || this.agentLinkDraft.trim().length > 0) {
        this.action({ label: this.t('agent_pair_link_action'), run: () => this.submitAgentLink(this.agentLinkDraft),
          enabled: this.busy.length === 0 && this.agentLinkDraft.trim().length > 0, wide: true })
      }
    } else if (this.agentView.phase === 'failed' || this.agentView.phase === 'saveFailed') {
      this.heading({ title: this.t('agent_pair_failed'), detail: this.agentError() })
      this.action({ label: this.t('action_retry'), run: () => {
        if (this.agentView.phase === 'saveFailed') this.enrollment.retrySave();
        else this.enrollment.reset();
      }, wide: true })
    } else if (this.agentView.phase === 'paired') {
      this.heading({ title: this.t('agent_pair_done', this.agentView.name), detail: this.t('agent_pair_saved') })
      this.action({ label: this.t('agent_pair_finish'), run: () => this.showAgentConnections(), primary: true, wide: true })
    } else {
      this.heading({ title: this.t('agent_pair_title'), detail: this.agentView.name })
      if (this.agentView.phase === 'compare' || this.agentView.phase === 'confirming') {
        Text(this.t('agent_pair_compare', this.agentView.name)).width('100%').fontSize(16).textAlign(TextAlign.Center)
          .fontColor($r('app.color.textSecondary'))
        Text(this.agentView.emoji.join('  ')).width('100%').fontSize(40).textAlign(TextAlign.Center)
      }
      if (this.agentView.phase === 'compare') {
        this.action({ label: this.t('agent_pair_match'), run: () => { this.enrollment.confirm(); }, wide: true })
        this.action({ label: this.t('agent_pair_no_match'), run: () => this.enrollment.reject(), wide: true })
      } else {
        Column({ space: 8 }) {
          LoadingProgress().width(24).height(24).color($r('app.color.brand'))
          Text(this.t(this.agentView.phase === 'confirming' ? 'agent_pair_confirming' :
            this.agentView.phase === 'saving' ? 'agent_pair_saving' : 'agent_pair_connecting', this.agentView.name))
            .fontSize(14).textAlign(TextAlign.Center).fontColor($r('app.color.textSecondary'))
        }.width('100%')
      }
    }
  }

  @Builder
  private groupingPicker() {
    Select([{ value: this.t('grouping_flat') }, { value: this.t('grouping_project') }])
      .selected(this.grouping === 'project' ? 1 : 0).value(this.t(this.grouping === 'project' ? 'grouping_project' : 'grouping_flat'))
      .accessibilityDescription(this.t('grouping_title')).enabled(this.busy.length === 0)
      .onSelect((index: number): void => { this.changeGrouping(index); })
  }

  @Builder
  private appearancePage() {
    this.heading({ title: this.t('appearance_title'), detail: '' })
    this.feedback()
    Column({ space: 14 }) {
      Row({ space: 8 }) {
        Text(this.t('appearance_theme')).fontSize(16).fontColor($r('app.color.textPrimary')).layoutWeight(1)
        Select([{ value: this.t('theme_system') }, { value: this.t('theme_light') }, { value: this.t('theme_dark') }])
          .selected(ThemeChoices.indexOf(this.theme))
          .value(this.t(this.theme === 'dark' ? 'theme_dark' : this.theme === 'light' ? 'theme_light' : 'theme_system'))
          .accessibilityDescription(this.t('appearance_theme')).enabled(this.busy.length === 0)
          .onSelect((index: number): void => { this.changeTheme(index); })
      }.width('100%')
      Divider().color($r('app.color.line'))
      this.languagePicker()
      Divider().color($r('app.color.line'))
      Row({ space: 8 }) {
        Text(this.t('grouping_title')).fontSize(16).fontColor($r('app.color.textPrimary')).layoutWeight(1)
        this.groupingPicker()
      }.width('100%')
    }.width('100%').padding(14).borderRadius(16).backgroundColor($r('app.color.card'))
  }

  @Builder
  private newSessionPage() {
    this.heading({ title: this.t('new_session_title'), detail: this.t('new_session_detail') })
    this.feedback()
    if (this.announcedSession.length > 0 || this.uncertainSpawn) {
      this.action({ label: this.t('action_refresh'), run: () => { this.refresh(false); }, enabled: !this.refreshing })
    } else if (this.spawnApproval.length > 0) {
      Text(this.t('new_session_directory_confirm', this.spawnPath)).width('100%')
        .fontSize(16).fontColor($r('app.color.textPrimary'))
      this.action({ label: this.t('new_session_create_directory'), primary: true, wide: true,
        run: () => { this.startSession(this.spawnApproval); } })
      this.action({ label: this.t('action_cancel'), wide: true, run: () => {
        appServices.cancelCliDirectoryCreation(this.spawnApproval);
        this.spawnApproval = '';
      } })
    } else if (this.machineChoices().length === 0) {
      Text(this.t(this.model?.machinesReady ? 'new_machine_empty' : 'new_machine_loading'))
        .fontSize(15).fontColor($r('app.color.textSecondary'))
      this.action({ label: this.t('action_refresh'), run: () => this.openNewSession() })
    } else {
      Text(this.t('new_machine_label')).fontSize(14).fontColor($r('app.color.textSecondary'))
      Column({ space: 6 }) {
        ForEach(this.machineChoices(), (machine: CliMachine) => {
          this.action({ label: machine.online ? machine.name : machine.name + ' · ' + this.t('session_inactive'),
            enabled: this.busy.length === 0, wide: true, primary: machine.id === this.spawnMachine,
            run: () => this.selectMachine(machine) })
        }, (machine: CliMachine): string => machine.id + ':' + textRevision(JSON.stringify(machine)))
      }.width('100%')
      if (this.selectedMachine() !== undefined) {
        if (!this.selectedMachine()?.canSpawn) {
          Text(this.t('new_machine_unavailable')).fontSize(15).fontColor($r('app.color.textSecondary'))
        }
        Text(this.t('new_harness_label')).fontSize(14).fontColor($r('app.color.textSecondary'))
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
          ForEach(this.selectedMachine()?.harnesses ?? [], (value: CliHarness) => {
            this.action({ label: this.harnessLabel(value),
              enabled: this.busy.length === 0 && this.selectedMachine()?.canSpawn === true,
              primary: value === this.spawnHarness, run: () => { this.spawnHarness = value; } })
          }, (value: CliHarness): string => value)
        }.width('100%')
        Text(this.t('new_project_path')).fontSize(14).fontColor($r('app.color.textSecondary'))
        TextInput({ text: this.spawnPath, placeholder: this.selectedMachine()?.homeDir ?? '' })
          .enabled(this.busy.length === 0).maxLength(32767).width('100%')
          .fontColor($r('app.color.textPrimary')).backgroundColor($r('app.color.inputBackground'))
          .onChange((value: string): void => { this.spawnPath = value; this.issue = ''; })
        this.action({ label: this.busy === 'spawn' ? this.t('new_session_starting') : this.t('new_session_title'),
          enabled: this.canSpawn(), primary: true, wide: true, run: () => { this.startSession(); } })
      }
    }
  }

  @Builder
  private pairingPage() {
    this.heading({ title: this.t('pair_open_computer'), detail: this.t('pair_open_computer_detail') })
    this.feedback()
    if (this.externalLinkWaiting || this.systemPairLink !== null) {
      Text(this.t(this.signedIn() ? 'system_link_review' : 'system_link_sign_in'))
        .fontSize(15).fontColor($r('app.color.textSecondary'))
      Text(this.t('server_label', this.server())).fontSize(14).fontColor($r('app.color.textSecondary'))
    }
    if (this.signedIn()) {
      this.action({ label: this.t('scan_qr_action'), run: () => { this.scanPairCode(); },
        enabled: this.busy.length === 0, primary: true, wide: true })
      Text(this.t(this.scannedLink ? 'scan_review_code' : 'pair_enter_link'))
        .fontSize(15).fontColor($r('app.color.textSecondary'))
      TextInput({ text: this.terminalDraft, placeholder: 'happy://…' })
        .type(InputType.URL).maxLength(2048).width('100%')
        .fontColor($r('app.color.textPrimary')).placeholderColor($r('app.color.textSecondary'))
        .backgroundColor($r('app.color.inputBackground')).enabled(this.busy.length === 0)
        .onChange((value: string): void => {
          if (this.systemPairLink !== null && value !== this.systemPairLink.uri) this.systemPairLink = null;
          this.terminalDraft = value;
          this.issue = '';
        })
      this.action({ label: this.busy === 'pair' ? this.t('terminal_pair_pending') :
        this.t(deepLinkTarget(this.terminalDraft) === 'account' ? 'account_link_approve_action' : 'action_approve_terminal'),
        run: () => { this.submitPairCode(); },
        enabled: this.busy.length === 0 && this.terminalDraft.trim().length > 0, wide: true })
    } else {
      Text(this.t('pair_account_detail')).fontSize(15).fontColor($r('app.color.textSecondary'))
      if (!this.model?.status.saved) {
        this.action({ label: this.busy === 'create' ? this.t('account_create_pending') : this.t('action_create_account'),
          enabled: this.busy.length === 0, run: () => { this.createAccount(); }, primary: true, wide: true })
      }
      this.action({ label: this.t('welcome_restore'), run: () => this.openRestore(Page.Pair),
        enabled: this.busy.length === 0, wide: true })
      Text(this.t('server_label', this.server())).fontSize(14).fontColor($r('app.color.textSecondary'))
      this.action({ label: this.t('action_configure_server'), run: () => this.editServer(Page.Pair), enabled: this.busy.length === 0 })
    }
  }

  @Builder
  private accountLinkPage() {
    this.heading({ title: this.t('account_link_restore'), detail: this.t('account_link_restore_detail') })
    this.feedback()
    if (this.accountLinkLoading) {
      LoadingProgress().width(28).height(28).color($r('app.color.brand'))
    } else if (this.accountLinkCode.length > 0) {
      Column({ space: 14 }) {
        Column() {
          QRCode(this.accountLinkCode).width(192).height(192).color('#000000').backgroundColor('#FFFFFF')
            .accessibilityText(this.t('account_link_qr_label'))
        }.padding(16).backgroundColor('#FFFFFF').borderRadius(8)
        Text(this.t('account_link_waiting')).fontSize(15).fontColor($r('app.color.textSecondary'))
        Text(this.accountLinkCode).fontFamily('monospace').fontSize(13).fontColor($r('app.color.textPrimary'))
          .copyOption(CopyOptions.LocalDevice).width('100%').privacySensitive(true)
      }.width('100%').padding(18).backgroundColor($r('app.color.card')).borderRadius(16)
    } else {
      this.action({ label: this.t('action_retry'), run: () => { this.beginAccountLink(); }, primary: true })
    }
    Text(this.t('server_label', this.server())).fontSize(14).fontColor($r('app.color.textSecondary'))
  }

  @Builder
  private backupPage() {
    this.heading({ title: this.t('backup_title'), detail: this.t('backup_detail') })
    Text(this.backup).width('100%').fontFamily('monospace').fontSize(20).fontWeight(FontWeight.Medium)
      .privacySensitive(true)
      .fontColor($r('app.color.textPrimary')).backgroundColor($r('app.color.card')).padding(16).borderRadius(12)
    this.action({ label: this.t('action_backup_done'), run: () => this.navigate(this.backupReturn), primary: true })
  }

  @Builder
  private sessionRow(row: UiSessionRow, name: string, worktree: boolean) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Text(worktree ? '⑂' : Array.from(name)[0]?.toUpperCase() ?? '·')
          .width(40).height(40).borderRadius(20).textAlign(TextAlign.Center)
          .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.textPrimary'))
          .backgroundColor($r('app.color.chipBackground')).accessibilityLevel('no')
        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text(name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.textPrimary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            if (row.time.length > 0) {
              Text(row.time).fontSize(12).fontColor($r('app.color.textSecondary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '40%' })
            }
          }.width('100%')
          if (row.preview.length > 0) {
            Text(row.preview).fontSize(14).fontColor($r('app.color.textSecondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Row({ space: 6 }) {
            if (row.active) {
              Circle({ width: 7, height: 7 }).fill($r('app.color.statusOnline'))
            }
            Text(this.t(row.archived ? 'archive_status' : row.thinking ? 'session_working' :
              row.active ? 'session_active' : 'session_inactive'))
              .fontSize(12).fontColor($r('app.color.textSecondary'))
            if (row.host.length > 0) {
              Text('· ' + row.host).fontSize(12).fontColor($r('app.color.textSecondary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }
          }.width('100%')
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%')
    }.backgroundColor($r('app.color.card')).width('100%').borderRadius(16).padding(12)
    .onClick((): void => { this.openChat(row); })
    .gesture(LongPressGesture({ repeat: false }).onAction((): void => { if (!row.archived) this.confirmArchive(row.id); }))
  }

  @Builder
  private projectRow(entry: ProjectListRow) {
    if (entry.kind === 'machine') {
      Text(entry.title).width('100%').padding({ left: 4, top: 10, bottom: 3 })
        .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.textSecondary'))
    } else if (entry.kind === 'toggle') {
      this.action({ label: entry.expanded ? this.t('project_show_fewer') :
        this.t('project_show_all', String(entry.worktreeCount ?? 0)), wide: true,
        run: () => this.toggleWorktrees(entry.projectId ?? '') })
    } else if (entry.session !== undefined) {
      this.sessionRow(entry.session, entry.title, entry.kind === 'worktree')
    }
  }

  @Builder
  private sessionContent(rows: UiSessionRow[], archived: UiSessionRow[]) {
    if (rows.length > 0 || archived.length > 0) {
      List({ space: 8 }) {
        if (this.grouping === 'project') {
          ForEach(this.groupedSessions(rows), (entry: ProjectListRow) => {
            ListItem() { this.projectRow(entry) }
          }, (entry: ProjectListRow): string => entry.key)
        } else {
          ForEach(rows, (row: UiSessionRow) => {
            ListItem() { this.sessionRow(row, row.name, false) }
          }, (row: UiSessionRow): string => row.key)
        }
        if (archived.length > 0 && this.sessionSearch.trim().length === 0) {
          ListItem() {
            this.action({ label: this.t(this.archiveVisible ? 'archive_hide' : 'archive_show', String(archived.length)),
              run: () => { this.toggleArchive(); }, enabled: this.busy.length === 0, wide: true })
          }
        }
        if (archived.length > 0 && (this.archiveVisible || this.sessionSearch.trim().length > 0)) {
          ForEach(archiveListRows(archived, this.formatDay), (entry: ArchiveRow) => {
            ListItem() {
              Column({ space: 4 }) {
                if (entry.day.length > 0) {
                  Text(entry.day).fontSize(13).fontColor($r('app.color.textSecondary'))
                    .padding({ left: 4, top: 8 }).width('100%')
                }
                this.sessionRow(entry.session, entry.session.name, false)
              }.width('100%')
            }
          }, (entry: ArchiveRow): string => entry.key)
        }
      }.width('100%').layoutWeight(1)
    } else {
      Scroll() {
        Column({ space: 12 }) {
          if (this.model?.loading) {
            LoadingProgress().width(28).height(28).color($r('app.color.brand'))
            Text(this.t('sessions_loading')).fontSize(15).fontColor($r('app.color.textSecondary'))
          } else if (this.sessionSearch.trim().length > 0) {
            Text(this.t('session_search_empty')).fontSize(18).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.textPrimary'))
            this.action({ label: this.t('session_search_clear'), run: () => { this.sessionSearch = ''; } })
          } else if (this.onlyActive) {
            Text(this.t('sessions_empty_active')).fontSize(18).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.textPrimary'))
            this.action({ label: this.t('filter_all'), run: () => { this.onlyActive = false; } })
          } else {
            Text(this.t(!this.connected() ? 'home_no_sessions_title' :
              this.machineChoices().length > 0 ? 'home_no_sessions_title' : 'home_connect_title'))
              .fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.textPrimary')).textAlign(TextAlign.Center)
            Text(this.t(!this.connected() ? 'home_offline_detail' :
              this.machineChoices().length > 0 ? 'home_no_sessions_detail' : 'home_connect_detail'))
              .fontSize(15).fontColor($r('app.color.textSecondary')).textAlign(TextAlign.Center)
            if (this.connected() && this.machineChoices().length === 0) {
              this.action({ label: this.t('action_pair_terminal'), run: () => this.openPair(Page.Home), primary: true })
            }
          }
        }.width('100%').constraintSize({ maxWidth: 420, minHeight: '100%' }).justifyContent(FlexAlign.Center)
        .padding(16)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }
  }

  @Builder
  private sessionsPage() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text('Happy CLI').fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.textPrimary'))
          Row({ space: 6 }) {
            if (this.connected()) {
              Circle({ width: 7, height: 7 }).fill($r('app.color.statusOnline'))
            }
            Text(this.statusText()).fontSize(12).fontColor($r('app.color.textSecondary'))
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        this.action({ label: this.t('settings_title'), run: () => this.navigate(Page.Settings),
          enabled: this.busy.length === 0 })
      }.width('100%')
      this.feedback()
      Row({ space: 8 }) {
        Text(this.t('sessions_title')).fontSize(17).fontWeight(FontWeight.Medium).layoutWeight(1)
          .fontColor($r('app.color.textPrimary'))
        this.action({ label: this.t('session_search'), run: () => {
          this.searchVisible = !this.searchVisible;
          if (!this.searchVisible) this.sessionSearch = '';
        } })
        this.action({ label: this.refreshing ? this.t('refresh_pending') : this.t('action_refresh'), run: () => { this.refresh(); },
          enabled: !this.refreshing && this.busy.length === 0 })
      }.width('100%')
      if (this.searchVisible) {
        TextInput({ text: this.sessionSearch, placeholder: this.t('session_search_placeholder') }).width('100%')
          .fontColor($r('app.color.textPrimary')).placeholderColor($r('app.color.textSecondary'))
          .backgroundColor($r('app.color.inputBackground')).maxLength(200)
          .onChange((text: string): void => { this.sessionSearch = text; })
      }
      Row({ space: 8 }) {
        this.groupingPicker()
        Select([{ value: this.t('filter_all') }, { value: this.t('session_active') }])
          .selected(this.onlyActive ? 1 : 0).value(this.t(this.onlyActive ? 'session_active' : 'filter_all'))
          .accessibilityDescription(this.t('session_filter_title'))
          .onSelect((index: number): void => { this.onlyActive = index === 1; })
      }.width('100%')
      this.sessionContent(this.visibleSessions().filter((row: UiSessionRow): boolean => !row.archived),
        this.visibleSessions().filter((row: UiSessionRow): boolean => row.archived))
      if (this.machineChoices().length > 0) {
        Row() {
          this.action({ label: this.t('new_session_title'), run: () => this.openNewSession(), primary: true })
        }.width('100%').justifyContent(FlexAlign.End)
      }
    }.width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private richText(lines: UiMarkdownLine[]) {
    Column({ space: 4 }) {
      ForEach(lines, (line: UiMarkdownLine) => {
        Text() {
          ForEach(line.runs, (run: UiMarkdownRun) => {
            Span(run.text)
              .fontFamily(run.kind === 'code' ? 'monospace' : 'sans-serif')
              .fontWeight(run.kind === 'bold' || line.kind === 'heading' ? FontWeight.Bold : FontWeight.Normal)
              .decoration({ type: run.kind === 'link' ? TextDecorationType.Underline : TextDecorationType.None })
              .onClick((): void => { if (run.link.length > 0) this.openLink(run.link); })
          })
        }.width('100%').fontSize(line.kind === 'heading' ? 17 : 15).fontColor($r('app.color.textPrimary'))
        .padding(line.kind === 'code' ? 8 : 0)
        .backgroundColor(line.kind === 'code' ? $r('app.color.inputBackground') : Color.Transparent)
        .borderRadius(6)
      })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private chatRow(row: UiChatItem) {
    if (row.kind === 'notice') {
      Row() {
        Text(row.text).fontSize(13).fontColor($r('app.color.textSecondary')).textAlign(TextAlign.Center)
          .constraintSize({ maxWidth: '90%' })
      }.width('100%').justifyContent(FlexAlign.Center).padding({ top: 4, bottom: 4 })
    } else {
      this.messageBubble(row)
    }
  }

  @Builder
  private messageBubble(row: UiChatItem) {
    Row() {
      Column({ space: 6 }) {
        if (row.kind === 'thinking') {
          this.action({ label: this.expanded.includes(row.id) ? this.t('action_hide_thinking') : this.t('action_show_thinking'),
            run: () => this.toggle(row.id) })
        }
        if (row.title.length > 0) {
          Text(row.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.textPrimary'))
        }
        if (row.kind !== 'thinking' || this.expanded.includes(row.id)) {
          if (row.lines.length > 0) {
            this.richText(row.lines)
          } else if (row.text.length > 0) {
            Text(row.text).fontSize(15).fontColor($r('app.color.textPrimary'))
          }
        }
        if (row.picture && row.seq > 0) {
          this.action({ label: this.t('attachment_open'), enabled: this.busy.length === 0,
            run: () => this.openAttachment(row) })
        }
        if (row.status.length > 0) {
          Text(row.kind === 'outbox' ? outboxLabel(row.status, this.localText) : row.status)
            .fontSize(12).fontColor(row.status === 'failed' ? $r('app.color.danger') : $r('app.color.textSecondary'))
        }
        if (row.kind === 'outbox' && (row.status === 'failed' || row.status === 'queued')) {
          Row({ space: 8 }) {
            if (row.status === 'failed') {
              this.action({ label: this.t('action_retry'), run: () => { this.changeOutbox(row.localId, false); },
                enabled: this.busy.length === 0 })
            }
            this.action({ label: this.t('action_discard'), enabled: this.busy.length === 0, run: () => {
              AlertDialog.show({
                title: this.t('discard_confirm_title'),
                message: this.t('discard_confirm_detail'),
                primaryButton: { value: this.t('action_cancel'), action: (): void => {} },
                secondaryButton: { value: this.t('action_discard'), action: (): void => { this.changeOutbox(row.localId, true); } }
              });
            } })
          }
        }
      }.width(row.sender === 'user' ? '86%' : '100%').alignItems(HorizontalAlign.Start)
      .backgroundColor(row.sender === 'user' ? $r('app.color.chipBackground') :
        row.kind === 'text' ? Color.Transparent : $r('app.color.card'))
      .padding(12).borderRadius(16)
    }.width('100%').justifyContent(row.sender === 'user' ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  private approval(request: PendingApproval) {
    Column({ space: 8 }) {
      Text(this.t('permission_label', request.tool || this.t('tool_generic'))).fontSize(15).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.warningText'))
      Text(this.expanded.includes('permission:' + request.id) ? request.args : oneLine(request.args, 140))
        .fontSize(13).fontColor($r('app.color.warningText')).width('100%')
      if (request.args.length > 140) {
        this.action({ label: this.expanded.includes('permission:' + request.id) ? this.t('action_hide_arguments') : this.t('action_show_arguments'),
          run: () => this.toggle('permission:' + request.id) })
      }
      if (this.acknowledged.includes(request.id) || this.approving === request.id) {
        Text(this.approving === request.id ? this.t('permission_waiting') : this.t('permission_submitted'))
          .fontSize(13).fontColor($r('app.color.warningText'))
      } else if (!this.connected()) {
        Text(this.t('permission_offline')).fontSize(13).fontColor($r('app.color.warningText'))
      } else {
        Flex({ wrap: FlexWrap.Wrap }) {
          this.action({ label: this.t('action_allow'), run: () => { this.answer(request, 'approved'); },
            enabled: this.approving.length === 0, primary: true })
          this.action({ label: this.t('action_allow_session'), run: () => { this.answer(request, 'approved_for_session'); },
            enabled: this.approving.length === 0 })
          this.action({ label: this.t('action_deny'), run: () => { this.answer(request, 'denied'); }, enabled: this.approving.length === 0 })
          this.action({ label: this.t('action_abort'), run: () => { this.answer(request, 'abort'); }, enabled: this.approving.length === 0 })
        }.width('100%')
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(12)
    .backgroundColor($r('app.color.warningSurface')).borderRadius(12)
  }

  @Builder
  private sessionInfoField(label: string, value: string) {
    if (value.length > 0) {
      Column({ space: 4 }) {
        Text(label).fontSize(13).fontColor($r('app.color.textSecondary'))
        Text(value).fontSize(16).fontColor($r('app.color.textPrimary')).copyOption(CopyOptions.LocalDevice)
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private sessionInfoPage() {
    this.heading({ title: this.t('session_info'), detail: this.chatTitle })
    this.feedback()
    Column({ space: 14 }) {
      this.sessionInfoField(this.t('session_info_computer'), this.currentSession()?.host ?? '')
      this.sessionInfoField(this.t('new_project_path'), this.currentSession()?.path ?? '')
      this.sessionInfoField(this.t('new_harness_label'), this.currentSession()?.harness ?? '')
      this.sessionInfoField(this.t('session_info_id'), this.chatId)
    }.width('100%').padding(14).borderRadius(16).backgroundColor($r('app.color.card'))
    if ((this.currentSession()?.path ?? '').length > 0) {
      Row({ space: 8 }) {
        this.action({ label: this.t('workspace_files'), run: () => this.openWorkspace('files', Page.SessionInfo) })
        this.action({ label: this.t('workspace_changes'), run: () => this.openWorkspace('changes', Page.SessionInfo) })
      }.width('100%')
    }
    if (this.canBranchCurrent()) {
      Text(this.t('session_fork_subtitle')).fontSize(13).fontColor($r('app.color.textSecondary')).width('100%')
      this.action({ label: this.t(this.busy === 'branch' ? 'session_fork_pending' : 'session_fork_action'),
        run: () => { this.forkCurrent(); }, enabled: this.connected() && this.busy.length === 0, wide: true })
      Text(this.t('session_duplicate_subtitle')).fontSize(13).fontColor($r('app.color.textSecondary')).width('100%')
      this.action({ label: this.t('session_duplicate_action'),
        run: () => { this.openDuplicate(); }, enabled: this.connected() && this.busy.length === 0, wide: true })
    }
    if ((this.currentSession()?.parentSessionId ?? '').length > 0) {
      Text(this.t('session_forked_from_detail')).fontSize(13).fontColor($r('app.color.textSecondary')).width('100%')
      this.action({ label: this.t('session_forked_from'),
        run: () => { this.openParentSession(); }, enabled: this.busy.length === 0, wide: true })
    }
    if (this.currentSession()?.archived) {
      this.archivedSessionHint()
    } else if (this.currentSession()?.canArchive || this.currentSession()?.lifecyclePending === 'archiving') {
      this.action({ label: this.t(this.busy === 'lifecycle' ? 'archive_pending' : 'archive_action'),
        run: () => this.confirmArchive(this.chatId), enabled: this.connected() && this.busy.length === 0, wide: true })
    }
  }

  @Builder
  private duplicatePage() {
    this.heading({ title: this.t('session_duplicate_title'), detail: this.t('session_duplicate_detail') })
    this.feedback()
    if (this.rewindLoading) {
      LoadingProgress().width(28).height(28).color($r('app.color.brand'))
    } else if (this.rewindPoints.length === 0 && this.shownIssue().length === 0) {
      Text(this.t('session_duplicate_empty')).fontSize(15).fontColor($r('app.color.textSecondary'))
    } else if (this.rewindPoints.length > 0) {
      Column({ space: 8 }) {
        ForEach(this.rewindChoices(), (point: RelayRewindPoint) => {
          this.action({ label: point.text.length > 0 ? point.text : this.t('session_untitled'),
            run: () => { this.rewindSelected = point.id; }, wide: true,
            primary: this.rewindSelected === point.id })
        }, (point: RelayRewindPoint): string => point.id)
      }.width('100%')
      this.action({ label: this.t(this.busy === 'branch' ? 'session_duplicate_pending' : 'session_duplicate_confirm'),
        run: () => { this.duplicateCurrent(); },
        enabled: this.rewindSelected.length > 0 && this.busy.length === 0 && this.connected(), primary: true, wide: true })
    }
  }

  @Builder
  private workspacePage() {
    Column({ space: 10 }) {
      this.heading({ title: this.t(this.workspaceMode === 'files' ? 'workspace_files' : this.workspaceMode === 'changes' ?
        'workspace_changes' : this.workspaceMode === 'diff' ? 'workspace_diff' :
          this.workspaceMode === 'change' ? 'workspace_file_diff' : 'workspace_file'),
        detail: this.workspacePath === '.' ? (this.workspaceBranch || this.currentSession()?.path || '') : this.workspacePath })
      this.feedback()
      if (this.workspaceLoading) {
        LoadingProgress().width(28).height(28).color($r('app.color.brand'))
      } else if (this.issue.length > 0) {
        this.action({ label: this.t('action_retry'),
          run: () => { this.loadWorkspace(this.workspaceMode, this.workspacePath, this.changedFile); } })
      } else if (this.workspaceMode === 'files') {
        if (this.workspaceEntries.length === 0) {
          Text(this.t('workspace_empty')).fontSize(15).fontColor($r('app.color.textSecondary'))
        }
        List({ space: 4 }) {
          ForEach(this.workspaceEntries, (entry: RelayFileEntry) => {
            ListItem() {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 10 }) {
                  Text(this.t(entry.kind === 'directory' ? 'workspace_folder' : entry.kind === 'file' ?
                    'workspace_file' : 'workspace_other')).fontSize(12).fontColor($r('app.color.textSecondary'))
                  Text(entry.name).fontSize(16).fontColor($r('app.color.textPrimary')).layoutWeight(1)
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.width('100%')
              }.width('100%').padding(10).borderRadius(10).backgroundColor($r('app.color.card'))
              .enabled(entry.kind === 'file' || entry.kind === 'directory')
              .onClick((): void => {
                if (entry.kind === 'other') return;
                const path: string = this.workspacePath === '.' ? entry.name : this.workspacePath + '/' + entry.name;
                this.loadWorkspace(entry.kind === 'file' ? 'file' : 'files', path);
              })
            }
          }, (entry: RelayFileEntry): string => entry.name + ':' + entry.kind)
        }.width('100%').layoutWeight(1)
      } else if (this.workspaceMode === 'changes') {
        if (this.workspaceChanges.length === 0) {
          Text(this.t('workspace_changes_empty')).fontSize(15).fontColor($r('app.color.textSecondary'))
        } else {
          this.action({ label: this.t('workspace_diff'), run: () => { this.loadWorkspace('diff', '.'); } })
        }
        List({ space: 4 }) {
          ForEach(this.workspaceChanges, (entry: RelayChange) => {
            ListItem() {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 10 }) {
                  Text(entry.status).fontFamily('monospace').fontSize(13).fontColor($r('app.color.textSecondary'))
                  Text(entry.previous.length > 0 ? entry.previous + ' → ' + entry.path : entry.path)
                    .fontSize(15).fontColor($r('app.color.textPrimary')).layoutWeight(1)
                }.width('100%')
              }.width('100%').padding(10).borderRadius(10).backgroundColor($r('app.color.card'))
              .onClick((): void => { this.loadWorkspace('change', entry.path, entry); })
            }
          }, (entry: RelayChange): string => JSON.stringify([entry.status, entry.path, entry.previous]))
        }.width('100%').layoutWeight(1)
      } else if (this.fileView?.kind === 'image') {
        Image(this.fileView?.value ?? '').width('100%').layoutWeight(1).objectFit(ImageFit.Contain)
      } else if (this.fileView?.kind === 'binary') {
        Text(this.t('workspace_binary')).fontSize(15).fontColor($r('app.color.textSecondary'))
      } else if (this.workspaceMode === 'diff' || this.workspaceMode === 'change') {
        if (this.patchRows.length === 0) {
          Text(this.t('workspace_preview_empty')).fontSize(15).fontColor($r('app.color.textSecondary'))
        }
        List() {
          ForEach(this.patchRows, (row: RelayDiffRow) => {
            ListItem() {
              Text(row.text || ' ').width('100%').padding({ left: 10, right: 10, top: 2, bottom: 2 })
                .fontFamily('monospace').fontSize(13)
                .fontColor(row.kind === 'add' ? $r('app.color.statusOnline') : row.kind === 'remove' ?
                  $r('app.color.warningText') : $r('app.color.textPrimary'))
                .backgroundColor(row.kind === 'remove' ? $r('app.color.warningSurface') :
                  row.kind === 'header' ? $r('app.color.chipBackground') : $r('app.color.card'))
                .copyOption(CopyOptions.LocalDevice)
            }
          }, (row: RelayDiffRow): string => row.index.toString())
        }.width('100%').layoutWeight(1).backgroundColor($r('app.color.card')).borderRadius(12)
        if ((this.fileView?.value.length ?? 0) > 100000) {
          Text(this.t('workspace_preview_truncated')).fontSize(13).fontColor($r('app.color.textSecondary'))
        }
      } else {
        Scroll() {
          Column({ space: 10 }) {
            Text(this.fileView?.value.slice(0, 100000) || this.t('workspace_preview_empty'))
              .width('100%').fontFamily('monospace').fontSize(13).fontColor($r('app.color.textPrimary'))
              .copyOption(CopyOptions.LocalDevice)
            if ((this.fileView?.value.length ?? 0) > 100000) {
              Text(this.t('workspace_preview_truncated')).fontSize(13).fontColor($r('app.color.textSecondary'))
            }
          }.width('100%').padding(12)
        }.width('100%').layoutWeight(1).backgroundColor($r('app.color.card')).borderRadius(12)
      }
    }.width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private attachmentPage() {
    Column({ space: 14 }) {
      this.heading({ title: this.previewTitle, detail: '' })
      this.feedback()
      if (this.previewLoading) {
        LoadingProgress().width(28).height(28).color($r('app.color.brand'))
      } else if (this.previewImage !== null) {
        Image(this.previewImage).width('100%').layoutWeight(1).objectFit(ImageFit.Contain)
          .accessibilityText(this.previewTitle)
      } else if (this.issue.length > 0) {
        this.action({ label: this.t('action_retry'), run: () => { this.loadAttachmentPreview(); } })
      }
    }.width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private archivedSessionHint() {
    Column({ space: 6 }) {
      Text(this.t('archive_chat_hint')).fontSize(13).fontColor($r('app.color.textSecondary'))
      if (this.currentSession()?.canShowResume || this.currentSession()?.lifecyclePending === 'resuming') {
        this.action({ label: this.t(this.busy === 'lifecycle' ? 'resume_pending' : 'resume_action'), primary: true,
          run: () => { this.runLifecycle(this.chatId, true); },
          enabled: this.currentSession()?.canResume === true && this.busy.length === 0 })
        if (this.busy !== 'lifecycle' && (this.currentSession()?.resumeBlock ?? '').length > 0) {
          Text(this.t(this.currentSession()?.resumeBlock ?? 'resume_not_available'))
            .fontSize(13).fontColor($r('app.color.textSecondary'))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private checkoutTabStrip(tabs: UiSessionRow[]) {
    if (tabs.length > 1) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach(tabs, (tab: UiSessionRow) => {
            Button(tab.name).fontSize(13).fontColor($r('app.color.textPrimary')).constraintSize({ maxWidth: 180 })
              .backgroundColor(tab.id === this.chatId ? $r('app.color.chipBackground') : Color.Transparent)
              .accessibilitySelected(tab.id === this.chatId).enabled(this.busy.length === 0 && this.approving.length === 0)
              .onClick((): void => { this.openChat(tab); })
          }, (tab: UiSessionRow): string => tab.id + ':' + textRevision(tab.name))
        }.padding({ left: 2, right: 2 })
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      .accessibilityDescription(this.t('checkout_chats'))
    }
  }

  @Builder
  private chatPage() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        this.action({ label: this.t('action_back'), run: () => { this.goBack(); }, enabled: this.canGoBack() })
        Button({ type: ButtonType.Normal }) {
          Column({ space: 4 }) {
            Text(this.chatTitle).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.textPrimary'))
            Text(this.model?.typing ? this.t('status_working', this.statusText()) : this.statusText()).fontSize(13)
              .fontColor($r('app.color.textSecondary'))
          }.alignItems(HorizontalAlign.Start).width('100%')
        }.backgroundColor(Color.Transparent).layoutWeight(1).enabled(this.busy.length === 0)
        .accessibilityDescription(this.t('session_info')).onClick((): void => this.navigate(Page.SessionInfo))
        this.action({ label: this.approving === 'abort' ? this.t('abort_pending') : this.t('action_abort_turn'), run: () => this.confirmAbort(),
          enabled: this.connected() && this.approving.length === 0 })
      }.width('100%').constraintSize({ minHeight: 52 })
      this.checkoutTabStrip(this.chatTabs())
      Divider().color($r('app.color.line'))
      this.feedback()
      // Keep the first list slot stable as earlier messages are prepended.
      List({ scroller: this.chatScroller, space: 8 }) {
        ListItem() {
          if (this.model?.conversation.hasMoreOlder) {
            this.action({ label: this.busy === 'history' ? this.t('history_pending') : this.t('action_load_older'), run: () => { this.loadOlder(); },
              enabled: this.busy.length === 0 && !this.model?.conversation.loading })
          }
        }
        if (this.rows.length === 0) {
          ListItem() {
            Text(this.model?.conversation.loading ? this.t('chat_loading') : this.t('chat_empty'))
              .fontSize(14).fontColor($r('app.color.textSecondary')).padding(12)
          }
        }
        ForEach(this.rows, (row: UiChatItem) => {
          ListItem() { this.chatRow(row) }
        }, (row: UiChatItem): string => row.key)
        ForEach(this.model?.pending ?? [], (request: PendingApproval) => {
          ListItem() { this.approval(request) }
        }, (request: PendingApproval): string => request.id + ':' + textRevision(request.args + request.tool))
        ForEach(this.model?.questions ?? [], (form: RelayQuestionForm) => {
          ListItem() {
            RelayQuestionCard({
              form,
              canInteract: this.connected() && this.approving.length === 0,
              sending: this.approving === form.id,
              submitted: this.acknowledged.includes(form.id),
              title: this.t('question_title'), singleHint: this.t('question_select_one'),
              multipleHint: this.t('question_select_multiple'), submitLabel: this.t('question_submit'),
              submittedLabel: this.t('question_submitted'),
              onSubmit: (answers: RelayQuestionAnswer[]): void => { this.submitQuestion(form, answers); }
            })
          }
        }, (form: RelayQuestionForm): string => 'form:' + form.id + ':' + textRevision(JSON.stringify(form)))
      }.width('100%').layoutWeight(1).maintainVisibleContentPosition(true)
      .onScrollFrameBegin((offset: number, state: ScrollState) => {
        if (state === ScrollState.Scroll) this.followsLatest = false;
        return { offsetRemain: offset };
      })
      .onReachEnd((): void => { this.followsLatest = true; })
      if (!this.followsLatest && (this.rows.length > 0 || this.pendingCount() > 0)) {
        this.action({ label: this.pendingCount() > 0 ? this.t('action_show_pending') : this.t('action_back_to_latest'),
          run: () => { this.followsLatest = true; this.followEnd(); } })
      }
      if (!this.connected()) {
        Text(this.t('chat_offline')).fontSize(12).fontColor($r('app.color.textSecondary'))
      }
      if (this.currentSession()?.archived) {
        this.archivedSessionHint()
      }
      if (this.photoDrafts.length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.photoDrafts, (photo: RelayAttachmentDraft) => {
              this.action({ label: this.t('attachment_remove', oneLine(photo.name, 24)),
                enabled: this.busy.length === 0, run: () => this.removePhoto(photo.id) })
            }, (photo: RelayAttachmentDraft): string => photo.id)
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
      }
      Row({ space: 8 }) {
        if (this.currentSession()?.canAttach) {
          Button('+').width(44).height(44).fontSize(23).fontColor($r('app.color.textPrimary'))
            .backgroundColor($r('app.color.buttonSecondary')).accessibilityDescription(this.t('attachment_add'))
            .enabled(this.busy.length === 0 && this.photoDrafts.length < RelayAttachmentCountLimit)
            .onClick((): void => { this.pickPhotos(); })
        }
        TextArea({ text: this.chatDraft, placeholder: this.t('chat_placeholder') })
          .layoutWeight(1).height(60).maxLength(24000)
          .fontSize(15).fontColor($r('app.color.textPrimary')).placeholderColor($r('app.color.textSecondary'))
          .backgroundColor($r('app.color.inputBackground'))
          .onChange((text: string): void => { this.chatDraft = text; })
        this.action({ label: this.busy === 'send' ? this.t('send_pending') : this.t('action_send'), run: () => { this.send(); },
          enabled: this.signedIn() && this.busy.length === 0 &&
            (this.chatDraft.trim().length > 0 || this.photoDrafts.length > 0), primary: true })
      }.width('100%')
    }.width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.page === Page.Home && !this.signedIn()) {
        this.welcomePage()
      } else {
        Column({ space: 10 }) {
          if (this.page !== Page.Home && this.page !== Page.Chat) {
            Row() {
              this.action({ label: this.t('action_back'), run: () => { this.goBack(); }, enabled: this.canGoBack() })
            }.width('100%')
          }
          if (this.page === Page.Chat) {
            this.chatPage()
          } else if (this.page === Page.Workspace) {
            this.workspacePage()
          } else if (this.page === Page.Attachment) {
            this.attachmentPage()
          } else if (this.page === Page.AgentWorkspace) {
            this.agentWorkspacePage()
          } else if (this.page === Page.Home) {
            this.sessionsPage()
          } else {
            Scroll() {
              Column({ space: 14 }) {
                if (this.page === Page.Server) {
                  this.serverPage()
                } else if (this.page === Page.Settings) {
                  this.settingsPage()
                } else if (this.page === Page.Appearance) {
                  this.appearancePage()
                } else if (this.page === Page.SessionInfo) {
                  this.sessionInfoPage()
                } else if (this.page === Page.Duplicate) {
                  this.duplicatePage()
                } else if (this.page === Page.Pair) {
                  this.pairingPage()
                } else if (this.page === Page.Backup) {
                  this.backupPage()
                } else if (this.page === Page.NewSession) {
                  this.newSessionPage()
                } else if (this.page === Page.AccountLink) {
                  this.accountLinkPage()
                } else if (this.page === Page.AgentConnections) {
                  this.agentConnectionsPage()
                } else if (this.page === Page.AgentEnroll) {
                  this.agentEnrollPage()
                } else if (this.page === Page.ConnectServer) {
                  this.serverConnectPage()
                } else {
                  this.loginPage()
                }
              }.alignItems(HorizontalAlign.Start).width('100%').constraintSize({ maxWidth: 600 })
              .padding({ top: 10, bottom: 18 })
            }.width('100%').layoutWeight(1).align(Alignment.Top)
          }
        }.width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start)
        .padding({ left: 16, right: 16, top: 8, bottom: 12 })
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.surface'))
  }
}
