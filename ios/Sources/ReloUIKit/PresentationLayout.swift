#if canImport(UIKit)
  import UIKit
  @_spi(ReloRenderer) import ReloCore
  import ReloRustInternal

  /// Platform widgets supply leaf metrics and apply frames. They do not recurse
  /// through container sizing; the attachment's Rust tree owns that work.
  @MainActor protocol PresentationWidget: AnyObject {
    var presentationView: UIView { get }
    var presentationNode: RenderNode { get }
    var presentationChildren: [any PresentationWidget] { get }
    var presentationRevision: Int { get }
    var presentationMaterialized: Bool { get }
    var presentationContentOrigin: CGPoint { get }
    var presentationNeedsTarget: Bool { get }
    var presentationOverrides: JSONRecord? { get }
    func presentationTarget(_ size: CGSize)
    func presentationStyleSource(paging: JSONValue?) throws -> JSONRecord
    func presentationMeasure(_ request: JSONValue) throws -> JSONValue
    func presentationApply(_ frame: CGRect)
    func presentationComplete()
  }

  private struct Handle: Hashable, Decodable {
    let slot: UInt32, generation: UInt32
    var value: JSONValue {
      .object(["slot": .number(Double(slot)), "generation": .number(Double(generation))])
    }
    init(_ value: JSONValue) {
      slot = UInt32(value["slot"]!.number!)
      generation = UInt32(value["generation"]!.number!)
    }
    init?(address: String) {
      let parts = address.split(separator: ":", omittingEmptySubsequences: false)
      guard parts.count == 2, let slot = UInt32(parts[0]), let generation = UInt32(parts[1]) else { return nil }
      self.slot = slot; self.generation = generation
    }
  }
  @MainActor private final class WeakWidget {
    weak var value: (any PresentationWidget)?
    init(_ value: any PresentationWidget) { self.value = value }
  }
  @MainActor private struct CachedDescription {
    let widget: WeakWidget
    let revision: Int
    let constraints: String
    let handle: Handle
  }

  private final class NativeMeasurer: LayoutProbeMeasurer, @unchecked Sendable {
    private let callback: @MainActor (JSONValue) throws -> JSONValue
    @MainActor init(_ callback: @escaping @MainActor (JSONValue) throws -> JSONValue) {
      self.callback = callback
    }
    func measure(request: String) throws -> String {
      precondition(Thread.isMainThread)
      return try MainActor.assumeIsolated {
        let request = try StrictJSON.decodeEngine(Data(request.utf8))
        return try String(decoding: StrictJSON.encode(callback(request)), as: UTF8.self)
      }
    }
  }

  @MainActor final class PresentationLayout {
    private enum PagingContext {
      case wrapper
      case page(Int)
    }
    private let engine = RustPresentation(attachmentGeneration: 1)
    private var cached: [String: CachedDescription] = [:]
    private var handles: [String: Handle] = [:]
    private var widgets: [Handle: WeakWidget] = [:]
    private var frames: [Handle: CGRect] = [:]
    private var needsFullApplication = false
    private var targetFrames: [Handle: CGSize] = [:]
    private var nativeFrames: [Handle: JSONValue] = [:]
    private var targetWidgets = Set<Handle>()

    func compute(_ root: any PresentationWidget, width: CGFloat, height: CGFloat?, apply: Bool)
      throws -> CGSize
    {
      let start = ReloPerformance.begin("layout.retained")
      defer { ReloPerformance.end("layout.retained", start) }
      var candidates: [(any PresentationWidget, String)] = []
      func describe(
        _ widget: any PresentationWidget, isRoot: Bool = false, paging: PagingContext? = nil
      ) throws -> JSONValue {
        let key = widget.presentationNode.id
        let constraints =
          (isRoot ? "\(width):\(String(describing: height))" : "")
          + "|\(String(describing: paging))"
        if let old = cached[key], old.widget.value === widget,
          old.revision == widget.presentationRevision, old.constraints == constraints
        {
          return .object(["reuse": old.handle.value])
        }
        var role: JSONValue?
        var childPaging: PagingContext?
        switch paging {
        case .page(let count): role = .object(["page": .number(Double(count))])
        case .wrapper:
          if widget.presentationNode.type == "Row" {
            let count = max(1, widget.presentationChildren.count)
            role = .object(["strip": .number(Double(count))])
            childPaging = .page(count)
          } else {
            role = .string("wrapper")
            childPaging = .wrapper
          }
        case nil: break
        }
        if widget.presentationNode.type == "Scroll",
          widget.presentationNode.props["axis"]?.string == "horizontal",
          widget.presentationNode.props["pageExtent"]?.string == "viewport"
        {
          childPaging = .wrapper
        }
        var source = try widget.presentationStyleSource(paging: role)
        source["fillWidth"] = .bool(isRoot)
        source["fillHeight"] = .bool(isRoot && height != nil)
        let children = try widget.presentationChildren.map { try describe($0, paging: childPaging) }
        candidates.append((widget, constraints))
        return .object([
          "key": .string(key), "kind": .string(widget.presentationNode.type),
          "source": .object(source), "properties": .object(["materialized": .bool(widget.presentationMaterialized)]),
          "intrinsicRevision": children.isEmpty
            ? .number(Double(widget.presentationRevision)) : .null,
          "children": .array(children),
        ])
      }
      let descriptionStart = ReloPerformance.begin("layout.describe")
      let input = try String(
        decoding: StrictJSON.encode(describe(root, isRoot: true)), as: UTF8.self)
      ReloPerformance.end("layout.describe", descriptionStart)
      let preparationStart = ReloPerformance.begin("layout.prepare")
      let prepared = try StrictJSON.decodeEngine(
        Data(engine.prepare(description: input, replace: false).utf8))
      let batch = try StrictJSON.decodeEngine(
        Data(engine.commit(token: UInt32(prepared["token"]!.number!)).utf8))
      ReloPerformance.end("layout.prepare", preparationStart)
      for operation in batch["operations"]!.array! {
        guard let node = operation["node"] else { continue }
        let handle = Handle(node)
        if operation["op"]?.string == "create" { handles[operation["key"]!.string!] = handle }
        if operation["op"]?.string == "retire" {
          if let widget = widgets[handle]?.value, handles[widget.presentationNode.id] == handle {
            handles.removeValue(forKey: widget.presentationNode.id)
            cached.removeValue(forKey: widget.presentationNode.id)
          }
          widgets.removeValue(forKey: handle)
          frames.removeValue(forKey: handle)
          nativeFrames.removeValue(forKey: handle)
          targetFrames.removeValue(forKey: handle)
          targetWidgets.remove(handle)
        }
      }
      for (widget, constraints) in candidates {
        let handle = handles[widget.presentationNode.id]!
        let reference = WeakWidget(widget)
        cached[widget.presentationNode.id] = CachedDescription(
          widget: reference, revision: widget.presentationRevision, constraints: constraints,
          handle: handle)
        widgets[handle] = reference
        if widget.presentationNeedsTarget {
          targetWidgets.insert(handle)
        } else {
          targetWidgets.remove(handle)
        }
      }
      let measurer = NativeMeasurer { [unowned self] request in
        guard let key = request["node"]?.string, let handle = Handle(address: key),
          let widget = self.widgets[handle]?.value
        else {
          throw ReloError(code: "layoutError", message: "Retired measurement target")
        }
        ReloPerformance.increment("layout.measure")
        return try widget.presentationMeasure(request)
      }
      let solveStart = ReloPerformance.begin("layout.solve")
      if !targetWidgets.isEmpty {
        let targets = try StrictJSON.decodeEngine(
          Data(
            engine.computeTargets(
              width: Float(width), height: height.map(Float.init), measurer: measurer
            ).utf8))
        for positioned in targets["frames"]!.array! {
          let frame = positioned["frame"]!
          targetFrames[Handle(positioned["node"]!)] = CGSize(
            width: frame["width"]!.number!, height: frame["height"]!.number!)
        }
        for handle in targetWidgets {
          if let size = targetFrames[handle] { widgets[handle]?.value?.presentationTarget(size) }
        }
      }
      let overrides = targetWidgets.compactMap { handle -> JSONValue? in
        guard let values = widgets[handle]?.value?.presentationOverrides else { return nil }
        return .object(["node": handle.value, "values": .object(values)])
      }
      try engine.setLayoutOverrides(
        overrides: String(decoding: StrictJSON.encode(.array(overrides)), as: UTF8.self))
      let result = try StrictJSON.decodeEngine(
        Data(
          engine.compute(width: Float(width), height: height.map(Float.init), measurer: measurer)
            .utf8))
      ReloPerformance.end("layout.solve", solveStart)
      let applicationStart = ReloPerformance.begin("layout.apply")
      if let work = result["work"] {
        let visited = Int(work["frames_visited"]!.number!)
        if visited == 0 { ReloPerformance.increment("layout.hit") }
        else { ReloPerformance.increment("layout.framesVisited", by: visited) }
      }
      var changed: [Handle] = []
      for positioned in result["frames"]!.array! {
        let handle = Handle(positioned["node"]!)
        let value = positioned["frame"]!
        frames[handle] = CGRect(
          x: value["x"]!.number!, y: value["y"]!.number!, width: value["width"]!.number!,
          height: value["height"]!.number!)
        nativeFrames[handle] = positioned["native"]
        changed.append(handle)
      }
      if apply {
        let delivery = needsFullApplication ? Array(frames.keys) : changed
        for handle in delivery {
          guard let widget = widgets[handle]?.value, let native = nativeFrames[handle] else { continue }
          let frame = native["frame"]!
          let parent = native["parent"].flatMap { $0.object == nil ? nil : Handle($0) }
          let origin = parent.flatMap { widgets[$0]?.value?.presentationContentOrigin } ?? .zero
          let scale = widget.presentationView.window?.screen.scale ?? UIScreen.main.scale
          let x = CGFloat(native["absoluteX"]!.number!), y = CGFloat(native["absoluteY"]!.number!)
          let parentX = CGFloat(native["parentAbsoluteX"]!.number!) + origin.x
          let parentY = CGFloat(native["parentAbsoluteY"]!.number!) + origin.y
          let left = (x * scale).rounded() / scale - (parentX * scale).rounded() / scale
          let top = (y * scale).rounded() / scale - (parentY * scale).rounded() / scale
          let right = ((x + CGFloat(frame["width"]!.number!)) * scale).rounded() / scale - (parentX * scale).rounded() / scale
          let bottom = ((y + CGFloat(frame["height"]!.number!)) * scale).rounded() / scale - (parentY * scale).rounded() / scale
          widget.presentationApply(CGRect(x:left,y:top,width:right-left,height:bottom-top))
        }
        for widget in widgets.values { widget.value?.presentationComplete() }
        needsFullApplication = false
      } else if !changed.isEmpty {
        needsFullApplication = true
      }
      ReloPerformance.end("layout.apply", applicationStart)
      return frames[handles[root.presentationNode.id]!]!.size
    }
  }
#endif
