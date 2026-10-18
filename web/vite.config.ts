import { defineConfig } from 'vite';
export default defineConfig({
  define: { __RELO_LAYOUT_COMPARISON__: JSON.stringify(process.env.RELO_SHARED_LAYOUT === '1') },
  publicDir: 'playground/build',
  server: {
    cors: true,
    hmr: process.env.RELO_BENCH_SERVER === '1' ? false : undefined,
    headers: { 'Access-Control-Allow-Origin': '*' },
  },
});
