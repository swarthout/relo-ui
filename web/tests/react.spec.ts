import { test, expect } from '@playwright/test';

test.beforeEach(async ({ page }) => {
  await page.goto('/examples/react/');
  await expect(page.getByRole('slider', { name: 'React rating' })).toBeVisible();
});

test('React custom components retain parent context and controlled Relo state', async ({
  page,
}) => {
  await expect(page.getByText('Rating for Scott')).toBeVisible();
  const rating = page.getByRole('slider', { name: 'React rating' });
  await rating.focus();
  await rating.press('ArrowRight');
  await expect(rating).toHaveValue('4');
  await expect(page.getByText('Rating changed')).toBeVisible();
  await page.getByRole('button', { name: 'Host rerender' }).click();
  await expect(rating).toHaveValue('4');
  expect(
    await page.evaluate(
      () => (window as any).reactDemo.sessions.filter((session: any) => !session.isClosed).length,
    ),
  ).toBe(1);
});

test('Strict Mode route disposal closes logical sessions and releases adapters', async ({
  page,
}) => {
  await page.getByRole('button', { name: 'Toggle route' }).click();
  await expect(page.getByRole('slider')).toHaveCount(0);
  expect(
    await page.evaluate(() =>
      (window as any).reactDemo.sessions.every((session: any) => session.isClosed),
    ),
  ).toBe(true);
  await page.getByRole('button', { name: 'Toggle route' }).click();
  await expect(page.getByRole('slider', { name: 'React rating' })).toHaveValue('3');
  expect(
    await page.evaluate(
      () => (window as any).reactDemo.sessions.filter((session: any) => !session.isClosed).length,
    ),
  ).toBe(1);
});
