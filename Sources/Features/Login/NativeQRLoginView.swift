import SwiftUI
import CoreImage.CIFilterBuiltins

struct NativeQRLoginView: View {
    private enum QRLoginStep {
        case create, poll(XHSNativeLogin.QRCode), finish
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var login = XHSNativeLogin(signer: SignatureFactory.swiftNative())
    @State private var step = QRLoginStep.create
    @State private var qrImage: CGImage?
    @State private var instruction = "正在获取二维码…"
    @State private var lastAutoRefresh: Date?
    @State private var errorMessage: String?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            if let qrImage {
                Image(decorative: qrImage, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(24)
                    .background(.white)
                    .frame(maxWidth: 264)
                    .accessibilityLabel("小红书登录二维码")
            } else if errorMessage == nil {
                ProgressView()
            }
            if let errorMessage {
                Button(errorMessage) {
                    self.errorMessage = nil
                    attempt += 1
                }
                if case .finish = step {
                    Button("重新扫码") {
                        step = .create
                        lastAutoRefresh = nil
                        self.errorMessage = nil
                        attempt += 1
                    }
                }
            } else {
                Text(instruction)
            }
            if lastAutoRefresh != nil, qrImage != nil {
                Text("二维码已过期，已自动刷新")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
            Spacer()
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: attempt) { await run() }
    }

    @MainActor
    private func run() async {
        do {
            while !Task.isCancelled {
                switch step {
                case .create:
                    instruction = "正在获取二维码…"
                    let qr = try await login.createQRCode()
                    try Task.checkCancellation()
                    let filter = CIFilter.qrCodeGenerator()
                    filter.message = Data(qr.url.utf8)
                    guard let output = filter.outputImage,
                          let image = CIContext().createCGImage(output, from: output.extent) else {
                        throw APIError.decoding("二维码图像生成失败")
                    }
                    qrImage = image
                    instruction = "请用小红书 App 扫码登录"
                    step = .poll(qr)
                case .poll(let qr):
                    try await Task.sleep(for: .seconds(2))
                    let status = try await login.pollQRCode(qr)
                    try Task.checkCancellation()
                    switch status {
                    case .waiting, .scanned:
                        instruction = status == .waiting ? "请用小红书 App 扫码登录" : "已扫码，请在手机上确认登录"
                    case .confirmed:
                        qrImage = nil
                        instruction = "正在读取账号…"
                        step = .finish
                    case .expired:
                        qrImage = nil
                        step = .create
                        // 服务端短时间内反复判定过期时暂停换码，避免持续申请无效码。
                        let now = Date.now
                        if let previous = lastAutoRefresh, now.timeIntervalSince(previous) < 10 {
                            lastAutoRefresh = nil
                            errorMessage = "新二维码已过期，点击重试"
                            return
                        }
                        lastAutoRefresh = now
                    }
                case .finish:
                    // 确认后的码可能已被消费，断网恢复后继续验证手里的会话。
                    let result = try await login.finishQRLogin()
                    try Task.checkCancellation()
                    guard environment.completeNativeLogin(result) else {
                        errorMessage = "未取得登录账号，点击重试"
                        return
                    }
                    Haptics.success()
                    dismiss()
                    return
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            if error is URLError {
                errorMessage = "网络异常，点击重试"
            } else {
                let status = (error as? APIError)?.responseCode.map { "（\($0)）" } ?? ""
                errorMessage = "扫码登录失败\(status)，点击重试"
            }
        }
    }
}
