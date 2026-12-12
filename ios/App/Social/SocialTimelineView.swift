import SwiftUI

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
                        SocialPostCard(post: post, translator: store.translator,
                                       onOpenMedia: { media, i in viewer = SocialMediaViewerItem(media: media, tapped: i) },
                                       onTag: { t in Task { await store.setTag(t) } },
                                       onRate: { r in Task { await store.rate(post, r) } },
                                       onNote: { n in Task { await store.setNote(post, n) } })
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
            .safeAreaInset(edge: .top, spacing: 0) {
                SocialFilterBar(store: store)
            }
            .overlay(alignment: .bottom) {
                if let e = store.feedbackError {
                    Text(e)
                        .font(.footnote)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 12)
                        .transition(.opacity)
                        .accessibilityIdentifier("social-feedback-error")
                }
            }
            .animation(.default, value: store.feedbackError)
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
        // 訳のセッション（.translationTask）は RootView に付けてある（タブを開く前から先読みで訳すため）
        .task {
            // 保存した一覧（または先読みの結果）はもう出ている。古ければ裏で読み直し、訳し終えてから差し替わる
            await store.refreshIfStale(reason: "tab")
            await store.refreshTags()
            #if DEBUG
            // 撮影用: -tayoriSocialFilter kind=article / tag=AI で絞り込んだ状態から始める
            let fargs = ProcessInfo.processInfo.arguments
            if let i = fargs.firstIndex(of: "-tayoriSocialFilter"), i + 1 < fargs.count {
                let v = fargs[i + 1]
                if v.hasPrefix("kind=") { await store.setKind(String(v.dropFirst(5))) }
                if v.hasPrefix("tag=") { await store.setTag(String(v.dropFirst(4))) }
            }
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

/// タイムラインの上の横スクロールのチップ列: 「すべて」「記事」「ポスト」とタグ（上位）。選んだ状態は端末に覚えない
private struct SocialFilterBar: View {
    let store: SocialStore
    static let tagLimit = 12

    var body: some View {
        let f = store.filter
        let shownTags = Array(store.tags.prefix(Self.tagLimit).map(\.tag))
        let tags = (f.tag.map { shownTags.contains($0) ? shownTags : [$0] + shownTags }) ?? shownTags
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("すべて", selected: f.isEmpty, id: "all") { Task { await store.clearFilter() } }
                chip("記事", selected: f.kind == "article", id: "kind-article") { Task { await store.setKind("article") } }
                chip("ポスト", selected: f.kind == "post", id: "kind-post") { Task { await store.setKind("post") } }
                ForEach(tags, id: \.self) { t in
                    chip("#\(t)", selected: f.tag == t, id: "tag-\(t)") { Task { await store.setTag(t) } }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(height: 46)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemBackground))
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityIdentifier("social-filter-bar")
    }

    private func chip(_ title: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .foregroundStyle(selected ? Color(uiColor: .systemBackground) : Color(uiColor: .label))
                .background(selected ? Color(uiColor: .label) : Color(uiColor: .systemBackground), in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color(uiColor: .label) : Color(uiColor: .separator), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("social-filter-\(id)")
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
