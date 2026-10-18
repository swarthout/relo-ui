import type { Mounted } from './renderer.js';
let sequence = 0;
export function initializeInput(value: Mounted) {
  if (!['TextField', 'TextArea', 'Toggle'].includes(value.node.type)) return;
  const editor = value.content as HTMLInputElement;
  editor.id = `relo-editor-${++sequence}`;
  const box = document.createElement('div');
  box.className = 'relo-inputbox';
  const label = document.createElement('label');
  label.htmlFor = editor.id;
  label.className = 'relo-input-label';
  const message = document.createElement('div');
  message.id = `relo-error-${sequence}`;
  message.className = 'relo-input-error';
  message.setAttribute('aria-atomic', 'true');
  editor.replaceWith(box);
  box.append(label, editor, message);
  value.extra.inputBox = box;
  value.extra.inputLabel = label;
  value.extra.inputMessage = message;
  box.addEventListener(
    'pointerdown',
    (event) => {
      if (event.target === box && !value.extra.disabled) editor.focus();
    },
    { signal: value.controller.signal },
  );
  box.addEventListener(
    'click',
    (event) => {
      if (event.target !== box || value.extra.disabled) return;
      editor.focus();
      if (value.node.type === 'Toggle') editor.click();
    },
    { signal: value.controller.signal },
  );
}
export function updateInput(value: Mounted) {
  const box = value.extra.inputBox as HTMLElement | undefined;
  if (!box) return;
  const props = value.node.props,
    editor = value.content as HTMLInputElement,
    label = value.extra.inputLabel as HTMLLabelElement,
    message = value.extra.inputMessage as HTMLElement;
  const compact = props.presentation === 'editor';
  box.classList.toggle('relo-editor-only', compact);
  label.hidden = compact || !props.label;
  if (label.textContent !== props.label) label.textContent = props.label ?? '';
  message.hidden = compact || !props.validationMessage;
  message.setAttribute('aria-live', value.focused ? 'polite' : 'off');
  if (message.textContent !== (props.validationMessage ?? ''))
    message.textContent = props.validationMessage ?? '';
  if (props.validationMessage) {
    editor.setAttribute('aria-describedby', message.id);
    editor.setAttribute('aria-errormessage', message.id);
  } else {
    editor.removeAttribute('aria-describedby');
    editor.removeAttribute('aria-errormessage');
  }
  editor.style.minHeight = compact ? '0' : '48px';
  if (value.node.type !== 'Toggle')
    Object.assign(editor.style, {
      padding: compact ? '0' : '10px 12px',
      border: compact ? '0' : 'var(--relo-input-border-width,1px) solid',
      borderColor: 'var(--relo-input-border)',
      borderRadius: compact ? '0' : 'var(--relo-input-radius,8px)',
      background: compact ? 'transparent' : 'var(--relo-input-background)',
    });
}
export function measureInput(value: Mounted, width: number, height?: number): number {
  const box = value.extra.inputBox as HTMLElement,
    editor = value.content as HTMLInputElement;
  box.style.width = `${width}px`;
  const compact = value.node.props.presentation === 'editor';
  const label = value.extra.inputLabel as HTMLElement,
    message = value.extra.inputMessage as HTMLElement;
  const chrome =
    (label.hidden ? 0 : label.getBoundingClientRect().height + 4) +
    (message.hidden ? 0 : message.getBoundingClientRect().height + 4);
  editor.style.width = value.node.type === 'Toggle' ? 'auto' : '100%';
  const css = getComputedStyle(editor),
    line = parseFloat(css.lineHeight) || parseFloat(css.fontSize) * 1.4,
    insets = ['paddingTop', 'paddingBottom', 'borderTopWidth', 'borderBottomWidth'].reduce(
      (sum, key) => sum + (parseFloat(css[key as keyof CSSStyleDeclaration] as string) || 0),
      0,
    ),
    natural = Math.max(
      value.node.type === 'TextArea' ? 104 : compact ? 32 : 48,
      Math.ceil(line * (value.node.type === 'TextArea' ? 3 : 1) + insets),
    );
  editor.style.height = `${height === undefined ? natural : Math.max(compact ? 0 : 48, height - chrome)}px`;
  return box.getBoundingClientRect().height;
}
export const inputCSS = `
.relo-surface .relo-inputbox{position:relative;box-sizing:border-box;min-width:0;isolation:isolate}
.relo-surface .relo-input-label,.relo-surface .relo-input-error{display:block;white-space:pre-wrap;font-size:.8em;line-height:1.4;margin:0 0 4px}
.relo-surface .relo-input-error{color:var(--relo-danger);margin:4px 0 0}
.relo-surface .relo-inputbox [hidden]{display:none!important}
.relo-surface .relo-inputbox input:not([type=checkbox]):focus-visible,.relo-surface .relo-inputbox textarea:focus-visible{outline:0}
.relo-surface .relo-inputbox input[type=checkbox]{accent-color:var(--relo-accent);width:40px;height:24px!important;margin:12px 0}
.relo-surface .relo-editor-only::after{content:'';position:absolute;left:0;right:0;top:50%;height:max(100%,48px);transform:translateY(-50%);z-index:-1}
`;
