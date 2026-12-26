import XCTest

/// Takes the App Store and README screenshots. Run it with
/// `tools/screenshots.sh`, which starts the demo receiver first.
@MainActor
final class ScreenshotTests: XCTestCase {
    private let app = XCUIApplication()
    private var prefix = ""

    override func setUp() async throws {
        continueAfterFailure = false
        let address = ProcessInfo.processInfo.environment["DEMO_RECEIVER"] ?? ""
        try XCTSkipIf(address.isEmpty, "Run tools/screenshots.sh, which starts the demo receiver.")
    }

    func testMainDisplay() throws {
        if let hinge = XCUIDevice.shared.hinge {
            hinge.angle = .pi
            prefix = "inner-"
        }
        // The split layout reads best side by side. The iPhone Duo opens like a
        // book, so its inner display is landscape when the phone is upright.
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let isLarge = XCUIDevice.shared.hinge != nil || isPad
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        try takeAll(isCompact: !isLarge)
    }

    func testCoverDisplay() throws {
        guard let hinge = XCUIDevice.shared.hinge else { throw XCTSkip("No cover display.") }
        XCUIDevice.shared.orientation = .portrait
        hinge.angle = 0
        prefix = "cover-"
        try takeAll(isCompact: true)
        hinge.angle = .pi
    }

    // MARK: Screens

    private func takeAll(isCompact: Bool) throws {
        launch(mhz: "162.55", mode: "nfm", theme: "dark")
        capture("01-listen", after: 12)

        launch(mhz: "98.5", mode: "hdr", theme: "dark")
        choose("Digital", isCompact: isCompact)
        show(app.staticTexts["Signals at Dusk"].firstMatch, isCompact: isCompact)
        capture("02-hd-radio", after: 11)

        launch(mhz: "444.1", mode: "dmr", theme: "dark")
        choose("Digital", isCompact: isCompact)
        show(app.staticTexts["Q5JKL"].firstMatch, isCompact: isCompact)
        capture("03-digital-voice", after: 9)

        launch(mhz: "131.55", mode: "am", theme: "dark")
        choose("Packets", isCompact: isCompact)
        select("ACARS")
        tap(app.buttons["ACARS on 131.550 megahertz"])
        show(text(containing: "N0246X"), isCompact: isCompact)
        capture("04-aircraft", after: 9)

        launch(mhz: "906.875", mode: "nfm", theme: "dark")
        choose("Packets", isCompact: isCompact)
        select("Meshtastic")
        tap(app.buttons["Meshtastic on 906.875 megahertz"])
        show(text(containing: "Base Camp"), isCompact: isCompact)
        capture("05-mesh", after: 9)

        launch(mhz: "443.4", mode: "nfm", theme: "light")
        choose("DSP", isCompact: isCompact)
        for name in ["Noise reduction", "Bandpass", "Notch"] {
            let toggle = app.switches[name].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            if toggle.value as? String == "0" { toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap() }
        }
        if isCompact { scrollDown() }
        capture("06-filters", after: 8)
    }

    // MARK: Helpers

    /// Starts from default settings, whatever an earlier run saved: launch
    /// arguments take precedence over stored defaults.
    private func launch(mhz: String, mode: String, theme: String) {
        app.terminate()
        let settings = Data(#"{"themeID":"\#(theme)"}"#.utf8).map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["-settings", "<\(settings)>",
                               "-OwrxAddress", ProcessInfo.processInfo.environment["DEMO_RECEIVER"] ?? "",
                               "-OwrxFrequency", mhz, "-OwrxMode", mode, "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: 20))
    }

    private func choose(_ tab: String, isCompact: Bool) {
        // In one column the tabs are below the waterfall.
        if isCompact { scrollDown() }
        select(tab)
        if isCompact { scrollDown() }
    }

    private func select(_ segment: String) {
        let button = app.segmentedControls.buttons[segment].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(segment) is missing")
        for _ in 0..<5 where !button.isSelected {
            button.tap()
            sleep(1)
        }
        XCTAssertTrue(button.isSelected, "\(segment) isn't selected")
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) is missing")
        element.tap()
    }

    /// Starts above or below the waterfall, so it can't pan it.
    private func scrollDown() {
        let title = app.staticTexts["Waterfall"].firstMatch
        let isWaterfallLow = title.exists && title.frame.minY > app.frame.height / 2
        let start = isWaterfallLow ? 0.45 : 0.97
        func point(_ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)) }
        point(start).press(forDuration: 0.01, thenDragTo: point(start - 0.4), withVelocity: .fast, thenHoldForDuration: 0.1)
        sleep(1) // a tap while it moves only stops it
    }

    /// Waits for `element`. In one column it may be below the screen, where
    /// rows don't exist yet, so this scrolls to the end.
    private func show(_ element: XCUIElement, isCompact: Bool) {
        for _ in 0..<20 where !element.exists {
            if isCompact { scrollDown() }
            _ = element.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(element.exists, "\(element) is missing")
        if isCompact { scrollDown() }
    }

    private func text(containing part: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    /// Waits so that the waterfall fills the picture.
    private func capture(_ name: String, after seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
        // Redrawn, because landscape screenshots are portrait pixels with a
        // rotation tag.
        let image = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
        let attachment = XCTAttachment(image: upright, quality: .original)
        attachment.name = prefix + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
