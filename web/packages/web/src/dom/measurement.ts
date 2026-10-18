/** Persistent geometry snapshots share child snapshots across layout proposals.
 * Paint and the parent's placement of a child are deliberately excluded.
 */
export interface GeometrySnapshot {
  frames: { element: HTMLElement; values: string[] }[];
  children: { snapshot: GeometrySnapshot; left: string; top: string }[];
  bytes: number;
}
const properties = ['width', 'height', 'left', 'top', 'position'] as const;
const applied = new WeakMap<HTMLElement, GeometrySnapshot>();
const previous = new WeakMap<HTMLElement, GeometrySnapshot>();
export function invalidateGeometry(element: HTMLElement) {
  applied.delete(element);
}
export function geometryApplied(element: HTMLElement, snapshot: GeometrySnapshot) {
  return applied.get(element) === snapshot;
}

export function captureGeometry(
  elements: (HTMLElement | SVGElement | undefined)[],
  children: { element: HTMLElement; snapshot?: GeometrySnapshot }[],
): GeometrySnapshot {
  const frames = [...new Set(elements)]
    .filter((element): element is HTMLElement => element instanceof HTMLElement)
    .map((element) => ({ element, values: properties.map((name) => element.style[name]) }));
  const snapshots = children.flatMap(({ element, snapshot }) =>
    snapshot
      ? [
          {
            snapshot,
            left: element.style.left,
            top: element.style.top,
          },
        ]
      : [],
  );
  // The root's placement belongs to its parent, not to this measurement.
  frames[0].values[2] = frames[0].values[3] = '';
  const root = frames[0].element,
    prior = previous.get(root);
  if (
    prior &&
    prior.frames.length === frames.length &&
    prior.children.length === snapshots.length &&
    frames.every(
      (frame, index) =>
        frame.element === prior.frames[index].element &&
        frame.values.every((value, part) => value === prior.frames[index].values[part]),
    ) &&
    snapshots.every(
      (child, index) =>
        child.snapshot === prior.children[index].snapshot &&
        child.left === prior.children[index].left &&
        child.top === prior.children[index].top,
    )
  ) {
    applied.set(root, prior);
    return prior;
  }
  const result = {
    frames,
    children: snapshots,
    // Charge descendants conservatively even when shared by several proposals.
    bytes:
      frames.reduce((sum, frame) => sum + 128 + frame.values.join('').length * 2, 0) +
      snapshots.reduce((sum, child) => sum + child.snapshot.bytes + 64, 0),
  };
  applied.set(root, result);
  previous.set(root, result);
  return result;
}

export function restoreGeometry(snapshot: GeometrySnapshot): void {
  const root = snapshot.frames[0].element;
  if (applied.get(root) === snapshot) return;
  for (const frame of snapshot.frames)
    properties.forEach((name, index) => {
      if (frame.element === root && (name === 'left' || name === 'top')) return;
      if (frame.element.style[name] !== frame.values[index])
        frame.element.style[name] = frame.values[index];
    });
  for (const child of snapshot.children) {
    restoreGeometry(child.snapshot);
    const root = child.snapshot.frames[0].element;
    if (root.style.left !== child.left) root.style.left = child.left;
    if (root.style.top !== child.top) root.style.top = child.top;
  }
  applied.set(root, snapshot);
  previous.set(root, snapshot);
}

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
    const size = read(),
      bytes = key.length * 2 + 64;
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
