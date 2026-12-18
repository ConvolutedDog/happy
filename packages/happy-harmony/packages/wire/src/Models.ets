import { ApiSession, EncryptedContent, JsonRecord, JsonValue, LegacyUserMessage, MessageContent, MessageMeta, MessagePage, SessionEnvelope, SessionEvent, SessionMessage, SessionMetadata, FileEvent, SessionPage, SessionUsage, StoredMessage, StoredMessages, FileImage, UpdateSession, VersionedEncryptedValue, VersionedNullableEncryptedValue, WireError } from './Types';
import { arrayValue, booleanField, enumField, integerField, numberField, optionalInteger, objectValue, optionalNumber, optionalObject, optionalString, own, requiredValue, stringField, validatedJson } from './Json';
import { emptyRecord, omitUndefined, writeKey } from './JsonObject';

function envelopeEvent(row: JsonRecord, path: string): SessionEvent {
  const kind: string = stringField(row, 't', path);
  switch (kind) {
    case 'service': {
      const serviceText: string = stringField(row, 'text', path);
      return { t: 'service', text: serviceText };
    }
    case 'text': {
      const thinking: JsonValue | undefined = own(row, 'thinking');
      if (thinking !== undefined && typeof thinking !== 'boolean') throw new WireError(path + '.thinking', 'expected boolean');
      const text: string = stringField(row, 'text', path);
      return { t: 'text', text, thinking: thinking === true || thinking === false ? thinking : undefined };
    }
    case 'tool-call-start': {
      const call: string = stringField(row, 'call', path);
      const name: string = stringField(row, 'name', path);
      const title: string = stringField(row, 'title', path);
      const description: string = stringField(row, 'description', path);
      const args: JsonRecord = objectValue(requiredValue(row, 'args', path), path + '.args');
      return { t: 'tool-call-start', call, name, title, description, args };
    }
    case 'tool-call-end': return { t: 'tool-call-end', call: stringField(row, 'call', path) };
    case 'file': {
      const ref: string = stringField(row, 'ref', path);
      const name: string = stringField(row, 'name', path);
      const size: number = numberField(row, 'size', path);
      const mimeInput: string | null | undefined = optionalString(row, 'mimeType', path);
      if (mimeInput === null) throw new WireError(path + '.mimeType', 'expected string');
      const mimeType: string | undefined = mimeInput;
      const image: JsonRecord | null | undefined = optionalObject(row, 'image', path);
      if (image === null) throw new WireError(path + '.image', 'expected object');
      if (image !== undefined && image !== null) {
        const checked: FileImage = {
          width: numberField(image, 'width', path + '.image'), height: numberField(image, 'height', path + '.image'), thumbhash: stringField(image, 'thumbhash', path + '.image')
        };
        return { t: 'file', ref, name, size, mimeType, image: checked };
      }
      const file: FileEvent = { t: 'file', ref, name, size, mimeType };
      return file;
    }
    case 'turn-start': return { t: 'turn-start' };
    case 'start': {
      const titleInput: string | null | undefined = optionalString(row, 'title', path);
      if (titleInput === null) throw new WireError(path + '.title', 'expected string');
      const title: string | undefined = titleInput;
      return { t: 'start', title };
    }
    case 'turn-end': {
      const status: string = enumField(row, 'status', path, ['completed', 'failed', 'cancelled']);
      if (status === 'completed') return { t: 'turn-end', status: 'completed' };
      if (status === 'failed') return { t: 'turn-end', status: 'failed' };
      return { t: 'turn-end', status: 'cancelled' };
    }
    case 'stop': return { t: 'stop' };
    default: throw new WireError(path + '.t', 'unsupported session event');
  }
}

function envelopeUsage(input: JsonValue, path: string): SessionUsage {
  const row: JsonRecord = objectValue(input, path);
  const tier: string | null | undefined = optionalString(row, 'service_tier', path);
  if (tier === null) throw new WireError(path + '.service_tier', 'expected string');
  integerField(row, 'input_tokens', path);
  integerField(row, 'output_tokens', path);
  optionalInteger(row, 'cache_creation_input_tokens', path);
  optionalInteger(row, 'cache_read_input_tokens', path);
  optionalInteger(row, 'context_window', path, true);
  return row as SessionUsage;
}

/** Decode one session envelope. Only versioned claudeUuid/codexItemId are read by this client.
 * Subagent CUID2 syntax, provider-owned parity/epoch values and additive extension keys are
 * deliberately not rejected here; server/target version must still enforce its own validator. */
export function parseEnvelope(input: JsonValue, path: string = '$'): SessionEnvelope {
  const row: JsonRecord = objectValue(input, path);
  const role: string = enumField(row, 'role', path, ['user', 'agent']);
  const eventRow: JsonRecord = objectValue(requiredValue(row, 'ev', path), path + '.ev');
  const eventType: string = stringField(eventRow, 't', path + '.ev');
  if (role !== 'agent' && (eventType === 'service' || eventType === 'start' || eventType === 'stop')) throw new WireError(path + '.role', 'agent role required');
  const event: SessionEvent = envelopeEvent(eventRow, path + '.ev');
  const time: number = numberField(row, 'time', path);
  const id: string = stringField(row, 'id', path);
  const turnValue: string | null | undefined = optionalString(row, 'turn', path);
  if (turnValue === null) throw new WireError(path + '.turn', 'expected string');
  const turn: string | undefined = turnValue;
  const subagent: string | null | undefined = optionalString(row, 'subagent', path);
  if (subagent === null) throw new WireError(path + '.subagent', 'expected string');
  const claudeUuid: string | undefined = own(row, 'claudeUuid') === undefined ? undefined : stringField(row, 'claudeUuid', path, true);
  const codexItemId: string | undefined = own(row, 'codexItemId') === undefined ? undefined : stringField(row, 'codexItemId', path, true);
  let usage: SessionUsage | undefined = undefined;
  const usageValue: JsonValue | undefined = own(row, 'usage');
  if (usageValue !== undefined) usage = envelopeUsage(usageValue, path + '.usage');
  const envelope: SessionEnvelope = { id, time, role: role === 'agent' ? 'agent' : 'user', ev: event, turn, subagent, claudeUuid, codexItemId, usage };
  return envelope;
}

/** Validate a decrypted user/agent/session message as the current wire union. */
export function parseMessageContent(input: JsonValue, path: string = '$'): MessageContent {
  const row: JsonRecord = objectValue(input, path);
  const role: string = stringField(row, 'role', path);
  if (role !== 'user' && role !== 'agent' && role !== 'session') throw new WireError(path + '.role', 'expected user, agent or session');
  let meta: MessageMeta | undefined = undefined;
  if (own(row, 'meta') !== undefined) meta = parseMessageMeta(requiredValue(row, 'meta', path), path + '.meta');
  if (role === 'user') {
    const userContent: JsonRecord = objectValue(requiredValue(row, 'content', path), path + '.content');
    if (stringField(userContent, 'type', path + '.content') !== 'text') throw new WireError(path + '.content.type', 'expected text');
    const localKeyValue: string | null | undefined = optionalString(row, 'localKey', path);
    if (localKeyValue === null) throw new WireError(path + '.localKey', 'expected string');
    const localKey: string | null | undefined = localKeyValue;
    const userMessage: LegacyUserMessage = {
      role: 'user', content: { type: 'text', text: stringField(userContent, 'text', path + '.content') },
      localKey, meta
    };
    return userMessage;
  }
  if (role === 'agent') {
    const agentContent: JsonRecord = objectValue(requiredValue(row, 'content', path), path + '.content');
    stringField(agentContent, 'type', path + '.content');
    const agentMessage: MessageContent = {
      role: 'agent', content: agentContent, meta
    };
    return agentMessage;
  }
  const sessionContent: SessionEnvelope = parseEnvelope(requiredValue(row, 'content', path), path + '.content');
  const protocolMessage: MessageContent = { role: 'session', content: sessionContent, meta };
  return protocolMessage;
}

/** Official MessageMetaSchema; additive keys remain untouched in the returned record. */
export function parseMessageMeta(input: JsonValue, path: string = '$'): MessageMeta {
  const row: JsonRecord = objectValue(input, path);
  for (const key of ['expectsAcceptance', 'queuedWhileBusy']) {
    const flag: JsonValue | undefined = own(row, key);
    if (flag !== undefined && typeof flag !== 'boolean') throw new WireError(path + '.' + key, 'expected boolean');
  }
  for (const key of ['sentFrom', 'permissionMode', 'displayText', 'modelProviderId']) optionalString(row, key, path);
  for (const key of ['model', 'fallbackModel', 'customSystemPrompt', 'appendSystemPrompt', 'effort']) optionalString(row, key, path, true);
  for (const key of ['allowedTools', 'disallowedTools']) {
    const list: JsonValue | undefined = own(row, key);
    if (list !== undefined && list !== null) {
      const values: JsonValue[] = arrayValue(list, path + '.' + key);
      for (let i: number = 0; i < values.length; i++) {
        if (typeof values[i] !== 'string') throw new WireError(path + '.' + key + '[' + i + ']', 'expected string');
      }
    }
  }
  return row;
}

/** Validate the documented legacy agent output. Other `type` variants remain valid as raw records. */
export function parseLegacyOutput(input: JsonValue, path: string = '$'): JsonRecord {
  const row: JsonRecord = objectValue(input, path);
  if (own(row, 'type') === 'message') stringField(row, 'message', path, true);
  else if (typeof own(row, 'type') !== 'string') throw new WireError(path + '.type', 'expected string');
  return row;
}

export function parseEncryptedContent(input: JsonValue, path: string = '$'): EncryptedContent {
  const row: JsonRecord = objectValue(input, path);
  if (own(row, 't') !== 'encrypted') throw new WireError(path + '.t', 'expected encrypted');
  return { t: 'encrypted', c: stringField(row, 'c', path) };
}

export function parseMessage(input: JsonValue, path: string = '$'): SessionMessage {
  const row: JsonRecord = objectValue(input, path);
  const localId: string | null | undefined = optionalString(row, 'localId', path, true);
  return {
    id: stringField(row, 'id', path), seq: numberField(row, 'seq', path), localId,
    content: parseEncryptedContent(requiredValue(row, 'content', path), path + '.content'),
    createdAt: numberField(row, 'createdAt', path), updatedAt: numberField(row, 'updatedAt', path)
  };
}

function parseStoredCore(row: JsonRecord, path: string): StoredMessage {
  return {
    id: stringField(row, 'id', path), seq: numberField(row, 'seq', path), localId: optionalString(row, 'localId', path, true),
    createdAt: numberField(row, 'createdAt', path), updatedAt: numberField(row, 'updatedAt', path)
  };
}

export function parseMessagePage(input: JsonValue, path: string = '$'): MessagePage {
  const row: JsonRecord = objectValue(input, path);
  const entries: JsonValue[] = arrayValue(requiredValue(row, 'messages', path), path + '.messages');
  const messages: SessionMessage[] = [];
  for (let i: number = 0; i < entries.length; i++) messages.push(parseMessage(entries[i], path + '.messages[' + i + ']'));
  const hasMore: JsonValue | undefined = own(row, 'hasMore');
  if (hasMore !== undefined && typeof hasMore !== 'boolean') throw new WireError(path + '.hasMore', 'expected boolean');
  return { messages, hasMore: hasMore === true };
}

export function parseStoredMessage(input: JsonValue, path: string = '$'): StoredMessage {
  const row: JsonRecord = objectValue(input, path);
  return parseStoredCore(row, path);
}

export function parseStoredMessages(input: JsonValue, path: string = '$'): StoredMessages {
  const row: JsonRecord = objectValue(input, path);
  const messages: StoredMessage[] = [];
  if (own(row, 'messages') !== undefined) {
    const entries: JsonValue[] = arrayValue(requiredValue(row, 'messages', path), path + '.messages');
    for (let i: number = 0; i < entries.length; i++) messages.push(parseStoredMessage(entries[i], path + '.messages[' + i + ']'));
  }
  return { messages };
}

export function parseSessionMetadata(input: JsonValue, path: string = '$'): SessionMetadata {
  const row: JsonRecord = objectValue(input, path);
  optionalString(row, 'path', path);
  optionalString(row, 'host', path);
  optionalString(row, 'name', path);
  optionalString(row, 'homeDir', path);
  optionalString(row, 'os', path);
  optionalString(row, 'version', path);
  optionalString(row, 'machineId', path);
  optionalString(row, 'claudeSessionId', path);
  optionalString(row, 'codexThreadId', path);
  const other: JsonRecord = emptyRecord<JsonValue | undefined>();
  const otherKeys: string[] = Object.keys(row);
  for (let i: number = 0; i < otherKeys.length; i++) {
    const key: string = otherKeys[i];
    if (key === 'summary') continue;
    writeKey(other, key, own(row, key));
  }
  const summary: JsonRecord | null | undefined = optionalObject(row, 'summary', path);
  if (summary !== undefined && summary !== null) {
    const text: string = stringField(summary, 'text', path + '.summary');
    const updatedAt: number = numberField(summary, 'updatedAt', path + '.summary');
    const value: JsonRecord = emptyRecord<JsonValue | undefined>();
    writeKey(value, 'text', text);
    writeKey(value, 'updatedAt', updatedAt);
    writeKey(other, 'summary', value);
  }
  return other as SessionMetadata;
}

/** Current native SyncApi decodes avatar as an untyped JsonElement: preserve any JSON member. */
export function parseAvatar(input: JsonValue, path: string): JsonValue {
  return validatedJson(input);
}

/** Original typed avatar descriptor helper for metadata producers which use url/path/ref + dimensions. */
export function parseAvatarDescriptor(input: JsonValue, path: string): JsonRecord | null | undefined {
  if (input === null) return null;
  const row: JsonRecord = objectValue(input, path);
  optionalString(row, 'url', path);
  optionalString(row, 'path', path);
  optionalString(row, 'ref', path);
  numberField(row, 'width', path);
  numberField(row, 'height', path);
  return row;
}

/** Parse the nested session record used by by-id reads, new-session updates and new-machine. */
export function parseSession(input: JsonValue, path: string = '$'): ApiSession {
  const row: JsonRecord = objectValue(input, path);
  const agentState: string | null | undefined = optionalString(row, 'agentState', path, true);
  const dataEncryptionKey: string | null = optionalString(row, 'dataEncryptionKey', path, true) ?? null;
  const projectId: string | null = optionalString(row, 'projectId', path, true) ?? null;
  const avatarInput: JsonValue | undefined = own(row, 'avatar');
  const avatarParsed: JsonValue | undefined = avatarInput === undefined ? undefined : parseAvatar(avatarInput, path + '.avatar');
  const avatarRaw: JsonValue | undefined = own(row, 'avatarVersion');
  const avatarVersion: JsonValue | null | undefined = avatarRaw === undefined ? undefined : validatedJson(avatarRaw);
  const session: ApiSession = {
    id: stringField(row, 'id', path), seq: numberField(row, 'seq', path),
    createdAt: numberField(row, 'createdAt', path), updatedAt: numberField(row, 'updatedAt', path),
    active: booleanField(row, 'active', path), activeAt: numberField(row, 'activeAt', path),
    metadata: stringField(row, 'metadata', path), metadataVersion: numberField(row, 'metadataVersion', path),
    agentState, agentStateVersion: numberField(row, 'agentStateVersion', path), dataEncryptionKey, projectId, avatar: avatarParsed, avatarVersion
  };
  return session;
}

export function parseSessionPage(input: JsonValue, path: string = '$'): SessionPage {
  const row: JsonRecord = objectValue(input, path);
  const entries: JsonValue[] = arrayValue(requiredValue(row, 'sessions', path), path + '.sessions');
  const sessions: ApiSession[] = [];
  for (let i: number = 0; i < entries.length; i++) sessions.push(parseSession(entries[i], path + '.sessions[' + i + ']'));
  const hasNext: JsonValue | undefined = own(row, 'hasNext');
  if (hasNext !== undefined && typeof hasNext !== 'boolean') throw new WireError(path + '.hasNext', 'expected boolean');
  return { sessions, nextCursor: optionalString(row, 'nextCursor', path, true), hasNext: hasNext === true };
}

/** Preserve absent, explicit null and populated update-session fields. */
export function parseUpdateSession(row: JsonRecord, path: string): UpdateSession {
  const id: string = stringField(row, 'id', path);
  const metadata: JsonRecord | null | undefined = optionalObject(row, 'metadata', path, true);
  const agentState: JsonRecord | null | undefined = optionalObject(row, 'agentState', path, true);
  const projectId: string | null | undefined = optionalString(row, 'projectId', path, true);
  const avatarValue: JsonValue | undefined = own(row, 'avatar');
  const avatarParsed: JsonValue | undefined = avatarValue === undefined ? undefined : parseAvatar(avatarValue, path + '.avatar');
  const avatarVersion: number | undefined = optionalNumber(row, 'avatarVersion', path);
  let versionedMetadata: VersionedEncryptedValue | null | undefined = undefined;
  if (metadata === null) versionedMetadata = null;
  else if (metadata !== undefined) versionedMetadata = { version: numberField(metadata, 'version', path + '.metadata'), value: stringField(metadata, 'value', path + '.metadata') };
  let versionedState: VersionedNullableEncryptedValue | null | undefined = undefined;
  if (agentState === null) versionedState = null;
  else if (agentState !== undefined) {
    const stateValue: string | null | undefined = optionalString(agentState, 'value', path + '.agentState', true);
    if (stateValue === undefined) throw new WireError(path + '.agentState.value', 'expected string or null');
    versionedState = { version: numberField(agentState, 'version', path + '.agentState'), value: stateValue };
  }
  const update: UpdateSession = { t: 'update-session', id, metadata: versionedMetadata, agentState: versionedState, projectId, avatarVersion, avatar: avatarParsed };
  return omitUndefined(update);
}
