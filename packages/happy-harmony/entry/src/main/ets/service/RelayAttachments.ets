// Happy CLI relay attachments: Android AttachmentApi/Send and happy-cli apiSession.ts.
import { url } from '@kit.ArkTS';
import { bool, isRecord, num, property, str } from './host';
import { parse } from './JsonAdapter';
import { fromUtf8, strictUtf8, toHex } from './PortableCrypto';
import { parseEndpoint, ParsedEndpoint } from './ServiceGuards';

export const RelayAttachmentLimit: number = 10 * 1024 * 1024;
const NonceSize: number = 24;
const TagSize: number = 16;
const SealSize: number = NonceSize + TagSize;
export const RelayAttachmentPlainLimit: number = RelayAttachmentLimit - SealSize;
export const RelayAttachmentCountLimit: number = 20;
export const RelayAttachmentDimensionLimit: number = 3072;
const ControlLimit: number = 65536;

export interface RelayAttachmentCrypto {
  random(length: number): Uint8Array;
  hmacSha512(key: Uint8Array, message: Uint8Array): Uint8Array;
  secretboxEasy(message: Uint8Array, nonce: Uint8Array, key: Uint8Array): Uint8Array;
  secretboxOpen(sealed: Uint8Array, nonce: Uint8Array, key: Uint8Array): Uint8Array;
}

export interface RelayAttachmentHttpReply {
  status: number;
  body: Uint8Array;
}

/** Transport must not follow redirects, forward cookies, or buffer past maxReplyBytes. */
export interface RelayAttachmentHttp {
  request(method: string, address: string, headers: Map<string, string>, body: string | ArrayBuffer | undefined,
    maxReplyBytes: number, timeoutMs: number): Promise<RelayAttachmentHttpReply>;
}

export interface RelayAttachmentScope {
  readonly serverUrl: string;
  readonly token: string;
  readonly sessionId: string;
  /** Unwrapped 32-byte session data key; ownership remains with the account service. */
  readonly dataKey: Uint8Array;
  /** Check captured account generation, session/key identity, and (if needed) composer identity. */
  readonly isCurrent: () => boolean;
}

/** The caller owns these in-memory bytes and clears them when the draft is spent or dropped. */
export interface RelayAttachmentDraft {
  id: string;
  name: string;
  mimeType: string;
  width: number;
  height: number;
  bytes: Uint8Array;
}

export interface RelayAttachmentPolicy {
  enabled: boolean;
  maxBytes: number;
  mediaTypes: string[];
}

export interface RelayAttachmentImage { width: number; height: number }
export interface RelayAttachmentEvent {
  t: string;
  ref: string;
  name: string;
  size: number;
  mimeType?: string;
  image?: RelayAttachmentImage;
}
interface RelayFileData { id: string; time: number; role: string; ev: RelayAttachmentEvent }
interface RelayFileContent { type: string; data: RelayFileData }
export interface RelayAttachmentRecord { role: string; content: RelayFileContent }
export interface RelayAttachmentSend {
  /** Queue records before a user text record, including blank text for an image-only send. */
  send: boolean;
  records: RelayAttachmentRecord[];
  uploadedIds: string[];
  rejectedIds: string[];
  failedIds: string[];
}
interface UploadRequest { filename: string; size: number }
interface DownloadRequest { ref: string }
interface BlobDestination { address: string; bearer: boolean }
interface UploadBody { body: ArrayBuffer; type: string }

export function relayAttachmentPolicy(metadata: Object | null): RelayAttachmentPolicy {
  if (str(property(metadata, 'client'), 'id') === 'rig' && num(metadata, 'rigMetadataVersion') >= 1) {
    const policy: Object | null = property(property(metadata, 'capabilities'), 'attachments');
    const types: Object | null = property(policy, 'mediaTypes');
    const maxBytes: number = num(policy, 'maxBytes', -1);
    if (!bool(policy, 'enabled') || maxBytes < 0 || !Array.isArray(types) ||
      !(types as Object[]).every((item: Object): boolean => typeof item === 'string')) {
      return { enabled: false, maxBytes: 0, mediaTypes: [] };
    }
    return { enabled: true, maxBytes, mediaTypes: types as string[] };
  }
  const flavor: string = str(metadata, 'flavor');
  return { enabled: flavor === '' || flavor === 'claude' || flavor === 'codex',
    maxBytes: RelayAttachmentPlainLimit, mediaTypes: ['image/*'] };
}

function isImageMime(mime: string): boolean {
  return /^image\/[a-z0-9][a-z0-9.+-]{0,62}$/.test(mime);
}

export function relayAttachmentAllowed(policy: RelayAttachmentPolicy, mime: string, size: number): boolean {
  return policy.enabled && isImageMime(mime) && Number.isSafeInteger(size) && size >= 0 &&
    size <= RelayAttachmentPlainLimit && size <= policy.maxBytes &&
    policy.mediaTypes.some((type: string): boolean => type === mime ||
      (type.endsWith('/*') && mime.startsWith(type.slice(0, -1))));
}

function validFilename(name: string): boolean {
  return name.trim().length > 0 && name.length <= 255 && !/[/\\\u0000-\u001f\u007f]/.test(name);
}

function validDimensions(width: number, height: number): boolean {
  return Number.isSafeInteger(width) && Number.isSafeInteger(height) && width > 0 && height > 0;
}

/** Read both Android's image metadata and CLI's MIME-only local image envelope. */
export function readRelayAttachment(record: Object | null): RelayAttachmentEvent | null {
  if (str(record, 'role') !== 'session') return null;
  const content: Object | null = property(record, 'content');
  if (str(content, 'type') !== 'session') return null;
  const data: Object | null = property(content, 'data');
  const event: Object | null = property(data, 'ev');
  if (str(data, 'id').length === 0 || num(data, 'time', -1) < 0 || str(event, 't') !== 'file') return null;
  const ref: string = str(event, 'ref');
  const name: string = str(event, 'name');
  const size: number = num(event, 'size', -1);
  if (ref.length === 0 || ref.length > 1024 || !validFilename(name) || !Number.isSafeInteger(size) ||
    size < 0 || size > RelayAttachmentPlainLimit) return null;
  const out: RelayAttachmentEvent = { t: 'file', ref, name, size };
  const image: Object | null = property(event, 'image');
  if (image !== null) {
    const width: number = num(image, 'width');
    const height: number = num(image, 'height');
    if (!validDimensions(width, height)) return null;
    out.image = { width, height };
  }
  const mimeType: string = str(event, 'mimeType');
  if (mimeType.length > 0) out.mimeType = mimeType;
  else if (out.image !== undefined) out.mimeType = 'image/jpeg';
  return out;
}

/** deriveKey(sessionDataKey, "Happy Blobs", ["session"]); never use the raw message key for secretbox. */
export function relayAttachmentBlobKey(dataKey: Uint8Array, crypto: RelayAttachmentCrypto): Uint8Array {
  if (dataKey.length !== 32) throw new Error('session_key_required');
  const master: Uint8Array = crypto.hmacSha512(fromUtf8('Happy Blobs Master Seed'), dataKey);
  let child: Uint8Array | null = null;
  try {
    if (master.length !== 64) throw new Error('attachment_crypto_failed');
    child = crypto.hmacSha512(master.subarray(32), fromUtf8('\u0000session'));
    if (child.length !== 64) throw new Error('attachment_crypto_failed');
    return child.slice(0, 32);
  } finally { master.fill(0); child?.fill(0); }
}

function relayBase(scope: RelayAttachmentScope): string {
  const parsed: ParsedEndpoint | null = parseEndpoint(scope.serverUrl);
  if (parsed === null || scope.sessionId.length === 0 || scope.sessionId.length > 512 ||
    /[./\\\u0000-\u001f\u007f]/.test(scope.sessionId)) throw new Error('attachment_scope_invalid');
  if (scope.token.length === 0 || /[\u0000-\u0020\u007f]/.test(scope.token)) throw new Error('login_required');
  return parsed.httpUrl;
}

function attachmentRoute(scope: RelayAttachmentScope): string {
  return '/v1/sessions/' + encodeURIComponent(scope.sessionId) + '/attachments/';
}

function filePath(scope: RelayAttachmentScope, ref: string): string {
  const prefix: string = 'sessions/' + scope.sessionId + '/attachments/';
  if (!ref.startsWith(prefix)) throw new Error('attachment_ref_invalid');
  const file: string = ref.slice(prefix.length);
  if (!/^[\w.-]{1,255}$/.test(file) || file === '.' || file.includes('..')) throw new Error('attachment_ref_invalid');
  return attachmentRoute(scope) + file;
}

function destination(address: string, origin: string, path: string, method: string): BlobDestination {
  if (address.length === 0 || address.length > ControlLimit || !/^https?:\/\//i.test(address) ||
    /[\\\s#]/.test(address)) throw new Error('attachment_url_invalid');
  let target: url.URL;
  try { target = url.URL.parseURL(address); } catch (_e) { throw new Error('attachment_url_invalid'); }
  const loopback: boolean = target.hostname === 'localhost' || target.hostname === '127.0.0.1' || target.hostname === '[::1]';
  if (target.username.length > 0 || target.password.length > 0 ||
    (target.protocol !== 'https:' && !(target.protocol === 'http:' && loopback))) throw new Error('attachment_url_invalid');
  // Only the relay's exact blob route needs its credential. Do not rewrite an S3 endpoint.
  const relayRoute: boolean = method !== 'POST' && target.pathname === path && !address.includes('?');
  if (relayRoute && loopback) return { address: origin + path, bearer: true };
  return { address, bearer: relayRoute && target.origin === origin };
}

function uploadBody(answer: Object | null, encrypted: Uint8Array, crypto: RelayAttachmentCrypto): UploadBody {
  const form: Object | null = property(answer, 'formFields');
  if (!isRecord(form) || form === null) throw new Error('attachment_upload_response_invalid');
  const keys: string[] = Object.keys(form);
  if (keys.length === 0) throw new Error('attachment_upload_response_invalid');
  const random: Uint8Array = crypto.random(16);
  if (random.length !== 16) throw new Error('attachment_crypto_failed');
  const boundary: string = 'HappyAttachment' + toHex(random);
  let head: string = '';
  for (const key of keys) {
    const value: Object | null = property(form, key);
    if (!/^[A-Za-z0-9_.-]+$/.test(key) || key.toLowerCase() === 'file' || typeof value !== 'string') {
      throw new Error('attachment_upload_response_invalid');
    }
    head += '--' + boundary + '\r\nContent-Disposition: form-data; name="' + key + '"\r\n\r\n' + value + '\r\n';
  }
  // S3 policy fields must precede the binary file part.
  head += '--' + boundary + '\r\nContent-Disposition: form-data; name="file"; filename="blob"\r\n' +
    'Content-Type: application/octet-stream\r\n\r\n';
  const prefix: Uint8Array = fromUtf8(head);
  const suffix: Uint8Array = fromUtf8('\r\n--' + boundary + '--\r\n');
  const body: Uint8Array = new Uint8Array(prefix.length + encrypted.length + suffix.length);
  body.set(prefix);
  body.set(encrypted, prefix.length);
  body.set(suffix, prefix.length + encrypted.length);
  return { body: body.buffer as ArrayBuffer, type: 'multipart/form-data; boundary=' + boundary };
}

function eventId(crypto: RelayAttachmentCrypto): string {
  const bytes: Uint8Array = crypto.random(16);
  if (bytes.length !== 16) throw new Error('attachment_crypto_failed');
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  const raw: string = toHex(bytes);
  return raw.slice(0, 8) + '-' + raw.slice(8, 12) + '-' + raw.slice(12, 16) + '-' + raw.slice(16, 20) + '-' + raw.slice(20);
}

export class RelayAttachments {
  private readonly transport: RelayAttachmentHttp;
  private readonly crypto: RelayAttachmentCrypto;
  private readonly now: () => number;

  constructor(transport: RelayAttachmentHttp, crypto: RelayAttachmentCrypto, now: () => number = Date.now) {
    this.transport = transport;
    this.crypto = crypto;
    this.now = now;
  }

  /** Upload accepted images in order. Never enqueue records here: the caller persists the whole batch. */
  async prepare(scope: RelayAttachmentScope, metadata: Object | null, text: string,
    drafts: RelayAttachmentDraft[]): Promise<RelayAttachmentSend> {
    this.requireCurrent(scope);
    const result: RelayAttachmentSend = { send: text.trim().length > 0, records: [], uploadedIds: [],
      rejectedIds: [], failedIds: [] };
    if (drafts.length === 0) return result;
    const policy: RelayAttachmentPolicy = relayAttachmentPolicy(metadata);
    const accepted: RelayAttachmentDraft[] = [];
    for (const draft of drafts) {
      if (accepted.length >= RelayAttachmentCountLimit || draft.bytes.length === 0 ||
        !relayAttachmentAllowed(policy, draft.mimeType, draft.bytes.length)) result.rejectedIds.push(draft.id);
      else if (!validFilename(draft.name) || !validDimensions(draft.width, draft.height)) result.failedIds.push(draft.id);
      else accepted.push(draft);
    }
    if (accepted.length === 0) return result;
    const origin: string = relayBase(scope);
    const key: Uint8Array = relayAttachmentBlobKey(scope.dataKey, this.crypto);
    try {
      for (const draft of accepted) {
        this.requireCurrent(scope);
        try {
          const record: RelayAttachmentRecord = await this.upload(scope, origin, key, draft);
          this.requireCurrent(scope);
          result.records.push(record);
          result.uploadedIds.push(draft.id);
        } catch (_e) {
          this.requireCurrent(scope);
          result.failedIds.push(draft.id);
        }
      }
      result.send = result.send || result.records.length > 0;
      return result;
    } finally { key.fill(0); }
  }

  /** Download only for the captured session, and return plaintext only after authenticating the blob. */
  async download(scope: RelayAttachmentScope, ref: string): Promise<Uint8Array> {
    this.requireCurrent(scope);
    const origin: string = relayBase(scope);
    const path: string = filePath(scope, ref);
    const key: Uint8Array = relayAttachmentBlobKey(scope.dataKey, this.crypto);
    try {
      const request: DownloadRequest = { ref };
      const answer: Object | null = await this.control(scope, origin, 'request-download', request);
      const target: BlobDestination = destination(str(answer, 'downloadUrl'), origin, path, 'GET');
      const headers: Map<string, string> = new Map();
      if (target.bearer) headers.set('Authorization', 'Bearer ' + scope.token);
      const sealed: Uint8Array = await this.exchange(scope, 'GET', target.address, headers, undefined, RelayAttachmentLimit, 60000);
      try {
        if (sealed.length < SealSize) throw new Error('attachment_decrypt_failed');
        const plain: Uint8Array = this.crypto.secretboxOpen(sealed.subarray(NonceSize), sealed.subarray(0, NonceSize), key);
        if (plain.length !== sealed.length - SealSize) { plain.fill(0); throw new Error('attachment_decrypt_failed'); }
        return plain;
      } catch (_e) { throw new Error('attachment_decrypt_failed'); }
      finally { sealed.fill(0); }
    } finally { key.fill(0); }
  }

  private async upload(scope: RelayAttachmentScope, origin: string, key: Uint8Array,
    draft: RelayAttachmentDraft): Promise<RelayAttachmentRecord> {
    const id: string = eventId(this.crypto);
    const nonce: Uint8Array = this.crypto.random(NonceSize);
    if (nonce.length !== NonceSize) throw new Error('attachment_crypto_failed');
    const cipher: Uint8Array = this.crypto.secretboxEasy(draft.bytes, nonce, key);
    const encrypted: Uint8Array = new Uint8Array(NonceSize + cipher.length);
    let body: ArrayBuffer | undefined;
    try {
      if (cipher.length !== draft.bytes.length + TagSize) throw new Error('attachment_crypto_failed');
      encrypted.set(nonce);
      encrypted.set(cipher, NonceSize);
      const request: UploadRequest = { filename: draft.name, size: encrypted.length };
      const answer: Object | null = await this.control(scope, origin, 'request-upload', request);
      const ref: string = str(answer, 'ref');
      const path: string = filePath(scope, ref);
      const methodValue: Object | null = property(answer, 'method');
      if (methodValue !== null && methodValue !== 'PUT' && methodValue !== 'POST') {
        throw new Error('attachment_upload_response_invalid');
      }
      const method: string = methodValue === 'POST' ? 'POST' : 'PUT';
      const target: BlobDestination = destination(str(answer, 'uploadUrl'), origin, path, method);
      const upload: UploadBody = method === 'POST' ? uploadBody(answer, encrypted, this.crypto) :
        { body: encrypted.buffer as ArrayBuffer, type: 'application/octet-stream' };
      body = upload.body;
      const headers: Map<string, string> = new Map();
      headers.set('Content-Type', upload.type);
      if (target.bearer) headers.set('Authorization', 'Bearer ' + scope.token);
      await this.exchange(scope, method, target.address, headers, body, ControlLimit, 60000);
      const image: RelayAttachmentImage = { width: draft.width, height: draft.height };
      const ev: RelayAttachmentEvent = { t: 'file', ref, name: draft.name, size: draft.bytes.length, image };
      // Android omits JPEG MIME and thumbhash; CLI treats missing MIME as image/jpeg.
      if (draft.mimeType !== 'image/jpeg') ev.mimeType = draft.mimeType;
      return { role: 'session', content: { type: 'session', data: { id, time: this.now(), role: 'user', ev } } };
    } finally {
      cipher.fill(0);
      encrypted.fill(0);
      if (body !== undefined) new Uint8Array(body).fill(0);
    }
  }

  private async control(scope: RelayAttachmentScope, origin: string, leg: string, payload: Object): Promise<Object | null> {
    const headers: Map<string, string> = new Map();
    headers.set('Authorization', 'Bearer ' + scope.token);
    headers.set('Content-Type', 'application/json');
    headers.set('Accept', 'application/json');
    const wire: Uint8Array = await this.exchange(scope, 'POST', origin + attachmentRoute(scope) + leg,
      headers, JSON.stringify(payload), ControlLimit, 30000);
    try {
      const text: string | null = strictUtf8(wire);
      const answer: Object | null = text === null ? null : parse(text);
      if (!isRecord(answer)) throw new Error('attachment_response_invalid');
      return answer;
    } catch (_e) { throw new Error('attachment_response_invalid'); }
    finally { wire.fill(0); }
  }

  private async exchange(scope: RelayAttachmentScope, method: string, address: string, headers: Map<string, string>,
    body: string | ArrayBuffer | undefined, limit: number, timeout: number): Promise<Uint8Array> {
    this.requireCurrent(scope);
    let reply: RelayAttachmentHttpReply;
    try { reply = await this.transport.request(method, address, headers, body, limit, timeout); }
    catch (_e) { this.requireCurrent(scope); throw new Error('attachment_request_failed'); }
    if (!scope.isCurrent()) { reply.body.fill(0); throw new Error('stale_request'); }
    if (!Number.isInteger(reply.status) || reply.status < 200 || reply.status >= 300 || reply.body.length > limit) {
      reply.body.fill(0);
      throw new Error('attachment_request_failed');
    }
    return reply.body;
  }

  private requireCurrent(scope: RelayAttachmentScope): void {
    if (!scope.isCurrent()) throw new Error('stale_request');
  }
}
