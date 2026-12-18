// Structured questions emitted by the Happy CLI relay's Claude permission handler.
import { JsonRecord, JsonValue, PermissionRpcParams, own, permissionParams, writeJsonKey } from '@happy/wire';

export interface RelayQuestionOption { readonly label: string; readonly description: string }
export interface RelayQuestionPrompt {
  readonly id: string;
  readonly header: string;
  readonly question: string;
  readonly multiSelect: boolean;
  readonly options: RelayQuestionOption[];
}
export interface RelayQuestionForm {
  readonly id: string;
  readonly sessionId: string;
  readonly toolUseId: string;
  readonly kind: 'AskUserQuestion';
  readonly questions: RelayQuestionPrompt[];
  readonly createdAt: number;
  readonly accountEpoch: number;
}
export interface RelayQuestionAnswer { readonly questionId: string; readonly options: string[] }

export const RELAY_QUESTION_TOOL: string = 'AskUserQuestion';

function record(value: JsonValue | undefined): JsonRecord | null {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value) ? value as JsonRecord : null;
}

function readForm(request: JsonRecord, id: string, sessionId: string, accountEpoch: number): RelayQuestionForm | null {
  const args: JsonRecord | null = record(own(request, 'arguments'));
  const raw: JsonValue | undefined = args === null ? undefined : own(args, 'questions');
  if (!Array.isArray(raw) || raw.length === 0) return null;
  const questions: RelayQuestionPrompt[] = [];
  const texts: Set<string> = new Set<string>();
  for (const item of raw as JsonValue[]) {
    const row: JsonRecord | null = record(item);
    if (row === null) return null;
    const question: JsonValue | undefined = own(row, 'question');
    const header: JsonValue | undefined = own(row, 'header');
    const multiSelect: JsonValue | undefined = own(row, 'multiSelect');
    const choices: JsonValue | undefined = own(row, 'options');
    // The provider keys answers by exact prompt text, so duplicate keys cannot be answered independently.
    if (typeof question !== 'string' || question.trim().length === 0 || texts.has(question) ||
      question === '__proto__' || question === 'constructor' || question === 'prototype' ||
      !Array.isArray(choices) || choices.length === 0) return null;
    const options: RelayQuestionOption[] = [];
    const labels: Set<string> = new Set<string>();
    for (const choice of choices as JsonValue[]) {
      const option: JsonRecord | null = record(choice);
      if (option === null) return null;
      const label: JsonValue | undefined = own(option, 'label');
      const description: JsonValue | undefined = own(option, 'description');
      if (typeof label !== 'string' || label.trim().length === 0 || labels.has(label)) return null;
      labels.add(label);
      options.push({ label, description: typeof description === 'string' ? description : '' });
    }
    texts.add(question);
    questions.push({ id: 'question-' + questions.length, header: typeof header === 'string' ? header : '',
      question, multiSelect: multiSelect === true, options });
  }
  const toolUseId: JsonValue | undefined = own(request, 'toolUseId');
  const createdAt: JsonValue | undefined = own(request, 'createdAt');
  return { id, sessionId, toolUseId: typeof toolUseId === 'string' && toolUseId.length > 0 ? toolUseId : id,
    kind: 'AskUserQuestion', questions, createdAt: typeof createdAt === 'number' ? createdAt : 0, accountEpoch };
}

/** Pending state is authoritative; a transcript tool name alone cannot authorize an answer. */
export function relayQuestionForm(state: JsonRecord | null, sessionId: string, accountEpoch: number, id: string): RelayQuestionForm | null {
  if (state === null || id.length === 0) return null;
  const requests: JsonRecord | null = record(own(state, 'requests'));
  const completed: JsonRecord | null = record(own(state, 'completedRequests'));
  if (requests === null || (completed !== null && own(completed, id) !== undefined)) return null;
  const request: JsonRecord | null = record(own(requests, id));
  if (request === null || own(request, 'tool') !== RELAY_QUESTION_TOOL) return null;
  return readForm(request, id, sessionId, accountEpoch);
}

export function selectRelayQuestions(state: JsonRecord | null, sessionId: string, accountEpoch: number): RelayQuestionForm[] {
  const forms: RelayQuestionForm[] = [];
  const requests: JsonRecord | null = state === null ? null : record(own(state, 'requests'));
  if (requests !== null) for (const id of Object.keys(requests)) {
    const form: RelayQuestionForm | null = relayQuestionForm(state, sessionId, accountEpoch, id);
    if (form !== null) forms.push(form);
  }
  return forms.sort((a: RelayQuestionForm, b: RelayQuestionForm): number => a.createdAt - b.createdAt);
}

export function sameRelayQuestion(a: RelayQuestionForm, b: RelayQuestionForm): boolean {
  return a.id === b.id && a.sessionId === b.sessionId && a.accountEpoch === b.accountEpoch &&
    a.toolUseId === b.toolUseId && a.createdAt === b.createdAt && a.kind === b.kind &&
    JSON.stringify(a.questions) === JSON.stringify(b.questions);
}

/** Android's AskUserQuestion payload: exact question text → selected labels, joined by ", " in option order. */
export function relayQuestionPermission(form: RelayQuestionForm, answers: RelayQuestionAnswer[]): PermissionRpcParams {
  const selected: Map<string, string[]> = new Map<string, string[]>();
  for (const answer of answers) {
    if (selected.has(answer.questionId)) throw new Error('invalid_question_answer');
    selected.set(answer.questionId, answer.options);
  }
  if (selected.size !== form.questions.length) throw new Error('invalid_question_answer');
  const provider: JsonRecord = {};
  for (const prompt of form.questions) {
    const labels: string[] | undefined = selected.get(prompt.id);
    if (labels === undefined || labels.length === 0 || (!prompt.multiSelect && labels.length !== 1)) {
      throw new Error('invalid_question_answer');
    }
    const unique: Set<string> = new Set<string>(labels);
    const ordered: string[] = prompt.options.map((option: RelayQuestionOption): string => option.label)
      .filter((label: string): boolean => unique.has(label));
    if (unique.size !== labels.length || ordered.length !== labels.length) throw new Error('invalid_question_answer');
    writeJsonKey(provider, prompt.question, ordered.join(', '));
  }
  const updatedInput: JsonRecord = { answers: provider };
  return permissionParams(form.id, true, undefined, undefined, 'approved', updatedInput);
}
