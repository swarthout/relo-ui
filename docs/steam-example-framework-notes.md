# Steam-style example: composition outcome

The Steam storefront and game detail now deliver sale banners, game shelves,
the still-image media gallery, and the purchase panel as server-defined Relo
components. UIKit and Android share the `Icon` and `Pressable` primitives,
controlled paged `Scroll`, semantic success and warning colors, and struck-through
text. The iOS host retains `SteamChrome` for store navigation and account controls.

The thumbnail gallery exposed a ref-scope boundary: a repeated item cannot call
a ref outside its repetition. A controlled `page` prop on paged `Scroll` lets the
thumbnail set component state, while `pageChange` keeps that state synchronized
with swipes. The same contract is exercised by a shared fixture.

The document color vocabulary now includes `success`, `on-success`, and
`warning`. Arbitrary host-defined color token registration remains a separate
possible extension; these examples do not require it.
