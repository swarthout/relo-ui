import { getEngine } from '../core/engine.js';
import type { RenderNode } from '../core/session.js';
import { motionPlan, usesPaintedBorder } from './motion-plan.js';

/** Inset shadows preserve fractional stroke widths without changing layout. */
export function chromeShadow(border: number, borderColor: string, shadow: number): string {
  return (
    [
      border > 0 ? `inset 0 0 0 ${border}px ${borderColor}` : '',
      shadow > 0 ? `0 1px 3px rgba(0,0,0,${0.14 * shadow})` : '',
    ]
      .filter(Boolean)
      .join(', ') || 'none'
  );
}

export interface Length {
  fixed?: number;
  fraction?: number;
}
export interface LayoutStyle {
  horizontal: boolean | null;
  reverse: boolean;
  wrap: boolean;
  wrapReverse: boolean;
  grow: number;
  shrink: number;
  basis: Length | null;
  width: Length | null;
  height: Length | null;
  aspect: number | null;
  minWidth: Length | null;
  minHeight: Length | null;
  maxWidth: Length | null;
  maxHeight: Length | null;
  gapX: number;
  gapY: number;
  align: string;
  self: string | null;
  justify: string;
  content: string;
  stretchLines: boolean;
}
const cache = new Map<string, LayoutStyle>();
let cacheBytes = 0;
export function layoutStyle(classes: string): LayoutStyle {
  let value = cache.get(classes);
  if (value) {
    cache.delete(classes);
    cache.set(classes, value);
  }
  if (!value) {
    value = JSON.parse(getEngine().layout_style(classes));
    const bytes = classes.length * 2 + 1024;
    if (bytes <= 1024 * 1024) {
      // Match native's style working set, with an additional byte bound.
      while (cache.size && (cache.size >= 512 || cacheBytes + bytes > 1024 * 1024)) {
        const oldest = cache.keys().next().value!;
        cacheBytes -= oldest.length * 2 + 1024;
        cache.delete(oldest);
      }
      cacheBytes += bytes;
      cache.set(classes, value!);
    }
  }
  return value!;
}
export function length(value: Length | null, limit?: number): number | undefined {
  return (
    value?.fixed ??
    (limit !== undefined && value?.fraction !== undefined ? limit * value.fraction : undefined)
  );
}
// Tailwind's default zinc/blue/red/green/amber palette (sRGB hex equivalents).
const colors: Record<string, string> = {
  foreground: '#18181b',
  primary: '#18181b',
  background: '#fafafa',
  surface: '#ffffff',
  card: '#ffffff',
  'card-foreground': '#18181b',
  muted: '#f4f4f5',
  secondary: '#71717a',
  'muted-foreground': '#71717a',
  'secondary-foreground': '#18181b',
  border: '#e4e4e7',
  separator: '#e4e4e7',
  input: '#e4e4e7',
  ring: '#155dfb',
  accent: '#155dfb',
  'accent-foreground': '#ffffff',
  'on-accent': '#ffffff',
  'primary-foreground': '#fafafa',
  danger: '#e7000b',
  destructive: '#e7000b',
  'on-danger': '#ffffff',
  'destructive-foreground': '#ffffff',
  'surface-disabled': '#f4f4f5',
  disabled: '#71717a',
  success: '#008236',
  'on-success': '#ffffff',
  warning: '#a65f00',
};
const darkColors: Record<string, string> = {
  foreground: '#fafafa',
  primary: '#fafafa',
  background: '#09090b',
  surface: '#18181b',
  card: '#18181b',
  'card-foreground': '#fafafa',
  muted: '#27272a',
  secondary: '#a1a1aa',
  'muted-foreground': '#a1a1aa',
  border: '#3f3f46',
  separator: '#3f3f46',
  input: '#3f3f46',
  accent: '#51a2ff',
  ring: '#51a2ff',
  'primary-foreground': '#09090b',
  'on-accent': '#162456',
  'accent-foreground': '#162456',
  'secondary-foreground': '#fafafa',
  'surface-disabled': '#27272a',
  disabled: '#a1a1aa',
  danger: '#ff6467',
  destructive: '#ff6467',
  'on-danger': '#460809',
  'destructive-foreground': '#460809',
  success: '#7bf1a8',
  'on-success': '#032e15',
  warning: '#ffd230',
};
export function color(node: RenderNode, name: string, dark: boolean): string {
  const scoped = node.theme.colors[name];
  return (
    scoped?.[dark ? 'dark' : 'light'] ??
    scoped?.light ??
    scoped?.dark ??
    (dark ? darkColors[name] : undefined) ??
    colors[name] ??
    'transparent'
  );
}
const themeExpansions = new WeakMap<RenderNode['theme'], Map<string, string>>();
function expandTheme(node: RenderNode, control: boolean): string {
  let entries = themeExpansions.get(node.theme);
  if (!entries) {
    entries = new Map();
    themeExpansions.set(node.theme, entries);
  }
  const key = `${control}|${node.classes}`;
  const cached = entries.get(key);
  if (cached !== undefined) return cached;
  const expanded = getEngine().expand_theme(JSON.stringify(node.theme), node.classes, control);
  // Bound retained classes per live theme; themes themselves are weakly held.
  if (key.length + expanded.length <= 16_384) {
    if (entries.size >= 128) entries.delete(entries.keys().next().value!);
    entries.set(key, expanded);
  }
  return expanded;
}
export function paint(
  element: HTMLElement,
  control: HTMLElement | SVGElement | undefined,
  node: RenderNode,
  dark: boolean,
  focused = false,
  pressed = false,
  reduced = false,
): string {
  const style = element.style,
    target = control?.style ?? style;
  const expanded = expandTheme(node, !!control);
  const bits =
    (node.props.selected ? 1 : 0) |
    (node.props.expanded ? 2 : 0) |
    (pressed ? 4 : 0) |
    (focused ? 8 : 0) |
    (node.props.validationMessage ? 16 : 0) |
    (node.props.enabled === false ? 32 : 0);
  const plan = motionPlan(expanded, bits, reduced);
  const styles = plan.style;
  style.padding = '0px';
  style.border = '0 solid transparent';
  style.borderRadius = '0';
  style.boxShadow = 'none';
  style.overflow = 'visible';
  style.opacity = '1';
  style.backgroundColor = 'transparent';
  style.color = color(node, 'foreground', dark);
  const scale = node.theme.textScale ?? 1;
  style.font = `${(15 * scale) / 16}rem/1.4 system-ui, sans-serif`;
  style.textDecoration = 'none';
  style.textAlign = 'start';
  const tokens = styles.split(/\s+/);
  const input = ['TextField', 'TextArea'].includes(node.type);
  style.setProperty('--relo-danger', color(node, 'danger', dark));
  style.setProperty('--relo-accent', color(node, 'accent', dark));
  style.setProperty(
    '--relo-input-background',
    color(node, tokens.includes('input-filled') ? 'muted' : 'card', dark),
  );
  style.setProperty(
    '--relo-input-border',
    color(node, node.props.validationMessage ? 'danger' : focused ? 'ring' : 'input', dark),
  );
  style.setProperty('--relo-input-border-width', focused ? '2px' : '1px');
  style.setProperty('--relo-input-radius', `${node.theme.radii.control ?? 8}px`);
  if (node.type === 'Button') {
    style.fontSize = `${((node.theme.fonts.button ?? 14) * scale) / 16}rem`;
    style.fontWeight = '700';
    style.padding = '10px 16px';
    style.borderRadius = `${node.theme.radii.control ?? 8}px`;
    if (tokens.includes('button-prominent')) {
      style.backgroundColor = color(node, 'accent', dark);
      style.color = color(node, 'on-accent', dark);
    }
    if (tokens.includes('button-bordered')) {
      style.backgroundColor = color(node, 'card', dark);
      style.border = `1px solid ${color(node, 'border', dark)}`;
    }
    if (node.props.enabled === false) {
      style.backgroundColor = color(node, 'surface-disabled', dark);
      style.color = color(node, 'disabled', dark);
    }
  }
  const priority = (token: string) =>
    Math.max(
      0,
      ...token
        .split(':')
        .slice(0, -1)
        .map(
          (part) =>
            ['selected', 'expanded', 'pressed', 'focused', 'invalid', 'disabled'].indexOf(part) + 1,
        ),
    );
  for (const token of tokens.sort((a, b) => priority(a) - priority(b))) {
    const parts = token.split(':');
    const utility = parts.pop()!;
    if (
      parts.some((part) =>
        part === 'dark'
          ? !dark
          : part === 'focus' || part === 'focused'
            ? !focused
            : part === 'pressed'
              ? !pressed
              : part === 'expanded'
                ? !node.props.expanded
                : part === 'disabled'
                  ? node.props.enabled !== false
                  : part === 'selected'
                    ? !node.props.selected
                    : part === 'invalid'
                      ? !node.props.validationMessage
                      : part === 'rtl'
                        ? element.closest('[dir]')?.getAttribute('dir') !== 'rtl'
                        : true,
      )
    )
      continue;
    const spacing = /^p([xytsbelr]?)-(\d+(?:\.5)?)$/.exec(utility);
    if (spacing) {
      const size = `${Number(spacing[2]) * 4}px`;
      const sides: Record<string, string[]> = {
        '': ['Top', 'Right', 'Bottom', 'Left'],
        x: ['Left', 'Right'],
        y: ['Top', 'Bottom'],
        t: ['Top'],
        b: ['Bottom'],
        l: ['Left'],
        r: ['Right'],
        s: ['InlineStart'],
        e: ['InlineEnd'],
      };
      for (const side of sides[spacing[1]]) (style as any)[`padding${side}`] = size;
    } else if (utility.startsWith('bg-')) {
      const value = color(node, utility.slice(3), dark);
      if (input) style.setProperty('--relo-input-background', value);
      else style.backgroundColor = value;
    } else if (utility.startsWith('border-') && !/^border-\d/.test(utility)) {
      style.borderColor = color(node, utility.slice(7), dark);
      if (input) style.setProperty('--relo-input-border', style.borderColor);
    } else if (utility === 'border' || /^border-[02]$/.test(utility)) {
      style.borderStyle = 'solid';
      style.borderWidth = `${utility === 'border' ? 1 : Number(utility.slice(7))}px`;
      if (input) style.setProperty('--relo-input-border-width', style.borderWidth);
    } else if (utility.startsWith('rounded-')) {
      const radius = utility.slice(8),
        scoped = node.theme.radii[radius];
      style.borderRadius = `${scoped ?? ({ none: 0, sm: 4, md: 6, lg: 8, xl: 12, '2xl': 16, card: 12, control: 8, full: 9999 } as Record<string, number>)[radius] ?? 0}px`;
    } else if (/^opacity-/.test(utility)) style.opacity = String(Number(utility.slice(8)) / 100);
    else if (utility === 'overflow-hidden') style.overflow = 'hidden';
    else if (utility === 'shadow-none') style.boxShadow = 'none';
    else if (utility === 'shadow-sm') style.boxShadow = '0 1px 3px #0002';
    else if (utility === 'underline' || utility === 'line-through') style.textDecoration = utility;
    else if (utility.startsWith('text-')) {
      const role = utility.slice(5);
      const size = (
        {
          'large-title': 34,
          title: 28,
          headline: 18,
          body: 15,
          callout: 14,
          caption: 12,
          button: 14,
        } as Record<string, number>
      )[role];
      if (size !== undefined) style.fontSize = `${(size * scale) / 16}rem`;
      else if (['left', 'right', 'center', 'start', 'end'].includes(role)) style.textAlign = role;
      else style.color = color(node, role, dark);
    } else if (utility.startsWith('font-')) {
      const role = utility.slice(5);
      const weight = (
        { normal: '400', medium: '500', semibold: '600', bold: '700' } as Record<string, string>
      )[role];
      if (weight) style.fontWeight = weight;
      else {
        const size =
          node.theme.fonts[role] ??
          (
            {
              'large-title': 34,
              title: 28,
              headline: 18,
              body: 15,
              callout: 14,
              caption: 12,
              button: 14,
            } as Record<string, number>
          )[role];
        if (size) style.fontSize = `${(size * scale) / 16}rem`;
      }
    }
  }
  if (node.type === 'Button' && control) {
    Object.assign(target, {
      padding: '0',
      border: '0',
      background: 'transparent',
      borderRadius: 'inherit',
      width: '100%',
      minHeight: '0',
    });
  }
  target.color = 'inherit';
  target.font = 'inherit';
  target.textAlign = 'inherit';
  if (control) target.textDecoration = 'inherit';
  // Keep authored targets separate from sampled paint. CSS used border widths
  // round to device pixels, and capsule radii are represented by a sentinel.
  style.setProperty('--relo-radius-target', style.borderRadius);
  style.setProperty('--relo-border-target', style.borderWidth);
  const shadow = style.boxShadow === 'none' ? 0 : 1;
  style.setProperty('--relo-shadow-target', String(shadow));
  if (usesPaintedBorder(plan)) {
    style.boxShadow = chromeShadow(parseFloat(style.borderWidth) || 0, style.borderColor, shadow);
    style.borderWidth = '0px';
  }
  return expanded;
}

export const surfaceCSS = `
.relo-surface{position:relative;isolation:isolate;color-scheme:light dark;font:15px/1.4 system-ui,sans-serif;min-width:0}
.relo-surface .relo-box{position:absolute;box-sizing:border-box;margin:0;min-width:0;min-height:0}
.relo-surface .relo-control{box-sizing:border-box;display:block;margin:0;max-width:100%;font:inherit;color:inherit}
.relo-surface button.relo-control{cursor:pointer;min-height:44px;padding:8px 12px;border:1px solid #aaa;border-radius:6px;background:transparent}
.relo-surface input.relo-control:not([type=checkbox]),.relo-surface textarea.relo-control{min-height:44px;padding:8px;border:1px solid #aaa;border-radius:6px;background:transparent;width:100%}
.relo-surface [data-relo-activation]{position:relative;cursor:pointer;isolation:isolate;user-select:none;-webkit-user-select:none;touch-action:manipulation}
.relo-surface [data-relo-activation]::after,.relo-surface button.relo-control::after{content:'';position:absolute;top:50%;left:50%;width:max(100%,48px);height:max(100%,48px);transform:translate(-50%,-50%);z-index:-1}
.relo-surface .relo-control:focus-visible{outline:2px solid currentColor;outline-offset:2px}
.relo-surface .relo-box[hidden]{display:none!important}
.relo-surface .relo-scroll{position:relative;width:100%;height:100%;overflow:auto;overscroll-behavior:auto contain;scrollbar-width:thin;scrollbar-color:#8886 transparent}
.relo-surface .relo-scroll::-webkit-scrollbar{width:6px;height:6px}
.relo-surface .relo-scroll::-webkit-scrollbar-track,.relo-surface .relo-scroll::-webkit-scrollbar-corner{background:transparent}
.relo-surface .relo-scroll::-webkit-scrollbar-thumb{background:#8886;border-radius:999px}
.relo-surface .relo-scroll::-webkit-scrollbar-thumb:hover{background:#888a}
.relo-surface .relo-scrollbar{appearance:none;background:transparent;border:0!important;padding:0!important}
.relo-surface .relo-scrollbar::-webkit-slider-runnable-track{background:#8883;width:var(--relo-track-width,100%);height:var(--relo-track-height,4px);border-radius:2px}
.relo-surface .relo-scrollbar::-webkit-slider-thumb{appearance:none;width:var(--relo-thumb-width,20%);height:var(--relo-thumb-height,4px);transform:translate(var(--relo-scrollbar-x,0px),var(--relo-scrollbar-y,0px));background:currentColor;border-radius:2px}
.relo-surface .relo-scrollbar::-moz-range-track{background:#8883;width:var(--relo-track-width,100%);height:var(--relo-track-height,4px);border-radius:2px}
.relo-surface .relo-scrollbar::-moz-range-thumb{width:var(--relo-thumb-width,20%);height:var(--relo-thumb-height,4px);transform:translate(var(--relo-scrollbar-x,0px),var(--relo-scrollbar-y,0px));background:currentColor;border:0;border-radius:2px}
`;
