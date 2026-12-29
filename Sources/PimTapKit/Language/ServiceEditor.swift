import SwiftUI

// Use the property wrapper on command-line SDKs that omit the SwiftUI macro plugin.
private typealias EditorState<Value> = SwiftUI.State<Value>

enum ServiceSection: String, CaseIterable {
    case models, translation, chat, search, history
    var title: String { L.text("language.section.\(rawValue)") }
    var editorTitle: String {
        switch self {
        case .models: L.text("language.models")
        case .translation: L.text("language.translateSettings")
        case .chat, .search, .history: L.text("language.chatSettings")
        }
    }
}

@MainActor
struct ServiceEditor: View {
    @ObservedObject var model: LanguageSession
    @EditorState private var services: LanguageServices
    @EditorState private var profile: ModelProfile
    @EditorState private var section: ServiceSection
    @EditorState private var web: WebSearchConfig
    @EditorState private var brave = ""
    @EditorState private var removeBrave = false
    @EditorState private var tavily = ""
    @EditorState private var removeTavily = false
    @EditorState private var secret = ""
    @EditorState private var google = ""
    @EditorState private var notice = ""
    @EditorState private var test: Task<Void, Never>?
    @EditorState private var removeGoogle = false
    @EditorState private var removeSecret = false
    private let vault = LanguageVault.current

    init(model: LanguageSession) {
        self.model = model
        let saved = model.store.services
        let first = model.editProfile ?? saved.profiles.first ?? ModelProfile()
        _section = State(initialValue: model.settingsSection)
        _web = State(initialValue: saved.webSearch ?? WebSearchConfig())
        _services = State(initialValue: saved)
        _profile = State(initialValue: first)
    }
    private var saved: ModelProfile? { services.profiles.first { $0.id == profile.id } }
    private var available: [ModelProfile] {
        var options = services.profiles.filter { $0.id != profile.id }
        options.append(profile)
        return options
    }
    private var chatSections: [ServiceSection] { [.chat, .search, .history] }
    private var title: String { section.editorTitle }
    private var keyHint: String {
        if profile.keyAccount != saved?.keyAccount { return L.text("language.replaceKey") }
        return L.text(profile.credential == nil ? "language.key" : "language.unchanged")
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(title, systemImage: section == .models ? "cpu" : "slider.horizontal.3").font(.title3.weight(.semibold))
                Spacer()
                SwiftUI.Button(L.text("language.back")) { model.returnFromSettings() }
            }.languageTools().padding(.horizontal, 20).frame(height: 56)
            if chatSections.contains(section) {
                SwiftUI.Picker(title, selection: $section) {
                    ForEach(chatSections, id: \.self) { item in ToolText(item.title).tag(item) }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.large).padding(.horizontal, 20).padding(.bottom, 14)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch section {
                    case .models: profileFields
                    case .chat: chatFields
                    case .translation: translationFields
                    case .search: searchFields
                    case .history: privacyFields
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22).frame(maxWidth: 730).frame(maxWidth: .infinity).id(section)
            }.background(Color(nsColor: .textBackgroundColor))
            Divider()
            HStack {
                ToolText(notice.isEmpty ? L.text("language.secrets") : notice).font(.callout).foregroundStyle(.secondary)
                Spacer()
                SwiftUI.Button(L.text("language.save")) { requestSave() }.languagePrimary().disabled(test != nil)
            }.toolBarLayout()
        }.onDisappear { test?.cancel() }
    }
    private var profileFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SwiftUI.Picker(L.text("language.profile"), selection: SwiftUI.Binding(get: { profile.id }, set: { id in
                    if let item = services.profiles.first(where: { $0.id == id }) { select(item) }
                })) {
                    ForEach(available) { item in
                        ToolText(item.name.isEmpty ? L.text("language.newProfile") : item.name).tag(item.id)
                    }
                }
                SwiftUI.Button(L.text("language.newProfile")) { select(ModelProfile()) }
                if saved != nil { SwiftUI.Button(L.text("language.delete"), role: .destructive) { deleteProfile() } }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    ToolText(L.text("language.name"))
                    TextField(L.text("language.nameHint"), text: $profile.name)
                }
                GridRow {
                    ToolText(L.text("language.protocol"))
                    SwiftUI.Picker(L.text("language.protocol"), selection: $profile.api) {
                        ForEach(ModelProfile.API.allCases, id: \.self) { ToolText($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented)
                }
                GridRow {
                    ToolText(L.text("language.address"))
                    TextField("https://api.openai.com/v1", text: $profile.base)
                        .onChange(of: profile.base) { _,_ in secret = ""; removeSecret = false }
                        .onChange(of: profile.api) { _,_ in secret = ""; removeSecret = false }
                }
                GridRow {
                    ToolText(L.text("language.model"))
                    TextField("qwen4", text: $profile.model)
                }
                GridRow {
                    ToolText(L.text("language.key"))
                    SecureField(keyHint, text: $secret).disabled(removeSecret)
                }
            }
            Toggle(L.text("chat.multimodal"), isOn: SwiftUI.Binding(get: { profile.supportsImages }, set: { profile.multimodal = $0 }))
                .toggleStyle(.checkbox)
            if profile.local { Toggle(L.text("language.noKey"), isOn: $removeSecret) }
            ToolText(profile.endpoint?.absoluteString ?? L.text("language.error.address")).textSelection(.enabled).font(.callout)
            ToolText(L.text(profile.local ? "language.localHelp" : "language.remoteHelp")).font(.callout).foregroundStyle(.secondary)
            HStack {
                Toggle(L.text("language.streaming"), isOn: $profile.streaming)
                Spacer()
                SwiftUI.Button(L.text(test == nil ? "language.test" : "language.stop")) { testConnection() }
            }
            Stepper(L.text("language.limit", profile.budget), value: $profile.budget, in: 1000...200000, step: 1000)
        }
    }
    private func assignment(_ key: String, _ binding: SwiftUI.Binding<UUID?>, optional: Bool = true) -> some View {
        SwiftUI.Picker(L.text(key), selection: binding) {
            if optional { ToolText(L.text("language.none")).tag(nil as UUID?) }
            ForEach(services.profiles.filter(\.configured)) { item in
                ToolText(item.name + " · " + item.model).tag(Optional(item.id))
            }
        }
    }
    private var chatFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            assignment("language.section.chat", $services.chatID).disabled(!services.profiles.contains(where: \.configured))
            ToolText(L.text(services.chat == nil ? "language.modelNeeded" : "language.chatModelHelp")).foregroundStyle(.secondary)
            if let chat = services.chat { ToolText(verbatim: chat.destination).font(.callout).textSelection(.enabled) }
        }
    }
    private var translationFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            ToolText(L.text("language.parallelHelp")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(services.order, id: \.self) { source in
                Divider()
                HStack {
                    Toggle(isOn: sourceBinding(source)) { Label(source.title, systemImage: source.symbol).font(.headline) }
                        .toggleStyle(.switch).disabled(source == .model && !services.profiles.contains(where: \.configured))
                    Spacer()
                    SwiftUI.Button(L.text("language.up")) { move(source, -1) }.disabled(source == services.order.first)
                    SwiftUI.Button(L.text("language.down")) { move(source, 1) }.disabled(source == services.order.last)
                }
                if source == .model {
                    if !services.profiles.contains(where: \.configured) {
                        ToolText(L.text("language.modelNeeded")).foregroundStyle(.secondary)
                    } else if services.sources.contains(.model) {
                        assignment("language.profile", $services.translatorID, optional: false)
                        TextField(L.text("language.instruction"), text: $services.instruction, axis: .vertical).lineLimit(2...5)
                    }
                } else if source == .google && (services.googleEnabled || services.googleCredential != nil) {
                    SecureField(L.text(services.googleCredential == nil ? "language.googleKey" : "language.unchanged"), text: $google).disabled(removeGoogle)
                    if services.googleCredential != nil { Toggle(L.text("language.removeGoogle"), isOn: $removeGoogle) }
                }
            }
        }
    }
    private func sourceBinding(_ source: TranslationSource) -> SwiftUI.Binding<Bool> {
        switch source {
        case .apple: return SwiftUI.Binding(get: { services.appleEnabled != false }, set: { services.appleEnabled = $0 })
        case .google: return $services.googleEnabled
        case .model:
            return SwiftUI.Binding(get: { services.sources.contains(.model) }, set: { enabled in
                services.modelEnabled = enabled
                if enabled && services.translator == nil { services.translatorID = services.profiles.first(where: \.configured)?.id }
            })
        }
    }
    private var searchFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L.text("language.web.title"), systemImage: "globe").font(.headline)
            SwiftUI.Picker(L.text("language.web.provider"), selection: $web.provider) {
                ToolText(L.text("language.none")).tag(WebSearchConfig.Provider.off)
                ToolText(verbatim: "Brave Search").tag(WebSearchConfig.Provider.brave)
                ToolText(verbatim: "Tavily").tag(WebSearchConfig.Provider.tavily)
                ToolText(verbatim: "SearXNG").tag(WebSearchConfig.Provider.searxng)
            }.pickerStyle(.segmented)
            if web.provider == .brave {
                SecureField(L.text(web.braveCredential == nil ? "language.web.key" : "language.unchanged"), text: $brave).disabled(removeBrave)
            }
            if web.provider == .tavily {
                SecureField(L.text(web.tavilyCredential == nil ? "language.web.tavilyKey" : "language.unchanged"), text: $tavily)
                    .accessibilityLabel(L.text("language.web.tavilyKey")).disabled(removeTavily)
            }
            if web.provider == .searxng {
                TextField("http://127.0.0.1:8080/search", text: $web.searxURL)
                    .accessibilityLabel(L.text("language.web.provider"))
                ToolText(L.text("language.web.searx")).foregroundStyle(.secondary)
            }
            if let endpoint = web.endpoint {
                ToolText(verbatim: endpoint.absoluteString).font(.callout).textSelection(.enabled)
            }
            if web.tavilyCredential != nil { Toggle(L.text("language.web.removeTavily"), isOn: $removeTavily) }
            if web.braveCredential != nil { Toggle(L.text("language.web.removeKey"), isOn: $removeBrave) }
            Divider()
            ToolText(L.text("language.web.help")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var privacyFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            SwiftUI.Picker(L.text("language.retention"), selection: $services.retention) {
                ToolText(L.text("language.ephemeral")).tag(0)
                ForEach([1,7,30,90], id: \.self) { ToolText(L.text("language.days", $0)).tag($0) }
            }
            Toggle(L.text("language.draft"), isOn: $services.keepDraft).disabled(services.retention == 0)
            ToolText(L.text("language.privacy")).font(.callout).foregroundStyle(.secondary)
        }
    }
    private func select(_ value: ModelProfile) {
        test?.cancel(); test = nil; secret = ""; removeSecret = false; notice = ""; profile = value
    }
    private func move(_ source: TranslationSource, _ direction: Int) {
        guard let i = services.order.firstIndex(of: source), services.order.indices.contains(i + direction) else { return }
        services.order.swapAt(i, i + direction)
    }
    private func credentials() throws -> (ModelProfile, String?) {
        var next = profile
        next.base = profile.base.cleaned; next.name = profile.name.cleaned; next.model = profile.model.cleaned
        if next.keyAccount != saved?.keyAccount || removeSecret { next.credential = nil }
        let key = try (!secret.isEmpty && !removeSecret) ? secret : vault.key(next.keyAccount)
        try next.validate(key: key)
        return (next, key)
    }
    private func testConnection() {
        if let test { test.cancel(); self.test = nil; return }
        do {
            let (next, key) = try credentials()
            let request = try LanguageRequest(profile: next, key: key, question: L.text("language.testQuestion"))
            model.confirm(L.text("language.testWarning", request.review), action: L.text("language.test")) {
                notice = L.text("language.waiting")
                test = Task {
                    do { _ = try await request.run(); if !Task.isCancelled { notice = L.text("language.success") } }
                    catch { if !Task.isCancelled { notice = LanguageIssue.describe(error) } }
                    if !Task.isCancelled { test = nil }
                }
            }
        } catch { notice = LanguageIssue.describe(error) }
    }
    private func deleteProfile() {
        guard let saved else { return }
        model.confirm(L.text("language.deleteProfile", saved.destination), action: L.text("language.delete")) {
            var next = model.store.services
            next.profiles.removeAll { $0.id == saved.id }
            if next.chatID == saved.id { next.chatID = nil }
            if next.translatorID == saved.id { next.translatorID = nil; next.modelEnabled = false }
            guard model.store.update({ $0.languageServices = next }) else { notice = L.text("language.error.storage"); return }
            model.servicesChanged?()
            services = next; select(next.profiles.first ?? ModelProfile())
            if let account = saved.keyAccount {
                do { try vault.delete(account) } catch { notice = L.text("language.error.credential") }
            }
        }
    }
    private func requestSave() {
        if services.retention < model.store.services.retention {
            model.confirm(L.text("language.expire"), action: L.text("language.save")) { save() }
        } else { save() }
    }
    private func save() {
        var next = services
        var staged: [String] = [], obsolete: [String] = []
        do {
            if section == .translation && next.modelEnabled == true && next.translator == nil { throw LanguageIssue.noService }
            if section == .models && (saved != profile || !secret.isEmpty || removeSecret) {
                let (candidate, key) = try credentials()
                var item = candidate
                if !secret.isEmpty && !removeSecret, let key {
                    item.credential = UUID()
                    guard let account = item.keyAccount else { throw LanguageIssue.credential }
                    try vault.insert(Data(key.utf8), for: account); staged.append(account)
                }
                if let old = saved?.keyAccount, old != item.keyAccount { obsolete.append(old) }
                next.profiles.removeAll { $0.id == item.id }; next.profiles.append(item)
            }
            if removeGoogle || !google.isEmpty {
                if let old = services.googleAccount { obsolete.append(old) }
                next.googleCredential = nil
                if removeGoogle { next.googleEnabled = false }
                else {
                    guard google.isValidServiceKey else { throw LanguageIssue.credential }
                    next.googleCredential = UUID()
                    guard let account = next.googleAccount else { throw LanguageIssue.credential }
                    try vault.insert(Data(google.utf8), for: account); staged.append(account)
                }
            }
            if section == .translation && next.googleEnabled && next.googleCredential == nil { throw LanguageIssue.credential }
            if chatSections.contains(section) {
                var search = web
                search.searxURL = search.searxURL.cleaned
                if search.provider != .searxng { search.searxURL = services.webSearch?.searxURL ?? "" }
                if !search.searxURL.isEmpty {
                    var check = search
                    check.provider = .searxng
                    guard check.endpoint != nil else { section = .search; throw LanguageIssue.searchAddress }
                }
                // Removal can target an inactive provider. Each key has its own Keychain namespace.
                if removeBrave {
                    if let old = search.braveAccount { obsolete.append(old) }
                    search.braveCredential = nil
                    if search.provider == .brave { search.provider = .off }
                }
                if removeTavily {
                    if let old = search.tavilyAccount { obsolete.append(old) }
                    search.tavilyCredential = nil
                    if search.provider == .tavily { search.provider = .off }
                }
                if search.provider == .brave || search.provider == .tavily {
                    let value = search.provider == .brave ? brave : tavily
                    if !value.isEmpty {
                        guard value.isValidServiceKey else { section = .search; throw LanguageIssue.credential }
                        if let old = search.account { obsolete.append(old) }
                        if search.provider == .brave { search.braveCredential = UUID() } else { search.tavilyCredential = UUID() }
                        guard let account = search.account else { throw LanguageIssue.credential }
                        try vault.insert(Data(value.utf8), for: account); staged.append(account)
                    }
                    guard search.account != nil else { section = .search; throw LanguageIssue.credential }
                }
                if search.provider == .searxng && search.endpoint == nil { section = .search; throw LanguageIssue.searchAddress }
                next.webSearch = search
            }
            guard model.store.update({ $0.languageServices = next }) else { throw LanguageIssue.storage }
            model.servicesChanged?()
        } catch {
            for account in staged { try? vault.delete(account) }
            notice = LanguageIssue.describe(error); return
        }
        do {
            for account in obsolete { try vault.delete(account) }
            if next.retention < model.config.retention { _ = try model.store.dialogues.load(days: next.retention) }
        } catch { notice = L.text("language.error.storage"); services = next; web = next.webSearch ?? WebSearchConfig(); brave = ""; tavily = ""; secret = ""; google = ""; return }
        model.returnFromSettings()
    }
}
