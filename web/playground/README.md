# Static documentation playground

```sh
scripts/web playground
scripts/web preview
```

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

The message channel checks source window, origin, nonce, version and generation.
XML/data use real SDK budgets and logs are bounded. Invalid edits retain the
last good graph. Successful XML edits reset local state; data updates preserve
compatible state. Reset recreates the preview realm. Download exports XML/data;
users cannot edit or execute JavaScript. Add capabilities to bundled preview
registrations and label mocks. These scripts do not deploy hosting.
