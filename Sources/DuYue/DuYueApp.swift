import SwiftUI

@main
struct DuYueApp: App {
    @StateObject private var session = SessionStore()
    @StateObject private var settings = SettingsStore()
    @StateObject private var theme = ThemeStore()
    @StateObject private var fonts = FontStore()
    @StateObject private var localBooks = LocalBookStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .environmentObject(settings)
                .environmentObject(theme)
                .environmentObject(fonts)
                .environmentObject(localBooks)
                .tint(theme.accent)
                .preferredColorScheme(settings.colorScheme)
                .task {
                    AgentAPI.shared.apiKeyProvider = { [weak session] in
                        session?.apiKey
                    }
                    WebAPI.shared.cookieProvider = { [weak session] in
                        session?.cookie
                    }
                    WebAPI.shared.onCookieRenewed = { [weak session] cookie in
                        Task { @MainActor in
                            session?.setCookie(cookie)
                        }
                    }
                    if session.hasAPIKey, session.profile == nil {
                        session.profile = try? await AgentAPI.shared.profile()
                    }
                }
        }
    }
}

enum AppTab: String, CaseIterable {
    case shelf, overview, settings
    var label: String {
        switch self {
        case .shelf: return "书架"
        case .overview: return "纵览"
        case .settings: return "设置"
        }
    }
    var systemImage: String {
        switch self {
        case .shelf: return "books.vertical.fill"
        case .overview: return "square.grid.3x3.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var theme: ThemeStore
    @State private var tab: AppTab = .shelf
    @State private var showSearch = false
    @State private var tabTick = 0
    @Namespace private var tabNamespace

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case .shelf:
                    ShelfView()
                case .overview:
                    MasonryView()
                case .settings:
                    SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 12) {
                tabBar
                Button {
                    showSearch = true
                    tabTick += 1
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.semibold))
                        .frame(width: 56, height: 56)
                        .contentShape(Circle())
                }
                .liquidGlass(in: Circle(), interactive: true)
                .buttonStyle(.springyCard)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 14)
        }
        .sheet(isPresented: $showSearch) {
            SearchView()
        }
        .haptic(.selection, trigger: tabTick)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases, id: \.self) { item in
                Button {
                    withAnimation(Motion.springy) { tab = item }
                    tabTick += 1
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.systemImage)
                            .font(.body)
                        Text(item.label)
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(tab == item ? theme.accent : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        if tab == item {
                            Capsule()
                                .fill(theme.accent.opacity(0.14))
                                .matchedGeometryEffect(id: "tab-pill",
                                                       in: tabNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.springyCard)
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity)
        .liquidGlass(in: Capsule(), interactive: false)
    }
}
