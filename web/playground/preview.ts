import { compileScreen } from './authoring';
import {
  ReloUI,
  RemoteDocument,
  HostBinding,
  nativeProps,
  literal,
  asError,
  type RemoteSession,
  type RemoteSurface,
} from '@relo-ui/web';
import wasmUrl from '@relo-ui/web/wasm?url';
import { z } from 'zod';
import { installComponents, jsonSchema } from '@relo-ui/components';

const params = new URLSearchParams(location.search),
  nonce = params.get('nonce'),
  parentOrigin = params.get('parentOrigin');
if (!nonce || !parentOrigin || parent === window)
  throw new Error('Preview requires a parent channel');
let generation = 0,
  acceptedGeneration = 0;
function send(type: string, fields: Record<string, unknown> = {}) {
  parent.postMessage(
    { channel: 'relo-playground', version: 1, nonce, type, generation, ...fields },
    parentOrigin!,
  );
}
window.addEventListener('unhandledrejection', (event) => {
  const error = asError(event.reason);
  send('error', { code: error.code, message: error.message });
});
const runtime = await ReloUI.create({ wasmUrl });
installComponents(runtime);
const favorites = new HostBinding({
  schema: z.record(z.string(), z.strictObject({ saved: z.boolean(), label: z.string() })),
  initial: {},
});
runtime.binding('favorites', favorites);
runtime.action(
  'favorites.save',
  { input: z.strictObject({ id: z.string(), saved: z.boolean() }), output: jsonSchema },
  (input) => {
    const result = { ...input, label: input.saved ? 'Saved' : 'Save hotel' };
    favorites.update({
      ...favorites.value,
      [input.id]: { saved: result.saved, label: result.label },
    });
    send('log', { value: { action: 'favorites.save', input, mocked: true } });
    return result;
  },
);
for (const action of [
  'demo.search',
  'demo.refresh',
  'demo.snapshot',
  'demo.cart',
  'demo.checkout',
  'demo.quote',
  'demo.book',
  'demo.cancel',
])
  runtime.action(action, { input: jsonSchema, output: jsonSchema }, (input) => {
    send('log', { value: { action, input, mocked: true } });
    if (action === 'demo.search') return { items: [], total: 0 };
    return {
      cart: [],
      bookings: [],
      revision: 0,
      total: '$0.00',
      totalCents: 0,
      receipt: 'Demo only',
    };
  });
const account = z.strictObject({ name: z.string(), notifications: z.boolean() });
runtime.action('settings.save', { input: account, output: account }, async (input, { signal }) => {
  signal.throwIfAborted();
  send('log', { value: { action: 'settings.save', input, mocked: true } });
  return input;
});
runtime.action(
  'account.save',
  { input: z.strictObject({ name: z.string() }), output: z.strictObject({ name: z.string() }) },
  async (input) => {
    send('log', { value: { action: 'account.save', input, mocked: true } });
    return input;
  },
);
runtime.binding(
  'name',
  new HostBinding({
    schema: z.string(),
    initial: 'Scott',
    set: (value) => send('log', { value: { binding: 'name', value } }),
  }),
);
runtime.navigation = {
  open: (request) => send('log', { value: { navigation: request, mocked: true } }),
  close: () => send('log', { value: { navigation: 'close', mocked: true } }),
};
runtime
  .component('NativeRating', {
    props: nativeProps({ value: literal.number(z.number().min(0).max(5)), label: z.string() }),
    create(context) {
      const input = document.createElement('input');
      input.type = 'range';
      input.min = '0';
      input.max = '5';
      input.step = '1';
      input.addEventListener(
        'input',
        () => context.emit('change', { value: input.valueAsNumber }),
        { signal: context.signal },
      );
      return {
        element: input,
        update(props) {
          input.value = String(props.value);
          input.setAttribute('aria-label', props.label);
        },
        dispose() {},
      };
    },
  })
  .event('change');
let session: RemoteSession | undefined,
  surface: RemoteSurface | undefined,
  source = '';
window.addEventListener('message', (event) => {
  const value = event.data;
  if (
    event.source !== parent ||
    event.origin !== parentOrigin ||
    !value ||
    value.channel !== 'relo-playground' ||
    value.version !== 1 ||
    value.nonce !== nonce ||
    value.type !== 'update' ||
    !Number.isSafeInteger(value.generation) ||
    value.generation < generation
  )
    return;
  generation = value.generation;
  try {
    if (
      typeof value.source !== 'string' ||
      typeof value.dataText !== 'string' ||
      value.source.length + value.dataText.length > 8 * 1024 * 1024
    )
      throw new Error('Editor input limit');
    const compiled = compileScreen(value.source, value.definitions ?? '', value.imports ?? []);
    const document = RemoteDocument.decode(
      `{"source":${JSON.stringify(compiled)},"data":${value.dataText}}`,
    );
    if (!session) {
      session = runtime.session(document);
      session.onError((error) =>
        send('error', { code: error.code, message: error.message, location: error.location }),
      );
      session.subscribe(() => {
        if (acceptedGeneration === generation) send('rendered');
      });
      session.onEvent((name, payload) => send('log', { value: { event: name, payload } }));
      surface = runtime.mount(window.document.getElementById('surface')!, {
        session,
        sizing: 'viewport',
        imageBaseUrl: new URL(import.meta.env.BASE_URL, window.document.baseURI),
      });
    } else if (value.reset || source !== compiled) session.replace(document);
    else session.updateData(document.data);
    source = compiled;
    session.motionPolicy = ['system', 'reduced', 'off'].includes(value.motion)
      ? value.motion
      : 'system';
    Object.assign(surface!.options, {
      theme: ['light', 'dark', 'system'].includes(value.theme) ? value.theme : 'light',
      direction: value.direction === 'rtl' ? 'rtl' : 'ltr',
    });
    surface!.element.dir = surface!.options.direction!;
    surface!.element.style.backgroundColor =
      surface!.options.theme === 'dark' ? '#09090b' : '#fafafa';
    surface!.render(session.graph);
    acceptedGeneration = generation;
    send('rendered');
  } catch (error) {
    const diagnostic = asError(error);
    send('error', {
      code: diagnostic.code,
      message: diagnostic.message,
      location: diagnostic.location,
    });
  }
});
window.addEventListener(
  'pagehide',
  () => {
    surface?.detach();
    session?.close();
  },
  { once: true },
);
send('ready');
