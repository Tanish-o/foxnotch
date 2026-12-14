import CoreGraphics
import Foundation

/// Geometry of the free-positioning home screen canvas: sizes, snapping,
/// overlap checks, finding free space and tidying. Pure functions in
/// points; the model stores widget frames as fractions of the canvas.
enum HomeCanvas {
    /// Reference cell behind the size presets (Small = one cell).
    static let cell = CGSize(width: 88, height: 60)
    static let presetGap: CGFloat = 8
    /// Distance within which a dragged edge snaps to a target.
    static let snapThreshold: CGFloat = 6

    static func size(for layout: HomeLayout) -> CGSize {
        CGSize(width: layout.canvasWidth, height: layout.resolvedCanvasHeight)
    }

    /// Points for a size preset.
    static func points(for size: WidgetSize) -> CGSize {
        let span = size.span
        return CGSize(width: CGFloat(span.columns) * cell.width + CGFloat(span.columns - 1) * presetGap,
                      height: CGFloat(span.rows) * cell.height + CGFloat(span.rows - 1) * presetGap)
    }

    /// The smallest a widget can be: 80% of its smallest preset, so its
    /// content still fits.
    static func minSize(for sizes: [WidgetSize]) -> CGSize {
        let points = sizes.map(points(for:))
        let width = points.map(\.width).min() ?? cell.width
        let height = points.map(\.height).min() ?? cell.height
        return CGSize(width: max(60, (width * 0.8).rounded()), height: max(44, (height * 0.8).rounded()))
    }

    // MARK: Fitting

    /// A rect at least `minimum` and at most the canvas, moved inside it.
    static func fit(_ rect: CGRect, minimum: CGSize, in canvas: CGSize) -> CGRect {
        var result = rect.standardized
        result.size.width = min(canvas.width, max(min(minimum.width, canvas.width), result.width))
        result.size.height = min(canvas.height, max(min(minimum.height, canvas.height), result.height))
        result.origin.x = min(max(0, result.minX), canvas.width - result.width)
        result.origin.y = min(max(0, result.minY), canvas.height - result.height)
        return result.integral
    }

    // MARK: Overlap

    /// True when `rect` overlaps another, or comes closer than `spacing`.
    static func conflicts(_ rect: CGRect, with others: [CGRect], spacing: CGFloat) -> Bool {
        let limit = spacing - 0.5
        return others.contains { other in
            let gapX = max(rect.minX, other.minX) - min(rect.maxX, other.maxX)
            let gapY = max(rect.minY, other.minY) - min(rect.maxY, other.maxY)
            return gapX < limit && gapY < limit
        }
    }

    /// The free position nearest to `rect` for a widget of its size (edges
    /// of neighbours first, then an 8-pt grid); nil if there is no room.
    static func nearestFree(for rect: CGRect, avoiding others: [CGRect], spacing: CGFloat, in canvas: CGSize) -> CGRect? {
        let size = rect.size
        guard size.width <= canvas.width, size.height <= canvas.height else { return nil }
        if !conflicts(rect, with: others, spacing: spacing),
           rect.minX >= 0, rect.minY >= 0, rect.maxX <= canvas.width, rect.maxY <= canvas.height {
            return rect
        }
        var xs: Set<CGFloat> = [rect.minX, 0, canvas.width - size.width]
        var ys: Set<CGFloat> = [rect.minY, 0, canvas.height - size.height]
        for other in others {
            xs.formUnion([other.maxX + spacing, other.minX - spacing - size.width, other.minX, other.maxX - size.width])
            ys.formUnion([other.maxY + spacing, other.minY - spacing - size.height, other.minY, other.maxY - size.height])
        }
        for x in stride(from: CGFloat(0), through: canvas.width - size.width, by: 8) { xs.insert(x) }
        for y in stride(from: CGFloat(0), through: canvas.height - size.height, by: 8) { ys.insert(y) }

        var best: CGRect?
        var bestDistance = CGFloat.infinity
        for x in xs where x >= 0 && x + size.width <= canvas.width + 0.01 {
            for y in ys where y >= 0 && y + size.height <= canvas.height + 0.01 {
                let distance = (x - rect.minX) * (x - rect.minX) + (y - rect.minY) * (y - rect.minY)
                // Equally near: the higher, then the further left, wins.
                let better = distance < bestDistance - 0.01
                    || (abs(distance - bestDistance) <= 0.01 && best.map { (y, x) < ($0.minY, $0.minX) } ?? true)
                guard better else { continue }
                let candidate = CGRect(origin: CGPoint(x: x, y: y), size: size)
                if !conflicts(candidate, with: others, spacing: spacing) {
                    best = candidate
                    bestDistance = distance
                }
            }
        }
        return best
    }

    // MARK: Snapping

    /// Moves `rect` so its edges line up with the canvas edges and centre,
    /// and with neighbours' edges or the spacing gap beside them.
    static func snapMove(_ rect: CGRect, to others: [CGRect], spacing: CGFloat, in canvas: CGSize) -> CGRect {
        let w = rect.width, h = rect.height
        var xTargets: [CGFloat] = [0, canvas.width - w, (canvas.width - w) / 2]
        var yTargets: [CGFloat] = [0, canvas.height - h, (canvas.height - h) / 2]
        for other in others {
            xTargets += [other.minX, other.maxX - w, other.maxX + spacing, other.minX - spacing - w, other.midX - w / 2]
            yTargets += [other.minY, other.maxY - h, other.maxY + spacing, other.minY - spacing - h, other.midY - h / 2]
        }
        var result = rect
        result.origin.x = nearest(rect.minX, in: xTargets) ?? rect.minX
        result.origin.y = nearest(rect.minY, in: yTargets) ?? rect.minY
        return result
    }

    /// Snaps the right and bottom edges of a widget being resized.
    static func snapResize(_ rect: CGRect, to others: [CGRect], spacing: CGFloat, in canvas: CGSize) -> CGRect {
        var right: [CGFloat] = [canvas.width]
        var bottom: [CGFloat] = [canvas.height]
        for other in others {
            right += [other.minX - spacing, other.maxX, other.minX]
            bottom += [other.minY - spacing, other.maxY, other.minY]
        }
        var result = rect
        if let edge = nearest(rect.maxX, in: right) { result.size.width = edge - rect.minX }
        if let edge = nearest(rect.maxY, in: bottom) { result.size.height = edge - rect.minY }
        return result
    }

    private static func nearest(_ value: CGFloat, in targets: [CGFloat]) -> CGFloat? {
        var best: CGFloat?
        var distance = snapThreshold
        for target in targets where abs(target - value) <= distance {
            distance = abs(target - value)
            best = target
        }
        return best
    }

    // MARK: Arranging

    /// Places a widget of `size` near `point` (its centre), or at the first
    /// free spot when no point is given. With overlap allowed it goes
    /// exactly where asked. Nil when there is no room.
    static func place(_ size: CGSize, near point: CGPoint?, avoiding others: [CGRect], spacing: CGFloat,
                      allowsOverlap: Bool, in canvas: CGSize) -> CGRect? {
        let size = CGSize(width: min(size.width, canvas.width), height: min(size.height, canvas.height))
        if let point {
            let wanted = fit(CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
                             minimum: size, in: canvas)
            return allowsOverlap ? wanted : nearestFree(for: wanted, avoiding: others, spacing: spacing, in: canvas)
        }
        if let spot = firstFree(size, avoiding: others, spacing: spacing, in: canvas) { return spot }
        return allowsOverlap ? CGRect(origin: .zero, size: size) : nil
    }

    /// The top-most, then left-most free spot: tight against the canvas
    /// edges and neighbours (with the spacing), else on a 4-pt grid.
    static func firstFree(_ size: CGSize, avoiding others: [CGRect], spacing: CGFloat, in canvas: CGSize) -> CGRect? {
        guard size.width <= canvas.width, size.height <= canvas.height else { return nil }
        var xs: Set<CGFloat> = [0]
        var ys: Set<CGFloat> = [0]
        for other in others {
            xs.insert(other.maxX + spacing)
            ys.insert(other.maxY + spacing)
        }
        for x in stride(from: CGFloat(0), through: canvas.width - size.width, by: 4) { xs.insert(x) }
        for y in stride(from: CGFloat(0), through: canvas.height - size.height, by: 4) { ys.insert(y) }
        let sortedX = xs.filter { $0 >= 0 && $0 + size.width <= canvas.width + 0.01 }.sorted()
        for y in ys.filter({ $0 >= 0 && $0 + size.height <= canvas.height + 0.01 }).sorted() {
            for x in sortedX {
                let candidate = CGRect(origin: CGPoint(x: x, y: y), size: size)
                if !conflicts(candidate, with: others, spacing: spacing) { return candidate }
            }
        }
        return nil
    }

    /// Tidy Up: keeps every widget's size, packs them top-left in reading
    /// order with the layout's spacing, then aligns the group. Widgets
    /// that don't fit keep their place.
    static func tidy(_ rects: [CGRect], spacing: CGFloat, alignment: HomeAlignment, in canvas: CGSize) -> [CGRect] {
        let order = rects.indices.sorted {
            let a = rects[$0], b = rects[$1]
            if abs(a.minY - b.minY) > 12 { return a.minY < b.minY }
            return a.minX < b.minX
        }
        var placed: [Int: CGRect] = [:]
        for index in order {
            if let spot = firstFree(rects[index].size, avoiding: Array(placed.values), spacing: spacing, in: canvas) {
                placed[index] = spot
            }
        }
        let union = placed.values.reduce(CGRect.null) { $0.union($1) }
        let shift: CGFloat = switch alignment {
        case .leading: 0
        case .center: union.isNull ? 0 : ((canvas.width - union.width) / 2 - union.minX).rounded()
        case .trailing: union.isNull ? 0 : canvas.width - union.maxX
        }
        return rects.indices.map { placed[$0]?.offsetBy(dx: shift, dy: 0) ?? rects[$0] }
    }
}

extension HomeLayout {
    var canvasWidth: Double { width == .wide ? 700 : 580 }

    /// Layouts saved before free positioning (and the grid-defined starter
    /// presets) get each widget's frame from where the grid put it, so the
    /// arrangement looks the same. Already-positioned widgets are kept.
    func migrated() -> HomeLayout {
        guard canvasHeight == nil || widgets.contains(where: { $0.frame == nil }) else { return self }
        var layout = self
        let unplaced = widgets.filter { $0.frame == nil }
        if canvasHeight != nil {
            // A positioned layout with a few new, unplaced widgets: give
            // each the first free spot (or the top-left corner).
            let canvas = HomeCanvas.size(for: self)
            var taken = widgets.compactMap { $0.frame?.rect(in: canvas) }
            for index in layout.widgets.indices where layout.widgets[index].frame == nil {
                let size = HomeCanvas.points(for: layout.widgets[index].size)
                let rect = HomeCanvas.firstFree(size, avoiding: taken, spacing: CGFloat(spacing), in: canvas)
                    ?? CGRect(origin: .zero, size: CGSize(width: min(size.width, canvas.width), height: min(size.height, canvas.height)))
                taken.append(rect)
                layout.widgets[index].frame = WidgetFrame(rect, in: canvas)
            }
            return layout
        }
        let canvas = CGSize(width: canvasWidth, height: Self.gridHeight(rows: rows, density: density, spacing: spacing))
        layout.canvasHeight = canvas.height
        guard !unplaced.isEmpty else { return layout }

        let gap = CGFloat(spacing)
        let packed = HomeGridPacker.pack(unplaced, columns: columns, rows: rows)
        let columnWidth = (canvas.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let rowHeight = CGFloat(density.rowHeight)
        let usedWidth = packed.usedColumns > 0 ? CGFloat(packed.usedColumns) * (columnWidth + gap) - gap : 0
        let offset: CGFloat = switch alignment {
        case .leading: 0
        case .center: (canvas.width - usedWidth) / 2
        case .trailing: canvas.width - usedWidth
        }
        var taken = widgets.compactMap { $0.frame?.rect(in: canvas) }
        for index in layout.widgets.indices where layout.widgets[index].frame == nil {
            let widget = layout.widgets[index]
            var rect: CGRect
            if let cell = packed.placements[widget.id] {
                rect = CGRect(x: offset + CGFloat(cell.column) * (columnWidth + gap),
                              y: CGFloat(cell.row) * (rowHeight + gap),
                              width: CGFloat(cell.columns) * columnWidth + CGFloat(cell.columns - 1) * gap,
                              height: CGFloat(cell.rows) * rowHeight + CGFloat(cell.rows - 1) * gap)
            } else {
                // Didn't fit the old grid (it was hidden): give it a free
                // spot if there is one, otherwise the top-left corner.
                let size = HomeCanvas.points(for: widget.size)
                rect = HomeCanvas.firstFree(size, avoiding: taken, spacing: gap, in: canvas)
                    ?? CGRect(origin: .zero, size: CGSize(width: min(size.width, canvas.width), height: min(size.height, canvas.height)))
            }
            taken.append(rect)
            layout.widgets[index].frame = WidgetFrame(rect, in: canvas)
        }
        return layout
    }
}
