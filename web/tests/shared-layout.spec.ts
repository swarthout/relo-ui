import { test, expect } from '@playwright/test';

test.beforeEach(async ({ page }) => {
  await page.addInitScript(() => {
    (window as any).__reloSharedLayout = true;
  });
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
});

test('retained Rust frames drive DOM layout and preserve editor identity through updates', async ({
  page,
}) => {
  const errors: string[] = [];
  page.on('pageerror', (error) => errors.push(error.message));
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        data: {},
        source: `
      <Column state="{name:'',enabled:false,count:0}" class="p-4 gap-3">
        <Row ref="sizingRow" class="gap-2"><View ref="fixed" class="w-20 h-10"/><View ref="flexible" class="flex-1 h-10"/></Row>
        <TextField label="Name" model="name"/>
        <Toggle label="Enabled" model="enabled"/>
        <Button title="Increment" on-press="set count to count + 1"/>
        <Text bind-text="count == 1 ? 'Count: 1' : 'Count: 0'"/>
        <Text bind-text="name"/>
      </Column>`,
      }),
    );
    const host = document.getElementById('demo')!;
    host.style.cssText = 'width:360px;height:600px';
    const surface = runtime.mount(host, { session, sizing: 'viewport' });
    Object.assign(window, { shared: { session, surface } });
  });
  const row = page.locator('[data-relo-type="Row"]');
  const views = row.locator(':scope > [data-relo-type="View"]');
  expect((await views.nth(0).boundingBox())!.width).toBe(80);
  expect((await views.nth(1).boundingBox())!.width).toBe(240);
  const editor = page.getByRole('textbox', { name: 'Name' });
  await editor.fill('Retained');
  await editor.evaluate((element) => {
    (window as any).editor = element;
  });
  await page.getByRole('button', { name: 'Increment' }).click();
  await expect(page.getByText('Count: 1', { exact: true })).toBeVisible();
  await page.getByRole('switch', { name: 'Enabled' }).check();
  expect(await editor.evaluate((element) => element === (window as any).editor)).toBe(true);
  await expect(editor).toHaveValue('Retained');
  expect(errors).toEqual([]);
});

test('shared layout preserves nested scroll overflow and equal calendar tracks', async ({
  page,
}) => {
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        data: {},
        source: `
      <Scroll class="h-64"><Column class="gap-4">
        <Grid columns="7" gap="4">${Array.from({ length: 35 }, () => '<View class="h-8"/>').join('')}</Grid>
        <Scroll axis="horizontal" class="h-32"><Row class="gap-3"><View class="w-96 h-28"/><View class="w-96 h-28"/></Row></Scroll>
        <View class="h-256"/>
      </Column></Scroll>`,
      }),
    );
    const host = document.getElementById('demo')!;
    host.style.cssText = 'width:360px;height:600px';
    runtime.mount(host, { session, sizing: 'viewport' });
  });
  const geometry = await page
    .locator('[data-relo-type="Grid"] > .relo-box')
    .evaluateAll((elements) =>
      elements.map((element) => {
        const rect = element.getBoundingClientRect();
        return { x: rect.x, y: rect.y, width: rect.width };
      }),
    );
  expect(new Set(geometry.slice(0, 7).map((rect) => rect.x)).size).toBe(7);
  expect(geometry[7].y).toBeGreaterThan(geometry[0].y);
  const scrolls = await page.locator('.relo-scroll').evaluateAll((elements) =>
    elements.map((element) => ({
      width: element.clientWidth,
      contentWidth: element.scrollWidth,
      height: element.clientHeight,
      contentHeight: element.scrollHeight,
    })),
  );
  expect(scrolls[0].contentHeight).toBeGreaterThan(scrolls[0].height);
  expect(scrolls[1].contentWidth).toBeGreaterThan(scrolls[1].width);
});

test('viewport pages reallocate after keyed insertion and host resize', async ({ page }) => {
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        data: { pages: ['First', 'Second'] },
        source: `<Scroll axis="horizontal" pageExtent="viewport" paging="true" class="h-24"><Row><For each="item" in="data.pages" key="item"><Text bind-text="item"/></For></Row></Scroll>`,
      }),
    );
    const host = document.getElementById('demo')!;
    host.style.cssText = 'width:360px;height:300px';
    const surface = runtime.mount(host, { session, sizing: 'viewport' });
    Object.assign(window, {
      shared: { session, surface },
      retainedPage: [...host.querySelectorAll('[data-relo-type="Text"]')][1],
    });
  });
  const scroll = page.locator('#demo .relo-scroll');
  await expect.poll(() => scroll.evaluate((element) => element.scrollWidth)).toBe(720);
  await page.evaluate(() =>
    (window as any).shared.session.updateData({ pages: ['First', 'Second', 'Third'] }),
  );
  await expect.poll(() => scroll.evaluate((element) => element.scrollWidth)).toBe(1080);
  expect(
    await page
      .getByText('Second', { exact: true })
      .evaluate((element) => element.parentElement === (window as any).retainedPage),
  ).toBe(true);
  await page.evaluate(() => {
    document.getElementById('demo')!.style.width = '420px';
  });
  await expect.poll(() => scroll.evaluate((element) => element.scrollWidth)).toBe(1260);
});

test('disposing during native measurement releases the owner after the active call', async ({
  page,
}) => {
  const errors: string[] = [];
  page.on('pageerror', (error) => errors.push(error.message));
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const state = { armed: false, disposals: 0, context: null as any, surface: null as any };
    const runtime = new sdk.ReloUI();
    runtime.component('Measured', {
      props: sdk.nativeProps({}),
      create(context: any) {
        state.context = context;
        return {
          element: document.createElement('div'),
          update() {},
          dispose() {
            state.disposals++;
          },
          measure() {
            if (state.armed) {
              state.armed = false;
              state.surface.dispose();
            }
            return { width: 100, height: 40 };
          },
        };
      },
    });
    const session = runtime.session(
      sdk.RemoteDocument.create({ source: '<Column><Measured/></Column>' }),
    );
    state.surface = runtime.mount(document.getElementById('demo'), { session });
    state.armed = true;
    state.context.requestLayout();
    Object.assign(window, { measurementTeardown: { state, session } });
  });
  await expect
    .poll(() => page.evaluate(() => (window as any).measurementTeardown.state.disposals))
    .toBe(1);
  await page.evaluate(() => {
    const { state, session } = (window as any).measurementTeardown;
    state.surface.dispose();
    state.context.requestLayout();
    session.close();
  });
  expect(errors).toEqual([]);
});

test('inert layout wrappers disappear while their frames retain all ancestor offsets', async ({
  page,
}) => {
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: `<Column state="{draft:''}" class="p-4"><Row class="p-3 gap-2"><Column class="p-2"><Text text="Flattened leaf"/></Column><Text text="Sibling"/></Row><TextField label="Editor" model="draft"/></Column>`,
      }),
    );
    const host = document.getElementById('demo')!;
    host.style.cssText = 'width:360px;height:600px';
    runtime.mount(host, { session, sizing: 'viewport' });
  });
  await expect(page.locator('[data-relo-type="Row"]')).toHaveCount(0);
  const leaf = await page.getByText('Flattened leaf', { exact: true }).boundingBox();
  const root = await page.locator('#demo [data-relo-type="Column"]').first().boundingBox();
  expect(leaf!.x - root!.x).toBe(16 + 12 + 8);
  await page.getByRole('textbox', { name: 'Editor' }).fill('Still editable');
  await expect(page.getByRole('textbox', { name: 'Editor' })).toHaveValue('Still editable');
});
