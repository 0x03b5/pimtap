import CoreGraphics

/// All placements use top-left coordinates. Keep the controls reachable even
/// when the selection fills the display and some overlap is unavoidable.
struct CaptureLayout {
    let safe: CGRect
    let selection: CGRect

    func actions(_ size: CGSize) -> CGRect {
        let x = selection.midX - size.width / 2
        let y = selection.midY - size.height / 2
        return fit(size, [CGPoint(x: x, y: selection.maxY + 12),
                          CGPoint(x: x, y: selection.minY - size.height - 12),
                          CGPoint(x: selection.maxX + 12, y: y),
                          CGPoint(x: selection.minX - size.width - 12, y: y)])
    }

    func modes(_ size: CGSize, avoiding bars: [CGRect]) -> CGRect {
        let x = safe.midX - size.width / 2
        let y = safe.maxY - size.height
        return fit(size, [CGPoint(x: x, y: safe.minY), CGPoint(x: x, y: y),
                          safe.origin, CGPoint(x: safe.maxX - size.width, y: safe.minY)], avoiding: bars)
    }

    func colors(_ size: CGSize, button: CGPoint, bar: CGRect, modes: CGRect) -> CGRect {
        let x = button.x - size.width / 2
        let above = CGPoint(x: x, y: bar.minY - size.height - 8)
        let below = CGPoint(x: x, y: bar.maxY + 8)
        let outward = bar.midY < selection.midY ? [above, below] : [below, above]
        return fit(size, outward, avoiding: [bar, modes])
    }

    func badge(_ size: CGSize, avoiding bars: [CGRect]) -> CGRect {
        let x = selection.minX
        return fit(size, [CGPoint(x: x, y: selection.minY - size.height - 7),
                          CGPoint(x: x, y: selection.maxY + 7),
                          CGPoint(x: x + 7, y: selection.minY + 7)], avoiding: bars)
    }

    private func fit(_ size: CGSize, _ preferred: [CGPoint], avoiding bars: [CGRect] = []) -> CGRect {
        let right = safe.maxX - size.width, bottom = safe.maxY - size.height
        var candidates = preferred
        if !bars.isEmpty {
            for bar in bars {
                for y in [bar.minY - size.height - 8, bar.maxY + 8] {
                    candidates.append(CGPoint(x: preferred[0].x, y: y))
                }
            }
            candidates += [safe.origin, CGPoint(x: right, y: safe.minY),
                           CGPoint(x: safe.minX, y: bottom), CGPoint(x: right, y: bottom)]
        }
        var best = CGRect.zero
        var leastOverlap = CGFloat.infinity
        for p in candidates {
            let rect = CGRect(x: max(safe.minX, min(right, floor(p.x))),
                              y: max(safe.minY, min(bottom, floor(p.y))), width: size.width, height: size.height)
            let overlap = rect.intersection(selection.insetBy(dx: -5, dy: -5))
            var area = overlap.isNull ? 0 : overlap.width * overlap.height
            if bars.contains(where: { rect.insetBy(dx: -5, dy: -5).intersects($0) }) { area += size.width * size.height + 1 }
            if area == 0 { return rect }
            if area < leastOverlap { leastOverlap = area; best = rect }
        }
        return best
    }
}
