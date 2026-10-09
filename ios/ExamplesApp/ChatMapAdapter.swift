import UIKit
import MapKit
import ReloUI

@MainActor final class ChatMapAdapter: NSObject, NativeViewAdapter, MKMapViewDelegate {
    typealias Props = ChatMapProps
    let map = MKMapView()
    var view: UIView { map }
    private let emit: (String, JSONValue) -> Void
    private var props: ChatMapProps?

    init(emit: @escaping (String, JSONValue) -> Void) {
        self.emit = emit
        super.init()
        map.delegate = self
        map.showsUserLocation = false
        map.pointOfInterestFilter = .excludingAll
        map.accessibilityIdentifier = "assistant-map"
    }

    static func validate(_ props: ChatMapProps) throws { try ChatMapProps.validate(props) }

    func update(_ next: ChatMapProps) {
        let previous = props
        props = next
        map.accessibilityLabel = next.label ?? "Explore places"
        if previous?.places != next.places {
            map.removeAnnotations(map.annotations)
            map.addAnnotations(next.places.map { PlaceAnnotation($0) })
        }
        if previous == nil || previous?.latitude != next.latitude || previous?.longitude != next.longitude ||
            previous?.latitudeDelta != next.latitudeDelta || previous?.longitudeDelta != next.longitudeDelta {
            map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: next.latitude, longitude: next.longitude),
                                             span: MKCoordinateSpan(latitudeDelta: next.latitudeDelta, longitudeDelta: next.longitudeDelta)), animated: false)
        }
        if previous?.selectedId != next.selectedId || previous == nil {
            for annotation in map.selectedAnnotations { map.deselectAnnotation(annotation, animated: false) }
            if let selected = map.annotations.compactMap({ $0 as? PlaceAnnotation }).first(where: { $0.place.id == next.selectedId }) {
                map.selectAnnotation(selected, animated: false)
            }
        }
    }

    func sizeThatFits(_ proposal: CGSize) -> CGSize? {
        CGSize(width: proposal.width.isFinite && proposal.width < 10_000 ? proposal.width : 320, height: 224)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        guard let pin = annotation as? PlaceAnnotation else { return nil }
        let view = (mapView.dequeueReusableAnnotationView(withIdentifier: "place") as? MKMarkerAnnotationView)
            ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: "place")
        view.annotation = pin
        view.canShowCallout = true
        view.markerTintColor = .systemTeal
        view.accessibilityLabel = pin.place.name
        view.accessibilityHint = pin.place.detail
        return view
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        guard let pin = view.annotation as? PlaceAnnotation, pin.place.id != props?.selectedId else { return }
        emit("select", .object(["id": .string(pin.place.id)]))
    }

    func dismantle() { map.delegate = nil; map.removeAnnotations(map.annotations) }
}

private final class PlaceAnnotation: NSObject, MKAnnotation {
    let place: ChatPlace
    var coordinate: CLLocationCoordinate2D { .init(latitude: place.latitude, longitude: place.longitude) }
    var title: String? { place.name }
    var subtitle: String? { place.detail }
    init(_ place: ChatPlace) { self.place = place }
}
