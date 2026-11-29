---
name: relo-maps
description: Compose photo-led restaurant and travel discovery with an interactive native map and persistent selections.
---

lookup_places(city,kind) returns fictional San Francisco/Lisbon records including
image/imageLabel/summary/priceLabel. Use these placeholder photos in place cards.
No live search: an unavailable city needs an honest answer, not fabricated results.

Use ui:ResponseHeader, a Map, then 2–3 photo options or compact photo/text rows.
Keep the map outside an enclosing padded card; give it h-56 rounded-xl. A selected
place's details can appear inline or in one card. Avoid repeated big 'Explore'
buttons under every detail. A photo/short choice action should do useful work.

Map props: numeric latitude/longitude, latitudeDelta (0.001–180), longitudeDelta
(0.001–360), places (<=30 records with unique id/name/latitude/longitude, optional
detail), selectedId (existing ID or null), label. Bind nonstring values.
select emits {id}; set app.selectedId to event.id; call assistant.save with
{value:app}. Option buttons should set the same ID. MapKit pans/zooms itself;
no location permission, navigation route or directions command is exposed.
Places is an array: never index it with a string selectedId. Render details inside
a For with a Text if="item.id == app.selectedId" bind-text="item.detail", or
save the selected name/detail as explicit app fields. Array indexes are numeric.

Test a known pin with its map label, event:'select', payload:{id:'known-id'},
assertAction:'assistant.save'. A visible selected name is another useful assertion;
do not guess the concatenation/format of place detail strings in assertions.
