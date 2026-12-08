import SwiftUI
import UIKit

struct LoginView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var model = LoginViewModel()
    @State private var nativeLogin = XHSNativeLogin(signer: SignatureFactory.native())
    @State private var pollTask: Task<Void, Never>?
    @State private var phoneTask: Task<Void, Never>?
    @State private var finishingWebLogin = false

    private var bridge: XHSWebBridge { environment.webBridge }

    var body: some View {
        ZStack {
            if model.step != .phone, environment.kernel.kind != .fixture {
                WebViewHost(bridge: bridge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(model.step == .web ? 1 : 0.01)
                    .allowsHitTesting(model.step == .web)
                    .accessibilityHidden(model.step != .web)
                    .clipped()
            }

            switch model.step {
            case .phone:
                phoneScreen
            case .qr:
                qrScreen
            case .web:
                webScreen
            }
        }
        .onChange(of: model.step) { _, step in
            bridge.userFacingActive = step != .phone
            if step != .qr { pollTask?.cancel() }
        }
        .onDisappear {
            bridge.userFacingActive = false
            pollTask?.cancel()
            phoneTask?.cancel()
            model.cancelCountdown()
        }
        .task {
            if environment.account?.isLoggedIn == true { dismiss() }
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
                        .disabled(model.isBusy)
                        .font(Theme.Typography.scaled(17, relativeTo: .body))
                }
                .padding(.vertical, 16)
                Divider()

                HStack(spacing: 8) {
                    TextField("请输入验证码", text: $model.code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .disabled(model.isBusy)
                        .font(Theme.Typography.scaled(17, relativeTo: .body))
                    Button {
                        sendCode()
                    } label: {
                        Text(model.isSending ? "发送中…" : (model.countdown > 0 ? "\(model.countdown)s 后重发" : "获取验证码"))
                            .font(Theme.Typography.meta)
                            .foregroundStyle(model.canSendCode ? Theme.Color.accent : Theme.Color.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canSendCode || environment.kernel.kind == .fixture)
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
                    model.errorText = nil
                    model.step = .web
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
                submit()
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
            .disabled(!model.canLogin || environment.kernel.kind == .fixture)
            .padding(.horizontal, 28)
            .padding(.top, 22)

            Button {
                model.errorText = nil
                model.step = .web
            } label: {
                Text("用官方页面登录")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
            .buttonStyle(.plain)
            .padding(.top, 16)
            .disabled(model.isBusy || environment.kernel.kind == .fixture)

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
                        .disabled(finishingWebLogin)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(.systemBackground))

            if let error = model.errorText {
                Text(error)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.red)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(Color(.systemBackground))
            }
            Spacer(minLength: 0)
        }
        .task {
            _ = await bridge.loadPage("https://www.xiaohongshu.com/explore")
            guard !Task.isCancelled else { return }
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
                .disabled(model.isBusy || environment.kernel.kind == .fixture)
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

    private func sendCode() {
        guard environment.kernel.kind != .fixture, let phone = model.beginSending() else { return }
        phoneTask = Task {
            defer { model.endSending() }
            nativeLogin.seed(NativeSession.cookies(for: environment.currentAccountId ?? AccountVault.current()))
            do {
                _ = try await nativeLogin.sendCode(phone: phone, zone: model.zone)
                guard !Task.isCancelled else { return }
                model.sentCode(to: phone)
                Haptics.success()
            } catch {
                guard !Task.isCancelled else { return }
                model.reportPhoneError(error, sendingCode: true)
                Haptics.warning()
            }
        }
    }

    private func submit() {
        guard environment.kernel.kind != .fixture, let request = model.beginLogin() else { return }
        phoneTask = Task {
            defer { model.endLogin() }
            do {
                let result = try await nativeLogin.login(phone: request.phone, code: request.code, zone: model.zone)
                guard !Task.isCancelled else { return }
                guard environment.completeNativeLogin(result) else {
                    model.errorText = "服务未确认登录，请稍后重试。"
                    return
                }
                Haptics.success()
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                model.reportPhoneError(error, sendingCode: false)
                Haptics.warning()
            }
        }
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
        guard await environment.completeLogin() else {
            model.qrState = "账号会话未确认，请重新扫码或打开官方页面。"
            return
        }
        Haptics.success()
        dismiss()
    }

    private func finishFromWeb() async {
        guard !finishingWebLogin else { return }
        finishingWebLogin = true
        model.errorText = nil
        defer { finishingWebLogin = false }
        guard await environment.completeLogin() else {
            model.errorText = "还没确认登录。请在官方页面完成登录后再点「完成」。"
            return
        }
        Haptics.success()
        dismiss()
    }

    private func decodeBase64Image(_ string: String) -> Data? {
        guard let comma = string.firstIndex(of: ",") else { return nil }
        let base64 = String(string[string.index(after: comma)...])
        return Data(base64Encoded: base64)
    }
}
