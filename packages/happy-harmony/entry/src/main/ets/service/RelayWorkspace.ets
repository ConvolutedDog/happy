import { bool, decodeBase64, isRecord, num, property, str } from './host';
import { AppJson } from './PortableCrypto';

export interface RelayFileEntry {
  name: string;
  kind: string;
  size: number;
}

export interface RelayFileView {
  kind: 'text' | 'image' | 'binary';
  value: string;
}

export interface RelayChange {
  path: string;
  previous: string;
  status: string;
}

export interface RelayGitStatus {
  branch: string;
  files: RelayChange[];
}

const PreviewLimit: number = 1024 * 1024;
const BinaryPreviewLimit: number = 4 * PreviewLimit;
export const WorkspaceGitStatus: string =
  'git -c core.fsmonitor=false status --porcelain=v2 --branch --untracked-files=all -z';
const WorkspaceGitDiffBase: string =
  'git --literal-pathspecs -c core.fsmonitor=false --no-pager diff --no-ext-diff --no-textconv --no-color';
export const WorkspaceGitDiff: string = WorkspaceGitDiffBase + ' HEAD --';

function workspaceGitPath(path: string, windows: boolean): string {
  if (workspaceRelativePath(path, windows) === '.') throw new Error('workspace_path_invalid');
  if (!windows) return "'" + path.replace(/'/g, "'\\''") + "'";
  // The released CLI runs this handler through cmd.exe on Windows. Do not send names
  // with expansion characters through it; the unfiltered, fixed command still works.
  if (/[%!^"&|<>\u0000-\u001f]/.test(path)) throw new Error('workspace_git_path_unsupported');
  return '"' + path + '"';
}

export function workspaceGitDiffCommand(change: RelayChange | null, windows: boolean, unborn: boolean = false): string {
  const command: string = unborn ? WorkspaceGitDiffBase + ' --cached --' : WorkspaceGitDiff;
  if (change === null) return command;
  const name: string = workspaceGitPath(change.path, windows);
  return command + (change.previous.length > 0 ? ' ' + workspaceGitPath(change.previous, windows) : '') + ' ' + name;
}

export interface RelayDiffRow {
  index: number;
  text: string;
  kind: 'add' | 'remove' | 'context' | 'header';
}

export function workspaceDiffRows(patch: string, untracked: boolean): RelayDiffRow[] {
  const lines: string[] = patch.split('\n');
  if (lines[lines.length - 1] === '') lines.pop();
  let inHunk: boolean = false;
  return lines.map((line: string, index: number): RelayDiffRow => {
    if (untracked) return { index, text: '+' + line, kind: 'add' };
    if (line.startsWith('diff --git ')) {
      inHunk = false;
      return { index, text: line, kind: 'header' };
    }
    if (line.startsWith('@@')) {
      inHunk = true;
      return { index, text: line, kind: 'header' };
    }
    if (!inHunk && (line.startsWith('+++ ') || line.startsWith('--- '))) return { index, text: line, kind: 'header' };
    return { index, text: line, kind: line.startsWith('+') ? 'add' : line.startsWith('-') ? 'remove' : 'context' };
  });
}

export function windowsWorkspace(path: string): boolean {
  return /^[a-zA-Z]:[\\/]|^\\\\/.test(path);
}

export function validWorkspaceName(name: string, windows: boolean): boolean {
  return name.length > 0 && name !== '.' && name !== '..' && !name.includes('/') && !name.includes('\u0000') &&
    (!windows || (!/[\\:]/.test(name) && !/[ .]$/.test(name)));
}

/** Only relative paths descended from the open checkout. No shell is involved in file RPCs. */
export function workspaceRelativePath(path: string, windows: boolean): string {
  if (path === '.') return path;
  if (path.length > 32767 || !path.split('/').every((part: string): boolean => validWorkspaceName(part, windows))) {
    throw new Error('workspace_path_invalid');
  }
  return path;
}

export function workspaceEntries(reply: Object | null, windows: boolean): RelayFileEntry[] {
  const raw: Object | null = property(reply, 'entries');
  if (!bool(reply, 'success') || !Array.isArray(raw)) throw new Error('workspace_list_failed');
  const entries: RelayFileEntry[] = [];
  const names: Set<string> = new Set<string>();
  for (const row of raw as Object[]) {
    if (!isRecord(row)) continue;
    const name: string = str(row, 'name');
    const kind: string = str(row, 'type');
    if (!validWorkspaceName(name, windows) || names.has(name) ||
      (kind !== 'directory' && kind !== 'file' && kind !== 'other')) continue;
    names.add(name);
    entries.push({ name, kind, size: num(row, 'size', -1) });
  }
  return entries.sort((a: RelayFileEntry, b: RelayFileEntry): number =>
    Number(b.kind === 'directory') - Number(a.kind === 'directory') || a.name.localeCompare(b.name));
}

export function workspacePreview(path: string, reply: Object | null): RelayFileView {
  const data: Object | null = property(reply, 'content');
  if (!bool(reply, 'success') || typeof data !== 'string') throw new Error('workspace_read_failed');
  if (data.length === 0) return { kind: 'text', value: '' };
  if (data.length > 4 * Math.ceil(BinaryPreviewLimit / 3)) throw new Error('workspace_file_too_large');
  const bytes: Uint8Array | null = decodeBase64(data);
  if (bytes === null) throw new Error('workspace_read_failed');
  try {
    const ext: string = path.split('.').pop()?.toLowerCase() ?? '';
    const type: string = ext === 'jpg' || ext === 'jpeg' ? 'jpeg' :
      ['png', 'gif', 'webp', 'bmp'].includes(ext) ? ext : '';
    if (type.length > 0) return { kind: 'image', value: 'data:image/' + type + ';base64,' + data };
    if (bytes.length > PreviewLimit) throw new Error('workspace_file_too_large');
    const text: string | null = bytes.includes(0) ? null : AppJson.utf8(bytes);
    return text === null ? { kind: 'binary', value: '' } : { kind: 'text', value: text };
  } finally { bytes.fill(0); }
}

function suffix(value: string, fields: number): string {
  let at: number = 0;
  for (let i: number = 0; i < fields; i++) {
    at = value.indexOf(' ', at);
    if (at === -1) return '';
    at++;
  }
  return value.substring(at);
}

/** NUL splitting preserves whitespace, quotes, and embedded newlines in filenames. */
export function workspaceGitStatus(output: string): RelayGitStatus {
  const files: RelayChange[] = [];
  let branch: string = '';
  const records: string[] = output.split('\u0000');
  for (let i: number = 0; i < records.length; i++) {
    const row: string = records[i];
    if (row.startsWith('# branch.head ')) {
      branch = row.substring('# branch.head '.length);
      if (branch === '(detached)' || branch === '(initial)') branch = '';
    } else if (row.startsWith('? ') && row.length > 2) {
      files.push({ path: row.substring(2), previous: '', status: '??' });
    } else if (/^[12u] [A-Z.]{2} /.test(row)) {
      const path: string = suffix(row, row.startsWith('u') ? 10 : row.startsWith('2') ? 9 : 8);
      const previous: string = row.startsWith('2') ? (records[++i] ?? '') : '';
      if (path.length > 0) files.push({ path, previous, status: row.substring(2, 4) });
    }
  }
  return { branch, files };
}
