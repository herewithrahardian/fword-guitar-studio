import FWordCore
import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \SongRecord.updatedAt, order: .reverse) private var songs: [SongRecord]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    Button {
                        model.selectedTab = .generate
                    } label: {
                        Label("NEW MELODY", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    Button {
                        model.openBlankSheet()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "square.and.pencil").font(.system(size: 30)).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("New Blank Sheet").font(.headline).foregroundStyle(.white)
                                Text("An empty score + TAB in the Studio, ready to write notes and chords by hand")
                                    .font(.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                        }
                        .surfaceCard()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("homeNewBlankSheet")

                    NavigationLink {
                        ChordFinderView()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "hand.raised.fingers.spread").font(.system(size: 30)).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Chord Finder").font(.headline).foregroundStyle(.white)
                                Text("Tap frets to name a chord, or type one (Asus9, B11add9, G on B) to see its notes and shapes")
                                    .font(.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                        }
                        .surfaceCard()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("openChordFinder")

                    if let session = model.session {
                        continueCard(session)
                    }
                    generatorStatus
                    recent
                    features
                }
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("F WORD")
                .font(Theme.display(44))
                .tracking(6)
                .foregroundStyle(LinearGradient(colors: [.white, Theme.accent], startPoint: .leading, endPoint: .trailing))
            Text("by Ojanlody")
                .font(.headline.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .accessibilityIdentifier("appSubtitle")
        }
        .padding(.top, 12)
    }

    private func continueCard(_ session: StudioSession) -> some View {
        Button {
            model.selectedTab = .studio
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "play.circle.fill").font(.system(size: 38)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Continue").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                    Text(session.composition.title).font(.headline).foregroundStyle(.white)
                    Text("\(session.composition.key.displayName) · \(session.composition.tempo) BPM · \(session.composition.barCount) bars")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
            }
            .surfaceCard()
        }
        .buttonStyle(.plain)
    }

    private var generatorStatus: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: model.settings.useCloudAI && model.settings.backendBaseURL != nil ? "sparkles" : "cpu")
                .foregroundStyle(model.settings.useCloudAI && model.settings.backendBaseURL != nil ? Theme.accent : Theme.warning)
            VStack(alignment: .leading, spacing: 4) {
                Text("Generator").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                Text(model.generationModeDescription).font(.footnote).foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent").font(.title3.weight(.bold)).foregroundStyle(.white)
            if songs.isEmpty {
                Text("Your saved melodies appear here. They are stored on this iPhone and work offline.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surfaceCard()
            } else {
                ForEach(songs.prefix(4)) { song in
                    Button { model.open(record: song) } label: { SongRow(song: song) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Studio").font(.title3.weight(.bold)).foregroundStyle(.white)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                feature("music.quarternote.3", "Score + TAB", "Always in sync")
                feature("guitars", "Virtual Guitar", "Guitar-only playback")
                feature("repeat", "Practice", "Loop, slow down, count-in")
                feature("square.and.arrow.up", "Export", "MIDI · MusicXML · PDF · WAV")
            }
        }
    }

    private func feature(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.title2).foregroundStyle(Theme.accent)
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(.white)
            Text(subtitle).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .surfaceCard()
    }
}

struct SongRow: View {
    let song: SongRecord
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [Theme.accent.opacity(0.8), Theme.mutedBlue.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 44, height: 44)
                .overlay(Image(systemName: song.isCloudAI ? "sparkles" : song.sourceLabel.hasPrefix("Transcribed") ? "waveform" : "music.note").foregroundStyle(.white))
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title).font(.headline).foregroundStyle(.white).lineLimit(1)
                Text(song.sourceLabel.hasPrefix("Transcribed") ? "\(song.keyName) · \(song.tempo) BPM · \(song.bars) bars" : "\(song.genre) · \(song.keyName) · \(song.tempo) BPM · \(song.bars) bars")
                    .font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                Text(song.isCloudAI ? "Cloud AI" : (song.sourceLabel.contains("Local") ? "Local Generator" : song.sourceLabel.hasPrefix("Transcribed") ? "Transcribed" : song.sourceLabel))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(song.isCloudAI ? Theme.accent : Theme.warning)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
