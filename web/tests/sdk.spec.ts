import { test, expect } from '@playwright/test';
import { readFileSync } from 'node:fs';

test.beforeEach(async ({ page }) => {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
});

test('navigation and outputs survive a caller graph checkpoint', async ({ page }) => {
  const result = await page.evaluate(async () => {
    const { sdk } = window as any;
    const runtime = new sdk.ReloUI();
    const observed: string[] = [];
    runtime.navigation = {
      open() {
        observed.push(session.graph.children[1].props.text);
      },
      close() {},
    };
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: `<UI>
      <Component name="Launcher"><Button title="Go" on-press="emit change with {value:false}; navigate 'next'"/></Component>
      <Column state="{open:true}"><Launcher on-change="emit closing with {}; set open to event.value"/><Text bind-text="open ? 'open' : 'closed'"/></Column>
    </UI>`,
      }),
    );
    session.onEvent((name: string) => observed.push(name));
    session.dispatch(session.graph.children[0].id, 'press');
    for (let i = 0; i < 10; i++) await Promise.resolve();
    session.close();
    return observed;
  });
  expect(result).toEqual(['closing', 'closed']);
});

test('DOM consumer edits and saves using typed service registration', async ({ page }) => {
  await page.getByRole('textbox', { name: 'Display name' }).fill('Sam');
  await page.getByRole('button', { name: 'Save' }).click();
  await expect(page.getByText('Saved by the bundled demo service')).toBeVisible();
  await expect(page.getByRole('textbox')).toHaveValue('Sam');
});

test('the native settings document runs unchanged with browser host services', async ({ page }) => {
  const fixture = JSON.parse(
    readFileSync(
      new URL('../../android/relo-core/src/test/resources/examples/settings.json', import.meta.url),
      'utf8',
    ),
  );
  await page.evaluate((envelope) => {
    const { sdk, z, demo } = window as any;
    demo.surface.detach();
    demo.session.close();
    const runtime = new sdk.ReloUI();
    const schema = z.strictObject({ name: z.string(), notifications: z.boolean() });
    runtime.action('settings.save', { input: schema, output: schema }, (input: unknown) => input);
    runtime.navigation = { open() {}, close() {} };
    const session = runtime.session(sdk.RemoteDocument.create(envelope));
    const host = document.getElementById('demo')!;
    runtime.mount(host, { session });
    Object.assign(window, { sharedSettings: session });
  }, fixture);
  await page.getByRole('textbox', { name: 'Display name' }).fill('Browser');
  await page.getByRole('button', { name: 'Save', exact: true }).click();
  await expect
    .poll(() =>
      page.evaluate(
        () =>
          (window as any).sharedSettings.graph.children.find(
            (node: any) => node.type === 'TextField',
          )?.props.value,
      ),
    )
    .toBe('Browser');
  await expect(page.getByRole('button', { name: 'Save', exact: true })).toBeEnabled();
});

test('a rejected script graph keeps committed script state and can recover', async ({ page }) => {
  const result = await page.evaluate(() => {
    const { sdk, z } = window as any,
      runtime = new sdk.ReloUI();
    runtime.component('Rating', {
      props: sdk.nativeProps({ value: sdk.literal.number(z.number().min(0)) }),
      create: () => ({ element: document.createElement('div'), update() {}, dispose() {} }),
    });
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: `<Column state="{value:3}"><Rating bind-value="value"/><Button title="Invalid" on-press="set value to -1"/><Button title="Recover" on-press="set value to value + 2"/></Column>`,
      }),
    );
    const errors: string[] = [];
    session.onError((error: any) => errors.push(error.code));
    session.dispatch(session.graph.children[1].id, 'press');
    const retained = session.graph.children[0].decoded.value;
    session.dispatch(session.graph.children[2].id, 'press');
    const recovered = session.graph.children[0].decoded.value;
    session.close();
    return { retained, recovered, errors };
  });
  expect(result).toEqual({ retained: 3, recovered: 1, errors: ['invalidArguments'] });
});

test('model forwarding completes synchronously and preserves editing node identity', async ({
  page,
}) => {
  const result = await page.evaluate(() => {
    const { sdk } = window as any;
    const runtime = new sdk.ReloUI();
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: `<UI><Component name="Editor" props="value"><TextField bind-value="props.value" on-change="emit change with event"/></Component><Column state="{name:'',seen:''}"><Editor model="name" on-change="set seen to name"/><Text bind-text="seen"/></Column></UI>`,
      }),
    );
    const host = document.createElement('div');
    host.style.width = '300px';
    document.body.append(host);
    const surface = runtime.mount(host, { session });
    const input = host.querySelector('input')!;
    input.value = 'ordered';
    input.dispatchEvent(new Event('input', { bubbles: true }));
    const text = surface.element.textContent,
      same = input === host.querySelector('input');
    surface.detach();
    session.close();
    host.remove();
    return { text, same, closed: session.isClosed };
  });
  expect(result).toEqual({ text: 'ordered', same: true, closed: true });
});

test('props preserve literal origin and failed external updates retain the graph', async ({
  page,
}) => {
  const result = await page.evaluate(() => {
    const { sdk, z } = window as any,
      runtime = new sdk.ReloUI();
    runtime.component('Rating', {
      props: sdk.nativeProps({ value: sdk.literal.number(z.number()) }),
      create: () => ({ element: document.createElement('div'), update() {}, dispose() {} }),
    });
    const session = runtime.session(
      sdk.RemoteDocument.create({
        data: { value: 3 },
        source: `<Rating bind-value="data.value"/>`,
      }),
    );
    const before = session.graph;
    let rejected = false;
    try {
      session.updateData({ value: '3' });
    } catch {
      rejected = true;
    }
    const retained = session.graph === before && session.data.value === 3;
    const literalSession = runtime.session(
      sdk.RemoteDocument.create({ source: `<Rating value="4"/>` }),
    );
    const literal = literalSession.graph.decoded.value;
    session.close();
    literalSession.close();
    return { rejected, retained, literal };
  });
  expect(result).toEqual({ rejected: true, retained: true, literal: 4 });
});

test('latest effects abort host work and reject stale results', async ({ page }) => {
  const result = await page.evaluate(async () => {
    const { sdk, z } = window as any,
      runtime = new sdk.ReloUI();
    const pending: { signal: AbortSignal; resolve: (value: string) => void }[] = [];
    runtime.action(
      'test.work',
      { input: z.string(), output: z.string() },
      (_input: string, { signal }: { signal: AbortSignal }) =>
        new Promise((resolve) => pending.push({ signal, resolve })),
    );
    const session = runtime.session(
      sdk.RemoteDocument.create({
        source: `<Column state="{value:''}"><Button title="Run" on-press.latest="call test.work with 'go' into result; set value to result"/><Text bind-text="value"/></Column>`,
      }),
    );
    const id = session.graph.children[0].id;
    session.dispatch(id, 'press');
    await new Promise((resolve) => setTimeout(resolve, 0));
    session.dispatch(id, 'press');
    await new Promise((resolve) => setTimeout(resolve, 0));
    pending[1].resolve('latest');
    await new Promise((resolve) => setTimeout(resolve, 0));
    pending[0].resolve('stale');
    await new Promise((resolve) => setTimeout(resolve, 0));
    const value = session.graph.children[1].props.text,
      aborted = pending[0].signal.aborted;
    session.close();
    return { value, aborted };
  });
  expect(result).toEqual({ value: 'latest', aborted: true });
});

test('host bindings are shared, read-only writes fail, and attachment ownership is enforced', async ({
  page,
}) => {
  const result = await page.evaluate(() => {
    const { sdk, z } = window as any,
      runtime = new sdk.ReloUI();
    const binding = new sdk.HostBinding({ schema: z.string(), initial: 'first' });
    runtime.binding('name', binding);
    const document = sdk.RemoteDocument.create({ source: `<Text bind-text="host.name"/>` });
    const a = runtime.session(document),
      b = runtime.session(document);
    binding.update('second');
    const text = [a.graph.props.text, b.graph.props.text];
    const attachment = {
      render() {},
      command() {
        return {};
      },
      dispose() {},
    };
    const detach = a.attach(attachment);
    let conflict = false;
    try {
      a.attach({ ...attachment });
    } catch {
      conflict = true;
    }
    detach();
    a.close();
    b.close();
    binding.update('third');
    return { text, conflict };
  });
  expect(result).toEqual({ text: ['second', 'second'], conflict: true });
});

test('JSON boundary rejects lossy JS values and preserves dangerous/exact record keys', async ({
  page,
}) => {
  const result = await page.evaluate(() => {
    const { sdk } = window as any;
    const cycle: any = {};
    cycle.self = cycle;
    let getter = false;
    const accessor = Object.defineProperty({}, 'a', {
      enumerable: true,
      get() {
        getter = true;
        return 1;
      },
    });
    const values = [
      undefined,
      NaN,
      Infinity,
      1n,
      cycle,
      [, ,],
      new Date(),
      '\ud800',
      { a: undefined },
      accessor,
    ];
    const rejected = values.map((value) => {
      try {
        sdk.snapshot(value);
        return false;
      } catch {
        return true;
      }
    });
    const value = sdk.snapshot(JSON.parse('{"__proto__":1,"é":2,"e\\u0301":3}'));
    return {
      rejected,
      getter,
      keys: Object.keys(value),
      proto: Object.getPrototypeOf(value) === null,
    };
  });
  expect(result.rejected.every(Boolean)).toBe(true);
  expect(result.getter).toBe(false);
  expect(result.keys).toEqual(['__proto__', 'é', 'é']);
  expect(result.proto).toBe(true);
});

test('unsupported renderer features fail before attachment and keyed editor survives data refresh', async ({
  page,
}) => {
  const result = await page.evaluate(() => {
    const { sdk } = window as any,
      runtime = new sdk.ReloUI();
    runtime.supportedBuiltins = new Set(['TextField']);
    let unsupported = '';
    try {
      runtime.session(sdk.RemoteDocument.create({ source: '<Grid columns="2"/>' }));
    } catch (error: any) {
      unsupported = error.code;
    }
    const session = runtime.session(
      sdk.RemoteDocument.create({
        data: { name: 'first' },
        source: '<TextField label="Name" bind-value="data.name"/>',
      }),
    );
    const host = document.createElement('div');
    host.style.width = '300px';
    document.body.append(host);
    const surface = runtime.mount(host, { session });
    const input = host.querySelector('input')!;
    input.dispatchEvent(new CompositionEvent('compositionstart'));
    input.value = 'provisional';
    session.updateData({ name: 'external' });
    const during = input.value;
    input.dispatchEvent(new CompositionEvent('compositionend'));
    const same = input === host.querySelector('input');
    surface.detach();
    session.close();
    host.remove();
    return { unsupported, during, same };
  });
  expect(result).toEqual({
    unsupported: 'unsupportedComponent',
    during: 'provisional',
    same: true,
  });
});

test('shared runtime traces execute through the production session API', async ({ page }) => {
  const traces = JSON.parse(
    readFileSync(new URL('../../fixtures/runtime-traces.json', import.meta.url), 'utf8'),
  );
  expect(traces.length).toBeGreaterThan(0);
  for (const trace of traces) {
    await page.evaluate((request) => {
      const { sdk, z } = window as any;
      const runtime = new sdk.ReloUI();
      const calls: string[] = [],
        outputs: string[] = [],
        errors: string[] = [];
      runtime.action(
        'assistant.save',
        { input: z.object({ value: z.string() }), output: z.string() },
        (input: { value: string }) => {
          calls.push('assistant.save');
          return input.value;
        },
      );
      const session = runtime.session(sdk.RemoteDocument.create(request.document));
      session.onEvent((name: string) => outputs.push(name));
      session.onError((error: Error) => errors.push(error.message));
      Object.assign(window, { runtimeTrace: { session, calls, outputs, errors } });
    }, trace);
    try {
      for (const step of trace.steps) {
        await page.evaluate((step) => {
          const { session } = (window as any).runtimeTrace;
          const nodes = (node: any): any[] => [node, ...node.children.flatMap(nodes)];
          const target = nodes(session.graph).find(
            (node) => node.props.label === step.label || node.props.title === step.label,
          );
          if (!target) throw new Error('Missing trace target: ' + step.label);
          session.dispatch(
            target.id,
            'value' in step ? 'change' : 'press',
            'value' in step ? { value: step.value } : {},
          );
        }, step);
        if (step.assertText)
          await expect
            .poll(() =>
              page.evaluate(() => {
                const texts = (node: any): string[] => [
                  ...(node.type === 'Text' && node.shown ? [node.props.text] : []),
                  ...node.children.flatMap(texts),
                ];
                return texts((window as any).runtimeTrace.session.graph);
              }),
            )
            .toContain(step.assertText);
        if (step.assertAction)
          expect(await page.evaluate(() => (window as any).runtimeTrace.calls)).toContain(
            step.assertAction,
          );
      }
      const result = await page.evaluate(() => {
        const { session, outputs, errors } = (window as any).runtimeTrace;
        const texts = (node: any): string[] =>
          node.shown
            ? [...(node.type === 'Text' ? [node.props.text] : []), ...node.children.flatMap(texts)]
            : [];
        return { texts: texts(session.graph), outputs, errors };
      });
      expect(result.texts).toEqual(trace.expectedTexts);
      expect(result.errors).toEqual([]);
      if (trace.expectedOutput) expect(result.outputs).toContain(trace.expectedOutput);
    } finally {
      await page.evaluate(() => (window as any).runtimeTrace.session.close());
    }
  }
});
