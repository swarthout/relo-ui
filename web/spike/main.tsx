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
const request = {
  items: children.map((element) => ({
    basis: element.scrollHeight,
    grow: 0,
    shrink: 0,
    minMain: 0,
    maxMain: null,
    align: null,
  })),
  config: {
    mainLimit: null,
    exactMain: false,
    crossLimit: 240,
    exactCross: true,
    wrap: false,
    mainGap: 12,
    crossGap: 0,
    align: 'stretch',
    justify: 'start',
    content: 'start',
    stretchLines: true,
    reverseMain: false,
    reverseCross: false,
  },
};
wasm.flex_measure(JSON.stringify(request));
const geometry = JSON.parse(
  wasm.flex_finish(JSON.stringify(request), new Float64Array([240, 240])),
);
geometry.boxes.forEach((box: { main: number; mainSize: number }, i: number) =>
  Object.assign(children[i].style, { top: `${box.main}px`, height: `${box.mainSize}px` }),
);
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
