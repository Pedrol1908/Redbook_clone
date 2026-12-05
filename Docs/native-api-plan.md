# 原生 API 落地计划

目标：把 XHSClone 的数据层从「网页 DOM」换成「原生接口」，以便功能可以随时增删。

## 现状（已完成的部分）

代码已落地，默认关闭，不影响现有网页数据源：

| 文件 | 作用 |
|---|---|
| `Sources/Core/Native/XHSSignature.swift` | 签名抽象：`XHSSigner` 协议 + 模板 / 伴生进程 / 未配置三种实现 |
| `Sources/Core/Native/DeviceFingerprint.swift` | a1 / webId / deviceId 持久化（重启不换设备，避免被判新设备） |
| `Sources/Core/Native/XHSNativeClient.swift` | 原生 API 数据源骨架，实现 `XHSAPI` 五个方法 |
| `Tools/frida/xhs-capture.js` | 越狱设备抓包：hook `NSURLSession` 与 `NSMutableURLRequest.setValue` |
| `Tools/analyze_capture.py` | 分析抓包：按接口列出「固定 / 每次变 / 部分出现」的头，直接给结论 |
| 设置 → 原生 API（实验） | 开关、签名模板输入、伴生进程地址 |

**当前状态：骨架能编译能运行，但没有签名就调不通——这是设计如此，不静默失败。**

## 第一步：抓一次真实请求（必须先做）

1. 越狱设备装 Frida（或 `frida-server`），确认 `frida-ps -U` 能看到设备。
2. 推脚本并注入：

```bash
frida -U -f com.xingin.discover -l Tools/frida/xhs-capture.js --no-pause
```

3. 在 App 里刷首页、点进一篇笔记、看评论、搜索一次。
4. 取回 `/var/mobile/Media/xhs-capture.jsonl`（Filza / scp / ifuse 都行）。

## 第二步：判断签名能不能固化

```bash
python Tools/analyze_capture.py xhs-capture.jsonl
```

脚本会给每个接口下结论：

- **「可以用抓包模板固化」** → 把该接口的固定头（含 `shield` / `x-s` / `x-s-common`）整段 JSON 粘进「设置 → 签名模板 JSON」，打开「使用原生接口」即可。
- **「必须实时签名，模板不可用」** → 说明 `shield` / `xy-tt` 等每次都变，需要走第三步。

判断依据：`shield` 与 `x-s` 若在同一接口的多次请求里取值不同，就必然带时间戳或随机数，模板一定失败。

## 第三步：如果必须实时签名

两条路，按成本排序：

### A. 伴生进程（推荐先试）

在越狱机上跑一个本地 HTTP 服务，收到 `{path, method, body}` 后调用 Frida 脚本让原版 App 的签名函数算一次，返回 header。

- 优点：不用逆算法，官方更新也不用改。
- 缺点：依赖一台常开的越狱设备。
- XHSClone 侧已支持：设置里填伴生进程地址即可（`SidecarSigner`）。

### B. 逆 KasaSDK

- 砸壳拿明文 `__TEXT`，重跑 class-dump，定位 `KasaSDK` 里的签名入口。
- 常见形态：HMAC / AES + 时间戳 + 设备指纹拼接，参数表在 `__objc_const`。
- 成本：高，且每次 App 大版本可能变。

## 第四步：补参数结构

`XHSNativeClient` 里的 payload 是按公开资料推测的骨架，必须用抓包的真实 body 替换：

| 接口 | 要确认的字段 |
|---|---|
| `/api/sns/v6/homefeed` | `cursor_score`、`num`、`refresh_type`、`note_index`、`image_formats` |
| `/api/sns/v10/search/notes` | `keyword`、`page`、`page_size`、`search_id`、`sort`、`note_type` |
| `/api/sns/v1/note/detail` | `note_id`、`xsec_token`、`xsec_source` |
| `/api/sns/v2/comment/page` | `note_id`、`cursor`、`top_comment_id`、`image_formats` |

改一处：`Sources/Core/Native/XHSNativeClient.swift` 的 `payload` 字典。
路径集中在 `XHSEndpoints`，改版时只动这一个 enum。

## 第五步：切换与回滚

设置 → 原生 API（实验）：

- 打开「使用原生接口」→ `AppEnvironment.makeRepository` 走 `XHSNativeClient`
- 关闭 → 立刻回到网页数据源，不需要重装

这就是「功能随时实现或抛弃」的落地方式：数据源是可替换的，UI 层完全不感知。

## 风险清单

| 风险 | 影响 | 缓解 |
|---|---|---|
| 签名算法变更 | 全部接口 406 | 伴生进程方案可绕过；模板方案会失效，需重抓 |
| 设备指纹被标记 | 账号风控 | a1/webId 持久化、不频繁切换 |
| 参数结构变更 | 单个接口解析失败 | 路径与 payload 集中管理，改一处 |
| 未登录调用 | code -101 | 复用网页登录态 cookie（已实现） |

## 验收标准

1. `analyze_capture.py` 对 `/api/sns/v6/homefeed` 给出明确结论（能固化 / 不能固化）。
2. 设置里配好签名后，打开原生接口开关，首页能出卡片。
3. 关闭开关，网页数据源仍然正常。
4. 任意接口失败时，错误信息能指出是签名、参数还是登录态问题。
