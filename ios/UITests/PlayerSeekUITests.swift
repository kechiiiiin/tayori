import XCTest

/// 全画面プレーヤーのシークバー: 動かした位置から再生が続く（手元の音声ファイルを使う・Worker 不要）
///   TAYORI_SEEK_FILE=/path/to/long.mp3 make uitest TEST_ARGS=-only-testing:TayoriUITests/PlayerSeekUITests
final class PlayerSeekUITests: XCTestCase {
    func testScrubberSeeksAndKeepsPosition() throws {
        let path = ProcessInfo.processInfo.environment["TAYORI_SEEK_FILE"] ?? "/tmp/tayori-seek-test.mp3"
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("音声ファイルが無い: \(path)") }
        let app = XCUIApplication()
        app.launchArguments = ["-tayoriPodcastReset", "-tayoriMainTab", "podcasts",
                               "-tayoriDebugPlayFile", path, "-tayoriDebugSpeed", "1.6", "-tayoriPlayer", "open"]
        app.launch()
        let slider = app.sliders["再生位置"]
        XCTAssertTrue(slider.waitForExistence(timeout: 30), "全画面プレーヤーが出ない")
        Thread.sleep(forTimeInterval: 3) // 再生が始まるのを待つ
        XCTAssertLessThan(fraction(slider), 0.1, "最初から先に進んでいる")
        // 実際の指の操作: 左寄りのつまみから 70% の位置までドラッグ
        let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        let end = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        start.press(forDuration: 0.3, thenDragTo: end)
        // 離した直後・2秒後・5秒後も 70% 付近（元の位置へ戻らない・進み続ける）
        for wait in [0.3, 2.0, 3.0] {
            Thread.sleep(forTimeInterval: wait)
            let f = fraction(slider)
            XCTAssertGreaterThan(f, 0.6, "シーク後の位置が戻った: \(f)")
        }
        let a = fraction(slider)
        Thread.sleep(forTimeInterval: 4)
        XCTAssertGreaterThan(fraction(slider), a, "シーク後に再生が進まない")
    }

    private func fraction(_ s: XCUIElement) -> Double {
        // Slider の value は範囲の中の値そのもの（0...900 秒）。全体に対する割合へ直す
        let v = Double((s.value as? String) ?? "0") ?? 0
        return v / 900
    }
}
