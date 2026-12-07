# M0 内核契约 · 验收记录（2026-12-07）

## 目标

定义 `NativeKernel` 协议，native 设为默认数据源；App 启动到首页不创建 WKWebView。

## 契约

`Sources/Core/Kernel/NativeKernel.swift` 定义：

- `KernelKind`：native / web / fixture / relay
- `NativeKernel`：`start()`、`makeBrowseAPI()`、`loadAccount()`、`cookies()`、`logout()`
- `NativeBrowseKernel`：JSC 签名 + URLSession，不创建 WKWebView
- `FixtureKernel` / `RelayKernel` / `WebKernel`：可替换实现

## 默认值

- `AppSettings.useNativeAPI` 默认 `true`
- `AppSettings.useWebSource` 默认 `false`
- `xhs.settings.kernelGeneration` 迁移：老安装一次性重置为 native
- `AppEnvironment.makeKernel` 选择顺序：fixture > web > native（默认）> relay

## 启动路径

- `AppEnvironment.bootstrap()` 只在 `kernel.kind == .web` 时等待 `webBridge.waitUntilMounted`
- `RootTabView` 只在 `environment.kernel.kind == .web` 时挂载 `WebViewHost`
- `WebViewHost.makeUIView` 写入日志：`WKWebView created by WebViewHost`

## 真机验收（3 分钟）

1. 安装 build，打开 App 停在首页。
2. 导出/查看 `Documents/xhsclone-crash.log`。
3. 期望看到：
   - `bootstrap start kernel=native`
   - `root appear kernel=native`
   - `bootstrap done kernel=native ...`
4. 期望看不到：
   - `WKWebView created by WebViewHost`

## 静态证据

- `Sources/App/RootTabView.swift` 中 `WebViewHost` 仅在 `mountWebView && !isUITest && !environment.safeMode` 分支出现
- `mountWebView` 仅在 `kernel.kind == .web` 时置为 true
- `AppEnvironment.bootstrap()` 的 `webBridge.waitUntilMounted` 位于 `kernel.kind == .web` 分支
