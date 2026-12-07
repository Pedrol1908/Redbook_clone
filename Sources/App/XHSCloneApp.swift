import SwiftUI
import UIKit

@main
struct XHSCloneApp: App {
    @State private var environment: AppEnvironment

    init() {
        // Dock 是自绘的玻璃胶囊：系统 TabBar 必须整条关掉，否则两层会叠在一起
        UITabBar.appearance().isHidden = true
        CrashReporter.install()
        CrashReporter.mark("app init")
        let isUITest = ProcessInfo.processInfo.arguments.contains("-xhsclone-uitest")
        // 先读「上次有没有走完」，再置位；顺序反了会导致每次启动都进安全模式
        let safeMode = isUITest ? false : LaunchGuard.didLastLaunchFail
        if !isUITest { LaunchGuard.begin() }
        let created = isUITest ? AppEnvironment.preview() : AppEnvironment.live(safeMode: safeMode)
        CrashReporter.mark("environment created (\(isUITest ? "fixture" : "live")) safe=\(safeMode)")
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
