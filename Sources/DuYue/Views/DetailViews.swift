import SwiftUI

struct BookDetailView: View {
    let book: Book
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var theme: ThemeStore
    @State private var info: Book?
    @State private var chapters: [Chapter] = []
    @State private var progress: BookProgress?
    @State private var highlights: [Highlight] = []
    @State private var popular: [Highlight] = []
    @State private var similar: [Book] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var readerLaunch: ReaderLaunch?
    @State private var showAllChapters = false
    @State private var tapTick = 0

    private var displayBook: Book { info ?? book }
    private var resumeIndex: Int {
        if let entry = LocalProgress.entry(bookId: book.bookId) {
            return min(entry.chapterIdx, max(0, chapters.count - 1))
        }
        if let progress,
           let index = chapters.firstIndex(where: { $0.chapterUid == progress.chapterUid }) {
            return index
        }
        return 0
    }
    private var hasStarted: Bool {
        LocalProgress.entry(bookId: book.bookId) != nil
            || (progress?.progress ?? 0) > 0
    }

    var body: some View {
        ZStack {
            AmbientBackgroundView()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerCard
                    readButton
                    if let error {
                        StateView(systemImage: "exclamationmark.triangle",
                                  title: "加载失败", message: error)
                    }
                    if !displayBook.intro.isEmpty {
                        section(title: "简介") {
                            Text(displayBook.intro)
                                .font(.subheadline)
                                .lineSpacing(5)
                                .foregroundStyle(.primary.opacity(0.85))
                        }
                    }
                    if !chapters.isEmpty {
                        chapterSection
                    }
                    if !highlights.isEmpty {
                        section(title: "我的划线") {
                            VStack(spacing: 10) {
                                ForEach(highlights.prefix(8)) { item in
                                    highlightRow(item)
                                }
                            }
                        }
                    }
                    if !popular.isEmpty {
                        section(title: "热门划线") {
                            VStack(spacing: 10) {
                                ForEach(popular.prefix(8)) { item in
                                    highlightRow(item, showCount: true)
                                }
                            }
                        }
                    }
                    if !similar.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            CardSectionHeader(title: "相似推荐")
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 16) {
                                    ForEach(similar) { item in
                                        NavigationLink(value: item) {
                                            VStack(alignment: .leading, spacing: 6) {
                                                BookCoverView(urlString: item.cover,
                                                              width: 82)
                                                Text(item.title)
                                                    .font(.footnote.weight(.semibold))
                                                    .lineLimit(1)
                                                    .foregroundStyle(.primary)
                                                Text(item.author)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            .frame(width: 82)
                                        }
                                        .buttonStyle(.springyCard)
                                    }
                                }
                                .padding(.horizontal, 2)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(displayBook.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .fullScreenCover(item: $readerLaunch) { launch in
            ReaderView(source: launch.source, chapters: launch.chapters,
                       initialChapterIndex: launch.chapterIndex) {
                readerLaunch = nil
            }
        }
        .haptic(.selection, trigger: tapTick)
    }

    private var headerCard: some View {
        HStack(alignment: .top, spacing: 16) {
            BookCoverView(urlString: displayBook.cover, width: 96,
                          progress: progress?.progress ?? 0)
            VStack(alignment: .leading, spacing: 7) {
                Text(displayBook.title)
                    .font(.title3.weight(.bold))
                    .lineLimit(2)
                Text(displayBook.author)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if let rating = displayBook.rating, rating > 0 {
                        RatingBadge(rating: rating)
                    }
                    if !displayBook.category.isEmpty {
                        Text(displayBook.category)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !displayBook.publisher.isEmpty {
                    Text(displayBook.publisher)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let progress, progress.progress > 0 {
                    Text(progress.progress >= 100
                         ? "已读完"
                         : "读到 \(progress.progress)%")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.accent)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .premiumCardStyle()
    }

    private var readButton: some View {
        Button {
            tapTick += 1
            if chapters.isEmpty {
                error = "目录还没加载出来，稍后再试"
            } else {
                readerLaunch = ReaderLaunch(source: .weread(displayBook),
                                            chapters: chapters,
                                            chapterIndex: resumeIndex)
            }
        } label: {
            HStack {
                Image(systemName: "book.pages.fill")
                Text(hasStarted ? "继续阅读" : "开始阅读")
                    .fontWeight(.semibold)
                if isLoading {
                    ProgressView()
                        .tint(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .prominentActionButtonStyle()
        .disabled(isLoading && chapters.isEmpty)
    }

    private var chapterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                CardSectionHeader(title: "目录")
                Spacer()
                Text("共 \(chapters.count) 章")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(Array(visibleChapters.enumerated()),
                        id: \.element.id) { _, chapter in
                    Button {
                        tapTick += 1
                        if let index = chapters.firstIndex(
                            where: { $0.chapterUid == chapter.chapterUid }) {
                            readerLaunch = ReaderLaunch(
                                source: .weread(displayBook), chapters: chapters,
                                chapterIndex: index)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(chapter.title)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .padding(.leading,
                                         CGFloat(max(0, chapter.level - 1)) * 16)
                            Spacer()
                            if chapter.isLocked {
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 14)
                }
                if chapters.count > 12 {
                    Button(showAllChapters ? "收起目录" : "展开全部目录") {
                        withAnimation(Motion.elegant) { showAllChapters.toggle() }
                    }
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            }
            .groupedList()
        }
    }

    private var visibleChapters: [Chapter] {
        showAllChapters ? chapters : Array(chapters.prefix(12))
    }

    private func section<Content: View>(title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CardSectionHeader(title: title)
            content()
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
        }
    }

    private func highlightRow(_ item: Highlight, showCount: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.markText)
                .font(.subheadline)
                .lineSpacing(4)
            HStack(spacing: 8) {
                if !item.chapterTitle.isEmpty {
                    Text(item.chapterTitle)
                        .lineLimit(1)
                }
                if showCount, let total = item.totalCount, total > 0 {
                    Text("\(total) 人划线")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let infoTask = AgentAPI.shared.bookInfo(bookId: book.bookId)
            async let chaptersTask = AgentAPI.shared.chapters(bookId: book.bookId)
            async let progressTask = AgentAPI.shared.progress(bookId: book.bookId)
            info = try await infoTask
            chapters = try await chaptersTask
            progress = try? await progressTask
            highlights = (try? await AgentAPI.shared.myHighlights(
                bookId: book.bookId)) ?? []
            popular = (try? await AgentAPI.shared.popularHighlights(
                bookId: book.bookId)) ?? []
            similar = (try? await AgentAPI.shared.similar(bookId: book.bookId)) ?? []
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Local book detail

struct LocalBookDetailView: View {
    let book: LocalBook
    @EnvironmentObject private var localBooks: LocalBookStore
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.dismiss) private var dismiss
    @State private var readerLaunch: ReaderLaunch?
    @State private var pdfBook: LocalBook?
    @State private var showEdit = false
    @State private var showDelete = false

    private var current: LocalBook {
        localBooks.books.first { $0.id == book.id } ?? book
    }

    var body: some View {
        ZStack {
            AmbientBackgroundView()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 16) {
                        BookCoverView(
                            urlString: localBooks.coverURL(for: current)?.absoluteString ?? "",
                            width: 96)
                        VStack(alignment: .leading, spacing: 7) {
                            Text(current.title)
                                .font(.title3.weight(.bold))
                                .lineLimit(2)
                            Text(current.author)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text("本地\(current.format.uppercased()) · \(current.chapterTitles.count) 章")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(18)
                    .premiumCardStyle()

                    Button {
                        openReader()
                    } label: {
                        HStack {
                            Image(systemName: "book.pages.fill")
                            Text("开始阅读").fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .prominentActionButtonStyle()

                    if !current.chapterTitles.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            CardSectionHeader(title: "目录")
                            VStack(spacing: 0) {
                                ForEach(Array(current.chapterTitles.enumerated()),
                                        id: \.offset) { index, title in
                                    Button {
                                        openReader(chapterIndex: index)
                                    } label: {
                                        HStack {
                                            Text(title)
                                                .font(.subheadline)
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Spacer()
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 11)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    Divider().padding(.leading, 14)
                                }
                            }
                            .groupedList()
                        }
                    }

                    HStack(spacing: 12) {
                        Button("编辑信息") { showEdit = true }
                            .buttonStyle(.bordered)
                        Button("删除本地书", role: .destructive) {
                            showDelete = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(current.title)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $readerLaunch) { launch in
            ReaderView(source: launch.source, chapters: launch.chapters,
                       initialChapterIndex: launch.chapterIndex) {
                readerLaunch = nil
            }
        }
        .fullScreenCover(item: $pdfBook) { book in
            PDFReaderView(book: book) { pdfBook = nil }
        }
        .sheet(isPresented: $showEdit) {
            EditLocalBookView(book: current)
        }
        .confirmationDialog("删除这本本地书？", isPresented: $showDelete,
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                localBooks.delete(current)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func openReader(chapterIndex: Int? = nil) {
        if current.format == "pdf" {
            pdfBook = current
            return
        }
        let chapters = current.chapterTitles.enumerated().map { index, title in
            Chapter(chapterUid: index, chapterIdx: index, title: title,
                    level: 1, price: 0, paid: true)
        }
        let start = chapterIndex
            ?? LocalProgress.entry(bookId: "local:\(current.id)")?.chapterIdx ?? 0
        readerLaunch = ReaderLaunch(
            source: .local(current),
            chapters: chapters.isEmpty
                ? [Chapter(chapterUid: 0, chapterIdx: 0, title: "正文",
                           level: 1, price: 0, paid: true)]
                : chapters,
            chapterIndex: start)
    }
}
