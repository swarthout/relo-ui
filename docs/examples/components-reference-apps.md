# Airbnb and Steam component references (iOS)

The six reference screens now compose the copied **Relo UI Components** XML
library. Application controls, cards, tabs, galleries, calendars, sheets, and
confirmation content are server-defined. The iOS host registers the Components
package once and provides navigation and business-service transport; it does
not register per-screen rendering components. Photos remain the existing bundled
assets. Shared backend definitions are not duplicated by platform.

Run `scripts/ios launch`, then open Airbnb-style Explore or Steam-style Store in
the examples gallery. `--screen airbnb-explore` and `--screen steam-home` are
also supported launch arguments. Use a stable `--session-id` to retain a demo's
state between launches. State lasts until the backend restarts; each session is
isolated. Booking and checkout simulate completion without contacting providers
or collecting payments.

## Working flows

- **Airbnb:** filter the Explore feed by homes/experiences, search by title or
  destination with a price cap and cancellation filter, open a listing, swipe
  photos, save/remove favorites, share a listing link, choose stay dates or an experience visit date, guests/tickets,
  and room/admission type, review a server-calculated quote, accept terms, and
  confirm. Trips lists reservations and supports cancellation. Wishlists and the
  returning feed refresh from the same session state.
- **Steam:** search the catalog by title/category, browse shelves, swipe media or
  select a thumbnail, save/remove a wishlist entry, add games to a cart, remove
  items, accept terms, and complete a demo purchase. Purchased games appear in
  Library. Wishlist and Library refresh when their tabs are selected and when
  returning from details.

## Copy and composition

`backend/app/ui/components/relo-components/` holds application-owned copies
imported with the Components CLI, including individual Lucide geometry icons.
Brand recipes live in `components/airbnb`, `components/steam`, and
`components/reference` under the backend UI directory. They receive `ui`, content,
and booking/catalog records as explicit props. Screen roots pass `data.*` down;
components do not capture document data implicitly.

`data.json` owns visible app copy, accessible action labels, catalog descriptions,
prices, image URLs, and theme tokens. Backend projections select resource records
and generate date/amount summaries with seed-owned format strings. Identifier,
route, and layout literals in XML are behavior, not display copy. Standard copied
library components retain fallback defaults, with calendar navigation labels
explicitly parameterized for these apps.

After changing a recipe's dependencies, run:

```sh
python3 scripts/sync-reference-components.py
scripts/ios backend-stop
scripts/ios backend-start
```

The dependency script uses the CLI assembler to derive each reference screen's
transitive definitions and updates its explicit catalog entry. The backend remains
self-contained and runs without the registry checkout. The copied library is
editable; do not regenerate the package registry to customize an application.

To remove unused copied definitions, preview and run:

```sh
python3 scripts/prune-reference-components.py --dry-run
python3 scripts/prune-reference-components.py
```

This wrapper calls the Components CLI's `prune` command with all six reference
screens, includes the application recipes for transitive dependency tracing, and
retains exports named by the other examples' catalogs. It lists every deletion
and requires typing `yes`. The copied directory has no CLI lock file, so the
wrapper uses standalone `--path` mode. Themes, licenses, assets, and the native
package remain in place.

## Themes and transparency

`ReferenceTheme` forwards `data.theme` into the generic `Theme` primitive.
Airbnb overrides the `rc-*` semantic colors, radii, and font roles with pink
primary actions, rounded white cards, and dark editorial text. Steam uses a dark
blue palette, square cards, cyan secondary actions, and green price badges.
All custom tokens use the validated `rc-` namespace. Typography uses native system fonts with Dynamic Type scaling. No native brand
color/font dictionaries are required.

Both light and dark variants are explicit in seed data. Airbnb requests a light
host appearance and Steam a dark host appearance to match the supplied references.
Changing a seed's theme changes Components recipes throughout the screen. The
host uses the same validated background token for the safe-area backdrop.

`#RRGGBBAA` tokens such as `rc-photo-button`, `rc-photo-counter`, and `rc-sale-panel`
set background alpha without fading their child icons or labels. Decorative
geometry and layout layers pass through touches to underlying galleries; actual
buttons remain accessible hit targets. Fully transparent tokens can be used for
these same surfaces. Avoid applying `opacity-*` to a whole button when only its
background should be translucent.

## Service boundaries

`backend/app/demos/services/component_demos.py` owns the application effects:

| Action | Input / result |
| --- | --- |
| `demo.search` | Brand, query, category, filters or wishlist/library mode → catalog rows |
| `demo.snapshot` | Current reservations, cart rows, total, revision, and library IDs |
| `demo.quote` | Listing ID, date range, guest count, room → authoritative amount and bound request ID |
| `demo.book` | Matching reviewed inputs, request ID, agreement → retry-safe reservation receipt |
| `demo.cancel` | Session-owned reservation ID → refreshed snapshot |
| `demo.cart` | Catalog ID and add/remove intent → authoritative cart and revision |
| `demo.checkout` | Reviewed cart revision and agreement → retry-safe order and library update |

`demo.refresh` is an iOS host bridge that reloads the current document and shared
favorites. It contains no rendering or pricing logic. Quote/cart revisions prevent
stale confirmations; out-of-order cart snapshots are rejected by revision; currency arithmetic uses integer cents. New sheet invocations
reset their transaction drafts, while changing controlled fields invalidates a
reviewed quote. Expected failures appear in the sheet and mutations disable their
submission while pending. Production integrations should replace in-memory
session storage, authentication, inventory, and payment adapters while preserving
these controlled document/service boundaries.

## Validation

Backend tests cover filters, empty results, isolation, input validation, catalog
price changes, stale quotes/cart revisions, idempotent booking/checkout, and
cancellation. App-copy tests reject literal text in reachable brand recipes.
iOS tests cover document preflight, scoped alpha paint, overlay hit testing,
search submission, media paging, favorites, booking, trips, cart, and library.
Geometry checks at 320, 402, and 768 points verify photo-contained heart/badge
overlays and centered tab icons/labels. UIKit preserves explicit cross-axis
dimensions under stretch, matching Android; tab content centers in the shared
`ui:TabsTrigger` recipe. Photo cards keep their content anchored to the photo's
top edge, so overlay coordinates do not drift with caption height.
A core regression also ensures slow native commit callbacks do not consume the
100 ms active interpreter deadline; preparation/work limits remain enforced.
UI test attachments retain screenshots of the branded screens and confirmations.
Android hosting is intentionally unchanged in this pass; these new business-action
registrations and interactions have been validated on iOS only.
