import { fail, snapshot } from '../core/value.js';
import type { RenderNode } from '../core/session.js';
export interface RemoteTheme {
  colors?: Readonly<Record<string, string | { light?: string; dark?: string }>>;
  radii?: Readonly<Record<string, number>>;
  fonts?: Readonly<Record<string, number>>;
  /** User/browser text scaling multiplier; pixels remain logical browser units. */
  textScale?: number;
}
export function validateTheme(theme: RemoteTheme = {}): RemoteTheme {
  const result = snapshot(theme) as RemoteTheme;
  if (Object.keys(result).some((key) => !['colors', 'radii', 'fonts', 'textScale'].includes(key)))
    fail('Unknown host theme family');
  for (const [family, entries] of Object.entries(result)) {
    if (family === 'textScale') {
      if (typeof entries !== 'number' || !Number.isFinite(entries) || entries < 0.5 || entries > 4)
        fail('Invalid text scale');
      continue;
    }
    if (
      !entries ||
      typeof entries !== 'object' ||
      Array.isArray(entries) ||
      Object.keys(entries).length > 128
    )
      fail('Invalid host theme');
    for (const [key, value] of Object.entries(entries)) {
      if (!/^[a-z][a-z0-9-]{0,63}$/.test(key)) fail('Invalid host theme token');
      if (family === 'colors') {
        const variants = typeof value === 'string' ? { light: value, dark: value } : value;
        if (
          !variants ||
          typeof variants !== 'object' ||
          Array.isArray(variants) ||
          !Object.keys(variants).length ||
          Object.entries(variants).some(
            ([key, color]) =>
              !['light', 'dark'].includes(key) ||
              typeof color !== 'string' ||
              !/^#[\da-f]{6}(?:[\da-f]{2})?$/i.test(color),
          )
        )
          fail('Invalid host color');
      } else if (
        typeof value !== 'number' ||
        !Number.isFinite(value) ||
        value < (family === 'fonts' ? 8 : 0) ||
        value > 256
      )
        fail('Invalid host geometry');
    }
  }
  return result;
}
const mergedThemes = new WeakMap<RemoteTheme, WeakMap<RenderNode['theme'], RenderNode['theme']>>();
export function themedNode(node: RenderNode, host: RemoteTheme): RenderNode {
  if (!Object.keys(host).length) return node;
  let entries = mergedThemes.get(host);
  if (!entries) {
    entries = new WeakMap();
    mergedThemes.set(host, entries);
  }
  const cached = entries.get(node.theme);
  if (cached) return { ...node, theme: cached };
  const colors = Object.fromEntries(
    Object.entries(host.colors ?? {}).map(([key, value]) => [
      key,
      typeof value === 'string' ? { light: value, dark: value } : value,
    ]),
  );
  const theme = {
    ...node.theme,
    colors: { ...colors, ...node.theme.colors },
    radii: { ...host.radii, ...node.theme.radii },
    fonts: { ...host.fonts, ...node.theme.fonts },
    textScale: host.textScale ?? 1,
  };
  entries.set(node.theme, theme);
  return { ...node, theme };
}
