import AVFoundation
import SwiftUI
import UIKit

/// 播放器状态：主地址播不了就换备用线路，全挂了才报失败。
@Observable
final class VideoPlayerModel {
    private(set) var player: AVPlayer?
    private(set) var failed = false
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    var speed: Double = 1

    private var urls: [URL] = []
    private var index = 0
    private var observer: NSObjectProtocol?
    private var timeObserver: Any?

    func configure(urls: [URL]) {
        guard player == nil, !failed, !urls.isEmpty else { return }
        self.urls = urls
        start()
    }

    private func start() {
        guard index < urls.count else {
            failed = true
            player = nil
            isPlaying = false
            return
        }
        let item = AVPlayerItem(url: urls[index])
        let created = AVPlayer(playerItem: item)
        created.automaticallyWaitsToMinimizeStalling = true
        player = created
        observer = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.next()
        }
        timeObserver = created.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            guard let self else { return }
            self.currentTime = time.seconds.isFinite ? time.seconds : 0
            let total = item.duration.seconds
            if total.isFinite, total > 0 { self.duration = total }
            self.isPlaying = created.rate > 0
        }
        created.play()
        created.rate = Float(speed)
        isPlaying = true
    }

    private func next() {
        cleanupObservers()
        index += 1
        start()
    }

    func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            player.rate = Float(speed)
            isPlaying = true
        }
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = max(0, seconds)
    }

    func setSpeed(_ value: Double) {
        speed = value
        if isPlaying { player?.rate = Float(value) }
    }

    func stop() {
        player?.pause()
        cleanupObservers()
        player = nil
        isPlaying = false
    }

    private func cleanupObservers() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }
}

/// 最小的 AVPlayerLayer 容器：不用 AVKit 的 VideoPlayer，避免它自带的控制器与手势和滚动视图打架。
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerContainer: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerContainer {
        let view = PlayerContainer()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerContainer, context: Context) {
        uiView.playerLayer.player = player
    }

    static func dismantleUIView(_ uiView: PlayerContainer, coordinator: ()) {
        uiView.playerLayer.player = nil
    }
}

/// 视频笔记播放器：进度条、倍速、全屏，失败换备用线路，再失败退官方播放器。
struct VideoPlayerView: View {
    let url: URL
    var backupURLs: [URL] = []
    var poster: URL?
    var aspectRatio: CGFloat = 0.75
    var officialURL: URL?

    @Environment(AppEnvironment.self) private var environment
    @State private var model = VideoPlayerModel()
    @State private var showOfficial = false
    @State private var playerBridge: XHSWebBridge?
    @State private var isFullscreen = false

    private let speeds: [Double] = [0.5, 1, 1.5, 2]

    var body: some View {
        ZStack {
            if let player = model.player, !model.failed {
                PlayerLayerView(player: player)
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .background(Color.black)
                    .onTapGesture { model.toggle() }
                    .overlay(alignment: .bottom) { controls }
                    .overlay(alignment: .topTrailing) {
                        Button {
                            isFullscreen = true
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(.black.opacity(0.35), in: Circle())
                        }
                        .padding(Theme.Spacing.s)
                        .accessibilityLabel("全屏播放")
                    }
            } else if model.failed {
                VStack(spacing: Theme.Spacing.s) {
                    posterView
                    Text("这个视频不能直接播放（地址过期或格式不支持）")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                    if officialURL != nil {
                        Button("用官方播放器打开") { openOfficial() }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.bottom, Theme.Spacing.s)
            } else {
                posterView.overlay { ProgressView() }
            }
        }
        .task { model.configure(urls: [url] + backupURLs) }
        .onDisappear { model.stop() }
        .fullScreenCover(isPresented: $isFullscreen) {
            fullscreenPlayer
        }
        .sheet(isPresented: $showOfficial, onDismiss: { playerBridge = nil }) {
            NavigationStack {
                if let playerBridge, let officialURL {
                    WebViewHost(bridge: playerBridge, initialURL: officialURL.absoluteString)
                        .navigationTitle("官方播放器")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("关闭") { showOfficial = false }
                            }
                        }
                }
            }
        }
    }

    // MARK: - 控制条

    private var controls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(timeText(model.currentTime))
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.white)
                    .monospacedDigit()

                Slider(
                    value: Binding(
                        get: { min(model.currentTime, max(model.duration, 0.1)) },
                        set: { model.seek(to: $0) }
                    ),
                    in: 0...max(model.duration, 0.1)
                )
                .tint(.white)
                .accessibilityLabel("播放进度")

                Text(timeText(model.duration))
                    .font(Theme.Typography.meta)
                    .foregroundStyle(.white)
                    .monospacedDigit()
            }

            HStack(spacing: Theme.Spacing.m) {
                Button {
                    model.toggle()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .accessibilityLabel(model.isPlaying ? "暂停" : "播放")

                Menu {
                    ForEach(speeds, id: \.self) { speed in
                        Button {
                            model.setSpeed(speed)
                        } label: {
                            if abs(model.speed - speed) < 0.01 {
                                Label("\(speedText(speed))", systemImage: "checkmark")
                            } else {
                                Text(speedText(speed))
                            }
                        }
                    }
                } label: {
                    Text(speedText(model.speed))
                        .font(Theme.Typography.meta)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.18), in: Capsule())
                }

                Spacer()
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, 8)
        .background(.black.opacity(0.35))
    }

    private var fullscreenPlayer: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player = model.player {
                PlayerLayerView(player: player)
                    .ignoresSafeArea()
                    .onTapGesture { model.toggle() }
            }
            VStack {
                HStack {
                    Spacer()
                    Button {
                        isFullscreen = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.black.opacity(0.4), in: Circle())
                    }
                    .accessibilityLabel("退出全屏")
                }
                .padding(Theme.Spacing.l)
                Spacer()
                controls
            }
        }
        .statusBarHidden()
    }

    private var posterView: some View {
        RemoteImage(url: poster, maxPixel: 900)
            .aspectRatio(aspectRatio, contentMode: .fit)
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func speedText(_ speed: Double) -> String {
        speed == floor(speed) ? "\(Int(speed))x" : "\(speed)x"
    }

    private func openOfficial() {
        guard XHSWebBridge.isOfficialPage(officialURL) else { return }
        let browser = XHSWebBridge(dataStore: environment.webBridge.dataStore)
        browser.userFacingActive = true
        playerBridge = browser
        showOfficial = true
    }
}
