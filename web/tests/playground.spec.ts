import { test, expect } from '@playwright/test';

test.beforeEach(async ({ page }) => {
  await page.goto('/playground/');
  await expect(page.locator('#state')).toHaveText('Live');
});
test('opaque sandbox previews local edits and retains the last valid graph', async ({ page }) => {
  const preview = page.frameLocator('#preview');
  await preview.getByRole('button', { name: 'Try it' }).click();
  await expect(preview.getByText('You changed local state.')).toBeVisible();
  // Click back from the opaque iframe, as a user would. Firefox's automation
  // insertText does not reliably change the focused frame on fill alone.
  await page.getByRole('textbox', { name: 'Relo XML', exact: true }).click();
  await page
    .getByRole('textbox', { name: 'Relo XML', exact: true })
    .fill('<Text text="Edited live"/>');
  await expect(preview.getByText('Edited live')).toBeVisible();
  await page.getByRole('textbox', { name: 'Relo XML', exact: true }).fill('<Text text=');
  await expect(page.locator('#state')).toHaveText('Last valid preview');
  await expect(preview.getByText('Edited live')).toBeVisible();
  expect(await page.locator('#preview').getAttribute('sandbox')).toBe('allow-scripts');
});
test('shared settings and components work without a backend', async ({ page }) => {
  await page.getByLabel('Example', { exact: true }).selectOption('settings');
  const preview = page.frameLocator('#preview');
  await preview.getByRole('textbox', { name: 'Display name' }).fill('Web');
  await preview.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(page.locator('#log')).toContainText('settings.save');
  await expect(page.locator('#log')).toContainText('mocked');
  await page.getByLabel('Example', { exact: true }).selectOption('components');
  await preview.getByRole('textbox', { name: 'Your name' }).fill('Sam');
  await preview.getByRole('button', { name: 'Clear', exact: true }).click();
  await expect(preview.getByRole('textbox', { name: 'Your name' })).toHaveValue('');
  const editor = page.getByRole('textbox', { name: 'Relo XML', exact: true });
  await expect(editor).toHaveValue(/<ui:Button/);
  const authored = (await editor.inputValue())
    .replace('xmlns:ui', 'xmlns:catalog')
    .replaceAll('ui:', 'catalog:');
  await editor.click();
  await editor.fill(authored.replace('label="Clear"', 'label="Reset"'));
  await expect(preview.getByRole('button', { name: 'Reset', exact: true })).toBeVisible();
});
test('data editor retains strict JSON checks, reset recreates preview and spoofed messages are ignored', async ({
  page,
}) => {
  await page.getByRole('textbox', { name: 'Document data', exact: true }).fill('{"a":1,"a":2}');
  await expect(page.locator('#diagnostic')).toContainText('duplicate key');
  await page.getByRole('textbox', { name: 'Document data', exact: true }).fill('{}');
  await expect(page.locator('#state')).toHaveText('Live');
  await page.evaluate(() =>
    window.postMessage(
      { channel: 'relo-playground', version: 1, type: 'error', nonce: 'fake', message: 'spoofed' },
      '*',
    ),
  );
  await expect(page.locator('#diagnostic')).toBeEmpty();
  const previous = await page.locator('#preview').getAttribute('src');
  await page.getByRole('button', { name: 'Reset preview' }).click();
  await expect(page.locator('#state')).toHaveText('Live');
  expect(await page.locator('#preview').getAttribute('src')).not.toBe(previous);
});
