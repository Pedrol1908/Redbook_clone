# 没有 Mac 怎么编译

结论先说：**iOS 应用不能靠 Windows 本地编译出可安装的包**。SwiftUI/UIKit 的链接、签名、模拟器都绑在 Xcode 上，而 Xcode 只跑在 macOS。但"没有 Mac"不等于"做不了"，现在有四条现实路线——前三条借别人的 Mac，第四条让 iPhone 自己干。

## 路线对比

| 路线 | 成本 | 能否装到 iPhone | 编译侧天花板 | 适用场景 |
|---|---|---|---|---|
| **A. GitHub Actions macOS runner** | 免费（公开仓库无限；私有仓库每月 2000 分钟，macOS 按 10 倍计费） | 能（产出未签名 ipa，再签） | 完整 Xcode + 完整 SDK | ✅ 首选，改代码 → push → 拿包 |
| B. 云 Mac 租用 | 按小时/按月，以官网为准 | 能（直接 Xcode 真机调试） | 完整 | 需要断点调试、Instruments、改 UI 频繁 |
| C. 二手 Mac mini | 一次性硬件投入 | 能 | 完整 | 长期做 iOS 开发 |
| **D. iPhone 端 Minis（iSH）+ ios-dev skill** | 免费，但要 Surge ≥5.23.0 或 LocalDevVPN，外加一次性配对文件 | 能（已实测：编译 → 签名 → 装机 → 回读） | ObjC/C 完整；Swift 到 UIKit/WebKit 级（已实测）；**SwiftUI / Asset Catalog 未验证** | 手机上直签直装、砸壳 IPA 重签、Hello 级小工程闭环 |

**明确不可行的**：Windows 本地交叉编译 SwiftUI App。WSL + Theos 只能编越狱插件/命令行工具，拿不到 UIKit/SwiftUI 的完整链接与签名链；Darling 跑不起 Xcode。别在这上面耗时间。

## 路线 A：GitHub Actions（已配好）

工程里已经放了 `.github/workflows/ios-unsigned-ipa.yml`：

1. 把仓库推到 GitHub
2. 仓库 → Actions → **Build unsigned IPA** → Run workflow
3. 跑完在 Artifacts 里下载 `XHSClone-unsigned-ipa`
4. 签名安装（见下，路线 A 的下半段）

workflow 做的事：`brew install xcodegen` → `xcodegen generate` → `xcodebuild`（`CODE_SIGNING_ALLOWED=NO`）→ 打 `Payload/` 成 ipa → 上传。全程约 5–10 分钟。

第一次跑如果失败，八成是这两个原因：

- runner 的 Xcode 版本低于工程要求的 SDK → workflow 已固定 `runs-on: macos-26` 并自动选最新的 `/Applications/Xcode*.app`；如果还报 SDK 不够，把 `runs-on` 换成更新的 `macos-*`
- `xcodegen` 找不到 `Resources` 里的文件 → 检查 `project.yml` 的 `sources` 路径

## 签名与安装：两条可选

拿到未签名 ipa 后，签名这一步有两个落点，二选一。

### 落点 1：Windows + 数据线（传统做法）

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

### 落点 2：手机上直接签装（路线 D，见下）

把 ipa 传到手机，用 Minis 里的 `mk.py` / `install_ipa.py` 在本机完成签名 + 安装 + 回读。不需要 Windows、不需要数据线。

## 路线 D：iPhone 端 Minis（iSH）编译 / 签名 / 直装

来源：`OpenMinis/MinisSkills` 仓库的 `ios-dev` skill（MIT）。整条链路跑在手机的 iSH（Alpine aarch64）里：

```
compile (clang 或 swift-frontend + lld) → 打 IPA → 签名 (开发证书 + 描述文件) → 经 10.7.0.1 回环安装 (pymobiledevice3) → 回读 App 列表验证
```

### 已实测 / 未验证（skill 自带的诚实清单）

| 状态 | 内容 |
|---|---|
| ✅ 真机实测 | 编译 → p12 签名 → 装机 → 回读；**Swift App**（UIKit + WKWebView 浏览器）在手机上编译、安装、启动、10 秒后仍在运行；Surge 回环；Apple ID 短信 2FA 登录 → Xcode token；注册设备 / 建证书 / 建 App ID / 生成描述文件；回环握手与 `installation_proxy`；砸壳 IPA 重签安装；Mac 上用 `pair_host` 生成配对文件 |
| ⚠️ 未验证 | LocalDevVPN / Clash Mi 作为回环（只读过源码）；手机设置页发现广播的"配对"条目；脚本化触摸注入；Android / Windows 等价流程 |
| 📌 实测版本 | iOS 27.0.1 / 27.1 · Surge 5.23.0 · pymobiledevice3 11.35.0 · pmd-pytcp 0.3.8 · rcodesign 0.29.0 · clang 19.1.4 · Node 22 · Python 3.12 · SDK `iPhoneOS26.5.sdk` / `iPhoneOS27.1.sdk` |

### 前置条件

| 条件 | 说明 |
|---|---|
| 运行环境 | Minis 的 iSH（Alpine, aarch64）。脚本多数也能跑在普通 Linux，但**回环握手、`minis-bonjour`、手机给自己配对只在手机上成立** |
| 目标设备 | **iOS 17+（RemotePairing）**；实测 iPhone19,2 / iOS 27.0.1 与 iPhone19,4 / iOS 27.1 |
| 账号 | 免费 Apple ID：skill 内登录流程可自动拿证书（7 天描述文件、受限 App ID）。付费账号：**不支持登录**，自带 p12 + 描述文件，设 `IOSDEV_P12_PASS` 后用 `mk.py` 直接签 |
| 网络 | 手机**必须在 Wi-Fi**；需要一个把 `10.7.0.1` 路由回本机的回环 VPN（Surge ≥5.23.0 或 LocalDevVPN）；同一时间只能开一个 VPN |
| 可编译语言 | ObjC / C（clang）；**Swift** 走 ish-pkgs 的 `apk add swift`（Swift 6.4.2）。**没有 Storyboard / Asset Catalog 编译器** |
| 配对文件 | RemotePairing 格式 plist（`identifier/private_key/public_key`），旧的 lockdown 记录无效 |

### 最短路径

```sh
# 0. 只读自检：工具链 / SDK / p12 / token / profile / Surge / 配对文件，逐项 ✅⚠️❌
python3 scripts/doctor.py
python3 scripts/doctor.py --device        # 再跑一次真机回环握手

# 1. 依赖
apk add clang lld llvm19 openssl zip nodejs py3-yaml py3-cryptography swift
pip install websockets 'pymobiledevice3>=11.34' pmd-pytcp
python3 scripts/install_sdk.py            # 默认装 iPhoneOS26.5.sdk 到 ~/.ios-sdk/

# 2. 账号 → 证书（免费 Apple ID；付费账号跳过这步，直接给 p12）
python3 scripts/gsa.py login
python3 scripts/devsvc.py ...             # 列设备 / 注册设备 / 生成 key+CSR / 申请证书 / 建 App ID / 生成描述文件 / 组 p12

# 3. 编译 → 签名 → 装机 → 回读（一条命令）
export IOSDEV_PAIRING_FILE=~/.cdtk/pairing/<name>.plist
python3 scripts/mk.py /tmp/myapp --check     # 只编译，不装
python3 scripts/mk.py /tmp/myapp --install   # 预检 + 签名 + 安装 + 回读

# 4. 续期（免费账号描述文件 7 天到期）
python3 scripts/devsvc.py renew-profile
```

工程描述文件 `project.yaml`：

```yaml
name: MyApp
bundle_id: com.example.myapp    # 用你描述文件授权的标识符；免费账号建议 XTL-<team ID>.xxx
language: swift                # auto（默认）/ swift / objc（含 C）
# sdk: /path/to/iPhoneOS.sdk   # 可选；默认按 IOSDEV_SDK → 已安装 SDK 解析
sources: [src/*.swift]
frameworks: [UIKit, Foundation, WebKit]
swift_version: "5"
swift_optimize: true
sign:
  mode: adhoc                  # 只做结构测试；真机安装要配自己的 p12/profile
```

### 对 XHSClone 的逐项判定

| XHSClone 依赖 | Minis 侧状况 | 结论 |
|---|---|---|
| Swift 语言 | `apk add swift`（6.4.2），首次编 SDK 模块缓存 5–15 分钟，之后小工程 ≈15 秒 | ✅ |
| UIKit / WebKit / Foundation | 已真机实测（`assets/browser`：UIKit + WKWebView） | ✅ |
| **SwiftUI** | 无实测样本；`frameworks:` 可以列 SwiftUI，能否 import 未验证 | ⚠️ 需探针 |
| **SwiftData / `Model` / `Observable` 宏** | Linux swift 工具链的宏插件（SwiftDataMacros / ObservationMacros）是否随包分发未验证 | ⚠️ 高风险，宏缺失直接编不过 |
| **Assets.xcassets / AppIcon** | 明确不支持 Asset Catalog 编译器 | ❌ 需绕：去掉 asset catalog，改用散装 PNG + Info.plist 的 `CFBundleIcons` |
| Storyboard | 不支持 | ➖ 本工程本来就没用 |
| iOS 26 SDK | `install_sdk.py` 可装 `iPhoneOS26.5.sdk` | ✅ |
| iOS 27 SDK | `.tbd` 掉了 arm64 slice（安装器自动改写 targets），且强制 UIScene 生命周期 | ⚠️ 与 iOS 26 工程差异大 |

**结论：XHSClone 的编译留在 CI，签名装机可以搬到手机。** 这是这条路线对本项目最实际的用法——Actions 产出 unsigned IPA → 下载到手机 → 本机签装，Windows、数据线、Sideloadly 全部可以不要。

顺带：skill 已实测**砸壳 IPA 重签安装**，这条对 `re/xhs957` 那套逆向产物是可用的。

### 真要在手机上编 XHSClone，先跑四级探针

1. `assets/hello`（ObjC）→ 验证签名 + 装机 + 回读链路
2. `assets/browser`（Swift UIKit）→ 验证 swift-frontend + SDK 模块缓存
3. 建一个只有 `import SwiftUI` + 一个 `struct ContentView: View` 的 3 文件工程，`mk.py --check` → 验证 SwiftUI 能否过
4. 再加一个 `Model` 类 → 验证 SwiftData 宏是否可用

四级全绿才谈把工程搬上来，否则不要动 CI。

### 代价与风险（先想清楚）

- 免费 Apple ID：证书约 1 年，**描述文件只有 7 天**，到期要 renew 重签
- 账号流程走 **Apple 私有端点**（逆向自 xtool）+ 第三方公共 Anisette 服务：随时可能失效、被限流（实测见过 `-22421`、`-80045`）；**别用主账号**，一次只跑一遍完整流程
- 会真实在你账号上创建证书 / App ID / 描述文件 / 设备记录；免费账号的设备记录**不能自由删除**；吊销证书不可逆，会连带废掉用它的其他设备
- 必须：手机在 Wi-Fi、开发者模式开启、只开一个回环 VPN
- iSH 是模拟执行：首次 Swift 编译 5–15 分钟，大工程会很慢很烫；`mk.py` 默认吞掉所有 warning，"编过了"≠"没问题"
- 同 Bundle ID 安装会**覆盖**已有 App
- 配对文件 / p12 / `~/.ios-signer/` 全是密钥：不进 git、不同步、不打印

## 这条路线的代价（先想清楚）

| 能做 | 做不到 |
|---|---|
| 编译、打包、装机、看崩溃日志 | Xcode 断点调试、View Hierarchy、Instruments 性能分析 |
| 改代码后 5 分钟出新包（CI）或手机上直接出包（路线 D） | iOS 模拟器（要 macOS） |
| 多人协作 / 自动出包 | SwiftUI Preview 实时预览 |

所以实际开发节奏是：**Windows 上写代码 → 云端编译（或手机端编译）→ 装机验证**。UI 迭代会比较慢，建议先把逻辑和数据层在 fixture 上跑通，再集中调界面。

## 如果只是想在电脑上"看看界面"

没有模拟器也有折中：

1. 把 `Features/*` 的 View 抽成纯数据驱动，用 SwiftUI 的 `#Preview` 写快照 —— 仍需 macOS 渲染
2. 用 Figma 按 `Docs/architecture-mapping.md` 的卡片字段画静态稿，先对视觉
3. 真机是唯一能验证玻璃效果、滚动手感的地方

## 建议的推进顺序

1. 今天：建 GitHub 仓库，跑通 Actions，拿到第一个 ipa，装到 iPhone
2. 本周：在 Windows 上改数据层/文案/逻辑，靠 Actions 出包验证
3. 想摆脱数据线：手机装 Minis，跑通 `ios-dev` 的 `assets/hello`，之后 CI 出包 → 手机签装
4. 决定长期投入时：二手 M1 Mac mini 或云 Mac，把调试闭环补上
