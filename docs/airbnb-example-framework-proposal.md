# Framework changes exposed by the Airbnb-style example

Both changes were approved and implemented on 6 October 2026.

The initial iOS example used native `PhotoCarousel` and `BookingBar` views.
They have since been replaced by server-defined components using `Icon`,
`Pressable`, and controlled horizontal paging. Feed, details, navigation scripts,
and backend state remain in Relo documents.

## Paged horizontal Scroll

`Scroll axis="horizontal"` now supports an optional `paging`
boolean to horizontal `Scroll` and a `pageChange` event with payload
`{index: number, count: number}`. The default remains the current free scroll.
Reject `paging="true"` on vertical Scroll during preflight. Keep the page
index in the renderer rather than document state, while the event lets a
document display a counter. Existing Scroll documents retain their behavior.

```xml
<Scroll axis="horizontal" paging="true" on-pageChange="set page to event.index">
  <Row class="w-200">
    <Image source="..." class="w-100 h-80" />
    <Image source="..." class="w-100 h-80" />
  </Row>
</Scroll>
```

The protocol contract, Android View renderer, UIKit renderer, and shared fixture
are implemented. Renderer tests cover snapping, settled events, and accessibility
paging actions. Both renderers preserve the selected page when viewport width
changes. The content width must be authored to provide full-width pages.

## Renderer investigation: composed booking action

In the first iOS document, a `Row` containing price text and a
`Button class="button-prominent rounded-full"` produced a visible price and a
hittable `Choose room` button, but the button's label and pink background were
absent in simulator screenshots. The example now uses a registered booking bar.
A focused UIKit regression found that the custom layout measured buttons below
their 48-point minimum touch height even though Auto Layout had a height
constraint on the inner UIButton. UIKit now includes that minimum in its own
measurement, and the regression checks size, position, and accent background.
The example now uses a server-defined booking bar; the renderer fix remains covered by its regression test.
