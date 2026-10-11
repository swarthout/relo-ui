import UIKit
import ReloUI

@MainActor final class DemoNavigation: RemoteNavigation {
    weak var owner: UIViewController?; let routes: Set<String>; let repository: DemoRepository
    init(owner: UIViewController, routes: Set<String>, repository: DemoRepository) { self.owner = owner; self.routes = routes; self.repository = repository }
    func supports(route: String) -> Bool? { routes.contains(route) }
    func open(_ request: NavigationRequest) async throws {
        guard let owner, routes.contains(request.route) else { throw ReloError(code: "routeUnavailable", message: "Route is not available") }
        let payload = request.payload.object ?? [:]
        let destination: UIViewController
        if request.route == "hotel", let id = payload["id"]?.string { destination = FeatureViewController(screen: "shared-hotel-details?id=\(id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? id)", title: "Hotel details", repository: repository) }
        else if request.route == "product", let id = payload["id"]?.string { destination = FeatureViewController(screen: "ecommerce?id=\(id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? id)", title: "Product", repository: repository) }
        else if request.route == "stay" { let id = payload["id"]?.string ?? "granlibakken"; destination = FeatureViewController(screen: "airbnb-stay?id=\(id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? id)", title: "Stay", repository: repository) }
        else if request.route == "activity" { let id = payload["id"]?.string ?? "rock"; destination = FeatureViewController(screen: "airbnb-activity?id=\(id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? id)", title: "New York · Landmarks", repository: repository) }
        else if request.route == "saved" { destination = FeatureViewController(screen: "airbnb-saved", title: "Wishlists", repository: repository) }
        else if request.route == "explore" { destination = FeatureViewController(screen: "airbnb-explore", title: "Explore", repository: repository) }
        else if request.route == "game" { let id = payload["id"]?.string ?? "forza"; destination = FeatureViewController(screen: "steam-game?id=\(id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? id)", title: "Game", repository: repository) }
        else if request.route == "home" { destination = FeatureViewController(screen: "steam-home", title: "Store", repository: repository) }
        else { let controller = UIAlertController(title: request.route, message: request.payload.description, preferredStyle: .alert); controller.addAction(UIAlertAction(title: "Done", style: .default)); if request.presentation == .modal { owner.present(controller, animated: true); return }; destination = HostDestinationViewController(route: request.route, payload: request.payload) }
        if request.presentation == .modal { owner.present(ExamplesNavigationController(rootViewController: destination, repository: repository), animated: true) } else { guard let navigation = owner.navigationController else { throw ReloError(code: "routeUnavailable", message: "No navigation owner") }; navigation.pushViewController(destination, animated: true) }
    }
    func close() async throws { guard let owner else { throw ReloError(code: "routeUnavailable", message: "No navigation owner") }; if owner.presentingViewController != nil { owner.dismiss(animated: true) } else if owner.navigationController?.topViewController === owner { owner.navigationController?.popViewController(animated: true) } else { throw ReloError(code: "routeUnavailable", message: "Nothing to dismiss") } }
}

final class HostDestinationViewController: UIViewController {
    let route: String, payload: JSONValue
    init(route: String, payload: JSONValue) { self.route = route; self.payload = payload; super.init(nibName: nil, bundle: nil); title = route }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() { super.viewDidLoad(); view.backgroundColor = .systemBackground; let label = UILabel(); label.text = "Host destination: \(route)\n\n\(payload.description)"; label.numberOfLines = 0; label.textAlignment = .center; label.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(label); NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor), label.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor), label.centerYAnchor.constraint(equalTo: view.centerYAnchor)]) }
}

@MainActor final class FeatureModel {
    let screen: String, repository: DemoRepository; var runtime = ReloUI(); weak var owner: FeatureViewController?
    private var loadedSource: String?
    var session: RemoteSession?, navigation: DemoNavigation?, favorites: HostBinding?, polling: Task<Void, Never>?
    init(screen: String, repository: DemoRepository) { self.screen = screen; self.repository = repository }
    func load(owner: FeatureViewController) async throws -> RemoteSession {
        // A failed initial request can be retried. Build a fresh registration facade so
        // retries cannot accumulate duplicate registrations from the failed attempt.
        polling?.cancel(); session?.close(); session = nil; favorites = nil; runtime = ReloUI()
        async let prepared = repository.document("/ui/\(screen)")
        self.owner = owner; let base = screen.split(separator: "?").first.map(String.init) ?? screen
        registerDemoComponents(runtime, screen: base)
        let routes: [String: Set<String>] = ["settings":["privacy"], "social-feed":["profile","comments"], "ecommerce":["cart"], "travel-hotels":["tripSearch","hotelRooms"], "ai-chat":["hotel","product"], "shared-explore":["filters","hotel"], "airbnb-explore":["activity","stay","saved"], "airbnb-stay":[], "airbnb-activity":[], "airbnb-saved":["explore","stay","activity"], "steam-home":["game"], "steam-game":["home","game"]]
        let navigation = DemoNavigation(owner: owner, routes: routes[base] ?? [], repository: repository); self.navigation = navigation; runtime.navigation = navigation
        if base == "shared-explore" || base == "shared-hotel-details" || base.hasPrefix("airbnb-") || base.hasPrefix("steam-") { let state = try await repository.get("/api/host-state"); let binding = HostBinding(state.object?["favorites"] ?? .object([:])); favorites = binding; runtime.binding("favorites", binding); runtime.action("favorites.save") { [weak self] payload in guard let self else { throw CancellationError() }; let result = try await self.repository.post("/api/favorites.save", payload); if let id = result.object?["id"]?.string { var values = binding.value.object ?? [:]; values[id] = result; binding.update(.object(values)) }; if base.hasPrefix("airbnb-"), let session = self.session { try self.apply(try await self.repository.document("/ui/\(self.screen)"), to: session) }; return result } }
        let actions: [String: (String, Bool)] = ["settings.save":("/api/settings.save",false), "feed.like":("/api/feed.like",false), "cart.add":("/api/cart.add",false), "hotels.search":("/api/hotels.search",false), "chat.send":("/api/chat.send",true)]
        for (name, spec) in actions where name.hasPrefix(base == "settings" ? "settings." : base == "social-feed" ? "feed." : base == "ecommerce" ? "cart." : base == "travel-hotels" ? "hotels." : base == "ai-chat" ? "chat." : "none.") {
            runtime.action(name) { [weak self] payload in guard let self else { throw CancellationError() }; let result = try await self.repository.post(spec.0, payload); if spec.1, let data = result.object?["data"]?.object { try self.session?.updateData(data); self.startPolling() }; return result }
        }
        if base.hasPrefix("airbnb-") || base.hasPrefix("steam-") {
            for name in ["snapshot", "search", "quote", "book", "cancel", "cart", "checkout"] {
                runtime.action("demo.\(name)") { [repository] payload in
                    try await repository.post("/api/demo.\(name)", payload)
                }
            }
            runtime.action("demo.refresh") { [weak self] _ in
                guard let self else { throw CancellationError() }
                try await self.refresh()
                return JSONValue.object([:])
            }
        }
        let document = try await prepared; try Task.checkCancellation(); loadedSource = document.source; let session = try runtime.session(document: document); self.session = session
        session.onError = { [weak owner] error in owner?.show(message: error.message) }; session.onEvent = { [weak owner] name, value in owner?.show(message: "\(name): \(value.description)") }
        if base == "ai-chat", session.data["responding"]?.bool == true { startPolling() }
        return session
    }
    func refresh() async throws {
        guard let session, let favorites else { return }
        async let prepared = repository.document("/ui/\(screen)")
        let state = try await repository.get("/api/host-state")
        guard self.session === session, !session.isClosed else { return }
        if let value = state.object?["favorites"] { favorites.update(value) }
        let document = try await prepared
        guard self.session === session, !session.isClosed else { return }
        try apply(document, to: session)
    }
    private func apply(_ document: RemoteDocument, to session: RemoteSession) throws {
        guard self.session === session, !session.isClosed else { return }
        if loadedSource == document.source { try session.updateData(document.data) }
        else { try session.replace(document: document); loadedSource = document.source }
    }
    private func startPolling() { polling?.cancel(); polling = Task { [weak self] in guard let self else { return }; do { while !Task.isCancelled { try await Task.sleep(for: .milliseconds(150)); let snapshot = try await repository.get("/api/chat-state"); guard let data = snapshot.object else { break }; try session?.updateData(data); if data["responding"]?.bool != true { break } } } catch is CancellationError {} catch { owner?.show(message: "Chat stream interrupted") } } }
    func close() { polling?.cancel(); session?.close(); session = nil }
}

@MainActor final class FeatureViewController: UIViewController {
    private var hasAppeared = false
    let model: FeatureModel; var loadTask: Task<Void, Never>?, remote: RemoteViewController?
    init(screen: String, title: String, repository: DemoRepository) {
        model = FeatureModel(screen: screen, repository: repository)
        super.init(nibName: nil, bundle: nil); self.title = title
        if screen.hasPrefix("steam-") { overrideUserInterfaceStyle = .dark }
        else if screen.hasPrefix("airbnb-") { overrideUserInterfaceStyle = .light }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let returning = hasAppeared; hasAppeared = true
        if returning, model.screen.hasPrefix("airbnb-") || model.screen.hasPrefix("steam-") {
            Task { [weak self] in
                do { try await self?.model.refresh() } catch { self?.show(message: String(describing: error)) }
            }
        }
    }
    override func viewDidLoad() { super.viewDidLoad(); view.backgroundColor = .systemBackground; showLoading(); loadTask = Task { do { install(try await model.load(owner: self)) } catch is CancellationError {} catch { if !Task.isCancelled { showFailure(error) } } } }
    private func showLoading() { let progress = UIActivityIndicatorView(style: .large); progress.startAnimating(); progress.tag = 100; progress.center = view.center; progress.autoresizingMask = [.flexibleLeftMargin,.flexibleRightMargin,.flexibleTopMargin,.flexibleBottomMargin]; view.addSubview(progress) }
    private func install(_ session: RemoteSession) { view.viewWithTag(100)?.removeFromSuperview(); let isAirbnb = model.screen.hasPrefix("airbnb-"); let isSteam = model.screen.hasPrefix("steam-"); let theme: RemoteTheme
        theme = RemoteTheme()
        if isSteam || isAirbnb {
            overrideUserInterfaceStyle = isSteam ? .dark : .light
            if let tokens = session.data["theme"]?.object, let documentTheme = try? DocumentTheme().merging(tokens) {
                view.backgroundColor = theme.merging(documentTheme).color("rc-background", traits: traitCollection)
            }
        }
        let remote = RemoteViewController(session: session, sizing: .viewport, theme: theme); self.remote = remote; addChild(remote); view.addSubview(remote.view); remote.view.translatesAutoresizingMaskIntoConstraints = false; NSLayoutConstraint.activate([remote.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor), remote.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor), remote.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), remote.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)]); remote.didMove(toParent: self) }
    private func showFailure(_ error: Error) { view.viewWithTag(100)?.removeFromSuperview(); let button = UIButton(type: .system); button.setTitle("Unable to load\n\(error)\n\nTap to retry", for: .normal); button.titleLabel?.numberOfLines = 0; button.addAction(UIAction { [weak self] _ in guard let self else { return }; self.showLoading(); self.loadTask = Task { do { self.install(try await self.model.load(owner: self)) } catch is CancellationError {} catch { if !Task.isCancelled { self.showFailure(error) } } } }, for: .touchUpInside); button.frame = view.bounds.insetBy(dx: 24, dy: 80); button.autoresizingMask = [.flexibleWidth,.flexibleHeight]; view.addSubview(button) }
    func show(message: String) { guard presentedViewController == nil else { return }; let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert); alert.addAction(UIAlertAction(title: "OK", style: .default)); present(alert, animated: true) }
    override func didMove(toParent parent: UIViewController?) { super.didMove(toParent: parent); if parent == nil { loadTask?.cancel(); model.close() } }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true { loadTask?.cancel(); model.close() }
    }
}
