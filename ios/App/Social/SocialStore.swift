import Foundation
import Observation
import os

let socialLog = Logger(subsystem: "jp.kechiiiiin.tayori", category: "social")

/// 前回の一覧（最初のページ分）。起動したらまずこれを出し、古ければ裏で読み直す
struct SocialSnapshot: Codable {
    var posts: [SocialPost]
    var next: String?
    var fetchedAt: Date

    static let limit = 40

    static let defaultURL: URL = {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("social-posts.json")
    }()

    static func load(from url: URL) -> SocialSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SocialSnapshot.self, from: data)
    }

    func save(to url: URL) {
        var s = self
        s.posts = Array(posts.prefix(Self.limit))
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: url, options: .atomic) }
    }
}

/// X タブのタイムライン（新しい順・下へ引いて更新・末尾で next を使って続き）と既読の送信。
/// 取得した投稿は、訳が要るものを訳し終えてから（最長 SocialTranslator.waitLimit）一覧に入れる（原文を先に見せない）。
/// 一覧は端末に覚え（SocialSnapshot）、起動したら待たずに出す。起動時・前面に戻ったとき（RootView）と BGAppRefreshTask で先読みする。
/// 既読: 画面に出たカードの id を貯め、数秒ごとにまとめて POST /api/social/posts/read。失敗は黙って次回に回す
@MainActor
@Observable
final class SocialStore {
    static let shared = SocialStore()
    static let platform = "x"
    static let readFlushInterval: Swift.Duration = .seconds(4)
    /// 前回の取得からこれ以内なら、先読み（refreshIfStale）は取りに行かない
    static let staleAfter: TimeInterval = 5 * 60

    /// before（続きのカーソル）を受けて 1 ページ取る
    typealias Fetch = @MainActor (_ before: String?) async throws -> SocialPage
    /// 絞り込みつきの取得（テスト・デモの差し替え用）
    typealias FilteredFetch = @MainActor (_ before: String?, _ filter: SocialFilter) async throws -> SocialPage
    typealias TagsFetch = @MainActor () async throws -> [SocialTagCount]
    /// 評価を送る（social_posts.id・rating・メモ）。失敗は投げる
    typealias FeedbackSend = @MainActor (_ id: Int, _ rating: String?, _ note: String?) async throws -> SocialFeedbackResult

    private(set) var posts: [SocialPost] = []
    private(set) var next: String?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    /// 取得した投稿の訳を待っている（更新なら一覧の上に「翻訳中…」・空なら全体のローディングに「翻訳中…」）
    private(set) var isTranslatingIncoming = false
    private(set) var error: String?
    private(set) var loadedOnce = false
    /// 最後に取得して一覧に入れた時刻（保存した一覧から読み戻したときはその時刻）
    private(set) var lastFetchedAt: Date?
    /// 絞り込み（端末には覚えない）。変えると一覧を読み直す
    private(set) var filter = SocialFilter()
    /// 絞り込みチップ用のタグ（多い順）
    private(set) var tags: [SocialTagCount] = []
    /// 評価を送れなかったときの短い知らせ（数秒で消す）
    private(set) var feedbackError: String?

    let translator: SocialTranslator

    @ObservationIgnored private var fetch: FilteredFetch
    @ObservationIgnored private var fetchTags: TagsFetch
    @ObservationIgnored private var sendFeedback: FeedbackSend
    @ObservationIgnored private var pendingRead: Set<Int> = []
    /// 一覧の保存先（nil なら覚えない: デモ・テスト）
    @ObservationIgnored private let snapshotURL: URL?
    @ObservationIgnored private let now: () -> Date
    /// 走っている読み込み（先読み・タブを開いた・下へ引いた が重なったら同じものを待つ）
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    /// DEBUG のデモ（-tayoriSocialDemo）: サーバーなしで決まった投稿を並べる（既読は送らない）
    @ObservationIgnored private(set) var isDemo = false
    #if DEBUG
    /// -tayoriSocialDemoRefresh: 最初は新しい 2 件を除いて出し、続けて「下へ引いて更新」を 1 回走らせる（撮影用）
    @ObservationIgnored private var demoAutoRefresh = false
    #endif

    init(translator: SocialTranslator? = nil,
         snapshotURL: URL? = SocialSnapshot.defaultURL,
         now: @escaping () -> Date = Date.init,
         fetch: Fetch? = nil,
         filteredFetch: FilteredFetch? = nil,
         fetchTags: @escaping TagsFetch = { try await TayoriAPI.shared.socialTags(platform: "x") },
         sendFeedback: @escaping FeedbackSend = { try await TayoriAPI.shared.setSocialFeedback(id: $0, rating: $1, note: $2) }) {
        self.now = now
        self.fetchTags = fetchTags
        self.sendFeedback = sendFeedback
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let demo = args.contains("-tayoriSocialDemo")
        // -tayoriSocialDemoKeep: デモでも一覧と訳を覚え、次の起動で読み戻す（保存の確かめ用）。置き場は tmp の別ファイルで、本物の一覧・訳は汚さない
        let keep = demo && args.contains("-tayoriSocialDemoKeep")
        let tmp = FileManager.default.temporaryDirectory
        // デモは本物の一覧を読まず、書きもしない
        self.snapshotURL = demo ? (keep ? tmp.appendingPathComponent("social-demo-keep-posts.json") : nil) : snapshotURL
        // デモの訳は端末の覚え（TranslationCache.shared）に残さない（次の起動で待ちが撮れなくなるので毎回まっさら）
        self.translator = demo ? SocialTranslator(cache: TranslationCache(fileURL: tmp.appendingPathComponent(
            keep ? "social-demo-keep-translations.json" : "social-demo-\(UUID().uuidString).json"))) : (translator ?? SocialTranslator())
        #else
        self.snapshotURL = snapshotURL
        self.translator = translator ?? SocialTranslator()
        #endif
        if let filteredFetch {
            self.fetch = filteredFetch
        } else if let fetch {
            self.fetch = { before, _ in try await fetch(before) }
        } else {
            self.fetch = { before, filter in try await TayoriAPI.shared.socialPosts(platform: "x", before: before, filter: filter) }
        }
        if let url = self.snapshotURL, let snap = SocialSnapshot.load(from: url), !snap.posts.isEmpty {
            posts = snap.posts
            next = snap.next
            lastFetchedAt = snap.fetchedAt
            loadedOnce = true
            socialLog.info("snapshot restored posts=\(snap.posts.count, privacy: .public) age=\(Int(now().timeIntervalSince(snap.fetchedAt)), privacy: .public)s")
        }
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

    /// 前回の取得から maxAge を過ぎていれば読み直す（起動時・前面に戻ったとき・X タブを開いたとき）。
    /// 保存した一覧はもう出ているので、読み直しは裏で済む（訳し終えてから差し替わる）
    func refreshIfStale(maxAge: TimeInterval = SocialStore.staleAfter, reason: String) async {
        if let inFlight {
            await inFlight.value
            return
        }
        if let last = lastFetchedAt, now().timeIntervalSince(last) < maxAge, error == nil {
            socialLog.info("refresh skipped reason=\(reason, privacy: .public) age=\(Int(self.now().timeIntervalSince(last)), privacy: .public)s")
            return
        }
        await reload(reason: reason)
    }

    /// 最初の読み込み・下へ引いて更新（userInitiated）。更新のときは諦めた言語をもう一度だけ試す。
    /// 走っている読み込みがあればそれを待つ（下へ引いたときは、終わってからもう一度）
    func reload(userInitiated: Bool = false, reason: String? = nil) async {
        if let inFlight {
            await inFlight.value
            guard userInitiated, self.inFlight == nil else { return }
        }
        let reason = reason ?? (userInitiated ? "pull" : "load")
        let task = Task {
            await performReload(userInitiated: userInitiated, reason: reason)
            inFlight = nil
        }
        inFlight = task
        await task.value
    }

    private func performReload(userInitiated: Bool, reason: String) async {
        isLoading = true
        defer { isLoading = false }
        let clock = ContinuousClock()
        let t0 = clock.now
        do {
            let page = try await fetch(nil, filter)
            let t1 = clock.now
            if userInitiated { translator.clearGivenUp() }
            let ready = await translated(page.posts)
            let t2 = clock.now
            posts = ready
            next = page.next
            error = nil
            lastFetchedAt = now()
            if let snapshotURL, filter.isEmpty {
                SocialSnapshot(posts: ready, next: page.next, fetchedAt: lastFetchedAt!).save(to: snapshotURL)
            }
            let t3 = clock.now
            socialLog.info("refresh reason=\(reason, privacy: .public) posts=\(ready.count, privacy: .public) fetch=\(Self.ms(t1 - t0), privacy: .public)ms translateWait=\(Self.ms(t2 - t1), privacy: .public)ms apply=\(Self.ms(t3 - t2), privacy: .public)ms")
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            socialLog.info("refresh failed reason=\(reason, privacy: .public) after=\(Self.ms(clock.now - t0), privacy: .public)ms")
        }
        loadedOnce = true
        await refreshTags()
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

    /// BGAppRefreshTask から: 取得して、言語データの入っている言語だけ訳し（確認は出せない）、
    /// 訳し終えた（または訳の要らない）ものだけのときに一覧へ入れて保存する。
    /// 訳せないものが残れば一覧は差し替えない（前面に来たときの経路で、訳し終えてから入れる）
    @discardableResult
    func backgroundRefresh() async -> Bool {
        guard inFlight == nil, !isDemo, filter.isEmpty else { return false }
        let clock = ContinuousClock()
        let t0 = clock.now
        do {
            let page = try await fetch(nil, SocialFilter())
            let t1 = clock.now
            await translator.translateInstalled(page.posts)
            let t2 = clock.now
            let missing = page.posts.filter { translator.state(for: $0) == .pending }
            guard missing.isEmpty else {
                socialLog.info("bg refresh not applied posts=\(page.posts.count, privacy: .public) untranslated=\(missing.count, privacy: .public) fetch=\(Self.ms(t1 - t0), privacy: .public)ms translate=\(Self.ms(t2 - t1), privacy: .public)ms")
                return false
            }
            guard inFlight == nil, filter.isEmpty else { return false } // 前面の読み込みが始まっていたらそちらに任せる
            posts = page.posts
            next = page.next
            error = nil
            loadedOnce = true
            lastFetchedAt = now()
            if let snapshotURL {
                SocialSnapshot(posts: page.posts, next: page.next, fetchedAt: lastFetchedAt!).save(to: snapshotURL)
            }
            socialLog.info("bg refresh posts=\(page.posts.count, privacy: .public) fetch=\(Self.ms(t1 - t0), privacy: .public)ms translate=\(Self.ms(t2 - t1), privacy: .public)ms apply=\(Self.ms(clock.now - t2), privacy: .public)ms")
            return true
        } catch {
            socialLog.info("bg refresh failed after=\(Self.ms(clock.now - t0), privacy: .public)ms")
            return false
        }
    }

    private static func ms(_ d: Swift.Duration) -> Int {
        Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }

    /// 末尾のカードが出たら続きを読む（訳し終えてから末尾に足す）
    func loadMoreIfNeeded(after post: SocialPost) async {
        guard let cursor = next, !isLoadingMore, post.id == posts.last?.id else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await fetch(cursor, filter)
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

    // MARK: - 絞り込み

    /// 種別（"post"／"article"・同じものをもう一度で外す）。一覧を読み直す
    func setKind(_ kind: String?) async {
        await apply(SocialFilter(kind: kind == filter.kind ? nil : kind, tag: filter.tag))
    }

    /// タグ（同じものをもう一度で外す）
    func setTag(_ tag: String?) async {
        await apply(SocialFilter(kind: filter.kind, tag: tag == filter.tag ? nil : tag))
    }

    func clearFilter() async {
        await apply(SocialFilter())
    }

    private func apply(_ new: SocialFilter) async {
        guard new != filter else { return }
        filter = new
        posts = []
        next = nil
        error = nil
        await reload(userInitiated: true, reason: "filter")
    }

    func refreshTags() async {
        if let t = try? await fetchTags() { tags = t }
    }

    // MARK: - 評価

    /// 評価を付ける・押し直す・外す（同じものをもう一度押すと外す）。すぐ画面に反映し、送れなければ戻して知らせる
    func rate(_ post: SocialPost, _ rating: String) async {
        guard let i = posts.firstIndex(where: { $0.id == post.id }) else { return }
        let new: String? = posts[i].rating == rating ? nil : rating
        await submitFeedback(id: post.id, rating: new, note: new == nil ? nil : posts[i].note)
    }

    /// メモを送る（評価が付いているときだけ）。変わっていなければ送らない
    func setNote(_ post: SocialPost, _ text: String) async {
        guard let i = posts.firstIndex(where: { $0.id == post.id }), let rating = posts[i].rating else { return }
        let clean = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard clean != (posts[i].note ?? "") else { return }
        await submitFeedback(id: post.id, rating: rating, note: clean.isEmpty ? nil : clean)
    }

    private func submitFeedback(id: Int, rating: String?, note: String?) async {
        guard let i = posts.firstIndex(where: { $0.id == id }) else { return }
        let before = (posts[i].rating, posts[i].note)
        posts[i].rating = rating
        posts[i].note = rating == nil ? nil : note
        if isDemo { return }
        do {
            let r = try await sendFeedback(id, rating, note)
            if let j = posts.firstIndex(where: { $0.id == id }) {
                posts[j].rating = r.rating
                posts[j].note = r.note
            }
            persistSnapshot()
        } catch {
            if let j = posts.firstIndex(where: { $0.id == id }) {
                posts[j].rating = before.0
                posts[j].note = before.1
            }
            feedbackError = "評価を送れませんでした"
            Task {
                try? await Task.sleep(for: .seconds(3))
                feedbackError = nil
            }
        }
    }

    /// 保存している一覧（絞り込んでいないときだけ）を今の状態で書き直す
    private func persistSnapshot() {
        guard let snapshotURL, filter.isEmpty, let at = lastFetchedAt else { return }
        SocialSnapshot(posts: posts, next: next, fetchedAt: at).save(to: snapshotURL)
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
        fetch = { _, filter in
            let list = all.filter { p in
                (filter.kind == nil || p.kind == filter.kind) && (filter.tag == nil || p.tags.contains(filter.tag!))
            }
            if first {
                first = false
                return SocialPage(posts: Array(list.dropFirst(2)), next: nil)
            }
            return SocialPage(posts: list, next: nil)
        }
        fetchTags = { SocialDemo.tagCounts(all) }
    }
    #endif
}
