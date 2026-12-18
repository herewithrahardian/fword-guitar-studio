package app.fword.android

import android.Manifest
import android.graphics.Bitmap
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.rule.GrantPermissionRule
import app.fword.core.ChordPad
import app.fword.core.CompositionValidator
import app.fword.core.Genre
import app.fword.core.KeyMode
import app.fword.core.MusicKey
import app.fword.core.NotationLayout
import app.fword.core.chordAt
import app.fword.core.setGuitarType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.runner.RunWith
import java.io.File

/**
 * Walks through the real app on a device: generate (local generator, no server needed), play, edit with
 * undo, practice mode, save to the library, record from the microphone and transcribe, link panel, settings.
 * Screenshots are written to the app's external files dir (screens/) and collected by CI.
 */
@RunWith(AndroidJUnit4::class)
class AppTourTest {
    private val compose = createAndroidComposeRule<MainActivity>()
    @get:Rule val rules: RuleChain = RuleChain.outerRule(GrantPermissionRule.grant(Manifest.permission.RECORD_AUDIO)).around(compose)

    private val vm get() = compose.activity.vm
    private val shotDir by lazy {
        File(InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir(null), "screens").apply { mkdirs() }
    }

    private fun shot(name: String) {
        compose.waitForIdle()
        Thread.sleep(400)
        val bmp = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot() ?: return
        File(shotDir, "$name.png").outputStream().use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun waitForTag(tag: String, timeoutMs: Long = 20_000) =
        compose.waitUntil(timeoutMs) { compose.onAllNodes(hasTestTag(tag)).fetchSemanticsNodes().isNotEmpty() }

    @Test fun tour() {
        shot("01-home")

        // Generate with the built-in local generator (no server configured).
        compose.onNodeWithTag("tab_Generate").performClick()
        shot("02-generate-parameters")
        compose.onNodeWithTag("generateButton").performClick()
        compose.waitUntil(30_000) { vm.tab == AppTab.STUDIO && vm.session != null }
        waitForTag("score")
        shot("03-studio")
        val session = vm.session!!
        assertTrue(session.composition.notes.isNotEmpty())
        assertTrue(session.composition.source is app.fword.core.GenerationSource.LocalAlgorithmic)

        // The tempo keys stay on screen with a three-digit tempo (next to the transport
        // buttons, "+" used to be pushed off the right edge).
        compose.runOnUiThread { session.edit { it.setTempo(119) }; vm.compositionDidChange() }
        compose.onNodeWithTag("tempoUp").assertIsDisplayed().performClick()
        compose.waitUntil(5_000) { vm.session!!.composition.tempo == 120 }
        compose.onNodeWithText("120 BPM").assertIsDisplayed()
        compose.onNodeWithTag("tempoDown").assertIsDisplayed()

        // Playback moves the playhead.
        compose.onNodeWithTag("playButton").performClick()
        compose.waitUntil(10_000) { (vm.playback.tick ?: 0.0) > 48.0 }
        shot("04-studio-playing")
        assertEquals(null, vm.playback.lastError)
        compose.onNodeWithTag("playButton").performClick()
        // Playback auto-scrolls the score; go back to the first system before tapping it.
        compose.onNodeWithTag("scoreList").performScrollToIndex(0)
        compose.waitForIdle()

        // Tap the first note on the TAB staff: the editor opens on that note.
        val c = session.composition
        val bounds = compose.onNodeWithTag("score").fetchSemanticsNode().boundsInRoot
        val density = compose.activity.resources.displayMetrics.density
        val width = bounds.width / density - 24
        val zoom = vm.settings.scoreZoom.toFloat()
        val system = NotationLayout(c, maxOf(200.0, width.toDouble()), zoom.toDouble()).systems.first()
        val item = system.measures.flatMap { it.items }.first { !it.isRest && it.noteID != null }
        val m = ScoreMetrics.forSystem(system, zoom)
        val string = c.notes.first { it.id == item.noteID }.position?.string ?: 1
        compose.onNodeWithTag("score").performTouchInput {
            click(Offset(((12 + item.x) * density).toFloat(), ((8 + m.tabY(string)) * density).toFloat()))
        }
        waitForTag("noteEditor")
        assertEquals(item.noteID, (session.selection as ScoreSelection.Note).id)
        shot("05-note-editor")

        // Edit, then undo restores the original pitch.
        val before = c.notes.first { it.id == item.noteID }.pitch
        compose.onNodeWithText("+½").performClick()
        compose.waitForIdle()
        assertEquals(before + 1, vm.session!!.composition.notes.first { it.id == item.noteID }.pitch)
        compose.onNodeWithContentDescription("Undo").performClick()
        compose.waitForIdle()
        assertEquals(before, vm.session!!.composition.notes.first { it.id == item.noteID }.pitch)
        compose.onNodeWithContentDescription("Close editor").performClick()

        // Practice mode.
        compose.onNodeWithContentDescription("Practice mode").performClick()
        waitForTag("practice")
        compose.onNodeWithText("75%").performClick()
        compose.waitForIdle()
        assertEquals(0.75, vm.playback.speed, 1e-9)
        shot("06-practice")
        compose.onNodeWithContentDescription("Close practice mode").performClick()
        compose.waitForIdle()

        // Save to the library; it is listed there.
        compose.onNodeWithTag("songMenu").performClick()
        compose.onNodeWithTag("saveSong").performClick()
        compose.waitUntil(5_000) { vm.library.any { it.id == c.id } }
        compose.onNodeWithTag("tab_Library").performClick()
        compose.onNodeWithText(c.title).assertExists()
        shot("07-library")

        // Record from the microphone and transcribe on the device.
        compose.onNodeWithTag("tab_Generate").performClick()
        compose.onNodeWithTag("seg_Audio").performClick()
        compose.onNodeWithTag("seg_Voice").performClick()
        shot("08-generate-audio")
        compose.onNodeWithTag("recordButton").performClick()
        compose.waitUntil(5_000) { vm.recorder.isRecording }
        Thread.sleep(2_500)
        shot("09-recording")
        compose.onNodeWithTag("recordButton").performClick()
        compose.waitUntil(5_000) { !vm.recorder.isRecording && vm.recorder.hasRecording }
        assertTrue(vm.recorder.seconds > 1.5)
        compose.onNodeWithTag("transcribeRecording").performClick()
        // The emulator microphone gives silence or noise: either a melody or an honest "no notes" message is fine.
        compose.waitUntil(30_000) { compose.onAllNodes(hasText("Transcribing…")).fetchSemanticsNodes().isEmpty() }
        shot("10-transcribed")

        // Full band: without a server it is processed on the phone (record or import);
        // the server option says the server is missing and its upload button is disabled.
        compose.onNodeWithTag("seg_Full band").performClick()
        compose.onNodeWithTag("recordButton").assertIsEnabled()
        compose.onNodeWithTag("importAudioButton").assertIsEnabled()
        compose.onNodeWithTag("seg_F WORD server").performClick()
        compose.onNodeWithTag("chooseSongButton").assertIsNotEnabled()
        compose.onNodeWithTag("seg_This phone").performClick()
        shot("11-full-song")

        // Link panel: no server here, so the phone reads the link itself and the built-in rules
        // use the description. (This video id does not exist, so YouTube shares no details.)
        compose.onNodeWithTag("seg_Link").performClick()
        compose.onNodeWithTag("linkDescription").performTextInput("slow sad blues in A minor")
        compose.onNodeWithTag("linkField").performTextInput("https://youtu.be/zzzzzzzzzz0")
        compose.onNodeWithTag("suggestFromLink").assertIsEnabled().performClick()
        compose.waitUntil(20_000) { compose.onAllNodesWithTag("linkReasons").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("linkReasons").assert(hasContentDescription("Genre: Blues", substring = true))
        shot("12-link")
        compose.onNodeWithTag("useLinkSettings").performScrollTo().performClick()
        compose.waitUntil(5_000) { compose.onAllNodes(hasText("Settings suggested from", substring = true)).fetchSemanticsNodes().isNotEmpty() }
        assertEquals(Genre.BLUES, vm.lastRequest.genre)
        assertEquals(MusicKey(9, KeyMode.MINOR), vm.lastRequest.key)

        // Settings.
        compose.onNodeWithTag("tab_Settings").performClick()
        shot("13-settings")
        compose.onNodeWithTag("tab_Home").performClick()
        // The title shows twice on Home: the song open in the Studio and the same song under Recent.
        assertEquals(2, compose.onAllNodes(hasText(c.title)).fetchSemanticsNodes().size)
        shot("14-home-recent")
        assertNotNull(vm.session)
        assertNotEquals(0, vm.library.size)

        // A player influence shows its traits and still generates on the phone.
        compose.onNodeWithTag("tab_Generate").performClick()
        compose.onNodeWithTag("seg_Parameters").performClick()
        compose.onNodeWithTag("influencePicker").performClick()
        compose.onNodeWithText("Prog Shred · John Petrucci").performClick()
        waitForTag("influenceTraits")
        shot("15-influence")
        compose.onNodeWithTag("generateButton").performClick()
        compose.waitUntil(30_000) { vm.tab == AppTab.STUDIO && vm.session != null && vm.lastRequest.influence == app.fword.core.PlayerInfluence.PROG_SHRED }
        waitForTag("score")
        assertTrue(vm.session!!.composition.notes.isNotEmpty())
        // Playback uses the sound of the song's guitar (an overdrive song is not played clean).
        val guitar = vm.session!!.composition.guitarType
        assertEquals(guitar.defaultVoice, vm.playback.voice)
        // A sound picked for this song sticks until its guitar type changes.
        compose.runOnUiThread { vm.pickVoiceForSong(app.fword.core.GuitarVoice.NYLON) }
        assertEquals(app.fword.core.GuitarVoice.NYLON, vm.playback.voice)
        compose.runOnUiThread { vm.session!!.edit { it.setGuitarType(app.fword.core.GuitarType.OVERDRIVE_ELECTRIC) }; vm.compositionDidChange() }
        assertEquals(app.fword.core.GuitarVoice.OVERDRIVE, vm.playback.voice)
    }

    /**
     * Writing a sheet by hand: new blank sheet → type frets at the TAB cursor → undo → write on the
     * staff → select and copy → song settings; then a MusicXML file opens as an editable song.
     */
    @Test fun sheetEditor() {
        compose.onNodeWithTag("tab_Library").performClick()
        compose.onNodeWithTag("newBlankSheet").performClick()
        compose.waitUntil(10_000) { vm.session?.editMode == true }
        waitForTag("editPanel")
        val session = vm.session!!
        assertTrue(session.composition.notes.isEmpty())

        // Type 5 then 7 on string 3: two eighth notes, the cursor moves on after each.
        compose.onNodeWithTag("fretKey5").performClick()
        compose.onNodeWithTag("fretKey7").performClick()
        compose.waitForIdle()
        var notes = session.composition.sortedNotes()
        assertEquals(listOf(0, 24), notes.map { it.start })
        assertEquals(listOf(5, 7), notes.map { it.position?.fret })
        assertEquals(listOf(3, 3), notes.map { it.position?.string })
        assertEquals(48, session.cursor?.tick)
        shot("20-editor-typed")

        // Back to the first note; 10+ then 2 writes fret 12 there; undo restores fret 5.
        compose.onNodeWithContentDescription("Cursor back").performClick()
        compose.onNodeWithContentDescription("Cursor back").performClick()
        assertEquals(0, session.cursor?.tick)
        compose.onNodeWithTag("tens10").performClick()
        compose.onNodeWithTag("fretKey12").performClick()
        compose.waitForIdle()
        assertEquals(12, session.composition.notes.first { it.start == 0 }.position?.fret)
        compose.onNodeWithContentDescription("Undo").performClick()
        compose.waitForIdle()
        assertEquals(5, session.composition.notes.first { it.start == 0 }.position?.fret)

        // Tap the middle staff line at beat 2: writes that pitch (B in E minor) there.
        val c = session.composition
        val bounds = compose.onNodeWithTag("score").fetchSemanticsNode().boundsInRoot
        val density = compose.activity.resources.displayMetrics.density
        val width = bounds.width / density - 24
        val zoom = vm.settings.scoreZoom.toFloat()
        val system = NotationLayout(c, maxOf(200.0, width.toDouble()), zoom.toDouble()).systems.first()
        val m = ScoreMetrics.forSystem(system, zoom)
        val x = system.xForTick(48)
        compose.onNodeWithTag("score").performTouchInput {
            click(Offset(((12 + x) * density).toFloat(), ((8 + m.y(4)) * density).toFloat()))
        }
        compose.waitForIdle()
        val written = session.composition.notes.firstOrNull { it.start == 48 }
        assertNotNull("tapping the staff did not write a note", written)
        assertEquals(59, written!!.pitch)
        shot("21-editor-staff")

        // Select the note at the cursor, copy it, finish: paste is offered.
        compose.onNodeWithTag("selectNotes").performClick()
        waitForTag("selectionCount")
        compose.onNodeWithTag("copySelection").performClick()
        compose.onNodeWithTag("finishSelecting").performClick()
        waitForTag("paste")
        assertNotNull(session.clipboard)

        // Song settings: change the tempo and apply as one undo step.
        compose.onNodeWithTag("songMenu").performClick()
        compose.onNodeWithTag("songSettingsItem").performClick()
        waitForTag("songSettings")
        shot("22-song-settings")
        compose.onNodeWithTag("applySongSettings").performClick()
        compose.waitForIdle()

        // Leaving edit mode hides the keypad.
        compose.onNodeWithTag("editMode").performClick()
        compose.waitForIdle()
        assertTrue(compose.onAllNodes(hasTestTag("editPanel")).fetchSemanticsNodes().isEmpty())

        // A MusicXML file (here F WORD's own export of this sheet) opens as a new, editable song.
        val xml = app.fword.core.MusicXMLExporter.export(session.composition).toByteArray()
        compose.runOnUiThread { vm.importSheet(xml, "sheet.musicxml", null) }
        compose.waitUntil(10_000) { vm.session !== session && vm.session?.composition?.source is app.fword.core.GenerationSource.Imported }
        assertEquals(session.composition.sortedNotes().map { it.pitch }, vm.session!!.composition.sortedNotes().map { it.pitch })
        shot("23-imported")

        // The New Blank Sheet card on Home opens a fresh, empty sheet in edit mode as well.
        val imported = vm.session
        compose.onNodeWithTag("tab_Home").performClick()
        compose.onNodeWithTag("homeNewBlankSheet").performScrollTo().performClick()
        compose.waitUntil(10_000) { vm.session !== imported && vm.session?.editMode == true }
        waitForTag("editPanel")
        assertTrue(vm.session!!.composition.notes.isEmpty())
        assertEquals("Untitled sheet", vm.session!!.composition.title)
    }

    /**
     * Chord Finder: a fretted shape is named (x20003 → G/B, said “G on B”), and typed names are read:
     * Asus9 (two readings), B11add9, G on B, Cmaj7 → shape → back on the fretboard.
     */
    @Test fun chordFinder() {
        compose.onNodeWithTag("openChordFinder").performScrollTo().performClick()
        waitForTag("chordSymbol")
        compose.onNodeWithTag("chordShape").assertTextEquals("Shape x32010")
        compose.onNodeWithTag("chordSymbol").assertTextEquals("C")
        shot("24-chord-finder")

        // Clear, then x20003: 5th string fret 2, 4th–2nd open, 1st string fret 3.
        compose.onNodeWithTag("clearChord").performScrollTo().performClick()
        compose.onNodeWithTag("chordSymbol").assertTextEquals("No strings")
        compose.onNodeWithTag("fret_5_2").performScrollTo().performClick()
        compose.onNodeWithTag("nut_4").performScrollTo().performClick()
        compose.onNodeWithTag("nut_3").performClick()
        compose.onNodeWithTag("nut_2").performClick()
        compose.onNodeWithTag("fret_1_3").performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(listOf(null, 2, 0, 0, 0, 3), vm.chords.frets)
        compose.onNodeWithTag("chordShape").assertTextEquals("Shape x20003")
        compose.onNodeWithTag("chordSymbol").assertTextEquals("G/B")
        compose.onNodeWithTag("chordOnName").assertTextContains("G on B", substring = true)
        val strums = vm.playback.strumCount
        compose.onNodeWithTag("playChord").performScrollTo().performClick()
        compose.waitUntil(5_000) { vm.playback.strumCount == strums + 1 }
        assertEquals(null, vm.playback.lastError)
        shot("25-chord-g-on-b")

        // Typed names.
        compose.onNodeWithTag("seg_Name").performScrollTo().performClick()
        waitForTag("readingSymbol_0")
        compose.onNodeWithTag("readingSymbol_0").assertTextEquals("A9sus4")
        compose.onNodeWithTag("readingSymbol_1").assertTextEquals("Asus2")
        shot("26-chord-asus9")

        compose.onNodeWithTag("example_B11add9").performScrollTo().performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("readingSymbol_0").assertTextEquals("B11")
        compose.onNodeWithTag("readingSymbol_1").assertTextEquals("Badd9add11")
        assertTrue(compose.onAllNodes(hasText("already contains the 9th", substring = true)).fetchSemanticsNodes().isNotEmpty())
        shot("27-chord-b11add9")

        compose.onNodeWithTag("example_G on B").performScrollTo().performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("readingSymbol_0").assertTextEquals("G/B")
        assertTrue(compose.onAllNodes(hasTestTag("readingSymbol_1")).fetchSemanticsNodes().isEmpty())

        compose.onNodeWithTag("chordNameField").performScrollTo().performTextReplacement("Hx")
        waitForTag("chordError")

        compose.onNodeWithTag("chordNameField").performTextReplacement("Cmaj7")
        waitForTag("readingSymbol_0")
        compose.onNodeWithTag("readingSymbol_0").assertTextEquals("Cmaj7")
        compose.onNodeWithTag("voicing_0_0").performScrollTo().performClick()
        compose.waitUntil(5_000) { vm.playback.strumCount == strums + 2 }
        compose.onNodeWithTag("openOnFretboard_0").performScrollTo().performClick()
        waitForTag("chordShape")
        compose.onNodeWithTag("chordShape").assertTextEquals("Shape x32000")
        compose.onNodeWithTag("chordSymbol").assertTextEquals("Cmaj7")
        shot("28-chord-cmaj7")

        compose.onNodeWithTag("chordBack").performScrollTo().performClick()
        compose.waitUntil(5_000) { !vm.chordFinderOpen }
    }
    /**
     * Chord pad on Generate (pads, a typed chord, play), the chords over the score, Change Chord
     * from a tap on a chord symbol (melody follows), the Chords list and replacing the progression.
     */
    @Test fun chordPadAndChordChange() {
        compose.onNodeWithTag("tab_Generate").performClick()
        compose.onNodeWithTag("seg_Choose chords").performScrollTo().performClick()
        waitForTag("progressionClear")
        compose.onNodeWithTag("progressionClear").performScrollTo().performClick()
        val strums = vm.playback.strumCount
        for (symbol in listOf("Em", "C", "Am", "B7")) compose.onNodeWithTag("chordPad.$symbol").performScrollTo().performClick()
        compose.waitUntil(5_000) { vm.playback.strumCount == strums + 4 }
        compose.onNodeWithTag("chordTextField").performScrollTo().performTextInput("Dsus4")
        compose.onNodeWithTag("chordTextAdd").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("progressionChord.3").performScrollTo().assertTextContains("B7", substring = true)
        compose.onNodeWithTag("progressionChord.4").assertTextContains("Dsus4", substring = true)
        compose.onNodeWithTag("progressionPlay").performScrollTo().performClick()
        compose.waitUntil(5_000) { vm.playback.isPreviewingProgression }
        assertEquals(null, vm.playback.lastError)
        shot("29-generate-chord-pad")

        compose.onNodeWithTag("generateButton").performClick()
        compose.waitUntil(30_000) { vm.tab == AppTab.STUDIO && vm.session != null }
        waitForTag("score")
        val session = vm.session!!
        val c = session.composition
        val expected = ChordPad.layout(listOf("Em", "C", "Am", "B7", "Dsus4"), 1, c.barCount, c.timeSignature).map { it.symbol }
        assertEquals(expected, c.chords.map { it.symbol })
        waitForTag("chordPadToggle")
        shot("30-studio-chords")

        // Tap the first chord symbol above the staff: Change Chord opens on it.
        val bounds = compose.onNodeWithTag("score").fetchSemanticsNode().boundsInRoot
        val density = compose.activity.resources.displayMetrics.density
        val zoom = vm.settings.scoreZoom.toFloat()
        val system = NotationLayout(c, maxOf(200.0, (bounds.width / density - 24).toDouble()), zoom.toDouble()).systems.first()
        val first = system.chords.first()
        val m = ScoreMetrics.forSystem(system, zoom)
        compose.onNodeWithTag("score").performTouchInput {
            click(Offset(((12 + first.x + 6) * density).toFloat(), ((8 + m.chordY) * density)))
        }
        waitForTag("chordsDialog")
        compose.onNodeWithTag("currentChord").assertTextEquals("Em")
        compose.onNodeWithTag("chordPad.G").performScrollTo().performClick()
        compose.onNodeWithTag("chordChangeApply").performScrollTo().assertTextContains("Em → G", substring = true).performClick()
        waitForTag("chordChangeReport")
        assertEquals("G", vm.session!!.composition.chordAt(0)?.symbol)
        assertTrue(CompositionValidator().validate(vm.session!!.composition).isValid)
        shot("31-chord-change")
        compose.onNodeWithTag("chordsDone").performClick()
        compose.waitUntil(5_000) { compose.onAllNodes(hasTestTag("chordsDialog")).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithContentDescription("Undo").performClick()
        compose.waitForIdle()
        assertEquals("Em", vm.session!!.composition.chordAt(0)?.symbol)

        // Song menu → Chords…: change one chord from the list, then replace the progression.
        compose.onNodeWithTag("songMenu").performClick()
        compose.onNodeWithTag("chordsItem").performClick()
        waitForTag("chordRow.Dsus4")
        shot("32-chord-list")
        compose.onNodeWithTag("chordRow.Dsus4").performScrollTo().performClick()
        compose.onNodeWithTag("chordPad.D").performScrollTo().performClick()
        compose.onNodeWithTag("chordChangeApply").performScrollTo().assertTextContains("Dsus4 → D", substring = true).performClick()
        waitForTag("chordChangeReport")
        assertTrue(vm.session!!.composition.chords.any { it.symbol == "D" })
        compose.onNodeWithTag("chordsBack").performClick()
        compose.onNodeWithTag("replaceProgression").performScrollTo().performClick()
        compose.onNodeWithTag("progressionPresets").performScrollTo().performClick()
        compose.onNodeWithTag("preset.Andalusian i–bVII–bVI–V").performClick()
        compose.onNodeWithTag("replaceProgressionApply").performScrollTo().performClick()
        waitForTag("replaceProgressionReport")
        val now = vm.session!!.composition
        assertEquals(ChordPad.layout(listOf("Em", "D", "C", "B"), 1, now.barCount, now.timeSignature).map { it.symbol }, now.chords.map { it.symbol })
        shot("33-replace-progression")
        compose.onNodeWithTag("chordsDone").performClick()
        compose.waitUntil(5_000) { compose.onAllNodes(hasTestTag("chordsDialog")).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithContentDescription("Undo").performClick()
        compose.waitForIdle()
        assertTrue("undo brings the chords back", vm.session!!.composition.chords.any { it.symbol == "Am" })
    }
}
