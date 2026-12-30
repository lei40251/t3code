import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { Upload } from './ChatOptions';

const MAX_IMAGE_EDGE = 2048;
const COMPRESS_OVER_BYTES = 1024 * 1024;

export interface PreparedPhoto {
  name: string;
  mimeType: string;
  sizeBytes: number;
  bytes: ArrayBuffer;
}

export async function pickPhotos(limit: number): Promise<string[]> {
  const options = new photoAccessHelper.PhotoSelectOptions();
  options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
  options.maxSelectNumber = limit;
  const picker = new photoAccessHelper.PhotoViewPicker();
  try {
    return (await picker.select(options)).photoUris;
  } catch {
    throw new Error('未能打开系统相册');
  }
}

function imageFormat(bytes: Uint8Array): string {
  if (bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) {
    return 'jpeg';
  }
  if (bytes[0] === 137 && bytes[1] === 80 && bytes[2] === 78 && bytes[3] === 71) {
    return 'png';
  }
  if (bytes[0] === 71 && bytes[1] === 73 && bytes[2] === 70) {
    return 'gif';
  }
  if (bytes[0] === 82 && bytes[1] === 73 && bytes[8] === 87 && bytes[9] === 69 &&
    bytes[10] === 66 && bytes[11] === 80) {
    return 'webp';
  }
  throw new Error('仅支持 JPEG、PNG、GIF 和 WebP 图片');
}

export async function readPhotos(uris: string[]): Promise<Upload[]> {
  const result: Upload[] = [];
  let total = 0;
  for (const uri of uris) {
    try {
      const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
      try {
        const size = (await fs.stat(file.fd)).size;
        total += size;
        if (size <= 0 || size > 10 * 1024 * 1024 || total > 16 * 1024 * 1024) {
          throw new Error('图片不能为空，单张最多 10 MB，本次合计最多 16 MB');
        }
        const header = new ArrayBuffer(12);
        await fs.read(file.fd, header);
        const format = imageFormat(new Uint8Array(header));
        const mimeType = 'image/' + format;
        result.push({ type: 'image', name: 'image-' + (result.length + 1) + '.' + format,
          sizeBytes: size, mimeType, uri });
      } finally {
        await fs.close(file);
      }
    } catch (e) {
      const reason = (e as Error).message ?? '';
      throw new Error(/^(图片|仅支持)/.test(reason) ? reason : '图片无法读取，请重新选择');
    }
  }
  return result;
}

export async function preparePhoto(photo: Upload): Promise<PreparedPhoto> {
  const original = await readPhotoBytes(photo);
  const unchanged: PreparedPhoto = {
    name: photo.name, mimeType: photo.mimeType, sizeBytes: photo.sizeBytes, bytes: original
  };
  if (photo.mimeType === 'image/gif') {
    return unchanged;
  }
  let source: image.ImageSource | undefined;
  let pixelMap: image.PixelMap | undefined;
  let packer: image.ImagePacker | undefined;
  try {
    source = image.createImageSource(original);
    const info = await source.getImageInfo();
    const width = info.size.width;
    const height = info.size.height;
    if (width <= 0 || height <= 0) {
      return unchanged;
    }
    const scale = Math.min(1, MAX_IMAGE_EDGE / Math.max(width, height));
    const needsResize = scale < 1;
    const needsPack = needsResize || original.byteLength > COMPRESS_OVER_BYTES;
    if (!needsPack) {
      return unchanged;
    }
    const options: image.DecodingOptions = {};
    if (needsResize) {
      options.desiredSize = {
        width: Math.max(1, Math.round(width * scale)),
        height: Math.max(1, Math.round(height * scale))
      };
    }
    pixelMap = await source.createPixelMap(options);
    packer = image.createImagePacker();
    const format = photo.mimeType === 'image/png' ? 'image/png' :
      photo.mimeType === 'image/webp' ? 'image/webp' : 'image/jpeg';
    const packed = await packer.packToData(pixelMap, { format, quality: 88 });
    if (packed.byteLength > 0 && packed.byteLength < original.byteLength) {
      return { name: photo.name, mimeType: photo.mimeType, sizeBytes: packed.byteLength, bytes: packed };
    }
    return unchanged;
  } catch {
    return unchanged;
  } finally {
    try {
      if (pixelMap) {
        await pixelMap.release();
      }
    } catch {
      // Ignore native image release failures.
    }
    try {
      if (source) {
        await source.release();
      }
    } catch {
      // Ignore native image release failures.
    }
    try {
      if (packer) {
        await packer.release();
      }
    } catch {
      // Ignore native image release failures.
    }
  }
}

export async function readPhotoBytes(photo: Upload): Promise<ArrayBuffer> {
  try {
    const file = await fs.open(photo.uri, fs.OpenMode.READ_ONLY);
    try {
      const size = (await fs.stat(file.fd)).size;
      if (size <= 0 || size !== photo.sizeBytes) {
        throw new Error('图片已变化，请重新选择');
      }
      const buffer = new ArrayBuffer(size);
      if (await fs.read(file.fd, buffer) !== size) {
        throw new Error('图片未能完整读取，请重新选择');
      }
      return buffer;
    } finally {
      await fs.close(file);
    }
  } catch (e) {
    const reason = (e as Error).message ?? '';
    throw new Error(/^图片/.test(reason) ? reason : '图片无法读取，请重新选择');
  }
}
