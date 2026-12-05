import SwiftUI

@main
struct XHSCloneApp: App {
    @State private var environment: AppEnvironment

    init() {
        CrashReporter.install()
        // UI 冒烟测试：跑 fixture，不挂隐藏 WebView
        let isUITest = ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest")
        _environment = State(initialValue: isUITest ? AppEnvironment.preview() : AppEnvironment.live())
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(environment)
                .tint(Theme.Color.accent)
        }
    }
}
