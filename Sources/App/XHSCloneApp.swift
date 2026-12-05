import SwiftUI

@main
struct XHSCloneApp: App {
    @State private var environment: AppEnvironment

    init() {
        CrashReporter.install()
        CrashReporter.mark("app init")
        // UI 冒烟测试：跑 fixture，不挂隐藏 WebView
        let isUITest = ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest")
        let created = isUITest ? AppEnvironment.preview() : AppEnvironment.live()
        CrashReporter.mark("environment created (\(isUITest ? "fixture" : "live"))")
        _environment = State(initialValue: created)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(environment)
                .tint(Theme.Color.accent)
        }
    }
}
