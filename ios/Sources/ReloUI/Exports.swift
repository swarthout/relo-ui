@_exported import ReloCore
@_exported import ReloUIKit

/// UIKit-first runtime with all standard Relo components available by default.
#if canImport(UIKit)
@MainActor public final class ReloUI: ViewRuntime {
    public override init() { super.init() }
}
#else
@MainActor public final class ReloUI: ReloRuntime {
    public override init() { super.init() }
}
#endif
