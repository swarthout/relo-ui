import { test, expect } from '@playwright/test';
test.beforeEach(async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
});
test('default image loader reserves layout, reports completion and reuses a bounded cache', async ({
  page,
}) => {
  const png = await page.evaluate(() => {
    const c = document.createElement('canvas');
    c.width = c.height = 2;
    c.getContext('2d')!.fillRect(0, 0, 2, 2);
    return c.toDataURL().split(',')[1];
  });
  let requests = 0;
  await page.route('**/parity-pixel.png', (route) => {
    requests++;
    return route.fulfill({ body: Buffer.from(png, 'base64'), contentType: 'image/png' });
  });
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI(),
      session = runtime.session(
        sdk.RemoteDocument.create({
          source: `<Column state="{status:'Loading'}"><Image source="http://127.0.0.1:4173/parity-pixel.png" label="Pixel" class="w-32 h-20" on-load="set status to event.success ? 'Loaded' : 'Failed'"/><Text bind-text="status"/></Column>`,
        }),
      );
    const surface = runtime.mount(document.getElementById('demo'), { session });
    Object.assign(window, { imageTest: { runtime, session, surface } });
  });
  const image = page.locator('#demo img'),
    box = page.locator('#demo [data-relo-type="Image"]');
  const before = (await box.boundingBox())!;
  await expect(page.getByText('Loaded', { exact: true })).toBeVisible();
  await expect
    .poll(() => image.evaluate((element) => (element as HTMLImageElement).naturalWidth))
    .toBe(2);
  expect((await box.boundingBox())!.height).toBe(before.height);
  await expect(page.getByRole('img', { name: 'Pixel' })).toHaveCount(1);
  await page.evaluate(() => {
    const { runtime, session, surface } = (window as any).imageTest;
    surface.dispose();
    (window as any).imageTest.surface = runtime.mount(document.getElementById('demo'), { session });
  });
  await expect(image).toBeVisible();
  expect(requests).toBe(1);
});
test('image byte limits fail locally without leaking the URL or replacing the screen', async ({
  page,
}) => {
  await page.route('**/private-token-image.png', (route) =>
    route.fulfill({ body: 'not an image and too large', contentType: 'image/png' }),
  );
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI(),
      loader = new sdk.DefaultImageLoader({ maxResponseBytes: 8 });
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: `<Column state="{status:'Loading'}"><Image source="http://127.0.0.1:4173/private-token-image.png" label="Photo" bind-placeholder="data.hide ? 'none' : 'default'" class="w-32 h-20" on-load="set status to event.success ? 'Loaded' : 'Failed'"/><Text bind-text="status"/><Text text="Still usable"/></Column>`,
        data: { hide: false },
      }),
    );
    runtime.mount(document.getElementById('demo'), { session, imageLoader: loader.load });
    Object.assign(window, { imageFailure: session });
  });
  await expect(page.getByText('Failed', { exact: true })).toBeVisible();
  await expect(page.getByText('Still usable', { exact: true })).toBeVisible();
  await expect(page.locator('.relo-image-status')).toHaveText('Image unavailable');
  expect(await page.locator('#demo').innerText()).not.toContain('private-token');
  await page.evaluate(() => (window as any).imageFailure.updateData({ hide: true }));
  await expect(page.locator('.relo-image-status')).toBeHidden();
});
test('hidden images abort host work and late resources are released without painting', async ({
  page,
}) => {
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI(),
      session = runtime.session(
        sdk.RemoteDocument.create({
          source:
            '<Image show="data.shown" bind-source="data.source" label="Host image" class="w-32 h-20"/>',
          data: { shown: true, source: 'https://example.com/first.png' },
        }),
      );
    const pending: any[] = [],
      releases: string[] = [];
    const surface = runtime.mount(document.getElementById('demo'), {
      session,
      imageLoader: (request: any) => new Promise((resolve) => pending.push({ request, resolve })),
    });
    Object.assign(window, { imageTest: { session, surface, pending, releases } });
  });
  await page.waitForFunction(() => (window as any).imageTest.pending.length === 1);
  await page.evaluate(() => {
    const t = (window as any).imageTest;
    t.session.updateData({ shown: false, source: 'https://example.com/first.png' });
  });
  expect(
    await page.evaluate(() => (window as any).imageTest.pending[0].request.signal.aborted),
  ).toBe(true);
  await page.evaluate(() => {
    const t = (window as any).imageTest;
    const url = URL.createObjectURL(new Blob(['late'], { type: 'image/png' }));
    t.pending[0].resolve({
      url,
      width: 1,
      height: 1,
      release() {
        t.releases.push('first');
        URL.revokeObjectURL(url);
      },
    });
  });
  await expect
    .poll(() => page.evaluate(() => (window as any).imageTest.releases))
    .toEqual(['first']);
  await expect(page.locator('#demo img')).not.toHaveAttribute('src');
  await page.evaluate(() =>
    (window as any).imageTest.session.updateData({
      shown: true,
      source: 'https://example.com/second.png',
    }),
  );
  await page.waitForFunction(() => (window as any).imageTest.pending.length === 2);
  expect(await page.evaluate(() => (window as any).imageTest.pending[1].request.source)).toContain(
    'second.png',
  );
  await page.evaluate(() => (window as any).imageTest.surface.dispose());
  expect(
    await page.evaluate(() => (window as any).imageTest.pending[1].request.signal.aborted),
  ).toBe(true);
});
