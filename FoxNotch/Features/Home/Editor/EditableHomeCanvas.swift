import AppKit
import SwiftUI

/// The editor's canvas: the draft layout at the island's real size, where
/// widgets are dragged anywhere, resized from their edges and corner, and
/// layered. While a widget moves, only that widget's view updates (its
/// offset lives in its own state); the layout changes once, on release.
struct EditableHomeCanvas: View {
    let layouts: HomeLayoutManager
    let data: HomeDataHub
    @Binding var selected: UUID?
    /// Called when a widget dropped from the library has no room.
    let noRoom: (String) -> Void

    @FocusState private var focused: Bool

    var body: some View {
        let layout = layouts.editingLayout
        let canvas = HomeCanvas.size(for: layout)
        let rects = layouts.rects(of: layout)

        ZStack(alignment: .topLeading) {
            HomeBackground(theme: layout.theme)
                .frame(width: canvas.width, height: canvas.height)
                .clipShape(RoundedRectangle(cornerRadius: layout.theme.cornerRadius + 4, style: .continuous))
            // The canvas boundary, and a click on empty space deselects.
            RoundedRectangle(cornerRadius: layout.theme.cornerRadius + 4, style: .continuous)
                .strokeBorder(Theme.wash(0.18), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .contentShape(Rectangle())
                .frame(width: canvas.width, height: canvas.height)
                .onTapGesture {
                    selected = nil
                    focused = true
                }

            ForEach(layout.widgets) { widget in
                if let definition = WidgetRegistry.definition(widget.kind), let rect = rects[widget.id] {
                    EditableWidget(
                        instance: widget,
                        definition: definition,
                        layout: layout,
                        data: data,
                        rect: rect,
                        others: layout.widgets.compactMap { $0.id == widget.id ? nil : rects[$0.id] },
                        canvas: canvas,
                        isSelected: selected == widget.id,
                        select: {
                            selected = widget.id
                            focused = true
                        },
                        commit: { target in
                            withAnimation(.snappy(duration: 0.16)) {
                                _ = layouts.setRect(widget.id, to: target)
                            }
                        },
                        remove: {
                            if selected == widget.id { selected = nil }
                            layouts.remove(widget.id)
                        },
                        layer: { layouts.moveLayer(widget.id, $0) }
                    )
                }
            }
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
        // As on the island: light text on the user's own background.
        .modifier(DarkOnCustomBackground(active: layout.theme.background != .none))
        .dropDestination(for: String.self) { items, location in
            var added = false
            for item in items where item.hasPrefix("add:") {
                let kind = WidgetKind(String(item.dropFirst(4)))
                if let id = layouts.add(kind, near: location) {
                    selected = id
                    added = true
                } else {
                    noRoom(WidgetRegistry.definition(kind)?.title ?? "This widget")
                }
            }
            return added
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard let id = selected, let rect = rects[id] else { return .ignored }
            let step: CGFloat = press.modifiers.contains(.shift) ? 10 : 1
            let delta: CGSize = switch press.key {
            case .leftArrow: CGSize(width: -step, height: 0)
            case .rightArrow: CGSize(width: step, height: 0)
            case .upArrow: CGSize(width: 0, height: -step)
            default: CGSize(width: 0, height: step)
            }
            layouts.setRect(id, to: rect.offsetBy(dx: delta.width, dy: delta.height), coalesce: true)
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard let id = selected else { return .ignored }
            selected = nil
            layouts.remove(id)
            return .handled
        }
    }
}

/// One widget in the editor: drag to move, handles to resize, a remove
/// button and a layer menu. Widget content doesn't react to clicks while
/// editing, so dragging never presses a widget's own controls.
private struct EditableWidget: View {
    let instance: WidgetInstance
    let definition: WidgetDefinition
    let layout: HomeLayout
    let data: HomeDataHub
    let rect: CGRect
    let others: [CGRect]
    let canvas: CGSize
    let isSelected: Bool
    let select: () -> Void
    let commit: (CGRect) -> Void
    let remove: () -> Void
    let layer: (HomeLayoutManager.LayerMove) -> Void

    @State private var moveOffset: CGSize = .zero
    @State private var resizeDelta: CGSize = .zero
    @State private var isMoving = false
    @State private var isResizing = false
    @State private var snapEnabled = true

    private var minimum: CGSize { WidgetRegistry.minSize(for: instance.kind) }

    /// Where the widget is drawn right now (under the pointer).
    private var liveRect: CGRect {
        var live = rect
        if isMoving {
            live.origin.x = min(max(0, rect.minX + moveOffset.width), canvas.width - rect.width)
            live.origin.y = min(max(0, rect.minY + moveOffset.height), canvas.height - rect.height)
        }
        if isResizing {
            live.size.width = min(canvas.width - rect.minX, max(min(minimum.width, canvas.width), rect.width + resizeDelta.width))
            live.size.height = min(canvas.height - rect.minY, max(min(minimum.height, canvas.height), rect.height + resizeDelta.height))
        }
        return live
    }

    /// Where it will land on release (snapped unless ⌥ is held).
    private var landingRect: CGRect {
        var landing = liveRect
        if layout.snapping && snapEnabled {
            if isMoving { landing = HomeCanvas.snapMove(landing, to: others, spacing: layout.spacing, in: canvas) }
            if isResizing { landing = HomeCanvas.snapResize(landing, to: others, spacing: layout.spacing, in: canvas) }
        }
        return HomeCanvas.fit(landing, minimum: minimum, in: canvas)
    }

    var body: some View {
        let live = liveRect
        let active = isMoving || isResizing
        let landing = active ? landingRect : live
        let blocked = active && !layout.overlapAllowed && HomeCanvas.conflicts(landing, with: others, spacing: layout.spacing)
        let shape = RoundedRectangle(cornerRadius: layout.theme.cornerRadius, style: .continuous)

        ZStack(alignment: .topLeading) {
            if active {
                // Landing spot: accent when it fits, orange when it would
                // overlap (it then moves to the nearest free space).
                shape
                    .strokeBorder(blocked ? StatsPalette.warm : layout.theme.accent.color,
                                  style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .background(shape.fill((blocked ? StatsPalette.warm : layout.theme.accent.color).opacity(0.08)))
                    .frame(width: landing.width, height: landing.height)
                    .offset(x: landing.minX, y: landing.minY)
                    .allowsHitTesting(false)
            }

            WidgetCell(instance: instance, definition: definition, layout: layout, data: data, size: live.size)
                .equatable()
                .allowsHitTesting(false)
                .frame(width: live.width, height: live.height)
                .overlay {
                    shape.strokeBorder(isSelected ? layout.theme.accent.color : Theme.wash(0.22),
                                       style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: isSelected ? [] : [4, 3]))
                }
                .contentShape(shape)
                .scaleEffect(isMoving ? 1.03 : 1)
                .shadow(color: .black.opacity(isMoving ? 0.5 : 0), radius: isMoving ? 10 : 0, y: isMoving ? 4 : 0)
                .opacity(isMoving ? 0.92 : 1)
                .gesture(moveGesture)
                .onTapGesture(perform: select)
                .overlay(alignment: .topLeading) { removeButton }
                .overlay { if isSelected || isResizing { resizeHandles(size: live.size) } }
                .contextMenu { menu }
                .offset(x: live.minX, y: live.minY)
                .help("\(definition.title): drag to move, drag the edges to resize, ⌥ while dragging to turn off snapping")
        }
        .zIndex(isMoving || isResizing ? 1 : 0)
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if !isMoving {
                    isMoving = true
                    select()
                }
                snapEnabled = !NSEvent.modifierFlags.contains(.option)
                moveOffset = value.translation
            }
            .onEnded { _ in
                let target = landingRect
                commit(target)
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isMoving = false
                    moveOffset = .zero
                }
            }
    }

    private func resizeGesture(horizontal: Bool, vertical: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                if !isResizing {
                    isResizing = true
                    select()
                }
                snapEnabled = !NSEvent.modifierFlags.contains(.option)
                resizeDelta = CGSize(width: horizontal ? value.translation.width : 0,
                                     height: vertical ? value.translation.height : 0)
            }
            .onEnded { _ in
                let target = landingRect
                commit(target)
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isResizing = false
                    resizeDelta = .zero
                }
            }
    }

    @ViewBuilder
    private func resizeHandles(size: CGSize) -> some View {
        let accent = layout.theme.accent.color
        ZStack(alignment: .topLeading) {
            // Right edge
            Capsule().fill(accent)
                .frame(width: 4, height: min(22, size.height * 0.4))
                .frame(width: 12, height: max(24, size.height * 0.5))
                .contentShape(Rectangle())
                .gesture(resizeGesture(horizontal: true, vertical: false))
                .offset(x: size.width - 6, y: (size.height - max(24, size.height * 0.5)) / 2)
                .pointerStyle(.frameResize(position: .trailing))
            // Bottom edge
            Capsule().fill(accent)
                .frame(width: min(22, size.width * 0.4), height: 4)
                .frame(width: max(24, size.width * 0.5), height: 12)
                .contentShape(Rectangle())
                .gesture(resizeGesture(horizontal: false, vertical: true))
                .offset(x: (size.width - max(24, size.width * 0.5)) / 2, y: size.height - 6)
                .pointerStyle(.frameResize(position: .bottom))
            // Corner
            Circle().fill(accent)
                .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                .frame(width: 12, height: 12)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
                .gesture(resizeGesture(horizontal: true, vertical: true))
                .offset(x: size.width - 12, y: size.height - 12)
                .pointerStyle(.frameResize(position: .bottomTrailing))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private var removeButton: some View {
        Button(action: remove) {
            Image(systemName: "minus.circle.fill")
                .font(.system(size: 15, weight: .bold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Color(white: 0.35))
        }
        .buttonStyle(.plain)
        .offset(x: -5, y: -5)
        .help("Remove \(definition.title)")
    }

    @ViewBuilder private var menu: some View {
        Button("Bring to Front") { layer(.front) }
        Button("Bring Forward") { layer(.forward) }
        Button("Send Backward") { layer(.backward) }
        Button("Send to Back") { layer(.back) }
        Divider()
        Button("Remove \(definition.title)", role: .destructive, action: remove)
    }
}

extension WidgetCell: Equatable {
    /// Redrawn only when what it shows changes (not while it is dragged).
    nonisolated static func == (lhs: WidgetCell, rhs: WidgetCell) -> Bool {
        MainActor.assumeIsolated {
            lhs.instance == rhs.instance && lhs.size == rhs.size && lhs.layout.theme == rhs.layout.theme
                && lhs.layout.density == rhs.layout.density && lhs.data === rhs.data
        }
    }
}
