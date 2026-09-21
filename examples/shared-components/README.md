# Shared components: a small travel app

Two screens reuse the same components, some pure templates and some wrappers around native features. **Python code selects and assembles the templates before delivery**; XML contains no import directives. Each screen’s response contains its complete template dependency graph plus initial data; the SDK still receives the existing `source` + `data` envelope.

Relo specifies the delivered document, not a server import language. This example uses ordinary Python imports and tuples; another server can use its framework’s own partials, includes or module system. The included Python bundler runs today; the Swift bindings target the proposed ReloUI SDK and cannot yet be compiled against it.

## Files and reuse

```text
screens/Explore.xml ─────── HotelCard ── Card, Rating, SaveHotel
         └──────────────── Card          │       └─ favorites.save + host.favorites
                                         └─ NativeRating
screens/HotelDetails.xml ── Card, Rating, SaveHotel, HotelMap ── Map + fit
```

| File | Responsibility |
| --- | --- |
| [Explore.xml](screens/Explore.xml) | Search summary, keyed hotel list, filters navigation |
| [HotelDetails.xml](screens/HotelDetails.xml) | Hotel details and a finite map viewport |
| [Card.xml](components/Card.xml) | Pure styled composition with a caller-owned Slot |
| [Rating.xml](components/Rating.xml) | Native rating decoration plus accessible text |
| [SaveHotel.xml](components/SaveHotel.xml) | Shared behavior, host-owned favorite state, local busy/error state |
| [HotelCard.xml](components/HotelCard.xml) | Composes Card, Rating and SaveHotel without import declarations |
| [components/__init__.py](components/__init__.py) | Python partial groups, including HotelCard’s dependencies |
| [screens/__init__.py](screens/__init__.py) | Python imports and per-screen assembly recipes |
| [HotelMap.xml](components/HotelMap.xml) | Wraps a registered Map and keeps its command ref private |
| [NativeBindings.swift](native/NativeBindings.swift) | Rating adapter, observable favorites binding, service action and router bridge |
| [MapAdapter.swift](native/MapAdapter.swift) | The existing MapKit adapter, including validation and fit |

The server code owns composition. For example, components/__init__.py combines paths using ordinary Python:

```python
card = (HERE / "Card.xml",)
rating = (HERE / "Rating.xml",)
save_hotel = (HERE / "SaveHotel.xml",)
hotel_card = (*card, *rating, *save_hotel, HERE / "HotelCard.xml")
```

screens/__init__.py then imports those groups and selects each page’s files:

```python
from components import card, hotel_card, hotel_map, rating, save_hotel

SCREENS = {
    "Explore": (HERE / "Explore.xml", (*hotel_card, *card)),
    "HotelDetails": (
        HERE / "HotelDetails.xml",
        (*card, *rating, *save_hotel, *hotel_map),
    ),
}
```

The recipe table is a convenience for this example’s command-line entry point, not a Relo manifest. A Python web handler can call `bundle(entry, component_files, source_root)` directly, then serialize `{source, data}` with its existing JSON response helper. Each selected component file is a bare `<Component>` definition; each screen is a bare rendered root such as `<Column>`. A definition file is not independently mountable. The helper also accepts a redundant UI wrapper around a screen root. Mixed definition-and-invocation documents are its output, not its per-file input. Matching component/file names is a readability choice here, not a protocol rule.

Card appears in both HotelCard’s group and Explore’s own selection; the bundler emits it once by canonical path. Different files exporting the same component name fail assembly. Paths stay within this example’s source directory, including symlinks. Files are read in Python selection order, producing deterministic output. The helper neither infers dependencies from XML tag names nor fetches missing files. If a Python recipe omits a required template, SDK preflight rejects the resulting unresolved component; native registrations remain validated there too. Component-instantiation cycles are likewise an SDK validation concern, not an XML import graph.

NativeRating, Map and favorites.save refer to host registrations. Other server frameworks can load, organize and compose templates differently as long as they emit complete, valid documents with unique component names.

## Build and inspect one complete response

With Python 3.10 or newer, from this directory:

```sh
python3 bundle.py Explore --data data/explore.json --out generated/explore.json
python3 bundle.py HotelDetails --data data/hotel-details.json --out generated/hotel-details.json
python3 -m unittest -v test_bundle.py
```

[bundle.py](bundle.py) uses Python’s standard library. The generated [Explore response](generated/explore.json) contains four definitions and one rendered root; the [details response](generated/hotel-details.json) also contains four. Both use `<UI>` to contain those definitions followed by exactly one rendered root. With no selected definitions, the bundler emits the rendered root without UI. Neither response contains server source paths or template-fetch instructions. JSON serialization escapes the source safely.

The build emits a small `.origins.json` sidecar for review, mapping component names to source files. It is not sent to the client and is not a full source map. A production tool must preserve file/attribute offsets for diagnostics; this demonstration does not claim that implementation.

Build each source graph once per application release. At request time, combine its compiled source with host-authorized data using the server’s ordinary JSON serializer. The Python command combines both only to make the sample response easy to inspect. Keep source output deterministic so a data-only change does not change the source hash.

## Native setup and shared state

The host registers the native capabilities once while configuring a runtime, then creates a session for each destination:

```swift
// service, store and navigator are the host's existing per-account integrations.
let runtime = makeTravelRuntime(service: service, store: store, navigator: navigator)
let explore = try runtime.session(document: RemoteDocument.decode(exploreResponse))
let details = try runtime.session(document: RemoteDocument.decode(detailsResponse))
// Mount each session in its own viewport. Close it when that destination ends.
```

The typed action takes `{id, saved}` and returns `{id, saved, label}`. NativeBindings.swift includes the ordinary Swift types, service interface and concrete binding code. Supply a FavoritesService implementation that uses existing authentication/transport and maps failures to safe errors. TravelNavigation forwards hotel/filters requests to the existing coordinator through closures; capture presentation owners weakly and reject unavailable destinations. The hotel route loads the appropriate details response, not a component file.

**Shared definition does not mean shared instance state.** Each SaveHotel owns its own saving/error values. Both screens observe `host.favorites`, a read-only record keyed by hotel ID. The action updates the host store before returning; every retained session receives the update. Initial document props supply the fallback for IDs the store has not loaded yet. Do not re-seed an existing store with older cached document data. Clear the account store and close sessions on logout.

The example makes the bind subscription shape concrete: `subscribe` receives a typed listener and returns an idempotent cancellation closure. It replays current state on the main actor, avoiding a gap between initial read and subscription. This is a proposed clarification to the existing bind API, not a new observable-store framework.

Favorites can change while the other screen is covered; the same retained Explore session reflects the change on return. A button’s busy state prevents duplicate work only in that instance. Concurrent writes from multiple surfaces still need host-service ordering, and updates from other devices need ordinary store synchronization. Sharing component files does not provide a global state manager.

HotelCard forwards SaveHotel’s changed event explicitly as favoriteChanged. Slot content evaluates in HotelCard’s scope even inside Card. HotelMap’s `refs.location` is private to HotelMap; callers cannot reach through it. Native objects remain attachment-owned. On Android, register equivalent NativeRating/Map adapters and the same action/binding names; the checked-in native implementation is UIKit/MapKit, not an Android SDK implementation.

## Delivery and caching

The selected initial behavior is a self-contained first response, standard conditional HTTP requests, and host-owned data updates. A personalized response can use `Cache-Control: private, no-cache`; that permits storage but requires revalidation before reuse. A matching If-None-Match can produce 304 with no body. The client uses its stored complete response. `Vary` identifies representation-selecting headers; account cache isolation remains necessary. Use no-store where persistence is inappropriate. [HTTP caching](https://www.rfc-editor.org/rfc/rfc9111.html)

```http
GET /ui/travel/explore HTTP/1.1
Accept: application/json
Accept-Language: en
If-None-Match: W/"representation-abc"
```

```http
HTTP/1.1 304 Not Modified
ETag: W/"representation-abc"
Cache-Control: private, no-cache
Vary: Accept-Language, Accept-Encoding
```

On the initial request, omit If-None-Match and receive 200 with the complete JSON envelope and matching cache headers. The validator covers **source and data together**. Changed initial data therefore requires a new complete 200 response; a source-only ETag would incorrectly reuse old personalized data. Compression uses ordinary Content-Encoding negotiation; let server middleware handle validators for encoded variants and correct conditional-header parsing. [HTTP validators and representations](https://www.rfc-editor.org/rfc/rfc9110.html)

Keep compiled source/plan reuse separate from HTTP caching. The host may reuse immutable parsed syntax by source hash, but validation depends on the session’s registrations and theme, and state never belongs in that cache. A content hash is not a component reset key. After loading a response, the host compares source/format: unchanged source allows updateData on a retained session; changed source uses replace after preparation. A 304 on an active session need not perform a redundant update.

For live prices, favorites and search results, existing services update host bindings or call `session.updateData` with the complete new root data record. That API replaces data; it is not a JSON Patch operation. No periodic re-download of templates is required just to update data.

Normal HTTP caching does **not** deduplicate Card between the Explore and details response URLs, nor reuse a substring of a changed response. The selected baseline accepts that tradeoff. If measurement later justifies it, the conventional alternative is one immutable, fingerprinted template-bundle URL plus a separate data request. That adds a cold-start fetch; custom per-component cache manifests, multipart diffs and client module resolvers are deliberately outside this example.

## Issues and decisions exposed by this example

| Area | Recommendation / remaining decision |
| --- | --- |
| Runtime format | Keep format 1 unchanged. Templates contain no import directive; Python assembles ordinary definitions and a root. |
| Names and dependency resolution | Python owns filenames, imports and grouping; delivered component names remain unique. SDK preflight detects missing references; there is no cross-language server module convention. |
| Native compatibility | Validate against the installed runtime after loading cached or fresh responses. Explore needs NativeRating/favorites but not Map; details needs Map. Server-side assembly does not ship native bindings or satisfy unavailable actions. |
| Shared state | Use the existing host store/bind API. Local draft/busy state stays per instance; host services own concurrency across screens. |
| Source diagnostics | Component origins are demonstrated; exact source spans still need a production source-map design that does not bloat ordinary responses. Recommend release-scoped sidecars for tooling. |
| Client-bundled templates | Avoid implicit document-versus-installed override precedence. Self-contained responses include all remote template definitions; reserve native registrations for native names. The runtime’s earlier promise of registered bundled template definitions still needs a concrete API and collision policy. |
| Server integration | Use each framework’s idiomatic partials/includes or ordinary language modules. The Python helper demonstrates assembly; publishing a universal Relo importer is not required. |
| Bundle boundaries | Bundle a destination’s explicit dependency graph initially, not the entire application. Larger prefetched flows remain a host optimization. Shared files save authoring effort without forcing a global app bundle. |

Resolved choices (framework-owned template composition, complete first response, ETags and host updates) are incorporated into the main design. Open diagnostic and client-bundled template questions are recorded in its Section 21. The bundler checks assembly, not the full Relo expression language or native registry; an SDK preflight/compiler remains required before release.
