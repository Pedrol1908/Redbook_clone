# Liquid Glass 落地规则

来源：Apple *Adopting Liquid Glass*（developer.apple.com/cn/documentation/technologyoverviews/adopting-liquid-glass）

## 四条硬规则

1. **只用于导航层**：TabBar、NavigationBar、悬浮操作条、搜索框。内容卡片一律实底。
2. **不叠加**：玻璃上再放玻璃会失去层次，也最容易在深色模式下糊成一片。
3. **不抢内容**：玻璃是容器不是装饰，滚动内容穿过时才体现价值。
4. **必须可降级**：辅助功能开启后自动退回不透明。

## 当前实现（兼容所有 SDK）

`Sources/DesignSystem/Glass/GlassBackground.swift`

```swift
view.glassSurface(.floatingBar)   // 面板
view.glassSurface(.chip)          // 胶囊（搜索框、标签）
view.glassSurface(.navigation)    // 导航条
```

内部判定：

| 条件 | 结果 |
|---|---|
| `accessibilityReduceTransparency` | 不透明 + 描边 |
| `colorSchemeContrast == .increased` | 不透明 + 描边 |
| `settings.prefersReducedGlass` | 不透明 + 描边 |
| 其他 | `.ultraThinMaterial` + 高光描边 + 轻阴影 |

## iOS 26 升级（三步）

1. 用 Xcode 26 打开工程，把 `Sources/DesignSystem/Glass/LiquidGlassSurface.iOS26.swift.txt` 改名为 `.swift` 并加入 target。
2. 核对 API 与文档一致：`.glassEffect(.regular, in: shape)`、`GlassEffectContainer`。
3. 在 `GlassBackground.body` 里把 material 分支换成：

```swift
if #available(iOS 26.0, *) {
    content.modifier(LiquidGlassSurface(role: role))
} else {
    content.background(.ultraThinMaterial, in: shape)
}
```

这样 iOS 26 走系统玻璃，老系统仍走 Material，辅助功能判定逻辑不用改。

## 应急开关

`Info.plist` 里 `UIDesignRequiresCompatibility = true` 可让整个 App 退回旧视觉（用于审核或线上视觉问题应急）。默认 false。

## 验收

- [ ] 深色 / 浅色下文字对比度足够
- [ ] 开启「降低透明度」后无半透明残留
- [ ] 开启「增强对比度」后描边可见
- [ ] 玻璃元素不超过 2 层
- [ ] 滚动时无明显掉帧（玻璃 + 大图滚动是性能敏感区）

## 底部悬浮 Dock（M5）

系统 TabBar 在 iOS 18 SDK 下是贴底的不透明条，没有玻璃层次。M5 起改为：

- `RootTabView` 对每个 Tab 调 `.toolbar(.hidden, for: .tabBar)` 隐藏系统条；
- 用 `FloatingDock`（`Sources/DesignSystem/Glass/FloatingDock.swift`）在 TabView 底部 `overlay` 悬浮胶囊，玻璃层走 `glassSurface(.dock)`；
- 内容不给 Dock 让出安全区，而是让它从 Dock 背后穿过——玻璃下面有内容滚动才成立；
- Dock 以安全区底边为基准再向下偏移 `Theme.Dock.bottomOffset`（10pt，用 `.offset(y:)` 实现），胶囊底边距屏幕底约 24pt、离小横条约 6pt，对齐 MeloX（iOS 26 系统 TabBar）截图里的间距；
- 滚动内容按 `Theme.Dock.contentInset`（96pt）留白，详情页操作条按 `Theme.Dock.overlayBottom`（66pt）抬到 Dock 顶边之上 12pt，`ProfileView` 用 `contentMargins(.bottom, for: .scrollContent)`；
- 向下滚动时 Dock 收起，向上滚动或回到顶部恢复（`DockVisibility` + 各滚动视图的 `onScrollGeometryChange`），对应 iOS 26 的 `tabBarMinimizeBehavior(.onScrollDown)`；切换 Tab 时强制恢复；
- 选中态用实底胶囊 + `matchedGeometryEffect` 滑动，不叠第二层玻璃。

`.dock` 与 `.floatingBar` 的差别：胶囊形、渐变高光描边（0.65 → 0.10 → 0.35）、投影更深（radius 20 / y 10）。
