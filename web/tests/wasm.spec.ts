import { test, expect } from '@playwright/test';
import { readFileSync } from 'node:fs';

test.beforeEach(async ({ page }) => {
  await page.goto('/spike/');
  await page.waitForFunction(() => 'spike' in window);
});

test('real Wasm mounts and updates state alongside browser and React controls', async ({
  page,
}) => {
  await expect(page.locator('#counter p')).toHaveText('Ready');
  await page.getByRole('button', { name: 'Run' }).click();
  await expect(page.locator('#counter p')).toHaveText('Clicked');
  await expect(page.getByRole('slider', { name: 'Rating' })).toHaveValue('3');
  const layout = await page.locator('#layout').evaluate((host) => {
    const first = host.children[0] as HTMLElement,
      second = host.children[1] as HTMLElement;
    return { first: first.offsetHeight, second: second.offsetTop };
  });
  expect(layout.second).toBe(layout.first + 12);
  expect(layout.first).toBeGreaterThan(24);
});

test('Wasm layout consumes the authored cross-platform expected results', async ({ page }) => {
  const fixtures = JSON.parse(
    readFileSync(new URL('../../fixtures/layout-parity.json', import.meta.url), 'utf8'),
  );
  for (const fixture of fixtures) {
    const result = await page.evaluate(({ request, crosses }) => {
      const { wasm } = (window as any).spike;
      return JSON.parse(wasm.flex_finish(JSON.stringify(request), new Float64Array(crosses)));
    }, fixture);
    expect(result, fixture.name).toEqual(fixture.expected);
  }
});

test('browser clock supports async effects, cancellation and strict JSON', async ({ page }) => {
  const result = await page.evaluate(() => {
    const { wasm } = (window as any).spike;
    const session = new wasm.WasmSession(
      JSON.stringify({ source: `<Button title="Run" on-press.latest="call test.work"/>` }),
      JSON.stringify({ actions: ['test.work'] }),
      '{}',
    );
    const settle = (raw: string) => {
      let turn = JSON.parse(raw);
      const result = { effects: [] as any[], cancelled: [] as string[], errors: [] as any[] };
      for (let i = 0; i < 128; i++) {
        result.effects.push(...turn.effects);
        result.cancelled.push(...turn.cancelled);
        result.errors.push(...turn.errors);
        if (!turn.candidate) return result;
        turn = JSON.parse(session.commit(turn.candidate.token));
      }
      throw new Error('Unsettled turn');
    };
    const id = JSON.parse(session.snapshot()).graph.id;
    const first = settle(session.dispatch(id, 'press', '{}'));
    const second = settle(session.dispatch(id, 'press', '{}'));
    const late = settle(session.complete(first.effects[0].id, '{"result":"stale"}'));
    const complete = settle(session.complete(second.effects[0].id, '{"result":{}}'));
    let rejected = false;
    try {
      wasm.compile_document(
        JSON.stringify({ source: '<Text text="bad"/>' }).slice(0, -1) + ',"data":{"a":1,"a":2}}',
      );
    } catch {
      rejected = true;
    }
    session.shutdown();
    session.free();
    return {
      cancelled: second.cancelled,
      first: first.effects[0].id,
      stale: late.effects,
      errors: complete.errors,
      rejected,
    };
  });
  expect(result.cancelled).toEqual([result.first]);
  expect(typeof result.first).toBe('string');
  expect(result.stale).toEqual([]);
  expect(result.errors).toEqual([]);
  expect(result.rejected).toBe(true);
});

test('browser expressions and motion compilation match the shared authored corpora', async ({
  page,
}) => {
  const expressions = JSON.parse(
    readFileSync(new URL('../../fixtures/core-parity.json', import.meta.url), 'utf8'),
  ).filter((item: any) => item.kind === 'expression');
  for (const fixture of expressions) {
    const result = await page.evaluate((fixture) => {
      const { wasm } = (window as any).spike;
      try {
        return { value: JSON.parse(wasm.evaluate_expression(fixture.source, '{}')) };
      } catch {
        return { error: true };
      }
    }, fixture);
    if (fixture.valid === false) expect(result.error, fixture.name).toBe(true);
    else expect(result.value, fixture.name).toEqual(fixture.expected);
  }
  const motion = JSON.parse(
    readFileSync(new URL('../../fixtures/motion/contract.json', import.meta.url), 'utf8'),
  );
  for (const fixture of motion) {
    const result = await page.evaluate((fixture) => {
      const { wasm } = (window as any).spike;
      try {
        return JSON.parse(wasm.motion_compile(fixture.classes, 0, false));
      } catch {
        return { error: true };
      }
    }, fixture);
    if (fixture.error) expect(result.error, fixture.classes).toBe(true);
    else {
      expect(result.mask, fixture.classes).toBe(fixture.mask);
      expect(result.settings.engine).toBe(fixture.engine);
      expect(result.transform).toEqual(fixture.transform);
    }
  }
});
