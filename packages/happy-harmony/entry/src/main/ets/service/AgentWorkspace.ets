import { AgentAccountStore, SavedAgent } from './AgentAccountStore';
import {
  AgentApi, AgentApiError, AgentCatalog, AgentConversation, AgentMessage, AgentMessagesPage, AgentMode, AgentRun, AgentThread
} from './AgentApi';

export interface AgentWorkspaceView {
  name: string;
  threads: AgentThread[];
  thread: AgentThread | null;
  rows: AgentMessage[];
  draft: string;
  mode: AgentMode | null;
  loading: boolean;
  refreshing: boolean;
  hasOlder: boolean;
  loadingOlder: boolean;
  olderFailed: boolean;
  sending: boolean;
  uncertain: boolean;
  error: string;
}

interface AgentSend {
  id: string;
  text: string;
  mode: AgentMode;
  at: number;
}

export function emptyAgentWorkspace(): AgentWorkspaceView {
  return { name: '', threads: [], thread: null, rows: [], draft: '', mode: null, loading: false, refreshing: false,
    hasOlder: false, loadingOlder: false, olderFailed: false, sending: false, uncertain: false, error: '' };
}

/** One connection at a time; responses after an account or conversation switch cannot populate the new screen. */
export class AgentWorkspace {
  private readonly store: AgentAccountStore;
  private readonly makeApi: (account: SavedAgent) => AgentApi;
  private readonly makeId: () => string;
  private readonly publish: (view: AgentWorkspaceView) => void;
  private view: AgentWorkspaceView = emptyAgentWorkspace();
  private api: AgentApi | null = null;
  private catalog: AgentCatalog | null = null;
  private connectionId: string = '';
  private generation: number = 0;
  private draftByThread: Map<string, string> = new Map<string, string>();
  private waiting: Map<string, AgentSend> = new Map<string, AgentSend>();
  private accepted: Map<string, AgentMessage[]> = new Map<string, AgentMessage[]>();
  private runs: AgentRun[] = [];
  private pendingRows: AgentMessage[] = [];

  constructor(store: AgentAccountStore, makeApi: (account: SavedAgent) => AgentApi, makeId: () => string,
    publish: (view: AgentWorkspaceView) => void) {
    this.store = store;
    this.makeApi = makeApi;
    this.makeId = makeId;
    this.publish = publish;
  }

  async open(accountId: string, name: string): Promise<void> {
    this.close();
    const generation: number = this.generation;
    this.connectionId = accountId;
    this.view.name = name;
    this.view.loading = true;
    this.emit();
    try {
      const saved: SavedAgent | null = await this.store.load(accountId);
      if (generation !== this.generation) return;
      if (saved === null) throw new Error('agent_account_missing');
      this.api = this.makeApi(saved);
      const catalog: AgentCatalog = await this.api.loadCatalog();
      if (generation !== this.generation) return;
      this.applyCatalog(catalog);
    } catch (error) {
      if (generation === this.generation) this.fail(error as Error);
    } finally {
      if (generation === this.generation) { this.view.loading = false; this.emit(); }
    }
  }

  async openAuthorized(name: string, api: AgentApi): Promise<void> {
    this.close();
    const generation: number = this.generation;
    this.api = api;
    this.view.name = name;
    this.view.loading = true;
    this.emit();
    try {
      const catalog: AgentCatalog = await api.loadCatalog();
      if (generation === this.generation) this.applyCatalog(catalog);
    } catch (error) {
      if (generation === this.generation) this.fail(error as Error);
    } finally {
      if (generation === this.generation) { this.view.loading = false; this.emit(); }
    }
  }

  close(): void {
    this.generation++;
    this.connectionId = '';
    this.api = null;
    this.catalog = null;
    this.draftByThread.clear();
    this.waiting.clear();
    this.accepted.clear();
    this.clearHistory();
    this.view = emptyAgentWorkspace();
    this.emit();
  }

  async select(thread: AgentThread): Promise<void> {
    if (this.api === null || this.view.sending) return;
    this.generation++;
    this.view.thread = thread;
    this.clearHistory();
    this.view.draft = this.draftByThread.get(thread.id) ?? '';
    this.view.mode = null;
    this.view.uncertain = this.waiting.has(thread.id);
    this.view.refreshing = false;
    this.view.error = '';
    this.view.loading = true;
    this.emit();
    await this.readThread(true);
  }

  showList(): void {
    this.generation++;
    this.view.thread = null;
    this.clearHistory();
    this.view.draft = '';
    this.view.mode = null;
    this.view.uncertain = false;
    this.view.loading = false;
    this.view.refreshing = false;
    this.view.error = '';
    this.emit();
  }

  async refresh(quiet: boolean = false): Promise<void> {
    if (this.view.loading || this.view.refreshing || this.view.loadingOlder || this.view.sending) return;
    if (this.view.thread !== null) { await this.readThread(false, quiet); return; }
    const api: AgentApi | null = this.api;
    if (api === null) {
      if (!quiet && this.connectionId.length > 0) await this.open(this.connectionId, this.view.name);
      return;
    }
    const generation: number = this.generation;
    this.view.refreshing = true;
    this.emit();
    try {
      const catalog: AgentCatalog = await api.loadCatalog();
      if (generation !== this.generation) return;
      this.applyCatalog(catalog);
      this.view.error = '';
    } catch (error) {
      if (generation === this.generation && (!quiet || (error as Error).message === 'agent_api_revoked')) this.fail(error as Error);
    } finally {
      if (generation === this.generation) { this.view.refreshing = false; this.emit(); }
    }
  }

  async loadOlder(): Promise<void> {
    const api: AgentApi | null = this.api;
    const thread: AgentThread | null = this.view.thread;
    const first: string | undefined = this.runs[0]?.id;
    if (api === null || thread === null || first === undefined ||
      !this.view.hasOlder || this.view.loading || this.view.refreshing || this.view.loadingOlder || this.view.sending) return;
    const generation: number = this.generation;
    this.view.loadingOlder = true;
    this.view.olderFailed = false;
    this.emit();
    try {
      const page: AgentMessagesPage = await api.loadHistory(thread.id, first);
      if (generation !== this.generation) return;
      const ids: Set<string> = new Set<string>(this.runs.map((run: AgentRun): string => run.id));
      const older: AgentRun[] = [];
      for (const run of page.runs) {
        if (ids.has(run.id)) continue;
        ids.add(run.id);
        older.push(run);
      }
      this.view.hasOlder = page.hasMore && older.length > 0;
      if (older.length > 0) {
        this.runs = older.concat(this.runs);
        this.projectRows(thread.id);
      }
    } catch (error) {
      if (generation !== this.generation) return;
      if ((error as Error).message === 'agent_api_revoked') this.fail(error as Error);
      else this.view.olderFailed = true;
    } finally {
      if (generation === this.generation) { this.view.loadingOlder = false; this.emit(); }
    }
  }

  edit(text: string): void {
    const thread: AgentThread | null = this.view.thread;
    if (thread === null || this.view.sending || this.view.uncertain) return;
    this.draftByThread.set(thread.id, text);
    this.view.draft = text;
    this.emit();
  }

  async send(): Promise<void> {
    const thread: AgentThread | null = this.view.thread;
    const api: AgentApi | null = this.api;
    const mode: AgentMode | null = this.view.mode;
    if (api === null || thread === null || !thread.sendable || this.view.sending || this.view.loading) return;
    const earlier: AgentSend | undefined = this.waiting.get(thread.id);
    if (earlier === undefined && (mode === null || this.view.draft.trim().length === 0)) return;
    const send: AgentSend = earlier ?? { id: this.makeId(), text: this.view.draft, mode: mode as AgentMode, at: Date.now() };
    const generation: number = this.generation;
    this.waiting.set(thread.id, send);
    this.view.sending = true;
    this.view.error = '';
    this.emit();
    try {
      const result: AgentMessage | null = await api.send(thread.id, send.id, send.text, send.mode);
      if (generation !== this.generation) return;
      const message: AgentMessage = result?.undisplayable === null ? result : this.localMessage(send);
      this.appendAccepted(thread.id, message);
      this.acceptSend(thread.id);
      this.view.rows = this.mergeRows([this.view.rows, [message]]);
    } catch (error) {
      if (generation !== this.generation) return;
      this.fail(error as Error);
      const apiError: AgentApiError | null = error instanceof AgentApiError ? error : null;
      const rejected: boolean = apiError !== null && (apiError.reason === 'revoked' || apiError.reason === 'invalid_request' ||
        (apiError.reason === 'http' && apiError.status >= 400 && apiError.status < 500 && apiError.status !== 408 &&
          apiError.status !== 409 && apiError.status !== 429));
      if (rejected) this.waiting.delete(thread.id);
      this.view.uncertain = !rejected;
    } finally {
      if (generation === this.generation) { this.view.sending = false; this.emit(); }
    }
    if (generation === this.generation && this.view.error !== 'agent_api_revoked' &&
      (this.view.error.length === 0 || this.view.uncertain)) await this.refresh(true);
  }

  abandonRetry(): void {
    const thread: AgentThread | null = this.view.thread;
    if (thread === null || this.view.sending || !this.view.uncertain) return;
    this.waiting.delete(thread.id);
    this.view.uncertain = false;
    this.view.error = '';
    this.emit();
  }

  private async readThread(initial: boolean, quiet: boolean = false): Promise<void> {
    const api: AgentApi | null = this.api;
    const thread: AgentThread | null = this.view.thread;
    if (api === null || thread === null) return;
    const generation: number = this.generation;
    if (!initial) { this.view.refreshing = true; this.emit(); }
    try {
      const value: AgentConversation = await api.loadConversation(thread.id);
      if (generation !== this.generation) return;
      let mode: AgentMode | null = value.bootstrap.draft?.mode ?? value.bootstrap.mode ?? this.catalog?.defaultMode ?? this.view.mode;
      if (mode === null && initial) {
        try { mode = await api.loadDefaultMode(); } catch (_error) {}
      }
      if (generation !== this.generation) return;
      this.view.thread = value.bootstrap.agent;
      this.view.mode = mode;
      if (!this.draftByThread.has(thread.id)) this.view.draft = value.bootstrap.draft?.text ?? '';
      this.applyLatest(value.history);
      this.pendingRows = value.bootstrap.pending;
      this.projectRows(thread.id);
    } catch (error) {
      if (generation === this.generation && (!quiet || (error as Error).message === 'agent_api_revoked')) this.fail(error as Error);
    } finally {
      if (generation === this.generation) {
        this.view.loading = false;
        this.view.refreshing = false;
        this.emit();
      }
    }
  }

  private clearHistory(): void {
    this.runs = [];
    this.pendingRows = [];
    this.view.rows = [];
    this.view.hasOlder = false;
    this.view.loadingOlder = false;
    this.view.olderFailed = false;
  }

  private applyLatest(page: AgentMessagesPage): void {
    const first: string | undefined = page.runs[0]?.id;
    const join: number = first === undefined ? -1 : this.runs.findIndex((run: AgentRun): boolean => run.id === first);
    if (join <= 0) {
      // Disjoint windows cannot be treated as contiguous history. Repage from the current first run.
      this.runs = page.runs;
      this.view.hasOlder = page.hasMore && page.runs.length > 0;
      if (join < 0) this.view.olderFailed = false;
    } else {
      this.runs = this.runs.slice(0, join).concat(page.runs);
    }
  }

  private projectRows(threadId: string): void {
    const groups: AgentMessage[][] = this.runs.map((run: AgentRun): AgentMessage[] => run.messages);
    groups.push(this.pendingRows);
    const serverRows: AgentMessage[] = this.mergeRows(groups);
    const pending: AgentSend | undefined = this.waiting.get(threadId);
    if (pending !== undefined && serverRows.some((row: AgentMessage): boolean => row.serverId === pending.id)) {
      this.acceptSend(threadId);
      this.view.error = '';
    } else if (!this.view.uncertain) { this.view.error = ''; }
    const optimistic: AgentMessage[] = (this.accepted.get(threadId) ?? []).filter((row: AgentMessage): boolean =>
      !serverRows.some((known: AgentMessage): boolean => known.serverId === row.id));
    if (optimistic.length > 0) this.accepted.set(threadId, optimistic);
    else this.accepted.delete(threadId);
    this.view.rows = this.mergeRows([serverRows, optimistic]);
  }

  private applyCatalog(catalog: AgentCatalog): void {
    this.catalog = catalog;
    this.view.threads = Array.from(catalog.agents.values()).filter((row: AgentThread): boolean => row.visible)
      .sort((a: AgentThread, b: AgentThread): number =>
        Number(a.archived) - Number(b.archived) || (b.updatedAt ?? b.createdAt ?? 0) - (a.updatedAt ?? a.createdAt ?? 0));
  }

  private acceptSend(thread: string): void {
    this.waiting.delete(thread);
    this.draftByThread.set(thread, '');
    this.view.draft = '';
    this.view.uncertain = false;
  }

  private appendAccepted(thread: string, row: AgentMessage): void {
    const accepted: AgentMessage[] = this.accepted.get(thread) ?? [];
    this.accepted.set(thread, this.mergeRows([accepted, [row]]));
  }

  private localMessage(send: AgentSend): AgentMessage {
    return { id: send.id, serverId: null, role: 'user', text: send.text, createdAt: send.at, content: [],
      status: null, runId: null, userId: null, undisplayable: null, raw: null };
  }

  private mergeRows(groups: AgentMessage[][]): AgentMessage[] {
    const rows: Map<string, AgentMessage> = new Map<string, AgentMessage>();
    for (const group of groups) for (const row of group) rows.set(row.id, row);
    return Array.from(rows.values()).sort((a: AgentMessage, b: AgentMessage): number => a.createdAt - b.createdAt);
  }

  private fail(error: Error): void {
    const known: string[] = ['agent_api_revoked', 'agent_api_http', 'agent_api_unavailable', 'agent_api_invalid_response',
      'agent_api_invalid_request', 'agent_account_missing'];
    this.view.error = known.includes(error.message) ? error.message : 'agent_api_unavailable';
  }

  private emit(): void {
    this.publish({ name: this.view.name, threads: this.view.threads, thread: this.view.thread, rows: this.view.rows,
      draft: this.view.draft, mode: this.view.mode, loading: this.view.loading, refreshing: this.view.refreshing,
      hasOlder: this.view.hasOlder, loadingOlder: this.view.loadingOlder, olderFailed: this.view.olderFailed,
      sending: this.view.sending, uncertain: this.view.uncertain, error: this.view.error });
  }
}
