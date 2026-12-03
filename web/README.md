# ReloUI web

Browser support uses the same Rust engine as Android and iOS.

## Install

Install the SDK from npm in your application directory.

```sh
npm install --save-exact @relo-ui/web@0.1.0-rc.1
```

For optional host integrations, install [React support](packages/react/README.md)
or [Components support](packages/components/README.md) at the same version.
The published SDK includes Wasm.

## Develop from a checkout

Maintainers need Node 24.10.0/npm 11.6.1, the pinned Rust toolchain,
`wasm32-unknown-unknown`, wasm-bindgen-cli 0.2.129, and Binaryen 125 (`wasm-opt`). Local downloaded tools may
live under ignored `artifacts/web/toolchain`; `scripts/web` also finds installed
tools on PATH. SDK consumers do not need Rust or wasm-bindgen.

```sh
scripts/web doctor
scripts/web install
scripts/web playground
scripts/web browsers
scripts/web typecheck
scripts/web format-check
scripts/web sizes
scripts/web test
scripts/web package
scripts/web dev
```

The phase-0 `/spike/` page exercises actual Wasm sessions, a registered React
control, browser text measurement and retained Rust layout. It is an
internal portability harness, not an application API example. Browser engines,
dependencies, generated Wasm, screenshots and reports are ignored build output.

Rust owns retained layout, reconciliation and animation policy across DOM,
UIKit and Android. Platform adapters retain native controls, measurements,
editing buffers and scrolling. See the [migration release report](../docs/testing/shared-renderer-release.md).

## DOM integration

```ts
import { ReloUI, RemoteDocument } from '@relo-ui/web';

const runtime = await ReloUI.create();
const session = runtime.session(RemoteDocument.create({ source: '<Text text="Hello web"/>' }));
const surface = runtime.mount(document.getElementById('demo')!, { session });
// Final route disposal:
surface.dispose();
session.close();
```

The `/examples/dom/` development page demonstrates typed actions, editing and a
bundled save service. Action inputs/outputs accept Standard Schema validators;
native props use `nativeProps` plus origin-aware `literal.number/boolean`
wrappers. React is not required. Session registrations are snapshotted; data
updates preserve compatible local state and explicit replacement resets it.
Network envelope text goes through `RemoteDocument.decode` before JSON parsing.

The renderer validates supported built-ins during graph preparation.
See the [coverage ledger](../docs/testing/web-parity-matrix.md). `scripts/web build`
emits distributable ES modules, declarations and matching Wasm. `scripts/web package`
packs tarballs into ignored artifacts, installs them in a separate application,
checks server-safe imports and runs bare ESM and Vite/React browser consumers.
For Vite, use `import wasmUrl from '@relo-ui/web/wasm?url'` and pass `wasmUrl` to
`ReloUI.create` so the app's asset pipeline owns the URL.

The `/examples/react/` page demonstrates a registered ordinary React component,
parent context, controlled changes and route ownership under Strict Mode. Use
`useRemoteSession(runtime,{document})` for hook-owned lifetime, or pass an externally
retained session to `RemoteView` for attachment only. See the package READMEs for
provider setup in an imperative DOM host.

Build the [static playground](playground/README.md) with `scripts/web playground`;
`scripts/web preview` serves its production output and headers locally. Its eleven
examples use shared authoring sources and bundled host services. The
docs website can embed the live SDK without depending on this editor shell.

See [release checks and upgrade policy](../docs/testing/web-release.md) for portable
maintainer setup, CI coverage, measurement definitions and outstanding manual
browser/accessibility gates. Imports are safe on the server; initialize the
runtime, documents and sessions inside a client island. The packed compatibility
check includes a server-rendered Astro shell and an interactive React island.

Host appearance overrides can be supplied at mount time and updated without
replacing the session or editors:

```ts
const surface = runtime.mount(container, {
  session,
  tokens: {
    colors: { accent: '#146C52', 'on-accent': '#FFFFFF' },
    radii: { control: 10 },
    fonts: { body: 17 },
    textScale: 1.25,
  },
});
surface.setTheme({ colors: { accent: '#654321', 'on-accent': '#FFFFFF' } });
```

`tokens` also works on React `RemoteView`. XML `Theme` scopes override host defaults.
Host colors accept hex RGB/RGBA strings or `{light,dark}` variants; dictionaries
are bounded and validated. Browser rem units honor the user's default font size,
and `textScale` provides an explicit app text-size preference. Named icons use
bundled vector paths. Normal editors include visible labels/errors; `presentation="editor"`
keeps only the editing surface for XML-authored chrome. Compact authored controls
retain expanded pointer targets. Sheets support controlled pointer/keyboard detents;
anchored and notification surfaces use the browser top layer.

Images use a bounded, visibility-aware raster loader. Supply a loader per surface
to integrate an application's image service; React `RemoteView` accepts the same
`imageLoader` option:

```ts
import { DefaultImageLoader } from '@relo-ui/web';

const images = new DefaultImageLoader({ concurrency: 4, cacheBytes: 16 * 1024 * 1024 });
const surface = runtime.mount(container, { session, imageLoader: images.load });
// Drops cached resources; currently displayed images retain their own references.
images.clearMemoryCache();
```

Custom `RemoteImageLoader` functions receive `{source, width, height, signal}` and
return `{url, width, height, release()}`. Honor cancellation and make `release`
idempotent. The renderer releases replaced, hidden, disposed and late resources.
The default loader omits credentials, bounds response bytes, raster dimensions,
decoded targets, concurrency, timeout and memory cache, and keeps placeholders and
failures within the authored image allocation. It loads first-frame raster content;
SVG requires a trusted host loader. HTTP image servers need CORS, and CSP must
permit `blob:` image URLs. Browsers own redirects, HTTP caching and decoder internals;
see the release notes for the resulting differences from native image pipelines.

Variable-height lists preserve keyed viewport anchors as measurements and data
change. Viewport paging uses browser snap points and logical RTL page indices.
Retained visibility and popup exits reverse the same live subtree. Size/spacing
motion crossfades bounded inert copies of browser-shaped text while the single
live editor, current accessibility tree and real layout remain active. Custom
prop decoder errors include original XML attribute line/column and UTF-8 byte spans.
