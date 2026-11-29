import XCTest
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
}
