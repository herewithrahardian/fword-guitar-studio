package app.fword.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Same cases as LinkStyleTests.swift: link checks, oEmbed parsing and the keyword/artist rules. */
class LinkStyleTest {
    private fun suggest(title: String? = null, author: String? = null, description: String? = null): LinkStyleSuggestion {
        val meta = if (title != null || author != null) LinkMetadata("YouTube", title, author, "https://youtu.be/x") else null
        return LinkStyleMatcher.suggest(meta, description)
    }

    private fun ok(raw: String): LinkSource = assertIs<LinkSource.Result.Ok>(LinkSource.identify(raw)).source
    private fun err(raw: String): LinkSource.Failure = assertIs<LinkSource.Result.Err>(LinkSource.identify(raw)).failure

    private val E_MINOR = MusicKey(4, KeyMode.MINOR)
    private val A_MINOR = MusicKey(9, KeyMode.MINOR)

    @Test fun identifiesSupportedLinks() {
        val yt = ok("  youtu.be/abc123#t=10 ")
        assertEquals("YouTube", yt.platform)
        assertEquals("https://youtu.be/abc123", yt.url)
        assertEquals("https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fyoutu.be%2Fabc123", yt.oembedURL)

        val music = ok("https://music.youtube.com/watch?v=abc&list=RD1")
        assertEquals("https://music.youtube.com/watch?v=abc&list=RD1", music.url)
        assertEquals("https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3Dabc%26list%3DRD1", music.oembedURL)

        assertEquals("https://www.tiktok.com/oembed?url=https%3A%2F%2Fwww.tiktok.com%2F%40someone%2Fvideo%2F123", ok("http://WWW.TikTok.com/@someone/video/123").oembedURL)
        assertEquals("Spotify", ok("https://open.spotify.com/track/7abc").platform)
        assertEquals("SoundCloud", ok("https://soundcloud.com/a/b").platform)
        assertEquals("Vimeo", ok("https://vimeo.com/123").platform)

        val ig = ok("https://www.instagram.com/reel/xyz/")
        assertEquals("Instagram", ig.platform)
        assertNull(ig.oembedURL, "Instagram oEmbed needs an app key the phone does not have")
        assertTrue(ig.noDetailsReason(false).contains("registered apps"))
    }

    @Test fun refusesOtherLinks() {
        assertEquals(LinkSource.Failure.UNSUPPORTED, err("https://example.com/video"))
        assertEquals(LinkSource.Failure.UNSUPPORTED, err("https://user:pw@youtube.com/watch?v=1"))
        assertEquals(LinkSource.Failure.UNSUPPORTED, err("https://www.youtube.com:8443/watch?v=1"))
        assertEquals(LinkSource.Failure.INVALID, err("ftp://youtube.com/x"))
        assertEquals(LinkSource.Failure.INVALID, err("not a link"))
        assertEquals(LinkSource.Failure.INVALID, err(""))
    }

    @Test fun parsesOEmbed() {
        val src = ok("https://youtu.be/abc")
        val m = assertNotNull(LinkMetadata.parseOEmbed("""{"title":"  Gravity\n (Live)  ","author_name":"John Mayer","html":"<iframe>"}""", src))
        assertEquals(LinkMetadata("YouTube", "Gravity (Live)", "John Mayer", "https://youtu.be/abc"), m)
        assertNull(LinkMetadata.parseOEmbed("""{"type":"video"}""", src))
        assertNull(LinkMetadata.parseOEmbed("<html>", src))
        assertEquals(200, LinkMetadata.parseOEmbed("""{"title":"${"a".repeat(300)}"}""", src)?.title?.length)
    }

    @Test fun playerNameSetsTheInfluence() {
        val s = suggest(title = "John Mayer - Gravity (Live in L.A.)", author = "John Mayer")
        assertEquals(PlayerInfluence.BLUES_POP_SOUL, s.influence)
        assertNull(s.genre)
        assertNull(s.key)
        assertEquals(LinkStyleSuggestion.Confidence.MEDIUM, s.confidence)
        assertTrue(s.reasons[0].startsWith("Title: “john mayer” → Player influence: Blues-Pop Soul"), s.reasons[0])
        assertEquals(PlayerInfluence.BLUES_POP_SOUL, suggest(title = "Gravity", author = "JohnMayerVEVO").influence)
        assertEquals(PlayerInfluence.PSYCHEDELIC_BLUES, suggest(title = "Little Wing", author = "Jimi Hendrix - Topic").influence)
    }

    @Test fun captionWithHashtagsAndKey() {
        val s = suggest(title = "slow sad blues lick in A minor 🎸 #blues #guitartok", author = "someguitarist")
        assertEquals(Genre.BLUES, s.genre)
        assertEquals(Mood.SAD, s.mood)
        assertEquals(MelodyStyle.BLUES_LICKS, s.style)
        assertEquals(A_MINOR, s.key)
        assertEquals(ScaleType.BLUES, s.scale)
        assertEquals(78, s.tempo)
        assertEquals(LinkStyleSuggestion.TempoChange.SLOWER, s.tempoChange)
        assertEquals(LinkStyleSuggestion.Confidence.HIGH, s.confidence)
        assertEquals("Usual for Blues → Blues scale, 78 BPM", s.reasons.last())

        val r = s.appliedTo(GenerationRequest())
        assertEquals(Genre.BLUES, r.genre)
        assertEquals(Mood.SAD, r.mood)
        assertEquals(A_MINOR, r.key)
        assertEquals(ScaleType.BLUES, r.scale)
        assertEquals(59, r.tempo)
        assertNull(r.influence)
        assertEquals(Genre.BLUES, suggest(title = "#bluesguitar #fyp").genre)
    }

    @Test fun indonesianDescription() {
        val s = suggest(description = "lagu galau akustik, pelan")
        assertEquals(Genre.ACOUSTIC, s.genre)
        assertEquals(Mood.MELANCHOLIC, s.mood)
        assertEquals(LinkStyleSuggestion.TempoChange.SLOWER, s.tempoChange)
        assertEquals(E_MINOR, s.key)
        assertEquals(ScaleType.MINOR_PENTATONIC, s.scale)
        assertEquals(88, s.tempo)
        assertEquals(MelodyStyle.MAIN_MELODY, s.style)
        assertEquals(GuitarType.ACOUSTIC_STEEL, s.guitarType)
        assertEquals(LinkStyleSuggestion.Confidence.HIGH, s.confidence)
        assertTrue(s.reasons[0].startsWith("Your description: “akustik” → Genre: Acoustic"), s.reasons[0])
    }

    @Test fun genreWordBeatsTheArtistList() {
        val s = suggest(title = "Metallica - Nothing Else Matters (Acoustic Cover)", author = "Some Guitar Covers")
        assertEquals(Genre.ACOUSTIC, s.genre)
        assertEquals(3, s.reasons.size)
        assertTrue(s.reasons[0].contains("Genre: Metal (artist list)"))
        assertTrue(s.reasons[1].contains("“acoustic” → Genre: Acoustic"))
        assertEquals(LinkStyleSuggestion.Confidence.MEDIUM, s.confidence)
        assertEquals(Genre.JAZZ, suggest(title = "Metal riff of the day", description = "jazzy version").genre)
    }

    @Test fun indonesianTitleWithoutAFalseKey() {
        val s = suggest(title = "Kunci Gitar Dewa 19 - Kangen", author = "Chord Indonesia")
        assertEquals(Genre.ROCK, s.genre)
        assertEquals(Mood.MELANCHOLIC, s.mood)
        assertEquals(E_MINOR, s.key, "rock's usual key, not G")
        assertEquals(LinkStyleSuggestion.Confidence.MEDIUM, s.confidence)
    }

    @Test fun nothingToGoOn() {
        val s = suggest(title = "Bohemian Rhapsody")
        assertTrue(s.isEmpty)
        assertEquals(LinkStyleSuggestion.Confidence.LOW, s.confidence)
        assertTrue(s.reasons.isEmpty())
        val r = GenerationRequest(tempo = 45, influence = PlayerInfluence.PROG_SHRED)
        assertEquals(r, s.appliedTo(r))
        assertTrue(LinkStyleMatcher.suggest(null, "   ").isEmpty)
    }

    @Test fun explicitKeyTempoAndTime() {
        val a = suggest(title = "Backing track in Em 90 bpm")
        assertEquals(E_MINOR, a.key)
        assertEquals(90, a.tempo)
        assertNull(a.genre)
        assertEquals(LinkStyleSuggestion.Confidence.LOW, a.confidence)

        val b = suggest(title = "Am backing track - smooth jazz")
        assertEquals(A_MINOR, b.key)
        assertEquals(Genre.JAZZ, b.genre)
        assertEquals(ScaleType.MINOR, b.scale)
        assertEquals(112, b.tempo)

        val c = suggest(title = "Waltz in D major for guitar")
        assertEquals(TimeSignature.THREE_FOUR, c.timeSignature)
        assertEquals(MusicKey(2, KeyMode.MAJOR), c.key)

        val d = suggest(title = "Epic cinematic guitar 6/8")
        assertEquals(Genre.CINEMATIC, d.genre)
        assertEquals(TimeSignature.SIX_EIGHT, d.timeSignature)
        assertEquals(MusicKey(2, KeyMode.MINOR), d.key)

        assertEquals(E_MINOR, suggest(description = "blues in the key of E").key)
        assertEquals(MusicKey(10, KeyMode.MINOR), suggest(description = "key of Bbm").key)
        assertEquals(MusicKey(6, KeyMode.MINOR), suggest(description = "nada dasar F# minor").key)
        assertNull(suggest(title = "A Day in A Life").key)
    }

    @Test fun lofiAndNeoSoul() {
        val s = suggest(title = "Lo-fi chill beats to study to")
        assertEquals(Genre.AMBIENT, s.genre)
        assertEquals(Mood.PEACEFUL, s.mood)
        assertEquals(MelodyStyle.AMBIENT_LEAD, s.style)
        assertEquals(LinkStyleSuggestion.Confidence.HIGH, s.confidence)
        assertEquals(Genre.POP, suggest(title = "#neosoul #guitar").genre)
    }

    @Test fun influenceAppliedWithOverrides() {
        val s = suggest(title = "Joe Bonamassa style fast solo in E minor")
        assertEquals(PlayerInfluence.MODERN_BLUES_ROCK, s.influence)
        val r = s.appliedTo(GenerationRequest(key = A_MINOR, tempo = 80))
        assertEquals(PlayerInfluence.MODERN_BLUES_ROCK, r.influence)
        assertEquals(Genre.BLUES, r.genre)
        assertEquals(MelodyStyle.GUITAR_SOLO, r.style)
        assertEquals(E_MINOR, r.key)
        assertEquals(130, r.tempo)
        assertEquals(GuitarType.OVERDRIVE_ELECTRIC, r.guitarType)

        val pop = suggest(description = "happy pop song").appliedTo(GenerationRequest(influence = PlayerInfluence.PROG_SHRED))
        assertNull(pop.influence)
        assertEquals(Genre.POP, pop.genre)
        assertEquals(KeyMode.MAJOR, pop.key.mode)
        assertEquals(ScaleType.MAJOR_PENTATONIC, pop.scale)
    }
}
