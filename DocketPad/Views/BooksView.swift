import SwiftUI

/// Opening a folder from Home.
struct FolderRoute: Hashable {
    var name: String
}

/// Home, Kindle Scribe style: Quick notes pinned at the top (one tap and you're writing),
/// then folders and notebooks, most recently used first. Also used for a folder's contents.
struct BooksView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var navigator: BooksNavigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var folder: String = LibraryStore.topLevel

    @State private var showingNewBook = false
    @State private var newFolderName = ""
    @State private var showingNewFolder = false
    @State private var renamingFolder: String?
    @State private var folderName = ""
    @State private var selecting = false
    @State private var selected: [UUID] = []
    @State private var editing: Notebook?
    @State private var pendingDelete: Set<UUID> = []
    @State private var pendingMerge: (books: [UUID], into: UUID)?

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 22, alignment: .top)]
    private var isHome: Bool { folder == LibraryStore.topLevel }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if isHome && !selecting {
                    QuickNoteCard()
                }
                if isHome, !library.folders().isEmpty, !selecting {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Folders").font(Brand.heading(22)).foregroundStyle(Brand.navy)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                            ForEach(library.folders(), id: \.self) { name in
                                folderTile(name)
                            }
                        }
                    }
                }
                let books = library.notebooks(inFolder: folder)
                VStack(alignment: .leading, spacing: 12) {
                    if isHome { Text("Notebooks").font(Brand.heading(22)).foregroundStyle(Brand.navy) }
                    if books.isEmpty {
                        Text(isHome ? "Tap + to make a notebook. Quick notes are always at the top." : "Nothing in this folder yet. Tap + to make a notebook here, or press and hold a notebook on Home and choose Move to folder.")
                            .foregroundStyle(Brand.secondary)
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                        ForEach(books) { book in
                            bookTile(book)
                        }
                    }
                }
            }
            .padding(24)
        }
        .background(Brand.desk)
        .navigationTitle(selecting ? selectionTitle : (isHome ? "Notes" : folder))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selecting {
                    Button("Done") { endSelecting() }
                } else {
                    Button("Select") { withAnimation(motion) { selecting = true } }
                    Menu {
                        Button {
                            showingNewBook = true
                        } label: {
                            Label("New notebook", systemImage: "book.closed")
                        }
                        if isHome {
                            Button {
                                newFolderName = ""
                                showingNewFolder = true
                            } label: {
                                Label("New folder", systemImage: "folder.badge.plus")
                            }
                        }
                        Button {
                            if let route = library.quickNote() { navigator.open(route) }
                        } label: {
                            Label("Quick note", systemImage: "square.and.pencil")
                        }
                    } label: {
                        Label("New", systemImage: "plus")
                    }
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
                    Menu {
                        moveTargets { target in
                            for id in selected { library.moveNotebook(id, toFolder: target) }
                            endSelecting()
                        }
                    } label: {
                        Label("Move", systemImage: "folder")
                    }
                    .disabled(selected.isEmpty)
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
        .sheet(isPresented: $showingNewBook) {
            NewBookSheet(folder: folder)
        }
        .sheet(item: $editing) { book in
            EditBookSheet(book: book)
        }
        .alert("New folder", isPresented: $showingNewFolder) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") { library.createFolder(newFolderName) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename folder", isPresented: Binding(get: { renamingFolder != nil }, set: { if !$0 { renamingFolder = nil } })) {
            TextField("Folder name", text: $folderName)
            Button("Rename") {
                if let old = renamingFolder { library.renameFolder(old, to: folderName) }
                renamingFolder = nil
            }
            Button("Cancel", role: .cancel) { renamingFolder = nil }
        }
        .confirmationDialog(
            pendingDelete.count == 1 ? "Delete this notebook?" : "Delete \(pendingDelete.count) notebooks?",
            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
            titleVisibility: .visible
        ) {
            Button(pendingDelete.count == 1 ? "Delete notebook" : "Delete notebooks", role: .destructive) {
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
            Text("The other notebooks' pages are added to the end of it, in order, and the empty notebooks are removed. No writing is lost.")
        }
    }

    // MARK: Tiles

    private func folderTile(_ name: String) -> some View {
        let count = library.notebooks(inFolder: name).count
        return Button {
            navigator.path.append(FolderRoute(name: name))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Brand.navy)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline).foregroundStyle(Brand.ink).lineLimit(1)
                    Text(count == 1 ? "1 notebook" : "\(count) notebooks").font(.footnote).foregroundStyle(Brand.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: Brand.navy.opacity(0.08), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                folderName = name
                renamingFolder = name
            } label: { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive) {
                library.removeFolder(name)
            } label: { Label("Remove folder (keeps notebooks)", systemImage: "folder.badge.minus") }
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
            Button { navigator.path.append(book.id) } label: { Label("All pages", systemImage: "square.grid.2x2") }
            Button { editing = book } label: { Label("Rename and cover", systemImage: "pencil") }
            Menu {
                moveTargets(excluding: book.shelf) { target in library.moveNotebook(book.id, toFolder: target) }
            } label: {
                Label("Move to folder", systemImage: "folder")
            }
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

    /// Buttons for every place a notebook can go: Home, then each folder.
    @ViewBuilder
    private func moveTargets(excluding current: String? = nil, _ move: @escaping (String) -> Void) -> some View {
        if current != LibraryStore.topLevel {
            Button { move(LibraryStore.topLevel) } label: { Label("Home", systemImage: "house") }
        }
        ForEach(library.folders().filter { $0 != current }, id: \.self) { name in
            Button { move(name) } label: { Label(name, systemImage: "folder") }
        }
    }

    private var motion: Animation? { reduceMotion ? nil : .easeOut(duration: 0.2) }

    private var selectionTitle: String {
        selected.isEmpty ? "Select notebooks" : (selected.count == 1 ? "1 notebook" : "\(selected.count) notebooks")
    }

    private var mergeTitle: String {
        guard let merge = pendingMerge, let target = library.notebook(merge.into) else { return "Merge notebooks?" }
        let count = merge.books.filter { $0 != merge.into }.count
        return count == 1 ? "Merge into \u{201C}\(target.title)\u{201D}?" : "Merge \(count) notebooks into \u{201C}\(target.title)\u{201D}?"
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

/// The pinned Quick note: shows the last page you used and opens it in one tap.
struct QuickNoteCard: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var navigator: BooksNavigator

    var body: some View {
        let book = library.quickNotesBook()
        let route = library.quickNotesRoute()
        let page = route.flatMap { r in book.pages.first { $0.id == r.pageID } }
        HStack(alignment: .top, spacing: 18) {
            Button {
                if let route { navigator.open(route) }
            } label: {
                Group {
                    if let page {
                        Image(uiImage: library.thumbnail(for: page))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Color.white
                    }
                }
                .frame(width: 120, height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: Brand.navy.opacity(0.18), radius: 5, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Quick notes")

            VStack(alignment: .leading, spacing: 8) {
                Text("Quick notes")
                    .font(Brand.heading(26))
                    .foregroundStyle(Brand.navy)
                Text(book.pages.count == 1 ? "1 page · carry on where you left off" : "\(book.pages.count) pages · carry on where you left off")
                    .foregroundStyle(Brand.secondary)
                HStack(spacing: 10) {
                    Button {
                        if let route { navigator.open(route) }
                    } label: {
                        Label("Write", systemImage: "pencil.line")
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.navy)
                    Button {
                        if let fresh = library.quickNote() { navigator.open(fresh) }
                    } label: {
                        Label("Blank page", systemImage: "doc.badge.plus")
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .tint(Brand.navy)
                }
                Text("To keep some together, open All pages in Quick notes, select them and choose Make notebook.")
                    .font(.footnote)
                    .foregroundStyle(Brand.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: 680, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: Brand.navy.opacity(0.08), radius: 4, y: 2)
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
                Section("Name") {
                    TextField("Name", text: $title)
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
            .navigationTitle("Edit notebook")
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
    @State private var makingNotebook = false
    @State private var newNotebookName = ""
    @EnvironmentObject private var navigator: BooksNavigator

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
                        Button {
                            newNotebookName = ""
                            makingNotebook = true
                        } label: {
                            Label("Make notebook", systemImage: "book.closed")
                        }
                        .disabled(selected.isEmpty)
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
            .alert("Make a notebook", isPresented: $makingNotebook) {
                TextField("Name", text: $newNotebookName)
                Button("Make notebook") {
                    let pages = selected
                    if let made = library.makeNotebook(from: pages, in: book.id, title: newNotebookName),
                       let first = made.pages.first {
                        endSelecting()
                        navigator.open(PageRoute(notebookID: made.id, pageID: first.id))
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(selected.count == 1 ? "The page moves into a new notebook on Home." : "The \(selected.count) pages move into a new notebook on Home, in order.")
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
    var folder: String = LibraryStore.topLevel

    @State private var title = ""
    @State private var cover: CoverColour = .navy
    @State private var layout: PageLayout = .lined

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (optional)", text: $title)
                } header: {
                    Text("Name")
                } footer: {
                    Text(folder.isEmpty ? "It goes on Home. You can move it into a folder later." : "It goes in \(folder).")
                }
                Section("Cover") {
                    Picker("Cover", selection: $cover) {
                        ForEach(CoverColour.allCases) { colour in
                            Text(colour.title).tag(colour)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Paper") {
                    Picker("Layout", selection: $layout) {
                        ForEach(PageLayout.allCases) { layout in
                            Label(layout.title, systemImage: layout.symbol).tag(layout)
                        }
                    }
                }
            }
            .navigationTitle("New notebook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let book = library.createNotebook(
                            title: name.isEmpty ? "Notebook \(Date().formatted(.dateTime.day().month(.abbreviated)))" : name,
                            shelf: folder, cover: cover, layout: layout
                        )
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
