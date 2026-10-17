import { test, expect } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
test('touch input reaches compact controls through expanded targets', async ({ browser }) => {
  const context = await browser.newContext({
    viewport: { width: 390, height: 844 },
    hasTouch: true,
  });
  try {
    const page = await context.newPage();
    await page.goto('http://127.0.0.1:4173/examples/dom/');
    await page.waitForFunction(() => 'sdk' in window);
    await page.evaluate(() => {
      const { sdk, demo } = window as any;
      demo.surface.dispose();
      demo.session.close();
      const runtime = new sdk.ReloUI(),
        session = runtime.session(
          sdk.RemoteDocument.create({
            source: `<Column state="{count:0,on:false}" class="gap-12 p-8"><Button title="+" class="w-8 h-8 p-0" on-press="set count to count + 1"/><TextField label="Compact" presentation="editor" class="h-8" value=""/><Toggle label="Enabled" model="on"/><Text bind-text="count == 1 and on ? 'Both activated' : 'Pending'"/></Column>`,
          }),
        );
      runtime.mount(document.getElementById('demo'), { session });
    });
    const button = await page.getByRole('button', { name: '+', exact: true }).boundingBox();
    await page.touchscreen.tap(button!.x + button!.width / 2, button!.y - 5);
    const input = page.getByRole('textbox', { name: 'Compact' }),
      box = (await input.boundingBox())!;
    await page.touchscreen.tap(box.x + 15, box.y - 5);
    await expect(input).toBeFocused();
    const toggle = page.getByRole('switch', { name: 'Enabled' }),
      toggleBox = (await toggle.boundingBox())!;
    await page.touchscreen.tap(
      toggleBox.x + toggleBox.width + 10,
      toggleBox.y + toggleBox.height / 2,
    );
    await expect(toggle).toBeChecked();
    await expect(page.getByText('Both activated', { exact: true })).toBeVisible();
  } finally {
    await context.close();
  }
});
test('large text expands natural editors and system reduced motion snaps active layout', async ({
  page,
}) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI(),
      session = runtime.session(
        sdk.RemoteDocument.create({
          source: `<Column><TextField label="Large text" value="Readable"/><View bind-class="'w-12 transition-size tween duration-1000 ' + (data.active ? 'h-24' : 'h-8')"/></Column>`,
          data: { active: false },
        }),
      );
    const surface = runtime.mount(document.getElementById('demo'), {
      session,
      tokens: { textScale: 2 },
    });
    Object.assign(window, { accessibilityTest: { session, surface } });
  });
  const input = page.getByRole('textbox', { name: 'Large text' });
  await expect(input).toHaveCSS('font-size', '30px');
  expect((await input.boundingBox())!.height).toBeGreaterThanOrEqual(64);
  await page.evaluate(() => (window as any).accessibilityTest.session.updateData({ active: true }));
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await expect
    .poll(async () => (await page.locator('#demo [data-relo-type="View"]').boundingBox())!.height)
    .toBeCloseTo(96, 0);
  await expect(page.locator('[data-relo-text-crossfade]')).toHaveCount(0);
  await expect(input).toHaveValue('Readable');
});

test('form, range, table and modal expose valid accessibility relationships', async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI(),
      session = runtime.session(
        sdk.RemoteDocument.create({
          source: `<Column state="{open:false,range:[2,8]}" class="gap-3"><TextField label="Email" value="invalid" validationMessage="Enter an email address"/><Range label="Budget" model="range" min="0" max="10"/><Column semantics="table" columns="2" label="People"><Grid semantics="row" columns="2"><Text semantics="columnHeader" text="Name"/><Text semantics="columnHeader" text="Role"/></Grid><Grid semantics="row" columns="2"><Text semantics="rowHeader" text="Ada"/><Text semantics="cell" text="Engineer"/></Grid></Column><Button title="Open editor" on-press="set open to true"/><Popup label="Editor" model="open"><Column><TextField label="Draft" value=""/><Button title="Close" on-press="set open to false"/></Column></Popup></Column>`,
        }),
      );
    runtime.mount(document.getElementById('demo'), { session });
  });
  const result = await new AxeBuilder({ page })
    .include('#demo')
    .withTags(['wcag2a', 'wcag2aa', 'wcag21aa'])
    .analyze();
  expect(result.violations).toEqual([]);
  await page.getByRole('button', { name: 'Open editor' }).click();
  const modal = await new AxeBuilder({ page })
    .include('#demo')
    .withTags(['wcag2a', 'wcag2aa', 'wcag21aa'])
    .analyze();
  expect(modal.violations).toEqual([]);
  await page.getByRole('button', { name: 'Close', exact: true }).focus();
  await page.keyboard.press('Tab');
  await expect(page.getByRole('textbox', { name: 'Draft' })).toBeFocused();
  await page.keyboard.press('Escape');
  await expect(page.getByRole('button', { name: 'Open editor' })).toBeFocused();
});
