import SwiftUI

struct BooksView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var showingNewBook = false

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 22, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                ForEach(library.shelves, id: \.self) { shelf in
                    VStack(alignment: .leading, spacing: 14) {
                        Text(shelf)
                            .font(Brand.heading(24))
                            .foregroundStyle(Brand.navy)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                            ForEach(library.books(on: shelf)) { book in
                                NavigationLink(value: book.id) {
                                    CoverView(book: book, openCount: openCount(book))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .background(Brand.desk)
        .navigationTitle("Books")
        .toolbar {
            Button {
                showingNewBook = true
            } label: {
                Label("New book", systemImage: "plus")
            }
        }
        .navigationDestination(for: UUID.self) { id in
            BookView(notebookID: id)
        }
        .navigationDestination(for: PageRoute.self) { route in
            PageEditorView(notebookID: route.notebookID, pageID: route.pageID)
        }
        .sheet(isPresented: $showingNewBook) {
            NewBookSheet()
        }
    }

    private func openCount(_ book: Notebook) -> Int {
        let now = Date()
        return library.tasks.filter { $0.notebookID == book.id && $0.needsDecision(at: now) }.count
    }
}

struct CoverView: View {
    let book: Notebook
    let openCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 8, topTrailingRadius: 8)
                    .fill(Color(hex: book.cover.hex))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(.black.opacity(0.22)).frame(width: 10)
                    }
                    .shadow(color: Brand.navy.opacity(0.18), radius: 6, y: 4)
                Text(book.title)
                    .font(Brand.heading(20))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.white, in: RoundedRectangle(cornerRadius: 2))
                    .padding(.top, 16)
                    .padding(.leading, 22)
                    .padding(.trailing, 12)
                if openCount > 0 {
                    Text("\(openCount) open")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Brand.impression)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Brand.carbon, in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(12)
                }
            }
            .aspectRatio(0.75, contentMode: .fit)

            Text(book.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Brand.ink)
            Text(book.pages.count == 1 ? "1 page" : "\(book.pages.count) pages")
                .font(.footnote)
                .foregroundStyle(Brand.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct BookView: View {
    @EnvironmentObject private var library: LibraryStore
    let notebookID: UUID

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 20, alignment: .top)]

    var body: some View {
        if let book = library.notebook(notebookID) {
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                    ForEach(Array(book.pages.enumerated()), id: \.element.id) { index, page in
                        NavigationLink(value: PageRoute(notebookID: book.id, pageID: page.id)) {
                            VStack(spacing: 6) {
                                Image(uiImage: library.thumbnail(for: page))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 3))
                                    .shadow(color: Brand.navy.opacity(0.12), radius: 3, y: 2)
                                Text("Page \(index + 1) · \(page.layout.title)")
                                    .font(.footnote)
                                    .foregroundStyle(Brand.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Page \(index + 1), \(page.layout.title)")
                    }
                }
                .padding(24)
            }
            .background(Brand.desk)
            .navigationTitle(book.title)
            .toolbar {
                Menu {
                    ForEach(PageLayout.allCases) { layout in
                        Button {
                            library.addPage(to: book.id, layout: layout)
                        } label: {
                            Label(layout.title, systemImage: layout.symbol)
                        }
                    }
                } label: {
                    Label("New page", systemImage: "plus")
                }
            }
        } else {
            ContentUnavailableView("Book not found", systemImage: "book.closed")
        }
    }
}

struct NewBookSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var shelf = "Work"
    @State private var cover: CoverColour = .navy
    @State private var layout: PageLayout = .lined

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Website fixes", text: $title)
                    TextField("Shelf", text: $shelf)
                } header: {
                    Text("Name and shelf")
                }
                Section("Cover") {
                    Picker("Cover", selection: $cover) {
                        ForEach(CoverColour.allCases) { colour in
                            Text(colour.title).tag(colour)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("First page") {
                    Picker("Layout", selection: $layout) {
                        ForEach(PageLayout.allCases) { layout in
                            Label(layout.title, systemImage: layout.symbol).tag(layout)
                        }
                    }
                }
            }
            .navigationTitle("New book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        library.createNotebook(title: title, shelf: shelf, cover: cover, layout: layout)
                        dismiss()
                    }
                }
            }
        }
    }
}
