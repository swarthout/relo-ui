import UIKit
import ReloUI

@MainActor final class AssistantViewController: UIViewController, UIScrollViewDelegate {
    let model: AssistantModel
    // Optional host telemetry; no timing/debug content enters the transcript.
    var onRendered: (([String], Double, Date) -> Void)?
    private let scroll = UIScrollView()
    private let transcript = UIStackView()
    private let composerContainer = UIView()
    private var composer: RemoteViewController?
    private var messageViews: [String: UIStackView] = [:]
    private var contentControllers: [RemoteViewController] = []
    private var renderedChat: String?
    private var loadTask: Task<Void, Never>?
    private let initialConversation: String?
    private let fixture: String?
    private let progress = UIActivityIndicatorView(style: .medium)
    private var statusRows: [String: UIView] = [:]
    private var welcome: RemoteViewController?
    private var errorBanner: UIButton?

    init(repository: DemoRepository, identity: String, conversation: String? = nil, fixture: String? = nil) {
        model = AssistantModel(repository: repository, identity: identity)
        initialConversation = conversation; self.fixture = fixture
        super.init(nibName: nil, bundle: nil)
        title = "Relo"
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        scroll.delegate = self; scroll.keyboardDismissMode = .interactive
        scroll.alwaysBounceVertical = true; scroll.accessibilityIdentifier = "assistant-transcript"
        transcript.axis = .vertical; transcript.spacing = 20; transcript.alignment = .fill
        for child in [scroll, composerContainer] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        transcript.translatesAutoresizingMaskIntoConstraints = false; scroll.addSubview(transcript)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: composerContainer.topAnchor),
            composerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor), composerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composerContainer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            transcript.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            transcript.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            transcript.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            transcript.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            transcript.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        progress.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(progress)
        NSLayoutConstraint.activate([progress.centerXAnchor.constraint(equalTo: view.centerXAnchor), progress.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Chats", style: .plain, target: self, action: #selector(showChats))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "New chat", style: .plain, target: self, action: #selector(newChat))
        model.onChange = { [weak self] in self?.render() }
        model.onError = { [weak self] message in self?.showError(message) }
        load()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    private func load() {
        progress.startAnimating()
        errorBanner?.removeFromSuperview(); errorBanner = nil
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await model.load(conversationID: initialConversation, fixture: fixture)
                guard !Task.isCancelled, let session = model.chromeSession else { return }
                let controller = RemoteViewController(session: session, sizing: .content)
                composer = controller
                embed(controller, into: composerContainer)
                controller.view.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    controller.view.topAnchor.constraint(equalTo: composerContainer.topAnchor), controller.view.bottomAnchor.constraint(equalTo: composerContainer.bottomAnchor),
                    controller.view.leadingAnchor.constraint(equalTo: composerContainer.leadingAnchor), controller.view.trailingAnchor.constraint(equalTo: composerContainer.trailingAnchor)
                ])
                progress.stopAnimating(); render()
            } catch is CancellationError {} catch {
                progress.stopAnimating(); showError(String(describing: error))
            }
        }
    }

    private func embed(_ controller: RemoteViewController, into container: UIView) {
        addChild(controller); container.addSubview(controller.view); controller.didMove(toParent: self)
        controller.view.setContentHuggingPriority(.required, for: .vertical)
        controller.view.setContentCompressionResistancePriority(.required, for: .vertical)
    }

    private func append(_ session: RemoteSession, to stack: UIStackView, owned: Bool = false) -> RemoteViewController {
        let controller = RemoteViewController(session: session, sizing: .content)
        addChild(controller); stack.addArrangedSubview(controller.view); controller.didMove(toParent: self)
        controller.view.setContentHuggingPriority(.required, for: .vertical)
        controller.view.setContentCompressionResistancePriority(.required, for: .vertical)
        contentControllers.append(controller)
        if owned { transientSessions.append(session) }
        return controller
    }
    private var transientSessions: [RemoteSession] = []

    private func clearTranscript() {
        for controller in contentControllers {
            controller.willMove(toParent: nil); controller.detach(); controller.view.removeFromSuperview(); controller.removeFromParent()
        }
        contentControllers.removeAll()
        transientSessions.forEach { $0.close() }; transientSessions.removeAll()
        transcript.arrangedSubviews.forEach { transcript.removeArrangedSubview($0); $0.removeFromSuperview() }
        messageViews.removeAll(); statusRows.removeAll(); welcome = nil
    }

    private func render() {
        guard model.chromeSession != nil else { return }
        let started = ProcessInfo.processInfo.systemUptime
        var appended: [String] = []
        let atEnd = scroll.contentSize.height - scroll.bounds.height - scroll.contentOffset.y < 100
        let oldCount = messageViews.count
        if renderedChat != model.conversationID {
            clearTranscript(); renderedChat = model.conversationID
        }
        if model.messages.isEmpty, welcome == nil {
            do { welcome = append(try model.welcomeSession(), to: transcript, owned: true) } catch { showError(String(describing: error)) }
        } else if !model.messages.isEmpty, let welcome {
            transcript.removeArrangedSubview(welcome.view); welcome.view.removeFromSuperview()
            self.welcome = nil
        }
        for message in model.messages {
            guard let id = message["id"]?.string else { continue }
            let status = message["status"]?.string ?? "complete"
            let stack: UIStackView
            if let existing = messageViews[id] { stack = existing }
            else {
                stack = UIStackView(); stack.axis = .vertical; stack.spacing = 12; stack.alignment = .fill
                stack.accessibilityIdentifier = "message-" + id
                transcript.addArrangedSubview(stack); messageViews[id] = stack
            }
            if status == "pending" {
                if !(statusRows[id] is UIActivityIndicatorView) {
                    if let previous = statusRows.removeValue(forKey: id) { stack.removeArrangedSubview(previous); previous.removeFromSuperview() }
                    let row = UIActivityIndicatorView(style: .medium); row.startAnimating(); row.accessibilityLabel = "Relo is responding"
                    row.heightAnchor.constraint(equalToConstant: 44).isActive = true; stack.addArrangedSubview(row); statusRows[id] = row
                }
                continue
            }
            if status == "failed" {
                if statusRows[id] is UIButton { continue }
                statusRows[id]?.removeFromSuperview()
                let button = UIButton(type: .system)
                button.setTitle((message["error"]?.string ?? "Response interrupted") + "\nTap to retry", for: .normal)
                button.titleLabel?.numberOfLines = 0; button.titleLabel?.font = .preferredFont(forTextStyle: .callout)
                button.accessibilityIdentifier = "assistant-retry"
                button.addAction(UIAction { [weak self] _ in self?.run { try await self?.model.retry(id) } }, for: .touchUpInside)
                stack.addArrangedSubview(button); statusRows[id] = button
                continue
            }
            if let statusRow = statusRows.removeValue(forKey: id) { stack.removeArrangedSubview(statusRow); statusRow.removeFromSuperview() }
            if !stack.arrangedSubviews.isEmpty { continue }
            do {
                let role = message["role"]?.string == "user" ? "You" : "Relo"
                let text = message["text"]?.string ?? ""
                if !text.isEmpty { _ = append(try model.textSession(role: role, text: text), to: stack, owned: true) }
                if message["document"]?.object != nil { _ = append(try model.cardSession(for: message), to: stack) }
                appended.append(id)
            } catch { showError("This response couldn't be displayed: " + String(describing: error)) }
        }
        title = fixture == nil ? "Relo" : "Relo · UI test fixture"
        view.setNeedsLayout(); view.layoutIfNeeded()
        if atEnd || oldCount < messageViews.count { scrollToEnd() }
        if !appended.isEmpty { onRendered?(appended, (ProcessInfo.processInfo.systemUptime - started) * 1000, Date()) }
    }

    private func scrollToEnd() {
        view.layoutIfNeeded()
        scroll.setContentOffset(CGPoint(x: 0, y: max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)), animated: false)
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        Task { [weak self] in do { try await operation() } catch is CancellationError {} catch { self?.showError(String(describing: error)) } }
    }

    private func showError(_ message: String) {
        errorBanner?.removeFromSuperview()
        let button = UIButton(type: .system)
        button.setTitle(message + "\nTap to reconnect", for: .normal)
        button.titleLabel?.numberOfLines = 0; button.titleLabel?.font = .preferredFont(forTextStyle: .callout)
        button.backgroundColor = .secondarySystemBackground
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if composer == nil { load() }
            else { run { [weak self] in try await self?.model.reconnect(); self?.errorBanner?.removeFromSuperview(); self?.errorBanner = nil } }
        }, for: .touchUpInside)
        transcript.insertArrangedSubview(button, at: 0); errorBanner = button
    }

    @objc private func newChat() { run { [weak self] in try await self?.model.newChat() } }

    @objc private func showChats() {
        run { [weak self] in
            guard let self else { return }
            let chats = try await model.listChats()
            let picker = ChatHistoryViewController(chats: chats) { [weak self] id in
                self?.dismiss(animated: true)
                self?.run { try await self?.model.open(id) }
            }
            present(ExamplesNavigationController(rootViewController: picker, repository: model.repository), animated: true)
        }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { loadTask?.cancel(); clearTranscript(); composer?.detach(); model.close() }
    }
}

@MainActor private final class ChatHistoryViewController: UITableViewController {
    let chats: [JSONRecord]
    let selected: (String) -> Void
    init(chats: [JSONRecord], selected: @escaping (String) -> Void) {
        self.chats = chats; self.selected = selected
        super.init(style: .insetGrouped); title = "Your chats"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Done", style: .done, target: self, action: #selector(done))
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "chat")
    }
    @objc private func done() { dismiss(animated: true) }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { chats.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "chat", for: indexPath)
        var content = cell.defaultContentConfiguration(); content.text = chats[indexPath.row]["title"]?.string
        cell.contentConfiguration = content; cell.accessoryType = .disclosureIndicator
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if let id = chats[indexPath.row]["id"]?.string { selected(id) }
    }
}
