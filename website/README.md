# Relo UI documentation website

Docusaurus 3 with a custom marketing homepage, MDX guides, a registry-backed
static component/native API reference, and editable Relo documents rendered by the real shared
Rust/Wasm engine. Motion is a subsection of Docs. AI development guides explain
the included skills, verification tools, local correction pipeline, and runtime
response workflow.

## Run

From the repository root, use the Node 24.10.0/npm 11.6.1 and Rust/Wasm setup
described in `web/README.md`, then:

```sh
scripts/docs install
scripts/docs build
scripts/docs preview
```

Open `http://127.0.0.1:3000/`. `PORT` selects another port. This production preview
serves sandbox assets with CORS, a sandbox CSP, Wasm MIME/compression, and video
range requests. Plain `python -m http.server` does not apply those policies.

`scripts/docs start` starts Docusaurus for content editing. Use build + preview
for the supported end-to-end sandbox check. `scripts/docs typecheck` checks the
TypeScript. Docusaurus production builds reject broken internal links.

## Authoring and shared sources

- Public guides: `website/docs/`; homepage and example pages: `website/src/pages/`.
- Editable demo chrome: `website/src/components/ReloDemo.tsx`.
- Shared preview realm: `web/playground/preview.ts`; the website uses its existing
  opaque iframe and source/origin/nonce/generation-checked message protocol.
- Focused learning demos and metadata: `examples/docs/`. Marketing/advanced demos:
  `examples/playground/`. Original application demos:
  `backend/app/ui/screens/components-fieldtrip/` and `components-sidequest/`.
- App-owned themes: `backend/app/ui/components/documentation/`.
- Components, prop declarations, and slots: the real `components/` registry/XML.
- Stock photography, game artwork, and provenance:
  `backend/app/static/images/documentation/README.md`.

`scripts/docs prepare` builds the shared playground and generates website assets.
It filters out the older branded reference applications. `tools/prepare.py`
exports editable roots with their assembled definitions, derives the component
API and search index, and copies native media when available. Do not hand-edit
generated `.generated/`, `static/demos`, `static/demo-runtime`, or `static/media` files.
The build stages authored MDX into `.generated/docs/`, expands source-snippet
markers, and adds registry-derived component and native API pages there.

The browser editor exposes XML and JSON, not arbitrary JavaScript execution.
Host services are bundled mocks. The AI response example is deterministic; the
docs explain how to run the real assistant locally with backend-only credentials.
Syntax/preflight checks do not replace native layout/accessibility verification.

## Learning and reference authoring

- `website/docs/learn/` is the ordered path after `first-screen.mdx`. Introduce one
  main idea per lesson, state prerequisites, show the smallest useful document,
  and give the reader one edit with an observable result.
- `website/docs/motion/` teaches target changes before tuning response, then
  transforms, layout, presence, surfaces, control values, loops, and policy.
- `website/docs/reference/` contains authored contracts and utility families.
  Reference pages lead with syntax/defaults/units/bounds, a small example,
  resolution/validation rules, and links to the relevant lesson.
- `tools/content.py` stages static prop/event/slot pages from the real Components
  registry/XML and native contracts from `fixtures/builtin-contracts.json`.
  Curated native examples/notes live in that generator. Never infer a template
  type from its default expression. Full XML definitions are available in each
  generated reference page; maintain explanatory material in authored MDX.
- `examples/docs/catalog.json` owns focused demo IDs, titles, topics, guide/API
  destinations, and initial data. Add XML beside it. `web/tools/export_examples.py`
  exports these same sources for the playground and website; self-contained
  definition lessons pass through, while library examples use Components assembly.
- Use `{/* example-source:hello */}` in MDX to expand the shared XML as a static
  snippet, then embed `<ReloDemo example="hello" ... />`. This keeps the example
  readable before the runtime loads without maintaining a second source copy.
- The inline editor starts with screen XML. Data appears when relevant; component
  definitions have their own editable tab. Advanced environment controls stay in
  a disclosure. Do not replace an API lesson with a full app showcase.
- `tools/search_index.py` indexes pages, sections, and explicit API anchors;
  `src/utils/search.ts` ranks exact API matches and curated aliases. The Reference
  index is rendered in static HTML and progressively filters on the client.
- Existing pages keep their routes. `tools/legacy-routes.json` records the original
  paths/headings; invisible anchor aliases preserve old bookmarks. The old
  `components/reference?component=...` entry redirects to its canonical family page.

After changing source/examples, run `scripts/docs prepare`. Docusaurus stages
content at startup; restart `scripts/docs start` to restage authored MDX changes.
Use production build + preview for the full sandbox behavior.

## Verification

```sh
scripts/docs typecheck
scripts/docs build
scripts/docs test
scripts/docs validate
scripts/docs browser-test
scripts/ios core-test --filter DocumentationExamplesTests
scripts/android test
```

`test` checks section destinations, search ranking, old links, generated inventory,
and static snippets against the built site. `validate` uses `rust/target/debug/relo`
(build it with `scripts/rust build` if missing) to prepare all exported focused
examples. `browser-test` uses the existing web workspace's Playwright/Chromium
installation, starts its own production preview on port 3047, mounts every focused
example, and checks interactions, state retention, definition editing, error recovery,
download, playground handoff, motion policy, search, and narrow layouts. Screenshots
remain in `artifacts/website/docs-overhaul/`. Native core tests exercise the shared
primitive examples through each facade; they do not establish native pixel parity.

## Native demonstrations

```sh
scripts/ios examples --screen components-fieldtrip
scripts/ios examples --screen components-sidequest
scripts/android examples
```

Both original examples are catalogued by the shared backend; Android has explicit
gallery entry points. Retained detail panels keep discovery, saved state, and
simulated completion portable. No payment, booking, or game download occurs.

The iOS workflow tests are:

```sh
scripts/ios examples-test -only-testing:ExamplesAppUITests/DocumentationDemoUITests
```

Use `scripts/ios record artifacts/website/native/NAME-capture.mp4` to capture a
simulator walkthrough; stop with Ctrl-C. Place compressed H.264 walkthroughs at
`artifacts/website/native/fieldtrip-ios.mp4` and `sidequest-ios.mp4`, with optional
`fieldtrip-poster.jpg` / `sidequest-poster.jpg` posters, before rebuilding.
Media stays in ignored artifacts/build output. A clean checkout without local
recordings shows native run instructions instead of broken video elements.

## Hosting

The site exports static files to `website/build/`. Set `RELO_DOCS_URL` to the
deployment's canonical origin when building for a host. Local builds default
to `http://localhost:3000`. Hosting identities belong in deployment configuration
or the ignored `website/.openai/hosting.json` file. For a path-mounted deployment, configure
`RELO_DOCS_BASE_URL` and equivalent host path routing and sandbox asset headers.

The sandbox preview embeds a content security policy. Serve its resources with
`Access-Control-Allow-Origin: *` so the opaque iframe can load modules and Wasm.
Hosts that support `static/_headers` can also apply the equivalent HTTP policy.
GitHub Pages supplies cross-origin headers for static assets and publishes a
locally built site from the `gh-pages` branch. Build with
`RELO_DOCS_URL=https://relo-ui.com scripts/docs build` and publish only the contents
of `website/build/` with `.nojekyll` and a `CNAME` containing `relo-ui.com`.
Serve Wasm
as `application/wasm`, compress it or negotiate the generated sidecars, and cache
hashed assets immutably. Uploading `.br`/`.gz` files alone does not enable compression.
The static source and build remain usable on another host; no live AI service or
external account is needed for the demos. The exported `demo-runtime/` includes
project, Wasm, and component notices, including the license for the Lucide
platform glyphs used on the site. Keep the production JavaScript
`*.LICENSE.txt` sidecars alongside their bundles.

## Dependency notes

The package lock pins Docusaurus and its build tools. Overrides keep patched
transitive dependencies within compatible major versions. Run `npm audit` in
`website/` when updating the lockfile and verify the production build and tests.
