import { fail } from '../core/value.js';

const textProperties = [
  'font',
  'line-height',
  'letter-spacing',
  'word-spacing',
  'white-space',
  'text-transform',
  'text-indent',
  'word-break',
  'overflow-wrap',
  'direction',
  'box-sizing',
  'display',
  'padding-top',
  'padding-right',
  'padding-bottom',
  'padding-left',
  'border-top-width',
  'border-right-width',
  'border-bottom-width',
  'border-left-width',
  'min-width',
  'max-width',
  'min-height',
  'max-height',
  '-webkit-line-clamp',
  'font-feature-settings',
  'font-variation-settings',
];
export function textMeasurementStyle(element: HTMLElement | SVGElement): string {
  const css = getComputedStyle(element);
  return JSON.stringify(textProperties.map((property) => css.getPropertyValue(property)));
}

/** Browser-shaped text sizes, shared across equivalent leaves and proposals.
 * Cache numbers only. Keys include computed typography; font loading clears it.
 */
export class IntrinsicMeasurements {
  private entries = new Map<string, { width: number; height: number }>();
  private bytes = 0;
  clear() {
    this.entries.clear();
    this.bytes = 0;
  }
  measure(key: string, read: () => { width: number; height: number }) {
    const cached = this.entries.get(key);
    if (cached) return cached;
    const size = read();
    if (
      !Number.isFinite(size.width) ||
      !Number.isFinite(size.height) ||
      size.width < 0 ||
      size.height < 0
    )
      fail('Invalid native text measurement', 'layoutError');
    const bytes = key.length * 2 + 64;
    if (bytes <= 512 * 1024) {
      while (this.entries.size && (this.entries.size >= 512 || this.bytes + bytes > 512 * 1024)) {
        const oldest = this.entries.keys().next().value!;
        this.bytes -= oldest.length * 2 + 64;
        this.entries.delete(oldest);
      }
      this.entries.set(key, { width: size.width, height: size.height });
      this.bytes += bytes;
    }
    return size;
  }
}
