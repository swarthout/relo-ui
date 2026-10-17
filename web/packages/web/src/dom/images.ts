import { fail } from '../core/value.js';
import type { Mounted } from './renderer.js';
export interface RemoteImageRequest {
  readonly source: string;
  readonly width: number;
  readonly height: number;
  readonly signal: AbortSignal;
}
export interface RemoteImageResource {
  readonly url: string;
  readonly width: number;
  readonly height: number;
  release(): void;
}
export type RemoteImageLoader = (request: RemoteImageRequest) => Promise<RemoteImageResource>;
export interface ImageLoaderOptions {
  maxResponseBytes?: number;
  maxSourcePixels?: number;
  maxDecodedPixels?: number;
  maxTargetDimension?: number;
  cacheBytes?: number;
  concurrency?: number;
  timeoutMs?: number;
}
interface CacheEntry {
  url: string;
  width: number;
  height: number;
  bytes: number;
  references: number;
  cached: boolean;
}
function abort() {
  return new DOMException('Image request cancelled', 'AbortError');
}
function releaseResource(resource?: RemoteImageResource) {
  try {
    resource?.release();
  } catch {
    // Host cleanup must not interrupt renderer disposal or the next request.
  }
}
function raster(bytes: Uint8Array) {
  const ascii = (a: number, b: number) => String.fromCharCode(...bytes.subarray(a, b));
  return (
    (bytes[0] === 137 && ascii(1, 4) === 'PNG') ||
    (bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) ||
    /^GIF8[79]a$/.test(ascii(0, 6)) ||
    (ascii(0, 4) === 'RIFF' && ascii(8, 12) === 'WEBP') ||
    (ascii(4, 8) === 'ftyp' && /avif|avis/.test(ascii(8, 32))) ||
    ascii(0, 2) === 'BM' ||
    (bytes[0] === 0 && bytes[1] === 0 && [1, 2].includes(bytes[2]) && bytes[3] === 0)
  );
}
export class DefaultImageLoader {
  static readonly shared = new DefaultImageLoader();
  private readonly options: Required<ImageLoaderOptions>;
  private readonly cache = new Map<string, CacheEntry>();
  private bytes = 0;
  private active = 0;
  private readonly waiting = new Set<() => void>();
  constructor(options: ImageLoaderOptions = {}) {
    if (
      Object.keys(options).some(
        (key) =>
          ![
            'maxResponseBytes',
            'maxSourcePixels',
            'maxDecodedPixels',
            'maxTargetDimension',
            'cacheBytes',
            'concurrency',
            'timeoutMs',
          ].includes(key),
      )
    )
      fail('Unknown image loader limit');
    this.options = {
      maxResponseBytes: 8 * 1024 * 1024,
      maxSourcePixels: 64_000_000,
      maxDecodedPixels: 4_000_000,
      maxTargetDimension: 2048,
      cacheBytes: 16 * 1024 * 1024,
      concurrency: 4,
      timeoutMs: 5000,
      ...options,
    };
    for (const [key, value] of Object.entries(this.options))
      if (
        !Number.isSafeInteger(value) ||
        value < (key === 'cacheBytes' ? 0 : 1) ||
        value >
          (key === 'concurrency'
            ? 16
            : key === 'maxTargetDimension'
              ? 8192
              : key === 'timeoutMs'
                ? 60_000
                : 128 * 1024 * 1024)
      )
        fail('Invalid image loader limit');
  }
  private acquire(signal: AbortSignal): Promise<() => void> {
    return new Promise((resolve, reject) => {
      const cancel = () => {
        this.waiting.delete(ready);
        reject(abort());
      };
      const ready = () => {
        if (signal.aborted) {
          cancel();
          return;
        }
        if (this.active >= this.options.concurrency) return;
        this.waiting.delete(ready);
        signal.removeEventListener('abort', cancel);
        this.active++;
        let released = false;
        resolve(() => {
          if (released) return;
          released = true;
          this.active--;
          for (const next of this.waiting) next();
        });
      };
      signal.addEventListener('abort', cancel, { once: true });
      this.waiting.add(ready);
      ready();
    });
  }
  private resource(entry: CacheEntry): RemoteImageResource {
    entry.references++;
    let released = false;
    return {
      url: entry.url,
      width: entry.width,
      height: entry.height,
      release: () => {
        if (released) return;
        released = true;
        entry.references--;
        if (!entry.cached && !entry.references) URL.revokeObjectURL(entry.url);
      },
    };
  }
  private remove(key: string, entry: CacheEntry) {
    this.cache.delete(key);
    this.bytes -= entry.bytes;
    entry.cached = false;
    if (!entry.references) URL.revokeObjectURL(entry.url);
  }
  clearMemoryCache() {
    for (const [key, entry] of this.cache) this.remove(key, entry);
  }
  readonly load: RemoteImageLoader = async (request) => {
    const { source, width, height } = request;
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0)
      fail('Invalid image size');
    const original = new URL(source);
    if (!['http:', 'https:'].includes(original.protocol)) fail('Invalid image protocol');
    const targetWidth = Math.min(this.options.maxTargetDimension, Math.max(1, Math.ceil(width))),
      targetHeight = Math.min(this.options.maxTargetDimension, Math.max(1, Math.ceil(height))),
      key = `${source}|${targetWidth}|${targetHeight}`;
    request.signal.throwIfAborted();
    const cached = this.cache.get(key);
    if (cached) {
      this.cache.delete(key);
      this.cache.set(key, cached);
      return this.resource(cached);
    }
    const signal = AbortSignal.any([request.signal, AbortSignal.timeout(this.options.timeoutMs)]),
      release = await this.acquire(signal);
    try {
      const response = await fetch(original, { signal, credentials: 'omit', redirect: 'follow' });
      if (
        !response.ok ||
        response.type === 'opaque' ||
        (original.protocol === 'https:' && new URL(response.url).protocol !== 'https:')
      )
        fail('Image unavailable');
      const declared = Number(response.headers.get('content-length'));
      if (declared > this.options.maxResponseBytes) fail('Image response limit');
      const reader = response.body?.getReader();
      if (!reader) fail('Image body unavailable');
      const chunks: Uint8Array<ArrayBuffer>[] = [];
      let count = 0;
      try {
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          count += value.length;
          if (count > this.options.maxResponseBytes) {
            await reader.cancel();
            fail('Image response limit');
          }
          chunks.push(value);
        }
      } finally {
        reader.releaseLock();
      }
      const first = new Uint8Array(Math.min(count, 32));
      let cursor = 0;
      for (const chunk of chunks) {
        const piece = chunk.subarray(0, first.length - cursor);
        first.set(piece, cursor);
        cursor += piece.length;
        if (cursor === first.length) break;
      }
      if (!raster(first)) fail('Unsupported raster image');
      const blob = new Blob(chunks, {
          type: response.headers.get('content-type') ?? 'application/octet-stream',
        }),
        temporary = URL.createObjectURL(blob),
        image = new Image();
      try {
        await new Promise<void>((resolve, reject) => {
          const cancel = () => {
            image.src = '';
            reject(abort());
          };
          signal.addEventListener('abort', cancel, { once: true });
          image.onload = () => {
            signal.removeEventListener('abort', cancel);
            resolve();
          };
          image.onerror = () => {
            signal.removeEventListener('abort', cancel);
            reject(new Error('Image decode failed'));
          };
          image.src = temporary;
          if (signal.aborted) cancel();
        });
        signal.throwIfAborted();
        const sw = image.naturalWidth,
          sh = image.naturalHeight;
        if (sw < 1 || sh < 1 || sw > 32768 || sh > 32768 || sw * sh > this.options.maxSourcePixels)
          fail('Image dimension limit');
        const scale = Math.min(
            1,
            Math.max(targetWidth / sw, targetHeight / sh),
            this.options.maxTargetDimension / sw,
            this.options.maxTargetDimension / sh,
            Math.sqrt(this.options.maxDecodedPixels / (sw * sh)),
          ),
          w = Math.max(1, Math.floor(sw * scale)),
          h = Math.max(1, Math.floor(sh * scale));
        const canvas = document.createElement('canvas');
        canvas.width = w;
        canvas.height = h;
        const context = canvas.getContext('2d');
        if (!context) fail('Image canvas unavailable');
        const bitmap =
          typeof createImageBitmap === 'function'
            ? await createImageBitmap(blob, {
                resizeWidth: w,
                resizeHeight: h,
                resizeQuality: 'high',
              })
            : undefined;
        try {
          context.drawImage(bitmap ?? image, 0, 0, w, h);
        } finally {
          bitmap?.close();
        }
        const decoded = await new Promise<Blob>((resolve, reject) =>
          canvas.toBlob(
            (blob) => (blob ? resolve(blob) : reject(new Error('Image encode failed'))),
            'image/png',
          ),
        );
        canvas.width = canvas.height = 0;
        signal.throwIfAborted();
        const entry: CacheEntry = {
          url: URL.createObjectURL(decoded),
          width: w,
          height: h,
          bytes: w * h * 4,
          references: 0,
          cached: false,
        };
        if (entry.bytes <= this.options.cacheBytes) {
          while (
            (this.bytes + entry.bytes > this.options.cacheBytes || this.cache.size >= 256) &&
            this.cache.size
          ) {
            const key = this.cache.keys().next().value!,
              old = this.cache.get(key)!;
            this.remove(key, old);
          }
          const replaced = this.cache.get(key);
          if (replaced) this.remove(key, replaced);
          entry.cached = true;
          this.cache.set(key, entry);
          this.bytes += entry.bytes;
        }
        return this.resource(entry);
      } finally {
        image.src = '';
        URL.revokeObjectURL(temporary);
      }
    } finally {
      release();
    }
  };
}
export class MountedImage {
  private request?: AbortController;
  private resource?: RemoteImageResource;
  private generation = 0;
  private key = '';
  private intersecting = false;
  private visible = true;
  private loader?: RemoteImageLoader;
  private readonly observer: IntersectionObserver;
  private readonly status: HTMLElement;
  constructor(
    private readonly value: Mounted,
    private readonly changed: (success: boolean) => void,
  ) {
    const image = value.content as HTMLImageElement;
    image.loading = 'eager';
    image.hidden = true;
    this.status = document.createElement('div');
    this.status.className = 'relo-image-status';
    this.status.setAttribute('aria-hidden', 'true');
    this.status.dataset.phase = 'loading';
    value.element.append(this.status);
    this.observer = new IntersectionObserver((entries) => {
      this.intersecting = entries[0]?.isIntersecting ?? false;
      this.sync();
    });
    this.observer.observe(value.element);
    value.controller.signal.addEventListener('abort', () => this.dispose(), { once: true });
  }
  private source = '';
  private width = 0;
  private height = 0;
  update(
    source: string,
    loader: RemoteImageLoader,
    width: number,
    height: number,
    visible: boolean,
  ) {
    this.source = source;
    this.loader = loader;
    this.width = Math.ceil(width * devicePixelRatio);
    this.height = Math.ceil(height * devicePixelRatio);
    this.visible = visible;
    this.status.hidden =
      this.value.node.props.placeholder === 'none' ||
      !(this.value.content as HTMLImageElement).hidden;
    this.sync();
  }
  private cancel() {
    this.request?.abort();
    this.request = undefined;
    this.generation++;
    releaseResource(this.resource);
    this.resource = undefined;
    const image = this.value.content as HTMLImageElement;
    image.removeAttribute('src');
    image.hidden = true;
    this.key = '';
  }
  private sync() {
    if (this.value.controller.signal.aborted) return;
    if (!this.visible || !this.intersecting || document.hidden || !this.width || !this.height) {
      this.cancel();
      return;
    }
    const key = `${this.source}|${this.width}|${this.height}`;
    if (key === this.key && this.loader === this.value.extra.imageLoader) return;
    this.cancel();
    this.key = key;
    this.value.extra.imageLoader = this.loader;
    const request = new AbortController();
    this.request = request;
    const generation = this.generation;
    this.status.hidden = this.value.node.props.placeholder === 'none';
    this.status.dataset.phase = 'loading';
    this.status.textContent = '';
    void (async () => {
      try {
        const resource = await this.loader!({
          source: this.source,
          width: this.width,
          height: this.height,
          signal: request.signal,
        });
        if (request.signal.aborted || generation !== this.generation) {
          releaseResource(resource);
          return;
        }
        if (resource && typeof resource.release === 'function') this.resource = resource;
        if (
          !resource ||
          typeof resource.release !== 'function' ||
          !Number.isFinite(resource.width) ||
          !Number.isFinite(resource.height) ||
          resource.width <= 0 ||
          resource.height <= 0 ||
          !['blob:', 'http:', 'https:', 'data:'].includes(
            new URL(resource.url, document.baseURI).protocol,
          )
        )
          throw new Error('Invalid image resource');
        this.resource = resource;
        const image = this.value.content as HTMLImageElement;
        await new Promise<void>((resolve, reject) => {
          const cancel = () => {
            image.onload = image.onerror = null;
            reject(abort());
          };
          request.signal.addEventListener('abort', cancel, { once: true });
          image.onload = () => {
            request.signal.removeEventListener('abort', cancel);
            resolve();
          };
          image.onerror = () => {
            request.signal.removeEventListener('abort', cancel);
            reject(new Error('Image unavailable'));
          };
          image.src = resource.url;
        });
        if (request.signal.aborted || generation !== this.generation) return;
        image.hidden = false;
        this.status.hidden = true;
        this.changed(true);
      } catch {
        if (request.signal.aborted || generation !== this.generation) return;
        releaseResource(this.resource);
        this.resource = undefined;
        const image = this.value.content as HTMLImageElement;
        image.hidden = true;
        image.removeAttribute('src');
        this.status.hidden = this.value.node.props.placeholder === 'none';
        this.status.dataset.phase = 'error';
        this.status.textContent = 'Image unavailable';
        this.changed(false);
      }
    })();
  }
  dispose() {
    this.observer.disconnect();
    this.cancel();
    this.status.remove();
  }
}
export const imageCSS = `
.relo-surface .relo-image-status{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;background:var(--relo-input-background);color:var(--relo-input-border);font-size:.8em;pointer-events:none}
.relo-surface .relo-image-status[hidden],.relo-surface img[hidden]{display:none!important}
`;
