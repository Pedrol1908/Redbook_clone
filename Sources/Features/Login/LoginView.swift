import SwiftUI
import UIKit

struct LoginView: View {
    enum Mode: Hashable, Identifiable {
        case signIn
        case reauthenticate

        var id: Self { self }
    }

    let mode: Mode

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var model = LoginViewModel()
    @State private var nativeLogin = XHSNativeLogin(signer: SignatureFactory.native())
    @State private var loginTask: Task<Void, Never>?
    @State private var finishingOfficialLogin = false
    @State private var openingOfficialPanel = false
    @State private var officialPageRevision = 0
    @State private var reauthenticationPrepared = false

    private var bridge: XHSWebBridge { environment.webBridge }
    private var usesFixtures: Bool { environment.kernel.kind == .fixture }

    init(mode: Mode = .signIn) {
        self.mode = mode
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if mode == .reauthenticate, !reauthenticationPrepared {
                Spacer()
                ProgressView("正在准备重新登录…")
                Spacer()
            } else if let panel = model.officialPanel {
                officialLoginPanel(panel)
            } else {
                phoneForm
            }
        }
        .background(Color(.systemBackground))
        .onChange(of: model.officialPanel) { _, panel in
            bridge.userFacingActive = panel != nil && !usesFixtures
            openingOfficialPanel = panel != nil && !usesFixtures
        }
        .onDisappear {
            bridge.userFacingActive = false
            loginTask?.cancel()
            model.cancelCountdown()
        }
        .task {
            if mode == .reauthenticate, !reauthenticationPrepared {
                if !usesFixtures { await environment.beginReauthentication() }
                guard !Task.isCancelled else { return }
                model.showOfficialPanel(.phone)
                reauthenticationPrepared = true
            } else if mode == .signIn, environment.account?.isLoggedIn == true {
                dismiss()
            }
        }
    }

    private var topBar: some View {
        HStack {
            if model.officialPanel == nil {
                Button {
                    model.showOfficialPanel(.scan)
                } label: {
                    Image(systemName: "qrcode")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.Color.primaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换到扫码登录")
                .disabled(model.isBusy || (mode == .reauthenticate && !reauthenticationPrepared))
            } else {
                Button {
                    model.returnToPhoneForm()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.Color.primaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回手机号表单")
                .disabled(finishingOfficialLogin)
            }

            Spacer()
            Text(model.officialPanel == .scan ? "扫码登录" : "手机号登录")
                .font(Theme.Typography.scaled(17, weight: .medium, relativeTo: .body))
            Spacer()
            Button("关闭") { dismiss() }
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.secondaryText)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var phoneForm: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("+86")
                        .font(Theme.Typography.scaled(17, relativeTo: .body))
                    TextField("请输入手机号", text: $model.phone)
                        .accessibilityIdentifier("login-phone-field")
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
                    .disabled(!model.canSendCode || usesFixtures)
                }
                .padding(.vertical, 16)
                Divider()
            }
            .padding(.horizontal, 28)
            .padding(.top, 14)

            if !model.statusText.isEmpty {
                Text(model.statusText)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                    .padding(.top, 10)
            }
            if let error = model.errorText {
                loginError(error)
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
            .disabled(!model.canLogin || usesFixtures)
            .padding(.horizontal, 28)
            .padding(.top, 22)

            Button {
                model.showOfficialPanel(.phone)
            } label: {
                Text("官方验证登录")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
            .buttonStyle(.plain)
            .padding(.top, 16)
            .disabled(model.isBusy)

            Text("登录即表示同意《用户协议》和《隐私政策》")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Color.tertiaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func officialLoginPanel(_ panel: LoginViewModel.OfficialPanel) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(panel == .scan ? "官方扫码面板" : "官方验证面板")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                Spacer()
                Button("重载") {
                    openingOfficialPanel = true
                    officialPageRevision += 1
                }
                .disabled(openingOfficialPanel || finishingOfficialLogin || usesFixtures)
                Button(finishingOfficialLogin ? "确认中…" : "完成") { finishOfficialLogin() }
                    .disabled(openingOfficialPanel || finishingOfficialLogin || usesFixtures)
            }
            .font(Theme.Typography.meta)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if let error = model.errorText {
                loginError(error)
            }

            if usesFixtures {
                Spacer()
                Text("当前为样例模式")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                Spacer()
            } else {
                Text(panel == .scan
                     ? "在下方选择扫码登录，扫码后点「完成」。"
                     : "在下方完成官方验证，再点「完成」。")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                if openingOfficialPanel {
                    ProgressView("正在打开官方登录…")
                        .font(Theme.Typography.meta)
                        .padding(.vertical, 6)
                }
                WebViewHost(bridge: bridge) {
                    await prepareOfficialPanel(panel)
                }
                .id(officialPageRevision)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func loginError(_ message: String) -> some View {
        Text(message)
            .font(Theme.Typography.meta)
            .foregroundStyle(.red)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)
            .padding(.vertical, 8)
    }

    private func prepareOfficialPanel(_ panel: LoginViewModel.OfficialPanel) async {
        openingOfficialPanel = true
        model.errorText = nil
        defer {
            if !Task.isCancelled { openingOfficialPanel = false }
        }

        let opened = await bridge.openLoginModal()
        guard !Task.isCancelled, model.officialPanel == panel else { return }
        if opened {
            if panel == .scan { await bridge.switchToQRCodeTab() }
        } else {
            model.errorText = "请在下方官方页面点「登录」。页面加载失败时可点「重载」。"
        }
    }

    private func finishOfficialLogin() {
        guard !finishingOfficialLogin, !openingOfficialPanel, !usesFixtures else { return }
        finishingOfficialLogin = true
        model.errorText = nil
        loginTask = Task {
            defer { finishingOfficialLogin = false }
            let didLogin = await environment.completeLogin()
            guard !Task.isCancelled else { return }
            if didLogin {
                Haptics.success()
                dismiss()
            } else {
                model.errorText = "还没确认登录。请完成下方官方验证后再点「完成」。"
            }
        }
    }

    private func sendCode() {
        guard !usesFixtures, let phone = model.beginSending() else { return }
        loginTask = Task {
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
        guard !usesFixtures, let request = model.beginLogin() else { return }
        loginTask = Task {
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

}
