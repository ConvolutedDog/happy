// The relay's Happy CLI daemons, not Happy Agent (Rig) targets. Machine keys stay wrapped in this catalog.
import { bool, isRecord, num, property, str } from './host';
import { parse } from './JsonAdapter';

export type CliHarness = 'claude' | 'codex' | 'agy';
export interface CliMachine {
  readonly id: string;
  readonly name: string;
  readonly platform: string;
  readonly homeDir: string;
  readonly online: boolean;
  readonly activeAt: number;
  readonly canSpawn: boolean;
  readonly harnesses: CliHarness[];
}
export interface CliSpawnRequest {
  readonly machineId: string;
  readonly directory: string;
  readonly harness: CliHarness;
}
export interface CliSpawnResult {
  readonly kind: 'success' | 'needs_directory_approval' | 'error';
  readonly sessionId?: string;
  readonly directory?: string;
  readonly approvalId?: string;
  readonly error?: string;
  readonly message?: string;
}
interface MachineIdentity {
  name: string; platform: string; homeDir: string; rig: boolean; spawn: boolean; resume: boolean; harnesses: CliHarness[];
}
interface RelayRecord {
  id: string; wrappedKey: string; identity: MachineIdentity | null; metadataVersion: number;
  daemonStatus: string; daemonStateVersion: number; active: boolean; activeAt: number;
}
interface MachineEvent { kind: string; payload: Object; createdAt: number }
export interface RelayTarget { readonly machine: CliMachine; readonly wrappedKey: string; readonly resumeAvailable: boolean }

export class RelayMachines {
  private records: Map<string, RelayRecord> = new Map();
  private journal: MachineEvent[] | null = null;
  private overflow: boolean = false;
  private ready: boolean = false;

  private readonly unwrap: (id: string, wire: string) => Uint8Array | null;
  private readonly open: (key: Uint8Array, wire: string) => string | null;

  constructor(unwrap: (id: string, wire: string) => Uint8Array | null,
    open: (key: Uint8Array, wire: string) => string | null) {
    this.unwrap = unwrap;
    this.open = open;
  }

  get loaded(): boolean { return this.ready; }
  disconnect(): void { this.ready = false; this.cancelSnapshot(); }
  clear(): void { this.disconnect(); this.records.clear(); }
  beginSnapshot(): void { this.journal = []; this.overflow = false; }
  cancelSnapshot(): void { this.journal = null; this.overflow = false; }

  /** Replay ordered socket changes that arrived while the account's machine listing was in flight. */
  applySnapshot(data: Object | null): boolean {
    if (!Array.isArray(data) || this.journal === null || this.overflow) return false;
    const records: Map<string, RelayRecord> = new Map();
    for (const payload of data as Object[]) {
      const row: RelayRecord | null = this.decode(payload, 'id');
      if (row === null) continue;
      const previous: RelayRecord | undefined = this.records.get(row.id);
      if (previous !== undefined && previous.wrappedKey === row.wrappedKey) {
        if (previous.metadataVersion > row.metadataVersion) {
          row.identity = previous.identity; row.metadataVersion = previous.metadataVersion;
        }
        if (previous.daemonStateVersion > row.daemonStateVersion) {
          row.daemonStatus = previous.daemonStatus; row.daemonStateVersion = previous.daemonStateVersion;
        }
        if (this.ready) mergePresence(row, previous.active, previous.activeAt);
      }
      records.set(row.id, row);
    }
    for (const event of this.journal) this.reduce(records, event);
    this.records = records; this.ready = true;
    return true;
  }

  accept(kind: string, payload: Object, createdAt: number): boolean {
    const event: MachineEvent = { kind, payload, createdAt };
    if (this.journal !== null) {
      if (this.journal.length < 4096) this.journal.push(event);
      else this.overflow = true;
    }
    return this.reduce(this.records, event);
  }

  target(id: string): RelayTarget | null {
    const row: RelayRecord | undefined = this.records.get(id);
    if (row === undefined) return null;
    const machine: CliMachine | null = this.view(row);
    return machine === null ? null : { machine, wrappedKey: row.wrappedKey, resumeAvailable: row.identity?.resume === true };
  }

  list(): CliMachine[] {
    const machines: CliMachine[] = [];
    for (const row of this.records.values()) {
      const machine: CliMachine | null = this.view(row);
      if (machine !== null) machines.push(machine);
    }
    return machines.sort((a: CliMachine, b: CliMachine): number => Number(b.online) - Number(a.online) || b.activeAt - a.activeAt);
  }

  private view(row: RelayRecord): CliMachine | null {
    const identity: MachineIdentity | null = row.identity;
    if (identity === null || identity.rig) return null;
    const online: boolean = this.ready && row.active;
    return { id: row.id, name: identity.name, platform: identity.platform, homeDir: identity.homeDir, online,
      activeAt: row.activeAt, harnesses: identity.harnesses.slice(),
      canSpawn: online && identity.spawn && identity.harnesses.length > 0 &&
        row.daemonStatus !== 'shutting-down' && row.daemonStatus !== 'offline' && row.daemonStatus !== 'invalid' };
  }

  private reduce(records: Map<string, RelayRecord>, event: MachineEvent): boolean {
    const data: Object = event.payload;
    const id: string = str(data, event.kind === 'machine-activity' ? 'id' : 'machineId');
    if (!validRelayId(id)) return false;
    if (event.kind === 'delete-machine') { records.delete(id); return true; }
    if (event.kind === 'new-machine') {
      const row: RelayRecord | null = this.decode(data, 'machineId');
      if (row === null) { records.delete(id); return false; }
      const old: RelayRecord | undefined = records.get(id);
      if (old !== undefined && old.wrappedKey === row.wrappedKey) {
        if (old.metadataVersion > row.metadataVersion) { row.identity = old.identity; row.metadataVersion = old.metadataVersion; }
        if (old.daemonStateVersion > row.daemonStateVersion) { row.daemonStatus = old.daemonStatus; row.daemonStateVersion = old.daemonStateVersion; }
        mergePresence(row, old.active, old.activeAt);
      }
      records.set(id, row);
      return true;
    }
    const record: RelayRecord | undefined = records.get(id);
    if (record === undefined) return false;
    if (event.kind === 'machine-activity') {
      mergePresence(record, bool(data, 'active'), num(data, 'activeAt', -1));
      return true;
    }
    // Android treats an otherwise unqualified update-machine as a sign of life; never let older activity win.
    const active: Object | null = property(data, 'active');
    mergePresence(record, typeof active === 'boolean' ? active : true, num(data, 'activeAt', event.createdAt));
    const metadata: Object | null = property(data, 'metadata');
    const daemon: Object | null = property(data, 'daemonState');
    const mv: number = num(metadata, 'version', -1);
    const dv: number = num(daemon, 'version', -1);
    const newerMetadata: boolean = validStamp(mv) && mv > record.metadataVersion;
    const newerDaemon: boolean = validStamp(dv) && dv > record.daemonStateVersion;
    if (!newerMetadata && !newerDaemon) return true;
    const key: Uint8Array | null = this.unwrap(id, record.wrappedKey);
    if (key === null) { records.delete(id); return false; }
    try {
      if (newerMetadata) {
        record.identity = machineIdentity(this.open(key, str(metadata, 'value')));
        record.metadataVersion = mv;
      }
      if (newerDaemon) {
        record.daemonStatus = readDaemon(this.open(key, str(daemon, 'value')));
        record.daemonStateVersion = dv;
      }
    } finally { key.fill(0); }
    return true;
  }

  private decode(payload: Object, idField: string): RelayRecord | null {
    const id: string = str(payload, idField);
    const wrappedKey: string = str(payload, 'dataEncryptionKey');
    const metadata: string = str(payload, 'metadata');
    const metadataVersion: number = num(payload, 'metadataVersion', -1);
    const daemonStateVersion: number = num(payload, 'daemonStateVersion', -1);
    const daemon: Object | null = property(payload, 'daemonState');
    const active: Object | null = property(payload, 'active');
    const activeAt: number = num(payload, 'activeAt', -1);
    if (!validRelayId(id) || wrappedKey.length === 0 || metadata.length === 0 || typeof active !== 'boolean' ||
      !validStamp(metadataVersion) || !validStamp(daemonStateVersion) || !validStamp(activeAt) ||
      (daemon !== null && typeof daemon !== 'string')) return null;
    const key: Uint8Array | null = this.unwrap(id, wrappedKey);
    if (key === null) return null; // Official Android skips pre-data-key and foreign records.
    try {
      return { id, wrappedKey, active, activeAt, metadataVersion, daemonStateVersion,
        identity: machineIdentity(this.open(key, metadata)),
        daemonStatus: daemon === null ? '' : readDaemon(this.open(key, daemon as string)) };
    } finally { key.fill(0); }
  }
}

function validStamp(value: number): boolean { return Number.isSafeInteger(value) && value >= 0; }
function mergePresence(row: RelayRecord, active: boolean, at: number): void {
  if (validStamp(at) && (at > row.activeAt || (at === row.activeAt && !active))) {
    row.active = active; row.activeAt = at;
  }
}
export function validRelayId(id: string): boolean {
  return id.length > 0 && id.length <= 256 && !/[:\s\x00-\x1f\x7f]/.test(id);
}
function machineIdentity(raw: string | null): MachineIdentity | null {
  if (raw === null) return null;
  try {
    const data: Object | null = parse(raw) as Object | null;
    const host: string = str(data, 'host');
    const platform: string = str(data, 'platform');
    const homeDir: string = str(data, 'homeDir');
    if (host.length === 0 || platform.length === 0 || typeof property(data, 'happyCliVersion') !== 'string' ||
      typeof property(data, 'happyHomeDir') !== 'string' || typeof property(data, 'homeDir') !== 'string') return null;
    const availability: Object | null = property(data, 'cliAvailability');
    const capabilities: Object | null = property(data, 'capabilities');
    const capability: Object | null = property(capabilities, 'newSession');
    const rigOnly: Object | null = property(data, 'rigOnly');
    const machineKind: Object | null = property(data, 'machineKind');
    const client: Object | null = property(data, 'client');
    if ((availability !== null && !isRecord(availability)) || (capabilities !== null && !isRecord(capabilities)) ||
      (capability !== null && typeof capability !== 'boolean') || (rigOnly !== null && typeof rigOnly !== 'boolean') ||
      (machineKind !== null && typeof machineKind !== 'string') || (client !== null && !isRecord(client))) return null;
    const rig: boolean = str(data, 'machineKind') === 'rig' || rigOnly === true ||
      str(client, 'id') === 'rig' || bool(availability, 'rig');
    const harnesses: CliHarness[] = [];
    // Absent report is supported by Android for Claude and Codex. Agy requires an explicit positive report.
    if (availability === null || bool(availability, 'claude')) harnesses.push('claude');
    if (availability === null || bool(availability, 'codex')) harnesses.push('codex');
    if (bool(availability, 'agy')) harnesses.push('agy');
    return { name: str(data, 'displayName') || host, platform, homeDir, rig, spawn: capability !== false,
      resume: bool(property(data, 'resumeSupport'), 'rpcAvailable'), harnesses };
  } catch (_e) { return null; }
}

function readDaemon(raw: string | null): string {
  if (raw === null) return 'invalid';
  try {
    const decoded: Object | null = parse(raw) as Object | null;
    return decoded === null || isRecord(decoded) ? str(decoded, 'status') : 'invalid';
  } catch (_e) { return 'invalid'; }
}

/** Match the selected daemon's OS rules without expanding, normalizing or rewriting the approved string. */
export function absoluteProjectPath(directory: string, platform: string): boolean {
  if (typeof directory !== 'string' || directory.length === 0 || directory.length > 32767 ||
    /[\x00-\x1f\x7f]/.test(directory)) return false;
  if (platform !== 'win32') return directory.startsWith('/');
  if (/^[A-Za-z]:[\\/]/.test(directory)) return true;
  // UNC shares are absolute; current-drive roots and device/extended namespaces are not offered.
  return /^[\\/]{2}[^\\/.?][^\\/]*[\\/][^\\/]+(?:[\\/]|$)/.test(directory);
}
