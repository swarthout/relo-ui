import { chromium, firefox } from 'playwright';
import { mkdirSync, writeFileSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { platform, release, arch, cpus } from 'node:os';

const output = resolve(process.env.RELO_BENCH_OUTPUT ?? '../artifacts/web/benchmark');
mkdirSync(output, { recursive: true });
const repeats = Number(process.env.RELO_BENCH_REPEATS ?? 30);
const scrollSeconds = Number(process.env.RELO_BENCH_SCROLL_SECONDS ?? 30);
const summary = (values) => {
  const sorted = [...values].sort((a, b) => a - b);
  const percentile = (p) => sorted[Math.max(0, Math.ceil(sorted.length * p) - 1)] ?? null;
  return {
    count: sorted.length,
    p50: percentile(0.5),
    p95: percentile(0.95),
    max: sorted.at(-1) ?? null,
  };
};
const revision = execFileSync('git', ['rev-parse', 'HEAD'], { encoding: 'utf8' }).trim();
const environment = {
  platform: platform(),
  release: release(),
  arch: arch(),
  cpu: cpus()[0]?.model,
  dirty: execFileSync('git', ['status', '--porcelain'], { encoding: 'utf8' }).trim(),
  wasmSha256: createHash('sha256')
    .update(readFileSync('packages/web/dist/wasm/relo_wasm_bg.wasm'))
    .digest('hex'),
};
async function bounded(operation, milliseconds, message) {
  let timer;
  try {
    return await Promise.race([
      operation,
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error(message)), milliseconds);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}
for (const [name, engine] of [
  ['chrome', chromium],
  ['firefox', firefox],
]) {
  if (process.env.RELO_BENCH_BROWSER && process.env.RELO_BENCH_BROWSER !== name) continue;
  const browser = await engine.launch({
    timeout: 60_000,
    headless: process.env.RELO_BENCH_HEADLESS === '1',
    ...(name === 'chrome'
      ? { channel: 'chrome' }
      : {
          env: {
            ...process.env,
            CFFIXED_USER_HOME: resolve(
              process.env.RELO_BENCH_FIREFOX_HOME ?? '../artifacts/web/firefox-home',
            ),
          },
        }),
  });
  try {
    for (const screen of [
      'components-controls',
      'airbnb-explore',
      'steam-home',
      'browser-controls',
    ]) {
      if (process.env.RELO_BENCH_SCREEN && process.env.RELO_BENCH_SCREEN !== screen) continue;
      console.log(
        `Starting ${name}/${screen}: ${repeats} repetitions, ${scrollSeconds}s scrolling`,
      );
      const page = await browser.newPage({ viewport: { width: 1000, height: 900 } });
      page.setDefaultTimeout(15_000);
      page.setDefaultNavigationTimeout(30_000);
      const pageErrors = [];
      page.on('pageerror', (error) => pageErrors.push(error.message));
      await page.bringToFront();
      try {
        await page.goto((process.env.RELO_BENCH_URL ?? 'http://127.0.0.1:4176') + '/examples/dom/');
        await page.waitForFunction(() => !!window.sdk);
        await bounded(
          page.evaluate(
            async (screen) => (await import('/tests/benchmark.ts')).mount(screen),
            screen,
          ),
          30_000,
          `Startup timed out: ${name}/${screen}`,
        );
      } catch (error) {
        await bounded(
          page.screenshot({ path: resolve(output, `${name}-${screen}-startup.png`) }),
          5_000,
          'Screenshot timed out',
        ).catch(() => {});
        writeFileSync(
          resolve(output, `${name}-${screen}-startup.json`),
          JSON.stringify({ error: String(error), pageErrors }, null, 2),
        );
        throw error;
      }
      await page.waitForTimeout(500);
      const samples = [];
      async function action(label, operation) {
        const start = await page.evaluate(() => performance.now());
        try {
          await operation();
        } catch (error) {
          await page.screenshot({ path: resolve(output, `${name}-${screen}-failure.png`) });
          writeFileSync(resolve(output, `${name}-${screen}-failure.html`), await page.content());
          writeFileSync(
            resolve(output, `${name}-${screen}-failure.json`),
            JSON.stringify(
              await page.evaluate(() => ({
                metrics: window.benchmark.metrics,
                graph: window.benchmark.session?.graph,
              })),
              null,
              2,
            ),
          );
          throw error;
        }
        await page.waitForTimeout(200);
        const end = await page.evaluate(() => performance.now());
        samples.push({ label, start, end });
      }
      const button = (name) => page.getByRole('button', { name, exact: true });
      for (let i = 0; i < repeats; i++) {
        if (screen === 'components-controls' || screen === 'browser-controls') {
          await action('checkbox', () =>
            page.getByRole('checkbox', { name: 'Accept terms', exact: true }).click(),
          );
          await action('switch', () =>
            page.getByRole('switch', { name: 'Notifications', exact: true }).click(),
          );
          await action('slider', () =>
            page
              .getByRole('slider', { name: 'Monthly budget', exact: true })
              .press(i % 2 ? 'ArrowLeft' : 'ArrowRight'),
          );
          if (screen === 'browser-controls') {
            await action('editor', () =>
              page
                .getByRole('textbox', { name: 'Name in dialog', exact: true })
                .pressSequentially('x'),
            );
            continue;
          }
          await action('disclosure', () => button('How is this built?').click());
          await action('select.open', () => button('Plan').click());
          await action('select.choose', () =>
            button(i % 2 ? 'Team' : 'Personal')
              .filter({ visible: true })
              .click(),
          );
          await action('calendar', () => button(i % 2 ? 'Previous month' : 'Next month').click());
          await action('dialog.open', () => button('Continue').click());
          await action('editor', () =>
            page
              .getByRole('textbox', { name: 'Name in dialog', exact: true })
              .pressSequentially('x'),
          );
          await action('dialog.close', () => button('Done').click());
        } else {
          const open = screen === 'airbnb-explore' ? 'Start your search' : 'Search games';
          await action('search.open', () => button(open).click());
          await action('editor', () =>
            page
              .locator('input:not([type=checkbox]):not([type=range])')
              .filter({ visible: true })
              .first()
              .pressSequentially('x'),
          );
          await action('search.close', () =>
            button('Close').filter({ visible: true }).first().click(),
          );
          if (screen === 'airbnb-explore') {
            const favorite = page
              .getByRole('button', { name: /^(Save |Remove .* from wishlists)/ })
              .first();
            const label = await favorite.getAttribute('aria-label');
            await action('favorite', async () => {
              await favorite.click();
              await page
                .getByRole('button', { name: label, exact: true })
                .first()
                .waitFor({ state: 'hidden' });
            });
          }
          const tabs = page.getByRole('tab');
          const count = await tabs.count();
          await action('tab', () => tabs.nth((i + 1) % Math.min(3, count)).click());
        }
      }
      // Restore the content-rich default tab before scrolling both axes.
      if (screen !== 'components-controls' && screen !== 'browser-controls')
        await page.getByRole('tab').first().click();
      await page.waitForTimeout(300);
      const scrollStart = await page.evaluate(() => performance.now());
      const surfaces = [];
      for (const axis of ['vertical', 'horizontal']) {
        const target = page.locator('.relo-scroll').filter({ visible: true });
        const selected = await target.evaluateAll((elements, horizontal) => {
          const nodes = new Map();
          const visit = (node) => {
            if (!node) return;
            nodes.set(node.id, node);
            node.children.forEach(visit);
          };
          visit(window.benchmark.session?.graph);
          const overflowing = elements
            .map((element, index) => ({ element, index }))
            .filter(({ element }) => {
              const css = getComputedStyle(element);
              const overflow = horizontal ? css.overflowX : css.overflowY;
              return (
                ['auto', 'scroll'].includes(overflow) &&
                (horizontal
                  ? element.scrollWidth > element.clientWidth + 10
                  : element.scrollHeight > element.clientHeight + 10)
              );
            });
          const result = [];
          const add = (kind, match) => {
            const item = overflowing.find(({ element }) =>
              match(nodes.get(element.closest('[data-relo-id]')?.getAttribute('data-relo-id'))),
            );
            if (item && !result.some((entry) => entry.index === item.index))
              result.push({ kind, index: item.index });
          };
          add('viewport', () => true);
          add('observed', (node) => node?.observed_events?.includes('scroll'));
          add('list', (node) => node?.type === 'List');
          return result;
        }, axis === 'horizontal');
        for (const { kind, index } of selected)
          surfaces.push({
            axis,
            name: kind === 'viewport' ? axis : `${axis}-${kind}`,
            target: target.nth(index),
          });
      }
      if (
        screen === 'components-controls' &&
        !surfaces.some((surface) => surface.name === 'vertical-observed')
      )
        throw new Error('Gallery observed scroll area has no scrollable viewport');
      const scrollAxes = {};
      for (const { axis, name, target } of surfaces) {
        console.log(`Scrolling ${screen}/${name}`);
        // End the previous native wheel transaction before switching surfaces
        // or axes (Firefox otherwise retains the prior scroll target).
        await page.mouse.move(950, 880);
        await target.scrollIntoViewIfNeeded();
        const extent = await target.evaluate((element, horizontal) => {
          if (horizontal) element.scrollLeft = 0;
          else element.scrollTop = 0;
          return horizontal
            ? element.scrollWidth - element.clientWidth
            : element.scrollHeight - element.clientHeight;
        }, axis === 'horizontal');
        await page.waitForTimeout(150);
        // Nested horizontal carousels can contain vertical wheel input. Hit a
        // visible point owned by this scroller, rather than its arbitrary center.
        const point = await target.evaluate((element) => {
          const box = element.getBoundingClientRect();
          for (let y = Math.max(1, box.top + 2); y < Math.min(innerHeight, box.bottom); y += 20)
            for (const x of [box.left + 2, box.right - 2, box.left + box.width / 2]) {
              const hit = document.elementFromPoint(x, y);
              if (hit?.closest('.relo-scroll') === element) return { x, y };
            }
          throw new Error('No exposed wheel input point for scroll surface');
        });
        await page.mouse.move(point.x, point.y);
        const offsets = await page.evaluate(() => {
          const { metrics } = window.benchmark;
          window.benchmark.scroll(true);
          return {
            frames: metrics.frames.length,
            wheel: metrics.wheel.length,
            scroll: metrics.scroll.length,
            work: metrics.work.length,
          };
        });
        const began = Date.now();
        while (Date.now() - began < (scrollSeconds * 1000) / surfaces.length) {
          // Small observed scroll areas must keep moving instead of spending
          // most of the interval clamped at an edge with no handler work.
          const step = Math.min(45, Math.max(1, extent / 32));
          const delta = Math.floor((Date.now() - began) / 500) % 2 ? -step : step;
          const sent = Date.now();
          await page.mouse.wheel(
            axis === 'horizontal' ? delta : 0,
            axis === 'vertical' ? delta : 0,
          );
          // wheel() itself may wait for a frame. Avoid adding another whole
          // frame to the input cadence on browsers that already pace it.
          await page.waitForTimeout(Math.max(0, 16 - (Date.now() - sent)));
        }
        const measured = await page.evaluate((offsets) => {
          const { metrics } = window.benchmark;
          window.benchmark.scroll(false);
          return Object.fromEntries(
            Object.entries(offsets).map(([name, offset]) => [name, metrics[name].slice(offset)]),
          );
        }, offsets);
        scrollAxes[name] = {
          durationMs: Date.now() - began,
          frames: summary(measured.frames),
          over25ms: measured.frames.filter((ms) => ms > 25).length,
          wheelToScroll: summary(measured.wheel),
          scrollDispatch: summary(measured.scroll),
          work: measured.work,
        };
        const minimumEvents = Math.max(3, Math.floor(scrollSeconds / surfaces.length));
        if (scrollSeconds >= 5 && measured.scroll.length < minimumEvents) {
          await page.screenshot({
            path: resolve(output, `${name}-${screen}-${axis}-scroll-failure.png`),
          });
          writeFileSync(
            resolve(output, `${name}-${screen}-${axis}-scroll-failure.json`),
            JSON.stringify(
              {
                point,
                extent,
                measured,
                target: await target.evaluate((element) => ({
                  html: element.outerHTML.slice(0, 1000),
                  top: element.scrollTop,
                  left: element.scrollLeft,
                  width: element.clientWidth,
                  height: element.clientHeight,
                  scrollHeight: element.scrollHeight,
                  scrollWidth: element.scrollWidth,
                  overflow: getComputedStyle(element).overflow,
                })),
              },
              null,
              2,
            ),
          );
          throw new Error(`Insufficient actual scrolling on ${screen}/${name}`);
        }
      }
      const metrics = await page.evaluate(() => window.benchmark.metrics);
      const rows = samples.map((sample) => {
        const events = metrics.events.filter(
          (event) =>
            event.start >= sample.start &&
            event.start < sample.end &&
            ['click', 'keydown', 'input'].includes(event.name),
        );
        const work = metrics.work.filter(
          (entry) => entry.start >= sample.start && entry.start < sample.end,
        );
        const sum = (predicate) =>
          work.filter(predicate).reduce((total, entry) => total + entry.ms, 0);
        return {
          ...sample,
          paint: events.length ? Math.max(...events.map((event) => event.duration)) : null,
          engine: sum((entry) => entry.name.startsWith('engine.')),
          render: sum((entry) => entry.name === 'render'),
          layout: sum((entry) => entry.name === 'layout'),
          renders: work.filter((entry) => entry.name === 'render').length,
        };
      });
      const interactions = Object.fromEntries(
        [...new Set(rows.map((row) => row.label))].map((label) => {
          const selected = rows.filter((row) => row.label === label);
          return [
            label,
            Object.fromEntries(
              ['paint', 'engine', 'render', 'layout', 'renders'].map((key) => [
                key,
                summary(selected.map((row) => row[key]).filter((value) => value !== null)),
              ]),
            ),
          ];
        }),
      );
      const report = {
        revision,
        environment,
        browser: name,
        version: browser.version(),
        screen,
        reference: screen === 'browser-controls',
        repeats,
        headed: process.env.RELO_BENCH_HEADLESS !== '1',
        presentation: await page.evaluate(() => ({
          visibility: document.visibilityState,
          focused: document.hasFocus(),
        })),
        method:
          'Trusted clicks/keys and wheel input. Event Timing duration is next-paint latency (16ms reporting threshold; absent entries stay null). Renderer includes nested layout. Wheel-to-scroll is main-thread observation, RAF intervals are pacing, neither certifies compositor presentation. Bundled local host actions and shared local images; network latency excluded.',
        startup: await page.evaluate(() => window.benchmark.startup),
        workingSet: await page.evaluate(() => window.benchmark.workingSet()),
        interactions,
        pageErrors,
        phases: Object.fromEntries(
          [...new Set(metrics.work.map((entry) => entry.name))].map((name) => [
            name,
            summary(metrics.work.filter((entry) => entry.name === name).map((entry) => entry.ms)),
          ]),
        ),
        scrolling: {
          axes: scrollAxes,
          frames: summary(metrics.frames),
          over25ms: metrics.frames.filter((ms) => ms > 25).length,
          wheelToScroll: summary(metrics.wheel),
          scrollDispatch: summary(metrics.scroll),
          work: metrics.work.filter((entry) => entry.start >= scrollStart),
        },
        rows,
        metrics,
      };
      const targets =
        screen === 'components-controls' || screen === 'browser-controls'
          ? {
              checkbox: 50,
              switch: 50,
              slider: 50,
              editor: 50,
              ...(screen === 'components-controls' ? { calendar: 75 } : {}),
            }
          : screen === 'airbnb-explore'
            ? { editor: 50, favorite: 50 }
            : { editor: 50 };
      report.targets = Object.fromEntries(
        Object.entries(targets).map(([label, target]) => {
          const warm = rows.filter((row) => row.label === label).slice(1);
          const paint = summary(warm.map((row) => row.paint).filter((value) => value !== null));
          return [
            label,
            {
              targetMs: target,
              warmPaint: paint,
              warmSamples: warm.length,
              // A few thresholded Firefox entries cannot establish a p95.
              // Keep sparse observations, but leave acceptance unmeasured.
              met: paint.count < 20 ? null : paint.p95 < target,
            },
          ];
        }),
      );
      writeFileSync(resolve(output, `${name}-${screen}.json`), JSON.stringify(report, null, 2));
      console.log(
        name,
        screen,
        JSON.stringify({
          interactions,
          scrolling: { ...report.scrolling, work: report.scrolling.work.length },
          errors: metrics.errors,
        }),
      );
      if (metrics.errors.length) throw new Error(metrics.errors.join('\n'));
      if (
        process.env.RELO_BENCH_ASSERT === '1' &&
        Object.values(report.targets).some((target) => target.met === false)
      ) {
        console.error(
          `Interaction target missed: ${name}/${screen}`,
          JSON.stringify(report.targets),
        );
        process.exitCode = 1;
      }
      await page.screenshot({ path: resolve(output, `${name}-${screen}.png`) });
      await page.close();
    }
  } finally {
    await browser.close();
  }
}
