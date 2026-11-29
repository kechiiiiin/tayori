import AVFoundation
import CryptoKit
import UIKit

/// 一覧の動画サムネイル。mp4 の先頭付近（0.5 秒）のコマを AVAssetImageGenerator で 1 枚作り、
/// メモリ（NSCache）と Caches の JPEG に URL ごとに残す（二度作らない・OS が容量不足のとき Caches は消えるが、また作れる）。
/// 動画本体は読まない（Range で必要な分だけ）。一覧では自動再生しない
actor SocialVideoThumbnails {
    static let shared = SocialVideoThumbnails()

    nonisolated let directory: URL
    private nonisolated let memory = NSCache<NSString, UIImage>()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private var failed: Set<String> = []
    private let maxWidth: CGFloat
    private let generate: @Sendable (URL, CGFloat) async -> UIImage?

    /// generate はテストで差し替える（本番は AVAssetImageGenerator）
    init(directory: URL? = nil, maxWidth: CGFloat = 600,
         generate: @escaping @Sendable (URL, CGFloat) async -> UIImage? = SocialVideoThumbnails.generateFrame) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("social-video-thumbs", isDirectory: true)
        self.maxWidth = maxWidth
        self.generate = generate
        memory.countLimit = 60
    }

    /// URL ごとの鍵（URL 全体の SHA-256・ファイル名にそのまま使える）
    nonisolated static func key(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated func fileURL(for url: URL) -> URL {
        directory.appendingPathComponent(Self.key(for: url) + ".jpg")
    }

    /// 作らずに、メモリかディスクにあればそれを返す（描画の初回に同期で呼べる）
    nonisolated func cached(for url: URL) -> UIImage? {
        let k = Self.key(for: url) as NSString
        if let m = memory.object(forKey: k) { return m }
        guard let data = try? Data(contentsOf: fileURL(for: url)), let img = UIImage(data: data) else { return nil }
        memory.setObject(img, forKey: k)
        return img
    }

    /// あればそれ・無ければ作って保存。作れなければ nil（同じセッションでは再挑戦しない）
    func image(for url: URL) async -> UIImage? {
        if let c = cached(for: url) { return c }
        let k = Self.key(for: url)
        if failed.contains(k) { return nil }
        if let t = inflight[k] { return await t.value }
        let gen = generate, w = maxWidth
        let t = Task<UIImage?, Never> { await gen(url, w) }
        inflight[k] = t
        let img = await t.value
        inflight[k] = nil
        guard let img else { failed.insert(k); return nil }
        store(img, for: url)
        return img
    }

    nonisolated func store(_ img: UIImage, for url: URL) {
        memory.setObject(img, forKey: Self.key(for: url) as NSString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = img.jpegData(compressionQuality: 0.8) {
            try? data.write(to: fileURL(for: url), options: .atomic)
        }
    }

    /// 本番: 0.5 秒あたりのコマ（短い動画では先頭）。幅は maxWidth まで
    @Sendable static func generateFrame(_ url: URL, _ maxWidth: CGFloat) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: maxWidth, height: maxWidth * 2)
        g.requestedTimeToleranceBefore = .positiveInfinity
        g.requestedTimeToleranceAfter = .positiveInfinity
        for seconds in [0.5, 0] {
            if let r = try? await g.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) {
                return UIImage(cgImage: r.image)
            }
        }
        return nil
    }
}
