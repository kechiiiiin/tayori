import XCTest
import Translation
@testable import Tayori

/// X タブ（段階4）: 経過時間・数の丸め・言語判定（日本語は訳さない）・訳の保存と読み出し
final class SocialTests: XCTestCase {
    private var tokyo: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }
    private let now = ISO8601DateFormatter().date(from: "2026-11-29T03:00:00Z")! // JST 12:00

    // MARK: - 経過時間

    func testElapsedMinutesHoursAndDates() {
        let cal = tokyo
        XCTAssertEqual(SocialFormat.elapsed("2026-11-29T02:59:30Z", now: now, calendar: cal), "今")
        XCTAssertEqual(SocialFormat.elapsed("2026-11-29T02:57:00Z", now: now, calendar: cal), "3分")
        XCTAssertEqual(SocialFormat.elapsed("2026-11-29T02:00:00.000Z", now: now, calendar: cal), "1時間")
        XCTAssertEqual(SocialFormat.elapsed("2026-11-29T00:59:00Z", now: now, calendar: cal), "2時間")
        XCTAssertEqual(SocialFormat.elapsed("2026-11-28T03:00:01Z", now: now, calendar: cal), "23時間")
        XCTAssertEqual(SocialFormat.elapsed("2026-11-28T03:00:00Z", now: now, calendar: cal), "11/28")
        // 日付は端末の暦（JST）で: UTC 11/27 16:00 は JST 11/28 1:00
        XCTAssertEqual(SocialFormat.elapsed("2026-11-27T16:00:00Z", now: now, calendar: cal), "11/28")
        XCTAssertEqual(SocialFormat.elapsed("2025-12-31T00:00:00Z", now: now, calendar: cal), "2025/12/31")
        XCTAssertEqual(SocialFormat.elapsed("壊れた日時", now: now, calendar: cal), "")
        // 未来（時計のずれ）は「今」
        XCTAssertEqual(SocialFormat.elapsed("2026-11-29T03:05:00Z", now: now, calendar: cal), "今")
    }

    // MARK: - 数の丸め

    func testCountRounding() {
        XCTAssertEqual(SocialFormat.count(0), "0")
        XCTAssertEqual(SocialFormat.count(999), "999")
        XCTAssertEqual(SocialFormat.count(1_234), "1,234")
        XCTAssertEqual(SocialFormat.count(9_999), "9,999")
        XCTAssertEqual(SocialFormat.count(10_000), "1万")
        XCTAssertEqual(SocialFormat.count(12_345), "1.2万")
        XCTAssertEqual(SocialFormat.count(12_999), "1.2万") // 切り捨て（X の表示に寄せる）
        XCTAssertEqual(SocialFormat.count(158_000), "15.8万")
        XCTAssertEqual(SocialFormat.count(1_234_567), "123.4万")
        XCTAssertEqual(SocialFormat.count(99_999_999), "9999.9万")
        XCTAssertEqual(SocialFormat.count(100_000_000), "1億")
        XCTAssertEqual(SocialFormat.count(123_456_789), "1.2億")
    }

    // MARK: - 言語判定

    func testJapaneseIsNotTranslated() {
        XCTAssertNil(SocialFormat.languageToTranslate("MCP サーバーを Cloudflare Workers で立てる手順をまとめました。"))
        XCTAssertNil(SocialFormat.languageToTranslate("今日は Claude Code を試した https://example.com/a #AI @someone"))
        XCTAssertNil(SocialFormat.languageToTranslate("新機能を公開しました。")) // かなを含む
        XCTAssertNil(SocialFormat.languageToTranslate(""))
        XCTAssertNil(SocialFormat.languageToTranslate("https://example.com/only-a-link 🙂 123"))
    }

    func testForeignLanguagesAreTranslated() {
        XCTAssertEqual(SocialFormat.languageToTranslate("I've been running Claude Code against a large codebase for a week and here is what I learned.")?.minimalIdentifier, "en")
        XCTAssertEqual(SocialFormat.languageToTranslate("试了一下新的编程代理，最大的感受是上下文管理比模型本身更重要。")?.languageCode?.identifier, "zh")
    }

    func testURLsAndMentionsAreIgnoredForDetection() {
        let s = SocialFormat.textForDetection("見て https://x.com/a/status/1 @karpathy #MCP です")
        XCTAssertTrue(s.hasPrefix("見て") && s.hasSuffix("です"))
        XCTAssertFalse(s.contains("x.com") || s.contains("karpathy") || s.contains("MCP"))
        XCTAssertFalse(SocialFormat.textForDetection("@simonw https://simonwillison.net").contains("simon"))
    }

    // MARK: - リンク

    func testLinkified() {
        let a = SocialFormat.linkified("まとめ: https://simonwillison.net/2026/notes/ を見て")
        let links = a.runs.compactMap { r -> (String, URL)? in r.link.map { (String(a[r.range].characters), $0) } }
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.0, "https://simonwillison.net/2026/notes/")
        XCTAssertEqual(String(a.characters), "まとめ: https://simonwillison.net/2026/notes/ を見て")
    }

    // MARK: - 訳の保存と読み出し

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("social-tr-\(UUID().uuidString).json")
    }

    func testTranslationCacheSurvivesReload() {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let c = TranslationCache(fileURL: url)
        XCTAssertNil(c.text(for: "x:1"))
        c.save("訳その1", for: "x:1")
        c.save("訳その2", for: "x:2")
        c.save("訳その1（直し）", for: "x:1")
        let again = TranslationCache(fileURL: url) // 再起動のかわり
        XCTAssertEqual(again.text(for: "x:1"), "訳その1（直し）")
        XCTAssertEqual(again.text(for: "x:2"), "訳その2")
        XCTAssertEqual(again.count, 2)
    }

    func testTranslationCacheDropsOldestOverLimit() {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let c = TranslationCache(fileURL: url, limit: 2)
        c.save("a", for: "x:a")
        c.save("b", for: "x:b")
        c.save("c", for: "x:c")
        let again = TranslationCache(fileURL: url, limit: 2)
        XCTAssertNil(again.text(for: "x:a"))
        XCTAssertEqual(again.text(for: "x:b"), "b")
        XCTAssertEqual(again.text(for: "x:c"), "c")
    }

    private func post(_ id: String, _ text: String) -> SocialPost {
        SocialPost(id: 1, platform: "x", postId: id, url: "https://x.com/a/status/\(id)", authorName: "A", authorHandle: "a",
                   authorAvatarUrl: nil, text: text, media: [], postedAt: "2026-11-29T00:00:00Z", likeCount: nil,
                   repostCount: nil, replyCount: nil, viewCount: nil, quoted: nil, readAt: nil)
    }

    @MainActor
    func testTranslatorUsesCacheAndSkipsJapanese() {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = TranslationCache(fileURL: url)
        cache.save("覚えていた訳", for: "x:10")
        let t = SocialTranslator(cache: cache)
        let en = post("10", "This was translated on a previous launch, so it should come from the cache.")
        t.request(en)
        XCTAssertEqual(t.state(for: en), .translated("覚えていた訳"))
        XCTAssertNil(t.configuration, "覚えていた訳はセッションを頼まない")
        let ja = post("11", "これは日本語なので訳さない。")
        t.request(ja)
        XCTAssertEqual(t.state(for: ja), .notNeeded)
        XCTAssertNil(t.configuration)
        // 切り替え
        t.toggleOriginal(en)
        XCTAssertTrue(t.showingOriginal.contains(en.translationKey))
        t.toggleOriginal(en)
        XCTAssertFalse(t.showingOriginal.contains(en.translationKey))
    }

    func testQuotedDecodesLoosely() throws {
        let json = #"{"post_id": 123, "url": "https://x.com/o/status/123", "author_handle": "@other", "text": "引用元", "media": "壊れた", "extra": {"a": 1}}"#
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let q = try d.decode(SocialQuoted.self, from: Data(json.utf8))
        XCTAssertEqual(q.postId, "123")
        XCTAssertEqual(q.authorHandle, "other")
        XCTAssertEqual(q.text, "引用元")
        XCTAssertNil(q.media)
    }

    // MARK: - リンク（X へは行かない）

    func testLinkifiedSkipsXHosts() {
        let text = "元 https://x.com/a/status/1 と https://mobile.twitter.com/b と https://t.co/abc と https://simonwillison.net/x.com と https://notx.com/ を見て"
        let a = SocialFormat.linkified(text)
        let links = a.runs.compactMap { $0.link?.absoluteString }
        XCTAssertEqual(links, ["https://simonwillison.net/x.com", "https://notx.com/"])
        XCTAssertEqual(String(a.characters), text, "リンクにしない URL も文字はそのまま")
        XCTAssertTrue(SocialFormat.isXHost("X.com"))
        XCTAssertTrue(SocialFormat.isXHost("www.twitter.com"))
        XCTAssertTrue(SocialFormat.isXHost("t.co"))
        XCTAssertFalse(SocialFormat.isXHost("t.com"))
        XCTAssertFalse(SocialFormat.isXHost("xx.company"))
        XCTAssertFalse(SocialFormat.isXHost(nil))
    }

    // MARK: - 一覧に出す前に訳す（時計と訳し手を差し替える）

    private func post(_ n: Int, _ text: String) -> SocialPost {
        SocialPost(id: n, platform: "x", postId: String(n), url: "https://x.com/a/status/\(n)", authorName: "A", authorHandle: "a",
                   authorAvatarUrl: nil, text: text, media: [], postedAt: "2026-11-29T00:00:00Z", likeCount: nil,
                   repostCount: nil, replyCount: nil, viewCount: nil, quoted: nil, readAt: nil)
    }

    private let english = "I have been running the new coding agent against a large codebase for a whole week now."
    private let english2 = "Background agents now run your whole test suite before they open a pull request."

    /// 押すまで返さない訳し手
    @MainActor
    private final class GateEngine {
        var calls: [[String]] = []
        private var conts: [CheckedContinuation<[String], Error>] = []
        func run(_ texts: [String]) async throws -> [String] {
            calls.append(texts)
            return try await withCheckedThrowingContinuation { conts.append($0) }
        }
        func release(_ f: ([String]) -> [String] = { $0.map { "訳:" + $0 } }) {
            let cs = conts
            conts.removeAll()
            for (c, texts) in zip(cs, calls.suffix(cs.count)) { c.resume(returning: f(texts)) }
        }
        func fail(_ error: Error) {
            let cs = conts
            conts.removeAll()
            for c in cs { c.resume(throwing: error) }
        }
    }

    /// fire するまで進まない時計
    @MainActor
    private final class ManualClock {
        private var conts: [CheckedContinuation<Void, Never>] = []
        var waiting: Int { conts.count }
        func sleep(_ d: Swift.Duration) async { await withCheckedContinuation { conts.append($0) } }
        func fire() {
            let cs = conts
            conts.removeAll()
            for c in cs { c.resume() }
        }
    }

    @MainActor
    private func until(_ cond: () -> Bool) async {
        for _ in 0..<2000 where !cond() { await Task.yield() }
    }

    @MainActor
    private func makeStore(_ posts: [SocialPost], cache: TranslationCache? = nil)
        -> (SocialStore, GateEngine, ManualClock, URL) {
        let url = tempFile()
        let engine = GateEngine()
        let clock = ManualClock()
        let t = SocialTranslator(cache: cache ?? TranslationCache(fileURL: url),
                                 engine: { _, texts in try await engine.run(texts) },
                                 sleeper: { await clock.sleep($0) })
        let store = SocialStore(translator: t, snapshotURL: nil, fetch: { _ in SocialPage(posts: posts, next: nil) })
        return (store, engine, clock, url)
    }

    @MainActor
    func testPostsNeedingTranslationWaitUntilTranslated() async {
        let en = post(1, english), en2 = post(2, english2), ja = post(3, "これは日本語なので訳さない。")
        let (store, engine, clock, url) = makeStore([en, ja, en2])
        defer { try? FileManager.default.removeItem(at: url) }
        let task = Task { await store.reload() }
        await until { !engine.calls.isEmpty }
        XCTAssertEqual(engine.calls, [[english, english2]], "同じ言語はまとめて 1 回で訳す")
        XCTAssertTrue(store.posts.isEmpty, "訳が揃うまで一覧に入らない")
        XCTAssertTrue(store.isTranslatingIncoming)
        engine.release()
        await task.value
        XCTAssertEqual(store.posts.map(\.id), [1, 3, 2])
        XCTAssertFalse(store.isTranslatingIncoming)
        XCTAssertEqual(store.translator.state(for: en), .translated("訳:" + english))
        XCTAssertEqual(store.translator.state(for: en2), .translated("訳:" + english2))
        XCTAssertEqual(store.translator.state(for: ja), .notNeeded)
        clock.fire()
    }

    @MainActor
    func testAfterWaitLimitPostsEnterButBodyStaysPending() async {
        let en = post(1, english)
        let (store, engine, clock, url) = makeStore([en])
        defer { try? FileManager.default.removeItem(at: url) }
        let task = Task { await store.reload() }
        await until { clock.waiting > 0 && !engine.calls.isEmpty }
        XCTAssertTrue(store.posts.isEmpty)
        clock.fire() // 8 秒が過ぎた
        await task.value
        XCTAssertEqual(store.posts.map(\.id), [1], "待ちきれなくても一覧には入る")
        XCTAssertEqual(store.translator.state(for: en), .pending, "本文は原文でなく翻訳中")
        engine.release()
        await until { store.translator.state(for: en) != .pending }
        XCTAssertEqual(store.translator.state(for: en), .translated("訳:" + english), "訳が来たら差し替わる")
    }

    @MainActor
    func testJapaneseEntersWithoutWaiting() async {
        let ja = post(3, "MCP サーバーを Cloudflare Workers で立てる手順をまとめました。")
        let (store, engine, clock, url) = makeStore([ja])
        defer { try? FileManager.default.removeItem(at: url) }
        let task = Task { await store.reload() }
        await until { !store.posts.isEmpty }
        XCTAssertEqual(store.posts.map(\.id), [3])
        XCTAssertTrue(engine.calls.isEmpty)
        XCTAssertEqual(clock.waiting, 0, "時計を待たない")
        clock.fire()
        await task.value
    }

    @MainActor
    func testCachedEntersWithoutWaiting() async {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = TranslationCache(fileURL: url)
        let en = post(1, english)
        cache.save("覚えていた訳", for: en.translationKey)
        let (store, engine, clock, url2) = makeStore([en], cache: cache)
        defer { try? FileManager.default.removeItem(at: url2) }
        let task = Task { await store.reload() }
        await until { !store.posts.isEmpty }
        XCTAssertEqual(store.posts.map(\.id), [1])
        XCTAssertEqual(store.translator.state(for: en), .translated("覚えていた訳"))
        XCTAssertTrue(engine.calls.isEmpty)
        XCTAssertEqual(clock.waiting, 0)
        clock.fire()
        await task.value
    }

    @MainActor
    func testLoadMoreAppendsAfterTranslation() async {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = GateEngine()
        let clock = ManualClock()
        let t = SocialTranslator(cache: TranslationCache(fileURL: url), engine: { _, texts in try await engine.run(texts) },
                                 sleeper: { await clock.sleep($0) })
        let first = post(1, "最初のページは日本語だけ。"), more = post(2, english)
        let store = SocialStore(translator: t, snapshotURL: nil, fetch: { before in
            before == nil ? SocialPage(posts: [first], next: "c1") : SocialPage(posts: [more], next: nil)
        })
        await store.reload()
        let task = Task { await store.loadMoreIfNeeded(after: first) }
        await until { !engine.calls.isEmpty }
        XCTAssertEqual(store.posts.map(\.id), [1], "続きも訳し終えるまで末尾に足さない")
        XCTAssertTrue(store.isLoadingMore)
        engine.release()
        await task.value
        XCTAssertEqual(store.posts.map(\.id), [1, 2])
        XCTAssertEqual(store.translator.state(for: more), .translated("訳:" + english))
        clock.fire()
    }

    @MainActor
    func testGivenUpLanguageIsRetriedOnlyOnPullToRefresh() async {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = GateEngine()
        let clock = ManualClock()
        let t = SocialTranslator(cache: TranslationCache(fileURL: url), engine: { _, texts in try await engine.run(texts) },
                                 sleeper: { await clock.sleep($0) })
        var page = [post(1, english)]
        let store = SocialStore(translator: t, snapshotURL: nil, fetch: { _ in SocialPage(posts: page, next: nil) })
        let task = Task { await store.reload() }
        await until { !engine.calls.isEmpty }
        engine.fail(CancellationError()) // 言語データの確認を断られた（言語ごとの失敗）
        await task.value
        XCTAssertEqual(store.translator.state(for: page[0]), .failed("言語データがありません"))
        // 同じ起動のうちは確認を出し直さない（訳し手を呼ばずに原文）
        page = [post(2, english2), post(1, english)]
        await store.reload()
        XCTAssertEqual(engine.calls.count, 1)
        XCTAssertEqual(store.translator.state(for: page[0]), .failed("言語データがありません"))
        // 下へ引いて更新: もう一度だけ試す
        let again = Task { await store.reload(userInitiated: true) }
        await until { engine.calls.count == 2 }
        XCTAssertEqual(engine.calls.last.map(Set.init), Set([english, english2]))
        engine.release()
        await again.value
        XCTAssertEqual(store.translator.state(for: page[0]), .translated("訳:" + english2))
        XCTAssertEqual(store.translator.state(for: page[1]), .translated("訳:" + english))
        clock.fire()
    }

    // MARK: - 一覧の保存と先読み

    @MainActor
    private final class FetchCounter { var n = 0 }

    @MainActor
    func testSnapshotIsRestoredOnNextLaunchWithTranslations() async {
        let cacheURL = tempFile(), snapURL = tempFile()
        defer { try? FileManager.default.removeItem(at: cacheURL); try? FileManager.default.removeItem(at: snapURL) }
        let en = post(1, english), ja = post(2, "これは日本語なので訳さない。")
        let engine: SocialTranslator.Engine = { _, texts in texts.map { "訳:" + $0 } }
        let t1 = SocialTranslator(cache: TranslationCache(fileURL: cacheURL), engine: engine)
        let fetchedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let first = SocialStore(translator: t1, snapshotURL: snapURL, now: { fetchedAt },
                                fetch: { _ in SocialPage(posts: [en, ja], next: "c1") })
        XCTAssertTrue(first.posts.isEmpty, "保存が無ければ空から")
        await first.reload()
        XCTAssertEqual(first.posts.map(\.id), [1, 2])

        // 次の起動: 取得せずに保存した一覧が出る。訳は TranslationCache から（原文を出さない）
        let fetches = FetchCounter()
        let t2 = SocialTranslator(cache: TranslationCache(fileURL: cacheURL), engine: { _, _ in XCTFail("訳し直さない"); return [] })
        let second = SocialStore(translator: t2, snapshotURL: snapURL, now: { fetchedAt.addingTimeInterval(60) },
                                 fetch: { _ in fetches.n += 1; return SocialPage(posts: [], next: nil) })
        XCTAssertEqual(second.posts.map(\.id), [1, 2])
        XCTAssertEqual(second.next, "c1")
        XCTAssertTrue(second.loadedOnce)
        XCTAssertEqual(second.lastFetchedAt, fetchedAt)
        XCTAssertEqual(second.translator.state(for: en), .translated("訳:" + english))
        XCTAssertEqual(second.translator.state(for: ja), .notNeeded)
        XCTAssertEqual(fetches.n, 0)
    }

    func testSnapshotKeepsOnlyTheFirstPage() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let many = (1...(SocialSnapshot.limit + 10)).map { post($0, "日本語の投稿 \($0)") }
        SocialSnapshot(posts: many, next: "c", fetchedAt: Date()).save(to: url)
        let back = try XCTUnwrap(SocialSnapshot.load(from: url))
        XCTAssertEqual(back.posts.count, SocialSnapshot.limit)
        XCTAssertEqual(back.posts.first?.id, 1)
        XCTAssertNil(SocialSnapshot.load(from: tempFile()), "無ければ nil")
    }

    @MainActor
    func testRefreshIfStaleSkipsWhenFreshAndFetchesWhenOld() async {
        let cacheURL = tempFile(), snapURL = tempFile()
        defer { try? FileManager.default.removeItem(at: cacheURL); try? FileManager.default.removeItem(at: snapURL) }
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let fetches = FetchCounter()
        let store = SocialStore(translator: SocialTranslator(cache: TranslationCache(fileURL: cacheURL)),
                                snapshotURL: snapURL, now: { clock },
                                fetch: { _ in fetches.n += 1; return SocialPage(posts: [self.post(fetches.n, "日本語の投稿")], next: nil) })
        await store.refreshIfStale(reason: "launch")
        XCTAssertEqual(fetches.n, 1, "まだ一度も取っていなければ取る")
        clock.addTimeInterval(SocialStore.staleAfter - 10)
        await store.refreshIfStale(reason: "active")
        XCTAssertEqual(fetches.n, 1, "数分以内は飛ばす")
        clock.addTimeInterval(20)
        await store.refreshIfStale(reason: "tab")
        XCTAssertEqual(fetches.n, 2, "古くなったら取り直す")
        XCTAssertEqual(store.posts.map(\.id), [2])
        XCTAssertEqual(SocialSnapshot.load(from: snapURL)?.posts.map(\.id), [2], "取り直したら保存も差し替わる")
    }

    @MainActor
    func testOverlappingRefreshesShareOneFetch() async {
        let (store, engine, clock, url) = makeStore([post(1, english)])
        defer { try? FileManager.default.removeItem(at: url) }
        let launch = Task { await store.refreshIfStale(reason: "launch") }
        await until { !engine.calls.isEmpty }
        let tab = Task { await store.refreshIfStale(reason: "tab") }
        let active = Task { await store.refreshIfStale(reason: "active") }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(engine.calls.count, 1, "先読みと重なっても取得・翻訳は 1 回")
        XCTAssertTrue(store.posts.isEmpty, "訳し終えるまで一覧に入らない")
        engine.release()
        await launch.value; await tab.value; await active.value
        XCTAssertEqual(store.posts.map(\.id), [1])
        XCTAssertEqual(store.translator.state(for: store.posts[0]), .translated("訳:" + english))
        clock.fire()
    }

    @MainActor
    func testBackgroundRefreshAppliesOnlyWhenAllTranslated() async {
        let cacheURL = tempFile(), snapURL = tempFile()
        defer { try? FileManager.default.removeItem(at: cacheURL); try? FileManager.default.removeItem(at: snapURL) }
        var fail = true
        let t = SocialTranslator(cache: TranslationCache(fileURL: cacheURL), engine: { _, texts in
            if fail { throw TranslationError.notInstalled }
            return texts.map { "訳:" + $0 }
        })
        let en = post(1, english), ja = post(2, "日本語の投稿。")
        let store = SocialStore(translator: t, snapshotURL: snapURL, fetch: { _ in SocialPage(posts: [en, ja], next: nil) })
        let notApplied = await store.backgroundRefresh()
        XCTAssertFalse(notApplied, "言語データが無ければ一覧を差し替えない")
        XCTAssertTrue(store.posts.isEmpty)
        XCTAssertEqual(store.translator.state(for: en), .pending, "裏では原文に確定させない")
        XCTAssertNil(SocialSnapshot.load(from: snapURL))
        fail = false
        let applied = await store.backgroundRefresh()
        XCTAssertTrue(applied)
        XCTAssertEqual(store.posts.map(\.id), [1, 2])
        XCTAssertEqual(store.translator.state(for: en), .translated("訳:" + english))
        XCTAssertEqual(SocialSnapshot.load(from: snapURL)?.posts.map(\.id), [1, 2])
    }

    @MainActor
    func testBackgroundScheduleAimsAtGrokTimesJST() {
        let f = ISO8601DateFormatter()
        // JST 06:30 → 次の 7:15 JST（1 時間後の 7:30 より早い）
        XCTAssertEqual(BackgroundRefresh.nextBeginDate(after: f.date(from: "2026-11-28T21:30:00Z")!), f.date(from: "2026-11-28T22:15:00Z")!)
        // JST 12:00 → 1 時間後（18:15 より早い）
        XCTAssertEqual(BackgroundRefresh.nextBeginDate(after: f.date(from: "2026-11-29T03:00:00Z")!), f.date(from: "2026-11-29T04:00:00Z")!)
        XCTAssertEqual(BackgroundRefresh.nextSocialSlot(after: f.date(from: "2026-11-29T03:00:00Z")!), f.date(from: "2026-11-29T09:15:00Z")!)
        // JST 18:15 ちょうど → 次は翌朝 7:15
        XCTAssertEqual(BackgroundRefresh.nextSocialSlot(after: f.date(from: "2026-11-29T09:15:00Z")!), f.date(from: "2026-11-29T22:15:00Z")!)
    }

    // MARK: - 動画のサムネイル・ビューアの並び

    func testThumbnailKeyIsStablePerURLAndDiffers() {
        let a = URL(string: "https://video.twimg.com/ext_tw_video/1/pu/vid/avc1/1280x720/a.mp4")!
        let b = URL(string: "https://video.twimg.com/ext_tw_video/1/pu/vid/avc1/1280x720/b.mp4")!
        XCTAssertEqual(SocialVideoThumbnails.key(for: a), SocialVideoThumbnails.key(for: a))
        XCTAssertNotEqual(SocialVideoThumbnails.key(for: a), SocialVideoThumbnails.key(for: b))
        XCTAssertEqual(SocialVideoThumbnails.key(for: a).count, 64)
    }

    private func solid(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { c in
            color.setFill(); c.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    func testThumbnailStoreSavesToDiskAndReadsBack() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumbs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = URL(string: "https://video.twimg.com/x/vid/a.mp4")!
        let calls = Counter()
        let store = SocialVideoThumbnails(directory: dir) { _, _ in calls.bump(); return self.solid(.red) }
        XCTAssertNil(store.cached(for: url))
        let first = await store.image(for: url)
        XCTAssertNotNil(first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(for: url).path))
        // 同じ URL は二度作らない（メモリ）
        _ = await store.image(for: url)
        XCTAssertEqual(calls.value, 1)
        // 作り直した（再起動した）ストアでもディスクから読める・作らない
        let again = SocialVideoThumbnails(directory: dir) { _, _ in calls.bump(); return nil }
        XCTAssertNotNil(again.cached(for: url))
        _ = await again.image(for: url)
        XCTAssertEqual(calls.value, 1)
    }

    func testThumbnailFailureIsNotRetriedAndNotSaved() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumbs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = URL(string: "https://video.twimg.com/x/vid/broken.mp4")!
        let calls = Counter()
        let store = SocialVideoThumbnails(directory: dir) { _, _ in calls.bump(); return nil }
        let r1 = await store.image(for: url)
        let r2 = await store.image(for: url)
        XCTAssertNil(r1)
        XCTAssertNil(r2)
        XCTAssertEqual(calls.value, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL(for: url).path))
    }

    func testViewerPagesMixImagesAndVideos() {
        let media = [
            SocialMedia(type: "image", url: "https://pbs.twimg.com/a.jpg"),
            SocialMedia(type: "video", url: "https://video.twimg.com/x/vid/avc1/1280x720/v.mp4"),
            SocialMedia(type: "gif", url: "https://video.twimg.com/tweet_video/g.mp4"),
        ]
        let item = SocialMediaViewerItem(media: media, tapped: 1)
        XCTAssertEqual(item?.pages.count, 3)
        XCTAssertEqual(item?.start, 1)
        XCTAssertEqual(item?.pages[1], .video(URL(string: media[1].url)!, loop: false))
        XCTAssertEqual(item?.pages[2], .video(URL(string: media[2].url)!, loop: true))
        XCTAssertEqual(item?.hasVideo, true)
        XCTAssertNil(SocialMediaViewerItem(media: [SocialMedia(type: "video", url: "")], tapped: 0))
    }

    func testVideoHostIsNotAnXHost() {
        XCTAssertFalse(SocialFormat.isXHost("video.twimg.com"))
        XCTAssertFalse(SocialFormat.isXHost("pbs.twimg.com"))
    }

    func testThumbnailUrlDecodesFromSnakeCase() throws {
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase
        let m = try d.decode(SocialMedia.self, from: Data(#"{"type":"video","url":"https://v/a.mp4","thumbnail_url":"https://i/a.jpg"}"#.utf8))
        XCTAssertEqual(m.thumbnailUrl, "https://i/a.jpg")
        let n = try d.decode(SocialMedia.self, from: Data(#"{"type":"video","url":"https://v/a.mp4"}"#.utf8))
        XCTAssertNil(n.thumbnailUrl)
    }
    // MARK: - 段階4.5: 訳（text_ja）・種別・タグ・評価・絞り込み

    func testNewFieldsDecodeAndOldDataStillDecodes() throws {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let base = #""id":5,"platform":"x","post_id":"9","url":"https://x.com/a/status/9","author_handle":"a","text":"Hi","media":[],"posted_at":"2026-12-01T00:00:00Z""#
        let old = try d.decode(SocialPost.self, from: Data("{\(base)}".utf8))
        XCTAssertNil(old.textJa); XCTAssertNil(old.kind); XCTAssertEqual(old.tags, []); XCTAssertNil(old.pickReason)
        XCTAssertNil(old.rating); XCTAssertNil(old.note)
        let new = try d.decode(SocialPost.self, from: Data(
            "{\(base),\"text_ja\":\"こんにちは\",\"kind\":\"article\",\"tags\":[\"AI\",\"iOS\"],\"pick_reason\":\"理由\",\"rating\":\"up\",\"note\":\"メモ\"}".utf8))
        XCTAssertEqual(new.textJa, "こんにちは"); XCTAssertEqual(new.kind, "article"); XCTAssertEqual(new.tags, ["AI", "iOS"])
        XCTAssertEqual(new.pickReason, "理由"); XCTAssertEqual(new.rating, "up"); XCTAssertEqual(new.note, "メモ")
        // 保存（snake_case でなく camelCase で書く）→ 読み戻し
        let back = try JSONDecoder().decode(SocialPost.self, from: JSONEncoder().encode(new))
        XCTAssertEqual(back, new)
    }

    @MainActor
    func testTextJaIsShownAsTranslationWithoutCallingTheEngine() async {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = GateEngine()
        let t = SocialTranslator(cache: TranslationCache(fileURL: url), engine: { _, texts in try await engine.run(texts) })
        var p = post(1, english)
        p.textJa = "Grok の訳"
        XCTAssertEqual(t.state(for: p), .translated("Grok の訳"))
        XCTAssertTrue(t.enqueue([p]).isEmpty, "待たない")
        await t.translateInstalled([p])
        XCTAssertTrue(engine.calls.isEmpty, "端末内翻訳は呼ばない")
        // 原文への切り替えは今のまま
        t.toggleOriginal(p)
        XCTAssertTrue(t.showingOriginal.contains(p.translationKey))
        // 日本語の本文でも text_ja があれば訳として出す
        var ja = post(2, "これは日本語。")
        XCTAssertEqual(t.state(for: ja), .notNeeded)
        ja.textJa = "別の訳"
        XCTAssertEqual(t.state(for: ja), .translated("別の訳"))
    }

    @MainActor
    func testFilterRefetchesAndPaginatesWithTheFilter() async {
        final class Seen: @unchecked Sendable { var filters: [SocialFilter] = []; var befores: [String?] = [] }
        let seen = Seen()
        var a = post(1, "日本語の記事"); a.kind = "article"; a.tags = ["AI"]
        var b = post(2, "日本語のポスト"); b.kind = "post"; b.tags = ["AI", "iOS"]
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SocialStore(translator: SocialTranslator(cache: TranslationCache(fileURL: url)), snapshotURL: nil,
                                filteredFetch: { before, f in
            seen.filters.append(f); seen.befores.append(before)
            let list = [a, b].filter { (f.kind == nil || $0.kind == f.kind) && (f.tag == nil || $0.tags.contains(f.tag!)) }
            return SocialPage(posts: list, next: before == nil && f.tag == "AI" ? "c1" : nil)
        }, fetchTags: { [SocialTagCount(tag: "AI", count: 2), SocialTagCount(tag: "iOS", count: 1)] })
        await store.reload()
        XCTAssertEqual(store.posts.map(\.id), [1, 2])
        XCTAssertEqual(store.tags.map(\.tag), ["AI", "iOS"])
        await store.setKind("article")
        XCTAssertEqual(store.filter, SocialFilter(kind: "article", tag: nil))
        XCTAssertEqual(store.posts.map(\.id), [1])
        await store.setTag("AI")
        XCTAssertEqual(store.filter, SocialFilter(kind: "article", tag: "AI"), "種別とタグは組み合わせられる")
        await store.loadMoreIfNeeded(after: store.posts.last!)
        XCTAssertEqual(seen.filters.last, SocialFilter(kind: "article", tag: "AI"))
        XCTAssertEqual(seen.befores.last, "c1", "続きも同じ絞り込みで")
        await store.setTag("AI") // もう一度で外す
        XCTAssertEqual(store.filter, SocialFilter(kind: "article", tag: nil))
        await store.clearFilter()
        XCTAssertTrue(store.filter.isEmpty)
        XCTAssertEqual(store.posts.map(\.id), [1, 2])
    }

    @MainActor
    func testFilteredListIsNotSavedAsTheSnapshot() async {
        let snap = tempFile(), cache = tempFile()
        defer { try? FileManager.default.removeItem(at: snap); try? FileManager.default.removeItem(at: cache) }
        let all = [post(1, "日本語の投稿1"), post(2, "日本語の投稿2")]
        let store = SocialStore(translator: SocialTranslator(cache: TranslationCache(fileURL: cache)), snapshotURL: snap,
                                filteredFetch: { _, f in SocialPage(posts: f.tag == nil ? all : [all[0]], next: nil) }, fetchTags: { [] })
        await store.reload()
        await store.setTag("x")
        XCTAssertEqual(store.posts.count, 1)
        XCTAssertEqual(SocialSnapshot.load(from: snap)?.posts.count, 2, "絞り込んだ一覧で保存を上書きしない")
        let ok = await store.backgroundRefresh()
        XCTAssertFalse(ok, "絞り込み中は裏の更新で差し替えない")
    }

    @MainActor
    func testRatingToggleNoteAndRevertOnFailure() async {
        struct Boom: Error {}
        final class Sent: @unchecked Sendable { var calls: [(Int, String?, String?)] = []; var fail = false }
        let sent = Sent()
        let snap = tempFile(), cache = tempFile()
        defer { try? FileManager.default.removeItem(at: snap); try? FileManager.default.removeItem(at: cache) }
        let p = post(7, "日本語の投稿")
        let store = SocialStore(translator: SocialTranslator(cache: TranslationCache(fileURL: cache)), snapshotURL: snap,
                                filteredFetch: { _, _ in SocialPage(posts: [p], next: nil) }, fetchTags: { [] },
                                sendFeedback: { id, rating, note in
            sent.calls.append((id, rating, note))
            if sent.fail { throw Boom() }
            return SocialFeedbackResult(rating: rating, note: note, ratedAt: "2026-12-12T00:00:00Z")
        })
        await store.reload()
        await store.rate(p, "up")
        XCTAssertEqual(store.posts[0].rating, "up")
        // 押し直し（up → down）
        await store.rate(p, "down")
        XCTAssertEqual(store.posts[0].rating, "down")
        // メモ（評価があるときだけ・変わらなければ送らない）
        await store.setNote(p, "  不要だった  ")
        XCTAssertEqual(store.posts[0].note, "不要だった")
        let n = sent.calls.count
        await store.setNote(p, "不要だった")
        XCTAssertEqual(sent.calls.count, n)
        XCTAssertEqual(sent.calls.last?.1, "down")
        XCTAssertEqual(sent.calls.last?.2, "不要だった")
        // 保存した一覧にも評価が入る
        XCTAssertEqual(SocialSnapshot.load(from: snap)?.posts.first?.rating, "down")
        // 失敗したら元に戻して知らせる
        sent.fail = true
        await store.rate(p, "up")
        XCTAssertEqual(store.posts[0].rating, "down")
        XCTAssertEqual(store.feedbackError, "評価を送れませんでした")
        sent.fail = false
        // 同じものをもう一度で解除（メモも消える）
        await store.rate(p, "down")
        XCTAssertNil(store.posts[0].rating)
        XCTAssertNil(store.posts[0].note)
        XCTAssertNil(sent.calls.last?.1)
        // 評価が無ければメモは送らない
        let m = sent.calls.count
        await store.setNote(p, "メモだけ")
        XCTAssertEqual(sent.calls.count, m)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func bump() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}
