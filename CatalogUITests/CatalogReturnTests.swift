import XCTest

final class CatalogReturnTests: XCTestCase {
    @MainActor
    func testPreviewKeepsScrolledCardInPlace() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITestCatalog"]
        app.launch()

        let tab = app.tabBars.buttons["壁纸库"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let first = app.buttons["wallpaper.caPlayground:fixture-180.tendies"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        let grid = app.scrollViews.firstMatch
        for pass in 1...2 {
            for _ in 1...3 { grid.swipeUp() }
            XCTAssertFalse(first.isHittable, "Must scroll past the loading placeholders")
            let center = app.frame.midY
            let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "wallpaper."))
            let visible = cards.allElementsBoundByIndex.filter {
                abs($0.frame.midY - center) < app.frame.height * 0.24 && $0.isHittable
            }
            let card = try XCTUnwrap(visible.first)
            let id = card.identifier
            let y = card.frame.midY
            card.tap()
            let detail = app.buttons["catalog.download"]
            XCTAssertTrue(detail.waitForExistence(timeout: 10))
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(detail.waitForNonExistence(timeout: 10))
            // Recheck after the simulated catalog response and zoom transition.
            Thread.sleep(forTimeInterval: 1)
            let returned = app.buttons[id]
            XCTAssertTrue(returned.isHittable, "Lost \(id) on return \(pass)")
            let after = returned.frame.midY
            print("Catalog return \(pass) | \(id) | before \(y), after \(after)")
            XCTAssertEqual(after, y, accuracy: 8, "The same card should stay in place")
        }
    }
}
