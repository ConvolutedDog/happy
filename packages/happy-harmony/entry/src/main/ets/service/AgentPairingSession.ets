import { encodeBase64, JsonRecord } from '@happy/wire';
import { AgentPairingExchange, AgentPairingPrimitives, AgentPairingSecrets } from './AgentPairingCrypto';
import { AgentPairingLink, canonicalAgentBase64 } from './AgentPairingLink';
import { isRecord, parse } from './JsonAdapter';
import { num, str } from './host';

const HandshakeRoute: string = '/v0/mobile-connector/handshake';

export interface AgentPairingReply {
  status: number;
  body: string;
}

/** An origin-bound HTTPS or authenticated Tailcat transport. It must not follow redirects. */
export interface AgentPairingTransport {
  request(method: string, route: string, bearer: string, body: string | undefined, deadlineMs: number): Promise<AgentPairingReply>;
}

export interface PairedAgent {
  deviceId: string;
  deviceToken: string;
  address: string;
  port: number;
  publicOrigin: string;
}

type PairingPhase = 'new' | 'starting' | 'verifying' | 'confirming' | 'complete' | 'cancelled';

export class AgentPairingSession {
  private phase: PairingPhase = 'new';
  private expiry: number;
  private handshakeId: string = '';
  private secrets: AgentPairingSecrets | null = null;
  private readonly exchange: AgentPairingExchange;
  private deleted: boolean = false;
  private readonly offer: AgentPairingLink;
  private readonly transport: AgentPairingTransport;
  private readonly now: () => number;

  constructor(offer: AgentPairingLink, transport: AgentPairingTransport,
    primitives: AgentPairingPrimitives, now: () => number) {
    this.offer = offer;
    this.transport = transport;
    this.now = now;
    this.exchange = new AgentPairingExchange(primitives);
    this.expiry = offer.expiresAt;
  }

  async start(deviceName: string): Promise<number[]> {
    if (this.phase !== 'new') throw new Error('agent_pair_state_invalid');
    this.phase = 'starting';
    const name: string = Array.from(deviceName.replace(/[\u0000-\u001f\u007f-\u009f]/g, '')).slice(0, 128).join('');
    try {
      this.requireActive();
      const device: JsonRecord = { name: name || 'HarmonyOS', platform: 'harmonyos' };
      const payload: JsonRecord = { commitment: encodeBase64(this.exchange.commitment, true), device };
      const started: JsonRecord = await this.request('POST', HandshakeRoute, encodeBase64(this.offer.token, true), payload, true);
      const id: string = str(started, 'handshakeId');
      const idBytes: Uint8Array | null = canonicalAgentBase64(id);
      if (idBytes === null || idBytes.length !== 32) throw new Error('agent_pair_response_invalid');
      idBytes.fill(0);
      this.handshakeId = id;
      this.expiry = Math.min(this.expiry, Math.floor(num(started, 'expiresAt', 0)));
      this.requireActive();
      const key: Uint8Array | null = canonicalAgentBase64(str(started, 'publicKey'));
      const nonce: Uint8Array | null = canonicalAgentBase64(str(started, 'nonce'));
      if (key === null || nonce === null) throw new Error('agent_pair_response_invalid');
      this.secrets = this.exchange.derive(key, nonce, this.offer.token, this.offer.address, this.offer.port);
      this.offer.clear();
      if (this.secrets === null) throw new Error('agent_pair_response_invalid');
      const reveal: JsonRecord = { publicKey: encodeBase64(this.exchange.publicKey, true),
        nonce: encodeBase64(this.exchange.nonce, true) };
      const result: JsonRecord = await this.request('POST', HandshakeRoute + '/reveal', id, reveal);
      this.requireActive();
      if (this.status(result) !== 'verifying') throw new Error('agent_pair_response_invalid');
      this.phase = 'verifying';
      return this.secrets.indices();
    } catch (error) {
      await this.cancel();
      throw error as Error;
    }
  }

  async confirm(): Promise<PairedAgent> {
    const secrets: AgentPairingSecrets | null = this.secrets;
    if (this.phase !== 'verifying' || secrets === null) throw new Error('agent_pair_state_invalid');
    this.phase = 'confirming';
    try {
      this.requireActive();
      const mobile: Uint8Array = secrets.mobileProof();
      const payload: JsonRecord = { mac: encodeBase64(mobile, true) };
      mobile.fill(0);
      let result: JsonRecord = await this.request('POST', HandshakeRoute + '/confirm', this.handshakeId, payload);
      while (true) {
        this.requireActive();
        if (this.status(result) === 'completed') break;
        result = await this.request('GET', HandshakeRoute + '?wait=25', this.handshakeId);
      }
      const deviceId: string = str(result, 'deviceId');
      const proof: Uint8Array | null = canonicalAgentBase64(str(result, 'mac'));
      if (deviceId.length === 0 || deviceId.length > 128 || proof === null) throw new Error('agent_pair_proof_invalid');
      const token: Uint8Array | null = secrets.acceptDaemonProof(proof);
      proof.fill(0);
      if (token === null) throw new Error('agent_pair_proof_invalid');
      try {
        this.phase = 'complete';
        this.handshakeId = '';
        return { deviceId, deviceToken: encodeBase64(token, true), address: this.offer.address,
          port: this.offer.port, publicOrigin: this.offer.publicOrigin };
      } finally { token.fill(0); }
    } catch (error) {
      await this.cancel();
      throw error as Error;
    } finally { this.secrets = null; secrets.clear(); }
  }

  async cancel(): Promise<void> {
    if (this.phase === 'complete') return;
    this.phase = 'cancelled';
    this.exchange.clear();
    this.offer.clear();
    this.secrets?.clear();
    this.secrets = null;
    // The start response can arrive after cancellation. That path calls this again with the handshake ID.
    const id: string = this.handshakeId;
    if (this.deleted || id.length === 0) return;
    this.deleted = true;
    this.handshakeId = '';
    try { await this.transport.request('POST', HandshakeRoute + '/reject', id, undefined, 2000); }
    catch (_error) {}
  }

  private requireActive(): void {
    if (this.phase === 'cancelled') throw new Error('agent_pair_cancelled');
    if (this.expiry <= this.now()) throw new Error('agent_pair_code_expired');
  }

  private status(result: JsonRecord): string {
    const state: string = str(result, 'status');
    if (state === 'expired') throw new Error('agent_pair_code_expired');
    if (state === 'rejected') throw new Error('agent_pair_rejected');
    if (state !== 'verifying' && state !== 'completed') throw new Error('agent_pair_response_invalid');
    return state;
  }

  private async request(method: string, route: string, bearer: string, body?: JsonRecord, starting: boolean = false): Promise<JsonRecord> {
    const timeout: number = Math.max(1, Math.min(method === 'GET' ? 28000 : 12000, this.expiry - this.now()));
    let response: AgentPairingReply;
    try { response = await this.transport.request(method, route, bearer, body === undefined ? undefined : JSON.stringify(body), timeout); }
    catch (_error) {
      this.requireActive();
      throw new Error('agent_pair_unreachable');
    }
    if (response.status === 401) throw new Error(starting ? 'agent_pair_code_used' : 'agent_pair_code_expired');
    if (starting && response.status === 404) throw new Error('agent_pair_disabled');
    let result: JsonRecord;
    try {
      const decoded: Object | null = parse(response.body) as Object | null;
      if (!isRecord(decoded)) throw new Error('agent_pair_response_invalid');
      result = decoded as JsonRecord;
    } catch (_error) { throw new Error('agent_pair_response_invalid'); }
    if (response.status !== 200) {
      throw new Error(str(result, 'code') === 'unsupported' ? 'agent_pair_disabled' : 'agent_pair_response_invalid');
    }
    return result;
  }
}
