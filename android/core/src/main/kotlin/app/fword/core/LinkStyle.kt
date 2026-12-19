// Port of FWordCore Generator/LinkStyle.swift. Same rules, same results.
//
// Generate by link, on the phone, without a server:
// - Only a link's PUBLIC metadata (title, author) is read, from the platform's own oEmbed
//   endpoint. The audio or video is never downloaded or analysed.
// - LinkStyleMatcher turns that text, plus the user's own description, into generation settings
//   with fixed, readable rules (keywords in English and Indonesian, and a short artist list with
//   a general genre per artist). It is NOT AI and does not "recognise" songs; every setting it
//   changes comes with the rule that fired. With an F WORD server, the app can ask Claude instead.
package app.fword.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import java.net.URI
import java.text.Normalizer
import java.util.Locale

/** A supported link and where its public metadata can be read. */
data class LinkSource(
    val platform: String,
    /** The link as given, normalised to https without a fragment. */
    val url: String,
    /** The platform's own oEmbed endpoint; null when the platform only answers registered apps (Instagram). */
    val oembedURL: String?,
) {
    enum class Failure(val message: String) {
        INVALID("That is not a valid link."),
        UNSUPPORTED("Supported links: YouTube, TikTok, Spotify, SoundCloud, Vimeo and Instagram."),
    }

    sealed class Result {
        data class Ok(val source: LinkSource) : Result()
        data class Err(val failure: Failure) : Result()
    }

    /** Why the phone could not read details for this link, in words for the user. */
    fun noDetailsReason(offline: Boolean): String = when {
        oembedURL == null -> "$platform only shares a post's details with registered apps, so the phone can't read this link."
        offline -> "Couldn't reach $platform (no internet connection?)."
        else -> "$platform didn't share any details for this link (it may be private, removed or a short link it doesn't expand)."
    }

    private class Provider(val platform: String, val hosts: List<String>, val oembed: ((String) -> String)?)

    companion object {
        private val providers = listOf(
            Provider("YouTube", listOf("youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be")) { u ->
                val www = u.replace("://music.youtube.com/", "://www.youtube.com/").replace("://m.youtube.com/", "://www.youtube.com/")
                "https://www.youtube.com/oembed?format=json&url=" + encode(www)
            },
            Provider("TikTok", listOf("tiktok.com", "www.tiktok.com", "m.tiktok.com", "vm.tiktok.com", "vt.tiktok.com")) {
                "https://www.tiktok.com/oembed?url=" + encode(it)
            },
            Provider("Spotify", listOf("open.spotify.com")) { "https://open.spotify.com/oembed?url=" + encode(it) },
            Provider("SoundCloud", listOf("soundcloud.com", "www.soundcloud.com", "m.soundcloud.com", "on.soundcloud.com")) {
                "https://soundcloud.com/oembed?format=json&url=" + encode(it)
            },
            Provider("Vimeo", listOf("vimeo.com", "www.vimeo.com", "player.vimeo.com")) { "https://vimeo.com/api/oembed.json?url=" + encode(it) },
            Provider("Instagram", listOf("instagram.com", "www.instagram.com"), null),
        )

        /** Checks the link and finds its platform. A link without a scheme ("youtu.be/…") is read as https. */
        fun identify(raw: String): Result {
            var text = raw.trim()
            if (text.isEmpty() || text.contains(' ')) return Result.Err(Failure.INVALID)
            val lower = text.lowercase(Locale.ROOT)
            if (!lower.startsWith("http://") && !lower.startsWith("https://")) {
                if (text.contains("://")) return Result.Err(Failure.INVALID)
                text = "https://$text"
            }
            val uri = try { URI(text) } catch (_: Exception) { return Result.Err(Failure.INVALID) }
            val host = uri.host?.lowercase(Locale.ROOT)
            if (host.isNullOrEmpty() || uri.scheme?.lowercase(Locale.ROOT) !in listOf("http", "https")) return Result.Err(Failure.INVALID)
            if (uri.rawUserInfo != null || uri.port != -1) return Result.Err(Failure.UNSUPPORTED)
            val provider = providers.firstOrNull { host in it.hosts } ?: return Result.Err(Failure.UNSUPPORTED)
            val path = uri.rawPath.orEmpty().ifEmpty { "/" }
            val url = "https://$host$path" + (uri.rawQuery?.let { "?$it" } ?: "")
            return Result.Ok(LinkSource(provider.platform, url, provider.oembed?.invoke(url)))
        }

        /** Percent-encodes everything except RFC 3986 unreserved characters. */
        internal fun encode(s: String): String {
            val out = StringBuilder()
            for (b in s.toByteArray(Charsets.UTF_8)) {
                val c = b.toInt() and 0xFF
                val ch = c.toChar()
                if (ch in 'A'..'Z' || ch in 'a'..'z' || ch in '0'..'9' || ch == '-' || ch == '.' || ch == '_' || ch == '~') out.append(ch)
                else out.append('%').append(String.format(Locale.ROOT, "%02X", c))
            }
            return out.toString()
        }
    }
}

/** A link's public title and author, as its oEmbed endpoint gives them. */
@Serializable
data class LinkMetadata(val platform: String, val title: String?, val author: String?, val url: String) {
    companion object {
        /** Reads an oEmbed JSON reply. Null when it is not JSON or has neither a title nor an author. */
        fun parseOEmbed(body: String, source: LinkSource): LinkMetadata? {
            if (body.length > 256 * 1024) return null
            val obj: JsonObject = try { Json.parseToJsonElement(body).jsonObject } catch (_: Exception) { return null }
            fun str(key: String) = (obj[key] as? JsonPrimitive)?.takeIf { it.isString }?.content
            val m = LinkMetadata(source.platform, clean(str("title"), 200), clean(str("author_name"), 100), source.url)
            return if (m.title == null && m.author == null) null else m
        }

        internal fun clean(v: String?, max: Int): String? {
            if (v == null) return null
            val s = v.map { if (Character.isISOControl(it)) ' ' else it }.joinToString("")
                .split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")
            return if (s.isEmpty()) null else s.take(max)
        }
    }
}

/**
 * Settings read from a link's text by [LinkStyleMatcher]. Only what a rule found is set;
 * everything else keeps the user's current setting.
 */
data class LinkStyleSuggestion(
    val influence: PlayerInfluence? = null,
    val genre: Genre? = null,
    val mood: Mood? = null,
    val style: MelodyStyle? = null,
    val key: MusicKey? = null,
    val scale: ScaleType? = null,
    val tempo: Int? = null,
    val tempoChange: TempoChange? = null,
    val timeSignature: TimeSignature? = null,
    val guitarType: GuitarType? = null,
    val confidence: Confidence = Confidence.LOW,
    /** One line per rule that fired, in plain words, e.g. `Title: “blues” → Genre: Blues`. */
    val reasons: List<String> = emptyList(),
) {
    enum class Confidence { LOW, MEDIUM, HIGH; val raw: String get() = name.lowercase(Locale.ROOT) }
    enum class TempoChange { SLOWER, FASTER }

    val isEmpty: Boolean
        get() = influence == null && genre == null && mood == null && style == null && key == null && scale == null &&
            tempo == null && tempoChange == null && timeSignature == null && guitarType == null

    /** The request with this suggestion applied: an influence first, then each setting a rule found. */
    fun appliedTo(request: GenerationRequest): GenerationRequest {
        var r = request
        if (influence != null) r = influence.applySuggestions(r) else if (genre != null) r = r.copy(influence = null)
        genre?.let { r = r.copy(genre = it) }
        mood?.let { r = r.copy(mood = it) }
        style?.let { r = r.copy(style = it) }
        guitarType?.let { r = r.copy(guitarType = it) }
        key?.let { r = r.copy(key = it) }
        scale?.let { r = r.copy(scale = it) }
        if (r.scale.impliedMode != r.key.mode) r = r.copy(scale = counterpart(r.scale, r.key.mode))
        tempo?.let { r = r.copy(tempo = it) }
        when (tempoChange) {
            TempoChange.SLOWER -> r = r.copy(tempo = Math.round(r.tempo * 0.75).toInt())
            TempoChange.FASTER -> r = r.copy(tempo = Math.round(r.tempo * 1.3).toInt())
            null -> {}
        }
        if (tempo != null || tempoChange != null) r = r.copy(tempo = r.tempo.coerceIn(40, 220))
        timeSignature?.let { r = r.copy(timeSignature = it) }
        return r
    }

    companion object {
        internal fun counterpart(scale: ScaleType, mode: KeyMode): ScaleType = when (mode) {
            KeyMode.MAJOR -> if (scale == ScaleType.MINOR_PENTATONIC || scale == ScaleType.BLUES) ScaleType.MAJOR_PENTATONIC else ScaleType.MAJOR
            KeyMode.MINOR -> if (scale == ScaleType.MAJOR_PENTATONIC) ScaleType.MINOR_PENTATONIC else ScaleType.MINOR
        }
    }
}

/** Fixed keyword and artist rules that read a link's title, author and the user's description. */
object LinkStyleMatcher {
    const val NOTE = "Matched on this phone by F WORD's built-in keyword and artist list — not AI. " +
        "Only the link's public title and author were read; the audio was not downloaded or analysed, " +
        "and the melody you generate will be new."

    internal class Rule<V>(val phrases: List<String>, val value: V)

    // Longer and more specific phrases come first: the first rule that matches wins.
    internal val genreRules = listOf(
        Rule(listOf("dangdut koplo", "dangdut", "koplo", "orkes melayu", "irama melayu", "pantura"), Genre.DANGDUT),
        Rule(listOf("blues rock", "blues", "bluesy", "12 bar"), Genre.BLUES),
        Rule(listOf("prog metal", "heavy metal", "death metal", "metalcore", "metal", "djent", "thrash", "deathcore"), Genre.METAL),
        Rule(listOf("bossa nova", "jazz", "jazzy", "bossa", "bebop", "swing", "fusion"), Genre.JAZZ),
        Rule(listOf("alternative rock", "alt rock", "alternative", "grunge", "post grunge", "emo"), Genre.ALTERNATIVE_ROCK),
        Rule(listOf("indie rock", "indie pop", "indie", "bedroom pop", "shoegaze", "dream pop"), Genre.INDIE),
        Rule(listOf("post rock", "soundtrack", "cinematic", "orchestral", "trailer", "ost", "film score"), Genre.CINEMATIC),
        Rule(listOf("lo fi", "lofi", "ambient", "chillhop", "meditation", "atmospheric"), Genre.AMBIENT),
        Rule(listOf("fingerstyle", "acoustic", "akustik", "unplugged"), Genre.ACOUSTIC),
        Rule(listOf("bluegrass", "country", "folk"), Genre.FOLK),
        Rule(listOf("pop punk", "hard rock", "classic rock", "rock", "punk"), Genre.ROCK),
        Rule(listOf("neo soul", "neosoul", "r and b", "rnb", "k pop", "kpop", "j pop", "pop", "soul", "funk"), Genre.POP),
    )

    internal val moodRules = listOf(
        Rule(listOf("patah hati", "heartbreak", "sad", "sedih", "tears", "crying", "cry", "broken"), Mood.SAD),
        Rule(listOf("melancholy", "melancholic", "galau", "nostalgia", "nostalgic", "rindu", "kangen", "lonely", "sepi", "kenangan"), Mood.MELANCHOLIC),
        Rule(listOf("love song", "romantic", "romantis", "love", "cinta", "sayang", "wedding"), Mood.ROMANTIC),
        Rule(listOf("happy", "senang", "bahagia", "ceria", "joy", "sunny", "summer", "fun"), Mood.HAPPY),
        Rule(listOf("dark", "gelap", "evil", "horror", "doom"), Mood.DARK),
        Rule(listOf("mysterious", "misterius", "mystery", "psychedelic", "dreamy"), Mood.MYSTERIOUS),
        Rule(listOf("energetic", "semangat", "upbeat", "hype", "party", "workout", "power"), Mood.ENERGETIC),
        Rule(listOf("peaceful", "calm", "tenang", "santai", "chill", "relaxing", "relax", "sleep", "study"), Mood.PEACEFUL),
        Rule(listOf("emotional", "emosional", "soulful", "touching", "ballad"), Mood.EMOTIONAL),
    )

    internal val styleRules = listOf(
        Rule(listOf("blues licks", "licks", "lick"), MelodyStyle.BLUES_LICKS),
        Rule(listOf("guitar solo", "solo", "shred", "improvisation", "improv"), MelodyStyle.GUITAR_SOLO),
        Rule(listOf("riffs", "riff"), MelodyStyle.MELODIC_RIFF),
        Rule(listOf("hook", "intro"), MelodyStyle.GUITAR_HOOK),
        Rule(listOf("ambient lead", "atmospheric", "lo fi", "lofi"), MelodyStyle.AMBIENT_LEAD),
        Rule(listOf("ballad"), MelodyStyle.EMOTIONAL_LEAD),
        Rule(listOf("melody", "melodi", "vocal line"), MelodyStyle.MAIN_MELODY),
    )

    internal val scaleRules = listOf(
        Rule(listOf("harmonic minor"), ScaleType.HARMONIC_MINOR),
        Rule(listOf("minor pentatonic"), ScaleType.MINOR_PENTATONIC),
        Rule(listOf("major pentatonic"), ScaleType.MAJOR_PENTATONIC),
        Rule(listOf("blues scale"), ScaleType.BLUES),
        Rule(listOf("dorian"), ScaleType.DORIAN),
        Rule(listOf("mixolydian"), ScaleType.MIXOLYDIAN),
        Rule(listOf("pentatonic"), ScaleType.MINOR_PENTATONIC),
    )

    internal val tempoRules = listOf(
        Rule(listOf("slow", "pelan", "lambat", "slowed"), LinkStyleSuggestion.TempoChange.SLOWER),
        Rule(listOf("fast", "cepat", "speed", "shred", "uptempo"), LinkStyleSuggestion.TempoChange.FASTER),
    )

    /** A general genre per artist (and, for the players behind the phrasing presets, that preset). */
    internal class Artist(val names: List<String>, val genre: Genre, val influence: PlayerInfluence? = null)

    internal val artists: List<Artist> = buildList {
        add(Artist(listOf("john mayer"), Genre.BLUES, PlayerInfluence.BLUES_POP_SOUL))
        add(Artist(listOf("mateus asato"), Genre.POP, PlayerInfluence.NEO_SOUL_LEGATO))
        add(Artist(listOf("eric johnson"), Genre.ROCK, PlayerInfluence.CASCADING_PENTATONIC))
        add(Artist(listOf("john petrucci", "petrucci", "dream theater"), Genre.METAL, PlayerInfluence.PROG_SHRED))
        add(Artist(listOf("jack jezzro", "jezzro"), Genre.JAZZ, PlayerInfluence.JAZZ_GOSPEL))
        add(Artist(listOf("jimi hendrix", "hendrix"), Genre.BLUES, PlayerInfluence.PSYCHEDELIC_BLUES))
        add(Artist(listOf("joe bonamassa", "bonamassa"), Genre.BLUES, PlayerInfluence.MODERN_BLUES_ROCK))
        add(Artist(listOf("eric clapton", "clapton"), Genre.ROCK, PlayerInfluence.CLASSIC_BLUES_ROCK))
        fun genre(g: Genre, names: List<String>) = names.forEach { add(Artist(listOf(it), g)) }
        genre(Genre.BLUES, listOf("b b king", "bb king", "stevie ray vaughan", "srv", "gary moore", "albert king", "freddie king", "buddy guy",
            "john lee hooker", "muddy waters", "gary clark jr"))
        genre(Genre.ROCK, listOf("led zeppelin", "jimmy page", "the beatles", "ac dc", "acdc", "guns n roses", "deep purple", "rolling stones",
            "foo fighters", "red hot chili peppers", "santana", "van halen", "joe satriani", "steve vai", "paul gilbert",
            "pink floyd", "david gilmour", "dire straits", "mark knopfler", "green day", "dewa 19", "slank", "jamrud", "god bless",
            "the rain", "seringai"))
        genre(Genre.ALTERNATIVE_ROCK, listOf("radiohead", "nirvana", "pearl jam", "linkin park", "paramore", "foo fighter", "the smashing pumpkins",
            "muse band", "barasuara", "the 1975"))
        genre(Genre.METAL, listOf("metallica", "iron maiden", "megadeth", "slayer", "pantera", "avenged sevenfold", "slipknot", "black sabbath",
            "polyphia", "animals as leaders", "periphery", "tesseract", "gojira", "yngwie malmsteen", "kirk hammett",
            "burgerkill", "deadsquad"))
        genre(Genre.JAZZ, listOf("pat metheny", "wes montgomery", "george benson", "joe pass", "django reinhardt", "miles davis", "john coltrane",
            "snarky puppy", "tom misch", "tohpati", "dewa budjana"))
        genre(Genre.POP, listOf("taylor swift", "bruno mars", "coldplay", "adele", "the weeknd", "justin bieber", "ariana grande", "billie eilish",
            "olivia rodrigo", "dua lipa", "harry styles", "maroon 5", "blackpink", "newjeans", "tulus", "raisa", "isyana sarasvati",
            "afgan", "rossa", "mahalini", "lyodra", "sheila on 7", "kahitna", "d masiv", "dmasiv", "judika", "bernadya",
            "kunto aji", "tiara andini", "peterpan", "ed sheeran"))
        genre(Genre.INDIE, listOf("arctic monkeys", "the strokes", "tame impala", "mac demarco", "cigarettes after sex", "hindia", "pamungkas",
            "reality club", "efek rumah kaca", "white shoes and the couples company", "sal priadi", "lomba sihir"))
        genre(Genre.ACOUSTIC, listOf("jason mraz", "jack johnson", "sungha jung", "tommy emmanuel", "andy mckee", "kotaro oshio"))
        genre(Genre.FOLK, listOf("bob dylan", "simon and garfunkel", "johnny cash", "dolly parton", "chris stapleton", "zach bryan", "noah kahan",
            "mumford and sons", "the lumineers", "bon iver", "fourtwnty", "payung teduh", "dialog dini hari", "banda neira",
            "iwan fals", "ebiet g ade", "nadin amizah"))
        genre(Genre.CINEMATIC, listOf("hans zimmer", "ludovico einaudi", "joe hisaishi", "explosions in the sky", "ennio morricone"))
        genre(Genre.AMBIENT, listOf("brian eno", "sigur ros", "lofi girl", "chillhop music"))
        genre(Genre.DANGDUT, listOf("rhoma irama", "soneta group", "evi tamala", "evie tamala", "elvy sukaesih", "rita sugiarto", "meggi z",
            "meggy z", "mansyur s", "a rafiq", "iis dahlia", "ikke nurjanah", "cucu cahyati", "camelia malik",
            "hamdan att", "muchsin alatas", "ida laila", "itje trisnawati", "noer halimah", "jhonny iskandar",
            "dewi perssik", "inul daratista", "via vallen", "nella kharisma", "happy asmara", "denny caknan",
            "lesti kejora", "ayu ting ting", "cita citata", "siti badriah", "iyeth bustami", "mega mustika",
            "wiwik sagita", "tasya rosmala", "om monata", "new pallapa", "om sera", "om adella", "fildan"))
    }

    /** What each guitar-friendly genre default sets when the text names a genre but not these. */
    internal class GenreDefault(val key: MusicKey, val scale: ScaleType, val tempo: Int, val style: MelodyStyle, val guitar: GuitarType?)

    internal fun defaults(genre: Genre): GenreDefault = when (genre) {
        Genre.POP -> GenreDefault(MusicKey(7, KeyMode.MAJOR), ScaleType.MAJOR_PENTATONIC, 100, MelodyStyle.MAIN_MELODY, null)
        Genre.ROCK -> GenreDefault(MusicKey(4, KeyMode.MINOR), ScaleType.MINOR_PENTATONIC, 116, MelodyStyle.MELODIC_RIFF, GuitarType.OVERDRIVE_ELECTRIC)
        Genre.ALTERNATIVE_ROCK -> GenreDefault(MusicKey(9, KeyMode.MINOR), ScaleType.MINOR, 108, MelodyStyle.MELODIC_RIFF, GuitarType.OVERDRIVE_ELECTRIC)
        Genre.INDIE -> GenreDefault(MusicKey(2, KeyMode.MAJOR), ScaleType.MAJOR_PENTATONIC, 104, MelodyStyle.GUITAR_HOOK, GuitarType.CLEAN_ELECTRIC)
        Genre.BLUES -> GenreDefault(MusicKey(9, KeyMode.MINOR), ScaleType.BLUES, 78, MelodyStyle.BLUES_LICKS, null)
        Genre.JAZZ -> GenreDefault(MusicKey(7, KeyMode.MAJOR), ScaleType.MAJOR, 112, MelodyStyle.MAIN_MELODY, GuitarType.CLEAN_ELECTRIC)
        Genre.METAL -> GenreDefault(MusicKey(4, KeyMode.MINOR), ScaleType.HARMONIC_MINOR, 140, MelodyStyle.GUITAR_SOLO, GuitarType.DISTORTION_ELECTRIC)
        Genre.ACOUSTIC -> GenreDefault(MusicKey(7, KeyMode.MAJOR), ScaleType.MAJOR_PENTATONIC, 88, MelodyStyle.MAIN_MELODY, GuitarType.ACOUSTIC_STEEL)
        Genre.AMBIENT -> GenreDefault(MusicKey(2, KeyMode.MAJOR), ScaleType.MAJOR_PENTATONIC, 68, MelodyStyle.AMBIENT_LEAD, GuitarType.CLEAN_ELECTRIC)
        Genre.FOLK -> GenreDefault(MusicKey(7, KeyMode.MAJOR), ScaleType.MAJOR, 96, MelodyStyle.MAIN_MELODY, GuitarType.ACOUSTIC_STEEL)
        Genre.CINEMATIC -> GenreDefault(MusicKey(2, KeyMode.MINOR), ScaleType.MINOR, 72, MelodyStyle.EMOTIONAL_LEAD, null)
        Genre.DANGDUT -> GenreDefault(MusicKey(9, KeyMode.MINOR), ScaleType.HARMONIC_MINOR, 124, MelodyStyle.MAIN_MELODY, null)
    }

    /** One piece of text to read, in priority order: the user's description, then the title, then the author. */
    internal class Source(val label: String, val raw: String, val isAuthor: Boolean = false) {
        private val folded = fold(raw)
        val words = " " + words(folded) + " "
        private val compact = words.replace(" ", "")
        private val hashtags = hashtags(folded)

        fun find(phrase: String): Boolean {
            if (words.contains(" $phrase ")) return true
            val joined = phrase.replace(" ", "")
            if (joined.length >= 4 && hashtags.any { it.startsWith(joined) }) return true
            if (isAuthor && joined.length >= 8 && compact.contains(joined)) return true
            return false
        }
    }

    internal fun fold(s: String): String =
        Normalizer.normalize(s, Normalizer.Form.NFKD).replace(Regex("\\p{Mn}+"), "").lowercase(Locale.ROOT)

    private fun isWordChar(c: Char) = c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9'

    /** Letters and digits only, single spaces; "&" reads as "and" and apostrophes join. */
    internal fun words(folded: String): String {
        val out = StringBuilder()
        var lastSpace = true
        for (ch in folded.replace("&", " and ")) {
            if (ch == '\'' || ch == '’' || ch == '`') continue
            if (isWordChar(ch)) { out.append(ch); lastSpace = false } else if (!lastSpace) { out.append(' '); lastSpace = true }
        }
        return out.toString().trim()
    }

    internal fun hashtags(folded: String): List<String> {
        val tags = mutableListOf<String>()
        var current: StringBuilder? = null
        for (ch in "$folded ") {
            if (ch == '#') {
                current?.takeIf { it.isNotEmpty() }?.let { tags.add(it.toString()) }
                current = StringBuilder()
            } else if (current != null) {
                if (isWordChar(ch)) current.append(ch) else {
                    if (current.isNotEmpty()) tags.add(current.toString())
                    current = null
                }
            }
        }
        return tags
    }

    private class Hit<V>(val value: V, val phrase: String, val source: Source)

    private fun <V> first(rules: List<Rule<V>>, sources: List<Source>): Hit<V>? {
        for (source in sources) for (rule in rules) {
            rule.phrases.firstOrNull { source.find(it) }?.let { return Hit(rule.value, it, source) }
        }
        return null
    }

    private fun firstArtist(sources: List<Source>): Hit<Artist>? {
        for (source in sources) for (artist in artists) {
            artist.names.firstOrNull { source.find(it) }?.let { return Hit(artist, it, source) }
        }
        return null
    }

    private fun q(phrase: String) = "“$phrase”"

    private fun explicitTempo(sources: List<Source>): Pair<Int, Source>? {
        for (s in sources) for (p in listOf(" (\\d{2,3}) ?bpm ", " bpm ?(\\d{2,3}) ", " tempo (\\d{2,3}) ")) {
            val bpm = Regex(p).find(s.words)?.groupValues?.get(1)?.toIntOrNull() ?: continue
            if (bpm in 40..220) return bpm to s
        }
        return null
    }

    private fun explicitTimeSignature(sources: List<Source>): Hit<TimeSignature>? {
        for (s in sources) {
            Regex("(?<![0-9])([2346])/([48])(?![0-9])").find(s.raw)?.let { m ->
                val ts = TimeSignature(m.groupValues[1].toInt(), m.groupValues[2].toInt())
                if (ts in TimeSignature.presets) return Hit(ts, m.value, s)
            }
            for (word in listOf("waltz", "vals")) if (s.find(word)) return Hit(TimeSignature.THREE_FOUR, word, s)
        }
        return null
    }

    private class KeyHit(val tonic: Int, val mode: KeyMode?, val phrase: String, val source: Source)

    /** A key written out: "key of G", "in A minor", "in F#m", "E minor", "Am backing track", "nada dasar D" (Indonesian). */
    private fun explicitKey(sources: List<Source>): KeyHit? {
        val patterns = listOf(
            // The note must end there ("key of G", not the "g" of "key gitar").
            "(?i:\\b(?:key|nada dasar)(?: of|:)?\\s+)([A-Ga-g])([#b]?)(?:\\s*(?i:(major|minor|mayor|maj|min))\\b|(m)\\b|(?![A-Za-z#]))",
            "\\b([A-G])([#b]?)\\s?(?i:(major|minor|mayor))\\b",
            "(?i:\\bin\\s)([A-G])([#b]?)(m)\\b",
            "\\b([A-G])([#b]?)(m?)\\s(?i:backing|jam track)\\b",
        )
        for (s in sources) {
            val text = s.raw.replace("♯", "#").replace("♭", "b")
            for (p in patterns) {
                val m = Regex(p).find(text) ?: continue
                val pc = PitchSpeller.pitchClass(m.groupValues[1].uppercase(Locale.ROOT) + m.groupValues[2]) ?: continue
                val modeWord = m.groupValues.drop(3).firstOrNull { it.isNotEmpty() }?.lowercase(Locale.ROOT).orEmpty()
                val mode = when (modeWord) {
                    "m", "min", "minor" -> KeyMode.MINOR
                    "maj", "major", "mayor" -> KeyMode.MAJOR
                    else -> null
                }
                return KeyHit(pc, mode, m.value.trim(), s)
            }
        }
        return null
    }

    /** Reads the description first (the user's own words win), then the title, then the author. */
    fun suggest(metadata: LinkMetadata?, description: String?): LinkStyleSuggestion {
        val sources = mutableListOf<Source>()
        description?.trim()?.takeIf { it.isNotEmpty() }?.let { sources.add(Source("Your description", it)) }
        metadata?.title?.takeIf { it.isNotEmpty() }?.let { sources.add(Source("Title", it)) }
        metadata?.author?.takeIf { it.isNotEmpty() }?.let {
            sources.add(Source("Author", it.replace("VEVO", " ").replace(" - Topic", " "), isAuthor = true))
        }
        if (sources.isEmpty()) return LinkStyleSuggestion()

        var influence: PlayerInfluence? = null
        var genre: Genre? = null
        var mood: Mood? = null
        var style: MelodyStyle? = null
        var key: MusicKey? = null
        var scale: ScaleType? = null
        var tempo: Int? = null
        var tempoChange: LinkStyleSuggestion.TempoChange? = null
        var timeSignature: TimeSignature? = null
        var guitar: GuitarType? = null
        val reasons = mutableListOf<String>()
        var found = 0

        val text = sources.filter { !it.isAuthor }
        val artist = firstArtist(sources)
        if (artist != null) {
            val inf = artist.value.influence
            if (inf != null) {
                influence = inf
                reasons.add("${artist.source.label}: ${q(artist.phrase)} → Player influence: ${inf.displayName} (sets genre, mood, style, scale, guitar and tempo)")
            } else {
                genre = artist.value.genre
                reasons.add("${artist.source.label}: ${q(artist.phrase)} → Genre: ${artist.value.genre.displayName} (artist list)")
            }
            found++
        }
        val g = first(genreRules, text) ?: if (artist == null) first(genreRules, sources) else null
        if (g != null) {
            if (g.value != (genre ?: influence?.suggested?.genre)) {
                genre = g.value
                reasons.add("${g.source.label}: ${q(g.phrase)} → Genre: ${g.value.displayName}")
            }
            found++
        }
        first(moodRules, text)?.let { mood = it.value; reasons.add("${it.source.label}: ${q(it.phrase)} → Mood: ${it.value.displayName}"); found++ }
        first(styleRules, text)?.let { style = it.value; reasons.add("${it.source.label}: ${q(it.phrase)} → Melody style: ${it.value.displayName}"); found++ }
        first(scaleRules, text)?.let { scale = it.value; reasons.add("${it.source.label}: ${q(it.phrase)} → Scale: ${it.value.displayName}"); found++ }
        explicitKey(text)?.let { k ->
            val mode = k.mode ?: influence?.suggested?.mode ?: genre?.let { defaults(it).key.mode } ?: KeyMode.MAJOR
            val mk = MusicKey(k.tonic, mode)
            key = mk
            reasons.add("${k.source.label}: “${k.phrase}” → Key: ${mk.displayName}")
            found++
        }
        val t = explicitTempo(text)
        if (t != null) {
            tempo = t.first
            reasons.add("${t.second.label}: “${t.first} BPM” → Tempo: ${t.first} BPM")
            found++
        } else first(tempoRules, text)?.let {
            tempoChange = it.value
            val what = if (it.value == LinkStyleSuggestion.TempoChange.SLOWER) "about a quarter slower" else "about a third faster"
            reasons.add("${it.source.label}: ${q(it.phrase)} → Tempo: $what")
            found++
        }
        explicitTimeSignature(text)?.let {
            timeSignature = it.value
            reasons.add("${it.source.label}: “${it.phrase}” → Time: ${it.value.displayName}")
            found++
        }

        // A genre without a player preset brings guitar-friendly defaults for what the text did not say.
        val gen = genre
        if (gen != null && influence == null) {
            val d = defaults(gen)
            val filled = mutableListOf<String>()
            if (key == null) {
                var k = d.key
                val m = mood
                // A sad song in a major-key genre (or a happy one in a minor-key genre) takes the relative key.
                if (m != null && m.prefersMinor != (k.mode == KeyMode.MINOR)) {
                    k = if (k.mode == KeyMode.MAJOR) MusicKey(k.tonic + 9, KeyMode.MINOR) else MusicKey(k.tonic + 3, KeyMode.MAJOR)
                }
                key = k
                filled.add(k.displayName)
            }
            val kk = key!!
            if (scale == null) {
                val sc = if (d.scale.impliedMode == kk.mode) d.scale else LinkStyleSuggestion.counterpart(d.scale, kk.mode)
                scale = sc
                filled.add("${sc.displayName} scale")
            }
            if (tempo == null) { tempo = d.tempo; filled.add("${d.tempo} BPM") }
            if (style == null) { style = d.style; filled.add(d.style.displayName) }
            if (d.guitar != null && guitar == null) { guitar = d.guitar; filled.add(d.guitar.displayName) }
            if (filled.isNotEmpty()) reasons.add("Usual for ${gen.displayName} → ${filled.joinToString(", ")}")
        }

        val hasGenre = genre != null || influence != null
        val confidence = when {
            !hasGenre -> LinkStyleSuggestion.Confidence.LOW
            found >= 3 -> LinkStyleSuggestion.Confidence.HIGH
            else -> LinkStyleSuggestion.Confidence.MEDIUM
        }
        return LinkStyleSuggestion(influence, genre, mood, style, key, scale, tempo, tempoChange, timeSignature, guitar, confidence, reasons)
    }
}
