import SwiftUI

@main
struct DocketPadApp: App {
    @StateObject private var library = LibraryStore()
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("checkInEnabled") private var checkInEnabled = false
    @AppStorage("checkInHour") private var checkInHour = 8
    @AppStorage("checkInMinute") private var checkInMinute = 30

    init() { Brand.applyAppearance() }

    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack { TodayView() }
                    .tabItem { Label("Today", systemImage: "doc.text") }
                NavigationStack { BooksView() }
                    .tabItem { Label("Books", systemImage: "books.vertical") }
                NavigationStack { MeetingsView() }
                    .tabItem { Label("Meetings", systemImage: "waveform") }
                NavigationStack { SettingsView() }
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }
            .environmentObject(library)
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
