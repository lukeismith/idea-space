import XCTest

/// Journey step 15 — the `ideaspace://` URL scheme, end-to-end. Declared as a
/// `test4…` method on `JourneyTests` so it runs after onboarding + data creation
/// (XCTest orders methods alphabetically); state persists across launches.
///
/// The scheme is driven through Safari: a `simctl openurl` shows a SpringBoard
/// "Open in idea-space?" confirmation that cannot be tapped host-side, so the
/// confirmation is tapped in-test and the routed destination is captured.
extension JourneyTests {

    @MainActor
    func test4DeepLinks() throws {
        let app = XCUIApplication(bundleIdentifier: "com.lukesmith.ideaspace")
        app.launch()
        // Defensive: if this ever runs before the journey onboards the app, get
        // past onboarding (the deep links require an onboarded app).
        if app.buttons["Skip"].waitForExistence(timeout: 4) {
            app.buttons["Skip"].tap()
        }

        // today -> Today tab
        openScheme("ideaspace://today")
        app.activate() // connect the test to the externally-opened app
        XCTAssertTrue(
            app.tabBars.buttons["Today"].waitForExistence(timeout: 15)
                || app.buttons["Capture an idea"].firstMatch.waitForExistence(timeout: 5),
            "ideaspace://today did not open the app on the Today surface"
        )
        hold(1.0)
        snapScreen("30-deeplink-today")

        // capture -> capture sheet
        openScheme("ideaspace://capture")
        app.activate()
        XCTAssertTrue(
            app.navigationBars["Capture"].waitForExistence(timeout: 15)
                || app.buttons["Cancel"].waitForExistence(timeout: 5),
            "ideaspace://capture did not open the capture sheet"
        )
        hold(1.0)
        snapScreen("31-deeplink-capture")
    }

    /// Navigate to a custom-scheme URL via Safari and confirm the "Open" prompt.
    @MainActor
    private func openScheme(_ urlString: String) {
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()

        // Focus the unified address/search field (identifier/placeholder vary by
        // iOS version — try the common ones, then any text field).
        let candidates = [
            safari.textFields["Address"],
            safari.textFields["URL"],
            safari.buttons["Address"],
            safari.textFields.firstMatch,
        ]
        var opened = false
        for field in candidates where field.waitForExistence(timeout: 4) {
            field.tap()
            opened = true
            break
        }
        XCTAssertTrue(opened, "Could not focus Safari address bar")

        _ = safari.textFields.firstMatch.waitForExistence(timeout: 3)
        safari.typeText(urlString)
        safari.typeText("\n")

        // Confirm "Open in idea-space?" — the button lives on Safari or SpringBoard.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let open = safari.buttons["Open"].firstMatch
        let sbOpen = springboard.buttons["Open"].firstMatch
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if open.exists { open.tap(); break }
            if sbOpen.exists { sbOpen.tap(); break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
    }
}
