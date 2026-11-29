import Foundation

/// 投稿の訳を端末に覚える（post_id ごと・再起動しても再翻訳しない）。Application Support の JSON 1つ。
/// 増えすぎないよう古いものから捨てる（上限 limit 件）
final class TranslationCache {
    private struct Entry: Codable { let key: String; let text: String }

    private let fileURL: URL
    private let limit: Int
    private var order: [String] = []
    private var map: [String: String] = [:]

    static let shared: TranslationCache = {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return TranslationCache(fileURL: dir.appendingPathComponent("social-translations.json"))
    }()

    init(fileURL: URL, limit: Int = 3000) {
        self.fileURL = fileURL
        self.limit = limit
        if let data = try? Data(contentsOf: fileURL), let entries = try? JSONDecoder().decode([Entry].self, from: data) {
            for e in entries where map[e.key] == nil {
                order.append(e.key)
                map[e.key] = e.text
            }
        }
    }

    var count: Int { map.count }

    func text(for key: String) -> String? { map[key] }

    func save(_ text: String, for key: String) {
        if map[key] == nil { order.append(key) }
        map[key] = text
        if order.count > limit {
            for k in order.prefix(order.count - limit) { map[k] = nil }
            order.removeFirst(order.count - limit)
        }
        let entries = order.compactMap { k in map[k].map { Entry(key: k, text: $0) } }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
