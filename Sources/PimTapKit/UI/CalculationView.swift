import AppKit

final class CalculationView: Canvas {
    let title = Style.label(size: 13, weight: .medium, color: Style.muted)
    let value = Style.label(size: 38, weight: .medium)
    let hint = Style.label(size: 13, color: Style.muted)
    let sample = Button("试算 128 × 3.5", icon: "equal.circle", size: 15)

    init() {
        super.init(frame: .zero)
        install(title, value, hint, sample)
        for label in [title, value, hint] { label.alignment = .center }
        sample.soft = true
        sample.useTint = true
        value.setAccessibilityLabel("计算结果")
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func clear() {
        title.stringValue = ""
        value.stringValue = ""
        hint.stringValue = ""
        isHidden = true
    }

    func show(_ session: SearchSession) {
        isHidden = false
        sample.isHidden = !session.text.isEmpty
        if case let .calculation(answer) = session.results.selected?.object {
            title.stringValue = answer.approximate ? "近似结果 · 已四舍五入至 12 位小数" : "本地计算 · 结果"
            value.stringValue = answer.value
            hint.stringValue = session.expressionBeforeFill != nil ? "继续输入运算符    ·    ⌘Z 撤销回填" : "↩ 复制结果    ·    = 回填后继续计算"
        } else if !session.results.rows.isEmpty {
            title.stringValue = "本地计算"
            value.stringValue = "请重新确认算式"
            hint.stringValue = "按 ↓ 选中结果，或编辑算式后继续"
        } else {
            title.stringValue = "本地计算"
            value.stringValue = session.issue.isEmpty ? "输入四则算式" : session.issue
            hint.stringValue = "支持 +  −  ×  ÷ 和括号，可输入中文全角符号"
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width, mid = bounds.midY
        let numeric = value.stringValue.first?.isNumber == true || value.stringValue.first == "-"
        let size = max(15, min(52, (w - 66) / CGFloat(max(1, value.stringValue.count)) * 1.55))
        value.font = numeric ? .monospacedDigitSystemFont(ofSize: size, weight: .medium) : .systemFont(ofSize: 23, weight: .medium)
        let h = ceil(value.intrinsicContentSize.height)
        title.place(14, mid - 75, w - 28, 21)
        value.place(20, mid - h / 2 - (sample.isHidden ? 4 : 20), w - 40, h)
        hint.place(14, mid + (sample.isHidden ? 45 : 10), w - 28, 20)
        sample.place(w / 2 - 85, mid + 45, 170, 32)
    }
}
