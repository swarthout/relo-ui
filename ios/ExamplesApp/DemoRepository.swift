import Foundation
import ReloCore

actor DemoRepository {
    static let shared: DemoRepository = {
        if let index = CommandLine.arguments.firstIndex(of: "--session-id"), CommandLine.arguments.indices.contains(index + 1) { return DemoRepository(sessionID: CommandLine.arguments[index + 1]) }
        return DemoRepository()
    }()
    struct Cached: Sendable { let etag: String, body: Data }
    let baseURL: URL, sessionID: String
    private let session: URLSession; private var cache: [String: Cached] = [:]
    init(baseURL: URL = URL(string: "http://127.0.0.1:8080")!, sessionID: String = UUID().uuidString) {
        self.baseURL = baseURL; self.sessionID = sessionID
        let configuration = URLSessionConfiguration.ephemeral; configuration.timeoutIntervalForRequest = 5; configuration.timeoutIntervalForResource = 10
        session = URLSession(configuration: configuration)
    }
    func getData(_ path: String) async throws -> Data { try await request(path, payload: nil) }
    func get(_ path: String) async throws -> JSONValue { try StrictJSON.decode(await getData(path)) }
    func post(_ path: String, _ payload: JSONValue) async throws -> JSONValue { try StrictJSON.decode(await request(path, payload: payload)) }
    private func request(_ path: String, payload: JSONValue?) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw ReloError(code: "invalidArguments", message: "Invalid demo URL") }
        var request = URLRequest(url: url); request.setValue(sessionID, forHTTPHeaderField: "X-Demo-Session")
        if let payload { request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.httpBody = try JSONEncoder().encode(payload) }
        else if let cached = cache[path] { request.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }
        do {
            let (data, response) = try await session.data(for: request)
            guard data.count <= 2 * 1024 * 1024 else { throw ReloError(code: "limitExceeded", message: "Response exceeds demo size limit") }
            guard let http = response as? HTTPURLResponse else { throw ReloError(code: "unavailable", message: "Invalid demo response") }
            if http.statusCode == 304 { guard let body = cache[path]?.body else { throw ReloError(code: "unavailable", message: "Server returned 304 without cached body") }; return body }
            guard (200..<300).contains(http.statusCode) else {
                let decoded = try? StrictJSON.decode(data)
                let serviceError = decoded?.object?["error"]?.object
                throw ReloError(code: serviceError?["code"]?.string ?? "unavailable", message: serviceError?["message"]?.string ?? "Demo service rejected request")
            }
            if payload == nil, let etag = http.value(forHTTPHeaderField: "ETag") { cache[path] = Cached(etag: etag, body: data) }
            return data
        } catch let error as ReloError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw ReloError(code: "unavailable", message: "Cannot reach the local demo service. Run scripts/ios backend-start.") }
    }
}
