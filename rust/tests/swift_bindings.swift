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
let portable = try JSONSerialization.jsonObject(with: Data(validatePortableDocument(documentJson: #"{"source":"<Column><Map if='false'/><Button title='Save' on-press='call app.save'/></Column>"}"#).utf8)) as! [String: Any]
precondition(portable["valid"] as! Bool)
precondition((portable["requirements"] as! [String: Any])["components"] as! [String] == ["Map"])
