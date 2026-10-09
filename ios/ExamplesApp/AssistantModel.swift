import Foundation
import ReloUI
import ReloUIComponents

@MainActor final class AssistantModel {
    let repository: DemoRepository
    private(set) var snapshot: JSONRecord = [:]
    private(set) var chromeSession: RemoteSession?
    private(set) var conversations: [JSONRecord] = []
    private(set) var messageSource = ""
    private(set) var welcomeSource = ""
    var onChange: (() -> Void)?
    var onError: ((String) -> Void)?
    private var sessions: [String: RemoteSession] = [:]
    private var polling: Task<Void, Never>?
    private var submitting = false
    private let defaultsKey: String
    private var generation = 0

    var conversationID: String? { snapshot["id"]?.string }
    var messages: [JSONRecord] { snapshot["messages"]?.array?.compactMap(\.object) ?? [] }
    var responding: Bool { submitting || snapshot["responding"]?.bool == true }

    init(repository: DemoRepository, identity: String) {
        self.repository = repository
        defaultsKey = "relo.chat.last." + identity
    }

    func load(conversationID: String? = nil, fixture: String? = nil) async throws {
        chromeSession?.close(); chromeSession = nil; chromeRuntime = nil
        let chromeEnvelope = try await repository.get("/api/assistant/chrome")
        let chrome = try RemoteDocument.decode(StrictJSON.encode(chromeEnvelope))
        messageSource = chromeEnvelope.object?["messageSource"]?.string ?? ""
        welcomeSource = chromeEnvelope.object?["welcomeSource"]?.string ?? ""
        let runtime = ReloUI()
        ReloUIComponents.install(into: runtime)
        runtime.action("assistant.send") { [weak self] payload in
            guard let self, let text = payload.object?["text"]?.string else { throw CancellationError() }
            try await self.send(text)
            return .object(["accepted": .bool(true)])
        }
        runtime.action("assistant.followup") { [weak self] payload in
            guard let self, let text = payload.object?["text"]?.string else { throw CancellationError() }
            try await self.send(text)
            return .object(["accepted": .bool(true)])
        }
        chromeSession = try runtime.session(document: chrome)
        chromeSession?.onError = { [weak self] in self?.onError?($0.message) }
        chromeRuntime = runtime
        let list = try await repository.get("/api/assistant/conversations")
        conversations = list.object?["conversations"]?.array?.compactMap(\.object) ?? []
        if let fixture {
            apply(try await repository.post("/api/assistant.fixture", .object(["case": .string(fixture)])))
        } else {
            let saved = conversationID ?? UserDefaults.standard.string(forKey: defaultsKey)
            let existing = saved.flatMap { id in conversations.first(where: { $0["id"]?.string == id }) }
            if let id = existing?["id"]?.string { try await open(id) }
            else if let id = conversations.first?["id"]?.string { try await open(id) }
            else { try await newChat() }
        }
    }

    func newChat() async throws {
        generation += 1
        let token = generation
        polling?.cancel()
        polling = nil
        let next = try await repository.post("/api/assistant.create", .object([:]))
        guard token == generation else { return }
        apply(next)
    }

    func open(_ id: String) async throws {
        generation += 1
        let token = generation
        polling?.cancel()
        polling = nil
        let next = try await repository.get("/api/assistant/snapshot?id=" + id)
        guard token == generation else { return }
        apply(next)
    }

    func refresh() async throws {
        guard let id = conversationID else { return }
        let token = generation
        let next = try await repository.get("/api/assistant/snapshot?id=" + id)
        guard token == generation, conversationID == id else { return }
        apply(next)
    }

    func send(_ text: String) async throws {
        guard let id = conversationID, !responding else { throw ReloError(code: "busy", message: "Wait for the current response") }
        submitting = true
        try updateChrome()
        defer { submitting = false; try? updateChrome() }
        let request = JSONValue.object(["conversationId": .string(id), "text": .string(text), "requestId": .string(UUID().uuidString)])
        let token = generation
        let next = try await repository.post("/api/assistant.send", request)
        guard token == generation else { return }
        apply(next)
    }

    func retry(_ messageID: String) async throws {
        guard let id = conversationID, !responding else { return }
        let token = generation
        let next = try await repository.post("/api/assistant.retry", .object(["conversationId": .string(id), "messageId": .string(messageID), "requestId": .string(UUID().uuidString)]))
        guard token == generation else { return }
        apply(next)
    }

    func cardSession(for message: JSONRecord) throws -> RemoteSession {
        guard let id = message["id"]?.string, let chat = conversationID, let envelope = message["document"] else {
            throw ReloError(message: "Missing interactive response")
        }
        if let cached = sessions[id] { return cached }
        let runtime = ReloUI()
        ReloUIComponents.install(into: runtime)
        runtime.viewComponent("Map") { ChatMapAdapter(emit: $0) }.event("select")
        for name in ChatCapabilities.actions {
            runtime.action(name) { [weak self] payload in
                guard let self else { throw CancellationError() }
                if name == "assistant.followup" {
                    guard self.conversationID == chat, let text = payload.object?["text"]?.string else { throw ReloError(message: "Open this conversation before continuing") }
                    try await self.send(text)
                    return .object(["accepted": .bool(true)])
                }
                return try await self.repository.post("/api/" + name, .object([
                    "conversationId": .string(chat), "messageId": .string(id), "arguments": payload
                ]))
            }
        }
        let session = try runtime.session(document: RemoteDocument.decode(StrictJSON.encode(envelope)))
        session.onError = { [weak self] in self?.onError?($0.message) }
        sessions[id] = session
        return session
    }

    func listChats() async throws -> [JSONRecord] {
        let value = try await repository.get("/api/assistant/conversations")
        conversations = value.object?["conversations"]?.array?.compactMap(\.object) ?? []
        return conversations
    }

    private var chromeRuntime: ReloUI?

    func textSession(role: String, text: String) throws -> RemoteSession {
        guard let runtime = chromeRuntime else { throw ReloError(message: "Chat is loading") }
        return try runtime.session(document: RemoteDocument(source: messageSource, data: ["role": .string(role), "text": .string(text), "app": .object([:])]))
    }

    func welcomeSession() throws -> RemoteSession {
        guard let runtime = chromeRuntime else { throw ReloError(message: "Chat is loading") }
        return try runtime.session(document: RemoteDocument(source: welcomeSource, data: ["app": .object([:])]))
    }

    private func apply(_ value: JSONValue) {
        guard let record = value.object else { return }
        snapshot = record
        if let id = conversationID { UserDefaults.standard.set(id, forKey: defaultsKey) }
        try? updateChrome()
        onChange?()
        if snapshot["responding"]?.bool == true { startPolling() }
    }

    private func updateChrome() throws {
        try chromeSession?.updateData(["app": .object([:]), "responding": .bool(responding),
                                      "status": .string(responding ? "Relo is building your response…" : "")])
    }

    private func startPolling() {
        guard polling == nil else { return }
        let token = generation
        let id = conversationID
        polling = Task { [weak self] in
            defer { if let self, self.generation == token { self.polling = nil } }
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(250))
                    guard let self, self.generation == token, self.conversationID == id else { return }
                    try await self.refresh()
                    if self.snapshot["responding"]?.bool != true { return }
                }
            } catch is CancellationError {} catch {
                self?.onError?("Connection interrupted. Reconnect to resume this response.")
            }
        }
    }

    func reconnect() async throws { polling?.cancel(); polling = nil; try await refresh() }

    func close() {
        generation += 1
        polling?.cancel(); polling = nil
        chromeSession?.close(); chromeSession = nil
        sessions.values.forEach { $0.close() }; sessions.removeAll()
        chromeRuntime = nil
        onChange = nil; onError = nil
    }
}
