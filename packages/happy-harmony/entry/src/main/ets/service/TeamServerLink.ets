import { OAuthEndpoint, oauthEndpoint } from './OAuthWire';

export interface TeamServerLink {
  instanceId: string;
  origin: string;
}

/** Call only on codes obtained through the app's scanner. Never persist URLs from external Wants. */
export function scannedTeamServer(input: string): TeamServerLink {
  const raw: RegExpMatchArray | null = input.match(/^happy:\/\/([a-z][a-z0-9]{23})\/server\?url=([^&#\r\n]+)$/);
  if (input.length > 4096 || raw === null || raw[0] !== input || /[^A-Za-z0-9_.!~*'()%-]/.test(raw[2])) {
    throw new Error('team_server_code_invalid');
  }
  let base: string;
  try { base = decodeURIComponent(raw[2]); }
  catch (_error) { throw new Error('team_server_code_invalid'); }
  const endpoint: OAuthEndpoint | null = oauthEndpoint(base);
  if (endpoint === null || !endpoint.origin.startsWith('https://') || endpoint.href !== base ||
    endpoint.query !== null || !endpoint.path.endsWith('/')) throw new Error('team_server_code_invalid');
  if (endpoint.path !== '/') throw new Error('team_server_path_unsupported');
  return { instanceId: raw[1], origin: endpoint.origin };
}
