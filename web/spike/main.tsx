import React from 'react';
import { createRoot } from 'react-dom/client';
import init, * as wasm from '../packages/web/dist/wasm/relo_wasm.js';

await init();
const started = performance.now();
const source = `<Column state="{clicked:false,rating:3}"><Text bind-text="clicked ? 'Clicked' : 'Ready'"/><Button title="Run" on-press="set clicked to true"/><Rating model="rating"/></Column>`;
const session = new wasm.WasmSession(
  JSON.stringify({ source }),
  JSON.stringify({ components: { Rating: { events: ['change'] } } }),
  '{}',
);
function settle(raw: string) {
  let turn = JSON.parse(raw);
  for (let i = 0; turn.candidate && i < 128; i++)
    turn = JSON.parse(session.commit(turn.candidate.token));
  return turn;
}
const graph = JSON.parse(session.snapshot()).graph;
const button = document.createElement('button');
button.textContent = 'Run';
const text = document.createElement('p');
text.textContent = graph.children[0].props.text;
button.onclick = () => {
  settle(session.dispatch(graph.children[1].id, 'press', '{}'));
  text.textContent = JSON.parse(session.snapshot()).graph.children[0].props.text;
};
document.getElementById('counter')!.append(text, button);

// Prove Rust geometry can position browser-measured wrapping content and nested scroll.
const host = document.getElementById('layout')!;
host.style.cssText = 'position:relative;width:240px;height:140px;overflow:auto';
const children = [
  'A wrapping paragraph whose browser-measured height must match its positioned Rust box.',
  'Nested scrolling viewport with content.',
].map((content) => {
  const element = document.createElement('div');
  element.textContent = content;
  element.style.cssText = 'position:absolute;width:240px;overflow:auto;font:16px/24px sans-serif';
  host.append(element);
  return element;
});
const layout = new wasm.WasmPresentation(1);
const prepared = JSON.parse(
  layout.prepare(
    JSON.stringify({
      key: 'root',
      kind: 'Column',
      layout: { width: { fixed: 240 }, gapY: 12 },
      children: children.map((_, index) => ({
        key: `root/${index}`,
        kind: 'Text',
        intrinsicRevision: 1,
        layout: { width: { percent: 1 }, shrink: 0 },
      })),
    }),
    false,
  ),
);
const batch = JSON.parse(layout.commit(prepared.token));
const indexes = new Map<string, number>(
  batch.operations
    .filter((op: any) => op.op === 'create')
    .map((op: any) => [`${op.node.slot}:${op.node.generation}`, Number(op.key.split('/')[1])]),
);
const geometry = JSON.parse(
  layout.compute(240, undefined, (raw: string) => {
    const request = JSON.parse(raw);
    const element = children[indexes.get(request.node)!];
    return JSON.stringify({ width: 240, height: element.scrollHeight });
  }),
);
for (const positioned of geometry.frames) {
  const index = indexes.get(`${positioned.node.slot}:${positioned.node.generation}`) as number;
  if (Number.isNaN(index)) continue;
  Object.assign(children[index].style, {
    top: `${positioned.frame.y}px`,
    height: `${positioned.frame.height}px`,
  });
}
layout.free();
const ratingRoot = createRoot(document.getElementById('react')!);
function renderRating() {
  const node = JSON.parse(session.snapshot()).graph.children[2];
  ratingRoot.render(
    <label>
      Custom React control
      <input
        aria-label="Rating"
        type="range"
        min="0"
        max="5"
        value={node.props.value}
        onChange={(event) => {
          settle(
            session.dispatch(
              node.id,
              'change',
              JSON.stringify({ value: event.currentTarget.valueAsNumber }),
            ),
          );
          renderRating();
        }}
      />
    </label>,
  );
}
renderRating();
Object.assign(window, {
  spike: { wasm, session, settle, geometry, elapsed: performance.now() - started },
});
