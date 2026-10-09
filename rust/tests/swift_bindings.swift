import Foundation

let corpus = URL(fileURLWithPath: CommandLine.arguments[1])
let cases = try JSONSerialization.jsonObject(with: Data(contentsOf: corpus)) as! [[String: Any]]
for item in cases {
    let input = item["input"] as! String
    let report = item["kind"] as! String == "xml" ? validateSource(source: input) : validateDocument(documentJson: input)
    precondition(report.valid == item["valid"] as! Bool, item["name"] as! String)
    precondition(!report.complete && report.scope == "envelope-xml-structure")
}
print("Swift UniFFI: \(cases.count) cases passed")
