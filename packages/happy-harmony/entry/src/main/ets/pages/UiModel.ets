// Display models contain only what is needed to draw the current screen.

export const DEFAULT_SERVER: string = 'https://api.cluster-fluster.com';

export enum Page {
  Home,
  Server,
  Settings,
  Pair,
  Chat,
  Backup,
  Restore,
  NewSession,
  AccountLink,
  Appearance,
  SessionInfo,
  Workspace,
  AgentConnections,
  AgentEnroll,
  AgentWorkspace,
  Attachment,
  ConnectServer,
  Duplicate
}

export interface UiMarkdownRun {
  readonly kind: string;
  readonly text: string;
  readonly link: string;
}

export interface UiMarkdownLine {
  readonly kind: string;
  readonly runs: UiMarkdownRun[];
}

export interface UiChatItem {
  readonly localId: string;
  readonly id: string;
  readonly key: string;
  readonly seq: number;
  readonly sender: string;
  readonly kind: string;
  readonly title: string;
  readonly text: string;
  readonly status: string;
  readonly call: string;
  readonly lines: UiMarkdownLine[];
  readonly picture?: boolean;
}

export interface UiSessionRow {
  readonly id: string;
  readonly key: string;
  readonly name: string;
  readonly preview: string;
  readonly host: string;
  readonly time: string;
  readonly active: boolean;
  readonly thinking: boolean;
  readonly archived: boolean;
  readonly path: string;
  readonly homeDir: string;
  readonly machineId: string;
  readonly createdAt: number;
  readonly updatedAt: number;
  readonly harness: string;
}
