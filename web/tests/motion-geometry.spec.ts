import { test, expect, type Page } from '@playwright/test';

async function mount(page: Page, source: string, data: Record<string, unknown>) {
  await page.evaluate(
    ({ source, data }) => {
      const { sdk, demo } = window as any;
      demo.surface.dispose();
      demo.session.close();
      const runtime = new sdk.ReloUI();
      const session = runtime.session(sdk.RemoteDocument.create({ source, data }));
      const host = document.getElementById('demo')!;
      host.style.width = '360px';
      host.style.height = '400px';
      const surface = runtime.mount(host, { session, sizing: 'viewport' });
      Object.assign(window, { geometry: { session, surface } });
    },
    { source, data },
  );
}
async function update(page: Page, data: Record<string, unknown>) {
  await page.evaluate((data) => (window as any).geometry.session.updateData(data), data);
}

test.beforeEach(async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  const start = new Date('2026-01-01T00:00:00Z');
  await page.clock.install({ time: start });
  await page.clock.pauseAt(start.getTime() + 60_000);
});

test('capsule radius interpolates measured corners symmetrically in both directions', async ({
  page,
}) => {
  await mount(
    page,
    `<Column><View bind-class="'w-16 h-16 bg-accent transition-radius tween duration-1000 ease-linear ' + (data.round ? 'rounded-full' : 'rounded-none')"/></Column>`,
    { round: false },
  );
  const box = page.locator('#demo [data-relo-type="View"]');
  const radius = () => box.evaluate((el) => parseFloat(getComputedStyle(el).borderRadius));
  await update(page, { round: true });
  await page.clock.runFor(250);
  expect(await radius()).toBeGreaterThan(3);
  expect(await radius()).toBeLessThan(12);
  await page.clock.runFor(800);
  expect(await radius()).toBeCloseTo(32, 0);
  await update(page, { round: false });
  await page.clock.runFor(250);
  expect(await radius()).toBeGreaterThan(20);
  expect(await radius()).toBeLessThan(29);
  await page.clock.runFor(800);
  expect(await radius()).toBe(0);
});

test('enter/exit full-radius endpoints use measured bounds', async ({ page }) => {
  await mount(
    page,
    `<Column><View show="data.open" class="w-16 h-16 bg-accent rounded-none enter:rounded-full exit:rounded-full tween duration-1000 ease-linear"/></Column>`,
    { open: true },
  );
  const box = page.locator('#demo [data-relo-type="View"]');
  await page.clock.runFor(250);
  const radius = await box.evaluate((el) => parseFloat(getComputedStyle(el).borderRadius));
  expect(radius).toBeGreaterThan(20);
  expect(radius).toBeLessThan(29);
});

test('border width is fractional paint and leaves child allocation unchanged', async ({ page }) => {
  await mount(
    page,
    `<Column><Column bind-class="'w-32 h-20 border-accent transition-border shadow-sm tween duration-1000 ease-linear ' + (data.border ? 'border-2' : 'border-0')"><Text text="Stable content"/></Column></Column>`,
    { border: false },
  );
  const box = page.locator('#demo [data-relo-type="Column"]').nth(1);
  const text = page.getByText('Stable content', { exact: true });
  const before = (await text.boundingBox())!;
  await update(page, { border: true });
  await page.clock.runFor(250);
  const current = (await text.boundingBox())!;
  expect(current.x).toBeCloseTo(before.x, 2);
  expect(current.y).toBeCloseTo(before.y, 2);
  expect(current.width).toBeCloseTo(before.width, 2);
  const shadow = await box.evaluate((el) => getComputedStyle(el).boxShadow);
  // CSS borders round to device pixels. The drawn inset stroke must retain its
  // fractional spread, alongside the independently authored outer shadow.
  expect(shadow).toContain('inset');
  expect(shadow).toMatch(/0px 0px 0px 0\.[0-9]+px/);
  expect(shadow).toContain('0px 1px 3px');
  await page.clock.runFor(800);
  const after = (await text.boundingBox())!;
  expect(after.x).toBeCloseTo(before.x, 2);
  expect(after.width).toBeCloseTo(before.width, 2);
});

test('retained show exit preserves the entire text subtree geometry until hidden', async ({
  page,
}) => {
  await mount(
    page,
    `<Column class="p-4 gap-3"><Text text="Fixed heading"/><Column show="data.open" class="enter:opacity-0 exit:opacity-0 tween duration-1000 ease-linear"><Text text="A retained message"/><View class="w-8 h-8 bg-accent rounded-full"/><TextField label="Retained draft" value="draft"/></Column><Text text="Following content"/></Column>`,
    { open: true },
  );
  const panel = page.locator('#demo [data-relo-type="Column"]').nth(1);
  const text = page.getByText('A retained message', { exact: true });
  await page.clock.runFor(1050);
  const before = (await panel.boundingBox())!;
  const textBefore = (await text.boundingBox())!;
  const input = page.getByRole('textbox', { name: 'Retained draft' });
  await input.evaluate((el) => ((window as any).retainedDraft = el));
  await update(page, { open: false });
  await page.clock.runFor(250);
  await expect(panel).toHaveAttribute('inert', '');
  const during = (await panel.boundingBox())!;
  const textDuring = (await text.boundingBox())!;
  for (const key of ['x', 'y', 'width', 'height'] as const) {
    expect(during[key], 'exiting panel ' + key).toBeCloseTo(before[key], 2);
    expect(textDuring[key], 'exiting text ' + key).toBeCloseTo(textBefore[key], 2);
  }
  expect(await panel.evaluate((el) => Number(getComputedStyle(el).opacity))).toBeGreaterThan(0);
  expect(await panel.evaluate((el) => Number(getComputedStyle(el).opacity))).toBeLessThan(1);
  await expect(page.locator('#demo [data-relo-type="View"]')).toHaveCSS('border-radius', '16px');
  await update(page, { open: true });
  await page.clock.runFor(1050);
  expect(await input.evaluate((el) => el === (window as any).retainedDraft)).toBe(true);
  await update(page, { open: false });
  await page.clock.runFor(1050);
  await expect(panel).toBeHidden();
});

test('measured full translations track host resizing without a document update', async ({
  page,
}) => {
  await mount(page, `<Column><View class="w-full h-16 bg-accent translate-x-full"/></Column>`, {});
  const box = page.locator('#demo [data-relo-type="View"]');
  const x = () => box.evaluate((el) => new DOMMatrixReadOnly(getComputedStyle(el).transform).m41);
  expect(await x()).toBeCloseTo(360, 1);
  await page.locator('#demo').evaluate((el) => (el.style.width = '200px'));
  await expect
    .poll(async () => {
      await page.clock.runFor(20);
      return box.evaluate((el) => (el as HTMLElement).offsetWidth);
    })
    .toBe(200);
  expect(await x()).toBeCloseTo(200, 1);
});

test('logical inline enter endpoints use the scoped RTL direction', async ({ page }) => {
  await mount(
    page,
    `<Direction value="rtl"><Column><View class="w-16 h-16 bg-accent enter:translate-inline-full tween duration-1000 ease-linear"/></Column></Direction>`,
    {},
  );
  const box = page.locator('#demo [data-relo-type="View"]');
  await page.clock.runFor(250);
  const x = await box.evaluate((el) => new DOMMatrixReadOnly(getComputedStyle(el).transform).m41);
  expect(x).toBeGreaterThan(-60);
  expect(x).toBeLessThan(-35);
});

test('a resized capsule reverses from its newly measured radius', async ({ page }) => {
  await mount(
    page,
    `<Column><View bind-class="'w-full h-16 bg-accent transition-radius tween duration-1000 ease-linear ' + (data.round ? 'rounded-full' : 'rounded-none')"/></Column>`,
    { round: true },
  );
  const box = page.locator('#demo [data-relo-type="View"]');
  await page.locator('#demo').evaluate((el) => (el.style.width = '48px'));
  await expect
    .poll(async () => {
      await page.clock.runFor(20);
      return box.evaluate((el) => (el as HTMLElement).offsetWidth);
    })
    .toBe(48);
  await update(page, { round: false });
  await page.clock.runFor(250);
  const radius = await box.evaluate((el) => parseFloat(getComputedStyle(el).borderRadius));
  expect(radius).toBeGreaterThan(14);
  expect(radius).toBeLessThan(22);
});

test('removed if subtrees exit at their prior frames and never retain logical controls', async ({
  page,
}) => {
  await mount(
    page,
    `<Column class="p-4 gap-3"><Text text="Heading"/><Column if="data.open" class="enter:opacity-0 exit:opacity-0 tween duration-1000 ease-linear"><Text text="Removed text"/><TextField label="Removed input" value="draft"/></Column></Column>`,
    { open: true },
  );
  await page.clock.runFor(1050);
  const text = page.getByText('Removed text', { exact: true });
  const before = (await text.boundingBox())!;
  await update(page, { open: false });
  await page.clock.runFor(250);
  const clone = page.locator('[data-relo-exit]');
  await expect(clone).toHaveCount(1);
  await expect(clone).toHaveAttribute('inert', '');
  const during = (await clone.getByText('Removed text', { exact: true }).boundingBox())!;
  for (const key of ['x', 'y', 'width', 'height'] as const)
    expect(during[key]).toBeCloseTo(before[key], 1);
  await expect(page.locator('#demo [data-relo-type="TextField"]')).toHaveCount(1); // Inert presentation only.
  await page.clock.runFor(1000);
  await expect(clone).toHaveCount(0);
});

test('reduced policy terminates a retained exit and keeps its controls noninteractive', async ({
  page,
}) => {
  await mount(
    page,
    `<Column><Column show="data.open" class="exit:opacity-0 tween duration-1000"><TextField label="Draft" value="draft"/></Column></Column>`,
    { open: true },
  );
  await update(page, { open: false });
  await page.clock.runFor(200);
  await page.evaluate(() => ((window as any).geometry.session.motionPolicy = 'off'));
  await expect(page.locator('#demo [data-relo-type="Column"]').nth(1)).toBeHidden();
  await expect(page.getByRole('textbox', { name: 'Draft' })).toHaveCount(0);
});

test('Range value motion stays continuous across coarse steps and keyboard uses logical value', async ({
  page,
}) => {
  await mount(
    page,
    `<Column><Range label="Amount" bind-value="data.value" step="25" class="transition-value tween duration-1000 ease-linear" on-change="emit changed with event"/></Column>`,
    { value: 0 },
  );
  const slider = page.getByRole('slider', { name: 'Amount' });
  await update(page, { value: 100 });
  await page.clock.runFor(125);
  const percent = await page
    .locator('.relo-range-fill')
    .evaluate((el) => parseFloat((el as HTMLElement).style.width));
  expect(percent).toBeGreaterThan(5);
  expect(percent).toBeLessThan(20);
  await expect(slider).toHaveAttribute('aria-valuenow', '100');
  expect(await slider.evaluate((el) => (el as HTMLInputElement).valueAsNumber)).toBe(100);
});

test('direct Range dragging does not acquire transition-value lag', async ({ page }) => {
  await mount(
    page,
    `<Column state="{value:0}"><Range label="Amount" model="value" class="transition-value tween duration-1000 ease-linear"/></Column>`,
    {},
  );
  const slider = page.getByRole('slider', { name: 'Amount' });
  const box = (await page.locator('.relo-range').boundingBox())!;
  await page.mouse.move(box.x + box.width * 0.75, box.y + box.height / 2);
  await page.mouse.down();
  await page.mouse.move(box.x + box.width * 0.8, box.y + box.height / 2);
  const logical = Number(await slider.getAttribute('aria-valuenow'));
  expect(logical).toBeGreaterThan(60);
  const shown = await page
    .locator('.relo-range-fill')
    .evaluate((el) => parseFloat((el as HTMLElement).style.width));
  expect(shown).toBeCloseTo(logical, 0);
  await page.mouse.up();
});

test('Scrollbar value motion moves paint while preserving logical keyboard value', async ({
  page,
}) => {
  await mount(
    page,
    `<Column><Scrollbar axis="horizontal" label="Position" thumbFraction="0.2" bind-value="data.value" class="w-64 h-4 transition-value tween duration-1000 ease-linear"/></Column>`,
    { value: 0 },
  );
  const input = page.getByRole('slider');
  await update(page, { value: 1 });
  await page.clock.runFor(250);
  expect(await input.evaluate((el) => (el as HTMLInputElement).valueAsNumber)).toBe(1);
  const offset = await input.evaluate((el) =>
    parseFloat((el as HTMLElement).style.getPropertyValue('--relo-scrollbar-offset')),
  );
  expect(offset).toBeLessThan(-100);
  expect(offset).toBeGreaterThan(-200);
  await expect(input).toHaveAttribute('aria-valuenow', '1');
});
