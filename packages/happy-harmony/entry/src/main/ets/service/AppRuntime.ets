import { common } from '@kit.AbilityKit';
import { AppServices } from './AppServices';
import { createNativeAccountStore, NativeAccountStore } from './NativeAccountStore';
import { NativeHostServices } from './NativePlatformAdapters';
import { CryptoPrimitives } from './Boundaries';
import { HarmonyCrypto } from './HarmonyCrypto';
import { NativeAttachmentTransport } from '../api/NativeAttachmentTransport';
import { RelayAttachments } from './RelayAttachments';

export const appServices: AppServices = new AppServices();
let lifecycle: number = 0;
let background: boolean = false;

export async function startAppRuntime(context: common.Context): Promise<void> {
  const starting: number = ++lifecycle;
  try {
    const crypto: HarmonyCrypto = new HarmonyCrypto();
    const host: NativeHostServices = new NativeHostServices((): CryptoPrimitives => crypto);
    await host.ready();
    const store: NativeAccountStore = await createNativeAccountStore(context);
    if (starting !== lifecycle) return;
    appServices.initialize(host, store, '0.1.0', new RelayAttachments(new NativeAttachmentTransport(), crypto));
    appServices.setBackground(background);
    await appServices.resume();
  } catch (_e) {
    if (starting === lifecycle) appServices.reportStartupFailure();
  }
}

export function appRuntimeBackground(value: boolean): void {
  background = value;
  appServices.setBackground(value);
}

export function stopAppRuntime(): void {
  lifecycle++;
  appServices.dispose();
}
