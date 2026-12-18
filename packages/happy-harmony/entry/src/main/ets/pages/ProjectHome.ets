// Relay project grouping follows Android ProjectGroups.kt and ProjectHomeRows.kt.
import { UiSessionRow } from './UiModel';

const WorktreeMarker: string = '/.dev/worktree/';
export const WorkspacePreviewCount: number = 3;

export interface Checkout {
  id: string;
  name: string;
  rows: UiSessionRow[];
}

export interface ProjectGroup {
  id: string;
  name: string;
  primary: Checkout;
  worktrees: Checkout[];
}

export interface MachineGroup {
  id: string;
  name: string;
  updatedAt: number;
  projects: ProjectGroup[];
}

export type ProjectRowKind = 'machine' | 'project' | 'worktree' | 'session' | 'toggle';
export interface ProjectListRow {
  key: string;
  kind: ProjectRowKind;
  title: string;
  session?: UiSessionRow;
  projectId?: string;
  worktreeCount?: number;
  expanded?: boolean;
}

export interface ArchiveRow {
  key: string;
  day: string;
  session: UiSessionRow;
}

export function archiveListRows(rows: UiSessionRow[], formatDay: (at: number) => string): ArchiveRow[] {
  let previous: string = '';
  return rows.map((session: UiSessionRow): ArchiveRow => {
    const current: string = formatDay(session.updatedAt);
    const day: string = current !== previous ? current : '';
    previous = current;
    return { key: JSON.stringify([session.key, day]), day, session };
  });
}

interface ProjectPlace {
  root: string;
  worktree: string;
  worktreeName: string;
}

function place(path: string): ProjectPlace {
  const value: string = path.trim();
  const marker: number = value.replace(/\\/g, '/').indexOf(WorktreeMarker);
  if (marker === -1) {
    return { root: value, worktree: '', worktreeName: '' };
  }
  return { root: value.substring(0, marker), worktree: value,
    worktreeName: value.substring(marker + WorktreeMarker.length) };
}

function projectName(root: string, homeDir: string, home: string): string {
  const clean: string = root.replace(/[\\/]+$/, '');
  if (clean.length === 0 || clean === '~' || clean === homeDir.replace(/[\\/]+$/, '')) return home;
  return clean.split(/[\\/]/).pop() || clean;
}

export function searchSessions(rows: UiSessionRow[], query: string): UiSessionRow[] {
  const terms: string[] = query.trim().toLowerCase().split(/\s+/).filter((term: string): boolean => term.length > 0);
  if (terms.length === 0) return rows;
  return rows.filter((row: UiSessionRow): boolean => {
    const text: string = [row.name, row.preview, row.host, row.path, row.harness].join('\n').toLowerCase();
    return terms.every((term: string): boolean => text.includes(term));
  });
}

export function groupRelaySessions(rows: UiSessionRow[], machineNames: Map<string, string>,
  unknownMachine: string, homeName: string): MachineGroup[] {
  const machines: Map<string, MachineGroup> = new Map();
  const projects: Map<string, ProjectGroup> = new Map();
  const checkouts: Map<string, Checkout> = new Map();
  for (const row of rows) {
    const location: ProjectPlace = place(row.path);
    const id: string = row.machineId;
    let machine: MachineGroup | undefined = machines.get(id);
    if (machine === undefined) {
      machine = { id, name: machineNames.get(id) || row.host || unknownMachine,
        updatedAt: row.updatedAt, projects: [] };
      machines.set(id, machine);
    }
    machine.updatedAt = Math.max(machine.updatedAt, row.updatedAt);
    const projectId: string = JSON.stringify([id, location.root]);
    let project: ProjectGroup | undefined = projects.get(projectId);
    if (project === undefined) {
      project = { id: projectId, name: projectName(location.root, row.homeDir, homeName),
        primary: { id: '', name: '', rows: [] }, worktrees: [] };
      projects.set(projectId, project);
      machine.projects.push(project);
    }
    if (location.worktree.length === 0) {
      project.primary.rows.push(row);
    } else {
      const checkoutKey: string = JSON.stringify([projectId, location.worktree]);
      let checkout: Checkout | undefined = checkouts.get(checkoutKey);
      if (checkout === undefined) {
        checkout = { id: location.worktree, name: location.worktreeName, rows: [] };
        checkouts.set(checkoutKey, checkout);
        project.worktrees.push(checkout);
      }
      checkout.rows.push(row);
    }
  }
  const result: MachineGroup[] = Array.from(machines.values());
  for (const machine of result) {
    machine.projects.sort((a: ProjectGroup, b: ProjectGroup): number =>
      a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
  }
  return result.sort((a: MachineGroup, b: MachineGroup): number =>
    Number(a.id.length === 0) - Number(b.id.length === 0) || b.updatedAt - a.updatedAt || a.name.localeCompare(b.name));
}

function appendCheckout(result: ProjectListRow[], checkout: Checkout, title: string, kind: ProjectRowKind): void {
  if (checkout.rows.length === 0) return;
  // Keep the leading chat stable when another chat in the same checkout receives a message.
  const sessions: UiSessionRow[] = tabOrder(checkout.rows);
  sessions.forEach((session: UiSessionRow, index: number): void => {
    const name: string = index === 0 ? title : session.name;
    result.push({ key: JSON.stringify([index === 0 ? kind : 'session', session.key, name]),
      kind: index === 0 ? kind : 'session', title: name, session });
  });
}

function tabOrder(rows: UiSessionRow[]): UiSessionRow[] {
  return rows.slice().sort((a: UiSessionRow, b: UiSessionRow): number =>
    a.createdAt - b.createdAt || a.id.localeCompare(b.id));
}

export function checkoutTabs(rows: UiSessionRow[], current: string): UiSessionRow[] {
  const anchor: UiSessionRow | undefined = rows.find((row: UiSessionRow): boolean => row.id === current);
  if (anchor === undefined || anchor.archived || anchor.machineId.length === 0 || anchor.path.trim().length === 0) return [];
  return tabOrder(rows.filter((row: UiSessionRow): boolean => !row.archived &&
    row.machineId === anchor.machineId && row.path.trim() === anchor.path.trim()));
}

export function projectListRows(groups: MachineGroup[], expandedProjects: string[], searching: boolean): ProjectListRow[] {
  const result: ProjectListRow[] = [];
  for (const machine of groups) {
    result.push({ key: JSON.stringify(['machine', machine.id, machine.name]), kind: 'machine', title: machine.name });
    for (const project of machine.projects) {
      appendCheckout(result, project.primary, project.name, 'project');
      const count: number = project.worktrees.length;
      const expanded: boolean = expandedProjects.includes(project.id);
      const shown: Checkout[] = searching || expanded ? project.worktrees : project.worktrees.slice(0, WorkspacePreviewCount);
      for (const worktree of shown) {
        appendCheckout(result, worktree, worktree.name || project.name, 'worktree');
      }
      if (!searching && count > WorkspacePreviewCount) {
        result.push({ key: JSON.stringify(['toggle', project.id, count, expanded]), kind: 'toggle',
          title: '', projectId: project.id, worktreeCount: count, expanded });
      }
    }
  }
  return result;
}
