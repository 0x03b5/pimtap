import Foundation
import Testing
@testable import PimTapKit

@Test func decimalOperationsHaveStableDisplayValues() throws {
    for (source, expected) in [("128 × 3.5", "448"), ("0.1 + 0.2", "0.3"), ("0.3-0.1-0.2", "0"),
                               ("－（１＋２）×３÷２", "-4.5"), ("-(-4 + 2) / +8", "0.25"), (".5+.125", "0.625"),
                               ("12 / 3 * (2+3) - 4", "16"), ("1/3 *3", "1"), ("12--5", "17"),
                               ("1/300000000000", "0.000000000003"), ("2/3", "0.666666666667"),
                               ("10000000000000000.3-10000000000000000", "0.3")] {
        #expect(try Calculation.evaluate(source).value == expected)
    }
    #expect(try Calculation.evaluate("2/3").approximate)
    #expect(try !Calculation.evaluate("7/8").approximate)
}

@Test func calculationLimitsKeepIncompleteAndUnsafeInputInert() {
    for input in ["", " ", "12+", "3.", ".", "()", "1/(4-4)", "a()", "#keyPath", "2**3", "1e7", "9^9^9", "1 2+4", "5(2)",
                  "(2)(3)", "1..2", "1=1", "−−−1", "3%", "3\n4", "3\u{202E}+2", "1/9999999999999", "1/0.0000000000001",
                  String(repeating: "(", count: 17)+"1"+String(repeating: ")", count: 17), String(repeating: "1+", count: 81)+"2",
                  "100000000000000000*10", "1000000000000000000", String(repeating: "2", count: 20_000)] {
        #expect(throws: Calculation.Problem.self) { try Calculation.evaluate(input) }
    }
    #expect(throws: Calculation.Problem.zero) { try Calculation.evaluate("1 / (3 - 3)") }
    #expect(throws: Calculation.Problem.incomplete) { try Calculation.evaluate("(1 + 3") }
    for term in ["2026-12-22", "2026-12", "12/22/2026", "2-3-24", "２０２６／１２／２２", "0.4.0", "2.3.4-beta", "123", "-400", "+56", "~/1/2", "/1/2", "a-123", "https://example.invalid/1+2", "400-888-1234",
                 "2026-", "2026-12-", "2026-0", "2026-12-2", "01-02", "12-22", "12/22", "123-456", "1.2.3-1", "12+", "1/0", "(3+4"] {
        #expect(Calculation.directResult(term) == nil)
    }
    for term in ["1024/16", "600÷10", "3.14 × 2", "１２＋１", "(5+4) / -3", "123 - 45", "12−22", "12÷22", "7-3", "(12-22)"] {
        #expect(Calculation.directResult(term) != nil)
    }
}

@MainActor @Test func localCalculationsUseNoProvidersOrLearningAndReturnSafely() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let finder = try #require(AppCatalog.application(at: AppCatalog.finder))
    store.update { $0.searchHome = false; $0.tabs[.chrome] = .direct; $0.editBinding(for: finder) { $0.alias = "1+1" } }
    let session = SearchSession(store: store)
    session.applications = [finder]
    var requested = false
    session.demandTabs = { scope in requested = scope != nil; return requested }
    session.start()
    session.type("128*3.5")
    #expect(!session.calculating)
    session.type("计算")
    #expect(session.results.selected?.object.destination == .category(.calculator))
    session.enter(.category(.calculator))
    session.type("0.1+0.2")
    #expect(!requested && session.calculating && !session.pending)
    let answer = try #require(session.results.selected)
    #expect(answer.title == "0.3")
    session.updateTabs([finder], pending: true, refresh: true)
    #expect(session.tabs.isEmpty && session.results.selected?.id == answer.id && !session.pending)
    let ranking = Learning(store)
    ranking.recordOpen(answer, query: session.query)
    #expect(ranking.count == 0 && !FileManager.default.fileExists(atPath: f.root.appendingPathComponent("ranking.key").path))
    session.fillCalculation()
    #expect(session.text == "0.3")
    session.undoCalculation()
    #expect(session.text == "0.1+0.2" && session.expressionBeforeFill == nil)
    session.type("5/0")
    #expect(session.results.selected == nil && session.issue == Calculation.Problem.zero.displayName)
    session.back()
    #expect(session.text == "计算" && !session.calculating)
    store.update { $0.directCalculation = true }
    session.type("1+1")
    #expect(session.results.selected?.id == finder.id && !session.calculating)
    session.type("1+2")
    #expect(!requested && session.calculating && session.results.selected?.title == "3")
    session.fillCalculation()
    #expect(session.scope == .category(.calculator) && session.text == "3")
    session.undoCalculation()
    #expect(session.scope == .root && session.text == "1+2" && session.history.isEmpty && session.expressionBeforeFill == nil)
    session.fillCalculation()
    session.type("3*2")
    #expect(session.expressionBeforeFill == nil)
    session.back()
    #expect(session.scope == .root && session.text == "1+2")
    for term in ["12+", "1/0", "1.2.3-1", "12-22", "123-456"] + (1...10).map({ String("2026-12-22".prefix($0)) }) {
        session.type(term)
        #expect(!session.calculating && requested)
    }
    session.close()
    #expect(session.text.isEmpty && session.expressionBeforeFill == nil && !session.calculating)
}
