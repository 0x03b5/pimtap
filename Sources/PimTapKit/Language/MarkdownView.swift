import AppKit
import SwiftUI

struct MarkdownView: View, Equatable {
    let text: String
    let onCopy: (String) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 15.5
    @ScaledMetric(relativeTo: .body) private var h1Size: CGFloat = 21
    @ScaledMetric(relativeTo: .body) private var h2Size: CGFloat = 18.5
    @ScaledMetric(relativeTo: .body) private var h3Size: CGFloat = 16.5
    @ScaledMetric(relativeTo: .body) private var codeSize: CGFloat = 13.5
    @ScaledMetric(relativeTo: .body) private var inlineCodeSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var tableSize: CGFloat = 14

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text
    }

    var body: some View {
        let blocks = MarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                blockView(block, isFirst: index == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock, isFirst: Bool) -> some View {
        switch block {
        case .heading(let level, let content):
            headingView(level: level, content: content, isFirst: isFirst)
        case .paragraph(let content):
            ToolText(attributed(content, size: bodySize, weight: .regular))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    listItemView(item)
                }
            }
        case .codeBlock(let language, let code):
            MarkdownCodeBlock(language: language, code: code, fontSize: codeSize, onCopy: onCopy)
        case .blockquote(let inner):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.accentColor.opacity(contrast == .increased ? 0.9 : 0.55))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(inner.enumerated()), id: \.offset) { idx, child in
                        AnyView(blockView(child, isFirst: idx == 0))
                    }
                }
                .foregroundStyle(contrast == .increased ? Color.primary : Color.secondary)
                .padding(.vertical, 2)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .table(let table):
            tableView(table)
        case .thematicBreak:
            Divider().padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func headingView(level: Int, content: [MarkdownInline], isFirst: Bool) -> some View {
        let size: CGFloat = switch level {
        case 1: h1Size
        case 2: h2Size
        case 3: h3Size
        default: bodySize
        }
        let weight: Font.Weight = level == 1 ? .bold : .semibold
        let topPadding: CGFloat = isFirst ? 0 : (level <= 2 ? 8 : 4)
        VStack(alignment: .leading, spacing: 6) {
            ToolText(attributed(content, size: size, weight: weight))
                .foregroundStyle(level >= 5 && contrast != .increased ? Color.secondary : Color.primary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if level == 1 {
                Divider()
            }
        }
        .padding(.top, topPadding)
    }

    private func listItemView(_ item: MarkdownListItem) -> some View {
        let indent = CGFloat(item.indent) * 18
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch item.kind {
            case .bullet:
                let bullet = item.indent == 0 ? "•" : (item.indent == 1 ? "◦" : "▪")
                ToolText(verbatim: bullet)
                    .font(.system(size: bodySize, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, alignment: .center)
            case .ordered(let number):
                ToolText(verbatim: number + ".")
                    .font(.system(size: bodySize, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 20, alignment: .trailing)
            case .task(let checked):
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: bodySize - 1, weight: .medium))
                    .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                    .frame(width: 16, alignment: .center)
                    .accessibilityLabel(L.text(checked ? "language.taskDone" : "language.taskPending"))
            }
            ToolText(attributed(item.content, size: bodySize, weight: .regular))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, indent)
    }

    private static let borderColor = Color(nsColor: NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            || match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
        return highContrast ? NSColor.labelColor.withAlphaComponent(0.6) : Style.line
    })

    private static let inlineCodeFill = Color(nsColor: NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            || match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
        return NSColor.labelColor.withAlphaComponent(highContrast ? 0.14 : 0.07)
    })

    private func tableView(_ table: MarkdownTable) -> some View {
        let borderWidth: CGFloat = contrast == .increased ? 1.5 : 1
        return ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.headers.enumerated()), id: \.offset) { col, cell in
                        let alignment = col < table.alignments.count ? table.alignments[col] : .leading
                        tableCell(cell, alignment: alignment, isHeader: true)
                    }
                }
                .background(Color(nsColor: Style.soft))

                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { col, cell in
                            let alignment = col < table.alignments.count ? table.alignments[col] : .leading
                            tableCell(cell, alignment: alignment, isHeader: false)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Self.borderColor, lineWidth: borderWidth))
            .padding(1)
        }
    }

    private func tableCell(_ content: [MarkdownInline], alignment: MarkdownAlignment, isHeader: Bool) -> some View {
        let frameAlignment: Alignment = switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        let textAlignment: TextAlignment = switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        return ToolText(attributed(content, size: tableSize, weight: isHeader ? .semibold : .regular))
            .lineSpacing(3)
            .multilineTextAlignment(textAlignment)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 64, maxWidth: 260, alignment: frameAlignment)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }

    private struct InlineStyle {
        let size: CGFloat
        let weight: Font.Weight
        let italic: Bool
        let strikethrough: Bool
        let link: URL?

        func font() -> Font {
            let base = Font.system(size: size, weight: weight)
            return italic ? base.italic() : base
        }

        func bolded() -> InlineStyle {
            let heavier: Font.Weight = (weight == .bold || weight == .heavy) ? .heavy : .bold
            return InlineStyle(size: size, weight: heavier, italic: italic, strikethrough: strikethrough, link: link)
        }

        func italicized() -> InlineStyle {
            InlineStyle(size: size, weight: weight, italic: true, strikethrough: strikethrough, link: link)
        }

        func struck() -> InlineStyle {
            InlineStyle(size: size, weight: weight, italic: italic, strikethrough: true, link: link)
        }

        func linked(_ url: URL) -> InlineStyle {
            InlineStyle(size: size, weight: weight, italic: italic, strikethrough: strikethrough, link: url)
        }
    }

    private func attributed(_ inlines: [MarkdownInline], size: CGFloat, weight: Font.Weight) -> AttributedString {
        var result = AttributedString()
        let base = InlineStyle(size: size, weight: weight, italic: false, strikethrough: false, link: nil)
        append(inlines, style: base, to: &result)
        return result
    }

    private func append(_ inlines: [MarkdownInline], style: InlineStyle, to output: inout AttributedString) {
        for node in inlines {
            switch node {
            case .text(let value):
                var segment = AttributedString(value)
                segment.font = style.font()
                if style.strikethrough { segment.strikethroughStyle = .single }
                if let url = style.link {
                    segment.link = url
                    segment.foregroundColor = Color.accentColor
                    if contrast == .increased { segment.underlineStyle = .single }
                }
                output.append(segment)
            case .bold(let children):
                append(children, style: style.bolded(), to: &output)
            case .italic(let children):
                append(children, style: style.italicized(), to: &output)
            case .strikethrough(let children):
                append(children, style: style.struck(), to: &output)
            case .code(let value):
                var segment = AttributedString(value)
                let size = min(inlineCodeSize, style.size * 0.92)
                segment.font = Font.system(size: size, weight: style.weight == .regular ? .regular : .medium, design: .monospaced)
                segment.backgroundColor = Self.inlineCodeFill
                if style.strikethrough { segment.strikethroughStyle = .single }
                if let url = style.link {
                    segment.link = url
                    segment.foregroundColor = Color.accentColor
                }
                output.append(segment)
            case .link(let children, let url):
                append(children, style: style.linked(url), to: &output)
            }
        }
    }
}

private struct MarkdownCodeBlock: View {
    let language: String?
    let code: String
    let fontSize: CGFloat
    let onCopy: (String) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    private static let borderColor = Color(nsColor: NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            || match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
        return highContrast ? NSColor.labelColor.withAlphaComponent(0.6) : Style.line
    })

    private static let surfaceColor = Color(nsColor: NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            || match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
        return highContrast ? NSColor.controlBackgroundColor : Style.soft
    })

    private static let headerFill = Color(nsColor: NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            || match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
        return NSColor.labelColor.withAlphaComponent(highContrast ? 0.08 : 0.035)
    })

    var body: some View {
        let borderWidth: CGFloat = contrast == .increased ? 1.5 : 1
        let hasLanguage = !(language?.isEmpty ?? true)

        VStack(alignment: .leading, spacing: 0) {
            if hasLanguage, let language {
                HStack(spacing: 8) {
                    ToolText(verbatim: language)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.disabled)
                    Spacer(minLength: 8)
                    copyButton
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Self.headerFill)

                Divider()

                codeScrollView
            } else {
                HStack(alignment: .top, spacing: 0) {
                    codeScrollView
                    copyButton
                        .padding(.top, 8)
                        .padding(.trailing, 8)
                }
            }
        }
        .background(Self.surfaceColor)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Self.borderColor, lineWidth: borderWidth))
    }

    private var codeScrollView: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            ToolText(verbatim: code)
                .font(.system(size: fontSize, design: .monospaced))
                .lineSpacing(3.5)
                .fixedSize(horizontal: true, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
    }

    private var copyButton: some View {
        SwiftUI.Button {
            onCopy(code)
        } label: {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.secondary)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L.text("language.copyCode"))
        .help(L.text("language.copyCode"))
    }
}
