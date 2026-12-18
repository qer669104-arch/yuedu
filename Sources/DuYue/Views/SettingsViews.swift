import SwiftUI
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var localBooks: LocalBookStore
    @State private var showLogin = false
    @State private var showLocalImporter = false
    @State private var showOfficialImporter = false
    @State private var message: String?
    @State private var tick = 0

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackgroundView()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        Text("设置")
                            .font(.system(size: 40, weight: .bold))
                        accountCard
                        entriesCard
                        importCard
                        appearanceCard
                        readerCard
                        aboutCard
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 110)
                }
                .scrollIndicators(.hidden)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
        }
        .sheet(isPresented: $showLogin) {
            QRLoginView()
        }
        .fileImporter(isPresented: $showLocalImporter,
                      allowedContentTypes: localTypes,
                      allowsMultipleSelection: true) { result in
            handleLocalImport(result)
        }
        .fileImporter(isPresented: $showOfficialImporter,
                      allowedContentTypes: officialTypes,
                      allowsMultipleSelection: false) { result in
            handleOfficialImport(result)
        }
        .alert("读阅", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .haptic(.selection, trigger: tick)
    }

    private var localTypes: [UTType] {
        var types: [UTType] = [.plainText, .pdf]
        if let epub = UTType(filenameExtension: "epub") { types.append(epub) }
        if let txt = UTType(filenameExtension: "txt") { types.append(txt) }
        return types
    }

    private var officialTypes: [UTType] {
        var types: [UTType] = [.html]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        if let markdown = UTType(filenameExtension: "markdown") { types.append(markdown) }
        return types
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardSectionHeader(title: "微信读书账号")
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    if !session.profileAvatar.isEmpty {
                        RemoteImage(urlString: session.profileAvatar, maxPixel: 120)
                            .frame(width: 48, height: 48)
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.profileName.isEmpty
                             ? "还没同步账号" : session.profileName)
                            .font(.headline)
                        Text(accountStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                Divider().padding(.leading, 14)
                NavigationLink {
                    APIKeyView()
                } label: {
                    settingRow(title: "API Key",
                               detail: session.hasAPIKey ? "已保存" : "未设置",
                               systemImage: "key.fill")
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 14)
                Button {
                    showLogin = true
                } label: {
                    settingRow(title: "扫码登录正文通道",
                               detail: session.hasCookie
                                   ? (session.cookieLikelyExpired ? "可能已过期" : "已登录")
                                   : "未登录",
                               systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(.plain)
            }
            .groupedList()
            Text("API Key 用来同步书架、笔记、统计（官方通道）；扫码登录用来在读阅里看正文（网页版通道，约 3 天过期，过期重新扫码即可）。两者都只保存在本机钥匙串。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
        }
    }

    private var accountStatus: String {
        var parts: [String] = []
        parts.append(session.hasAPIKey ? "官方通道已连接" : "官方通道未连接")
        parts.append(session.hasCookie ? "正文通道已登录" : "正文通道未登录")
        return parts.joined(separator: " · ")
    }

    private var entriesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardSectionHeader(title: "我的阅读")
            VStack(spacing: 0) {
                NavigationLink { StatsView() } label: {
                    settingRow(title: "阅读统计", detail: "",
                               systemImage: "chart.bar.fill")
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 14)
                NavigationLink { NotesView() } label: {
                    settingRow(title: "我的笔记", detail: "",
                               systemImage: "note.text")
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 14)
                NavigationLink { DiscoverView() } label: {
                    settingRow(title: "推荐与朋友在读", detail: "",
                               systemImage: "sparkles")
                }
                .buttonStyle(.plain)
            }
            .groupedList()
        }
    }

    private var importCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardSectionHeader(title: "导入书籍")
            VStack(spacing: 0) {
                Button { showLocalImporter = true } label: {
                    settingRow(title: "导入到读阅书架",
                               detail: "TXT / EPUB / PDF",
                               systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 14)
                Button { showOfficialImporter = true } label: {
                    settingRow(title: "导入到微信读书书架",
                               detail: "HTML / Markdown",
                               systemImage: "arrow.up.doc")
                }
                .buttonStyle(.plain)
            }
            .groupedList()
        }
    }

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardSectionHeader(title: "外观")
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("主题色")
                        .font(.subheadline.weight(.medium))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(ThemeStore.presets, id: \.hex) { preset in
                                Button {
                                    theme.setAccent(hex: preset.hex)
                                    tick += 1
                                } label: {
                                    VStack(spacing: 5) {
                                        Circle()
                                            .fill(preset.color)
                                            .frame(width: 38, height: 38)
                                            .overlay(
                                                Circle().strokeBorder(
                                                    theme.themeColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                                                        ? Color.primary.opacity(0.6)
                                                        : Color.clear,
                                                    lineWidth: 2))
                                        Text(preset.name)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.springyCard)
                            }
                            ColorPicker("", selection: Binding(
                                get: { theme.accent },
                                set: { color in
                                    theme.setAccent(hex: color.hexString)
                                }))
                                .labelsHidden()
                                .frame(width: 38, height: 38)
                        }
                        .padding(.horizontal, 2)
                    }
                }
                Divider()
                HStack {
                    Text("外观模式")
                    Spacer()
                    Picker("外观模式", selection: $settings.appearanceOption) {
                        ForEach(AppearanceOption.allCases, id: \.self) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
                HStack {
                    Text("背景风格")
                    Spacer()
                    Picker("背景风格", selection: $settings.backgroundStyle) {
                        ForEach(BackgroundStyleOption.allCases, id: \.self) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 230)
                }
                Toggle("震动反馈", isOn: $settings.hapticsEnabled)
            }
            .padding(16)
            .cardStyle()
        }
    }

    private var readerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardSectionHeader(title: "阅读")
            VStack(spacing: 0) {
                NavigationLink { ReaderSettingsSheet() } label: {
                    settingRow(title: "阅读设置",
                               detail: "\(Int(settings.readerFontSize)) 号字 · \(settings.pageTurnMode.label)",
                               systemImage: "textformat.size")
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 14)
                NavigationLink { FontPickerView() } label: {
                    settingRow(title: "字体",
                               detail: settings.readerFontName.isEmpty
                                   ? "系统默认" : settings.readerFontName,
                               systemImage: "character")
                }
                .buttonStyle(.plain)
            }
            .groupedList()
        }
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardSectionHeader(title: "关于读阅")
            VStack(alignment: .leading, spacing: 8) {
                Text("读阅是个人自用的微信读书第三方客户端。书架、笔记、统计走腾讯官方 Agent API；正文走微信读书网页版通道，只能读你账号本来就有权读的章节，付费未购章节保持锁定。")
                Text("网页版通道不是官方开放接口，协议变动时正文可能暂时打不开；请低频自用，不要批量抓取。登录凭据只存在本机钥匙串，不会上传到任何服务器。")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineSpacing(4)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
    }

    private func settingRow(title: String, detail: String,
                            systemImage: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.body)
                .foregroundStyle(theme.accent)
                .frame(width: 26)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            Spacer()
            if !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private func handleLocalImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var imported: [String] = []
            var failures: [String] = []
            for url in urls {
                do {
                    imported.append(try localBooks.importBook(from: url).title)
                } catch {
                    failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                }
            }
            var text = ""
            if !imported.isEmpty {
                text += "已导入到读阅书架：\(imported.joined(separator: "、"))"
            }
            if !failures.isEmpty {
                text += (text.isEmpty ? "" : "\n") + failures.joined(separator: "\n")
            }
            message = text.isEmpty ? nil : text
        case .failure(let error):
            message = error.localizedDescription
        }
    }

    private func handleOfficialImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            Task {
                do {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer {
                        if accessing { url.stopAccessingSecurityScopedResource() }
                    }
                    let content = try String(contentsOf: url, encoding: .utf8)
                    let status = try await AgentAPI.shared.importFile(
                        content: content, fileName: url.lastPathComponent)
                    message = status
                } catch {
                    message = error.localizedDescription
                }
            }
        case .failure(let error):
            message = error.localizedDescription
        }
    }
}

// MARK: - API Key

struct APIKeyView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var keyText = ""
    @State private var isValidating = false
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        Form {
            Section {
                Text("打开 weread.qq.com/r/weread-skills，登录后在「快速配置」里复制以 wrk- 开头的 API Key，粘贴到这里。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                TextField("wrk-...", text: $keyText, axis: .vertical)
                    .font(.system(.subheadline, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } header: {
                Text("微信读书 API Key")
            }
            Section {
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Text(session.hasAPIKey ? "更新并验证" : "保存并验证")
                        if isValidating { ProgressView() }
                    }
                }
                .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty
                          || isValidating)
                if session.hasAPIKey {
                    Button("清除 API Key", role: .destructive) {
                        session.clearAPIKey()
                        message = "已清除"
                        isError = false
                    }
                }
            }
            if let message {
                Section {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(isError ? Color.red : Color.green)
                }
            }
        }
        .navigationTitle("API Key")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if keyText.isEmpty { keyText = session.apiKey ?? "" }
        }
    }

    private func save() async {
        let key = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        isValidating = true
        defer { isValidating = false }
        session.apiKey = key
        do {
            let profile = try await AgentAPI.shared.profile()
            session.profileName = profile.name
            session.profileAvatar = profile.avatar
            message = "验证成功，已连接 \(profile.name) 的账号"
            isError = false
        } catch {
            message = "保存了，但验证没通过：\(error.localizedDescription)"
            isError = true
        }
    }
}

// MARK: - QR login

struct QRLoginView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var qrImage: UIImage?
    @State private var status = "正在生成二维码…"
    @State private var isError = false
    @State private var pasteText = ""
    @State private var showPaste = false
    @State private var successTick = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Text("用微信或微信读书扫码")
                        .font(.title3.weight(.bold))
                    Text("扫码后在手机上确认登录，读阅就能打开正文了。二维码过期会自动刷新。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                    if let qrImage {
                        Image(uiImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 230, height: 230)
                            .padding(16)
                            .background(Color.white,
                                        in: RoundedRectangle(cornerRadius: 20,
                                                             style: .continuous))
                            .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
                    } else {
                        ProgressView()
                            .frame(width: 230, height: 230)
                    }
                    Text(status)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isError ? Color.red : Color.secondary)
                        .multilineTextAlignment(.center)

                    Button(showPaste ? "收起手动粘贴" : "扫不了？手动粘贴 Cookie") {
                        withAnimation(Motion.elegant) { showPaste.toggle() }
                    }
                    .font(.subheadline)
                    if showPaste {
                        VStack(spacing: 10) {
                            Text("在电脑浏览器登录 weread.qq.com 后，从开发者工具复制 wr_vid、wr_skey、wr_rt 三个 Cookie，粘贴到这里。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                            TextField("wr_vid=...; wr_skey=...; wr_rt=...",
                                      text: $pasteText, axis: .vertical)
                                .font(.system(.caption, design: .monospaced))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .padding(10)
                                .background(Color.primary.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 10))
                            Button("保存 Cookie") { savePasted() }
                                .prominentActionButtonStyle()
                                .disabled(pasteText.isEmpty)
                        }
                    }
                }
                .padding(24)
            }
            .navigationTitle("扫码登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task { await loginLoop() }
        .haptic(.success, trigger: successTick)
    }

    private func loginLoop() async {
        while !Task.isCancelled {
            do {
                status = "正在生成二维码…"
                isError = false
                let loginSession = try await WebAPI.shared.beginQRLogin()
                let uid = loginSession.uid
                qrImage = Self.qrCode(
                    for: loginSession.confirmURL)
                status = "等待扫码…"
                let deadline = Date().addingTimeInterval(5 * 60)
                while !Task.isCancelled, Date() < deadline {
                    if let cookie = try await WebAPI.shared.pollQRLogin(uid: uid) {
                        session.setCookie(cookie)
                        successTick += 1
                        status = "登录成功，可以开始阅读了"
                        try? await Task.sleep(nanoseconds: 900_000_000)
                        dismiss()
                        return
                    }
                    // nil = long-poll timed out unscanned; keep polling
                    // the same QR until it truly expires (~5 min).
                }
            } catch {
                if Task.isCancelled { return }
                status = error.localizedDescription
                isError = true
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func savePasted() {
        let text = pasteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains("wr_vid="), text.contains("wr_skey=") else {
            status = "Cookie 里至少要有 wr_vid 和 wr_skey"
            isError = true
            return
        }
        session.setCookie(text)
        successTick += 1
        status = "已保存"
        dismiss()
    }

    static func qrCode(for string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
