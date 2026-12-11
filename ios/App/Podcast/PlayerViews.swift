import SwiftUI

/// 画面の下（タブバーの上）に常に出る小さなプレーヤー。押すと全画面
struct MiniPlayer: View {
    @State private var store = PodcastStore.shared
    var onOpen: () -> Void

    var body: some View {
        if let ep = store.nowPlaying {
            HStack(spacing: 10) {
                ArtworkView(url: ep.artworkURL, fallback: ep.feedTitle, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ep.title).font(.footnote.weight(.semibold)).lineLimit(1)
                        .accessibilityIdentifier("nowPlayingTitle")
                    Text(remaining).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { store.togglePlay() } label: {
                    Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(store.isPlaying ? "一時停止" : "再生")
                Button { store.skip(by: PodcastStore.skipForward) } label: {
                    Image(systemName: "goforward.30")
                        .font(.body)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("30秒送る")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("miniPlayer")
        } else {
            HStack {
                Image(systemName: "headphones").foregroundStyle(.secondary)
                Text("再生中の回はありません").font(.footnote).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
        }
    }

    private var remaining: String {
        let ep = store.nowPlaying
        let total = store.duration > 0 ? store.duration : Double(ep?.durationSec ?? 0)
        let left = max(0, total - store.currentTime)
        return "\(ep?.feedTitle ?? "") · 残り \(Duration.clock(left))"
    }
}

private final class ScrubBox {
    var value: Double = 0
    var dragging = false
}

/// 全画面のプレーヤー: アートワーク・シーク・15秒戻し／30秒送り・速度・次に聴く回
struct FullPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = PodcastStore.shared
    @State private var scrubbing: Double?
    /// つまみの最後の値と「持っている最中か」（State は set の直後に読むと古いので、参照型で持つ）
    @State private var scrubBox = ScrubBox()
    @State private var showSpeed = false
    /// コメントを書く回（聴いている途中の入口・段階3.5）
    @State private var commentTarget: Episode?

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("閉じる")
                Spacer()
                if let ep = store.nowPlaying, let q = store.queueName(of: ep.id) {
                    Text(q).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Theme.chip, in: Capsule())
                }
                Spacer()
                // コメント（聴いている途中に書く・直す）
                if let ep = store.nowPlaying {
                    Button { commentTarget = ep } label: {
                        Image(systemName: store.comment(for: ep) == nil ? "text.bubble" : "text.bubble.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(store.comment(for: ep) == nil ? "コメント" : "コメントを直す")
                    .accessibilityIdentifier("playerComment")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            }
            .buttonStyle(.plain)

            if let ep = store.nowPlaying {
                Button { openShow(ep.feedId) } label: {
                    ArtworkView(url: ep.artworkURL, fallback: ep.feedTitle, size: 280)
                        .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("番組のアートワーク")
                .accessibilityIdentifier("playerArtwork")
                VStack(spacing: 6) {
                    Text(ep.title).font(.headline).multilineTextAlignment(.center).lineLimit(3)
                    HStack(spacing: 6) {
                        Button { openShow(ep.feedId) } label: {
                            HStack(spacing: 2) {
                                Text(ep.feedTitle)
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                            }
                            .font(.subheadline)
                            .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(ep.feedTitle)
                        .accessibilityIdentifier("playerShow")
                        if store.isDownloaded(ep.id) {
                            Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(Theme.readGreen)
                                .accessibilityLabel("ダウンロード済み")
                        }
                    }
                }
                .padding(.horizontal, 24)
                if let c = store.comment(for: ep) {
                    // 書いたコメント（記事・一覧と同じ控えめな灰色・2行まで）。押すと直せる
                    Button { commentTarget = ep } label: {
                        Label { Text(c) } icon: { Image(systemName: "text.bubble") }
                            .labelStyle(CommentLabelStyle())
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 24)
                    .accessibilityIdentifier("playerCommentText")
                }
                scrubber
                controls
                speedRow
                upNext
            } else {
                Spacer()
                Text("再生中の回はありません").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .background(Color(uiColor: .systemBackground))
        .sheet(item: $commentTarget) { ep in
            EpisodeCommentSheet(episode: ep)
                .presentationDetents([.medium, .large])
                .presentationBackground(Color(uiColor: .systemBackground))
        }
        #if DEBUG
        .task {
            if ProcessInfo.processInfo.arguments.contains("-tayoriPlayerComment"), let ep = store.nowPlaying {
                try? await Task.sleep(for: .milliseconds(600))
                commentTarget = ep
            }
        }
        #endif
    }

    /// 番組の画面へ: プレーヤーを閉じてから、ポッドキャストのタブでその番組を開く
    private func openShow(_ feedId: Int) {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            PodcastRouter.shared.openShow(feedId: feedId)
        }
    }

    private var total: Double {
        store.duration > 0 ? store.duration : Double(store.nowPlaying?.durationSec ?? 0)
    }

    private var scrubber: some View {
        let t = scrubbing ?? store.currentTime
        return VStack(spacing: 4) {
            Slider(
                value: Binding(get: { min(t, max(total, 1)) }, set: { v in
                    // 離したあとに遅れて届く set で「つまみを持っている」状態に戻さない
                    guard scrubBox.dragging else { return }
                    scrubBox.value = v
                    scrubbing = v
                }),
                in: 0...max(total, 1),
                onEditingChanged: { editing in
                    if editing {
                        scrubBox.dragging = true
                        scrubBox.value = scrubbing ?? store.currentTime
                    } else {
                        // 最後の値は State でなく箱から読む（State の読みは直前の set に遅れる）
                        // この closure は描画の最中に呼ばれることがあり、ここで State を nil に戻すと無視されて
                        // つまみが掴まれたまま（バーが止まる）になる。次の runloop で戻す
                        scrubBox.dragging = false
                        let target = scrubBox.value
                        Task { @MainActor in
                            store.seek(to: target)
                            scrubbing = nil
                        }
                    }
                }
            )
            .accessibilityLabel("再生位置")
            HStack {
                Text(Duration.clock(t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Text("-" + Duration.clock(max(0, total - t))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 44) {
            Button { store.skip(by: -PodcastStore.skipBack) } label: {
                Image(systemName: "gobackward.15").font(.system(size: 30))
            }
            .accessibilityLabel("15秒戻す")
            Button { store.togglePlay() } label: {
                ZStack {
                    Circle().fill(Theme.accent).frame(width: 72, height: 72)
                    if store.isBuffering {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 30)).foregroundStyle(.white)
                            .offset(x: store.isPlaying ? 0 : 2)
                    }
                }
            }
            .accessibilityLabel(store.isPlaying ? "一時停止" : "再生")
            Button { store.skip(by: PodcastStore.skipForward) } label: {
                Image(systemName: "goforward.30").font(.system(size: 30))
            }
            .accessibilityLabel("30秒送る")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    /// 速度: −／＋ で 0.1 ずつ・数字を押すとよく使う値の一覧
    private var speedRow: some View {
        HStack(spacing: 14) {
            Button { store.setSpeed(store.speed - 0.1) } label: {
                Image(systemName: "minus").frame(width: 36, height: 32)
            }
            .disabled(store.speed <= PodcastStore.speedRange.lowerBound + 0.001)
            .accessibilityLabel("遅くする")
            Menu {
                ForEach([0.8, 1.0, 1.2, 1.3, 1.5, 1.7, 2.0, 2.5, 3.0], id: \.self) { v in
                    Button(String(format: "%.1f×", v)) { store.setSpeed(v) }
                }
            } label: {
                Text(String(format: "%.1f×", store.speed))
                    .font(.headline.monospacedDigit())
                    .frame(minWidth: 64)
                    .padding(.vertical, 6)
                    .background(Theme.chip, in: Capsule())
            }
            .accessibilityLabel("再生速度")
            .accessibilityValue(String(format: "%.1f倍", store.speed))
            Button { store.setSpeed(store.speed + 0.1) } label: {
                Image(systemName: "plus").frame(width: 36, height: 32)
            }
            .disabled(store.speed >= PodcastStore.speedRange.upperBound - 0.001)
            .accessibilityLabel("速くする")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    /// 次に聴く回（聴き終えたら進む先: 同じキューの先頭 → 右隣のキュー）
    @ViewBuilder
    private var upNext: some View {
        if let ep = store.nowPlaying {
            var book = store.state.book
            let next = book.finish(ep.id, playingFrom: store.state.playingQueue)
            if let next {
                HStack(spacing: 8) {
                    Text("次").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    Text(next.episode.title).font(.caption).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(book.queue(next.queue)?.name ?? "").font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.chip, in: RoundedRectangle(cornerRadius: 10))
            } else {
                Text("このあとは止まります（キューの最後）").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
