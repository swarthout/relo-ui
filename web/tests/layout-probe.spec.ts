import { test, expect } from '@playwright/test';

test('Taffy Wasm uses browser text metrics and retains warm measurements', async ({ page }) => {
  test.skip(process.env.RELO_LAYOUT_PROBE !== '1', 'Build scripts/web layout-probe first');
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  const result = await page.evaluate(async () => {
    const wasm = await import('/layout-probe/relo_wasm.js' as string);
    await wasm.default();
    const tree = new wasm.WasmLayoutProbe(
      JSON.stringify({
        key: 'root',
        style: { width: { percent: 1 } },
        children: [{ key: 'text', measurable: true }],
      }),
    );
    const label = document.createElement('div');
    label.style.cssText = 'position:absolute;font:16px/20px sans-serif;white-space:normal';
    label.textContent = 'Browser text wraps at its allocated width. '.repeat(8);
    document.body.append(label);
    const measure = (raw: string) => {
      const request = JSON.parse(raw);
      const width = request.knownWidth ?? request.availableWidth.definite;
      label.style.width = width === undefined ? 'max-content' : `${width}px`;
      const rect = label.getBoundingClientRect();
      return JSON.stringify({ width: rect.width, height: rect.height, firstBaseline: null });
    };
    try {
      const narrow = JSON.parse(tree.compute(160, undefined, measure));
      const warm = JSON.parse(tree.compute(160, undefined, measure));
      const delta = JSON.parse(tree.compute_delta(160, undefined, measure));
      const wide = JSON.parse(tree.compute(320, undefined, measure));
      tree.invalidate_intrinsic('text');
      const invalidated = JSON.parse(tree.compute(320, undefined, measure));
      tree.require_full_frames();
      const restored = JSON.parse(tree.compute_delta(320, undefined, measure));
      return { narrow, warm, delta, wide, invalidated, restored };
    } finally {
      tree.free();
      label.remove();
    }
  });
  expect(result.narrow.frames.text.width).toBe(160);
  expect(result.wide.frames.text.width).toBe(320);
  expect(result.narrow.frames.text.height).toBeGreaterThan(result.wide.frames.text.height);
  expect(result.warm.work.measurements).toBe(0);
  expect(result.delta.frames).toEqual({});
  expect(result.delta.work.frames_visited).toBe(0);
  expect(result.invalidated.work.measurements).toBeGreaterThan(0);
  expect(result.restored.frames).toEqual(result.wide.frames);
  expect(result.restored.work.measurements).toBe(0);
});
