#if canImport(UIKit)
import Foundation
@_spi(ReloRenderer) import ReloCore
import ReloRustInternal

/// One logical journal for the attachment, including virtualized row instances.
@MainActor final class MountPlan {
    private let engine = RustMountTree(generation: 1)
    private struct Entry { let address: String; var materialized: Bool }
    private var entries: [String: Entry] = [:]
    private var keys: [String: String] = [:]
    private(set) var changed = Set<String>()
    private(set) var retired: [String] = []
    private(set) var replaced = false
    private func address(_ node: JSONValue) -> String {
        "\(UInt32(node["slot"]!.number!)):\(UInt32(node["generation"]!.number!))"
    }
    func update(_ session: RemoteSession, root: RenderNode, replace: Bool) throws {
        let token = try session.prepareMount(engine, rootID: root.id, replace: replace)
        let result = try StrictJSON.decode(Data(engine.commit(token: token).utf8))
        replaced = result["replaced"]!.bool!
        changed = Set(result["changed"]!.array!.map { $0.string! })
        retired = result["retired"]!.array!.map { $0.string! }
        for operation in result["batch"]!["operations"]!.array! {
            guard let node = operation["node"] else { continue }
            let handle = address(node)
            switch operation["op"]?.string {
            case "create":
                let key = operation["key"]!.string!
                keys[handle] = key
                entries[key] = Entry(address: handle, materialized: operation["properties"]!["materialized"]!.bool!)
            case "update":
                if let key = keys[handle], let value = operation["properties"]?["set"]?["materialized"]?.bool {
                    entries[key]?.materialized = value
                }
            case "retire":
                if let key = keys.removeValue(forKey: handle), entries[key]?.address == handle { entries.removeValue(forKey: key) }
            default: break
            }
        }
    }
    func materialized(_ id: String) -> Bool { entries[id]?.materialized != false }
    func incarnation(_ id: String) -> String? { entries[id]?.address }
}
#endif
