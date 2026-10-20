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
    var presentationIdentity: String { get }
    var presentationContentOrigin: CGPoint { get }
    var presentationNeedsTarget: Bool { get }
    var presentationOverrides: JSONRecord? { get }
    func presentationTarget(_ size: CGSize)
    func presentationStyleSource(paging: NativeLayoutPaging?) throws -> NativeLayoutSource
    func presentationMeasure(_ request: LayoutMeasureRequest) throws -> LayoutMetrics
    func presentationIntrinsicMetrics() throws -> LayoutMetrics?
    func presentationApply(_ frame: CGRect)
    func presentationComplete()
  }

  private struct Handle: Hashable, Decodable {
    let slot: UInt32, generation: UInt32
    var value: JSONValue {
      .object(["slot": .number(Double(slot)), "generation": .number(Double(generation))])
    }
    var nativeValue: NativeLayoutHandle { NativeLayoutHandle(slot: slot, generation: generation) }
    init(_ value: JSONValue) {
      slot = UInt32(value["slot"]!.number!)
      generation = UInt32(value["generation"]!.number!)
    }
    init(_ value: NativeLayoutHandle) { slot = value.slot; generation = value.generation }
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
    let key: String
  }

  private final class NativeMeasurer: LayoutMeasurer, @unchecked Sendable {
    private let callback: @MainActor (LayoutMeasureRequest) throws -> LayoutMetrics
    @MainActor init(_ callback: @escaping @MainActor (LayoutMeasureRequest) throws -> LayoutMetrics) {
      self.callback = callback
    }
    func measure(request: LayoutMeasureRequest) throws -> LayoutMetrics {
      precondition(Thread.isMainThread)
      return try MainActor.assumeIsolated {
        try callback(request)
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
    private var logicalIDs: [Handle: String] = [:]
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
      var candidates: [(any PresentationWidget, String, String)] = []
      var aliases: [String: String] = [:]
      func describe(
        _ widget: any PresentationWidget, isRoot: Bool = false, paging: PagingContext? = nil,
        parentKey: String = ""
      ) throws -> NativeLayoutInput {
        let id = widget.presentationNode.id
        let key = parentKey.isEmpty ? widget.presentationIdentity : parentKey + "/" + widget.presentationIdentity
        let constraints =
          (isRoot ? "\(width):\(String(describing: height))" : "")
          + "|\(String(describing: paging))"
        if let old = cached[id], old.widget.value === widget,
          old.revision == widget.presentationRevision, old.constraints == constraints, old.key == key
        {
          return .reuse(node: old.handle.nativeValue)
        }
        var role: NativeLayoutPaging?
        var childPaging: PagingContext?
        switch paging {
        case .page(let count): role = .page(pages: UInt16(count))
        case .wrapper:
          if widget.presentationNode.type == "Row" {
            let count = max(1, widget.presentationChildren.count)
            role = .strip(pages: UInt16(count))
            childPaging = .page(count)
          } else {
            role = .wrapper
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
        source.fillWidth = isRoot
        source.fillHeight = isRoot && height != nil
        let children = try widget.presentationChildren.map { try describe($0, paging: childPaging, parentKey: key) }
        let metrics = try widget.presentationIntrinsicMetrics()
        candidates.append((widget, constraints, key))
        aliases[key] = id
        return .node(key: key, kind: widget.presentationNode.type, source: source,
          materialized: widget.presentationMaterialized,
          intrinsicRevision: children.isEmpty ? UInt64(widget.presentationRevision) : nil,
          intrinsicMetrics: metrics, children: children)
      }
      let descriptionStart = ReloPerformance.begin("layout.describe")
      let input = try describe(root, isRoot: true)
      ReloPerformance.end("layout.describe", descriptionStart)
      let preparationStart = ReloPerformance.begin("layout.prepare")
      let token = try engine.prepareNative(description: input, replace: false)
      let batch = try StrictJSON.decodeEngine(
        Data(engine.commit(token: token).utf8))
      ReloPerformance.end("layout.prepare", preparationStart)
      for operation in batch["operations"]!.array! {
        guard let node = operation["node"] else { continue }
        let handle = Handle(node)
        if operation["op"]?.string == "create" {
          let id = aliases[operation["key"]!.string!]!
          handles[id] = handle; logicalIDs[handle] = id
        }
        if operation["op"]?.string == "retire" {
          if let id = logicalIDs.removeValue(forKey: handle), handles[id] == handle {
            handles.removeValue(forKey: id)
            cached.removeValue(forKey: id)
          }
          widgets.removeValue(forKey: handle)
          frames.removeValue(forKey: handle)
          nativeFrames.removeValue(forKey: handle)
          targetFrames.removeValue(forKey: handle)
          targetWidgets.remove(handle)
        }
      }
      for (widget, constraints, key) in candidates {
        let handle = handles[widget.presentationNode.id]!
        let reference = WeakWidget(widget)
        cached[widget.presentationNode.id] = CachedDescription(
          widget: reference, revision: widget.presentationRevision, constraints: constraints,
          handle: handle, key: key)
        widgets[handle] = reference
        if widget.presentationNeedsTarget {
          targetWidgets.insert(handle)
        } else {
          targetWidgets.remove(handle)
        }
      }
      let measurer = NativeMeasurer { [unowned self] request in
        guard let handle = Handle(address: request.node),
          let widget = self.widgets[handle]?.value
        else {
          throw ReloError(code: "layoutError", message: "Retired measurement target")
        }
        ReloPerformance.increment("layout.measure")
        return try widget.presentationMeasure(request)
      }
      let solveStart = ReloPerformance.begin("layout.solve")
      if !targetWidgets.isEmpty {
        let targets = try engine.computeTargetSizes(width: Float(width), height: height.map(Float.init),
          nodes: targetWidgets.map(\.nativeValue), measurer: measurer)
        for target in targets {
          targetFrames[Handle(target.node)] = CGSize(width: CGFloat(target.width), height: CGFloat(target.height))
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
