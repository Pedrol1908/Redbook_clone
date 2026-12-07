# 原生内核开工方案（2026-12-07 定稿）

> 需求：不要官网 Web 当内核；要原版小红书的浏览页面（原版内核）+ Liquid Glass 界面 + 手机号登录；只保留浏览相关功能，省内存。

## 0. 一句话结论

先换心，再换皮：把 WKWebView 从数据链路彻底移除，改成 **JSCSigner（官方 fe-login JS，635 模块）+ URLSession 直连官方接口 + 原生 SwiftUI**。UI 继续用 iOS 26 系统 Liquid Glass。不要先动界面，先让「数据内核」脱离 WebView。

## 1. 先把「原版内核」说清楚

`D:\2022\小红书逆向源码` 是 **元数据级重建**，不是可编译源码：

| 层 | 状态 |
|---|---|
| 包结构 / 资源 / 本地化 | ✅ 完整（1,426 文件、229 个 DSL 模板、474 个 .strings） |
| 类结构（类名/父类/ivar/property） | ✅ 完整（39,322 类） |
| selector 池 | ✅ 完整（441,913 条） |
| API 路径 / 签名头 | ✅ 完整（845 条 /api/ 路径、316 域名） |
| 方法表 / 机器码 | ⛔ 加密：`__TEXT.__text` 274 MB 全部 FairPlay（cryptid=1） |

结论：

1. **字面意义的「把原版内核完整拿过来」= 搬原版 Mach-O**，必须先砸壳（越狱设备 iOS 15–17 或代砸），当前 iPhone 14 Pro / iOS 27.2 不具备条件。
2. 即使砸壳，原版是 274 MB 代码 + 39,322 类 + 9 个 framework，搬进新 App 只会更重，和「省内存」直接矛盾。
3. 所以本项目定义「原版内核」为：**官方内容协议 + 官方签名/登录/会话机制的原生实现**；UI 用原版 DSL 模板与 i18n 对齐规格，不搬二进制、不搬品牌资产。

## 2. 三条内核路线对比

| 路线 | 内容 | 可行性 | 定位 |
|---|---|---|---|
| A. 原版二进制搬运 | 解密后的 discover + 原版 UI 类 | 需砸壳；体量大；不可裁剪；改 UI 要 hook | ❌ 不作为产品路线，只作行为参考 |
| B. 原版 App 原生 API | `/api/sns/v6/homefeed` 等 + Shield/KasaSDK 签名 + dvf 设备注册 | KasaSDK 在加密区；无越狱设备无法抓包/逆算法 | ⏳ 砸壳后作为「内核升级」 |
| **C. 官方 Web API + 官方签名 JS** | `/api/sns/web/*` + fe-login 的 X-s / X-S-Common | ✅ 已具备：JSC 签名引擎已落地（build 013ec66） | ✅ **今天开工主线** |

> 路线 C 仍然是「官方接口」，不是「官网页面」。请求由原生 URLSession 发出，页面由 SwiftUI 绘制，WKWebView 不参与。

## 3. 目标架构（三层）

```
┌─────────────────────────────────────────────┐
│ UI 层  SwiftUI + Liquid Glass                │
│ Feed / Search / Detail / Comments / Login / Profile │
├─────────────────────────────────────────────┤
│ 内核层  NativeKernel                         │
│  ├─ NativeSession   cookie / a1 / webId / account │
│  ├─ JSCSigner       官方 fe-login JS → X-s / X-S-Common │
│  ├─ XHSNativeClient homefeed / search / detail / comments │
│  └─ XHSNativeLogin  send_code / check_code / login_code / activate │
├─────────────────────────────────────────────┤
│ 网络层  URLSession → edith.xiaohongshu.com    │
└─────────────────────────────────────────────┘
```

验收口径：**App 启动到刷出首页，全程不创建 WKWebView。**

## 4. 第一版接口清单（只做浏览）

| 功能 | 方法 | 路径 | 关键参数 |
|---|---|---|---|
| 首页推荐 | POST | `/api/sns/web/v1/homefeed` | cursor_score / num / refresh_type / note_index |
| 搜索笔记 | POST | `/api/sns/web/v1/search/notes` | keyword / page / page_size / search_id |
| 笔记详情 | POST | `/api/sns/web/v1/feed` | source_note_id / image_formats |
| 评论列表 | POST | `/api/sns/web/v2/comment/page` | note_id / cursor / top_comment_id |
| 子评论 | POST | `/api/sns/web/v2/comment/sub/page` | note_id / comment_id / cursor |
| 我的信息 | GET | `/api/sns/web/v2/user/me` | 无 |
| 用户笔记 | POST | `/api/sns/web/v1/user_posted` | user_id / cursor / num |
| 未读数 | GET | `/api/sns/web/unread_count` | 无 |

写操作（点赞/收藏）第一版不做；用户明确只要浏览。

## 5. 手机号登录链路（原生，无 WebView）

```
1) GET  /api/sns/web/v2/login/send_code?phone=PHONE&zone=86&type=login
2) GET  /api/sns/web/v1/login/check_code?phone=PHONE&zone=86&code=CODE
        → data.mobile_token
3) POST /api/sns/web/v1/login/code
        body: { mobile_token, zone, phone, client_public_key_base64 }
        client_public_key_base64 = X25519 公钥（32 字节 → 44 字符 base64）
        → data.session（写入 web_session cookie）、data.ssk
4) POST /api/sns/web/v1/login/activate   （激活会话）
5) GET  /api/sns/web/v2/user/me          （拉账号资料）
```

要求：

- 每个请求都经 `JSCSigner` 生成 `X-s` / `X-S-Common` / `X-t`；
- `a1` / `webId` 持久化（已有 `DeviceFingerprint`），不要每次随机；
- cookie 统一走 `HTTPCookieStorage` + `AccountVault`，不再依赖 `WKWebsiteDataStore`；
- `login/code` 从 2026-10 起需要 X25519 客户端公钥（CryptoKit `Curve25519.KeyAgreement`），响应 `data.ssk` 80 字符；
- 遇到滑块/安全验证（redcaptcha）时，才允许弹一个 **单页 WKWebView 验证层**；验证完立即销毁，不承担数据与页面渲染。

## 6. 里程碑与验收

| 里程碑 | 内容 | 验收 |
|---|---|---|
| M0 内核契约（0.5 天） | 定义 `NativeKernel` 协议；native 设为默认数据源；UI 只依赖协议 | 启动日志出现 `kernel=native`；`WebViewHost` 不在浏览链路 |
| M1 签名与设备身份（1 天） | `JSCSigner.sign(path:body:)` 公开；`JSCSignerAdapter: XHSSigner`；自检页 | 自检输出 X-s / X-S-Common，HTTP 200 |
| M2 会话与登录（1.5–2 天） | `NativeSession`、`XHSNativeLogin`、X25519、cookie 持久化 | 收码 → 登录 → 杀进程重启仍登录 |
| M3 浏览闭环（2–3 天） | Feed / Search / Detail / Comments 全部走 `XHSNativeClient` | 四页均无 WebView；首屏 ≥20 卡；评论可翻页 |
| M4 液态玻璃与精简（1–2 天） | Dock / 导航 / 搜索 / 详情操作条玻璃；删除购物/发布/消息 Tab | 降低透明度降级正常；60fps |
| M5 出包与真机（1 天） | GitHub Actions unsigned IPA → Minis 签装；或 xtool 本地探针 | 真机安装启动，连续使用 10 分钟不崩 |

## 7. 代码改造清单（从现有工程出发）

| 文件 | 动作 |
|---|---|
| `Sources/App/RootTabView.swift` | 去掉常驻 `WebViewHost`；Tab 精简为 首页 / 搜索 / 我 |
| `Sources/App/AppEnvironment.swift` | 删除 bootstrap 对 WebView 的等待；`makeRepository` 默认走 native；注入 `NativeSession` |
| `Sources/Core/Native/JSCSigner.swift` | 增加公开 `sign(path:body:) async`，保持现有自检 |
| `Sources/Core/Native/XHSSignature.swift` | 新增 `JSCSignerAdapter`，作为默认 `XHSSigner` |
| `Sources/Core/Native/XHSNativeClient.swift` | 补 user/me、user_posted；错误码区分签名/登录/风控 |
| `XHSNativeLogin`（M2 新增文件） | send_code / check_code / login_code / activate；X25519 |
| `Sources/Core/Store/AccountStore.swift` + `Sources/Core/WebBridge/CookieVault.swift` | cookie 从 URLSession 响应写入 AccountVault；保留多账号 |
| `Sources/Features/Login/*` | 默认原生手机号；WebView 仅作验证兜底 |
| `Sources/Features/Settings/SettingsView.swift` | 更新「接口来源」文案；保留签名自检 |
| `Sources/Core/WebBridge/*` | 从主链路移除；保留文件作为调试兜底，不参与启动 |

## 8. 明确不做

- 不搬原版 Mach-O、不抄小红书品牌资产与配色（保持现有非品牌视觉）。
- 不做发布、私信、直播、购物、电商。
- 不先做复杂动效再补数据；先内核后界面。

## 9. 构建链

- 默认：GitHub Actions `macos-26` → unsigned IPA → 手机 Minis 签名安装（现有流程可用，run #64 已成功）。
- 可选：xtool 2.0 beta 在 Windows 本地构建（支持 SwiftPM，2.0 支持 Xcode 项目）。先用 hello 工程验证 SwiftUI + iOS 26 SDK，再决定是否迁移；不阻塞主线。

## 10. 今天就能执行的三件事

1. 在 `JSCSigner` 上加 `sign(path:body:)` 与 `JSCSignerAdapter`，设备上跑自检，确认 `/api/sns/web/v1/homefeed` 返回 200。
2. 写 `XHSNativeLogin` 的 send_code / check_code 两个方法，用真实手机号走一次「收码」验证（不提交验证码）。
3. 把 `RootTabView` 的常驻 WebView 改成仅调试开关；确认 App 启动不再创建 WKWebView。
