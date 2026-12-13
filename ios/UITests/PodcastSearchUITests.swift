import XCTest

/// 「番組を足す」の名前で探す: キーボードの検索キーで結果の行が出る（Worker・ネット不要。-tayoriPodcastSearchStub）
///   make uitest TEST_ARGS=-only-testing:TayoriUITests/PodcastSearchUITests
/// 2026-12: IMESafeTextField の後置クロージャが onEndEditing に結び付き、検索キーで何も起きなかった回帰を防ぐ
final class PodcastSearchUITests: XCTestCase {
    func testSearchKeyShowsResults() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-tayoriPodcastReset", "-tayoriMainTab", "podcasts",
                               "-tayoriPodcastAddURL", "", "-tayoriPodcastSearchStub"]
        app.launch()
        let field = app.textFields["番組の名前で探す"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "検索欄が出ない")
        field.tap()
        field.typeText("astronomy\n")
        // フォーカスを外さずに（検索キーだけで）結果の行が出る
        let row = app.staticTexts["astronomyラジオ 1"]
        let ok = row.waitForExistence(timeout: 5)
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "search-results"; a.lifetime = .keepAlways; add(a)
        XCTAssertTrue(ok, "検索キーで結果が出ない")
        XCTAssertEqual(app.buttons.matching(identifier: "追加").count, 2)
    }
}
