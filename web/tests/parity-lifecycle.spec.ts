import { test, expect, type Page } from '@playwright/test';
async function mount(page: Page, source: string, data: Record<string, unknown> = {}) {
  await page.evaluate(
    ({ source, data }) => {
      const { sdk, demo } = window as any;
      demo.surface.dispose();
      demo.session.close();
      const runtime = new sdk.ReloUI(),
        session = runtime.session(sdk.RemoteDocument.create({ source, data })),
        host = document.getElementById('demo')!;
      host.style.width = '360px';
      host.style.height = '400px';
      const errors: any[] = [];
      session.onError((error: any) => errors.push({ code: error.code, location: error.location }));
      const surface = runtime.mount(host, { session, sizing: 'viewport' });
      Object.assign(window, { parity: { runtime, session, surface, errors } });
    },
    { source, data },
  );
}
test.beforeEach(async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
});
test('retained show fades reverse the same live editor without exit clones', async ({ page }) => {
  await mount(
    page,
    `<Column><Column show="data.shown" class="enter:opacity-0 exit:opacity-0 tween duration-400"><TextField label="Retained" value="draft"/></Column></Column>`,
    { shown: true },
  );
  const panel = page.locator('#demo [data-relo-type="Column"]').nth(1),
    input = page.getByRole('textbox', { name: 'Retained' });
  await expect(input).toBeVisible();
  await page.waitForTimeout(450);
  await input.evaluate((element) => ((window as any).retainedEditor = element));
  await input.focus();
  const before = await panel.evaluate((element) => element.getBoundingClientRect().height);
  await page.evaluate(() => (window as any).parity.session.updateData({ shown: false }));
  await expect(panel).toHaveAttribute('inert', '');
  expect(await page.evaluate(() => document.activeElement === (window as any).retainedEditor)).toBe(
    false,
  );
  await expect
    .poll(() => panel.evaluate((element) => Number(getComputedStyle(element).opacity)))
    .toBeLessThan(0.9);
  await expect(page.locator('[data-relo-exit]')).toHaveCount(0);
  await page.evaluate(() => (window as any).parity.session.updateData({ shown: true }));
  await expect(input).toBeVisible();
  expect(await input.evaluate((element) => element === (window as any).retainedEditor)).toBe(true);
  await expect
    .poll(() => panel.evaluate((element) => Number(getComputedStyle(element).opacity)))
    .toBeGreaterThan(0.99);
  expect((await panel.boundingBox())!.height).toBeCloseTo(before, 0);
});
test('popup dismissal animates its presentation and can reverse before disposal', async ({
  page,
}) => {
  await mount(
    page,
    `<Column><Popup label="Animated" mode="modal" bind-value="data.open" class="enter:opacity-0 exit:opacity-0 tween duration-400"><TextField label="Popup draft" value="retained"/></Popup></Column>`,
    { open: true },
  );
  const dialog = page.locator('#demo dialog');
  await expect(dialog).toBeVisible();
  await page.waitForTimeout(450);
  await page
    .getByRole('textbox', { name: 'Popup draft' })
    .evaluate((element) => ((window as any).popupEditor = element));
  await page.evaluate(() => (window as any).parity.session.updateData({ open: false }));
  await expect(dialog).toHaveAttribute('open', '');
  await expect(dialog).toHaveAttribute('inert', '');
  await expect
    .poll(() => dialog.evaluate((element) => Number(getComputedStyle(element).opacity)))
    .toBeLessThan(0.9);
  await page.evaluate(() => (window as any).parity.session.updateData({ open: true }));
  await expect(page.getByRole('textbox', { name: 'Popup draft' })).toBeVisible();
  expect(
    await dialog.locator('input').evaluate((element) => element === (window as any).popupEditor),
  ).toBe(true);
  await page.evaluate(() => {
    const p = (window as any).parity;
    p.session.motionPolicy = 'off';
    p.session.updateData({ open: false });
  });
  await expect(dialog).not.toHaveAttribute('open');
});
test('variable-height list edits and prepend retain the visible keyed anchor', async ({ page }) => {
  const items = Array.from({ length: 70 }, (_, id) => ({ id, text: `Row ${id}`, tall: false }));
  await mount(
    page,
    `<List bind-items="data.items" class="h-64"><Item name="row" key="row.id"><Text bind-text="row.text" bind-class="row.tall ? 'h-32' : 'h-12'"/></Item></List>`,
    { items },
  );
  const scroll = page.locator('#demo .relo-scroll');
  await scroll.evaluate((element) => {
    element.scrollTop = 1100;
  });
  await expect.poll(() => page.locator('#demo [data-relo-type="Text"]').count()).toBeGreaterThan(3);
  await expect
    .poll(() =>
      page.locator('#demo [data-relo-type="Text"]').evaluateAll((elements) => {
        const r = document.querySelector('#demo .relo-scroll')!.getBoundingClientRect();
        return elements.some((element) => {
          const box = element.getBoundingClientRect();
          return box.bottom > r.top && box.top < r.bottom;
        });
      }),
    )
    .toBe(true);
  const anchor = await page.evaluate(() => {
    const scroll = document.querySelector('#demo .relo-scroll')!,
      top = scroll.getBoundingClientRect().top;
    const row = [...document.querySelectorAll<HTMLElement>('#demo [data-relo-type="Text"]')].find(
      (element) => element.getBoundingClientRect().bottom > top,
    )!;
    return { text: row.textContent!, offset: row.getBoundingClientRect().top - top };
  });
  const updated = [
    { id: 100, text: 'Prepended', tall: true },
    ...items.map((row) => ({ ...row, tall: row.id < 20 })),
  ];
  await page.evaluate((items) => (window as any).parity.session.updateData({ items }), updated);
  const row = page.getByText(anchor.text, { exact: true });
  await expect(row).toBeVisible();
  await expect
    .poll(async () => {
      const top = await scroll.evaluate((element) => element.getBoundingClientRect().top);
      return Math.abs((await row.boundingBox())!.y - top - anchor.offset);
    })
    .toBeLessThan(2);
});
test('custom prop failures report the original XML attribute and preserve the accepted graph', async ({
  page,
}) => {
  await page.evaluate(() => {
    const { sdk, z, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    runtime.component('Rating', {
      props: sdk.nativeProps({ value: sdk.literal.number(z.number()) }),
      create() {
        const element = document.createElement('div');
        return {
          element,
          update(props: any) {
            element.textContent = String(props.value);
          },
          dispose() {},
        };
      },
    });
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: '<Column>\n  <Rating bind-value="data.value"/>\n</Column>',
        data: { value: 3 },
      }),
    );
    const surface = runtime.mount(document.getElementById('demo'), { session });
    Object.assign(window, { parity: { runtime, session, surface } });
  });
  const error = await page.evaluate(() => {
    try {
      (window as any).parity.session.updateData({ value: 'bad' });
    } catch (error: any) {
      return { code: error.code, location: error.location, message: error.message };
    }
  });
  expect(error!.code).toBe('invalidArguments');
  expect(error!.location).toMatch(/line 2, column \d+, attribute value, bytes \d+\.\.\d+/);
  expect(error!.message).toContain('Rating');
  await expect(page.getByText('3', { exact: true })).toBeVisible();
});

test('RTL viewport paging keeps logical indices and browser scroll snapping', async ({ page }) => {
  await mount(
    page,
    `<Column state="{page:0}" class="gap-2"><Scroll axis="horizontal" paging="true" pageExtent="viewport" bind-page="page" class="h-24" on-pageChange="set page to event.index"><Row><Text text="First"/><Text text="Second"/><Text text="Third"/></Row></Scroll><Text bind-text="page == 1 ? 'Logical second' : 'Other page'"/></Column>`,
  );
  await page.evaluate(() => {
    const p = (window as any).parity;
    p.surface.options.direction = 'rtl';
    p.surface.element.dir = 'rtl';
    p.surface.render(p.session.graph);
  });
  const scroll = page.locator('#demo .relo-scroll');
  await expect(scroll).toHaveCSS('scroll-snap-type', 'x mandatory');
  expect(await scroll.evaluate((element) => element.scrollWidth / element.clientWidth)).toBeCloseTo(
    3,
    1,
  );
  await scroll.evaluate((element) => {
    element.scrollLeft = -element.clientWidth;
  });
  await expect(page.getByText('Logical second', { exact: true })).toBeVisible();
});

test('fixed lifecycle size endpoints animate without a transition selector', async ({ page }) => {
  await mount(
    page,
    `<Column><View show="data.shown" class="w-48 h-28 bg-accent enter:w-24 enter:h-8 exit:w-24 exit:h-8 tween duration-400"/><Text text="Following"/></Column>`,
    { shown: true },
  );
  const panel = page.locator('#demo [data-relo-type="View"]');
  await expect.poll(async () => (await panel.boundingBox())!.height).toBeCloseTo(112, 0);
  await page.evaluate(() => (window as any).parity.session.updateData({ shown: false }));
  await expect(panel).toHaveAttribute('inert', '');
  await expect.poll(async () => (await panel.boundingBox())?.height ?? 0).toBeLessThan(100);
  await page.evaluate(() => (window as any).parity.session.updateData({ shown: true }));
  await expect.poll(async () => (await panel.boundingBox())!.height).toBeCloseTo(112, 0);
});

test('padded collapse moves siblings below the inset minimum and reverses the live editor', async ({
  page,
}) => {
  const start = new Date('2026-01-01T00:00:00Z');
  await page.clock.install({ time: start });
  await page.clock.pauseAt(start.getTime() + 60_000);
  await mount(
    page,
    `<Column><Column show="data.shown" class="h-40 p-6 border overflow-hidden transition-size enter:h-0 exit:h-0 tween duration-600"><TextField label="Padded draft" value="draft"/></Column><Text text="After padded panel"/></Column>`,
    { shown: true },
  );
  const panel = page.locator('#demo [data-relo-type="Column"]').nth(1);
  const following = page.getByText('After padded panel', { exact: true });
  const input = page.getByRole('textbox', { name: 'Padded draft' });
  await page.clock.runFor(650);
  await expect
    .poll(async () => (await following.boundingBox())!.y - (await panel.boundingBox())!.y)
    .toBeCloseTo(160, 0);
  await input.evaluate((element) => {
    (window as any).paddedEditor = element;
  });
  await page.evaluate(() => (window as any).parity.session.updateData({ shown: false }));
  // The flow allocation must pass below 2*padding+2*border before hiding.
  await page.clock.runFor(500);
  expect((await following.boundingBox())!.y - (await panel.boundingBox())!.y).toBeLessThan(40);
  await page.evaluate(() => (window as any).parity.session.updateData({ shown: true }));
  await page.clock.runFor(650);
  await expect
    .poll(async () => (await following.boundingBox())!.y - (await panel.boundingBox())!.y)
    .toBeCloseTo(160, 0);
  expect(await input.evaluate((element) => element === (window as any).paddedEditor)).toBe(true);
  await expect(input).toHaveValue('draft');
});

test('resizing crossfades stable text layouts and retains one live editor', async ({ page }) => {
  await mount(
    page,
    `<Column><Column bind-class="'transition-size spring-soft p-2 ' + (data.wide ? 'w-72 h-48' : 'w-32 h-64')"><Text semantics="heading" text="Text wrapping stays stable during an animated resize"/><TextField label="Live draft" value="retained"/></Column></Column>`,
    { wide: false },
  );
  const input = page.getByRole('textbox', { name: 'Live draft' });
  await input.evaluate((element) => ((window as any).crossfadeEditor = element));
  await page.evaluate(() => (window as any).parity.session.updateData({ wide: true }));
  const effect = page.locator('[data-relo-text-crossfade]');
  await expect(effect).toHaveCount(1);
  await expect(effect).toHaveAttribute('aria-hidden', 'true');
  await expect(
    page.getByRole('heading', { name: 'Text wrapping stays stable during an animated resize' }),
  ).toHaveCount(1);
  const width = await effect
    .locator(':scope > :last-child')
    .evaluate((element) => element.getBoundingClientRect().width);
  await page.waitForTimeout(100);
  expect(
    await effect
      .locator(':scope > :last-child')
      .evaluate((element) => element.getBoundingClientRect().width),
  ).toBeCloseTo(width, 1);
  await effect.evaluate((element) => ((window as any).oldTextEffect = element));
  await page.evaluate(() => (window as any).parity.session.updateData({ wide: false }));
  expect(
    await effect.evaluate((element) => element !== (window as any).oldTextEffect),
    JSON.stringify(
      await page.locator('#demo [data-relo-type]').evaluateAll((elements) =>
        elements.map((element) => ({
          type: element.getAttribute('data-relo-type'),
          frame: (element as HTMLElement).style.cssText,
          content: (element.firstElementChild as HTMLElement)?.style.cssText,
        })),
      ),
    ),
  ).toBe(true);
  expect(await input.evaluate((element) => element === (window as any).crossfadeEditor)).toBe(true);
  await expect(input).toHaveCount(1);
  await page.evaluate(() => ((window as any).parity.session.motionPolicy = 'off'));
  await expect(effect).toHaveCount(0);
  await expect(input).toHaveValue('retained');
});

test('a newly enabled transition starts at the latest previously static geometry', async ({
  page,
}) => {
  await mount(
    page,
    `<Column><Column bind-class="data.wide ? 'w-64' : 'w-32'"><View bind-class="data.animate ? 'w-80 h-8 transition-size tween duration-400' : 'w-full h-8'"/></Column></Column>`,
    { wide: false, animate: false },
  );
  const panel = page.locator('#demo [data-relo-type="View"]');
  await page.evaluate(() =>
    (window as any).parity.session.updateData({ wide: true, animate: false }),
  );
  expect((await panel.boundingBox())!.width).toBeCloseTo(256, 0);
  const initial = await page.evaluate(() => {
    (window as any).parity.session.updateData({ wide: true, animate: true });
    return document.querySelector('#demo [data-relo-type="View"]')!.getBoundingClientRect().width;
  });
  expect(initial).toBeCloseTo(256, 0);
  await expect.poll(async () => (await panel.boundingBox())!.width).toBeCloseTo(320, 0);
});
