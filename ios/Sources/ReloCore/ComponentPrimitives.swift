import Foundation
import ReloRustInternal

/// Native values for the scoped theme compiled by Rust.
public struct DocumentTheme: Sendable, Equatable {
    public var colors: JSONRecord = [:]
    public var radii: JSONRecord = [:]
    public var fonts: JSONRecord = [:]
    public var recipes: JSONRecord = [:]
    public var motion: MotionPolicy = .system
    public init() {}
    private var rustValue:JSONValue {.object(["colors":.object(colors),"radii":.object(radii),"fonts":.object(fonts),"recipes":.object(recipes),"motion":.string(motion.rawValue)])}
    public func merging(_ value:JSONRecord) throws -> DocumentTheme {
        let v=try StrictJSON.decode(rustCall {try mergeTheme(themeJson:rustString(rustValue),tokensJson:rustString(.object(value)))}).object!
        var result=DocumentTheme();result.colors=v["colors"]!.object!;result.radii=v["radii"]!.object!;result.fonts=v["fonts"]!.object!;result.recipes=v["recipes"]!.object!;result.motion=motion;return result
    }
    public func expand(_ classes:String,control:Bool=true) throws -> String {try rustCall {try expandTheme(themeJson:rustString(rustValue),classes:classes,control:control)}}
}
