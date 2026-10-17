import { test, expect } from '@playwright/test';
import { mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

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
