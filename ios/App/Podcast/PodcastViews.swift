import SwiftUI

/// ポッドキャストのページの上のタブ: キュー（メイン・サブ…の順）→ 新着 → 番組
enum PodcastTab: Hashable {
    case queue(UUID)
    case new
    case shows
}

/// ポッドキャストのページ（下のタブバーの「ポッドキャスト」）
struct PodcastRootView: View {
    @State private var store = PodcastStore.shared
    @State private var tab: PodcastTab?
    @State private var nameEditor: QueueNameEditor?
    @State private var deletingQueue: PodcastQueue?
    @State private var showAdd = false
    /// コメントを書く回（聴き終えた直後のバーから・段階3.5）
    @State private var commentTarget: Episode?
    @State private var router = PodcastRouter.shared
    @State private var demoApplied = false
    /// 一覧の左右スワイプでの切り替え（記事のカテゴリと同じ手触り）。いまのタブの中身の横のずれ
    @State private var liveOffset: CGFloat = 0
    /// 切り替え確定の瞬間の「元の」タブ。その中身が端へ抜けるのを演じている間だけ存在する（操作はできない）
    @State private var outgoingTab: PodcastTab?
    @State private var outgoingOffset: CGFloat = 0
    @State private var contentWidth: CGFloat = 1
    @Namespace private var underlineNS

    private var selected: PodcastTab {
        if let tab {
            if case let .queue(id) = tab, store.state.book.queue(id) == nil { return store.queues.first.map { .queue($0.id) } ?? .new }
            return tab
        }
        return store.queues.first.map { .queue($0.id) } ?? .new
    }

    var body: some View {
        NavigationStack(path: $router.path) {
            VStack(spacing: 0) {
                tabBar
                Divider()
                content
            }
            // 聴き終えた直後のコメントのバー（裏で聴き終えた回も、次に開いたときにここへ出る）
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let ep = store.state.justFinished {
                    JustFinishedBar(episode: ep) { commentTarget = ep }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: store.state.justFinished?.id)
            .navigationTitle("ポッドキャスト")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showAdd = true } label: { Label("番組を足す", systemImage: "plus.magnifyingglass") }
                        Button { nameEditor = QueueNameEditor(target: nil, name: "") } label: { Label("キューを作る", systemImage: "text.badge.plus") }
                        Toggle(isOn: Binding(get: { store.allowCellular }, set: { store.setAllowCellular($0) })) {
                            Label("モバイル通信でもダウンロード", systemImage: "antenna.radiowaves.left.and.right")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("番組を足す・キューを作る")
                }
            }
            .navigationDestination(for: PodcastRoute.self) { r in
                switch r {
                case .show(let p): ShowDetailView(podcast: p)
                case .episode(let e): EpisodeDetailView(episode: e)
                }
            }
        }
        .task {
            await store.refresh()
            applyDemo()
        }
        .sheet(item: $nameEditor) { e in
            QueueNameSheet(editor: e) { name in
                if let id = e.target {
                    store.renameQueue(id, to: name)
                } else if let id = store.createQueue(name) {
                    tab = .queue(id)
                }
            }
            .presentationDetents([.height(220)])
            .presentationBackground(Color(uiColor: .systemBackground))
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack { AddPodcastView() }
                .presentationBackground(Color(uiColor: .systemBackground))
        }
        .sheet(item: $commentTarget) { ep in
            EpisodeCommentSheet(episode: ep)
                .presentationDetents([.medium, .large])
                .presentationBackground(Color(uiColor: .systemBackground))
        }
        .confirmationDialog(
            "キュー「\(deletingQueue?.name ?? "")」を消しますか？",
            isPresented: Binding(get: { deletingQueue != nil }, set: { if !$0 { deletingQueue = nil } }),
            titleVisibility: .visible
        ) {
            Button("消す（中の回はキューから外れます）", role: .destructive) {
                if let q = deletingQueue { store.deleteQueue(q.id) }
                deletingQueue = nil
            }
        }
    }

    // MARK: - 上のタブ

    private var tabBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(store.queues) { q in
                        tabButton(q.name, count: q.episodes.count, .queue(q.id))
                            .contextMenu { queueMenu(q) }
                    }
                    tabButton("新着", count: 0, .new)
                    tabButton("番組", count: 0, .shows)
                }
                .padding(.horizontal, 6)
            }
            .onChange(of: selected) { _, t in
                withAnimation(.easeOut(duration: TabSwipe.duration)) { proxy.scrollTo(t, anchor: .center) }
            }
        }
    }

    private func tabButton(_ name: String, count: Int, _ t: PodcastTab) -> some View {
        let on = selected == t
        return Button { switchTab(to: t) } label: {
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(name).font(.footnote.weight(on ? .bold : .regular))
                    if count > 0 { Text("\(count)").font(.caption2) }
                }
                .foregroundStyle(on ? Theme.accent : Color.secondary)
                TabUnderline(on: on, namespace: underlineNS)
                    .animation(.easeOut(duration: TabSwipe.duration), value: selected)
            }
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .frame(minHeight: 44, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "\(name), \(count)" : name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .id(t)
    }

    @ViewBuilder
    private func queueMenu(_ q: PodcastQueue) -> some View {
        Button { nameEditor = QueueNameEditor(target: q.id, name: q.name) } label: { Label("名前を変える", systemImage: "pencil") }
        Button { store.moveQueue(q.id, by: -1) } label: { Label("左へ", systemImage: "arrow.left") }
            .disabled(store.queues.first?.id == q.id)
        Button { store.moveQueue(q.id, by: 1) } label: { Label("右へ", systemImage: "arrow.right") }
            .disabled(store.queues.last?.id == q.id)
        if store.queues.count > 1 {
            Button(role: .destructive) { deletingQueue = q } label: { Label("消す", systemImage: "trash") }
        }
    }

    // MARK: - 中身

    /// いまのタブの中身（指に追従して横にずれる）と、切り替え中だけ端へ抜けていく元のタブの中身。
    /// 中の一覧（新着・番組・キューの余白と見出し）が横スワイプを environment の tabSwipe で知らせてくる
    private var content: some View {
        ZStack {
            page(selected)
                .id(selected)
                .offset(x: liveOffset)
            if let o = outgoingTab {
                page(o)
                    .id(o)
                    .background(Color(uiColor: .systemBackground))
                    .offset(x: outgoingOffset)
                    .allowsHitTesting(false)
                    .transition(.identity)
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { contentWidth = max(geo.size.width, 1) }
                    .onChange(of: geo.size.width) { _, w in contentWidth = max(w, 1) }
            }
        }
        .environment(\.tabSwipe, TabSwipeHandler(changed: swipeChanged, ended: swipeEnded))
    }

    // MARK: - 左右スワイプで隣のタブへ

    /// 上のタブの並び（キュー → 新着 → 番組）。tabBar と同じ順
    private var tabOrder: [PodcastTab] { store.queues.map { .queue($0.id) } + [.new, .shows] }

    /// いまのタブの隣（delta = +1 で右隣・-1 で左隣）。端では nil
    private func neighbor(_ delta: Int) -> PodcastTab? {
        let order = tabOrder
        guard let i = order.firstIndex(of: selected), order.indices.contains(i + delta) else { return nil }
        return order[i + delta]
    }

    private func swipeChanged(_ t: CGSize) {
        guard outgoingTab == nil, router.path.isEmpty else { return }
        if let o = TabSwipe.followOffset(dx: t.width, dy: t.height, canMove: { neighbor($0) != nil }) {
            liveOffset = o
        }
    }

    private func swipeEnded(_ t: CGSize) {
        guard outgoingTab == nil else { return }
        let delta = TabSwipe.delta(dx: t.width)
        if router.path.isEmpty, TabSwipe.shouldCommit(dx: t.width, dy: t.height), let next = neighbor(delta) {
            commitSwitch(to: next, delta: delta)
        } else if liveOffset != 0 {
            withAnimation(.easeOut(duration: TabSwipe.duration)) { liveOffset = 0 }
        }
    }

    /// タブを直接タップしたとき: 並びの向きに合わせて同じアニメで切り替える
    private func switchTab(to t: PodcastTab) {
        let order = tabOrder
        guard outgoingTab == nil, let from = order.firstIndex(of: selected), let to = order.firstIndex(of: t), from != to else {
            tab = t
            return
        }
        commitSwitch(to: t, delta: to > from ? 1 : -1)
    }

    /// いまの中身を端へ抜けさせ、新しいタブの中身を反対側の端から 0 へ滑り込ませる（記事の commitSwipe と同じ演じ方）
    private func commitSwitch(to t: PodcastTab, delta: Int) {
        outgoingTab = selected
        outgoingOffset = liveOffset
        let width = contentWidth
        let exitOffset: CGFloat = delta > 0 ? -width : width
        let enterOffset: CGFloat = delta > 0 ? width : -width

        var noAnimation = Transaction()
        noAnimation.disablesAnimations = true
        withTransaction(noAnimation) { liveOffset = enterOffset }

        tab = t

        withAnimation(.easeOut(duration: TabSwipe.duration)) {
            liveOffset = 0
            outgoingOffset = exitOffset
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + TabSwipe.duration) {
            outgoingTab = nil
            outgoingOffset = 0
        }
    }

    @ViewBuilder
    private func page(_ t: PodcastTab) -> some View {
        switch t {
        case .queue(let id):
            if let q = store.state.book.queue(id) {
                QueueListView(queue: q, onRename: { nameEditor = QueueNameEditor(target: q.id, name: q.name) })
            }
        case .new:
            NewEpisodesView()
        case .shows:
            ShowsView(onAdd: { showAdd = true })
        }
    }

    /// DEBUG のスクリーンショット・UI テスト用
    ///   -tayoriPodcastDemo（seed の回でキューを作る）・-tayoriPodcastPlay（最初のキューの先頭を再生）・-tayoriPodcastTab new|shows|sub・-tayoriPodcastShow <番組名>・-tayoriPodcastAdd <検索語>
    ///   -tayoriPodcastEpisode <題名の一部>（新着からその回の詳細ページを開く）・-tayoriPodcastPlayed <題名の一部>（その回を聴き終えたにする・カンマ区切りで複数）
    ///   -tayoriPodcastPosition <題名の一部>=<秒>（途中まで聴いたことにする）
    ///   -tayoriPodcastFinishedComment（聴き終えた直後のバーからコメントのシートを開く・-tayoriPodcastPlayed と一緒に）
    private func applyDemo() {
        #if DEBUG
        guard !demoApplied else { return }
        demoApplied = true
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), args.index(after: i) < args.endIndex else { return nil }
            return args[args.index(after: i)]
        }
        if args.contains("-tayoriPodcastDemo") { store.applyDemoQueues() }
        // -tayoriPodcastPlay: 最初のキューの先頭を再生する（ミニプレーヤー・全画面プレーヤーの撮影用）
        if args.contains("-tayoriPodcastPlay"), let head = store.queues.first?.episodes.first { store.play(head) }
        switch value("-tayoriPodcastTab") {
        case "new": tab = .new
        case "shows": tab = .shows
        case "sub": if store.queues.count > 1 { tab = .queue(store.queues[1].id) }
        default: break
        }
        func episode(_ part: String) -> Episode? { store.newEpisodes.first { $0.title.contains(part) } }
        if let list = value("-tayoriPodcastPlayed") {
            for part in list.split(separator: ",") { if let e = episode(String(part)) { store.markPlayed(e) } }
        }
        if let spec = value("-tayoriPodcastPosition"), let eq = spec.lastIndex(of: "="),
           let e = episode(String(spec[..<eq])), let sec = Double(spec[spec.index(after: eq)...]) {
            store.debugSetPosition(sec, for: e.id)
        }
        if let name = value("-tayoriPodcastShow"), let p = store.podcasts.first(where: { $0.title == name }) {
            tab = .shows
            router.path = [.show(p)]
        }
        if let part = value("-tayoriPodcastEpisode"), let e = episode(part) {
            router.path.append(.episode(e))
        }
        if value("-tayoriPodcastAdd") != nil || value("-tayoriPodcastAddURL") != nil { showAdd = true }
        if args.contains("-tayoriPodcastFinishedComment"), let ep = store.state.justFinished { commentTarget = ep }
        #endif
    }
}

// MARK: - キュー

struct QueueListView: View {
    @State private var store = PodcastStore.shared
    let queue: PodcastQueue
    var onRename: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            header
            if queue.episodes.isEmpty {
                List {
                    VStack(spacing: 6) {
                        Text("「\(queue.name)」は空です").font(.subheadline).foregroundStyle(.secondary)
                        Text("新着や番組の回の ＋ から入れられます").font(.footnote).foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .refreshable { await store.refresh() }
                .tabSwipeGesture()
            } else {
                // 右端の取っ手（≡）をつかんでドラッグで並べ替え（編集モードなし）・外す／別のキューへ移すは長押しメニュー。
                // 取っ手以外はどこの横スワイプでも隣のタブへ（QueueCollectionView の中で振り分け）
                QueueCollectionView(queue: queue)
            }
            if let e = store.errorMessage {
                Text(e).font(.footnote).foregroundStyle(Theme.error).padding(8)
            }
        }
    }

    private var header: some View {
        HStack {
            let total = queue.episodes.reduce(0) { a, e in a + max(0, (e.durationSec ?? 0) - Int(store.position(of: e.id) ?? 0)) }
            Text(queue.episodes.isEmpty ? " " : "\(queue.episodes.count)回 · 残り \(Duration.label(total))")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            if queue.episodes.count > 1 {
                Text("≡ をドラッグで並べ替え").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        // 見出しの帯の上の横スワイプでも隣のタブへ（行で埋まっているときの逃げ道）
        .contentShape(Rectangle())
        .tabSwipeGesture()
    }
}

// MARK: - 新着

struct NewEpisodesView: View {
    @State private var store = PodcastStore.shared

    var body: some View {
        List {
            ForEach(store.newEpisodes) { e in
                EpisodeRow(episode: e, inQueue: nil)
                    .onAppear { if EpisodePaging.nearEnd(e.id, in: store.newEpisodes) { Task { await store.loadMoreNew() } } }
            }
            if store.newNext != nil {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                    .onAppear { Task { await store.loadMoreNew() } }
            }
            if store.newEpisodes.isEmpty && !store.isLoading {
                Text(store.podcasts.isEmpty ? "番組がありません。右上の ＋ から足せます" : "回はまだありません")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                    .listRowSeparator(.hidden)
            }
            if let e = store.errorMessage {
                Text(e).font(.footnote).foregroundStyle(Theme.error).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .refreshable { await store.refresh() }
        // 行にスワイプ操作が無いので、一覧のどこでも左右スワイプで隣のタブへ
        .tabSwipeGesture()
    }
}

// MARK: - 1回の行

/// 1回: アートワーク／題名（2行）／番組 · 日付 · 長さ（途中なら残り・聴き終えたら印と薄い文字）／ダウンロードとキューの印／コメント（灰色2行）。
/// タップで詳細ページ（再生はしない）・アートワークのタップで番組の画面・右の ＋ でキューの先頭／末尾へ（長押しでも同じメニュー）。
/// キューの中の行は右端に並べ替えの取っ手が来るので ＋ を出さない（キューの操作は長押しか詳細ページ）
struct EpisodeRow: View {
    @State private var store = PodcastStore.shared
    let episode: Episode
    /// キューの中の行ならそのキュー（「外す」をメニューに出す）
    let inQueue: UUID?
    var showArtwork = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showArtwork {
                ArtworkView(url: episode.artworkURL, fallback: episode.feedTitle, size: 52)
                    .opacity(played ? 0.5 : 1)
                    .contentShape(Rectangle())
                    .onTapGesture { PodcastRouter.shared.openShow(feedId: episode.feedId) }
                    .accessibilityElement()
                    .accessibilityLabel("\(episode.feedTitle)の番組を開く")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { PodcastRouter.shared.openShow(feedId: episode.feedId) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isCurrent ? Theme.accent : played ? Color.secondary : Color.primary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if played {
                        Image(systemName: "checkmark.circle.fill").font(.caption2).foregroundStyle(Theme.readGreen)
                            .accessibilityLabel("聴き終えた")
                    }
                    Text(meta).font(.caption).foregroundStyle(played ? .tertiary : .secondary).lineLimit(1)
                    statusIcon
                }
                if let f = progressFraction {
                    ProgressView(value: f)
                        .progressViewStyle(.linear)
                        .tint(Theme.accent)
                        .frame(maxWidth: 120)
                        .accessibilityLabel("途中まで聴いた")
                }
                // コメント（段階3.5）: 記事の行と同じ控えめな灰色・2行まで
                if let c = store.comment(for: episode) {
                    Label {
                        Text(c)
                    } icon: {
                        Image(systemName: "text.bubble")
                    }
                    .labelStyle(CommentLabelStyle())
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.top, 1)
                    .accessibilityIdentifier("episodeRowComment")
                }
            }
            Spacer(minLength: 0)
            if inQueue == nil {
                AddToQueueMenu(episode: episode, inQueue: inQueue) {
                    Image(systemName: store.state.book.contains(episode.id) ? "text.badge.checkmark" : "text.badge.plus")
                        .font(.body)
                        .foregroundStyle(store.state.book.contains(episode.id) ? Theme.readGreen : Theme.accent)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("キューに入れる")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { PodcastRouter.shared.openEpisode(episode) }
        .contextMenu {
            QueueMenuItems(episode: episode, store: store)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("episodeRow")
    }

    private var isCurrent: Bool { store.nowPlaying?.id == episode.id }
    private var played: Bool { store.isPlayed(episode.id) }

    /// 途中まで聴いた回の進み具合（0〜1）。聴いていない・聴き終えた回は nil
    private var progressFraction: Double? {
        guard !played, let d = episode.durationSec, d > 0 else { return nil }
        let pos = isCurrent ? store.currentTime : (store.position(of: episode.id) ?? 0)
        guard pos > 1 else { return nil }
        return min(1, pos / Double(d))
    }

    private var meta: String {
        var parts: [String] = []
        if inQueue != nil || showArtwork { parts.append(episode.feedTitle) }
        parts.append(When.relative(episode.publishedAt ?? episode.sortAt))
        if played {
            parts.append("聴き終えた")
        } else if let pos = store.position(of: episode.id), pos > 1, let d = episode.durationSec, d > 0 {
            parts.append("残り\(Duration.label(max(0, d - Int(pos))))")
        } else if let d = episode.durationSec {
            parts.append(Duration.label(d))
        }
        if inQueue == nil, let q = store.queueName(of: episode.id) { parts.append(q) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private var statusIcon: some View {
        if isCurrent && store.isPlaying {
            Image(systemName: "waveform").font(.caption2).foregroundStyle(Theme.accent)
        }
        if store.isDownloaded(episode.id) {
            Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(Theme.readGreen)
                .accessibilityLabel("ダウンロード済み")
        } else if let p = store.progress[episode.id] {
            ProgressView(value: p).progressViewStyle(.circular).controlSize(.mini)
                .accessibilityLabel("ダウンロード中")
        }
    }
}

/// キューに入れるメニュー（どのキューの先頭／末尾へ・外す）
struct AddToQueueMenu<Label: View>: View {
    @State private var store = PodcastStore.shared
    let episode: Episode
    let inQueue: UUID?
    @ViewBuilder var label: () -> Label

    var body: some View {
        Menu {
            QueueMenuItems(episode: episode, store: store)
        } label: {
            label()
        }
    }
}

/// キューのメニューの中身（行の ＋ と長押しで共通）
struct QueueMenuItems: View {
    let episode: Episode
    let store: PodcastStore

    var body: some View {
        Button { store.play(episode) } label: { SwiftUI.Label("再生", systemImage: "play.fill") }
        ForEach(store.queues) { q in
            Section(q.name) {
                Button { store.add(episode, to: q.id, atTop: true) } label: {
                    SwiftUI.Label("\(q.name)の先頭へ", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button { store.add(episode, to: q.id, atTop: false) } label: {
                    SwiftUI.Label("\(q.name)の末尾へ", systemImage: "text.line.last.and.arrowtriangle.forward")
                }
            }
        }
        if store.state.book.contains(episode.id) {
            Button(role: .destructive) { store.remove(episode.id) } label: {
                SwiftUI.Label("キューから外す", systemImage: "minus.circle")
            }
        }
        if store.isPlayed(episode.id) {
            Button { store.markUnplayed(episode.id) } label: { SwiftUI.Label("未再生に戻す", systemImage: "arrow.uturn.backward.circle") }
        } else {
            Button { store.markPlayed(episode) } label: { SwiftUI.Label("聴き終えたにする", systemImage: "checkmark.circle") }
        }
        if let u = episode.url.flatMap(URL.init(string:)) {
            ShareLink(item: u) { SwiftUI.Label("共有", systemImage: "square.and.arrow.up") }
        }
    }
}

/// 番組のアートワーク（取れなければ頭文字）
struct ArtworkView: View {
    let url: URL?
    let fallback: String
    var size: CGFloat = 52

    var body: some View {
        FaviconView(url: url, fallback: String(fallback.trimmingCharacters(in: .whitespaces).first ?? "・"), size: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.16))
    }
}

// MARK: - キューの名前

struct QueueNameEditor: Identifiable {
    let id = UUID()
    /// nil = 新しく作る
    let target: UUID?
    var name: String
}

struct QueueNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let editor: QueueNameEditor
    let onSave: (String) -> Void
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editor.target == nil ? "キューを作る" : "キューの名前を変える").font(.headline)
            IMESafeTextField(text: $name, placeholder: "例: 通勤・寝る前", returnKey: .done, autocapitalization: .none, onSubmit: { save() })
                .frame(height: 40)
                .padding(.horizontal, 10)
                .background(Theme.chip, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Button("やめる") { dismiss() }
                Spacer()
                Button("保存") { save() }
                    .bold()
                    .disabled(QueueBook.normalize(name) == nil)
            }
        }
        .padding(20)
        .onAppear { name = editor.name }
    }

    private func save() {
        guard QueueBook.normalize(name) != nil else { return }
        onSave(name)
        dismiss()
    }
}
