import * as sdk from '../../packages/web/src/index.js';
import { z } from 'zod';

const runtime = await sdk.ReloUI.create();
runtime.action(
  'account.save',
  {
    input: z.strictObject({ name: z.string() }),
    output: z.strictObject({ name: z.string() }),
  },
  async (draft, { signal }) => {
    // Replace this bundled service with your authenticated API client.
    signal.throwIfAborted();
    return draft;
  },
);
const document = sdk.RemoteDocument.create({
  data: { name: 'Scott' },
  source: `
  <Column state="{name:data.name,saved:false}" class="p-4 gap-3">
    <Text text="Account settings" class="font-headline"/>
    <TextField label="Display name" model="name"/>
    <Button title="Save" on-press="call account.save with {name:name} into result; set saved to true"/>
    <Text if="saved" text="Saved by the bundled demo service"/>
  </Column>`,
});
const session = runtime.session(document);
session.onError((error) => {
  window.document.getElementById('status')!.textContent = error.message;
});
const surface = runtime.mount(window.document.getElementById('demo')!, { session });
window.addEventListener(
  'pagehide',
  () => {
    surface.detach();
    session.close();
  },
  { once: true },
);
Object.assign(window, { sdk, z, demo: { runtime, session, surface } });
