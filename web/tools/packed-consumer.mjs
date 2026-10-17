import { execFileSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { chromium } from 'playwright';
import { resolve } from 'node:path';
const root = resolve(import.meta.dirname,'../..');
const output = resolve(root,'artifacts/web/packages'); mkdirSync(output,{recursive:true});
const npm = process.platform==='win32' ? 'npm.cmd' : 'npm';
const packs = ['web','react','components'].map(name => {
  const result = JSON.parse(execFileSync(npm,['pack','--json','--pack-destination',output],{cwd:resolve(root,`web/packages/${name}`),encoding:'utf8'}))[0];
  if (!result.files.some(file=>file.path==='dist/index.d.ts')) throw new Error(`Missing declarations: ${name}`);
  if (name==='web' && !result.files.some(file=>file.path.endsWith('.wasm'))) throw new Error('Missing Wasm artifact');
  return resolve(output,result.filename);
});
const consumer = mkdtempSync(resolve(root,'artifacts/web/consumer-'));
writeFileSync(resolve(consumer,'package.json'),JSON.stringify({private:true,type:'module',dependencies:{'@relo-ui/web':`file:${packs[0]}`,'@relo-ui/react':`file:${packs[1]}`,'@relo-ui/components':`file:${packs[2]}`,react:'19.3.1','react-dom':'19.3.1'}}));
execFileSync(npm,['install','--ignore-scripts','--no-audit','--no-fund'],{cwd:consumer,stdio:'inherit'});
execFileSync(process.execPath,['--input-type=module','-e',`const core = await import('@relo-ui/web/core'); const dom = await import('@relo-ui/web'); const react = await import('@relo-ui/react'); const components = await import('@relo-ui/components'); if (!core.RemoteDocument || !dom.ReloUI || !react.RemoteView || !components.installComponents) throw new Error('Broken package exports');`],{cwd:consumer,stdio:'inherit'});
const base = JSON.parse(readFileSync(resolve(consumer,'node_modules/@relo-ui/web/package.json'),'utf8'));
if (JSON.stringify(base).includes('react')) throw new Error('Base SDK must not depend on React');
console.log(`Packed imports verified without browser globals: ${consumer}`);

writeFileSync(resolve(consumer,'bare.html'),`<div id="demo"></div><script type="module">
import {ReloUI,RemoteDocument} from './node_modules/@relo-ui/web/dist/index.js';
const runtime=await ReloUI.create();const session=runtime.session(RemoteDocument.create({source:'<Text text="Packed bare ESM works"/>'}));runtime.mount(document.getElementById('demo'),{session});
</script>`);
writeFileSync(resolve(consumer,'index.html'),'<div id="demo"></div><script type="module" src="./main.js"></script>');
writeFileSync(resolve(consumer,'main.js'),`
import React from 'react';import {createRoot} from 'react-dom/client';
import {ReloUI,RemoteDocument} from '@relo-ui/web';import {RemoteView} from '@relo-ui/react';
import wasmUrl from '@relo-ui/web/wasm?url';
const runtime=await ReloUI.create({wasmUrl});const session=runtime.session(RemoteDocument.create({source:'<Column state="{done:false}"><Button title="Packed action" on-press="set done to true"/><Text bind-text="done ? \\'Packed React works\\' : \\'Ready\\'"/></Column>'}));
createRoot(document.getElementById('demo')).render(React.createElement(RemoteView,{session}));
`);
execFileSync(process.execPath,[resolve(root,'web/node_modules/vite/bin/vite.js'),'build','--base','./','--target','es2022'],{cwd:consumer,stdio:'inherit'});
const server=createServer((request,response)=>{
  const pathname=decodeURIComponent(new URL(request.url,'http://localhost').pathname);
  const filename=resolve(consumer,`.${pathname==='/'?'/dist/index.html':pathname}`);
  if (!filename.startsWith(`${consumer}/`)) {response.writeHead(403).end();return;}
  try {const bytes=readFileSync(filename);response.setHeader('Content-Type',filename.endsWith('.wasm')?'application/wasm':filename.endsWith('.js')?'text/javascript':filename.endsWith('.html')?'text/html':'application/octet-stream');response.end(bytes);}
  catch{response.writeHead(404).end();}
});
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const browser=await chromium.launch();
try {
  const page=await browser.newPage(); const address=`http://127.0.0.1:${server.address().port}`;
  await page.goto(`${address}/bare.html`);await page.getByText('Packed bare ESM works').waitFor();
  await page.goto(`${address}/dist/index.html`);await page.getByRole('button',{name:'Packed action'}).click();await page.getByText('Packed React works').waitFor();
  console.log('Packed bare ESM and Vite/React consumers loaded their packaged Wasm and rendered successfully.');
} finally {await browser.close();await new Promise(resolve=>server.close(resolve));}
