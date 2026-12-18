import { JsonRecord, JsonValue, own } from '@happy/wire';
import { AgentMessage, agentObject, agentString } from '../service/AgentApiWire';
import { fileSize, oneLine, textRevision } from './UiFormatter';

export type AgentBlockKind = 'text' | 'reasoning' | 'tool' | 'file' | 'image' | 'compaction' | 'unknown';

export interface AgentBlockView {
  id: string;
  kind: AgentBlockKind;
  label: string;
  text: string;
  details: string;
  status: string;
}

function read(value: JsonRecord, key: string, limit: number): string {
  return (agentString(value, key) ?? '').slice(0, limit);
}

function toolView(block: AgentBlockView, source: JsonRecord): void {
  block.kind = 'tool';
  block.label = oneLine(read(source, 'name', 160), 96);
  block.status = read(source, 'status', 32) || 'running';
  const presentation: JsonRecord | null = agentObject(own(source, 'presentation'));
  if (presentation === null) return;
  switch (read(presentation, 'type', 48)) {
    case 'exec_command':
      block.text = read(presentation, 'command', 3000);
      block.details = read(presentation, 'output', 10000);
      break;
    case 'exploration': {
      const operations: JsonValue | undefined = own(presentation, 'operations');
      if (!Array.isArray(operations)) break;
      const labels: string[] = [];
      for (const value of operations.slice(0, 30)) {
        const operation: JsonRecord | null = agentObject(value);
        if (operation === null) continue;
        const text: string = read(operation, 'name', 320) || read(operation, 'command', 320) ||
          read(operation, 'query', 320) || read(operation, 'path', 320);
        if (text.length > 0) labels.push(text);
      }
      block.details = labels.join('\n');
      break;
    }
    case 'search':
      block.text = read(presentation, 'query', 3000);
      break;
    case 'artifact':
      block.text = read(presentation, 'title', 600);
      break;
    default: break;
  }
}

/** Present wire blocks in content order. File URLs and opaque tool data stay out of the display model. */
export function agentBlockViews(message: AgentMessage): AgentBlockView[] {
  const blocks: AgentBlockView[] = [];
  for (let i: number = 0; i < Math.min(message.content.length, 200); i++) {
    const source: JsonRecord = message.content[i];
    const block: AgentBlockView = { id: i.toString(), kind: 'unknown', label: '', text: '', details: '', status: '' };
    const type: string = read(source, 'type', 48);
    if (type === 'text' || type === 'reasoning') {
      block.kind = type === 'text' ? 'text' : 'reasoning';
      block.text = read(source, 'text', 24000);
      if (block.text.length === 0) continue;
    } else if (type === 'tool_call') toolView(block, source);
    else if (type === 'file') {
      block.kind = 'file';
      block.label = oneLine(read(source, 'name', 320), 160);
      const size: JsonValue | undefined = own(source, 'size');
      block.text = typeof size === 'number' && size >= 0 && Number.isSafeInteger(size) ? fileSize(size) : '';
    } else if (type === 'image') block.kind = 'image';
    else if (type === 'compaction') {
      block.kind = 'compaction';
      block.status = read(source, 'status', 32) || 'running';
    }
    blocks.push(block);
  }
  if (blocks.length === 0) {
    blocks.push({ id: 'fallback', kind: message.text.length === 0 ? 'unknown' : 'text', label: '',
      text: message.text.slice(0, 24000), details: '', status: '' });
  }
  return blocks;
}

export function agentMessageRevision(message: AgentMessage): number {
  return textRevision(JSON.stringify(agentBlockViews(message)));
}
