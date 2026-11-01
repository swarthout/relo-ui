import type { Mounted } from './renderer.js';
import type { PrimitiveHost } from './primitives.js';
export function initializeRange(value: Mounted, host: PrimitiveHost) {
  const container = value.content as HTMLElement;
  container.classList.add('relo-range');
  const track = document.createElement('div');
  track.className = 'relo-range-track';
  const fill = document.createElement('div');
  fill.className = 'relo-range-fill';
  track.append(fill);
  container.append(track);
  value.extra.rangeFill = fill;
  let dragging: number | undefined;
  const set = (index: number, number: number) => {
    const props = value.node.props,
      values = Array.isArray(props.value) ? [...props.value] : [props.value],
      min = props.min ?? 0,
      max = props.max ?? 100,
      step = props.step ?? 1;
    values[index] = Math.max(
      index ? values[0] : min,
      Math.min(
        index === 0 && values.length === 2 ? values[1] : max,
        min + Math.round((number - min) / step) * step,
      ),
    );
    values[index] = Number(values[index].toPrecision(12));
    host.dispatch(value, 'change', { value: Array.isArray(props.value) ? values : values[0] });
  };
  value.extra.rangeSet = set;
  const coordinate = (event: PointerEvent) => {
    const r = container.getBoundingClientRect(),
      rtl = getComputedStyle(container).direction === 'rtl';
    const fraction = Math.max(
      0,
      Math.min(1, (event.clientX - r.left - 12) / Math.max(1, r.width - 24)),
    );
    return (
      (value.node.props.min ?? 0) +
      (rtl ? 1 - fraction : fraction) *
        ((value.node.props.max ?? 100) - (value.node.props.min ?? 0))
    );
  };
  container.addEventListener(
    'pointerdown',
    (event) => {
      if (value.extra.disabled || event.button !== 0) return;
      value.extra.directManipulation = true;
      if ((event.target as Element).closest('input')) return;
      event.preventDefault();
      const next = coordinate(event),
        values = Array.isArray(value.node.props.value)
          ? value.node.props.value
          : [value.node.props.value];
      dragging =
        values.length === 2 && Math.abs(values[1] - next) < Math.abs(values[0] - next) ? 1 : 0;
      (container.querySelectorAll('input')[dragging] as HTMLInputElement).focus();
      container.setPointerCapture(event.pointerId);
      set(dragging, next);
    },
    { signal: value.controller.signal },
  );
  container.addEventListener(
    'pointermove',
    (event) => {
      if (dragging !== undefined) set(dragging, coordinate(event));
    },
    { signal: value.controller.signal },
  );
  for (const name of ['pointerup', 'pointercancel'])
    container.addEventListener(
      name,
      () => {
        dragging = undefined;
        value.extra.directManipulation = false;
      },
      { signal: value.controller.signal },
    );
}
export function updateRange(value: Mounted) {
  const props = value.node.props,
    values = Array.isArray(props.value) ? props.value : [props.value],
    container = value.content as HTMLElement;
  let inputs = [...container.querySelectorAll('input')];
  while (inputs.length > values.length) inputs.pop()!.remove();
  values.forEach((current: number, index: number) => {
    let input = inputs[index];
    if (!input) {
      input = document.createElement('input');
      input.type = 'range';
      container.append(input);
      input.addEventListener('input', () => value.extra.rangeSet(index, input.valueAsNumber), {
        signal: value.controller.signal,
      });
    }
    input.min = String(props.min ?? 0);
    input.max = String(props.max ?? 100);
    input.step = String(props.step ?? 1);
    input.value = String(current);
    input.disabled = value.extra.disabled;
    input.setAttribute(
      'aria-label',
      values.length === 1 ? props.label : `${props.label} ${index ? 'maximum' : 'minimum'}`,
    );
    input.setAttribute('aria-valuemin', String(index ? values[0] : (props.min ?? 0)));
    input.setAttribute(
      'aria-valuemax',
      String(index === 0 && values.length === 2 ? values[1] : (props.max ?? 100)),
    );
  });
  paintRange(value, values);
}
/** Keep the fill and thumbs on the same presentation sample during value motion. */
export function paintRange(value: Mounted, values: number[]) {
  const props = value.node.props,
    min = props.min ?? 0,
    max = props.max ?? 100,
    span = max - min || 1,
    displayed = values.map((sample) => Math.max(min, Math.min(max, sample))),
    width = value.extra.targetGeometry?.width ?? value.content?.clientWidth ?? 0,
    direction = value.extra.direction === 'rtl' ? -1 : 1;
  value.content?.querySelectorAll('input').forEach((input, index) => {
    // Keep the native value at the logical destination for keyboard interaction.
    // Move only its painted thumb; native step rounding must not quantize motion.
    const offset =
      ((displayed[index] - input.valueAsNumber) / span) * Math.max(0, width - 24) * direction;
    input.style.setProperty('--relo-range-offset', `${offset}px`);
  });
  const start = displayed.length === 2 ? (displayed[0] - min) / span : 0,
    end = (displayed.at(-1)! - min) / span;
  Object.assign(value.extra.rangeFill.style, {
    insetInlineStart: `${start * 100}%`,
    width: `${(end - start) * 100}%`,
  });
}
/** Scrollbar also keeps its native keyboard value separate from presentation. */
export function paintScrollbar(value: Mounted, sample: number) {
  const input = value.content as HTMLInputElement,
    horizontal = value.node.props.axis === 'horizontal',
    extent = horizontal ? input.clientWidth : input.clientHeight,
    fraction = Math.max(0, Math.min(1, value.node.props.thumbFraction ?? 0.2)),
    offset =
      (Math.max(0, Math.min(1, sample)) - input.valueAsNumber) *
      extent *
      (1 - fraction) *
      (value.extra.direction === 'rtl' ? -1 : 1);
  input.style.setProperty('--relo-thumb-width', horizontal ? `${fraction * 100}%` : '4px');
  input.style.setProperty('--relo-thumb-height', horizontal ? '4px' : `${fraction * 100}%`);
  input.style.setProperty('--relo-track-width', horizontal ? '100%' : '4px');
  input.style.setProperty('--relo-track-height', horizontal ? '4px' : '100%');
  input.style.setProperty('--relo-scrollbar-offset', `${offset}px`);
  input.style.setProperty('--relo-scrollbar-x', horizontal ? `${offset}px` : '0px');
  input.style.setProperty('--relo-scrollbar-y', horizontal ? '0px' : `${offset}px`);
  input.setAttribute('aria-valuenow', String(value.node.props.value));
}
export const rangeCSS = `
.relo-surface .relo-range{position:relative;width:100%;height:48px;touch-action:none}
.relo-surface .relo-range-track{position:absolute;inset-inline:12px;top:calc(50% - 2px);height:4px;border-radius:2px;background:var(--relo-input-border)}
.relo-surface .relo-range-fill{position:absolute;top:0;height:4px;border-radius:2px;background:var(--relo-accent)}
.relo-surface .relo-range input{position:absolute;inset:0;width:100%;height:100%;margin:0;appearance:none;background:transparent;pointer-events:none;padding:0;border:0;accent-color:var(--relo-accent)}
.relo-surface .relo-range input::-webkit-slider-runnable-track{background:transparent;height:4px}
.relo-surface .relo-range input::-moz-range-track{background:transparent;height:4px}
.relo-surface .relo-range input::-webkit-slider-thumb{appearance:none;width:24px;height:24px;border-radius:50%;background:var(--relo-accent);border:2px solid var(--relo-input-background);pointer-events:auto;margin-top:-10px;cursor:grab;transform:translateX(var(--relo-range-offset,0px))}
.relo-surface .relo-range input::-moz-range-thumb{width:20px;height:20px;border-radius:50%;background:var(--relo-accent);border:2px solid var(--relo-input-background);pointer-events:auto;cursor:grab;transform:translateX(var(--relo-range-offset,0px))}
.relo-surface .relo-range input:focus-visible{outline:0}
.relo-surface .relo-range input:focus-visible::-webkit-slider-thumb{outline:2px solid var(--relo-accent);outline-offset:3px}
.relo-surface .relo-range input:focus-visible::-moz-range-thumb{outline:2px solid var(--relo-accent);outline-offset:3px}
`;
