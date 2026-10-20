import { getEngine } from '../core/engine.js';
import type { Mounted } from './renderer.js';
import type { RenderNode } from '../core/session.js';

type Index = InstanceType<ReturnType<typeof getEngine>['WasmHeightIndex']>;
interface Rows {
  index: Index;
  children: readonly RenderNode[];
  width?: number;
}
const indexes = new WeakMap<Mounted, Rows>();
function rows(value: Mounted, width?: number): Rows {
  let rows = indexes.get(value);
  if (!rows) {
    rows = { index: new (getEngine().WasmHeightIndex)(), children: [] };
    indexes.set(value, rows);
    const index = rows.index;
    value.controller.signal.addEventListener('abort', () => index.free(), { once: true });
  }
  const resized = width !== undefined && width !== rows.width;
  if (rows.children !== value.node.children || resized) {
    rows.index.reset(JSON.stringify(value.node.children.map((child) => child.id)), 64, resized);
    rows.children = value.node.children;
    if (width !== undefined) rows.width = width;
  }
  return rows;
}
export function captureList(value: Mounted) {
  const scroll = value.content as HTMLElement;
  const origin = Math.max(0, scroll.scrollTop);
  const anchor = JSON.parse(rows(value).index.anchor(origin));
  value.extra.listAnchor = anchor ? { ...anchor, origin } : undefined;
}
export function listWindow(value: Mounted) {
  const scroll = value.content as HTMLElement;
  const window = JSON.parse(
    rows(value).index.window(Math.max(0, scroll.scrollTop), scroll.clientHeight || 300, 300, 128),
  );
  value.extra.totalHeight = window.total;
  return value.node.children.slice(window.start, window.end);
}
export function measureList(
  value: Mounted,
  width: number,
  measure: (child: Mounted) => { height: number },
) {
  const { index } = rows(value, width);
  for (const child of value.children) index.set_height(child.node.id, measure(child).height);
  const total = index.total();
  value.childHost.style.height = `${total}px`;
  value.childHost.style.width = `${width}px`;
  for (const child of value.children) {
    child.element.style.left = '0px';
    child.element.style.top = `${index.offset(child.node.id) ?? 0}px`;
  }
  const anchor = value.extra.listAnchor;
  const offset = anchor ? index.offset(anchor.id) : undefined;
  if (offset !== undefined) value.extra.listPendingDelta = offset - anchor.offset - anchor.origin;
  value.extra.totalHeight = total;
}
