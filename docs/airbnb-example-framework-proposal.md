# Airbnb example

The iOS example now uses Relo UI Components for controls, cards, tabs, media,
calendar, and sheets. See [the component reference guide](components-reference-apps.md)
for search/filtering, wishlists, date/guest selection, booking, trips, and themes.

The composition stress test exposed decorative overlays intercepting carousel
swipes. UIKit now passes touches through decorative nodes while retaining
interactive descendants. A focused hit-testing regression covers both behaviors.
Viewport-sized carousel items replace device-width literals in the hero gallery.
