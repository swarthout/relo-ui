import Foundation
import ReloCore

@MainActor final class Verifier {
    var errors: [ReloError] = []
    var calls: [JSONRecord] = []
    var outputs: [JSONRecord] = []

    func run(_ input: JSONRecord) async throws -> JSONValue {
        let started = ProcessInfo.processInfo.systemUptime
        guard let envelope = input["document"] else { throw ReloError(message: "document is required") }
        let document = try RemoteDocument.decode(StrictJSON.encode(envelope))
        let runtime = ReloRuntime()
        runtime.component("Map") { values in
            let props = try decodeNativeProps(ChatMapProps.self, from: values)
            try ChatMapProps.validate(props)
            return props
        }.event("select")
        let mocks = input["mocks"]?.object ?? [:]
        for name in ChatCapabilities.actions {
            runtime.action(name) { [self] payload in
                calls.append(["name": .string(name), "payload": payload])
                if let mock = mocks[name]?.object {
                    if let error = mock["error"]?.string { throw ReloError(code: "unavailable", message: error) }
                    return mock["result"] ?? .object([:])
                }
                if name == "assistant.save" { return payload.object?["value"] ?? .object([:]) }
                if name == "assistant.followup" { return .object(["accepted": .bool(true)]) }
                throw ReloError(message: "Behavior trace needs a mock for \(name)")
            }
        }
        let session = try runtime.session(document: document)
        let prepared = ProcessInfo.processInfo.systemUptime
        defer { session.close() }
        session.onError = { [self] in errors.append($0) }
        session.onEvent = { [self] name, value in outputs.append(["name": .string(name), "payload": value]) }
        let steps = input["steps"]?.array ?? []
        guard steps.count <= 40 else { throw ReloError(code: "limitExceeded", message: "At most 40 behavior steps") }
        for step in steps {
            guard let value = step.object else { throw ReloError(message: "Step must be a record") }
            let firstCall = calls.count
            if let label = value["label"]?.string {
                let candidates = nodes(session.graph).filter { node in
                    node.shown && (node.props["label"]?.string == label || node.props["title"]?.string == label)
                }
                guard candidates.count == 1, let target = candidates.first else {
                    throw ReloError(message: "Expected one visible control labeled '\(label)', found \(candidates.count)")
                }
                if let edit = value["value"] { session.input(id: target.id, value: edit, event: value["event"]?.string ?? "change") }
                else { session.dispatch(id: target.id, event: value["event"]?.string ?? "press", payload: value["payload"] ?? .object([:])) }
                // Actions are immediate mocks; allow queued handlers and output delivery to settle.
                for _ in 0..<12 { await Task.yield() }
                try await Task.sleep(for: .milliseconds(10))
            }
            // Report the actual parser/binding/handler diagnostic before a
            // secondary missing-text/action assertion obscures its cause.
            if let error = errors.first { throw error }
            let texts = nodes(session.graph).filter(\.shown).compactMap { $0.props["text"]?.string }
            if let text = value["assertText"]?.string, !texts.contains(where: { $0.contains(text) }) {
                throw ReloError(message: "Expected visible text: \(text)")
            }
            if let text = value["assertAbsentText"]?.string, texts.contains(where: { $0.contains(text) }) {
                throw ReloError(message: "Unexpected visible text: \(text)")
            }
            let relevantCalls = value["label"] == nil ? calls[...] : calls[firstCall...]
            if let name = value["assertAction"]?.string, !relevantCalls.contains(where: { $0["name"]?.string == name }) {
                throw ReloError(message: "Expected action: \(name)")
            }
        }
        if let error = errors.first { throw error }
        let executed = ProcessInfo.processInfo.systemUptime
        let visible = nodes(session.graph).filter(\.shown)
        let texts = visible.compactMap { $0.props["text"] }
        let images = visible.filter { $0.type == "Image" }.compactMap { $0.props["source"] }
        let controls: [JSONValue] = visible.filter { ["Pressable", "Button", "TextField", "TextArea", "Checkable", "Range", "Map"].contains($0.type) }.map { node in
            let label = node.props["label"] ?? node.props["title"] ?? .string("")
            return .object(["type": .string(node.type), "label": label])
        }
        return .object(["valid": .bool(true), "nodeCount": .number(Double(visible.count)),
                        "texts": .array(texts), "controls": .array(controls), "images": .array(images),
                        "calls": .array(calls.map { .object($0) }), "outputs": .array(outputs.map { .object($0) }),
                        "timings": .object(["prepare_ms": .number((prepared - started) * 1000),
                                            "behavior_ms": .number((executed - prepared) * 1000)])])
    }

    private func nodes(_ node: RenderNode) -> [RenderNode] { node.shown ? [node] + node.children.flatMap(nodes) : [] }
}

// One JSON request on stdin, one JSON result on stdout. Failures are diagnostics,
// not stderr source dumps; subprocess timeout also bounds interaction execution.
let result: JSONValue
do {
    let bytes = FileHandle.standardInput.readDataToEndOfFile()
    guard bytes.count <= 1_048_576, let request = try StrictJSON.decode(bytes).object else {
        throw ReloError(message: "Expected a bounded JSON request")
    }
    result = try await Verifier().run(request)
} catch let error as ReloError {
    result = .object(["valid": .bool(false), "error": .object(["code": .string(error.code), "message": .string(error.message), "location": .string(error.location ?? "")])])
} catch {
    result = .object(["valid": .bool(false), "error": .object(["code": .string("invalidArguments"), "message": .string(String(describing: error))])])
}
FileHandle.standardOutput.write(try StrictJSON.encode(result))
