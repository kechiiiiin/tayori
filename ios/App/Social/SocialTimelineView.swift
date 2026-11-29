import SwiftUI
import Translation

/// 下のタブ「X」: Grok Bot が送った X の投稿のタイムライン（新しい順）
struct SocialTimelineView: View {
    @State private var store = SocialStore.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let e = store.error, !store.posts.isEmpty {
                        Text("更新できませんでした（\(e)）")
                            .font(.footnote)
                            .foregroundStyle(Theme.error)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(store.posts) { post in
                        SocialPostCard(post: post, translator: store.translator)
                            .onAppear {
                                store.translator.request(post)
                                Task { await store.loadMoreIfNeeded(after: post) }
                            }
                            .onScrollVisibilityChange(threshold: 0.6) { visible in
                                if visible { store.seen(post) }
                            }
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
            .refreshable { await store.reload() }
            .navigationTitle("X")
            .navigationBarTitleDisplayMode(.inline)
            .background(Color(uiColor: .systemBackground))
        }
        // 言語データのダウンロードの確認はシステムがこの画面の上に出す（Translation の正規の流れ）
        .translationTask(store.translator.configuration) { session in
            await store.translator.run(session)
        }
        .task {
            if !store.loadedOnce { await store.reload() }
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
        if !store.loadedOnce || (store.isLoading && store.error == nil) {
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
