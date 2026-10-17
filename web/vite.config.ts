import { defineConfig } from 'vite';
export default defineConfig({
  publicDir: 'playground/build',
  server: { cors: true, headers: { 'Access-Control-Allow-Origin': '*' } },
});
