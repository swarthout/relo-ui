# @relo-ui/web

Framework-independent ReloUI SDK backed by the shared Rust/Wasm engine. No React
or Rust toolchain is required by applications. Await `ReloUI.create()`, register
host capabilities, create a `RemoteSession`, and mount it in an existing element.

`@relo-ui/web/core` exports documents/sessions without accessing browser globals
at import time. `@relo-ui/web/dom` exports the DOM surface. The main entry point
adds the convenience runtime. Use the optional `@relo-ui/react` integration for
React hosting and registered React components.

Pass `wasmUrl` to `ReloUI.create` when your asset pipeline moves the packaged
`.wasm` file. The default resolves the version-matched Wasm relative to its ES
module. Serve it with `application/wasm` and permit loading through your CSP/CORS
policy. Network documents should be decoded from response text to preserve strict
duplicate-key validation. Close sessions when their logical owner is discarded;
detaching a surface retains the session.

This experimental SDK has staged renderer coverage; consult the repository's web
parity matrix before using additional primitives. It does not execute downloaded
JavaScript, arbitrary HTML/CSS or plugins.
