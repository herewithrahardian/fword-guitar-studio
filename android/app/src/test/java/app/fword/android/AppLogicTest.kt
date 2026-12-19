package app.fword.android

import app.fword.core.GenerationRequest
import app.fword.core.GenerationSource
import app.fword.core.Genre
import app.fword.core.KeyMode
import app.fword.core.LocalMelodyGenerator
import app.fword.core.MelodyStyle
import app.fword.core.Mood
import app.fword.core.ScaleType
import app.fword.core.TimeSignature
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import kotlin.concurrent.thread
import java.nio.file.Files

class LinkSuggestionTest {
    private fun suggestion(genre: String = "blues", mood: String = "melancholic", style: String = "guitarSolo", root: String = "A", mode: String = "minor",
                           scale: String = "minorPentatonic", bpm: Int = 72, beats: Int = 4, unit: Int = 4) =
        BackendClient.LinkInfo.Suggestion(genre, mood, style, BackendClient.LinkInfo.Suggestion.Key(root, mode), scale, bpm,
            BackendClient.LinkInfo.Suggestion.Meter(beats, unit), "medium", "test")

    @Test fun appliesKnownValues() {
        val r = suggestion().applyTo(GenerationRequest())
        assertEquals(Genre.BLUES, r.genre)
        assertEquals(Mood.MELANCHOLIC, r.mood)
        assertEquals(MelodyStyle.GUITAR_SOLO, r.style)
        assertEquals(9, r.key.tonic)
        assertEquals(KeyMode.MINOR, r.key.mode)
        assertEquals(ScaleType.MINOR_PENTATONIC, r.scale)
        assertEquals(72, r.tempo)
    }

    @Test fun unknownValuesKeepCurrentSettings() {
        val base = GenerationRequest(genre = Genre.POP, mood = Mood.HAPPY)
        val r = suggestion(genre = "polka", mood = "???", style = "x", root = "H", beats = 7, unit = 8).applyTo(base)
        assertEquals(Genre.POP, r.genre)
        assertEquals(Mood.HAPPY, r.mood)
        assertEquals(base.style, r.style)
        assertEquals(base.key, r.key)
        assertEquals(TimeSignature.FOUR_FOUR, r.timeSignature)
    }

    @Test fun scaleMustMatchKeyModeAndTempoIsClamped() {
        val r = suggestion(root = "C", mode = "major", scale = "minorPentatonic", bpm = 400).applyTo(GenerationRequest())
        assertEquals(KeyMode.MAJOR, r.key.mode)
        assertEquals(ScaleType.MAJOR, r.scale)
        assertEquals(220, r.tempo)
    }
}

class SongStoreTest {
    private val dir: File = Files.createTempDirectory("songs").toFile()
    @After fun cleanup() { dir.deleteRecursively() }

    @Test fun savesListsAndDeletes() {
        val store = SongStore(dir)
        val c = LocalMelodyGenerator().generate(GenerationRequest(bars = 4, seed = 7L)).composition
        store.save(c)
        val all = store.all()
        assertEquals(1, all.size)
        assertEquals(c, all[0].composition)
        assertTrue(store.exists(c.id))
        store.delete(c.id)
        assertEquals(0, store.all().size)
    }

    @Test fun unreadableFilesAreCountedNotDeleted() {
        val store = SongStore(dir)
        File(dir, "broken.json").writeText("{not json")
        assertEquals(0, store.all().size)
        assertEquals(1, store.unreadable)
        assertTrue(File(dir, "broken.json").exists())
    }
}

/** Checks the client against a local stand-in that answers with the documented server shapes (backend/src/server.ts). */
class BackendClientTest {
    /** Minimal HTTP/1.1 stand-in (one response per connection); the Android unit-test classpath has no JDK HTTP server. */
    private val socket = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    private val routes = mutableMapOf<String, Pair<Int, String>>()
    private val seenAuth = mutableListOf<String?>()
    private fun url() = "http://127.0.0.1:${socket.localPort}"
    @After fun stop() { socket.close() }

    private fun route(path: String, code: Int, body: String) { routes[path] = code to body }

    private fun start() {
        thread(isDaemon = true) {
            while (!socket.isClosed) {
                val conn = try { socket.accept() } catch (_: Exception) { break }
                conn.use { c ->
                    val input = c.getInputStream().buffered()
                    fun line(): String { val b = StringBuilder(); while (true) { val ch = input.read(); if (ch < 0 || ch == '\n'.code) break; if (ch != '\r'.code) b.append(ch.toChar()) }; return b.toString() }
                    val path = line().split(" ")[1].substringBefore('?')
                    var length = 0L; var auth: String? = null
                    while (true) {
                        val h = line(); if (h.isEmpty()) break
                        val (k, v) = h.substringBefore(':').lowercase() to h.substringAfter(':').trim()
                        if (k == "content-length") length = v.toLong()
                        if (k == "authorization") auth = v
                    }
                    var left = length; while (left > 0 && input.read() >= 0) left--
                    synchronized(seenAuth) { seenAuth += auth }
                    val (code, body) = routes[path] ?: (404 to "{}")
                    val bytes = body.toByteArray()
                    c.getOutputStream().apply {
                        write("HTTP/1.1 $code X\r\nContent-Type: application/json\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n".toByteArray()); write(bytes); flush()
                    }
                }
            }
        }
    }

    @Test fun healthSendsTokenAndIgnoresExtraFields() {
        route("/health", 200, """{"status":"ok","model":"claude-opus-5-5","contractVersion":1,"features":{"transcribe":true}}""")
        start()
        val h = BackendClient(url(), "secret-token").health()
        assertEquals("ok", h.status)
        assertEquals("Bearer secret-token", seenAuth.single())
    }

    @Test fun noTokenMeansNoAuthorizationHeader() {
        route("/health", 200, """{"status":"ok"}""")
        start()
        BackendClient(url(), null).health()
        assertNull(seenAuth.single())
    }

    @Test fun serverErrorMessageIsShown() {
        route("/v1/link-info", 422, """{"error":{"code":"no_metadata","message":"Describe the music in a few words and try again."}}""")
        start()
        try { BackendClient(url(), null).linkInfo("https://example.com/x", null); fail() }
        catch (e: BackendClient.Failure) { assertEquals("Server error 422: Describe the music in a few words and try again.", e.message) }
    }

    @Test fun linkInfoParses() {
        route("/v1/link-info", 200, """{"metadata":{"platform":"YouTube","title":"Slow blues jam","author":null,"url":"https://youtu.be/x"},"metadataFound":true,
            "suggestion":{"genre":"blues","mood":"melancholic","style":"guitarSolo","key":{"root":"A","mode":"minor"},"scale":"minorPentatonic","bpm":70,
            "timeSignature":{"beats":4,"beatUnit":4},"confidence":"medium","reasoning":"Title says slow blues."},"model":"m","note":"n"}""")
        start()
        val info = BackendClient(url(), null).linkInfo("https://youtu.be/x", "slow")
        assertEquals("YouTube", info.metadata.platform)
        assertNull(info.metadata.author)
        assertEquals(70, info.suggestion.bpm)
    }

    @Test fun transcribeUploadsAndParses() {
        route("/v1/transcribe", 200, """{"notes":[{"pitch":64,"onset":0.5,"offset":1.0,"confidence":0.9}],"separation":"demucs","stem":"vocals","durationSeconds":12.5,"noteEventsDetected":1}""")
        start()
        val f = File.createTempFile("upload", ".mp3").apply { writeBytes(ByteArray(2048)) }
        val r = BackendClient(url(), null).transcribe(f, "audio/mpeg", "guitar")
        f.delete()
        assertEquals(1, r.notes.size)
        assertEquals(64, r.notes[0].pitch)
        assertEquals("demucs", r.separation)
        assertEquals(emptyList<String>(), r.warnings) // an older server sends none
    }

    @Test fun transcribeWarningsArePassedOn() {
        route("/v1/transcribe", 200, """{"notes":[{"pitch":64,"onset":0.5,"offset":1.0,"confidence":0.9}],"separation":"hpss","stem":"harmonic","durationSeconds":12.5,"noteEventsDetected":1,"warnings":["Demucs is not installed on this server, so vocals stay in."],"bleedNotesRemoved":0}""")
        start()
        val f = File.createTempFile("upload", ".mp3").apply { writeBytes(ByteArray(2048)) }
        val r = BackendClient(url(), null).transcribe(f, "audio/mpeg", "guitar")
        f.delete()
        assertEquals(listOf("Demucs is not installed on this server, so vocals stay in."), r.warnings)
    }

    @Test fun malformedAnswerIsReported() {
        route("/health", 200, """{"unexpected":true}""")
        start()
        try { BackendClient(url(), null).health(); fail() }
        catch (e: BackendClient.Failure) { assertTrue(e.message!!.startsWith("Unexpected server response")) }
    }

    @Suppress("unused") private val keepImport = GenerationSource::class
}
