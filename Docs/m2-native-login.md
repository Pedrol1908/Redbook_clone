# M2 原生会话与手机号登录（2026-12-07）

## 目标

手机号登录不再依赖隐藏 WebView：原生 UI → JSC 签名 → URLSession → 官方登录接口。

## 链路

```
GET  /api/sns/web/v2/login/send_code?phone=PHONE&zone=86&type=login
GET  /api/sns/web/v1/login/check_code?phone=PHONE&zone=86&code=CODE
       → data.mobile_token
POST /api/sns/web/v2/login/code
       body: { mobile_token, zone, phone, client_public_key_base64 }
       client_public_key_base64 = X25519 公钥（32 字节，44 字符 base64）
       → data.session / data.ssk
POST /api/sns/web/v1/login/activate
GET  /api/sns/web/v2/user/me
```

## 代码

| 文件 | 作用 |
|---|---|
| `Sources/Core/Native/XHSNativeLogin.swift` | 登录全链路 + X25519 + cookie 合并 |
| `Sources/Core/Native/NativeSession.swift` | 当前账号 cookie 统一入口，全部落 AccountVault |
| `Sources/Core/Native/DeviceFingerprint.swift` | a1 / webId / b1 持久化 + 设备 cookie |
| `Sources/Features/Login/LoginView.swift` | 手机号默认原生；只有扫码/官方页兜底才挂临时 WebView |
| `Sources/App/AppEnvironment.swift` | `completeNativeLogin`：账号 + cookie 落钥匙串，切回 native 内核 |

## 验证口径

1. 输入手机号 → 收到验证码（send_code）。
2. 输入验证码 → 登录成功（check_code + login/code）。
3. 杀掉 App 重开 → native 内核从 AccountVault 读取 web_session，仍为登录态。
4. 设置 → 签名引擎自检：X-s / X-S-Common + HTTP 200（登录后）。

## 风险与兜底

- send_code / login 若被官方风控拦截（滑块/安全验证），保留「用官方页面登录」入口；该入口只作为验证层，不承担浏览数据。
- 登录接口字段可能调整：`XHSNativeLogin` 的 payload 与解析集中在单文件，改一处即可。
- `data.session` 与 `Set-Cookie` 两条来源都会合并进 cookie jar；登录后由 `AccountVault` 持久化。
