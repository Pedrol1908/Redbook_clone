# XHSClone

小红书风格的原生 iOS 客户端（**只读浏览版**）。SwiftUI + **iOS 26 起**，直接用系统 Liquid Glass（系统 TabView + `.glassEffect`）。

> **2026-12-07 内核转向**：浏览链路改为「官方接口 + JSC 签名 + 原生 SwiftUI」，不再以官网 Web（WKWebView）当内核。开工顺序、接口清单与验收标准见 [Docs/native-kernel-start-plan.md](Docs/native-kernel-start-plan.md)。

- 数据源：JustOneAPI 小红书只读四接口（搜索 / 详情 / 评论 / 回复），经自建中转服务转发，客户端不持有 Token
- 设计参考：Apple *Graphics, Drawing and Animation*、*Adopting Liquid Glass*
- 工程结构参考：MeloX（仅借鉴分层与多端组织，未复制任何 GPLv3 代码）
- 信息架构参考：`D:\2022\小红书逆向源码`（类模块划分、API 路径地图、卡片 DSL 契约、本地化文案）

## 快速开始

**有 Mac：**

```bash
brew install xcodegen          # 只需一次
cd XHSClone
xcodegen generate              # 生成 XHSClone.xcodeproj
open XHSClone.xcodeproj
```

**没有 Mac：** 四条路线，见 `Docs/build-without-mac.md`。默认走 GitHub Actions 出未签名 ipa（`.github/workflows/ios-unsigned-ipa.yml` 已配好），签名装机二选一：Windows + Sideloadly，或在 iPhone 上用 Minis（iSH）的 `ios-dev` skill 本机直签直装（不需要数据线）。

默认 `AppSettings.useFixtures = true`，直接跑起来看到的是 `Resources/Fixtures` 里的样例数据，不消耗接口额度。
要接真实数据：部署 `Tools/relay-worker.js`，把 `Resources/Info.plist` 的 `RelayBaseURL` 改成你的 Worker 域名，然后在「我 → 数据源」里关掉样例数据。

## 里程碑状态

| 里程碑 | 内容 | 状态 |
|---|---|---|
| M0 | 工程骨架、分层、依赖注入、设计 token | ✅ |
| M1 | 四接口客户端、容错解码、SwiftData 缓存、fixture 数据源、中转服务 | ✅ |
| M2 | 双列瀑布流、笔记详情、图集、评论分页、图片降采样 + 两级缓存 | ✅ |
| M3 | 玻璃层抽象、辅助功能降级 | ✅（iOS 26 系统玻璃，见 Docs/liquid-glass.md） |
| M4 | 埋点对齐、空/错/加载态、深色模式、文档 | ✅ |
| M5 | 迁移 iOS 26 SDK、系统 TabView + 滚动收起、图标、CI 出包 | ✅ |

## 目录

```
Sources/
├─ App/                 XHSCloneApp、RootTabView、AppEnvironment（DI + 数据源切换）
├─ Core/
│  ├─ Network/          XHSAPI 协议、XHSClient（远端）、FixtureClient（本地）、Endpoint、HTTPTransport
│  ├─ Model/            JSONValue（容错解码）、Note/NoteDetail/Comment
│  ├─ Store/            Persistence（SwiftData）、NoteRepository、ImageLoader（downsample + 两级缓存）
│  └─ Telemetry/        Telemetry（point_id / module_id / target_type）
├─ DesignSystem/        Theme、GlassBackground、WaterfallLayout、FlowLayout、RemoteImage
└─ Features/            Feed、Search、Detail、Comments、Profile、Placeholder
Resources/              Info.plist、Assets.xcassets、Fixtures/*.json
Tools/                  relay-worker.js（Cloudflare Worker，隐藏 Token + 限流）
Docs/                   api-contract、liquid-glass、architecture-mapping、m0-m4-checklist
```

## 验证状态（离线可做部分已做）

本机是 Windows，没有 Swift/Xcode 工具链，**未做编译验证**。已执行的自检（`Tools/check.py`、`Tools/doccheck.py`）：

| 检查项 | 结果 |
|---|---|
| Swift 文件数 / 代码行 | 35 个文件 / 1784 行 |
| 括号配平（忽略字符串与注释） | 全部通过 |
| 类型声明唯一性 | 55 个类型，无重名 |
| 引用但未定义的类型 | 0 |
| Fixture JSON 可解析且 `code == 0` | 3/3 |
| 文档里引用的文件路径 | 16 处全部存在 |
| project.yml 结构 | 无 tab、targets 完整、Swift 5 语言模式 |

未做、需要 Mac 的：`xcodegen generate` 后首次编译、真机 60fps 回归、iOS 26 玻璃效果实机确认。

## 边界

- 只读：不做登录、发布、点赞、私信（第三方接口不提供）
- 不搬品牌资产：App 名、图标、主色都与小红书不同
- 接口随时可能变：`JSONValue` 容错解码 + 多候选键，字段改名不会直接崩
