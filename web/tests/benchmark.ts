/** Browser-side diagnostics used by tools/benchmark.mjs. No instrumentation ships in the SDK. */
import { ReloUI, RemoteDocument, HostBinding } from '@relo-ui/web';
import { installComponents, jsonSchema } from '@relo-ui/components';
import initWasm from '../packages/web/dist/wasm/relo_wasm.js';

async function mountRelo(screen: string) {
  const runtime = await ReloUI.create();
  installComponents(runtime);
  const favorites = new HostBinding({ schema: jsonSchema, initial: {} });
  runtime.binding('favorites', favorites);
  runtime.action('favorites.save', { input: jsonSchema, output: jsonSchema }, (input: any) => {
    favorites.update({
      ...(favorites.value as object),
      [input.id]: { saved: input.saved, label: input.saved ? 'Saved' : 'Save hotel' },
    });
    return input;
  });
  for (const name of [
    'demo.search',
    'demo.refresh',
    'demo.snapshot',
    'demo.cancel',
    'demo.cart',
    'demo.checkout',
    'demo.quote',
    'demo.book',
  ])
    runtime.action(name, { input: jsonSchema, output: jsonSchema }, () => ({
      items: [],
      bookings: [],
      cart: [],
      total: '$0',
      revision: 0,
    }));
  runtime.navigation = { open() {}, close() {} };
  const envelope = await fetch(`/examples/${screen}.json`).then((response) => response.json());
  // The example host normally supplies these account-owned lists after loading.
  // Use deterministic populated lists so tab changes exercise real content too.
  if (screen === 'steam-home') {
    envelope.data.wishlist = envelope.data.featured.slice(0, 2);
    envelope.data.library = envelope.data.recommended.slice(0, 2);
  }
  const prepareStart = performance.now();
  const session = runtime.session(RemoteDocument.create(envelope));
  const prepared = performance.now();
  const host = document.getElementById('demo')!;
  host.style.cssText = 'width:390px;height:760px';
  const surface = runtime.mount(host, {
    session,
    sizing: 'viewport',
    theme: 'light',
    imageBaseUrl: location.origin + '/',
  });
  return {
    session,
    surface,
    startup: {
      sessionPrepareMs: prepared - prepareStart,
      mountToLayoutMs: performance.now() - prepared,
    },
  };
}

function mountReference() {
  const host = document.getElementById('demo')!;
  host.style.cssText = 'width:390px;height:760px;overflow:auto';
  host.className = 'relo-scroll';
  host.innerHTML = `<label style="display:block"><input type="checkbox">Accept terms</label>
    <button role="switch" aria-checked="false">Notifications</button>
    <label style="display:block">Monthly budget<input type="range" value="50"></label>
    <label style="display:block">Name in dialog<input type="text"></label><output></output>`;
  const toggle = host.querySelector('button')!;
  toggle.onclick = () => {
    const selected = toggle.getAttribute('aria-checked') !== 'true';
    toggle.setAttribute('aria-checked', String(selected));
    toggle.style.background = selected ? '#146c52' : '#fff';
  };
  const editor = host.querySelector<HTMLInputElement>('input[type=text]')!;
  editor.oninput = () => {
    host.querySelector('output')!.textContent = editor.value;
  };
  for (let index = 0; index < 300; index++) {
    const row = document.createElement('p');
    row.textContent = `Reference row ${index}`;
    host.append(row);
  }
  return { session: undefined, surface: undefined, startup: null };
}

export async function mount(screen: string) {
  const old = (window as any).demo;
  old.surface.dispose();
  old.session.close();
  const { session, surface, startup } =
    screen === 'browser-controls' ? mountReference() : await mountRelo(screen);
  const memory = session ? (await initWasm()).memory : undefined;
  const initialMemoryBytes = memory?.buffer.byteLength ?? null;
  const metrics = {
    work: [] as { name: string; start: number; ms: number }[],
    events: [] as any[],
    preparations: [] as { start: number; work: unknown }[],
    errors: [] as string[],
    clicks: [] as any[],
    frames: [] as number[],
    wheel: [] as number[],
    scroll: [] as number[],
  };
  session?.onError((error) => metrics.errors.push(error.message));
  const wrap = (object: any, name: string, label = name) => {
    const original = object[name].bind(object);
    object[name] = (...args: any[]) => {
      const start = performance.now();
      try {
        return original(...args);
      } finally {
        metrics.work.push({ name: label, start, ms: performance.now() - start });
        if (label === 'engine.commit' && typeof object.preparation_work === 'function')
          metrics.preparations.push({ start, work: JSON.parse(object.preparation_work()) });
      }
    };
  };
  if (surface && session) {
    wrap(surface, 'render');
    wrap(surface, 'layout');
    const layout = (surface as any).sharedLayout;
    if (layout) {
      wrap(layout, 'measure', 'native.measure');
      for (const name of [
        'prepare',
        'commit',
        'compute_targets',
        'compute',
        'set_layout_overrides',
      ])
        wrap(layout.engine, name, 'presentation.' + name);
    }
    for (const name of ['dispatch', 'commit', 'complete', 'update_host'])
      if (typeof (session as any).engine[name] === 'function')
        wrap((session as any).engine, name, 'engine.' + name);
  }
  if (PerformanceObserver.supportedEntryTypes.includes('event'))
    new PerformanceObserver((list) => {
      metrics.events.push(
        ...list.getEntries().map((entry: any) => ({
          name: entry.name,
          start: entry.startTime,
          duration: entry.duration,
          input: entry.processingStart - entry.startTime,
          processing: entry.processingEnd - entry.processingStart,
          interactionId: entry.interactionId,
        })),
      );
    }).observe({ type: 'event', durationThreshold: 16 } as any);
  document.addEventListener(
    'click',
    (event) => {
      metrics.clicks.push({
        start: event.timeStamp,
        label: (event.target as Element).closest('[aria-label]')?.getAttribute('aria-label'),
      });
    },
    true,
  );
  let scrolling = false,
    previous = 0,
    wheelAt = 0;
  document.addEventListener(
    'wheel',
    (event) => {
      if (scrolling) wheelAt = event.timeStamp;
    },
    { passive: true, capture: true },
  );
  document.addEventListener(
    'scroll',
    (event) => {
      if (!scrolling) return;
      metrics.scroll.push(performance.now() - event.timeStamp);
      if (wheelAt) {
        metrics.wheel.push(performance.now() - wheelAt);
        wheelAt = 0;
      }
    },
    true,
  );
  function frame(now: number) {
    if (scrolling && previous) metrics.frames.push(now - previous);
    previous = scrolling ? now : 0;
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
  Object.assign(window, {
    benchmark: {
      session,
      surface,
      // One first attachment after Wasm initialization; excludes network and
      // images. It is a single sample, not a cold-start percentile.
      startup,
      metrics,
      workingSet() {
        if (!surface) return null;
        const measured = surface as any;
        return {
          logicalNodes: session
            ? ((session as any).graphIndex?.size ??
              (() => {
                const count = (node: any): number =>
                  1 + node.children.reduce((sum: number, child: any) => sum + count(child), 0);
                return count(session.graph);
              })())
            : 0,
          mountedLogicalNodes: measured.mounted.size,
          physicalNodes: [...measured.mounted.values()].filter(
            (node: any) => node.element.isConnected,
          ).length,
          retainedLayoutNodes: measured.sharedLayout?.nodes.size ?? null,
          initialMemoryBytes,
          linearMemoryBytes: memory?.buffer.byteLength ?? null,
          geometryEntries: measured.measurements?.size ?? null,
          geometryEstimatedBytes: measured.measurementBytes ?? null,
          intrinsicEntries:
            measured.sharedLayout?.textMetrics.entries.size ??
            measured.intrinsic?.entries.size ??
            null,
          intrinsicEstimatedBytes:
            measured.sharedLayout?.textMetrics.bytes ?? measured.intrinsic?.bytes ?? null,
        };
      },
      scroll(active: boolean) {
        scrolling = active;
        previous = 0;
      },
    },
  });
}
