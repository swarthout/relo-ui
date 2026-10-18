import { test, expect } from '@playwright/test';
import { preview as startPreview } from 'vite';
import { readFileSync, readdirSync } from 'node:fs';
import { resolve } from 'node:path';
import { gunzipSync, brotliDecompressSync } from 'node:zlib';

test('preview negotiates compressed Wasm with its original MIME and sandbox CORS headers', async () => {
  // Own this instance so configuration changes never require stopping a developer's preview.
  const server = await startPreview({
    configFile: resolve(import.meta.dirname, '../playground/vite.config.ts'),
    preview: { host: '127.0.0.1', port: 0 },
  });
  try {
    const address = server.httpServer.address() as { port: number };
    const directory = resolve(import.meta.dirname, '../playground/dist/assets');
    const name = readdirSync(directory).find((name) => name.endsWith('.wasm'))!;
    const original = readFileSync(resolve(directory, name));
    for (const [accept, encoding] of [
      ['br, gzip', 'br'],
      ['gzip', 'gzip'],
      ['br;q=0, gzip;q=1', 'gzip'],
      ['identity', null],
    ] as const) {
      const response = await fetch(`http://127.0.0.1:${address.port}/assets/${name}`, {
        headers: { 'Accept-Encoding': accept, Origin: 'null' },
      });
      expect(response.status).toBe(200);
      expect(response.headers.get('content-encoding')).toBe(encoding);
      expect(response.headers.get('content-type')).toContain('application/wasm');
      expect(response.headers.get('access-control-allow-origin')).toBe('*');
      expect(response.headers.get('vary')).toContain('Accept-Encoding');
      expect(Buffer.from(await response.arrayBuffer())).toEqual(original);
      if (encoding) {
        expect(response.headers.get('cache-control')).toContain('immutable');
        const compressed = readFileSync(
          resolve(directory, `${name}.${encoding === 'br' ? 'br' : 'gz'}`),
        );
        expect(Number(response.headers.get('content-length'))).toBe(compressed.length);
        expect(compressed.length).toBeLessThan(550_000);
        expect((encoding === 'br' ? brotliDecompressSync : gunzipSync)(compressed)).toEqual(
          original,
        );
      }
    }
  } finally {
    await server.close();
  }
});
test('production static playground loads Wasm with deployment CSP and CORS', async ({
  page,
}, testInfo) => {
  const errors: string[] = [];
  page.on('pageerror', (error) => errors.push(error.message));
  const response = await page.goto('http://127.0.0.1:4174/');
  expect(response!.headers()['content-security-policy']).toContain('wasm-unsafe-eval');
  await expect(page.locator('#state')).toHaveText('Live');
  const preview = page.frameLocator('#preview');
  await preview.getByRole('button', { name: 'Try it' }).click();
  await expect(preview.getByText('You changed local state.')).toBeVisible();
  expect(errors).toEqual([]);
  await page.screenshot({ path: testInfo.outputPath('playground.png'), fullPage: true });
});
