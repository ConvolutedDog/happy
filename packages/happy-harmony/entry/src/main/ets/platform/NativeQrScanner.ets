import type { common } from '@kit.AbilityKit';
import type { BusinessError } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';

export type QrScanStatus = 'scanned' | 'cancelled' | 'unavailable' | 'busy' | 'failed';

export interface QrScanResult {
  status: QrScanStatus;
  // The unmodified QR payload on success; empty for other statuses.
  value: string;
}

const SCAN_CAPABILITY = 'SystemCapability.Multimedia.Scan.ScanBarcode';
const SCAN_CANCELLED = 1000500002;
let scanInProgress = false;

/** Call from an active ArkUI page with its host context. The system UI owns camera access. */
export async function scanQrCode(context: common.Context | null | undefined): Promise<QrScanResult> {
  if (!context || !canIUse(SCAN_CAPABILITY)) {
    return { status: 'unavailable', value: '' };
  }
  if (scanInProgress) {
    return { status: 'busy', value: '' };
  }

  scanInProgress = true;
  try {
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: false
    };
    const result = await scanBarcode.startScanForResult(context, options);
    if (result.scanType !== scanCore.ScanType.QR_CODE || result.originalValue.trim().length === 0) {
      return { status: 'failed', value: '' };
    }
    return { status: 'scanned', value: result.originalValue };
  } catch (error) {
    const scanError = error as BusinessError;
    return { status: scanError?.code === SCAN_CANCELLED ? 'cancelled' : 'failed', value: '' };
  } finally {
    scanInProgress = false;
  }
}
