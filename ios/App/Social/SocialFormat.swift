import Foundation
import NaturalLanguage

/// X タブの表示の決まり（経過時間・数の丸め・本文のリンク・言語の判定）。テストできるよう純粋な関数にしておく
enum SocialFormat {
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso = ISO8601DateFormatter()

    static func date(_ s: String) -> Date? { isoFrac.date(from: s) ?? iso.date(from: s) }

    /// 経過時間: 1分未満「今」・1時間未満「3分」・1日未満「2時間」・同じ年「11/28」・それより前「2025/11/28」
    static func elapsed(_ iso: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let d = date(iso) else { return "" }
        let sec = now.timeIntervalSince(d)
        if sec < 60 { return "今" }
        if sec < 3600 { return "\(Int(sec / 60))分" }
        if sec < 86400 { return "\(Int(sec / 3600))時間" }
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        let y = calendar.component(.year, from: now)
        guard let m = c.month, let day = c.day else { return "" }
        return c.year == y ? "\(m)/\(day)" : "\(c.year ?? y)/\(m)/\(day)"
    }

    /// 数の丸め（X の日本語表示に寄せて切り捨て）: 999 → "999"・1234 → "1,234"・12345 → "1.2万"・10000 → "1万"・1.23億 → "1.2億"
    static func count(_ n: Int) -> String {
        if n < 10_000 {
            let f = NumberFormatter()
            f.numberStyle = .decimal
            f.locale = Locale(identifier: "ja_JP")
            return f.string(from: NSNumber(value: n)) ?? String(n)
        }
        func unit(_ base: Int, _ name: String) -> String {
            let tenths = n / (base / 10) // 小数1桁まで切り捨て
            let whole = tenths / 10, frac = tenths % 10
            return frac == 0 ? "\(whole)\(name)" : "\(whole).\(frac)\(name)"
        }
        if n < 100_000_000 { return unit(10_000, "万") }
        return unit(100_000_000, "億")
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// X へ行くホスト（x.com・twitter.com・t.co とそのサブドメイン）。本文ではリンクにしない
    static let xHosts = ["x.com", "twitter.com", "t.co"]

    static func isXHost(_ host: String?) -> Bool {
        guard let h = host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")), !h.isEmpty else { return false }
        return xHosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    /// 本文の中の URL をリンクにする（http(s) だけ・X へ行くホストはただの文字のまま）
    static func linkified(_ text: String) -> AttributedString {
        var a = AttributedString(text)
        guard let det = linkDetector else { return a }
        let ns = text as NSString
        for m in det.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let url = m.url, url.scheme == "http" || url.scheme == "https", !isXHost(url.host),
                  let r = Range(m.range, in: text),
                  let lo = AttributedString.Index(r.lowerBound, within: a),
                  let hi = AttributedString.Index(r.upperBound, within: a) else { continue }
            a[lo..<hi].link = url
        }
        return a
    }

    /// 判定にじゃまな URL・@名前・#タグを除いた本文
    static func textForDetection(_ text: String) -> String {
        var s = text
        for pattern in [#"https?://\S+"#, #"[@＠][A-Za-z0-9_]+"#, #"[#＃]\S+"#] {
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 訳す必要のある言語。日本語・判定できない・中身が無いときは nil（訳さない）。
    /// かな（ひらがな・カタカナ）が入っていれば日本語とみなす（漢字だけの短文を中国語と取り違えないように）
    static func languageToTranslate(_ text: String) -> Locale.Language? {
        let s = textForDetection(text)
        guard s.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else { return nil }
        if s.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return nil }
        let r = NLLanguageRecognizer()
        r.processString(s)
        guard let lang = r.dominantLanguage, lang != .undetermined, lang != .japanese else { return nil }
        return Locale.Language(identifier: lang.rawValue)
    }
}
