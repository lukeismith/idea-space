import XCTest

// Shared helpers for the E2E journey suite (Wave G). Screenshots are attached
// with .keepAlways and exported from the .xcresult bundle afterwards via
// `xcrun xcresulttool export attachments`.

extension XCTestCase {
    /// Attach a full-screen screenshot under a stable, sortable name.
    func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension XCUIElement {
    /// Wait, then tap — fails the test with a readable message if missing.
    func tapWhenReady(timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitForExistence(timeout: timeout), "Element not found: \(self)", file: file, line: line)
        tap()
    }
}

final class SmokeTest: XCTestCase {
    @MainActor
    func testLaunchShowsOnboarding() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(
            app.buttons["Continue"].waitForExistence(timeout: 15)
                || app.buttons["Skip"].waitForExistence(timeout: 5),
            "Expected onboarding on first launch"
        )
        snap(app, "smoke-onboarding")
    }
}
