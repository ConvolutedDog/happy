// Compatibility-free native boundaries for HTTP/WS/credentials. Platform adapters are intentionally injected.
export interface HttpReply { readonly status: number; readonly body: string }
export interface HttpTransport {
  request(method: string, url: string, headers: Map<string, string>, body?: string, timeoutMs?: number): Promise<HttpReply>;
}
export interface SocketEvent {
  readonly kind: string;
  readonly data: string;
  readonly code: number;
}
export interface SocketTransport {
  onEvent(handler: (event: SocketEvent) => void): void;
  send(text: string): void;
  close(): void;
}
export interface WebSocketTransport {
  connect(url: string, headers: Map<string, string>): SocketTransport;
}
export interface CryptoPrimitives {
  random(length: number): Uint8Array;
  boxSeedKeypair(seed: Uint8Array): Pair;
  boxKeypair(): Pair;
  boxEasy(message: Uint8Array, nonce: Uint8Array, peerPk: Uint8Array, sk: Uint8Array): Uint8Array | null;
  boxOpenEasy(sealed: Uint8Array, nonce: Uint8Array, peerPk: Uint8Array, sk: Uint8Array): Uint8Array | null;
  signSeedKeypair(seed: Uint8Array): Pair;
  signDetached(message: Uint8Array, sk: Uint8Array): Uint8Array;
  hmacSha512(key: Uint8Array, message: Uint8Array): Uint8Array;
  aesSeal(key: Uint8Array, nonce: Uint8Array, plaintext: Uint8Array): Uint8Array | null;
  aesOpen(key: Uint8Array, nonce: Uint8Array, sealed: Uint8Array): Uint8Array | null;
}
export interface Pair { readonly publicKey: Uint8Array; readonly secretKey: Uint8Array }
export interface HostTimer { readonly id: number }
export interface HostServices {
  now(): number;
  setTimeout(callback: () => void, delay: number): HostTimer;
  clearTimeout(handle: HostTimer): void;
  random(): number;
  readonly http: HttpTransport;
  readonly ws: WebSocketTransport;
  readonly crypto: CryptoPrimitives;
}
