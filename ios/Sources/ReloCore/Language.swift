import Foundation
import ReloRustInternal

public func evaluateExpression(_ source: String, values: [String: JSONValue] = [:]) throws -> JSONValue {
    try StrictJSON.decode(rustCall { try ReloRustInternal.evaluateExpression(source: source, valuesJson: rustString(.object(JSONRecord(values)))) })
}
