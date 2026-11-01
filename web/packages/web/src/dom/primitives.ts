import { initializePresentation, updatePresentation } from './presentation.js';
import { initializeRange, updateRange, paintScrollbar } from './range.js';
import { equal, fail, type JsonValue } from '../core/value.js';
import type { Mounted } from './renderer.js';

export interface PrimitiveHost {
  dispatch(value: Mounted, event: string, payload?: JsonValue): void;
  requestLayout(): void;
  viewportChanged(): void;
  focusOrigin(): Element | null;
  refresh(): void;
  find(id: string): Mounted | undefined;
}
function control(value: Mounted, element: HTMLElement) {
  value.content = element;
  value.element.append(element);
  element.className = 'relo-control';
}
export function visible(value: Mounted): boolean {
  for (let node: Mounted | undefined = value; node; node = node.parent)
    if (!node.node.shown || (node.node.type === 'Popup' && !node.node.props.value)) return false;
  return true;
}
function group(value: Mounted): Mounted | undefined {
  for (let parent = value.parent; parent; parent = parent.parent)
    if (parent.node.type === 'SelectionGroup') return parent;
}
export function selected(value: Mounted): boolean {
  const owner = group(value),
    props = value.node.props;
  if (owner && props.itemValue !== undefined)
    return owner.node.props.mode === 'multiple'
      ? (owner.node.props.value as JsonValue[]).some((item) => equal(item, props.itemValue))
      : equal(owner.node.props.value, props.itemValue);
  return (
    props.selected === true ||
    (value.node.type === 'Checkable' && props.value === true) ||
    value.parent?.extra.selected === true
  );
}
export function activate(value: Mounted, host: PrimitiveHost) {
  if (!visible(value) || value.node.props.enabled === false) return;
  const props = value.node.props;
  if (value.node.type === 'Checkable') {
    host.dispatch(value, 'change', { value: props.role === 'radio' || props.value !== true });
    return;
  }
  host.dispatch(value, 'press');
  const owner = group(value);
  if (!owner || props.itemValue === undefined) return;
  if (owner.node.props.mode === 'focus') {
    host.dispatch(owner, 'activate', { value: props.itemValue, label: props.label ?? '' });
    return;
  }
  const current = owner.node.props.value;
  const selected = Array.isArray(current) ? current : [];
  const next =
    owner.node.props.mode === 'multiple'
      ? selected.some((item) => equal(item, props.itemValue))
        ? selected.filter((item) => !equal(item, props.itemValue))
        : [...selected, props.itemValue]
      : props.itemValue;
  host.dispatch(owner, 'change', { value: next });
}
function candidates(value: Mounted): Mounted[] {
  const result: Mounted[] = [];
  const walk = (node: Mounted) => {
    if (node.node.type === 'SelectionGroup' && node !== value) return;
    if (
      visible(node) &&
      !node.extra.disabled &&
      (node.node.props.itemValue !== undefined ||
        (value.node.props.mode === 'focus' && node.node.type === 'Checkable'))
    )
      result.push(node);
    node.children.forEach(walk);
  };
  value.children.forEach(walk);
  return result;
}
export function coordinateSelection(value: Mounted, host: PrimitiveHost) {
  if (value.node.type !== 'SelectionGroup') return;
  const items = candidates(value),
    selected =
      items.find((item) => item.node.id === value.extra.rovingId) ??
      items.find((item) =>
        equal(item.node.props.itemValue ?? null, value.node.props.value ?? null),
      ) ??
      items[0];
  for (const item of items) {
    const target = (item.content ?? item.element) as HTMLElement;
    target.tabIndex = item === selected ? 0 : -1;
  }
}
export function initializeAdvanced(value: Mounted, host: PrimitiveHost): boolean {
  const { node, element } = value,
    signal = value.controller.signal;
  const on = (target: EventTarget, event: string, handler: EventListener) =>
    target.addEventListener(event, handler, { signal });
  switch (node.type) {
    case 'Checkable': {
      const button = document.createElement('button');
      button.type = 'button';
      control(value, button);
      value.childHost = button;
      on(button, 'click', () => activate(value, host));
      return true;
    }
    case 'Range': {
      control(value, document.createElement('div'));
      initializeRange(value, host);
      return true;
    }
    case 'Meter': {
      control(value, document.createElement('progress'));
      return true;
    }
    case 'RichText': {
      control(value, document.createElement('span'));
      return true;
    }
    case 'Popup': {
      const dialog = document.createElement('dialog');
      control(value, dialog);
      const child = document.createElement('div');
      child.style.position = 'relative';
      dialog.append(child);
      value.childHost = child;
      initializePresentation(value, host);
      return true;
    }
    case 'SelectionGroup': {
      on(element, 'keydown', (event) => {
        const key = event as KeyboardEvent,
          items = candidates(value);
        if (!items.length) return;
        const current = items.findIndex((item) => item.element.contains(event.target as Node));
        if (current < 0) return;
        const props = value.node.props,
          grid = props.orientation === 'grid',
          horizontal = props.orientation !== 'vertical';
        let index: number | undefined;
        if (key.key === 'Home') index = 0;
        else if (key.key === 'End') index = items.length - 1;
        else if (['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(key.key)) {
          if (
            !grid &&
            (horizontal ? ['ArrowUp', 'ArrowDown'] : ['ArrowLeft', 'ArrowRight']).includes(key.key)
          )
            return;
          let step = grid && ['ArrowUp', 'ArrowDown'].includes(key.key) ? (props.columns ?? 1) : 1;
          if (['ArrowLeft', 'ArrowUp'].includes(key.key)) step = -step;
          if (
            ['ArrowLeft', 'ArrowRight'].includes(key.key) &&
            getComputedStyle(element).direction === 'rtl'
          )
            step = -step;
          index = (current + (step % items.length) + items.length) % items.length;
        } else if (key.key.length === 1 && !key.ctrlKey && !key.metaKey) {
          const now = performance.now(),
            text = key.key.toLocaleLowerCase();
          value.extra.prefix =
            now - (value.extra.prefixTime ?? 0) > 700 || value.extra.prefix === text
              ? text
              : (value.extra.prefix ?? '') + text;
          value.extra.prefixTime = now;
          const ordered = [...items.slice(current + 1), ...items.slice(0, current + 1)];
          const found = ordered.find((item) =>
            (item.node.props.label ?? '').toLocaleLowerCase().startsWith(value.extra.prefix),
          );
          if (found) index = items.indexOf(found);
        }
        if (index !== undefined) {
          key.preventDefault();
          value.extra.rovingId = items[index].node.id;
          ((items[index].content as HTMLElement) ?? items[index].element).focus();
          if (
            props.mode !== 'multiple' &&
            props.activation !== 'manual' &&
            ['Home', 'End', 'ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(key.key)
          )
            activate(items[index], host);
        }
      });
      return true;
    }
    case 'Gesture': {
      let start: { x: number; y: number; id: number } | undefined,
        timer: ReturnType<typeof setTimeout> | undefined,
        active = false;
      const emit = (phase: string, event?: PointerEvent) =>
        host.dispatch(value, 'gesture', {
          phase,
          x: event && start ? event.clientX - start.x : 0,
          y: event && start ? event.clientY - start.y : 0,
        });
      on(element, 'pointerdown', (event) => {
        const pointer = event as PointerEvent;
        if (!visible(value) || value.node.props.enabled === false) return;
        start = { x: pointer.clientX, y: pointer.clientY, id: pointer.pointerId };
        active = false;
        if (value.node.props.kind === 'longPress')
          timer = setTimeout(
            () => {
              active = true;
              emit('began');
            },
            (value.node.props.duration ?? 0.5) * 1000,
          );
      });
      on(element, 'pointermove', (event) => {
        const pointer = event as PointerEvent;
        if (!start || pointer.pointerId !== start.id) return;
        const moved = Math.hypot(pointer.clientX - start.x, pointer.clientY - start.y) > 8;
        if (moved && timer) {
          clearTimeout(timer);
          timer = undefined;
        }
        if (value.node.props.kind === 'drag' && moved && !active) {
          active = true;
          element.setPointerCapture(pointer.pointerId);
          emit('began');
        }
        if (active && value.node.props.kind === 'drag') {
          event.preventDefault();
          emit('changed', pointer);
        }
      });
      for (const name of ['pointerup', 'pointercancel'])
        on(element, name, (event) => {
          if (timer) clearTimeout(timer);
          if (active) emit(name === 'pointerup' ? 'ended' : 'cancelled', event as PointerEvent);
          start = undefined;
          active = false;
        });
      signal.addEventListener('abort', () => {
        if (timer) clearTimeout(timer);
      });
      return true;
    }
    case 'Split': {
      const change = (input: number) =>
        host.dispatch(value, 'change', {
          value: Math.max(value.node.props.min ?? 10, Math.min(value.node.props.max ?? 90, input)),
        });
      on(element, 'keydown', (event) => {
        const key = event as KeyboardEvent,
          handle = value.children[1];
        if (!handle?.element.contains(event.target as Node)) return;
        const direction =
          value.node.props.orientation === 'vertical'
            ? ['ArrowUp', 'ArrowDown']
            : ['ArrowLeft', 'ArrowRight'];
        if (key.key === 'Home') {
          key.preventDefault();
          change(value.node.props.min ?? 10);
        } else if (key.key === 'End') {
          key.preventDefault();
          change(value.node.props.max ?? 90);
        } else if (direction.includes(key.key)) {
          key.preventDefault();
          change(
            value.node.props.value + (key.key === direction[0] ? -1 : 1) * (key.shiftKey ? 10 : 1),
          );
        }
      });
      let drag: { origin: number; value: number; id: number } | undefined;
      on(element, 'pointerdown', (event) => {
        const pointer = event as PointerEvent;
        if (
          !value.children[1]?.element.contains(event.target as Node) ||
          value.node.props.enabled === false
        )
          return;
        event.preventDefault();
        drag = {
          origin: value.node.props.orientation === 'vertical' ? pointer.clientY : pointer.clientX,
          value: value.node.props.value,
          id: pointer.pointerId,
        };
        element.setPointerCapture(pointer.pointerId);
      });
      on(element, 'pointermove', (event) => {
        const pointer = event as PointerEvent;
        if (!drag || pointer.pointerId !== drag.id) return;
        const vertical = value.node.props.orientation === 'vertical',
          size = vertical ? element.clientHeight : element.clientWidth,
          coordinate = vertical ? pointer.clientY : pointer.clientX;
        change(drag.value + ((coordinate - drag.origin) / Math.max(1, size)) * 100);
      });
      for (const name of ['pointerup', 'pointercancel'])
        on(element, name, () => {
          drag = undefined;
        });
      return true;
    }
    case 'Scrollbar': {
      const input = document.createElement('input');
      input.type = 'range';
      input.min = '0';
      input.max = '1';
      input.step = '.01';
      control(value, input);
      on(input, 'pointerdown', () => {
        value.extra.directManipulation = true;
      });
      for (const name of ['pointerup', 'pointercancel'])
        on(input, name, () => {
          value.extra.directManipulation = false;
        });
      on(input, 'input', () => host.dispatch(value, 'change', { value: input.valueAsNumber }));
      return true;
    }
    case 'List': {
      const scroll = document.createElement('div');
      scroll.className = 'relo-scroll';
      control(value, scroll);
      scroll.classList.add('relo-scroll');
      const canvas = document.createElement('div');
      canvas.style.position = 'relative';
      scroll.append(canvas);
      value.childHost = canvas;
      on(scroll, 'scroll', () => host.viewportChanged());
      return true;
    }
    default:
      return false;
  }
}
export function updateAdvanced(value: Mounted, host: PrimitiveHost) {
  const { node, content, element } = value,
    props = node.props;
  switch (node.type) {
    case 'Checkable':
      content!.setAttribute(
        'role',
        props.role === 'toggle' ? 'button' : (props.role ?? 'checkbox'),
      );
      content!.setAttribute(
        props.role === 'toggle' ? 'aria-pressed' : 'aria-checked',
        props.value === null ? 'mixed' : String(props.value),
      );
      break;
    case 'Range':
      updateRange(value);
      break;
    case 'Meter': {
      const progress = content as HTMLProgressElement;
      progress.max = (props.max ?? 100) - (props.min ?? 0);
      if (props.value === null || props.value === undefined) progress.removeAttribute('value');
      else progress.value = props.value - (props.min ?? 0);
      break;
    }
    case 'RichText': {
      const fingerprint = JSON.stringify([props.runs, props.text]);
      if (fingerprint === value.extra.richText) return;
      value.extra.richText = fingerprint;
      content!.replaceChildren();
      const runs = props.runs ?? [{ text: props.text ?? '' }];
      for (const run of runs) {
        let text: Node = document.createTextNode(run.text);
        for (const [flag, tag] of [
          ['code', 'code'],
          ['italic', 'em'],
          ['bold', 'strong'],
        ])
          if (run[flag]) {
            const wrapper = document.createElement(tag);
            wrapper.append(text);
            text = wrapper;
          }
        if (run.url) {
          const link = document.createElement('a');
          link.href = run.url;
          link.append(text);
          link.addEventListener(
            'click',
            (event) => {
              event.preventDefault();
              host.dispatch(value, 'link', { url: run.url });
            },
            { signal: value.controller.signal },
          );
          text = link;
        }
        content!.append(text);
      }
      break;
    }
    case 'Popup':
      updatePresentation(value, host);
      break;
    case 'Scrollbar': {
      const input = content as HTMLInputElement;
      input.classList.add('relo-scrollbar');
      input.value = String(props.value);
      input.setAttribute(
        'aria-orientation',
        props.axis === 'horizontal' ? 'horizontal' : 'vertical',
      );
      input.style.writingMode = props.axis === 'horizontal' ? 'horizontal-tb' : 'vertical-lr';
      paintScrollbar(value, props.value);
      break;
    }
    case 'Gesture':
      element.style.touchAction = props.kind === 'drag' ? 'none' : 'auto';
      break;
  }
  const owner = group(value);
  if (owner && props.itemValue !== undefined) {
    const selected =
      owner.node.props.mode === 'multiple'
        ? (owner.node.props.value as JsonValue[]).some((item) => equal(item, props.itemValue))
        : equal(owner.node.props.value, props.itemValue);
    (content ?? element).setAttribute(
      props.role === 'radio' ? 'aria-checked' : 'aria-selected',
      String(selected),
    );
  }
}
