import XCTest

/// These tests run the source app in a simulator. They do not verify iPhone audio/routes/signing.
final class PhanAnhKhoiUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--uitest-reset"]
    }

    private func launch(fixture: Bool = false) {
        if fixture { app.launchArguments.append("--uitest-fixture") }
        app.launch()
        XCTAssertTrue(app.buttons["tab.library"].waitForExistence(timeout: 15))
    }

    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<6 {
            let tab = app.buttons["tab.library"]
            let mini = app.buttons["miniPlayer.open"]
            let contentBottom = mini.exists && mini.isHittable ? mini.frame.minY - 12 : (tab.exists ? tab.frame.minY - 12 : app.frame.maxY - 44)
            let navigation = app.navigationBars.firstMatch
            let contentTop = navigation.exists ? navigation.frame.maxY + 4 : app.frame.minY + 60
            if element.exists && element.isHittable && element.frame.minY >= contentTop && element.frame.maxY <= contentBottom {
                return
            }
            // AX can call a partially offscreen row hittable below our floating controls.
            // Scroll the actual content container until the whole control is in its usable area.
            let collection = app.collectionViews.firstMatch
            let above = element.exists && element.frame.minY < contentTop
            if collection.exists {
                if above { collection.swipeDown() } else { collection.swipeUp() }
            } else {
                if above { app.scrollViews.firstMatch.swipeDown() } else { app.scrollViews.firstMatch.swipeUp() }
            }
        }
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func assertTouchTarget(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.exists, file: file, line: line)
        XCTAssertTrue(element.isHittable, file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44, file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44, file: file, line: line)
        XCTAssertFalse(element.label.isEmpty, file: file, line: line)
    }

    func testEmptyLibraryTabsAndSearch() {
        // Includes cold app/automation/keyboard startup on the hosted simulator, not a UI speed gate.
        executionTimeAllowance = 300
        launch()
        assertTouchTarget(app.buttons["library.import"])
        XCTAssertFalse(app.buttons["miniPlayer.open"].exists)
        for id in ["tab.library", "tab.search", "tab.playlists", "tab.profile"] {
            assertTouchTarget(app.buttons[id])
        }
        app.buttons["tab.search"].tap()
        let search = app.textFields["search.field"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("No matching local song")
        // The Search tab switches content and accepts input; it is not just a cosmetic highlight.
        XCTAssertEqual(search.value as? String, "No matching local song")
        app.buttons["tab.playlists"].tap()
        XCTAssertTrue(app.buttons["playlist.create"].waitForExistence(timeout: 5))
        app.buttons["tab.library"].tap()
        XCTAssertTrue(app.buttons["library.import"].waitForExistence(timeout: 5))
    }

    func testProfileHasNewIdentityAndAcknowledgments() {
        launch()
        app.buttons["tab.profile"].tap()
        let title = app.staticTexts["profile.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Phan Anh Khôi")
        let oldBrand = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "milyan"))
        XCTAssertEqual(oldBrand.count, 0)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "M")).count, 0)
        attachScreenshot("Profile — original identity")
        let acknowledgments = app.buttons["settings.acknowledgments"]
        // List creates offscreen rows lazily; scroll before waiting for the row to exist.
        scrollTo(acknowledgments)
        XCTAssertTrue(acknowledgments.waitForExistence(timeout: 5))
        assertTouchTarget(acknowledgments)
        acknowledgments.tap()
        XCTAssertTrue(app.navigationBars["Acknowledgments & license"].waitForExistence(timeout: 10))
        let notice = app.descendants(matching: .any)["legal.notice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(notice.label.contains("GPL"))
    }

    func testSettingsThemeSelectionPersists() {
        launch()
        app.buttons["tab.profile"].tap()
        var theme = app.buttons["settings.theme"]
        XCTAssertTrue(theme.waitForExistence(timeout: 5))
        scrollTo(theme)
        assertTouchTarget(theme)
        theme.tap()
        let dark = app.buttons["Dark"].firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout: 5))
        dark.tap()
        XCTAssertTrue((theme.label + " " + String(describing: theme.value ?? "")).contains("Dark"))
        attachScreenshot("Profile — selected dark appearance")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["tab.profile"].waitForExistence(timeout: 10))
        app.buttons["tab.profile"].tap()
        theme = app.buttons["settings.theme"]
        XCTAssertTrue(theme.waitForExistence(timeout: 5))
        XCTAssertTrue((theme.label + " " + String(describing: theme.value ?? "")).contains("Dark"))
        theme.tap()
        let system = app.buttons["System"].firstMatch
        XCTAssertTrue(system.waitForExistence(timeout: 5))
        system.tap()
        XCTAssertTrue((theme.label + " " + String(describing: theme.value ?? "")).contains("System"))
    }

    func testFixtureMiniPlayerFullPlayerPlaybackAndAppGain() {
        launch(fixture: true)
        // A real generated WAV is imported through the same storage path as Files imports.
        let track = app.buttons.matching(NSPredicate(format: "label == %@", "Test Tone One")).firstMatch
        scrollTo(track)
        XCTAssertTrue(track.waitForExistence(timeout: 20))
        // Rows explain and disable playback until the whole import operation is finished.
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: track)
        waitForExpectations(timeout: 20)
        track.tap()
        let mini = app.buttons["miniPlayer.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        assertTouchTarget(mini)
        mini.tap()
        let toggle = app.buttons["player.playPause"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        assertTouchTarget(toggle)
        XCTAssertTrue(toggle.isEnabled)
        let playing = NSPredicate(format: "label == %@", "Pause")
        expectation(for: playing, evaluatedWith: toggle)
        waitForExpectations(timeout: 5)
        toggle.tap()
        let paused = NSPredicate(format: "label == %@", "Play")
        expectation(for: paused, evaluatedWith: toggle)
        waitForExpectations(timeout: 5)
        let seek = app.sliders["player.seek"]
        XCTAssertTrue(seek.exists)
        XCTAssertTrue(seek.isEnabled)
        seek.adjust(toNormalizedSliderPosition: 0.5)
        let seekValue = seek.value as? String ?? ""
        XCTAssertTrue(seekValue.contains("0:30") || seekValue.contains("0:29") || seekValue.contains("0:31"),
                      "Seeking a paused 60-second fixture should display approximately 30 seconds; got \(seekValue)")
        let volume = app.sliders["player.volume"]
        XCTAssertTrue(volume.exists)
        XCTAssertTrue(volume.isEnabled)
        scrollTo(volume)
        for (gain, percentage) in [(0.0, 0.0), (0.5, 50.0), (1.0, 100.0)] {
            volume.adjust(toNormalizedSliderPosition: gain)
            let text = (volume.value as? String ?? "").replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            guard let actualPercentage = Double(text) else {
                XCTFail("Expected an app-gain percentage, got \(text)")
                return
            }
            // XCUI normalized dragging can round by one percentage point.
            XCTAssertEqual(actualPercentage, percentage, accuracy: 1)
        }
        attachScreenshot("Now Playing — separate seek and app gain")
        // Audio unit tests check actual per-player gain. Hardware volume requires a real iPhone.
        scrollTo(app.buttons["player.queue"])
        app.buttons["player.queue"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Test Tone One")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["queue.dismiss"].tap()
        app.buttons["player.dismiss"].tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["miniPlayer.playPause"].label, "Play")
        mini.tap()
        app.buttons["player.next"].tap()
        XCTAssertTrue(app.staticTexts["Test Tone Two"].waitForExistence(timeout: 5))
        let nextToggle = app.buttons["player.playPause"]
        expectation(for: NSPredicate(format: "label == %@", "Pause"), evaluatedWith: nextToggle)
        waitForExpectations(timeout: 5)
        nextToggle.tap()
        expectation(for: NSPredicate(format: "label == %@", "Play"), evaluatedWith: nextToggle)
        waitForExpectations(timeout: 5)
        // Previous restarts the current song after 3 seconds. Establish the prior-song
        // precondition explicitly instead of relying on XCTest action latency.
        let nextSeek = app.sliders["player.seek"]
        scrollTo(nextSeek)
        nextSeek.adjust(toNormalizedSliderPosition: 0)
        XCTAssertTrue((nextSeek.value as? String ?? "").hasPrefix("0:00"))
        app.buttons["player.previous"].tap()
        XCTAssertTrue(app.staticTexts["Test Tone One"].waitForExistence(timeout: 5))
    }

    func testPlaylistFavoriteAndPositionSurviveRelaunchWithoutSeeding() {
        executionTimeAllowance = 300
        launch(fixture: true)
        let first = app.buttons.matching(NSPredicate(format: "label == %@", "Test Tone One")).firstMatch
        scrollTo(first)
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: first)
        waitForExpectations(timeout: 20)
        app.buttons["tab.playlists"].tap()
        app.buttons["playlist.create"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("Offline Mix")
        app.alerts.buttons["Save"].tap()
        let playlist = app.staticTexts["Offline Mix"].firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        playlist.tap()
        let add = app.buttons["playlist.addSongs"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        for title in ["Test Tone One", "Test Tone Two"] {
            // A newly added song also creates an underlying playlist playback row with
            // the same label. Scope this query to the Add control's stable identity.
            let song = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "playlist.addTrack.", title)).firstMatch
            XCTAssertTrue(song.waitForExistence(timeout: 5))
            song.tap()
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Add playlist song — " + title
            hierarchy.lifetime = .keepAlways
            self.add(hierarchy)
            expectation(for: NSPredicate(format: "enabled == false AND value == %@", "Already added"), evaluatedWith: song)
            waitForExpectations(timeout: 10)
            XCTAssertFalse(song.isEnabled, "A song already in the playlist must explain its unavailable Add action")
        }
        app.buttons["playlist.addDone"].tap()
        app.buttons["playlist.play"].tap()
        let mini = app.buttons["miniPlayer.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        mini.tap()
        let toggle = app.buttons["player.playPause"]
        expectation(for: NSPredicate(format: "label == %@", "Pause"), evaluatedWith: toggle)
        waitForExpectations(timeout: 5)
        toggle.tap()
        let seek = app.sliders["player.seek"]
        scrollTo(seek)
        seek.adjust(toNormalizedSliderPosition: 0.5)
        scrollTo(app.buttons["player.favorite"])
        app.buttons["player.favorite"].tap()
        XCTAssertEqual(app.buttons["player.favorite"].label, "Remove from Favorites")
        app.buttons["player.dismiss"].tap()
        // Global controls must remain touchable from the pushed playlist detail.
        assertTouchTarget(app.buttons["tab.search"])
        app.buttons["tab.search"].tap()
        XCTAssertTrue(app.textFields["search.field"].waitForExistence(timeout: 5))
        app.terminate()
        // This mode selects the same isolated sandbox but never seeds or imports fixtures.
        app.launchArguments.removeAll { $0 == "--uitest-reset" || $0 == "--uitest-fixture" }
        app.launchArguments.append("--uitest-restore-fixture")
        app.launch()
        XCTAssertTrue(app.buttons["miniPlayer.open"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.buttons["miniPlayer.playPause"].label, "Play")
        app.buttons["miniPlayer.open"].tap()
        XCTAssertTrue(app.buttons["player.favorite"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["player.favorite"].label, "Remove from Favorites")
        let restored = app.sliders["player.seek"].value as? String ?? ""
        XCTAssertTrue(restored.contains("0:29") || restored.contains("0:30") || restored.contains("0:31"), "Restored paused position: \(restored)")
        app.buttons["player.dismiss"].tap()
        app.buttons["tab.playlists"].tap()
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        playlist.tap()
        for title in ["Test Tone One", "Test Tone Two"] {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch.waitForExistence(timeout: 5))
        }
        attachScreenshot("Restored offline playlist — no fixture reseeding")
    }

}
