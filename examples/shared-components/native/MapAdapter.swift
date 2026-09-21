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

