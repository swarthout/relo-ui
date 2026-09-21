// Proposed ReloUI APIs; UIKit/Foundation APIs are real. Requires the future SDK.
import Foundation
import UIKit
import ReloUI

struct RatingProps: Decodable {
    let value: Double
    let label: String
}

@MainActor
final class NativeRatingAdapter: NativeViewAdapter {
    typealias Props = RatingProps
    let view = UILabel()

    static func validate(_ props: RatingProps) throws {
        guard props.value.isFinite, (0...5).contains(props.value) else {
            throw ActionError(code: "invalidArguments", message: "Invalid rating.")
        }
    }

    func update(_ props: RatingProps) {
        // The exact fractional rating appears in the adjacent template Text.
        let full = Int(props.value.rounded(.down))
        view.text = String(repeating: "★", count: full) + String(repeating: "☆", count: 5 - full)
        view.font = UIFont.preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        // Rating.xml provides the exact accessible label; avoid reading it twice.
        view.isAccessibilityElement = false
    }
}

struct FavoriteState: Codable, Sendable {
    let saved: Bool
    let label: String
}
struct SetFavoriteInput: Codable, Sendable {
    let id: String
    let saved: Bool
}
struct FavoriteResult: Codable, Sendable {
    let id: String
    let saved: Bool
    let label: String
}
protocol FavoritesService: Sendable {
    // Existing host service authorizes, persists and serializes writes per hotel.
    // Returns the authoritative saved state and localized label.
    func set(_ input: SetFavoriteInput) async throws -> FavoriteResult
}

@MainActor
final class FavoritesStore {
    private(set) var values: [String: FavoriteState] = [:]
    private var listeners: [UUID: ([String: FavoriteState]) -> Void] = [:]

    func apply(_ result: FavoriteResult) {
        values[result.id] = FavoriteState(saved: result.saved, label: result.label)
        for receive in Array(listeners.values) { receive(values) }
    }

    // Proposed bind subscription convention: return an idempotent cancellation closure.
    func observe(_ receive: @escaping ([String: FavoriteState]) -> Void) -> @MainActor () -> Void {
        let id = UUID()
        listeners[id] = receive
        receive(values) // Replay current state; no read/subscribe gap on MainActor.
        return { [weak self] in self?.listeners.removeValue(forKey: id) }
    }
}

@MainActor
func makeTravelRuntime(
    service: any FavoritesService,
    store: FavoritesStore,
    navigator: any RemoteNavigation
) -> ReloUI {
    let runtime = ReloUI()
    runtime.navigation = navigator
    runtime.component("NativeRating") { NativeRatingAdapter() }
    let map = runtime.component("Map") { MapAdapter() }
    map.command("fit") { (adapter: MapAdapter, input: FitMapInput) in
        try adapter.fit(input)
    }
    runtime.bind("favorites", read: { store.values }, subscribe: { receive in
        store.observe(receive)
    })
    runtime.action("favorites.save") { (input: SetFavoriteInput) async throws -> FavoriteResult in
        try Task.checkCancellation()
        let result = try await service.set(input)
        // The service may have committed despite surface cancellation. Keep the
        // host store coherent; the runtime still rejects a stale UI continuation.
        store.apply(result)
        try Task.checkCancellation()
        return result
    }
    return runtime
}

@MainActor
final class TravelNavigation: RemoteNavigation {
    private let openRoute: @MainActor (NavigationRequest) async throws -> Void
    private let closeDestination: @MainActor () async throws -> Void

    init(
        open: @escaping @MainActor (NavigationRequest) async throws -> Void,
        close: @escaping @MainActor () async throws -> Void
    ) {
        openRoute = open
        closeDestination = close
    }

    func supports(route: String) -> Bool? { ["hotel", "filters"].contains(route) }

    func open(_ request: NavigationRequest) async throws {
        guard supports(route: request.route) == true else {
            throw ActionError(code: "routeUnavailable", message: "Unknown destination.")
        }
        try await openRoute(request)
    }

    func close() async throws { try await closeDestination() }
}
