import { AgentAccountStore, SavedAgentSummary } from './AgentAccountStore';
import { agentPairingEmoji } from './AgentPairingEmoji';
import { AgentPairingLink, parseAgentPairingLink } from './AgentPairingLink';
import { AgentPairingSession, PairedAgent } from './AgentPairingSession';

export type EnrollmentPhase = 'input' | 'connecting' | 'compare' | 'confirming' | 'saving' | 'saveFailed' | 'paired' | 'failed';

export interface EnrollmentView {
  phase: EnrollmentPhase;
  name: string;
  emoji: string[];
  error: string;
  account: SavedAgentSummary | null;
}

export function emptyEnrollment(): EnrollmentView {
  return { phase: 'input', name: '', emoji: [], error: '', account: null };
}

/** Network, explicit emoji comparison and credential custody have separate completion points. */
export class AgentEnrollment {
  private epoch: number = 0;
  private view: EnrollmentView = emptyEnrollment();
  private session: AgentPairingSession | null = null;
  private unsaved: PairedAgent | null = null;
  private readonly store: AgentAccountStore;
  private readonly sessionFor: (link: AgentPairingLink) => AgentPairingSession;
  private readonly publish: (view: EnrollmentView) => void;
  private readonly now: () => number;

  constructor(store: AgentAccountStore, sessionFor: (link: AgentPairingLink) => AgentPairingSession,
    publish: (view: EnrollmentView) => void, now: () => number) {
    this.store = store;
    this.sessionFor = sessionFor;
    this.publish = publish;
    this.now = now;
  }

  async begin(input: string): Promise<void> {
    if (this.view.phase !== 'input' && this.view.phase !== 'failed') return;
    const epoch: number = ++this.epoch;
    let offer: AgentPairingLink | null = null;
    try {
      offer = parseAgentPairingLink(input, this.now());
      const session: AgentPairingSession = this.sessionFor(offer);
      this.session = session;
      this.emit('connecting', offer.name);
      const emoji: string[] = agentPairingEmoji(await session.start('HarmonyOS'));
      if (epoch === this.epoch) this.emit('compare', offer.name, emoji);
    } catch (error) {
      offer?.clear();
      if (epoch !== this.epoch) return;
      const session: AgentPairingSession | null = this.session;
      this.session = null;
      if (session !== null) await session.cancel();
      if (epoch === this.epoch) this.emit('failed', offer?.name ?? '', [], (error as Error).message);
    }
  }

  async confirm(): Promise<void> {
    const session: AgentPairingSession | null = this.session;
    if (this.view.phase !== 'compare' || session === null) return;
    const epoch: number = this.epoch;
    const name: string = this.view.name;
    this.emit('confirming', name, this.view.emoji);
    try {
      const paired: PairedAgent = await session.confirm();
      if (epoch !== this.epoch) return;
      this.session = null;
      this.unsaved = paired;
      await this.save();
    } catch (error) {
      if (epoch !== this.epoch) return;
      this.session = null;
      this.emit('failed', name, [], (error as Error).message);
    }
  }

  async retrySave(): Promise<void> {
    if (this.view.phase === 'saveFailed') await this.save();
  }

  reject(): void {
    this.reset();
    this.emit('failed', '', [], 'agent_pair_mismatch');
  }

  reset(): void {
    this.epoch++;
    const session: AgentPairingSession | null = this.session;
    this.session = null;
    this.unsaved = null;
    this.emit('input', '');
    if (session !== null) session.cancel();
  }

  private async save(): Promise<void> {
    const unsaved: PairedAgent | null = this.unsaved;
    if (unsaved === null) return;
    const epoch: number = this.epoch;
    const name: string = this.view.name;
    this.emit('saving', name);
    try {
      const account: SavedAgentSummary = await this.store.save(unsaved, name);
      if (epoch !== this.epoch) return;
      this.unsaved = null;
      this.emit('paired', name, [], '', account);
    } catch (_error) {
      if (epoch === this.epoch) this.emit('saveFailed', name, [], 'agent_pair_save_failed');
    }
  }

  private emit(phase: EnrollmentPhase, name: string, emoji: string[] = [], error: string = '',
    account: SavedAgentSummary | null = null): void {
    this.view = { phase, name, emoji, error, account };
    this.publish(this.view);
  }
}
