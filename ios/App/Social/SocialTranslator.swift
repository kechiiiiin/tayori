import Foundation
import Observation
import SwiftUI
import Translation

/// 投稿の本文を日本語に訳す（Apple の Translation・端末内）。
/// - 言語の判定は NaturalLanguage（SocialFormat.languageToTranslate）。日本語・判定できないものは訳さない
/// - 訳は TranslationCache に post_id ごとに覚え、再起動しても訳し直さない
/// - 取得した投稿は一覧に出す**前に** enqueue → wait で訳す（訳が揃うか、最長 waitLimit で一覧へ）。
///   待ちきれずに一覧へ入った投稿は .pending のまま（カードは原文を出さず「翻訳中…」）で、訳が来たら差し替わる
/// - 言語ごとに 1 本の TranslationSession で、待ちをまとめて（translations(from:)）訳す。
///   セッションは SwiftUI の `.translationTask(configuration)` からもらう（言語データのダウンロードの確認はシステムが出す）
/// - 訳せない（言語データが無い・非対応・確認を断られた）ときは原文を出し、切り替えの位置に短い理由
@MainActor
@Observable
final class SocialTranslator {
    enum State: Equatable {
        case notNeeded
        case pending
        case translated(String)
        case failed(String)
    }

    /// その投稿だけ訳せなかった（同じ言語の残りは試し続ける）。差し替えの訳し手（テスト・デモ）も投げる
    struct ItemFailure: Error {
        let reason: String
    }

    /// 言語ごとに文の配列を訳す（返す配列は同じ順・同じ数）
    typealias Engine = @MainActor (_ source: Locale.Language, _ texts: [String]) async throws -> [String]
    typealias Sleeper = @MainActor (_ duration: Swift.Duration) async -> Void

    static let target = Locale.Language(identifier: "ja")
    /// 取得から一覧に出すまでに訳を待つ最長
    static let waitLimit: Swift.Duration = .seconds(8)
    static let batchSize = 20

    private(set) var states: [String: State] = [:]
    /// 原文を出している投稿（切り替えは端末に覚えない・起動ごとに訳が既定）
    var showingOriginal: Set<String> = []
    /// `.translationTask` に渡す設定。言語が変わるか invalidate されると新しいセッションで run が呼ばれる
    var configuration: TranslationSession.Configuration?

    private typealias Job = (key: String, text: String, lang: Locale.Language)

    @ObservationIgnored private let cache: TranslationCache
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var running = false
    @ObservationIgnored private var availability: [String: LanguageAvailability.Status] = [:]
    /// この起動で訳せなかった言語（言語データの確認を断られた等）→ 理由。同じ言語は確認を出し直さず原文に。
    /// 下へ引いて更新したときだけ空にしてもう一度試す（clearGivenUp）
    @ObservationIgnored private var givenUp: [String: String] = [:]
    /// 差し替えの訳し手（テスト・DEBUG のデモ）。nil なら本番の経路（.translationTask のセッション）
    @ObservationIgnored var engine: Engine?
    @ObservationIgnored private let sleeper: Sleeper
    @ObservationIgnored private var waiters: [UUID: (keys: Set<String>, cont: CheckedContinuation<Void, Never>)] = [:]

    init(cache: TranslationCache = .shared, engine: Engine? = nil,
         sleeper: @escaping Sleeper = { try? await Task.sleep(for: $0) }) {
        self.cache = cache
        self.engine = engine
        self.sleeper = sleeper
    }

    /// 表示用の状態。まだ enqueue されていない投稿でも原文を見せないよう、訳が要るものは .pending にする
    func state(for post: SocialPost) -> State {
        // Grok の訳（text_ja）があればそれが訳。端末内翻訳は呼ばない
        if let ja = post.textJa, !ja.isEmpty { return .translated(ja) }
        let key = post.translationKey
        if let s = states[key] { return s }
        if let t = cache.text(for: key) { return .translated(t) }
        return SocialFormat.languageToTranslate(post.text) == nil ? .notNeeded : .pending
    }

    /// 投稿群を訳の待ち行列へ。返すのはまだ訳せていない（.pending の）鍵
    @discardableResult
    func enqueue(_ posts: [SocialPost]) -> Set<String> {
        for p in posts { request(p) }
        return Set(posts.map(\.translationKey).filter { states[$0] == .pending })
    }

    /// keys が全部決着する（訳せた・失敗が確定した）か、limit を過ぎるまで待つ
    func wait(for keys: Set<String>, limit: Swift.Duration = SocialTranslator.waitLimit) async {
        let left = keys.filter { states[$0] == .pending }
        guard !left.isEmpty else { return }
        let id = UUID()
        let sleeper = self.sleeper
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            waiters[id] = (left, cont)
            Task { [weak self] in
                await sleeper(limit)
                self?.finishWaiter(id)
            }
        }
    }

    /// 投稿を訳の待ち行列へ（既に判定済みなら何もしない）
    func request(_ post: SocialPost) {
        if let ja = post.textJa, !ja.isEmpty { return }
        let key = post.translationKey
        guard states[key] == nil else { return }
        if let t = cache.text(for: key) {
            states[key] = .translated(t)
            return
        }
        guard let lang = SocialFormat.languageToTranslate(post.text) else {
            states[key] = .notNeeded
            return
        }
        if let reason = givenUp[lang.minimalIdentifier] {
            states[key] = .failed(reason)
            return
        }
        states[key] = .pending
        queue.append((key, post.text, lang))
        kick()
    }

    /// 下へ引いて更新: 諦めた言語と失敗した投稿を忘れて、もう一度だけ試す（非対応と分かった言語はそのまま）
    func clearGivenUp() {
        givenUp.removeAll()
        availability = availability.filter { $0.value == .unsupported }
        for (k, s) in states { if case .failed = s { states[k] = nil } }
    }

    func toggleOriginal(_ post: SocialPost) {
        let key = post.translationKey
        if showingOriginal.contains(key) { showingOriginal.remove(key) } else { showingOriginal.insert(key) }
    }

    // MARK: - 裏で訳す（BGAppRefreshTask・view が無い）

    /// 言語データが入っている言語だけ、`TranslationSession(installedSource:target:)` で訳して覚える（確認は出さない・出せない）。
    /// 入っていない言語は何もしない（.pending のまま。前面に来たとき .translationTask の経路で訳す）。
    /// 差し替えの訳し手（engine）があればそれを使う（テスト）
    func translateInstalled(_ posts: [SocialPost]) async {
        var byLang: [String: (lang: Locale.Language, jobs: [(key: String, text: String)])] = [:]
        for p in posts {
            if let ja = p.textJa, !ja.isEmpty { continue }
            let key = p.translationKey
            if states[key] != nil && states[key] != .pending { continue }
            if let t = cache.text(for: key) {
                settle(key, .translated(t))
                continue
            }
            guard let lang = SocialFormat.languageToTranslate(p.text) else {
                states[key] = .notNeeded
                continue
            }
            // 前面の待ち行列に入っているものはそちらに任せる
            if queue.contains(where: { $0.key == key }) { continue }
            let code = lang.minimalIdentifier
            byLang[code, default: (lang, [])].jobs.append((key, p.text))
        }
        for (code, group) in byLang {
            if Task.isCancelled { return }
            let translate: ([String]) async throws -> [String]
            if let engine {
                translate = { try await engine(group.lang, $0) }
            } else {
                let status = await LanguageAvailability().status(from: group.lang, to: Self.target)
                guard status == .installed else {
                    socialLog.info("bg translate skipped lang=\(code, privacy: .public) status=\(String(describing: status), privacy: .public)")
                    continue
                }
                let session = TranslationSession(installedSource: group.lang, target: Self.target)
                translate = { texts in
                    let requests = texts.enumerated().map {
                        TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                    }
                    let responses = try await session.translations(from: requests)
                    var out = Array(repeating: "", count: texts.count)
                    var got = Set<Int>()
                    for r in responses {
                        if let i = r.clientIdentifier.flatMap(Int.init), out.indices.contains(i) {
                            out[i] = r.targetText
                            got.insert(i)
                        }
                    }
                    guard got.count == texts.count else { throw ItemFailure(reason: "訳せませんでした") }
                    return out
                }
            }
            var start = 0
            while start < group.jobs.count {
                if Task.isCancelled { return }
                let batch = Array(group.jobs[start..<min(start + Self.batchSize, group.jobs.count)])
                start += Self.batchSize
                do {
                    let out = try await translate(batch.map(\.text))
                    guard out.count == batch.count else { continue }
                    for (job, t) in zip(batch, out) {
                        cache.save(t, for: job.key)
                        settle(job.key, .translated(t))
                    }
                } catch {
                    // 裏では原文に確定させない（前面の経路でもう一度）
                    socialLog.info("bg translate failed lang=\(code, privacy: .public) count=\(batch.count, privacy: .public)")
                }
            }
        }
    }

    // MARK: - 決着と待ち

    private func settle(_ key: String, _ state: State) {
        states[key] = state
        for (id, w) in waiters {
            var keys = w.keys
            keys.remove(key)
            if keys.isEmpty { finishWaiter(id) } else { waiters[id] = (keys, w.cont) }
        }
    }

    private func finishWaiter(_ id: UUID) {
        guard let w = waiters.removeValue(forKey: id) else { return }
        w.cont.resume()
    }

    // MARK: - 訳す

    /// 次に訳す言語を始める（走っている間は drain が続きを拾う）
    private func kick() {
        guard !running, let head = queue.first else { return }
        running = true
        if let engine {
            let lang = head.lang
            Task { await drain(lang.minimalIdentifier) { texts in try await engine(lang, texts) } }
        } else {
            Task { await start(head.lang) }
        }
    }

    /// 本番の経路: 言語の可否を確かめ、`.translationTask` にセッションを頼む。
    /// 取得の直後（一覧に出す前）に呼ばれるので、言語データのダウンロードの確認もこの時点で出る
    private func start(_ lang: Locale.Language) async {
        let code = lang.minimalIdentifier
        let status: LanguageAvailability.Status
        if let s = availability[code] {
            status = s
        } else {
            status = await LanguageAvailability().status(from: lang, to: Self.target)
            availability[code] = status
        }
        if status == .unsupported {
            givenUp[code] = "この言語は訳せません"
            failAll(code, reason: "この言語は訳せません")
            running = false
            kick()
            return
        }
        if configuration?.source?.minimalIdentifier == code {
            configuration?.invalidate()
        } else {
            configuration = TranslationSession.Configuration(source: lang, target: Self.target)
        }
    }

    /// `.translationTask` から呼ばれる。いまの言語の待ちをまとめて訳す
    func run(_ session: TranslationSession) async {
        guard let source = session.sourceLanguage?.minimalIdentifier else {
            running = false
            return
        }
        await drain(source) { texts in
            let requests = texts.enumerated().map {
                TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
            }
            let responses = try await session.translations(from: requests)
            var out = Array(repeating: "", count: texts.count)
            var got = Set<Int>()
            for r in responses {
                if let i = r.clientIdentifier.flatMap(Int.init), out.indices.contains(i) {
                    out[i] = r.targetText
                    got.insert(i)
                }
            }
            guard got.count == texts.count else { throw ItemFailure(reason: "訳せませんでした") }
            return out
        }
    }

    private enum Outcome { case done, cancelled }

    /// source の言語の待ちを batchSize ずつ訳す。まとめて失敗したら（言語ごとの失敗でなければ）1 件ずつ訳し直し、原因の投稿だけ原文に
    private func drain(_ source: String, _ translate: ([String]) async throws -> [String]) async {
        defer {
            running = false
            kick()
        }
        while true {
            if Task.isCancelled { return } // 画面が消えた: 待ちに残し、次に出たとき続きから
            let batch = Array(queue.filter { $0.lang.minimalIdentifier == source }.prefix(Self.batchSize))
            if batch.isEmpty { return }
            let keys = Set(batch.map(\.key))
            queue.removeAll { keys.contains($0.key) }
            do {
                let out = try await translate(batch.map(\.text))
                guard out.count == batch.count else { throw ItemFailure(reason: "訳せませんでした") }
                for (job, t) in zip(batch, out) {
                    cache.save(t, for: job.key)
                    settle(job.key, .translated(t))
                }
            } catch {
                if Self.isCancel(error) {
                    queue.insert(contentsOf: batch, at: 0)
                    return
                }
                guard batch.count > 1, !Self.isLanguageWide(error) else {
                    fail(batch.map(\.key), source: source, error: error)
                    continue
                }
                for (n, job) in batch.enumerated() {
                    if let reason = givenUp[source] {
                        settle(job.key, .failed(reason))
                        continue
                    }
                    if case .cancelled = await translateOne(job, source: source, translate) {
                        queue.insert(contentsOf: batch[(n + 1)...], at: 0)
                        return
                    }
                }
            }
        }
    }

    private func translateOne(_ job: Job, source: String, _ translate: ([String]) async throws -> [String]) async -> Outcome {
        do {
            let out = try await translate([job.text])
            guard let t = out.first else { throw ItemFailure(reason: "訳せませんでした") }
            cache.save(t, for: job.key)
            settle(job.key, .translated(t))
        } catch {
            if Self.isCancel(error) {
                queue.insert(job, at: 0)
                return .cancelled
            }
            fail([job.key], source: source, error: error)
        }
        return .done
    }

    /// 失敗を確定させる。言語ごとの失敗（言語データが無い・確認を断られた・非対応）は同じ言語の残りもまとめて原文に（確認を何度も出さない）
    private func fail(_ keys: [String], source: String, error: Error) {
        let reason = (error as? ItemFailure)?.reason ?? Self.reason(for: error, status: availability[source])
        for k in keys { settle(k, .failed(reason)) }
        if Self.isLanguageWide(error) {
            givenUp[source] = reason
            failAll(source, reason: reason)
        }
    }

    private func failAll(_ code: String, reason: String) {
        let jobs = queue.filter { $0.lang.minimalIdentifier == code }
        queue.removeAll { $0.lang.minimalIdentifier == code }
        for job in jobs { settle(job.key, .failed(reason)) }
    }

    private static func isCancel(_ error: Error) -> Bool {
        Task.isCancelled && error is CancellationError
    }

    /// その言語の残りも同じ結果になる失敗か
    static func isLanguageWide(_ error: Error) -> Bool {
        if error is ItemFailure { return false }
        if TranslationError.nothingToTranslate ~= error || TranslationError.internalError ~= error { return false }
        return true
    }

    static func reason(for error: Error, status: LanguageAvailability.Status?) -> String {
        if TranslationError.unsupportedSourceLanguage ~= error || TranslationError.unsupportedLanguagePairing ~= error
            || TranslationError.unsupportedTargetLanguage ~= error { return "この言語は訳せません" }
        if TranslationError.unableToIdentifyLanguage ~= error { return "言語を判定できません" }
        if TranslationError.notInstalled ~= error || TranslationError.alreadyCancelled ~= error || error is CancellationError
            || status == .supported { return "言語データがありません" }
        return "訳せませんでした"
    }
}
