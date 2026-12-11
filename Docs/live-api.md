# 真实接口接入（纯 Swift 签名）

## 结论先说

签名层已打通并在真实服务上验证：`POST /api/sns/web/v1/homefeed` 返回 `code = 0`，
翻页带 `cursor_score` 后 0 重复。纯 Swift 实现在 `Sources/Core/Native/XhsSigner.swift`。

这一轮把它接进了工程：签名器换成纯 Swift，首页从"关键词为空的搜索"改成真正的 cursor 推荐流。

## 三个头，缺一不可

| 头 | 来源 | 说明 |
|---|---|---|
| `x-s` | 纯 Swift `XhsSigner` | 每请求一次，与 url + body + 时间戳绑定 |
| `x-t` | 纯 Swift `XhsSigner` | 毫秒时间戳 |
| `x-s-common` | `XhsCommonStore`（JSCSigner 取一次后缓存） | 设备指纹，按 a1 稳定 |

实测二分：只带 `x-s` + `x-t` 返回 `code=300011`；补上 `x-s-common` 立刻 `code=0`。
`x-mns` / `xy-direction` / `x-b3-traceid` 都是可选的。

## 算法（照抄别改）

1. `content = uri + body`（POST），或 `uri + "?" + query`（GET）
2. `digest = md5_hex(content)`
3. 组 144 字节载荷：版本 `[121,104,96,41]` + seed + 毫秒时间戳 + 指纹字段 + md5 前 8 字节异或 seed + a1 + appID + 环境表 + a3
4. 与 144 字节密钥循环异或
5. 标准 Base64 后换 X3 字母表
6. 前缀 `XYS_`

固定随机源后与参考实现逐字节比对：载荷 144/144 一致，最终字符串 192/192 一致。

## 工程接线（已完成）

| 改动 | 文件 |
|---|---|
| 纯 Swift 签名器 | `Sources/Core/Native/XhsSigner.swift` |
| 接进 `XHSSigner` 契约 + `x-s-common` 缓存 | `Sources/Core/Native/SwiftSignerAdapter.swift` |
| 工厂新增 `SignatureFactory.swiftNative()` | `Sources/Core/Native/XHSSignature.swift` |
| 契约新增 `homeFeed(cursor:page:)`（带默认实现） | `Sources/Core/Network/XHSAPI.swift` |
| cursor 版推荐流 | `Sources/Core/Native/XHSNativeClient.swift` |
| 仓储新增 `feedPage(cursor:page:)` | `Sources/Core/Store/NoteRepository.swift` |
| native 内核改用 Swift 签名 | `Sources/Core/Kernel/NativeKernel.swift` |

UI 不需要改：`XHSAPI` 的默认实现让 Fixture / 中转服务照旧工作，
只有 `XHSNativeClient` 走了真正的 cursor 分页。

## 单测向量（在 Mac 上跑这一条就能确认移植正确）

固定输入：

- `uri` = `/api/sns/web/v1/homefeed`
- `body` = `{"cursor_score":"","num":18}`
- `timestamp` = `1797000000`
- `entropy` = `seed 0x12345678, timeOffset 30, sequence 20, windowProps 1100`

期望的 `x-s`（`XYS_` 之后 192 字符）：

```
gRaKqMGsr9G2UBgYvD0idn4s8xChR85V7KjxYGYH2jnp7I4dEYmmM/+JI/3QyY5OuXz9bdNHg0hju8n+NXrzSz3Fm2ihNU1QwHH1Vu9AEg61Kddh+mDA0JHKXS0pUET15+MCnpsRzRJPUaT3l2nKSndVZlciE0JRIk0OHNRRTMc1cDjb4d0EEXXg6cPmG2d3
```

`x-t` 应为 `1797000000000`。

## 已验证 / 待联调

| 能力 | 端点 | 状态 |
|---|---|---|
| 首页推荐流 | `/api/sns/web/v1/homefeed` | 真实环境 code=0，翻页 0 重复 |
| 笔记详情 | `/api/sns/web/v1/feed` | code=0，必须带 `xsec_token` |
| 搜索 | `/api/sns/web/v1/search/notes` | 参数按 Web 端对齐，未真机验证 |
| 评论 / 楼中楼 | `/api/sns/web/v2/comment/page` | 同上 |

## 两个坑

1. 笔记详情必须带 `xsec_token`（在 feed item 里），否则 `461 / 300031`。
2. 签名用的 a1 必须和 Cookie 里的 a1 是同一个值，否则服务端判成两台设备，homefeed 稳定 406。
   `NativeSession.cookies()` 已按 `DeviceFingerprint` 对齐这件事，别绕过它。
## 无限下拉（Feed 接线）

之前首页是借 `searchPage(keyword:)` 拼的，`cursor_score` 永远写死空字符串 ——
翻页等于重复拉第一页。现在改成了 cursor 型：

| 位置 | 改动 |
|---|---|
| `NotePage` | 新增 `cursor: String?`，承载服务端返回的 `cursor_score` |
| `XHSNativeClient.homeFeed` | 返回 `cursor`，首屏 nil |
| `FeedViewModel` | 新增 `feedCursor`；`load` 结束时写入，`loadMore` 时回传 |
| `FeedViewModel.usesCursorFeed` | 只有「发现/推荐」走 cursor，关注/同城/话题仍是 page |

`loadMore` 的策略是「cursor 优先、page 兜底」：

- 拿到 cursor 走 `repository.feedPage(cursor:page:)`
- 拿不到（fixture / 中转 / 网页兜底）自动退回 `searchPage(keyword:page:)`

所以 UI 只有一条路径，数据源换了不用改视图。滚动触发用的是 FeedView 里已有的
`.onScrollVisibilityChange(threshold: 0.6)`，没有新增手势或计时器。

## 校验

本机没有 Swift 工具链，`Tools/check.py` 只做括号配平和类型引用检查（PROBLEMS: none）。
真实编译与真机验证需要在 Mac 或 GitHub Actions 上跑。
