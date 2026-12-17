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
    /// step even when they are on screen, so tap by coordinate. The point is measured once and
    /// anchored to the app window: a coordinate anchored to a menu item is looked up again while
    /// the tap is delivered, and once the menu closes that lookup gives an infinite point.
    private func press(_ element: XCUIElement) {
        if let point = centre(of: element) {
            tap(point)
        } else if element.isHittable {
            element.tap()
        } else {
            XCTFail("\(element) has no position on screen")
        }
    }

    /// The element's centre in app coordinates. On a slow runner a menu item can exist before it
    /// has a frame (the menu is still being laid out), so wait up to five seconds for one.
    private func centre(of element: XCUIElement) -> CGPoint? {
        func usable(_ f: CGRect) -> Bool { f.width > 0 && f.height > 0 && f.midX.isFinite && f.midY.isFinite }
        let deadline = Date().addingTimeInterval(5)
        var frame = element.frame
        while !usable(frame) && Date() < deadline {
            usleep(250_000)
            frame = element.frame
        }
        return usable(frame) ? CGPoint(x: frame.midX, y: frame.midY) : nil
    }

    private func tap(_ point: CGPoint) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
    }

    /// Picks an item from a toolbar menu. If the item never gets a position on screen (seen on the
    /// Intel Mac runner), the menu is closed with a tap on the status bar and opened again, up to
    /// three times, so a stuck menu cannot block the rest of the test.
    @discardableResult
    private func choose(_ label: String, from menu: XCUIElement, menuIsOpen: Bool = false) -> Bool {
        var open = menuIsOpen
        for _ in 0..<3 {
            if !open { press(menu); sleep(1) }
            open = false
            let item = app.buttons[label]
            if item.waitForExistence(timeout: 5), let point = centre(of: item) {
                tap(point)
                return true
            }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.01)).tap()
            sleep(1)
        }
        XCTFail("menu item \(label) could not be tapped")
        return false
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
            choose("Save to Library", from: menu, menuIsOpen: true)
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

    /// Writing a sheet by hand: new blank sheet → type frets at the TAB cursor → undo →
    /// write on the staff → select and copy → song settings.
    func testSheetEditor() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        tab("Library")
        let add = app.buttons["Add song"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "Library + menu missing")
        press(add)
        XCTAssertTrue(app.buttons["Import Sheet (MusicXML / MIDI)…"].waitForExistence(timeout: 5), "import item missing")
        choose("New Blank Sheet", from: add, menuIsOpen: true)

        // The blank sheet opens in the Studio with edit mode on and the fret keypad showing.
        let fret5 = app.buttons["Fret 5"]
        XCTAssertTrue(fret5.waitForExistence(timeout: 10), "fret keypad missing")
        let info = app.descendants(matching: .any)["cursorInfo"].firstMatch
        XCTAssertTrue(info.exists, "cursor info missing")
        fret5.tap()
        app.buttons["Fret 7"].tap()
        app.buttons["Cursor back"].tap()
        XCTAssertTrue(info.label.contains("fret 7"), "typed fret not at the cursor: \(info.label)")
        app.buttons["Cursor back"].tap()
        XCTAssertTrue(info.label.contains("fret 5"), "first fret not written: \(info.label)")
        shot("18-editor-typed")

        // Two-digit fret: 10+ then 2 replaces the note at the cursor with fret 12.
        app.buttons["Frets 10 to 19"].tap()
        app.buttons["Fret 12"].tap()
        app.buttons["Cursor back"].tap()
        XCTAssertTrue(info.label.contains("fret 12"), "fret 12 not written: \(info.label)")
        app.buttons["Undo"].tap()
        XCTAssertTrue(info.label.contains("fret 5"), "undo did not restore fret 5: \(info.label)")

        // Tap the staff above the notes to write a pitch there.
        let score = app.descendants(matching: .any)["Score and guitar tab"].firstMatch
        if score.exists {
            score.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.12)).tap()
            sleep(1)
            shot("19-editor-staff-tap")
        }

        // Select, copy and finish.
        app.buttons["Select notes"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["selectionCount"].waitForExistence(timeout: 5), "selection bar missing")
        app.buttons["Copy selection"].tap()
        app.buttons["Finish selecting"].tap()
        XCTAssertTrue(app.buttons["Paste at cursor"].waitForExistence(timeout: 5), "paste not offered after copying")

        // Song settings sheet.
        let menu = app.buttons["Song menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        choose("Song Settings", from: menu)
        XCTAssertTrue(app.navigationBars["Song Settings"].waitForExistence(timeout: 5), "song settings did not open")
        shot("20-song-settings")
        app.buttons["Cancel"].tap()

        // Leaving edit mode shows the normal read view again.
        app.buttons["Edit mode"].tap()
        XCTAssertFalse(app.buttons["Fret 5"].waitForExistence(timeout: 2), "keypad still shown after leaving edit mode")
    }

    /// Chord Finder: name a tapped shape (G on B), read typed names (Asus9, B11add9, Cmaj7) and open a shape.
    func testChordFinder() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        let open = app.buttons["openChordFinder"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "Chord Finder entry missing on Home")
        open.tap()
        XCTAssertTrue(app.navigationBars["Chord Finder"].waitForExistence(timeout: 10), "Chord Finder did not open")

        let symbol = app.staticTexts["chordSymbol"]
        XCTAssertTrue(symbol.waitForExistence(timeout: 5), "chord name missing")
        XCTAssertEqual(symbol.label, "C", "the starting shape x32010 is a C chord")
        shot("21-chord-frets-c")

        // Build x20003 string by string: G with B in the bass, said "G on B".
        app.buttons["clearChord"].tap()
        app.buttons["fret_5_2"].tap()
        app.buttons["nut_4"].tap()
        app.buttons["nut_3"].tap()
        app.buttons["nut_2"].tap()
        app.buttons["fret_1_3"].tap()
        XCTAssertEqual(app.staticTexts["chordShape"].label, "Shape x20003")
        XCTAssertEqual(symbol.label, "G/B")
        XCTAssertTrue(app.staticTexts["chordOnName"].label.contains("G on B"), app.staticTexts["chordOnName"].label)
        app.buttons["playChord"].tap()
        shot("22-chord-frets-g-on-b")

        // Name mode: Asus9 is read two ways.
        let name = app.segmentedControls.buttons["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), "mode switch missing")
        name.tap()
        let first = app.staticTexts["readingSymbol_0"]
        XCTAssertTrue(first.waitForExistence(timeout: 5), "no reading for Asus9")
        XCTAssertEqual(first.label, "A9sus4")
        XCTAssertEqual(app.staticTexts["readingSymbol_1"].label, "Asus2")
        shot("23-chord-name-asus9")

        app.buttons["example_B11add9"].tap()
        XCTAssertEqual(first.label, "B11")
        XCTAssertEqual(app.staticTexts["readingSymbol_1"].label, "Badd9add11")
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "already contains the 9th")).firstMatch
        XCTAssertTrue(note.exists, "the redundant add9 is not explained")
        shot("24-chord-name-b11add9")

        app.buttons["example_G on B"].tap()
        XCTAssertEqual(first.label, "G/B")
        XCTAssertFalse(app.staticTexts["readingSymbol_1"].exists)

        // Type a name, hear its first shape and open it on the fretboard.
        let field = app.textFields["chordNameField"]
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Cmaj7\n")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "Cmaj7")
        let shape = app.buttons["voicing_0_0"]
        XCTAssertTrue(shape.waitForExistence(timeout: 5), "no shapes for Cmaj7")
        shape.tap()
        let openShape = app.buttons["openOnFretboard_0"]
        XCTAssertTrue(openShape.waitForExistence(timeout: 5), "open-on-fretboard button missing")
        shot("25-chord-name-cmaj7")
        openShape.tap()
        XCTAssertTrue(symbol.waitForExistence(timeout: 5))
        XCTAssertEqual(symbol.label, "Cmaj7")
        shot("26-chord-frets-cmaj7")
    }
}
