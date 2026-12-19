import Foundation

// Generate by link, on the phone, without a server.
//
// What this does and does not do:
// - It reads only a link's PUBLIC metadata (title, author) from the platform's own oEmbed
//   endpoint. It never downloads or analyses the audio or video.
// - `LinkStyleMatcher` turns that text, plus the user's own description, into generation
//   settings with fixed, readable rules: a keyword list (genre, mood, style, tempo, key words in
//   English and Indonesian) and a short artist list (a general genre per artist). It is NOT AI
//   and does not "recognise" songs; every setting it changes comes with the rule that fired, so
//   the app can show exactly why. With an F WORD server, the app can ask Claude instead.
// - The melody generated afterwards is new; nothing here describes or copies the linked track.

/// A supported link and where its public metadata can be read.
public struct LinkSource: Sendable, Equatable {
    public var platform: String
    /// The link as given, normalised to https without a fragment.
    public var url: String
    /// The platform's own oEmbed endpoint for this link. Nil when the platform only answers
    /// registered apps with a key (Instagram), so the phone cannot read the title.
    public var oembedURL: URL?

    public enum Failure: Error, Equatable, Sendable {
        case invalid, unsupported
        public var message: String {
            switch self {
            case .invalid: "That is not a valid link."
            case .unsupported: "Supported links: YouTube, TikTok, Spotify, SoundCloud, Vimeo and Instagram."
            }
        }
    }

    struct Provider: Sendable {
        var platform: String
        var hosts: [String]
        var oembed: (@Sendable (String) -> String)?
    }

    static let providers: [Provider] = [
        Provider(platform: "YouTube", hosts: ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be"]) { u in
            // music. and m. links are the same videos; the oEmbed endpoint knows the www. form.
            let www = u.replacingOccurrences(of: "://music.youtube.com/", with: "://www.youtube.com/")
                .replacingOccurrences(of: "://m.youtube.com/", with: "://www.youtube.com/")
            return "https://www.youtube.com/oembed?format=json&url=" + LinkSource.encode(www)
        },
        Provider(platform: "TikTok", hosts: ["tiktok.com", "www.tiktok.com", "m.tiktok.com", "vm.tiktok.com", "vt.tiktok.com"]) {
            "https://www.tiktok.com/oembed?url=" + LinkSource.encode($0)
        },
        Provider(platform: "Spotify", hosts: ["open.spotify.com"]) { "https://open.spotify.com/oembed?url=" + LinkSource.encode($0) },
        Provider(platform: "SoundCloud", hosts: ["soundcloud.com", "www.soundcloud.com", "m.soundcloud.com", "on.soundcloud.com"]) {
            "https://soundcloud.com/oembed?format=json&url=" + LinkSource.encode($0)
        },
        Provider(platform: "Vimeo", hosts: ["vimeo.com", "www.vimeo.com", "player.vimeo.com"]) {
            "https://vimeo.com/api/oembed.json?url=" + LinkSource.encode($0)
        },
        Provider(platform: "Instagram", hosts: ["instagram.com", "www.instagram.com"], oembed: nil),
    ]

    /// Checks the link and finds its platform. A link without a scheme ("youtu.be/…") is read as https.
    public static func identify(_ raw: String) -> Result<LinkSource, Failure> {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return .failure(.invalid) }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            guard !text.contains("://") else { return .failure(.invalid) }
            text = "https://" + text
        }
        guard var c = URLComponents(string: text), let host = c.host?.lowercased(), !host.isEmpty,
              ["http", "https"].contains(c.scheme?.lowercased() ?? "") else { return .failure(.invalid) }
        guard c.user == nil, c.password == nil, c.port == nil else { return .failure(.unsupported) }
        guard let provider = providers.first(where: { $0.hosts.contains(host) }) else { return .failure(.unsupported) }
        c.scheme = "https"
        c.host = host
        c.fragment = nil
        if c.path.isEmpty { c.path = "/" }
        guard let url = c.string else { return .failure(.invalid) }
        return .success(LinkSource(platform: provider.platform, url: url, oembedURL: provider.oembed.flatMap { URL(string: $0(url)) }))
    }

    /// Percent-encodes everything except RFC 3986 unreserved characters.
    static func encode(_ s: String) -> String {
        var out = ""
        for byte in s.utf8 {
            switch byte {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x2E, 0x5F, 0x7E: out.append(Character(UnicodeScalar(byte)))
            default: out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// Why the phone could not read details for this link, in words for the user.
    public func noDetailsReason(offline: Bool) -> String {
        if oembedURL == nil {
            return "\(platform) only shares a post's details with registered apps, so the phone can't read this link."
        }
        return offline ? "Couldn't reach \(platform) (no internet connection?)."
            : "\(platform) didn't share any details for this link (it may be private, removed or a short link it doesn't expand)."
    }
}

/// A link's public title and author, as its oEmbed endpoint gives them.
public struct LinkMetadata: Sendable, Equatable, Codable {
    public var platform: String
    public var title: String?
    public var author: String?
    public var url: String

    public init(platform: String, title: String?, author: String?, url: String) {
        self.platform = platform
        self.title = title
        self.author = author
        self.url = url
    }

    /// Reads an oEmbed JSON reply. Nil when it is not JSON or has neither a title nor an author.
    public static func parseOEmbed(_ data: Data, source: LinkSource) -> LinkMetadata? {
        guard data.count <= 256 * 1024,
              let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let m = LinkMetadata(platform: source.platform, title: clean(body["title"], max: 200),
                             author: clean(body["author_name"], max: 100), url: source.url)
        return m.title == nil && m.author == nil ? nil : m
    }

    static func clean(_ v: Any?, max: Int) -> String? {
        guard let s = v as? String else { return nil }
        let scalars = s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined()
        let collapsed = scalars.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.isEmpty ? nil : String(collapsed.prefix(max))
    }
}

/// Settings read from a link's text by `LinkStyleMatcher`. Only what a rule found is set;
/// everything else keeps the user's current setting.
public struct LinkStyleSuggestion: Sendable, Equatable {
    public enum Confidence: String, Sendable { case low, medium, high }
    public enum TempoChange: Sendable, Equatable { case slower, faster }

    public var influence: PlayerInfluence?
    public var genre: Genre?
    public var mood: Mood?
    public var style: MelodyStyle?
    public var key: MusicKey?
    public var scale: ScaleType?
    public var tempo: Int?
    public var tempoChange: TempoChange?
    public var timeSignature: TimeSignature?
    public var guitarType: GuitarType?
    public var confidence: Confidence = .low
    /// One line per rule that fired, in plain words, e.g. `Title: “blues” → Genre: Blues`.
    public var reasons: [String] = []

    public var isEmpty: Bool {
        influence == nil && genre == nil && mood == nil && style == nil && key == nil && scale == nil
            && tempo == nil && tempoChange == nil && timeSignature == nil && guitarType == nil
    }

    /// The request with this suggestion applied: an influence first (it sets several settings),
    /// then each setting a rule found. Key and scale are kept in agreement.
    public func applied(to request: GenerationRequest) -> GenerationRequest {
        var r = request
        if let influence { r = influence.applySuggestions(to: r) } else if genre != nil { r.influence = nil }
        if let genre { r.genre = genre }
        if let mood { r.mood = mood }
        if let style { r.style = style }
        if let guitarType { r.guitarType = guitarType }
        if let key { r.key = key }
        if let scale { r.scale = scale }
        if r.scale.impliedMode != r.key.mode { r.scale = Self.counterpart(of: r.scale, in: r.key.mode) }
        if let tempo { r.tempo = tempo }
        switch tempoChange {
        case .slower: r.tempo = Int((Double(r.tempo) * 0.75).rounded())
        case .faster: r.tempo = Int((Double(r.tempo) * 1.3).rounded())
        case nil: break
        }
        if tempo != nil || tempoChange != nil { r.tempo = min(220, max(40, r.tempo)) }
        if let timeSignature { r.timeSignature = timeSignature }
        return r
    }

    static func counterpart(of scale: ScaleType, in mode: KeyMode) -> ScaleType {
        switch (mode, scale) {
        case (.major, .minorPentatonic), (.major, .blues): .majorPentatonic
        case (.major, _): .major
        case (.minor, .majorPentatonic): .minorPentatonic
        case (.minor, _): .minor
        }
    }
}

/// Fixed keyword and artist rules that read a link's title, author and the user's description.
public enum LinkStyleMatcher {
    public static let note = "Matched on this phone by F WORD's built-in keyword and artist list — not AI. "
        + "Only the link's public title and author were read; the audio was not downloaded or analysed, "
        + "and the melody you generate will be new."

    struct Rule<Value: Sendable>: Sendable {
        var phrases: [String]
        var value: Value
    }

    // Longer and more specific phrases come first: the first rule that matches wins.
    static let genreRules: [Rule<Genre>] = [
        Rule(phrases: ["dangdut koplo", "dangdut", "koplo", "orkes melayu", "irama melayu", "pantura"], value: .dangdut),
        Rule(phrases: ["blues rock", "blues", "bluesy", "12 bar"], value: .blues),
        Rule(phrases: ["prog metal", "heavy metal", "death metal", "metalcore", "metal", "djent", "thrash", "deathcore"], value: .metal),
        Rule(phrases: ["bossa nova", "jazz", "jazzy", "bossa", "bebop", "swing", "fusion"], value: .jazz),
        Rule(phrases: ["alternative rock", "alt rock", "alternative", "grunge", "post grunge", "emo"], value: .alternativeRock),
        Rule(phrases: ["indie rock", "indie pop", "indie", "bedroom pop", "shoegaze", "dream pop"], value: .indie),
        Rule(phrases: ["post rock", "soundtrack", "cinematic", "orchestral", "trailer", "ost", "film score"], value: .cinematic),
        Rule(phrases: ["lo fi", "lofi", "ambient", "chillhop", "meditation", "atmospheric"], value: .ambient),
        Rule(phrases: ["fingerstyle", "acoustic", "akustik", "unplugged"], value: .acoustic),
        Rule(phrases: ["bluegrass", "country", "folk"], value: .folk),
        Rule(phrases: ["pop punk", "hard rock", "classic rock", "rock", "punk"], value: .rock),
        Rule(phrases: ["neo soul", "neosoul", "r and b", "rnb", "k pop", "kpop", "j pop", "pop", "soul", "funk"], value: .pop),
    ]

    static let moodRules: [Rule<Mood>] = [
        Rule(phrases: ["patah hati", "heartbreak", "sad", "sedih", "tears", "crying", "cry", "broken"], value: .sad),
        Rule(phrases: ["melancholy", "melancholic", "galau", "nostalgia", "nostalgic", "rindu", "kangen", "lonely", "sepi", "kenangan"], value: .melancholic),
        Rule(phrases: ["love song", "romantic", "romantis", "love", "cinta", "sayang", "wedding"], value: .romantic),
        Rule(phrases: ["happy", "senang", "bahagia", "ceria", "joy", "sunny", "summer", "fun"], value: .happy),
        Rule(phrases: ["dark", "gelap", "evil", "horror", "doom"], value: .dark),
        Rule(phrases: ["mysterious", "misterius", "mystery", "psychedelic", "dreamy"], value: .mysterious),
        Rule(phrases: ["energetic", "semangat", "upbeat", "hype", "party", "workout", "power"], value: .energetic),
        Rule(phrases: ["peaceful", "calm", "tenang", "santai", "chill", "relaxing", "relax", "sleep", "study"], value: .peaceful),
        Rule(phrases: ["emotional", "emosional", "soulful", "touching", "ballad"], value: .emotional),
    ]

    static let styleRules: [Rule<MelodyStyle>] = [
        Rule(phrases: ["blues licks", "licks", "lick"], value: .bluesLicks),
        Rule(phrases: ["guitar solo", "solo", "shred", "improvisation", "improv"], value: .guitarSolo),
        Rule(phrases: ["riffs", "riff"], value: .melodicRiff),
        Rule(phrases: ["hook", "intro"], value: .guitarHook),
        Rule(phrases: ["ambient lead", "atmospheric", "lo fi", "lofi"], value: .ambientLead),
        Rule(phrases: ["ballad"], value: .emotionalLead),
        Rule(phrases: ["melody", "melodi", "vocal line"], value: .mainMelody),
    ]

    static let scaleRules: [Rule<ScaleType>] = [
        Rule(phrases: ["harmonic minor"], value: .harmonicMinor),
        Rule(phrases: ["minor pentatonic"], value: .minorPentatonic),
        Rule(phrases: ["major pentatonic"], value: .majorPentatonic),
        Rule(phrases: ["blues scale"], value: .blues),
        Rule(phrases: ["dorian"], value: .dorian),
        Rule(phrases: ["mixolydian"], value: .mixolydian),
        Rule(phrases: ["pentatonic"], value: .minorPentatonic),
    ]

    static let tempoRules: [Rule<LinkStyleSuggestion.TempoChange>] = [
        Rule(phrases: ["slow", "pelan", "lambat", "slowed"], value: .slower),
        Rule(phrases: ["fast", "cepat", "speed", "shred", "uptempo"], value: .faster),
    ]

    /// A general genre per artist (and, for the players behind the phrasing presets, that preset).
    /// Only names unlikely to be ordinary words are listed.
    struct Artist: Sendable {
        var names: [String]
        var genre: Genre
        var influence: PlayerInfluence?
    }

    static let artists: [Artist] = {
        var list: [Artist] = [
            Artist(names: ["john mayer"], genre: .blues, influence: .bluesPopSoul),
            Artist(names: ["mateus asato"], genre: .pop, influence: .neoSoulLegato),
            Artist(names: ["eric johnson"], genre: .rock, influence: .cascadingPentatonic),
            Artist(names: ["john petrucci", "petrucci", "dream theater"], genre: .metal, influence: .progShred),
            Artist(names: ["jack jezzro", "jezzro"], genre: .jazz, influence: .jazzGospel),
            Artist(names: ["jimi hendrix", "hendrix"], genre: .blues, influence: .psychedelicBlues),
            Artist(names: ["joe bonamassa", "bonamassa"], genre: .blues, influence: .modernBluesRock),
            Artist(names: ["eric clapton", "clapton"], genre: .rock, influence: .classicBluesRock),
        ]
        func add(_ genre: Genre, _ names: [String]) { list.append(contentsOf: names.map { Artist(names: [$0], genre: genre, influence: nil) }) }
        add(.blues, ["b b king", "bb king", "stevie ray vaughan", "srv", "gary moore", "albert king", "freddie king", "buddy guy",
                     "john lee hooker", "muddy waters", "gary clark jr"])
        add(.rock, ["led zeppelin", "jimmy page", "the beatles", "ac dc", "acdc", "guns n roses", "deep purple", "rolling stones",
                    "foo fighters", "red hot chili peppers", "santana", "van halen", "joe satriani", "steve vai", "paul gilbert",
                    "pink floyd", "david gilmour", "dire straits", "mark knopfler", "green day", "dewa 19", "slank", "jamrud", "god bless",
                    "the rain", "seringai"])
        add(.alternativeRock, ["radiohead", "nirvana", "pearl jam", "linkin park", "paramore", "foo fighter", "the smashing pumpkins",
                               "muse band", "barasuara", "the 1975"])
        add(.metal, ["metallica", "iron maiden", "megadeth", "slayer", "pantera", "avenged sevenfold", "slipknot", "black sabbath",
                     "polyphia", "animals as leaders", "periphery", "tesseract", "gojira", "yngwie malmsteen", "kirk hammett",
                     "burgerkill", "deadsquad"])
        add(.jazz, ["pat metheny", "wes montgomery", "george benson", "joe pass", "django reinhardt", "miles davis", "john coltrane",
                    "snarky puppy", "tom misch", "tohpati", "dewa budjana"])
        add(.pop, ["taylor swift", "bruno mars", "coldplay", "adele", "the weeknd", "justin bieber", "ariana grande", "billie eilish",
                   "olivia rodrigo", "dua lipa", "harry styles", "maroon 5", "blackpink", "newjeans", "tulus", "raisa", "isyana sarasvati",
                   "afgan", "rossa", "mahalini", "lyodra", "sheila on 7", "kahitna", "d masiv", "dmasiv", "judika", "bernadya",
                   "kunto aji", "tiara andini", "peterpan", "ed sheeran"])
        add(.indie, ["arctic monkeys", "the strokes", "tame impala", "mac demarco", "cigarettes after sex", "hindia", "pamungkas",
                     "reality club", "efek rumah kaca", "white shoes and the couples company", "sal priadi", "lomba sihir"])
        add(.acoustic, ["jason mraz", "jack johnson", "sungha jung", "tommy emmanuel", "andy mckee", "kotaro oshio"])
        add(.folk, ["bob dylan", "simon and garfunkel", "johnny cash", "dolly parton", "chris stapleton", "zach bryan", "noah kahan",
                    "mumford and sons", "the lumineers", "bon iver", "fourtwnty", "payung teduh", "dialog dini hari", "banda neira",
                    "iwan fals", "ebiet g ade", "nadin amizah"])
        add(.cinematic, ["hans zimmer", "ludovico einaudi", "joe hisaishi", "explosions in the sky", "ennio morricone"])
        add(.ambient, ["brian eno", "sigur ros", "lofi girl", "chillhop music"])
        add(.dangdut, ["rhoma irama", "soneta group", "evi tamala", "evie tamala", "elvy sukaesih", "rita sugiarto", "meggi z",
                       "meggy z", "mansyur s", "a rafiq", "iis dahlia", "ikke nurjanah", "cucu cahyati", "camelia malik",
                       "hamdan att", "muchsin alatas", "ida laila", "itje trisnawati", "noer halimah", "jhonny iskandar",
                       "dewi perssik", "inul daratista", "via vallen", "nella kharisma", "happy asmara", "denny caknan",
                       "lesti kejora", "ayu ting ting", "cita citata", "siti badriah", "iyeth bustami", "mega mustika",
                       "wiwik sagita", "tasya rosmala", "om monata", "new pallapa", "om sera", "om adella", "fildan"])
        return list
    }()

    /// What each guitar-friendly genre default sets when the text names a genre but not these.
    struct GenreDefault: Sendable {
        var key: MusicKey
        var scale: ScaleType
        var tempo: Int
        var style: MelodyStyle
        var guitar: GuitarType?
    }

    static func defaults(for genre: Genre) -> GenreDefault {
        switch genre {
        case .pop: GenreDefault(key: MusicKey(tonic: 7, mode: .major), scale: .majorPentatonic, tempo: 100, style: .mainMelody, guitar: nil)
        case .rock: GenreDefault(key: MusicKey(tonic: 4, mode: .minor), scale: .minorPentatonic, tempo: 116, style: .melodicRiff, guitar: .overdriveElectric)
        case .alternativeRock: GenreDefault(key: MusicKey(tonic: 9, mode: .minor), scale: .minor, tempo: 108, style: .melodicRiff, guitar: .overdriveElectric)
        case .indie: GenreDefault(key: MusicKey(tonic: 2, mode: .major), scale: .majorPentatonic, tempo: 104, style: .guitarHook, guitar: .cleanElectric)
        case .blues: GenreDefault(key: MusicKey(tonic: 9, mode: .minor), scale: .blues, tempo: 78, style: .bluesLicks, guitar: nil)
        case .jazz: GenreDefault(key: MusicKey(tonic: 7, mode: .major), scale: .major, tempo: 112, style: .mainMelody, guitar: .cleanElectric)
        case .metal: GenreDefault(key: MusicKey(tonic: 4, mode: .minor), scale: .harmonicMinor, tempo: 140, style: .guitarSolo, guitar: .distortionElectric)
        case .acoustic: GenreDefault(key: MusicKey(tonic: 7, mode: .major), scale: .majorPentatonic, tempo: 88, style: .mainMelody, guitar: .acousticSteel)
        case .ambient: GenreDefault(key: MusicKey(tonic: 2, mode: .major), scale: .majorPentatonic, tempo: 68, style: .ambientLead, guitar: .cleanElectric)
        case .folk: GenreDefault(key: MusicKey(tonic: 7, mode: .major), scale: .major, tempo: 96, style: .mainMelody, guitar: .acousticSteel)
        case .cinematic: GenreDefault(key: MusicKey(tonic: 2, mode: .minor), scale: .minor, tempo: 72, style: .emotionalLead, guitar: nil)
        case .dangdut: GenreDefault(key: MusicKey(tonic: 9, mode: .minor), scale: .harmonicMinor, tempo: 124, style: .mainMelody, guitar: nil)
        }
    }

    /// One piece of text to read, in priority order: the user's description, then the title, then the author.
    struct Source {
        var label: String
        var raw: String
        /// Folded, padded with spaces: " john mayer gravity live "
        var words: String
        /// Words without spaces (channel names such as "JohnMayerVEVO").
        var compact: String
        var hashtags: [String]
        var isAuthor: Bool

        init(label: String, raw: String, isAuthor: Bool = false) {
            self.label = label
            self.raw = raw
            self.isAuthor = isAuthor
            let folded = LinkStyleMatcher.fold(raw)
            words = " " + LinkStyleMatcher.words(folded) + " "
            compact = words.replacingOccurrences(of: " ", with: "")
            hashtags = LinkStyleMatcher.hashtags(folded)
        }

        /// The phrase as written in this source, if it is there as whole words (or starts a hashtag,
        /// or, in a channel name, appears run together).
        func find(_ phrase: String) -> Bool {
            if words.contains(" \(phrase) ") { return true }
            let joined = phrase.replacingOccurrences(of: " ", with: "")
            if joined.count >= 4, hashtags.contains(where: { $0.hasPrefix(joined) }) { return true }
            if isAuthor, joined.count >= 8, compact.contains(joined) { return true }
            return false
        }
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    /// Letters and digits only, single spaces; "&" reads as "and" and apostrophes join ("guns n' roses" → "guns n roses").
    static func words(_ folded: String) -> String {
        var out = ""
        var lastSpace = true
        for ch in folded.replacingOccurrences(of: "&", with: " and ") {
            if ch == "'" || ch == "’" || ch == "`" { continue }
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                out.append(ch)
                lastSpace = false
            } else if !lastSpace {
                out.append(" ")
                lastSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    static func hashtags(_ folded: String) -> [String] {
        var tags: [String] = []
        var current: String?
        for ch in folded + " " {
            if ch == "#" {
                if let c = current, !c.isEmpty { tags.append(c) }
                current = ""
            } else if current != nil {
                if ch.isASCII && (ch.isLetter || ch.isNumber) { current! += String(ch) } else {
                    if !current!.isEmpty { tags.append(current!) }
                    current = nil
                }
            }
        }
        return tags
    }

    static func first<V: Sendable>(_ rules: [Rule<V>], in sources: [Source]) -> (value: V, phrase: String, source: Source)? {
        for source in sources {
            for rule in rules {
                if let phrase = rule.phrases.first(where: { source.find($0) }) { return (rule.value, phrase, source) }
            }
        }
        return nil
    }

    static func firstArtist(in sources: [Source]) -> (artist: Artist, phrase: String, source: Source)? {
        for source in sources {
            for artist in artists {
                if let phrase = artist.names.first(where: { source.find($0) }) { return (artist, phrase, source) }
            }
        }
        return nil
    }

    static func quote(_ phrase: String, _ source: Source) -> String { "“\(phrase)”" }

    // MARK: - Explicit values (tempo, key, time signature)

    static func explicitTempo(_ sources: [Source]) -> (bpm: Int, source: Source)? {
        for s in sources {
            let w = s.words
            for pattern in [#" (\d{2,3}) ?bpm "#, #" bpm ?(\d{2,3}) "#, #" tempo (\d{2,3}) "#] {
                if let m = match(pattern, in: w), let bpm = Int(m[1]), (40...220).contains(bpm) { return (bpm, s) }
            }
        }
        return nil
    }

    static func explicitTimeSignature(_ sources: [Source]) -> (ts: TimeSignature, phrase: String, source: Source)? {
        for s in sources {
            if let m = match(#"(?<![0-9])([2346])/([48])(?![0-9])"#, in: s.raw), let b = Int(m[1]), let u = Int(m[2]) {
                let ts = TimeSignature(beats: b, beatUnit: u)
                if TimeSignature.presets.contains(ts) { return (ts, m[0], s) }
            }
            for word in ["waltz", "vals"] where s.find(word) { return (.threeFour, word, s) }
        }
        return nil
    }

    /// A key written out: "key of G", "in A minor", "in F#m", "E minor", "Am backing track", "nada dasar D" (Indonesian).
    static func explicitKey(_ sources: [Source]) -> (tonic: Int, mode: KeyMode?, phrase: String, source: Source)? {
        let patterns = [
            // The note must end there ("key of G", not the "g" of "key gitar").
            #"(?i:\b(?:key|nada dasar)(?: of|:)?\s+)([A-Ga-g])([#b]?)(?:\s*(?i:(major|minor|mayor|maj|min))\b|(m)\b|(?![A-Za-z#]))"#,
            #"\b([A-G])([#b]?)\s?(?i:(major|minor|mayor))\b"#,
            #"(?i:\bin\s)([A-G])([#b]?)(m)\b"#,
            #"\b([A-G])([#b]?)(m?)\s(?i:backing|jam track)\b"#,
        ]
        for s in sources {
            let text = s.raw.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
            for pattern in patterns {
                guard let m = match(pattern, in: text), let pc = PitchSpeller.pitchClass(of: m[1].uppercased() + m[2]) else { continue }
                let modeWord = m.dropFirst(3).first(where: { !$0.isEmpty })?.lowercased() ?? ""
                let mode: KeyMode? = ["m", "min", "minor"].contains(modeWord) ? .minor : (["maj", "major", "mayor"].contains(modeWord) ? .major : nil)
                return (pc, mode, m[0].trimmingCharacters(in: .whitespaces), s)
            }
        }
        return nil
    }

    /// The whole match and its groups (empty strings for groups that did not take part).
    static func match(_ pattern: String, in text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: text).map { String(text[$0]) } ?? ""
        }
    }

    // MARK: - Suggest

    /// Reads the description first (the user's own words win), then the title, then the author.
    public static func suggest(metadata: LinkMetadata?, description: String?) -> LinkStyleSuggestion {
        var sources: [Source] = []
        if let d = description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty { sources.append(Source(label: "Your description", raw: d)) }
        if let t = metadata?.title, !t.isEmpty { sources.append(Source(label: "Title", raw: t)) }
        if let a = metadata?.author, !a.isEmpty {
            let channel = a.replacingOccurrences(of: "VEVO", with: " ").replacingOccurrences(of: " - Topic", with: " ")
            sources.append(Source(label: "Author", raw: channel, isAuthor: true))
        }
        var s = LinkStyleSuggestion()
        guard !sources.isEmpty else { return s }
        var found = 0

        // Genre: a genre word in the description or title beats the artist list; the author's
        // channel name ("… Rock Channel") counts last.
        let text = sources.filter { !$0.isAuthor }
        let artist = firstArtist(in: sources)
        if let a = artist {
            if let inf = a.artist.influence {
                s.influence = inf
                s.reasons.append("\(a.source.label): \(quote(a.phrase, a.source)) → Player influence: \(inf.displayName) (sets genre, mood, style, scale, guitar and tempo)")
            } else {
                s.genre = a.artist.genre
                s.reasons.append("\(a.source.label): \(quote(a.phrase, a.source)) → Genre: \(a.artist.genre.displayName) (artist list)")
            }
            found += 1
        }
        if let g = first(genreRules, in: text) ?? (artist == nil ? first(genreRules, in: sources) : nil) {
            if g.value != (s.genre ?? s.influence?.suggested.genre) {
                s.genre = g.value
                s.reasons.append("\(g.source.label): \(quote(g.phrase, g.source)) → Genre: \(g.value.displayName)")
            }
            found += 1
        }

        if let m = first(moodRules, in: text) {
            s.mood = m.value
            s.reasons.append("\(m.source.label): \(quote(m.phrase, m.source)) → Mood: \(m.value.displayName)")
            found += 1
        }
        if let st = first(styleRules, in: text) {
            s.style = st.value
            s.reasons.append("\(st.source.label): \(quote(st.phrase, st.source)) → Melody style: \(st.value.displayName)")
            found += 1
        }
        if let sc = first(scaleRules, in: text) {
            s.scale = sc.value
            s.reasons.append("\(sc.source.label): \(quote(sc.phrase, sc.source)) → Scale: \(sc.value.displayName)")
            found += 1
        }
        let key = explicitKey(text)
        if let k = key {
            let mode = k.mode ?? s.influence?.suggested.mode ?? (s.genre.map { defaults(for: $0).key.mode }) ?? .major
            s.key = MusicKey(tonic: k.tonic, mode: mode)
            s.reasons.append("\(k.source.label): “\(k.phrase)” → Key: \(s.key!.displayName)")
            found += 1
        }
        if let t = explicitTempo(text) {
            s.tempo = t.bpm
            s.reasons.append("\(t.source.label): “\(t.bpm) BPM” → Tempo: \(t.bpm) BPM")
            found += 1
        } else if let ch = first(tempoRules, in: text) {
            s.tempoChange = ch.value
            s.reasons.append("\(ch.source.label): \(quote(ch.phrase, ch.source)) → Tempo: \(ch.value == .slower ? "about a quarter slower" : "about a third faster")")
            found += 1
        }
        if let ts = explicitTimeSignature(text) {
            s.timeSignature = ts.ts
            s.reasons.append("\(ts.source.label): “\(ts.phrase)” → Time: \(ts.ts.displayName)")
            found += 1
        }

        // A genre without a player preset brings guitar-friendly defaults for what the text did not say.
        if let genre = s.genre, s.influence == nil {
            let d = defaults(for: genre)
            var filled: [String] = []
            if s.key == nil {
                var k = d.key
                // A sad song in a major-key genre (or a happy one in a minor-key genre) takes the relative key.
                if let mood = s.mood, mood.prefersMinor != (k.mode == .minor) {
                    k = k.mode == .major ? MusicKey(tonic: k.tonic + 9, mode: .minor) : MusicKey(tonic: k.tonic + 3, mode: .major)
                }
                s.key = k
                filled.append(k.displayName)
            }
            if s.scale == nil {
                let scale = d.scale.impliedMode == s.key!.mode ? d.scale : LinkStyleSuggestion.counterpart(of: d.scale, in: s.key!.mode)
                s.scale = scale
                filled.append("\(scale.displayName) scale")
            }
            if s.tempo == nil {
                s.tempo = d.tempo
                filled.append("\(d.tempo) BPM")
            }
            if s.style == nil {
                s.style = d.style
                filled.append(d.style.displayName)
            }
            if let g = d.guitar, s.guitarType == nil {
                s.guitarType = g
                filled.append(g.displayName)
            }
            if !filled.isEmpty { s.reasons.append("Usual for \(genre.displayName) → \(filled.joined(separator: ", "))") }
        }

        let hasGenre = s.genre != nil || s.influence != nil
        s.confidence = hasGenre ? (found >= 3 ? .high : .medium) : .low
        return s
    }
}
