import type { Page } from '@playwright/test';

export async function mountGallery(page: Page, direction: 'ltr' | 'rtl' = 'ltr') {
  await page.goto('/examples/dom/');
  await page.waitForFunction(() => 'sdk' in window);
  await page.evaluate(async (direction) => {
    const sdk = await import('/packages/web/dist/index.js' as string);
    const components = await import('/packages/components/dist/index.js' as string);
    const { demo } = window as any;
    demo.surface.dispose();
    demo.session.close();
    const runtime = await sdk.ReloUI.create();
    components.installComponents(runtime);
    const envelope = await fetch('/examples/components-controls.json').then((response) =>
      response.json(),
    );
    const session = runtime.session(sdk.RemoteDocument.create(envelope));
    const host = document.getElementById('demo')!;
    host.style.cssText = 'width:390px;height:760px';
    const surface = runtime.mount(host, { session, sizing: 'viewport', theme: 'light', direction });
    Object.assign(window, { gallery: { surface, session } });
  }, direction);
  if (process.env.RELO_SHARED_LAYOUT === '1') {
    const enabled = await page.evaluate(() => !!(window as any).gallery.surface.sharedLayout);
    if (!enabled) throw new Error('Shared layout comparison backend is not active');
  }
}
