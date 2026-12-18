import { fileIo } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import {
  RelayAttachmentCountLimit, RelayAttachmentDimensionLimit, RelayAttachmentDraft, RelayAttachmentPlainLimit
} from '../service/RelayAttachments';

export interface PickRelayImagesResult {
  status: 'picked' | 'cancelled' | 'busy' | 'unavailable' | 'failed';
  drafts: RelayAttachmentDraft[];
  failed: number;
}

let picking: boolean = false;
let sequence: number = 0;

function jpegName(uri: string, id: string): string {
  const fallback: string = 'image_' + id + '.jpg';
  const path: string = uri.split('?')[0];
  if (path.length === 0) return fallback;
  const component: string = path.slice(path.lastIndexOf('/') + 1);
  let name: string;
  try { name = decodeURIComponent(component).trim(); } catch (_e) { return fallback; }
  const dot: number = name.lastIndexOf('.');
  if (dot <= 0 || /[/\\\u0000-\u001f\u007f]/.test(name) || name.length > 255) return fallback;
  return name.slice(0, dot) + '.jpg';
}

function orientationCode(raw: string): number {
  const value: string = raw.trim().toLowerCase();
  if (/^[1-8]$/.test(value)) return Number(value);
  // Image Kit can return a formatted EXIF name rather than the numeric tag.
  switch (value.replace(/[^a-z]/g, '')) {
    case 'topright': return 2;
    case 'bottomright': return 3;
    case 'bottomleft': return 4;
    case 'lefttop': return 5;
    case 'righttop': return 6;
    case 'rightbottom': return 7;
    case 'leftbottom': return 8;
    default: return 1;
  }
}

async function orient(pixels: image.PixelMap, code: number): Promise<void> {
  if (code === 2) await pixels.flip(true, false);
  else if (code === 3) await pixels.rotate(180);
  else if (code === 4) await pixels.flip(false, true);
  else if (code === 5 || code === 6) {
    await pixels.rotate(90);
    if (code === 5) await pixels.flip(true, false);
  } else if (code === 7 || code === 8) {
    await pixels.rotate(270);
    if (code === 7) await pixels.flip(true, false);
  }
}

function targetSize(width: number, height: number): image.Size {
  if (width <= 0 || height <= 0) throw new Error('attachment_image_invalid');
  const scale: number = Math.min(1, RelayAttachmentDimensionLimit / Math.max(width, height));
  return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
}

/** Re-encode the transient picker grant to a measured, upright JPEG without retaining a URI or a disk copy. */
async function normalize(uri: string): Promise<RelayAttachmentDraft> {
  const id: string = Date.now().toString(36) + '-' + (++sequence).toString(36);
  const file: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  let source: image.ImageSource | null = null;
  let pixels: image.PixelMap | null = null;
  let packer: image.ImagePacker | null = null;
  try {
    source = image.createImageSource(file.fd);
    const info: image.ImageInfo = await source.getImageInfo(0);
    const size: image.Size = targetSize(info.size.width, info.size.height);
    let code: number = 1;
    try { code = orientationCode(await source.getImageProperty(image.PropertyKey.ORIENTATION)); } catch (_e) {}
    const options: image.DecodingOptions = { index: 0, desiredSize: size, editable: true };
    pixels = await source.createPixelMap(options);
    await orient(pixels, code);
    const output: image.ImageInfo = await pixels.getImageInfo();
    if (output.size.width <= 0 || output.size.height <= 0 ||
      Math.max(output.size.width, output.size.height) > RelayAttachmentDimensionLimit) {
      throw new Error('attachment_image_invalid');
    }
    packer = image.createImagePacker();
    const packing: image.PackingOption = { format: 'image/jpeg', quality: 92, needsPackProperties: false };
    const bytes: Uint8Array = new Uint8Array(await packer.packToData(pixels, packing));
    if (bytes.length === 0 || bytes.length > RelayAttachmentPlainLimit) {
      bytes.fill(0);
      throw new Error('attachment_image_size');
    }
    return { id, name: jpegName(uri, id), mimeType: 'image/jpeg', width: output.size.width,
      height: output.size.height, bytes };
  } finally {
    if (packer !== null) { try { await packer.release(); } catch (_e) {} }
    if (pixels !== null) { try { await pixels.release(); } catch (_e) {} }
    if (source !== null) { try { await source.release(); } catch (_e) {} }
    try { await fileIo.close(file); } catch (_e) {}
  }
}

/** Call from the active page. The system picker grants per-photo access, without library permissions. */
export async function pickRelayImages(remaining: number, isCurrent: () => boolean): Promise<PickRelayImagesResult> {
  if (!isCurrent() || !Number.isSafeInteger(remaining) || remaining < 1) return { status: 'cancelled', drafts: [], failed: 0 };
  if (picking) return { status: 'busy', drafts: [], failed: 0 };
  if (!canIUse('SystemCapability.FileManagement.PhotoAccessHelper.Core') ||
    !canIUse('SystemCapability.Multimedia.Image.ImageSource') ||
    !canIUse('SystemCapability.Multimedia.Image.ImagePacker')) return { status: 'unavailable', drafts: [], failed: 0 };
  picking = true;
  const drafts: RelayAttachmentDraft[] = [];
  let failed: number = 0;
  try {
    const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = Math.min(remaining, RelayAttachmentCountLimit);
    const picker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
    const selection: photoAccessHelper.PhotoSelectResult = await picker.select(options);
    for (const uri of selection.photoUris.slice(0, options.maxSelectNumber)) {
      if (!isCurrent()) break;
      try { drafts.push(await normalize(uri)); } catch (_e) { failed++; }
    }
    if (!isCurrent()) {
      drafts.forEach((draft: RelayAttachmentDraft): void => { draft.bytes.fill(0); });
      return { status: 'cancelled', drafts: [], failed: 0 };
    }
    return { status: drafts.length > 0 ? 'picked' : failed > 0 ? 'failed' : 'cancelled', drafts, failed };
  } catch (_e) {
    drafts.forEach((draft: RelayAttachmentDraft): void => { draft.bytes.fill(0); });
    return { status: isCurrent() ? 'failed' : 'cancelled', drafts: [], failed: 0 };
  } finally { picking = false; }
}
