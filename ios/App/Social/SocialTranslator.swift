import Foundation
import Observation
import SwiftUI
import Translation

/// 投稿の本文を日本語に訳す（Apple の Translation・端末内）。
/// - 言語の判定は NaturalLanguage（SocialFormat.languageToTranslate）。日本語・判定できないものは訳さない
/// - 訳は TranslationCache に post_id ごとに覚え、再起動しても訳し直さない
/// - 表示に入った順に待ち行列へ積み、言語ごとに 1 本の TranslationSession で 1 件ずつ訳す（同時に大量に走らせない）。
///   セッションは SwiftUI の `.translationTask(configuration)` からもらう（言語データのダウンロードの確認はシステムが出す）
/// - 訳せない（言語データが無い・非対応）ときは原文を出し、切り替えの位置に短い理由
@MainActor
@Observable
final class SocialTranslator {
    enum State: Equatable {
        case notNeeded
        case pending
        case translated(String)
        case failed(String)
    }

    static let target = Locale.Language(identifier: "ja")

    private(set) var states: [String: State] = [:]
    /// 原文を出している投稿（切り替えは端末に覚えない・起動ごとに訳が既定）
    var showingOriginal: Set<String> = []
    /// `.translationTask` に渡す設定。言語が変わるか invalidate されると新しいセッションで run が呼ばれる
    var configuration: TranslationSession.Configuration?

    @ObservationIgnored private let cache: TranslationCache
    @ObservationIgnored private var queue: [(key: String, text: String, lang: Locale.Language)] = []
    @ObservationIgnored private var running = false
    @ObservationIgnored private var availability: [String: LanguageAvailability.Status] = [:]
    /// この起動で訳せなかった言語（言語データの確認を断られた等）→ 理由。同じ言語は確認を出し直さず原文に
    @ObservationIgnored private var givenUp: [String: String] = [:]
    /// DEBUG のデモだけ: Translation を使わず差し込む訳（シミュレータでは Translation が動かないことがあるため）。本番の経路では nil
    @ObservationIgnored var demoTranslations: [String: String]?

    init(cache: TranslationCache = .shared) {
        self.cache = cache
    }

    func state(for post: SocialPost) -> State { states[post.translationKey] ?? .notNeeded }

    /// 表示に入った投稿を訳の待ち行列へ（既に判定済みなら何もしない）
    func request(_ post: SocialPost) {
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
        if let demo = demoTranslations {
            if let t = demo[post.postId] {
                states[key] = .translated(t)
            } else {
                states[key] = .failed("言語データがありません")
            }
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

    func toggleOriginal(_ post: SocialPost) {
        let key = post.translationKey
        if showingOriginal.contains(key) { showingOriginal.remove(key) } else { showingOriginal.insert(key) }
    }

    /// 次に訳す言語のセッションを頼む（走っている間は run が続きを拾う）
    private func kick() {
        guard !running, let head = queue.first else { return }
        running = true
        Task { await start(head.lang) }
    }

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

    /// `.translationTask` から呼ばれる。いまの言語の待ちを 1 件ずつ訳す
    func run(_ session: TranslationSession) async {
        guard let source = session.sourceLanguage?.minimalIdentifier else {
            running = false
            return
        }
        while let i = queue.firstIndex(where: { $0.lang.minimalIdentifier == source }) {
            let job = queue[i]
            if Task.isCancelled { break } // 画面が消えた: 待ちに残し、次に出たとき続きから
            queue.remove(at: i)
            do {
                let r = try await session.translate(job.text)
                cache.save(r.targetText, for: job.key)
                states[job.key] = .translated(r.targetText)
            } catch {
                if Task.isCancelled, error is CancellationError {
                    queue.insert(job, at: 0)
                    break
                }
                let reason = Self.reason(for: error, status: availability[source])
                states[job.key] = .failed(reason)
                // 言語データが無い・取り消された・非対応は同じ言語の残りも同じ結果になるので、まとめて原文に（確認を何度も出さない）
                if !(TranslationError.nothingToTranslate ~= error) && !(TranslationError.internalError ~= error) {
                    givenUp[source] = reason
                    failAll(source, reason: reason)
                }
            }
        }
        running = false
        kick()
    }

    private func failAll(_ code: String, reason: String) {
        queue.removeAll { job in
            guard job.lang.minimalIdentifier == code else { return false }
            states[job.key] = .failed(reason)
            return true
        }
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
