import SwiftUI

@main
struct DocketPadApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var navigator = BooksNavigator()
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .books
    @State private var reopened = false

    enum AppTab: Hashable { case books, today, meetings, settings }

    @AppStorage("checkInEnabled") private var checkInEnabled = false
    @AppStorage("checkInHour") private var checkInHour = 8
    @AppStorage("checkInMinute") private var checkInMinute = 30

    init() { Brand.applyAppearance() }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                NavigationStack(path: $navigator.path) { BooksView() }
                    .tabItem { Label("Books", systemImage: "books.vertical") }
                    .tag(AppTab.books)
                NavigationStack { TodayView() }
                    .tabItem { Label("Today", systemImage: "doc.text") }
                    .tag(AppTab.today)
                NavigationStack { MeetingsView() }
                    .tabItem { Label("Meetings", systemImage: "waveform") }
                    .tag(AppTab.meetings)
                NavigationStack { SettingsView() }
                    .tabItem { Label("Settings", systemImage: "gearshape") }
                    .tag(AppTab.settings)
            }
            .environmentObject(library)
            .environmentObject(navigator)
            .onAppear {
                // Like a notepad: open on the page you were last writing on.
                guard !reopened else { return }
                reopened = true
                if let route = library.lastOpenedRoute() { navigator.open(route) }
            }
            .tint(Brand.navy)
            .preferredColorScheme(.light)
            .task { library.resumeUnfinishedMeetings() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Refresh the morning nudge with today's count when leaving the app.
            if phase == .background {
                CheckInScheduler.schedule(
                    openCount: library.needsDecisionCount,
                    enabled: checkInEnabled,
                    hour: checkInHour,
                    minute: checkInMinute
                )
            }
        }
    }
}
