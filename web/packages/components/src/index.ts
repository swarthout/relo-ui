import { nativeProps, literal, fail, type ReloRuntime, type DomAdapter } from '@relo-ui/web';
import {
  validator,
  jsonSchema,
  calendarPage,
  select,
  query,
  toastPush,
  toastRemove,
} from './services.js';
export * from './services.js';
const string = validator<string>((value) => {
  if (typeof value !== 'string') fail('Expected string');
  return value;
});
const number = (initial: number, min: number, max: number, integer = false) =>
  validator<number>((value) => {
    value ??= initial;
    if (
      typeof value !== 'number' ||
      !Number.isFinite(value) ||
      value < min ||
      value > max ||
      (integer && !Number.isInteger(value))
    )
      fail('Invalid numeric prop');
    return value;
  });
const boolean = (initial: boolean) =>
  validator<boolean>((value) => {
    value ??= initial;
    if (typeof value !== 'boolean') fail('Expected boolean');
    return value;
  });
const optionalString = validator<string | undefined>((value) => {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== 'string') fail('Expected string');
  return value;
});

export function installComponents(runtime: ReloRuntime): void {
  for (const [name, service] of Object.entries({
    'uiCalendar.page': calendarPage,
    'uiSelection.change': select,
    'uiQuery.match': query,
    'uiToast.push': toastPush,
    'uiToast.remove': toastRemove,
  }))
    runtime.action(name, { input: jsonSchema, output: jsonSchema }, service);
  const otp = nativeProps({
    value: string,
    label: string,
    length: literal.number(number(6, 1, 12, true)),
    enabled: literal.boolean(boolean(true)),
    pattern: optionalString,
    gap: literal.number(number(8, 0, 32)),
    radius: literal.number(number(6, 0, 32)),
    validationMessage: optionalString,
  });
  runtime
    .component('RcNativeOTP', {
      props: {
        decode(raw) {
          const props = otp.decode(raw);
          if (
            !['numeric', 'alphanumeric'].includes(props.pattern ?? 'numeric') ||
            props.value.length > props.length ||
            !(props.pattern === 'alphanumeric' ? /^[A-Za-z0-9]*$/ : /^\d*$/).test(props.value)
          )
            fail('Invalid OTP props');
          return props;
        },
      },
      create(context) {
        const element = document.createElement('div'),
          childrenHost = document.createElement('div'),
          glyphs = document.createElement('div'),
          input = document.createElement('input');
        element.style.position = 'relative';
        Object.assign(childrenHost.style, { position: 'absolute', inset: '0' });
        childrenHost.setAttribute('aria-hidden', 'true');
        Object.assign(glyphs.style, { position: 'absolute', inset: '0', pointerEvents: 'none' });
        glyphs.setAttribute('aria-hidden', 'true');
        Object.assign(input.style, {
          position: 'absolute',
          inset: '0',
          width: '100%',
          height: '100%',
          color: 'transparent',
          caretColor: 'transparent',
          background: 'transparent',
          border: '0',
          padding: '0',
          font: '16px monospace',
        });
        input.autocomplete = 'one-time-code';
        element.append(childrenHost, glyphs, input);
        let props: ReturnType<typeof otp.decode>,
          composing = false;
        function draw() {
          if (!props) return;
          const slots = [
              ...childrenHost.querySelectorAll<HTMLElement>('[data-relo-part="otp-slot"]'),
            ]
              .filter((slot) => slot.offsetWidth && slot.offsetHeight)
              .slice(0, 64),
            bounds = element.getBoundingClientRect(),
            rtl = getComputedStyle(element).direction === 'rtl';
          glyphs.replaceChildren();
          for (let index = 0; index < props.length; index++) {
            const span = document.createElement('span'),
              slot =
                slots.length === props.length ? slots[index].getBoundingClientRect() : undefined,
              cell = Math.max(
                0,
                (element.clientWidth - (props.length - 1) * props.gap) / props.length,
              ),
              visual = rtl ? props.length - 1 - index : index;
            Object.assign(span.style, {
              position: 'absolute',
              left: `${slot ? slot.left - bounds.left : visual * (cell + props.gap)}px`,
              top: `${slot ? slot.top - bounds.top : 0}px`,
              width: `${slot?.width ?? cell}px`,
              height: `${slot?.height ?? element.clientHeight}px`,
              display: 'grid',
              placeItems: 'center',
              font: '14px monospace',
            });
            span.textContent =
              input.value[index] ??
              (document.activeElement === input &&
              index === Math.min(input.selectionStart ?? input.value.length, props.length - 1)
                ? '│'
                : '');
            glyphs.append(span);
          }
        }
        function changed() {
          if (composing || !props) return;
          const clean = input.value.replace(/[ -]/g, '');
          if (!(props.pattern === 'alphanumeric' ? /^[A-Za-z0-9]*$/ : /^\d*$/).test(clean)) {
            input.value = props.value;
            return;
          }
          input.value = clean.slice(0, props.length);
          const value = input.value;
          context.emit('change', { value });
          if (value.length === props.length) context.emit('complete', { value });
          draw();
        }
        input.addEventListener('input', changed, { signal: context.signal });
        input.addEventListener(
          'compositionstart',
          () => {
            composing = true;
          },
          { signal: context.signal },
        );
        input.addEventListener(
          'compositionend',
          () => {
            composing = false;
            changed();
          },
          { signal: context.signal },
        );
        for (const name of ['focus', 'blur', 'select'])
          input.addEventListener(name, draw, { signal: context.signal });
        return {
          element,
          childrenHost,
          update(next) {
            props = next;
            input.disabled = !next.enabled;
            input.inputMode = next.pattern === 'alphanumeric' ? 'text' : 'numeric';
            input.setAttribute('aria-label', next.label);
            if (!composing && input.value !== next.value) input.value = next.value;
            input.setAttribute('aria-invalid', String(!!next.validationMessage));
            draw();
          },
          measure(width) {
            return {
              width: Math.min(width, props.length * 32 + (props.length - 1) * props.gap),
              height: 44,
            };
          },
          layout: draw,
          setVisible(visible) {
            if (!visible) input.blur();
          },
          dispose() {
            input.blur();
          },
        } satisfies DomAdapter<ReturnType<typeof otp.decode>>;
      },
    })
    .children(1)
    .event('change')
    .event('complete');
  const timerProps = nativeProps({
    value: literal.boolean(boolean(false)),
    duration: literal.number(number(5000, 0, 60000)),
    paused: literal.boolean(boolean(false)),
  });
  runtime
    .component('RcNativeTimer', {
      props: timerProps,
      create(context) {
        const element = document.createElement('div');
        let props: ReturnType<typeof timerProps.decode> | undefined,
          visible = true,
          remaining = 0,
          deadline = 0,
          expired = false,
          timer: ReturnType<typeof setTimeout> | undefined;
        function stop() {
          if (timer !== undefined) {
            clearTimeout(timer);
            timer = undefined;
            if (deadline) remaining = Math.max(0, deadline - performance.now());
            deadline = 0;
          }
        }
        function update(next: ReturnType<typeof timerProps.decode>) {
          if (!next.value) {
            stop();
            expired = false;
            props = next;
            return;
          }
          if (!props?.value || props.duration !== next.duration) {
            stop();
            remaining = next.duration;
            expired = false;
          }
          props = next;
          if (next.paused || !visible || document.hidden) {
            stop();
            return;
          }
          if (timer === undefined && !expired) {
            deadline = performance.now() + remaining;
            timer = setTimeout(() => {
              timer = undefined;
              deadline = 0;
              expired = true;
              context.emit('change', { value: false });
            }, remaining);
          }
        }
        return {
          element,
          update,
          setVisible(next) {
            visible = next;
            if (props) update(props);
          },
          measure() {
            return { width: 0, height: 0 };
          },
          dispose: stop,
        };
      },
    })
    .event('change');
}
export const ReloUIComponents = { install: installComponents };
