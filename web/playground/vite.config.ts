import { defineConfig } from 'vite';
import { resolve } from 'node:path';
export default defineConfig({
  root: import.meta.dirname,
  base: './',
  publicDir: 'build',
  server: { cors: true, headers: { 'Access-Control-Allow-Origin': '*' } },
  preview: {
    cors: true,
    headers: {
      'Access-Control-Allow-Origin': '*',
      'Content-Security-Policy':
        "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; connect-src http://127.0.0.1:4174; img-src https: http: blob:; object-src 'none'; base-uri 'self'; frame-src 'self'",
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
