import { ApiSession, JsonRecord, JsonValue, NewSession, OutgoingMessage, SessionActivity, MachineActivity, UpdateBody, VersionedEncryptedValue, WireError, WireUpdate } from './Types';
import { booleanField, numberField, objectValue, optionalNumber, optionalObject, optionalString, own, requiredValue, stringField } from './Json';
import { parseAvatar, parseMessage, parseSession, parseUpdateSession } from './Models';

export function parseUpdateBody(input: JsonValue, path: string = '$'): UpdateBody {
  const row: JsonRecord = objectValue(input, path);
  const kind: string = stringField(row, 't', path);
  switch (kind) {
    case 'new-message':
      return { t: 'new-message', sid: stringField(row, 'sid', path), message: parseMessage(requiredValue(row, 'message', path), path + '.message') };
    case 'new-session': {
      const parsed: ApiSession = parseSession(row, path);
      const value: NewSession = {
        t: 'new-session', id: parsed.id, seq: parsed.seq, createdAt: parsed.createdAt, updatedAt: parsed.updatedAt,
        active: parsed.active, activeAt: parsed.activeAt, metadata: parsed.metadata, metadataVersion: parsed.metadataVersion,
        agentState: parsed.agentState, agentStateVersion: parsed.agentStateVersion, dataEncryptionKey: parsed.dataEncryptionKey,
        projectId: parsed.projectId, avatar: parsed.avatar, avatarVersion: parsed.avatarVersion
      };
      return value;
    }
    case 'update-session': return parseUpdateSession(row, path);
    case 'delete-session': return { t: 'delete-session', sid: stringField(row, 'sid', path) };
    case 'update-machine': {
      const metadata: JsonRecord | null | undefined = optionalObject(row, 'metadata', path, true);
      const daemonState: JsonRecord | null | undefined = optionalObject(row, 'daemonState', path, true);
      const active: JsonValue | undefined = own(row, 'active');
      if (active !== undefined && typeof active !== 'boolean') throw new WireError(path + '.active', 'expected boolean');
      const machineId: string = stringField(row, 'machineId', path);
      const activeAt: number | undefined = optionalNumber(row, 'activeAt', path);
      const metadataUpdate: VersionedEncryptedValue | null | undefined = metadata === undefined ? undefined : metadata === null ? null : { version: numberField(metadata, 'version', path + '.metadata'), value: stringField(metadata, 'value', path + '.metadata') };
      const daemonUpdate: VersionedEncryptedValue | null | undefined = daemonState === undefined ? undefined : daemonState === null ? null : { version: numberField(daemonState, 'version', path + '.daemonState'), value: stringField(daemonState, 'value', path + '.daemonState') };
      const update: UpdateBody = { t: 'update-machine', machineId, metadata: metadataUpdate, daemonState: daemonUpdate, active: active === true || active === false ? active : undefined, activeAt };
      return update;
    }
    case 'new-machine': {
      const machine: UpdateBody = {
        t: 'new-machine', machineId: stringField(row, 'machineId', path), seq: numberField(row, 'seq', path),
        metadata: stringField(row, 'metadata', path), metadataVersion: numberField(row, 'metadataVersion', path),
        daemonState: optionalString(row, 'daemonState', path, true),
        daemonStateVersion: numberField(row, 'daemonStateVersion', path), dataEncryptionKey: optionalString(row, 'dataEncryptionKey', path, true),
        active: booleanField(row, 'active', path), activeAt: numberField(row, 'activeAt', path),
        createdAt: numberField(row, 'createdAt', path), updatedAt: numberField(row, 'updatedAt', path)
      };
      return machine;
    }
    case 'delete-machine': return { t: 'delete-machine', machineId: stringField(row, 'machineId', path) };
    default: throw new WireError(path + '.t', 'unsupported durable update');
  }
}

/** Unknown future durable updates are skipped by the caller, not treated as transport failure. */
export function parseUpdate(input: JsonValue, path: string = '$'): WireUpdate {
  const row: JsonRecord = objectValue(input, path);
  const id: string = stringField(row, 'id', path);
  const seq: number = numberField(row, 'seq', path);
  const body: UpdateBody = parseUpdateBody(requiredValue(row, 'body', path), path + '.body');
  const createdAt: number = numberField(row, 'createdAt', path);
  return { id, seq, body, createdAt };
}

/** Shared fields are also used by the current server's Socket.IO broadcast envelopes. */
/** Incoming client 'message' text transport: sid, opaque ciphertext, optional idempotency key. */
export function parseOutgoingMessage(input: JsonValue, path: string = '$'): OutgoingMessage {
  const row: JsonRecord = objectValue(input, path);
  const localId: string | null | undefined = optionalString(row, 'localId', path);
  if (localId === null) throw new WireError(path + '.localId', 'expected string');
  return { sid: stringField(row, 'sid', path), message: stringField(row, 'message', path), localId };
}

export function parseActivity(input: JsonValue, path: string = '$'): SessionActivity | MachineActivity {
  const row: JsonRecord = objectValue(input, path);
  const kind: string = stringField(row, 'type', path);
  if (kind !== 'activity' && kind !== 'machine-activity') throw new WireError(path + '.type', 'unsupported ephemeral');
  return parseActivityEvent(kind, row, path);
}

/** Inbound activity-event envelope or standalone activity; kind is explicit to avoid union narrowing. */
export function parseActivityEvent(eventName: string, input: JsonValue, path: string = '$'): SessionActivity | MachineActivity {
  if (eventName !== 'activity' && eventName !== 'machine-activity') throw new WireError(path, 'unsupported ephemeral');
  const row: JsonRecord = objectValue(input, path);
  if (own(row, 'type') !== undefined && own(row, 'type') !== eventName) throw new WireError(path + '.type', 'unexpected ephemeral type');
  const id: string = stringField(row, 'id', path);
  const active: boolean = booleanField(row, 'active', path);
  const activeAt: number = numberField(row, 'activeAt', path);
  if (eventName === 'machine-activity') {
    const value: MachineActivity = { type: 'machine-activity', id, active, activeAt };
    return value;
  }
  const thinking: JsonValue | undefined = own(row, 'thinking');
  if (thinking !== undefined && typeof thinking !== 'boolean') throw new WireError(path + '.thinking', 'expected boolean');
  const value: SessionActivity = typeof thinking === 'boolean'
    ? { type: 'activity', id, active, activeAt, thinking }
    : { type: 'activity', id, active, activeAt };
  return value;
}

/** Runtime use: kind is a discriminant even in ArkTS (no union narrowing on uninstantiated classes). */
export function updateKind(body: UpdateBody): string {
  return body.t;
}
export function activityKind(activity: SessionActivity | MachineActivity): string {
  return activity.type;
}
