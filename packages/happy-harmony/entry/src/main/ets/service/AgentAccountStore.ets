import { decodeUtf8, encodeBase64, encodeUtf8, JsonValue } from '@happy/wire';
import { canonicalAgentBase64, canonicalAgentOrigin } from './AgentPairingLink';
import { PairedAgent } from './AgentPairingSession';
import { isRecord, parse } from './JsonAdapter';
import { num, property, str } from './host';
import { AssetCustody } from '../store/KeyVault';

const Prefix: string = 'happy.agent.pair.v1.';
const Alias: RegExp = /^happy\.agent\.pair\.v1\.[A-Za-z0-9_-]{43}$/;
const Control: RegExp = /[\u0000-\u001f\u007f-\u009f]/;

export interface SavedAgentSummary {
  id: string;
  name: string;
}

export interface SavedAgent {
  summary: SavedAgentSummary;
  connection: PairedAgent;
}

interface AgentRecord {
  v: number;
  n: string;
  d: string;
  t: string;
  a: string;
  p: number;
  h: boolean;
}

/** Separate Asset namespace: relay sign-out never clears the paired agent's credentials. */
export class AgentAccountStore {
  private readonly custody: AssetCustody;
  private readonly digest: (bytes: Uint8Array) => Uint8Array;
  constructor(custody: AssetCustody, digest: (bytes: Uint8Array) => Uint8Array) {
    this.custody = custody;
    this.digest = digest;
  }

  async save(agent: PairedAgent, name: string): Promise<SavedAgentSummary> {
    if (agent.publicOrigin.length > 0 && agent.publicOrigin !== agent.address) throw new Error('agent_account_invalid');
    const raw: AgentRecord = { v: 1, n: name, d: agent.deviceId, t: agent.deviceToken,
      h: agent.publicOrigin.length > 0, a: agent.address, p: agent.port };
    const parsed: SavedAgent = this.decode(raw);
    const blob: Uint8Array | null = encodeUtf8(JSON.stringify(raw));
    if (blob === null) throw new Error('agent_account_invalid');
    try { await this.custody.write(parsed.summary.id, blob); }
    finally { blob.fill(0); }
    return parsed.summary;
  }

  async load(id: string): Promise<SavedAgent | null> {
    if (!Alias.test(id)) return null;
    const blob: Uint8Array | null = await this.custody.read(id);
    if (blob === null) return null;
    try {
      const text: string | null = decodeUtf8(blob);
      if (text === null) throw new Error('agent_account_invalid');
      let decoded: JsonValue;
      try { decoded = parse(text); }
      catch (_error) { throw new Error('agent_account_invalid'); }
      const agent: SavedAgent = this.decode(decoded as Object | null);
      if (agent.summary.id !== id) throw new Error('agent_account_invalid');
      return agent;
    } finally { blob.fill(0); }
  }

  async list(): Promise<SavedAgentSummary[]> {
    const summaries: SavedAgentSummary[] = [];
    for (const id of await this.custody.listAliases()) {
      if (!Alias.test(id)) continue;
      const account: SavedAgent | null = await this.load(id);
      if (account !== null) summaries.push(account.summary);
    }
    return summaries.sort((a: SavedAgentSummary, b: SavedAgentSummary): number =>
      a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
  }

  async remove(id: string): Promise<void> {
    if (!Alias.test(id)) throw new Error('agent_account_invalid');
    await this.custody.remove(id);
  }

  private decode(input: Object | null): SavedAgent {
    if (!isRecord(input) || num(input, 'v') !== 1) throw new Error('agent_account_invalid');
    const name: string = str(input, 'n');
    const address: string = str(input, 'a');
    const port: number = num(input, 'p');
    const https: Object | null = property(input, 'h');
    if (typeof https !== 'boolean') throw new Error('agent_account_invalid');
    const publicOrigin: string = https ? address : '';
    const deviceId: string = str(input, 'd');
    const deviceToken: string = str(input, 't');
    const token: Uint8Array | null = canonicalAgentBase64(deviceToken);
    const validToken: boolean = token !== null && token.length === 32;
    token?.fill(0);
    if (!validToken || name.length === 0 || Array.from(name).length > 128 || Control.test(name) ||
      address.length === 0 || address.length > 8192 || Control.test(address) ||
      !Number.isInteger(port) || port < 1 || port > 65535 ||
      deviceId.length === 0 || deviceId.length > 128 || Control.test(deviceId)) throw new Error('agent_account_invalid');
    if (publicOrigin.length > 0) {
      if (canonicalAgentOrigin(publicOrigin) !== address) throw new Error('agent_account_invalid');
      const authority: string = publicOrigin.substring('https://'.length);
      const match: RegExpMatchArray | null = authority.match(/:(\d+)$/);
      if (Number(match?.[1] ?? '443') !== port) throw new Error('agent_account_invalid');
    }
    const message: Uint8Array | null = encodeUtf8(JSON.stringify([publicOrigin, address, port, deviceId]));
    if (message === null) throw new Error('agent_account_invalid');
    const id: string = Prefix + encodeBase64(this.digest(message), true);
    if (!Alias.test(id)) throw new Error('agent_account_invalid');
    return { summary: { id, name }, connection: { deviceId, deviceToken, address, port, publicOrigin } };
  }
}
