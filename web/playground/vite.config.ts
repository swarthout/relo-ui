import { defineConfig } from 'vite';
import { resolve } from 'node:path';
import { existsSync, createReadStream, statSync } from 'node:fs';
import { brotliCompressSync, gzipSync, constants } from 'node:zlib';
export default defineConfig({
  root: import.meta.dirname,
  base: './',
  publicDir: 'build',
  plugins: [
    {
      name: 'compressed-wasm',
      generateBundle(_options, bundle) {
        for (const asset of Object.values(bundle)) {
          if (asset.type !== 'asset' || !asset.fileName.endsWith('.wasm')) continue;
          const bytes = Buffer.from(asset.source);
          this.emitFile({
            type: 'asset',
            fileName: `${asset.fileName}.br`,
            source: brotliCompressSync(bytes, { params: { [constants.BROTLI_PARAM_QUALITY]: 11 } }),
          });
          this.emitFile({
            type: 'asset',
            fileName: `${asset.fileName}.gz`,
            source: gzipSync(bytes, { level: 9 }),
          });
        }
      },
      configurePreviewServer(server) {
        server.middlewares.use((request, response, next) => {
          const path = request.url?.split('?')[0] ?? '';
          if (
            !/^\/assets\/[a-zA-Z0-9_-]+\.wasm$/.test(path) ||
            !['GET', 'HEAD'].includes(request.method ?? '')
          )
            return next();
          response.setHeader('Vary', 'Accept-Encoding');
          const accepted = new Map(
            (request.headers['accept-encoding'] ?? '').split(',').map((part) => {
              const [name, parameter] = part.trim().split(';');
              return [
                name,
                parameter?.trim().startsWith('q=') ? Number(parameter.trim().slice(2)) : 1,
              ];
            }),
          );
          const encoding = ['br', 'gzip']
            .filter((name) => (accepted.get(name) ?? accepted.get('*') ?? 0) > 0)
            .sort(
              (a, b) =>
                (accepted.get(b) ?? accepted.get('*') ?? 0) -
                (accepted.get(a) ?? accepted.get('*') ?? 0),
            )[0];
          if (!encoding) return next();
          const file = resolve(
            server.config.root,
            server.config.build.outDir,
            `.${path}.${encoding === 'br' ? 'br' : 'gz'}`,
          );
          if (!existsSync(file)) return next();
          for (const [name, value] of Object.entries(server.config.preview.headers ?? {}))
            response.setHeader(name, value!);
          response.setHeader('Content-Type', 'application/wasm');
          response.setHeader('Content-Encoding', encoding);
          response.setHeader('Content-Length', statSync(file).size);
          response.setHeader('Cache-Control', 'public, max-age=31536000, immutable');
          if (request.method === 'HEAD') response.end();
          else
            createReadStream(file)
              .on('error', () => response.destroy())
              .pipe(response);
        });
      },
    },
  ],
  server: { cors: true, headers: { 'Access-Control-Allow-Origin': '*' } },
  preview: {
    cors: true,
    headers: {
      'Access-Control-Allow-Origin': '*',
      'Content-Security-Policy':
        "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; connect-src http://127.0.0.1:4174 http://localhost:4174; img-src https: http: blob:; object-src 'none'; base-uri 'self'; frame-src 'self'",
    },
  },
  build: {
    target: 'es2022',
    rollupOptions: {
      input: {
        index: resolve(import.meta.dirname, 'index.html'),
        preview: resolve(import.meta.dirname, 'preview.html'),
      },
    },
  },
});
