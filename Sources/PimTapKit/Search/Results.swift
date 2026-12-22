import Foundation

enum Selection: Equatable {
    case first, last, none, restore(String), onlyIfSole, preferredBrowser
}

struct Results {
    private(set) var rows: [Hit] = []
    private(set) var selectedID: String?
    private(set) var frozen = false
    private(set) var added = Set<String>()
    private var pending: Selection = .first
    var followsFirst: Bool { !frozen && pending == .first }
    var followsPreferredBrowser: Bool { pending == .preferredBrowser && selectedID != nil && action == 0 }
    var idToRestore: String? {
        if case .restore(let id) = pending { return id }
        return selectedID
    }
    private(set) var action = 0
    private(set) var generation = UUID()
    var numberSelectsOnly = false
    var selectedIndex: Int? { selectedID.flatMap { id in rows.firstIndex { $0.id == id } } }
    var selected: Item? { selectedIndex.map { rows[$0].item } }

    @discardableResult
    mutating func begin(_ selection: Selection = .first) -> UUID {
        self = Results()
        pending = selection
        return generation
    }

    mutating func freeze() { frozen = true }

    // An exact address can have several independent owners. Never choose one
    // implicitly. A prior explicit selection may still be restored by identity.
    mutating func mergeAddress(_ matches: [Hit], partial: Bool = false) {
        // An automatic browser choice follows settings. It must never become
        // a selection of a newly discovered tab or bookmark on return.
        let newPage = matches.first?.item.kind == .address
        if pending == .first && newPage { pending = .preferredBrowser }
        if pending == .preferredBrowser && (!newPage || partial) { select(nil) }
        if partial || (matches.count > 1 && !newPage) {
            numberSelectsOnly = true
            if pending == .first || pending == .last || pending == .onlyIfSole { pending = .none }
        }
        merge(matches, generation: generation)
    }

    mutating func mergeProjects(_ matches: [Hit], query: Query) {
        // Multiple editors can use different display names for the same directory.
        // An IDE heading or a better match on one name cannot decide which app to open.
        if let first = matches.first, let folder = first.item.object.project?.target {
            let title = first.item.index.primary
            let directory = first.item.title == folder.title ? title : Text.normalized(folder.title)
            if matches.dropFirst().contains(where: { hit in
                guard let other = hit.item.object.project?.target else { return false }
                if other.identity == folder.identity && other.id == folder.id { return true }
                guard !query.normalized.isEmpty, first.rank == hit.rank else { return false }
                let name = hit.item.index.primary
                return name == title || (hit.item.title == other.title ? name : Text.normalized(other.title)) == directory
            }) {
                numberSelectsOnly = true
                if pending == .first || pending == .last { pending = .none }
            }
        }
        merge(matches, generation: generation)
    }

    mutating func merge(_ ranked: [Hit], generation requested: UUID, complete: Bool = true, grouped: Bool = false) {
        guard requested == generation else { return }
        let old = rows
        let membership = Dictionary(ranked.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let protected = frozen ? old[...] : old.prefix(grouped ? 0 : 1)
        let kept = protected.compactMap { membership[$0.id] }
        let ids = Set(kept.map(\.id))
        rows = kept + ranked.filter { !ids.contains($0.id) }
        if !old.isEmpty && (!grouped || frozen) {
            added.formUnion(Set(rows.map(\.id)).subtracting(old.map(\.id)))
            added.formIntersection(membership.keys)
        }
        if let selectedID, membership[selectedID] == nil {
            select(nil)
            numberSelectsOnly = true
            return
        }
        // Unattended mixed searches follow the highest-priority source even
        // when it arrives late. Navigation and explicit restoration opt out.
        if grouped && followsFirst {
            selectedID = rows.first?.id
            return
        }
        guard selectedID == nil else { return }
        let next: String?
        switch pending {
        case .preferredBrowser:
            if rows.first?.item.kind == .address { selectedID = rows.first?.id }
            return
        case .first: next = rows.first?.id
        case .last: next = rows.last?.id
        case .none: next = nil
        case .restore(let id): next = membership[id]?.id
        case .onlyIfSole: next = complete && rows.count == 1 ? rows.first?.id : nil
        }
        if next != nil || complete { select(next) }
    }

    mutating func select(_ id: String?, user: Bool = false) {
        pending = .none
        selectedID = id
        action = 0
        if user { freeze() }
    }

    mutating func chooseAction(_ index: Int) {
        action = max(0, index)
        freeze()
    }

    mutating func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        let current = selectedIndex ?? (delta > 0 ? -1 : rows.count)
        let index = (current + delta + rows.count) % rows.count
        select(rows[index].id, user: true)
    }

    mutating func jumpToNew() {
        guard let id = rows.first(where: { added.contains($0.id) })?.id else { return }
        select(id, user: true)
        added.removeAll()
    }
}

struct ReturnPoint {
    let scope: Scope
    let text: String
    let selected: String?
    let scroll: CGFloat
    let expanded: Bool
    let fromPath: Bool
    let followsPreferredBrowser: Bool
}
