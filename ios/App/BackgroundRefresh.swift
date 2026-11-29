import BackgroundTasks
import UIKit

/// アプリを開かなくても番組の新しい回をキューへ足し、ダウンロードを始める（裏起動の入り口）。
/// 1. サイレントプッシュ（Worker が番組に新しい回が入った cron で送る・AppDelegate の didReceiveRemoteNotification）
/// 2. 保険の BGAppRefreshTask（<bundle id>.refresh・裏に回るたび予約。いつ起こすかは iOS 次第）
/// どちらも PodcastStore.refresh（applyAutoAdd → reconcileDownloads）を走らせる。
/// BGAppRefreshTask では X の投稿の先読み（SocialStore.backgroundRefresh: 取得・入っている言語データで訳す・一覧を保存）も並べて走らせる。
/// 予約できる BGAppRefreshTask はアプリ全体で 1 つだけ（BGTaskScheduler.h: 2 つ目は TooManyPendingTaskRequests）なので、
/// X 用に識別子を増やさず同じ予約に相乗りし、earliestBeginDate を「1 時間後」と「次の 7:15 / 18:15 JST」（Grok が 7:00・18:00 に送る）の早い方にする。
/// ダウンロードはバックグラウンドの URLSession なので、アプリが止まっても続く。再生・画面には触らない
@MainActor
enum BackgroundRefresh {
    static let taskIdentifier = (Bundle.main.bundleIdentifier ?? "jp.kechiiiiin.tayori") + ".refresh"
    /// サイレントプッシュの持ち時間は約 30 秒。余裕を見て打ち切る
    static let pushTimeout: Swift.Duration = .seconds(25)
    /// BGAppRefreshTask も約 30 秒（expirationHandler が来たらそこで打ち切る）
    static let taskTimeout: Swift.Duration = .seconds(25)
    static let interval: TimeInterval = 3600

    /// 新着を取りに行く。completion は必ずちょうど1回（終わった・打ち切った のどちらか早い方）。
    /// 戻り値を呼ぶと打ち切る（BGTask の expirationHandler 用）
    @discardableResult
    static func run(reason: String, timeout: Swift.Duration, includeSocial: Bool = false, completion: @escaping (PodcastStore.RefreshOutcome) -> Void) -> () -> Void {
        pushLog.info("background refresh start reason=\(reason, privacy: .public)")
        // 裏起動では App.init で済んでいるはずだが、念のため（2回目以降は何もしない）
        PodcastStore.shared.configure()
        var done = false
        var timer: Task<Void, Never>?
        func finish(_ outcome: PodcastStore.RefreshOutcome, _ why: String) {
            guard !done else { return }
            done = true
            timer?.cancel()
            pushLog.info("background refresh end reason=\(reason, privacy: .public) outcome=\(String(describing: outcome), privacy: .public) by=\(why, privacy: .public)")
            completion(outcome)
        }
        let work = Task {
            if includeSocial {
                async let social = SocialStore.shared.backgroundRefresh()
                let outcome = await PodcastStore.shared.refresh()
                let applied = await social
                finish(applied && outcome == .noData ? .newData : outcome, "done")
            } else {
                finish(await PodcastStore.shared.refresh(), "done")
            }
        }
        timer = Task {
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            work.cancel()
            finish(.failed, "timeout")
        }
        return {
            work.cancel()
            finish(.failed, "expired")
        }
    }

    /// didFinishLaunching で（起動が終わる前に登録しなければならない）
    static func register() {
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: .main) { task in
            MainActor.assumeIsolated { handle(task) }
        }
        pushLog.info("bgtask register \(taskIdentifier, privacy: .public) ok=\(ok, privacy: .public)")
    }

    /// 次を予約（同じ識別子の予約は置き換わる）。シミュレータでは失敗する（BGTaskScheduler が使えない）
    static func schedule() {
        let req = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        req.earliestBeginDate = nextBeginDate(after: Date())
        do {
            try BGTaskScheduler.shared.submit(req)
            pushLog.info("bgtask scheduled earliest=\(req.earliestBeginDate?.description ?? "-", privacy: .public)")
        } catch {
            pushLog.info("bgtask submit failed \((error as NSError).code, privacy: .public)")
        }
    }

    /// X の投稿が届く時刻（JST）の少しあと。Grok が 7:00 と 18:00 に送る
    static let socialSlots: [(hour: Int, minute: Int)] = [(7, 15), (18, 15)]

    /// 次の予約の earliestBeginDate: 1 時間後（番組の新着の保険）と、次の X の時刻の早い方
    static func nextBeginDate(after now: Date) -> Date {
        min(now.addingTimeInterval(interval), nextSocialSlot(after: now))
    }

    /// now より後（1 分以上先）の、いちばん近い 7:15 / 18:15 JST
    static func nextSocialSlot(after now: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let from = now.addingTimeInterval(60)
        return socialSlots.compactMap {
            cal.nextDate(after: from, matching: DateComponents(hour: $0.hour, minute: $0.minute, second: 0), matchingPolicy: .nextTime)
        }.min() ?? now.addingTimeInterval(interval)
    }

    private static func handle(_ task: BGTask) {
        schedule() // 次を先に予約しておく
        let cancel = run(reason: "bgtask", timeout: taskTimeout, includeSocial: true) { outcome in
            task.setTaskCompleted(success: outcome != .failed)
        }
        task.expirationHandler = { DispatchQueue.main.async { cancel() } }
    }
}

extension PodcastStore.RefreshOutcome {
    var fetchResult: UIBackgroundFetchResult {
        switch self {
        case .newData: .newData
        case .noData: .noData
        case .failed: .failed
        }
    }
}
