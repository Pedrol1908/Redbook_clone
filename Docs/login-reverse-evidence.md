# 小红书官方登录链路（逆向证据 + 可复用路线）

## 结论

小红书有两套不同的登录体系：

1. **官方 App 内部登录**：运营商一键登录、短信、第三方、扫码，依赖 Shield、设备身份和签名网络栈。它们不是给第三方 App 直接复用的开放接口。
2. **开放平台 OAuth 2.0**：给第三方 App 复用，官方提供 XHSOpenSDK（iOS 12+，小红书 App 9.3+）。必须申请 app_id；无后端可用 PKCE 模式。

XHSClone 如果目标是“官方账号身份”，应停止手搓网页登录，改接 XHSOpenSDK。
如果目标是“浏览官方笔记内容”，OAuth 目前只开放 basic_info，不包含笔记搜索、详情、评论，内容源仍需单独解决。

## 官方 App 内部登录证据

### 运营商一键登录（OneTap）

- 类：XYAuthOneTapDataSource（implicitPhone / access_code / gwAuth）、XYACOneTapLoginAdapter、XYACOneTapLoginDirectCMCC/CUCC。
- Token 模型：XYACOneTapLoginModelLoginToken（token）、XYACOneTapLoginCommonModel（gwAuth / timeStamp / oriData）。
- API：/api/sns/v1/user/login/mob_tech、/api/sns/v5/user/login/ctcc。
- 常量：mobileToken / mobile_token、gwAuth / gw_auth、oneTapToken / opToken。
- selector：loginWithEAToken:gwAuth:、loginWithEAToken:gwAuth:triggerSource:、loginWithCMCC:/CTCC:/CUCC:。
- 含义：先由运营商 SDK 取预授权，再换 gwAuth/mobileToken，最后由小红书服务端完成登录；不是简单手机号接口。

### 手机号 / 短信 / 密码

- API：/api/sns/v4/user/login/code、/api/sns/v4/user/login/password、/api/sns/v4/user/register。
- 风控短信：/api/sns/v1/system_service/shield_sms_check/{send_code,check_code,user_info}。
- selector：checkVerifyCodeWithPhone:zone:code:type:、loginWithCode:、loginWithPhoneNumber:password:、loginWithPhoneNumber:mobileToken:。
- 界面：XYAuthNewPhoneSignInViewController（手机号、验证码、密码、一键登录共用一套页面）。

### 第三方登录

- selector：loginWithSocialPlatform:、loginWithWechat、loginWithQQ、loginWithWeibo、loginWithApple。
- API：/api/sns/v4/user/login/social、/api/sns/v5/user/login/social。
- Apple 由 XYAuthLoginWithAppleManager + ASAuthorizationController 发起；其他平台同样需要各平台 SDK 的授权结果，不能直接拿网页 cookie 替代。

### 扫码登录

- API：/api/sns/v1/user/login/mp/get_qrcode、/api/sns/v1/user/login/qrcode/status。
- selector：fetchLoginQRCodeStatusApi、fetchQRCodeStatusBlock。
- 页面：XYAuthQrCodeViewController（qrId、checkCode、timer、轮询状态）。

### 登录成功与页面恢复

- XYACLoginResult：sessionId / state / isRegistered / method / msg / isSuccess。
- XYACLoginSessionState：sessionId / actionType / lastChannelTab / lastPageSource。
- 说明官方成功后由结果管线结束登录流程，并恢复之前频道/页面；XHSClone 不应靠“读 userInfo 是否存在”决定跳回首页。

## 为什么不能把官方 App 登录接口直接搬过来

- Shield：com.xingin.shield.account-ssk、account-ssk.pending、x25519；SID/SSK 必须成对，SSK 为 32 字节。
- 请求头：X-XHS-Algorithm-Session、x-mini-sig、x-mini-mua、x-mini-gid、xy-common-params、xy-platform-info、xy-tt、shield。
- 设备面：/api/v1/register/ios、/api/v1/cfg/ios、/api/v1/profile/ios、/api/v1/dvf/{gch,vas,vat,vac}。
- 网络层：CRN 自研 HTTP/QUIC + 内置 DNS；请求不是普通 URLSession 直连。
- 结论：官方 App 登录是“登录 API + Shield 初始化 + 设备注册 + 请求签名 + 风控处理”的完整链路，单独复刻 URL 和参数没有复用价值。

## 真正可复用：XHSOpenSDK

官方文档：https://openaccount.xiaohongshu.com/docs/ios-sdk

- 申请 app_id（Secret 模式另需 app_secret；公开分发可用 PKCE）。
- 集成：CocoaPods XHSOpenSDK ~> 1.0，或 SPM https://github.com/xiaohongshu/XHSOpenSDK-iOS.git。
- URL Scheme：xhs.YOUR_APP_ID；查询白名单：xhsdiscover、xhsopen。
- 初始化：XHSAuthInterface.register(appId:delegate:)，PKCE 用 registerPKCE()。
- 授权：XHSAuthRequest(scope: basic_info, state: 随机值)，startAuth(with:)。
- 回调：handleOpenURL；SDK 处理 code 换 token、token 刷新和用户信息。
- 能力边界：目前只开放 basic_info（昵称、头像、性别、地区），read_notes/write_notes 仍是规划中。

## 对 XHSClone 的路线建议

1. 登录：去开放平台创建应用，拿到 app_id 后接 XHSOpenSDK，不再继续试网页登录入口。
2. 内容：单独处理。当前“网页里已登录、原生首页为空”不是 OAuth 能解决的问题，而是 WebViewClient 读取 feed 的链路问题。
3. 不要再把“登录态检测”和“feed 是否为空”绑成一个问题；先用真机调试页确认 __INITIAL_STATE__ 实际结构，再修数据映射。
