import Foundation
import Observation

/// X タブのタイムライン（新しい順・下へ引いて更新・末尾で next を使って続き）と既読の送信。
/// 取得した投稿は、訳が要るものを訳し終えてから（最長 SocialTranslator.waitLimit）一覧に入れる（原文を先に見せない）。
/// 既読: 画面に出たカードの id を貯め、数秒ごとにまとめて POST /api/social/posts/read。失敗は黙って次回に回す
@MainActor
@Observable
final class SocialStore {
    static let shared = SocialStore()
    static let platform = "x"
    static let readFlushInterval: Swift.Duration = .seconds(4)

    /// before（続きのカーソル）を受けて 1 ページ取る
    typealias Fetch = @MainActor (_ before: String?) async throws -> SocialPage

    private(set) var posts: [SocialPost] = []
    private(set) var next: String?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    /// 取得した投稿の訳を待っている（更新なら一覧の上に「翻訳中…」・空なら全体のローディングに「翻訳中…」）
    private(set) var isTranslatingIncoming = false
    private(set) var error: String?
    private(set) var loadedOnce = false

    let translator: SocialTranslator

    @ObservationIgnored private var fetch: Fetch
    @ObservationIgnored private var pendingRead: Set<Int> = []
    /// DEBUG のデモ（-tayoriSocialDemo）: サーバーなしで決まった投稿を並べる（既読は送らない）
    @ObservationIgnored private(set) var isDemo = false
    #if DEBUG
    /// -tayoriSocialDemoRefresh: 最初は新しい 2 件を除いて出し、続けて「下へ引いて更新」を 1 回走らせる（撮影用）
    @ObservationIgnored private var demoAutoRefresh = false
    #endif

    init(translator: SocialTranslator? = nil,
         fetch: @escaping Fetch = { try await TayoriAPI.shared.socialPosts(platform: "x", before: $0) }) {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let demo = args.contains("-tayoriSocialDemo")
        // デモの訳は端末の覚え（TranslationCache.shared）に残さない（次の起動で待ちが撮れなくなるので毎回まっさら）
        self.translator = demo ? SocialTranslator(cache: TranslationCache(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("social-demo-\(UUID().uuidString).json"))) : (translator ?? SocialTranslator())
        #else
        self.translator = translator ?? SocialTranslator()
        #endif
        self.fetch = fetch
        #if DEBUG
        if demo {
            applyDemo(showOriginal: args.contains("-tayoriSocialOriginal"),
                      slow: args.contains("-tayoriSocialSlowTranslate"),
                      autoRefresh: args.contains("-tayoriSocialDemoRefresh"))
        }
        #endif
    }

    /// 取得した投稿を訳してから返す（訳が揃うか、最長 waitLimit まで待つ）
    private func translated(_ incoming: [SocialPost]) async -> [SocialPost] {
        let pending = translator.enqueue(incoming)
        guard !pending.isEmpty else { return incoming }
        isTranslatingIncoming = true
        defer { isTranslatingIncoming = false }
        await translator.wait(for: pending)
        return incoming
    }

    /// 最初の読み込み・下へ引いて更新（userInitiated）。更新のときは諦めた言語をもう一度だけ試す
    func reload(userInitiated: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await fetch(nil)
            if userInitiated { translator.clearGivenUp() }
            let ready = await translated(page.posts)
            posts = ready
            next = page.next
            error = nil
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loadedOnce = true
        #if DEBUG
        if demoAutoRefresh {
            demoAutoRefresh = false
            Task {
                try? await Task.sleep(for: .seconds(1))
                await reload(userInitiated: true)
            }
        }
        #endif
    }

    /// 末尾のカードが出たら続きを読む（訳し終えてから末尾に足す）
    func loadMoreIfNeeded(after post: SocialPost) async {
        guard let cursor = next, !isLoadingMore, post.id == posts.last?.id else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await fetch(cursor)
            let known = Set(posts.map(\.id))
            let fresh = page.posts.filter { !known.contains($0.id) }
            let pending = translator.enqueue(fresh)
            await translator.wait(for: pending)
            let knownNow = Set(posts.map(\.id))
            posts += fresh.filter { !knownNow.contains($0.id) }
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
    /// デモも本番と同じ流れ（取得 → 訳す → 一覧へ）。取得と訳し手だけ差し替える
    func applyDemo(showOriginal: Bool, slow: Bool, autoRefresh: Bool) {
        isDemo = true
        demoAutoRefresh = autoRefresh
        translator.engine = SocialDemo.engine(slow: slow)
        let all = SocialDemo.posts()
        if showOriginal { translator.showingOriginal = Set(all.map(\.translationKey)) }
        var first = autoRefresh
        fetch = { _ in
            if first {
                first = false
                return SocialPage(posts: Array(all.dropFirst(2)), next: nil)
            }
            return SocialPage(posts: all, next: nil)
        }
    }
    #endif
}
