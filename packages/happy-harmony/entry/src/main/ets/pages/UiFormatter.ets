// Read-only chat projection of the session protocol and Happy CLI records.
import { JsonRecord, JsonValue, parseJson } from '@happy/wire';
import { OutboxView, SessionSummary } from '../service/AppServices';
import { ActivityView, ChatMessage } from '../service/NativeAccountAccess';
import { UiChatItem, UiMarkdownLine, UiMarkdownRun, UiSessionRow } from './UiModel';
import { FormatAge, Translate } from './UiLocalization';

export function oneLine(text: string, maxChars: number): string {
  const clean: string = text.replace(/\s+/g, ' ').trim();
  return clean.length > maxChars ? clean.substring(0, maxChars - 1) + '…' : clean;
}

// ForEach needs a render revision without placing private text in a component ID.
export function textRevision(text: string): number {
  let value: number = 0;
  for (let i: number = 0; i < text.length; i++) value = (Math.imul(value, 31) + text.charCodeAt(i)) | 0;
  return value;
}

export function fileSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes < 0) return '—';
  if (bytes < 1024) return bytes.toString() + ' B';
  if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + ' KB';
  return (bytes / 1024 / 1024).toFixed(1) + ' MB';
}

export function connectionLabel(connection: string, t: Translate): string {
  if (connection === 'connected') return t('connection_connected');
  if (connection === 'connecting') return t('connection_connecting');
  if (connection === 'reconnecting') return t('connection_reconnecting');
  return t('connection_disconnected');
}

// Service error strings are identifiers; never echo a raw response or exception into the UI.
export function errorLabel(code: string, fallback: string, t: Translate): string {
  switch (code) {
    case '': return fallback;
    case 'invalid_server': return t('error_invalid_server');
    case 'not_happy_server': return t('error_not_happy_server');
    case 'server_unreachable':
    case 'network_unavailable': return t('error_network');
    case 'login_required':
    case 'invalid_token': return t('error_login_required');
    case 'authentication_failed': return t('error_auth');
    case 'invalid_secret':
    case 'invalid_secret_key':
    case 'secret_length':
    case 'invalid_length':
    case 'invalid_base32':
    case 'invalid_base64': return t('error_invalid_secret');
    case 'invalid_link':
    case 'terminal_not_found': return t('error_invalid_terminal');
    case 'rpc_timeout': return t('error_rpc_timeout');
    case 'rpc_refused':
    case 'rpc_failed': return t('error_rpc_failed');
    case 'session_not_found': return t('error_session_missing');
    case 'session_key_required':
    case 'decrypt_failed': return t('error_decrypt');
    case 'rate_limited': return t('error_rate_limited');
    case 'not_initialized':
    case 'server_not_configured': return t('error_service_not_ready');
    case 'secure_storage_unavailable':
    case 'invalid_credentials': return t('error_secure_storage');
    default: return fallback;
  }
}

export function outboxLabel(state: string, t: Translate): string {
  switch (state) {
    case 'queued': return t('outbox_queued');
    case 'sending': return t('outbox_sending');
    case 'sent': return t('outbox_sent');
    case 'failed': return t('outbox_failed');
    default: return t('outbox_sync_pending');
  }
}

export function sessionRows(sessions: SessionSummary[], activities: ActivityView[], now: number,
  t: Translate, age: FormatAge): UiSessionRow[] {
  const activityById: Map<string, ActivityView> = new Map();
  for (const activity of activities) activityById.set(activity.id, activity);
  return sessions.map((session: SessionSummary): UiSessionRow => {
    const activity: ActivityView | undefined = activityById.get(session.id);
    const archived: boolean = session.archived === true;
    const active: boolean = !archived && (activity?.active ?? session.active);
    const thinking: boolean = active && activity?.thinking === true;
    const time: string = age(session.updatedAt, now);
    const name: string = session.title.length > 0 && session.title !== session.id ? session.title : t('session_untitled');
    const path: string = session.path ?? '';
    const homeDir: string = session.homeDir ?? '';
    const machineId: string = session.machineId ?? '';
    const harness: string = session.harness ?? '';
    const createdAt: number = session.createdAt ?? 0;
    return {
      id: session.id, key: session.id + ':' + textRevision(JSON.stringify([
        name, session.summary, session.host, time, active, thinking, archived, path, homeDir, machineId, harness,
        createdAt, session.updatedAt
      ])),
      name, preview: oneLine(session.summary, 120), host: session.host, time, active, thinking, archived,
      path, homeDir, machineId, createdAt, updatedAt: session.updatedAt, harness
    };
  });
}

export function activeFilter(items: UiSessionRow[], onlyActive: boolean): UiSessionRow[] {
  if (!onlyActive) return items;
  const out: UiSessionRow[] = [];
  for (let i: number = 0; i < items.length; i++) {
    if (items[i].active) out.push(items[i]);
  }
  return out;
}

function record(value: JsonValue | undefined): JsonRecord {
  if (value !== null && value !== undefined && typeof value === 'object' && !Array.isArray(value)) {
    return value as JsonRecord;
  }
  return {};
}

function field(row: JsonRecord, key: string): string {
  const value: JsonValue | undefined = row[key];
  return typeof value === 'string' ? value : '';
}

function optionalString(value: JsonValue | undefined): boolean {
  return value === undefined || value === null || typeof value === 'string';
}

function validSessionHeader(envelope: JsonRecord): boolean {
  const sender: string = field(envelope, 'role');
  const time: JsonValue | undefined = envelope['time'];
  const subagent: JsonValue | undefined = envelope['subagent'];
  return (sender === 'agent' || sender === 'user') && typeof envelope['id'] === 'string' &&
    typeof time === 'number' && Number.isFinite(time) && optionalString(envelope['turn']) &&
    (subagent === undefined || subagent === null || typeof subagent === 'string' && /^[a-z][a-z0-9]{1,31}$/.test(subagent));
}

function toolTitle(ev: JsonRecord, t: Translate): string {
  const title: string = field(ev, 'title');
  if (title.trim().length > 0) return title;
  const name: string = field(ev, 'name');
  // Use Android's category labels for common tools without a provider title.
  switch (name) {
    case 'Bash': case 'CodexBash': case 'GeminiBash': case 'shell': case 'execute': case 'exec_command':
    case 'run_terminal_command': return t('tool_group_ran');
    case 'Edit': case 'MultiEdit': case 'Write': case 'CodexPatch': case 'GeminiPatch': case 'edit':
    case 'NotebookEdit': case 'apply_patch': case 'search_replace': return t('tool_group_edited');
    case 'Read': case 'read': case 'NotebookRead': case 'LS': case 'read_file': case 'view_image': return t('tool_group_read');
    case 'Grep': case 'Glob': case 'grep': case 'search': case 'WebSearch': case 'list_dir': return t('tool_group_searched');
    case 'WebFetch': return t('tool_group_fetched');
    case 'Task': case 'Agent': return t('tool_group_ran_task');
    default: return name.trim().length > 0 ? name : t('tool_generic');
  }
}

// Match Android PermissionOptions: Claude uses an allowTools identifier,
// while Codex consumes the per-session decision directly. Never turn a
// Bash command into the CLI's broader `Bash(prefix:*)` wildcard.
export function sessionGrant(tool: string, args: string): string[] {
  if (tool.length === 0 || tool.startsWith('Codex')) return [];
  if (tool === 'Bash') {
    try {
      const command: string = field(record(parseJson(args)), 'command');
      if (command.length > 0 && !command.endsWith(':*') && !/[\r\n]/.test(command)) return ['Bash(' + command + ')'];
    } catch (_e) { /* A missing or malformed command does not broaden approval. */ }
    return [];
  }
  if (tool.startsWith('Bash(')) return [];
  return [tool];
}

function safeLink(url: string): boolean {
  return /^https?:\/\/[A-Za-z0-9][^\s\\]*$/i.test(url) && !/^[^/]+\/\/[^/?#]*@/.test(url);
}

function inlineRuns(line: string): UiMarkdownRun[] {
  const runs: UiMarkdownRun[] = [];
  const spans: RegExp = /`([^`]+)`|\*\*([^*]+)\*\*|\[([^\]]+)\]\(([^()\s]+)\)/g;
  let at: number = 0;
  let match: RegExpExecArray | null = spans.exec(line);
  while (match !== null) {
    if (match.index > at) runs.push({ kind: 'text', text: line.substring(at, match.index), link: '' });
    if (match[1] !== undefined) runs.push({ kind: 'code', text: match[1], link: '' });
    else if (match[2] !== undefined) runs.push({ kind: 'bold', text: match[2], link: '' });
    else if (safeLink(match[4])) runs.push({ kind: 'link', text: match[3], link: match[4] });
    else runs.push({ kind: 'text', text: match[3], link: '' });
    at = spans.lastIndex;
    match = spans.exec(line);
  }
  if (at < line.length || runs.length === 0) runs.push({ kind: 'text', text: line.substring(at), link: '' });
  return runs;
}

export function markdownLines(text: string): UiMarkdownLine[] {
  const rows: UiMarkdownLine[] = [];
  let inCode: boolean = false;
  let code: string[] = [];
  for (let line of text.split(/\r?\n/)) {
    if ((!inCode && /^\s*```[^`]*$/.test(line)) || (inCode && /^\s*```\s*$/.test(line))) {
      if (inCode) {
        rows.push({ kind: 'code', runs: [{ kind: 'code', text: code.join('\n'), link: '' }] });
        code = [];
      }
      inCode = !inCode;
    } else if (inCode) {
      code.push(line);
    } else {
      const heading: boolean = /^#{1,6}\s/.test(line);
      if (heading) line = line.replace(/^#{1,6}\s+/, '');
      else line = line.replace(/^\s*[-+*]\s+/, '• ');
      rows.push({ kind: heading ? 'heading' : 'text', runs: inlineRuns(line) });
    }
  }
  if (inCode && code.length > 0) rows.push({ kind: 'code', runs: [{ kind: 'code', text: code.join('\n'), link: '' }] });
  return rows;
}

function view(id: string, localId: string, seq: number, sender: string, kind: string, title: string,
  text: string, status: string = '', call: string = '', picture: boolean = false): UiChatItem {
  const rich: boolean = kind === 'text' && sender === 'agent' || kind === 'thinking' || kind === 'service' ||
    kind === 'tool';
  return {
    id, localId, key: id + ':' + textRevision(JSON.stringify([sender, kind, title, text, status, picture])),
    seq, sender, kind, title, text, status, call, picture, lines: rich && text.length > 0 ? markdownLines(text) : []
  };
}

// A null projection is a recognized control record with no standalone chat row.
export function messageView(row: ChatMessage, t: Translate): UiChatItem | null {
  const id: string = row.id;
  const local: string = row.localId;
  const seq: number = row.seq;
  if (row.plain.length === 0) return view(id, local, seq, '', 'notice', '', t('message_unreadable'));
  try {
    const root: JsonRecord = record(parseJson(row.plain));
    const content: JsonRecord = record(root['content']);
    const role: string = field(root, 'role');
    const kind: string = field(content, 'type');
    if (role === 'session' || role === 'agent' && kind === 'session') {
      const envelope: JsonRecord = kind === 'session' ? record(content['data']) : content;
      const ev: JsonRecord = record(envelope['ev']);
      const sender: string = field(envelope, 'role');
      const callId: string = field(ev, 'call');
      const call: string = callId.length > 0 ? JSON.stringify([field(envelope, 'turn'), field(envelope, 'subagent'), callId]) : '';
      if (!validSessionHeader(envelope)) return view(id, local, seq, '', 'notice', '', t('message_unsupported'));
      const inTurn: boolean = sender !== 'agent' || typeof envelope['turn'] === 'string';
      switch (field(ev, 't')) {
        case 'text':
          if (inTurn && typeof ev['text'] === 'string' &&
            (ev['thinking'] === undefined || ev['thinking'] === null || typeof ev['thinking'] === 'boolean')) {
            return view(id, local, seq, sender, ev['thinking'] === true ? 'thinking' : 'text', '', field(ev, 'text'));
          }
          break;
        case 'service': {
          if (sender !== 'agent' || typeof ev['text'] !== 'string') break;
          const text: string = field(ev, 'text');
          if (text.trim().length === 0 && envelope['usage'] !== undefined && envelope['usage'] !== null) {
            const usage: JsonRecord = record(envelope['usage']);
            if (typeof usage['input_tokens'] === 'number' && typeof usage['output_tokens'] === 'number') return null;
            break;
          }
          if (inTurn) return view(id, local, seq, sender, 'service', t('message_service'), text);
          break;
        }
        case 'tool-call-start':
          if (inTurn && call.length > 0 && optionalString(ev['title']) && optionalString(ev['name']) &&
            optionalString(ev['description'])) {
            return view(id, local, seq, sender, 'tool', toolTitle(ev, t), field(ev, 'description'), t('tool_running'), call);
          }
          break;
        case 'tool-call-end':
          if (inTurn && call.length > 0 && optionalString(ev['result']) &&
            (ev['isError'] === undefined || ev['isError'] === null || typeof ev['isError'] === 'boolean')) {
            return view(id, local, seq, sender, 'tool-end', '', '', '', call);
          }
          break;
        case 'file': {
          if (!inTurn) break;
          const description: string = t('file_size', fileSize(typeof ev['size'] === 'number' ? ev['size'] as number : -1));
          const picture: boolean = (ev['image'] !== undefined && ev['image'] !== null) || /^image\//.test(field(ev, 'mimeType'));
          const title: string = t(picture ? 'file_image' : 'file_attachment', field(ev, 'name') || t('file_untitled'));
          return view(id, local, seq, sender, 'file', title, description, '', '', picture && kind === 'session');
        }
        case 'turn-start':
          if (inTurn) return null;
          break;
        case 'turn-end': {
          const status: string = field(ev, 'status');
          if (inTurn && (status === 'completed' || status === 'failed' || status === 'cancelled')) return null;
          break;
        }
        case 'start':
          if (inTurn && sender === 'agent' && optionalString(ev['title'])) return null;
          break;
        case 'stop':
          if (inTurn && sender === 'agent') return null;
          break;
        case 'user-message-accepted':
          if (typeof ev['ref'] === 'string' && typeof ev['id'] === 'string' && typeof ev['runId'] === 'string') return null;
          break;
        case 'user-message-rejected':
          if (typeof ev['ref'] === 'string' && typeof ev['reason'] === 'string') return null;
          break;
      }
    } else if (role === 'user' && kind === 'text') {
      return view(id, local, seq, role, 'text', '', field(record(root['meta']), 'displayText') || field(content, 'text'));
    } else if (role === 'agent') {
      if (kind === 'text') return view(id, local, seq, role, 'text', '', field(content, 'text'));
      const data: JsonRecord = record(content['data']);
      if (kind === 'output') {
        if (field(data, 'type') === 'message' && typeof data['message'] === 'string') {
          return view(id, local, seq, role, 'text', '', field(data, 'message'));
        }
      } else if (kind === 'event' && typeof content['id'] === 'string') {
        const mode: string = field(data, 'mode');
        switch (field(data, 'type')) {
          case 'switch':
            if (mode === 'local' || mode === 'remote') {
              return view(id, local, seq, role, 'notice', '', t('message_switched_to_mode', mode));
            }
            break;
          case 'message':
            if (typeof data['message'] === 'string') {
              const text: string = field(data, 'message');
              // Android treats the exact legacy turn-start sentinel as a control.
              if (text === 'Turn started') return null;
              return view(id, local, seq, role, 'notice', '', text);
            }
            break;
          case 'ready': return null;
          case 'permission-mode-changed':
            if (mode === 'default' || mode === 'acceptEdits' || mode === 'bypassPermissions' || mode === 'plan') return null;
            break;
          case 'user-message-accepted':
            if (typeof data['ref'] === 'string') return null;
            break;
          case 'user-message-rejected':
            if (typeof data['ref'] === 'string' && typeof data['reason'] === 'string') return null;
            break;
        }
      } else if (kind === 'acp' && field(content, 'provider') === 'gemini') {
        switch (field(data, 'type')) {
          case 'task_started': case 'task_complete': case 'turn_aborted':
            if (typeof data['id'] === 'string') return null;
            break;
          case 'token_count': case 'token-count':
            if (data['id'] === undefined || typeof data['id'] === 'string') return null;
            break;
        }
      }
    }
  } catch (_e) {
    return view(id, local, seq, '', 'notice', '', t('message_unsupported'));
  }
  return view(id, local, seq, '', 'notice', '', t('message_unsupported'));
}

// Messages come from a fresh snapshot; deletion and resolved outbox rows must not linger.
// Only the server-provided localId confirms an outbox row. Text is not an identity.
export function chatRows(messages: ChatMessage[], outbox: OutboxView[], sessionId: string, t: Translate): UiChatItem[] {
  const entries: ChatMessage[] = messages.slice().sort((a: ChatMessage, b: ChatMessage): number =>
    a.seq - b.seq || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  const echoed: Set<string> = new Set();
  const started: Map<string, number> = new Map();
  const result: UiChatItem[] = [];
  for (const row of entries) {
    if (row.localId.length > 0) echoed.add(row.localId);
    const entry: UiChatItem | null = messageView(row, t);
    if (entry === null) continue;
    if (entry.kind === 'tool' && entry.call.length > 0) {
      started.set(entry.call, result.length);
    } else if (entry.kind === 'tool-end') {
      const index: number | undefined = started.get(entry.call);
      if (index !== undefined) {
        const start: UiChatItem = result[index];
        result[index] = {
          id: start.id, key: start.key + ':done', localId: start.localId, seq: start.seq, sender: start.sender,
          kind: start.kind, title: start.title, text: start.text, lines: start.lines, status: t('tool_finished'), call: start.call
        };
        started.delete(entry.call);
      }
      continue;
    }
    result.push(entry);
  }
  for (const item of outbox) {
    if (item.sessionId !== sessionId || echoed.has(item.localId)) continue;
    let text: string = t('message_unreadable');
    try {
      const content: JsonRecord = record(record(parseJson(item.text))['content']);
      if (typeof content['text'] === 'string') text = field(content, 'text');
    } catch (_e) { /* Keep unreadable outbox entries available for retry or discard. */ }
    result.push(view('local:' + item.localId, item.localId, 0, 'user', 'outbox', '', text, item.state));
  }
  return result;
}
