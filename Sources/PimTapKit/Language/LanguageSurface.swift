import SwiftUI

typealias ToolText = SwiftUI.Text

struct LanguageSurface: View {
    @ObservedObject var model: LanguageSession
    @FocusState private var editing: Bool
    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if model.page == .settings { ServiceEditor(model: model) }
                else {
                    header
                    Divider()
                    Group {
                        switch model.page {
                        case .ocr: recognition
                        case .image: image
                        case .translate: translation
                        case .chat, .history: ConversationView(model: model, editing: $editing)
                        case .settings: EmptyView()
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .textBackgroundColor))
                    if !model.note.isEmpty && !(model.page == .translate && model.selectionError) {
                        ToolText(model.note).foregroundStyle(.secondary).font(.callout).padding(8).textSelection(.enabled)
                    }
                }
            }.disabled(model.review != nil).accessibilityHidden(model.review != nil)
            if let review = model.review {
                VStack(alignment: .leading, spacing: 14) {
                    ToolText(review.title).font(.title2.bold())
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if let image = review.attachment {
                                Image(decorative: image.preview, scale: 1).resizable().scaledToFit().frame(maxHeight: 185)
                                ToolText(L.text("chat.imagePrivacy")).font(.callout).foregroundStyle(.secondary)
                            }
                            ToolText(verbatim: review.body).textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    }
                        .background(Color(nsColor: .textBackgroundColor)).frame(maxHeight: .infinity)
                    HStack {
                        ToolText(L.text("language.cancelHint")).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        SwiftUI.Button(L.text("dialogs.cancel")) { model.review = nil }.keyboardShortcut(.cancelAction)
                        SwiftUI.Button(review.action) { model.review = nil; review.accept() }
                    }
                }.languageTools().padding(22).background(Color(nsColor: .windowBackgroundColor))
            }
        }.background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, L.locale)
        .onAppear {
            let focus = $editing
            model.focusEditor = { focus.wrappedValue = true }
            model.questionFocused = { focus.wrappedValue }
            editing = model.page == .chat || (model.page == .translate && model.original.isEmpty)
        }
        .onChange(of: model.page) { _, page in editing = page == .chat || (page == .translate && model.original.isEmpty) }
    }
    private var header: some View {
        HStack(spacing: 12) {
            if model.page == .history {
                SwiftUI.Button(L.text("language.back")) { model.page = .chat }
                ToolText(L.text("language.history")).font(.title2.bold())
                Spacer()
                SwiftUI.Button(L.text("language.clear"), role: .destructive) { model.remove(nil) }.disabled(model.history.isEmpty && !model.historyUnavailable)
            } else if model.page == .chat {
                Label(L.text("language.chat"), systemImage: LanguageCommand.chat.symbol).font(.title3.weight(.semibold))
                Spacer()
                SwiftUI.Picker(L.text("language.model"), selection: SwiftUI.Binding(get: { model.targetID }, set: { id in
                    model.newChat(profile: id, temporary: model.temporary)
                })) {
                    if model.targetID == nil { ToolText(L.text("language.none")).tag(nil as UUID?) }
                    ForEach(model.config.profiles.filter(\.configured)) { item in ToolText(item.displayName).tag(Optional(item.id)) }
                }.labelsHidden().frame(maxWidth: 235)
                if model.config.retention > 0 {
                    SwiftUI.Button { model.showHistory() } label: {
                        Label(L.text("language.history"), systemImage: "clock.arrow.circlepath").labelStyle(.iconOnly)
                    }.disabled(model.generating).help(L.text("language.history"))
                }
                SwiftUI.Button(L.text("language.new")) { model.newChat(profile: model.targetID, temporary: model.temporary) }.help("⌘N")
            } else {
                if model.page == .translate && !model.lines.isEmpty {
                    SwiftUI.Button(L.text("language.proof")) { model.invalidate(); model.page = .ocr }
                }
                Label(L.text(model.page == .translate ? "language.translate" : "language.scan"),
                      systemImage: model.page == .translate ? LanguageCommand.translate.symbol : LanguageCommand.scan.symbol)
                    .font(.title3.weight(.semibold))
                Spacer()
                if model.selectionNeedsPermission {
                    SwiftUI.Button(L.text("language.access")) {
                        SelectionPermission.open()
                    }
                }
                if model.sent { ToolText(L.text("language.sent")).font(.callout).foregroundStyle(.secondary) }
                if model.page == .ocr && !model.lines.isEmpty && LanguageCommand.scan.allowed(model.store.value) {
                    SwiftUI.Button(L.text("language.captureAgain")) { model.confirmReplacement(model.recapture) }.disabled(model.reading)
                }
            }
            if !model.captureOnly && (model.page == .chat || model.page == .translate) {
                SwiftUI.Button { model.settings(model.page == .translate ? .translation : .chat) } label: {
                    Label(L.text(model.page == .translate ? "language.translateSettings" : "language.chatSettings"), systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
                }.disabled(model.generating || model.reading).help(L.text(model.page == .translate ? "language.translateSettings" : "language.chatSettings"))
            }
        }.languageTools().disabled(model.searching).padding(.horizontal, 20).frame(minHeight: 64)
    }
    @ViewBuilder private var image: some View {
        if let image = model.image {
            Image(decorative: image, scale: 1).resizable().scaledToFit().padding(12)
            SwiftUI.Button(L.text("language.proof")) { model.page = .ocr }.padding(10)
        }
    }
    private var recognition: some View {
        VStack(spacing: 0) {
            if model.reading { Spacer(); ProgressView(L.text("language.reading")); Spacer() }
            else if model.lines.isEmpty {
                Spacer()
                Image(systemName: "text.viewfinder").font(.largeTitle)
                ToolText(L.text("language.choose")).padding(12)
                SwiftUI.Button(L.text("language.captureAgain")) { model.recapture() }.languagePrimary()
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if let image = model.image {
                            SwiftUI.Button { model.page = .image } label: {
                                Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 130)
                            }.buttonStyle(.plain).accessibilityLabel(L.text("language.image"))
                        }
                        if model.lines.contains(where: { !$0.selected && !$0.bounds.isEmpty }) {
                            SwiftUI.Button(L.text("language.redact")) { model.redactUnchecked() }
                        }
                        ForEach($model.lines) { $line in
                            HStack {
                                Toggle(L.text("language.includeLine"), isOn: $line.selected).labelsHidden()
                                TextField(L.text("language.proof"), text: $line.text, axis: .vertical).font(.body)
                                if line.uncertain { Label(L.text("language.check"), systemImage: "exclamationmark.triangle").font(.callout) }
                            }
                        }
                    }.padding(18)
                }
                Divider()
                HStack {
                    ToolText(L.text("language.onDevice")).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    if !model.captureOnly && model.store.value.enabled(.conversation) { SwiftUI.Button(L.text("language.ask")) { model.ask(model.selectedText) } }
                    if model.store.value.enabled(.translation) { SwiftUI.Button(L.text("language.next")) { model.translateLines() } }
                    SwiftUI.Button(L.text("language.copyOriginal")) { model.copy(model.selectedText) }.languagePrimary()
                }.disabled(model.selectedText.cleaned.isEmpty).toolBarLayout()
            }
        }
    }
    private func languagePicker(_ source: Bool) -> some View {
        let code = source ? model.from : model.to
        let detected = source ? model.input?.source : model.input?.target
        return SwiftUI.Picker(L.text(source ? "language.source" : "language.target"), selection: SwiftUI.Binding(get: { code }, set: { value in
            if source { model.from = value } else { model.to = value }
            if model.input != nil { model.refreshTranslation() }
        })) {
            ToolText(detected.map { L.text("language.detected", TranslationInput.name($0)) } ?? L.text("language.auto")).tag("")
            ForEach(TranslationInput.languages, id: \.self) { ToolText(TranslationInput.name($0)).tag($0) }
        }.labelsHidden().controlSize(.large)
    }
    private var translation: some View {
        VStack(spacing: 0) {
            if model.selectionError && !model.note.isEmpty {
                Label(model.note, systemImage: "exclamationmark.triangle")
                    .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.vertical, 10).background(Color(nsColor: .controlBackgroundColor))
            }
            HStack(alignment: .top, spacing: 8) {
                TextEditor(text: SwiftUI.Binding(get: { model.original }, set: { model.editOriginal($0) }))
                    .focused($editing).font(.system(size: 19)).frame(height: 70)
                    .accessibilityLabel(L.text("language.original"))
                    .accessibilityHint(L.text("language.inputHelp"))
                speechButton(.original).disabled(model.original.cleaned.isEmpty)
            }.padding(.leading, 16).padding(.trailing, 28).padding(.top, 12)
            HStack {
                languagePicker(true)
                SwiftUI.Button { model.switchLanguages() } label: { Image(systemName: "arrow.left.arrow.right") }
                    .disabled(model.input == nil).accessibilityLabel(L.text("language.swap"))
                languagePicker(false)
                if model.input == nil {
                    ToolText(L.text("language.inputHelp")).font(.callout).foregroundStyle(.secondary).layoutPriority(1)
                }
            }.languageTools().padding(.horizontal, 20).padding(.vertical, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(model.sources, id: \.self) { source in
                            if source != model.sources.first { Divider().padding(.horizontal, 4) }
                            translationRow(source).id(source)
                        }
                    }.padding(.horizontal, 18).padding(.bottom, 12)
                }.onChange(of: model.selected) { _, next in proxy.scrollTo(next) }
            }
            Divider()
            HStack {
                if !model.jobs.isEmpty { SwiftUI.Button(L.text("language.stop")) { model.stopTranslations() } }
                else if !model.captureOnly { SwiftUI.Button(L.text("language.sources")) { model.settings(.translation) } }
                Spacer()
                if !model.captureOnly && model.store.value.enabled(.conversation) {
                    SwiftUI.Button(L.text("language.ask")) { model.ask(model.results[model.selected] ?? "") }.disabled(model.results[model.selected] == nil)
                }
                if model.input == nil {
                    SwiftUI.Button(L.text("language.translate")) {
                        model.submitTranslation()
                        if model.input != nil { editing = false }
                    }.disabled(model.original.cleaned.isEmpty)
                } else {
                    let result = model.results[model.selected]
                    SwiftUI.Button(L.text(editing || result == nil ? "language.copyResult" : "language.copyReturn")) {
                        if let result { model.copy(result) }
                    }.disabled(result == nil)
                }
            }.toolBarLayout()
        }.background {
            if #available(macOS 15, *), model.sources.contains(.apple), let input = model.input, model.results[.apple] == nil { DeviceTranslation(input: input, session: model).id(input.id) }
        }
    }
    private func speechButton(_ target: SpeechTarget) -> some View {
        let playing = model.speaking == target
        let label: String
        switch target {
        case .original:
            label = L.text(playing ? "language.stopOriginal" : "language.speakOriginal")
        case .result(let source):
            label = L.text(playing ? "language.stopResult" : "language.speakResult", model.sourceLabel(source))
        }
        return SwiftUI.Button { model.toggleSpeech(target) } label: {
            Image(systemName: playing ? "stop.circle.fill" : "speaker.wave.2")
                .font(.system(size: 16, weight: .medium)).frame(width: 30, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
    private func translationRow(_ source: TranslationSource) -> some View {
        let chosen = model.selected == source && !editing
        let ready = model.results[source]
        let waiting = source == .apple ? model.input != nil : model.jobs[source] != nil
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                SwiftUI.Button { model.selected = source; editing = false } label: {
                    Label(model.sourceLabel(source), systemImage: source.symbol)
                        .lineLimit(1).truncationMode(.middle)
                }.buttonStyle(.plain).help(model.sourceLabel(source))
                Spacer()
                if let ready {
                    speechButton(.result(source)).disabled(ready.cleaned.isEmpty)
                    SwiftUI.Button { model.copy(ready) } label: {
                        Image(systemName: "doc.on.doc").font(.system(size: 15)).frame(width: 30, height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(L.text("language.copySource", model.sourceLabel(source)))
                        .help(L.text("language.copySource", model.sourceLabel(source)))
                } else if source == .apple && model.needsPack {
                    SwiftUI.Button(L.text("language.download")) { model.retryApple(download: true) }.disabled(!model.jobs.isEmpty)
                } else if model.problems[source] != nil {
                    SwiftUI.Button(L.text("language.retry")) { model.retry(source) }.disabled(source == .apple && !model.jobs.isEmpty)
                }
            }.font(.callout)
            if let ready { ToolText(verbatim: ready).font(.system(size: 17)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            else {
                let idle = model.original.cleaned.isEmpty ? "language.enter" : "language.ready"
                ToolText(model.problems[source] ?? L.text(waiting ? "language.waiting" : idle))
            }
        }.padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .foregroundStyle(chosen ? Color(nsColor: Style.selectedText) : Color.primary)
            .background(chosen ? Color(nsColor: Style.selected) : Color.clear, in: RoundedRectangle(cornerRadius: Style.selectionRadius))
            .contentShape(Rectangle()).onTapGesture { model.selected = source; editing = false }
    }
}

// Only actionable controls use glass. The transcript, selection and privacy cover stay opaque.
private struct LanguageToolStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    let primary: Bool
    @ViewBuilder func body(content: Content) -> some View {
        #if canImport(AppKit, _version: 2600)
        if #available(macOS 26, *), !solid, contrast == .standard {
            if primary { content.buttonStyle(.glassProminent).tint(Color.accentColor) }
            else { content.foregroundStyle(Color(nsColor: .labelColor)).buttonStyle(.glass) }
        } else { fallback(content) }
        #else
        fallback(content)
        #endif
    }
    @ViewBuilder private func fallback(_ content: Content) -> some View {
        if primary { content.buttonStyle(.borderedProminent) }
        else { content.buttonStyle(.bordered) }
    }
}

extension View {
    func languagePrimary() -> some View { modifier(LanguageToolStyle(primary: true)).controlSize(.large) }
    func languageTools() -> some View { modifier(LanguageToolStyle(primary: false)).controlSize(.large) }
    func toolBarLayout() -> some View {
        languageTools().padding(.horizontal, 18).frame(minHeight: 62).background(Color(nsColor: .windowBackgroundColor))
    }
}
