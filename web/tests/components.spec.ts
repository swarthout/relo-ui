import { test, expect } from '@playwright/test';
test('browser support services match native calendar, selection, query and toast contracts', async ({
  page,
}) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  const result = await page.evaluate(async () => {
    const s = await import('/packages/components/src/index.ts' as string);
    const page = s.calendarPage({ month: '2024-02', weekStart: 1, today: '2024-02-29' });
    let toasts: any[] = [];
    for (let id = 0; id < 4; id++)
      toasts = s.toastPush({ value: toasts, item: { id, title: 'Saved' } });
    const range = s.select({
      mode: 'range',
      value: s.select({ mode: 'range', value: null, item: '2026-10-08' }),
      item: '2026-10-04',
    });
    const query = s.query({
      query: 'CAFE',
      items: [
        { id: '1', label: 'Cafe Latte' },
        { id: '2', label: 'Café' },
        { id: '3', label: 'Tea' },
      ],
    });
    const invalid = [
      () => s.calendarPage({ month: '2024-13' }),
      () => s.select({ mode: 'multiple', value: ['a', 'a'], item: 'b' }),
      () => s.toastPush({ item: { id: 'a', duration: 'fast' } }),
      () => s.query({ query: '', items: [], unexpected: true }),
    ].map((run) => {
      try {
        run();
        return false;
      } catch {
        return true;
      }
    });
    return {
      first: page.days[0].id,
      days: page.days.length,
      leap: page.days.find((day: any) => day.id === '2024-02-29').today,
      range,
      query: query.map((row: any) => row.id),
      active: toasts.map((row) => row.active),
      after: s.toastRemove({ value: toasts, id: 0 }).map((row: any) => row.active),
      invalid,
    };
  });
  expect(result).toEqual({
    first: '2024-01-29',
    days: 42,
    leap: true,
    range: { start: '2026-10-04', end: '2026-10-08' },
    query: ['1', '2'],
    active: [true, true, true, false],
    after: [true, true, true],
    invalid: [true, true, true, true],
  });
});
test('shared Components gallery supports choices, one-buffer OTP and retained dialog editors', async ({
  page,
}) => {
  await page.goto('/playground/');
  await expect(page.locator('#state')).toHaveText('Live');
  await page.getByLabel('Example', { exact: true }).selectOption('components-controls');
  const preview = page.frameLocator('#preview');
  await preview.getByRole('textbox', { name: 'Name', exact: true }).fill('Draft');
  await preview.getByRole('checkbox', { name: 'Accept terms', exact: true }).click();
  await expect(
    preview.getByRole('checkbox', { name: 'Accept terms', exact: true }),
  ).toHaveAttribute('aria-checked', 'true');
  await preview.getByRole('textbox', { name: 'Verification code', exact: true }).fill('12-34');
  await expect(
    preview.getByRole('textbox', { name: 'Verification code', exact: true }),
  ).toHaveValue('1234');
  await preview.getByRole('button', { name: 'Continue', exact: true }).click();
  await preview.getByRole('textbox', { name: 'Name in dialog', exact: true }).fill('Retained');
  await preview.getByRole('button', { name: 'Done', exact: true }).click();
  await expect(preview.getByRole('textbox', { name: 'Name', exact: true })).toHaveValue('Retained');
  await expect(page.locator('#diagnostic')).toBeEmpty();
});
test('shared reference apps render local assets and delegate navigation to the bundled host', async ({
  page,
}) => {
  await page.goto('/playground/');
  await expect(page.locator('#state')).toHaveText('Live');
  const preview = page.frameLocator('#preview');
  for (const name of ['airbnb-explore', 'steam-home']) {
    await page.getByLabel('Example', { exact: true }).selectOption(name);
    await expect(page.locator('#source')).toHaveValue(
      name === 'airbnb-explore' ? /name="PhotoCard"/ : /name="SteamGameCard"/,
    );
    await expect(page.locator('#state')).toHaveText('Live');
    await expect(preview.locator('[data-relo-type="Image"]').first()).toBeVisible();
    await preview.locator('[data-relo-type="Image"]').first().scrollIntoViewIfNeeded();
    await expect
      .poll(() =>
        preview
          .locator('img')
          .first()
          .evaluate((image) => (image as HTMLImageElement).naturalWidth),
      )
      .toBeGreaterThan(0);
    await page.locator('#clear-log').click();
    if (name === 'airbnb-explore') {
      const save = preview.getByRole('button', { name: /^Save / }).first();
      const label = (await save.getAttribute('aria-label'))!;
      await save.click();
      await expect(
        preview
          .getByRole('button', { name: `Remove ${label.slice(5)} from wishlists`, exact: true })
          .first(),
      ).toBeVisible();
      await expect(page.locator('#log')).toContainText('favorites.save');
      await preview.getByRole('button', { name: 'Step onto Edge sky deck', exact: true }).click();
    } else {
      await preview.getByRole('button', { name: 'Forza Horizon 6', exact: true }).first().click();
    }
    await expect(page.locator('#log')).toContainText('navigation');
    await expect(page.locator('#diagnostic')).toBeEmpty();
  }
});

test('shared motion example retargets and honors playground motion policy', async ({ page }) => {
  await page.goto('/playground/');
  await expect(page.locator('#state')).toHaveText('Live');
  await page.getByLabel('Example', { exact: true }).selectOption('motion-transforms');
  const preview = page.frameLocator('#preview');
  const tile = preview.locator('[data-relo-type="View"]');
  await preview.getByRole('button', { name: 'Retarget transforms', exact: true }).click();
  await expect
    .poll(() =>
      tile.evaluateAll((elements) =>
        elements.some(
          (element) => new DOMMatrixReadOnly(getComputedStyle(element).transform).m41 > 50,
        ),
      ),
    )
    .toBe(true);
  await page.getByRole('combobox', { name: 'Motion', exact: true }).selectOption('off');
  await preview.getByRole('button', { name: 'Retarget transforms', exact: true }).click();
  await expect(page.locator('#diagnostic')).toBeEmpty();
});

for (const scenario of [
  { name: 'presence', toggle: 'Toggle retained', editor: 'Retained note' },
  { name: 'layout', toggle: 'Expand panel', editor: 'Retained draft' },
])
  test(`shared ${scenario.name} motion example preserves its live draft`, async ({ page }) => {
    await page.goto('/playground/');
    await expect(page.locator('#state')).toHaveText('Live');
    await page.getByLabel('Example', { exact: true }).selectOption(`motion-${scenario.name}`);
    const preview = page.frameLocator('#preview');
    const toggle = preview.getByRole('button', { name: scenario.toggle, exact: true });
    if (scenario.name === 'layout') await toggle.click();
    const editor = preview.getByRole('textbox', { name: scenario.editor, exact: true });
    await editor.fill('Kept across motion');
    await toggle.click();
    await toggle.click();
    await expect(editor).toHaveValue('Kept across motion');
    await expect(editor).toBeVisible();
    await expect(page.locator('#diagnostic')).toBeEmpty();
  });

test('notification timers pause and resume without duplicate expirations', async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(async () => {
    const sdk = await import('/packages/web/dist/index.js' as string),
      components = await import('/packages/components/dist/index.js' as string);
    const runtime = await sdk.ReloUI.create();
    components.installComponents(runtime);
    const session = runtime.session(
      sdk.RemoteDocument.create({
        data: { paused: true },
        source: `<Column state="{active:true}"><RcNativeTimer bind-value="active" duration="40" bind-paused="data.paused" on-change="set active to event.value"/><Text bind-text="active ? 'Timer paused' : 'Timer expired'"/></Column>`,
      }),
    );
    const host = document.createElement('div');
    host.style.width = '300px';
    document.body.append(host);
    runtime.mount(host, { session });
    Object.assign(window, { timerSession: session });
  });
  await page.waitForTimeout(100);
  await expect(page.getByText('Timer paused', { exact: true })).toBeVisible();
  await page.evaluate(() => (window as any).timerSession.updateData({ paused: false }));
  await expect(page.getByText('Timer expired', { exact: true })).toBeVisible();
});
