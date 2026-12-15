import SwiftData
import SwiftUI

@main
struct FWordApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        .modelContainer(for: SongRecord.self)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) { HomeView() }
            Tab("Generate", systemImage: "wand.and.stars", value: AppTab.generate) { GenerateView() }
            Tab("Studio", systemImage: "guitars.fill", value: AppTab.studio) { StudioView() }
            Tab("Library", systemImage: "music.note.list", value: AppTab.library) { LibraryView() }
            Tab("Settings", systemImage: "gearshape.fill", value: AppTab.settings) { SettingsView() }
        }
        .background(Theme.background)
    }
}
