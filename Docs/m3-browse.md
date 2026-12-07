# M3 浏览闭环（2026-12-07）

## 目标

Feed / Search / Detail / Comments 四页全部走 `XHSNativeClient`（JSC 签名 + URLSession），浏览链路不创建 WKWebView。

## 已完成

- `FeedView` / `FeedViewModel`：原生内核下只显示「发现」频道；频道切换改走 `NoteRepository.search`，不再调用 `WebViewClient.channelFeed`
- `SearchView` / `SearchViewModel`：笔记搜索直接走 `NoteRepository`；热搜/联想只在网页兜底内核下走 WebBridge
- `NoteDetailView`：详情与评论预览继续走 `NoteRepository`；相关推荐仅在网页兜底内核下加载
- `CommentsView` / `CommentsViewModel`：评论列表与分页走 `NoteRepository.comments`
- `RootTabView`：native 内核不挂 WKWebView；只有网页兜底内核才挂

## 验收

- 首页出卡片（需登录态；无登录时显示错误/登录引导）
- 搜索关键词出笔记卡片
- 点卡片进详情，正文/图片加载
- 打开评论，首屏评论与翻页正常
- 四页均无 WKWebView 创建日志（见 `xhsclone-crash.log`）

## 未纳入 M3

- 点赞、收藏、关注、发评论、发帖仍走网页兜底（写操作后续版本）
- 视频笔记的「官方播放器打开」是用户主动触发的临时 WebView 兜底，不是浏览内核
