import Foundation
import PencilKit
import UIKit

/// Books, pages, drawings and the tasks read from them. Everything stays on the device,
/// in the app's Documents folder, protected while the device is locked.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var notebooks: [Notebook] = []
    @Published private(set) var tasks: [NoteTask] = []
    private var nextSheetNumber = 1

    private let fileURL: URL
    private let drawingsURL: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = base.appendingPathComponent("library.json")
        drawingsURL = base.appendingPathComponent("Drawings", isDirectory: true)
        try? FileManager.default.createDirectory(at: drawingsURL, withIntermediateDirectories: true)
        load()
        if notebooks.isEmpty {
            createNotebook(title: "Notebook", shelf: "Work", cover: .navy, layout: .lined)
        }
    }

    // MARK: Books and pages

    var shelves: [String] {
        var seen: [String] = []
        for book in notebooks where !seen.contains(book.shelf) { seen.append(book.shelf) }
        return seen
    }

    func books(on shelf: String) -> [Notebook] {
        notebooks.filter { $0.shelf == shelf }
    }

    func notebook(_ id: UUID) -> Notebook? {
        notebooks.first { $0.id == id }
    }

    @discardableResult
    func createNotebook(title: String, shelf: String, cover: CoverColour, layout: PageLayout) -> Notebook {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanShelf = shelf.trimmingCharacters(in: .whitespacesAndNewlines)
        let book = Notebook(
            title: cleanTitle.isEmpty ? "Notebook" : cleanTitle,
            shelf: cleanShelf.isEmpty ? "Work" : cleanShelf,
            cover: cover,
            pages: [Page(sheetNumber: takeSheetNumber(), layout: layout)]
        )
        notebooks.append(book)
        save()
        return book
    }

    @discardableResult
    func addPage(to notebookID: UUID, layout: PageLayout) -> Page? {
        guard let index = notebooks.firstIndex(where: { $0.id == notebookID }) else { return nil }
        let page = Page(sheetNumber: takeSheetNumber(), layout: layout)
        notebooks[index].pages.append(page)
        save()
        return page
    }

    func setLayout(_ layout: PageLayout, pageID: UUID, notebookID: UUID) {
        guard let b = notebooks.firstIndex(where: { $0.id == notebookID }),
              let p = notebooks[b].pages.firstIndex(where: { $0.id == pageID }) else { return }
        notebooks[b].pages[p].layout = layout
        save()
    }

    func pageNumber(of pageID: UUID, in notebookID: UUID) -> Int? {
        notebook(notebookID)?.pages.firstIndex(where: { $0.id == pageID }).map { $0 + 1 }
    }

    private func takeSheetNumber() -> Int {
        defer { nextSheetNumber += 1 }
        return nextSheetNumber
    }

    // MARK: Drawings

    func drawing(for pageID: UUID) -> PKDrawing {
        let url = drawingURL(pageID)
        guard let data = try? Data(contentsOf: url), let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    func saveDrawing(_ drawing: PKDrawing, pageID: UUID, notebookID: UUID) {
        do {
            try drawing.dataRepresentation().write(to: drawingURL(pageID), options: [.atomic, .completeFileProtection])
        } catch {
            assertionFailure("Couldn't save drawing: \(error)")
        }
        if let b = notebooks.firstIndex(where: { $0.id == notebookID }),
           let p = notebooks[b].pages.firstIndex(where: { $0.id == pageID }) {
            notebooks[b].pages[p].modified = Date()
            save()
        }
    }

    private func drawingURL(_ pageID: UUID) -> URL {
        drawingsURL.appendingPathComponent("\(pageID.uuidString).drawing")
    }

    // MARK: Tasks

    /// What Today shows: everything waiting for a decision, plus anything sent to Flow today
    /// (so its carbon copy stays visible).
    var todayItems: [NoteTask] {
        let now = Date()
        let calendar = Calendar.current
        return tasks
            .filter { task in
                if task.needsDecision(at: now) { return true }
                if task.status == .sent, let sent = task.sentAt { return calendar.isDateInToday(sent) }
                return false
            }
            .sorted { $0.created < $1.created }
    }

    var needsDecisionCount: Int {
        let now = Date()
        return tasks.filter { $0.needsDecision(at: now) }.count
    }

    /// Adds tasks read from a page, skipping any already taken from the same page.
    @discardableResult
    func addTasks(_ texts: [String], notebookID: UUID, page: Page) -> Int {
        var added = 0
        for text in texts {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let exists = tasks.contains { $0.pageID == page.id && $0.text.caseInsensitiveCompare(clean) == .orderedSame }
            guard !exists else { continue }
            tasks.append(NoteTask(text: clean, notebookID: notebookID, pageID: page.id, sheetNumber: page.sheetNumber))
            added += 1
        }
        if added > 0 { save() }
        return added
    }

    func setStatus(_ status: TaskStatus, for taskID: UUID, now: Date = Date()) {
        guard let i = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[i].status = status
        switch status {
        case .open:
            tasks[i].snoozedUntil = nil
            tasks[i].completedAt = nil
            tasks[i].sentAt = nil
        case .done:
            tasks[i].completedAt = now
        case .later:
            let startOfToday = Calendar.current.startOfDay(for: now)
            tasks[i].snoozedUntil = Calendar.current.date(byAdding: .day, value: 1, to: startOfToday)
        case .sent:
            tasks[i].sentAt = now
        }
        save()
    }

    /// "Website fixes · page 3 · Mon 30 Nov"
    func sourceLine(for task: NoteTask) -> String {
        let title = notebook(task.notebookID)?.title ?? "Deleted book"
        let pageText = pageNumber(of: task.pageID, in: task.notebookID).map { "page \($0)" } ?? "page"
        let date = task.created.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return "\(title) · \(pageText) · \(date)"
    }

    // MARK: Thumbnails

    func thumbnail(for page: Page, width: CGFloat = 160) -> UIImage {
        let pageSize = CGSize(width: 834, height: 834 * 1.414)
        let scale = width / pageSize.width
        let size = CGSize(width: width, height: pageSize.height * scale)
        let paper = PaperRenderer.image(for: page.layout, size: pageSize, sheetNumber: page.sheetNumber)
        let drawing = self.drawing(for: page.id)
        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: CGRect(origin: .zero, size: pageSize), scale: scale * 2)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            paper.draw(in: CGRect(origin: .zero, size: size))
            ink.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: Saving

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(LibraryFile.self, from: data) else { return }
        notebooks = file.notebooks
        tasks = file.tasks
        nextSheetNumber = file.nextSheetNumber
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let file = LibraryFile(notebooks: notebooks, tasks: tasks, nextSheetNumber: nextSheetNumber)
        do {
            try encoder.encode(file).write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            assertionFailure("Couldn't save library: \(error)")
        }
    }
}
