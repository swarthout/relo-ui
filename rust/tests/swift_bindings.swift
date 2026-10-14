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

let session = try RustSession(documentJson: #"{"source":"<Text bind-text='data.title'/>","data":{"title":"old"}}"#, registrationsJson: "{}", hostJson: "{}")
let original = session.snapshot()
let candidate = try JSONSerialization.jsonObject(with: Data(session.prepareUpdate(dataJson: #"{"title":"new"}"#, reset: false).utf8)) as! [String: Any]
precondition(session.snapshot() == original)
_ = try session.commit(token: (candidate["token"] as! NSNumber).uint64Value)
precondition(session.snapshot().contains("new"))

// Compilation/preparation has no MainActor or native renderer dependency.
let background = DispatchGroup()
background.enter()
DispatchQueue.global().async {
    let compiled = try! RustSession(documentJson: #"{"source":"<Text text='background'/>"}"#, registrationsJson: "{}", hostJson: "{}")
    precondition(compiled.snapshot().contains("background"))
    background.leave()
}
background.wait()

let tracesURL = corpus.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("runtime-traces.json")
let traces = try JSONSerialization.jsonObject(with: Data(contentsOf: tracesURL)) as! [[String: Any]]
for trace in traces {
    let request = String(data: try JSONSerialization.data(withJSONObject: trace), encoding: .utf8)!
    let report = try JSONSerialization.jsonObject(with: Data(verifyDocument(requestJson: request).utf8)) as! [String: Any]
    precondition(report["valid"] as! Bool)
    precondition(report["texts"] as! [String] == trace["expectedTexts"] as! [String])
}
