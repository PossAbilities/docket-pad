import SwiftUI

struct BooksView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var navigator: BooksNavigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingNewBook = false
    @State private var selecting = false
    @State private var selected: [UUID] = []
    @State private var editing: Notebook?
    @State private var pendingDelete: Set<UUID> = []
    @State private var pendingMerge: (books: [UUID], into: UUID)?

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 22, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if !selecting {
                    startWriting
                }
                ForEach(library.shelves, id: \.self) { shelf in
                    VStack(alignment: .leading, spacing: 14) {
                        Text(shelf)
                            .font(Brand.heading(24))
                            .foregroundStyle(Brand.navy)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                            ForEach(library.books(on: shelf)) { book in
                                bookTile(book)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .background(Brand.desk)
        .navigationTitle(selecting ? selectionTitle : "Books")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selecting {
                    Button("Done") { endSelecting() }
                } else {
                    Button("Select") { withAnimation(motion) { selecting = true } }
                    NewMenu(showingNewBook: $showingNewBook)
                }
            }
            if selecting {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        if let into = selected.first { pendingMerge = (selected, into) }
                    } label: {
                        Label("Merge", systemImage: "rectangle.stack.badge.plus")
                    }
                    .disabled(selected.count < 2)
                    Spacer()
                    Button(role: .destructive) {
                        pendingDelete = Set(selected)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(selected.isEmpty)
                }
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
        .sheet(item: $editing) { book in
            EditBookSheet(book: book)
        }
        .confirmationDialog(
            pendingDelete.count == 1 ? "Delete this book?" : "Delete \(pendingDelete.count) books?",
            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
            titleVisibility: .visible
        ) {
            Button(pendingDelete.count == 1 ? "Delete book" : "Delete books", role: .destructive) {
                library.deleteNotebooks(pendingDelete)
                pendingDelete = []
                endSelecting()
            }
        } message: {
            Text("All the pages and writing in \(pendingDelete.count == 1 ? "it" : "them") are deleted for good. Tasks you took from \(pendingDelete.count == 1 ? "it" : "them") stay on Today.")
        }
        .confirmationDialog(
            mergeTitle,
            isPresented: Binding(get: { pendingMerge != nil }, set: { if !$0 { pendingMerge = nil } }),
            titleVisibility: .visible
        ) {
            Button("Merge") {
                if let merge = pendingMerge { library.mergeNotebooks(merge.books, into: merge.into) }
                pendingMerge = nil
                endSelecting()
            }
        } message: {
            Text("The other books' pages are added to the end of it, in order, and the empty books are removed. No writing is lost.")
        }
    }

    @ViewBuilder
    private func bookTile(_ book: Notebook) -> some View {
        let isSelected = selected.contains(book.id)
        Group {
            if selecting {
                Button {
                    toggle(book.id)
                } label: {
                    CoverView(book: book, openCount: openCount(book))
                        .overlay(alignment: .topTrailing) { SelectionMark(isSelected: isSelected) }
                        .opacity(isSelected || selected.isEmpty ? 1 : 0.75)
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            } else {
                NavigationLink(value: PageRoute(notebookID: book.id, pageID: library.openingPage(of: book.id) ?? book.pages[0].id)) {
                    CoverView(book: book, openCount: openCount(book))
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { navigator.path.append(book.id) } label: { Label("See all pages", systemImage: "square.grid.2x2") }
            Button { editing = book } label: { Label("Rename, shelf and cover", systemImage: "pencil") }
            Button { library.duplicateNotebook(book.id) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            let others = library.notebooks.filter { $0.id != book.id }
            if !others.isEmpty {
                Menu {
                    ForEach(others) { other in
                        Button(other.title) { pendingMerge = ([other.id, book.id], other.id) }
                    }
                } label: {
                    Label("Merge into…", systemImage: "rectangle.stack.badge.plus")
                }
            }
            Button {
                withAnimation(motion) {
                    selecting = true
                    if !selected.contains(book.id) { selected.append(book.id) }
                }
            } label: {
                Label("Select", systemImage: "checkmark.circle")
            }
            Divider()
            Button(role: .destructive) { pendingDelete = [book.id] } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private var motion: Animation? { reduceMotion ? nil : .easeOut(duration: 0.2) }

    /// One tap to a blank page, without choosing a book first.
    private var startWriting: some View {
        Button {
            if let route = library.quickNote() { navigator.open(route) }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 24, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start writing")
                        .font(Brand.heading(22))
                    Text("A blank page in Quick notes. Move it to a book later if you want.")
                        .font(.subheadline)
                        .opacity(0.85)
                }
                Spacer()
                Image(systemName: "chevron.right")
            }
            .foregroundStyle(.white)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.navy, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 560, alignment: .leading)
    }

    private var selectionTitle: String {
        selected.isEmpty ? "Select books" : (selected.count == 1 ? "1 book" : "\(selected.count) books")
    }

    private var mergeTitle: String {
        guard let merge = pendingMerge, let target = library.notebook(merge.into) else { return "Merge books?" }
        let count = merge.books.filter { $0 != merge.into }.count
        return count == 1 ? "Merge into \u{201C}\(target.title)\u{201D}?" : "Merge \(count) books into \u{201C}\(target.title)\u{201D}?"
    }

    private func toggle(_ id: UUID) {
        if let i = selected.firstIndex(of: id) { selected.remove(at: i) } else { selected.append(id) }
    }

    private func endSelecting() {
        withAnimation(motion) {
            selecting = false
            selected = []
        }
    }

    private func openCount(_ book: Notebook) -> Int {
        let now = Date()
        return library.tasks.filter { $0.notebookID == book.id && $0.needsDecision(at: now) }.count
    }
}

/// The tick shown on books and pages in Select mode.
struct SelectionMark: View {
    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 24, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(isSelected ? Color.white : Brand.secondary, isSelected ? Brand.navy : Color.white.opacity(0.9))
            .background(Circle().fill(isSelected ? Brand.navy : Color.white.opacity(0.85)).padding(2))
            .padding(8)
            .accessibilityHidden(true)
    }
}

/// Rename a book, move it to another shelf, or change its cover.
struct EditBookSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let book: Notebook

    @State private var title = ""
    @State private var shelf = ""
    @State private var cover: CoverColour = .navy

    var body: some View {
        NavigationStack {
            Form {
                Section("Name and shelf") {
                    TextField("Name", text: $title)
                    TextField("Shelf", text: $shelf)
                    if !library.shelves.isEmpty {
                        Picker("Existing shelves", selection: $shelf) {
                            ForEach(library.shelves, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                Section("Cover") {
                    Picker("Cover", selection: $cover) {
                        ForEach(CoverColour.allCases) { colour in
                            Text(colour.title).tag(colour)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("Edit book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        library.updateNotebook(book.id, title: title, shelf: shelf, cover: cover)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                title = book.title
                shelf = book.shelf
                cover = book.cover
            }
        }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("lastCanvasWidth") private var canvasWidth: Double = 834
    let notebookID: UUID

    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var pendingDelete: Set<UUID> = []
    @State private var pendingMerge: Set<UUID> = []
    @State private var notice: String?

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 20, alignment: .top)]

    var body: some View {
        if let book = library.notebook(notebookID) {
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                    ForEach(Array(book.pages.enumerated()), id: \.element.id) { index, page in
                        pageTile(page, index: index, in: book)
                    }
                }
                .padding(24)
            }
            .background(Brand.desk)
            .navigationTitle(selecting ? selectionTitle : book.title)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if selecting {
                        Button(selected.count == book.pages.count ? "Select none" : "Select all") {
                            selected = selected.count == book.pages.count ? [] : Set(book.pages.map(\.id))
                        }
                        Button("Done") { endSelecting() }
                    } else {
                        Button("Select") { withAnimation(motion) { selecting = true } }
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
                }
                if selecting {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button {
                            pendingMerge = selected
                        } label: {
                            Label("Merge", systemImage: "rectangle.compress.vertical")
                        }
                        .disabled(selected.count < 2)
                        Spacer()
                        moveMenu(pages: selected, from: book)
                            .disabled(selected.isEmpty)
                        Spacer()
                        Button {
                            library.duplicatePages(selected, in: book.id)
                            endSelecting()
                        } label: {
                            Label("Duplicate", systemImage: "plus.square.on.square")
                        }
                        .disabled(selected.isEmpty)
                        Spacer()
                        Button(role: .destructive) {
                            pendingDelete = selected
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(selected.isEmpty)
                    }
                }
            }
            .confirmationDialog(
                pendingDelete.count == 1 ? "Delete this page?" : "Delete \(pendingDelete.count) pages?",
                isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
                titleVisibility: .visible
            ) {
                Button(pendingDelete.count == 1 ? "Delete page" : "Delete pages", role: .destructive) {
                    library.deletePages(pendingDelete, in: book.id)
                    pendingDelete = []
                    endSelecting()
                }
            } message: {
                Text("The writing is deleted for good. Tasks you took from \(pendingDelete.count == 1 ? "it" : "them") stay on Today.")
            }
            .confirmationDialog(
                "Merge \(pendingMerge.count) pages?",
                isPresented: Binding(get: { !pendingMerge.isEmpty }, set: { if !$0 { pendingMerge = [] } }),
                titleVisibility: .visible
            ) {
                Button("Merge") {
                    library.mergePages(pendingMerge, in: book.id, pageWidth: CGFloat(canvasWidth))
                    pendingMerge = []
                    endSelecting()
                }
            } message: {
                Text("The writing from each page is moved onto the first one, one after another, still on the lines. If it doesn't all fit, it carries on to a new page. The emptied pages are removed.")
            }
        } else {
            ContentUnavailableView("Book not found", systemImage: "book.closed")
        }
    }

    @ViewBuilder
    private func pageTile(_ page: Page, index: Int, in book: Notebook) -> some View {
        let isSelected = selected.contains(page.id)
        let tile = VStack(spacing: 6) {
            Image(uiImage: library.thumbnail(for: page))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(Brand.navy, lineWidth: isSelected ? 3 : 0)
                }
                .shadow(color: Brand.navy.opacity(0.12), radius: 3, y: 2)
                .overlay(alignment: .topTrailing) {
                    if selecting { SelectionMark(isSelected: isSelected) }
                }
            Text("Page \(index + 1) · \(page.layout.title)")
                .font(.footnote)
                .foregroundStyle(Brand.secondary)
        }
        Group {
            if selecting {
                Button {
                    if isSelected { selected.remove(page.id) } else { selected.insert(page.id) }
                } label: { tile }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            } else {
                NavigationLink(value: PageRoute(notebookID: book.id, pageID: page.id)) { tile }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Page \(index + 1), \(page.layout.title)")
        .contextMenu {
            Button {
                library.duplicatePages([page.id], in: book.id)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Menu {
                ForEach(PageLayout.allCases) { layout in
                    Button {
                        library.insertPage(after: page.id, in: book.id, layout: layout)
                    } label: {
                        Label(layout.title, systemImage: layout.symbol)
                    }
                }
            } label: {
                Label("New page after", systemImage: "plus.rectangle.on.rectangle")
            }
            Picker(selection: Binding(
                get: { page.layout },
                set: { library.setLayout($0, pageID: page.id, notebookID: book.id) }
            )) {
                ForEach(PageLayout.allCases) { layout in
                    Label(layout.title, systemImage: layout.symbol).tag(layout)
                }
            } label: {
                Label("Layout", systemImage: "doc.richtext")
            }
            .pickerStyle(.menu)
            moveMenu(pages: [page.id], from: book)
            Button {
                withAnimation(motion) {
                    selecting = true
                    selected.insert(page.id)
                }
            } label: {
                Label("Select", systemImage: "checkmark.circle")
            }
            Divider()
            Button(role: .destructive) {
                pendingDelete = [page.id]
            } label: {
                Label("Delete", systemImage: "trash")
            }
        } preview: {
            Image(uiImage: library.thumbnail(for: page, width: 360))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 360)
        }
    }

    private func moveMenu(pages: Set<UUID>, from book: Notebook) -> some View {
        Menu {
            let others = library.notebooks.filter { $0.id != book.id }
            if others.isEmpty {
                Text("Make another book first")
            }
            ForEach(others) { other in
                Button(other.title) {
                    library.movePages(pages, from: book.id, to: other.id)
                    endSelecting()
                }
            }
        } label: {
            Label("Move to book", systemImage: "folder")
        }
    }

    private var motion: Animation? { reduceMotion ? nil : .easeOut(duration: 0.2) }

    private var selectionTitle: String {
        selected.isEmpty ? "Select pages" : (selected.count == 1 ? "1 page" : "\(selected.count) pages")
    }

    private func endSelecting() {
        withAnimation(motion) {
            selecting = false
            selected = []
        }
    }
}

struct NewBookSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var navigator: BooksNavigator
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
                        let book = library.createNotebook(title: title, shelf: shelf, cover: cover, layout: layout)
                        dismiss()
                        // Straight onto the first page, ready to write.
                        if let first = book.pages.first {
                            navigator.open(PageRoute(notebookID: book.id, pageID: first.id))
                        }
                    }
                }
            }
        }
    }
}

/// The "+" menu: a quick blank page, or a new notebook.
struct NewMenu: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var navigator: BooksNavigator
    @Binding var showingNewBook: Bool
    /// When shown on a page: adds a page to that book.
    var addPageToBook: ((PageLayout?) -> Void)? = nil

    var body: some View {
        Menu {
            if let addPageToBook {
                Button {
                    addPageToBook(nil)
                } label: {
                    Label("New page in this book", systemImage: "doc.badge.plus")
                }
                Menu {
                    ForEach(PageLayout.allCases) { layout in
                        Button { addPageToBook(layout) } label: { Label(layout.title, systemImage: layout.symbol) }
                    }
                } label: {
                    Label("New page with layout", systemImage: "doc.richtext")
                }
                Divider()
            }
            Button {
                if let route = library.quickNote() { navigator.open(route) }
            } label: {
                Label("Quick note", systemImage: "square.and.pencil")
            }
            Button {
                showingNewBook = true
            } label: {
                Label("New notebook", systemImage: "book.closed")
            }
        } label: {
            Label("New", systemImage: "plus")
        }
    }
}
