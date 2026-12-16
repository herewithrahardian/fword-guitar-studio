import XCTest

/// Drives the real app through every page on the simulator and keeps a screenshot of each,
/// so the UI can be checked without a Mac. It also checks the main flow end to end:
/// generate (on-device generator) → Studio score → play → practice → save → library.
final class ScreenshotTourTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        // A fresh simulator has no AI server address set, so the app uses its on-device generator.
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Taps the element's centre. Toolbar menus on iOS 26 can fail XCUITest's "scroll to visible"
    /// step even when they are on screen, so tap by coordinate.
    private func press(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func tab(_ name: String) {
        let button = app.tabBars.buttons[name]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "tab \(name) missing")
        button.tap()
    }

    func testTourOfAllPages() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        shot("01-home")

        tab("Studio")
        shot("02-studio-empty")

        tab("Generate")
        shot("03-generate-top")
        app.swipeUp()
        shot("04-generate-bottom")

        let generate = app.buttons["GENERATE MELODY"]
        XCTAssertTrue(generate.waitForExistence(timeout: 10))
        generate.tap()

        // Generation switches to the Studio tab and shows the score plus the transport bar.
        let play = app.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 60), "Studio did not open after generating")
        XCTAssertTrue(app.otherElements["Score and guitar tab"].exists || app.descendants(matching: .any)["Score and guitar tab"].exists)
        shot("05-studio-score")

        play.tap()
        sleep(3)
        shot("06-studio-playing")
        let pause = app.buttons["Pause"]
        XCTAssertTrue(pause.exists, "Play did not start playback")
        if pause.exists { pause.tap() }

        // Tap a note in the score to open the editor.
        let score = app.descendants(matching: .any)["Score and guitar tab"].firstMatch
        if score.exists {
            // Every generated melody is different, so a fixed point can land between notes.
            // Walk across the first system until a tap hits a note or rest.
            let closeEditor = app.buttons["Close editor"]
            for dx in stride(from: 0.15, through: 0.9, by: 0.05) where !closeEditor.exists {
                score.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.18)).tap()
                _ = closeEditor.waitForExistence(timeout: 1)
            }
            shot("07-studio-note-editor")
            XCTAssertTrue(closeEditor.exists, "tapping the score did not open the editor")
            if closeEditor.exists { closeEditor.tap() }
        }

        let practice = app.buttons["Practice mode"]
        if practice.waitForExistence(timeout: 5) {
            practice.tap()
            sleep(1)
            shot("08-practice")
            let close = app.buttons["Close practice mode"]
            if close.waitForExistence(timeout: 5) { close.tap() }
        } else {
            XCTFail("Practice mode button missing")
        }

        let menu = app.buttons["Song menu"]
        if menu.waitForExistence(timeout: 5) {
            press(menu)
            sleep(1)
            shot("09-studio-menu")
            let save = app.buttons["Save to Library"]
            if save.waitForExistence(timeout: 5) { press(save) } else { XCTFail("Save to Library missing") }
        } else {
            XCTFail("Song menu missing")
        }

        tab("Library")
        sleep(1)
        shot("10-library")
        XCTAssertFalse(app.staticTexts["No saved melodies"].exists, "saved song did not appear in the library")

        tab("Settings")
        shot("11-settings")
        app.swipeUp()
        shot("12-settings-bottom")

        tab("Studio")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        shot("13-studio-landscape")
        XCUIDevice.shared.orientation = .portrait
    }

    /// Picking a player influence shows its traits and still generates a melody on the device.
    func testPlayerInfluence() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        tab("Generate")
        let picker = app.buttons["influencePicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "influence picker missing")
        picker.tap()
        let option = app.buttons["Prog Shred · John Petrucci"]
        XCTAssertTrue(option.waitForExistence(timeout: 5), "influence options missing")
        option.tap()
        XCTAssertTrue(app.staticTexts["influenceTraits"].waitForExistence(timeout: 5), "traits not shown")
        shot("17-generate-influence")
        let generate = app.buttons["GENERATE MELODY"]
        XCTAssertTrue(generate.waitForExistence(timeout: 10))
        generate.tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 60), "Studio did not open after generating with an influence")
    }

    /// The Generate page's other modes: audio → melody and link inspiration.
    func testGenerateModes() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        tab("Generate")
        let modes = app.segmentedControls["generateMode"]
        XCTAssertTrue(modes.waitForExistence(timeout: 10), "mode picker missing")

        modes.buttons["Audio"].tap()
        XCTAssertTrue(app.buttons["recordButton"].waitForExistence(timeout: 5), "record button missing")
        XCTAssertTrue(app.buttons["importAudioButton"].exists, "import button missing")
        shot("14-generate-audio")

        app.segmentedControls["audioSource"].buttons["Full band"].tap()
        sleep(1)
        // No server on a fresh simulator: the full band is processed on the iPhone (record or import).
        XCTAssertTrue(app.buttons["recordButton"].exists, "full band can be recorded on the device")
        XCTAssertTrue(app.buttons["importAudioButton"].isEnabled, "full band can be imported on the device")
        app.segmentedControls["fullSongProcessor"].buttons["F WORD server"].tap()
        sleep(1)
        XCTAssertFalse(app.buttons["importAudioButton"].isEnabled, "server upload needs a server")
        app.segmentedControls["fullSongProcessor"].buttons["This iPhone"].tap()
        shot("15-generate-full-song")

        modes.buttons["Link"].tap()
        XCTAssertTrue(app.textFields["linkField"].waitForExistence(timeout: 5), "link field missing")
        shot("16-generate-link")

        modes.buttons["Parameters"].tap()
        XCTAssertTrue(app.buttons["GENERATE MELODY"].waitForExistence(timeout: 5))
    }
}
