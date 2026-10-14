#if !RELO_LEGACY_CORE
import Foundation
import ReloRustInternal

let structural: Set<String> = ["UI", "Component", "For", "Item", "Empty", "Slot", "Fill"]

func rustCall<T>(_ block:() throws -> T) throws -> T {
    do {return try block()} catch CoreError.Failure(let code,let detail,let location) {throw ReloError(code:code,message:detail,location:location)}
}
func rustString(_ value:JSONValue) throws -> String {String(data:try StrictJSON.encode(value),encoding:.utf8)!}

public struct RemoteDocument:Sendable {
    public let source:String, data:JSONRecord, format:Int
    public init(source:String,data:JSONRecord=[:],format:Int=1) throws {
        let encoded=try rustString(.object(["source":.string(source),"data":.object(data),"format":.number(Double(format))]))
        self=try Self.decode(Data(encoded.utf8))
    }
    private init(validated:JSONRecord) {source=validated["source"]!.string!;data=validated["data"]!.object!;format=1}
    public static func decode(_ data:Data) throws -> RemoteDocument {
        guard let input=String(data:data,encoding:.utf8) else {try fail("Input must be UTF-8")}
        let compiled=try rustCall {try compileDocumentJson(documentJson:input)}
        return RemoteDocument(validated:try StrictJSON.decode(Data(compiled.utf8)).object!)
    }
    public static func decode(_ input:String) throws -> RemoteDocument {try decode(Data(input.utf8))}
    func rustEnvelope() throws -> String {try rustString(.object(["source":.string(source),"data":.object(data),"format":.number(Double(format))]))}
}
#endif
