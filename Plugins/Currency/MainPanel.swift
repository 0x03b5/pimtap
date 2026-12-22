import AppKit

final class MainPanel: PluginPanel, NSTextFieldDelegate {
    private let amount = NSTextField(string: "100")
    private let from = NSPopUpButton(), to = NSPopUpButton()
    private let answer = Style.label("—", size: 26, weight: .semibold)
    private let date = Style.label(size: 12, color: Style.muted)
    private var rates: ExchangeRates?
    private var result = ""
    private lazy var refresh = button(L.text("mainPanel.getRates"), x: 464, width: 120, primary: true) { [weak self] in self?.refreshRates() }
    private lazy var copyResult = button(L.text("actions.copyResult"), x: 354) { [weak self] in
        guard let self else { return }
        copy(result)
    }

    init() {
        super.init(height: 297)
        title = L.text("plugin.currency.title")
        label(L.text("mainPanel.enterAnAmountAndSelect"), y: 18)
        surface.install(amount, from, to, answer, date)
        amount.setAccessibilityLabel(L.text("mainPanel.amount"))
        amount.delegate = self
        amount.place(20, 54, 155, 28)
        initialFirstResponder = amount
        from.place(181, 52, 172, 31)
        to.place(408, 52, 176, 31)
        from.setAccessibilityLabel(L.text("mainPanel.fromCurrency"))
        to.setAccessibilityLabel(L.text("mainPanel.toCurrency"))
        populate(["USD", "CNY", "EUR", "GBP", "HKD", "JPY", "AUD", "CAD", "SGD", "KRW"])
        button("⇄", x: 360, y: 52, width: 40) { [weak self] in
            guard let self else { return }
            let old = from.indexOfSelectedItem
            from.selectItem(at: to.indexOfSelectedItem)
            to.selectItem(at: old)
            calculate()
        }.setAccessibilityLabel(L.text("mainPanel.swapCurrencies"))
        answer.place(20, 110, 560, 41)
        date.place(20, 157, 560, 22)
        label(L.text("mainPanel.convertOfflineAfterDownloadingRates"), y: 204).textColor = Style.muted
        status.place(20, 255, 326, 23)
        status.stringValue = L.text("mainPanel.sourceApiFrankfurterDev")
        copyResult.isEnabled = false
        submit = refresh.handler
    }

    private func populate(_ codes: [String]) {
        for picker in [from, to] {
            let selected = picker.selectedItem?.representedObject as? String ?? (picker === from ? "USD" : "CNY")
            picker.removeAllItems()
            for code in codes {
                let name = Locale(identifier: L.language).localizedString(forCurrencyCode: code) ?? ""
                picker.addItem(withTitle: code + "  " + name)
                picker.lastItem?.representedObject = code
            }
            picker.selectItem(at: codes.firstIndex(of: selected) ?? -1)
            picker.target = self
            picker.action = #selector(calculate)
        }
    }

    func controlTextDidChange(_ obj: Notification) { calculate() }

    private var normalizedAmount: String {
        let separator = Locale.current.decimalSeparator ?? "."
        return amount.stringValue.replacingOccurrences(of: separator, with: ".")
    }

    private func localizedDates(_ raw: String) -> String {
        let format = Date.ISO8601FormatStyle().year().month().day()
        var display = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: L.locale)
        display.timeZone = TimeZone.gmt
        return raw.components(separatedBy: " / ").map { value in
            guard let date = try? format.parse(value) else { return value }
            return date.formatted(display)
        }.joined(separator: " / ")
    }

    @objc private func calculate() {
        result = ""
        answer.stringValue = "—"
        date.stringValue = ""
        copyResult.isEnabled = false
        guard let rates else { return }
        guard let source = from.selectedItem?.representedObject as? String, let target = to.selectedItem?.representedObject as? String,
              let conversion = rates.convert(normalizedAmount, from: source, to: target) else {
            date.stringValue = L.text("mainPanel.selectAvailableCurrenciesAndEnter")
            return
        }
        result = conversion.value.formatted(.number.grouping(.never).precision(.significantDigits(1...12)))
        answer.stringValue = result + " " + target
        date.stringValue = conversion.dates.isEmpty ? L.text("mainPanel.sameCurrency") : L.text("mainPanel.rateDate", localizedDates(conversion.dates))
        copyResult.isEnabled = true
    }

    private func refreshRates() {
        if task != nil {
            stop()
            refresh.title = L.text("mainPanel.updateRates")
            status.stringValue = L.text("mainPanel.updateStopped")
            return
        }
        status.stringValue = L.text("mainPanel.fetchingRates")
        refresh.title = L.text("mainPanel.stop")
        request(URLRequest(url: ExchangeRates.url)) { [weak self] response in
            guard let self else { return }
            refresh.title = L.text("mainPanel.updateRates")
            do {
                let table = try ExchangeRates(data: response.get())
                rates = table
                populate(table.codes)
                calculate()
                status.stringValue = L.text("mainPanel.apiFrankfurterDevCurrencies", table.codes.count)
            } catch { status.stringValue = rates == nil ? L.text("mainPanel.canTGetRatesTry") : L.text("mainPanel.updateFailedUsingRatesFrom") }
        }
    }
}
