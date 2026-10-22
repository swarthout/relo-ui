import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self; return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        if let index = CommandLine.arguments.firstIndex(of: "--appearance"), CommandLine.arguments.indices.contains(index + 1) {
            window.overrideUserInterfaceStyle = CommandLine.arguments[index + 1] == "dark" ? .dark : .light
        }
        let gallery = GalleryViewController(repository: DemoRepository.shared)
        let root: UIViewController
        if CommandLine.arguments.contains("--swiftui") { root = SwiftUIEmbeddingViewController(repository: DemoRepository.shared) }
        else if let index = CommandLine.arguments.firstIndex(of: "--screen"), CommandLine.arguments.indices.contains(index + 1) {
            let screen = CommandLine.arguments[index + 1]
            let titles = ["components-fieldtrip": "Fieldtrip", "components-sidequest": "Sidequest", "airbnb-explore": "Explore", "airbnb-stay": "Stay", "airbnb-activity": "New York · Landmarks", "airbnb-saved": "Wishlists", "steam-home": "Store", "steam-game": "Game"]
            if screen == "animations" { root = MotionDemoGalleryViewController() }
            else if screen.hasPrefix("animation-"), let page = MotionDemoPage.all.first(where: { "animation-" + $0.id == screen }) { root = MotionDemoViewController(page: page) }
            else if screen == "ai-chat" {
                func argument(_ name: String) -> String? {
                    guard let i = CommandLine.arguments.firstIndex(of: name), CommandLine.arguments.indices.contains(i + 1) else { return nil }
                    return CommandLine.arguments[i + 1]
                }
                root = AssistantViewController(repository: DemoRepository.shared, identity: DemoRepository.shared.sessionID,
                                               conversation: argument("--conversation-id"), fixture: argument("--chat-fixture"))
            } else {
                root = FeatureViewController(screen: screen, title: titles[screen] ?? screen, repository: DemoRepository.shared)
            }
        } else { root = gallery }
        let navigation = ExamplesNavigationController(rootViewController: gallery, repository: DemoRepository.shared)
        if root !== gallery { navigation.setViewControllers([gallery, root], animated: false) }
        window.rootViewController = navigation
        window.makeKeyAndVisible(); self.window = window
    }
}
