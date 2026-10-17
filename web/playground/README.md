# Static documentation playground

```sh
# From the repository root:
scripts/web playground
scripts/web preview
```

Open **http://127.0.0.1:4174/**. This one server serves the entire playground,
including its sandboxed preview and JS/Wasm assets.

Python's default `python3 -m http.server` does not apply the generated `_headers`
file. Serving `dist/` with it causes the sandbox's module scripts to fail CORS
checks. Running `scripts/web preview` alongside the Python server does not change
this: the playground resolves `preview.html` relative to the page you opened,
so a page on port 8000 also loads its preview from port 8000. Use the URL above
for local testing, or configure your static server with the headers below.

Serve `web/playground/dist/` as static assets. The examples are generated from
the backend settings assembly, shared `examples/playground` sources and the
existing Components CLI. No Python server, account or backend credentials are
required at runtime. Update shared sources and rerun the exporter instead of
editing generated examples. `scripts/web export` regenerates examples for the
dev server, where the playground is at `/playground/`.

The preview uses an opaque-origin iframe with `sandbox="allow-scripts"`; it has
no access to the parent DOM/cookies/storage. Public preview JS/Wasm assets must
return `Access-Control-Allow-Origin: *`. Serve `.wasm` with `application/wasm`.
The included `_headers` file describes deployment CSP/CORS headers; configure
equivalent headers on hosts without that convention. `scripts/web preview`
exercises those policies locally. No credentials or arbitrary-code execution
bridge belongs in a preview.

Replace the deployment `connect-src https:` allowance with your explicit asset
origin when hosting. Opaque-frame Wasm fetches cannot rely on `'self'` in WebKit.
The local preview uses its concrete `http://127.0.0.1:4174` origin for this rule.

The build emits `.wasm.br` and `.wasm.gz` alongside the original Wasm. The preview
server negotiates Brotli/gzip, retaining the original `.wasm` URL, `application/wasm`,
CORS, and `Vary: Accept-Encoding`. Configure production hosting to compress Wasm
or negotiate these sidecars with the corresponding `Content-Encoding`. Uploading
sidecars alone does not enable compression. Python's default server sends the
uncompressed file. Cache the content-hashed assets with the included immutable
cache policy so iframe resets and later visits reuse the engine. Restart
`scripts/web preview` after changing its configuration;
rebuild and reload after SDK changes.

The message channel checks source window, origin, nonce, version and generation.
XML/data use real SDK budgets and logs are bounded. Invalid edits retain the
last good graph. Successful XML edits reset local state; data updates preserve
compatible state. Reset recreates the preview realm. Download exports XML/data;
users cannot edit or execute JavaScript. Add capabilities to bundled preview
registrations and label mocks. These scripts do not deploy hosting.
