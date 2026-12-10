import SwiftUI

@main
struct GKeysApp: App {
    var body: some Scene { WindowGroup { SetupView() } }
}

struct SetupView: View {
    @State private var test = ""

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Turn it on (30 seconds)")) {
                    Label("Tap “Open Settings” below", systemImage: "1.circle")
                    Label("Keyboards → switch GKeys on", systemImage: "2.circle")
                    Label("Switch on Allow Full Access (haptics + clipboard)", systemImage: "3.circle")
                    Button("Open Settings") { openSettings() }
                }
                Section(header: Text("Try it")) {
                    TextField("Tap here, then hold 🌐 and pick GKeys", text: $test)
                }
                Section(footer: Text("GKeys contains no network code. Full Access is only used for haptic feedback and clipboard history. Unpinned clips are deleted after 1 hour.")) {
                    EmptyView()
                }
            }
            .navigationTitle("GKeys")
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}
