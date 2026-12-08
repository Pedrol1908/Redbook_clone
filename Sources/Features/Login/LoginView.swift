import SwiftUI
import UIKit

/// 登录页：默认原生手机号登录（JSC 签名 + URLSession）；官方页面只作为风控兜底。
struct LoginView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var model = LoginViewModel()
    @State private var nativeLogin = XHSNativeLogin(signer: SignatureFactory.native())
    @State private var pollTask: Task<Void, Never>?

    private var bridge: XHSWebBridge { environment.webBridge }

    var body: some View {
        ZStack {
            // 隐藏 WebView 全程挂载：原生 HTTP 被风控拦下时，用它代提交同一个验证码，用户无感。
            WebViewHost(bridge: bridge)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(model.step == .web ? 1 : 0.01)
                .allowsHitTesting(model.step == .web)
                .clipped()

            switch model.step {
            case .phone:
                phoneScreen
            case .qr:
                qrScreen
            case .web:
                webScreen
            }
        }
        .onAppear { bridge.userFacingActive = true }
        .onDisappear {
            bridge.userFacingActive = false
            pollTask?.cancel()
            bridge.detach()
        }
        .task {
            if environment.account?.isLoggedIn == true { dismiss() }
            await prepareOfficialLogin()
        }
    }

    // MARK: - 手机号

    private var phoneScreen: some View {
        VStack(spacing: 0) {
            topBar(title: "手机号登录", showsQR: true)

            ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("+86")
                        .font(Theme.Typography.scaled(17, relativeTo: .body))
                    TextField("请输入手机号", text: $model.phone)
                        .keyboardType(.numberPad)
                        .textContentType(.telephoneNumber)
                        .font(Theme.Typography.scaled(17, relativeTo: .body))
                }
                .padding(.vertical, 16)
                Divider()

                HStack(spacing: 8) {
                    TextField("请输入验证码", text: $model.code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .font(Theme.Typography.scaled(17, relativeTo: .body))
                    Button {
                        Task { await sendCode() }
                    } label: {
                        Text(model.isSending ? "发送中…" : (model.countdown > 0 ? "\(model.countdown)s 后重发" : "获取验证码"))
                            .font(Theme.Typography.meta)
                            .foregroundStyle(model.canSendCode ? Theme.Color.accent : Theme.Color.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canSendCode)
                }
                .padding(.vertical, 16)
                Divider()
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)

            if !model.statusText.isEmpty {
                Text(model.statusText)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                    .padding(.top, 10)
            }

            if model.needsManualWeb {
                Button {
                    Task { await finishVerification() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.tap.fill")
                        Text("完成安全验证")
                            .font(Theme.Typography.scaled(15, weight: .semibold, relativeTo: .body))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Theme.Color.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 28)
                .padding(.top, 14)
            }

            if let errorText = model.errorText {
                Text(errorText)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                    .padding(.top, 10)
            }

            Button {
                Task { await submit() }
            } label: {
                HStack(spacing: 6) {
                    if model.isLoggingIn {
                        ProgressView().controlSize(.small).tint(.white)
                    }
                    Text(model.isLoggingIn ? "登录中…" : "登录")
                        .font(Theme.Typography.scaled(16, weight: .semibold, relativeTo: .body))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(model.canLogin ? Theme.Color.accent : Color(.systemGray4), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!model.canLogin)
            .padding(.horizontal, 28)
            .padding(.top, 22)

            Button {
                model.step = .web
            } label: {
                Text("用官方页面登录")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
            .buttonStyle(.plain)
            .padding(.top, 16)

            Text("登录即表示同意《用户协议》和《隐私政策》")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.tertiaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color(.systemBackground))
    }

    // MARK: - 扫码

    private var qrScreen: some View {
        VStack(spacing: 0) {
            topBar(title: "扫码登录", showsQR: false)

            Spacer(minLength: 20)

            qrImage
                .frame(width: 220, height: 220)
                .padding(12)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.Color.separator, lineWidth: 0.5)
                )

            Text(model.qrState)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.top, 16)

            HStack(spacing: 12) {
                Button("刷新二维码") { Task { await loadQRCode() } }
                    .buttonStyle(.bordered)
                Button("用官方页面登录") { model.step = .web }
                    .buttonStyle(.bordered)
            }
            .padding(.top, 18)

            Spacer()

            Text("用微信或小红书 App 扫一扫")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.tertiaryText)
                .padding(.bottom, 20)
        }
        .background(Color(.systemBackground))
        .task { await loadQRCode() }
    }

    @ViewBuilder
    private var qrImage: some View {
        if model.qrImage.hasPrefix("data:image"),
           let data = decodeBase64Image(model.qrImage),
           let image = UIImage(data: data) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        } else if !model.qrImage.isEmpty, let url = URL(xhsSafe: model.qrImage) {
            RemoteImage(url: url, maxPixel: 600)
        } else {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.systemGray6))
                .overlay { ProgressView() }
        }
    }

    // MARK: - 官方网页兜底

    private var webScreen: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    model.step = .phone
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.Color.primaryText)
                }
                .buttonStyle(.plain)

                Spacer()
                Text("官方登录页")
                    .font(Theme.Typography.scaled(17, weight: .medium, relativeTo: .body))
                Spacer()

                HStack(spacing: 12) {
                    Button("重载") { bridge.load("https://www.xiaohongshu.com/explore") }
                        .font(Theme.Typography.meta)
                    Button("完成") { Task { await finishFromWeb() } }
                        .font(Theme.Typography.meta)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(.systemBackground))

            // 上面是标题栏，下面是官方页面本体（WebViewHost 在 ZStack 底层，整页可点）
            Spacer(minLength: 0)
        }
        .task {
            // 切到官方页时自动把登录弹窗顶出来，用户只需要完成滑块/验证码
            _ = await bridge.openLoginModal()
        }
    }

    // MARK: - 顶部条

    private func topBar(title: String, showsQR: Bool) -> some View {
        HStack {
            if showsQR {
                Button {
                    model.step = .qr
                    pollTask?.cancel()
                } label: {
                    Image(systemName: "qrcode")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.Color.primaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换到扫码登录")
            } else {
                Button {
                    model.step = .phone
                    pollTask?.cancel()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.Color.primaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回手机号登录")
            }

            Spacer()
            Text(title)
                .font(Theme.Typography.scaled(17, weight: .medium, relativeTo: .body))
            Spacer()
            Button("关闭") { dismiss() }
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    // MARK: - 动作

    /// 后台把官方登录弹窗准备好，并把手机号填进去（不点发送，短信只发一条）
    private func prepareOfficialLogin() async {
        _ = await bridge.loadPage("https://www.xiaohongshu.com/explore")
        _ = await bridge.openLoginModal()
    }

    /// 把网页会话的真实 cookie 灌进原生登录器：只带 a1/webId/b1 的请求会被 login/code 直接拒，
    /// 浏览器真实请求还带 gid / websectiga / xsecappid / abRequestId 这些反爬字段。
    private func seedNativeLogin() async {
        var cookies = await bridge.cookieSnapshot()
        let webNames = Set(cookies.map { $0.name })
        let native = NativeSession.cookies(for: environment.currentAccountId ?? AccountVault.current())
        cookies.append(contentsOf: native.filter { !webNames.contains($0.name) })
        guard !cookies.isEmpty else { return }
        // 网页带 a1 时先接管设备身份，保证签名用的 a1 与 cookie 里的 a1 是同一个
        DeviceFingerprint.adopt(from: cookies)
        nativeLogin.seed(cookies)
    }

    private func sendCode() async {
        // 发短信不碰 WebView：cookieSnapshot 要等 WKWebView，卡住就变成「点了没反应」
        nativeLogin.seed(NativeSession.cookies(for: environment.currentAccountId ?? AccountVault.current()))
        model.isSending = true
        model.errorText = nil
        model.statusText = "正在发送验证码…"
        // 官方弹窗的预填放在 catch 兜底时做，别拖慢短信发送
        do {
            let message = try await nativeLogin.sendCode(phone: model.phone, zone: model.zone)
            model.isSending = false
            model.statusText = message.isEmpty ? "验证码已发送" : message
            model.startCountdown()
            Haptics.success()
        } catch {
            model.isSending = false
            model.statusText = ""
            model.errorText = error.localizedDescription + "\n\n" + nativeLogin.lastTrace
            Haptics.warning()
        }
    }

    private func submit() async {
        model.isLoggingIn = true
        model.errorText = nil
        model.statusText = "正在登录…"
        model.needsManualWeb = false
        do {
            // 先看原生 user/me：已经登录过就别再走一遍验证码
            if await environment.verifyLoggedIn() {
                model.isLoggingIn = false
                model.statusText = ""
                await finish()
                return
            }
            await seedNativeLogin()
            let result = try await nativeLogin.login(phone: model.phone, code: model.code, zone: model.zone)
            guard result.profileLoaded else {
                throw APIError.business(code: -1, message: "服务端判定为游客会话，还没真正登录")
            }
            await environment.completeNativeLogin(result)
            model.isLoggingIn = false
            Haptics.success()
            dismiss()
        } catch {
            // 原生 login/code 被风控拦（406）：用隐藏官方弹窗提交同一个验证码，用户无感
            _ = await bridge.openLoginModal()
            _ = await bridge.fillPhone(model.phone, areaCode: model.zone)
            // 验证码本身就错了：别再把同一个码交给网页消耗一次
            if error.localizedDescription.contains("验证码") {
                model.isLoggingIn = false
                model.code = ""
                model.countdown = 0
                model.statusText = ""
                model.errorText = "验证码错误或已过期，重新获取一个。\n\n" + error.localizedDescription
                Haptics.warning()
                return
            }
            let web = await bridge.submitSMSCode(model.code)
            var ok = await environment.verifyLoggedIn()
            if !ok, web.ok { model.statusText = web.message }
            if !ok {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                ok = await environment.verifyLoggedIn()
            }
            if ok {
                model.isLoggingIn = false
                model.statusText = ""
                Haptics.success()
                await finish()
                return
            }
            model.isLoggingIn = false
            model.statusText = ""
            model.errorText = error.localizedDescription + "\n\n" + nativeLogin.lastTrace
            Haptics.warning()
            model.errorText = "原生登录被拦住了。点下面「需要完成一次安全验证」补齐，或者左上角改用扫码登录。\n\n" + error.localizedDescription + "\n\n" + nativeLogin.lastTrace
            model.needsManualWeb = true
        }
    }

    /// 「完成安全验证」：先在隐藏弹窗里提交一次，确实需要滑块才把官方页面露出来
    private func finishVerification() async {
        guard !model.isLoggingIn else { return }
        model.isLoggingIn = true
        model.statusText = "正在完成验证…"
        _ = await bridge.openLoginModal()
        _ = await bridge.fillPhone(model.phone, areaCode: model.zone)
        _ = await bridge.submitSMSCode(model.code)
        await waitForLogin()
        if await environment.verifyLoggedIn() { return }
        model.isLoggingIn = false
        model.statusText = ""
        model.step = .web
    }

    /// 官方页面兜底后轮询原生 user/me：guest=false 才算登录成功
    private func waitForLogin() async {
        model.isLoggingIn = true
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if await environment.verifyLoggedIn() {
                model.isLoggingIn = false
                model.statusText = "登录成功"
                await finish()
                return
            }
            model.statusText = "在官方页面完成登录（可能要滑块），成功后会自动返回…"
        }
        model.isLoggingIn = false
        model.errorText = "还没检测到登录成功。请在官方页面完成登录，然后点右上角「完成」。"
    }

    private func loadQRCode() async {
        model.qrState = "正在获取二维码…"
        model.qrImage = ""
        // 二维码是官方弹窗里的 DOM，先把页面加载出来，否则读不到
        _ = await bridge.loadPage("https://www.xiaohongshu.com/explore")
        guard await bridge.openLoginModal() else {
            model.qrState = "官方登录弹窗没打开，点下面「用官方页面登录」手动登录"
            return
        }
        _ = await bridge.switchToQRCodeTab()
        // 弹窗渲染二维码要时间，重试几轮再报错
        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 800_000_000)
            let image = await bridge.readQRCodeImage()
            if !image.isEmpty {
                model.qrImage = image
                model.qrState = "用小红书 App 扫码，成功后自动返回"
                startPolling()
                return
            }
        }
        model.qrState = "没读到二维码，点下面「用官方页面登录」手动登录"
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                if await environment.verifyLoggedIn() {
                    model.qrState = "已确认，正在登录…"
                    await finish()
                    return
                }
            }
        }
    }

    private func finish() async {
        pollTask?.cancel()
        Haptics.success()
        guard await environment.verifyLoggedIn() else {
            model.errorText = "还没检测到登录成功，请在官方页面完成登录后再点「完成」。"
            return
        }
        await environment.completeLogin()
        dismiss()
    }

    private func finishFromWeb() async {
        await environment.completeLogin()
        dismiss()
    }

    private func decodeBase64Image(_ string: String) -> Data? {
        guard let comma = string.firstIndex(of: ",") else { return nil }
        let base64 = String(string[string.index(after: comma)...])
        return Data(base64Encoded: base64)
    }
}
