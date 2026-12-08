import Foundation
import PencilKit
import UIKit

/// Books, pages, drawings and the tasks read from them. Everything stays on the device,
/// in the app's Documents folder, protected while the device is locked.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var notebooks: [Notebook] = []
    @Published private(set) var tasks: [NoteTask] = []
    @Published private(set) var meetings: [Meeting] = []
    /// Folders made with nothing in them yet.
    @Published private(set) var emptyFolders: [String] = []
    private var nextSheetNumber = 1

    private let fileURL: URL
    private let drawingsURL: URL
    let meetingsURL: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = base.appendingPathComponent("library.json")
        drawingsURL = base.appendingPathComponent("Drawings", isDirectory: true)
        meetingsURL = base.appendingPathComponent("Meetings", isDirectory: true)
        try? FileManager.default.createDirectory(at: drawingsURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: meetingsURL, withIntermediateDirectories: true)
        load()
        if notebooks.isEmpty {
            createNotebook(title: "Notebook", shelf: LibraryStore.topLevel, cover: .navy, layout: .lined)
        }
    }

    /// Picks up meetings that were still being processed when the app last closed.
    func resumeUnfinishedMeetings() {
        for meeting in meetings where meeting.status == .transcribing || meeting.status == .summarising {
            process(meeting.id)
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

    /// Adds a page straight after another one.
    @discardableResult
    func insertPage(after pageID: UUID, in notebookID: UUID, layout: PageLayout) -> Page? {
        guard let b = notebooks.firstIndex(where: { $0.id == notebookID }) else { return nil }
        let page = Page(sheetNumber: takeSheetNumber(), layout: layout)
        if let p = notebooks[b].pages.firstIndex(where: { $0.id == pageID }) {
            notebooks[b].pages.insert(page, at: p + 1)
        } else {
            notebooks[b].pages.append(page)
        }
        save()
        return page
    }

    func setLayout(_ layout: PageLayout, pageID: UUID, notebookID: UUID) {
        guard let b = notebooks.firstIndex(where: { $0.id == notebookID }),
              let p = notebooks[b].pages.firstIndex(where: { $0.id == pageID }) else { return }
        notebooks[b].pages[p].layout = layout
        save()
    }

    /// Deletes a page and its ink. Returns the page to show next: the one that took its
    /// place, or the one before if it was last. A book always keeps at least one page, so
    /// deleting the only page leaves a fresh blank one of the same layout.
    /// Tasks written on the page stay on Today.
    @discardableResult
    func deletePage(_ pageID: UUID, in notebookID: UUID) -> UUID? {
        guard let b = notebooks.firstIndex(where: { $0.id == notebookID }),
              let p = notebooks[b].pages.firstIndex(where: { $0.id == pageID }) else { return nil }
        let removed = notebooks[b].pages.remove(at: p)
        try? FileManager.default.removeItem(at: drawingURL(removed.id))
        if notebooks[b].pages.isEmpty {
            notebooks[b].pages.append(Page(sheetNumber: takeSheetNumber(), layout: removed.layout))
        }
        for i in meetings.indices where meetings[i].pageID == removed.id {
            meetings[i].pageID = nil
            meetings[i].notebookID = nil
        }
        save()
        let pages = notebooks[b].pages
        return pages[min(p, pages.count - 1)].id
    }

    // MARK: Home (Kindle-style): Quick notes, folders and notebooks

    /// A notebook's folder is its `shelf`; "" means it sits on the home screen itself.
    nonisolated static let topLevel = ""

    var quickNotesID: UUID? {
        UserDefaults.standard.string(forKey: Self.quickNotesKey).flatMap(UUID.init(uuidString:))
    }

    /// The Quick notes notebook, made the first time it's needed.
    @discardableResult
    func quickNotesBook() -> Notebook {
        if let id = quickNotesID, let b = notebooks.firstIndex(where: { $0.id == id }) {
            // Quick notes is pinned to Home, never inside a folder.
            if notebooks[b].shelf != Self.topLevel {
                notebooks[b].shelf = Self.topLevel
                save()
            }
            return notebooks[b]
        }
        let book = createNotebook(title: "Quick notes", shelf: Self.topLevel, cover: .slate, layout: .lined)
        UserDefaults.standard.set(book.id.uuidString, forKey: Self.quickNotesKey)
        return book
    }

    /// Where the pinned Quick note opens: the last page used in Quick notes.
    func quickNotesRoute() -> PageRoute? {
        let book = quickNotesBook()
        guard let page = openingPage(of: book.id) ?? book.pages.last?.id else { return nil }
        return PageRoute(notebookID: book.id, pageID: page)
    }

    func lastModified(_ book: Notebook) -> Date {
        book.pages.map(\.modified).max().map { max($0, book.created) } ?? book.created
    }

    /// Folder names, most recently used first.
    func folders(in parent: String = LibraryStore.topLevel) -> [String] {
        guard parent == Self.topLevel else { return [] }
        var names = Set(notebooks.map(\.shelf)).union(emptyFolders)
        names.remove(Self.topLevel)
        return names.sorted { a, b in
            let da = notebooks(inFolder: a).map(lastModified).max() ?? .distantPast
            let db = notebooks(inFolder: b).map(lastModified).max() ?? .distantPast
            return da == db ? a.localizedCaseInsensitiveCompare(b) == .orderedAscending : da > db
        }
    }

    /// Notebooks in a folder (or on the home screen), most recently used first.
    /// Quick notes is pinned separately, so it isn't listed.
    func notebooks(inFolder folder: String) -> [Notebook] {
        notebooks
            .filter { $0.shelf == folder && $0.id != quickNotesID }
            .sorted { lastModified($0) > lastModified($1) }
    }

    func createFolder(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !folders().contains(clean) else { return }
        emptyFolders.append(clean)
        save()
    }

    func renameFolder(_ old: String, to new: String) {
        let clean = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != old else { return }
        for i in notebooks.indices where notebooks[i].shelf == old { notebooks[i].shelf = clean }
        emptyFolders.removeAll { $0 == old }
        if !notebooks.contains(where: { $0.shelf == clean }) && !emptyFolders.contains(clean) { emptyFolders.append(clean) }
        save()
    }

    /// Removes a folder; its notebooks move back to the home screen (nothing is deleted).
    func removeFolder(_ name: String) {
        for i in notebooks.indices where notebooks[i].shelf == name { notebooks[i].shelf = Self.topLevel }
        emptyFolders.removeAll { $0 == name }
        save()
    }

    func moveNotebook(_ id: UUID, toFolder folder: String) {
        guard let b = notebooks.firstIndex(where: { $0.id == id }) else { return }
        notebooks[b].shelf = folder
        emptyFolders.removeAll { $0 == folder }
        save()
    }

    /// Makes a new notebook out of pages (for example, quick notes you want to keep together).
    @discardableResult
    func makeNotebook(from pageIDs: Set<UUID>, in source: UUID, title: String, folder: String = LibraryStore.topLevel) -> Notebook? {
        guard let s = notebooks.firstIndex(where: { $0.id == source }) else { return nil }
        let moving = notebooks[s].pages.filter { pageIDs.contains($0.id) }
        guard !moving.isEmpty else { return nil }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let book = Notebook(title: clean.isEmpty ? "Notebook" : clean, shelf: folder, cover: .navy, pages: moving)
        notebooks[s].pages.removeAll { pageIDs.contains($0.id) }
        if notebooks[s].pages.isEmpty {
            notebooks[s].pages.append(Page(sheetNumber: takeSheetNumber(), layout: moving[0].layout))
        }
        notebooks.append(book)
        for i in tasks.indices where pageIDs.contains(tasks[i].pageID) { tasks[i].notebookID = book.id }
        for i in meetings.indices where meetings[i].pageID.map({ pageIDs.contains($0) }) == true { meetings[i].notebookID = book.id }
        save()
        return book
    }

    // MARK: Opening pages

    nonisolated static let quickNotesKey = "quickNotesBookID"
    nonisolated static let lastBookKey = "lastNotebookID"

    /// The page a book should open on: where you left off, or its first page.
    func openingPage(of notebookID: UUID) -> UUID? {
        guard let book = notebook(notebookID) else { return nil }
        if let last = book.lastPageID, book.pages.contains(where: { $0.id == last }) { return last }
        return book.pages.first?.id
    }

    /// Remembers where you are, so the app and the book reopen there.
    func setLastPage(_ pageID: UUID, in notebookID: UUID) {
        UserDefaults.standard.set(notebookID.uuidString, forKey: Self.lastBookKey)
        guard let b = notebooks.firstIndex(where: { $0.id == notebookID }),
              notebooks[b].lastPageID != pageID else { return }
        notebooks[b].lastPageID = pageID
        save()
    }

    /// The page the app was last on, if it still exists.
    func lastOpenedRoute() -> PageRoute? {
        guard let raw = UserDefaults.standard.string(forKey: Self.lastBookKey),
              let id = UUID(uuidString: raw),
              let page = openingPage(of: id) else { return nil }
        return PageRoute(notebookID: id, pageID: page)
    }

    /// A blank page to write on straight away, in the Quick notes book (made if needed).
    /// Reuses the last Quick notes page if nothing has been written on it yet.
    func quickNote() -> PageRoute? {
        let book = quickNotesBook()
        if let last = book.pages.last, drawing(for: last.id).strokes.isEmpty {
            return PageRoute(notebookID: book.id, pageID: last.id)
        }
        guard let page = addPage(to: book.id, layout: .lined) else { return nil }
        return PageRoute(notebookID: book.id, pageID: page.id)
    }

    // MARK: Managing books

    func updateNotebook(_ id: UUID, title: String, shelf: String, cover: CoverColour) {
        guard let b = notebooks.firstIndex(where: { $0.id == id }) else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanShelf = shelf.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty { notebooks[b].title = cleanTitle }
        if !cleanShelf.isEmpty { notebooks[b].shelf = cleanShelf }
        notebooks[b].cover = cover
        save()
    }

    /// Copies a book and all its writing. The copy sits straight after the original.
    @discardableResult
    func duplicateNotebook(_ id: UUID) -> Notebook? {
        guard let b = notebooks.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = notebooks[b]
        copy.id = UUID()
        copy.title += " copy"
        copy.created = Date()
        copy.pages = notebooks[b].pages.map { copyPage($0) }
        notebooks.insert(copy, at: b + 1)
        save()
        return copy
    }

    /// Deletes books and their writing. Tasks taken from them stay on Today.
    func deleteNotebooks(_ ids: Set<UUID>) {
        for book in notebooks where ids.contains(book.id) {
            for page in book.pages { try? FileManager.default.removeItem(at: drawingURL(page.id)) }
        }
        notebooks.removeAll { ids.contains($0.id) }
        for i in meetings.indices where meetings[i].notebookID.map({ ids.contains($0) }) == true {
            meetings[i].notebookID = nil
            meetings[i].pageID = nil
        }
        save()
    }

    /// Moves every page of the other books onto the end of `target`, in the order given,
    /// then removes the emptied books. Tasks and meetings follow their pages.
    func mergeNotebooks(_ ids: [UUID], into target: UUID) {
        guard let t = notebooks.firstIndex(where: { $0.id == target }) else { return }
        let others = ids.filter { $0 != target }
        for id in others {
            guard let book = notebook(id) else { continue }
            notebooks[t].pages.append(contentsOf: book.pages)
        }
        let moved = Set(others)
        for i in tasks.indices where moved.contains(tasks[i].notebookID) { tasks[i].notebookID = target }
        for i in meetings.indices where meetings[i].notebookID.map({ moved.contains($0) }) == true { meetings[i].notebookID = target }
        notebooks.removeAll { moved.contains($0.id) }
        save()
    }

    // MARK: Managing pages

    /// A copy of a page with its own id and sheet number, writing included.
    private func copyPage(_ page: Page) -> Page {
        let copy = Page(sheetNumber: takeSheetNumber(), layout: page.layout)
        let source = drawingURL(page.id)
        if FileManager.default.fileExists(atPath: source.path) {
            try? FileManager.default.copyItem(at: source, to: drawingURL(copy.id))
        }
        return copy
    }

    /// Copies pages; the copies go straight after the last of them.
    @discardableResult
    func duplicatePages(_ ids: Set<UUID>, in notebookID: UUID) -> [Page] {
        guard let b = notebooks.firstIndex(where: { $0.id == notebookID }) else { return [] }
        let pages = notebooks[b].pages
        let chosen = pages.filter { ids.contains($0.id) }
        guard let last = pages.lastIndex(where: { ids.contains($0.id) }) else { return [] }
        let copies = chosen.map { copyPage($0) }
        notebooks[b].pages.insert(contentsOf: copies, at: last + 1)
        save()
        return copies
    }

    func deletePages(_ ids: Set<UUID>, in notebookID: UUID) {
        for id in ids { deletePage(id, in: notebookID) }
    }

    /// Moves pages to the end of another book, keeping their order. Tasks and meetings follow.
    func movePages(_ ids: Set<UUID>, from source: UUID, to target: UUID) {
        guard source != target,
              let s = notebooks.firstIndex(where: { $0.id == source }),
              let t = notebooks.firstIndex(where: { $0.id == target }) else { return }
        let moving = notebooks[s].pages.filter { ids.contains($0.id) }
        guard !moving.isEmpty else { return }
        notebooks[s].pages.removeAll { ids.contains($0.id) }
        if notebooks[s].pages.isEmpty {
            notebooks[s].pages.append(Page(sheetNumber: takeSheetNumber(), layout: moving[0].layout))
        }
        notebooks[t].pages.append(contentsOf: moving)
        for i in tasks.indices where ids.contains(tasks[i].pageID) { tasks[i].notebookID = target }
        for i in meetings.indices where meetings[i].pageID.map({ ids.contains($0) }) == true { meetings[i].notebookID = target }
        save()
    }

    /// Puts the writing from several pages onto the first of them, one after another, each
    /// moved down by whole rules so it still sits on the lines. What won't fit carries on to
    /// a new page. The emptied pages are removed; their tasks point at the merged page.
    /// Returns the page the writing starts on.
    @discardableResult
    func mergePages(_ ids: Set<UUID>, in notebookID: UUID, pageWidth: CGFloat) -> UUID? {
        guard let book = notebook(notebookID) else { return nil }
        let ordered = book.pages.filter { ids.contains($0.id) }
        guard ordered.count >= 2 else { return ordered.first?.id }

        let pageHeight = pageWidth * 1.414
        let bottomLimit = pageHeight - 24
        let spacing = PaperRenderer.ruleSpacing
        let first = ordered[0]
        var destination = first
        var destinationDrawing = drawing(for: first.id)
        var landedOn: [UUID: UUID] = [:]

        for page in ordered.dropFirst() {
            let source = drawing(for: page.id)
            landedOn[page.id] = destination.id
            guard !source.strokes.isEmpty else { continue }
            let bounds = source.bounds
            var shift: CGFloat = 0
            if !destinationDrawing.strokes.isEmpty {
                let needed = destinationDrawing.bounds.maxY + 14 - bounds.minY
                shift = max(0, ceil(needed / spacing)) * spacing
                if needed < 0 { shift = 0 }
            }
            if !destinationDrawing.strokes.isEmpty, bounds.maxY + shift > bottomLimit {
                // No room: start a new page after this one, keeping the writing where it was.
                saveDrawing(destinationDrawing, pageID: destination.id, notebookID: notebookID)
                guard let next = insertPage(after: destination.id, in: notebookID, layout: page.layout) else { break }
                destination = next
                destinationDrawing = PKDrawing()
                landedOn[page.id] = next.id
                shift = 0
            }
            let move = CGAffineTransform(translationX: 0, y: shift)
            destinationDrawing.strokes.append(contentsOf: source.strokes.map { stroke in
                var moved = stroke
                moved.transform = stroke.transform.concatenating(move)
                return moved
            })
        }
        saveDrawing(destinationDrawing, pageID: destination.id, notebookID: notebookID)

        // Tasks follow their writing, then the emptied pages go.
        for i in tasks.indices {
            if let target = landedOn[tasks[i].pageID] { tasks[i].pageID = target }
        }
        for i in meetings.indices {
            if let pageID = meetings[i].pageID, let target = landedOn[pageID] { meetings[i].pageID = target }
        }
        for page in ordered.dropFirst() { deletePage(page.id, in: notebookID) }
        save()
        return first.id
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

    // MARK: Handwriting onto pages

    /// Writes lines onto a page in handwriting, below any ink already there. Text that
    /// doesn't fit carries on to new pages inserted after it. Returns the pages written on.
    @discardableResult
    func writeHandwriting(
        _ lines: [String],
        onto pageID: UUID,
        in notebookID: UUID,
        pageWidth: CGFloat,
        style: HandwritingStyle = .current
    ) -> [Page] {
        guard var page = notebook(notebookID)?.pages.first(where: { $0.id == pageID }) else { return [] }
        var remaining = lines
        var written: [Page] = []
        var drawing = self.drawing(for: page.id)
        var start = HandwritingWriter.firstFreeBaseline(below: drawing)
        let pageHeight = pageWidth * 1.414

        for _ in 0..<30 {
            let column = HandwritingWriter.columns(for: page.layout, pageWidth: pageWidth)
            let last = HandwritingWriter.lastBaseline(for: page.layout, pageHeight: pageHeight)
            let result = HandwritingWriter.write(
                remaining,
                in: WritingRegion(x: column.x, width: column.width, firstBaseline: start, lastBaseline: last),
                style: style
            )
            if !result.strokes.isEmpty {
                drawing.strokes.append(contentsOf: result.strokes)
                saveDrawing(drawing, pageID: page.id, notebookID: notebookID)
                written.append(page)
            }
            remaining = result.leftover
            if remaining.isEmpty { break }
            let nextLayout: PageLayout = (page.layout == .minutes || page.layout == .cornell) ? .lined : page.layout
            guard let next = insertPage(after: page.id, in: notebookID, layout: nextLayout) else { break }
            page = next
            drawing = PKDrawing()
            start = PaperRenderer.firstRule
        }
        return written
    }

    // MARK: Meetings

    func audioURL(for meeting: Meeting) -> URL {
        meetingsURL.appendingPathComponent(meeting.audioFile)
    }

    func meeting(_ id: UUID) -> Meeting? {
        meetings.first { $0.id == id }
    }

    @discardableResult
    func addMeeting(audio url: URL, started: Date, duration: TimeInterval, title: String) -> Meeting {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let meeting = Meeting(
            title: clean.isEmpty ? "Meeting \(started.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))" : clean,
            started: started,
            duration: duration,
            audioFile: url.lastPathComponent
        )
        meetings.insert(meeting, at: 0)
        save()
        process(meeting.id)
        return meeting
    }

    func updateMeeting(_ id: UUID, _ change: (inout Meeting) -> Void) {
        guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        change(&meetings[i])
        save()
    }

    func deleteMeeting(_ id: UUID) {
        guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: audioURL(for: meetings[i]))
        meetings.remove(at: i)
        save()
    }

    /// Transcribes the recording, then writes the summary and action points.
    func process(_ id: UUID) {
        guard let meeting = meeting(id) else { return }
        let url = audioURL(for: meeting)
        Task {
            do {
                var transcript = meeting.transcript
                if transcript.isEmpty {
                    updateMeeting(id) { $0.status = .transcribing; $0.failure = nil }
                    transcript = try await MeetingTranscriber.transcribe(url)
                    updateMeeting(id) { $0.transcript = transcript }
                }
                updateMeeting(id) { $0.status = .summarising }
                let notes = await MeetingSummariser.summarise(transcript)
                updateMeeting(id) { m in
                    if !notes.title.isEmpty, m.title.hasPrefix("Meeting ") { m.title = notes.title }
                    m.summary = notes.summary
                    m.actionPoints = notes.actionPoints
                    m.usedAppleIntelligence = notes.usedAppleIntelligence
                    m.status = .ready
                }
            } catch {
                updateMeeting(id) { $0.status = .failed; $0.failure = error.localizedDescription }
            }
        }
    }

    /// Files a meeting in a book: a new minutes page with the summary written at the top
    /// and the chosen actions in the carbon strip, which also go to Today.
    @discardableResult
    func fileMeeting(_ id: UUID, in notebookID: UUID, actions: [String], pageWidth: CGFloat) -> Page? {
        guard let meeting = meeting(id), let page = addPage(to: notebookID, layout: .minutes) else { return nil }
        let pageHeight = pageWidth * 1.414
        let column = HandwritingWriter.columns(for: .minutes, pageWidth: pageWidth)
        let style = HandwritingStyle.current

        let when = meeting.started.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        let minutes = max(1, Int((meeting.duration / 60).rounded()))
        let topLines = [meeting.title, "\(when) - \(minutes) min", ""]
            + MeetingSummariser.splitSentences(meeting.summary)
        let top = HandwritingWriter.write(
            topLines,
            in: WritingRegion(
                x: column.x,
                width: column.width,
                firstBaseline: PaperRenderer.firstRule,
                lastBaseline: HandwritingWriter.lastBaseline(for: .minutes, pageHeight: pageHeight)
            ),
            style: style
        )

        let actionsTop = pageHeight * 0.74
        let actionLines = actions.map { "[ ] \($0)" }
        let bottom = HandwritingWriter.write(
            actionLines,
            in: WritingRegion(
                x: 40,
                width: pageWidth - 72,
                firstBaseline: actionsTop + 66,
                lastBaseline: pageHeight - 24
            ),
            style: style
        )

        saveDrawing(PKDrawing(strokes: top.strokes + bottom.strokes), pageID: page.id, notebookID: notebookID)
        addTasks(actions, notebookID: notebookID, page: page)

        // Anything that didn't fit carries on to the next page.
        let overflow = top.leftover + (bottom.leftover.isEmpty ? [] : [""] + bottom.leftover)
        if !overflow.isEmpty, let next = insertPage(after: page.id, in: notebookID, layout: .lined) {
            writeHandwriting(overflow, onto: next.id, in: notebookID, pageWidth: pageWidth, style: style)
        }

        updateMeeting(id) {
            $0.notebookID = notebookID
            $0.pageID = page.id
        }
        return page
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
        meetings = file.meetings ?? []
        emptyFolders = file.folders ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let file = LibraryFile(notebooks: notebooks, tasks: tasks, nextSheetNumber: nextSheetNumber, meetings: meetings, folders: emptyFolders)
        do {
            try encoder.encode(file).write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            assertionFailure("Couldn't save library: \(error)")
        }
    }
}
