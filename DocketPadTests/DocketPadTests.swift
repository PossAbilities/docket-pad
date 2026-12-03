import XCTest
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
