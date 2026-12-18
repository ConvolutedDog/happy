/** Mentions are Markdown links the composer writes, not bare URLs, images or literal code. */
const UserDestination: RegExp = /^[ \t\n\r]*(?:<happy:\/\/(?:[a-z][a-z0-9]{23}\/)?users\/([A-Za-z0-9_-]{1,128})>|happy:\/\/(?:[a-z][a-z0-9]{23}\/)?users\/([A-Za-z0-9_-]{1,128}))(?:[ \t\n\r]+(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\((?:\\.|[^)\\])*\)))?[ \t\n\r]*\)/;
const FenceStart: RegExp = /^ {0,3}(`{3,}|~{3,})/;
const FenceEnd: RegExp = /^ {0,3}(`{3,}|~{3,})[ \t]*$/;

function skipCode(text: string, start: number): number {
  let end: number = start + 1;
  while (text.charAt(end) === '`') end++;
  let at: number = end;
  while ((at = text.indexOf('`', at)) !== -1) {
    let next: number = at + 1;
    while (text.charAt(next) === '`') next++;
    if (next - at === end - start) return next;
    at = next;
  }
  return end; // An unmatched tick run is ordinary Markdown text.
}

function labelEnd(text: string, start: number): number {
  let depth: number = 1;
  for (let i: number = start + 1; i < text.length; i++) {
    const c: string = text.charAt(i);
    if (c === '\\') i++;
    else if (c === '`') i = skipCode(text, i) - 1;
    else if (c === '[') depth++;
    else if (c === ']' && --depth === 0) return i;
  }
  return -1;
}

function collect(text: string, found: Set<string>): void {
  for (let i: number = 0; i < text.length && found.size < 20; i++) {
    const c: string = text.charAt(i);
    if (c === '\\') i++;
    else if (c === '`') i = skipCode(text, i) - 1;
    else if (c === '[') {
      const end: number = labelEnd(text, i);
      if (end < 0 || text.charAt(end + 1) !== '(') continue;
      const link: RegExpExecArray | null = UserDestination.exec(text.substring(end + 2));
      if (link === null) continue;
      if (text.charAt(i - 1) !== '!') found.add(link[1] || link[2]);
      i = end + 1 + link[0].length;
    }
  }
}

export function agentMentionIds(text: string): string[] {
  if (!text.includes('happy://')) return [];
  const found: Set<string> = new Set<string>();
  const prose: string[] = [];
  let fence: string = '';
  for (const line of text.split(/\r?\n/)) {
    if (fence.length > 0) {
      const end: RegExpExecArray | null = FenceEnd.exec(line);
      if (end !== null && end[1].charAt(0) === fence.charAt(0) && end[1].length >= fence.length) fence = '';
      continue;
    }
    const start: RegExpExecArray | null = FenceStart.exec(line);
    if (start !== null || line.trim().length === 0) {
      collect(prose.join('\n'), found);
      prose.length = 0;
      if (start !== null) fence = start[1];
    } else {
      prose.push(line);
    }
  }
  collect(prose.join('\n'), found);
  return Array.from(found);
}
