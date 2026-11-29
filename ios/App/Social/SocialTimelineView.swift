import SwiftUI
import Translation

/// 下のタブ「X」: Grok Bot が送った X の投稿のタイムライン（新しい順）
struct SocialTimelineView: View {
    @State private var store = SocialStore.shared
    @State private var viewer: SocialMediaViewerItem?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if store.isTranslatingIncoming && !store.posts.isEmpty && !store.isLoadingMore {
                        // 下へ引いて更新: 新しい投稿を訳している間は今の一覧のまま、上に小さく
                        TranslatingLabel()
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("social-translating-incoming")
                    }
                    if let e = store.error, !store.posts.isEmpty {
                        Text("更新できませんでした（\(e)）")
                            .font(.footnote)
                            .foregroundStyle(Theme.error)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(store.posts) { post in
                        SocialPostCard(post: post, translator: store.translator) { media, i in
                            viewer = SocialMediaViewerItem(media: media, tapped: i)
                        }
                            .onAppear {
                                store.translator.request(post)
                                Task { await store.loadMoreIfNeeded(after: post) }
                            }
                            .onScrollVisibilityChange(threshold: 0.6) { visible in
                                if visible { store.seen(post) }
                            }
                        .id(post.id)
                        Divider()
                    }
                    if store.isLoadingMore {
                        ProgressView().padding(.vertical, 20)
                    }
                    if store.posts.isEmpty {
                        placeholder
                            .containerRelativeFrame(.vertical, alignment: .center)
                    }
                }
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await store.reload(userInitiated: true) }
            #if DEBUG
            // 撮影用: -tayoriSocialScrollVideo で動画の投稿まで送る
            .task(id: store.posts.count) {
                guard ProcessInfo.processInfo.arguments.contains("-tayoriSocialScrollVideo"),
                      let p = store.posts.first(where: { $0.media.contains { $0.isVideo } }) else { return }
                try? await Task.sleep(for: .milliseconds(400))
                proxy.scrollTo(p.id, anchor: .top)
            }
            #endif
            .navigationTitle("X")
            .navigationBarTitleDisplayMode(.inline)
            .background(Color(uiColor: .systemBackground))
            // 本文のリンクはアプリ内 Safari で（Safari アプリにも X にも出さない。x.com 等は linkified でリンクにしていない）
            .environment(\.openURL, OpenURLAction { url in
                if SocialFormat.isXHost(url.host) { return .discarded }
                SafariPresenter.present(url: url) {}
                return .handled
            })
            .fullScreenCover(item: $viewer) { SocialMediaViewer(item: $0) }
            }
        }
        // 言語データのダウンロードの確認はシステムがこの画面の上に出す（Translation の正規の流れ）
        .translationTask(store.translator.configuration) { session in
            await store.translator.run(session)
        }
        .task {
            if !store.loadedOnce { await store.reload() }
            #if DEBUG
            // 撮影用: -tayoriSocialPlayURL <mp4 の URL> でその動画を全画面ビューアで再生
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-tayoriSocialPlayURL"), i + 1 < args.count {
                viewer = SocialMediaViewerItem(media: [SocialMedia(type: "video", url: args[i + 1])], tapped: 0)
            }
            // 撮影用: -tayoriSocialViewer で画像 4 枚の投稿のビューアを開く
            if ProcessInfo.processInfo.arguments.contains("-tayoriSocialViewer"),
               let p = store.posts.first(where: { $0.media.count == 4 }) {
                viewer = SocialMediaViewerItem(media: p.media, tapped: 0)
            }
            #endif
        }
        .task { await store.runReadLoop() }
        .preferredColorScheme(Self.debugScheme)
        .onDisappear { Task { await store.flushRead() } }
    }

    /// DEBUG の撮影だけ: -tayoriSocialDark でダークを確かめる（アプリは Info.plist でライト固定・c7e1b7b）
    private static var debugScheme: ColorScheme? {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-tayoriSocialDark") ? .dark : nil
        #else
        return nil
        #endif
    }

    @ViewBuilder
    private var placeholder: some View {
        if store.isTranslatingIncoming {
            TranslatingLabel()
        } else if !store.loadedOnce || (store.isLoading && store.error == nil) {
            ProgressView()
        } else if let e = store.error {
            ContentUnavailableView {
                Label("読み込めませんでした", systemImage: "exclamationmark.triangle")
            } description: {
                Text(e)
            } actions: {
                Button("もう一度") { Task { await store.reload() } }
            }
        } else {
            ContentUnavailableView("まだ投稿がありません", systemImage: "bubble.left.and.bubble.right",
                                   description: Text("Grok Bot が送った X の投稿がここに並びます。下へ引いて更新できます。"))
        }
    }
}

/// 「翻訳中…」（くるくる＋文字）
private struct TranslatingLabel: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text("翻訳中…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
