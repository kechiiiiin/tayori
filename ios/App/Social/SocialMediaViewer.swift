import AVFoundation
import AVKit
import SwiftUI

/// 押した画像・動画を全画面で大きく見る（アプリ内・X へは行かない）。
/// 左右スワイプで同じ投稿の他の画像・動画・画像はピンチで拡大（ダブルタップで 2 倍／戻す）・下へ払うか × で閉じる。
/// 動画は mp4 の直リンクを AVPlayer で再生（開いたら自動再生・音あり・ページを移ったら一時停止・閉じたら解放）
struct SocialMediaViewerItem: Identifiable {
    enum Page: Equatable {
        case image(URL)
        case video(URL, loop: Bool)
    }

    let id = UUID()
    let pages: [Page]
    let start: Int

    /// media と押した位置から（画像・動画を並べる）。読めない URL が混ざるときは nil
    init?(media: [SocialMedia], tapped: Int) {
        let items = Array(media.prefix(4))
        let pages: [Page] = items.compactMap { m in
            guard let u = URL(string: m.url), u.scheme == "http" || u.scheme == "https" else { return nil }
            return m.isVideo ? .video(u, loop: m.type == "gif") : .image(u)
        }
        guard !pages.isEmpty, pages.count == items.count else { return nil }
        self.pages = pages
        self.start = min(max(0, tapped), pages.count - 1)
    }

    var hasVideo: Bool { pages.contains { if case .video = $0 { true } else { false } } }
}

struct SocialMediaViewer: View {
    let item: SocialMediaViewerItem
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var zoomed = false
    @State private var dragY: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
                .opacity(1 - min(0.6, abs(dragY) / 600))
                .ignoresSafeArea()
            TabView(selection: $page) {
                ForEach(item.pages.indices, id: \.self) { i in
                    Group {
                        switch item.pages[i] {
                        case .image(let url):
                            ZoomableImage(url: url, zoomed: $zoomed)
                        case .video(let url, let loop):
                            SocialVideoPage(url: url, loop: loop, active: page == i)
                        }
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: item.pages.count > 1 ? .automatic : .never))
            .scrollDisabled(zoomed)
            .offset(y: dragY)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { v in
                        guard !zoomed, abs(v.translation.height) > abs(v.translation.width) else { return }
                        dragY = max(0, v.translation.height)
                    }
                    .onEnded { v in
                        if !zoomed, v.translation.height > 120 || v.predictedEndTranslation.height > 300 {
                            dismiss()
                        } else {
                            withAnimation(.spring(duration: 0.25)) { dragY = 0 }
                        }
                    }
            )
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .padding(.trailing, 16)
            .padding(.top, 8)
            .accessibilityLabel("閉じる")
            .accessibilityIdentifier("social-viewer-close")
        }
        .onAppear {
            page = item.start
            if item.hasVideo { SocialVideoAudio.prepare() }
        }
        .onChange(of: page) { zoomed = false }
        .statusBarHidden()
    }
}

/// 動画 1 ページ: 表示中（active）になったら AVPlayer を作って自動再生・離れたら一時停止・消えたら解放
private struct SocialVideoPage: View {
    let url: URL
    let loop: Bool
    let active: Bool
    @State private var player: AVPlayer?
    @State private var endObserver: NSObjectProtocol?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
                    .accessibilityIdentifier("social-video-player")
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { if active { start() } }
        .onChange(of: active) { _, now in
            if now { start() } else { player?.pause() }
        }
        .onDisappear { release() }
        .accessibilityLabel("動画")
    }

    private func start() {
        if player == nil {
            let p = AVPlayer(url: url)
            player = p
            if loop {
                endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: p.currentItem, queue: .main) { _ in
                    p.seek(to: .zero)
                    p.play()
                }
            }
        }
        player?.play()
    }

    private func release() {
        if let o = endObserver { NotificationCenter.default.removeObserver(o); endObserver = nil }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}

/// 動画を開くときの音まわり。ポッドキャストが鳴っていれば一時停止（閉じても勝手に再開しない）、
/// セッションは .playback。ポッドキャスト側は再生の都度 .spokenAudio に自分で戻す（PodcastStore.resume）
enum SocialVideoAudio {
    @MainActor static func prepare() {
        if PodcastStore.shared.isPlaying { PodcastStore.shared.pause() }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }
}

/// 1 枚: ピンチで拡大（1〜4 倍）・拡大中はドラッグで動かす・ダブルタップで 2 倍／戻す
private struct ZoomableImage: View {
    let url: URL
    @Binding var zoomed: Bool
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else if phase.error != nil {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.white.opacity(0.5))
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(scale)
        .offset(offset)
        .contentShape(Rectangle())
        .gesture(
            MagnifyGesture()
                .onChanged { v in scale = min(4, max(1, base * v.magnification)) }
                .onEnded { _ in
                    base = scale
                    if scale <= 1.01 { reset() } else { zoomed = true }
                }
        )
        .simultaneousGesture(
            DragGesture()
                .onChanged { v in
                    guard scale > 1 else { return }
                    offset = CGSize(width: baseOffset.width + v.translation.width, height: baseOffset.height + v.translation.height)
                }
                .onEnded { _ in baseOffset = offset }
        )
        .onTapGesture(count: 2) {
            withAnimation(.spring(duration: 0.25)) {
                if scale > 1 { reset() } else {
                    scale = 2; base = 2; zoomed = true
                }
            }
        }
        .onChange(of: zoomed) { if !zoomed && scale > 1 { reset() } }
        .accessibilityLabel("画像")
    }

    private func reset() {
        scale = 1; base = 1; offset = .zero; baseOffset = .zero; zoomed = false
    }
}
