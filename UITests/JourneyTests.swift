import XCTest

/// Wave G end-to-end journey. Drives the real app on the simulator and captures
/// a screenshot at every meaningful screen. Screenshots are attached with stable
/// `NN-name` names and exported from the .xcresult bundle.
///
/// XCTest runs methods alphabetically; the names below (`test1…`, `test2…`,
/// `test3…`) fix the order. `test1FullJourney` performs onboarding and creates
/// all the data the later methods rely on. App data is on-disk and persists
/// across the fresh launch each method performs.
final class JourneyTests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    // MARK: - 1. Onboarding → capture → inbox → promote → plan → check-off → today → stats → library

    @MainActor
    func test1FullJourney() throws {
        let app = XCUIApplication()
        app.launch()

        onboard(app)
        captureText(app)
        captureVoice(app)
        capturePhoto(app)
        inboxAndDetail(app)
        promoteAndPlan(app)
        checkOffTasks(app)
        todayAndStats(app)
        library(app)
    }

    // MARK: Onboarding

    @MainActor private func onboard(_ app: XCUIApplication) {
        let cont = app.buttons["Continue"]
        guard cont.waitForExistence(timeout: 20) else {
            // Already onboarded from a previous run — nothing to capture here.
            XCTAssertTrue(
                captureButton(app).waitForExistence(timeout: 5)
                    || app.tabBars.buttons["Today"].waitForExistence(timeout: 5),
                "Neither onboarding nor main tabs appeared"
            )
            return
        }

        snap(app, "01-onboarding-intro")
        cont.tap()

        // Survey page 1: project kinds.
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 8))
        snap(app, "02-onboarding-survey")
        app.buttons["Creative"].firstMatch.tapIfExists()
        app.buttons["Continue"].tapWhenReady()

        // Survey page 2: structure appetite.
        tapChoiceCard(app, beginning: "Detailed")
        app.buttons["Continue"].tapWhenReady()

        // Survey page 3: tone.
        tapChoiceCard(app, beginning: "Encouraging coach")
        app.buttons["Continue"].tapWhenReady()

        // Survey page 4: reminders — choose none to avoid the notification
        // pre-permission page (its own system alert is exercised elsewhere).
        tapChoiceCard(app, beginning: "No reminders")
        app.buttons["Continue"].tapWhenReady()

        // Finish.
        let start = app.buttons["Get started"]
        XCTAssertTrue(start.waitForExistence(timeout: 8), "Finish page did not appear")
        snap(app, "03-onboarding-finish")
        start.tap()

        XCTAssertTrue(
            captureButton(app).waitForExistence(timeout: 10)
                || app.tabBars.buttons["Today"].waitForExistence(timeout: 5),
            "Main tabs did not appear after onboarding"
        )
    }

    @MainActor private func tapChoiceCard(_ app: XCUIApplication, beginning prefix: String) {
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        card.tapIfExists(timeout: 6)
    }

    // MARK: 2. Capture text

    @MainActor private func captureText(_ app: XCUIApplication) {
        captureButton(app).tapWhenReady()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8), "Text capture editor missing")
        editor.tap()
        editor.typeText("Build a raised garden bed for the backyard")
        snap(app, "04-capture-text")
        app.buttons["Save"].tapWhenReady()
        // Sheet dismisses back to Today.
        XCTAssertTrue(captureButton(app).waitForExistence(timeout: 8))
    }

    // MARK: 3. Capture voice

    @MainActor private func captureVoice(_ app: XCUIApplication) {
        captureButton(app).tapWhenReady()
        tapSegment(app, "Voice")

        let record = app.buttons["Start recording"]
        guard record.waitForExistence(timeout: 8) else {
            snap(app, "05-capture-voice-unavailable")
            dismissSheetIfPresent(app)
            return
        }
        record.tap()
        // A fresh install resets the simctl mic grant, so the permission alert
        // can appear on first record — allow it.
        handleSystemAlert(timeout: 8)

        let stop = app.buttons["Stop recording"]
        if stop.waitForExistence(timeout: 8) {
            snap(app, "05-capture-voice")
            hold(3.0) // capture a few seconds of audio
            if stop.exists { stop.tap() }
            // Saving kicks off transcription, which requests speech
            // authorization — allow it. Transcribing silence on the simulator
            // yields no speech, which is an acceptable outcome (no data loss:
            // the voice idea persists as a plain memo).
            handleSystemAlert(timeout: 8)
        } else {
            // Recording never engaged on this simulator — the recording UI still
            // appeared; exit cleanly without creating a lost idea.
            snap(app, "05-capture-voice")
            dismissSheetIfPresent(app)
        }
        // Return to the main tabs; the sheet may take a moment to dismiss.
        if !captureButton(app).waitForExistence(timeout: 8) {
            dismissSheetIfPresent(app)
        }
        XCTAssertTrue(captureButton(app).waitForExistence(timeout: 8), "Did not return to main tabs after voice capture")
    }

    // MARK: 4. Capture photo (library path; camera does not exist on the sim)

    @MainActor private func capturePhoto(_ app: XCUIApplication) {
        captureButton(app).tapWhenReady()
        tapSegment(app, "Photo")

        let choose = app.buttons["Choose from library"]
        guard choose.waitForExistence(timeout: 8) else {
            snap(app, "06-capture-photo-no-library")
            dismissSheetIfPresent(app)
            return
        }
        snap(app, "06-capture-photo")
        choose.tap()
        // The system photo picker (PHPicker) is out-of-process: its stock-image
        // grid is not exposed to XCUITest (only the picker's chrome buttons are),
        // so a photo cannot be selected by an element query. The full-screen shot
        // still captures the picker with the simulator's stock photos, proving
        // the library path. Wait for the picker's own Cancel to confirm it is up.
        _ = app.buttons["Cancel"].waitForExistence(timeout: 8)
        hold(1.5)
        snap(app, "07-photo-picker")

        // Best-effort: tap the first grid cell by screen coordinate. If PHPicker
        // registers the selection it dismisses and the capture sheet shows Save.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.23)).tap()
        let save = app.buttons["Save"]
        if save.waitForExistence(timeout: 6) {
            snap(app, "08-photo-preview")
            save.tap()
        } else {
            // Selection did not register (out-of-process) — close the picker via
            // its top-left close control, then dismiss the capture sheet.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.12)).tap()
            hold(1.0)
            dismissSheetIfPresent(app)
        }
        // Ensure we are back on the main tabs before continuing.
        if !captureButton(app).waitForExistence(timeout: 8) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.12)).tap()
            dismissSheetIfPresent(app)
        }
        XCTAssertTrue(captureButton(app).waitForExistence(timeout: 8), "Did not return to main tabs after photo capture")
    }

    // MARK: 5. Inbox + idea detail

    @MainActor private func inboxAndDetail(_ app: XCUIApplication) {
        goToTab(app, "Inbox")
        XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 8), "Inbox did not appear")
        snap(app, "09-inbox-list")

        XCTAssertTrue(
            tapCellContaining(app, "raised garden bed"),
            "Text idea not found in inbox"
        )
        // Idea detail — the Promote action is the anchor.
        XCTAssertTrue(app.buttons["Promote"].waitForExistence(timeout: 8), "Idea detail did not open")
        // Give AI suggestion chips time to resolve (on-device inference). If the
        // model yields nothing the section stays hidden — a valid quiet fallback.
        hold(5.0)
        snap(app, "10-idea-detail")
    }

    // MARK: 6 + 7. Promote → plan generation (template fallback, FM unavailable on sim)

    @MainActor private func promoteAndPlan(_ app: XCUIApplication) {
        app.buttons["Promote"].tapWhenReady()

        let planButton = app.buttons["Plan this project"]
        XCTAssertTrue(planButton.waitForExistence(timeout: 10), "Promoted project detail did not open")
        snap(app, "11-project-empty")
        planButton.tap()

        // FM is unavailable on the simulator, so the flow falls back to the
        // template generator. If FM were probed and errored, an alert offers
        // "Use a template" — handle that too.
        let accept = app.buttons["Accept"]
        let errorAlert = app.buttons["Use a template"]
        let appeared = expectEither(accept, errorAlert, timeout: 40)
        XCTAssertTrue(appeared, "Neither the draft review nor the fallback alert appeared")
        if errorAlert.exists && !accept.exists {
            errorAlert.tap()
            XCTAssertTrue(accept.waitForExistence(timeout: 20), "Draft review did not appear after template fallback")
        }
        snap(app, "12-plan-review")
        accept.tapWhenReady()

        // Plan tree renders.
        let rows = app.buttons.matching(identifier: "plan.taskRow")
        XCTAssertTrue(waitForCount(rows, atLeast: 1, timeout: 10), "Plan tree has no task rows")
        snap(app, "13-plan-tree")
    }

    // MARK: 8. Check off leaf tasks

    @MainActor private func checkOffTasks(_ app: XCUIApplication) {
        let rows = app.buttons.matching(identifier: "plan.taskRow")
        let target = min(3, rows.count)
        for i in 0..<target {
            let row = rows.element(boundBy: i)
            guard row.exists else { continue }
            row.tapLeftEdge()
            // If the coordinate tap opened the node editor instead of toggling,
            // close it and note — the toggle sits at the far-left edge.
            let editorDone = app.navigationBars["Task"].buttons["Done"]
            if editorDone.waitForExistence(timeout: 1) {
                editorDone.tap()
            }
            hold(0.4)
        }
        snap(app, "14-plan-checkoff")
    }

    // MARK: 9 + 10. Today + stats

    @MainActor private func todayAndStats(_ app: XCUIApplication) {
        goToTab(app, "Today")
        let rows = app.buttons.matching(identifier: "today.projectRow")
        XCTAssertTrue(waitForCount(rows, atLeast: 1, timeout: 10), "No next-action rows on Today")
        snap(app, "15-today")

        // Check one off from Today. Today cards are top-aligned and multi-line,
        // so the check toggle sits near the top — target dy ~0.3, not center.
        rows.element(boundBy: 0).tapLeftEdge(dx: 0.06, dy: 0.3)
        hold(1.2)
        snap(app, "16-today-after-checkoff")

        // The streak / weekly chart / progress rings render below the action
        // list; on a short list they are already on screen. Nudge up to be sure.
        app.swipeUp()
        hold(0.4)
        snap(app, "17-stats-progress")
    }

    // MARK: 11. Library → template detail → start project

    @MainActor private func library(_ app: XCUIApplication) {
        goToTab(app, "Library")
        let cards = app.buttons.matching(identifier: "library.templateCard")
        XCTAssertTrue(waitForCount(cards, atLeast: 1, timeout: 10), "No templates in library")
        snap(app, "18-library")

        cards.element(boundBy: 0).tap()
        let start = app.buttons["Start this project"]
        XCTAssertTrue(start.waitForExistence(timeout: 8), "Template detail did not open")
        snap(app, "19-template-detail")

        start.tap()
        // A fresh project detail with a plan pushes onto the stack.
        XCTAssertTrue(
            app.buttons.matching(identifier: "plan.taskRow").firstMatch.waitForExistence(timeout: 10)
                || app.navigationBars.firstMatch.waitForExistence(timeout: 5),
            "Project from template did not open"
        )
        hold(0.5)
        snap(app, "20-library-project")
    }

    // MARK: - 2. Settings: tier switcher, house-ad banner, paywall

    @MainActor
    func test2SettingsAdsPaywall() throws {
        let app = XCUIApplication()
        app.launch()

        goToTab(app, "Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10), "Settings did not appear")
        snap(app, "21-settings")

        // Switch to Basic and confirm the house ad appears.
        setTierOverride(app, "Basic")
        goToTab(app, "Inbox")
        if !adBanner(app).waitForExistence(timeout: 8) {
            // The project list always mounts the ad slot even when empty.
            goToTab(app, "Projects")
            _ = adBanner(app).waitForExistence(timeout: 8)
        }
        XCTAssertTrue(adBanner(app).exists, "House ad banner did not appear on Basic tier")
        snap(app, "22-basic-ad-banner")

        // The house ad is itself the upsell — tapping it opens the paywall.
        adBanner(app).tap()
        XCTAssertTrue(
            app.staticTexts["idea-space Pro"].waitForExistence(timeout: 8)
                || app.buttons["Restore purchases"].waitForExistence(timeout: 4),
            "Paywall did not present"
        )
        // StoreKit config is wired to the run action, not the test action, so
        // pricing may be unavailable here — capture whatever state renders.
        hold(2.0)
        snap(app, "24-paywall")

        // Best-effort purchase: only if a product card rendered.
        let productCard = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Annual' OR label CONTAINS[c] 'Monthly'")).firstMatch
        if productCard.waitForExistence(timeout: 2) && productCard.isHittable {
            productCard.tap()
            hold(2.0)
            snap(app, "25-purchase-sheet")
            handleSystemAlert(timeout: 3)
            for label in ["Cancel", "Close"] {
                let button = app.buttons[label]
                if button.exists && button.isHittable { button.tap(); break }
            }
        }
        // Close the paywall.
        let close = app.buttons["Close"]
        if close.waitForExistence(timeout: 3) { close.tap() }

        // Switch to Pro; the banner should be gone.
        goToTab(app, "Settings")
        setTierOverride(app, "Pro")
        goToTab(app, "Inbox")
        hold(1.0)
        XCTAssertFalse(adBanner(app).waitForExistence(timeout: 3), "House ad still visible on Pro tier")
        snap(app, "23-pro-no-ad")

        // Restore live entitlement resolution for the remaining tests.
        goToTab(app, "Settings")
        setTierOverride(app, "Off (live)")
    }

    /// The Basic-tier house-ad banner, wherever it is mounted.
    @MainActor private func adBanner(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'Unlimited AI plans, no ads'")).firstMatch
    }

    @MainActor private func setTierOverride(_ app: XCUIApplication, _ value: String) {
        // The Form menu-picker's button label is "Tier override, <current value>".
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tier override'")).firstMatch
        _ = scrollTo(app, picker)
        guard picker.waitForExistence(timeout: 8) else {
            XCTFail("Tier override picker not found")
            return
        }
        picker.tap()
        // The menu presents each tier as a button.
        app.buttons[value].firstMatch.tapWhenReady(timeout: 6)
        hold(1.0) // let the entitlement refresh land
    }

    // MARK: - 3. Export → share sheet

    @MainActor
    func test3Export() throws {
        let app = XCUIApplication()
        app.launch()

        goToTab(app, "Settings")
        let export = app.buttons["Export everything"]
        _ = scrollTo(app, export)
        XCTAssertTrue(export.waitForExistence(timeout: 10), "Export action not found")
        export.tap()

        // Export zips asynchronously, then hands the produced file to a
        // UIActivityViewController. It presents in-process, so its elements land
        // in the app tree — the zip's name, the activity list, or a Close button.
        let shareReady = waitForShareSheet(app, timeout: 30)
        XCTAssertTrue(shareReady, "Share sheet did not present after export")
        snap(app, "26-export-share")

        // Dismiss.
        let close = app.buttons["Close"]
        if close.exists && close.isHittable {
            close.tap()
        } else {
            app.swipeDown()
            app.swipeDown()
        }
    }

    @MainActor private func waitForShareSheet(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if app.buttons["Close"].exists
                || app.otherElements["ActivityListView"].exists
                || app.collectionViews["ActivityListView"].exists
                || app.staticTexts["idea-space-export.zip"].exists
                || app.staticTexts["idea-space-export"].exists
                || app.buttons["Copy"].exists
                || app.staticTexts["AirDrop"].exists {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        return false
    }

    // MARK: - Small utilities

    @MainActor private func dismissSheetIfPresent(_ app: XCUIApplication) {
        let cancel = app.buttons["Cancel"]
        if cancel.exists && cancel.isHittable { cancel.tap() }
    }

    /// Wait until either element exists.
    @MainActor private func expectEither(_ a: XCUIElement, _ b: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if a.exists || b.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return a.exists || b.exists
    }

    /// Wait until a query resolves to at least `count` matches.
    @MainActor private func waitForCount(_ query: XCUIElementQuery, atLeast count: Int, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if query.count >= count { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return query.count >= count
    }
}

private extension XCUIElement {
    /// Tap only if the element shows up within `timeout`; never fails the test.
    func tapIfExists(timeout: TimeInterval = 4) {
        if waitForExistence(timeout: timeout) && isHittable {
            tap()
        }
    }
}
