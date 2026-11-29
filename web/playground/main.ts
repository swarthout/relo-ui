import { compileScreen, type ComponentImport } from './authoring';
import './style.css';

const source = document.querySelector<HTMLTextAreaElement>('#source')!,
  data = document.querySelector<HTMLTextAreaElement>('#data')!;
const frame = document.querySelector<HTMLIFrameElement>('#preview')!,
  status = document.querySelector<HTMLElement>('#state')!,
  diagnostic = document.querySelector<HTMLElement>('#diagnostic')!;
const select = document.querySelector<HTMLSelectElement>('#example')!,
  log = document.querySelector<HTMLElement>('#log')!;
const base = new URL(import.meta.env.BASE_URL, document.baseURI);
let nonce = '',
  generation = 0,
  ready = false,
  selection = 0,
  timer: ReturnType<typeof setTimeout>;
let startupTimer: ReturnType<typeof setTimeout>;
const entries: string[] = [];
let definitions = '',
  imports: ComponentImport[] = [];
function logLine(value: unknown) {
  entries.push((typeof value === 'string' ? value : JSON.stringify(value)).slice(0, 4000));
  if (entries.length > 100) entries.shift();
  log.textContent = entries.join('\n');
}
function run(reset = false) {
  if (!ready) return;
  generation++;
  status.textContent = 'Checking…';
  frame.contentWindow!.postMessage(
    {
      channel: 'relo-playground',
      version: 1,
      nonce,
      type: 'update',
      generation,
      source: source.value,
      definitions,
      imports,
      dataText: data.value,
      reset,
      theme: (document.getElementById('theme') as HTMLSelectElement).value,
      direction: (document.getElementById('direction') as HTMLSelectElement).value,
      motion: (document.getElementById('motion') as HTMLSelectElement).value,
    },
    '*',
  );
}
function reset() {
  clearTimeout(startupTimer);
  nonce = crypto.getRandomValues(new Uint32Array(4)).join('-');
  ready = false;
  status.textContent = 'Loading engine…';
  const url = new URL('./preview.html', document.baseURI);
  url.searchParams.set('nonce', nonce);
  url.searchParams.set('parentOrigin', location.origin);
  frame.src = url.href;
  startupTimer = setTimeout(() => {
    if (ready) return;
    status.textContent = 'Preview unavailable';
    diagnostic.textContent =
      'The preview did not start. Check asset loading and reset the preview.';
  }, 15_000);
}
window.addEventListener('message', (event) => {
  const value = event.data;
  if (
    event.source !== frame.contentWindow ||
    event.origin !== 'null' ||
    !value ||
    value.channel !== 'relo-playground' ||
    value.version !== 1 ||
    value.nonce !== nonce
  )
    return;
  if (value.type === 'ready') {
    clearTimeout(startupTimer);
    ready = true;
    run(true);
    return;
  }
  if (value.type === 'log') {
    logLine(value.value);
    return;
  }
  if (value.generation !== generation) return;
  if (value.type === 'rendered') {
    diagnostic.textContent = '';
    status.textContent = 'Live';
  }
  if (value.type === 'error') {
    diagnostic.textContent = `${value.code}: ${value.message}${value.location ? ' · ' + value.location : ''}`;
    status.textContent = 'Last valid preview';
  }
});
for (const editor of [source, data])
  editor.addEventListener('input', () => {
    clearTimeout(timer);
    timer = setTimeout(() => run(), 250);
  });
for (const id of ['theme', 'direction', 'motion'])
  document.getElementById(id)!.addEventListener('change', () => run());
document.getElementById('viewport')!.addEventListener('change', (event) => {
  frame.style.width = (event.target as HTMLSelectElement).value;
});
document.getElementById('reset')!.addEventListener('click', reset);
document.getElementById('clear-log')!.addEventListener('click', () => {
  entries.length = 0;
  log.textContent = '';
});
document.getElementById('download')!.addEventListener('click', () => {
  let compiled: string;
  try {
    compiled = compileScreen(source.value, definitions, imports);
    JSON.parse(data.value);
  } catch (error) {
    diagnostic.textContent = String(error);
    return;
  }
  const text = `{"format":1,"source":${JSON.stringify(compiled)},"data":${data.value}}`;
  const url = URL.createObjectURL(new Blob([text], { type: 'application/json' })),
    anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = 'relo-document.json';
  anchor.click();
  URL.revokeObjectURL(url);
});
const catalog: { id: string; title: string; document: string }[] = await fetch(
  new URL('examples/index.json', base),
).then((response) => {
  if (!response.ok) throw new Error('Unable to load examples');
  return response.json();
});
catalog.forEach((item) => {
  const option = document.createElement('option');
  option.value = item.id;
  option.textContent = item.title;
  select.append(option);
});
async function load() {
  const version = ++selection;
  clearTimeout(timer);
  const item = catalog.find((item) => item.id === select.value)!;
  const document = await fetch(new URL(`examples/${item.document}`, base)).then((response) =>
    response.json(),
  );
  if (version !== selection) return;
  imports = document.imports ?? [];
  definitions = imports.length ? document.definitions : '';
  source.value = imports.length ? document.editorSource : document.source;
  data.value = JSON.stringify(document.data ?? {}, null, 2);
  diagnostic.textContent = '';
  if (ready) run(true);
}
select.addEventListener('change', () => {
  load().catch((error) => logLine(String(error)));
});
await load();
reset();
