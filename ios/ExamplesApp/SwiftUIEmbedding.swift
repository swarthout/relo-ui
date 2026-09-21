import SwiftUI
import UIKit
import ReloUI
import ReloSwiftUI

@MainActor final class SwiftUIEmbeddingViewController: UIHostingController<AnyView> {
    init(repository: DemoRepository) { super.init(rootView: AnyView(EmbeddingScreen(repository: repository))); title = "SwiftUI hosting" }
    @objc required dynamic init?(coder aDecoder: NSCoder) { fatalError() }
}

private struct EmbeddingScreen: View {
    let repository: DemoRepository
    @State private var session: RemoteSession?
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Ordinary SwiftUI content").font(.title.bold())
                Text("The section below is the same retained UIKit Relo renderer hosted inside SwiftUI.").foregroundStyle(.secondary)
                if let session { ReloSwiftUI.RemoteView(session: session, sizing: .content).frame(minHeight: 420) }
                else if let error { Text(error).foregroundStyle(.red) }
                else { ProgressView() }
                Divider(); Text("More SwiftUI content").font(.headline)
            }.padding()
        }.task { guard session == nil else { return }; do { let runtime = ReloUI(); let document = try RemoteDocument.decode(await repository.getData("/ui/map")); registerDemoComponents(runtime, screen: "map"); session = try runtime.session(document: document) } catch { self.error = String(describing: error) } }
    }
}
