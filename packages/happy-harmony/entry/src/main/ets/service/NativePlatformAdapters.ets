// Harmony host wiring. Storage is intentionally supplied by the account owner, not faked in memory.
import { CryptoPrimitives, HostServices, HostTimer, HttpTransport, WebSocketTransport } from './Boundaries';
import { NativeHttpTransport } from '../api/NativeHttpTransport';
import { NativeWebSocketTransport } from '../api/NativeWebSocketTransport';

type CryptoFactory = () => CryptoPrimitives | Promise<CryptoPrimitives>;
type RandomSource = () => number;

// Keep callbacks referenced until clearTimeout: numeric handles can be reused by the runtime.
class PendingDeadline {
  nativeId: number = -1;
}

class NativeHostTimerScheduler {
  private readonly pending: Map<number, PendingDeadline> = new Map<number, PendingDeadline>();
  private next: number = 1;

  after(callback: () => void, delay: number): HostTimer {
    if (!Number.isFinite(delay) || delay < 0 || delay > 2147483647) throw new Error('invalid_timeout');
    let id: number = this.next++;
    while (this.pending.has(id)) id = this.next++;
    const entry: PendingDeadline = new PendingDeadline();
    this.pending.set(id, entry);
    entry.nativeId = setTimeout((): void => {
      if (this.pending.get(id) !== entry) return;
      this.pending.delete(id);
      callback();
    }, delay) as number;
    return { id: id };
  }

  cancel(handle: HostTimer): void {
    const entry: PendingDeadline | undefined = this.pending.get(handle.id);
    if (entry === undefined) return;
    this.pending.delete(handle.id);
    clearTimeout(entry.nativeId);
  }
}

/** HTTP/WS are live. Crypto is introduced through the verified provider; no secret values are exposed. */
export class NativeHostServices implements HostServices {
  private readonly deadline: NativeHostTimerScheduler = new NativeHostTimerScheduler();
  private readonly factory: CryptoFactory;
  private readonly entropy: RandomSource;
  readonly http: HttpTransport = new NativeHttpTransport();
  readonly ws: WebSocketTransport = new NativeWebSocketTransport();
  private cryptoInstance: CryptoPrimitives | null = null;
  private readyPending: Promise<CryptoPrimitives> | null = null;

  constructor(cryptoFactory: CryptoFactory, random?: RandomSource) {
    this.factory = cryptoFactory;
    // Default source is explicit Math.random injection point for a CSPRNG provider; never used for keys.
    this.entropy = random !== undefined ? random : (): number => Math.random();
  }

  ready(): Promise<CryptoPrimitives> {
    if (this.cryptoInstance !== null) return Promise.resolve(this.cryptoInstance);
    if (this.readyPending === null) {
      this.readyPending = Promise.resolve().then((): CryptoPrimitives | Promise<CryptoPrimitives> => this.factory()).then(
        (provider: CryptoPrimitives): CryptoPrimitives => {
          this.cryptoInstance = provider;
          this.readyPending = null;
          return provider;
        }, (error: Error): CryptoPrimitives => {
          this.readyPending = null;
          throw error;
        });
    }
    return this.readyPending;
  }

  get crypto(): CryptoPrimitives {
    if (this.cryptoInstance === null) throw new Error('crypto_provider_not_ready');
    return this.cryptoInstance;
  }

  now(): number { return Date.now(); }
  setTimeout(callback: () => void, delay: number): HostTimer { return this.deadline.after(callback, delay); }
  clearTimeout(handle: HostTimer): void { this.deadline.cancel(handle); }
  random(): number { return this.entropy(); }
}
