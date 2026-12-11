import SwiftUI
import Translation

/// 下のタブバーで「ポッドキャスト」「記事」「X」を切り替える（段階3・X は段階4）。並びはポッドキャストが左で、起動したときもポッドキャスト（2026-11-24）。
/// 記事のプッシュ通知をタップしたとき（記事をアプリ内 Safari で開くとき）は記事のタブへ切り替える。
/// - 記事: iPhone（幅が狭い）は一覧ひとつ。iPad・Mac（幅が広い）は左にカテゴリとサイトのサイドバー（段階1・2 のまま）
/// - ポッドキャスト: PodcastRootView。再生中の回はタブバーの上の小さなプレーヤーに出し、押すと全画面
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var path: [Route] = []
    @State private var demoApplied = false
    @State private var sharePreview: String?
    @State private var mainTab: MainTab = .podcasts
    @State private var router = PodcastRouter.shared
    @State private var showPlayer = false
    @State private var social = SocialStore.shared

    enum Route: Hashable { case sites, settings }
    enum MainTab: Hashable { case articles, podcasts, x }

    var body: some View {
        Group {
            if !model.isConfigured {
                NavigationStack { SettingsView(firstRun: true) }
            } else {
                TabView(selection: $mainTab) {
                    Tab("ポッドキャスト", systemImage: "headphones", value: MainTab.podcasts) {
                        PodcastRootView()
                    }
                    Tab("記事", systemImage: "newspaper", value: MainTab.articles) {
                        articles
                    }
                    Tab("X", systemImage: "bubble.left.and.bubble.right", value: MainTab.x) {
                        SocialTimelineView()
                    }
                }
                .modifier(MiniPlayerAccessory(onOpen: { showPlayer = true }))
            }
        }
        .sheet(isPresented: $showPlayer) {
            FullPlayerView()
                .presentationDragIndicator(.visible)
                .presentationBackground(Color(uiColor: .systemBackground))
        }
        // アプリ内 Safari は SwiftUI の fullScreenCover ではなく UIKit の present で出す（左端スワイプで閉じられるように・SafariView.swift）
        // 全画面プレーヤー・詳細ページから番組の画面へ行くとき、ポッドキャストのタブにする
        .onChange(of: router.showTabRequest) { _, _ in
            showPlayer = false
            mainTab = .podcasts
        }
        .onChange(of: model.presented?.id) { _, id in
            guard id != nil, let item = model.presented else { return }
            // 記事（通知のタップを含む）を開くときは記事のタブへ（戻ったら「さっき開いた」のバーが見えるように）
            mainTab = .articles
            guard let url = item.link else {
                model.presented = nil
                return
            }
            SafariPresenter.present(url: url) {
                model.presented = nil
                model.returned(from: item)
            }
        }
        .sheet(item: Binding(get: { model.commentTarget }, set: { model.commentTarget = $0 })) { item in
            CommentSheet(item: item, initial: model.commentDraft ?? item.comment ?? "")
                .presentationDetents([.medium, .large])
                .presentationBackground(Color(uiColor: .systemBackground))
        }
        .sheet(isPresented: Binding(get: { sharePreview != nil }, set: { if !$0 { sharePreview = nil } })) {
            ShareView(url: sharePreview) { sharePreview = nil }
                .presentationDetents([.medium])
                .presentationBackground(Color(uiColor: .systemBackground))
        }
        // X の訳のセッション。タブの外側（常にある場所）に付け、起動時・前面に戻ったときの先読みで X タブを開く前に訳しておく。
        // 言語データのダウンロードの確認はシステムがこの上に出す（Translation の正規の流れ）
        .translationTask(social.translator.configuration) { session in
            await social.translator.run(session)
        }
        .task {
            // X の先読み（取得 → 訳す → 一覧へ・保存）。ポッドキャストのタブのままでも裏で進める
            if model.isConfigured { Task { await social.refreshIfStale(reason: "launch") } }
            await model.reload()
            await applyDemo()
            // 通知: 許可を求めて端末を登録し、起動前にタップされた通知の記事があれば開く（Push.swift）
            await PushManager.shared.attach(model)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.reload() }
                // 番組の新着を、番組ごとの自動追加の設定に従ってキューへ（ポッドキャストのページを開いていなくても）
                Task { await PodcastStore.shared.refresh() }
                // 設定アプリで通知の許可が変わっていたら、お知らせを受け取るか（alerts）を登録し直す
                Task { await PushManager.shared.resync() }
                // X: 前回の取得から数分たっていれば先読み（起動直後の .active は launch と重なるので同じ読み込みを待つだけ）
                if model.isConfigured { Task { await social.refreshIfStale(reason: "active") } }
            }
        }
    }

    /// 記事のページ（段階1・2 の画面そのまま）
    @ViewBuilder
    private var articles: some View {
        if sizeClass == .regular {
            NavigationSplitView {
                SidebarView()
            } detail: {
                NavigationStack { ItemListView(showCategoryBar: false) }
            }
        } else {
            NavigationStack(path: $path) {
                ItemListView(showCategoryBar: true)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { path.append(.sites) } label: {
                                Image(systemName: "line.3.horizontal")
                            }
                            .accessibilityLabel("サイト")
                        }
                    }
                    .navigationDestination(for: Route.self) { r in
                        switch r {
                        case .sites: SitesView(onPickFeed: { _ in path.removeAll() })
                        case .settings: SettingsView(firstRun: false)
                        }
                    }
            }
        }
    }

    /// DEBUG のスクリーンショット用: 起動引数で画面の状態を作る
    ///   -tayoriTab unread|commented|all  -tayoriScreen sites  -tayoriDemo opened|comment|safari|listcomment  -tayoriSharePreview <URL>
    ///   -tayoriMainTab podcasts|articles|x（下のタブ・既定はポッドキャスト）
    ///   -tayoriSocialDemo（X タブにサーバーなしのデモ投稿・SocialStore）・-tayoriSocialOriginal（デモで原文を表示）・-tayoriSocialSlowTranslate（デモの英1・中3の訳に30秒）・-tayoriSocialDemoRefresh（デモで更新を1回走らせる）・-tayoriSocialDemoKeep（デモの一覧と訳を tmp に覚えて次の起動で読み戻す）・-tayoriSocialViewer（画像ビューアを開く）・-tayoriSocialDark（X をダークで）・-tayoriPlayer open（全画面プレーヤーを開く）
    private func applyDemo() async {
        #if DEBUG
        guard !demoApplied else { return }
        demoApplied = true
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), args.index(after: i) < args.endIndex else { return nil }
            return args[args.index(after: i)]
        }
        if value("-tayoriMainTab") == "podcasts" { mainTab = .podcasts }
        if value("-tayoriMainTab") == "articles" { mainTab = .articles }
        if value("-tayoriMainTab") == "x" { mainTab = .x }
        // 起動直後は scenePhase の読み直しと重なるので、一覧が埋まるまで待つ（最大 5 秒）
        for _ in 0..<50 where model.items.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        if let f = value("-tayoriDebugPlayFile") {
            PodcastStore.shared.debugPlayFile(f, speed: Double(value("-tayoriDebugSpeed") ?? "") ?? 1.0)
        }
        if value("-tayoriPlayer") == "open" {
            // 再生の始まり（ポッドキャストのページの読み込み後）を最大 15 秒待つ
            for _ in 0..<150 where PodcastStore.shared.nowPlaying == nil { try? await Task.sleep(for: .milliseconds(100)) }
            showPlayer = true
        }
        if let t = value("-tayoriTab"), let s = ItemState(rawValue: t), s != model.state {
            model.select(state: s)
        }
        if value("-tayoriScreen") == "sites", sizeClass != .regular { path = [.sites] }
        if let u = value("-tayoriSharePreview") { sharePreview = u }
        if let d = value("-tayoriDemo"), let first = model.items.first {
            if d == "safari" { model.presented = first; return }
            if d == "listcomment" { model.commentDraft = nil; model.commentTarget = first; return }
            model.lastOpened = first
            if d == "comment" {
                model.commentDraft = "二つ目の問い（「先週から何が変わった？」）は来週のチームの 1on1 で試す。"
                model.commentTarget = first
            }
        }
        #endif
    }
}

/// タブバーの上の小さなプレーヤー（iOS 26.1 からは再生中の回があるときだけ出す）
private struct MiniPlayerAccessory: ViewModifier {
    @State private var store = PodcastStore.shared
    var onOpen: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: store.nowPlaying != nil) { MiniPlayer(onOpen: onOpen) }
        } else {
            content.tabViewBottomAccessory { MiniPlayer(onOpen: onOpen) }
        }
    }
}
