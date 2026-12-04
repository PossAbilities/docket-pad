import PencilKit
import SwiftUI

struct PageEditorView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("pencilOnly") private var pencilOnly = true
    @AppStorage("lastCanvasWidth") private var canvasWidth: Double = 834

    let notebookID: UUID
    @State var pageID: UUID
    @State private var showingReader = false
    @State private var showingPhoto = false
    /// Bumped when ink is added from outside the canvas, so the canvas reloads it.
    @State private var canvasVersion = 0
    @State private var notice: String?

    var body: some View {
        if let book = library.notebook(notebookID),
           let index = book.pages.firstIndex(where: { $0.id == pageID }) {
            let page = book.pages[index]
            PageCanvas(
                layout: page.layout,
                sheetNumber: page.sheetNumber,
                initialDrawing: library.drawing(for: page.id),
                pencilOnly: pencilOnly
            ) { drawing in
                library.saveDrawing(drawing, pageID: page.id, notebookID: notebookID)
            }
            .id("\(page.id.uuidString)-\(canvasVersion)")
            .ignoresSafeArea(edges: .bottom)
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
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        pageID = book.pages[index - 1].id
                    } label: {
                        Label("Previous page", systemImage: "chevron.up")
                    }
                    .disabled(index == 0)

                    Button {
                        pageID = book.pages[index + 1].id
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
                                    pageID = newPage.id
                                }
                            } label: {
                                Label(layout.title, systemImage: layout.symbol)
                            }
                        }
                    } label: {
                        Label("New page", systemImage: "plus.rectangle.on.rectangle")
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
