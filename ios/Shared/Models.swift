import Foundation

/// 一覧のタブ
enum ItemState: String, CaseIterable, Identifiable, Sendable {
    case unread, commented, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .unread: return "未読"
        case .commented: return "コメントあり"
        case .all: return "すべて"
        }
    }
}

/// カテゴリの絞り込み（すべて／あるカテゴリ／未分類）
enum CategoryFilter: Hashable, Sendable {
    case all
    case category(Int)
    case none

    var query: String? {
        switch self {
        case .all: return nil
        case .category(let id): return String(id)
        case .none: return "none"
        }
    }
}

struct Item: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let feedId: Int
    let feedTitle: String
    let categoryId: Int?
    let title: String
    let url: String?
    let publishedAt: String?
    let sortAt: String
    var readAt: String?
    var comment: String?
    var commentUpdatedAt: String?

    var isRead: Bool { readAt != nil }
    var link: URL? { url.flatMap(URL.init(string:)) }
}

struct ItemPage: Codable, Sendable {
    let items: [Item]
    let next: String?
}

struct ItemEnvelope: Codable, Sendable {
    let item: Item
}

struct Counts: Codable, Hashable, Sendable {
    let unread: Int
    let commented: Int
}

struct Category: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let sort: Int
    let unread: Int
    let commented: Int

    var counts: Counts { Counts(unread: unread, commented: commented) }
}

struct CategoryList: Codable, Hashable, Sendable {
    let categories: [Category]
    let uncategorized: Counts
    let total: Counts

    static let empty = CategoryList(categories: [], uncategorized: Counts(unread: 0, commented: 0), total: Counts(unread: 0, commented: 0))

    func name(of id: Int?) -> String {
        guard let id else { return "未分類" }
        return categories.first { $0.id == id }?.name ?? "未分類"
    }
}

struct CreatedCategory: Codable, Sendable {
    let category: Category
}

struct Feed: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    /// article／podcast（古い Worker では nil）
    let kind: String?
    let categoryId: Int?
    let title: String
    let siteUrl: String?
    let feedUrl: String
    /// ポッドキャストの番組アートワーク（RSS の itunes:image）。無いフィード・古い Worker では nil
    let imageUrl: String?
    let lastFetchedAt: String?
    let lastError: String?
    /// 既読にした記事を rururu へ送るキューに積むか（段階2・サイト画面の「rururu に送る」）。古い Worker では nil
    let rururuPaw: Bool?
    let unread: Int
    let createdAt: String

    var sendsToRururu: Bool { rururuPaw ?? false }

    /// 一覧に出す短い URL（スキームと末尾の / を落とす）
    var displayURL: String {
        let s = siteUrl ?? feedUrl
        return s.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"/$"#, with: "", options: .regularExpression)
    }

    /// 頭文字（アイコン代わり）
    var initial: String {
        String(title.trimmingCharacters(in: .whitespaces).first ?? "・").uppercased()
    }

    /// 行とサイト一覧に出すアイコン: 番組アートワークがあればそれ、無ければファビコン
    var iconURL: URL? {
        if let s = imageUrl, let u = URL(string: s), u.scheme == "https" || u.scheme == "http" { return u }
        return faviconURL
    }

    /// ファビコンの URL（Google の s2/favicons を経由。ホストが取れなければ nil）
    var faviconURL: URL? {
        guard let host = URL(string: siteUrl ?? feedUrl)?.host else { return nil }
        return URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=64")
    }
}

struct FeedList: Codable, Sendable {
    let feeds: [Feed]
}

struct FeedEnvelope: Codable, Sendable {
    let feed: Feed
}

struct AddFeedResult: Codable, Sendable {
    let feed: Feed
    let created: Bool
}

// MARK: - 時刻の表示

enum When {
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoNoFrac = ISO8601DateFormatter()

    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        return iso.date(from: s) ?? isoNoFrac.date(from: s)
    }

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    /// 「2時間前」「昨日」「3日前」「11/16」
    static func relative(_ s: String?, now: Date = Date()) -> String {
        guard let d = date(s) else { return "" }
        let sec = now.timeIntervalSince(d)
        if sec < 60 { return "いま" }
        if sec < 3600 { return "\(Int(sec / 60))分前" }
        let cal = calendar
        if cal.isDateInToday(d) || sec < 6 * 3600 { return "\(Int(sec / 3600))時間前" }
        if cal.isDateInYesterday(d) { return "昨日" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day ?? 0
        if days < 7 { return "\(days)日前" }
        return short(d)
    }

    /// 既読の時刻: 「今朝」「今日」「昨日」「11/16」
    static func readLabel(_ s: String?, now: Date = Date()) -> String {
        guard let d = date(s) else { return "" }
        let cal = calendar
        if cal.isDateInToday(d) { return cal.component(.hour, from: d) < 11 ? "今朝" : "今日" }
        if cal.isDateInYesterday(d) { return "昨日" }
        return short(d)
    }

    /// 配信日: 「2026年11月24日」
    static func fullDate(_ s: String?) -> String {
        guard let d = date(s) else { return "" }
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return "\(c.year ?? 0)年\(c.month ?? 0)月\(c.day ?? 0)日"
    }

    private static func short(_ d: Date) -> String {
        let c = calendar.dateComponents([.month, .day], from: d)
        return "\(c.month ?? 0)/\(c.day ?? 0)"
    }
}

// MARK: - ポッドキャスト（段階3）

/// 番組（GET /api/podcasts）
struct Podcast: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let siteUrl: String?
    let feedUrl: String
    let imageUrl: String?
    let lastFetchedAt: String?
    let lastError: String?
    let createdAt: String
    /// 再生できる回の数
    let episodes: Int
    /// いちばん大きいエピソードの id（「まだ見ていない回」の目印）
    let latestEpisodeId: Int?
    let latestAt: String?
    /// 聴き終えた回を rururu へ送るキューに積むか（段階3.5・番組の長押し「rururu に送る」）。古い Worker では nil
    let rururuPaw: Bool?

    var artworkURL: URL? { imageUrl.flatMap(URL.init(string:)) }
    var sendsToRururu: Bool { rururuPaw ?? false }
}

struct PodcastList: Codable, Sendable {
    let podcasts: [Podcast]
}

struct PodcastEnvelope: Codable, Sendable {
    let podcast: Podcast
}

struct AddPodcastResult: Codable, Sendable {
    let podcast: Podcast
    let created: Bool
    let converted: Bool?
}

/// エピソード（GET /api/podcasts/:id/episodes・/api/episodes）
struct Episode: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let feedId: Int
    let feedTitle: String
    let feedImageUrl: String?
    let title: String
    let url: String?
    let publishedAt: String?
    let sortAt: String
    let enclosureUrl: String
    let enclosureType: String?
    let durationSec: Int?
    /// 聴き終えた時刻（段階3.5・Worker の episodes.read_at）。古い Worker・端末に残っている古い保存では nil
    var readAt: String? = nil
    /// 自分だけのメモ（段階3.5）。一覧の行に出すときは PodcastStore.comment(for:) で引く（書いた直後の値を反映するため）
    var comment: String? = nil
    var commentUpdatedAt: String? = nil

    var audioURL: URL? { URL(string: enclosureUrl) }
    var artworkURL: URL? { feedImageUrl.flatMap(URL.init(string:)) }
    /// ダウンロードしたファイルの拡張子（URL から。分からなければ mp3）
    var fileExtension: String {
        let ext = audioURL?.pathExtension.lowercased() ?? ""
        if ["mp3", "m4a", "mp4", "aac", "wav", "ogg", "opus", "m4b", "mov"].contains(ext) { return ext }
        switch enclosureType ?? "" {
        case "audio/mp4", "audio/x-m4a", "audio/m4a": return "m4a"
        case "audio/aac": return "aac"
        default: return "mp3"
        }
    }
}

/// 回の詳細（GET /api/episodes/:id）。一覧の Episode に無いのは説明（ショーノート・HTML のまま）だけ
struct EpisodeNotes: Codable, Sendable {
    let id: Int
    let description: String?
}

struct EpisodeNotesEnvelope: Codable, Sendable {
    let episode: EpisodeNotes
}

struct EpisodeEnvelope: Codable, Sendable {
    let episode: Episode
}

struct EpisodePage: Codable, Sendable {
    let episodes: [Episode]
    let next: String?
}

/// エピソード一覧の無限スクロール: 1ページ pageSize 件ずつ読み、下から prefetch 件目が見えたら次を読む
enum EpisodePaging {
    static let pageSize = 30
    static let prefetch = 5

    /// id の行が一覧の末尾から prefetch 件以内か（そこが見えたら次のページを読む）
    static func nearEnd(_ id: Int, in list: [Episode]) -> Bool {
        guard let i = list.lastIndex(where: { $0.id == id }) else { return false }
        return i >= list.count - prefetch
    }
}

/// iTunes Search API（番組を名前で探す）の1件
struct PodcastSearchResult: Codable, Identifiable, Hashable, Sendable {
    let collectionId: Int
    let collectionName: String
    let artistName: String?
    let feedUrl: String?
    let artworkUrl600: String?
    let artworkUrl100: String?

    var id: Int { collectionId }
    var artworkURL: URL? { (artworkUrl600 ?? artworkUrl100).flatMap(URL.init(string:)) }
}

struct PodcastSearchResponse: Codable, Sendable {
    let results: [PodcastSearchResult]
}

/// 秒 → 「1:02:05」「42:30」
enum Duration {
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let s = Int(seconds.rounded(.down))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// 「1時間2分」「42分」（一覧の長さ）
    static func label(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "" }
        let h = seconds / 3600, m = (seconds % 3600 + 59) / 60
        if h > 0 { return m > 0 ? "\(h)時間\(m)分" : "\(h)時間" }
        return "\(max(m, 1))分"
    }
}

// MARK: - X・Instagram の投稿（段階4・ボットが Worker の social_posts へ送ったもの）

struct SocialMedia: Codable, Hashable, Sendable {
    /// "image" | "video" | "gif"
    let type: String
    let url: String
    /// 動画の静止画（Worker が送れば）。無ければ端末で mp4 からコマを作る（SocialVideoThumbnails）
    var thumbnailUrl: String? = nil

    var isVideo: Bool { type == "video" || type == "gif" }
}

/// 引用元の投稿。ボットが送る JSON の形は決め切れないので、読めない項目は黙って nil にする
struct SocialQuoted: Codable, Hashable, Sendable {
    var postId: String?
    var url: String?
    var authorName: String?
    var authorHandle: String?
    var authorAvatarUrl: String?
    var text: String?
    var postedAt: String?
    var media: [SocialMedia]?

    init(postId: String? = nil, url: String? = nil, authorName: String? = nil, authorHandle: String? = nil,
         authorAvatarUrl: String? = nil, text: String? = nil, postedAt: String? = nil, media: [SocialMedia]? = nil) {
        self.postId = postId; self.url = url; self.authorName = authorName; self.authorHandle = authorHandle
        self.authorAvatarUrl = authorAvatarUrl; self.text = text; self.postedAt = postedAt; self.media = media
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String? {
            if let v = try? c.decodeIfPresent(String.self, forKey: k) { return v }
            if let n = try? c.decodeIfPresent(Int.self, forKey: k) { return String(n) }
            return nil
        }
        postId = s(.postId); url = s(.url); authorName = s(.authorName)
        authorHandle = s(.authorHandle).map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 }
        authorAvatarUrl = s(.authorAvatarUrl); text = s(.text); postedAt = s(.postedAt)
        media = try? c.decodeIfPresent([SocialMedia].self, forKey: .media)
    }
}

struct SocialPost: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let platform: String
    let postId: String
    let url: String
    let authorName: String?
    let authorHandle: String
    let authorAvatarUrl: String?
    let text: String
    let media: [SocialMedia]
    let postedAt: String
    let likeCount: Int?
    let repostCount: Int?
    let replyCount: Int?
    let viewCount: Int?
    let quoted: SocialQuoted?
    var readAt: String?
    /// 段階4.5: Grok Bot が付けた任意の項目（無ければ nil／空）。text_ja は Grok の訳（あれば端末内翻訳は呼ばない）
    var textJa: String? = nil
    /// "post" | "article"
    var kind: String? = nil
    var tags: [String] = []
    var pickReason: String? = nil
    /// アプリでの評価: "up" | "down"（無ければ nil）とメモ
    var rating: String? = nil
    var note: String? = nil

    /// 訳を覚えるときの鍵（post_id ごと）
    var translationKey: String { "\(platform):\(postId)" }
    var link: URL? { URL(string: url) }
    var displayName: String { authorName ?? authorHandle }
}

extension SocialPost {
    /// 新しい項目（0012 より前の Worker・古い保存データ）が無くても読める
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        platform = try c.decode(String.self, forKey: .platform)
        postId = try c.decode(String.self, forKey: .postId)
        url = try c.decode(String.self, forKey: .url)
        authorName = try c.decodeIfPresent(String.self, forKey: .authorName)
        authorHandle = try c.decode(String.self, forKey: .authorHandle)
        authorAvatarUrl = try c.decodeIfPresent(String.self, forKey: .authorAvatarUrl)
        text = try c.decode(String.self, forKey: .text)
        media = try c.decodeIfPresent([SocialMedia].self, forKey: .media) ?? []
        postedAt = try c.decode(String.self, forKey: .postedAt)
        likeCount = try c.decodeIfPresent(Int.self, forKey: .likeCount)
        repostCount = try c.decodeIfPresent(Int.self, forKey: .repostCount)
        replyCount = try c.decodeIfPresent(Int.self, forKey: .replyCount)
        viewCount = try c.decodeIfPresent(Int.self, forKey: .viewCount)
        quoted = try c.decodeIfPresent(SocialQuoted.self, forKey: .quoted)
        readAt = try c.decodeIfPresent(String.self, forKey: .readAt)
        textJa = try c.decodeIfPresent(String.self, forKey: .textJa)
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        pickReason = try c.decodeIfPresent(String.self, forKey: .pickReason)
        rating = try c.decodeIfPresent(String.self, forKey: .rating)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

struct SocialTagCount: Codable, Hashable, Identifiable, Sendable {
    let tag: String
    let count: Int
    var id: String { tag }
}

struct SocialTagsResponse: Codable, Sendable {
    let tags: [SocialTagCount]
}

/// PUT /api/social/posts/:id/feedback の答え（rating が nil なら解除）
struct SocialFeedbackResult: Codable, Sendable {
    let rating: String?
    let note: String?
    let ratedAt: String?
}

/// X タブの絞り込み（種別とタグは1つずつ・組み合わせ可）。端末には覚えない
struct SocialFilter: Equatable, Sendable {
    /// "post" | "article"
    var kind: String? = nil
    var tag: String? = nil
    var isEmpty: Bool { kind == nil && tag == nil }
}

struct SocialPage: Codable, Sendable {
    let posts: [SocialPost]
    let next: String?
}

struct SocialReadResult: Codable, Sendable {
    let updated: Int
}
