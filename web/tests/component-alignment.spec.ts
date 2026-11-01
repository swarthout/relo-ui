import { test, expect } from '@playwright/test';
import { readdirSync, readFileSync } from 'node:fs';
import { resolve, basename } from 'node:path';

const directory = resolve(import.meta.dirname, '../../components/xml');
const definitions = new Map(
  readdirSync(directory, { recursive: true })
    .map(String)
    .filter((file) => file.endsWith('.xml'))
    .map((file) => [basename(file, '.xml'), readFileSync(resolve(directory, file), 'utf8')]),
);
function bundle(names: string[]) {
  const included = new Set<string>();
  let source = '';
  function include(name: string) {
    if (included.has(name)) return;
    included.add(name);
    const definition = definitions.get(name);
    if (!definition) throw new Error(`Missing component ${name}`);
    source += definition;
    for (const reference of definition.matchAll(/<(Rc[A-Za-z0-9]+)/g)) include(reference[1]);
  }
  names.forEach(include);
  return source;
}

test('shipped control recipes center labels at compact, natural and overridden heights', async ({
  page,
}) => {
  const buttons = [...definitions]
    .filter(([, source]) => source.includes('[props.size]'))
    .map(([name]) => name);
  expect(buttons.length).toBeGreaterThan(50);
  const items = [
    'RcDropdownMenuItem',
    'RcContextMenuItem',
    'RcNavigationMenuItem',
    'RcTabsTrigger',
    'RcToggleGroupItem',
    'RcCalendarDayButton',
  ];
  const names = [
    ...buttons,
    ...items,
    'RcToggle',
    'RcCollapsibleTrigger',
    'RcSelect',
    'RcCombobox',
  ];
  let content = '';
  for (const name of names) {
    const attributes = items.includes(name) ? 'value="example"' : '';
    for (const classes of ['', 'h-14', 'h-auto min-h-12 py-2 w-36']) {
      // Compound choices retain their default trigger height; their root is a Column.
      if ((name === 'RcSelect' || name === 'RcCombobox') && classes) continue;
      const label = classes.includes('h-auto')
        ? 'A label that wraps onto multiple lines'
        : 'Centered';
      const placeholder =
        name === 'RcSelect' || name === 'RcCombobox' ? `placeholder="${label}"` : '';
      content += `<${name} label="${label}" ${placeholder} ${attributes} class="${classes}"/>`;
    }
  }
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(
    async ({ definitions, content }) => {
      const { sdk, demo } = window as any;
      demo.surface.dispose();
      demo.session.close();
      const runtime = new sdk.ReloUI();
      const components = await import('/packages/components/src/index.ts' as string);
      components.installComponents(runtime);
      const session = runtime.session(
        sdk.RemoteDocument.create({
          source: `<UI>${definitions}<RcTheme><Column class="gap-2">${content}</Column></RcTheme></UI>`,
        }),
      );
      const host = document.getElementById('demo')!;
      host.style.cssText = 'width:240px;height:20000px';
      const surface = runtime.mount(host, { session, sizing: 'content' });
      Object.assign(window, { alignment: { session, surface } });
    },
    { definitions: bundle(['RcTheme', ...names]), content },
  );
  const labels = page
    .locator('#demo [data-relo-type="Text"]')
    .filter({ hasText: /^(Centered|A label that wraps onto multiple lines)$/ });
  await expect(labels).toHaveCount(names.length * 3 - 4);
  for (const width of [240, 402]) {
    await page.locator('#demo').evaluate((host, width) => {
      host.style.width = `${width}px`;
    }, width);
    await expect
      .poll(async () => {
        return labels.evaluateAll((elements) =>
          elements.flatMap((label) => {
            const control = label.closest(
              '[data-relo-type="Pressable"], [data-relo-type="Checkable"]',
            )!;
            const a = label.getBoundingClientRect(),
              b = control.getBoundingClientRect();
            const delta = Math.abs(a.y + a.height / 2 - b.y - b.height / 2);
            return delta > 1 || a.height <= 0 || a.top < b.top - 1 || a.bottom > b.bottom + 1
              ? [`${label.textContent}: offset=${delta}, label=${a.height}, control=${b.height}`]
              : [];
          }),
        );
      })
      .toEqual([]);
  }
});
