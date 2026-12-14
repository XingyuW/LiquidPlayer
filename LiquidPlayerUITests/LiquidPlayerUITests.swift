import XCTest

/// End to end tests on the simulator. Every test launches the app with the
/// DEBUG-only `-UITestResetLibrary` argument (and `-UITestSeedVideos` where it
/// needs videos), so each one starts from a known library. See
/// `LiquidPlayer/Support/DebugTestHooks.swift`.
final class LiquidPlayerUITests: XCTestCase {
    private var app: XCUIApplication!

    /// Files the seed hook writes that the library lists.
    private let listedTitles = ["Sample Alpha", "Sample Beta", "Sample Gamma", "Unsupported Clip", "Broken Clip"]

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    /// Tests that drive a top-bar menu through its own button (and read its
    /// value there) need the bar in one row. An iPhone has the width for that
    /// only in landscape; in portrait those menus are submenus of More, which
    /// `testPlayerControlsFitOnTheScreen` covers. An iPad is left as it is.
    private func useOneRowTopBar() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDownWithError() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        if let run = testRun, run.failureCount > 0 {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.lifetime = .keepAlways
            add(shot)
            print("UI TREE AT FAILURE:\n\(app.debugDescription)")
        }
    }

    // MARK: Helpers

    private func launch(seeded: Bool) {
        app.launchArguments = ["-UITestResetLibrary"] + (seeded ? ["-UITestSeedVideos"] : [])
        app.launch()
    }

    /// Library cards: their combined label always contains "size · date" or "Resume at".
    private var cards: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label CONTAINS ' · ' OR label CONTAINS 'Resume at'"))
    }

    private func card(_ title: String) -> XCUIElement {
        cards.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func waitForCardCount(_ count: Int, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in self.cards.count == count }, object: nil)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(result, .completed, "expected \(count) cards, found \(cards.count)", file: file, line: line)
    }

    private func waitForCards(moreThan count: Int, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in self.cards.count > count }, object: nil)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(result, .completed, "expected more than \(count) cards, found \(cards.count)", file: file, line: line)
    }

    private var closeButton: XCUIElement { app.buttons["Close"] }
    private var playButton: XCUIElement { app.buttons["Play"] }
    private var pauseButton: XCUIElement { app.buttons["Pause"] }
    private var speedMenu: XCUIElement { app.buttons["Playback Speed"] }

    /// The Play button on a video's page (the player's own is "Play").
    private var pagePlayButton: XCUIElement { app.buttons["Play Video"] }

    /// Opens the video's page from its card, then plays it.
    private func openPlayer(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = card(title)
        XCTAssertTrue(target.waitForExistence(timeout: 15), "card \(title) missing", file: file, line: line)
        openPlayer(from: target, file: file, line: line)
    }

    private func openPlayer(from card: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        scrollClearOfSearchBar(card)
        card.tap()
        XCTAssertTrue(pagePlayButton.waitForExistence(timeout: 10), "the video's page did not open", file: file, line: line)
        pagePlayButton.tap()
        XCTAssertTrue(closeButton.waitForExistence(timeout: 10), "player did not open", file: file, line: line)
    }

    /// On an iPhone the library is one column and the search bar floats over
    /// its bottom: a card there counts as hittable, but a tap at its centre
    /// lands on the bar. Drag it up into the clear first. (A card wholly off
    /// the screen is scrolled to by XCUITest itself, but may end up there too.)
    private func scrollClearOfSearchBar(_ element: XCUIElement) {
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        var drags = 0
        while element.exists, element.frame.midY > app.frame.maxY - 160, drags < 8 {
            bottom.press(forDuration: 0.05, thenDragTo: top)
            drags += 1
        }
    }

    /// Closes the player, which returns to the video's page.
    private func closePlayer(file: StaticString = #filePath, line: UInt = #line) {
        closeButton.tap()
        XCTAssertTrue(pagePlayButton.waitForExistence(timeout: 10), "Close did not return to the video's page", file: file, line: line)
    }

    /// Closes the player and goes back from the video's page to the library.
    private func closePlayerToLibrary(file: StaticString = #filePath, line: UInt = #line) {
        closePlayer(file: file, line: line)
        backToLibrary(file: file, line: line)
    }

    private func backToLibrary(file: StaticString = #filePath, line: UInt = #line) {
        app.navigationBars.buttons["Videos"].tap()
        XCTAssertTrue(app.navigationBars["Videos"].waitForExistence(timeout: 5), "not back in the library", file: file, line: line)
    }

    /// Whether the controls are up. Their menu buttons are enabled only
    /// then, and that changes as soon as they start to fade in or out.
    /// Hittability is not used: asked while the controls are still fading,
    /// XCTest can fail the test ("Activation point invalid") instead of
    /// answering, and a single tap on the video now waits to see whether it
    /// is a double tap, so the fade can start after XCTest's own idle wait.
    private var controlsShown: Bool {
        let speed = app.buttons["Playback Speed"]
        return speed.exists && speed.isEnabled
    }

    /// The controls fade out 3 s after playback starts. Hidden controls stay
    /// in the accessibility tree but take no taps, so tap an empty part of
    /// the video (which toggles them) to bring them back first.
    private func revealControls() {
        guard !controlsShown else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, !controlsShown { usleep(100_000) }
        usleep(400_000)   // let the 0.3 s fade-in finish before tapping a control
    }

    /// Taps a player control and waits for `done`, revealing the controls
    /// first and retrying if they faded out between the check and the tap.
    private func tap(_ button: XCUIElement, until done: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            revealControls()
            guard controlsShown else { continue }
            button.tap()
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                if done() { return }
                usleep(100_000)
            }
        }
        XCTFail("tapping \(button) had no effect", file: file, line: line)
    }

    /// Taps a menu item once it can take the tap. A menu's items exist as
    /// soon as it starts opening, but a tap during the opening animation is
    /// lost and leaves the menu open.
    private func tapMenuItem(_ item: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let hittable = expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: item)
        wait(for: [hittable], timeout: 5)
        item.tap()
    }

    private func pausePlayback() {
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 10), "player did not start playing")
        tap(pauseButton) { self.playButton.exists }
    }

    /// The elapsed time label: the m:ss text on the slider's row that does not start with "-".
    /// (Duration badges of the library cards behind the player also match m:ss.)
    private func elapsedLabel() -> String? {
        let slider = app.sliders.firstMatch
        guard slider.exists else { return nil }
        let row = slider.frame.midY
        let texts = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+:[0-9]{2}(:[0-9]{2})?$"))
        for index in 0..<texts.count {
            let text = texts.element(boundBy: index)
            if abs(text.frame.midY - row) < 25, text.frame.maxX < slider.frame.minX + 5 {
                return text.label
            }
        }
        return nil
    }

    private func seconds(_ label: String) -> Int {
        label.split(separator: ":").reduce(0) { $0 * 60 + Int($1)! }
    }

    private func elapsedSeconds() -> Int? { elapsedLabel().map(seconds) }

    private func waitForElapsed(_ expected: Int, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if elapsedSeconds() == expected { return }
            usleep(100_000)
        }
        XCTFail("elapsed label is \(elapsedLabel() ?? "missing"), expected \(expected) s", file: file, line: line)
    }

    // MARK: 8a Empty library

    func testEmptyLibraryShowsEmptyStateAndImportButtons() {
        launch(seeded: false)
        XCTAssertTrue(app.staticTexts["No Videos Yet"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Import from Files"].exists)
        XCTAssertTrue(app.buttons["Import from Photos"].exists)
        XCTAssertTrue(app.buttons["Import from Files"].isHittable)
        XCTAssertTrue(app.buttons["Import from Photos"].isHittable)
        XCTAssertEqual(cards.count, 0)

        // The toolbar + menu offers the same two imports.
        app.buttons["Add Videos"].tap()
        XCTAssertTrue(app.buttons["Import from Files"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Import from Photos"].exists)
    }

    // MARK: 8b Seeded library and search

    func testSeededLibraryShowsOneCardPerVideoAndSearchFilters() {
        launch(seeded: true)
        XCTAssertTrue(card("Sample Alpha").waitForExistence(timeout: 15))
        waitForCardCount(listedTitles.count)
        for title in listedTitles {
            XCTAssertTrue(card(title).exists, "missing card for \(title)")
        }
        XCTAssertFalse(app.staticTexts["No Videos Yet"].exists)

        let search = app.searchFields["Search videos"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("beta")                      // case insensitive
        waitForCardCount(1)
        XCTAssertTrue(card("Sample Beta").exists)
        XCTAssertFalse(card("Sample Alpha").exists)

        search.typeText(XCUIKeyboardKey.delete.rawValue.repeated(4) + "Sample")
        waitForCardCount(3)
        XCTAssertFalse(card("Unsupported Clip").exists)

        search.typeText(XCUIKeyboardKey.delete.rawValue.repeated(6) + "zzz")
        waitForCardCount(0)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'No Results'")).firstMatch
            .waitForExistence(timeout: 5))
    }

    // MARK: 8c Player controls

    func testPlayerTransportSpeedAndClose() {
        launch(seeded: true)
        openPlayer("Sample Alpha")
        waitForTitle("Sample Alpha")

        // Autoplay, then pause/play toggles.
        pausePlayback()
        tap(playButton) { self.pauseButton.exists }
        tap(pauseButton) { self.playButton.exists }

        // While paused the controls stay visible and the time is stable.
        let start = try! XCTUnwrap(elapsedSeconds())
        XCTAssertLessThan(start, 40)
        app.buttons["Forward 10 Seconds"].tap()
        waitForElapsed(start + 10)
        app.buttons["Forward 10 Seconds"].tap()
        waitForElapsed(start + 20)
        app.buttons["Back 10 Seconds"].tap()
        waitForElapsed(start + 10)
        app.buttons["Back 10 Seconds"].tap()
        waitForElapsed(start)

        // Speed menu changes the rate, which the button reports as its value.
        XCTAssertEqual(speedMenu.value as? String, "1×")
        speedMenu.tap()
        let option = app.buttons["1.5×"]
        XCTAssertTrue(option.waitForExistence(timeout: 5), "speed options did not appear")
        tapMenuItem(option)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1.5×'"), object: speedMenu)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 5), .completed,
                       "speed is \(speedMenu.value ?? "nil"), expected 1.5×")

        // Close returns to the video's page, and Back to the library.
        closePlayer()
        XCTAssertFalse(closeButton.waitForExistence(timeout: 2))
        backToLibrary()
        XCTAssertTrue(card("Sample Alpha").waitForExistence(timeout: 10))
    }

    // MARK: Picture size and zoom

    private var pictureMenu: XCUIElement { app.buttons["Picture Size"] }

    private func waitForPictureValue(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if pictureMenu.value as? String == expected { return }
            usleep(100_000)
        }
        XCTFail("Picture Size is \(pictureMenu.value ?? "nil"), expected \(expected)", file: file, line: line)
    }

    /// Opens the Picture Size menu (revealing the controls first) and picks `option`.
    private func choosePicture(_ option: String, expect value: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(pictureMenu, until: { self.app.buttons[option].exists }, file: file, line: line)
        tapMenuItem(app.buttons[option], file: file, line: line)
        waitForPictureValue(value, file: file, line: line)
    }

    func testPictureSizeMenuAndPinchZoom() {
        useOneRowTopBar()
        launch(seeded: true)
        openPlayer("Sample Alpha")
        XCTAssertTrue(pictureMenu.waitForExistence(timeout: 5))
        waitForPictureValue("Fit, Original")

        choosePicture("Fill", expect: "Fill, Original")
        choosePicture("4:3", expect: "Fill, 4:3")
        choosePicture("Stretch", expect: "Stretch, 4:3")

        // Stretch takes the screen's shape, so the ratios are greyed out.
        tap(pictureMenu) { self.app.buttons["16:9"].exists }
        XCTAssertFalse(app.buttons["16:9"].isEnabled)
        tapMenuItem(app.buttons["Fit"])
        waitForPictureValue("Fit, 4:3")

        // Pinch once the controls have faded, so no finger lands on a button.
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, controlsShown { usleep(200_000) }
        XCTAssertFalse(controlsShown, "controls did not fade out")
        usleep(500_000)   // the 0.4 s fade-out
        app.pinch(withScale: 3, velocity: 3)
        waitForPictureValue("Fit, 4:3, zoomed")

        // Reset Zoom appears only while zoomed, as the menu's last item. On an
        // iPhone in landscape the menu is taller than the screen and scrolls.
        let resetZoom = app.buttons["Reset Zoom"]
        tap(pictureMenu) { self.app.buttons["Fit"].exists }
        let column = app.buttons["Fit"].frame.midX
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let low = origin.withOffset(CGVector(dx: column, dy: app.frame.height * 0.75))
        let high = origin.withOffset(CGVector(dx: column, dy: app.frame.height * 0.3))
        for _ in 0..<4 where !(resetZoom.exists && resetZoom.isHittable) {
            low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .fast, thenHoldForDuration: 0)
        }
        tapMenuItem(resetZoom)
        waitForPictureValue("Fit, 4:3")
        tap(pictureMenu) { self.app.buttons["Fit"].exists }
        XCTAssertFalse(app.buttons["Reset Zoom"].exists)
    }

    // MARK: Narrow screens

    /// Every control is on the screen, on any device. Where the top bar's
    /// buttons don't fit in one row (an iPhone in portrait), it takes two,
    /// and the menus it has no room for are submenus of More.
    func testPlayerControlsFitOnTheScreen() {
        launch(seeded: true)
        openPlayer("Sample Alpha")
        pausePlayback()
        assertControlsFitOnScreen()
        let screen = app.frame

        let more = app.buttons["More"]
        guard more.exists else {
            // One row: every menu is a button of its own.
            XCTAssertTrue(pictureMenu.exists, "Picture Size missing from the one-row bar")
            return
        }
        XCTAssertTrue(screen.contains(more.frame), "More at \(more.frame) is outside the screen \(screen)")
        XCTAssertFalse(pictureMenu.exists, "Picture Size should be inside More, not a button of its own")

        // Each submenu's label carries what it is set to: "Picture Size, Fit, Original".
        let pictureItem = menuItem("Picture Size")
        tap(more) { pictureItem.exists }
        XCTAssertEqual(pictureItem.label, "Picture Size, Fit, Original")
        XCTAssertTrue(menuItem("Playback Order").exists, "Playback Order missing from More")
        XCTAssertTrue(app.buttons["Take Screenshot"].exists, "Screenshot missing from More")
        tapMenuItem(pictureItem)
        XCTAssertTrue(app.buttons["Fill"].waitForExistence(timeout: 5), "Picture Size submenu did not open")
        tapMenuItem(app.buttons["Fill"])

        // The choice took.
        tap(more) { pictureItem.exists }
        XCTAssertEqual(pictureItem.label, "Picture Size, Fill, Original")
    }

    /// The same in landscape, where an iPhone has the width for one row
    /// but little height; Close still closes.
    func testPlayerControlsFitInLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        launch(seeded: true)
        openPlayer("Sample Alpha")
        pausePlayback()
        assertControlsFitOnScreen()
        closePlayer()
    }

    /// Close, the title, speed, subtitles, the transport row and the
    /// scrubber all exist and lie inside the screen.
    private func assertControlsFitOnScreen(file: StaticString = #filePath, line: UInt = #line) {
        // The app's own frame: on iPad the first window's frame reads as zero.
        let screen = app.frame
        let controls: [(String, XCUIElement)] = [
            ("Close", closeButton),
            ("title", app.staticTexts["Player Title"]),
            ("speed", speedMenu),
            ("subtitles", app.buttons["Subtitles"]),
            ("previous", app.buttons["Previous Video"]),
            ("back", app.buttons["Back 10 Seconds"]),
            ("play", playButton),
            ("forward", app.buttons["Forward 10 Seconds"]),
            ("next", app.buttons["Next Video"]),
            ("scrubber", app.sliders.firstMatch),
        ]
        for (name, element) in controls {
            XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name) missing", file: file, line: line)
            XCTAssertTrue(screen.contains(element.frame), "\(name) at \(element.frame) is outside the screen \(screen)", file: file, line: line)
        }
    }

    // MARK: 8d Resume

    /// Uses `-UITestNoAutoplay` so the player opens paused: with autoplay,
    /// XCUITest's own idle waits (about 2 s after a tap) let playback run past
    /// the start point before the first read, so ±1 s could not be measured.
    /// The seek to the resume position is the same with or without autoplay.
    func testClosingMidVideoOffersResumeAndReopensThere() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        openPlayer("Sample Alpha")
        XCTAssertTrue(playButton.waitForExistence(timeout: 10))
        waitForElapsed(0)
        app.buttons["Forward 10 Seconds"].tap()
        waitForElapsed(10)
        app.buttons["Forward 10 Seconds"].tap()
        waitForElapsed(20)
        app.buttons["Forward 10 Seconds"].tap()
        waitForElapsed(30)
        let saved = 30
        closePlayer()
        backToLibrary()

        let resumeText = "Resume at 0:30"
        let resumed = cards.matching(NSPredicate(format: "label CONTAINS 'Sample Alpha' AND label CONTAINS %@", resumeText)).firstMatch
        XCTAssertTrue(resumed.waitForExistence(timeout: 10), "card does not show \(resumeText)")
        // Other cards are unaffected.
        XCTAssertFalse(card("Sample Beta").label.contains("Resume at"))

        // Reopen: the player must open at the saved time, within 1 s.
        openPlayer(from: resumed)
        var reopened: Int?
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let value = elapsedSeconds(), value > 0 { reopened = value; break }
            usleep(100_000)
        }
        let start = try! XCTUnwrap(reopened, "time never left 0:00")
        XCTAssertLessThanOrEqual(abs(start - saved), 1, "reopened at \(start) s, saved \(saved) s")

        // Playing continues forward from there, not from the beginning.
        tap(playButton) { self.pauseButton.exists }
        sleep(2)
        tap(pauseButton) { self.playButton.exists }
        let after = try! XCTUnwrap(elapsedSeconds())
        XCTAssertGreaterThan(after, saved)
        XCTAssertLessThan(after, saved + 10)
    }

    // MARK: Video page

    /// The value of a line on the video's page ("Length", "Format", "Video").
    private func pageFact(_ title: String) -> XCUIElement {
        app.descendants(matching: .any)["Detail \(title)"].firstMatch
    }

    private func waitForValue(_ element: XCUIElement, _ predicate: String, timeout: TimeInterval = 10,
                              file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: timeout), .completed,
                       "\(element) value is \(String(describing: element.value)), expected \(predicate)", file: file, line: line)
    }

    private var pagePlayedValue: String { pagePlayButton.value as? String ?? "" }

    /// Sample Alpha is a 60 s H.264 MP4.
    func testVideoPageShowsDetailsAndPlays() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        let alpha = card("Sample Alpha")
        XCTAssertTrue(alpha.waitForExistence(timeout: 15))
        alpha.tap()

        // The page, not the player.
        XCTAssertTrue(pagePlayButton.waitForExistence(timeout: 10), "no Play button on the page")
        XCTAssertFalse(closeButton.exists, "the card started playing")
        XCTAssertEqual(app.staticTexts["Video File Name"].label, "Sample Alpha.mp4")
        XCTAssertTrue(app.images["First frame"].waitForExistence(timeout: 10), "no first frame")
        waitForValue(pageFact("Length"), "value == '1:00'")
        XCTAssertEqual(pageFact("Format").value as? String, "MPEG-4 (MP4)")
        waitForValue(pageFact("Video"), "value BEGINSWITH 'H.264, '")
        XCTAssertEqual(pagePlayedValue, "", "a video never played shows no percentage")

        // Play opens the player from the beginning.
        pagePlayButton.tap()
        XCTAssertTrue(closeButton.waitForExistence(timeout: 10))
        XCTAssertTrue(playButton.waitForExistence(timeout: 10))
        waitForElapsed(0)
        for expected in [10, 20, 30] {
            app.buttons["Forward 10 Seconds"].tap()
            waitForElapsed(expected)
        }

        // Back on the page: 30 of 60 s played.
        closePlayer()
        waitForValue(pagePlayButton, "value == '50% played'")
        XCTAssertTrue(pagePlayButton.label.hasPrefix("Play"))

        // Without Resume Where I Left Off the button shows no percentage.
        backToLibrary()
        inSettings { settingsRow(app.buttons["Always Start from the Beginning"]).tap() }
        alpha.tap()
        XCTAssertTrue(pagePlayButton.waitForExistence(timeout: 10))
        waitForValue(pageFact("Length"), "value == '1:00'")
        XCTAssertEqual(pagePlayedValue, "", "percentage shown without Resume Where I Left Off")
    }

    // MARK: Settings

    /// Opens Settings from the library, runs `change`, and closes it.
    private func inSettings(_ change: () -> Void, file: StaticString = #filePath, line: UInt = #line) {
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "no Settings button", file: file, line: line)
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "Settings did not open", file: file, line: line)
        change()
        app.buttons["Done"].tap()
        XCTAssertFalse(app.navigationBars["Settings"].waitForExistence(timeout: 2), file: file, line: line)
    }

    /// Picks `option` from the Settings menu picker titled `title`.
    private func pick(_ option: String, in title: String, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch.tap()
        let choice = app.buttons[option]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "\(option) not offered", file: file, line: line)
        tapMenuItem(choice, file: file, line: line)
    }

    /// A Settings row, scrolled into view first: the form only makes the
    /// rows that are on screen, and the sheet is shorter than the form.
    private func settingsRow(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let form = app.collectionViews.firstMatch
        for _ in 0..<6 {
            if row.exists, row.isHittable { return row }
            form.swipeUp()
        }
        XCTAssertTrue(row.exists && row.isHittable, "\(row) is not in Settings", file: file, line: line)
        return row
    }

    func testSkipLengthsFollowSettings() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        inSettings {
            pick("30 seconds", in: "Skip Forward")
            pick("5 seconds", in: "Skip Back")
        }
        openPlayer("Sample Alpha")
        XCTAssertTrue(playButton.waitForExistence(timeout: 10))
        waitForElapsed(0)
        XCTAssertFalse(app.buttons["Forward 10 Seconds"].exists)
        app.buttons["Forward 30 Seconds"].tap()
        waitForElapsed(30)
        app.buttons["Back 5 Seconds"].tap()
        waitForElapsed(25)
    }

    /// Waits until the card for `title` no longer shows "Resume at" (and
    /// so no progress bar: both come from the position the card is given).
    private func waitForNoSavedPosition(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let plain = cards.matching(NSPredicate(format: "label CONTAINS %@ AND NOT label CONTAINS 'Resume at'", title)).firstMatch
        XCTAssertTrue(plain.waitForExistence(timeout: 10), "card \(title) still shows its saved position", file: file, line: line)
    }

    func testResumeSettingAsksOrStartsOver() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        openPlayer("Sample Alpha")
        XCTAssertTrue(playButton.waitForExistence(timeout: 10))
        waitForElapsed(0)
        for expected in [10, 20, 30] {
            app.buttons["Forward 10 Seconds"].tap()
            waitForElapsed(expected)
        }
        closePlayerToLibrary()
        let resumed = cards.matching(NSPredicate(format: "label CONTAINS 'Sample Alpha' AND label CONTAINS 'Resume at 0:30'")).firstMatch
        XCTAssertTrue(resumed.waitForExistence(timeout: 10))

        // Ask Each Time: the card shows no saved position, and opening it offers both choices.
        inSettings { settingsRow(app.buttons["Ask Each Time"]).tap() }
        waitForNoSavedPosition("Sample Alpha")
        card("Sample Alpha").tap()
        XCTAssertTrue(pagePlayButton.waitForExistence(timeout: 10))
        pagePlayButton.tap()
        let resume = app.buttons["Resume from 0:30"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5), "no resume choice")
        XCTAssertTrue(app.buttons["Start from the Beginning"].exists)
        resume.tap()
        XCTAssertTrue(closeButton.waitForExistence(timeout: 10))
        waitForElapsed(30, timeout: 10)
        closePlayerToLibrary()

        // Always Start from the Beginning: no saved position on the card either.
        inSettings { settingsRow(app.buttons["Always Start from the Beginning"]).tap() }
        waitForNoSavedPosition("Sample Alpha")
        // It was only hidden: back on Resume, the card shows it again.
        inSettings { settingsRow(app.buttons["Resume Where I Left Off"]).tap() }
        XCTAssertTrue(resumed.waitForExistence(timeout: 10), "saved position was lost")

        // Starting from the beginning: no question, and the player opens at 0:00.
        inSettings { settingsRow(app.buttons["Always Start from the Beginning"]).tap() }
        waitForNoSavedPosition("Sample Alpha")
        openPlayer(from: card("Sample Alpha"))
        XCTAssertFalse(app.buttons["Resume from 0:30"].exists)
        XCTAssertTrue(playButton.waitForExistence(timeout: 10))
        sleep(1)
        waitForElapsed(0)
    }

    // MARK: Playlist

    private var playbackOrderMenu: XCUIElement { app.buttons["Playback Order"] }

    /// The player's title. Matching the text itself would also find the
    /// library card of that video, which stays in the tree behind the player.
    private var playerTitle: XCUIElement { app.staticTexts["Player Title"] }

    private func isShowing(_ title: String) -> Bool {
        playerTitle.exists && playerTitle.label == title
    }

    private func waitForTitle(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !isShowing(title) { usleep(100_000) }
        XCTAssertTrue(isShowing(title), "player is showing \(playerTitle.exists ? playerTitle.label : "nothing"), not \(title)",
                      file: file, line: line)
    }

    /// The library lists Broken Clip, Sample Alpha, Sample Beta, Sample
    /// Gamma and Unsupported Clip, by name; the player follows that order.
    /// Searching for "Sample" and playing from a card's menu makes the three
    /// samples the playlist, so its end can be checked (the player shows no
    /// Next on a file it cannot play).
    func testPreviousAndNextFollowTheLibrary() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        let search = app.searchFields["Search videos"]
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        search.typeText("Sample")
        waitForCardCount(3)
        let alpha = card("Sample Alpha")
        scrollClearOfSearchBar(alpha)
        alpha.press(forDuration: 1.2)
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5), "no Play in the card's menu")
        tapMenuItem(play)
        XCTAssertTrue(closeButton.waitForExistence(timeout: 10), "player did not open")
        waitForTitle("Sample Alpha")
        let next = app.buttons["Next Video"], previous = app.buttons["Previous Video"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))

        tap(next) { self.isShowing("Sample Beta") }
        tap(next) { self.isShowing("Sample Gamma") }
        revealControls()
        XCTAssertFalse(next.isEnabled, "Next should be off on the last video")

        // Within the first 3 s, Previous goes to the previous video.
        tap(previous) { self.isShowing("Sample Beta") }

        // Past 3 s it goes back to the start of this one.
        app.buttons["Forward 10 Seconds"].tap()
        waitForElapsed(10)
        tap(previous) { self.elapsedSeconds() == 0 }
        XCTAssertTrue(isShowing("Sample Beta"))
    }

    func testPlayNextAndRepeatOneAtTheEnd() {
        useOneRowTopBar()
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        openPlayer("Sample Beta")         // 40 s
        waitForTitle("Sample Beta")

        tap(playbackOrderMenu) { self.app.buttons["Play Next Automatically"].exists }
        tapMenuItem(app.buttons["Play Next Automatically"])
        XCTAssertTrue(NSPredicate(format: "value CONTAINS 'Play Next On'").evaluate(with: playbackOrderMenu))

        // Play the last 10 s (play at the very end would start over): the
        // next video opens by itself.
        for expected in [10, 20, 30] {
            app.buttons["Forward 10 Seconds"].tap()
            waitForElapsed(expected)
        }
        tap(playButton) { self.pauseButton.exists }
        let opened = Date().addingTimeInterval(20)
        while Date() < opened, !isShowing("Sample Gamma") { usleep(200_000) }
        XCTAssertTrue(isShowing("Sample Gamma"), "Sample Gamma did not open after Beta ended")

        // Repeat One plays the same video again instead.
        tap(playbackOrderMenu) { self.app.buttons["Repeat One"].exists }
        tapMenuItem(app.buttons["Repeat One"])
        XCTAssertTrue(NSPredicate(format: "value BEGINSWITH 'Repeat One'").evaluate(with: playbackOrderMenu))
        revealControls()
        if pauseButton.exists { tap(pauseButton) { self.playButton.exists } }
        // Gamma started playing when it opened, so the pause lands wherever it
        // had got to. Skip to its last 10 s (Gamma is 30 s): from there it
        // ends within about 10 s and starts again.
        var position = elapsedSeconds() ?? 0
        while position < 20 {
            app.buttons["Forward 10 Seconds"].tap()
            waitForElapsed(position + 10)
            position += 10
        }
        tap(playButton) { self.pauseButton.exists }
        let deadline = Date().addingTimeInterval(20)
        var restarted = false
        while Date() < deadline {
            if let value = elapsedSeconds(), value < 5, isShowing("Sample Gamma") { restarted = true; break }
            usleep(200_000)
        }
        XCTAssertTrue(restarted, "Repeat One did not start Sample Gamma again (at \(elapsedLabel() ?? "?"))")
    }

    // MARK: Tracks

    private var audioMenu: XCUIElement { app.buttons["Audio"] }

    /// A menu item whose label starts with `prefix` (items with a subtitle
    /// may carry it in their label).
    private func menuItem(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func waitForAudio(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if audioMenu.exists, audioMenu.value as? String == expected { return }
            usleep(100_000)
        }
        XCTFail("Audio is \(audioMenu.value ?? "nil"), expected \(expected)", file: file, line: line)
    }

    /// Sample Gamma has English stereo (the file's default) and Japanese 5.1.
    func testAudioMenuListsTracksAndSwitches() {
        useOneRowTopBar()
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        openPlayer("Sample Gamma")
        XCTAssertTrue(audioMenu.waitForExistence(timeout: 10), "no Audio menu for a video with two audio tracks")
        waitForAudio("English")

        tap(audioMenu) { self.menuItem("Japanese").exists }
        XCTAssertTrue(menuItem("English").exists)
        let detail = NSPredicate(format: "label CONTAINS '5.1 · AAC'")
        XCTAssertTrue(app.staticTexts.matching(detail).firstMatch.exists || detail.evaluate(with: menuItem("Japanese")),
                      "the Japanese track's channels and codec are not shown")
        tapMenuItem(menuItem("Japanese"))
        waitForAudio("Japanese")

        tap(audioMenu) { self.menuItem("English").exists }
        tapMenuItem(menuItem("English"))
        waitForAudio("English")
    }

    func testPreferredAudioLanguageChoosesTheTrack() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        inSettings {
            settingsRow(menuItem("Preferred Language")).tap()
            let japanese = app.buttons["Japanese"]
            XCTAssertTrue(japanese.waitForExistence(timeout: 5), "Japanese not offered")
            tapMenuItem(japanese)
        }
        // After Settings: in landscape an iPhone's Settings sheet is short.
        useOneRowTopBar()
        openPlayer("Sample Gamma")
        XCTAssertTrue(audioMenu.waitForExistence(timeout: 10))
        waitForAudio("Japanese")
    }

    // MARK: Subtitles

    private var subtitlesMenu: XCUIElement { app.buttons["Subtitles"] }

    /// The subtitle text the player draws (one element per line of a cue).
    private func subtitle(_ identifier: String = "Subtitle") -> XCUIElement {
        app.staticTexts.matching(identifier: identifier).firstMatch
    }

    private func waitForSubtitle(_ text: String?, identifier: String = "Subtitle",
                                 file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            let element = subtitle(identifier)
            if let text, element.exists, element.label == text { return }
            if text == nil, !element.exists { return }
            usleep(100_000)
        }
        let element = subtitle(identifier)
        XCTFail("\(identifier) is \(element.exists ? "\"\(element.label)\"" : "not shown"), expected \(text.map { "\"\($0)\"" } ?? "nothing")",
                file: file, line: line)
    }

    private func waitForSubtitlesValue(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if subtitlesMenu.exists, subtitlesMenu.value as? String == expected { return }
            usleep(100_000)
        }
        XCTFail("Subtitles is \(subtitlesMenu.value ?? "nil"), expected \(expected)", file: file, line: line)
    }

    /// Sample Gamma has English and French Timed Text tracks inside the file
    /// (cues change every 10 s) and `Sample Gamma.es.srt` beside it.
    func testSubtitlesMenuShowsTracksAndASecondLanguage() {
        // Sample Gamma.es.srt would show by itself; these start from Off.
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay",
                               "-showSubtitleFilesAutomatically", "NO"]
        app.launch()
        openPlayer("Sample Gamma")
        XCTAssertTrue(subtitlesMenu.waitForExistence(timeout: 10))
        waitForSubtitlesValue("Off")
        XCTAssertFalse(subtitle().exists, "subtitles show before any were chosen")

        tap(subtitlesMenu) { self.menuItem("Spanish").exists }
        XCTAssertTrue(menuItem("English").exists)
        XCTAssertTrue(menuItem("French").exists)
        tapMenuItem(menuItem("English"))
        waitForSubtitlesValue("English")
        waitForSubtitle("English one")

        // A second language from the file beside the video, drawn as well.
        tap(subtitlesMenu) { self.menuItem("Second Subtitles").exists }
        tapMenuItem(menuItem("Second Subtitles"))
        let spanish = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Spanish'")).element(boundBy: 0)
        XCTAssertTrue(spanish.waitForExistence(timeout: 5), "the second subtitles list has no Spanish")
        tapMenuItem(spanish)
        waitForSubtitle("Español uno", identifier: "Second Subtitle")
        waitForSubtitle("English one")

        // Both follow the video.
        app.buttons["Forward 10 Seconds"].tap()
        waitForElapsed(10)
        waitForSubtitle("English two")
        waitForSubtitle("Español uno", identifier: "Second Subtitle")
        app.buttons["Forward 10 Seconds"].tap()
        waitForElapsed(20)
        waitForSubtitle("Español dos", identifier: "Second Subtitle")

        // Off removes the first; the second stays.
        tap(subtitlesMenu) { self.menuItem("Off").exists }
        tapMenuItem(menuItem("Off"))
        waitForSubtitlesValue("Off")
        waitForSubtitle(nil)
        waitForSubtitle("Español dos", identifier: "Second Subtitle")
    }

    func testSubtitleTimingMovesTheCues() {
        // Sample Gamma.es.srt would show by itself; these start from Off.
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay",
                               "-showSubtitleFilesAutomatically", "NO"]
        app.launch()
        openPlayer("Sample Gamma")
        XCTAssertTrue(subtitlesMenu.waitForExistence(timeout: 10))
        tap(subtitlesMenu) { self.menuItem("English").exists }
        XCTAssertFalse(menuItem("Adjust Timing").exists, "timing offered with no subtitles on")
        tapMenuItem(menuItem("English"))
        waitForSubtitle("English one")

        tap(subtitlesMenu) { self.menuItem("Adjust Timing").exists }
        tapMenuItem(menuItem("Adjust Timing"))
        let delay = app.staticTexts["Subtitles Delay"]
        XCTAssertTrue(delay.waitForExistence(timeout: 5), "timing panel did not open")
        XCTAssertEqual(delay.value as? String, "0.0 s")

        // All of the panel is on the screen, an iPhone's included.
        let screen = app.frame
        for element in [app.buttons["Subtitles Earlier 0.5 Seconds"], delay,
                        app.buttons["Subtitles Later 0.5 Seconds"], app.buttons["Reset Subtitles Timing"]] {
            XCTAssertTrue(screen.contains(element.frame), "\(element.label) at \(element.frame) is outside the screen \(screen)")
            // Squeezed for room, Reset once shrank to nothing at the edge.
            XCTAssertGreaterThan(element.frame.width, 30, "\(element.label) is squeezed to \(element.frame.width) points")
        }

        // Paused at 0:00, "English one" is timed 0–10 s: shown 1 s later, it
        // has not started yet.
        let later = app.buttons["Subtitles Later 0.5 Seconds"]
        later.tap()
        later.tap()
        XCTAssertEqual(delay.value as? String, "+1.0 s")
        waitForSubtitle(nil)

        app.buttons["Reset Subtitles Timing"].tap()
        XCTAssertEqual(delay.value as? String, "0.0 s")
        waitForSubtitle("English one")

        app.buttons["Done"].tap()
        XCTAssertFalse(delay.waitForExistence(timeout: 2), "timing panel did not close")
    }

    func testScreenshotIsSavedToPhotos() {
        useOneRowTopBar()
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        openPlayer("Sample Gamma")
        let screenshot = app.buttons["Screenshot"]
        XCTAssertTrue(screenshot.waitForExistence(timeout: 10))
        tap(screenshot) { self.app.buttons["Take Screenshot with Subtitles"].exists }
        XCTAssertTrue(app.buttons["Take Screenshot"].exists)
        tapMenuItem(app.buttons["Take Screenshot with Subtitles"])

        // The first save asks for permission to add to Photos (once per install).
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"]
        let toast = app.staticTexts["Toast"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !toast.exists {
            if allow.exists { allow.tap() }
            usleep(200_000)
        }
        XCTAssertTrue(toast.exists, "no confirmation after taking a screenshot")
        XCTAssertEqual(toast.label, "Screenshot with Subtitles Saved to Photos")
    }

    // MARK: Google Cast

    /// The Cast button opens Google's device list. No receiver is needed:
    /// the list may be empty ("No devices available") or not, and is closed
    /// without connecting, so the video stays on this iPad.
    func testCastButtonOpensTheDeviceList() {
        useOneRowTopBar()
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        openPlayer("Sample Alpha")
        // Google shows its button only once it has checked the network,
        // some seconds after launch; until then the bar leaves no gap for it.
        let cast = app.buttons["Cast"]
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, !(cast.exists && cast.frame.width == 50) { usleep(250_000) }
        XCTAssertEqual(cast.frame.size, CGSize(width: 50, height: 50), "the Cast button did not show")
        XCTAssertLessThan(cast.frame.maxX, app.buttons["AirPlay"].firstMatch.frame.minX, "Cast sits before AirPlay")

        // The first tap after installing shows Google's note about Local
        // Network access instead; its OK leads on, and the next tap opens the list.
        let explainerOK = app.buttons["LNAOKButton"]
        let cancel = app.buttons["Cancel"]
        tap(cast) { explainerOK.exists || cancel.exists }
        if explainerOK.exists {
            explainerOK.tap()
            XCTAssertTrue(explainerOK.waitForNonExistence(timeout: 5))
            tap(cast) { cancel.exists }
        }
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "the device list did not open")
        tapMenuItem(cancel)
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5), "the device list did not close")

        // Still playing here: the picture's own controls are there.
        revealControls()
        XCTAssertTrue(app.buttons["Picture Size"].exists, "the player acted as if casting")
        XCTAssertTrue(app.buttons["AirPlay"].firstMatch.exists)
    }

    // MARK: Network streams

    private func openStream(_ address: String) {
        app.buttons["Add Videos"].tap()
        let item = app.buttons["Open Network Stream…"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "no Open Network Stream item")
        tapMenuItem(item)
        // The alert's own field (SwiftUI's identifiers do not reach it), which
        // has the keyboard as the alert opens.
        let field = app.alerts["Open Network Stream"].textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no address field")
        field.typeText(address)
        app.alerts.buttons["Play"].tap()
    }

    /// `-UITestServeHLS` has the app serve an HLS stream with 360p and 180p
    /// variants on 127.0.0.1:8765 (`DebugHLSServer`).
    func testNetworkStreamPlaysWithAQualityMenu() {
        useOneRowTopBar()
        app.launchArguments = ["-UITestResetLibrary", "-UITestServeHLS"]
        app.launch()
        XCTAssertTrue(app.staticTexts["No Videos Yet"].waitForExistence(timeout: 10))

        openStream("not an address")
        XCTAssertTrue(app.alerts["Can’t Open Stream"].waitForExistence(timeout: 5), "a bad address was accepted")
        app.alerts.buttons["OK"].tap()

        openStream("http://127.0.0.1:8765/master.m3u8")
        XCTAssertTrue(closeButton.waitForExistence(timeout: 10), "player did not open")
        waitForTitle("127.0.0.1")
        let quality = app.buttons["Quality"]
        XCTAssertTrue(quality.waitForExistence(timeout: 15), "no Quality menu for a stream with two variants")
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, (elapsedSeconds() ?? 0) < 1 { usleep(200_000) }
        XCTAssertGreaterThanOrEqual(elapsedSeconds() ?? 0, 1, "the stream did not play")

        tap(quality) { self.menuItem("180p").exists }
        XCTAssertTrue(menuItem("360p").exists)
        tapMenuItem(menuItem("180p"))
        let limited = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '180p'"), object: quality)
        XCTAssertEqual(XCTWaiter().wait(for: [limited], timeout: 5), .completed, "Quality is \(quality.value ?? "nil")")

        // Auto shows what plays now: 180p until AVPlayer switches up again.
        tap(quality) { self.menuItem("Auto").exists }
        tapMenuItem(menuItem("Auto"))
        let auto = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH 'Auto · '"), object: quality)
        XCTAssertEqual(XCTWaiter().wait(for: [auto], timeout: 5), .completed, "Quality is \(quality.value ?? "nil")")

        // A stream is not added to the library.
        closeButton.tap()
        XCTAssertTrue(app.staticTexts["No Videos Yet"].waitForExistence(timeout: 10))
    }

    // MARK: Chapters

    private var chaptersMenu: XCUIElement { app.buttons["Chapters"] }

    /// Sample Alpha (60 s) has the chapters Intro 0–10, Part One 10–30,
    /// Part Two 30–50 and End Credits 50–60.
    func testChaptersMenuAndSkipButtons() {
        useOneRowTopBar()
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        openPlayer("Sample Alpha")
        waitForTitle("Sample Alpha")

        let skipIntro = app.buttons["Skip Intro"]
        XCTAssertTrue(skipIntro.waitForExistence(timeout: 10), "no Skip Intro button during the intro")
        skipIntro.tap()
        waitForElapsed(10)
        XCTAssertFalse(skipIntro.exists, "Skip Intro still showing after the intro")
        XCTAssertEqual(chaptersMenu.value as? String, "Part One")

        let endCredits = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'End Credits'")).firstMatch
        tap(chaptersMenu) { endCredits.exists }
        tapMenuItem(endCredits)
        waitForElapsed(50)
        XCTAssertEqual(chaptersMenu.value as? String, "End Credits")

        // Credits that run to the end finish the video.
        let skipCredits = app.buttons["Skip Credits"]
        XCTAssertTrue(skipCredits.waitForExistence(timeout: 5), "no Skip Credits button during the credits")
        skipCredits.tap()
        waitForElapsed(59)
        XCTAssertTrue(playButton.exists)
    }

    func testIntroIsSkippedAutomaticallyWhenSetToBe() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos"]
        app.launch()
        inSettings {
            let toggle = settingsRow(app.switches["Skip Intros Automatically"])
            toggle.switches.firstMatch.tap()
            XCTAssertEqual(toggle.value as? String, "1")
        }
        openPlayer("Sample Alpha")
        // Playback starts in the intro and jumps to Part One at 0:10.
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, (elapsedSeconds() ?? 0) < 10 { usleep(100_000) }
        XCTAssertGreaterThanOrEqual(elapsedSeconds() ?? 0, 10, "the intro was not skipped")
        XCTAssertFalse(app.buttons["Skip Intro"].exists)
    }

    // MARK: Gestures

    /// Waits for the elapsed time to land in `range`: a swipe's length is
    /// not exact to the second.
    private func waitForElapsed(in range: ClosedRange<Int>, timeout: TimeInterval = 5,
                                file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = elapsedSeconds(), range.contains(value) { return }
            usleep(100_000)
        }
        XCTFail("elapsed label is \(elapsedLabel() ?? "missing"), expected \(range)", file: file, line: line)
    }

    /// Above the centred play button, clear of every control.
    private func videoPoint(x: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.38))
    }

    private func swipeAcrossHalfTheScreen() {
        videoPoint(x: 0.25).press(forDuration: 0.05, thenDragTo: videoPoint(x: 0.75))
    }

    func testSwipeSeeksAndDoubleTapsSkipUnlessTurnedOff() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        openPlayer("Sample Alpha")
        XCTAssertTrue(playButton.waitForExistence(timeout: 10))
        waitForElapsed(0)

        // Sample Alpha is 60 s, so the whole width is 60 s and half is 30.
        swipeAcrossHalfTheScreen()
        waitForElapsed(in: 27...33)
        let afterSwipe = try! XCTUnwrap(elapsedSeconds())

        videoPoint(x: 0.85).doubleTap()
        waitForElapsed(afterSwipe + 10)
        videoPoint(x: 0.15).doubleTap()
        waitForElapsed(afterSwipe)

        closePlayerToLibrary()
        inSettings {
            for name in ["Swipe Sideways to Seek", "Double-Tap the Sides to Skip"] {
                let toggle = settingsRow(app.switches[name])
                toggle.switches.firstMatch.tap()
                XCTAssertEqual(toggle.value as? String, "0", "\(name) is still on")
            }
        }

        // Turned off, neither moves the video, which reopens where it was.
        openPlayer("Sample Alpha")
        XCTAssertTrue(playButton.waitForExistence(timeout: 10))
        waitForElapsed(afterSwipe, timeout: 10)
        swipeAcrossHalfTheScreen()
        videoPoint(x: 0.85).doubleTap()
        sleep(1)
        XCTAssertEqual(elapsedSeconds(), afterSwipe)
    }

    /// A point on the seek bar's row: `x` across the slider (0 its left
    /// end, 1 its right end; beyond those, on the time labels).
    private func scrubberPoint(x: CGFloat) -> XCUICoordinate {
        let slider = app.sliders.firstMatch
        return slider.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5))
    }

    /// A drag that starts anywhere on the seek bar, away from its thumb or
    /// on a time label, moves the video by as much as it moves the finger.
    func testDraggingAnywhereOnTheSeekBarSeeks() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestNoAutoplay"]
        app.launch()
        openPlayer("Sample Alpha")
        XCTAssertTrue(playButton.waitForExistence(timeout: 10))
        waitForElapsed(0)
        revealControls()
        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 5))

        // Sample Alpha is 60 s; the thumb is at the left end. A quarter of
        // the bar, from its middle, is about 15 s.
        scrubberPoint(x: 0.5).press(forDuration: 0.05, thenDragTo: scrubberPoint(x: 0.75))
        // Such a drag used to close the player instead.
        XCTAssertTrue(closeButton.waitForExistence(timeout: 2), "the drag closed the player")
        waitForElapsed(in: 12...18)
        let forward = try! XCTUnwrap(elapsedSeconds())

        // Back a sixth of the bar (about 10 s), from near its right end.
        revealControls()
        scrubberPoint(x: 0.9).press(forDuration: 0.05, thenDragTo: scrubberPoint(x: 0.9 - 1.0 / 6))
        waitForElapsed(in: (forward - 13)...(forward - 7))
        let back = try! XCTUnwrap(elapsedSeconds())

        // From the elapsed time label left of the bar, forward a sixth again.
        revealControls()
        let onLabel = -38 / app.sliders.firstMatch.frame.width
        scrubberPoint(x: onLabel).press(forDuration: 0.05, thenDragTo: scrubberPoint(x: onLabel + 1.0 / 6))
        waitForElapsed(in: (back + 7)...(back + 13))
        let again = try! XCTUnwrap(elapsedSeconds())

        // From the thumb itself, which stays under the finger: back a sixth.
        revealControls()
        let width = app.sliders.firstMatch.frame.width
        let thumb = (12 + (width - 24) * CGFloat(again) / 60) / width
        scrubberPoint(x: thumb).press(forDuration: 0.05, thenDragTo: scrubberPoint(x: thumb - 1.0 / 6))
        waitForElapsed(in: (again - 13)...(again - 7))
        XCTAssertTrue(closeButton.exists)
    }

    // MARK: 8e Unsupported file

    func testUnsupportedFileShowsErrorWithoutCrashing() {
        launch(seeded: true)
        openPlayer("Unsupported Clip")
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Play This Video'")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertTrue(message.label.hasPrefix("Can"))
        XCTAssertEqual(app.state, .runningForeground)

        // The transport is removed so it cannot cover the message; Close stays usable.
        for label in ["Play", "Pause", "Back 10 Seconds", "Forward 10 Seconds"] {
            XCTAssertFalse(app.buttons[label].exists, "\(label) button is shown over the error")
        }
        XCTAssertTrue(message.isHittable, "error message is covered")
        XCTAssertTrue(closeButton.isHittable)

        closePlayerToLibrary()
        XCTAssertTrue(card("Sample Alpha").waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// `.mkv` is listed (the app declares a Matroska type) and, since
    /// AVFoundation cannot play it, opening it shows the error state.
    func testMatroskaFileIsListedAndShowsError() {
        launch(seeded: true)
        openPlayer("Broken Clip")
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Play This Video'")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)

        closePlayerToLibrary()
        XCTAssertTrue(card("Broken Clip").waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: Folders

    /// A folder's card: "Season 1, 1 video" or "Favourites, Empty".
    private func folderCard(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND (label ENDSWITH 'video' OR label ENDSWITH 'videos' OR label ENDSWITH 'Empty')",
                                         name + ",")).firstMatch
    }

    /// A folder copied into the library shows as a card that opens it, and
    /// a subtitle file beside a video in it shows without choosing it.
    func testFolderOpensAndItsSubtitleFileShowsByItself() {
        app.launchArguments = ["-UITestResetLibrary", "-UITestSeedVideos", "-UITestSeedFolder", "-UITestNoAutoplay"]
        app.launch()
        let season = folderCard("Season 1")
        XCTAssertTrue(season.waitForExistence(timeout: 15), "no card for the folder")
        XCTAssertEqual(season.label, "Season 1, 1 video")
        // Not an exact count: on an iPhone in portrait the folder card pushes
        // the last video below the screen, where the grid has not made it.
        waitForCards(moreThan: 1)
        XCTAssertFalse(card("Episode 1").exists, "a video in a folder is not at the top level")

        // Searching the library finds videos inside folders.
        let search = app.searchFields["Search videos"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Episode")
        waitForCardCount(1)
        XCTAssertTrue(card("Episode 1").exists)
        search.typeText(XCUIKeyboardKey.delete.rawValue.repeated(7))
        waitForCards(moreThan: 1)
        XCTAssertFalse(card("Episode 1").exists)

        season.tap()
        XCTAssertTrue(app.navigationBars["Season 1"].waitForExistence(timeout: 5), "the folder did not open")
        waitForCardCount(1)
        openPlayer("Episode 1")
        waitForSubtitle("Folder subtitle")
        closePlayer()
    }

    func testFoldersAreMadeFilledRenamedAndDeleted() {
        launch(seeded: true)
        XCTAssertTrue(card("Sample Beta").waitForExistence(timeout: 15))
        waitForCardCount(listedTitles.count)

        app.buttons["Add Videos"].tap()
        let newFolder = app.buttons["New Folder…"]
        XCTAssertTrue(newFolder.waitForExistence(timeout: 5))
        tapMenuItem(newFolder)
        let name = app.alerts["New Folder"].textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5), "no name field")
        name.tap()
        name.typeText("Favourites")
        sleep(1)
        app.alerts["New Folder"].buttons["Create"].tap()
        XCTAssertTrue(folderCard("Favourites").waitForExistence(timeout: 5), "the folder was not made")
        XCTAssertEqual(folderCard("Favourites").label, "Favourites, Empty")

        // Move a video in from its card's menu.
        card("Sample Beta").press(forDuration: 1.2)
        let moveTo = app.buttons["Move to"]
        XCTAssertTrue(moveTo.waitForExistence(timeout: 5), "the card's menu has no Move to")
        tapMenuItem(moveTo)
        let destination = app.buttons["Favourites"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5), "Move to does not offer the folder")
        tapMenuItem(destination)
        waitForCardCount(listedTitles.count - 1)
        XCTAssertFalse(card("Sample Beta").exists)
        XCTAssertEqual(folderCard("Favourites").label, "Favourites, 1 video")

        folderCard("Favourites").tap()
        XCTAssertTrue(app.navigationBars["Favourites"].waitForExistence(timeout: 5))
        waitForCardCount(1)
        XCTAssertTrue(card("Sample Beta").exists)
        app.navigationBars["Favourites"].buttons.element(boundBy: 0).tap()

        // Rename it.
        XCTAssertTrue(folderCard("Favourites").waitForExistence(timeout: 5))
        folderCard("Favourites").press(forDuration: 1.2)
        let rename = app.buttons["Rename…"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        tapMenuItem(rename)
        let newName = app.alerts["Rename Folder"].textFields.firstMatch
        XCTAssertTrue(newName.waitForExistence(timeout: 5))
        // Tap at its end, so every letter of the old name is deleted.
        newName.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        newName.typeText(XCUIKeyboardKey.delete.rawValue.repeated(12) + "Best")
        XCTAssertEqual(newName.value as? String, "Best")
        // The alert moves up as the keyboard comes; let it settle first.
        sleep(1)
        app.alerts["Rename Folder"].buttons["Rename"].tap()
        XCTAssertTrue(folderCard("Best").waitForExistence(timeout: 5), "the folder was not renamed")
        XCTAssertEqual(folderCard("Best").label, "Best, 1 video")

        // Delete it, and the video in it, after asking.
        folderCard("Best").press(forDuration: 1.2)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        tapMenuItem(delete)
        XCTAssertTrue(app.staticTexts["The folder and the video in it will be removed from this device."]
            .waitForExistence(timeout: 5))
        XCTAssertTrue(folderCard("Best").exists, "nothing is deleted before confirming")
        app.buttons["Delete Folder"].tap()
        XCTAssertTrue(folderCard("Best").waitForNonExistence(timeout: 5))
        waitForCardCount(listedTitles.count - 1)
    }

    // MARK: 8f Delete

    func testDeleteFromContextMenuAsksThenRemovesCard() {
        launch(seeded: true)
        let target = card("Sample Beta")
        XCTAssertTrue(target.waitForExistence(timeout: 15))
        waitForCardCount(listedTitles.count)

        scrollClearOfSearchBar(target)
        target.press(forDuration: 1.2)
        let menuDelete = app.buttons["Delete"]
        XCTAssertTrue(menuDelete.waitForExistence(timeout: 5), "context menu has no Delete")
        tapMenuItem(menuDelete)

        // Confirmation is shown and nothing is deleted yet.
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Sample Beta' AND label BEGINSWITH 'Delete'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "no confirmation dialog")
        XCTAssertTrue(app.staticTexts["The file will be removed from this device."].exists)
        XCTAssertTrue(card("Sample Beta").exists)

        let confirm = app.buttons.matching(identifier: "Delete").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()

        waitForCardCount(listedTitles.count - 1)
        XCTAssertFalse(card("Sample Beta").exists)
        XCTAssertTrue(card("Sample Alpha").exists)
    }
}

private extension String {
    func repeated(_ count: Int) -> String { String(repeating: self, count: count) }
}
