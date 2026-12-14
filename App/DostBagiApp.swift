import SwiftUI

@main
struct DostBagiApp: App {
    @StateObject private var app = AppState()

    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .tint(Color("AccentColor"))
                .task { await app.bootstrap() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        Group {
            if app.isBootstrapping && app.isLoggedIn {
                VStack(spacing: 14) {
                    Text("🫶").font(.system(size: 64))
                    ProgressView()
                }
            } else if !app.isLoggedIn {
                AuthView()
            } else if app.groups.isEmpty {
                NavigationStack { GroupOnboardingView() }
            } else {
                MainTabView()
            }
        }
        .animation(.default, value: app.isLoggedIn)
        .animation(.default, value: app.groups.isEmpty)
    }
}

struct MainTabView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        TabView {
            NavigationStack { HomeView() }
                .tabItem { Label("Bugün", systemImage: "sun.max") }
            NavigationStack { CapsulesView() }
                .tabItem { Label("Anılar", systemImage: "photo.stack") }
            NavigationStack { GroupTimelineView() }
                .tabItem { Label("Tünel", systemImage: "clock.arrow.circlepath") }
            NavigationStack { TogetherView() }
                .tabItem { Label("Birlikte", systemImage: "person.3") }
            NavigationStack { ProfileTabView() }
                .tabItem { Label("Profil", systemImage: "person.crop.circle") }
        }
        .id(app.currentGroupId ?? "")
    }
}

/// Gezinme çubuğunda grup değiştirici.
struct GroupSwitcher: ToolbarContent {
    @ObservedObject var app: AppState

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                ForEach(app.groups) { g in
                    Button {
                        app.selectGroup(g.id)
                    } label: {
                        if g.id == app.currentGroup?.id {
                            Label("\(g.displayEmoji) \(g.name)", systemImage: "checkmark")
                        } else {
                            Text("\(g.displayEmoji) \(g.name)")
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(app.currentGroup?.displayEmoji ?? "🫶")
                    Text(app.currentGroup?.name ?? "").font(.headline).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }
                .foregroundStyle(.primary)
            }
        }
    }
}
