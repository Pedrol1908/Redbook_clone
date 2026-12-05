import SwiftUI
import UIKit

/// 登录页：默认原生手机号登录，可切原生扫码；官方任何一步不配合就落到内嵌官方页。
struct LoginView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var model = LoginViewModel()
    @State private var pollTask: Task<Void, Never>?

    private var bridge: XHSWebBridge { environment.webBridge }

    var body: some View {
        ZStack {
            // 隐藏 WebView：驱动官方登录弹窗、读二维码、轮询登录态
            WebViewHost(bridge: bridge)
                .frame(width: 390, height: 844)
                .opacity(0.01)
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

            // 这一层把隐藏 WebView 露出来，让用户自己操作官方登录
            Color.clear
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

    private func sendCode() async {
        model.isSending = true
        model.errorText = nil
        model.statusText = "正在打开官方登录…"

        guard await bridge.openLoginModal() else {
            model.isSending = false
            model.statusText = ""
            model.errorText = "官方登录弹窗没打开，已切到官方页面"
            model.step = .web
            return
        }
        let fill = await bridge.fillPhone(model.phone, areaCode: model.zone)
        guard fill.ok else {
            model.isSending = false
            model.statusText = ""
            model.errorText = fill.message
            model.step = .web
            return
        }
        let result = await bridge.requestSMSCode()
        model.isSending = false
        if result.ok {
            model.statusText = "验证码已发送"
            model.startCountdown()
            Haptics.success()
        } else {
            model.statusText = ""
            model.errorText = result.message
            if result.needsManual {
                Haptics.warning()
                model.step = .web
            }
        }
    }

    private func submit() async {
        model.isLoggingIn = true
        model.errorText = nil
        let result = await bridge.submitSMSCode(model.code)
        // 不能写成 result.ok || await ...：|| 右边是 autoclosure，不接受 await
        var success = result.ok
        if !success {
            success = await bridge.checkLoggedIn()
        }
        if success {
            await finish()
            model.isLoggingIn = false
            return
        }
        model.isLoggingIn = false
        model.errorText = result.message
        if result.needsManual {
            Haptics.warning()
            model.step = .web
        }
    }

    private func loadQRCode() async {
        model.qrState = "正在获取二维码…"
        model.qrImage = ""
        guard await bridge.openLoginModal() else {
            model.qrState = "官方登录弹窗没打开，请用官方页面登录"
            return
        }
        _ = await bridge.switchToQRCodeTab()
        let image = await bridge.readQRCodeImage()
        guard !image.isEmpty else {
            model.qrState = "没读到二维码，请用官方页面登录"
            return
        }
        model.qrImage = image
        model.qrState = "等待扫码…"
        startPolling()
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                if await bridge.checkLoggedIn() {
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
