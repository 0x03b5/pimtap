import AppKit

final class CalculationView: Canvas {
    let title = Style.label(size: 13, weight: .medium, color: Style.muted)
    let value = Style.label(size: 38, weight: .medium)
    let hint = Style.label(size: 13, color: Style.muted)
    let sample = Button(L.text("calculationView.try12835"), icon: "equal.circle", size: 15)

    init() {
        super.init(frame: .zero)
        install(title, value, hint, sample)
        for label in [title, value, hint] { label.alignment = .center }
        sample.soft = true
        sample.useTint = true
        value.setAccessibilityLabel(L.text("items.result"))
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
            title.stringValue = answer.approximate ? L.text("calculationView.approximateRoundedTo12Decimal") : L.text("calculationView.localCalculationResult")
            value.stringValue = answer.value
            hint.stringValue = session.expressionBeforeFill != nil ? L.text("calculationView.typeAnOperatorZUndo") : L.text("calculationView.copyResultReuseAndContinue")
        } else if !session.results.rows.isEmpty {
            title.stringValue = L.text("searchSession.localCalculation")
            value.stringValue = L.text("calculationView.checkTheExpression")
            hint.stringValue = L.text("calculationView.pressToSelectTheResult")
        } else {
            title.stringValue = L.text("searchSession.localCalculation")
            value.stringValue = session.issue.isEmpty ? L.text("calculationView.enterAnExpression") : session.issue
            hint.stringValue = L.text("calculationView.useAndParenthesesFullWidth")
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
