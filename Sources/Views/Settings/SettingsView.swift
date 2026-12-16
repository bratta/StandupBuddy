import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
                .environment(model)

            DatabaseSettingsView()
                .tabItem { Label("Database", systemImage: "externaldrive") }
                .environment(model)

            StandupSectionsSettingsView()
                .tabItem { Label("Sections", systemImage: "text.alignleft") }
                .environment(model)

            TextReplacementSettingsView()
                .tabItem { Label("Replacements", systemImage: "text.magnifyingglass") }
                .environment(model)

            PluginsSettingsView()
                .tabItem { Label("Plugins", systemImage: "puzzlepiece.extension") }
                .environment(model)

            GitHubSettingsView()
                .tabItem { Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                .environment(model)

            CalendarSettingsView()
                .tabItem { Label("Calendars", systemImage: "calendar") }
                .environment(model)

            MusicSettingsView()
                .tabItem { Label("Music", systemImage: "music.note") }
                .environment(model)
        }
        .frame(width: 700, height: 420)
        .task { await model.loadAll() }
    }
}
