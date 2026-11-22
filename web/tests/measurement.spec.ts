import { test, expect } from '@playwright/test';

test('motion channels preserve first-fit reuse and reset after capacity exhaustion', async ({
  page,
}) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  const result = await page.evaluate(() => {
    const { demo } = window as any;
    const motion = demo.surface.motion;
    motion.clear();
    const allocated = Array.from({ length: 1024 }, (_, index) => motion.allocate(index, 0));
    const full = motion.allocate(1, 0);
    motion.rows[3 * 32 + 17] = 1;
    motion.release({ rows: [7, 3] });
    const reused = [motion.allocate(99, 0), motion.allocate(100, 0)];
    const reset = [motion.rows[3 * 32], motion.rows[3 * 32 + 17]];
    const fullAgain = motion.allocate(1, 0);
    motion.clear();
    const afterClear = motion.allocate(101, 0);
    demo.surface.dispose();
    demo.session.close();
    return { allocated, full, reused, reset, fullAgain, afterClear };
  });
  expect(result.allocated).toEqual(Array.from({ length: 1024 }, (_, index) => index));
  expect(result.full).toBe(-1);
  expect(result.reused).toEqual([3, 7]);
  expect(result.reset).toEqual([99, 0]);
  expect(result.fullAgain).toBe(-1);
  expect(result.afterClear).toBe(0);
});

test('repeated local edits retain a stable geometry working set', async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  const result = await page.evaluate(async () => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source:
          '<Column><Text bind-text="data.label"/><Column>' +
          Array.from({ length: 100 }, (_, index) => `<Text text="Static row ${index}"/>`).join('') +
          '</Column></Column>',
        data: { label: 'Edit 0' },
      }),
    );
    const surface = runtime.mount(document.getElementById('demo')!, { session });
    session.updateData({ label: 'Edit 1' });
    const modulePath = '/packages/web/dist/wasm/relo_wasm.js';
    const memory = (await (await import(modulePath)).default()).memory;
    const initialBytes = memory.buffer.byteLength;
    const initialNodes = session.graphIndex.size;
    for (let index = 2; index <= 100; index++) session.updateData({ label: `Edit ${index}` });
    const result = {
      initialBytes,
      finalBytes: memory.buffer.byteLength,
      initialNodes,
      finalNodes: session.graphIndex.size,
      layoutNodes: surface.sharedLayout.nodes.size,
      latest: document.getElementById('demo')!.textContent!.includes('Edit 100'),
      lastRow: document.getElementById('demo')!.textContent!.includes('Static row 99'),
    };
    surface.dispose();
    session.close();
    return result;
  });
  expect(result.latest && result.lastRow).toBe(true);
  expect(result.initialBytes).toBeGreaterThan(0);
  expect(result.finalBytes).toBeLessThan(result.initialBytes * 2);
  expect(result.finalNodes).toBe(result.initialNodes);
  expect(result.layoutNodes).toBe(result.initialNodes);
});

test('controlled scrollbar offsets update without remeasuring the tree', async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  const result = await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source:
          '<Column><Scrollbar bind-value="data.offset" thumbFraction="0.5" class="w-11 h-40"/><Text text="Following"/></Column>',
        data: { offset: 0 },
      }),
    );
    const surface = runtime.mount(document.getElementById('demo')!, { session });
    let measurements = 0;
    const original = surface.sharedLayout.measure.bind(surface.sharedLayout);
    surface.sharedLayout.measure = (...args: any[]) => {
      measurements++;
      return original(...args);
    };
    session.updateData({ offset: 0.5 });
    const result = {
      work: measurements,
      value: document.querySelector<HTMLInputElement>('.relo-scrollbar')!.value,
    };
    surface.dispose();
    session.close();
    return result;
  });
  expect(result.value).toBe('0.5');
  expect(result.work).toBe(0);
});

test('retained descendants relayout when their scoped direction changes', async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source:
          '<Direction bind-value="data.direction"><Row class="gap-2"><Text text="First" class="w-16"/><Text text="Second" class="w-16"/></Row></Direction>',
        data: { direction: 'ltr' },
      }),
    );
    runtime.mount(document.getElementById('demo')!, { session });
    Object.assign(window, { directionSession: session });
  });
  const first = page.getByText('First', { exact: true });
  const second = page.getByText('Second', { exact: true });
  expect((await first.boundingBox())!.x).toBeLessThan((await second.boundingBox())!.x);
  await page.evaluate(() => (window as any).directionSession.updateData({ direction: 'rtl' }));
  expect((await first.boundingBox())!.x).toBeGreaterThan((await second.boundingBox())!.x);
});

test('equivalent text keeps independent width and font measurements after theme changes', async ({
  page,
}) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: `<Column>
      <Text text="One two three four five six seven eight" class="w-16 font-body"/>
      <Text text="One two three four five six seven eight" class="w-48 font-body"/>
      <Text text="One two three four five six seven eight" class="w-16 font-title"/>
    </Column>`,
      }),
    );
    const surface = runtime.mount(document.getElementById('demo')!, { session });
    Object.assign(window, { textSurface: surface });
  });
  const heights = () =>
    page
      .locator('[data-relo-type="Text"]')
      .evaluateAll((nodes) => nodes.map((node) => node.getBoundingClientRect().height));
  const before = await heights();
  expect(before[0]).toBeGreaterThan(before[1]);
  expect(before[2]).toBeGreaterThan(before[0]);
  await page.evaluate(() =>
    (window as any).textSurface.setTheme({ fonts: { body: 28, title: 12 } }),
  );
  const after = await heights();
  expect(after[0]).toBeGreaterThan(before[0]);
  expect(after[2]).toBeLessThan(before[2]);
});

test('adapter intrinsic changes invalidate their ancestors and retain sibling measurements', async ({
  page,
}) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const state = { heights: [40, 40], calls: [0, 0], contexts: [] as any[] };
    const runtime = new sdk.ReloUI();
    runtime.component('Probe', {
      props: sdk.nativeProps({}),
      create(context: any) {
        const index = state.contexts.length;
        state.contexts.push(context);
        return {
          element: document.createElement('div'),
          update() {},
          dispose() {},
          measure() {
            state.calls[index]++;
            return { width: 100, height: state.heights[index] };
          },
        };
      },
    });
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source:
          '<Column><Column><Probe/></Column><Column><Probe/></Column><Text text="Following"/></Column>',
      }),
    );
    const host = document.getElementById('demo')!;
    host.style.width = '360px';
    const surface = runtime.mount(host, { session });
    Object.assign(window, { measurement: { state, surface } });
  });
  await page.waitForTimeout(100);
  const before = await page.getByText('Following', { exact: true }).boundingBox();
  const siblingCalls = await page.evaluate(() => (window as any).measurement.state.calls[1]);
  await page.evaluate(() => {
    const { state } = (window as any).measurement;
    state.heights[0] = 80;
    state.contexts[0].requestLayout();
  });
  await expect
    .poll(async () => (await page.getByText('Following', { exact: true }).boundingBox())!.y)
    .toBeCloseTo(before!.y + 40, 1);
  expect(await page.evaluate(() => (window as any).measurement.state.calls[1])).toBe(siblingCalls);
  const work = await page.evaluate(() => {
    const { surface, state } = (window as any).measurement;
    const before = [...state.calls];
    surface.layout();
    return { before, after: state.calls };
  });
  expect(work.after).toEqual(work.before);
});

test('scroll-driven graph updates preserve browser offsets without redundant assignments', async ({
  page,
}) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: `<Column state="{offset:0}"><Text bind-text="offset == 0 ? 'Start' : 'Scrolled'"/><Scroll class="h-64" on-scroll.latest="set offset to event.offset"><View class="h-500"/></Scroll></Column>`,
      }),
    );
    const host = document.getElementById('demo')!;
    host.style.cssText = 'width:360px;height:500px';
    const surface = runtime.mount(host, { session, sizing: 'viewport' });
    const scroll = host.querySelector<HTMLElement>('.relo-scroll')!;
    const descriptor = Object.getOwnPropertyDescriptor(Element.prototype, 'scrollTop')!;
    let writes = 0;
    Object.defineProperty(scroll, 'scrollTop', {
      get() {
        return descriptor.get!.call(this);
      },
      set(value) {
        writes++;
        descriptor.set!.call(this, value);
      },
    });
    Object.assign(window, { scrollOwnership: { surface, session, writes: () => writes } });
  });
  const scroll = page.locator('[data-relo-type="Scroll"]>.relo-scroll');
  for (let index = 0; index < 4; index++) {
    const previous = await scroll.evaluate((element) => {
      const before = element.scrollTop;
      element.scrollBy(0, 120);
      return before;
    });
    await expect
      .poll(() => scroll.evaluate((element) => element.scrollTop))
      .toBeGreaterThan(previous);
  }
  await expect(page.getByText('Scrolled', { exact: true })).toBeVisible();
  expect(await page.evaluate(() => (window as any).scrollOwnership.writes())).toBe(0);
});

test('paint-only focus skips layout and a synchronous host resize still updates geometry', async ({
  page,
}) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source:
          '<Column><Pressable label="Paint" class="focused:bg-accent"><Text text="Paint"/></Pressable><Range label="Budget" bind-value="data.value"/></Column>',
        data: { value: 50 },
      }),
    );
    const host = document.getElementById('demo')!;
    host.style.cssText = 'width:360px;height:500px';
    const surface = runtime.mount(host, {
      session,
      sizing: 'viewport',
      tokens: { colors: { accent: '#146c52' } },
    });
    const engine = surface.sharedLayout.engine;
    const prepare = engine.prepare.bind(engine);
    let layouts = 0;
    engine.prepare = (...args: any[]) => {
      layouts++;
      return prepare(...args);
    };
    Object.assign(window, { paintOnly: { surface, session, layouts: () => layouts } });
  });
  await page.getByRole('button', { name: 'Paint', exact: true }).focus();
  await expect(page.getByRole('button', { name: 'Paint', exact: true }).locator('..')).toHaveCSS(
    'background-color',
    'rgb(20, 108, 82)',
  );
  expect(await page.evaluate(() => (window as any).paintOnly.layouts())).toBe(0);
  const resized = await page.evaluate(() => {
    const { session } = (window as any).paintOnly;
    document.getElementById('demo')!.style.width = '300px';
    session.updateData({ value: 60 });
    return document.querySelector('[data-relo-type="Pressable"]')!.getBoundingClientRect().width;
  });
  expect(resized).toBe(300);
});
