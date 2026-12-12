import SwiftUI
import UIKit

/// X の見た目に寄せた色（ライト／ダークはシステムの背景・文字色に任せ、リンクだけ X の青）
enum XStyle {
    static let blue = Color(red: 0x1D / 255, green: 0x9B / 255, blue: 0xF0 / 255)
    static let avatar: CGFloat = 40
    static let mediaRadius: CGFloat = 16
}

/// 1件のカード: 左に丸いアバター、右に「名前 @handle · 経過時間」・本文（訳が既定）・翻訳の切り替え・画像・引用・数。
/// X へは行かない: カード・引用を押しても何もしない（押した見た目も出さない）。画像はアプリ内の全画面ビューア（onOpenMedia）、
/// 本文のリンクは全部 Safari アプリで開く（SocialTimelineView の openURL）
struct SocialPostCard: View {
    let post: SocialPost
    let translator: SocialTranslator
    var now: Date = Date()
    /// 画像を押した: (その投稿・引用の media, 押した位置)
    var onOpenMedia: ([SocialMedia], Int) -> Void = { _, _ in }
    /// タグのチップを押した（そのタグで絞り込む）
    var onTag: (String) -> Void = { _ in }
    /// 評価を押した（"up"／"down"・同じものをもう一度で解除はストア側）
    var onRate: (String) -> Void = { _ in }
    /// メモを確定した（Return かフォーカスが外れたとき）
    var onNote: (String) -> Void = { _ in }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SocialAvatar(url: post.authorAvatarUrl, name: post.displayName, size: XStyle.avatar)
            VStack(alignment: .leading, spacing: 4) {
                SocialHeader(name: post.displayName, handle: post.authorHandle, postedAt: post.postedAt, now: now, compact: false)
                bodyText
                if !post.media.isEmpty {
                    SocialMediaGrid(media: post.media) { onOpenMedia(post.media, $0) }
                        .padding(.top, 6)
                }
                if let q = post.quoted {
                    SocialQuotedCard(quoted: q, now: now, onOpenMedia: onOpenMedia)
                        .padding(.top, 6)
                }
                SocialMetrics(post: post)
                    .padding(.top, 8)
                // 帯: 細い区切り線の下に 左=記事の印・タグ・拾った理由／右=👍👎。タグも理由も無くても評価は常に要るので出す
                Divider().padding(.top, 8)
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        SocialKindAndTags(kind: post.kind, tags: post.tags, onTag: onTag)
                        if let reason = post.pickReason, !reason.isEmpty {
                            Label {
                                Text(reason)
                                    .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: "lightbulb")
                            }
                            .labelStyle(TopAlignedLabelStyle())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("social-pick-reason")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    SocialRatingButtons(rating: post.rating, onRate: onRate)
                }
                .padding(.top, 2)
                if post.rating != nil {
                    SocialNoteField(note: post.note ?? "", onCommit: onNote)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("social-post-\(post.postId)")
    }

    @ViewBuilder
    private var bodyText: some View {
        let state = translator.state(for: post)
        let original = translator.showingOriginal.contains(post.translationKey)
        if state == .pending {
            // 訳を待っている: 原文は出さず、本文の位置に淡い伏せ字（文字は読めない）
            SocialPendingText(length: post.text.count)
        } else {
            let shown: String = {
                if case .translated(let t) = state, !original { return t }
                return post.text
            }()
            if !shown.isEmpty {
                Text(SocialFormat.linkified(shown))
                    .font(.subheadline)
                    .tint(XStyle.blue)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        TranslationToggle(state: state, original: original, fromGrok: post.textJa?.isEmpty == false) { translator.toggleOriginal(post) }
    }
}

/// 訳を待っている本文の代わり: 原文の長さに合わせた行数の淡い帯（原文の文字は使わない）
struct SocialPendingText: View {
    let length: Int

    var body: some View {
        let lines = max(1, min(4, Int((Double(length) / 60).rounded(.up))))
        VStack(alignment: .leading, spacing: 7) {
            ForEach(0..<lines, id: \.self) { i in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemFill))
                    .frame(height: 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, i == lines - 1 && lines > 1 ? 80 : 0)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("翻訳中")
        .accessibilityIdentifier("social-pending-text")
    }
}

/// 本文の下の小さな切り替え: 「翻訳 · 原文を表示」／「原文 · 翻訳を表示」／訳せないときは「原文 · 理由」
private struct TranslationToggle: View {
    let state: SocialTranslator.State
    let original: Bool
    /// Grok Bot が付けた訳（text_ja）か、端末内の翻訳か
    var fromGrok = false
    let toggle: () -> Void

    var body: some View {
        switch state {
        case .notNeeded:
            EmptyView()
        case .pending:
            label("翻訳中…", action: nil)
        case .translated:
            label(original ? "原文" : (fromGrok ? "Grok の訳" : "翻訳"), action: original ? "翻訳を表示" : "原文を表示")
        case .failed(let reason):
            label("原文 · \(reason)", action: nil)
        }
    }

    private func label(_ text: String, action: String?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "character.bubble")
            Text(text)
            if let action {
                Text("·")
                Button(action, action: toggle)
                    .buttonStyle(.plain)
                    .foregroundStyle(XStyle.blue)
                    .accessibilityIdentifier("social-translation-toggle")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.top, 2)
    }
}

/// ヘッダの下: 記事なら小さな「記事」の印、タグは小さなチップ（押すとそのタグで絞り込む）
struct SocialKindAndTags: View {
    let kind: String?
    let tags: [String]
    var onTag: (String) -> Void = { _ in }

    var body: some View {
        if kind == "article" || !tags.isEmpty {
            FlowLayout(spacing: 5) {
                if kind == "article" {
                    Label("記事", systemImage: "doc.text")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .foregroundStyle(Theme.memoInk)
                        .background(Theme.accentSoft, in: Capsule())
                        .accessibilityIdentifier("social-kind-article")
                }
                ForEach(tags, id: \.self) { t in
                    Button { onTag(t) } label: {
                        Text("#\(t)")
                            .font(.caption2)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .foregroundStyle(.secondary)
                            .background(Theme.chip, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("social-tag-\(t)")
                }
            }
            .padding(.vertical, 1)
        }
    }
}

/// 帯の右端の 👍／👎（SF Symbols）。押すと塗りつぶし・同じものをもう一度で解除
struct SocialRatingButtons: View {
    let rating: String?
    let onRate: (String) -> Void

    var body: some View {
        HStack(spacing: 4) {
            button("up", filled: "hand.thumbsup.fill", plain: "hand.thumbsup", label: "良い")
            button("down", filled: "hand.thumbsdown.fill", plain: "hand.thumbsdown", label: "不要")
        }
    }

    private func button(_ value: String, filled: String, plain: String, label: String) -> some View {
        let on = rating == value
        return Button { onRate(value) } label: {
            Image(systemName: on ? filled : plain)
                .font(.system(size: 16))
                .foregroundStyle(on ? Theme.accent : Color.secondary)
                .frame(width: 32, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "\(label)（押すと解除）" : label)
        .accessibilityIdentifier("social-rate-\(value)")
    }
}

/// 評価の下のメモ（任意・200字まで）。Return かフォーカスが外れたときに送る。日本語入力の確定の Return では送らない
struct SocialNoteField: View {
    let note: String
    let onCommit: (String) -> Void
    @State private var text: String

    init(note: String, onCommit: @escaping (String) -> Void) {
        self.note = note
        self.onCommit = onCommit
        _text = State(initialValue: note)
    }

    var body: some View {
        IMESafeTextField(text: $text, placeholder: "メモ（任意）", returnKey: .done,
                         font: .preferredFont(forTextStyle: .footnote),
                         onSubmit: {
                             UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                             onCommit(text)
                         },
                         onEndEditing: { onCommit(text) })
            .frame(height: 30)
            .padding(.horizontal, 10)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onChange(of: note) { _, new in if new != text { text = new } }
            .accessibilityIdentifier("social-note")
    }
}

struct SocialHeader: View {
    let name: String
    let handle: String
    let postedAt: String
    let now: Date
    let compact: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(name)
                .fontWeight(.bold)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .layoutPriority(1)
            Text("@\(handle)")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Text("·").foregroundStyle(.secondary)
            Text(SocialFormat.elapsed(postedAt, now: now))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .font(compact ? .subheadline : .body)
    }
}

/// 丸いアバター（無い・読めないときは頭文字）
struct SocialAvatar: View {
    let url: String?
    let name: String
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color(uiColor: .tertiarySystemFill))
            Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.secondary)
            if let u = url.flatMap(URL.init(string:)) {
                AsyncImage(url: u) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// 画像 1〜4 枚を角丸の格子に（5 枚目以降は出さない）。動画・GIF はサムネイルに再生印
/// 画像・動画を押すと onTap(位置)（アプリ内の全画面ビューア・動画はそこで再生。X へは行かない）
struct SocialMediaGrid: View {
    let media: [SocialMedia]
    var spacing: CGFloat = 2
    var onTap: (Int) -> Void = { _ in }

    var body: some View {
        let items = Array(media.prefix(4))
        Group {
            switch items.count {
            case 1:
                tile(items, 0)
            case 2:
                HStack(spacing: spacing) { tile(items, 0); tile(items, 1) }
            case 3:
                HStack(spacing: spacing) {
                    tile(items, 0)
                    VStack(spacing: spacing) { tile(items, 1); tile(items, 2) }
                }
            default:
                VStack(spacing: spacing) {
                    HStack(spacing: spacing) { tile(items, 0); tile(items, 1) }
                    HStack(spacing: spacing) { tile(items, 2); tile(items, 3) }
                }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: XStyle.mediaRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: XStyle.mediaRadius, style: .continuous)
                .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private func tile(_ items: [SocialMedia], _ i: Int) -> some View {
        let m = items[i]
        tileBody(m)
            .contentShape(Rectangle())
            .onTapGesture { onTap(i) }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(m.isVideo ? "動画を再生" : "画像を大きく表示")
            .accessibilityIdentifier("social-media-\(i)")
    }

    private func tileBody(_ m: SocialMedia) -> some View {
        Color(uiColor: .secondarySystemFill)
            .overlay {
                if m.isVideo {
                    SocialVideoThumb(media: m)
                } else if let u = URL(string: m.url) {
                    AsyncImage(url: u) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if phase.error != nil {
                            Image(systemName: m.isVideo ? "film" : "photo")
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .overlay {
                if m.isVideo {
                    Image(systemName: "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(XStyle.blue, in: Circle())
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .accessibilityLabel("動画")
                }
            }
            .clipped()
    }
}

/// 引用元: 枠つきの小さな入れ子のカード。押しても何もしない（X へ行かない）。画像だけアプリ内のビューア
struct SocialQuotedCard: View {
    let quoted: SocialQuoted
    let now: Date
    var onOpenMedia: ([SocialMedia], Int) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                SocialAvatar(url: quoted.authorAvatarUrl, name: quoted.authorName ?? quoted.authorHandle ?? "?", size: 20)
                SocialHeader(name: quoted.authorName ?? quoted.authorHandle ?? "", handle: quoted.authorHandle ?? "",
                             postedAt: quoted.postedAt ?? "", now: now, compact: true)
            }
            if let t = quoted.text, !t.isEmpty {
                Text(SocialFormat.linkified(t))
                    .font(.subheadline)
                    .tint(XStyle.blue)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let m = quoted.media, !m.isEmpty {
                SocialMediaGrid(media: m) { onOpenMedia(m, $0) }
                    .padding(.top, 4)
            }
        }
        .padding(10)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
        }
    }
}

/// 下の数（返信・リポスト・いいね・閲覧）を横幅いっぱいに等間隔（X と同じ）、右端に共有。空（null）の数は出さない
struct SocialMetrics: View {
    let post: SocialPost

    private struct Metric: Identifiable {
        let icon: String
        let value: Int?
        let label: String
        var id: String { icon }
    }

    var body: some View {
        let items = [
            Metric(icon: "bubble.left", value: post.replyCount, label: "返信"),
            Metric(icon: "arrow.2.squarepath", value: post.repostCount, label: "リポスト"),
            Metric(icon: "heart", value: post.likeCount, label: "いいね"),
            Metric(icon: "chart.bar.xaxis", value: post.viewCount, label: "閲覧"),
        ].filter { $0.value != nil }
        let shareURL = URL(string: post.url)
        if !items.isEmpty || shareURL != nil {
            // 幅が足りなければ文字を詰め、それでも足りなければ末尾（閲覧）を外す。数字は切らない
            ViewThatFits(in: .horizontal) {
                row(items, font: .footnote, shareURL: shareURL)
                row(items, font: .caption, shareURL: shareURL)
                row(Array(items.prefix(3)), font: .caption, shareURL: shareURL)
            }
        }
    }

    private func row(_ items: [Metric], font: Font, shareURL: URL?) -> some View {
        HStack(spacing: 0) {
            ForEach(items) { m in
                HStack(spacing: 3) {
                    Image(systemName: m.icon)
                    Text(SocialFormat.count(m.value ?? 0)).monospacedDigit()
                }
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(m.label) \(SocialFormat.count(m.value ?? 0))")
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let shareURL {
                ShareLink(item: shareURL) {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 28, height: 24, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("共有")
                .accessibilityIdentifier("social-share")
            }
        }
        .font(font)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// 動画のサムネイル: thumbnailUrl があればそれ・無ければ mp4 から作ったコマ（作る間は暗い枠）。自動再生しない
private struct SocialVideoThumb: View {
    let media: SocialMedia
    @State private var frame: UIImage?

    var body: some View {
        ZStack {
            Color(white: 0.12)
            if let t = media.thumbnailUrl.flatMap(URL.init(string:)) {
                AsyncImage(url: t) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            } else if let frame {
                Image(uiImage: frame).resizable().scaledToFill()
            }
        }
        .task(id: media.url) {
            guard media.thumbnailUrl == nil, let u = URL(string: media.url) else { return }
            frame = SocialVideoThumbnails.shared.cached(for: u)
            if frame == nil { frame = await SocialVideoThumbnails.shared.image(for: u) }
        }
    }
}


/// アイコンを1行目の先頭にそろえ、本文は折り返して全文出すラベル
private struct TopAlignedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}
