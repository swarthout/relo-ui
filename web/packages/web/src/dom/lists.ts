import type { Mounted } from './renderer.js';
export function captureList(value: Mounted) {
  const scroll = value.content as HTMLElement,
    heights = value.extra.rowSizes as Map<string, number> | undefined;
  if (!heights) return;
  let offset = 0;
  for (const node of value.node.children) {
    const height = heights.get(node.id) ?? 64;
    if (offset + height > scroll.scrollTop || node === value.node.children.at(-1)) {
      value.extra.listAnchor = { id: node.id, offset: offset - scroll.scrollTop };
      break;
    }
    offset += height;
  }
}
export function listWindow(value: Mounted) {
  const scroll = value.content as HTMLElement,
    heights = value.extra.rowSizes as Map<string, number>,
    children = value.node.children,
    ids = new Set(children.map((child) => child.id));
  for (const key of heights.keys()) if (!ids.has(key)) heights.delete(key);
  let offset = 0,
    start = 0,
    end = children.length;
  const top = Math.max(0, scroll.scrollTop - 300),
    bottom = scroll.scrollTop + (scroll.clientHeight || 300) + 300;
  for (let i = 0; i < children.length; i++) {
    const previous = offset;
    offset += heights.get(children[i].id) ?? 64;
    if (offset < top) start = i + 1;
    if (previous < bottom) end = i + 1;
  }
  value.extra.totalHeight = offset;
  return children.slice(start, Math.min(end, start + 128));
}
export function measureList(
  value: Mounted,
  width: number,
  measure: (child: Mounted) => { height: number },
) {
  const scroll = value.content as HTMLElement,
    heights = value.extra.rowSizes as Map<string, number>;
  if (value.extra.rowWidth !== width) {
    heights.clear();
    value.extra.rowWidth = width;
  }
  for (const child of value.children) heights.set(child.node.id, measure(child).height);
  let offset = 0;
  const offsets = new Map<string, number>();
  for (const child of value.node.children) {
    offsets.set(child.id, offset);
    offset += heights.get(child.id) ?? 64;
  }
  value.childHost.style.height = `${offset}px`;
  value.childHost.style.width = `${width}px`;
  for (const child of value.children) {
    child.element.style.left = '0px';
    child.element.style.top = `${offsets.get(child.node.id) ?? 0}px`;
  }
  const anchor = value.extra.listAnchor;
  if (anchor && offsets.has(anchor.id))
    value.extra.listPendingOffset = Math.max(0, offsets.get(anchor.id)! - anchor.offset);
  value.extra.totalHeight = offset;
}
