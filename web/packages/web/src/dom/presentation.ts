import { color } from './style.js';
import type { Mounted } from './renderer.js';
import type { PrimitiveHost } from './primitives.js';
let nextOpen = 0;
const opened = new Map<Mounted, number>();
function top(value: Mounted) {
  return opened.get(value) === Math.max(0, ...opened.values());
}
function viewport() {
  const v = window.visualViewport;
  return {
    left: v?.offsetLeft ?? 0,
    top: v?.offsetTop ?? 0,
    width: v?.width ?? innerWidth,
    height: v?.height ?? innerHeight,
  };
}
export function closePresentation(value: Mounted) {
  const dialog = value.content as HTMLDialogElement;
  if (dialog.matches(':popover-open')) dialog.hidePopover();
  if (dialog.open) dialog.close();
  opened.delete(value);
  cancelAnimationFrame(value.extra.initialFocus ?? 0);
  const target = value.extra.restoreFocus as HTMLElement | undefined;
  if (
    value.node.props.mode !== 'notification' &&
    target?.isConnected &&
    !target.closest('[hidden],[inert]')
  )
    target.focus({ preventScroll: true });
  value.extra.restoreFocus = undefined;
  value.element.hidden = true;
}
export function initializePresentation(value: Mounted, host: PrimitiveHost) {
  const dialog = value.content as HTMLDialogElement;
  value.extra.onPresentationHidden = () => closePresentation(value);
  dialog.classList.add('relo-popup');
  const on = (target: EventTarget, name: string, handler: EventListener) =>
    target.addEventListener(name, handler, { signal: value.controller.signal });
  const dismiss = () => {
    if (value.node.props.dismissible !== false) host.dispatch(value, 'change', { value: false });
  };
  on(dialog, 'keydown', (event) => {
    const key = event as KeyboardEvent;
    if (key.key !== 'Tab' || dialog.inert || value.node.props.mode === 'notification') return;
    const targets = [
      ...dialog.querySelectorAll<HTMLElement>('input,textarea,button,select,a[href],[tabindex]'),
    ].filter(
      (element) =>
        element.tabIndex >= 0 &&
        !element.matches(':disabled') &&
        !element.closest('[hidden],[inert]') &&
        element.getClientRects().length > 0,
    );
    if (!targets.length) {
      key.preventDefault();
      dialog.focus();
      return;
    }
    const current = targets.indexOf(document.activeElement as HTMLElement);
    key.preventDefault();
    targets[(current + (key.shiftKey ? -1 : 1) + targets.length) % targets.length].focus();
  });
  on(dialog, 'cancel', (event) => {
    event.preventDefault();
    dismiss();
  });
  on(dialog, 'click', (event) => {
    if (event.target !== dialog) return;
    const r = dialog.getBoundingClientRect(),
      e = event as MouseEvent;
    if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom)
      dismiss();
  });
  on(document, 'pointerdown', (event) => {
    if (
      !opened.has(value) ||
      !top(value) ||
      ['modal', 'edge'].includes(value.node.props.mode ?? 'modal') ||
      value.node.props.mode === 'notification'
    )
      return;
    const anchor = host.find(value.node.presentation_anchor ?? '')?.element;
    if (!dialog.contains(event.target as Node) && !anchor?.contains(event.target as Node))
      dismiss();
  });
  on(document, 'keydown', (event) => {
    const key = event as KeyboardEvent;
    if (
      key.key === 'Escape' &&
      opened.has(value) &&
      top(value) &&
      !['modal', 'edge'].includes(value.node.props.mode ?? 'modal')
    ) {
      key.preventDefault();
      dismiss();
    }
  });
  const reposition = () => {
    if (dialog.open) host.requestLayout();
  };
  on(window, 'resize', reposition);
  document.addEventListener('scroll', reposition, {
    capture: true,
    passive: true,
    signal: value.controller.signal,
  });
  if (window.visualViewport) {
    on(window.visualViewport, 'resize', reposition);
    on(window.visualViewport, 'scroll', reposition);
  }
  let drag:
    | {
        start: number;
        time: number;
        height: number;
        last: number;
        lastTime: number;
        speed: number;
        id: number;
      }
    | undefined;
  const handle = document.createElement('div');
  handle.className = 'relo-sheet-handle';
  handle.tabIndex = 0;
  handle.setAttribute('role', 'separator');
  dialog.prepend(handle);
  value.extra.sheetHandle = handle;
  on(handle, 'keydown', (event) => {
    const key = event as KeyboardEvent,
      props = value.node.props;
    const direction = key.key === 'ArrowUp' ? 1 : key.key === 'ArrowDown' ? -1 : 0;
    if (!direction || !props.detents) return;
    key.preventDefault();
    const index = Math.max(0, Math.min(props.detents.length - 1, (props.detent ?? 0) + direction));
    if (index !== props.detent) host.dispatch(value, 'detentChange', { value: index });
  });
  on(dialog, 'pointerdown', (event) => {
    const e = event as PointerEvent,
      props = value.node.props;
    if (props.mode !== 'edge' || e.button !== 0 || value.extra.disabled) return;
    const target = e.target as Element;
    if (target !== handle && target !== dialog && !(target === value.childHost)) return;
    if (!props.dismissible && !props.detents) return;
    const vertical = ['top', 'bottom'].includes(props.side ?? 'bottom');
    const point = vertical ? e.clientY : e.clientX;
    drag = {
      start: point,
      time: e.timeStamp,
      height: dialog.getBoundingClientRect().height,
      last: point,
      lastTime: e.timeStamp,
      speed: 0,
      id: e.pointerId,
    };
    dialog.setPointerCapture(e.pointerId);
    e.preventDefault();
  });
  on(dialog, 'pointermove', (event) => {
    const e = event as PointerEvent;
    if (!drag || drag.id !== e.pointerId) return;
    const side = value.node.props.side ?? 'bottom',
      point = ['top', 'bottom'].includes(side) ? e.clientY : e.clientX;
    const signed = side === 'top' || side === 'left' ? -1 : 1,
      distance = (point - drag.start) * signed;
    drag.speed = (((point - drag.last) * signed) / Math.max(1, e.timeStamp - drag.lastTime)) * 1000;
    drag.last = point;
    drag.lastTime = e.timeStamp;
    if (value.node.props.detents) {
      dialog.style.height = `${Math.max(48, Math.min(viewport().height - 16, drag.height - distance))}px`;
      host.requestLayout();
    } else
      dialog.style.translate = `${side === 'left' || side === 'right' ? point - drag.start + 'px' : '0'} ${side === 'top' || side === 'bottom' ? point - drag.start + 'px' : '0'}`;
  });
  for (const name of ['pointerup', 'pointercancel'])
    on(dialog, name, (event) => {
      const e = event as PointerEvent;
      if (!drag || drag.id !== e.pointerId) return;
      const props = value.node.props,
        side = props.side ?? 'bottom',
        point = ['top', 'bottom'].includes(side) ? e.clientY : e.clientX,
        distance = (point - drag.start) * (side === 'top' || side === 'left' ? -1 : 1),
        speed = drag.speed;
      if (name === 'pointerup') {
        if (
          props.dismissible !== false &&
          (props.detent ?? 0) === 0 &&
          (distance > 80 || speed > 800)
        )
          dismiss();
        else if (props.detents) {
          const fractions = props.detents as number[],
            fraction = dialog.getBoundingClientRect().height / Math.max(1, viewport().height - 16);
          let index = fractions.reduce(
            (best, next, i) =>
              Math.abs(next - fraction) < Math.abs(fractions[best] - fraction) ? i : best,
            0,
          );
          if (Math.abs(speed) > 800)
            index = Math.max(
              0,
              Math.min(fractions.length - 1, (props.detent ?? 0) + (speed < 0 ? 1 : -1)),
            );
          if (index !== props.detent) host.dispatch(value, 'detentChange', { value: index });
        }
      }
      drag = undefined;
      dialog.style.translate = '';
      updatePresentation(value, host);
      host.requestLayout();
    });
  value.extra.sheetDragging = () => !!drag;
  value.controller.signal.addEventListener('abort', () => {
    opened.delete(value);
    cancelAnimationFrame(value.extra.initialFocus ?? 0);
    if (dialog.matches(':popover-open')) dialog.hidePopover();
    if (dialog.open) dialog.close();
  });
}
export function updatePresentation(value: Mounted, host: PrimitiveHost) {
  const props = value.node.props,
    dialog = value.content as HTMLDialogElement;
  value.element.hidden = (!value.node.shown || !props.value) && !value.extra.retaining;
  const wasInert = dialog.inert;
  if (!value.node.shown || !props.value) {
    if (dialog.contains(document.activeElement)) value.extra.popupFocus = document.activeElement;
  }
  dialog.inert = !value.node.shown || !props.value;
  dialog.setAttribute('aria-hidden', String(dialog.inert));
  if (!props.value || !value.node.shown) {
    if (!value.extra.retaining) closePresentation(value);
    return;
  }
  dialog.hidden = false;
  if (wasInert && value.extra.popupFocus?.isConnected)
    queueMicrotask(() => {
      if (!dialog.inert) value.extra.popupFocus?.focus({ preventScroll: true });
    });
  const mode = props.mode ?? 'modal',
    modal = ['modal', 'edge'].includes(mode);
  if (value.extra.presentationMode !== mode && dialog.open) {
    if (dialog.matches(':popover-open')) dialog.hidePopover();
    dialog.close();
  }
  value.extra.presentationMode = mode;
  Object.assign(dialog.style, {
    position: 'fixed',
    inset: 'auto',
    boxSizing: 'border-box',
    padding: '16px',
    border: '1px solid #9995',
    borderRadius: '12px',
    background: color(value.extra.paintNode ?? value.node, 'surface', value.extra.dark),
    color: color(value.extra.paintNode ?? value.node, 'foreground', value.extra.dark),
    maxWidth: 'calc(100vw - 16px)',
    maxHeight: 'calc(100dvh - 16px)',
    overflow: 'auto',
    width: `min(${mode === 'anchored' ? 320 : 512}px, calc(100vw - 32px))`,
    margin: '0',
    pointerEvents: 'auto',
  });
  if (!dialog.open && dialog.isConnected) {
    value.extra.restoreFocus = host.focusOrigin();
    opened.set(value, ++nextOpen);
    if (modal) {
      dialog.removeAttribute('popover');
      dialog.showModal();
    } else {
      dialog.setAttribute('popover', 'manual');
      dialog.show();
      dialog.showPopover();
    }
    if (mode !== 'notification')
      value.extra.initialFocus = requestAnimationFrame(() => {
        value.extra.initialFocus = requestAnimationFrame(() => {
          if (!dialog.open) return;
          (
            dialog.querySelector<HTMLElement>(
              'input:not([disabled]),textarea:not([disabled]),button:not([disabled]),[tabindex="0"]:not(.relo-sheet-handle)',
            ) ?? dialog
          ).focus({ preventScroll: true });
        });
      });
  }
  const handle = value.extra.sheetHandle as HTMLElement;
  handle.hidden = mode !== 'edge';
  handle.setAttribute('aria-label', `${props.label ?? 'Sheet'} size`);
  handle.setAttribute('aria-orientation', 'horizontal');
  handle.setAttribute('aria-valuemin', '0');
  handle.setAttribute('aria-valuemax', String((props.detents?.length ?? 1) - 1));
  handle.setAttribute('aria-valuenow', String(props.detent ?? 0));
  positionPresentation(value, host);
}
export function positionPresentation(value: Mounted, host: PrimitiveHost) {
  const props = value.node.props,
    dialog = value.content as HTMLDialogElement;
  if (!dialog.open) return;
  const v = viewport(),
    pad = 8,
    w = dialog.getBoundingClientRect().width,
    h = dialog.getBoundingClientRect().height,
    mode = props.mode ?? 'modal',
    side = props.side ?? 'bottom';
  let x = v.left + (v.width - w) / 2,
    y = v.top + (v.height - h) / 2;
  if (mode === 'edge' || mode === 'notification') {
    if (side === 'bottom') y = v.top + v.height - h - pad;
    else if (side === 'top') y = v.top + pad;
    else {
      x = side === 'left' ? v.left + pad : v.left + v.width - w - pad;
      y = v.top + pad;
    }
  } else if (mode === 'anchored') {
    const r = host.find(value.node.presentation_anchor ?? '')?.element.getBoundingClientRect();
    if (r) {
      x = r.left;
      y = r.bottom + 8;
      if (side === 'top') y = r.top - h - 8;
      else if (side === 'left') {
        x = r.left - w - 8;
        y = r.top;
      } else if (side === 'right') {
        x = r.right + 8;
        y = r.top;
      }
      if (y + h > v.top + v.height - pad) y = r.top - h - 8;
      if (y < v.top + pad) y = r.bottom + 8;
      if (x + w > v.left + v.width - pad && side === 'right') x = r.left - w - 8;
      else if (x < v.left + pad && side === 'left') x = r.right + 8;
    }
  }
  dialog.style.left = `${Math.max(v.left + pad, Math.min(v.left + v.width - w - pad, x))}px`;
  dialog.style.top = `${Math.max(v.top + pad, Math.min(v.top + v.height - h - pad, y))}px`;
}
export function presentationSize(value: Mounted) {
  const props = value.node.props,
    v = viewport(),
    dialog = value.content as HTMLDialogElement;
  if (props.mode === 'edge') {
    const side = props.side ?? 'bottom',
      vertical = ['top', 'bottom'].includes(side);
    dialog.style.width = vertical ? `${v.width - 16}px` : `${Math.min(320, v.width * 0.85)}px`;
    if (!value.extra.sheetDragging())
      dialog.style.height = vertical
        ? `${(props.detents?.[props.detent ?? 0] ?? 0.7) * (v.height - 16)}px`
        : `${v.height - 16}px`;
  }
  return { width: Math.max(0, dialog.clientWidth - 32), height: Math.max(0, v.height - 16) };
}
export const presentationCSS = `
.relo-surface .relo-popup::backdrop{background:rgb(0 0 0 / .1)}
.relo-surface .relo-sheet-handle{position:absolute;top:2px;left:calc(50% - 24px);width:48px;height:12px;cursor:ns-resize;touch-action:none;border-radius:8px}
.relo-surface .relo-sheet-handle::after{content:'';position:absolute;left:10px;right:10px;top:4px;height:4px;background:currentColor;opacity:.3;border-radius:2px}
.relo-surface .relo-sheet-handle[hidden]{display:none}
`;
