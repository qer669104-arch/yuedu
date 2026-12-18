import SwiftUI
import UniformTypeIdentifiers

struct ReaderLaunch: Identifiable {
    let id = UUID()
    var source: ReaderSource
    var chapters: [Chapter]
    var chapterIndex: Int
}

@MainActor
final class ShelfViewModel: ObservableObject {
    @Published var shelf: ShelfData?
    @Published var progress: [String: BookProgress] = [:]
    @Published var isLoading = false
    @Published var error: String?
    @Published var refreshTick = 0

    func load(hasKey: Bool) async {
        guard hasKey else { return }
        if shelf == nil { isLoading = true }
        defer { isLoading = false }
        do {
            let data = try await AgentAPI.shared.shelf()
            shelf = data
            error = nil
            refreshTick += 1
            let ids = data.books.map { $0.bookId }
            progress = await AgentAPI.shared.progressMap(bookIds: ids)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ShelfView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var localBooks: LocalBookStore
    @StateObject private var model = ShelfViewModel()
    @State private var showImporter = false
    @State private var importMessage: String?
    @State private var readerLaunch: ReaderLaunch?
    @State private var pdfBook: LocalBook?
    @State private var editBook: LocalBook?
    @State private var tapTick = 0

    private var localAsBooks: [Book] { localBooks.books.map { $0.asBook } }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackgroundView()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        if !session.hasAPIKey {
                            setupCard
                        }
                        if let error = model.error, model.shelf == nil {
                            StateView(systemImage: "wifi.exclamationmark",
                                      title: "书架没加载出来", message: error)
                            Button("重试") {
                                Task { await model.load(hasKey: session.hasAPIKey) }
                            }
                            .prominentActionButtonStyle()
                            .frame(maxWidth: .infinity)
                        }
                        if model.isLoading, model.shelf == nil, localBooks.books.isEmpty {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.top, 60)
                        } else {
                            shelfContent
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 110)
                }
                .scrollIndicators(.hidden)
                .refreshable {
                    await model.load(hasKey: session.hasAPIKey)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
            .navigationDestination(for: LocalBook.self) { book in
                LocalBookDetailView(book: book)
            }
        }
        .task { await model.load(hasKey: session.hasAPIKey) }
        .onChange(of: session.apiKey) { _, _ in
            Task { await model.load(hasKey: session.hasAPIKey) }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: importTypes,
                      allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .alert("导入", isPresented: Binding(
            get: { importMessage != nil },
            set: { if !$0 { importMessage = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
        .fullScreenCover(item: $readerLaunch) { launch in
            ReaderView(source: launch.source, chapters: launch.chapters,
                       initialChapterIndex: launch.chapterIndex) {
                readerLaunch = nil
            }
        }
        .fullScreenCover(item: $pdfBook) { book in
            PDFReaderView(book: book) { pdfBook = nil }
        }
        .sheet(item: $editBook) { book in
            EditLocalBookView(book: book)
        }
        .haptic(.selection, trigger: tapTick)
        .haptic(.success, trigger: model.refreshTick)
    }

    private var importTypes: [UTType] {
        var types: [UTType] = [.plainText, .pdf]
        if let epub = UTType(filenameExtension: "epub") { types.append(epub) }
        if let txt = UTType(filenameExtension: "txt") { types.append(txt) }
        return types
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("书架")
                .font(.system(size: 40, weight: .bold))
            Spacer()
            Menu {
                Button {
                    showImporter = true
                } label: {
                    Label("导入书籍", systemImage: "square.and.arrow.down")
                }
                Button {
                    settings.shelfGrid.toggle()
                    tapTick += 1
                } label: {
                    Label(settings.shelfGrid ? "列表视图" : "网格视图",
                          systemImage: settings.shelfGrid ? "list.bullet" : "square.grid.2x2")
                }
                Button {
                    Task { await model.load(hasKey: session.hasAPIKey) }
                } label: {
                    Label("刷新书架", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 42, height: 42)
                    .contentShape(Circle())
            }
            .liquidGlass(in: Circle(), interactive: true)
        }
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("先完成两步设置", systemImage: "wand.and.stars")
                .font(.headline)
            Text("1. 在「设置」里粘贴微信读书 API Key，同步你的书架、笔记和统计。\n2. 扫码登录网页版，之后就能在读阅里直接看正文。\n也可以直接导入本地 TXT / EPUB / PDF 开始读。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
            Button("导入本地书籍") { showImporter = true }
                .prominentActionButtonStyle()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .premiumCardStyle()
    }

    @ViewBuilder
    private var shelfContent: some View {
        let wereadBooks = model.shelf?.books ?? []
        if wereadBooks.isEmpty, localBooks.books.isEmpty {
            if session.hasAPIKey {
                StateView(systemImage: "books.vertical",
                          title: "书架是空的",
                          message: "在微信读书里加几本书，或者导入本地书籍")
                    .padding(.top, 40)
            }
        } else if settings.shelfGrid {
            gridContent(wereadBooks: wereadBooks)
        } else {
            listContent(wereadBooks: wereadBooks)
        }
        if let albums = model.shelf?.albums, !albums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CardSectionHeader(title: "听书")
                ForEach(albums) { album in
                    HStack(spacing: 12) {
                        BookCoverView(urlString: album.cover, width: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(album.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(album.authorName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "headphones")
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .cardStyle()
                }
            }
        }
    }

    private func gridContent(wereadBooks: [Book]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: 4)
        return LazyVGrid(columns: columns, spacing: 22) {
            ForEach(localBooks.books) { book in
                localGridCell(book)
            }
            ForEach(Array(wereadBooks.enumerated()), id: \.element.id) { index, book in
                NavigationLink(value: book) {
                    gridCell(book: book, index: index)
                }
                .buttonStyle(.springyCard)
                .staggeredEntrance(index: index)
                .contextMenu {
                    Button {
                        Task { await continueReading(book) }
                    } label: {
                        Label("继续阅读", systemImage: "book.pages")
                    }
                }
            }
        }
    }

    private func gridCell(book: Book, index: Int) -> some View {
        let progress = model.progress[book.bookId]
        let percent = progress?.progress ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            BookCoverView(urlString: book.cover, width: 74, progress: percent)
                .frame(maxWidth: .infinity)
            Text(book.title)
                .font(.footnote.weight(.bold))
                .lineLimit(1)
                .foregroundStyle(.primary)
            HStack(spacing: 2) {
                Text(book.author)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if percent >= 100 {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.blue)
                } else if percent > 0 {
                    Text("\(percent)%")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func localGridCell(_ book: LocalBook) -> some View {
        let percent = Int((LocalProgress.entry(
            bookId: "local:\(book.id)")?.percent ?? 0) * 100)
        return NavigationLink(value: book) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    if let cover = localBooks.coverURL(for: book) {
                        BookCoverView(urlString: cover.absoluteString,
                                      width: 74, progress: percent)
                    } else {
                        BookCoverView(urlString: "", width: 74, progress: percent)
                    }
                    Text("本地")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(theme.accent, in: Capsule())
                        .padding(4)
                }
                .frame(maxWidth: .infinity)
                Text(book.title)
                    .font(.footnote.weight(.bold))
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                HStack(spacing: 2) {
                    Text(book.author).lineLimit(1)
                    Spacer(minLength: 0)
                    if percent > 0 { Text("\(percent)%") }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.springyCard)
        .contextMenu {
            Button {
                openLocal(book)
            } label: {
                Label("开始阅读", systemImage: "book.pages")
            }
            Button {
                editBook = book
            } label: {
                Label("编辑信息", systemImage: "pencil")
            }
            Button(role: .destructive) {
                localBooks.delete(book)
            } label: {
                Label("删除本地书", systemImage: "trash")
            }
        }
    }

    private func listContent(wereadBooks: [Book]) -> some View {
        VStack(spacing: 0) {
            ForEach(localBooks.books) { book in
                NavigationLink(value: book) {
                    listRow(title: book.title, author: book.author,
                            cover: localBooks.coverURL(for: book)?.absoluteString ?? "",
                            percent: Int((LocalProgress.entry(
                                bookId: "local:\(book.id)")?.percent ?? 0) * 100),
                            badge: "本地")
                }
                .buttonStyle(.springyCard)
                Divider().padding(.leading, 72)
            }
            ForEach(wereadBooks) { book in
                NavigationLink(value: book) {
                    listRow(title: book.title, author: book.author,
                            cover: book.cover,
                            percent: model.progress[book.bookId]?.progress ?? 0,
                            badge: nil)
                }
                .buttonStyle(.springyCard)
                Divider().padding(.leading, 72)
            }
        }
        .groupedList()
    }

    private func listRow(title: String, author: String, cover: String,
                         percent: Int, badge: String?) -> some View {
        HStack(spacing: 14) {
            BookCoverView(urlString: cover, width: 46, progress: percent)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(theme.accent, in: Capsule())
                    }
                }
                Text(author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if percent > 0 {
                    Text(percent >= 100 ? "已读完" : "读到 \(percent)%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func continueReading(_ book: Book) async {
        do {
            let chapters = try await AgentAPI.shared.chapters(bookId: book.bookId)
            var index = 0
            if let entry = LocalProgress.entry(bookId: book.bookId) {
                index = entry.chapterIdx
            } else if let progress = model.progress[book.bookId],
                      let found = chapters.firstIndex(
                        where: { $0.chapterUid == progress.chapterUid }) {
                index = found
            }
            readerLaunch = ReaderLaunch(source: .weread(book), chapters: chapters,
                                        chapterIndex: index)
        } catch {
            importMessage = error.localizedDescription
        }
    }

    func openLocal(_ book: LocalBook) {
        if book.format == "pdf" {
            pdfBook = book
            return
        }
        let chapters = book.chapterTitles.enumerated().map { index, title in
            Chapter(chapterUid: index, chapterIdx: index, title: title,
                    level: 1, price: 0, paid: true)
        }
        let start = LocalProgress.entry(bookId: "local:\(book.id)")?.chapterIdx ?? 0
        readerLaunch = ReaderLaunch(
            source: .local(book),
            chapters: chapters.isEmpty
                ? [Chapter(chapterUid: 0, chapterIdx: 0, title: "正文",
                           level: 1, price: 0, paid: true)]
                : chapters,
            chapterIndex: start)
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var imported: [String] = []
            var failures: [String] = []
            for url in urls {
                do {
                    let book = try localBooks.importBook(from: url)
                    imported.append(book.title)
                } catch {
                    failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                }
            }
            var message = ""
            if !imported.isEmpty {
                message += "已导入：\(imported.joined(separator: "、"))"
            }
            if !failures.isEmpty {
                message += (message.isEmpty ? "" : "\n") + failures.joined(separator: "\n")
            }
            importMessage = message.isEmpty ? nil : message
        case .failure(let error):
            importMessage = error.localizedDescription
        }
    }
}

// MARK: - 纵览 masonry cover wall

struct MasonryView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var localBooks: LocalBookStore
    @StateObject private var model = ShelfViewModel()

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackgroundView()
                if !session.hasAPIKey, localBooks.books.isEmpty {
                    StateView(systemImage: "square.grid.3x3",
                              title: "纵览你的书",
                              message: "在「设置」粘贴 API Key 同步书架，或先导入本地书籍")
                        .padding(.horizontal, 32)
                } else {
                    ScrollView {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(0..<3, id: \.self) { column in
                                LazyVStack(spacing: 14) {
                                    ForEach(columnItems(column), id: \.id) { item in
                                        masonryCell(item)
                                    }
                                }
                                .offset(y: column == 1 ? 42 : (column == 2 ? 18 : 0))
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 16)
                        .padding(.bottom, 130)
                    }
                    .scrollIndicators(.hidden)
                    .refreshable { await model.load(hasKey: session.hasAPIKey) }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
            .navigationDestination(for: LocalBook.self) { book in
                LocalBookDetailView(book: book)
            }
        }
        .task { await model.load(hasKey: session.hasAPIKey) }
        .onChange(of: session.apiKey) { _, _ in
            Task { await model.load(hasKey: session.hasAPIKey) }
        }
    }

    private enum MasonryItem: Identifiable {
        case weread(Book)
        case local(LocalBook)
        var id: String {
            switch self {
            case .weread(let book): return "w-\(book.bookId)"
            case .local(let book): return "l-\(book.id)"
            }
        }
    }

    private func allItems() -> [MasonryItem] {
        localBooks.books.map { MasonryItem.local($0) }
            + (model.shelf?.books ?? []).map { MasonryItem.weread($0) }
    }

    private func columnItems(_ column: Int) -> [MasonryItem] {
        allItems().enumerated()
            .filter { $0.offset % 3 == column }
            .map { $0.element }
    }

    @ViewBuilder
    private func masonryCell(_ item: MasonryItem) -> some View {
        switch item {
        case .weread(let book):
            NavigationLink(value: book) {
                BookCoverView(urlString: book.cover, width: 108)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.springyCard)
        case .local(let book):
            NavigationLink(value: book) {
                BookCoverView(
                    urlString: localBooks.coverURL(for: book)?.absoluteString ?? "",
                    width: 108)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.springyCard)
        }
    }
}

// MARK: - Edit local book

struct EditLocalBookView: View {
    @EnvironmentObject private var localBooks: LocalBookStore
    @Environment(\.dismiss) private var dismiss
    @State var book: LocalBook

    var body: some View {
        NavigationStack {
            Form {
                Section("书名") {
                    TextField("书名", text: $book.title)
                }
                Section("作者") {
                    TextField("作者", text: $book.author)
                }
            }
            .navigationTitle("编辑信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        localBooks.update(book)
                        dismiss()
                    }
                }
            }
        }
    }
}
