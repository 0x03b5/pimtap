import AppKit

/// Share a lookup between the visible rows and the preview. The session owns
/// both successful and missing entries, including their in-memory URL keys.
@MainActor
final class TabIcons {
    private let reader: Favicons
    private var cache = [Favicons.Page: NSImage]()
    private var waiting = [Favicons.Page: [(NSImage) -> Void]]()
    private var job: Task<Void, Never>?
    private(set) var generation = UUID()

    init(support: URL) { reader = Favicons(support: support) }

    func clear() {
        guard job != nil || !cache.isEmpty else { return }
        generation = UUID()
        job?.cancel()
        job = nil
        cache.removeAll()
        waiting.removeAll()
    }

    func load(_ tab: Tab, apply: @escaping (NSImage) -> Void) {
        let page = Favicons.Page(tab)
        if let image = cache[page] { apply(image); return }
        waiting[page, default: []].append(apply)
        guard job == nil else { return }
        job = Task { [weak self, reader] in
            // Batch the visible cells into a single transaction per profile.
            while let self, !Task.isCancelled, !waiting.isEmpty {
                try? await Task.sleep(for: .milliseconds(25))
                guard !Task.isCancelled else { return }
                let pages = Set(waiting.keys.prefix(24))
                let work = Task.detached(priority: .utility) { reader.images(for: pages) }
                let images = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                if cache.count + pages.count > 96 { cache.removeAll() }
                for page in pages {
                    let badge = Icons.shared.browserIcon(page.browser)
                    let icon = images[page].map { Self.compose($0, badge: badge) } ?? badge
                    cache[page] = icon
                    for update in waiting.removeValue(forKey: page) ?? [] { update(icon) }
                }
            }
            if !Task.isCancelled { self?.job = nil }
        }
    }

    private static func compose(_ image: CGImage, badge: NSImage) -> NSImage {
        let favicon = NSImage(cgImage: image, size: .zero)
        let scale = 86 / CGFloat(max(image.width, image.height))
        let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
        return NSImage(size: NSSize(width: 128, height: 128), flipped: false) { _ in
            let tile = NSBezierPath(roundedRect: NSRect(x: 5, y: 13, width: 110, height: 110), xRadius: 24, yRadius: 24)
            NSColor.white.setFill()
            tile.fill()
            NSColor.black.withAlphaComponent(0.11).setStroke()
            tile.lineWidth = 2
            tile.stroke()
            favicon.draw(in: NSRect(x: 60 - width / 2, y: 68 - height / 2, width: width, height: height))
            NSBezierPath(roundedRect: NSRect(x: 79, y: 2, width: 47, height: 47), xRadius: 13, yRadius: 13).fill()
            badge.draw(in: NSRect(x: 76, y: -1, width: 53, height: 53))
            return true
        }
    }
}
