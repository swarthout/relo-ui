import { test, expect } from '@playwright/test';
import { mountGallery } from './gallery.js';

for (const direction of ['ltr', 'rtl'] as const)
  test(`calendar has seven aligned, non-overlapping columns in ${direction}`, async ({ page }) => {
    await mountGallery(page, direction);
    // The keyboard group wraps the actual seven-column Grid.
    const calendar = page
      .locator('[data-relo-type="SelectionGroup"]')
      .filter({ has: page.locator('[data-relo-type="Grid"]') });
    const check = async () => {
      const boxes = await calendar.locator('[data-relo-type="Pressable"]').evaluateAll((cells) =>
        cells.slice(0, 7).map((cell) => {
          const r = cell.getBoundingClientRect();
          return { x: r.x, width: r.width, y: r.y };
        }),
      );
      expect(boxes).toHaveLength(7);
      for (let i = 0; i < 7; i++) {
        expect(boxes[i].width).toBeGreaterThan(35);
        expect(Math.abs(boxes[i].y - boxes[0].y)).toBeLessThan(1);
        if (i)
          expect(Math.abs(boxes[i].x - boxes[i - 1].x)).toBeGreaterThanOrEqual(boxes[i].width - 1);
      }
      const headers = await calendar.evaluate((group) => {
        const weekdays = group.previousElementSibling!;
        return [...weekdays.children].map((cell) => {
          const r = cell.getBoundingClientRect();
          return r.x + r.width / 2;
        });
      });
      expect(headers).toHaveLength(7);
      boxes.forEach((box, index) =>
        expect(Math.abs(box.x + box.width / 2 - headers[index])).toBeLessThan(1),
      );
    };
    await check();
    await page.getByRole('button', { name: 'Next month', exact: true }).click();
    await check();
    const first = calendar.locator('[data-relo-type="Pressable"] [data-relo-activation]').first();
    await first.focus();
    await page.keyboard.press('Enter');
    await expect(page.getByText('No date selected', { exact: true })).toHaveCount(0);
    await page.screenshot({ path: test.info().outputPath(`calendar-${direction}.png`) });
  });

test('authored input focus has one rounded border and slider stays above its following button', async ({
  page,
}) => {
  await mountGallery(page);
  const input = page.getByRole('textbox', { name: 'Name', exact: true });
  await input.focus();
  await expect(input).toHaveCSS('outline-style', 'none');
  await expect(input).toHaveCSS('border-top-width', '0px');
  const outer = input.locator('xpath=ancestor::*[@data-relo-type="TextField"]');
  await expect(outer).toHaveCSS('border-top-width', '0px');
  await expect(outer).toHaveCSS('box-shadow', /0px 0px 0px 2px inset/);
  expect(
    parseFloat(await outer.evaluate((element) => getComputedStyle(element).borderRadius)),
  ).toBeGreaterThan(0);
  const slider = page.getByRole('slider', { name: 'Monthly budget', exact: true });
  await expect(slider).toHaveCount(1);
  const range = slider.locator('xpath=ancestor::*[@data-relo-type="Range"]');
  const track = range.locator('.relo-range-track');
  const button = page.getByRole('button', { name: 'Continue', exact: true });
  const sliderBounds = (await slider.boundingBox())!;
  const trackBounds = (await track.boundingBox())!;
  const rangeBounds = (await range.boundingBox())!;
  const buttonBounds = (await button.boundingBox())!;
  expect(rangeBounds.height).toBeGreaterThanOrEqual(48);
  expect(
    Math.abs(sliderBounds.y + sliderBounds.height / 2 - trackBounds.y - trackBounds.height / 2),
  ).toBeLessThan(1);
  expect(sliderBounds.y + sliderBounds.height).toBeLessThanOrEqual(buttonBounds.y);
  await slider.focus();
  const before = Number(await slider.getAttribute('aria-valuenow'));
  await slider.press('ArrowRight');
  await expect(slider).toHaveAttribute('aria-valuenow', String(before + 1));
  // Fill follows the same spring sample as the native thumb, including mid-flight.
  const samples = await range.evaluate(async (element) => {
    const samples = [];
    for (let i = 0; i < 6; i++) {
      await new Promise(requestAnimationFrame);
      const input = element.querySelector('input')!;
      const fill = element.querySelector('.relo-range-fill') as HTMLElement;
      const trackWidth = fill.parentElement!.getBoundingClientRect().width;
      const thumbOffset = parseFloat(input.style.getPropertyValue('--relo-range-offset'));
      const fraction =
        (input.valueAsNumber - Number(input.min)) / (Number(input.max) - Number(input.min)) +
        thumbOffset / trackWidth;
      samples.push(Math.abs(parseFloat(fill.style.width) - fraction * 100));
    }
    return samples;
  });
  expect(Math.max(...samples)).toBeLessThan(0.01);
  await input.focus();
  await page.screenshot({ path: test.info().outputPath('input-slider.png') });
  await page.evaluate(async () => {
    const sdk = await import('/packages/web/dist/index.js' as string);
    (window as any).gallery.session.replace(
      sdk.RemoteDocument.create({ source: '<TextField label="Native editor" value=""/>' }),
    );
  });
  const normal = page.getByRole('textbox', { name: 'Native editor' });
  await normal.focus();
  await expect(normal).toHaveCSS('outline-style', 'none');
  await expect(normal).toHaveCSS('border-top-width', '2px');
});

test('light surface owns control color scheme and compact scrollbars', async ({ page }) => {
  await page.emulateMedia({ colorScheme: 'dark' });
  await mountGallery(page);
  await expect(page.locator('.relo-surface')).toHaveCSS('color-scheme', 'light');
  await page.evaluate(async () => {
    const sdk = await import('/packages/web/dist/index.js' as string);
    (window as any).gallery.session.replace(
      sdk.RemoteDocument.create({
        source:
          '<Column><Scroll class="h-32"><Text text="With indicators" class="h-80"/></Scroll><Scroll class="h-32" indicators="false"><Text text="Hidden indicators" class="h-80"/></Scroll></Column>',
      }),
    );
  });
  const scroll = page.locator('.relo-scroll').first();
  // Firefox headless computes `none` even on a plain div styled `thin`.
  // Verify the renderer's requested width rather than that automation override.
  expect(await scroll.evaluate((element) => (element as HTMLElement).style.scrollbarWidth)).toBe(
    'thin',
  );
  await expect(scroll).toHaveCSS('scrollbar-color', 'rgba(136, 136, 136, 0.4) rgba(0, 0, 0, 0)');
  expect(
    await page
      .locator('.relo-scroll')
      .nth(1)
      .evaluate((element) => (element as HTMLElement).style.scrollbarWidth),
  ).toBe('none');
});

test('gallery bounds the outer viewport and keeps the observed scroll area scrollable', async ({
  page,
}) => {
  await mountGallery(page);
  const geometry = await page.evaluate(() => {
    const surface = (window as any).gallery.surface;
    return [...surface.mounted.values()]
      .filter((value: any) => value.node.type === 'Scroll')
      .map((value: any) => ({
        observed: value.node.observed_events.includes('scroll'),
        viewport: value.content.clientHeight,
        content: value.content.scrollHeight,
      }));
  });
  expect(geometry[0].viewport).toBeLessThanOrEqual(760);
  const observed = geometry.find((value) => value.observed)!;
  expect(observed.viewport).toBe(160);
  expect(observed.content).toBeGreaterThan(observed.viewport + 100);
});
