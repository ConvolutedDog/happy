import { decodeBase64, encodeBase64 } from '@happy/wire';
import { AgentPairingLink, parseAgentPairingLink } from '../service/AgentPairingLink';

const TERMINAL_PREFIX: string = 'happy://terminal?';
const ACCOUNT_PREFIX: string = 'happy:///account?';
const AGENT_PREFIX: string = 'happy://direct?';
const SHARE_AGENT_PREFIX: string = 'https://link.happy.page/#1/direct?';
const VIEW_DATA: string = 'ohos.want.action.viewData';

export type SystemDeepLinkKind = 'terminal' | 'account' | 'agent';

export interface SystemDeepLink {
  readonly kind: SystemDeepLinkKind;
  readonly uri: string;
}

/**
 * The hostless account URI needs a scheme-only OS skill. Match the literal
 * wire forms here without URL normalization, trimming, or percent-decoding.
 */
export function parseSystemDeepLink(uri: string | undefined): SystemDeepLink | null {
  if (typeof uri !== 'string') return null;
  if (uri.startsWith(AGENT_PREFIX) || uri.startsWith(SHARE_AGENT_PREFIX)) {
    if (uri !== uri.trim()) return null;
    try {
      // Check the structure only. Expiry is reviewed when the user chooses to connect.
      const link: AgentPairingLink = parseAgentPairingLink(uri, 0);
      link.clear();
      return { kind: 'agent', uri };
    } catch (_error) { return null; }
  }
  if (uri.length > ACCOUNT_PREFIX.length + 44) return null;
  let kind: SystemDeepLinkKind;
  let prefix: string;
  if (uri.startsWith(TERMINAL_PREFIX)) {
    kind = 'terminal';
    prefix = TERMINAL_PREFIX;
  } else if (uri.startsWith(ACCOUNT_PREFIX)) {
    kind = 'account';
    prefix = ACCOUNT_PREFIX;
  } else {
    return null;
  }
  const raw: string = uri.substring(prefix.length);
  if (raw.length !== 43 && (raw.length !== 44 || !raw.endsWith('='))) return null;
  // Official links use base64url. The terminal flow also accepts standard base64.
  const urlSafe: boolean = kind === 'account' || !/[+/]/.test(raw);
  const publicKey: Uint8Array | null = decodeBase64(raw, urlSafe);
  if (publicKey === null || publicKey.length !== 32 || !publicKey.some((byte: number): boolean => byte !== 0)) {
    return null;
  }
  return { kind: kind, uri: prefix + encodeBase64(publicKey, true) };
}

type InboxListener = () => void;

/** One in-memory slot, first valid delivery wins until an eligible UI claims it. */
export class SystemDeepLinkInbox {
  private pending: SystemDeepLink | null = null;
  private readonly listeners: InboxListener[] = [];

  offer(uri: string | undefined, action?: string): boolean {
    // Implicit browser launches use viewData; explicit starts can omit action.
    if (this.pending !== null || (action !== undefined && action !== '' && action !== VIEW_DATA)) return false;
    const link: SystemDeepLink | null = parseSystemDeepLink(uri);
    if (link === null) return false;
    this.pending = link;
    for (const listener of this.listeners.slice()) {
      try { listener(); } catch (_error) { } // A view observer must not break Want delivery.
    }
    return true;
  }

  hasPending(): boolean {
    return this.pending !== null;
  }

  pendingKind(): SystemDeepLinkKind | null {
    return this.pending?.kind ?? null;
  }

  /** Destructive read. Wait until the UI can present the existing approval flow. */
  claim(): SystemDeepLink | null {
    const link: SystemDeepLink | null = this.pending;
    this.pending = null;
    return link;
  }

  /** Future arrivals only, without the URI. Check claim separately on becoming ready. */
  subscribe(listener: InboxListener): () => void {
    this.listeners.push(listener);
    return (): void => {
      const index: number = this.listeners.indexOf(listener);
      if (index >= 0) this.listeners.splice(index, 1);
    };
  }
}

export const systemDeepLinkInbox: SystemDeepLinkInbox = new SystemDeepLinkInbox();
