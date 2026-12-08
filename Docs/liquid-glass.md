# Liquid Glass 落地规则

来源：Apple *Adopting Liquid Glass*（developer.apple.com/cn/documentation/technologyoverviews/adopting-liquid-glass）

## 四条硬规则

1. **只用于导航层**：TabBar、NavigationBar、悬浮操作条、搜索框。内容卡片一律实底。
2. **不叠加**：玻璃上再放玻璃会失去层次，也最容易在深色模式下糊成一片。
3. **不抢内容**：玻璃是容器不是装饰，滚动内容穿过时才体现价值。
4. **必须可降级**：辅助功能开启后自动退回不透明。

## 当前实现（iOS 26 起，系统玻璃）

工程 deployment target = iOS 26.0，用 Xcode 26+ 构建，玻璃全部走系统 API：

| 位置 | 实现 |
|---|---|
| 底部导航 | 系统 `TabView` + `Tab(_:systemImage:value:content:)`，胶囊玻璃与位置由系统决定 |
| 滚动收起 | `.tabBarMinimizeBehavior(.onScrollDown)`（向下滚收起，向上滚恢复） |
| 导航条 | 系统工具栏承载首页搜索和浏览菜单，帖子沿用系统返回按钮 |
| 悬浮面板 / 胶囊 | `glassSurface(.floatingBar / .chip)` → `GlassBackground` → `.glassEffect(.regular, in: shape)` |
| 相邻玻璃融合 | `GlassGroup` → `GlassEffectContainer(spacing: 12)` |

`Sources/DesignSystem/Glass/GlassBackground.swift` 内部判定：

| 条件 | 结果 |
|---|---|
| `accessibilityReduceTransparency` | 不透明 + 描边 |
| `colorSchemeContrast == .increased` | 不透明 + 描边 |
| `settings.prefersReducedGlass` | 不透明 + 描边 |
| 其他 | `.glassEffect(.regular, in: shape)` |

首页和「我」使用系统底栏。购物、发布和消息的页面目录已从 iOS 应用构建目标排除。「我」保留现有登录入口，浏览菜单保留浏览记录、收藏、点赞记录和设置。

帖子底部操作条使用安全区布局。放大文字或展开输入框时，滚动内容会按实际操作条高度预留空间。

## 为什么不用自绘 Dock

M5 曾在 iOS 18 SDK 下自绘 `FloatingDock`（悬浮胶囊 + `onScrollGeometryChange` 手动收起）。
实测对照 MeloX（MinimumOSVersion 26.0 / SDK iphoneos27.1，dump 确认它用的是
`tabBarMinimizeBehavior(.onScrollDown)` + `tabViewBottomAccessory`，没有任何自定义 Dock 类型）后，
改为直接用系统 TabView：几何、收起动画、玻璃材质都与系统一致，不需要手调偏移量。

## 应急开关

`Info.plist` 里 `UIDesignRequiresCompatibility = true` 可让整个 App 退回旧视觉（用于审核或线上视觉问题应急）。默认 false。

## 验收

- [ ] 深色 / 浅色下文字对比度足够
- [ ] 开启「降低透明度」后无半透明残留
- [ ] 开启「增强对比度」后描边可见
- [ ] 玻璃元素不超过 2 层
- [ ] 向下滚动时 TabBar 收起、向上滚动恢复
- [ ] 滚动时无明显掉帧（玻璃 + 大图滚动是性能敏感区）
