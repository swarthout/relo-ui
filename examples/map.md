# Native map with recentering

A viewport-sized map with a local `ref` command. The host controls the map implementation; the document only sets its region and requests a supported operation.

## Data

```json
{"latitude": 37.7749, "longitude": -122.4194}
```

## Template

```xml
<Overlay class="fill">
  <Map ref="map" bind-latitude="data.latitude" bind-longitude="data.longitude"
       latitudeDelta="0.1" longitudeDelta="0.1" class="fill" />
  <Button title="Recenter"
          on-press="call refs.map.fit with {latitude: data.latitude, longitude: data.longitude, span: 0.1}" />
</Overlay>
```

## UIKit registration

Extracted from the design’s MapKit adapter. Register it before creating a session, then mount the document with viewport sizing.

```swift
import MapKit
import ReloUI

struct MapProps: Codable {
    let latitude: Double
    let longitude: Double
    let latitudeDelta: Double
    let longitudeDelta: Double
}
struct FitMapInput: Codable {
    let latitude: Double
    let longitude: Double
    let span: Double
}

@MainActor
final class MapAdapter: NativeViewAdapter {
    typealias Props = MapProps
    let view = MKMapView()
    private var lastProps: MapProps?

    static func validate(_ props: MapProps) throws {
        guard (-90...90).contains(props.latitude),
              (-180...180).contains(props.longitude),
              props.latitudeDelta > 0, props.latitudeDelta <= 180,
              props.longitudeDelta > 0, props.longitudeDelta <= 360 else {
            throw ActionError(code: "invalidArguments", message: "Invalid map region.")
        }
    }

    func update(_ props: MapProps) {
        // Implement Equatable or compare fields; unrelated renders must not reset pans.
        if let old = lastProps,
           old.latitude == props.latitude, old.longitude == props.longitude,
           old.latitudeDelta == props.latitudeDelta,
           old.longitudeDelta == props.longitudeDelta { return }
        lastProps = props
        view.setRegion(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: props.latitude, longitude: props.longitude),
            span: MKCoordinateSpan(latitudeDelta: props.latitudeDelta,
                                   longitudeDelta: props.longitudeDelta)
        ), animated: false)
    }

    func fit(_ input: FitMapInput) throws {
        guard (-90...90).contains(input.latitude),
              (-180...180).contains(input.longitude),
              input.span > 0, input.span <= 180 else {
            throw ActionError(code: "invalidArguments", message: "Invalid map region.")
        }
        view.setRegion(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: input.latitude, longitude: input.longitude),
            span: MKCoordinateSpan(latitudeDelta: input.span, longitudeDelta: input.span)
        ), animated: true)
    }

    func dismantle() { view.delegate = nil }
}

// During runtime setup; adapter and Props types are inferred from the factory.
let runtime = ReloUI()
let map = runtime.component("Map") {
    MapAdapter()
}
map.command("fit") { (adapter: MapAdapter, input: FitMapInput) in
    try adapter.fit(input)
}
```

The SDK validates all candidate props before calling nonthrowing update. Unrelated updates do not reset user pans. `fit` finishes when the map accepts the request, not when animation completes; unchanged region props do not immediately undo it. The command may throw and is reported through the session’s error callback when uncaught.

On Android, register a host-selected map View under the same `Map` name with the same props and `fit` command. That adapter, its map provider dependency and any credentials remain host-owned; this MapKit implementation itself is Apple-only. A missing Map registration fails preflight.
