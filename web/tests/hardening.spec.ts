import { test, expect } from '@playwright/test';

test.beforeEach(async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
});

test('direct disposal releases attachment, prevents old events and allows remount', async ({
  page,
}) => {
  await page.evaluate(() => {
    const { demo, sdk } = window as any;
    const old = document.querySelector('#demo button')!;
    demo.surface.dispose();
    demo.surface.dispose();
    old.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    const surface = demo.runtime.mount(document.getElementById('demo'), { session: demo.session });
    Object.assign(window, { remounted: surface });
  });
  await page.getByRole('textbox', { name: 'Display name' }).fill('Remounted');
  await page.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(page.getByText('Saved by the bundled demo service')).toBeVisible();
  await expect(page.locator('#demo .relo-surface')).toHaveCount(1);
});

test('nested controls have distinct keyboard activation and disabled inheritance', async ({
  page,
}) => {
  await page.evaluate(() => {
    const { demo, sdk } = window as any;
    demo.surface.detach();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: `<Column state="{outer:0,inner:0}"><Pressable label="Outer" on-press="set outer to outer + 1"><Column><Text text="Outer content"/><Button title="Inner" on-press="set inner to inner + 1"/></Column></Pressable><Column enabled="false"><Pressable label="Disabled"><Text text="Disabled content"/></Pressable></Column><Text bind-text="outer == 0 and inner == 1 ? 'Inner only' : outer == 1 and inner == 1 ? 'Both once' : 'Ready'"/></Column>`,
      }),
    );
    runtime.mount(document.getElementById('demo'), { session });
  });
  await page.getByRole('button', { name: 'Inner', exact: true }).click();
  await expect(page.getByText('Inner only')).toBeVisible();
  await page.getByRole('button', { name: 'Outer', exact: true }).focus();
  await page.getByRole('button', { name: 'Outer', exact: true }).press('Space');
  await expect(page.getByText('Both once')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Disabled', exact: true })).toHaveAttribute(
    'aria-disabled',
    'true',
  );
  await expect(page.getByRole('button', { name: 'Disabled', exact: true })).toHaveAttribute(
    'tabindex',
    '-1',
  );
  expect(await page.locator('button button').count()).toBe(0);
});

test('label references remain unique across independent surfaces and retained identities', async ({
  page,
}) => {
  await page.evaluate(() => {
    const { demo, sdk } = window as any;
    demo.surface.detach();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const documentValue = sdk.RemoteDocument.create({
      source:
        '<Column><Text target="editor" text="Visible label"/><TextField ref="editor" value=""/></Column>',
    });
    const sessions = [];
    for (let i = 0; i < 2; i++) {
      const host = document.createElement('div');
      host.style.width = '300px';
      document.body.append(host);
      const session = runtime.session(documentValue);
      runtime.mount(host, { session });
      sessions.push(session);
    }
    Object.assign(window, { labelSessions: sessions });
  });
  const inputs = page.getByRole('textbox', { name: 'Visible label', exact: true });
  await expect(inputs).toHaveCount(2);
  const ids = await inputs.evaluateAll((elements) =>
    elements.map((element) => element.getAttribute('aria-labelledby')),
  );
  expect(new Set(ids).size).toBe(2);
  await page.evaluate(() =>
    (window as any).labelSessions.forEach((session: any) =>
      session.updateData({ unrelated: true }),
    ),
  );
  expect(
    await inputs.evaluateAll((elements) =>
      elements.map((element) => element.getAttribute('aria-labelledby')),
    ),
  ).toEqual(ids);
});

test('exit presentation is inert, keeps its viewport position and off clears it', async ({
  page,
}) => {
  await page.evaluate(() => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source:
          '<Column><View if="data.shown" class="w-12 h-12 translate-x-20 exit:opacity-0 tween duration-1000 transition-opacity"/></Column>',
        data: { shown: true },
      }),
    );
    const surface = runtime.mount(document.getElementById('demo'), { session });
    const original = document
      .querySelector('#demo [data-relo-type="View"]')!
      .getBoundingClientRect();
    session.updateData({ shown: false });
    const ghost = document.querySelector<HTMLElement>('[data-relo-exit]');
    Object.assign(window, {
      exitTest: {
        session,
        original: { x: original.x, y: original.y },
        ghost: ghost
          ? {
              x: ghost.getBoundingClientRect().x,
              y: ghost.getBoundingClientRect().y,
              inert: ghost.inert,
            }
          : null,
      },
    });
  });
  const snapshot = await page.evaluate(() => (window as any).exitTest);
  expect(snapshot.ghost).not.toBeNull();
  expect(snapshot.ghost.inert).toBe(true);
  expect(snapshot.ghost.x).toBeCloseTo(snapshot.original.x, 0);
  expect(snapshot.ghost.y).toBeCloseTo(snapshot.original.y, 0);
  await page.evaluate(() => ((window as any).exitTest.session.motionPolicy = 'off'));
  await expect(page.locator('[data-relo-exit]')).toHaveCount(0);
});
