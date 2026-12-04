import AVKit
import SwiftUI

/// 播放器状态：主地址播不了就换备用线路，全挂了才报失败。
@Observable
final class VideoPlayerModel {
    private(set) var player: AVPlayer?
    private(set) var failed = false

    private var urls: [URL] = []
    private var index = 0
    private var observer: NSObjectProtocol?

    func configure(urls: [URL]) {
        guard player == nil, !failed, !urls.isEmpty else { return }
        self.urls = urls
        start()
    }

    private func start() {
        guard index < urls.count else {
            failed = true
            player = nil
            return
        }
        let item = AVPlayerItem(url: urls[index])
        let created = AVPlayer(playerItem: item)
        player = created
        observer = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.next()
        }
        created.play()
    }

    private func next() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        index += 1
        start()
    }

    func stop() {
        player?.pause()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        player = nil
    }
}

/// 视频笔记播放器：AVPlayer 播官方状态里的 masterUrl（已升 https），失败退官方播放器。
struct VideoPlayerView: View {
    let url: URL
    var backupURLs: [URL] = []
    var poster: URL?
    var aspectRatio: CGFloat = 0.75
    /// 兜底：打开官方笔记页（官方播放器）
    var officialURL: URL?

    @Environment(AppEnvironment.self) private var environment
    @State private var model = VideoPlayerModel()
    @State private var showOfficial = false

    var body: some View {
        ZStack {
            if let player = model.player, !model.failed {
                VideoPlayer(player: player)
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .background(Theme.Color.surface)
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
        .sheet(isPresented: $showOfficial) {
            NavigationStack {
                WebViewHost(bridge: environment.webBridge)
                    .onAppear { environment.webBridge.userFacingActive = true }
                    .onDisappear { environment.webBridge.userFacingActive = false }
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

    private var posterView: some View {
        RemoteImage(url: poster, maxPixel: 900)
            .aspectRatio(aspectRatio, contentMode: .fit)
    }

    private func openOfficial() {
        guard let officialURL else { return }
        Task {
            _ = await environment.webBridge.loadPage(officialURL.absoluteString)
            showOfficial = true
        }
    }
}
