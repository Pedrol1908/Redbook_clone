import CoreImage.CIFilterBuiltins
import SwiftUI
import WebKit

/// 登录页（复刻官方登录流程的界面结构）：
/// 账号页 → 选择登录方式 → 手机号验证码 / 扫码登录。
/// 底层请求都走 XHSWebBridge（在官方网页上下文里发，cookie 与签名由页面提供）。
struct LoginView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var model = LoginViewModel()
    @State private var showMethods = false
    @State private var step: Step = .account
    @State private var nickname = ""
    @State private var avatarURL: URL?
    @State private var isLoggedIn = false

    private enum Step: Equatable { case account, phone, qr, web }

    private var bridge: XHSWebBridge { environment.webBridge }

    var body: some View {
        Group {
            if step == .web {
                // 网页登录：同一个 WKWebView 直接铺开给用户操作
                VStack(spacing: 0) {
                    webNavBar
                    WebViewHost(bridge: bridge)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ZStack {
                    // 隐藏的 WKWebView：保持页面上下文存活，登录请求都从这里发
                    WebViewHost(bridge: bridge)
                        .frame(width: 1, height: 1)
                        .opacity(0.01)
                        .allowsHitTesting(false)

                    switch step {
                    case .account:
                        accountScreen
                    case .phone:
                        phoneScreen
                    case .qr:
                        qrScreen
                    case .web:
                        EmptyView()
                    }
                }
            }
        }
        .sheet(isPresented: $showMethods) {
            methodSheet
                .presentationDetents([.height(220)])
        }
        .task {
            await refreshAccount()
        }
        .onChange(of: step) { _, newValue in
            if newValue == .web {
                Task {
                    _ = await bridge.loadPage("https://www.xiaohongshu.com/explore")
                    await bridge.openLoginEntry()
                }
            }
        }
        .onDisappear {
            bridge.detach()
        }
    }

    // MARK: - 账号页

    private var accountScreen: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)

            brand

            Spacer(minLength: 28)

            if isLoggedIn {
                AsyncImage(url: avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Color(.systemGray5))
                }
                .frame(width: 76, height: 76)
                .clipShape(Circle())

                Text(nickname.isEmpty ? "已登录账号" : nickname)
                    .font(.system(size: 17, weight: .medium))
                    .padding(.top, 10)

                Button {
                    environment.settings.useWebSource = true
                    environment.reloadDataSource()
                    environment.selectedTab = .feed
                    dismiss()
                } label: {
                    Text("登录此账号")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(brandRed, in: Capsule())
                }
                .padding(.horizontal, 28)
                .padding(.top, 22)
            } else {
                Button {
                    showMethods = true
                } label: {
                    Text("登录此账号")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(brandRed, in: Capsule())
                }
                .padding(.horizontal, 28)
            }

            Button {
                showMethods = true
            } label: {
                HStack(spacing: 4) {
                    Text("其他登录方式")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 14))
                .foregroundStyle(Color(.secondaryLabel))
            }
            .padding(.top, 16)

            Spacer()

            agreementRow
                .padding(.bottom, 24)
        }
        .background(Color(.systemBackground))
        .overlay(alignment: .topTrailing) {
            Button("关闭") { dismiss() }
                .font(.system(size: 15))
                .foregroundStyle(Color(.secondaryLabel))
                .padding(16)
        }
    }

    private var brand: some View {
        VStack(spacing: 8) {
            Text("小红书")
                .font(.system(size: 40, weight: .heavy))
                .foregroundStyle(brandRed)
            Text("标 记 我 的 生 活")
                .font(.system(size: 12))
                .foregroundStyle(Color(.secondaryLabel))
        }
    }

    private var agreementRow: some View {
        HStack(spacing: 6) {
            Button {
                model.agreed.toggle()
            } label: {
                Image(systemName: model.agreed ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(model.agreed ? brandRed : Color(.tertiaryLabel))
            }
            Text("我已阅读并同意《用户协议》《隐私政策》《儿童/青少年个人信息保护规则》")
                .font(.system(size: 11))
                .foregroundStyle(Color(.secondaryLabel))
        }
        .padding(.horizontal, 28)
    }

    // MARK: - 选择登录方式

    private var methodSheet: some View {
        VStack(spacing: 18) {
            HStack {
                Text("选择登录方式")
                    .font(.system(size: 15, weight: .medium))
                Spacer()
                Button {
                    showMethods = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14))
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)

            HStack(spacing: 28) {
                methodButton("QQ", icon: "message.circle") {
                    showMethods = false
                    step = .web
                }
                methodButton("手机", icon: "iphone") {
                    showMethods = false
                    step = .phone
                }
                methodButton("微博", icon: "at.circle") {
                    showMethods = false
                    step = .web
                }
                methodButton("Apple", icon: "apple.logo") {
                    showMethods = false
                    step = .web
                }
            }
            .padding(.top, 6)

            Text("QQ / 微博 / Apple / 微信 需要对应 SDK，当前走官方网页登录或扫码登录")
                .font(.system(size: 11))
                .foregroundStyle(Color(.tertiaryLabel))
                .padding(.horizontal, 20)

            Spacer(minLength: 0)
        }
    }

    private func methodButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 22))
                    .foregroundStyle(Color(.label))
                    .frame(width: 52, height: 52)
                    .background(Color(.systemGray6), in: Circle())
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(.label))
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 手机号验证码

    private var phoneScreen: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    step = .account
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Color(.label))
                }
                Spacer()
                Text("手机密码登录")
                    .font(.system(size: 17, weight: .medium))
                Spacer()
                Color.clear.frame(width: 24, height: 24)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("+\(model.zone)")
                        .font(.system(size: 17))
                        .foregroundStyle(Color(.label))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(.secondaryLabel))
                    TextField("请输入手机号", text: $model.phone)
                        .keyboardType(.numberPad)
                        .font(.system(size: 17))
                }
                .padding(.vertical, 16)
                Divider()

                HStack(spacing: 8) {
                    TextField("请输入验证码", text: $model.code)
                        .keyboardType(.numberPad)
                        .font(.system(size: 17))
                    Button {
                        Task { await model.sendCode(bridge: bridge) }
                    } label: {
                        Text(model.isSending ? "发送中…" : (model.countdown > 0 ? "重新发送(\(model.countdown)s)" : "获取验证码"))
                            .font(.system(size: 14))
                            .foregroundStyle(model.canSendCode ? brandRed : Color(.tertiaryLabel))
                    }
                }
                .padding(.vertical, 16)
                Divider()
            }
            .padding(.horizontal, 28)
            .padding(.top, 30)

            if model.phone.count < 11 {
                Text("请输入 11 位手机号（当前 \(model.phone.count) 位）")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(.secondaryLabel))
                    .padding(.horizontal, 28)
                    .padding(.top, 8)
            }

            HStack {
                Text("网页内核：\(bridge.kernelText)")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(.tertiaryLabel))
                Spacer()
                Button("重载内核") { bridge.load() }
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 28)
            .padding(.top, 10)

            if !model.lastRaw.isEmpty {
                ScrollView {
                    Text(model.lastRaw)
                        .font(.system(size: 10, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 90)
                .padding(.horizontal, 28)
                .padding(.top, 8)
            }

            Text("小红书登录接口需要站点签名，原生直连会被网关拒绝（HTTP 500 create invoker failed）。请在官方网页里完成手机号或微信登录。")
                .font(.system(size: 12))
                .foregroundStyle(Color(.secondaryLabel))
                .padding(.horizontal, 28)
                .padding(.top, 10)

            Button("打开官方登录页") {
                step = .web
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(brandRed)
            .padding(.top, 14)

            Button {
                Task {
                    if await model.login(bridge: bridge) {
                        await refreshAccount()
                        step = .account
                    }
                }
            } label: {
                Text("登录")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(model.canLogin ? brandRed : Color(.systemGray4), in: Capsule())
            }
            .disabled(!model.canLogin)
            .padding(.horizontal, 28)
            .padding(.top, 28)

            if let successText = model.successText {
                Text(successText)
                    .font(.system(size: 12))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 28)
                    .padding(.top, 12)
            }

            if let errorText = model.errorText {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 28)
                    .padding(.top, 12)
            }

            Button("登录遇到问题？") {
                step = .web
            }
            .font(.system(size: 13))
            .foregroundStyle(brandRed)
            .padding(.top, 16)

            Spacer()

            Text("其他方式登录")
                .font(.system(size: 12))
                .foregroundStyle(Color(.tertiaryLabel))
            HStack(spacing: 28) {
                methodButton("微信", icon: "message.circle.fill") { step = .web }
                methodButton("QQ", icon: "message.circle") { step = .web }
                methodButton("微博", icon: "at.circle") { step = .web }
                methodButton("Apple", icon: "apple.logo") { step = .web }
            }
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(Color(.systemBackground))
        .safeAreaInset(edge: .top) {
            statusBanner
        }
    }

    // MARK: - 顶部状态条（永远可见，键盘弹起也不被挡）

    private var statusBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(bannerTitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(bannerIsError ? Color.red : Color.green)
            if !model.lastRaw.isEmpty {
                Text(model.lastRaw)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color(.secondaryLabel))
                    .lineLimit(5)
                    .textSelection(.enabled)
            }
            Text("build \(Self.buildTag)")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Color(.tertiaryLabel))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private var bannerTitle: String {
        if let errorText = model.errorText { return errorText }
        if let successText = model.successText { return successText }
        if model.isSending { return "发送中…" }
        if model.isLoggingIn { return "登录中…" }
        if model.phone.count < 11 { return "请输入 11 位手机号（当前 \(model.phone.count) 位）" }
        return "填好手机号后点「获取验证码」"
    }

    private var bannerIsError: Bool { model.errorText != nil }

    static let buildTag: String = Bundle.main.object(forInfoDictionaryKey: "BuildCommit") as? String ?? "-"

    // MARK: - 扫码登录

    private var qrScreen: some View {
        VStack(spacing: 16) {
            HStack {
                Button {
                    step = .account
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Color(.label))
                }
                Spacer()
                Text("扫码登录")
                    .font(.system(size: 17, weight: .medium))
                Spacer()
                Color.clear.frame(width: 24, height: 24)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            if let content = model.qrContent, let image = Self.qrImage(from: content) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 200, height: 200)
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(.systemGray6))
                    .frame(width: 200, height: 200)
                    .overlay {
                        Text("二维码")
                            .font(.system(size: 13))
                            .foregroundStyle(Color(.tertiaryLabel))
                    }
            }

            Text(model.qrStatusText)
                .font(.system(size: 13))
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            HStack(spacing: 12) {
                Button("刷新二维码") {
                    Task { await model.createQr(bridge: bridge) }
                }
                Button("我已扫码") {
                    Task {
                        if await model.pollQr(bridge: bridge) {
                            await refreshAccount()
                            step = .account
                        }
                    }
                }
            }
            .buttonStyle(.bordered)

            Button("改用网页登录") { step = .web }
                .font(.system(size: 13))
                .foregroundStyle(brandRed)
                .padding(.top, 8)

            Spacer()
        }
        .background(Color(.systemBackground))
        .task {
            await model.createQr(bridge: bridge)
        }
    }

    // MARK: - 网页登录兜底

    private var webNavBar: some View {
        HStack {
            Button {
                step = .account
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color(.label))
            }
            Spacer()
            Text("网页登录")
                .font(.system(size: 17, weight: .medium))
            Spacer()
            HStack(spacing: 12) {
                Button("重载") {
                    bridge.load("https://www.xiaohongshu.com/explore")
                }
                .font(.system(size: 15))
                Button("完成") {
                    Task {
                        await refreshAccount()
                        if isLoggedIn {
                            environment.settings.useWebSource = true
                            environment.reloadDataSource()
                            environment.selectedTab = .feed
                        }
                        dismiss()
                    }
                }
                .font(.system(size: 15))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.systemBackground))
    }

    // MARK: - 账号状态

    private func refreshAccount() async {
        if await readAccountState() { return }
        // 登录完状态可能还没进页面，重新加载一次再读
        _ = await bridge.loadPage("https://www.xiaohongshu.com/explore")
        _ = await readAccountState()
    }

    private func readAccountState() async -> Bool {
        let raw = await bridge.checkLoginRaw()
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            isLoggedIn = false
            return false
        }
        nickname = (obj["nickname"] as? String) ?? ""
        if let avatar = obj["avatar"] as? String, !avatar.isEmpty {
            avatarURL = URL(string: avatar)
        }
        isLoggedIn = (obj["loggedIn"] as? Bool) ?? false
        if !isLoggedIn {
            let keys = (obj["userKeys"] as? [String])?.joined(separator: ",") ?? ""
            model.errorText = "未检测到登录态（userKeys: \(keys)）"
        } else {
            model.errorText = nil
        }
        return isLoggedIn
    }

    private var brandRed: Color { Color(red: 1.0, green: 0.14, blue: 0.26) }

    static func qrImage(from string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
