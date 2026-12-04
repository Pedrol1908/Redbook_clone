# 接口契约

数据来自 `justoneapi-labs/xiaohongshu-api`（JustOneAPI 第三方服务，按量计费）。**不是官方 SDK**。

## 四个接口

| 功能 | 路径 | 必填参数 |
|---|---|---|
| 笔记搜索 | `/api/xiaohongshu/search-note/v4` | `keyword` |
| 笔记详情 | `/api/xiaohongshu/get-note-detail/v6` | `noteId` |
| 笔记评论 | `/api/xiaohongshu/get-note-comment/v4` | `noteId`（可选 `cursor`） |
| 评论回复 | `/api/xiaohongshu/get-note-sub-comment/v2` | `noteId`、`commentId`（可选 `cursor`） |

所有请求额外携带 `token`（由中转服务注入）。

## 响应信封

```json
{ "code": 0, "message": "ok", "data": { } }
```

`code == 0` 才算成功。`data` 的内部结构随接口版本变化，README 明确「不假设笔记列表或游标位于固定字段」。

## 我们的应对

1. `JSONValue` 先落成通用树，再按候选键取值：
   - 列表：`items` / `notes` / `list` / `data`
   - 游标：`cursor` / `nextCursor` / `next_cursor`
   - 封面：`cover` / `image` / `coverUrl`，图集：`imageList` / `images`
2. 映射失败只丢单条（`compactMap`），不会整页崩。
3. 字段名改了只影响 `Sources/Core/Model/Models.swift` 的映射函数，UI 不动。

## Token 安全

```
App ──x-app-key──▶ 你的 Worker ──token──▶ JustOneAPI
```

- 客户端只认自己的域名（`Info.plist` 的 `RelayBaseURL`）
- 客户端把 `Info.plist` 的 `RelayAppKey` 作为 `x-app-key` 头发出（`XHSClient` + `HTTPTransport` 已接好）
- Worker 侧做路径白名单、方法白名单、`x-app-key` 校验、按 IP 限流
- Token 走 `wrangler secret put`，不进仓库、不进客户端

## 部署中转服务

```bash
cd Tools
wrangler login
wrangler secret put JUSTONEAPI_TOKEN   # JustOneAPI 付费 Token
wrangler secret put APP_KEY            # 自定义，填进 Info.plist 的 RelayAppKey
wrangler deploy                        # 配置文件 wrangler.toml 已入库
```

部署完把 `Resources/Info.plist` 的 `RelayBaseURL` 改成 Worker 域名、`RelayAppKey` 改成同一个 `APP_KEY`，再出一次包，在「我 → 数据源」里关掉样例数据。

## 失败处理

| 情况 | 客户端行为 |
|---|---|
| HTTP 429 / 5xx | 退避重试 1 次（`HTTPTransport`） |
| `code != 0` | 抛 `APIError.business`，UI 显示 message |
| 解码失败 | `APIError.decoding`，不重试 |
| 无网络 | 展示 `NoteRepository` 的 SwiftData 缓存 |
