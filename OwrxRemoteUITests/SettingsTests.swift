import XCTest

/// Settings has the privacy link, and the magic key under Advanced at the bottom.
/// Set `DEMO_RECEIVER` to run it with the other UI tests; it doesn't connect.
@MainActor
final class SettingsTests: XCTestCase {
    func testPrivacyLinkAndMagicKeyAtTheBottom() throws {
        continueAfterFailure = false
        try XCTSkipIf((ProcessInfo.processInfo.environment["DEMO_RECEIVER"] ?? "").isEmpty, "Run with the demo receiver.")
        let app = XCUIApplication()
        app.launch()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))

        let key = app.secureTextFields["Magic key (optional)"]
        for _ in 0..<6 where !(key.exists && key.isHittable) { app.swipeUp() }
        XCTAssertTrue(key.isHittable)
        let link = app.descendants(matching: .any)["Privacy policy and support"].firstMatch
        XCTAssertTrue(link.exists)
        XCTAssertLessThan(link.frame.maxY, key.frame.minY)

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "settings"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
