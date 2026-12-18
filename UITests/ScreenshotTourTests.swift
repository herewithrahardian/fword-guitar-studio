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
        let linkField = app.textFields["linkField"]
        XCTAssertTrue(linkField.waitForExistence(timeout: 5), "link field missing")
        // No server here: the phone reads the link itself and the built-in rules use the
        // description. (This video id does not exist, so YouTube shares no details.)
        let describe = app.descendants(matching: .any)["linkDescription"].firstMatch
        XCTAssertTrue(describe.waitForExistence(timeout: 5), "description field missing")
        describe.tap()
        describe.typeText("slow sad blues in A minor")
        linkField.tap()
        linkField.typeText("https://youtu.be/zzzzzzzzzz0\n")
        let suggest = app.buttons["suggestFromLink"]
        XCTAssertTrue(reveal(suggest), "suggest button missing")
        XCTAssertTrue(suggest.isEnabled, "link suggestions must work without a server")
        suggest.tap()
        let reasons = app.descendants(matching: .any)["linkReasons"].firstMatch
        XCTAssertTrue(reasons.waitForExistence(timeout: 20), "no suggestion from the link and description")
        XCTAssertTrue(reasons.label.contains("Genre: Blues"), reasons.label)
        shot("16-generate-link")
        let use = app.buttons["useLinkSettings"]
        XCTAssertTrue(reveal(use), "use settings button missing")
        shot("16b-generate-link-suggestion")
        use.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Settings suggested from'")).firstMatch
            .waitForExistence(timeout: 5), "link settings were not applied")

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

        // The New Blank Sheet card on Home opens a fresh, empty sheet in edit mode as well.
        tab("Home")
        let homeBlank = app.buttons["homeNewBlankSheet"]
        XCTAssertTrue(homeBlank.waitForExistence(timeout: 10), "New Blank Sheet card missing on Home")
        homeBlank.tap()
        XCTAssertTrue(app.buttons["Fret 5"].waitForExistence(timeout: 10), "the Home card did not open a sheet in edit mode")
        let fresh = app.descendants(matching: .any)["cursorInfo"].firstMatch
        XCTAssertTrue(fresh.waitForExistence(timeout: 5), "cursor info missing on the new sheet")
        XCTAssertTrue(fresh.label.contains("Rest"), "the new sheet is not empty: \(fresh.label)")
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

    /// Scrolls until the element can be tapped (Form rows below the fold are created lazily).
    /// Slow drags along the left margin, with a hold at the end so the list does not fling past
    /// a row in the middle of a long form; down first, then back up.
    @discardableResult
    /// Scrolls until `element` is on screen. `downFirst` looks further down the page first
    /// (the finger moves up); pass false for something above the current position.
    private func reveal(_ element: XCUIElement, drags: Int = 14, downFirst: Bool = true) -> Bool {
        if element.exists && element.isHittable { return true }
        for up in [downFirst, !downFirst] {
            for _ in 0..<drags {
                scroll(up: up)
                if element.exists && element.isHittable { return true }
            }
        }
        return element.exists && element.isHittable
    }

    private func scroll(up: Bool) {
        let window = app.windows.firstMatch
        let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: up ? 0.68 : 0.36))
        let to = window.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: up ? 0.36 : 0.68))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
        usleep(250_000)
    }

    /// Like `reveal`, then scrolls until the element is clear of the bars fixed at the top
    /// (title, mode picker) and bottom (`bottomBar`, e.g. GENERATE MELODY) of the screen. A row
    /// under such a bar still counts as hittable, but a tap there presses the bar instead.
    private func revealClear(_ element: XCUIElement, bottomBar: XCUIElement, topBar: XCUIElement? = nil) -> Bool {
        guard reveal(element) else { return false }
        let window = app.windows.firstMatch.frame
        let bottom = (bottomBar.exists ? bottomBar.frame.minY : window.maxY - 160) - 12
        // Generate pins its title and the Parameters/Audio/Link picker (about 150 points).
        let top = topBar.map { $0.exists ? $0.frame.maxY + 12 : window.minY + 160 } ?? window.minY + 215
        for _ in 0..<6 {
            let f = element.frame
            if f.maxY > bottom { scroll(up: true) } else if f.minY < top { scroll(up: false) } else { break }
        }
        let f = element.frame
        return element.exists && f.maxY <= bottom && f.minY >= top
    }

    /// Chord pad: choose chords on Generate (pads, typed chord), generate over them, then change a
    /// chord in the Studio with the melody following, and replace the whole progression.
    func testChordPadAndChordChange() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        tab("Generate")
        // Every tap on the form first moves its target clear of GENERATE MELODY.
        let generateBar = app.buttons["GENERATE MELODY"]
        let mode = app.segmentedControls["chordSource"]
        XCTAssertTrue(reveal(mode), "chord section missing on Generate")
        XCTAssertTrue(reveal(app.buttons["progressionChord.0"]), "Auto chord preview missing")
        XCTAssertTrue(revealClear(mode, bottomBar: generateBar))
        mode.buttons["Choose chords"].tap()
        XCTAssertTrue(app.buttons["progressionChord.0"].waitForExistence(timeout: 5), "choosing chords did not start from a preset")

        let clear = app.buttons["progressionClear"]
        XCTAssertTrue(revealClear(clear, bottomBar: generateBar))
        clear.tap()
        // E minor (the default key): i, bVI, iv, then the borrowed V7.
        for symbol in ["Em", "C", "Am", "B7"] {
            let pad = app.buttons["chordPad.\(symbol)"]
            XCTAssertTrue(revealClear(pad, bottomBar: generateBar), "pad \(symbol) missing")
            pad.tap()
        }
        // The four pads made four chords (the strip is above the pads).
        let fourth = app.buttons["progressionChord.3"]
        XCTAssertTrue(reveal(fourth, downFirst: false), "the pads did not add four chords")
        XCTAssertTrue(fourth.label.contains("B7"), fourth.label)
        XCTAssertFalse(app.buttons["progressionChord.4"].exists, "more than four chords after the pads")

        let field = app.textFields["chordTextField"]
        XCTAssertTrue(revealClear(field, bottomBar: generateBar), "chord text field missing")
        field.tap()
        field.typeText("Dsus4")
        let add = app.buttons["chordTextAdd"]
        XCTAssertTrue(add.waitForExistence(timeout: 5) && add.isEnabled, "Add is not enabled after typing")
        add.tap()
        shot("26a-chord-typed")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'is not a chord symbol'")).firstMatch.exists,
                       "Dsus4 was not read as a chord")
        // Close the keyboard (Return on the now empty field adds nothing) so scrolling works.
        if app.keyboards.firstMatch.exists { field.typeText("\n") }
        let fifth = app.buttons["progressionChord.4"]
        XCTAssertTrue(reveal(fifth, downFirst: false), "typed chord not added")
        XCTAssertTrue(fifth.label.contains("Dsus4"), fifth.label)
        XCTAssertTrue(app.buttons["progressionChord.3"].label.contains("B7"), app.buttons["progressionChord.3"].label)
        shot("26-generate-chord-pad")
        let play = app.buttons["progressionPlay"]
        if revealClear(play, bottomBar: generateBar) {
            play.tap()
            sleep(1)
            if play.exists && play.isHittable { play.tap() }
        }

        let generate = app.buttons["GENERATE MELODY"]
        XCTAssertTrue(generate.waitForExistence(timeout: 5))
        generate.tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 60), "Studio did not open after generating")
        XCTAssertTrue(app.buttons["Chord pad"].exists, "chord pad toggle missing for a song with chords")
        shot("27-studio-chords")

        // Tapping a chord symbol above the staff opens Change Chord. Each symbol is an
        // accessibility element over the canvas; tap its centre (the canvas takes the touch).
        let score = app.descendants(matching: .any)["Score and guitar tab"].firstMatch
        let changeBar = app.navigationBars["Change Chord"]
        let firstChord = app.descendants(matching: .any)["scoreChord.Em"].firstMatch
        if firstChord.waitForExistence(timeout: 5) {
            firstChord.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            _ = changeBar.waitForExistence(timeout: 3)
        }
        if !changeBar.exists && score.exists {
            outer: for dy in stride(from: 0.02, through: 0.12, by: 0.01) {
                for dx in [0.12, 0.2, 0.3] {
                    score.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy)).tap()
                    if changeBar.waitForExistence(timeout: 1) { break outer }
                    // A miss can open the note editor; close it before the next try.
                    if app.buttons["Close editor"].exists { app.buttons["Close editor"].tap() }
                }
            }
        }
        if changeBar.exists {
            shot("28-change-chord-from-score")
            app.buttons["Done"].tap()
            sleep(1)
        } else {
            XCTFail("tapping the chord row did not open Change Chord")
        }

        // The song menu lists the chords; change the first Em to G with the melody following.
        let menu = app.buttons["Song menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        choose("Chords…", from: menu)
        XCTAssertTrue(app.navigationBars["Chords"].waitForExistence(timeout: 5), "chord list did not open")
        let row = app.buttons["chordRow.Em"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Em missing from the chord list")
        shot("29-chord-list")
        row.tap()
        XCTAssertTrue(changeBar.waitForExistence(timeout: 5), "Change Chord did not open from the list")
        let apply = app.buttons["chordChangeApply"]
        let g = app.buttons["chordPad.G"]
        XCTAssertTrue(revealClear(g, bottomBar: apply, topBar: changeBar), "pad G missing")
        g.tap()
        XCTAssertTrue(reveal(apply), "apply button missing")
        XCTAssertTrue(apply.label.contains("Em → G"), apply.label)
        apply.tap()
        // The form scrolls to the report below the Apply button.
        let report = app.staticTexts["chordChangeReport"]
        if report.waitForExistence(timeout: 5) || reveal(report, drags: 4) {
            XCTAssertTrue(report.label.contains("Em → G"), report.label)
        } else {
            // Say what is on screen instead, to tell a failed change from a page that closed.
            shot("30x-no-report")
            var seen: [String] = []
            seen.append("navigation bars: " + app.navigationBars.allElementsBoundByIndex.map(\.identifier).joined(separator: ", "))
            seen.append("chord gone: \(app.staticTexts["This chord is no longer in the song."].exists)")
            seen.append("apply: " + (apply.exists ? apply.label : "not shown"))
            let error = app.staticTexts["chordChangeError"]
            if error.exists { seen.append("error: " + error.label) }
            XCTFail("no report after changing the chord; " + seen.joined(separator: "; "))
        }
        shot("30-chord-changed")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Replace the whole progression with a preset.
        let replace = app.buttons["replaceProgression"]
        XCTAssertTrue(reveal(replace), "replace progression missing")
        replace.tap()
        let presets = app.buttons["progressionPresets"]
        XCTAssertTrue(reveal(presets), "presets menu missing")
        press(presets)
        choose("Andalusian i–bVII–bVI–V", from: presets, menuIsOpen: true)
        let replaceApply = app.buttons["replaceProgressionApply"]
        XCTAssertTrue(reveal(replaceApply))
        replaceApply.tap()
        let replaced = app.staticTexts["replaceProgressionReport"]
        XCTAssertTrue(replaced.waitForExistence(timeout: 5) || reveal(replaced, drags: 4), "no report after replacing")
        shot("31-progression-replaced")
        // Back to the chord list, then close the sheet.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "chord list did not come back")
        done.tap()

        // One undo step brings the previous chords back.
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
    }
}
