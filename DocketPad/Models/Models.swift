import Foundation
import SwiftUI

enum PageLayout: String, Codable, CaseIterable, Identifiable {
    case blank, lined, dots, squared, cornell, minutes, todo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blank: return "Blank"
        case .lined: return "Lined"
        case .dots: return "Dots"
        case .squared: return "Squared"
        case .cornell: return "Cornell"
        case .minutes: return "Meeting minutes"
        case .todo: return "To-do list"
        }
    }

    var symbol: String {
        switch self {
        case .blank: return "doc"
        case .lined: return "line.3.horizontal"
        case .dots: return "circle.grid.3x3"
        case .squared: return "squareshape.split.3x3"
        case .cornell: return "rectangle.split.2x1"
        case .minutes: return "person.2"
        case .todo: return "checklist"
        }
    }
}

enum CoverColour: String, Codable, CaseIterable, Identifiable {
    case navy, slate, brick, forest

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var hex: UInt32 {
        switch self {
        case .navy: return 0x1E2235
        case .slate: return 0x3D5A80
        case .brick: return 0x9C6650
        case .forest: return 0x2F5D50
        }
    }
}

struct Page: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var sheetNumber: Int
    var layout: PageLayout
    var created: Date = Date()
    var modified: Date = Date()
}

struct Notebook: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var title: String
    var shelf: String
    var cover: CoverColour
    var pages: [Page]
    var created: Date = Date()
    /// The page you were last on, so the book opens where you left off.
    var lastPageID: UUID? = nil
}

enum TaskStatus: String, Codable {
    case open, done, later, sent
}

struct NoteTask: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var text: String
    var notebookID: UUID
    var pageID: UUID
    var sheetNumber: Int
    var status: TaskStatus = .open
    var created: Date = Date()
    var snoozedUntil: Date? = nil
    var sentAt: Date? = nil
    var completedAt: Date? = nil

    /// True when the morning check-in should ask about this task.
    func needsDecision(at now: Date) -> Bool {
        switch status {
        case .open: return true
        case .later: return (snoozedUntil ?? now) <= now
        case .done, .sent: return false
        }
    }
}

enum MeetingStatus: String, Codable {
    case transcribing, summarising, ready, failed
}

struct Meeting: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var title: String
    var started: Date
    var duration: TimeInterval
    /// File name inside Documents/Meetings.
    var audioFile: String
    var status: MeetingStatus = .transcribing
    var transcript: String = ""
    var summary: String = ""
    var actionPoints: [String] = []
    var usedAppleIntelligence: Bool = false
    var failure: String? = nil
    /// The minutes page it was filed on, once filed.
    var notebookID: UUID? = nil
    var pageID: UUID? = nil
}

struct LibraryFile: Codable {
    var notebooks: [Notebook]
    var tasks: [NoteTask]
    var nextSheetNumber: Int
    /// Optional so libraries saved before meetings existed still open.
    var meetings: [Meeting]?
    /// Folders with nothing in them yet (others come from the notebooks' `shelf`).
    var folders: [String]?
}

/// Navigation value for opening a page.
struct PageRoute: Hashable {
    let notebookID: UUID
    let pageID: UUID
}

/// The Books tab's navigation, shared so any screen can open a page straight away.
@MainActor
final class BooksNavigator: ObservableObject {
    @Published var path = NavigationPath()

    /// Opens a page as the only screen above the bookshelf.
    func open(_ route: PageRoute) {
        var fresh = NavigationPath()
        fresh.append(route)
        path = fresh
    }
}
