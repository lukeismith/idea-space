import XCTest

/// End-to-end journey suite, updated for v2: the Idea Space cork-boards (tab
/// "Idea Space", no page title — three segments: Idea Space / Priority /
/// Someday), human-first manual planning, two-phase AI drafting (assessment →
/// optional clarifying questions → generation), the AI assistance master
/// toggle, and the rewritten Notes-import guide. Drives the
/// real app on the simulator and captures a screenshot at every meaningful
/// screen, attached with stable `NN-name` names and exported from the
/// .xcresult bundle.
///
/// XCTest runs methods alphabetically; the names below (`test1…` … `test5…`)
/// fix the order. `test1FullJourney` performs onboarding and creates all the
/// data the later methods rely on. App data is on-disk and persists across the
/// fresh launch each method performs.
final class JourneyTests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    // MARK: - 1. Onboarding → capture ×3 → Idea Space board → promote → manual plan
    //          → second project via Draft with AI → check-off → today → stats → library

    @MainActor
    func test1FullJourney() throws {
        let app = XCUIApplication()
        app.launch()

        onboard(app)
        seedIdeaSpace(app)
        captureText(app)
        captureVoice(app)
        capturePhoto(app)
        ideasBoard(app)
        ideaDetail(app)
        promoteAndManualPlan(app)
        draftWithAI(app)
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

    // MARK: Visit the empty board before capturing

    /// Visit the Idea Space once before any ideas exist — confirms the empty
    /// board renders and lets its onAppear run (archived→Someday reconcile +
    /// first layout). New captures then land directly on the board (no shelf),
    /// scattered oldest-first from the top-left, so they sit in the opening
    /// viewport and stay hittable.
    @MainActor private func seedIdeaSpace(_ app: XCUIApplication) {
        goToTab(app, "Idea Space")
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 8), "Idea Space did not appear")
        hold(0.6) // let onAppear run the first layout
        goToTab(app, "Today")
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
        // Sheet dismisses back to the main tabs.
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
        // Let the picker settle before the next AX snapshot — querying while the
        // out-of-process picker animates has crashed the test runner before.
        hold(2.0)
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

    // MARK: 5. Idea Space board + list mode

    @MainActor private func ideasBoard(_ app: XCUIApplication) {
        goToTab(app, "Idea Space")
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 8), "Idea Space did not appear")

        // The text and voice ideas land directly on the board (photo joins them
        // if PHPicker selection registered). Two is the healthy count; one is the
        // hard floor (voice recording can fail to engage on a cold simulator).
        let cards = boardCards(app)
        _ = waitForCount(cards, atLeast: 2, timeout: 10)
        XCTAssertTrue(cards.count >= 1, "No idea cards on the board")

        // Best-effort board drag: pull the first card across the open cork-board
        // (mid-screen — clear of the single bottom "Plan a Project" drop zone).
        let dragCard = cards.element(boundBy: 0)
        if dragCard.exists && dragCard.isHittable {
            let start = dragCard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let target = app.coordinate(withNormalizedOffset: CGVector(dx: 0.60, dy: 0.45))
            start.press(forDuration: 0.35, thenDragTo: target)
            hold(0.8)
            // If the long-press raised the context menu instead of the drag
            // gesture, dismiss it so the board is clean for the screenshot.
            if app.buttons["Open"].exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
                hold(0.5)
            }
        }
        snap(app, "09-ideas-board")

        // List mode is the linear fallback (accessibility path) — prove the
        // toggle both ways and that the same ideas appear as rows.
        app.buttons["Switch to list view"].tapWhenReady()
        XCTAssertTrue(
            app.cells.containing(NSPredicate(format: "label CONTAINS[c] %@", "raised garden bed")).firstMatch
                .waitForExistence(timeout: 8)
                || app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "raised garden bed")).firstMatch
                .waitForExistence(timeout: 2),
            "Text idea missing from list mode"
        )
        snap(app, "10-ideas-list")
        app.buttons["Switch to board view"].tapWhenReady()
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 8), "Board mode did not restore")
    }

    // MARK: 6. Open a card → idea detail

    @MainActor private func ideaDetail(_ app: XCUIApplication) {
        // Primary: tap the garden-bed card on the board (cards expose custom
        // a11y actions Open / Plan a Project / Move to … / Delete, but XCUITest
        // cannot invoke custom actions — the tap routes to the same Open).
        let gardenCard = boardCards(app)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "garden")).firstMatch
        if gardenCard.waitForExistence(timeout: 5) && gardenCard.isHittable {
            gardenCard.tap()
        }
        if !app.buttons["Plan a Project"].waitForExistence(timeout: 6) {
            // Fallback: the card was outside the viewport — open via list mode.
            let listToggle = app.buttons["Switch to list view"]
            if listToggle.waitForExistence(timeout: 3) { listToggle.tap() }
            XCTAssertTrue(tapCellContaining(app, "raised garden bed"), "Text idea not reachable via board or list")
        }
        // Idea detail — the Plan a Project action is the anchor.
        XCTAssertTrue(app.buttons["Plan a Project"].waitForExistence(timeout: 8), "Idea detail did not open")
        // Give AI suggestion chips time to resolve (on-device inference). If the
        // model yields nothing the section stays hidden — a valid quiet fallback.
        hold(5.0)
        snap(app, "11-idea-detail")
    }

    // MARK: 7. Plan a Project → manual plan (human-first composer)

    @MainActor private func promoteAndManualPlan(_ app: XCUIApplication) {
        app.buttons["Plan a Project"].tapWhenReady()

        // v2 empty-plan surface: inline composer, template + AI as secondary.
        let stepField = app.textFields["plan.addStepField"]
        XCTAssertTrue(stepField.waitForExistence(timeout: 10), "Manual plan composer did not appear")
        XCTAssertTrue(app.buttons["plan.useTemplate"].exists, "Use-a-template secondary action missing")
        XCTAssertTrue(
            app.buttons["plan.draftWithAI"].waitForExistence(timeout: 5),
            "Draft with AI missing — FM is available on this simulator, so it must show"
        )
        snap(app, "12-project-empty")

        // Return-key entry: each newline commits the step and refocuses.
        stepField.tap()
        stepField.typeText("Measure the space and sketch the beds\n")
        stepField.typeText("Buy cedar boards, screws, and soil\n")
        stepField.typeText("Assemble and level the first bed\n")

        let rows = app.buttons.matching(identifier: "plan.taskRow")
        XCTAssertTrue(waitForCount(rows, atLeast: 3, timeout: 8), "Manual steps did not land in the plan tree")
        snap(app, "13-manual-plan")

        endComposerSession(app)
    }

    /// Get out of the composer's focus session. The composer refocuses
    /// aggressively (its whole point is uninterrupted return-key entry), and
    /// SwiftUI restores field focus across sheet round-trips — so when a swipe
    /// doesn't dismiss, pop the navigation stack: unmounting the field takes
    /// the keyboard with it, and the next stop is a tab switch anyway.
    @MainActor private func endComposerSession(_ app: XCUIApplication) {
        dismissKeyboard(app)
        var pops = 0
        while app.keyboards.count > 0 && pops < 2 {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            guard back.exists && back.isHittable else { break }
            back.tap()
            hold(0.8)
            pops += 1
        }
        XCTAssertEqual(app.keyboards.count, 0, "Keyboard still up after composer session")
    }

    // MARK: 8. Second project → Draft with AI (two-phase)

    @MainActor private func draftWithAI(_ app: XCUIApplication) {
        goToTab(app, "Projects")
        app.buttons["New project"].firstMatch.tapWhenReady()

        // Deliberately sparse title — the assessment phase should want details.
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 8), "New-project alert did not appear")
        let titleField = alert.textFields.firstMatch
        if titleField.waitForExistence(timeout: 3) {
            titleField.tap()
            titleField.typeText("Fix the thing in the garage")
        }
        alert.buttons["Create"].tapWhenReady()

        let draftButton = app.buttons["plan.draftWithAI"]
        XCTAssertTrue(draftButton.waitForExistence(timeout: 10), "Draft with AI missing on the new project")
        _ = scrollTo(app, draftButton)
        draftButton.tap()

        // Phase 1 (assessment, fast) resolves EITHER into the clarifying-
        // questions sheet (sparse context — expected here) OR straight into
        // generation (~25s on-device) → the review sheet. A generation error
        // offers a template fallback via an alert; scope that query to alerts
        // because the composer's own "Use a template" button shares the label.
        let clarifyContinue = app.buttons["plan.clarifyContinue"]
        let accept = app.buttons["Accept"]
        let alertFallback = app.alerts.buttons["Use a template"]
        XCTAssertTrue(
            expectAny([clarifyContinue, accept, alertFallback], timeout: 120),
            "Neither the clarify sheet, the draft review, nor the error alert appeared"
        )

        if clarifyContinue.exists {
            // Answer the first question (all are optional), prove the flow.
            let answer = anyElement(app, id: "plan.clarifyAnswer.0")
            if answer.waitForExistence(timeout: 3) {
                answer.tap()
                app.typeText("The garage door sticks and a shelf bracket snapped")
            }
            hold(0.4)
            snap(app, "14-ai-clarify")
            if !clarifyContinue.isHittable { dismissKeyboard(app) }
            clarifyContinue.tapWhenReady()
            XCTAssertTrue(
                expectAny([accept, alertFallback], timeout: 120),
                "Draft review did not appear after the clarifying questions"
            )
        }

        if alertFallback.exists && !accept.exists {
            // Generation failed → honest template fallback. Taking it keeps the
            // journey alive; a failure here is still reported via the shot set.
            alertFallback.tap()
            XCTAssertTrue(accept.waitForExistence(timeout: 30), "Review did not appear after template fallback")
        }
        snap(app, "15-plan-review")
        accept.tapWhenReady()

        let rows = app.buttons.matching(identifier: "plan.taskRow")
        XCTAssertTrue(waitForCount(rows, atLeast: 1, timeout: 10), "AI plan tree has no task rows")
        hold(0.5)
        snap(app, "16-plan-tree")
    }

    // MARK: 9. Check off leaf tasks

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
        snap(app, "17-plan-checkoff")
    }

    // MARK: 10 + 11. Today + stats

    @MainActor private func todayAndStats(_ app: XCUIApplication) {
        goToTab(app, "Today")
        let rows = app.buttons.matching(identifier: "today.projectRow")
        XCTAssertTrue(waitForCount(rows, atLeast: 1, timeout: 10), "No next-action rows on Today")
        snap(app, "18-today")

        // Check one off from Today. Today cards are top-aligned and multi-line,
        // so the check toggle sits near the top — target dy ~0.3, not center.
        rows.element(boundBy: 0).tapLeftEdge(dx: 0.06, dy: 0.3)
        hold(1.2)
        snap(app, "19-today-after-checkoff")

        // The streak / weekly chart / progress rings render below the action
        // list; on a short list they are already on screen. Nudge up to be sure.
        app.swipeUp()
        hold(0.4)
        snap(app, "20-stats-progress")
    }

    // MARK: 12. Library → template detail → start project

    @MainActor private func library(_ app: XCUIApplication) {
        goToTab(app, "Library")
        let cards = app.buttons.matching(identifier: "library.templateCard")
        XCTAssertTrue(waitForCount(cards, atLeast: 1, timeout: 10), "No templates in library")
        snap(app, "21-library")

        cards.element(boundBy: 0).tap()
        let start = app.buttons["Start this project"]
        XCTAssertTrue(start.waitForExistence(timeout: 8), "Template detail did not open")
        snap(app, "22-template-detail")

        start.tap()
        // A fresh project detail with a plan pushes onto the stack.
        XCTAssertTrue(
            app.buttons.matching(identifier: "plan.taskRow").firstMatch.waitForExistence(timeout: 10)
                || app.navigationBars.firstMatch.waitForExistence(timeout: 5),
            "Project from template did not open"
        )
        hold(0.5)
        snap(app, "23-library-project")
    }

    // MARK: - 2. Settings: AI toggle, no buddy UI, tier switcher, house ad, paywall

    @MainActor
    func test2SettingsAdsPaywall() throws {
        let app = XCUIApplication()
        app.launch()

        goToTab(app, "Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10), "Settings did not appear")
        snap(app, "24-settings")

        // v2: the master AI-assistance toggle must exist (and ship ON).
        let aiToggle = anyElement(app, id: "settings.aiAssistToggle")
        _ = scrollTo(app, aiToggle)
        XCTAssertTrue(aiToggle.waitForExistence(timeout: 8), "AI assistance toggle missing from Settings")
        snap(app, "25-settings-ai-toggle")

        // Buddy features ship flag-OFF: none of their UI may render. Existence
        // checks cover the whole Settings form regardless of scroll position.
        XCTAssertFalse(app.staticTexts["Accountability buddy"].exists, "Buddy section visible despite flag off")
        XCTAssertFalse(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS[c] %@", "Sign in with Apple")).firstMatch.exists,
            "Sign in with Apple visible despite buddy flag off"
        )

        // And the project-detail "More" menu must not offer buddy sharing.
        goToTab(app, "Projects")
        var projectCard = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "garage")).firstMatch
        if !projectCard.waitForExistence(timeout: 5) {
            projectCard = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "garden")).firstMatch
        }
        projectCard.tapWhenReady()
        let more = app.buttons["More"]
        more.tapWhenReady()
        XCTAssertTrue(app.buttons["Edit plan"].waitForExistence(timeout: 5), "More menu did not open")
        XCTAssertFalse(app.buttons["Share with a buddy"].exists, "Buddy share action visible despite flag off")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.55)).tap() // dismiss menu
        hold(0.5)

        // Switch to Basic and confirm the house ad appears (the Idea Space
        // board mounts the inbox ad slot along its bottom edge).
        goToTab(app, "Settings")
        setTierOverride(app, "Basic")
        goToTab(app, "Idea Space")
        if !adBanner(app).waitForExistence(timeout: 8) {
            // The project list always mounts the ad slot even when empty.
            goToTab(app, "Projects")
            _ = adBanner(app).waitForExistence(timeout: 8)
        }
        XCTAssertTrue(adBanner(app).exists, "House ad banner did not appear on Basic tier")
        snap(app, "26-basic-ad-banner")

        // The house ad is itself the upsell — tapping it opens the paywall.
        adBanner(app).tap()
        XCTAssertTrue(
            app.staticTexts["idea-space Pro"].waitForExistence(timeout: 8)
                || app.buttons["Restore purchases"].waitForExistence(timeout: 4),
            "Paywall did not present"
        )
        // StoreKit config is wired to the run action, not the test action, so
        // pricing is unavailable here and no purchase can be attempted; the
        // paywall renders its honest fallback — capture whatever state renders.
        hold(2.0)
        snap(app, "27-paywall")

        // Close the paywall.
        let close = app.buttons["Close"]
        if close.waitForExistence(timeout: 3) { close.tap() }

        // Switch to Pro; the banner should be gone.
        goToTab(app, "Settings")
        setTierOverride(app, "Pro")
        goToTab(app, "Idea Space")
        hold(1.0)
        XCTAssertFalse(adBanner(app).waitForExistence(timeout: 3), "House ad still visible on Pro tier")
        snap(app, "28-pro-no-ad")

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

        // The zip is produced fast; the share sheet must present AND stay up.
        // (Fixed: .sheet used to sit on ExportDataView's Group of Form rows,
        // replicating the presenter per row — the duplicates' racing
        // presentations tore the sheet back down ~1.5s in. It now hangs off
        // the Button alone.)
        let shareReady = waitForShareSheet(app, timeout: 15)
        XCTAssertTrue(shareReady, "Share sheet did not present after export")
        hold(0.6)
        // Its content is hosted by a remote process on this runtime, so only a
        // screen-level shot captures it.
        snapScreen("29-export-share")

        // Regression guard for the duplicate-presenter bug: the sheet is still
        // up well past the ~1.5s window where the race used to dismiss it.
        hold(2.0)
        XCTAssertTrue(waitForShareSheet(app, timeout: 2), "Share sheet vanished after presenting — duplicate-presenter regression")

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

    // MARK: - 5. Notes-import guide (Send Copy, not Collaborate)

    /// The share-extension remediation card (bare icloud.com/notes link → guide
    /// pointer) cannot be driven end-to-end: the share extension is a separate
    /// out-of-process target XCUITest cannot host. This covers the in-app half:
    /// the rewritten guide and its load-bearing "Send Copy" instruction.
    @MainActor
    func test5NotesImportGuide() throws {
        let app = XCUIApplication()
        app.launch()

        goToTab(app, "Settings")
        let importRow = app.buttons["Import from Apple Notes"].firstMatch
        _ = scrollTo(app, importRow)
        if importRow.waitForExistence(timeout: 8) {
            importRow.tap()
        } else {
            XCTAssertTrue(tapCellContaining(app, "Import from Apple Notes"), "Import entry not found in Settings")
        }
        XCTAssertTrue(
            app.navigationBars["Import from Apple Notes"].waitForExistence(timeout: 8),
            "Notes-import guide did not open"
        )

        // The guide's whole point (v2 plan §W3): steer users to Send Copy.
        let sendCopyStep = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Send Copy")).firstMatch
        XCTAssertTrue(sendCopyStep.waitForExistence(timeout: 6), "Send Copy step missing from the guide")
        hold(0.4)
        snap(app, "32-notes-import-guide")
    }

    // MARK: - Small utilities

    @MainActor private func dismissSheetIfPresent(_ app: XCUIApplication) {
        let cancel = app.buttons["Cancel"]
        if cancel.exists && cancel.isHittable { cancel.tap() }
    }

    /// Wait until any of the elements exists.
    @MainActor private func expectAny(_ elements: [XCUIElement], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if elements.contains(where: { $0.exists }) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return elements.contains(where: { $0.exists })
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
