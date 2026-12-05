import SwiftUI

/// 隐藏 WebView 的资源占用实测面板：进程内存、CPU、热状态、电量、图片缓存，
/// 以及隐藏 WebView 的状态（是否休眠、加载次数、空闲阈值）和手动休眠 / 唤醒。
struct WebViewDiagnosticsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var monitor = ResourceMonitor()
    @State private var idleEnabled = true

    private var bridge: XHSWebBridge { environment.webBridge }

    var body: some View {
        NavigationStack {
            List {
                Section("内存") {
                    LabeledContent("App 进程占用", value: String(format: "%.1f MB", monitor.footprintMB))
                    LabeledContent("设备总内存", value: String(format: "%.0f MB", Double(ProcessInfo.processInfo.physicalMemory) / 1_048_576))
                    LabeledContent("图片磁盘缓存", value: "\(monitor.diskCacheCount) 张 · \(String(format: "%.1f MB", monitor.diskCacheMB))")
                    LabeledContent("图片内存缓存上限", value: String(format: "%.0f MB", monitor.memoryCacheLimitMB))
                    sparkline
                }

                Section("CPU 与温度") {
                    LabeledContent("CPU 占用（本进程）", value: String(format: "%.0f%%", monitor.cpuPercent))
                    LabeledContent("热状态", value: monitor.thermalText)
                }

                Section("电量") {
                    LabeledContent("电量", value: monitor.batteryLevel < 0 ? "未知" : String(format: "%.0f%%", monitor.batteryLevel * 100))
                    LabeledContent("充电状态", value: monitor.batteryStateText)
                }

                Section("隐藏 WebView") {
                    LabeledContent("内核状态", value: bridge.kernelText)
                    LabeledContent("是否休眠", value: bridge.isAsleep ? "是（about:blank）" : "否")
                    LabeledContent("页面加载次数", value: "\(bridge.navigationCount)")
                    LabeledContent("最近活动", value: bridge.lastActivityAt.formatted(date: .omitted, time: .standard))

                    Toggle("空闲自动休眠", isOn: $idleEnabled)
                        .onChange(of: idleEnabled) { _, newValue in
                            bridge.idleTimeout = newValue ? 90 : 0
                            bridge.touch()
                        }

                    Button("立即休眠") { bridge.sleep() }
                    Button("唤醒") { bridge.wake() }
                }

                Section("操作") {
                    Button("清空图片缓存") {
                        Task {
                            await ImageLoader.shared.clearDiskCache()
                            await monitor.refreshCacheStats()
                        }
                    }
                    Button("立刻采样一次") { monitor.sample() }
                }

                Section("上次崩溃") {
                    if let log = CrashReporter.read(), !log.isEmpty {
                        Text(String(log.suffix(3000)))
                            .font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                        Button("清空崩溃日志") { CrashReporter.clear() }
                    } else {
                        Text("没有崩溃记录")
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                    }
                }

                Section("说明") {
                    Text("WKWebView 的渲染进程（WebContent）是独立进程，它的内存不计入上面的 App 进程占用。隐藏 WebView 空闲 90 秒后会自动挂到 about:blank，渲染进程就能被系统回收；任何一次读取都会把它唤醒。登录页和调试页打开时不会休眠。")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }
            }
            .navigationTitle("WebView 资源占用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { monitor.start() }
            .onDisappear { monitor.stop() }
        }
    }

    private var sparkline: some View {
        GeometryReader { proxy in
            let values = monitor.samples.map(\.footprintMB)
            let maxValue = values.max() ?? 1
            let minValue = values.min() ?? 0
            let range = max(maxValue - minValue, 1)

            Path { path in
                for (index, value) in values.enumerated() {
                    let x = values.count > 1
                        ? proxy.size.width * CGFloat(index) / CGFloat(values.count - 1)
                        : 0
                    let y = proxy.size.height * (1 - CGFloat((value - minValue) / range))
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(Theme.Color.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 56)
    }
}
