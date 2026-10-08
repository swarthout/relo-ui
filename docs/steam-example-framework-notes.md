# Steam example

The iOS example now uses Relo UI Components for all chrome and content. The
previous native `SteamChrome` registration is no longer used. See
[the component reference guide](components-reference-apps.md) for the working
store/search/wishlist/cart/checkout/library flows and server-owned theme setup.

Media uses the Components carousel with viewport-sized items and controlled
thumbnail selection. Translucent sale panels and price backgrounds are scoped
RGBA tokens. Application data supplies all displayed catalog and UI copy.
