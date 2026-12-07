import PencilKit
import SwiftUI

struct PageEditorView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("pencilOnly") private var pencilOnly = true
    @AppStorage("lastCanvasWidth") private var canvasWidth: Double = 834
    @AppStorage("tidyWriting") private var tidyWriting = false
    @AppStorage("smartWriting") private var smartWriting = false
    @StateObject private var smartUndo = SmartUndo()
    /// The page as it was before a whole-page neaten, for Undo.
    @State private var pageUndo: (drawing: PKDrawing, message: String)?
    @State private var neatening = false

    let notebookID: UUID
    @State var pageID: UUID
    @State private var showingReader = false
    @State private var showingPhoto = false
    /// Bumped when ink is added from outside the canvas, so the canvas reloads it.
    @State private var canvasVersion = 0
    @State private var notice: String?
    /// Which way the last page turn went, for the slide.
    @State private var turnForward = true
    @State private var openAtBottom = false
    @State private var confirmDelete = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let book = library.notebook(notebookID),
           let index = book.pages.firstIndex(where: { $0.id == pageID }) {
            let page = book.pages[index]
            ZStack {
                PageCanvas(
                    layout: page.layout,
                    sheetNumber: page.sheetNumber,
                    initialDrawing: library.drawing(for: page.id),
                    pencilOnly: pencilOnly,
                    isLastPage: index == book.pages.count - 1,
                    isFirstPage: index == 0,
                    startAtBottom: openAtBottom,
                    onPullNext: { goForward(from: index, in: book) },
                    onPullPrevious: { goBack(from: index, in: book) },
                    tidyWriting: tidyWriting,
                    smartWriting: smartWriting,
                    smartUndo: smartUndo
                ) { drawing in
                    library.saveDrawing(drawing, pageID: page.id, notebookID: notebookID)
                }
                .id("\(page.id.uuidString)-\(canvasVersion)")
                .transition(pageTransition)
            }
            .clipped()
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                undoBanner(page: page)
            }
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { if proxy.size.width > 0 { canvasWidth = Double(proxy.size.width) } }
                        .onChange(of: proxy.size.width) { _, width in if width > 0 { canvasWidth = Double(width) } }
                }
            }
            .background(Brand.desk)
            .navigationTitle("\(book.title) · page \(index + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Toggle(isOn: $tidyWriting) {
                        Label("Tidy", systemImage: "line.3.horizontal.decrease")
                    }
                    .toggleStyle(.button)
                    .tint(Brand.navy)
                    .labelStyle(.titleAndIcon)
                    .accessibilityHint("Levels each line you write and drops it onto the line when you pause")

                    Toggle(isOn: $smartWriting) {
                        Label("Smart", systemImage: "wand.and.stars")
                    }
                    .toggleStyle(.button)
                    .tint(Brand.navy)
                    .labelStyle(.titleAndIcon)
                    .accessibilityHint("Rewrites each line you write in your handwriting style when you pause")

                    Menu {
                        Button {
                            neatenPage(page, smart: false)
                        } label: {
                            Label("Drop writing onto the lines", systemImage: "arrow.down.to.line")
                        }
                        Button {
                            neatenPage(page, smart: true)
                        } label: {
                            Label("Change page to \(HandwritingStyle.current.title)", systemImage: "wand.and.stars")
                        }
                    } label: {
                        Label("Neaten page", systemImage: "text.alignleft")
                    }
                    .disabled(neatening)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        goBack(from: index, in: book)
                    } label: {
                        Label("Previous page", systemImage: "chevron.up")
                    }
                    .disabled(index == 0)

                    Button {
                        goForward(from: index, in: book, addIfLast: false)
                    } label: {
                        Label("Next page", systemImage: "chevron.down")
                    }
                    .disabled(index == book.pages.count - 1)

                    Menu {
                        Picker("Layout", selection: Binding(
                            get: { page.layout },
                            set: { library.setLayout($0, pageID: page.id, notebookID: notebookID) }
                        )) {
                            ForEach(PageLayout.allCases) { layout in
                                Label(layout.title, systemImage: layout.symbol).tag(layout)
                            }
                        }
                    } label: {
                        Label("Page layout", systemImage: "doc.richtext")
                    }

                    Menu {
                        ForEach(PageLayout.allCases) { layout in
                            Button {
                                if let newPage = library.addPage(to: notebookID, layout: layout) {
                                    turn(to: newPage.id, forward: true)
                                }
                            } label: {
                                Label(layout.title, systemImage: layout.symbol)
                            }
                        }
                    } label: {
                        Label("New page", systemImage: "plus.rectangle.on.rectangle")
                    }

                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete page", systemImage: "trash")
                    }

                    Button {
                        showingPhoto = true
                    } label: {
                        Label("Add from photo", systemImage: "camera.viewfinder")
                    }

                    Button {
                        showingReader = true
                    } label: {
                        Label("Find tasks", systemImage: "text.viewfinder")
                    }
                }
            }
            .confirmationDialog(
                "Delete page \(index + 1)?",
                isPresented: $confirmDelete,
                titleVisibility: .visible
            ) {
                Button("Delete page", role: .destructive) {
                    if let next = library.deletePage(page.id, in: notebookID) {
                        turn(to: next, forward: true)
                    }
                }
            } message: {
                Text("The writing on it is deleted for good. Tasks you took from it stay on Today.")
            }
            .sheet(isPresented: $showingReader) {
                ReadPageSheet(notebookID: notebookID, page: page)
            }
            .sheet(isPresented: $showingPhoto) {
                AddFromPhotoSheet { lines, tasks, style in
                    writeFromPhoto(lines: lines, tasks: tasks, style: style, page: page)
                }
            }
            .alert("Added from photo", isPresented: Binding(
                get: { notice != nil },
                set: { if !$0 { notice = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(notice ?? "")
            }
        } else {
            ContentUnavailableView("Page not found", systemImage: "doc.questionmark")
        }
    }
}

extension PageEditorView {
    fileprivate var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: turnForward ? .bottom : .top),
            removal: .move(edge: turnForward ? .top : .bottom)
        )
    }

    fileprivate func turn(to id: UUID, forward: Bool) {
        turnForward = forward
        openAtBottom = !forward
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .timingCurve(0.32, 0.72, 0, 1, duration: 0.42)) {
            pageID = id
        }
    }

    /// Next page, or a new one (same layout) when you pull past the last page.
    fileprivate func goForward(from index: Int, in book: Notebook, addIfLast: Bool = true) {
        if index + 1 < book.pages.count {
            turn(to: book.pages[index + 1].id, forward: true)
        } else if addIfLast, let page = library.addPage(to: notebookID, layout: book.pages[index].layout) {
            turn(to: page.id, forward: true)
        }
    }

    fileprivate func goBack(from index: Int, in book: Notebook) {
        guard index > 0 else { return }
        turn(to: book.pages[index - 1].id, forward: false)
    }

    @ViewBuilder
    fileprivate func undoBanner(page: Page) -> some View {
        let message = pageUndo?.message ?? smartUndo.message ?? (neatening ? "Reading your writing…" : nil)
        if let message {
            HStack(spacing: 14) {
                if neatening { ProgressView().tint(.white) }
                Text(message)
                    .foregroundStyle(.white)
                if !neatening {
                    Button("Undo") {
                        if let before = pageUndo?.drawing {
                            library.saveDrawing(before, pageID: page.id, notebookID: notebookID)
                            pageUndo = nil
                            canvasVersion += 1
                        } else {
                            smartUndo.undo()
                        }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(Brand.carbon)
                }
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(Brand.navy, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            .padding(.bottom, 28)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Neatens the whole page: drop every line onto the ruled lines, or rewrite it in the
    /// handwriting style. Undo puts it back.
    fileprivate func neatenPage(_ page: Page, smart: Bool) {
        let before = library.drawing(for: page.id)
        guard !before.strokes.isEmpty else { return }
        let layout = page.layout
        let width = CGFloat(canvasWidth)
        neatening = smart
        Task { @MainActor in
            let tidied = HandwritingTidier.tidy(before.strokes, from: 0, layout: layout)
            var strokes = tidied
            var message = "Writing dropped onto the lines"
            if smart {
                let style = HandwritingStyle.current
                let result = await SmartWriting.convert(tidied, from: 0, layout: layout, pageWidth: width, style: style)
                strokes = result.strokes
                message = result.convertedLines == 0
                    ? "Couldn't read enough to change it"
                    : (result.convertedLines == 1 ? "1 line changed to \(style.title)" : "\(result.convertedLines) lines changed to \(style.title)")
            }
            neatening = false
            library.saveDrawing(PKDrawing(strokes: strokes), pageID: page.id, notebookID: notebookID)
            canvasVersion += 1
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                pageUndo = (before, message)
            }
            try? await Task.sleep(for: .seconds(6))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                if pageUndo?.message == message { pageUndo = nil }
            }
        }
    }

    fileprivate func writeFromPhoto(lines: [String], tasks: [String], style: HandwritingStyle, page: Page) {
        let written = library.writeHandwriting(
            lines,
            onto: page.id,
            in: notebookID,
            pageWidth: CGFloat(canvasWidth),
            style: style
        )
        if !tasks.isEmpty {
            library.addTasks(tasks, notebookID: notebookID, page: written.first ?? page)
        }
        canvasVersion += 1
        var parts: [String] = []
        if written.count > 1 { parts.append("It ran onto \(written.count - 1) more page\(written.count == 2 ? "" : "s") after this one.") }
        if !tasks.isEmpty { parts.append(tasks.count == 1 ? "1 task added to Today." : "\(tasks.count) tasks added to Today.") }
        notice = parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Reads the page's handwriting and lets you tick which lines are tasks.
struct ReadPageSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let notebookID: UUID
    let page: Page

    private enum Phase { case reading, ready, failed }

    @State private var phase: Phase = .reading
    @State private var lines: [DetectedLine] = []
    @State private var selected: Set<UUID> = []

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .reading:
                    ProgressView("Reading your writing…")
                case .failed:
                    ContentUnavailableView(
                        "Couldn't read this page",
                        systemImage: "exclamationmark.triangle",
                        description: Text("Try again in a moment.")
                    )
                case .ready:
                    if lines.isEmpty {
                        ContentUnavailableView(
                            "No words found",
                            systemImage: "pencil.slash",
                            description: Text("Write a little bigger, then try again.")
                        )
                    } else {
                        List {
                            Section {
                                ForEach(lines) { line in
                                    Button {
                                        toggle(line.id)
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: selected.contains(line.id) ? "checkmark.square.fill" : "square")
                                                .foregroundStyle(Brand.navy)
                                                .font(.title3)
                                            Text(line.text)
                                                .foregroundStyle(Brand.ink)
                                        }
                                        .frame(minHeight: 44)
                                    }
                                    .accessibilityAddTraits(selected.contains(line.id) ? .isSelected : [])
                                }
                            } header: {
                                Text("Tick the lines that are tasks")
                            } footer: {
                                Text("Lines starting with a box, or with #flow or \"todo\", are ticked for you.")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Find tasks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selected.count == 1 ? "Add 1 task" : "Add \(selected.count) tasks") {
                        let texts = lines.filter { selected.contains($0.id) }.map(\.text)
                        library.addTasks(texts, notebookID: notebookID, page: page)
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
            .task { await read() }
        }
    }

    private func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    private func read() async {
        do {
            let raw = try await HandwritingReader.readLines(from: library.drawing(for: page.id))
            let detected = TaskDetector.detect(raw)
            lines = detected
            selected = Set(detected.filter(\.isTask).map(\.id))
            phase = .ready
        } catch {
            phase = .failed
        }
    }
}
