import UIKit
import ReloCore

struct DemoExample { let id, title, description: String }

@MainActor final class GalleryViewController: UITableViewController {
    static let localExamples = [
        DemoExample(id: "animations", title: "Animation studio", description: "Seven offline pages: physics, transitions, layout, presence and custom components."),
        DemoExample(id: "swiftui-hosting", title: "SwiftUI hosting", description: "A ReloUI screen embedded in a native SwiftUI view.")
    ]
    let repository: DemoRepository; var examples: [DemoExample] = GalleryViewController.localExamples; var task: Task<Void, Never>?
    init(repository: DemoRepository) { self.repository = repository; super.init(style: .insetGrouped); title = "ReloUI examples" }
    required init?(coder: NSCoder) { fatalError() }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.setNavigationBarHidden(false, animated: animated) }
    override func viewDidLoad() { super.viewDidLoad(); tableView.register(UITableViewCell.self, forCellReuseIdentifier: "example"); load() }
    func load() { task?.cancel(); task = Task { [weak self] in guard let self else { return }; do { let value = try await repository.get("/examples"); let rows = value.object?["examples"]?.array ?? []; examples = Self.localExamples + rows.compactMap { guard let value = $0.object, let id = value["id"]?.string, let title = value["title"]?.string, let description = value["description"]?.string else { return nil }; return DemoExample(id: id, title: title, description: description) }; tableView.backgroundView = nil; tableView.reloadData() } catch { let label = UILabel(); label.text = "\(error)\n\nStart the server with scripts/ios backend-start, then pull to retry."; label.numberOfLines = 0; label.textAlignment = .center; tableView.backgroundView = label; refreshControl = UIRefreshControl(); refreshControl?.addAction(UIAction { [weak self] _ in self?.refreshControl?.endRefreshing(); self?.load() }, for: .valueChanged) } } }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { examples.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell { let row = examples[indexPath.row], cell = tableView.dequeueReusableCell(withIdentifier: "example", for: indexPath); var content = cell.defaultContentConfiguration(); content.text = row.id == "ai-chat" ? "AI chat · interactive responses" : row.title; content.secondaryText = row.id == "ai-chat" ? "Ask anything. Build tools, compare products and explore maps." : row.description; content.secondaryTextProperties.numberOfLines = 2; cell.contentConfiguration = content; cell.accessoryType = .disclosureIndicator; cell.accessibilityIdentifier = "example-\(row.id)"; return cell }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let example = examples[indexPath.row]
        let destination: UIViewController
        switch example.id {
        case "animations": destination = MotionDemoGalleryViewController()
        case "swiftui-hosting": destination = SwiftUIEmbeddingViewController(repository: repository)
        case "ai-chat": destination = AssistantViewController(repository: repository, identity: repository.sessionID)
        default: destination = FeatureViewController(screen: example.id, title: example.title, repository: repository)
        }
        navigationController?.pushViewController(destination, animated: true)
    }
}
