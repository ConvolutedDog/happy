import { image } from '@kit.ImageKit';
import { RelayAttachmentDimensionLimit, RelayAttachmentPlainLimit } from '../service/RelayAttachments';

/** Converts verified attachment bytes to a bounded, in-memory native image. */
export async function decodeAttachmentPreview(bytes: Uint8Array): Promise<image.PixelMap> {
  if (bytes.length === 0 || bytes.length > RelayAttachmentPlainLimit) throw new Error('attachment_preview_failed');
  const buffer: ArrayBuffer = bytes.slice().buffer as ArrayBuffer;
  let source: image.ImageSource | null = null;
  try {
    source = image.createImageSource(buffer);
    const info: image.ImageInfo = await source.getImageInfo(0);
    const width: number = info.size.width;
    const height: number = info.size.height;
    if (width < 1 || height < 1 || width * height > 64 * 1024 * 1024) throw new Error('attachment_preview_failed');
    const scale: number = Math.min(1, RelayAttachmentDimensionLimit / Math.max(width, height));
    const size: image.Size = { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
    return await source.createPixelMap({ index: 0, desiredSize: size });
  } catch (_error) { throw new Error('attachment_preview_failed'); }
  finally {
    if (source !== null) { try { await source.release(); } catch (_error) {} }
    new Uint8Array(buffer).fill(0);
  }
}
