import SwiftUI
import ReloUI
import ReloSwiftUI

@main
struct SmokeApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        VStack(spacing: 24) {
            Text("ReloUI iOS toolchain smoke test")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("smoke-title")

            Text("SwiftUI host + UIKit content")
                .foregroundStyle(.secondary)

            UIKitCounter()
                .frame(height: 140)
        }
        .padding(24)
    }
}
