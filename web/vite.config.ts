import { defineConfig } from 'vite';
export default defineConfig({
  publicDir: 'playground/build',
  server: {
    cors: true,
    hmr: process.env.RELO_BENCH_SERVER === '1' ? false : undefined,
    headers: { 'Access-Control-Allow-Origin': '*' },
  },
});
