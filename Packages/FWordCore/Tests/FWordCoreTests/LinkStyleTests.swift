@testable import FWordCore
import Foundation
import XCTest

/// Generate by link without a server: link checks, oEmbed parsing and the keyword/artist rules.
/// The same cases are in the Android core's LinkStyleTest.kt.
final class LinkStyleTests: XCTestCase {
    private func suggest(title: String? = nil, author: String? = nil, _ description: String? = nil) -> LinkStyleSuggestion {
        let meta = (title != nil || author != nil) ? LinkMetadata(platform: "YouTube", title: title, author: author, url: "https://youtu.be/x") : nil
        return LinkStyleMatcher.suggest(metadata: meta, description: description)
    }

    // MARK: Links

    func testIdentifiesSupportedLinks() throws {
        let yt = try LinkSource.identify("  youtu.be/abc123#t=10 ").get()
        XCTAssertEqual(yt.platform, "YouTube")
        XCTAssertEqual(yt.url, "https://youtu.be/abc123")
        XCTAssertEqual(yt.oembedURL?.absoluteString, "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fyoutu.be%2Fabc123")

        let music = try LinkSource.identify("https://music.youtube.com/watch?v=abc&list=RD1").get()
        XCTAssertEqual(music.url, "https://music.youtube.com/watch?v=abc&list=RD1")
        XCTAssertEqual(music.oembedURL?.absoluteString,
                       "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3Dabc%26list%3DRD1")

        XCTAssertEqual(try LinkSource.identify("http://WWW.TikTok.com/@someone/video/123").get().oembedURL?.absoluteString,
                       "https://www.tiktok.com/oembed?url=https%3A%2F%2Fwww.tiktok.com%2F%40someone%2Fvideo%2F123")
        XCTAssertEqual(try LinkSource.identify("https://open.spotify.com/track/7abc").get().platform, "Spotify")
        XCTAssertEqual(try LinkSource.identify("https://soundcloud.com/a/b").get().platform, "SoundCloud")
        XCTAssertEqual(try LinkSource.identify("https://vimeo.com/123").get().platform, "Vimeo")

        let ig = try LinkSource.identify("https://www.instagram.com/reel/xyz/").get()
        XCTAssertEqual(ig.platform, "Instagram")
        XCTAssertNil(ig.oembedURL, "Instagram oEmbed needs an app key the phone does not have")
        XCTAssertTrue(ig.noDetailsReason(offline: false).contains("registered apps"))
    }

    func testRefusesOtherLinks() {
        XCTAssertEqual(LinkSource.identify("https://example.com/video"), .failure(.unsupported))
        XCTAssertEqual(LinkSource.identify("https://user:pw@youtube.com/watch?v=1"), .failure(.unsupported))
        XCTAssertEqual(LinkSource.identify("https://www.youtube.com:8443/watch?v=1"), .failure(.unsupported))
        XCTAssertEqual(LinkSource.identify("ftp://youtube.com/x"), .failure(.invalid))
        XCTAssertEqual(LinkSource.identify("not a link"), .failure(.invalid))
        XCTAssertEqual(LinkSource.identify(""), .failure(.invalid))
    }

    func testParsesOEmbed() throws {
        let src = try LinkSource.identify("https://youtu.be/abc").get()
        let json = #"{"title":"  Gravity\n (Live)  ","author_name":"John Mayer","html":"<iframe>"}"#
        let m = try XCTUnwrap(LinkMetadata.parseOEmbed(Data(json.utf8), source: src))
        XCTAssertEqual(m, LinkMetadata(platform: "YouTube", title: "Gravity (Live)", author: "John Mayer", url: "https://youtu.be/abc"))
        XCTAssertNil(LinkMetadata.parseOEmbed(Data(#"{"type":"video"}"#.utf8), source: src))
        XCTAssertNil(LinkMetadata.parseOEmbed(Data("<html>".utf8), source: src))
        let long = String(repeating: "a", count: 300)
        XCTAssertEqual(LinkMetadata.parseOEmbed(Data(#"{"title":"\#(long)"}"#.utf8), source: src)?.title?.count, 200)
    }

    // MARK: Rules

    func testPlayerNameSetsTheInfluence() {
        let s = suggest(title: "John Mayer - Gravity (Live in L.A.)", author: "John Mayer")
        XCTAssertEqual(s.influence, .bluesPopSoul)
        XCTAssertNil(s.genre)
        XCTAssertNil(s.key)
        XCTAssertEqual(s.confidence, .medium)
        XCTAssertTrue(s.reasons[0].hasPrefix("Title: “john mayer” → Player influence: Blues-Pop Soul"), s.reasons[0])

        // A YouTube channel name runs the words together.
        XCTAssertEqual(suggest(title: "Gravity", author: "JohnMayerVEVO").influence, .bluesPopSoul)
        XCTAssertEqual(suggest(title: "Little Wing", author: "Jimi Hendrix - Topic").influence, .psychedelicBlues)
    }

    func testCaptionWithHashtagsAndKey() {
        let s = suggest(title: "slow sad blues lick in A minor 🎸 #blues #guitartok", author: "someguitarist")
        XCTAssertEqual(s.genre, .blues)
        XCTAssertEqual(s.mood, .sad)
        XCTAssertEqual(s.style, .bluesLicks)
        XCTAssertEqual(s.key, MusicKey(tonic: 9, mode: .minor))
        XCTAssertEqual(s.scale, .blues)
        XCTAssertEqual(s.tempo, 78)
        XCTAssertEqual(s.tempoChange, .slower)
        XCTAssertEqual(s.confidence, .high)
        XCTAssertEqual(s.reasons.last, "Usual for Blues → Blues scale, 78 BPM")

        let r = s.applied(to: GenerationRequest())
        XCTAssertEqual(r.genre, .blues)
        XCTAssertEqual(r.mood, .sad)
        XCTAssertEqual(r.key, MusicKey(tonic: 9, mode: .minor))
        XCTAssertEqual(r.scale, .blues)
        XCTAssertEqual(r.tempo, 59)
        XCTAssertNil(r.influence)

        // A hashtag that starts with a keyword counts.
        XCTAssertEqual(suggest(title: "#bluesguitar #fyp").genre, .blues)
    }

    func testIndonesianDescription() {
        let s = suggest("lagu galau akustik, pelan")
        XCTAssertEqual(s.genre, .acoustic)
        XCTAssertEqual(s.mood, .melancholic)
        XCTAssertEqual(s.tempoChange, .slower)
        // Acoustic's usual key is G major; a melancholic song takes the relative minor.
        XCTAssertEqual(s.key, MusicKey(tonic: 4, mode: .minor))
        XCTAssertEqual(s.scale, .minorPentatonic)
        XCTAssertEqual(s.tempo, 88)
        XCTAssertEqual(s.style, .mainMelody)
        XCTAssertEqual(s.guitarType, .acousticSteel)
        XCTAssertEqual(s.confidence, .high)
        XCTAssertTrue(s.reasons[0].hasPrefix("Your description: “akustik” → Genre: Acoustic"), s.reasons[0])
    }

    func testGenreWordBeatsTheArtistList() {
        let s = suggest(title: "Metallica - Nothing Else Matters (Acoustic Cover)", author: "Some Guitar Covers")
        XCTAssertEqual(s.genre, .acoustic)
        XCTAssertEqual(s.reasons.count, 3)
        XCTAssertTrue(s.reasons[0].contains("Genre: Metal (artist list)"))
        XCTAssertTrue(s.reasons[1].contains("“acoustic” → Genre: Acoustic"))
        XCTAssertEqual(s.confidence, .medium)

        // The description (the user's own words) wins over the title.
        XCTAssertEqual(suggest(title: "Metal riff of the day", "jazzy version").genre, .jazz)
    }

    func testIndonesianTitleWithoutAFalseKey() {
        // "Kunci gitar" means guitar chords; the "G" of "Gitar" is not a key.
        let s = suggest(title: "Kunci Gitar Dewa 19 - Kangen", author: "Chord Indonesia")
        XCTAssertEqual(s.genre, .rock)
        XCTAssertEqual(s.mood, .melancholic)
        XCTAssertEqual(s.key, MusicKey(tonic: 4, mode: .minor), "rock's usual key, not G")
        XCTAssertEqual(s.confidence, .medium)
    }

    func testNothingToGoOn() {
        let s = suggest(title: "Bohemian Rhapsody")
        XCTAssertTrue(s.isEmpty)
        XCTAssertEqual(s.confidence, .low)
        XCTAssertTrue(s.reasons.isEmpty)
        let r = GenerationRequest(tempo: 45, influence: .progShred)
        XCTAssertEqual(s.applied(to: r), r, "an empty suggestion changes nothing (not even an out-of-range tempo)")
        XCTAssertTrue(LinkStyleMatcher.suggest(metadata: nil, description: "   ").isEmpty)
    }

    func testExplicitKeyTempoAndTime() {
        let a = suggest(title: "Backing track in Em 90 bpm")
        XCTAssertEqual(a.key, MusicKey(tonic: 4, mode: .minor))
        XCTAssertEqual(a.tempo, 90)
        XCTAssertNil(a.genre)
        XCTAssertEqual(a.confidence, .low)

        let b = suggest(title: "Am backing track - smooth jazz")
        XCTAssertEqual(b.key, MusicKey(tonic: 9, mode: .minor))
        XCTAssertEqual(b.genre, .jazz)
        XCTAssertEqual(b.scale, .minor, "jazz's usual major scale, moved to the minor key")
        XCTAssertEqual(b.tempo, 112)

        let c = suggest(title: "Waltz in D major for guitar")
        XCTAssertEqual(c.timeSignature, .threeFour)
        XCTAssertEqual(c.key, MusicKey(tonic: 2, mode: .major))

        let d = suggest(title: "Epic cinematic guitar 6/8")
        XCTAssertEqual(d.genre, .cinematic)
        XCTAssertEqual(d.timeSignature, .sixEight)
        XCTAssertEqual(d.key, MusicKey(tonic: 2, mode: .minor))

        XCTAssertEqual(suggest("blues in the key of E").key, MusicKey(tonic: 4, mode: .minor), "no mode written: blues' usual minor")
        XCTAssertEqual(suggest("key of Bbm").key, MusicKey(tonic: 10, mode: .minor))
        XCTAssertEqual(suggest("nada dasar F# minor").key, MusicKey(tonic: 6, mode: .minor))
        XCTAssertNil(suggest(title: "A Day in A Life").key)
    }

    func testLofiAndNeoSoul() {
        let s = suggest(title: "Lo-fi chill beats to study to")
        XCTAssertEqual(s.genre, .ambient)
        XCTAssertEqual(s.mood, .peaceful)
        XCTAssertEqual(s.style, .ambientLead)
        XCTAssertEqual(s.confidence, .high)
        XCTAssertEqual(suggest(title: "#neosoul #guitar").genre, .pop)
    }

    func testInfluenceAppliedWithOverrides() {
        let s = suggest(title: "Joe Bonamassa style fast solo in E minor")
        XCTAssertEqual(s.influence, .modernBluesRock)
        let r = s.applied(to: GenerationRequest(key: MusicKey(tonic: 9, mode: .minor), tempo: 80))
        XCTAssertEqual(r.influence, .modernBluesRock)
        XCTAssertEqual(r.genre, .blues)
        XCTAssertEqual(r.style, .guitarSolo)
        XCTAssertEqual(r.key, MusicKey(tonic: 4, mode: .minor))
        XCTAssertEqual(r.tempo, 130, "the preset's 100 BPM, a third faster")
        XCTAssertEqual(r.guitarType, .overdriveElectric)

        // A genre word without a preset drops a preset that was picked before.
        let pop = suggest("happy pop song").applied(to: GenerationRequest(influence: .progShred))
        XCTAssertNil(pop.influence)
        XCTAssertEqual(pop.genre, .pop)
        XCTAssertEqual(pop.key.mode, .major)
        XCTAssertEqual(pop.scale, .majorPentatonic)
    }
}
