# M1 签名与设备身份（2026-12-07）

## 完成内容

- `JSCSigner.sign(path:body:)`：Promise → Swift async 的签名入口
- `JSCSignerAdapter: XHSSigner`：原生内核默认签名实现，不创建 WKWebView
- `DeviceFingerprint`：a1 / webId / b1 / deviceId 持久化（UserDefaults）
- `Resources/Signer/`：runtime.js + fe_modules.json + 4 个官方安全脚本
  - `Resources/Signer/acs_ds.js`
  - `Resources/Signer/acs_04b.js`
  - `Resources/Signer/acs_a9ef.js`
  - `Resources/Signer/acs_6545.js`
- 运行顺序：runtime.js（浏览器桩 + webpack）→ 安全脚本（定义 `_webmsxyw`）→ fe_modules（13257 编码模块）
- 签名输出：`X-s`、`X-t`、`X-S-Common`（模块 13257 的 `TF(Af(...))` 编码）

## 本地 Node 验证（与 App 内 JSC 同源逻辑）

用 `xhsclone/Resources/Signer` 的正式资源跑通：

- 初始化：635 个模块
- 签名头：3 个（X-s / X-t / X-S-Common）
- X-s 前缀：`XYW_`
- X-S-Common 前缀：`2UQAPsHC...`（与抓包样本前缀一致）

同源探针请求公开接口 `POST /api/sns/web/v1/config`：**HTTP 200 / code 0**，证明 `X-s` / `X-t` / `X-S-Common` 已被服务端接受。  
无登录态直接请求 `/api/sns/web/v1/homefeed`：服务端返回 406；这是匿名请求的预期结果。  
App 内自检会用 `AccountVault` 里当前账号的 cookie 作为 Cookie 头；登录后应返回 200。

## 真机验收

设置 → 签名引擎（JavaScriptCore）→ 跑一次签名自检，期望看到：

```
模块 635 · 安装 成功
签名头 3 个：X-S-Common, X-s, X-t
X-s：XYW_...
X-S-Common：2UQAPsHC...
HTTP 200
```

若 HTTP 406：签名头已生成，通常是未登录或设备指纹无效；先在「小红书账号」完成登录再自检。
