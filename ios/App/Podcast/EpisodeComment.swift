import SwiftUI

// 段階3.5: エピソードのコメント。入口は「聴き終えた直後のバー」と「全画面プレーヤー」の2つだけ（詳細ページ・長押しは作らない）

/// 回のコメント（自分だけのメモ）。空にして保存すると消える。
/// 複数行の欄なので Return は改行（送信に使わない）。IME の確定の Return で送ってしまうことはない（記事の CommentSheet と同じ作り）
struct EpisodeCommentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = PodcastStore.shared
    let episode: Episode
    @State private var text: String
    @State private var saving = false
    @FocusState private var focused: Bool

    init(episode: Episode) {
        self.episode = episode
        _text = State(initialValue: PodcastStore.shared.comment(for: episode) ?? "")
    }

    private var sendsToRururu: Bool {
        store.podcasts.first { $0.id == episode.feedId }?.sendsToRururu ?? false
    }

    private var hadComment: Bool { store.comment(for: episode) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("コメント").font(.headline).padding(.bottom, 4)
            Text("\(episode.title) · \(episode.feedTitle)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.bottom, 10)
            TextEditor(text: $text)
                .font(.subheadline)
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 110, maxHeight: 180)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(uiColor: .separator), lineWidth: 1))
                .accessibilityIdentifier("episodeCommentEditor")
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
                .padding(.bottom, 12)
            Button { save() } label: {
                Text(isEmpty && hadComment ? "コメントを消す" : "保存")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(.white)
                    .background(Theme.accent.opacity(isEmpty && !hadComment ? 0.5 : 1), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(saving || (isEmpty && !hadComment))
            .accessibilityIdentifier("episodeCommentSave")
            if let e = store.commentError, !saving {
                Text(e).font(.caption).foregroundStyle(Theme.error).padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .onAppear { store.commentError = nil }
    }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var note: String {
        if sendsToRururu {
            return "この番組は rururu に送る設定です。聴き終えた回は、送るときにこのコメントを paw のメモに載せます（rururu では公開）。空にして保存すると消えます。"
        }
        return "自分だけのメモです。rururu には送りません。空にして保存すると消えます。"
    }

    private func save() {
        saving = true
        Task {
            let ok = await store.saveComment(episode, text: text)
            saving = false
            if ok { dismiss() }
        }
    }
}

/// 聴き終えた直後に画面の下に出るバー（記事の「さっき開いた」のバーと同じ形）。
/// 次の回へ自動で進んでも、聴き終えた回を指したまま。✕ かコメントの保存で消える
struct JustFinishedBar: View {
    @State private var store = PodcastStore.shared
    let episode: Episode
    var onComment: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.readGreen)
                Text("聴き終えた: \(episode.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Button { store.dismissJustFinished() } label: {
                    Image(systemName: "xmark").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("バーを閉じる")
                .accessibilityIdentifier("justFinishedClose")
            }
            Button(action: onComment) {
                Text(store.comment(for: episode) == nil ? "コメント" : "コメントを直す")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(.primary)
                    .background(Theme.chip, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("justFinishedComment")
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("justFinishedBar")
    }
}
