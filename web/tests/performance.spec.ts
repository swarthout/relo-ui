import { test, expect } from '@playwright/test';
import { mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { mountGallery } from './gallery.js';

test('trusted gallery clicks measure button, checkbox and switch latency', async ({
  page,
  browser,
}, info) => {
  await mountGallery(page);
  await page.evaluate(() => {
    const { surface, session } = (window as any).gallery;
    const metrics = { clicks: [] as any[], events: [] as any[], work: 0 };
    (window as any).gallery.metrics = metrics;
    const wrap = (object: any, name: string) => {
      const original = object[name].bind(object);
      object[name] = (...args: any[]) => {
        const start = performance.now();
        try {
          return original(...args);
        } finally {
          metrics.work += performance.now() - start;
        }
      };
    };
    wrap(surface, 'render');
    for (const name of ['dispatch', 'commit', 'complete']) wrap(session.engine, name);
    document.addEventListener(
      'click',
      (event) => {
        const start = performance.now(),
          work = metrics.work;
        const row = {
          inputDelayMs: start - event.timeStamp,
          firstRafMs: 0,
          twoRafMs: 0,
          engineAndRenderMs: 0,
        };
        metrics.clicks.push(row);
        requestAnimationFrame(() => {
          row.firstRafMs = performance.now() - start;
          requestAnimationFrame(() => {
            row.twoRafMs = performance.now() - start;
            row.engineAndRenderMs = metrics.work - work;
          });
        });
      },
      true,
    );
    if (PerformanceObserver.supportedEntryTypes.includes('event'))
      new PerformanceObserver((list) =>
        metrics.events.push(
          ...list.getEntries().map((entry: any) => ({
            name: entry.name,
            durationMs: entry.duration,
            inputDelayMs: entry.processingStart - entry.startTime,
            processingMs: entry.processingEnd - entry.processingStart,
            interactionId: entry.interactionId,
          })),
        ),
      ).observe({ type: 'event', durationThreshold: 16 } as any);
  });
  for (const [role, name] of [
    ['checkbox', 'Accept terms'],
    ['switch', 'Notifications'],
    ['checkbox', 'Accept terms'],
    ['switch', 'Notifications'],
    ['button', 'Next month'],
    ['button', 'Previous month'],
  ] as const) {
    await page.getByRole(role, { name, exact: true }).click();
    await page.waitForFunction(() => (window as any).gallery.metrics.clicks.at(-1)?.twoRafMs > 0);
  }
  const result = await page.evaluate(() => (window as any).gallery.metrics);
  const directory = resolve(import.meta.dirname, '../../artifacts/web/metrics');
  mkdirSync(directory, { recursive: true });
  const report = {
    browser: info.project.name,
    version: browser.version(),
    note: 'Trusted clicks on the full shared gallery. Event Timing is input-to-next-paint where available; RAF barriers are scheduling measurements, not paint timestamps. Work sums engine calls and renderer execution after click capture.',
    ...result,
  };
  writeFileSync(
    resolve(directory, `${info.project.name}-gallery.json`),
    JSON.stringify(report, null, 2),
  );
  await info.attach('gallery-interactions', {
    body: JSON.stringify(report, null, 2),
    contentType: 'application/json',
  });
  expect(result.clicks).toHaveLength(6);
  // Test actual work separately from headless frame scheduling. The original
  // gallery exceeded this ceiling on checkbox/switch clicks in both engines.
  result.clicks.forEach((row: any, index: number) =>
    expect(row.engineAndRenderMs).toBeLessThan(index < 4 ? 150 : 200),
  );
});

test('input, list scrolling and repeated lifecycle stay within desktop regression ceilings', async ({
  page,
  browser,
}, info) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  const result = await page.evaluate(async () => {
    const { sdk, demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = new sdk.ReloUI(),
      host = document.getElementById('demo')!;
    host.style.width = '360px';
    host.style.height = '400px';
    const documentValue = sdk.RemoteDocument.create({
      source:
        '<Column state="{name:\'\'}"><TextField label="Typing" model="name"/><Text bind-text="name"/></Column>',
    });
    const session = runtime.session(documentValue),
      surface = runtime.mount(host, { session, sizing: 'viewport' });
    const input = host.querySelector('input')!;
    const inputMs: number[] = [];
    for (let i = 0; i < 30; i++) {
      const start = performance.now();
      input.value += 'x';
      input.dispatchEvent(
        new InputEvent('input', { bubbles: true, inputType: 'insertText', data: 'x' }),
      );
      inputMs.push(performance.now() - start);
    }
    const text = host.querySelector('[data-relo-type="Text"]')!.textContent;
    surface.dispose();
    session.close();
    const scrollSession = runtime.session(
      sdk.RemoteDocument.create({
        source:
          '<List bind-items="data.items"><Item name="row" key="row.id"><Text bind-text="row.name" class="h-12"/></Item></List>',
        data: { items: Array.from({ length: 100 }, (_, id) => ({ id, name: `Item ${id}` })) },
      }),
    );
    const scrollSurface = runtime.mount(host, { session: scrollSession, sizing: 'viewport' }),
      scroll = host.querySelector('.relo-scroll')!;
    const scrollFrameMs: number[] = [];
    let maxMounted = 0;
    for (let i = 0; i < 12; i++) {
      const start = performance.now();
      scroll.scrollTop = i * 250;
      await new Promise<void>((resolve) =>
        requestAnimationFrame(() => requestAnimationFrame(() => resolve())),
      );
      scrollFrameMs.push(performance.now() - start);
      maxMounted = Math.max(maxMounted, host.querySelectorAll('[data-relo-id]').length);
    }
    scrollSurface.dispose();
    scrollSession.close();
    const motionSession = runtime.session(
      sdk.RemoteDocument.create({
        source: `<Column><View bind-class="'w-12 bg-accent transition-size spring-fast ' + (data.active ? 'h-24' : 'h-8')"/><Text text="Following"/></Column>`,
        data: { active: false },
      }),
    );
    const motionSurface = runtime.mount(host, { session: motionSession, sizing: 'viewport' });
    const layoutMotionFrames: number[] = [];
    const layoutWorkMs: number[] = [];
    const originalLayout = motionSurface.layout.bind(motionSurface);
    motionSurface.layout = () => {
      const start = performance.now();
      try {
        return originalLayout();
      } finally {
        layoutWorkMs.push(performance.now() - start);
      }
    };
    motionSession.updateData({ active: true });
    let previous = performance.now();
    for (let i = 0; i < 15; i++) {
      await new Promise<void>((resolve) => requestAnimationFrame(() => resolve()));
      const now = performance.now();
      layoutMotionFrames.push(now - previous);
      previous = now;
    }
    motionSurface.dispose();
    motionSession.close();
    for (let i = 0; i < 50; i++) {
      const session = runtime.session(documentValue);
      const surface = runtime.mount(host, { session });
      surface.dispose();
      session.close();
    }
    const percentile = (values: number[]) =>
      values.sort((a, b) => a - b)[Math.floor(values.length * 0.95)];
    return {
      inputP95Ms: percentile(inputMs),
      scrollFrameP95Ms: percentile(scrollFrameMs),
      layoutMotionFrameP95Ms: percentile(layoutMotionFrames),
      layoutWorkP95Ms: percentile(layoutWorkMs),
      maxMounted,
      remainingSurfaces: host.querySelectorAll('.relo-surface').length,
      text,
    };
  });
  const metricsDirectory = resolve(import.meta.dirname, '../../artifacts/web/metrics');
  mkdirSync(metricsDirectory, { recursive: true });
  writeFileSync(
    resolve(metricsDirectory, `${info.project.name}.json`),
    JSON.stringify({ browser: info.project.name, version: browser.version(), ...result }, null, 2) +
      '\n',
  );
  await info.attach('desktop-metrics', {
    body: JSON.stringify(
      { browser: info.project.name, version: browser.version(), ...result },
      null,
      2,
    ),
    contentType: 'application/json',
  });
  expect(result.text).toBe('x'.repeat(30));
  expect(result.inputP95Ms).toBeLessThan(250);
  expect(result.scrollFrameP95Ms).toBeLessThan(500);
  expect(result.layoutMotionFrameP95Ms).toBeLessThan(250);
  expect(result.layoutWorkP95Ms).toBeLessThan(16);
  expect(result.maxMounted).toBeLessThan(130);
  expect(result.remainingSurfaces).toBe(0);
});
