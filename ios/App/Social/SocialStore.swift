import Foundation
import Observation

/// X タブのタイムライン（新しい順・下へ引いて更新・末尾で next を使って続き）と既読の送信。
/// 既読: 画面に出たカードの id を貯め、数秒ごとにまとめて POST /api/social/posts/read。失敗は黙って次回に回す
@MainActor
@Observable
final class SocialStore {
    static let shared = SocialStore()
    static let platform = "x"
    static let readFlushInterval: Swift.Duration = .seconds(4)

    private(set) var posts: [SocialPost] = []
    private(set) var next: String?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var error: String?
    private(set) var loadedOnce = false

    let translator = SocialTranslator()

    @ObservationIgnored private var pendingRead: Set<Int> = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    /// DEBUG のデモ（-tayoriSocialDemo）: サーバーなしで決まった投稿を並べる
    @ObservationIgnored private(set) var isDemo = false

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-tayoriSocialDemo") { applyDemo(showOriginal: args.contains("-tayoriSocialOriginal")) }
        #endif
    }

    func reload() async {
        if isDemo {
            loadedOnce = true
            return
        }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await TayoriAPI.shared.socialPosts(platform: Self.platform)
            posts = page.posts
            next = page.next
            error = nil
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loadedOnce = true
    }

    /// 末尾のカードが出たら続きを読む
    func loadMoreIfNeeded(after post: SocialPost) async {
        guard !isDemo, let cursor = next, !isLoadingMore, post.id == posts.last?.id else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await TayoriAPI.shared.socialPosts(platform: Self.platform, before: cursor)
            let known = Set(posts.map(\.id))
            posts += page.posts.filter { !known.contains($0.id) }
            next = page.next
        } catch {
            // 続きの失敗は黙って次に末尾へ来たときにやり直す
        }
    }

    // MARK: - 既読

    func seen(_ post: SocialPost) {
        guard post.readAt == nil, !isDemo else { return }
        pendingRead.insert(post.id)
    }

    /// 画面に出ている間だけ回す（SocialTimelineView の .task）
    func runReadLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.readFlushInterval)
            await flushRead()
        }
    }

    func flushRead() async {
        guard !pendingRead.isEmpty else { return }
        let ids = Array(pendingRead.prefix(200))
        do {
            _ = try await TayoriAPI.shared.markSocialRead(ids)
            pendingRead.subtract(ids)
            let done = Set(ids)
            let now = ISO8601DateFormatter().string(from: Date())
            for i in posts.indices where done.contains(posts[i].id) && posts[i].readAt == nil { posts[i].readAt = now }
        } catch {
            // 黙って次回に回す
        }
    }

    // MARK: - デモ

    #if DEBUG
    func applyDemo(showOriginal: Bool) {
        isDemo = true
        posts = SocialDemo.posts()
        next = nil
        error = nil
        loadedOnce = true
        translator.demoTranslations = SocialDemo.translations
        if showOriginal { translator.showingOriginal = Set(posts.map(\.translationKey)) }
    }
    #endif
}
