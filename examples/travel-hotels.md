# Hotel search and booking handoff

A destination search with a breakfast filter, virtualized results, expandable amenities and a native booking flow. Dates are supplied by the host’s trip picker; the template handles browsing and presentation state.

## Data

```json
{
  "destination": "Lisbon",
  "trip": {"checkIn": "2026-10-16", "checkOut": "2026-10-19", "guests": 2, "label": "Oct 16–19 · 2 guests"},
  "hotels": [
    {"id": "hotel-1", "name": "Garden House", "priceLabel": "€145 per night", "summary": "Quiet courtyard · Near the old town", "amenities": ["Breakfast available", "Free Wi-Fi", "Late check-in"]},
    {"id": "hotel-2", "name": "Riverside Rooms", "priceLabel": "€172 per night", "summary": "River views · Walkable location", "amenities": ["Breakfast included", "Free Wi-Fi"]}
  ]
}
```

## Template

```xml
<UI>
  <Component name="HotelCard" props="hotel">
    <Column state="{expanded: false}" class="p-4 gap-2 bg-surface rounded-card">
      <Text bind-text="props.hotel.name" class="font-headline text-primary" />
      <Text bind-text="props.hotel.summary" class="font-body text-secondary" />
      <Text bind-text="props.hotel.priceLabel" class="font-body text-primary" />
      <Button title="Show / hide amenities" class="button-plain"
              on-press="toggle expanded" />
      <Column show="expanded" class="gap-1">
        <For each="amenity" in="props.hotel.amenities" key="amenity">
          <Text bind-text="amenity" class="font-caption text-secondary" />
        </For>
      </Column>
      <Button title="Choose a room" class="button-prominent"
              on-press="emit selected with {hotelId: props.hotel.id}" />
    </Column>
  </Component>

  <Column state="{destination: data.destination, breakfast: false,
                  hotels: data.hotels, searching: false, error: null}"
          class="fill gap-3 p-4 bg-background">
    <Text text="Find your stay" class="font-title text-primary" />
    <Text bind-text="data.trip.label" class="font-body text-secondary" />
    <TextField label="Destination" model="destination" bind-enabled="not searching" />
    <Toggle label="Breakfast included only" model="breakfast" bind-enabled="not searching" />
    <Button title="Search hotels" class="button-prominent"
            bind-enabled="not searching and destination != ''" on-press.busy="searching"
            on-press="
              let query be {destination: destination, breakfast: breakfast, trip: data.trip};
              set error to null;
              try
                call hotels.search with query into result;
                set hotels to result.hotels
              catch failure
                set error to failure.message
              end
            " />
    <Button title="Change dates or guests" class="button-plain"
            bind-enabled="not searching"
            on-press="navigate 'tripSearch' with {trip: data.trip}" />
    <Progress show="searching" label="Searching hotels" />
    <Text if="error != null" bind-text="error" class="font-body text-danger" />
    <List bind-items="hotels" class="flex-1">
      <Item name="hotel" key="hotel.id">
        <HotelCard bind-hotel="hotel"
                   on-selected="navigate 'hotelRooms' with {hotelId: event.hotelId, trip: data.trip}" />
      </Item>
      <Empty>
        <Text text="No stays found. Try another destination or filter."
              class="font-body text-secondary" />
      </Empty>
    </List>
  </Column>
</UI>
```

## Host integration

| Integration | Example values |
| --- | --- |
| `hotels.search` | Input `{destination: "Lisbon", breakfast: true, trip: ...}` → output `{hotels: [...]}` using the same hotel fields as initial data |
| `hotelRooms` route | `{hotelId: "hotel-1", trip: ...}`; recheck rates and availability in the existing room/booking flow |
| `tripSearch` route | `{trip: ...}`; open the app’s date/guest picker |

Amenities must be unique within a card because their strings are the repetition keys. A failed search keeps the last successful results; only pressing Search applies edited destination/filter values. Hotel IDs preserve expansion state across searches while those hotels remain in the list.

When the host commits a different trip, replace this destination’s document using `session.replace(document:)` with fresh data so local results and search inputs reset together. Do not update only the trip dates while retaining results quoted for the previous trip. Booking confirmation and payment remain native, host-authorized operations.
