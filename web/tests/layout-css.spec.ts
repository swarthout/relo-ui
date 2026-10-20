import { test, expect } from '@playwright/test';
import { readFileSync } from 'node:fs';

// Authored geometry is checked independently by real CSS and the Rust layout
// engine. This test does not derive expected rectangles from either solver.
const fixtures = JSON.parse(
  readFileSync(new URL('../../fixtures/layout-css.json', import.meta.url), 'utf8'),
);
for (const fixture of fixtures)
  test(`CSS reference: ${fixture.name}`, async ({ page }) => {
    await page.setContent('<!doctype html><html><body></body></html>');
    const frames = await page.evaluate((fixture) => {
      const elements = new Map<string, HTMLElement>();
      const length = (value: any) =>
        value?.fixed !== undefined
          ? `${value.fixed}px`
          : value?.percent !== undefined
            ? `${value.percent * 100}%`
            : 'auto';
      const build = (node: any): HTMLElement => {
        const element = document.createElement('div');
        elements.set(node.key, element);
        const style = node.style ?? {};
        Object.assign(element.style, {
          boxSizing: 'border-box',
          display: ['grid', 'overlay'].includes(style.display) ? 'grid' : 'flex',
          flexDirection: style.display === 'row' ? 'row' : 'column',
          width: length(style.width),
          height: length(style.height),
          flexGrow: String(style.grow ?? 0),
          flexShrink: String(style.shrink ?? 1),
          flexBasis: length(style.basis),
          padding: (style.padding ?? [0, 0, 0, 0]).map((n: number) => `${n}px`).join(' '),
          columnGap: `${style.gapX ?? 0}px`,
          rowGap: `${style.gapY ?? 0}px`,
          alignItems: style.align ?? 'stretch',
          direction: style.rtl ? 'rtl' : 'ltr',
          gridColumn: style.stacked ? '1' : `span ${style.columnSpan ?? 1}`,
          gridRow: style.stacked ? '1' : 'auto',
          justifyItems: node.style?.display === 'overlay' ? style.justify : undefined,
          gridTemplateRows: style.display === 'overlay' ? 'minmax(0,1fr)' : undefined,
          gridTemplateColumns: (style.display === 'overlay'
            ? [{ fraction: 1 }]
            : (style.columns ?? [])
          )
            .map((track: any) =>
              track.fraction !== undefined ? `minmax(0,${track.fraction}fr)` : length(track),
            )
            .join(' '),
        });
        for (const child of node.children ?? []) element.append(build(child));
        return element;
      };
      const root = build(fixture.root);
      const host = document.createElement('div');
      host.style.width = `${fixture.availableWidth}px`;
      host.append(root);
      document.body.replaceChildren(host);
      return Object.fromEntries(
        [...elements].map(([key, element]) => {
          const rect = element.getBoundingClientRect();
          const parent = element === root ? rect : element.parentElement!.getBoundingClientRect();
          return [
            key,
            { x: rect.x - parent.x, y: rect.y - parent.y, width: rect.width, height: rect.height },
          ];
        }),
      );
    }, fixture);
    expect(frames).toEqual(fixture.expected);
  });
