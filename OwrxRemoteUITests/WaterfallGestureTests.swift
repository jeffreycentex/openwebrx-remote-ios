import XCTest

/// Drags, taps and pinches on the waterfall in the one-column layout. Needs the
/// demo receiver: set `DEMO_RECEIVER` to its address.
@MainActor
final class WaterfallGestureTests: XCTestCase {
    private let app = XCUIApplication()
    private var waterfall: XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Waterfall' AND value CONTAINS 'MHz'")).firstMatch }
    private var range: String { waterfall.value as? String ?? "" }

    override func setUp() async throws {
        continueAfterFailure = false
        let address = ProcessInfo.processInfo.environment["DEMO_RECEIVER"] ?? ""
        try XCTSkipIf(address.isEmpty, "Needs the demo receiver.")
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "The waterfall fits without scrolling.")
        XCUIDevice.shared.hinge?.angle = 0
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-OwrxAddress", address, "-OwrxFrequency", "162.55", "-OwrxMode", "nfm", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(waterfall.waitForExistence(timeout: 30))
    }

    func testVerticalDragScrollsThePage() {
        let top = waterfall.frame.minY
        let before = range
        drag(from: CGVector(dx: 0.5, dy: 0.8), by: CGVector(dx: 0, dy: -200))
        let scrolled = waterfall.frame.minY
        XCTAssertLessThan(scrolled, top - 50)
        drag(from: CGVector(dx: 0.5, dy: 0.5), by: CGVector(dx: 0, dy: 200))
        XCTAssertGreaterThan(waterfall.frame.minY, scrolled + 50)
        XCTAssertEqual(range, before)
    }

    func testHorizontalDragPansWithoutScrolling() {
        app.buttons["Zoom in"].firstMatch.tap()
        app.buttons["Zoom in"].firstMatch.tap()
        sleep(1)
        let top = waterfall.frame.minY
        let before = range
        drag(from: CGVector(dx: 0.3, dy: 0.5), by: CGVector(dx: 150, dy: 10))
        XCTAssertNotEqual(range, before)
        XCTAssertEqual(waterfall.frame.minY, top, accuracy: 1)
        drag(from: CGVector(dx: 0.8, dy: 0.5), by: CGVector(dx: -150, dy: 0))
        // Back near the start: the picture follows the finger.
        XCTAssertEqual(low(range), low(before), accuracy: 0.05)
    }

    func testPinchZooms() {
        let before = range
        waterfall.pinch(withScale: 2, velocity: 2)
        sleep(1)
        XCTAssertNotEqual(range, before)
    }

    func testTapTunes() {
        let frequency = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Frequency '")).firstMatch
        XCTAssertTrue(frequency.waitForExistence(timeout: 5))
        let before = frequency.label
        waterfall.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3)).tap()
        sleep(1)
        XCTAssertNotEqual(frequency.label, before)
    }

    private func low(_ range: String) -> Double { Double(range.prefix { $0 != " " }) ?? .nan }

    private func drag(from start: CGVector, by offset: CGVector) {
        let point = waterfall.coordinate(withNormalizedOffset: start)
        point.press(forDuration: 0.01, thenDragTo: point.withOffset(offset), withVelocity: .default, thenHoldForDuration: 0.2)
        sleep(1)
    }
}
