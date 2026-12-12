#if DEBUG
import Foundation

/// 起動引数 -tayoriSocialDemo の投稿（サーバーなし）。英語・日本語・中国語・画像4枚・引用・数の多い投稿。
/// 訳はシミュレータで Translation が動かないことがあるので訳し手（engine）を差し替える（デモのときだけ・本番の経路では使わない）。
/// 取得 → 訳す → 一覧へ の流れは本番と同じ
enum SocialDemo {
    private static func ago(_ sec: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-sec))
    }
    private static func img(_ seed: String, _ w: Int = 800, _ h: Int = 450) -> String { "https://picsum.photos/seed/\(seed)/\(w)/\(h)" }

    static func posts() -> [SocialPost] {
        func p(_ id: Int, _ name: String?, _ handle: String, avatar: String?, _ text: String, sec: Double,
               media: [SocialMedia] = [], reply: Int? = nil, repost: Int? = nil, like: Int? = nil, view: Int? = nil,
               quoted: SocialQuoted? = nil, textJa: String? = nil, kind: String? = nil, tags: [String] = [],
               reason: String? = nil, rating: String? = nil, note: String? = nil) -> SocialPost {
            SocialPost(id: id, platform: "x", postId: "18640000000000000\(id)", url: "https://x.com/\(handle)/status/18640000000000000\(id)",
                       authorName: name, authorHandle: handle, authorAvatarUrl: avatar, text: text, media: media,
                       postedAt: ago(sec), likeCount: like, repostCount: repost, replyCount: reply, viewCount: view,
                       quoted: quoted, readAt: nil, textJa: textJa, kind: kind, tags: tags, pickReason: reason, rating: rating, note: note)
        }
        return [
            p(1, "Simon Willison", "simonw", avatar: img("simonw-avatar", 96, 96),
              "I've been running Claude Code against a 40k line codebase for a week. The trick that helped most: keep a short NOTES.md the agent updates after every task. Write-up here: https://simonwillison.net/2026/Nov/29/notes/ (thread https://t.co/AbC123xyz)",
              sec: 180, reply: 42, repost: 318, like: 2_874, view: 412_000,
              kind: "article", tags: ["AI", "エージェント"], reason: "長いコードベースで一週間エージェントを回した運用ノウハウが、NOTES.md を更新させるという具体的な手順つきで記事としてまとまっている",
              rating: "up", note: "こういう実運用の話がほしい"),
            p(2, "npaka", "npaka123", avatar: nil,
              "MCP サーバーを Cloudflare Workers で立てる手順をまとめました。状態を持たない Streamable HTTP なら 100 行くらいで動きます。",
              sec: 2 * 3600 + 120, reply: 3, repost: 41, like: 265, view: 18_400,
              kind: "post", tags: ["MCP", "Cloudflare"], reason: "Workers で MCP を立てる手順（音沙汰の口と同じ構成）"),
            p(3, "宝玉", "dotey", avatar: img("dotey-avatar", 96, 96),
              "试了一下新的 coding agent，最大的感受是：上下文管理比模型本身更重要。把任务拆小，每一步都让它写测试。",
              sec: 5 * 3600, reply: 12, repost: 88, like: 640,
              textJa: "新しいコーディングエージェントを試した。いちばんの実感は、モデルの性能よりコンテキストの管理のほうが大事だということ。タスクを小さく分けて、一歩ごとにテストを書かせる。",
              kind: "post", tags: ["AI", "テスト"], reason: "小さく分けてテストを書かせる運用の実感"),
            p(4, "Google DeepMind", "GoogleDeepMind", avatar: img("deepmind-avatar", 96, 96),
              "A look inside the lab: four snapshots from this week's robotics demos.",
              sec: 9 * 3600, media: (1...4).map { SocialMedia(type: "image", url: img("lab\($0)", 600, 600)) },
              reply: 220, repost: 1_530, like: 12_345, view: 1_234_567),
            p(5, "swyx", "swyx", avatar: img("swyx-avatar", 96, 96),
              "This is the clearest explanation of agent memory I've read so far.",
              sec: 20 * 3600, reply: 8, repost: 95, like: 1_020, view: 88_000,
              quoted: SocialQuoted(postId: "1", url: "https://x.com/eugeneyan/status/1", authorName: "Eugene Yan", authorHandle: "eugeneyan",
                                   text: "Memory for agents isn't one thing. It's at least three: scratchpad, episodic log, and distilled rules.",
                                   postedAt: ago(26 * 3600), media: [SocialMedia(type: "image", url: img("memory"))]),
              kind: "post", tags: ["AI", "エージェント"], reason: "エージェントの記憶の整理に使える", rating: "down"),
            p(6, "Cursor", "cursor_ai", avatar: img("cursor-avatar", 96, 96),
              "Background agents now run your test suite before opening a PR. Short demo ↓",
              sec: 30 * 3600, media: [SocialMedia(type: "video", url: "https://video.twimg.com/ext_tw_video/1864000000000000006/pu/vid/avc1/1280x720/demo.mp4",
                                  thumbnailUrl: img("cursor-demo"))],
              reply: 1_450, repost: 23_400, like: 158_000, view: 98_700_000),
            p(7, "Andrej Karpathy", "karpathy", avatar: img("karpathy-avatar", 96, 96),
              "Two photos from the hike today. No agents were involved.",
              sec: 3 * 86400, media: [SocialMedia(type: "image", url: img("hike1", 600, 800)), SocialMedia(type: "image", url: img("hike2", 600, 800))],
              like: 45_000),
        ]
    }

    /// 絞り込みチップ用のタグ（多い順・同数はタグ順）
    static func tagCounts(_ posts: [SocialPost]) -> [SocialTagCount] {
        var n: [String: Int] = [:]
        for p in posts { for t in p.tags { n[t, default: 0] += 1 } }
        return n.map { SocialTagCount(tag: $0.key, count: $0.value) }.sorted { ($0.count, $1.tag) > ($1.count, $0.tag) }
    }

    /// デモの訳し手（Translation を使わず translations を返す）。訳の無い投稿は「言語データがありません」で原文に。
    /// slow（-tayoriSocialSlowTranslate）: いちばん新しい英語（1）の訳に 30 秒かける。-tayoriSocialDemoRefresh と合わせると
    /// 「下へ引いて更新」の訳待ち（一覧の上に「翻訳中…」）→ 8 秒で打ち切って一覧に入ったカードの「翻訳中…」の順に見える。
    /// 8 秒の待ちを超えて一覧に入ったカードの「翻訳中…」と、更新中の「翻訳中…」を撮るため（本番の経路では使わない）
    static func engine(slow: Bool) -> SocialTranslator.Engine {
        let all = posts()
        var byText: [String: String] = [:]
        for p in all { if let t = translations[p.postId] { byText[p.text] = t } }
        let slowTexts = Set(all.filter { $0.postId == "186400000000000001" }.map(\.text))
        return { _, texts in
            if slow, texts.contains(where: slowTexts.contains) { try? await Task.sleep(for: .seconds(30)) }
            else { try? await Task.sleep(for: .milliseconds(300)) }
            return try texts.map { t in
                guard let r = byText[t] else { throw SocialTranslator.ItemFailure(reason: "言語データがありません") }
                return r
            }
        }
    }

    /// post_id → 訳（デモの差し込み）（7 だけ入れず、訳せないときの表示を見せる）
    static let translations: [String: String] = [
        "186400000000000001": "Claude Code を 4 万行のコードベースで 1 週間動かしてみた。いちばん効いたコツは、作業のたびにエージェントが更新する短い NOTES.md を置くこと。まとめはこちら: https://simonwillison.net/2026/Nov/29/notes/ （スレッド https://t.co/AbC123xyz）",
        "186400000000000003": "新しいコーディングエージェントを試してみた。いちばんの感想は、モデルそのものよりコンテキストの管理のほうが大事だということ。作業を小さく分け、一歩ごとにテストを書かせる。",
        "186400000000000004": "研究室の中をのぞく: 今週のロボティクスのデモから 4 枚。",
        "186400000000000005": "エージェントの記憶について、これまで読んだ中でいちばん分かりやすい説明。",
        "186400000000000006": "バックグラウンドのエージェントが、PR を開く前にテストを走らせるようになりました。短いデモ ↓",
        // 7（karpathy）は訳を入れず、訳せないときの表示（理由つき）を見せる
    ]
}
#endif
