import Foundation
import ReloCore

actor DemoRepository {
    static let shared: DemoRepository = {
        let backendURL: URL
        if let i = CommandLine.arguments.firstIndex(of: "--backend-url"), CommandLine.arguments.indices.contains(i + 1), let url = URL(string: CommandLine.arguments[i + 1]) { backendURL = url }
        else { backendURL = URL(string: "http://127.0.0.1:8080")! }
        if let index = CommandLine.arguments.firstIndex(of: "--session-id"), CommandLine.arguments.indices.contains(index + 1) { return DemoRepository(baseURL: backendURL, sessionID: CommandLine.arguments[index + 1]) }
        let defaults = UserDefaults.standard
        let key = "relo.demo.sessionID"
        let identity = defaults.string(forKey: key) ?? UUID().uuidString
        defaults.set(identity, forKey: key)
        return DemoRepository(baseURL: backendURL, sessionID: identity)
    }()
    struct Cached: Sendable { let etag: String, body: Data }
    let baseURL: URL, sessionID: String
    struct RequestTiming: Sendable {
        let path: String, transportMS: Double, decodeMS: Double
    }
    private let recordTimings: Bool
    private(set) var requestTimings: [RequestTiming] = []
    private(set) var documentReceivedAt: [String: Double] = [:]
    private var documents: [String: (body: Data, document: RemoteDocument)] = [:]
    private let session: URLSession; private var cache: [String: Cached] = [:]
    init(baseURL: URL = URL(string: "http://127.0.0.1:8080")!, sessionID: String = UUID().uuidString, recordTimings: Bool = false) {
        self.baseURL = baseURL; self.sessionID = sessionID; self.recordTimings = recordTimings
        let configuration = URLSessionConfiguration.ephemeral; configuration.timeoutIntervalForRequest = 5; configuration.timeoutIntervalForResource = 10
        session = URLSession(configuration: configuration)
    }
    /// Actor-isolated JSON/XML preparation stays off the UI executor.
    func document(_ path: String) async throws -> RemoteDocument {
        let began = ProcessInfo.processInfo.systemUptime
        let bytes = try await getData(path)
        let received = ProcessInfo.processInfo.systemUptime
        if recordTimings { documentReceivedAt[path] = received }
        if let cached = documents[path], cached.body == bytes { return cached.document }
        let document = try RemoteDocument.decode(bytes)
        if recordTimings {
            requestTimings.append(RequestTiming(path: path, transportMS: (received - began) * 1_000, decodeMS: (ProcessInfo.processInfo.systemUptime - received) * 1_000))
        }
        if documents.count >= 16 { documents.removeAll(keepingCapacity: true) }
        documents[path] = (bytes, document)
        return document
    }
    func getData(_ path: String) async throws -> Data { try await request(path, payload: nil) }
    func get(_ path: String) async throws -> JSONValue { try await value(path, payload: nil) }
    func post(_ path: String, _ payload: JSONValue) async throws -> JSONValue { try await value(path, payload: payload) }
    private func value(_ path: String, payload: JSONValue?) async throws -> JSONValue {
        let started = ProcessInfo.processInfo.systemUptime
        let bytes = try await request(path, payload: payload)
        let received = ProcessInfo.processInfo.systemUptime
        let decoded = try StrictJSON.decode(bytes)
        if recordTimings {
            requestTimings.append(RequestTiming(path: path, transportMS: (received - started) * 1000,
                                                decodeMS: (ProcessInfo.processInfo.systemUptime - received) * 1000))
            if requestTimings.count > 500 { requestTimings.removeFirst() }
        }
        return decoded
    }
    private func request(_ path: String, payload: JSONValue?) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw ReloError(code: "invalidArguments", message: "Invalid demo URL") }
        var request = URLRequest(url: url); request.setValue(sessionID, forHTTPHeaderField: "X-Demo-Session")
        if let payload { request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.httpBody = try StrictJSON.encode(payload) }
        else if let cached = cache[path] { request.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }
        do {
            let (data, response) = try await session.data(for: request)
            let limit = path.hasPrefix("/api/assistant") ? 8 * 1024 * 1024 : 2 * 1024 * 1024
            guard data.count <= limit else { throw ReloError(code: "limitExceeded", message: "Response exceeds demo size limit") }
            guard let http = response as? HTTPURLResponse else { throw ReloError(code: "unavailable", message: "Invalid demo response") }
            if http.statusCode == 304 { guard let body = cache[path]?.body else { throw ReloError(code: "unavailable", message: "Server returned 304 without cached body") }; return body }
            guard (200..<300).contains(http.statusCode) else {
                let decoded = try? StrictJSON.decode(data)
                let serviceError = decoded?.object?["error"]?.object
                throw ReloError(code: serviceError?["code"]?.string ?? "unavailable", message: serviceError?["message"]?.string ?? "Demo service rejected request")
            }
            if payload == nil, let etag = http.value(forHTTPHeaderField: "ETag") {
                if cache.count >= 32 || cache.values.reduce(data.count, { $0 + $1.body.count }) > 8 * 1024 * 1024 { cache.removeAll(keepingCapacity: true) }
                cache[path] = Cached(etag: etag, body: data)
            }
            return data
        } catch let error as ReloError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw ReloError(code: "unavailable", message: "Cannot reach the local demo service. Run scripts/ios backend-start.") }
    }
}
