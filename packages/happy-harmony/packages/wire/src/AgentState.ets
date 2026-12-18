import { AgentCommunication, AgentQuestion, AgentQuestionAnswer, AgentQuestionOption, AgentState, CompletedAgentCommunication, CompletedPermissionRequest, JsonRecord, JsonValue, PermissionDecision, PermissionRequest } from './Types';
import { arrayValue, enumField, objectValue, optionalNumber, optionalObject, optionalString, optionalStrings, own, requiredValue, stringField } from './Json';
import { emptyRecord, writeKey } from './JsonObject';

function records<T>(input: JsonValue | undefined, path: string, read: (row: JsonRecord, path: string) => T | null): Record<string, T> {
  const result: Record<string, T> = emptyRecord<T>();
  if (input === undefined || input === null) return result;
  if (Array.isArray(input) || typeof input !== 'object') return result;
  const root: JsonRecord = input as JsonRecord;
  const keys: string[] = Object.keys(root);
  for (let i: number = 0; i < keys.length; i++) {
    const key: string = keys[i];
    if (key === '__proto__' || key === 'constructor' || key === 'prototype') continue;
    const value: JsonValue = requiredValue(root, key, path);
    if (Array.isArray(value) || value === null || typeof value !== 'object') continue;
    try {
      const resultValue: T | null = read(value as JsonRecord, path + '.' + key);
      if (resultValue !== null) {
        writeKey(result, key, resultValue);
      }
    } catch (_) {
      // Current native clients accept each state entry independently.
    }
  }
  return result;
}

function questions(input: JsonRecord, path: string): AgentQuestion[] | null {
  const form: JsonRecord | null | undefined = optionalObject(input, 'form', path);
  if (form === undefined || form === null) return null;
  const raw: JsonValue | undefined = own(form, 'questions');
  const values: JsonValue[] = raw === undefined ? [] : arrayValue(raw, path + '.form.questions');
  const result: AgentQuestion[] = [];
  for (let i: number = 0; i < values.length; i++) {
    const row = objectValue(values[i], path + '.question');
    const questionPath: string = path + '.question';
    const optionRaw: JsonValue | undefined = own(row, 'options');
    const optionValues: JsonValue[] = optionRaw === undefined ? [] : arrayValue(optionRaw, questionPath + '.options');
    const options: AgentQuestionOption[] = [];
    for (let j: number = 0; j < optionValues.length; j++) {
      const option: JsonRecord = objectValue(optionValues[j], questionPath + '.options');
      const description: string | undefined = optionalString(option, 'description', questionPath + '.options') ?? undefined;
      options.push({ label: stringField(option, 'label', questionPath + '.options'), description });
    }
    const multiSelect: JsonValue | undefined = own(row, 'multiSelect');
    if (multiSelect !== undefined && multiSelect !== null && typeof multiSelect !== 'boolean') throw new Error('invalid multiSelect');
    const allowCustom: JsonValue | undefined = own(row, 'allowCustom');
    if (allowCustom !== undefined && allowCustom !== null && typeof allowCustom !== 'boolean') throw new Error('invalid allowCustom');
    const required: JsonValue | undefined = own(row, 'required');
    if (required !== undefined && required !== null && typeof required !== 'boolean') throw new Error('invalid required');
    result.push({ id: stringField(row, 'id', questionPath), header: stringField(row, 'header', questionPath), question: stringField(row, 'question', questionPath), options, multiSelect: multiSelect === true, allowCustom: allowCustom === true || allowCustom === false ? allowCustom : undefined, required: required === true || required === false ? required : undefined });
  }
  return result;
}

function communication(row: JsonRecord, path: string): AgentCommunication {
  const form: AgentQuestion[] | null = questions(row, path);
  const base: AgentCommunication = { kind: stringField(row, 'kind', path), createdAt: optionalNumber(row, 'createdAt', path), toolUseId: optionalString(row, 'toolUseId', path) ?? undefined, title: optionalString(row, 'title', path) ?? undefined };
  if (form === null) return base;
  const withForm: AgentCommunication = { kind: base.kind, createdAt: base.createdAt, toolUseId: base.toolUseId, title: base.title, form: { questions: form } };
  return withForm;
}

function request(row: JsonRecord, path: string): PermissionRequest {
  const createdAt: JsonValue | undefined = own(row, 'createdAt');
  const toolUseId: JsonValue | undefined = own(row, 'toolUseId');
  return {
    tool: stringField(row, 'tool', path), arguments: own(row, 'arguments'),
    createdAt: typeof createdAt === 'number' ? Math.trunc(createdAt) : undefined,
    toolUseId: typeof toolUseId === 'string' ? toolUseId : undefined
  };
}

function readDecision(value: JsonValue | undefined): PermissionDecision | undefined {
  if (value === 'approved' || value === 'approved_for_session' || value === 'denied' || value === 'abort') return value;
  return undefined;
}

function completedRequest(row: JsonRecord, path: string): CompletedPermissionRequest | null {
  const status: JsonValue | undefined = own(row, 'status');
  if (status !== 'approved' && status !== 'denied' && status !== 'canceled') return null;
  const requestValue: PermissionRequest = request(row, path);
  const completedAt: JsonValue | undefined = own(row, 'completedAt');
  const reason: JsonValue | undefined = own(row, 'reason');
  const mode: JsonValue | undefined = own(row, 'mode');
  return {
    tool: requestValue.tool, arguments: requestValue.arguments, createdAt: requestValue.createdAt,
    toolUseId: requestValue.toolUseId, status, completedAt: typeof completedAt === 'number' ? Math.trunc(completedAt) : undefined,
    reason: typeof reason === 'string' ? reason : undefined, mode: typeof mode === 'string' ? mode : undefined,
    allowedTools: resolvedAllowedTools(row), decision: readDecision(own(row, 'decision'))
  };
}

function completedCommunication(row: JsonRecord, path: string): CompletedAgentCommunication | null {
  const status: string = enumField(row, 'status', path, ['answered', 'cancelled']);
  const base: AgentCommunication = communication(row, path);
  const completedAt: number | undefined = optionalNumber(row, 'completedAt', path);
  const answers: JsonRecord | null | undefined = optionalObject(row, 'answers', path);
  let parsedAnswers: Record<string, AgentQuestionAnswer> | undefined = undefined;
  if (answers !== undefined && answers !== null) {
    parsedAnswers = emptyRecord<AgentQuestionAnswer>();
    const keys: string[] = Object.keys(answers);
    for (let i: number = 0; i < keys.length; i++) {
      const answer: JsonValue | undefined = own(answers, keys[i]);
      if (Array.isArray(answer) || typeof answer !== 'object' || answer === null) continue;
      try {
        const options: string[] | null | undefined = optionalStrings(answer as JsonRecord, 'options', path + '.answers', true);
        if (options === null) continue;
        const custom: string | undefined = optionalString(answer as JsonRecord, 'custom', path + '.answers') ?? undefined;
        const parsed: AgentQuestionAnswer = { options: options === undefined ? [] : options, custom };
        writeKey(parsedAnswers, keys[i], parsed);
      } catch (_) {
        // Preserve the rest of the answers if another malformed answer is encountered.
      }
    }
  }
  if (status === 'answered') return { kind: base.kind, createdAt: base.createdAt, toolUseId: base.toolUseId, title: base.title, form: base.form, status: 'answered', completedAt, answers: parsedAnswers };
  return { kind: base.kind, createdAt: base.createdAt, toolUseId: base.toolUseId, title: base.title, form: base.form, status: 'cancelled', completedAt, answers: parsedAnswers };
}

function readGrant(row: JsonRecord, key: string, path: string): string[] | undefined {
  try {
    return optionalStrings(row, key, path, true) ?? undefined;
  } catch (_) {
    return undefined;
  }
}

/** Android prefers a valid `allowedTools`, even [], then falls back to `allowTools`. */
export function resolvedAllowedTools(row: JsonRecord, path: string = '$'): string[] | undefined {
  return readGrant(row, 'allowedTools', path) ?? readGrant(row, 'allowTools', path);
}

export function legacyCommunications(input: JsonValue | undefined, path: string = '$'): Record<string, AgentCommunication> {
  return records(input, path, communication);
}

export function legacyCompletedCommunications(input: JsonValue | undefined, path: string = '$'): Record<string, CompletedAgentCommunication> {
  return records(input, path, completedCommunication);
}

export function parseAgentState(input: JsonValue, path: string = '$'): AgentState {
  const root: JsonRecord = objectValue(input, path);
  const requests: JsonValue | undefined = own(root, 'requests');
  const completedRequests: JsonValue | undefined = own(root, 'completedRequests');
  const communications: JsonValue | undefined = own(root, 'communications');
  const completedCommunications: JsonValue | undefined = own(root, 'completedCommunications');
  return {
    controlledByUser: own(root, 'controlledByUser') === true,
    requests: records(requests, path + '.requests', request),
    completedRequests: records(completedRequests, path + '.completedRequests', completedRequest),
    communications: legacyCommunications(communications, path + '.communications'),
    completedCommunications: legacyCompletedCommunications(completedCommunications, path + '.completedCommunications')
  };
}
