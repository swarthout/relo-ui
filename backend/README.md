# Relo example backend

The optional [interactive AI chat extension](../docs/ai-chat.md) uses LangGraph,
GPT-6 Luna with low reasoning, SQLite persistence and a real ReloCore UI/script
verifier. Run `scripts/ios chat-setup` to install its dependencies and executable.
The rest of the example server remains usable with the standard library.

Run from any working directory with Python 3.12 or newer:

```bash
python3 /path/to/relo-ui/backend/server.py --host 127.0.0.1 --port 8080
```

The server uses the Python standard library. It can be copied out of this
repository and run independently; it never loads Markdown or imports code from
`examples/`. The Android development wrapper can start it as a persistent local
user service with `scripts/android backend-start`.

## Application structure

```text
server.py                       CLI and server startup
app/
  http.py                       HTTP routes, JSON parsing, ETags, errors
  documents.py                  Screen/component assembly
  store.py                      In-memory persistence and session isolation
  services/
    settings.py                 Save and normalize account settings
    feed.py                     Set desired like state
    cart.py                     Validate and add catalog selections
    hotels.py                   Search and filter hotels
    favorites.py                Shared favorite state
    chat.py                     Accept a message and start the demo response
  data/products/                Additional product records, such as the Daypack
  ui/
    catalog.json                Screen metadata and explicit component dependencies
    screens/<screen>/
      screen.xml                Screen's rendered root
      data.json                 Initial data for the local demo
    components/                 Templates shared across screens
      settings/                 Feature-specific templates
      social-feed/
      ecommerce/
      travel-hotels/
      ai-chat/
```

`data.json` files seed the demo's in-memory store. Service functions own validation
and mutations. Replacing that store with database-backed repositories would not
change the document contract or Android bindings. Demo state is isolated by
`X-Demo-Session` and lasts until the backend process exits.

`catalog.json` selects each screen's reusable XML components explicitly. The
assembler produces a single `<UI>` source containing those definitions and the
screen root. Components have no runtime file imports. Source files keep multiline
handlers readable, even though XML serialization normalizes attribute whitespace
in the HTTP response.

## Endpoints

| Request | Behavior |
| --- | --- |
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

GET responses have ETags and private caching partitioned by demo session. Actions
return JSON results or structured error responses. The original chat stream and
map screen are local demos. The optional AI extension calls OpenAI from the
backend and exposes `/api/assistant/conversations`, `/api/assistant/snapshot`,
`/api/assistant/chrome`, and the `assistant.*` actions documented in the AI guide.

## Changing a screen

1. Edit `app/ui/screens/<screen>/screen.xml` and its seed `data.json`.
2. Put reusable definitions in `app/ui/components/` and list them in the catalog.
3. Add or update the corresponding function in `app/services/` for host actions.
4. Register the action in that Android screen's ViewModel.
5. Restart the backend to reload templates and seed data.

Run the tests from the repository root:

```bash
python3 -m unittest discover -s backend
```

Tests cover HTTP validation/cache behavior, action semantics, session isolation,
resource selection, component assembly, and loading a copied UI tree outside the
repository. The documentation examples and backend-owned files are intentionally
independent; backend changes do not rewrite the reference examples.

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
`app/services/component_demos.py`. See the [reference guide](../docs/components-reference-apps.md)
for flows, dependency rebuilding, themes, and the production service boundaries.
