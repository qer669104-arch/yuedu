import SwiftUI
import UIKit
import PDFKit
import UniformTypeIdentifiers

enum ReaderSource: Identifiable {
    case weread(Book)
    case local(LocalBook)

    var id: String {
        switch self {
        case .weread(let book): return "weread-\(book.bookId)"
        case .local(let book): return "local-\(book.id)"
        }
    }
    var title: String {
        switch self {
        case .weread(let book): return book.title
        case .local(let book): return book.title
        }
    }
    var progressKey: String {
        switch self {
        case .weread(let book): return book.bookId
        case .local(let book): return "local:\(book.id)"
        }
    }
}

struct LoadedChapter {
    var blocks: [ChapterBlock]
    var attributed: NSAttributedString
    var ranges: [NSRange]
    var styleKey: String
}

struct ReaderView: View {
    let source: ReaderSource
    let chapters: [Chapter]
    let initialChapterIndex: Int
    var onClose: () -> Void

    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var localBooks: LocalBookStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var chapterIndex: Int = 0
    @State private var pageIndex: Int = 0
    @State private var loaded: [Int: LoadedChapter] = [:]
    @State private var loadingChapters: Set<Int> = []
    @State private var loadError: String?
    @State private var showChrome = false
    @State private var showSettings = false
    @State private var showTOC = false
    @State private var showLogin = false
    @State private var pageTick = 0
    @State private var format: String = "epub"
    @State private var originalBrightness: CGFloat = UIScreen.main.brightness
    @State private var scrubValue: Double = 0
    @State private var isScrubbing = false

    private var palette: ReaderPalette {
        ReaderPalette.palette(for: settings.readerTheme,
                              systemDark: colorScheme == .dark)
    }
    private var styleConfig: ReaderStyleConfig {
        ReaderStyleConfig(fontFamily: settings.readerFontName,
                          fontSize: CGFloat(settings.readerFontSize),
                          lineSpacingMultiple: CGFloat(settings.readerLineSpacing),
                          margin: CGFloat(settings.readerMargin))
    }
    private var currentChapter: Chapter? {
        chapters.indices.contains(chapterIndex) ? chapters[chapterIndex] : nil
    }
    private var currentLoaded: LoadedChapter? { loaded[chapterIndex] }
    private var pageCount: Int { max(1, currentLoaded?.ranges.count ?? 1) }
    private var chapterPercent: Double {
        pageCount <= 1 ? 1 : Double(pageIndex) / Double(pageCount - 1)
    }
    private var bookPercent: Double {
        guard !chapters.isEmpty else { return 0 }
        return (Double(chapterIndex) + chapterPercent) / Double(chapters.count)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                palette.background.ignoresSafeArea()
                content(size: geo.size)
                if showChrome {
                    chrome(size: geo.size)
                        .transition(.opacity)
                } else {
                    footerOverlay
                }
            }
            .animation(Motion.elegant, value: showChrome)
            .onAppear {
                chapterIndex = min(max(0, initialChapterIndex),
                                   max(0, chapters.count - 1))
                restoreLocalPage()
                applyBrightness()
                UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
                Task { await loadChapter(chapterIndex, size: geo.size) }
            }
            .onDisappear {
                saveProgress(report: true)
                UIApplication.shared.isIdleTimerDisabled = false
                if settings.readerBrightness >= 0 {
                    UIScreen.main.brightness = originalBrightness
                }
            }
            .onChange(of: settings.readerFontSize) { _, _ in repaginate(size: geo.size) }
            .onChange(of: settings.readerLineSpacing) { _, _ in repaginate(size: geo.size) }
            .onChange(of: settings.readerMargin) { _, _ in repaginate(size: geo.size) }
            .onChange(of: settings.readerFontName) { _, _ in repaginate(size: geo.size) }
            .onChange(of: settings.readerThemeRaw) { _, _ in repaginate(size: geo.size) }
            .onChange(of: settings.keepAwake) { _, value in
                UIApplication.shared.isIdleTimerDisabled = value
            }
            .onChange(of: settings.readerBrightness) { _, _ in applyBrightness() }
        }
        .statusBarHidden(!showChrome)
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet()
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showTOC) {
            tocSheet
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showLogin) {
            QRLoginView()
        }
        .haptic(.selection, trigger: pageTick)
    }

    // MARK: Content

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        if let loadError, currentLoaded == nil {
            VStack(spacing: 16) {
                StateView(systemImage: "exclamationmark.triangle",
                          title: "这一章没打开", message: loadError)
                HStack(spacing: 12) {
                    Button("重试") {
                        self.loadError = nil
                        Task { await loadChapter(chapterIndex, size: size, force: true) }
                    }
                    .prominentActionButtonStyle()
                    if loadError.contains("扫码") || loadError.contains("过期") {
                        Button("扫码登录") { showLogin = true }
                            .buttonStyle(.bordered)
                    }
                    Button("关闭") { onClose() }
                        .buttonStyle(.bordered)
                }
            }
        } else if currentLoaded == nil {
            VStack(spacing: 14) {
                ProgressView()
                Text("正在打开\(currentChapter?.title ?? "章节")…")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch settings.pageTurnMode {
            case .curl, .slide:
                PageCurlReader(
                    mode: settings.pageTurnMode,
                    chapterIndex: chapterIndex,
                    pageIndex: pageIndex,
                    loaded: loaded,
                    chapterCount: chapters.count,
                    palette: palette,
                    margin: styleConfig.margin,
                    onPageChange: { newChapter, newPage in
                        handlePageChange(chapter: newChapter, page: newPage, size: size)
                    },
                    onNeedChapter: { index in
                        Task { await loadChapter(index, size: size) }
                    },
                    onCenterTap: { showChrome.toggle() }
                )
                .ignoresSafeArea()
            case .scroll:
                scrollContent(size: size)
            case .none:
                noneContent(size: size)
            }
        }
    }

    private func scrollContent(size: CGSize) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let chapter = currentChapter {
                    Text(chapter.title)
                        .font(.system(size: settings.readerFontSize * 1.35,
                                      weight: .bold))
                        .foregroundStyle(palette.text)
                        .padding(.bottom, 20)
                }
                if let loadedChapter = currentLoaded {
                    ForEach(loadedChapter.blocks) { block in
                        blockView(block, width: size.width - styleConfig.margin * 2)
                    }
                }
                HStack {
                    Button("上一章") { goChapter(chapterIndex - 1, size: size) }
                        .disabled(chapterIndex <= 0)
                    Spacer()
                    Button("下一章") { goChapter(chapterIndex + 1, size: size) }
                        .disabled(chapterIndex >= chapters.count - 1)
                }
                .font(.subheadline.weight(.medium))
                .padding(.vertical, 28)
            }
            .padding(.horizontal, styleConfig.margin)
            .padding(.top, 54)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .onTapGesture { location in
            if location.x > size.width * 0.3, location.x < size.width * 0.7 {
                showChrome.toggle()
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: ChapterBlock, width: CGFloat) -> some View {
        let font = Font.custom(settings.readerFontName.isEmpty
                               ? "PingFang SC" : settings.readerFontName,
                               size: settings.readerFontSize)
        switch block {
        case .heading(let text):
            Text(text)
                .font(.system(size: settings.readerFontSize * 1.15, weight: .bold))
                .foregroundStyle(palette.text)
                .padding(.vertical, 8)
        case .paragraph(let text):
            Text("　　" + text)
                .font(font)
                .lineSpacing(settings.readerFontSize
                             * (settings.readerLineSpacing - 1) * 0.9)
                .foregroundStyle(palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, settings.readerFontSize * 0.55)
        case .quote(let text):
            Text("　　" + text)
                .font(font)
                .foregroundStyle(palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, settings.readerFontSize * 0.55)
        case .image(let url):
            RemoteImage(url: url, maxPixel: 1200)
                .frame(width: width)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.vertical, 10)
        case .divider:
            Text("· · ·")
                .foregroundStyle(palette.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
    }

    private func noneContent(size: CGSize) -> some View {
        ZStack {
            if let loadedChapter = currentLoaded,
               loadedChapter.ranges.indices.contains(pageIndex) {
                PageContentView(attributed: loadedChapter.attributed,
                                range: loadedChapter.ranges[pageIndex],
                                background: palette.background)
                    .padding(.horizontal, styleConfig.margin)
                    .padding(.top, 48)
                    .padding(.bottom, 36)
            }
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { turnPage(-1, size: size) }
                Color.clear.contentShape(Rectangle())
                    .frame(width: size.width * 0.4)
                    .onTapGesture { showChrome.toggle() }
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { turnPage(1, size: size) }
            }
        }
    }

    private var footerOverlay: some View {
        VStack {
            HStack {
                Text(currentChapter?.title ?? "")
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, styleConfig.margin)
            .padding(.top, 12)
            Spacer()
            HStack {
                Text("\(Int(bookPercent * 100))%")
                Spacer()
                Text(timeText)
            }
            .font(.caption2)
            .foregroundStyle(palette.secondary)
            .padding(.horizontal, styleConfig.margin)
            .padding(.bottom, 10)
        }
        .allowsHitTesting(false)
    }

    private var timeText: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date())
    }

    // MARK: Chrome (WeRead-style top/bottom bars)

    private func chrome(size: CGSize) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    onClose()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .liquidGlass(in: Circle(), interactive: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(currentChapter?.title ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .liquidGlass(in: Circle(), interactive: true)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .background(.ultraThinMaterial)

            Spacer()

            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    Button("上一章") { goChapter(chapterIndex - 1, size: size) }
                        .disabled(chapterIndex <= 0)
                    Slider(value: Binding(
                        get: { isScrubbing ? scrubValue : chapterPercent },
                        set: { scrubValue = $0 }),
                        in: 0...1,
                        onEditingChanged: { editing in
                            isScrubbing = editing
                            if !editing {
                                let target = Int((scrubValue
                                    * Double(max(0, pageCount - 1))).rounded())
                                pageIndex = min(max(0, target), pageCount - 1)
                                pageTick += 1
                                saveProgress(report: false)
                            }
                        })
                    Button("下一章") { goChapter(chapterIndex + 1, size: size) }
                        .disabled(chapterIndex >= chapters.count - 1)
                }
                .font(.caption.weight(.medium))

                HStack(spacing: 8) {
                    chromeButton("目录", systemImage: "list.bullet") {
                        showTOC = true
                    }
                    chromeButton("进度", systemImage: "chart.bar") {
                        showSettings = true
                    }
                    chromeButton("亮度", systemImage: "sun.max") {
                        showSettings = true
                    }
                    chromeButton("设置", systemImage: "textformat.size") {
                        showSettings = true
                    }
                    chromeButton(palette.isDark ? "日间" : "夜间",
                                 systemImage: palette.isDark ? "sun.min" : "moon") {
                        settings.readerTheme = palette.isDark ? .paper : .night
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 18)
            .background(.ultraThinMaterial)
        }
        .foregroundStyle(palette.isDark ? Color.white : Color.primary)
    }

    private func chromeButton(_ title: String, systemImage: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.body)
                Text(title)
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.springyCard)
    }

    private var tocSheet: some View {
        NavigationStack {
            List {
                ForEach(Array(chapters.enumerated()), id: \.element.id) { index, chapter in
                    Button {
                        showTOC = false
                        chapterIndex = index
                        pageIndex = 0
                        loadError = nil
                        Task {
                            await loadChapter(index,
                                              size: UIScreen.main.bounds.size)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Text(chapter.title)
                                .font(.subheadline)
                                .foregroundStyle(index == chapterIndex
                                                 ? theme.accent : Color.primary)
                                .fontWeight(index == chapterIndex ? .semibold : .regular)
                                .lineLimit(1)
                                .padding(.leading, CGFloat(max(0, chapter.level - 1)) * 16)
                            Spacer()
                            if chapter.isLocked {
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            if index == chapterIndex {
                                Image(systemName: "book.pages.fill")
                                    .font(.caption)
                                    .foregroundStyle(theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: Loading / pagination

    private func pageSize(for size: CGSize) -> CGSize {
        CGSize(width: max(50, size.width - styleConfig.margin * 2),
               height: max(50, size.height - 48 - 36))
    }

    private func styleKey(size: CGSize) -> String {
        "\(styleConfig.fontFamily)|\(styleConfig.fontSize)|"
            + "\(styleConfig.lineSpacingMultiple)|\(styleConfig.margin)|"
            + "\(Int(size.width))x\(Int(size.height))|\(palette.isDark)"
    }

    private func loadChapter(_ index: Int, size: CGSize, force: Bool = false) async {
        guard chapters.indices.contains(index) else { return }
        if !force, loaded[index]?.styleKey == styleKey(size: size) { return }
        if loadingChapters.contains(index) { return }
        loadingChapters.insert(index)
        defer { loadingChapters.remove(index) }
        do {
            let blocks = try await fetchBlocks(chapter: chapters[index])
            let attributed = Paginator.attributedString(
                blocks: blocks, chapterTitle: chapters[index].title,
                style: styleConfig, palette: palette,
                pageWidth: pageSize(for: size).width)
            let ranges = Paginator.paginate(attributed, pageSize: pageSize(for: size))
            loaded[index] = LoadedChapter(blocks: blocks, attributed: attributed,
                                          ranges: ranges, styleKey: styleKey(size: size))
            if index == chapterIndex {
                loadError = nil
                pageIndex = min(pageIndex, max(0, ranges.count - 1))
                // Preload neighbours for seamless page curl.
                Task { await loadChapter(index + 1, size: size) }
                Task { await loadChapter(index - 1, size: size) }
            }
        } catch {
            if index == chapterIndex {
                loadError = error.localizedDescription
            }
        }
    }

    private func fetchBlocks(chapter: Chapter) async throws -> [ChapterBlock] {
        switch source {
        case .local(let localBook):
            let index = chapters.firstIndex { $0.chapterUid == chapter.chapterUid } ?? 0
            return localBooks.chapterBlocks(book: localBook, chapterIndex: index)
        case .weread(let book):
            if chapter.isLocked { throw DuYueError.lockedChapter }
            return try await WebAPI.shared.withCookie { cookie in
                if format == "epub", loaded.isEmpty {
                    format = (try? await WebAPI.shared.bookFormat(
                        bookId: book.bookId, cookie: cookie)) ?? "epub"
                }
                let html = try await WebAPI.shared.chapterHTML(
                    bookId: book.bookId, chapterUid: chapter.chapterUid,
                    format: format, cookie: cookie)
                if format == "txt" {
                    return ChapterParser.parsePlainText(html)
                }
                return ChapterParser.parse(html: html, bookId: book.bookId)
            }
        }
    }

    private func repaginate(size: CGSize) {
        let fraction = chapterPercent
        let snapshot = loaded
        loaded = [:]
        for (index, chapter) in snapshot {
            let attributed = Paginator.attributedString(
                blocks: chapter.blocks, chapterTitle: chapters[index].title,
                style: styleConfig, palette: palette,
                pageWidth: pageSize(for: size).width)
            let ranges = Paginator.paginate(attributed, pageSize: pageSize(for: size))
            loaded[index] = LoadedChapter(blocks: chapter.blocks,
                                          attributed: attributed, ranges: ranges,
                                          styleKey: styleKey(size: size))
        }
        if let current = loaded[chapterIndex] {
            pageIndex = min(max(0, Int(fraction * Double(max(0, current.ranges.count - 1)))),
                            max(0, current.ranges.count - 1))
        }
    }

    // MARK: Navigation

    private func handlePageChange(chapter: Int, page: Int, size: CGSize) {
        let changedChapter = chapter != chapterIndex
        chapterIndex = chapter
        pageIndex = page
        pageTick += 1
        saveProgress(report: changedChapter)
        Task { await loadChapter(chapter + 1, size: size) }
        Task { await loadChapter(chapter - 1, size: size) }
    }

    private func turnPage(_ delta: Int, size: CGSize) {
        let target = pageIndex + delta
        if target >= 0, target < pageCount {
            pageIndex = target
            pageTick += 1
            saveProgress(report: false)
        } else if delta > 0 {
            goChapter(chapterIndex + 1, size: size)
        } else {
            goChapter(chapterIndex - 1, size: size, lastPage: true)
        }
    }

    private func goChapter(_ index: Int, size: CGSize, lastPage: Bool = false) {
        guard chapters.indices.contains(index) else { return }
        chapterIndex = index
        pageIndex = 0
        loadError = nil
        pageTick += 1
        Task {
            await loadChapter(index, size: size)
            if lastPage, let chapter = loaded[index] {
                pageIndex = max(0, chapter.ranges.count - 1)
            }
            saveProgress(report: true)
        }
    }

    private func restoreLocalPage() {
        if let entry = LocalProgress.entry(bookId: source.progressKey),
           entry.chapterIdx == chapterIndex {
            pageIndex = entry.page
        }
    }

    private func saveProgress(report: Bool) {
        guard let chapter = currentChapter else { return }
        LocalProgress.save(bookId: source.progressKey, entry: .init(
            chapterUid: chapter.chapterUid, chapterIdx: chapterIndex,
            page: pageIndex, percent: bookPercent,
            updatedAt: Date().timeIntervalSince1970))
        if report, case .weread(let book) = source,
           let cookie = session.cookie, !cookie.isEmpty {
            let percent = Int(bookPercent * 100)
            let uid = chapter.chapterUid
            let fmt = format
            Task {
                await WebAPI.shared.reportProgress(
                    bookId: book.bookId, chapterUid: uid, percent: percent,
                    chapterOffset: pageIndex * 800, format: fmt, cookie: cookie)
            }
        }
    }

    private func applyBrightness() {
        if settings.readerBrightness >= 0 {
            UIScreen.main.brightness = CGFloat(settings.readerBrightness)
        }
    }
}

// MARK: - Page curl / slide container

struct PageID: Hashable {
    var chapter: Int
    var page: Int
}

struct PageCurlReader: UIViewControllerRepresentable {
    let mode: PageTurnMode
    let chapterIndex: Int
    let pageIndex: Int
    let loaded: [Int: LoadedChapter]
    let chapterCount: Int
    let palette: ReaderPalette
    let margin: CGFloat
    var onPageChange: (Int, Int) -> Void
    var onNeedChapter: (Int) -> Void
    var onCenterTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let style: UIPageViewController.TransitionStyle =
            mode == .curl ? .pageCurl : .scroll
        let controller = UIPageViewController(
            transitionStyle: style,
            navigationOrientation: .horizontal,
            options: mode == .curl
                ? [.spineLocation: UIPageViewController.SpineLocation.min.rawValue]
                : nil)
        controller.isDoubleSided = mode == .curl
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.view.backgroundColor = UIColor(palette.background)
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        controller.view.addGestureRecognizer(tap)
        context.coordinator.controller = controller
        if let page = context.coordinator.makePage(
            PageID(chapter: chapterIndex, page: pageIndex)) {
            controller.setViewControllers([page], direction: .forward, animated: false)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        controller.view.backgroundColor = UIColor(palette.background)
        // Sync when state changed externally (TOC jump, scrubber, repaginate).
        let current = context.coordinator.currentID
        let target = PageID(chapter: chapterIndex, page: pageIndex)
        if current != target,
           let page = context.coordinator.makePage(target) {
            let isForward = target.chapter > (current?.chapter ?? 0)
                || (target.chapter == (current?.chapter ?? 0)
                    && target.page >= (current?.page ?? 0))
            let direction: UIPageViewController.NavigationDirection =
                isForward ? .forward : .reverse
            controller.setViewControllers([page], direction: direction, animated: false)
            context.coordinator.currentID = target
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource,
                             UIPageViewControllerDelegate {
        var parent: PageCurlReader
        weak var controller: UIPageViewController?
        var currentID: PageID?

        init(_ parent: PageCurlReader) {
            self.parent = parent
            currentID = PageID(chapter: parent.chapterIndex, page: parent.pageIndex)
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let location = gesture.location(in: view)
            if location.x > view.bounds.width * 0.3,
               location.x < view.bounds.width * 0.7,
               location.y > view.bounds.height * 0.25,
               location.y < view.bounds.height * 0.75 {
                parent.onCenterTap()
            }
        }

        func makePage(_ id: PageID) -> UIViewController? {
            guard let chapter = parent.loaded[id.chapter],
                  chapter.ranges.indices.contains(id.page) else {
                parent.onNeedChapter(id.chapter)
                return nil
            }
            let hosting = UIHostingController(rootView: PageHostView(
                attributed: chapter.attributed,
                range: chapter.ranges[id.page],
                palette: parent.palette,
                margin: parent.margin))
            hosting.view.backgroundColor = UIColor(parent.palette.background)
            hosting.pageID = id
            return hosting
        }

        private func id(of viewController: UIViewController) -> PageID? {
            (viewController as? UIHostingController<PageHostView>)?.pageID
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerBefore viewController: UIViewController)
            -> UIViewController? {
            guard let current = id(of: viewController) else { return nil }
            if current.page > 0 {
                return makePage(PageID(chapter: current.chapter,
                                       page: current.page - 1))
            }
            let prevChapter = current.chapter - 1
            guard prevChapter >= 0 else { return nil }
            guard let chapter = parent.loaded[prevChapter] else {
                parent.onNeedChapter(prevChapter)
                return nil
            }
            return makePage(PageID(chapter: prevChapter,
                                   page: max(0, chapter.ranges.count - 1)))
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerAfter viewController: UIViewController)
            -> UIViewController? {
            guard let current = id(of: viewController) else { return nil }
            if let chapter = parent.loaded[current.chapter],
               current.page < chapter.ranges.count - 1 {
                return makePage(PageID(chapter: current.chapter,
                                       page: current.page + 1))
            }
            let nextChapter = current.chapter + 1
            guard nextChapter < parent.chapterCount else { return nil }
            guard parent.loaded[nextChapter] != nil else {
                parent.onNeedChapter(nextChapter)
                return nil
            }
            return makePage(PageID(chapter: nextChapter, page: 0))
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController],
                                transitionCompleted completed: Bool) {
            guard completed,
                  let current = pageViewController.viewControllers?.first,
                  let pageID = id(of: current) else { return }
            currentID = pageID
            parent.onPageChange(pageID.chapter, pageID.page)
        }
    }
}

struct PageHostView: View {
    let attributed: NSAttributedString
    let range: NSRange
    let palette: ReaderPalette
    let margin: CGFloat

    var body: some View {
        PageContentView(attributed: attributed, range: range,
                        background: palette.background)
            .padding(.horizontal, margin)
            .padding(.top, 48)
            .padding(.bottom, 36)
            .background(palette.background)
    }
}

private var pageIDKey: UInt8 = 0
extension UIHostingController where Content == PageHostView {
    var pageID: PageID? {
        get { objc_getAssociatedObject(self, &pageIDKey) as? PageID }
        set { objc_setAssociatedObject(self, &pageIDKey, newValue,
                                       .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

// MARK: - Reader settings sheet

struct ReaderSettingsSheet: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var fonts: FontStore
    @State private var tick = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("字号与排版") {
                    HStack {
                        Text("字号")
                        Slider(value: $settings.readerFontSize, in: 14...30, step: 1)
                        Text("\(Int(settings.readerFontSize))")
                            .monospacedDigit()
                            .frame(width: 28)
                    }
                    HStack {
                        Text("行距")
                        Slider(value: $settings.readerLineSpacing, in: 1.2...2.2, step: 0.05)
                        Text(String(format: "%.2f", settings.readerLineSpacing))
                            .monospacedDigit()
                            .frame(width: 36)
                    }
                    HStack {
                        Text("页边距")
                        Slider(value: $settings.readerMargin, in: 12...44, step: 2)
                        Text("\(Int(settings.readerMargin))")
                            .monospacedDigit()
                            .frame(width: 28)
                    }
                    NavigationLink {
                        FontPickerView()
                    } label: {
                        HStack {
                            Text("字体")
                            Spacer()
                            Text(currentFontName)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("主题") {
                    HStack(spacing: 14) {
                        ForEach(ReaderThemeOption.allCases, id: \.self) { option in
                            Button {
                                settings.readerTheme = option
                                tick += 1
                            } label: {
                                VStack(spacing: 6) {
                                    Circle()
                                        .fill(ReaderPalette.palette(
                                            for: option, systemDark: false).background)
                                        .frame(width: 40, height: 40)
                                        .overlay(
                                            Circle().strokeBorder(
                                                settings.readerTheme == option
                                                    ? theme.accent : Color.primary.opacity(0.12),
                                                lineWidth: settings.readerTheme == option ? 2.5 : 1))
                                    Text(option.label)
                                        .font(.caption2)
                                        .foregroundStyle(.primary)
                                }
                            }
                            .buttonStyle(.springyCard)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("翻页方式") {
                    Picker("翻页方式", selection: $settings.pageTurnRaw) {
                        ForEach(PageTurnMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("亮度与屏幕") {
                    HStack {
                        Image(systemName: "sun.min")
                        Slider(value: Binding(
                            get: { settings.readerBrightness < 0
                                ? Double(UIScreen.main.brightness)
                                : settings.readerBrightness },
                            set: { settings.readerBrightness = $0 }),
                            in: 0.05...1)
                        Image(systemName: "sun.max")
                    }
                    Toggle("保持屏幕常亮", isOn: $settings.keepAwake)
                }
            }
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .haptic(.selection, trigger: tick)
        }
    }

    private var currentFontName: String {
        if settings.readerFontName.isEmpty { return "系统默认" }
        if let builtin = FontStore.builtinFonts
            .first(where: { $0.family == settings.readerFontName }) {
            return builtin.name
        }
        return settings.readerFontName
    }
}

struct FontPickerView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var fonts: FontStore
    @State private var showImporter = false
    @State private var importError: String?
    @State private var tick = 0

    var body: some View {
        List {
            Section("系统字体") {
                ForEach(FontStore.builtinFonts, id: \.family) { font in
                    fontRow(name: font.name, family: font.family)
                }
            }
            Section("导入的字体") {
                if fonts.importedFonts.isEmpty {
                    Text("还没有导入字体，点右上角导入 TTF / OTF 文件")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(fonts.importedFonts) { font in
                    fontRow(name: font.familyName, family: font.familyName)
                }
                .onDelete { offsets in
                    for offset in offsets {
                        fonts.delete(fonts.importedFonts[offset])
                    }
                }
            }
        }
        .navigationTitle("字体")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                showImporter = true
            } label: {
                Image(systemName: "plus")
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.font],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                for url in urls {
                    do {
                        let imported = try fonts.importFont(from: url)
                        settings.readerFontName = imported.familyName
                    } catch {
                        importError = error.localizedDescription
                    }
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .alert("导入失败", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .haptic(.selection, trigger: tick)
    }

    private func fontRow(name: String, family: String) -> some View {
        Button {
            settings.readerFontName = family
            tick += 1
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .foregroundStyle(.primary)
                    Text("春江潮水连海平，海上明月共潮生")
                        .font(family.isEmpty ? .body
                              : .custom(family, size: 15))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if settings.readerFontName == family {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .fontWeight(.semibold)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - PDF reader

struct PDFReaderView: View {
    let book: LocalBook
    var onClose: () -> Void
    @EnvironmentObject private var localBooks: LocalBookStore
    @State private var page = 0
    @State private var pageCount = 0

    var body: some View {
        ZStack(alignment: .top) {
            PDFKitView(url: localBooks.fileURL(for: book),
                       page: $page, pageCount: $pageCount)
                .ignoresSafeArea()
            HStack {
                Button {
                    onClose()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .liquidGlass(in: Circle(), interactive: true)
                Spacer()
                Text(pageCount > 0 ? "\(page + 1) / \(pageCount)" : "")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlassCapsule()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .onAppear {
            if let entry = LocalProgress.entry(bookId: "local:\(book.id)") {
                page = entry.page
            }
        }
        .onChange(of: page) { _, newPage in
            LocalProgress.save(bookId: "local:\(book.id)", entry: .init(
                chapterUid: 0, chapterIdx: 0, page: newPage,
                percent: pageCount > 0 ? Double(newPage) / Double(pageCount) : 0,
                updatedAt: Date().timeIntervalSince1970))
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let url: URL
    @Binding var page: Int
    @Binding var pageCount: Int

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePage
        view.displayDirection = .horizontal
        view.usePageViewController(true)
        if let document = PDFDocument(url: url) {
            view.document = document
            DispatchQueue.main.async {
                pageCount = document.pageCount
                if page > 0, let target = document.page(at: page) {
                    view.go(to: target)
                }
            }
        }
        NotificationCenter.default.addObserver(
            context.coordinator, selector: #selector(Coordinator.pageChanged(_:)),
            name: .PDFViewPageChanged, object: view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: PDFKitView
        init(_ parent: PDFKitView) { self.parent = parent }

        @objc func pageChanged(_ notification: Notification) {
            guard let view = notification.object as? PDFView,
                  let document = view.document,
                  let current = view.currentPage else { return }
            let index = document.index(for: current)
            if parent.page != index {
                parent.page = index
            }
        }
    }
}
