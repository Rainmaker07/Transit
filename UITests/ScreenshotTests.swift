import XCTest

/// Walks through the main screens against the live timetable API and saves screenshots.
/// Set SCREENSHOT_DIR (TEST_RUNNER_SCREENSHOT_DIR when run through xcodebuild) to write PNGs to disk.
@MainActor
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Location") { alert in
            for label in ["Allow While Using App", "Allow Once", "Allow"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        app.launchArguments = ["-slowRefresh", "-skipWelcome"]
        app.launch()
    }

    func test0Today() {
        sleep(3)
        snapshot("00-today")

        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["appVersion"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("05-settings")

        openSettingsPage("travelLink")
        let calibrate = app.buttons["calibrateWalk"]
        for _ in 0..<5 where !calibrate.exists || !calibrate.isHittable { app.swipeUp() }
        XCTAssertTrue(calibrate.waitForExistence(timeout: 5))
        snapshot("05a-settings-walking")
        calibrate.tap()
        let sheetShown = app.navigationBars["Time a walk"].waitForExistence(timeout: 5)
        snapshot("05a2-walk-calibration")
        XCTAssertTrue(sheetShown, "the timing sheet did not open")
        XCTAssertTrue(app.staticTexts["Your speed"].exists)
        app.buttons["Cancel"].tap()
        back()

        openSettingsPage("alertsLink")
        sleep(1)
        snapshot("05a3-settings-alerts")
        back()
        openSettingsPage("advancedLink")
        sleep(1)
        snapshot("05a4-settings-advanced")
        let expiry = app.descendants(matching: .any)["installExpiry"]
        for _ in 0..<5 where !expiry.exists { app.swipeUp() }
        XCTAssertTrue(expiry.waitForExistence(timeout: 5))
        back()

        let credits = app.buttons["creditsLink"]
        for _ in 0..<8 where !credits.exists || !credits.isHittable { app.swipeUp() }
        XCTAssertTrue(credits.waitForExistence(timeout: 5))
        credits.tap()
        sleep(1)
        snapshot("05b-credits")
        app.navigationBars.buttons.firstMatch.tap()
    }

    func test1TripPlanner() {
        app.tabBars.buttons["Routes"].tap()
        sleep(1)
        snapshot("01-trips-empty")

        choosePlace(field: "fromField", query: "Rathaus Neukölln")
        choosePlace(field: "toField", query: "Alexanderplatz")
        snapshot("02-trips-filled")

        app.buttons["searchButton"].tap()
        let journey = app.buttons["journeyRow"].firstMatch
        let found = journey.waitForExistence(timeout: 30)
        snapshot("03-trips-results")
        XCTAssertTrue(found, "no journeys found")

        journey.tap()
        sleep(4)
        snapshot("04-journey-detail")
        app.swipeUp()
        sleep(1)
        snapshot("05-journey-detail-scrolled")
        app.swipeUp()
        sleep(1)
        snapshot("06-journey-detail-bottom")

        // Back at the top, pull down to refresh the connection.
        app.swipeDown()
        app.swipeDown()
        sleep(1)
        let window = app.windows.firstMatch
        // Held down while it refreshes: the map must fill the top. The drag only returns once the spinner is
        // gone, so the picture is taken on a timer meanwhile.
        let meanwhile = Timer(timeInterval: 7, repeats: false) { _ in
            MainActor.assumeIsolated { ScreenshotTests.save(XCUIScreen.main.screenshot(), as: "06a-journey-refreshing") }
        }
        RunLoop.main.add(meanwhile, forMode: .common)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.4))
            .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.95)))
        if meanwhile.isValid { RunLoop.main.run(until: .now + 8) }
        let refreshed = app.descendants(matching: .any)["journeyUpdated"].firstMatch.waitForExistence(timeout: 40)
        snapshot("06b-journey-refreshed")
        XCTAssertTrue(refreshed, "pulling down did not refresh")

        // Check the connection off as taken, then look at it in the history.
        let took = app.buttons["tookTripButton"]
        XCTAssertTrue(took.waitForExistence(timeout: 5))
        took.tap()
        // Following the trip asks to send notifications.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        sleep(1)
        snapshot("07-journey-taken")

        app.tabBars.buttons["Today"].tap()
        let history = app.buttons["historyButton"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        history.tap()
        sleep(2)
        snapshot("08-history")
        app.swipeUp()
        sleep(1)
        snapshot("08b-history-more")

        let trip = app.buttons["takenTripRow"].firstMatch
        for _ in 0..<8 where !trip.exists || !trip.isHittable { app.swipeUp() }
        XCTAssertTrue(trip.waitForExistence(timeout: 5), "taken trip not listed")
        trip.tap()
        sleep(1)
        snapshot("09-history-trip")

        let change = app.buttons["changeExitButton"].firstMatch
        if change.waitForExistence(timeout: 3) {
            change.tap()
            sleep(1)
            snapshot("09b-history-change-exit")
        }
    }

    func test2Departures() {
        app.tabBars.buttons["Boards"].tap()
        sleep(4)
        snapshot("10-departures-home")

        app.buttons["searchStops"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Alexanderplatz")
        let result = app.buttons["placeResult"].firstMatch
        let resultFound = result.waitForExistence(timeout: 20)
        snapshot("11-departures-search")
        XCTAssertTrue(resultFound, "station search returned nothing")
        result.tap()

        let departure = app.buttons["departureRow"].firstMatch
        let found = departure.waitForExistence(timeout: 30)
        snapshot("12-departures-board")
        XCTAssertTrue(found, "no departures shown")

        app.swipeUp()
        sleep(1)
        snapshot("12b-departures-board-scrolled")

        app.swipeDown()
        let star = app.buttons["favouriteStar"]
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        star.tap()

        departure.tap()
        sleep(5)
        snapshot("13-trip-detail")
        let showMap = app.buttons["showTripMap"]
        for _ in 0..<6 where !showMap.exists || !showMap.isHittable { app.swipeUp() }
        if showMap.exists {
            showMap.tap()
            sleep(3)
            snapshot("13b-trip-detail-map")
        }

        back()
        back()
        XCTAssertTrue(app.descendants(matching: .any)["favouriteStopRow"].firstMatch.waitForExistence(timeout: 5),
                      "the starred stop is not listed")
        snapshot("14-departures-favourites")
        // Not kept for the other tests.
        app.descendants(matching: .any)["favouriteStopRow"].firstMatch.swipeLeft()
        let delete = app.buttons["Delete"]
        if delete.waitForExistence(timeout: 3) { delete.tap() }
    }

    func test3Map() {
        app.tabBars.buttons["Explore"].tap()
        sleep(12)
        snapshot("20-map")
        app.tap() // lets the interruption monitor handle a pending permission alert
        sleep(3)
        snapshot("21-map-later")
    }

    func test4Exits() {
        app.tabBars.buttons["Settings"].tap()
        openSettingsPage("advancedLink")
        let exits = app.buttons["exitsLink"]
        for _ in 0..<5 where !exits.exists || !exits.isHittable { app.swipeUp() }
        XCTAssertTrue(exits.waitForExistence(timeout: 5))
        exits.tap()
        sleep(1)
        snapshot("30-exits-list")

        // The editor first, while the list's toolbar is showing.
        app.navigationBars.buttons["Add"].tap()
        sleep(1)
        snapshot("32-exits-editor")
        app.buttons["Cancel"].tap()
        sleep(1)

        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 3) {
            search.tap()
            search.typeText("Hermannplatz")
            sleep(1)
            snapshot("30b-exits-search")
        }

        let platform = app.buttons["platformRow"].firstMatch
        XCTAssertTrue(platform.waitForExistence(timeout: 5), "no bundled exit data")
        platform.tap()
        sleep(1)
        snapshot("31-exits-detail")
        // The detail must stay open: it once closed again a moment after opening.
        sleep(3)
        XCTAssertTrue(app.staticTexts["Where to board"].waitForExistence(timeout: 3), "the exit detail closed again")

        app.swipeUp()
        sleep(1)
        snapshot("31b-exits-detail-exits")
    }

    func test5Commute() {
        app.tabBars.buttons["Settings"].tap()
        openSettingsPage("placesLink")
        sleep(1)
        snapshot("39-places")
        let add = app.buttons["addCommute"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        sleep(1)
        snapshot("40-commute-new")

        choosePlace(field: "commute-from", query: "Rathaus Neukölln")
        choosePlace(field: "commute-to", query: "Alexanderplatz")
        sleep(6) // the preview looks up the next connection
        snapshot("41-commute-editor")
        app.swipeUp()
        sleep(1)
        snapshot("41b-commute-editor-connection")
        app.swipeUp()
        sleep(1)
        snapshot("41c-commute-editor-alerts")

        app.buttons["saveCommute"].tap()
        // Saving with alerts on asks for notifications.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        sleep(1)
        snapshot("42-commute-settings")

        app.tabBars.buttons["Today"].tap()
        let card = app.descendants(matching: .any)["commuteCard"]
        // The tile only shows when the next trip is due within 24 hours; a weekday trip made in the
        // editor is not, on a Friday, Saturday or Sunday (the next one is Monday).
        let weekday = Calendar.current.component(.weekday, from: .now)
        if (2...5).contains(weekday) {
            XCTAssertTrue(card.waitForExistence(timeout: 10), "no commute card on Today")
        } else {
            _ = card.waitForExistence(timeout: 10)
        }
        sleep(6)
        snapshot("43-commute-today")
    }

    func test6LiveTrips() {
        // What the widgets and the Live Activity look like.
        app.tabBars.buttons["Settings"].tap()
        openSettingsPage("appearanceLink")
        let glance = app.buttons["glanceLink"]
        for _ in 0..<3 where !glance.exists { app.swipeUp() }
        XCTAssertTrue(glance.waitForExistence(timeout: 5))
        snapshot("50-settings-live-trips")
        glance.tap()
        XCTAssertTrue(app.descendants(matching: .any)["liveActivityPreview"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("50b-widgets-preview")
        app.swipeUp()
        sleep(1)
        snapshot("50c-widgets-preview-more")

        back()
        back()
        openSettingsPage("advancedLink")
        let lifts = app.buttons["liftStatusLink"]
        for _ in 0..<3 where !lifts.exists { app.swipeUp() }
        if lifts.waitForExistence(timeout: 5) {
            lifts.tap()
            XCTAssertTrue(app.descendants(matching: .any)["dbClientId"].waitForExistence(timeout: 5))
            sleep(1)
            snapshot("50d-lift-status-keys")
            app.navigationBars.buttons.firstMatch.tap()
        }

        // Route options, then results with fares and disruptions.
        app.tabBars.buttons["Routes"].tap()
        let options = app.buttons["routeOptionsButton"]
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.tap()
        XCTAssertTrue(app.navigationBars["Route options"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("51-route-options")
        app.swipeUp()
        sleep(1)
        snapshot("51b-route-options-more")
        app.buttons["routeOptionsDone"].tap()

        choosePlace(field: "fromField", query: "Hermannplatz")
        choosePlace(field: "toField", query: "Hauptbahnhof")
        app.buttons["searchButton"].tap()
        let journey = app.buttons["journeyRow"].firstMatch
        XCTAssertTrue(journey.waitForExistence(timeout: 30), "no journeys found")
        sleep(1)
        snapshot("52-results-fares")
        journey.tap()
        sleep(4)
        snapshot("53-journey-fare")

        // The trip ticked in test1 is followed on Today while it lasts.
        app.tabBars.buttons["Today"].tap()
        sleep(4)
        snapshot("54-today-live")
    }

    func test7OfflineAndHistory() {
        // The network map drawn from data in the app.
        app.tabBars.buttons["Explore"].tap()
        let offline = app.buttons["offlineMapButton"]
        XCTAssertTrue(offline.waitForExistence(timeout: 10))
        offline.tap()
        sleep(3)
        snapshot("60-offline-network")
        let map = app.descendants(matching: .any)["offlineNetworkMap"]
        if map.exists {
            map.doubleTap()
            sleep(1)
            map.doubleTap()
            sleep(1)
            snapshot("60b-offline-network-zoomed")
        }
        app.buttons["Done"].firstMatch.tap()

        // Walking limit and push notifications in Settings.
        app.tabBars.buttons["Settings"].tap()
        openSettingsPage("travelLink")
        let walkLimit = app.descendants(matching: .any)["maxWalkPicker"]
        for _ in 0..<4 where !walkLimit.exists { app.swipeUp() }
        sleep(1)
        snapshot("61-settings-walking-limit")
        back()
        openSettingsPage("advancedLink")
        let push = app.buttons["pushLink"]
        for _ in 0..<4 where !push.isHittable { app.swipeUp() }
        if push.waitForExistence(timeout: 5) {
            push.tap()
            sleep(1)
            snapshot("62-push-settings")
            app.navigationBars.buttons.firstMatch.tap()
        }

        // History with reliability, CO₂ and export.
        app.tabBars.buttons["Today"].tap()
        let history = app.buttons["historyButton"]
        for _ in 0..<4 where !history.exists { app.swipeUp() }
        if history.waitForExistence(timeout: 5) {
            history.tap()
            sleep(2)
            snapshot("63-history-co2")
            app.swipeUp()
            sleep(1)
            snapshot("63b-history-more")
        }
    }

    /// Every page of the recap, on made-up trips, moving by taps and swipes.
    func test8Recap() {
        app.terminate()
        app.launchArguments = ["-sampleTrips", "-skipWelcome"]
        app.launch()
        app.tabBars.buttons["Today"].tap()
        let history = app.buttons["historyButton"]
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        history.tap()
        let open = app.buttons["recapButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        snapshot("80-history-sample")
        open.tap()

        let progress = app.descendants(matching: .any)["recapProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        let right = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.6))
        let left = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.6))
        func at(_ page: Int) -> Bool {
            let shown = NSPredicate(format: "value == %@", "\(page) of 8")
            return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: progress)], timeout: 5) == .completed
        }
        for page in 1...8 {
            XCTAssertTrue(at(page), "page \(page) not shown, but \(String(describing: progress.value))")
            sleep(2)
            snapshot("81-recap-\(page)")
            if page < 8 { right.tap() }
        }
        left.tap()
        XCTAssertTrue(at(7), "a tap on the left did not go back")
        app.swipeRight()
        XCTAssertTrue(at(6), "a swipe did not go back")

        app.buttons["recapPeriod"].tap()
        let year = app.buttons["Year"]
        XCTAssertTrue(year.waitForExistence(timeout: 5))
        year.tap()
        XCTAssertTrue(at(1))
        right.tap()
        sleep(2)
        snapshot("82-recap-year")
        app.buttons["closeRecap"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5))
    }

    /// The three steps of a new install.
    func test9Welcome() {
        app.terminate()
        app.launchArguments = ["-welcome"]
        app.launch()
        let next = app.buttons["welcomeNext"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("90-welcome-location")
        next.tap()
        sleep(1)
        snapshot("91-welcome-places")
        next.tap()
        sleep(1)
        snapshot("92-welcome-notifications")
        next.tap()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10))
    }

    /// A followed trip whose change is missed: the warning and the other ways.
    func test9zAnotherWay() {
        app.terminate()
        app.launchArguments = ["-skipWelcome", "-sampleBreak"]
        app.launch()
        app.tabBars.buttons["Today"].tap()
        let find = app.buttons["findAnotherWay"]
        XCTAssertTrue(find.waitForExistence(timeout: 10), "no warning for the missed change")
        sleep(2)
        snapshot("93-today-missed-change")
        find.tap()
        let take = app.buttons["takeInstead"].firstMatch
        let found = take.waitForExistence(timeout: 40)
        snapshot("94-another-way")
        XCTAssertTrue(found, "no other connection offered")
    }

    // MARK: Helpers

    private func openSettingsPage(_ link: String) {
        let button = app.buttons[link]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(link) not shown")
        for _ in 0..<3 where !button.isHittable { app.swipeUp() }
        button.tap()
    }

    private func back() {
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
    }

    private func choosePlace(field: String, query: String) {
        app.buttons[field].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(query)
        let result = app.buttons["placeResult"].firstMatch
        let found = result.waitForExistence(timeout: 20)
        if !found { snapshot("error-search-\(field)") }
        XCTAssertTrue(found, "no search results for \(query)")
        result.tap()
    }

    private func snapshot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        Self.save(screenshot, as: name)
    }

    private static func save(_ screenshot: XCUIScreenshot, as name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: url)
    }
}
