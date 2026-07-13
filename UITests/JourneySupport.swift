import XCTest

// Shared helpers for the E2E journey suite (Wave G, updated for v2 — Idea
// Space board, human-first planning, two-phase AI). Screenshots are attached
// with .keepAlways and exported from the .xcresult bundle afterwards via
// `xcrun xcresulttool export attachments`.

extension XCTestCase {
    /// Attach a full-screen screenshot under a stable, sortable name. Captures
    /// the whole display, so out-of-process UI (photo picker, share sheet,
    /// system alerts) is included too.
    @MainActor
    func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Attach a whole-screen screenshot — works even when no single app is being
    /// tracked (e.g. after routing through Safari / SpringBoard).
    @MainActor
    func snapScreen(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// A plain wall-clock wait — used only for fixed durations (e.g. letting a
    /// few seconds of audio record). Prefer `waitForExistence` for UI settling.
    @MainActor
    func hold(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// Switch tabs by the tab-bar button label, tolerating both the classic
    /// tab bar and a plain button fallback.
    @MainActor
    func goToTab(_ app: XCUIApplication, _ name: String) {
        let tab = app.tabBars.buttons[name]
        if tab.waitForExistence(timeout: 5) {
            tab.tap()
            return
        }
        app.buttons[name].tapWhenReady()
    }

    /// The floating "+" capture control (present on every tab). The Idea Space
    /// toolbar "+" shares the same label, so first match is fine.
    @MainActor
    func captureButton(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["Capture an idea"].firstMatch
    }

    /// Idea Space board cards. Each card is a single accessibility element
    /// (children ignored, button trait) carrying `ideaspace.card`; querying
    /// descendants of any type is robust to how SwiftUI classifies it.
    @MainActor
    func boardCards(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "ideaspace.card")
    }

    /// First element carrying an accessibility identifier, regardless of type
    /// (SwiftUI toggles/fields land as different element types per context).
    @MainActor
    func anyElement(_ app: XCUIApplication, id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Best-effort keyboard dismissal: scrollable SwiftUI content dismisses
    /// interactively on a downward swipe. Callers with a surer path (e.g. the
    /// plan node editor) layer their own fallback on top.
    @MainActor
    func dismissKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.count > 0 else { return }
        app.swipeDown()
        hold(0.6)
    }

    /// Tap a segment in a segmented control (capture modality / Idea Space filter).
    @MainActor
    func tapSegment(_ app: XCUIApplication, _ label: String) {
        let inControl = app.segmentedControls.buttons[label]
        if inControl.waitForExistence(timeout: 3) {
            inControl.tap()
            return
        }
        app.buttons[label].firstMatch.tapWhenReady()
    }

    /// Dismiss any pending SpringBoard permission alert (speech recognition,
    /// notifications…) by tapping its allow/acknowledge button. Returns true if
    /// one was handled.
    @MainActor
    @discardableResult
    func handleSystemAlert(timeout: TimeInterval = 5) -> Bool {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: timeout) else { return false }
        for label in ["Allow", "OK", "Allow While Using App", "Allow Once", "Continue"] {
            let button = alert.buttons[label]
            if button.exists {
                button.tap()
                return true
            }
        }
        // Fall back to the last button (usually the affirmative action).
        let buttons = alert.buttons
        if buttons.count > 0 {
            buttons.element(boundBy: buttons.count - 1).tap()
            return true
        }
        return false
    }

    /// Tap a list cell whose text contains `text` (e.g. an inbox idea row).
    @MainActor
    @discardableResult
    func tapCellContaining(_ app: XCUIApplication, _ text: String, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS[c] %@", text)
        let cell = app.cells.containing(predicate).firstMatch
        if cell.waitForExistence(timeout: timeout) {
            cell.tap()
            return true
        }
        // Fall back to the static text itself.
        let staticText = app.staticTexts.containing(predicate).firstMatch
        if staticText.waitForExistence(timeout: 2) {
            staticText.tap()
            return true
        }
        return false
    }

    /// Swipe up until `element` is hittable (for controls low in a long form).
    @MainActor
    @discardableResult
    func scrollTo(_ app: XCUIApplication, _ element: XCUIElement, maxSwipes: Int = 8) -> Bool {
        var swipes = 0
        while !element.isHittable && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
        return element.isHittable
    }
}

extension XCUIElement {
    /// Wait, then tap — fails the test with a readable message if missing.
    @MainActor
    func tapWhenReady(timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitForExistence(timeout: timeout), "Element not found: \(self)", file: file, line: line)
        tap()
    }

    /// Tap the leading edge of a row — used to hit a check-off circle that is
    /// hidden from accessibility (the row itself is the queryable element, the
    /// toggle sits at its far left). `dy` targets the toggle's vertical position:
    /// centered rows use 0.5; top-aligned multi-line cards (Today) use ~0.3.
    @MainActor
    func tapLeftEdge(dx: CGFloat = 0.05, dy: CGFloat = 0.5) {
        coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy)).tap()
    }
}

/// Proves the harness and launch path. Resilient to prior state: after the
/// journey suite has onboarded the app, first launch shows the main tabs
/// instead of onboarding — either is a healthy launch.
final class SmokeTest: XCTestCase {
    @MainActor
    func testLaunchIsHealthy() throws {
        let app = XCUIApplication()
        app.launch()
        let onboarding = app.buttons["Continue"].waitForExistence(timeout: 15)
            || app.buttons["Skip"].waitForExistence(timeout: 2)
        let mainUI = app.buttons["Capture an idea"].firstMatch.waitForExistence(timeout: 2)
            || app.tabBars.buttons["Today"].waitForExistence(timeout: 2)
        XCTAssertTrue(onboarding || mainUI, "Expected onboarding or the main tabs on launch")
        snap(app, "smoke-launch")
    }
}
