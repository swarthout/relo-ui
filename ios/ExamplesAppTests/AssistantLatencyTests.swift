import XCTest
import ReloUI
@testable import ExamplesApp

// Live API requests through the production HTTP/polling/transcript path.
// Run scripts/ios chat-latency-test; exports JSON timings and native screenshots.
@MainActor final class AssistantLatencyTests: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["RELO_CHAT_LATENCY_TESTS"] == "1" else { throw XCTSkip("Run scripts/ios chat-latency-test (uses API credits)") }
    }

    private func wait(_ seconds: Double = 180, until condition: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ReloError(message: "Timed out waiting for the live response")
    }
    private func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }

    func testLiveMultiTurnRequestsMeasureServerPollingRenderingAndPhotos() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "chat-scenarios", withExtension: "json"))
        let scenarios = try XCTUnwrap(StrictJSON.decode(Data(contentsOf: url)).object)
        var report: JSONRecord = ["model": .string("gpt-6-luna"), "reasoning": .string("low"), "scenarios": .object([:]), "failures": .array([])]
        defer {
            if let data = try? StrictJSON.encode(.object(report)) {
                let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
                attachment.name = "AI chat end-to-end latency.json"; attachment.lifetime = .keepAlways; add(attachment)
            }
        }
        for scenario in ["shopping", "mini-apps", "maps", "general"] {
            let owner = "eval-" + scenario
            let repository = DemoRepository(baseURL: URL(string: "http://127.0.0.1:8093")!, sessionID: owner, recordTimings: true)
            let host = AssistantViewController(repository: repository, identity: "latency-" + scenario)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = UIScreen.main.bounds
            window.overrideUserInterfaceStyle = scenario == "maps" ? .dark : .light
            window.rootViewController = UINavigationController(rootViewController: host)
            window.makeKeyAndVisible(); host.loadViewIfNeeded()
            var rendered: [String: JSONRecord] = [:]
            host.onRendered = { ids, ms, at in
                for id in ids { rendered[id] = ["render_ms": .number(ms), "displayed_at": .number(at.timeIntervalSince1970)] }
            }
            var turns: [JSONValue] = []
            do {
                try await wait(15) { host.model.conversationID != nil }
                try await host.model.newChat()
                for (index, prompt) in (scenarios[scenario]?.array?.compactMap(\.string) ?? []).enumerated() {
                    let timingIndex = await repository.requestTimings.count
                    let started = ProcessInfo.processInfo.systemUptime
                    try await host.model.send(prompt)
                    let accepted = ProcessInfo.processInfo.systemUptime
                    try await wait { !host.model.responding && host.model.messages.last?["status"]?.string != "pending" }
                    var message = try XCTUnwrap(host.model.messages.last)
                    guard message["status"]?.string == "complete" else { throw ReloError(message: message["error"]?.string ?? "Generation failed") }
                    let id = try XCTUnwrap(message["id"]?.string)
                    try await wait(5) { rendered[id] != nil }
                    let displayed = ProcessInfo.processInfo.systemUptime
                    var client: JSONRecord = rendered[id] ?? [:]
                    client["send_accept_ms"] = .number((accepted - started) * 1000)
                    client["send_to_display_ms"] = .number((displayed - started) * 1000)
                    var metrics = message["metrics"]?.object ?? [:]
                    let requests = Array((await repository.requestTimings).dropFirst(timingIndex))
                    client["http_requests"] = .array(requests.map { .object(["path": .string($0.path), "transport_ms": .number($0.transportMS), "decode_ms": .number($0.decodeMS)]) })
                    if let completed = metrics["timings"]?.object?["completed_at"]?.number, let seen = client["displayed_at"]?.number {
                        client["completion_to_display_ms"] = .number(max(0, (seen - completed) * 1000))
                    }
                    if message["document"]?.object != nil {
                        let session = try host.model.cardSession(for: message)
                        var errors: [String] = []; session.onError = { errors.append($0.message) }
                        let row = try XCTUnwrap(views(host.view).first { $0.accessibilityIdentifier == "message-" + id })
                        let photos = views(row).compactMap { $0 as? UIImageView }.filter { String(describing: type(of: $0)).contains("ReloImageView") }
                        if scenario == "shopping" || scenario == "maps" { XCTAssertFalse(photos.isEmpty, "Image-led response is missing photos") }
                        if !photos.isEmpty {
                            try await wait(15) { photos.allSatisfy { $0.image != nil && $0.image?.isSymbolImage == false } }
                            client["photos_ready_ms"] = .number((ProcessInfo.processInfo.systemUptime - displayed) * 1000)
                            client["photo_count"] = .number(Double(photos.count))
                        }
                        XCTAssertTrue(errors.isEmpty, errors.joined(separator: "; "))
                    }
                    metrics["client"] = .object(client); message["metrics"] = .object(metrics)
                    turns.append(.object(["prompt": .string(prompt), "result": .object(message), "valid": .bool(true)]))
                    print("CHAT_LATENCY \(scenario) turn \(index + 1): \(String(data: try StrictJSON.encode(.object(metrics)), encoding: .utf8) ?? "")")
                    let screenshot = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                    let attachment = XCTAttachment(image: screenshot); attachment.name = "Live \(scenario) turn \(index + 1)"; attachment.lifetime = .keepAlways; add(attachment)
                }
            } catch {
                var failures = report["failures"]?.array ?? []
                failures.append(.object(["scenario": .string(scenario), "error": .string(String(describing: error))])); report["failures"] = .array(failures)
                XCTFail("\(scenario): \(error)")
            }
            var completedScenarios = report["scenarios"]?.object ?? [:]
            completedScenarios[scenario] = .object(["owner": .string(owner), "conversationId": .string(host.model.conversationID ?? ""), "turns": .array(turns)])
            report["scenarios"] = .object(completedScenarios)
            host.onRendered = nil; host.model.close(); window.isHidden = true; window.rootViewController = nil
        }
    }
}
