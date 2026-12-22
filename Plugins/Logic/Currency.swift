import Foundation

struct ExchangeRates {
    static let url = URL(string: "https://api.frankfurter.dev/v2/rates?base=USD")!
    private struct Row: Decodable {
        let base, quote, date: String
        let rate: Decimal
    }
    private var rates = [String: Row]()
    var codes: [String] { rates.keys.sorted() }

    init(data: Data) throws {
        let rows = try JSONDecoder().decode([Row].self, from: data)
        // The feed also carries non-currency instruments. Only list known ISO codes.
        let currencies = Set(Locale.Currency.isoCurrencies.map(\.identifier))
        for row in rows where row.quote != "USD" && currencies.contains(row.quote) {
            guard row.base == "USD",
                  row.rate > 0, row.date.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}/) != nil,
                  rates[row.quote] == nil else { throw URLError(.cannotParseResponse) }
            rates[row.quote] = row
        }
        guard !rates.isEmpty else { throw URLError(.cannotParseResponse) }
        rates["USD"] = Row(base: "USD", quote: "USD", date: "", rate: 1)
    }

    func convert(_ text: String, from: String, to: String) -> (value: Decimal, dates: String)? {
        guard let source = rates[from], let target = rates[to], text.utf8.count <= 24,
              text.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil, let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let value = from == to ? amount : amount * target.rate / source.rate
        guard !value.isNaN else { return nil }
        let dates = Set([source.date, target.date]).subtracting([""]).sorted().joined(separator: " / ")
        return (value, dates)
    }
}
