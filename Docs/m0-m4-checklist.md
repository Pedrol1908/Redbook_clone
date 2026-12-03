# M0–M4 验收清单

## M0 工程骨架
- [x] `project.yml`（XcodeGen），iOS 18.0 起，Swift 5 语言模式
- [x] `AppEnvironment` 依赖注入，数据源可热切换
- [x] `Theme` 设计 token（颜色 / 间距 / 圆角 / 字号）
- [x] 五 Tab 骨架（首页 / 搜索 / 发布 / 消息 / 我）

## M1 数据层
- [x] `XHSAPI` 协议 + 远端/本地双实现
- [x] 四接口：搜索、详情、评论、回复
- [x] `JSONValue` 容错解码（多候选键 + 单条失败不拖垮整页）
- [x] `HTTPTransport`：15s 超时、429/5xx 退避重试 1 次
- [x] SwiftData 缓存（`CachedNote`），冷启动可离线读
- [x] `FixtureClient` + `Resources/Fixtures/*.json`，UI 开发不烧 Token
- [x] 中转服务 `Tools/relay-worker.js`（白名单 + 鉴权 + 限流）

## M2 核心界面
- [x] `WaterfallLayout`：双列，插入最矮列
- [x] `NoteCard`：封面按宽高比、视频角标、点赞格式化（w/k）
- [x] 详情页：图集分页 + 页码、正文、话题、作者、底部操作条
- [x] 评论：首屏 3 条预览 + 全量列表 + 游标分页
- [x] `ImageLoader`：CGImageSource 降采样 + NSCache + 磁盘缓存
- [x] 加载 / 空 / 错误三态

## M3 Liquid Glass
- [x] `glassSurface(role:)` 三档（navigation / floatingBar / chip）
- [x] 辅助功能降级：降低透明度、增强对比度
- [x] 用户级开关 `prefersReducedGlass`
- [x] iOS 26 升级片段与三步接入说明
- [x] `UIDesignRequiresCompatibility` 应急开关

## M4 打磨
- [x] 埋点四元组对齐逆向树里的 tracker.json（point_id / module_id / target_type / action）
- [x] 深色模式（全部走语义色）
- [x] 下拉刷新、滚动加载更多
- [x] 文档四件套（api / glass / mapping / checklist）
- [ ] 真机性能回归（需在 Mac + 真机执行，见 README「下一步」）

## 下一步（需要 Mac / 真机）

1. `xcodegen generate` 后首次编译，处理 SDK 差异
2. 真机跑 60fps 回归：瀑布流滚动、详情页图集、玻璃层叠加
3. 部署 Worker，切真实数据源，验证 429 与游标分页
4. iOS 26 模拟器验证玻璃效果与 `UIDesignRequiresCompatibility` 开关
