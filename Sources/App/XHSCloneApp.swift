import SwiftUI

@main
struct XHSCloneApp: App {
    @State private var environment = AppEnvironment.live()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(environment)
                .tint(Theme.Color.accent)
        }
    }
}
