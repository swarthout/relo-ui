import type { Mounted } from './renderer.js';
import type { PrimitiveHost } from './primitives.js';
import { fail, type JsonValue } from '../core/value.js';

function metrics(value: Mounted) {
  const element = value.content as HTMLElement,
    horizontal = value.node.props.axis === 'horizontal',
    viewport = horizontal ? element.clientWidth : element.clientHeight,
    content = horizontal ? element.scrollWidth : element.scrollHeight,
    max = Math.max(0, content - viewport),
    rtl = horizontal && getComputedStyle(element).direction === 'rtl',
    offset = Math.max(
      0,
      Math.min(
        max,
        horizontal ? (rtl ? max + element.scrollLeft : element.scrollLeft) : element.scrollTop,
      ),
    );
  return { element, horizontal, viewport, content, max, offset, rtl };
}
export function initializeScroll(value: Mounted, host: PrimitiveHost) {
  const element = value.content as HTMLElement;
  element.addEventListener(
    'scroll',
    () => {
      const m = metrics(value);
      report(value, host);
      if (value.node.props.paging) {
        clearTimeout(value.extra.scrollTimer);
        value.extra.scrollTimer = setTimeout(() => {
          const m = metrics(value),
            physical = Math.round(m.offset / Math.max(1, m.viewport));
          setOffset(value, physical * m.viewport);
          reportPage(value, host);
        }, 100);
      }
    },
    { signal: value.controller.signal },
  );
  value.controller.signal.addEventListener('abort', () => clearTimeout(value.extra.scrollTimer));
}
export function captureScroll(value: Mounted) {
  const m = metrics(value);
  value.extra.wasAtEnd = m.offset >= m.max - 2;
  if (!m.horizontal) {
    const viewport = m.element.getBoundingClientRect();
    const rows = value.children.length === 1 ? value.children[0].children : value.children;
    const first = rows.find((child) => child.element.getBoundingClientRect().bottom > viewport.top);
    if (first)
      value.extra.anchor = {
        id: first.node.id,
        offset: first.element.getBoundingClientRect().top - viewport.top,
      };
  }
}
function setOffset(value: Mounted, offset: number) {
  const m = metrics(value),
    clamped = Math.max(0, Math.min(m.max, offset));
  if (m.horizontal) m.element.scrollLeft = m.rtl ? clamped - m.max : clamped;
  else m.element.scrollTop = clamped;
}
function report(value: Mounted, host: PrimitiveHost) {
  const m = metrics(value),
    payload = {
      offset: m.offset,
      atEnd: m.offset >= m.max - 2,
      content: m.content,
      viewport: m.viewport,
    },
    key = JSON.stringify(payload);
  if (m.viewport > 0 && key !== value.extra.metrics) {
    value.extra.metrics = key;
    queueMicrotask(() => host.dispatch(value, 'scroll', payload));
  }
}
function reportPage(value: Mounted, host: PrimitiveHost) {
  const m = metrics(value);
  if (!value.node.props.paging || !m.viewport) return;
  const count = Math.max(1, Math.ceil(m.content / m.viewport)),
    physical = Math.max(0, Math.min(count - 1, Math.round(m.offset / m.viewport))),
    index = value.node.props.pageExtent === 'viewport' && m.rtl ? count - 1 - physical : physical,
    key = `${index}:${count}`;
  value.extra.currentPage = index;
  if (key !== value.extra.pageMetrics) {
    value.extra.pageMetrics = key;
    queueMicrotask(() => host.dispatch(value, 'pageChange', { index, count }));
  }
}
export function finishScroll(value: Mounted, host: PrimitiveHost) {
  const m = metrics(value),
    props = value.node.props;
  m.element.style.scrollbarWidth = props.indicators === false ? 'none' : 'auto';
  if (props.paging) {
    const count = Math.max(1, Math.ceil(m.content / Math.max(1, m.viewport))),
      bound = props.page;
    if (bound !== value.extra.boundPage || m.viewport !== value.extra.pageViewport) {
      const page = Math.max(
        0,
        Math.min(
          count - 1,
          bound !== value.extra.boundPage
            ? (bound ?? value.extra.currentPage ?? 0)
            : (value.extra.currentPage ?? bound ?? 0),
        ),
      );
      setOffset(
        value,
        (props.pageExtent === 'viewport' && m.rtl ? count - 1 - page : page) * m.viewport,
      );
      value.extra.boundPage = bound;
      value.extra.pageViewport = m.viewport;
    }
    reportPage(value, host);
  } else if (!m.horizontal) {
    if (props.follow === 'end' && value.extra.wasAtEnd !== false) setOffset(value, m.max);
    else if (value.extra.anchor) {
      const anchor = host.find(value.extra.anchor.id);
      if (anchor) {
        const delta =
          anchor.element.getBoundingClientRect().top -
          m.element.getBoundingClientRect().top -
          value.extra.anchor.offset;
        if (Math.abs(delta) > 0.5) m.element.scrollTop += delta;
      }
    }
  }
  report(value, host);
}
export function scrollCommand(value: Mounted, payload: JsonValue) {
  if (
    !payload ||
    typeof payload !== 'object' ||
    Array.isArray(payload) ||
    Object.keys(payload).some((key) => !['x', 'y', 'edge'].includes(key))
  )
    fail('Invalid scroll arguments');
  const input = payload as Record<string, JsonValue>,
    m = metrics(value);
  for (const key of ['x', 'y'])
    if (
      input[key] !== undefined &&
      (typeof input[key] !== 'number' || (input[key] as number) < 0 || (input[key] as number) > 1e6)
    )
      fail('Invalid scroll coordinate');
  if (input.edge !== undefined) {
    if (!['start', 'end'].includes(input.edge as string)) fail('Invalid scroll edge');
    setOffset(value, input.edge === 'end' ? m.max : 0);
  } else {
    let offset = (m.horizontal ? input.x : input.y) as number | undefined;
    offset ??= 0;
    if (value.node.props.paging) offset = Math.round(offset / Math.max(1, m.viewport)) * m.viewport;
    setOffset(value, offset);
  }
}
