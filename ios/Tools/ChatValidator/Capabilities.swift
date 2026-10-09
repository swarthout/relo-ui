import Foundation
import ReloCore

// Shared by the headless verifier and the example app's MapKit adapter.
struct ChatPlace: Decodable, Equatable, Sendable {
    let id: String
    let name: String
    let latitude: Double
    let longitude: Double
    let detail: String?
}

struct ChatMapProps: Decodable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let latitudeDelta: Double
    let longitudeDelta: Double
    let places: [ChatPlace]
    let selectedId: String?
    let label: String?

    static func validate(_ value: ChatMapProps) throws {
        func coordinate(_ latitude: Double, _ longitude: Double) -> Bool {
            latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
        }
        guard coordinate(value.latitude, value.longitude), value.latitudeDelta.isFinite,
              value.longitudeDelta.isFinite, (0.001...180).contains(value.latitudeDelta),
              (0.001...360).contains(value.longitudeDelta), value.places.count <= 30,
              Set(value.places.map(\.id)).count == value.places.count,
              value.places.allSatisfy({ !$0.id.isEmpty && !$0.name.isEmpty && coordinate($0.latitude, $0.longitude) }),
              value.selectedId == nil || value.places.contains(where: { $0.id == value.selectedId }) else {
            throw ReloError(code: "invalidArguments", message: "Map requires bounded coordinates, spans, unique places and a valid selectedId")
        }
    }
}

enum ChatCapabilities {
    static let actions = ["assistant.followup", "assistant.save", "assistant.cart", "assistant.checkout", "assistant.list"]
}
