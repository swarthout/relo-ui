import XCTest
import UIKit
import Darwin
@testable import ExamplesApp
import ReloUI

@MainActor private final class ScrollWorkload: NSObject {
    let scrolls: [UIScrollView]
    var onTick: (([UIScrollView]) -> Void)?
    private var link: CADisplayLink?, previous: CFTimeInterval?, first: CFTimeInterval?
    private var requestedAt: CFTimeInterval?
    var changedOffsets = 0
    var intervals: [Double] = [], work: [Double] = [], nextCallback: [Double] = []
    init(scrolls: [UIScrollView]) { self.scrolls = scrolls }
    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common); self.link = link
    }
    @objc private func tick(_ link: CADisplayLink) {
        let began = ProcessInfo.processInfo.systemUptime
        if let requestedAt { nextCallback.append((began - requestedAt) * 1_000) }
        requestedAt = nil
        if let previous { intervals.append((link.timestamp - previous) * 1_000) }
        previous = link.timestamp; if first == nil { first = link.timestamp }
        let fraction = (1 - cos((link.timestamp - first!) * .pi / 3)) / 2
        for scroll in scrolls where !scroll.isHidden && scroll.bounds.width > 0 {
            let x = max(0, scroll.contentSize.width - scroll.bounds.width)
            let y = max(0, scroll.contentSize.height - scroll.bounds.height)
            let destination = CGPoint(x: x * fraction, y: y * fraction)
            if destination != scroll.contentOffset {
                scroll.setContentOffset(destination, animated: false)
                changedOffsets += 1
                requestedAt = began
            }
        }
        onTick?(scrolls)
        work.append((ProcessInfo.processInfo.systemUptime - began) * 1_000)
    }
    func stop() { link?.invalidate(); link = nil }
}

final class ScreenPerformanceTests: XCTestCase {
    private func footprintBytes() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : nil
    }
    @MainActor private func scrollSurfaces(_ scrolls: [UIScrollView]) -> [[String: Double]] {
        scrolls.filter { !$0.isHidden && $0.bounds.width > 0 && $0.bounds.height > 0 }.map {
            ["width": Double($0.bounds.width), "height": Double($0.bounds.height),
             "contentWidth": Double($0.contentSize.width), "contentHeight": Double($0.contentSize.height)]
        }
    }
    private func performanceRepository(sessionID: String, recordTimings: Bool = false) -> DemoRepository {
        let address = ProcessInfo.processInfo.environment["RELO_PERFORMANCE_BASE_URL"] ?? "http://127.0.0.1:8080"
        return DemoRepository(baseURL: URL(string: address)!, sessionID: sessionID, recordTimings: recordTimings)
    }
    private func views(_ root: UIView) -> [UIView] { [root] + root.subviews.flatMap(views) }
    private func summary(_ values: [Double]) -> [String: Double] {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return [:] }
        func percentile(_ fraction: Double) -> Double {
            sorted[max(0, Int(ceil(Double(sorted.count) * fraction)) - 1)]
        }
        return ["count": Double(sorted.count), "p50_ms": percentile(0.5), "p95_ms": percentile(0.95), "p99_ms": percentile(0.99), "max_ms": sorted.last!]
    }
    @MainActor func testRepeatedInteractions() async throws {
        guard ProcessInfo.processInfo.environment["RELO_PERFORMANCE_TESTS"] == "1" else {
            throw XCTSkip("Run the opt-in performance suite")
        }
        ReloPerformance.enabled = true
        defer { ReloPerformance.enabled = false }
        let repository = performanceRepository(sessionID: "interaction-perf-\(UUID().uuidString)")
        var reports: [[String: Any]] = []
        for screen in ["components-controls", "airbnb-explore", "steam-home"] {
            let owner = FeatureViewController(screen: screen, title: screen, repository: repository)
            let model = FeatureModel(screen: screen, repository: repository)
            let session = try await model.load(owner: owner)
            let remote = RemoteViewController(session: session, sizing: .viewport)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            window.rootViewController = remote
            window.makeKeyAndVisible()
            remote.view.layoutIfNeeded()
            var failures: [String] = []
            session.onError = { failures.append($0.message) }
            func nodes(_ node: RenderNode) -> [RenderNode] { [node] + node.children.flatMap(nodes) }
            var samples: [String: [Double]] = [:]
            var phases: [String: [String: [Double]]] = [:]
            func interaction(_ label: String, find: (RenderNode) -> Bool, event: String = "press", payload: JSONValue = .object([:])) async throws {
                let target = try XCTUnwrap(nodes(session.graph).first(where: find), label)
                let revision = session.graph.revision
                ReloPerformance.reset()
                let start = ProcessInfo.processInfo.systemUptime
                session.dispatch(id: target.id, event: event, payload: payload)
                // Include asynchronous host actions and model forwarding. A timeout
                // is a failed workload, never a deceptively short latency sample.
                let deadline = start + 2
                while session.graph.revision == revision && ProcessInfo.processInfo.systemUptime < deadline {
                    await Task.yield()
                }
                XCTAssertNotEqual(session.graph.revision, revision, label)
                remote.view.layoutIfNeeded()
                samples[label, default: []].append((ProcessInfo.processInfo.systemUptime - start) * 1_000)
                for (name, values) in ReloPerformance.milliseconds {
                    phases[label, default: [:]][name, default: []].append(contentsOf: values)
                }
                try await Task.sleep(for: .milliseconds(80))
            }
            for index in 0..<20 {
                if screen == "components-controls" {
                    for label in ["Accept terms", "Notifications"] {
                        try await interaction(label, find: { $0.type == "Checkable" && $0.props["label"] == .string(label) }, event: "change", payload: .object(["value": .bool((index % 2 == 0) != (label == "Notifications"))]))
                    }
                    try await interaction("slider", find: {
                        $0.type == "Range" && $0.props["label"] == .string("Monthly budget")
                    }, event: "change", payload: .object(["value": .number(index % 2 == 0 ? 60 : 50)]))
                    try await interaction("disclosure", find: {
                        $0.type == "Pressable" && $0.props["label"] == .string("How is this built?")
                    })
                    let label = index % 2 == 0 ? "Next month" : "Previous month"
                    try await interaction("calendar", find: { $0.type == "Pressable" && $0.props["label"] == .string(label) })
                } else {
                    let label = screen == "airbnb-explore" ? "Start your search" : "Search games"
                    try await interaction("search.open", find: { $0.type == "Pressable" && $0.props["label"] == .string(label) })
                    try await interaction("editor", find: { $0.type == "TextField" && $0.props["label"] == .string(screen == "airbnb-explore" ? "Where to?" : "Search games") }, event: "change", payload: .object(["value": .string("query \(index)")]))
                    try await interaction("search.close", find: { $0.type == "Pressable" && $0.props["label"] == .string("Close") })
                }
            }
            reports.append(["screen": screen, "dispatch_to_layout": samples.mapValues(summary), "samples_ms": samples, "cpu_phases": phases.mapValues { $0.mapValues(summary) }, "errors": failures])
            XCTAssertEqual(failures, [], screen)
            remote.detach()
            model.close()
            window.isHidden = true
            window.rootViewController = nil
        }
        let payload: [String: Any] = [
            "device": ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? UIDevice.current.model,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "method": "20 alternating/repeated logical interactions per control on the real UIKit attachment. Dispatch-to-layout includes asynchronous continuation until a changed graph; excludes OS touch delivery and render-server presentation. Reported separately from browser Event Timing. Simulator measurements, not physical-device acceptance.",
            "reports": reports
        ]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "repeated-interactions.json"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    @MainActor func testDownloadedScreenPreparation() async throws {
        guard ProcessInfo.processInfo.environment["RELO_PERFORMANCE_TESTS"] == "1" else { throw XCTSkip("Run the focused performance test") }
        let repository = performanceRepository(sessionID: "load-perf-\(UUID().uuidString)", recordTimings: true)
        var reports: [[String: Any]] = []
        for screen in ["components-controls", "airbnb-explore", "steam-home"] {
            var values: [Double] = []
            for _ in 0..<10 {
                let owner = FeatureViewController(screen: screen, title: screen, repository: repository)
                let model = FeatureModel(screen: screen, repository: repository)
                let session = try await model.load(owner: owner)
                let receipt = await repository.documentReceivedAt["/ui/\(screen)"]
                let received = try XCTUnwrap(receipt)
                let remote = RemoteViewController(session: session)
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
                window.rootViewController = remote; window.makeKeyAndVisible(); remote.view.layoutIfNeeded()
                values.append((ProcessInfo.processInfo.systemUptime - received) * 1_000)
                remote.detach(); model.close(); window.isHidden = true; window.rootViewController = nil
                await Task.yield()
            }
            reports.append(["screen": screen, "first_response_to_layout_ms": values[0], "warm_response_to_layout": summary(Array(values.dropFirst())), "samples_ms": values])
        }
        let payload: [String: Any] = ["method": "One first download and nine ETag/prepared-document cache repeats per screen, creating a fresh logical session and UIKit attachment each time. Measures response delivery through settled initial layout; excludes image completion and does not measure presented frames. First download is a single sample, not a cold percentile.", "reports": reports]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "downloaded-screen-performance.json"; attachment.lifetime = .keepAlways; add(attachment)
    }
    @MainActor func testNativeKeyboardFocusReference() throws {
        guard ProcessInfo.processInfo.environment["RELO_PERFORMANCE_TESTS"] == "1" else { throw XCTSkip("Run scripts/ios performance-test") }
        let native = UIViewController(), window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let field = UITextField(frame: CGRect(x: 20, y: 100, width: 350, height: 44)); field.placeholder = "Native input"; native.view.addSubview(field)
        window.rootViewController = native; window.makeKeyAndVisible(); native.view.layoutIfNeeded()
        var values: [Double] = []
        for _ in 0..<5 {
            let began = ProcessInfo.processInfo.systemUptime; XCTAssertTrue(field.becomeFirstResponder()); native.view.layoutIfNeeded()
            values.append((ProcessInfo.processInfo.systemUptime - began) * 1_000); field.resignFirstResponder()
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: ["method": "First then four repeated native UITextField.becomeFirstResponder calls in a fresh examples test host; includes UIKit keyboard setup.", "focus_ms": values], options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "native-keyboard-focus.json"; attachment.lifetime = .keepAlways; add(attachment)
        window.isHidden = true; window.rootViewController = nil
    }

    @MainActor func testComponentsDialogFocusLatency() async throws {
        guard ProcessInfo.processInfo.environment["RELO_PERFORMANCE_TESTS"] == "1" else { throw XCTSkip("Run the focused performance test") }
        ReloPerformance.enabled = true; ReloPerformance.reset()
        let repository = performanceRepository(sessionID: "dialog-perf-\(UUID().uuidString)")
        let model = FeatureModel(screen: "components-controls", repository: repository), owner = FeatureViewController(screen: "components-controls", title: "Components", repository: repository)
        let session = try await model.load(owner: owner), remote = RemoteViewController(session: session)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)); window.rootViewController = remote; window.makeKeyAndVisible(); remote.view.layoutIfNeeded()
        func nodes(_ node: RenderNode) -> [RenderNode] { [node] + node.children.flatMap(nodes) }
        let button = try XCTUnwrap(nodes(session.graph).first { $0.type == "Pressable" && $0.props["label"] == .string("Continue") })
        var values: [Double] = [], focusTimes: [Double] = []
        for _ in 0..<10 {
            let began = ProcessInfo.processInfo.systemUptime
            session.dispatch(id: button.id, event: "press")
            for _ in 0..<1_000 { if nodes(session.graph).contains(where: { $0.type == "Popup" && $0.props["value"] == .bool(true) && $0.props["mode"] != .string("notification") }) { break }; await Task.yield() }
            remote.view.layoutIfNeeded(); values.append((ProcessInfo.processInfo.systemUptime - began) * 1_000)
            let popup = try XCTUnwrap(nodes(session.graph).first { $0.type == "Popup" && $0.props["value"] == .bool(true) })
            for _ in 0..<100 {
                if views(remote.view).contains(where: { $0 is UITextField && $0.isFirstResponder }) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(views(remote.view).contains { $0 is UITextField && $0.isFirstResponder })
            focusTimes.append((ProcessInfo.processInfo.systemUptime - began) * 1_000)
            session.input(id: popup.id, value: .bool(false)); remote.view.layoutIfNeeded()
            await Task.yield()
        }
        let payload: [String: Any] = ["open_to_layout_ms": values, "open_to_focused_field_ms": focusTimes, "cpu_phases": ReloPerformance.milliseconds.mapValues(summary)]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json"); attachment.name = "dialog-focus.json"; attachment.lifetime = .keepAlways; add(attachment)
        remote.detach(); model.close(); window.isHidden = true; ReloPerformance.enabled = false
    }

    @MainActor func testRepresentativeScreensAt60Hz() async throws {
        guard ProcessInfo.processInfo.environment["RELO_PERFORMANCE_TESTS"] == "1" else { throw XCTSkip("Run scripts/ios performance-test") }
        ReloPerformance.enabled = true
        defer { ReloPerformance.enabled = false }
        let repository = performanceRepository(sessionID: "ios-performance-\(UUID().uuidString)", recordTimings: true)
        var reports: [[String: Any]] = []
        for screen in ["components-controls", "airbnb-explore", "steam-home"] {
            let owner = FeatureViewController(screen: screen, title: screen, repository: repository)
            let model = FeatureModel(screen: screen, repository: repository)
            let session = try await model.load(owner: owner)
            var failures: [String] = []; session.onError = { failures.append($0.message) }
            ReloPerformance.reset()
            let received = await repository.documentReceivedAt["/ui/\(screen)"]
            let started = ProcessInfo.processInfo.systemUptime
            let remote = RemoteViewController(session: session)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            window.rootViewController = remote; window.makeKeyAndVisible(); remote.view.layoutIfNeeded()
            let ready = ProcessInfo.processInfo.systemUptime
            let mountMS = (ready - started) * 1_000
            let responseToLayoutMS = received.map { (ready - $0) * 1_000 }
            let workload = ScrollWorkload(scrolls: views(remote.view).compactMap { $0 as? UIScrollView })
            func nodes(_ root: RenderNode) -> [RenderNode] { [root] + root.children.flatMap(nodes) }
            let observed = Dictionary(uniqueKeysWithValues: nodes(session.graph).filter { $0.type == "Scroll" && $0.observedEvents.contains("scroll") }.map { ($0.id, $0.props["axis"]?.string == "horizontal") })
            workload.onTick = { scrolls in
                for scroll in scrolls {
                    guard let identifier = scroll.superview?.accessibilityIdentifier, identifier.hasPrefix("relo:"), let horizontal = observed[String(identifier.dropFirst(5))] else { continue }
                    let viewport = Double(horizontal ? scroll.bounds.width : scroll.bounds.height), content = Double(horizontal ? scroll.contentSize.width : scroll.contentSize.height)
                    let offset = Double(horizontal ? scroll.contentOffset.x : scroll.contentOffset.y)
                    session.dispatch(id: String(identifier.dropFirst(5)), event: "scroll", payload: .object(["offset": .number(offset), "content": .number(max(1, content)), "viewport": .number(viewport), "atEnd": .bool(offset >= content - viewport - 2)]))
                }
            }
            let surfaces = scrollSurfaces(workload.scrolls)
            XCTAssertTrue(surfaces.contains { $0["contentHeight"]! > $0["height"]! || $0["contentWidth"]! > $0["width"]! }, screen)
            let beforeScrollBytes = footprintBytes()
            workload.start(); try await Task.sleep(for: .seconds(30)); workload.stop()
            XCTAssertGreaterThan(workload.changedOffsets, 100, screen)
            let afterScrollBytes = footprintBytes()
            let pressLabel = screen == "components-controls" ? "Continue" : screen == "airbnb-explore" ? "Start your search" : "Search games"
            let press = try XCTUnwrap(nodes(session.graph).first { ["Pressable", "Button"].contains($0.type) && $0.props["label"]?.string == pressLabel })
            let revision = session.graph.revision, pressed = ProcessInfo.processInfo.systemUptime
            session.dispatch(id: press.id, event: "press")
            for _ in 0..<1_000 { if nodes(session.graph).contains(where: { $0.type == "Popup" && $0.props["value"] == .bool(true) && $0.props["mode"] != .string("notification") }) { break }; await Task.yield() }
            remote.view.layoutIfNeeded()
            let localPressMS = (ProcessInfo.processInfo.systemUptime - pressed) * 1_000
            XCTAssertNotEqual(session.graph.revision, revision)
            var edits: [Double] = []
            if let field = nodes(session.graph).first(where: { $0.type == "TextField" }) {
                for index in 0..<20 {
                    let began = ProcessInfo.processInfo.systemUptime
                    session.input(id: field.id, value: .string("performance \(index)")); remote.view.layoutIfNeeded()
                    edits.append((ProcessInfo.processInfo.systemUptime - began) * 1_000)
                    await Task.yield()
                }
            }
            reports.append(["screen": screen, "scroll_surfaces": surfaces, "scroll_offset_changes": workload.changedOffsets, "footprint_before_scroll_bytes": beforeScrollBytes ?? -1, "footprint_after_scroll_bytes": afterScrollBytes ?? -1, "session_ready_to_layout_ms": mountMS, "response_complete_to_layout_ms": responseToLayoutMS ?? -1, "local_press_to_layout_ms": localPressMS, "model_edit_to_layout": summary(edits), "display_link_interval": summary(workload.intervals), "scroll_request_to_next_callback": summary(workload.nextCallback), "intervals_over_25ms": workload.intervals.filter { $0 > 25 }.count, "ticks": workload.intervals.count, "scroll_callback_work": summary(workload.work), "counters": ReloPerformance.counters, "cpu_phases": ReloPerformance.milliseconds.mapValues(summary), "errors": failures])
            XCTAssertEqual(failures, [], screen)
            remote.detach(); model.close(); window.isHidden = true; window.rootViewController = nil
        }
        // A simple native photo/text/control reference provides simulator pacing context.
        // It deliberately does not claim visual/behavioral equivalence to the complete demos.
        let native = UIViewController(), window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let scroll = UIScrollView(frame: window.bounds); native.view.addSubview(scroll)
        for index in 0..<60 {
            let image = UIImageView(image: UIImage(systemName: "photo")); image.frame = CGRect(x: 16, y: index * 180, width: 120, height: 160); scroll.addSubview(image)
            let label = UILabel(frame: CGRect(x: 150, y: index * 180, width: 220, height: 120)); label.numberOfLines = 0; label.text = "Stay \(index)\nA realistic description and a price for the native reference."; scroll.addSubview(label)
            let button = UIButton(type: .system); button.frame = CGRect(x: 150, y: index * 180 + 120, width: 180, height: 44); button.setTitle("Save stay", for: .normal); scroll.addSubview(button)
        }
        scroll.contentSize = CGSize(width: 390, height: 60 * 180); window.rootViewController = native; window.makeKeyAndVisible()
        let workload = ScrollWorkload(scrolls: [scroll]); workload.start(); try await Task.sleep(for: .seconds(30)); workload.stop()
        reports.append(["screen": "native-reference", "scroll_surfaces": scrollSurfaces([scroll]), "scroll_offset_changes": workload.changedOffsets, "footprint_bytes": footprintBytes() ?? -1, "display_link_interval": summary(workload.intervals), "intervals_over_25ms": workload.intervals.filter { $0 > 25 }.count, "ticks": workload.intervals.count, "scroll_callback_work": summary(workload.work)])
        window.isHidden = true; window.rootViewController = nil
        let payload: [String: Any] = ["method": "30s 60Hz CADisplayLink scroll/reverse on simulator. Interval gaps are app run-loop pacing proxies, not render-server hitch measurements or presented fps. Cold network images use the default loader; native reference uses local placeholders.", "reports": reports]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "relo-performance.json"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
