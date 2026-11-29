# Relo example backend

The optional [interactive AI chat extension](../docs/examples/ai-chat.md) uses LangGraph,
GPT-6 Luna with low reasoning, SQLite persistence and a real ReloCore UI/script
verifier. Run `scripts/backend setup` to install its optional dependencies and check
the configured verifier.
The regular example server uses the shared standard-library XML tools.

From the repository root, with Python 3.12 or newer:

```bash
scripts/backend serve --host 127.0.0.1 --port 8080
```

The server can run from any working directory. Inside this repository it uses
the shared Python authoring tools directly. When copying the backend to another
environment, install the matching `relo-ui-components` Python package alongside it. It never loads Markdown or imports code from
`examples/`. The shared helper can start it as a persistent local
user service with `scripts/backend start`. The Android and iOS `backend-*` commands
delegate to this shared helper.

## Application structure

```text
server.py                       CLI and server startup
config/                         Shared local service configuration
app/
  http.py                       HTTP routes, JSON parsing, ETags, errors
  documents.py                  Screen/component assembly
  errors.py                     Shared service errors and validation
  demos/
    store.py                    In-memory persistence and session isolation
    services/                   Settings, feed, cart, hotels, favorites and simulated chat
  assistant/                    Optional AI graph, persistence, verification and skills
  data/products/                Additional product records
  static/images/                Served demo assets, editable sources and attribution
  ui/
    catalog.json                Screen metadata and explicit component dependencies
    screens/<screen>/           screen.xml and seed data.json
    components/                 Shared templates and application-owned library copies
    licenses/                   Copied component licenses
tests/                          HTTP, assembly, demo and assistant regression suites
evaluations/                    Live AI evaluation runner and scenario inputs
requirements-chat.txt           Optional AI dependencies
```

`data.json` files seed the demo's in-memory store. Demo service functions own validation
and mutations. Replacing that store with database-backed repositories would not
change the document contract or Android bindings. Demo state is isolated by
`X-Demo-Session` and lasts until the backend process exits.

`catalog.json` selects unqualified application templates. The shared resolver
reads a screen’s XML namespaces, resolves its component dependencies, and
embeds them in a single mountable `<UI>` document. Source files keep multiline
handlers readable, even though XML serialization normalizes attribute whitespace
in the HTTP response.

## Endpoints

| Request | Behavior |
| --- | --- |
| `GET /health` | Local service health marker |
| `GET /images/<path>` | Public-cacheable assets from the explicit image allowlist |
| `GET /examples` | Gallery metadata |
| `GET /ui/settings` | `{source, data}` for the settings screen |
| `GET /ui/<screen>` | One of the catalog screens |
| `GET /ui/shared-hotel-details?id=riverside` | Selected hotel details |
| `GET /ui/ecommerce?id=bag-1` | Selected product and available variants |
| `GET /api/host-state` | Shared favorites and cart |
| `POST /api/settings.save` | Save `{name, notifications}` |
| `POST /api/feed.like` | Apply desired `{id, liked}` state |
| `POST /api/cart.add` | Add `{productId, variantId, quantity}` |
| `POST /api/hotels.search` | Search `{destination, breakfast, trip}` |
| `POST /api/favorites.save` | Apply `{id, saved}` |
| `POST /api/chat.send` | Accept `{conversationId, text}` |
| `GET /api/chat-state` | Complete conversation snapshot during simulated streaming |

POST requests require `Content-Type: application/json` and a complete body of
at most 64 KiB. Run the example on loopback or an isolated development network.
The session header is a partition key supplied by the client. Deployments that
serve users need authenticated session ownership, TLS, and rate limits, including
limits on requests that invoke a paid model.

GET responses have ETags and private caching partitioned by demo session. Actions
return JSON results or structured error responses. The simulated chat stream and map screen are local demos. The optional AI extension calls OpenAI from the
backend and exposes `/api/assistant/conversations`, `/api/assistant/snapshot`,
and `/api/assistant/chrome`. The conversations route lists the current session's
conversations. Pass `id` to the snapshot route. The chrome route returns the
assistant's host document.

| Action | JSON payload |
| --- | --- |
| `POST /api/assistant.create` | `{}` creates a conversation. |
| `POST /api/assistant.send` | `{conversationId, text, requestId}` submits a message. Poll the snapshot for completion. |
| `POST /api/assistant.retry` | `{conversationId, messageId, requestId}` retries an existing message. |
| `POST /api/assistant.{save,cart,checkout,list}` | `{conversationId, messageId, arguments}` invokes a service for a mounted card. |
| `POST /api/assistant.fixture` | `{case}` optionally seeds a deterministic native test. Enable it with `--assistant-fixtures`. |

The reference storefronts also use the `demo.*` routes. Their exact payloads
and results are defined by the [shared demo services](app/demos/services/component_demos.py).
See the [interactive assistant guide](../docs/examples/ai-chat.md) for
verification and local provider setup.

## Changing a screen

1. Edit `app/ui/screens/<screen>/screen.xml` and its seed `data.json`.
2. Put reusable definitions in `app/ui/components/` and list them in the catalog.
3. Add or update the corresponding function in `app/demos/services/` for host actions.
4. Register the action in the applicable Android ViewModel and iOS host model.
5. Restart the backend to reload templates and seed data.

Run the tests from the repository root:

```bash
scripts/backend test
```

Tests cover HTTP validation/cache behavior, action semantics, session isolation,
resource selection, component assembly, and loading a copied UI tree outside the
repository. The [authoring guide](../docs/examples/authoring.md) explains composition and state
ownership using these runnable sources.

The example documents use the native [styling and flex layout utilities](../android/relo-views/README.md).
Reusable cards and feature components live under `app/ui/components`; visual changes can
be reviewed by restarting the backend and running `scripts/android examples-screenshots`
from the repository root.

Placeholder images are checked in under `app/static/images` (editable SVG sources and
served PNGs). `/images/{name}.png` serves only the four named demo assets; no filesystem
paths from a request are opened. The Android examples use their normal HTTP image loader.

The iOS Airbnb and Steam references use copied Relo UI Components with server-owned
brand tokens and application copy. Their session-isolated demo search, quote,
booking, cancellation, cart, and checkout operations live in
`app/demos/services/component_demos.py`. See the [reference guide](../docs/examples/components-reference-apps.md)
for flows, dependency rebuilding, themes, and the production service boundaries.

## Shared commands

```sh
scripts/backend start
scripts/backend status
scripts/backend stop
scripts/backend test -v
```

`RELO_PYTHON` selects an explicit interpreter. Otherwise the helper prefers
`backend/.venv` when installed and uses Python 3.12 from PATH when available.
Tests run without live API calls. `scripts/backend setup` installs optional AI
packages; `scripts/backend evaluate --scenario all` makes live model calls.
The existing `scripts/ios chat-setup` and `chat-eval` aliases remain available.
The assistant uses the Rust CLI verifier by default; [AI setup](../docs/examples/ai-chat.md)
describes alternate engines and required binaries.

Shared service logs are in `artifacts/backend/backend.log`. Persistent assistant
state remains in `artifacts/chat/conversations.sqlite3`; see
[artifact ownership](../docs/development/artifacts.md) before cleaning output.
