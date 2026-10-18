import { test, expect, type Page } from '@playwright/test';
async function mount(
  page: Page,
  source: string,
  data: Record<string, unknown> = {},
  tokens: Record<string, unknown> = {},
) {
  await page.evaluate(
    ({ source, data, tokens }) => {
      const { sdk, demo } = window as any;
      demo.surface.dispose();
      demo.session.close();
      const runtime = new sdk.ReloUI(),
        session = runtime.session(sdk.RemoteDocument.create({ source, data })),
        host = document.getElementById('demo')!;
      host.style.width = '360px';
      host.style.height = '500px';
      const surface = runtime.mount(host, { session, sizing: 'viewport', tokens });
      Object.assign(window, { parity: { runtime, session, surface } });
    },
    { source, data, tokens },
  );
}
test.beforeEach(async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
});

test('vertical wheels over a horizontal carousel continue scrolling the enclosing page', async ({
  page,
}) => {
  await mount(
    page,
    `<Scroll class="h-64"><Column>
    <Scroll axis="horizontal" class="h-32"><Row><View class="w-96 h-28"/><View class="w-96 h-28"/></Row></Scroll>
    <View class="h-256"/>
  </Column></Scroll>`,
  );
  const scrolls = page.locator('.relo-scroll');
  const outer = scrolls.nth(0),
    inner = scrolls.nth(1);
  const hover = async () => {
    const box = (await inner.boundingBox())!;
    await page.mouse.move(box.x + 100, box.y + 40);
  };
  await hover();
  await page.mouse.wheel(0, 120);
  await expect.poll(() => outer.evaluate((element) => element.scrollTop)).toBeGreaterThan(0);
  expect(await inner.evaluate((element) => element.scrollLeft)).toBe(0);
});
test('editors retain labels, validation relationships, compact presentation and selection', async ({
  page,
}) => {
  await mount(
    page,
    `<Column class="gap-3"><TextField label="Email" bind-value="data.value" bind-validationMessage="data.error"/><TextField label="Compact" value="" presentation="editor"/></Column>`,
    { value: 'person@example.com', error: '' },
  );
  const input = page.getByRole('textbox', { name: 'Email', exact: true });
  await expect(page.locator('.relo-input-label').first()).toHaveText('Email');
  await input.focus();
  await page.evaluate(() => {
    const input = document.querySelector('#demo input') as HTMLInputElement;
    input.setSelectionRange(2, 5);
    (window as any).parity.session.updateData({
      value: 'replacement@example.com',
      error: 'Check this address',
    });
  });
  await expect(input).toHaveAttribute('aria-invalid', 'true');
  const described = await input.getAttribute('aria-describedby');
  await expect(page.locator(`[id="${described}"]`)).toHaveText('Check this address');
  expect(
    await input.evaluate((input) => [
      (input as HTMLInputElement).selectionStart,
      (input as HTMLInputElement).selectionEnd,
    ]),
  ).toEqual([2, 5]);
  await expect(page.locator('.relo-input-error').first()).toHaveAttribute('aria-live', 'polite');
  await expect(page.locator('.relo-editor-only .relo-input-label')).toBeHidden();
  await page.evaluate(() =>
    (window as any).parity.session.updateData({ value: 'replacement@example.com', error: '' }),
  );
  await expect(input).not.toHaveAttribute('aria-invalid');
  await expect(input).not.toHaveAttribute('aria-describedby');
});
test('host themes, native button/input recipes and vector icons update in place', async ({
  page,
}) => {
  await mount(
    page,
    `<Column class="gap-3"><Button title="Brand" class="button-prominent"/><TextField label="Filled" value="" class="input-filled"/><Icon name="bell" label="Bell"/><Theme bind-tokens="{colors:{accent:'#112233'}}"><Button title="Scoped" class="button-prominent"/></Theme></Column>`,
    {},
    {
      colors: { accent: '#123456', 'on-accent': '#FFFFFF', muted: '#EEEEEE' },
      radii: { control: 14 },
      fonts: { button: 20 },
    },
  );
  const brand = page
    .locator('[data-relo-type="Button"]')
    .filter({ has: page.getByRole('button', { name: 'Brand', exact: true }) });
  await expect(brand).toHaveCSS('background-color', 'rgb(18, 52, 86)');
  await expect(brand).toHaveCSS('border-radius', '14px');
  await expect(page.getByRole('textbox', { name: 'Filled', exact: true })).toHaveCSS(
    'background-color',
    'rgb(238, 238, 238)',
  );
  await expect(page.locator('[data-relo-type="Icon"] path')).toHaveAttribute('d', /M18 8/);
  await expect(page.locator('[data-relo-type="Icon"] text')).toHaveCount(0);
  await page.evaluate(() =>
    (window as any).parity.surface.setTheme({
      colors: { accent: '#654321', 'on-accent': '#FFFFFF' },
      textScale: 1.5,
    }),
  );
  await expect(brand).toHaveCSS('background-color', 'rgb(101, 67, 33)');
  await expect(
    page
      .locator('[data-relo-type="Button"]')
      .filter({ has: page.getByRole('button', { name: 'Scoped', exact: true }) }),
  ).toHaveCSS('background-color', 'rgb(17, 34, 51)');
});
test('dual range uses one track and ordered keyboard thumbs; vertical divider keeps its axis', async ({
  page,
}) => {
  await mount(
    page,
    `<Column state="{range:[2,8]}" class="gap-2"><Range label="Budget" model="range" min="0" max="10"/><Row class="h-20"><Divider orientation="vertical"/><Text text="Beside"/></Row></Column>`,
  );
  await expect(page.locator('.relo-range-track')).toHaveCount(1);
  const minimum = page.getByRole('slider', { name: 'Budget minimum' }),
    maximum = page.getByRole('slider', { name: 'Budget maximum' });
  const a = (await minimum.boundingBox())!,
    b = (await maximum.boundingBox())!;
  expect(a.y).toBe(b.y);
  await minimum.focus();
  await minimum.press('End');
  await expect(minimum).toHaveValue('8');
  await expect(maximum).toHaveValue('8');
  const divider = (await page.locator('[data-relo-type="Divider"]').boundingBox())!;
  expect(divider.width).toBe(1);
  expect(divider.height).toBeGreaterThan(50);
});
test('sheet drag and keyboard detents remain controlled requests', async ({ page }) => {
  await mount(
    page,
    `<Column state="{open:false,size:0}"><Button title="Sheet" on-press="set open to true"/><Popup mode="edge" side="bottom" label="Details" model="open" bind-detents="[0.3,0.8]" bind-detent="size" dismissible="false" on-detentChange="set size to event.value"><Text text="Sheet body"/></Popup></Column>`,
  );
  await page.getByRole('button', { name: 'Sheet', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: 'Details' }),
    handle = page.getByRole('separator', { name: 'Details size' });
  const before = (await dialog.boundingBox())!.height;
  const r = (await handle.boundingBox())!;
  await page.mouse.move(r.x + r.width / 2, r.y + r.height / 2);
  await page.mouse.down();
  await page.mouse.move(r.x + r.width / 2, r.y - 210, { steps: 10 });
  await page.mouse.up();
  await expect(handle).toHaveAttribute('aria-valuenow', '1');
  expect((await dialog.boundingBox())!.height).toBeGreaterThan(before + 100);
  await handle.focus();
  await handle.press('ArrowDown');
  await expect(handle).toHaveAttribute('aria-valuenow', '0');
  await expect(page.getByRole('slider', { name: 'Details detent' })).toHaveCount(0);
});
test('anchored popups escape transformed clipping and reposition on scroll', async ({ page }) => {
  await mount(
    page,
    `<Scroll class="h-64"><Column class="gap-3 translate-x-4 overflow-hidden" state="{open:false}"><View class="h-32"/><Button ref="trigger" title="Anchor" on-press="set open to true"/><Popup label="Menu" mode="anchored" side="bottom" anchor="trigger" model="open"><Text text="Anchored content"/></Popup><View class="h-80"/></Column></Scroll>`,
  );
  await page.getByRole('button', { name: 'Anchor', exact: true }).click();
  const popup = page.getByRole('dialog', { name: 'Menu' });
  await expect(popup).toBeVisible();
  const before = (await popup.boundingBox())!;
  expect(before.x).toBeGreaterThanOrEqual(8);
  await page.locator('#demo .relo-scroll').evaluate((element) => {
    element.scrollTop += 80;
  });
  await expect.poll(async () => (await popup.boundingBox())!.y).toBeLessThan(before.y - 30);
  await page.keyboard.press('Escape');
  await expect(popup).toHaveCount(0);
});
test('table semantics include row/column indices and header associations', async ({ page }) => {
  await mount(
    page,
    `<Column semantics="table" columns="2" label="People"><Grid semantics="row" columns="2"><Text semantics="columnHeader" text="Name"/><Text semantics="columnHeader" text="Role"/></Grid><Grid semantics="row" columns="2"><Text semantics="rowHeader" text="Ada"/><Text semantics="cell" text="Engineer"/></Grid></Column>`,
  );
  await expect(page.getByRole('table', { name: 'People' })).toHaveAttribute('aria-rowcount', '2');
  const cell = page.getByRole('cell', { name: 'Engineer' });
  await expect(cell).toHaveAttribute('aria-rowindex', '2');
  await expect(cell).toHaveAttribute('aria-colindex', '2');
  const ids = (await cell.getAttribute('aria-describedby'))!.split(' ');
  expect(ids.length).toBe(2);
});
