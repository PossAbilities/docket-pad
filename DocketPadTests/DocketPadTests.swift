import XCTest
import PencilKit
@testable import DocketPad

final class TaskDetectorTests: XCTestCase {
    private func detect(_ line: String) -> DetectedLine? {
        TaskDetector.detect([line]).first
    }

    func testBoxMakesATask() {
        let line = detect("☐ change the banner on homepage")
        XCTAssertEqual(line?.text, "change the banner on homepage")
        XCTAssertEqual(line?.isTask, true)
    }

    func testSquareBracketsMakeATask() {
        XCTAssertEqual(detect("[ ] ring venue about the AV")?.isTask, true)
        XCTAssertEqual(detect("[] ring venue about the AV")?.text, "ring venue about the AV")
    }

    func testBoxReadAsLetterOMakesATask() {
        let line = detect("o update header logo")
        XCTAssertEqual(line?.isTask, true)
        XCTAssertEqual(line?.text, "update header logo")
    }

    func testLoneLetterWithOneWordIsNotATask() {
        XCTAssertEqual(detect("o hello")?.isTask, false)
    }

    func testWordStartingWithDIsNotABox() {
        let line = detect("Do the thing later")
        XCTAssertEqual(line?.isTask, false)
        XCTAssertEqual(line?.text, "Do the thing later")
    }

    func testFlowTagMakesATaskAndIsRemoved() {
        let line = detect("Q&A section #flow")
        XCTAssertEqual(line?.isTask, true)
        XCTAssertEqual(line?.text, "Q&A section")
    }

    func testTodoKeyword() {
        let line = detect("todo: email the venue")
        XCTAssertEqual(line?.isTask, true)
        XCTAssertEqual(line?.text, "email the venue")
    }

    func testBulletIsStrippedButNotATask() {
        let line = detect("- countdown on the landing page?")
        XCTAssertEqual(line?.isTask, false)
        XCTAssertEqual(line?.text, "countdown on the landing page?")
    }

    func testHeadingIsNotATask() {
        XCTAssertEqual(detect("Website fixes, 3 Dec")?.isTask, false)
    }

    func testEmptyAndTinyLinesAreDropped() {
        XCTAssertTrue(TaskDetector.detect(["", " ", "x"]).isEmpty)
    }
}

@MainActor
final class LibraryStoreTests: XCTestCase {
    private func makeStore() -> LibraryStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return LibraryStore(directory: dir)
    }

    func testStarterBookExists() {
        let store = makeStore()
        XCTAssertEqual(store.notebooks.count, 1)
        XCTAssertEqual(store.notebooks.first?.pages.count, 1)
    }

    func testSheetNumbersKeepCounting() throws {
        let store = makeStore()
        let book = try XCTUnwrap(store.notebooks.first)
        let page = try XCTUnwrap(store.addPage(to: book.id, layout: .dots))
        XCTAssertEqual(page.sheetNumber, 2)
    }

    func testDuplicateTasksFromSamePageAreSkipped() throws {
        let store = makeStore()
        let book = try XCTUnwrap(store.notebooks.first)
        let page = try XCTUnwrap(book.pages.first)
        XCTAssertEqual(store.addTasks(["Change banner", "change banner", "Ring venue"], notebookID: book.id, page: page), 2)
        XCTAssertEqual(store.addTasks(["Ring venue"], notebookID: book.id, page: page), 0)
    }

    func testTomorrowHidesUntilNextDay() throws {
        let store = makeStore()
        let book = try XCTUnwrap(store.notebooks.first)
        let page = try XCTUnwrap(book.pages.first)
        store.addTasks(["Ring venue"], notebookID: book.id, page: page)
        let task = try XCTUnwrap(store.tasks.first)
        let now = Date()
        store.setStatus(.later, for: task.id, now: now)
        let snoozed = try XCTUnwrap(store.tasks.first)
        XCTAssertFalse(snoozed.needsDecision(at: now))
        XCTAssertTrue(snoozed.needsDecision(at: now.addingTimeInterval(60 * 60 * 30)))
    }

    func testLibrarySurvivesReload() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let first = LibraryStore(directory: dir)
        first.createNotebook(title: "Website fixes", shelf: "Work", cover: .slate, layout: .minutes)
        let second = LibraryStore(directory: dir)
        XCTAssertEqual(second.notebooks.map(\.title), ["Notebook", "Website fixes"])
    }
}

final class HandwritingWriterTests: XCTestCase {
    func testEveryStyleLoads() {
        for style in HandwritingStyle.allCases {
            XCTAssertNotNil(HandwritingWriter.loadedFont(style), "\(style) didn't load")
        }
    }

    func testWritingMakesStrokesOnTheRule() throws {
        let region = WritingRegion(x: 76, width: 600, firstBaseline: 104, lastBaseline: 400)
        let result = HandwritingWriter.write(["Ring the venue"], in: region, style: .neat)
        XCTAssertFalse(result.strokes.isEmpty)
        XCTAssertTrue(result.leftover.isEmpty)
        XCTAssertEqual(result.lastBaseline, 104)
        let bounds = PKDrawing(strokes: result.strokes).bounds
        XCTAssertGreaterThan(bounds.minX, 60)
        XCTAssertLessThan(bounds.minY, 104)
        XCTAssertLessThan(bounds.maxX, 676)
    }

    func testLongTextWrapsAndOverflows() throws {
        let region = WritingRegion(x: 40, width: 200, firstBaseline: 104, lastBaseline: 104 + 34)
        let text = Array(repeating: "write this down", count: 10).joined(separator: " ")
        let result = HandwritingWriter.write([text], in: region, style: .casual)
        XCTAssertFalse(result.leftover.isEmpty, "Two rules can't hold all of it")
        XCTAssertEqual(result.lastBaseline, 138)
    }

    func testBuildIncludesPencilKitHandwritingRecognizer() {
        XCTAssertTrue(HandwritingReader.includesPencilKitRecognizer, "Build with the iOS 27 SDK so handwriting is read with PencilKit")
    }

    func testUnusualCharactersAreSwapped() {
        XCTAssertEqual(HandwritingWriter.normalise("Sam’s list – “done” ☐"), "Sam's list - \"done\" [ ]")
    }

    func testFirstFreeRuleIsBelowExistingInk() throws {
        let region = WritingRegion(x: 76, width: 600, firstBaseline: 104, lastBaseline: 104)
        let ink = HandwritingWriter.write(["Hello"], in: region, style: .neat).strokes
        let next = HandwritingWriter.firstFreeBaseline(below: PKDrawing(strokes: ink))
        XCTAssertGreaterThanOrEqual(next, 138)
        XCTAssertEqual(HandwritingWriter.firstFreeBaseline(below: PKDrawing()), PaperRenderer.firstRule)
    }
}

final class MeetingSummariserTests: XCTestCase {
    func testBasicExtractorFindsActions() {
        let transcript = "Thanks for coming everyone today. We looked at the new website homepage design together. Sam will send the venue contract by Friday. The weather has been awful lately. Can you update the banner on the homepage please."
        let notes = MeetingSummariser.basic(transcript)
        XCTAssertFalse(notes.usedAppleIntelligence)
        XCTAssertTrue(notes.actionPoints.contains { $0.contains("venue contract") })
        XCTAssertTrue(notes.actionPoints.contains { $0.contains("banner") })
        XCTAssertFalse(notes.actionPoints.contains { $0.contains("weather") })
        XCTAssertFalse(notes.summary.isEmpty)
    }

    func testChunksSplitOnSentences() {
        let sentence = "This is one sentence about the plan. "
        let text = String(repeating: sentence, count: 400)
        let parts = MeetingSummariser.chunks(text, maxCharacters: 1_000)
        XCTAssertGreaterThan(parts.count, 10)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 1_000 })
        XCTAssertTrue(parts.allSatisfy { $0.hasSuffix(".") })
    }
}

final class PhotoTextReaderTests: XCTestCase {
    func testOrdersTopToBottomAndJoinsRows() {
        let pieces: [(box: CGRect, text: String)] = [
            (CGRect(x: 0.5, y: 0.80, width: 0.3, height: 0.04), "venue"),
            (CGRect(x: 0.1, y: 0.80, width: 0.3, height: 0.04), "Ring the"),
            (CGRect(x: 0.1, y: 0.86, width: 0.5, height: 0.04), "Monday"),
            (CGRect(x: 0.1, y: 0.40, width: 0.5, height: 0.04), "Later note"),
        ]
        XCTAssertEqual(PhotoTextReader.order(pieces), ["Monday", "Ring the venue", "", "Later note"])
    }
}

@MainActor
final class MeetingStoreTests: XCTestCase {
    func testOldLibraryWithoutMeetingsStillOpens() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bookID = UUID()
        let old = """
        {"notebooks":[{"id":"\(bookID.uuidString)","title":"Old book","shelf":"Work","cover":"navy","created":"2026-12-01T09:00:00Z","pages":[{"id":"\(UUID().uuidString)","sheetNumber":1,"layout":"lined","created":"2026-12-01T09:00:00Z","modified":"2026-12-01T09:00:00Z"}]}],"tasks":[],"nextSheetNumber":2}
        """
        try Data(old.utf8).write(to: dir.appendingPathComponent("library.json"))
        let store = LibraryStore(directory: dir)
        XCTAssertEqual(store.notebooks.map(\.title), ["Old book"])
        XCTAssertTrue(store.meetings.isEmpty)
    }

    func testDeletingAPageShowsTheNextOneAndKeepsTasks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = LibraryStore(directory: dir)
        let book = try XCTUnwrap(store.notebooks.first)
        let second = try XCTUnwrap(store.addPage(to: book.id, layout: .lined))
        let third = try XCTUnwrap(store.addPage(to: book.id, layout: .dots))
        store.addTasks(["Ring venue"], notebookID: book.id, page: second)

        XCTAssertEqual(store.deletePage(second.id, in: book.id), third.id, "The page after takes its place")
        XCTAssertEqual(store.notebook(book.id)?.pages.count, 2)
        XCTAssertEqual(store.tasks.count, 1, "Tasks stay on Today")

        XCTAssertEqual(store.deletePage(third.id, in: book.id), store.notebook(book.id)?.pages.first?.id, "Deleting the last page goes back one")
        let only = try XCTUnwrap(store.notebook(book.id)?.pages.first)
        let fresh = try XCTUnwrap(store.deletePage(only.id, in: book.id))
        XCTAssertNotEqual(fresh, only.id, "A book always keeps one page")
        XCTAssertEqual(store.notebook(book.id)?.pages.count, 1)
    }

    private func freshStore() throws -> LibraryStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return LibraryStore(directory: dir)
    }

    func testQuickNoteMakesOneBookAndReusesABlankPage() throws {
        let store = try freshStore()
        UserDefaults.standard.removeObject(forKey: LibraryStore.quickNotesKey)
        let first = try XCTUnwrap(store.quickNote())
        let again = try XCTUnwrap(store.quickNote())
        XCTAssertEqual(first, again, "A blank quick note is reused, not stacked up")
        XCTAssertEqual(store.notebook(first.notebookID)?.title, "Quick notes")

        store.writeHandwriting(["Call Sam"], onto: first.pageID, in: first.notebookID, pageWidth: 834, style: .neat)
        let next = try XCTUnwrap(store.quickNote())
        XCTAssertEqual(next.notebookID, first.notebookID, "Same Quick notes book")
        XCTAssertNotEqual(next.pageID, first.pageID, "A fresh page once the last one has writing")
        UserDefaults.standard.removeObject(forKey: LibraryStore.quickNotesKey)
    }

    func testFoldersHoldNotebooksAndQuickNotesStaysPinned() throws {
        let store = try freshStore()
        UserDefaults.standard.removeObject(forKey: LibraryStore.quickNotesKey)
        let quick = store.quickNotesBook()
        let book = try XCTUnwrap(store.notebooks.first { $0.id != quick.id })
        XCTAssertFalse(store.notebooks(inFolder: LibraryStore.topLevel).contains { $0.id == quick.id }, "Quick notes is pinned, not in the grid")

        store.createFolder("Meetings")
        XCTAssertEqual(store.folders(), ["Meetings"], "An empty folder still shows")
        store.moveNotebook(book.id, toFolder: "Meetings")
        XCTAssertEqual(store.notebooks(inFolder: "Meetings").map(\.id), [book.id])
        XCTAssertFalse(store.notebooks(inFolder: LibraryStore.topLevel).contains { $0.id == book.id })

        store.renameFolder("Meetings", to: "Work meetings")
        XCTAssertEqual(store.folders(), ["Work meetings"])
        store.removeFolder("Work meetings")
        XCTAssertTrue(store.folders().isEmpty)
        XCTAssertTrue(store.notebooks(inFolder: LibraryStore.topLevel).contains { $0.id == book.id }, "Removing a folder keeps its notebooks")
        UserDefaults.standard.removeObject(forKey: LibraryStore.quickNotesKey)
    }

    func testQuickNotesCanBeBundledIntoANotebook() throws {
        let store = try freshStore()
        UserDefaults.standard.removeObject(forKey: LibraryStore.quickNotesKey)
        let quick = store.quickNotesBook()
        let first = try XCTUnwrap(quick.pages.first)
        let second = try XCTUnwrap(store.addPage(to: quick.id, layout: .lined))
        store.addTasks(["Ring venue"], notebookID: quick.id, page: second)

        let made = try XCTUnwrap(store.makeNotebook(from: [first.id, second.id], in: quick.id, title: "Venue"))
        XCTAssertEqual(made.pages.map(\.id), [first.id, second.id])
        XCTAssertEqual(store.notebook(quick.id)?.pages.count, 1, "Quick notes keeps a blank page")
        XCTAssertEqual(store.tasks.first?.notebookID, made.id, "Tasks follow their pages")
        XCTAssertEqual(store.quickNotesRoute()?.notebookID, quick.id)
        UserDefaults.standard.removeObject(forKey: LibraryStore.quickNotesKey)
    }

    func testBooksReopenWhereYouLeftOff() throws {
        let store = try freshStore()
        let book = try XCTUnwrap(store.notebooks.first)
        let second = try XCTUnwrap(store.addPage(to: book.id, layout: .lined))
        XCTAssertEqual(store.openingPage(of: book.id), book.pages.first?.id)
        store.setLastPage(second.id, in: book.id)
        XCTAssertEqual(store.openingPage(of: book.id), second.id)
        XCTAssertEqual(store.lastOpenedRoute(), PageRoute(notebookID: book.id, pageID: second.id))
        store.deletePage(second.id, in: book.id)
        XCTAssertEqual(store.openingPage(of: book.id), book.pages.first?.id, "Falls back if that page is gone")
    }

    func testMergingPagesStacksTheWritingAndRemovesTheRest() throws {
        let store = try freshStore()
        let book = try XCTUnwrap(store.notebooks.first)
        let first = try XCTUnwrap(book.pages.first)
        let second = try XCTUnwrap(store.addPage(to: book.id, layout: .lined))
        let third = try XCTUnwrap(store.addPage(to: book.id, layout: .lined))
        store.writeHandwriting(["Page one note"], onto: first.id, in: book.id, pageWidth: 834, style: .neat)
        store.writeHandwriting(["Page two note"], onto: second.id, in: book.id, pageWidth: 834, style: .neat)
        store.addTasks(["Ring venue"], notebookID: book.id, page: second)
        let firstInk = store.drawing(for: first.id).strokes.count
        let secondInk = store.drawing(for: second.id).strokes.count

        let result = store.mergePages([first.id, second.id], in: book.id, pageWidth: 834)
        XCTAssertEqual(result, first.id)
        let pages = try XCTUnwrap(store.notebook(book.id)?.pages)
        XCTAssertEqual(pages.map(\.id), [first.id, third.id])
        let merged = store.drawing(for: first.id)
        XCTAssertEqual(merged.strokes.count, firstInk + secondInk)
        XCTAssertEqual(store.tasks.first?.pageID, first.id, "The task follows its writing")
        // The second page's writing sits below the first's, moved by whole rules.
        let original = HandwritingWriter.write(["Page two note"], in: WritingRegion(x: 76, width: 600, firstBaseline: 104, lastBaseline: 104), style: .neat).strokes
        let shift = PKDrawing(strokes: Array(merged.strokes.suffix(secondInk))).bounds.minY - PKDrawing(strokes: original).bounds.minY
        XCTAssertGreaterThan(shift, 0)
        XCTAssertEqual(shift.truncatingRemainder(dividingBy: PaperRenderer.ruleSpacing), 0, accuracy: 0.5)
    }

    func testMergingBooksMovesPagesAndTasks() throws {
        let store = try freshStore()
        let a = try XCTUnwrap(store.notebooks.first)
        let b = store.createNotebook(title: "Second", shelf: "Work", cover: .navy, layout: .dots)
        let bPage = try XCTUnwrap(b.pages.first)
        store.addTasks(["Book task"], notebookID: b.id, page: bPage)
        store.mergeNotebooks([a.id, b.id], into: a.id)
        XCTAssertEqual(store.notebooks.map(\.id), [a.id])
        XCTAssertEqual(store.notebook(a.id)?.pages.count, 2)
        XCTAssertEqual(store.tasks.first?.notebookID, a.id)
    }

    func testMovingAndDuplicatingPages() throws {
        let store = try freshStore()
        let a = try XCTUnwrap(store.notebooks.first)
        let page = try XCTUnwrap(a.pages.first)
        store.writeHandwriting(["Copy me"], onto: page.id, in: a.id, pageWidth: 834, style: .neat)
        let copies = store.duplicatePages([page.id], in: a.id)
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(store.drawing(for: copies[0].id).strokes.count, store.drawing(for: page.id).strokes.count)
        XCTAssertNotEqual(copies[0].sheetNumber, page.sheetNumber)

        let b = store.createNotebook(title: "Other", shelf: "Work", cover: .navy, layout: .lined)
        store.movePages([page.id, copies[0].id], from: a.id, to: b.id)
        XCTAssertEqual(store.notebook(a.id)?.pages.count, 1, "A book always keeps a page")
        XCTAssertEqual(store.notebook(b.id)?.pages.suffix(2).map(\.id), [page.id, copies[0].id])
    }

    func testDuplicatingAndDeletingBooks() throws {
        let store = try freshStore()
        let a = try XCTUnwrap(store.notebooks.first)
        let copy = try XCTUnwrap(store.duplicateNotebook(a.id))
        XCTAssertEqual(store.notebooks.map(\.id), [a.id, copy.id])
        XCTAssertNotEqual(copy.pages.first?.id, a.pages.first?.id)
        store.updateNotebook(copy.id, title: "Renamed", shelf: "Home", cover: .forest)
        XCTAssertEqual(store.notebook(copy.id)?.title, "Renamed")
        XCTAssertEqual(store.notebook(copy.id)?.shelf, "Home")
        store.deleteNotebooks([copy.id])
        XCTAssertEqual(store.notebooks.map(\.id), [a.id])
    }

    func testWritingOverflowsOntoANewPageAfterTheCurrentOne() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = LibraryStore(directory: dir)
        let book = try XCTUnwrap(store.notebooks.first)
        store.addPage(to: book.id, layout: .lined)
        let first = try XCTUnwrap(store.notebook(book.id)?.pages.first)
        let lines = (1...60).map { "Line number \($0) of the note" }
        let written = store.writeHandwriting(lines, onto: first.id, in: book.id, pageWidth: 834, style: .neat)
        XCTAssertGreaterThanOrEqual(written.count, 2)
        let pages = try XCTUnwrap(store.notebook(book.id)?.pages)
        XCTAssertEqual(pages.count, 3)
        XCTAssertEqual(pages[1].id, written[1].id, "Overflow goes straight after the page, not at the end")
        XCTAssertFalse(store.drawing(for: first.id).strokes.isEmpty)
    }
}

final class HandwritingTidierTests: XCTestCase {
    /// A pretend line of writing: little strokes whose bottoms run along a slope.
    private func slopedLine(startX: CGFloat = 80, baseline: CGFloat, slope: CGFloat, count: Int = 8) -> [PKStroke] {
        (0..<count).map { i in
            let x = startX + CGFloat(i) * 22
            let bottom = baseline + slope * (x - startX)
            let points = [CGPoint(x: x, y: bottom - 16), CGPoint(x: x + 6, y: bottom - 4), CGPoint(x: x + 12, y: bottom)]
            let controlPoints = points.enumerated().map {
                PKStrokePoint(location: $1, timeOffset: Double($0) * 0.01, size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: controlPoints, creationDate: Date()))
        }
    }

    private func bottoms(_ strokes: [PKStroke]) -> [CGPoint] {
        strokes.map { stroke in
            stroke.path.interpolatedPoints(by: .distance(3)).map { $0.location.applying(stroke.transform) }.max { $0.y < $1.y }!
        }
    }

    func testSlopingLineIsLevelledAndSatOnTheRule() {
        let rule = PaperRenderer.firstRule + PaperRenderer.ruleSpacing * 3
        let line = slopedLine(baseline: rule - 9, slope: 0.12)
        let tidied = HandwritingTidier.tidy(line, from: 0, layout: .lined)
        let after = bottoms(tidied)
        XCTAssertLessThan(abs(HandwritingTidier.slopeAngle(after)), 0.02, "Line should be level")
        let median = after.map(\.y).sorted()[after.count / 2]
        XCTAssertEqual(median, rule - 2, accuracy: 3, "Line should sit on the rule")
    }

    func testWritingDropsOntoTheLineBelow() {
        let first = PaperRenderer.firstRule, s = PaperRenderer.ruleSpacing
        let rule = first + s * 4
        XCTAssertEqual(HandwritingTidier.ruleBelow(rule - s * 0.6), rule, "Floating above a line drops onto it")
        XCTAssertEqual(HandwritingTidier.ruleBelow(rule + s * 0.2), rule, "Just over a line stays on it")
        XCTAssertEqual(HandwritingTidier.ruleBelow(rule + s * 0.4), rule + s, "Well past a line goes to the next")
    }

    func testOlderStrokesAreNotMoved() {
        let old = slopedLine(baseline: 200, slope: 0.15)
        let new = slopedLine(baseline: 300, slope: 0.15)
        let tidied = HandwritingTidier.tidy(old + new, from: old.count, layout: .lined)
        for i in old.indices {
            XCTAssertEqual(tidied[i].transform, old[i].transform)
        }
        XCTAssertNotEqual(tidied[old.count].transform, new[0].transform)
    }

    func testDotsAndDashesJoinTheirLine() {
        let line = slopedLine(baseline: 300, slope: 0)
        func mark(_ x: CGFloat, _ y: CGFloat) -> PKStroke {
            let points = [CGPoint(x: x, y: y), CGPoint(x: x + 4, y: y)].enumerated().map {
                PKStrokePoint(location: $1, timeOffset: Double($0) * 0.01, size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        }
        // A dot above the line, a dash just before it, and a mark far away on the right.
        let strokes = line + [mark(120, 270), mark(62, 292), mark(700, 290)]
        let groups = HandwritingTidier.groupIntoLines(Array(strokes.indices), strokes: strokes)
        let main = groups.first { $0.contains(0) } ?? []
        XCTAssertTrue(main.contains(line.count), "The dot above joins the line")
        XCTAssertTrue(main.contains(line.count + 1), "The dash before joins the line")
        XCTAssertFalse(main.contains(line.count + 2), "A mark far away stays on its own")
    }

    func testDrawingsAndHighlighterAreLeftAlone() {
        let highlighter = slopedLine(baseline: 200, slope: 0.15).map {
            PKStroke(ink: PKInk(.marker, color: .yellow), path: $0.path)
        }
        XCTAssertEqual(HandwritingTidier.tidy(highlighter, from: 0, layout: .lined).map(\.transform), highlighter.map(\.transform))
        let tooFew = slopedLine(baseline: 200, slope: 0.15, count: 2)
        XCTAssertEqual(HandwritingTidier.tidy(tooFew, from: 0, layout: .lined).map(\.transform), tooFew.map(\.transform))
    }
}
