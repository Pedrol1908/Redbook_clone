# 小红书原生 API 地图（来自逆向产物）

来源：`D:\2022\小红书逆向源码\05_接口\api_paths.txt`（845 条明文路径），
配套报告：`00_报告/report.md`（目标 App：com.xingin.discover 9.57 / 9570853）。

## 能拿到什么

- **845 条 `/api/` 路径**（全部来自 `__RODATA.__cstring` 明文段）
- 39,322 个类名（Swift 20,179 / ObjC 19,143）、441,913 条 selector 字符串、79,401 条 CFString
- 签名相关头名字（明文）：`X-XHS-Algorithm-Session`、`x-mini-sig`、`x-mini-mua`、`x-mini-gid`、
  `x-legacy-sid/fid/did`、`xy-common-params`、`xy-platform-info`、`xy-tt`、`shield`

## 拿不到什么

主二进制是 **FairPlay 加密**（cryptid=1）：

| 段 | 大小 | 状态 |
|---|---|---|
| `__TEXT.__text` | 274,521,628 B | **加密**（代码实现） |
| `__TEXT.__objc_methlist` | 8,020,628 B | **加密**（方法签名表） |
| `__RODATA` / `__DATA` / `__DATA_CONST` | 明文 | 类名、ivar、property、字符串可读 |

所以 class-dump 出来的方法是噪声（`cnt=1319193135`）。
签名算法在 `KasaSDK`（8.5 MB 自有安全 SDK）里，同样是加密段。

## 路径分类

| 模块 | 条数 |
|---|---|
| 首页 Feed | 38 |
| 搜索 | 36 |
| 笔记 | 92 |
| 评论 | 31 |
| 用户与关系 | 122 |
| 私信 IM | 84 |
| 登录与设备校验 | 37 |
| 电商 | 35 |
| 直播 | 132 |
| 增长/活动 | 13 |
| Edith 网关 | 4 |
| 基础 v1 | 4 |
| 其他 | 217 |

## 关键接口

### 首页 Feed（38）
- `/api/sns/v6/homefeed`

### 搜索（36）
- `/api/sns/v10/search/notes`

### 笔记（92）
- `/api/sns/v1/note/like`
- `/api/sns/v1/note/collect`

### 评论（31）
- `/api/sns/capa/support/comment/guide_action`
- `/api/sns/red/live/app/comment/v1/user_violation`
- `/api/sns/v1/circle/:circleId/comment`
- `/api/sns/v1/circle/comment/dislike`
- `/api/sns/v1/circle/comment/like`
- `/api/sns/v1/comment/cancel_shake`
- `/api/sns/v1/comment/delete`
- `/api/sns/v1/comment/dislike`

### 用户与关系（122）
- `/api/sns/agentspark/user/list_collects`
- `/api/sns/agentspark/user_cancel_collect`
- `/api/sns/red/live/app/fansgroup/v1/switch`
- `/api/sns/red/live/app/fansgroup/v1/update/group_name`
- `/api/sns/red/live/app/v1/fans_group/sign_in`
- `/api/sns/red/live/app/v1/line/switch_emphasize_user`
- `/api/sns/v1/board/follow`
- `/api/sns/v1/board/share_board/remove_user`

### 私信 IM（84）
- `/api/im/chat/get_unread`
- `/api/im/chats/group`

### 登录与设备校验（37）
- `/api/v1/register/ios`
- `/api/v1/profile/ios`

### 电商（35）
- `/api/1/order/infopay`
- `/api/edith/cs/pre-order/message-card/click`
- `/api/preorder/is_match_preorder_condition`
- `/api/preorder/live_card_refresh`
- `/api/sns/open/personal_page_tab/goods_list`
- `/api/sns/red/live/app/v1/mall/goods_explain/end_explain`
- `/api/sns/red/live/app/v1/mall/goods_explain/make_request_explain_goods_switch`
- `/api/sns/red/live/app/v1/mall/goods_explain/start_explain`

### 直播（132）
- `/api/sns/red/live/app/activity/v1/world/cup26/incidents`
- `/api/sns/red/live/app/base/v1/before-stop-info`
- `/api/sns/red/live/app/base/v1/report_received_msg`
- `/api/sns/red/live/app/base/v1/room/viewer_list`
- `/api/sns/red/live/app/base/v1/room_frame`
- `/api/sns/red/live/app/charge_panel`
- `/api/sns/red/live/app/draw/lucky_draws`
- `/api/sns/red/live/app/family/v1/expression/query`

### 增长/活动（13）
- `/api/growth/beethoven/action`
- `/api/growth/beethoven/nuc_browse_report`
- `/api/growth/beethoven/nuc_reach_decide`
- `/api/growth/beethoven/query`
- `/api/growth/mozart/config/query_list`
- `/api/growth/schubert/anti/originalinfo`
- `/api/growth/schubert/board/config`
- `/api/growth/schubert/share/content`

### Edith 网关（4）
- `/api/edith/ads/social/invert/event`
- `/api/edith/ads/social/jssdk/code-package/validate`
- `/api/edith/ads/social/jssdk/page/tool_info`
- `/api/edith/cs/sns/grey`

### 基础 v1（4）
- `/api/v1/cfg/ios`
- `/api/v1/diff/record/simpleGet`
- `/api/v1/messages/store/read`
- `/api/v1/prb/ios`

### 其他（217）
- `/api/ads/material/guide`
- `/api/bridge/api_info/app`
- `/api/diff/record/simpleGet`
- `/api/fe/rn/chunk`
- `/api/feresource/v1/web`
- `/api/friends/v1/info/extra`
- `/api/friends/v1/info/self`
- `/api/happy/v1/get_cap`

## 要真正调通还缺三样

1. **签名**：`shield` / `x-mini-sig` / `xy-common-params` 每请求都变，必须实时算；算法在加密的 KasaSDK 里。
2. **设备指纹**：`/api/v1/dvf/{gch,vas,vat,vac}` + `/api/v1/register/ios`，服务端校验设备，缺一项就 406 / code -101。
3. **版本对抗**：App 每次发版签名参数都可能变，需要持续跟进。

## 可行的获取路线（按成本排序）

1. **动态抓包（最实用）**：越狱设备 + Frida hook `NSURLSession` / `AFHTTPSessionManager`，直接看真实 header 与 body。签名不用复现，hook 入口拿输出即可。
2. **解密后静态分析**：砸壳 → `__TEXT` 变明文 → 重跑 class-dump → 拿到方法签名与实现，再逆签名算法。
3. **直接 hook 转发**：越狱环境里让原版 App 代发请求，自己的 App 只做 UI（强依赖越狱，不能上架）。
4. **官方开放平台**：只有 `basic_info` 与 OAuth，没有内容接口。

## 对 XHSClone 的意义

当前走网页 DOM，是因为它绕开了上面三样东西（签名、指纹、版本对抗）。
原生 API 的价值在于稳定与字段完整（POI、私信、发布），但代价是要维护一套签名与设备指纹。
两条路的取舍：**DOM 便宜但脆，原生 API 稳但贵。**
