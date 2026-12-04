# 没有 Mac 怎么编译

结论先说：**iOS 应用不能只靠 Windows 编译出可安装的包**。SwiftUI/UIKit 的链接、签名、模拟器都绑在 Xcode 上，而 Xcode 只跑在 macOS。但"没有 Mac"不等于"做不了"，有三条现实路线。

## 路线对比

| 路线 | 成本 | 能否装到 iPhone | 适用场景 |
|---|---|---|---|
| **A. GitHub Actions macOS runner** | 免费（公开仓库无限；私有仓库每月 2000 分钟，macOS 按 10 倍计费） | 能（产出未签名 ipa，Windows 上签） | ✅ 首选，改代码 → push → 拿包 |
| B. 云 Mac 租用 | 按小时/按月，以官网为准 | 能（直接 Xcode 真机调试） | 需要断点调试、Instruments、改 UI 频繁 |
| C. 二手 Mac mini | 一次性硬件投入 | 能 | 长期做 iOS 开发 |

**明确不可行的**：Windows 本地交叉编译 SwiftUI App。WSL + Theos 只能编越狱插件/命令行工具，拿不到 UIKit/SwiftUI 的完整链接与签名链；Darling 跑不起 Xcode。别在这上面耗时间。

## 路线 A：GitHub Actions（已配好）

工程里已经放了 `.github/workflows/ios-unsigned-ipa.yml`：

1. 把 `D:\2022\XHSClone` 推到一个 GitHub 仓库
2. 仓库 → Actions → **Build unsigned IPA** → Run workflow
3. 跑完在 Artifacts 里下载 `XHSClone-unsigned-ipa`
4. 到 Windows 上签名安装（见下）

workflow 做的事：`brew install xcodegen` → `xcodegen generate` → `xcodebuild`（`CODE_SIGNING_ALLOWED=NO`）→ 打 `Payload/` 成 ipa → 上传。全程约 5–10 分钟。

第一次跑如果失败，八成是这两个原因：

- runner 的 Xcode 版本低于工程要求的 SDK → workflow 已固定 `runs-on: macos-26` 并自动选最新的 `/Applications/Xcode*.app`；如果还报 SDK 不够，把 `runs-on` 换成更新的 `macos-*`
- `xcodegen` 找不到 `Resources` 里的文件 → 检查 `project.yml` 的 `sources` 路径

## Windows 侧签名与安装

拿到未签名 ipa 后，Windows 完全够用：

| 工具 | 作用 | 说明 |
|---|---|---|
| **Sideloadly** | 图形化签名 + USB 安装 | 最省事，登录 Apple ID 自动申请证书 |
| **AltStore / SideStore** | 无线重签 | 免费账号 7 天到期需重签 |
| **zsign** | 命令行签名 | 适合脚本化，配自己的 p12 + mobileprovision |

要点：

- 免费 Apple ID：证书 7 天有效，最多 3 个 App，到期重签
- 付费开发者账号（$99/年）：1 年有效，可 TestFlight 分发
- 首次安装后要在 iPhone「设置 → 通用 → VPN 与设备管理」里信任证书
- 需要 iPhone 数据线 + iTunes/Apple Devices 驱动（Windows 上装 Apple Devices 应用即可）

## 这条路线的代价（先想清楚）

| 能做 | 做不到 |
|---|---|
| 编译、打包、装机、看崩溃日志 | Xcode 断点调试、View Hierarchy、Instruments 性能分析 |
| 改代码后 5 分钟出新包 | iOS 模拟器（要 macOS） |
| 多人协作 / 自动出包 | SwiftUI Preview 实时预览 |

所以实际开发节奏是：**Windows 上写代码 → push → 云上编译 → 装机验证**。UI 迭代会比较慢，建议先把逻辑和数据层在 fixture 上跑通，再集中调界面。

## 如果只是想在电脑上"看看界面"

没有模拟器也有折中：

1. 把 `Features/*` 的 View 抽成纯数据驱动，用 SwiftUI 的 `#Preview` 写快照 —— 仍需 macOS 渲染
2. 用 Figma 按 `Docs/architecture-mapping.md` 的卡片字段画静态稿，先对视觉
3. 真机是唯一能验证玻璃效果、滚动手感的地方

## 建议的推进顺序

1. 今天：建 GitHub 仓库，跑通 Actions，拿到第一个 ipa，装到 iPhone
2. 本周：在 Windows 上改数据层/文案/逻辑，靠 Actions 出包验证
3. 决定长期投入时：二手 M1 Mac mini 或云 Mac，把调试闭环补上
