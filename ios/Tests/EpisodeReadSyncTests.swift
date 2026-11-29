import XCTest
@testable import Tayori

/// 段階3.5: 聴き終えたを Worker と揃える決まり（送る分の積み方・初回の移し・送れたとき・Worker から読んだとき）
final class EpisodeReadSyncTests: XCTestCase {
    private func ep(_ id: Int, readAt: String? = nil, comment: String? = nil) -> Episode {
        Episode(id: id, feedId: 1, feedTitle: "番組", feedImageUrl: nil, title: "回\(id)", url: nil,
                publishedAt: nil, sortAt: "2026-11-20T00:00:00Z", enclosureUrl: "https://cdn.example/\(id).mp3", enclosureType: "audio/mpeg",
                durationSec: 600, readAt: readAt, comment: comment)
    }

    func testMarkAndUnmarkQueueSends() {
        var s = PodcastState()
        s.setPlayed(1)
        XCTAssertNotNil(s.played[1])
        XCTAssertEqual(s.pendingReads, [1: true])
        s.setUnplayed(1)
        XCTAssertNil(s.played[1])
        XCTAssertEqual(s.pendingReads, [1: false], "最後の向きだけ送る")
    }

    func testSentClearsOnlySameDirection() {
        var s = PodcastState()
        s.setPlayed(1)
        s.setUnplayed(1) // 送っているあいだに戻した
        s.sentRead(1, true)
        XCTAssertEqual(s.pendingReads, [1: false], "逆向きに変えた分は残して次に送る")
        s.sentRead(1, false)
        XCTAssertTrue(s.pendingReads.isEmpty)
    }

    func testLegacyPlayedMigratesOnce() throws {
        // 段階3.5 より前の保存（played だけ・pendingReads も readsMigrated も無い）
        let old = #"{"played":{"5":786000000,"7":786000100},"speed":1.2}"#
        var s = try JSONDecoder().decode(PodcastState.self, from: Data(old.utf8))
        XCTAssertFalse(s.readsMigrated)
        XCTAssertEqual(s.speed, 1.2)
        s.migrateLegacyReads()
        XCTAssertEqual(s.pendingReads, [5: true, 7: true])
        XCTAssertTrue(s.readsMigrated)
        // 送れたあと、もう一度呼んでも積み直さない
        s.sentRead(5, true)
        s.sentRead(7, true)
        s.migrateLegacyReads()
        XCTAssertTrue(s.pendingReads.isEmpty)
        // 保存して読み直しても移した印は残る
        let back = try JSONDecoder().decode(PodcastState.self, from: JSONEncoder().encode(s))
        XCTAssertTrue(back.readsMigrated)
        XCTAssertEqual(back, s)
    }

    func testAbsorbFollowsWorkerUnlessPending() {
        var s = PodcastState()
        s.played[2] = Date() // 端末では聴き終えた・Worker では戻された（ほかの端末で）
        s.setPlayed(3)        // まだ送れていない
        s.absorb([ep(1, readAt: "2026-11-21T00:00:00Z"), ep(2), ep(3)])
        XCTAssertEqual(s.played[1], When.date("2026-11-21T00:00:00Z"), "Worker で聴き終えた回に印")
        XCTAssertNil(s.played[2], "Worker で戻された回は印を外す")
        XCTAssertNotNil(s.played[3], "送れていない回は端末のまま")
        XCTAssertEqual(s.pendingReads, [3: true])
    }

    func testAbsorbRemembersComments() {
        var s = PodcastState()
        s.absorb([ep(1, comment: "よかった"), ep(2)])
        XCTAssertEqual(s.comments, [1: "よかった"])
        s.absorb([ep(1)])
        XCTAssertTrue(s.comments.isEmpty, "Worker で消えたコメントは忘れる")
    }

    func testEpisodeDecodesReadAtAndComment() throws {
        let json = #"{"id":9,"feed_id":1,"feed_title":"番組","feed_image_url":null,"title":"回","url":null,"published_at":null,"sort_at":"2026-11-20T00:00:00Z","enclosure_url":"https://cdn.example/9.mp3","enclosure_type":null,"duration_sec":null,"read_at":"2026-11-21T00:00:00Z","comment":"メモ","comment_updated_at":"2026-11-21T00:00:00Z"}"#
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let e = try d.decode(Episode.self, from: Data(json.utf8))
        XCTAssertEqual(e.readAt, "2026-11-21T00:00:00Z")
        XCTAssertEqual(e.comment, "メモ")
        // 古い Worker（列なし）でも読める
        let old = #"{"id":9,"feed_id":1,"feed_title":"番組","title":"回","sort_at":"x","enclosure_url":"https://cdn.example/9.mp3"}"#
        XCTAssertNil(try d.decode(Episode.self, from: Data(old.utf8)).comment)
    }

    func testPodcastRururuPawIsOptional() throws {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let on = #"{"id":1,"title":"t","feed_url":"u","created_at":"c","episodes":0,"rururu_paw":true}"#
        XCTAssertTrue(try d.decode(Podcast.self, from: Data(on.utf8)).sendsToRururu)
        let old = #"{"id":1,"title":"t","feed_url":"u","created_at":"c","episodes":0}"#
        XCTAssertFalse(try d.decode(Podcast.self, from: Data(old.utf8)).sendsToRururu)
    }
}
