import { execFileSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { chromium } from 'playwright';
import { resolve } from 'node:path';
const root = resolve(import.meta.dirname, '../..');
const output = resolve(root, 'artifacts/web/packages');
mkdirSync(output, { recursive: true });
const { devDependencies } = JSON.parse(readFileSync(resolve(root, 'web/package.json'), 'utf8'));
const npm = process.platform === 'win32' ? 'npm.cmd' : 'npm';
const packs = ['web', 'react', 'components'].map((name) => {
  const result = JSON.parse(
    execFileSync(npm, ['pack', '--json', '--pack-destination', output], {
      cwd: resolve(root, `web/packages/${name}`),
      encoding: 'utf8',
    }),
  )[0];
  if (!result.files.some((file) => file.path === 'dist/index.d.ts'))
    throw new Error(`Missing declarations: ${name}`);
  for (const file of ['dist/LICENSE', 'dist/NOTICE']) {
    if (!result.files.some((entry) => entry.path === file))
      throw new Error(`Missing ${file}: ${name}`);
  }
  if (name === 'web') {
    for (const file of ['dist/wasm/relo_wasm_bg.wasm', 'dist/licenses/cargo.json']) {
      if (!result.files.some((entry) => entry.path === file)) throw new Error(`Missing ${file}`);
    }
  }
  return resolve(output, result.filename);
});
const consumer = mkdtempSync(resolve(root, 'artifacts/web/consumer-'));
writeFileSync(
  resolve(consumer, 'package.json'),
  JSON.stringify({
    private: true,
    type: 'module',
    dependencies: {
      '@relo-ui/web': `file:${packs[0]}`,
      '@relo-ui/react': `file:${packs[1]}`,
      '@relo-ui/components': `file:${packs[2]}`,
      react: devDependencies.react,
      'react-dom': devDependencies['react-dom'],
      astro: devDependencies.astro,
      '@astrojs/react': devDependencies['@astrojs/react'],
    },
  }),
);
execFileSync(npm, ['install', '--ignore-scripts', '--no-audit', '--no-fund'], {
  cwd: consumer,
  stdio: 'inherit',
});
execFileSync(
  process.execPath,
  [
    '--input-type=module',
    '-e',
    `const core = await import('@relo-ui/web/core'); const dom = await import('@relo-ui/web'); const react = await import('@relo-ui/react'); const components = await import('@relo-ui/components'); if (!core.RemoteDocument || !dom.ReloUI || !react.RemoteView || !components.installComponents) throw new Error('Broken package exports');`,
  ],
  { cwd: consumer, stdio: 'inherit' },
);
const base = JSON.parse(
  readFileSync(resolve(consumer, 'node_modules/@relo-ui/web/package.json'), 'utf8'),
);
if (JSON.stringify(base).includes('react')) throw new Error('Base SDK must not depend on React');
console.log(`Packed imports verified without browser globals: ${consumer}`);

writeFileSync(
  resolve(consumer, 'bare.html'),
  `<div id="demo"></div><script type="module">
const started=performance.now();const {ReloUI,RemoteDocument}=await import('./node_modules/@relo-ui/web/dist/index.js');
const runtime=await ReloUI.create();const initialized=performance.now();const session=runtime.session(RemoteDocument.create({source:'<Text text="Packed bare ESM works"/>'}));runtime.mount(document.getElementById('demo'),{session});window.benchmark={sdkAndWasmReadyMs:initialized-started,compileAndMountMs:performance.now()-initialized};
</script>`,
);
writeFileSync(
  resolve(consumer, 'index.html'),
  '<div id="demo"></div><script type="module" src="./main.js"></script>',
);
writeFileSync(
  resolve(consumer, 'main.js'),
  `
import React from 'react';import {createRoot} from 'react-dom/client';
import {ReloUI,RemoteDocument} from '@relo-ui/web';import {RemoteView} from '@relo-ui/react';
import wasmUrl from '@relo-ui/web/wasm?url';
const runtime=await ReloUI.create({wasmUrl});const session=runtime.session(RemoteDocument.create({source:'<Column state="{done:false}"><Button title="Packed action" on-press="set done to true"/><Text bind-text="done ? \\'Packed React works\\' : \\'Ready\\'"/></Column>'}));
createRoot(document.getElementById('demo')).render(React.createElement(RemoteView,{session}));
`,
);
execFileSync(
  process.execPath,
  [
    resolve(root, 'web/node_modules/vite/bin/vite.js'),
    'build',
    '--base',
    './',
    '--target',
    'es2022',
  ],
  { cwd: consumer, stdio: 'inherit' },
);
const astro = resolve(consumer, 'astro');
mkdirSync(resolve(astro, 'src/pages'), { recursive: true });
mkdirSync(resolve(astro, 'src/components'), { recursive: true });
writeFileSync(resolve(astro, 'package.json'), JSON.stringify({ private: true, type: 'module' }));
writeFileSync(
  resolve(astro, 'astro.config.mjs'),
  `import react from '@astrojs/react';export default {integrations:[react()],base:'/island/',vite:{ssr:{noExternal:['@astrojs/react']}}};`,
);
writeFileSync(
  resolve(astro, 'src/pages/index.astro'),
  `---
import {ReloUI} from '@relo-ui/web';
import {RemoteView} from '@relo-ui/react';
import Island from '../components/Island.jsx';
if (!ReloUI || !RemoteView) throw new Error('Server imports unavailable');
---
<html lang="en"><head><title>Relo SSR consumer</title></head><body><h1>Server-rendered documentation shell</h1><Island client:load /></body></html>`,
);
writeFileSync(
  resolve(astro, 'src/components/Island.jsx'),
  `
import React,{useEffect,useState,useMemo} from 'react';
import {ReloUI,RemoteDocument} from '@relo-ui/web';
import {RemoteView,useRemoteSession} from '@relo-ui/react';
import wasmUrl from '@relo-ui/web/wasm?url';
const envelope = {source:'<Column state="{done:false}"><Button title="Island action" on-press="set done to true"/><Text bind-text="done ? \\'Packed island works\\' : \\'Ready\\'"/></Column>'};
function Loaded({runtime}) {const document=useMemo(()=>RemoteDocument.create(envelope),[runtime]);const {session,error}=useRemoteSession(runtime,{document});return error?<p role="alert">{error.message}</p>:session?<RemoteView session={session}/>:<p>Loading session</p>;}
export default function Island(){const [runtime,setRuntime]=useState();useEffect(()=>{let active=true;ReloUI.create({wasmUrl}).then(value=>{if(active)setRuntime(value);});return()=>{active=false;};},[]);return runtime?<Loaded runtime={runtime}/>:<p>Loading browser island</p>;}
`,
);
execFileSync(
  process.execPath,
  [
    resolve(
      consumer,
      'node_modules/astro',
      JSON.parse(readFileSync(resolve(consumer, 'node_modules/astro/package.json'), 'utf8')).bin
        .astro,
    ),
    'build',
  ],
  { cwd: astro, stdio: 'inherit' },
);
const islandHtml = readFileSync(resolve(astro, 'dist/index.html'), 'utf8');
if (
  !islandHtml.includes('Server-rendered documentation shell') ||
  !islandHtml.includes('Loading browser island')
)
  throw new Error('Astro server render failed');
const server = createServer((request, response) => {
  const pathname = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
  const filename = pathname.startsWith('/island/')
    ? resolve(astro, 'dist', pathname.slice('/island/'.length) || 'index.html')
    : resolve(consumer, `.${pathname === '/' ? '/dist/index.html' : pathname}`);
  if (!filename.startsWith(`${consumer}/`)) {
    response.writeHead(403).end();
    return;
  }
  try {
    const bytes = readFileSync(filename);
    response.setHeader(
      'Content-Type',
      filename.endsWith('.wasm')
        ? 'application/wasm'
        : filename.endsWith('.js')
          ? 'text/javascript'
          : filename.endsWith('.html')
            ? 'text/html'
            : 'application/octet-stream',
    );
    response.end(bytes);
  } catch {
    response.writeHead(404).end();
  }
});
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
const browser = await chromium.launch();
try {
  const page = await browser.newPage();
  const address = `http://127.0.0.1:${server.address().port}`;
  await page.goto(`${address}/bare.html`);
  await page.getByText('Packed bare ESM works').waitFor();
  const benchmark = await page.evaluate(async () => {
    const wasm = await import('/node_modules/@relo-ui/web/dist/wasm/relo_wasm.js');
    const output = await wasm.default();
    const rows = new Float64Array(256 * 32);
    for (let i = 0; i < 256; i++) {
      const row = rows.subarray(i * 32, (i + 1) * 32);
      row[2] = row[3] = 1;
      row[6] = 1;
      row[7] = 100;
      row[8] = 10;
      row[13] = 0.001;
      row[14] = 0.01;
      row[15] = -1e9;
      row[16] = 1e9;
      row[17] = 1;
    }
    const start = performance.now();
    for (let i = 0; i < 100; i++) wasm.motion_sample(rows, i / 60);
    return {
      ...window.benchmark,
      motionSample256Rows100CallsMs: performance.now() - start,
      wasmMemoryBytes: output.memory.buffer.byteLength,
    };
  });
  if (
    benchmark.sdkAndWasmReadyMs > 5000 ||
    benchmark.compileAndMountMs > 1000 ||
    benchmark.motionSample256Rows100CallsMs > 250 ||
    benchmark.wasmMemoryBytes > 128 * 1024 * 1024
  )
    throw new Error('Packed startup regression ceiling exceeded');
  mkdirSync(resolve(root, 'artifacts/web/metrics'), { recursive: true });
  writeFileSync(
    resolve(root, 'artifacts/web/metrics/packed-startup.json'),
    JSON.stringify(
      { browser: browser.version(), platform: process.platform, arch: process.arch, ...benchmark },
      null,
      2,
    ) + '\n',
  );
  await page.goto(`${address}/dist/index.html`);
  await page.getByRole('button', { name: 'Packed action' }).click();
  await page.getByText('Packed React works').waitFor();
  await page.goto(`${address}/island/`);
  await page.getByRole('heading', { name: 'Server-rendered documentation shell' }).waitFor();
  await page.getByRole('button', { name: 'Island action' }).click();
  await page.getByText('Packed island works').waitFor();
  console.log('Packed Astro SSR client island verified.');
  console.log(
    'Packed bare ESM and Vite/React consumers loaded their packaged Wasm and rendered successfully.',
  );
} finally {
  await browser.close();
  await new Promise((resolve) => server.close(resolve));
}
