import SwiftUI

struct ConversationView: View {
    @ObservedObject var model: LanguageSession
    var editing: FocusState<Bool>.Binding
    var body: some View {
        if model.page == .history { history }
        else {
            VStack(alignment: .leading, spacing: 0) {
                transcript
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                    if model.external && !model.quote.isEmpty {
                        HStack {
                            TextField(L.text("language.quote"), text: $model.quote, axis: .vertical).lineLimit(1...3)
                            SwiftUI.Button(L.text("language.remove")) { model.quote = "" }
                        }
                    }
                    HStack {
                        if model.activeProfile?.supportsImages == true && model.attachment == nil {
                            SwiftUI.Button { model.chooseImage?() } label: {
                                Label(L.text("chat.addImage"), systemImage: "photo.badge.plus")
                            }.help(L.text("chat.imageHelp"))
                        }
                        if let profile = model.activeProfile {
                            ToolText(profile.displayName).lineLimit(1).truncationMode(.middle).help(profile.displayName)
                        } else { SwiftUI.Button(L.text("language.configure")) { model.settings(.chat) } }
                        Spacer()
                        if model.needsNewChat && !model.generating {
                            ToolText(L.text("language.newAfterIdle")).fixedSize(horizontal: false, vertical: true)
                        } else if !model.chat.turns.isEmpty {
                            Toggle(L.text("language.context", model.context.count, model.chat.turns.count), isOn: $model.include)
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                    if let image = model.attachment {
                        HStack(spacing: 10) {
                            Image(decorative: image.preview, scale: 1).resizable().scaledToFit().frame(width: 70, height: 48)
                            VStack(alignment: .leading) {
                                ToolText(image.label).font(.callout.weight(.medium))
                                ToolText(L.text(model.activeProfile?.supportsImages == true ? "chat.imagePrivacy" : "language.error.imageUnsupported"))
                                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            SwiftUI.Button(L.text("chat.removeImage")) { model.attachment = nil; model.note = ""; editing.wrappedValue = true }
                        }
                    }
                    TextEditor(text: $model.question).focused(editing).font(.system(size: 16)).frame(height: 58)
                        .accessibilityLabel(L.text("language.question")).padding(6)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(editing.wrappedValue ? Color.accentColor : Color(nsColor: Style.line), lineWidth: editing.wrappedValue ? 1.5 : 1))
                }.padding(.horizontal, 20).padding(.vertical, 10).disabled(model.searching)
                HStack {
                    if model.config.retention > 0 && !model.searching {
                        Toggle(L.text("language.temporary"), isOn: SwiftUI.Binding(get: { model.temporary }, set: { temporary in
                            model.newChat(profile: model.targetID, temporary: temporary)
                        })).toggleStyle(.checkbox)
                    }
                    ViewThatFits(in: .horizontal) {
                        ToolText(model.savesHistory ? L.text("language.days", model.config.retention) : L.text("language.ephemeral"))
                            .font(.callout).foregroundStyle(.secondary)
                        EmptyView()
                    }
                    Spacer()
                    if model.failed && !model.searching { SwiftUI.Button(L.text("language.recover")) { model.recover() } }
                    if model.searching {
                        ProgressView().controlSize(.small)
                        SwiftUI.Button(L.text("language.stop")) { model.stopSearch() }
                    } else if model.generating { SwiftUI.Button(L.text("language.stop")) { model.stopChat() } }
                    else {
                        SwiftUI.Button { model.searchWeb() } label: {
                            let title = L.text(model.webEnabled ? "language.web.ask" : "language.web.configure")
                            ViewThatFits(in: .horizontal) {
                                Label(title, systemImage: "globe")
                                Image(systemName: "globe").accessibilityLabel(title)
                            }
                        }.help(L.text(model.webEnabled ? "language.web.ask" : "language.web.configure"))
                            .disabled(model.webEnabled && (model.question.cleaned.isEmpty || model.activeProfile == nil))
                        SwiftUI.Button(L.text(model.attachment == nil ? "language.submit" : "mainPanel.review")) { model.send() }.languagePrimary()
                            .disabled(!model.canSubmit)
                    }
                }.toolBarLayout()
            }
        }
    }
    private var history: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if model.history.isEmpty { ToolText(L.text("language.emptyHistory")) }
                ForEach(model.history) { item in
                    HStack {
                        SwiftUI.Button {
                            model.openChat(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ToolText(verbatim: item.turns.first?.displayQuestion ?? "").lineLimit(2)
                                ToolText(item.updated, format: .dateTime.year().month().day().hour().minute()).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        SwiftUI.Button(L.text("language.delete"), role: .destructive) { model.remove(item) }
                    }
                    Divider()
                }
            }.padding(20)
        }
    }
    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if model.chat.turns.isEmpty && model.pending.isEmpty && model.pendingImage == nil {
                        VStack(spacing: 10) {
                            if model.attachment == nil {
                                Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 34)).foregroundStyle(Color.accentColor)
                            }
                            ToolText(L.text("language.new")).font(.title2.weight(.semibold))
                            if model.attachment == nil {
                                ToolText(L.text(model.activeProfile?.supportsImages == true ? "chat.imageHelp" : "language.chatHelp"))
                                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }
                        }.frame(maxWidth: .infinity).padding(.vertical, model.attachment == nil ? 26 : 10)
                        if model.config.retention == 0 {
                            SwiftUI.Button(L.text("language.retentionChoice")) { model.settings(.history) }
                        }
                        if let last = model.history.first, !model.external, !model.temporary {
                            SwiftUI.Button(L.text(last.canResume(at: model.now()) ? "language.resume" : "language.viewLast")) { model.openChat(last) }
                        }
                    }
                    ForEach(model.chat.turns) { turn in
                        exchange(turn.displayQuestion, turn.answer)
                        if let sources = turn.sources {
                            DisclosureGroup(L.text("language.web.sources")) {
                                ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                                    VStack(alignment: .leading, spacing: 3) {
                                        ToolText(verbatim: "[\(index + 1)] " + source.title).fontWeight(.medium)
                                        ToolText(verbatim: source.address).foregroundStyle(.secondary)
                                    }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                                }
                            }.font(.callout)
                        }
                    }
                    if let image = model.pendingImage {
                        exchange(image.label + "\n" + model.pending, model.reply)
                    } else if !model.pending.isEmpty { exchange(model.pending, model.reply) }
                    Color.clear.frame(height: 1).id("end")
                }.padding(20).disabled(model.searching)
            }.onChange(of: model.reply, initial: true) { _, _ in proxy.scrollTo("end") }
                .onChange(of: model.chat.turns.count) { _, _ in proxy.scrollTo("end") }
        }
    }
    private func exchange(_ question: String, _ answer: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolText(verbatim: question).textSelection(.enabled).padding(12)
                .background(Color(nsColor: Style.tint), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
            HStack {
                Label(model.activeProfile?.model ?? L.text("language.assistant"), systemImage: "sparkles").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                if !answer.isEmpty {
                    SwiftUI.Button { model.copy(answer) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.plain).accessibilityLabel(L.text("language.copyAnswer"))
                        .help(L.text("language.copyAnswer"))
                }
            }
            if !answer.isEmpty { MarkdownView(text: answer, onCopy: model.copy).equatable() }
            else if model.generating { ProgressView().controlSize(.small) }
        }.fixedSize(horizontal: false, vertical: true)
    }
}
