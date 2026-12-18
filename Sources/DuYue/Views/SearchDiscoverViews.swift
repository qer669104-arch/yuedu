import SwiftUI
import Charts

struct SearchView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var keyword = ""
    @State private var scope = 0
    @State private var groups: [SearchGroup] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var hasSearched = false

    private let scopes: [(String, Int)] = [
        ("全部", 0), ("电子书", 10), ("网文", 16), ("作者", 6), ("全文", 12),
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackgroundView()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        scopeChips
                        if !session.hasAPIKey {
                            StateView(systemImage: "key",
                                      title: "需要 API Key",
                                      message: "先到「设置」粘贴微信读书 API Key，才能搜索")
                                .padding(.top, 40)
                        } else if isLoading {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.top, 60)
                        } else if let error {
                            StateView(systemImage: "exclamationmark.triangle",
                                      title: "搜索失败", message: error)
                                .padding(.top, 40)
                        } else if hasSearched, groups.isEmpty {
                            StateView(systemImage: "magnifyingglass",
                                      title: "没找到",
                                      message: "换个关键词试试")
                                .padding(.top, 40)
                        } else {
                            ForEach(groups) { group in
                                VStack(alignment: .leading, spacing: 10) {
                                    if !group.title.isEmpty {
                                        CardSectionHeader(title: group.title)
                                    }
                                    VStack(spacing: 0) {
                                        ForEach(group.books) { book in
                                            NavigationLink(value: book) {
                                                searchRow(book)
                                            }
                                            .buttonStyle(.springyCard)
                                            Divider().padding(.leading, 74)
                                        }
                                    }
                                    .groupedList()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $keyword, prompt: "书名、作者或关键词")
            .onSubmit(of: .search) {
                Task { await search() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
        }
    }

    private var scopeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(scopes, id: \.1) { name, value in
                    Button(name) {
                        scope = value
                        if !keyword.isEmpty {
                            Task { await search() }
                        }
                    }
                    .font(.subheadline.weight(scope == value ? .semibold : .regular))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(scope == value
                                ? AnyShapeStyle(Color.primary.opacity(0.1))
                                : AnyShapeStyle(Color.primary.opacity(0.04)),
                                in: Capsule())
                    .foregroundStyle(.primary)
                    .buttonStyle(.springyCard)
                }
            }
        }
    }

    private func searchRow(_ book: Book) -> some View {
        HStack(spacing: 14) {
            BookCoverView(urlString: book.cover, width: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Text(book.author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if let rating = book.rating, rating > 0 { RatingBadge(rating: rating) }
                    if !book.category.isEmpty {
                        Text(book.category)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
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

    private func search() async {
        let query = keyword.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, session.hasAPIKey else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            groups = try await AgentAPI.shared.search(keyword: query, scope: scope).groups
            hasSearched = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - 推荐 / 朋友在读

struct DiscoverView: View {
    @State private var recommended: [Book] = []
    @State private var friends: [FriendReading] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        ZStack {
            AmbientBackgroundView()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    } else if let error, recommended.isEmpty, friends.isEmpty {
                        StateView(systemImage: "exclamationmark.triangle",
                                  title: "加载失败", message: error)
                            .padding(.top, 40)
                    } else {
                        if !friends.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                CardSectionHeader(title: "朋友在读")
                                VStack(spacing: 0) {
                                    ForEach(friends) { item in
                                        NavigationLink(value: item.book) {
                                            friendRow(item, book: item.book)
                                        }
                                        .buttonStyle(.springyCard)
                                        Divider().padding(.leading, 74)
                                    }
                                }
                                .groupedList()
                            }
                        }
                        if !recommended.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                CardSectionHeader(title: "为你推荐")
                                VStack(spacing: 0) {
                                    ForEach(recommended) { book in
                                        NavigationLink(value: book) {
                                            recommendRow(book)
                                        }
                                        .buttonStyle(.springyCard)
                                        Divider().padding(.leading, 74)
                                    }
                                }
                                .groupedList()
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .navigationTitle("发现")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func friendRow(_ item: FriendReading, book: Book) -> some View {
        HStack(spacing: 14) {
            BookCoverView(urlString: book.cover, width: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Text(item.userNames.isEmpty ? book.author
                     : "\(item.userNames.joined(separator: "、")) 在读")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func recommendRow(_ book: Book) -> some View {
        HStack(spacing: 14) {
            BookCoverView(urlString: book.cover, width: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Text(book.author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !book.intro.isEmpty {
                    Text(book.intro)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            if let rating = book.rating, rating > 0 { RatingBadge(rating: rating) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func load() async {
        isLoading = recommended.isEmpty && friends.isEmpty
        defer { isLoading = false }
        do {
            async let recommendTask = AgentAPI.shared.recommend()
            async let friendsTask = AgentAPI.shared.friendsReading()
            recommended = try await recommendTask
            friends = (try? await friendsTask)?.items ?? []
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - 笔记

struct NotesView: View {
    @State private var notebooks: [NotebookBook] = []
    @State private var totalNotes = 0
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        ZStack {
            AmbientBackgroundView()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    } else if let error {
                        StateView(systemImage: "exclamationmark.triangle",
                                  title: "加载失败", message: error)
                            .padding(.top, 40)
                    } else if notebooks.isEmpty {
                        StateView(systemImage: "note.text",
                                  title: "还没有笔记",
                                  message: "在微信读书里划线、写想法后会同步到这里")
                            .padding(.top, 40)
                    } else {
                        Text("共 \(totalNotes) 条笔记，分布在 \(notebooks.count) 本书里")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        VStack(spacing: 0) {
                            ForEach(notebooks) { item in
                                NavigationLink {
                                    BookNotesView(notebook: item)
                                } label: {
                                    HStack(spacing: 14) {
                                        BookCoverView(urlString: item.book.cover,
                                                      width: 46)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.book.title)
                                                .font(.subheadline.weight(.semibold))
                                                .lineLimit(1)
                                                .foregroundStyle(.primary)
                                            Text("划线 \(item.noteCount) · 想法 \(item.reviewCount)")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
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
                                .buttonStyle(.springyCard)
                                Divider().padding(.leading, 74)
                            }
                        }
                        .groupedList()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .navigationTitle("我的笔记")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            let result = try await AgentAPI.shared.notebooks()
            notebooks = result.books
            totalNotes = result.totalNotes
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}

struct BookNotesView: View {
    let notebook: NotebookBook
    @State private var highlights: [Highlight] = []
    @State private var thoughts: [Thought] = []
    @State private var isLoading = true

    var body: some View {
        ZStack {
            AmbientBackgroundView()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    NavigationLink(value: notebook.book) {
                        HStack(spacing: 14) {
                            BookCoverView(urlString: notebook.book.cover, width: 54)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(notebook.book.title)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("打开书籍详情")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.springyCard)
                    .premiumCardStyle()

                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if !thoughts.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            CardSectionHeader(title: "想法")
                            ForEach(thoughts) { thought in
                                VStack(alignment: .leading, spacing: 6) {
                                    if let abstract = thought.abstract, !abstract.isEmpty {
                                        Text(abstract)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineSpacing(4)
                                    }
                                    Text(thought.content)
                                        .font(.subheadline.weight(.medium))
                                        .lineSpacing(4)
                                    if let chapterName = thought.chapterName, !chapterName.isEmpty {
                                        Text(chapterName)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .cardStyle()
                            }
                        }
                    }
                    if !highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            CardSectionHeader(title: "划线")
                            ForEach(highlights) { item in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.markText)
                                        .font(.subheadline)
                                        .lineSpacing(4)
                                    if !item.chapterTitle.isEmpty {
                                        Text(item.chapterTitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .cardStyle()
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
        .navigationTitle("笔记")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            highlights = (try? await AgentAPI.shared.myHighlights(
                bookId: notebook.book.bookId)) ?? []
            thoughts = (try? await AgentAPI.shared.myThoughts(
                bookId: notebook.book.bookId)) ?? []
            isLoading = false
        }
    }
}

// MARK: - 阅读统计

struct StatsView: View {
    @EnvironmentObject private var theme: ThemeStore
    @State private var mode = "weekly"
    @State private var stats: ReadStats?
    @State private var isLoading = true
    @State private var error: String?

    private let modes: [(String, String)] = [
        ("本周", "weekly"), ("本月", "monthly"),
        ("今年", "annually"), ("总计", "overall"),
    ]

    var body: some View {
        ZStack {
            AmbientBackgroundView()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("周期", selection: $mode) {
                        ForEach(modes, id: \.1) { name, value in
                            Text(name).tag(value)
                        }
                    }
                    .pickerStyle(.segmented)

                    if isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 50)
                    } else if let error {
                        StateView(systemImage: "exclamationmark.triangle",
                                  title: "加载失败", message: error)
                            .padding(.top, 30)
                    } else if let stats {
                        summaryCards(stats)
                        if !stats.buckets.isEmpty {
                            chartCard(title: "阅读时长") {
                                Chart(Array(stats.buckets.enumerated()),
                                      id: \.offset) { _, bucket in
                                    BarMark(
                                        x: .value("时间", bucketLabel(bucket.time)),
                                        y: .value("分钟", bucket.seconds / 60))
                                    .foregroundStyle(theme.accent.gradient)
                                    .cornerRadius(4)
                                }
                                .chartXAxis {
                                    AxisMarks(values: .automatic(desiredCount: 7))
                                }
                                .frame(height: 170)
                            }
                        }
                        if false {
                            chartCard(title: "阅读时段偏好") {
                                Chart(Array(stats.buckets.enumerated()),
                                      id: \.offset) { _, bucket in
                                    BarMark(
                                        x: .value("时段", bucketLabel(bucket.time)),
                                        y: .value("分钟", bucket.seconds / 60))
                                    .foregroundStyle(theme.accent.opacity(0.75).gradient)
                                    .cornerRadius(3)
                                }
                                .chartXAxis {
                                    AxisMarks(values: .automatic(desiredCount: 6))
                                }
                                .frame(height: 140)
                            }
                        }
                        if !stats.categories.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                CardSectionHeader(title: "偏好分类")
                                VStack(spacing: 0) {
                                    ForEach(Array(stats.categories.enumerated()), id: \.offset) { _, category in
                                        HStack {
                                            Text(category.title)
                                                .font(.subheadline)
                                            Spacer()
                                            Text(formatDuration(category.readingTime))
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 11)
                                        Divider().padding(.leading, 14)
                                    }
                                }
                                .groupedList()
                            }
                        }
                        if !stats.longest.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                CardSectionHeader(title: "读得最久")
                                VStack(spacing: 0) {
                                    ForEach(Array(stats.longest.enumerated()), id: \.offset) { _, item in
                                        HStack(spacing: 14) {
                                                BookCoverView(
                                                    urlString: item.book?.cover ?? "",
                                                    width: 40)
                                                Text(item.title)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Spacer()
                                                Text(formatDuration(item.readTime))
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        Divider().padding(.leading, 68)
                                    }
                                }
                                .groupedList()
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .navigationTitle("阅读统计")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: mode) { _, _ in
            Task { await load() }
        }
    }

    private func summaryCards(_ stats: ReadStats) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                statCard(title: "阅读时长",
                         value: formatDuration(stats.totalReadTime))
                statCard(title: "阅读天数", value: "\(stats.readDays) 天")
            }
            HStack(spacing: 12) {
                statCard(title: "日均时长",
                         value: formatDuration(stats.dayAverage))
                statCard(title: "排名",
                         value: stats.rankText ?? "—")
            }
        }
    }

    private func statCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .premiumCardStyle()
    }

    private func chartCard<Content: View>(title: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardSectionHeader(title: title)
            content()
        }
        .padding(16)
        .cardStyle()
    }

    private func bucketLabel(_ time: Int) -> String {
        let f = DateFormatter()
        f.dateFormat = mode == "weekly" ? "E" : "M/d"
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(time)))
    }

    private func load() async {
        isLoading = stats == nil
        defer { isLoading = false }
        do {
            stats = try await AgentAPI.shared.readStats(mode: mode)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
