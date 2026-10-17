import { test, expect } from '@playwright/test';
test('production static playground loads Wasm with deployment CSP and CORS', async ({
  page,
}, testInfo) => {
  const errors: string[] = [];
  page.on('pageerror', (error) => errors.push(error.message));
  const response = await page.goto('http://127.0.0.1:4174/');
  expect(response!.headers()['content-security-policy']).toContain('wasm-unsafe-eval');
  await expect(page.locator('#state')).toHaveText('Live');
  const preview = page.frameLocator('#preview');
  await preview.getByRole('button', { name: 'Try it' }).click();
  await expect(preview.getByText('You changed local state.')).toBeVisible();
  expect(errors).toEqual([]);
  await page.screenshot({ path: testInfo.outputPath('playground.png'), fullPage: true });
});
