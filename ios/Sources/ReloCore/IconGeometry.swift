import Foundation
import ReloRustInternal

/// The only vector input accepted by Icon. This is geometry, never an SVG document.
public struct IconGeometry: Sendable, Equatable {
    public struct Command: Sendable, Equatable {
        public enum Kind: String, Sendable { case move, line, cubic, quadratic, close }
        public let kind: Kind
        public let values: [Double]
    }
    public let commands: [Command]
    public static let maximumBytes = 16_384
    public static let maximumSegments = 2_048

    public static func parse(_ paths: [String]) throws -> IconGeometry {
        let commands=try StrictJSON.decode(Data(rustCall {try parseIconGeometry(paths:paths)}.utf8)).array!
        let kinds:[String:Command.Kind]=["M":.move,"L":.line,"C":.cubic,"Q":.quadratic,"Z":.close]
        return .init(commands:commands.map {value in let item=value.object!;return .init(kind:kinds[item["kind"]!.string!]!,values:item["values"]!.array!.map {$0.number!})})
    }
}
