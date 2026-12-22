import AppKit

/// The percentage is the strength of the effect, never the opacity of the window or its text.
struct GlassAppearance: Equatable {
    static let standard = 70
    let percent: Int

    init(_ requested: Int?, solid: Bool = false, contrast: Bool = false) {
        let value = min(100, max(0, requested ?? Self.standard))
        percent = solid ? 0 : contrast ? min(value, 25) : value
    }

    private var amount: CGFloat { CGFloat(percent) / 100 }
    // Only vary the tint above the full-strength blur. Keep a contrast floor at 100%.
    var headerAlpha: CGFloat { 1 - 0.75 * amount }
    var contentAlpha: CGFloat { 1 - 0.50 * amount }
    var footerAlpha: CGFloat { 1 - 0.65 * amount }

    @MainActor static func current(_ percent: Int?) -> Self {
        let workspace = NSWorkspace.shared
        return Self(percent, solid: workspace.accessibilityDisplayShouldReduceTransparency,
                    contrast: workspace.accessibilityDisplayShouldIncreaseContrast)
    }
}

/// Use the existing launch illustrations for live feedback. A drag makes one disk write.
final class GlassSlider: NSSlider {
    private let store: PreferenceStore
    private weak var previews: SettingsChoices?
    private let valueLabel = Style.label(size: 12, weight: .medium)
    private let detail = Style.paragraph(size: 11.5, color: Style.muted)
    private var dragging = false

    init(store: PreferenceStore, previews: SettingsChoices) {
        self.store = store
        self.previews = previews
        super.init(frame: .zero)
        minValue = 0
        maxValue = 100
        isContinuous = true
        isEnabled = !store.readOnly
        target = self
        action = #selector(changed)
        setAccessibilityLabel(L.text("glassAppearance.glassTransparency"))
        valueLabel.alignment = .right
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        integerValue = GlassAppearance(store.value.glassTransparency).percent
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func add(to form: SettingsForm) {
        let title = Style.label(L.text("glassAppearance.glassTransparency"), size: 13, weight: .medium)
        form.install(title, detail, valueLabel)
        title.place(0, form.y, 174, 19)
        detail.place(0, form.y + 19, 196, 31)
        valueLabel.place(377, form.y + 5, 44, 23)
        form.button(L.text("glassAppearance.reset"), x: 431, width: 65, advance: 0) { [weak self] in
            self?.integerValue = GlassAppearance.standard
            self?.changed()
        }.isEnabled = isEnabled
        form.add(self, x: 201, width: 176, height: 32, advance: 56)
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        super.mouseDown(with: event)
        dragging = false
        changed()
    }

    @objc private func changed() {
        let value = Int(doubleValue.rounded())
        if !dragging && value != GlassAppearance(store.value.glassTransparency).percent {
            if !store.update({ $0.glassTransparency = value }) {
                integerValue = GlassAppearance(store.value.glassTransparency).percent
            }
        }
        refresh()
    }

    @objc private func refresh() {
        let value = Int(doubleValue.rounded())
        let glass = GlassAppearance.current(value)
        previews?.previewGlass = glass
        valueLabel.stringValue = (Double(value) / 100).formatted(.percent.locale(L.locale))
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            detail.stringValue = L.text("glassAppearance.reduceTransparencyIsOnUsing")
        } else if glass.percent != value {
            detail.stringValue = L.text("glassAppearance.increaseContrastLimitsTheEffect")
        } else {
            detail.stringValue = L.text("glassAppearance.slideRightForMoreTransparency")
        }
        setAccessibilityHelp(detail.stringValue)
    }
}
