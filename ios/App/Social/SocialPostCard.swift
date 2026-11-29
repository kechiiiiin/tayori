import SwiftUI
import UIKit

/// X の見た目に寄せた色（ライト／ダークはシステムの背景・文字色に任せ、リンクだけ X の青）
enum XStyle {
    static let blue = Color(red: 0x1D / 255, green: 0x9B / 255, blue: 0xF0 / 255)
    static let avatar: CGFloat = 40
    static let mediaRadius: CGFloat = 16
}

/// 1件のカード: 左に丸いアバター、右に「名前 @handle · 経過時間」・本文（訳が既定）・翻訳の切り替え・画像・引用・数
struct SocialPostCard: View {
    let post: SocialPost
    let translator: SocialTranslator
    var now: Date = Date()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SocialAvatar(url: post.authorAvatarUrl, name: post.displayName, size: XStyle.avatar)
            VStack(alignment: .leading, spacing: 4) {
                SocialHeader(name: post.displayName, handle: post.authorHandle, postedAt: post.postedAt, now: now, compact: false)
                bodyText
                if !post.media.isEmpty {
                    SocialMediaGrid(media: post.media)
                        .padding(.top, 6)
                }
                if let q = post.quoted {
                    SocialQuotedCard(quoted: q, now: now)
                        .padding(.top, 6)
                }
                SocialMetrics(post: post)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { SocialLink.open(post.link) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("social-post-\(post.postId)")
    }

    @ViewBuilder
    private var bodyText: some View {
        let state = translator.state(for: post)
        let original = translator.showingOriginal.contains(post.translationKey)
        let shown: String = {
            if case .translated(let t) = state, !original { return t }
            return post.text
        }()
        if !shown.isEmpty {
            Text(SocialFormat.linkified(shown))
                .font(.body)
                .tint(XStyle.blue)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        TranslationToggle(state: state, original: original) { translator.toggleOriginal(post) }
    }
}

/// 本文の下の小さな切り替え: 「翻訳 · 原文を表示」／「原文 · 翻訳を表示」／訳せないときは「原文 · 理由」
private struct TranslationToggle: View {
    let state: SocialTranslator.State
    let original: Bool
    let toggle: () -> Void

    var body: some View {
        switch state {
        case .notNeeded:
            EmptyView()
        case .pending:
            label("翻訳中…", action: nil)
        case .translated:
            label(original ? "原文" : "翻訳", action: original ? "翻訳を表示" : "原文を表示")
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
struct SocialMediaGrid: View {
    let media: [SocialMedia]
    var spacing: CGFloat = 2

    var body: some View {
        let items = Array(media.prefix(4))
        Group {
            switch items.count {
            case 1:
                tile(items[0])
            case 2:
                HStack(spacing: spacing) { tile(items[0]); tile(items[1]) }
            case 3:
                HStack(spacing: spacing) {
                    tile(items[0])
                    VStack(spacing: spacing) { tile(items[1]); tile(items[2]) }
                }
            default:
                VStack(spacing: spacing) {
                    HStack(spacing: spacing) { tile(items[0]); tile(items[1]) }
                    HStack(spacing: spacing) { tile(items[2]); tile(items[3]) }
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

    private func tile(_ m: SocialMedia) -> some View {
        Color(uiColor: .secondarySystemFill)
            .overlay {
                if let u = URL(string: m.url) {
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

/// 引用元: 枠つきの小さな入れ子のカード。押すと引用元を開く
struct SocialQuotedCard: View {
    let quoted: SocialQuoted
    let now: Date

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
                SocialMediaGrid(media: m)
                    .padding(.top, 4)
            }
        }
        .padding(10)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { SocialLink.open(quoted.url.flatMap(URL.init(string:))) }
    }
}

/// 下の数（返信・リポスト・いいね・閲覧）。空（null）のものは出さない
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
        if !items.isEmpty {
            HStack(spacing: 0) {
                ForEach(items) { m in
                    HStack(spacing: 4) {
                        Image(systemName: m.icon)
                        Text(SocialFormat.count(m.value ?? 0)).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(m.label) \(SocialFormat.count(m.value ?? 0))")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}

enum SocialLink {
    /// 投稿の URL を開く。x.com のユニバーサルリンクなので X アプリがあればそちらで開く（無ければ Safari）
    @MainActor
    static func open(_ url: URL?) {
        guard let url else { return }
        UIApplication.shared.open(url)
    }
}
