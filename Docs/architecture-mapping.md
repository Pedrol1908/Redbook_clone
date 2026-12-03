# 逆向源码 → 本工程映射

来源：`D:\2022\小红书逆向源码`（小红书 9.57 元数据级重建）。只借结构与契约，不搬实现与品牌资产。

| 逆向产物 | 本工程对应 | 用法 |
|---|---|---|
| `02_类清单/classes.txt` 继承分布（`XYRouter` 686 子类、`XYAPMBaseContext` 595、`XYLiveCodableModel`/`XYPKCodableModel`） | `App/RootTabView` + `Core/Telemetry` + `Core/Model` | 路由 / 性能监控 / 模型基类三层职责划分 |
| `05_接口/api_paths.txt`（844 条） | `Core/Network/Endpoint.swift` | 只取 4 条只读接口；其余（`/api/im/*`、`/api/store/*`、`/api/growth/*`）作为后续功能地图 |
| `07_资源/dsl_templates/*/dsl.json` | `Features/Feed/NoteCard.swift`、`Features/Detail/*` | 卡片字段契约（标题/封面/作者/点赞/视频标记）→ View 的 props |
| `07_资源/dsl_templates/*/tracker.json` | `Core/Telemetry/Telemetry.swift` | `point_id` / `module_id` / `target_type` / `action` 四元组 |
| `07_资源/i18n/*.strings`（80,371 条） | 文案与术语表 | 界面措辞对齐，不自己造词 |
| `06_安全/安全机制.md` | 暂不实现 | 说明官方端有 Shield 签名链；本工程走第三方接口，不需要 |
| `01_头文件/*.h` | 仅参考职责边界 | 头文件无方法体（`__text` 加密），不能抄实现 |

## 明确没有复用的东西

- 品牌名、图标、主色（`#FB2B44` 系）、`xhsopen://` scheme
- 任何二进制、资源文件、字体
- MeloX 的 Swift 源码（GPLv3，仅借鉴分层：Feature 目录切分、Repository 层、图片管线）
