import { test, expect, type Page } from '@playwright/test';

async function mount(page: Page, source: string, data: Record<string, unknown> = {}) {
  await page.evaluate(
    ({ source, data }) => {
      const { sdk, demo } = window as any;
      demo.surface.detach();
      demo.session.close();
      const runtime = new sdk.ReloUI(),
        session = runtime.session(sdk.RemoteDocument.create({ source, data }));
      const host = document.getElementById('demo')!;
      host.style.width = '360px';
      host.style.height = '500px';
      const errors: string[] = [];
      session.onError((error: any) => errors.push(error.code));
      const surface = runtime.mount(host, { session, sizing: 'viewport' });
      Object.assign(window, { advanced: { runtime, session, surface, errors } });
    },
    { source, data },
  );
}
test.beforeEach(async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
});

test('controlled choices, keyboard selection and dual ranges use portable events', async ({
  page,
}) => {
  await mount(
    page,
    `<Column state="{checked:false,choice:'a',range:[2,8]}" class="gap-3"><Checkable label="Accept" model="checked"><Text text="Accept"/></Checkable><SelectionGroup label="Plan" model="choice" orientation="horizontal"><Pressable role="radio" itemValue="a" label="A"><Text text="A"/></Pressable><Pressable role="radio" itemValue="b" label="B"><Text text="B"/></Pressable></SelectionGroup><Range label="Budget" model="range" min="0" max="10"/><Text bind-text="checked and choice == 'b' and range[0] == 3 ? 'All changed' : 'Ready'"/></Column>`,
  );
  await page.getByRole('checkbox', { name: 'Accept' }).click();
  await expect(page.getByRole('checkbox', { name: 'Accept' })).toHaveAttribute(
    'aria-checked',
    'true',
  );
  await page.getByRole('radio', { name: 'A', exact: true }).focus();
  await page.getByRole('radio', { name: 'A', exact: true }).press('ArrowRight');
  await expect(page.getByRole('radio', { name: 'B', exact: true })).toBeFocused();
  await page.getByRole('slider', { name: 'Budget minimum' }).focus();
  await page.getByRole('slider', { name: 'Budget minimum' }).press('ArrowRight');
  await expect(page.getByText('All changed')).toBeVisible();
});
test('controlled modal retains its editor and dismisses through change intent', async ({
  page,
}) => {
  await mount(
    page,
    `<Column state="{open:false,name:''}"><Button title="Open" on-press="set open to true"/><Popup label="Editor" model="open"><Column class="gap-3"><TextField label="Draft" model="name"/><Button title="Done" on-press="set open to false"/></Column></Popup></Column>`,
  );
  await page.getByRole('button', { name: 'Open', exact: true }).click();
  await expect(page.getByRole('dialog', { name: 'Editor' })).toBeVisible();
  await page.getByRole('textbox', { name: 'Draft' }).fill('Retained');
  await page.getByRole('textbox', { name: 'Draft' }).press('Escape');
  await expect(page.getByRole('dialog')).toHaveCount(0);
  await page.getByRole('button', { name: 'Open', exact: true }).click();
  await expect(page.getByRole('textbox', { name: 'Draft' })).toHaveValue('Retained');
  await page.getByRole('button', { name: 'Done', exact: true }).click();
  await expect(page.getByRole('dialog')).toHaveCount(0);
});
test('list windowing bounds mounted editors and retains keyed logical drafts', async ({ page }) => {
  await mount(
    page,
    `<List bind-items="data.items" class="h-64"><Item name="row" key="row.id"><Column state="{draft:row.name}"><TextField bind-label="row.name" model="draft"/></Column></Item></List>`,
    { items: Array.from({ length: 100 }, (_, id) => ({ id, name: `Row ${id}` })) },
  );
  await page.getByRole('textbox', { name: 'Row 0', exact: true }).fill('Edited');
  expect(await page.getByRole('textbox').count()).toBeLessThan(60);
  const scroll = page.locator('[data-relo-type="List"]>.relo-scroll');
  await scroll.hover();
  // Native wheel input supersedes Firefox's pending caret reveal after editing.
  // Firefox also caps one wheel event to roughly one viewport.
  for (let index = 0; index < 4; index++) {
    const previous = await scroll.evaluate((element) => element.scrollTop);
    await page.mouse.wheel(0, 800);
    await expect
      .poll(() => scroll.evaluate((element) => element.scrollTop))
      .toBeGreaterThan(previous);
  }
  await expect(page.getByRole('textbox', { name: 'Row 0', exact: true })).toHaveCount(0);
  await scroll.evaluate((element) => {
    element.scrollTop = 0;
  });
  await expect(page.getByRole('textbox', { name: 'Row 0', exact: true })).toHaveValue('Edited');
});
test('viewport paging reports controlled logical page changes', async ({ page }) => {
  await mount(
    page,
    `<Column state="{page:0}" class="gap-3"><Scroll axis="horizontal" paging="true" pageExtent="viewport" bind-page="page" class="h-32" on-pageChange.latest="set page to event.index"><Row class="h-24"><View class="h-24 bg-accent"/><View class="h-24 bg-warning"/><View class="h-24 bg-success"/></Row></Scroll><Text bind-text="page == 1 ? 'Second page' : 'Other page'"/></Column>`,
  );
  const scroll = page.locator('[data-relo-type="Scroll"]>.relo-scroll');
  expect(await scroll.evaluate((element) => element.scrollWidth / element.clientWidth)).toBeCloseTo(
    3,
    1,
  );
  await scroll.evaluate((element) => {
    element.scrollLeft = element.clientWidth;
  });
  await expect(page.getByText('Second page')).toBeVisible();
});
test('split keyboard changes and rich-text links remain host intents', async ({ page }) => {
  await mount(
    page,
    `<Column state="{size:50,link:''}" class="gap-3"><Split label="Panels" model="size" class="h-32"><Text text="First"/><View class="w-2 bg-border"/><Text text="Second"/></Split><RichText bind-runs="[{text:'Read more',url:'https://example.com'}]" on-link="set link to event.url"/><Text bind-text="size == 51 and link != '' ? 'Intent received' : 'Ready'"/></Column>`,
  );
  await page.getByRole('separator', { name: 'Panels' }).focus();
  await page.getByRole('separator', { name: 'Panels' }).press('ArrowRight');
  await page.getByRole('link', { name: 'Read more' }).click();
  await expect(page.getByText('Intent received')).toBeVisible();
  expect(page.url()).toContain('/examples/dom/');
});
test('shared Rust motion retargets presentation and off policy snaps to logical targets', async ({
  page,
}) => {
  await mount(
    page,
    `<View bind-class="'w-12 h-12 bg-accent transition-transform spring-fast ' + (data.active ? 'translate-x-20' : 'translate-x-0')"/>`,
    { active: false },
  );
  const view = page.locator('#demo [data-relo-type="View"]');
  await page.evaluate(() => (window as any).advanced.session.updateData({ active: true }));
  await expect
    .poll(() =>
      view.evaluate((element) => new DOMMatrixReadOnly(getComputedStyle(element).transform).m41),
    )
    .toBeGreaterThan(50);
  await page.evaluate(() => {
    const a = (window as any).advanced;
    a.session.motionPolicy = 'off';
    a.session.updateData({ active: false });
  });
  await expect
    .poll(() => view.evaluate((element) => getComputedStyle(element).transform))
    .toBe('none');
  expect(await page.evaluate(() => (window as any).advanced.errors)).toEqual([]);
});

test('retained size motion reflows siblings and can reverse without replacing instances', async ({
  page,
}) => {
  await mount(
    page,
    `<Column state="{open:false}" class="gap-2"><Button title="Expand" on-press="set open to not open"/><Column show="open" class="h-24 transition-size spring-fast overflow-hidden"><Text text="Retained panel"/></Column><Text text="Following"/></Column>`,
  );
  const panel = page.locator('#demo [data-relo-type="Column"]').nth(1),
    following = page.getByText('Following', { exact: true });
  const before = (await following.boundingBox())!.y;
  await page.getByRole('button', { name: 'Expand', exact: true }).click();
  await expect
    .poll(() => panel.evaluate((element) => element.getBoundingClientRect().height))
    .toBeGreaterThan(80);
  await page.getByRole('button', { name: 'Expand', exact: true }).click();
  await expect
    .poll(() => following.evaluate((element) => element.getBoundingClientRect().y))
    .toBeLessThan(before + 5);
  await page.getByRole('button', { name: 'Expand', exact: true }).click();
  await expect(page.getByText('Retained panel', { exact: true })).toBeVisible();
});

test('drag gestures emit local phases without leaving the component', async ({ page }) => {
  await mount(
    page,
    `<Column state="{phase:''}"><Gesture kind="drag" class="w-40 h-24 bg-muted" on-gesture="set phase to event.phase"><Text text="Drag here"/></Gesture><Text bind-text="phase"/></Column>`,
  );
  const rect = (await page.locator('#demo [data-relo-type="Gesture"]').boundingBox())!;
  await page.mouse.move(rect.x + 20, rect.y + 20);
  await page.mouse.down();
  await page.mouse.move(rect.x + 60, rect.y + 30, { steps: 3 });
  await page.mouse.up();
  await expect(page.getByText('ended', { exact: true })).toBeVisible();
});
