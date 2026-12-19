import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings for the selected widget, the grid, and the look. Every change
/// goes to the draft and shows in the preview right away.
struct InspectorView: View {
    let layouts: HomeLayoutManager
    @Binding var selected: UUID?
    @Binding var tab: HomeEditorView.InspectorTab

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(HomeEditorView.InspectorTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 320)
            .padding(.vertical, 8)

            ScrollView {
                Group {
                    switch tab {
                    case .widget: WidgetInspector(layouts: layouts, selected: $selected)
                    case .layout: LayoutInspector(layouts: layouts)
                    case .appearance: AppearanceInspector(layouts: layouts)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 260)
    }
}

/// Two-column form row.
private struct Row<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .frame(width: 150, alignment: .trailing)
                .foregroundStyle(.secondary)
            content
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Widget

private struct WidgetInspector: View {
    let layouts: HomeLayoutManager
    @Binding var selected: UUID?

    var body: some View {
        if let id = selected,
           let widget = layouts.editingLayout.widgets.first(where: { $0.id == id }),
           let definition = WidgetRegistry.definition(widget.kind),
           let rect = layouts.rects(of: layouts.editingLayout)[id] {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(definition.title, systemImage: definition.symbol).font(.headline)
                    Spacer()
                    Button("Remove Widget", role: .destructive) {
                        selected = nil
                        layouts.remove(id)
                    }
                }
                Text(definition.summary).font(.caption).foregroundStyle(.secondary)
                Row(title: "Size") {
                    ForEach(definition.sizes) { size in
                        Button(size.title.components(separatedBy: " ").first ?? size.title) {
                            let points = HomeCanvas.points(for: size)
                            layouts.setRect(id, to: CGRect(origin: rect.origin, size: points))
                        }
                        .help(size.title)
                    }
                }
                .controlSize(.small)
                Row(title: "Position and size") {
                    NumberField(label: "X", value: rect.minX) { layouts.setRect(id, to: rect.offsetBy(dx: $0 - rect.minX, dy: 0)) }
                    NumberField(label: "Y", value: rect.minY) { layouts.setRect(id, to: rect.offsetBy(dx: 0, dy: $0 - rect.minY)) }
                    NumberField(label: "W", value: rect.width) { layouts.setRect(id, to: CGRect(origin: rect.origin, size: CGSize(width: $0, height: rect.height))) }
                    NumberField(label: "H", value: rect.height) { layouts.setRect(id, to: CGRect(origin: rect.origin, size: CGSize(width: rect.width, height: $0))) }
                }
                Row(title: "") {
                    let minimum = WidgetRegistry.minSize(for: widget.kind)
                    Text("Points on a \(Int(layouts.canvasSize.width))×\(Int(layouts.canvasSize.height)) canvas. Smallest: \(Int(minimum.width))×\(Int(minimum.height)).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Row(title: "Layer") {
                    Button("To Front") { layouts.moveLayer(id, .front) }
                    Button("Forward") { layouts.moveLayer(id, .forward) }
                    Button("Backward") { layouts.moveLayer(id, .backward) }
                    Button("To Back") { layouts.moveLayer(id, .back) }
                }
                .controlSize(.small)
                ForEach(definition.options) { option in
                    Row(title: option.title) {
                        control(for: option, widget: widget, definition: definition)
                    }
                }
            }
        } else {
            Text("Select a widget on the canvas to change its size, position, layer and settings, or add one from the library.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    private func binding<T>(_ widget: WidgetInstance, get: @escaping (WidgetInstance) -> T,
                            set: @escaping (inout WidgetInstance, T) -> Void) -> Binding<T> {
        Binding(
            get: { layouts.editingLayout.widgets.first { $0.id == widget.id }.map(get) ?? get(widget) },
            set: { value in
                guard var current = layouts.editingLayout.widgets.first(where: { $0.id == widget.id }) else { return }
                set(&current, value)
                layouts.update(current)
            }
        )
    }

    private func optionBinding(_ widget: WidgetInstance, _ definition: WidgetDefinition, _ key: String) -> Binding<WidgetOptionValue> {
        binding(widget) {
            WidgetConfigurationManager.value(key, of: $0, in: definition)
        } set: {
            WidgetConfigurationManager.set($1, for: key, on: &$0)
        }
    }

    @ViewBuilder
    private func control(for option: WidgetOption, widget: WidgetInstance, definition: WidgetDefinition) -> some View {
        let value = optionBinding(widget, definition, option.key)
        switch option.control {
        case .toggle:
            Toggle("", isOn: Binding(get: { value.wrappedValue.boolValue ?? false }, set: { value.wrappedValue = .bool($0) }))
                .labelsHidden()
        case .choice(let choices, _):
            Picker("", selection: Binding(get: { value.wrappedValue.stringValue ?? "" }, set: { value.wrappedValue = .string($0) })) {
                ForEach(choices, id: \.value) { Text($0.title).tag($0.value) }
            }
            .labelsHidden()
            .frame(width: 180)
        case .text(let placeholder, _):
            TextField(placeholder, text: Binding(get: { value.wrappedValue.stringValue ?? "" }, set: { value.wrappedValue = .string(String($0.prefix(40))) }))
                .frame(width: 200)
        case .timeZone:
            Picker("", selection: Binding(get: { value.wrappedValue.stringValue ?? "" }, set: { value.wrappedValue = .string($0) })) {
                ForEach(WidgetConfigurationManager.timeZones, id: \.id) { Text($0.title).tag($0.id) }
            }
            .labelsHidden()
            .frame(width: 200)
        case .number(let range, _):
            Stepper(value: Binding(get: { value.wrappedValue.intValue ?? range.lowerBound }, set: { value.wrappedValue = .int($0) }), in: range) {
                Text("\(value.wrappedValue.intValue ?? range.lowerBound)").monospacedDigit()
            }
        }
    }
}

/// A small numeric field that applies on Return or when it loses focus.
private struct NumberField: View {
    let label: String
    let value: CGFloat
    let apply: (CGFloat) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 3) {
            Text(label).foregroundStyle(.secondary)
            TextField("", text: $text)
                .frame(width: 46)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
        }
        .onAppear { text = "\(Int(value.rounded()))" }
        .onChange(of: value) { _, new in if !focused { text = "\(Int(new.rounded()))" } }
    }

    private func commit() {
        guard let number = Double(text.trimmingCharacters(in: .whitespaces)), Int(number) != Int(value.rounded()) else {
            text = "\(Int(value.rounded()))"
            return
        }
        apply(CGFloat(number))
    }
}

// MARK: - Layout

private struct LayoutInspector: View {
    let layouts: HomeLayoutManager

    private func bind<T>(_ keyPath: WritableKeyPath<HomeLayout, T>) -> Binding<T> {
        Binding(get: { layouts.editingLayout[keyPath: keyPath] }, set: { layouts.editingLayout[keyPath: keyPath] = $0 })
    }

    var body: some View {
        let layout = layouts.editingLayout
        VStack(alignment: .leading, spacing: 10) {
            Row(title: "Island width") {
                Picker("", selection: bind(\.width)) {
                    ForEach(HomeWidth.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                Text("\(Int(layout.canvasWidth)) pt").monospacedDigit().foregroundStyle(.secondary)
            }
            Row(title: "Canvas height") {
                Slider(value: Binding(get: { layout.resolvedCanvasHeight }, set: { layouts.setCanvasHeight($0) }),
                       in: HomeLayout.heightRange, step: 2)
                    .frame(width: 200)
                Text("\(Int(layout.resolvedCanvasHeight)) pt").monospacedDigit().foregroundStyle(.secondary)
            }
            Row(title: "") {
                Text("Taller adds room below. Too short for the widgets, or a different island width, scales the arrangement in proportion.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Row(title: "Spacing") {
                Slider(value: bind(\.spacing), in: HomeLayout.spacingRange, step: 1).frame(width: 200)
                Text("\(Int(layout.spacing)) pt between widgets").monospacedDigit().foregroundStyle(.secondary)
            }
            Row(title: "Padding inside widgets") {
                Picker("", selection: bind(\.density)) {
                    ForEach(HomeDensity.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
            }
            Row(title: "Placement") {
                Toggle("Snap to edges and neighbours", isOn: bind(\.snapping))
            }
            Row(title: "") {
                Toggle("Allow widgets to overlap", isOn: bind(\.overlapAllowed))
            }
            Row(title: "") {
                Text(layout.overlapAllowed
                     ? "Overlapping widgets are drawn in layer order (Widget › Layer, or right-click)."
                     : "A widget dropped on another moves to the nearest free space, keeping the spacing.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Row(title: "Tidy Up") {
                Picker("", selection: bind(\.alignment)) {
                    ForEach(HomeAlignment.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                Button("Tidy Up") { layouts.tidyUp() }
                    .help("Packs the widgets with even spacing, keeping their sizes and order, aligned as chosen")
            }
            Divider()
            Row(title: "Collapsed island") {
                Picker("Left of the notch", selection: bind(\.collapsedLeading)) {
                    ForEach(CompactItem.allCases) { Text($0.title).tag($0) }
                }
                .frame(width: 230)
            }
            Row(title: "") {
                Picker("Right of the notch", selection: bind(\.collapsedTrailing)) {
                    ForEach(CompactItem.allCases) { Text($0.title).tag($0) }
                }
                .frame(width: 230)
            }
            Row(title: "") {
                Text("Shown beside the notch when nothing else is going on. Music, events and other activities replace it while they run.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Appearance

private struct AppearanceInspector: View {
    let layouts: HomeLayoutManager

    private func bind<T>(_ keyPath: WritableKeyPath<HomeTheme, T>) -> Binding<T> {
        Binding(get: { layouts.editingLayout.theme[keyPath: keyPath] }, set: { layouts.editingLayout.theme[keyPath: keyPath] = $0 })
    }

    private func color(_ keyPath: WritableKeyPath<HomeTheme, StoredColor>) -> Binding<Color> {
        Binding(get: { layouts.editingLayout.theme[keyPath: keyPath].color },
                set: { layouts.editingLayout.theme[keyPath: keyPath] = StoredColor($0) })
    }

    var body: some View {
        let theme = layouts.editingLayout.theme
        VStack(alignment: .leading, spacing: 10) {
            Row(title: "Theme") {
                Menu("Apply a Starter Theme") {
                    ForEach(ThemeManager.starters) { starter in
                        Button(starter.name) { layouts.editingLayout.theme = starter.theme }
                    }
                }
                .fixedSize()
                Text("Fills in everything below; change any of it after.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Row(title: "Background") {
                Picker("", selection: bind(\.background)) {
                    ForEach(HomeBackgroundKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 280)
            }
            switch theme.background {
            case .none:
                EmptyView()
            case .color:
                Row(title: "Colour") { ColorPicker("", selection: color(\.backgroundColor), supportsOpacity: false).labelsHidden() }
            case .gradient:
                Row(title: "Gradient") {
                    ColorPicker("", selection: color(\.gradientStart), supportsOpacity: false).labelsHidden()
                    ColorPicker("", selection: color(\.gradientEnd), supportsOpacity: false).labelsHidden()
                    Slider(value: bind(\.gradientAngle), in: 0...360, step: 15) { Text("Angle") }.frame(width: 200)
                }
            case .image:
                Row(title: "Image") {
                    Button(theme.wallpaper == nil ? "Choose Image…" : "Change Image…", action: chooseImage)
                    Text(theme.wallpaper == nil ? "No image chosen" : "A copy is kept in FOXNOTCH's folder")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if theme.background != .none {
                Row(title: "Dim background") {
                    Slider(value: bind(\.backgroundDim), in: 0...0.8).frame(width: 200)
                }
            }
            Divider()
            Row(title: "Widget style") {
                Picker("", selection: bind(\.widgetStyle)) {
                    ForEach(WidgetBackgroundStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 280)
            }
            if theme.widgetStyle == .glass {
                Row(title: "Glass appearance") {
                    Picker("", selection: bind(\.glassAppearance)) {
                        ForEach(GlassAppearance.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                    Text(theme.glassAppearance == .system ? "Follows the island" : "Text and icons adapt")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Row(title: "Widget opacity") { Slider(value: bind(\.widgetOpacity), in: 0...0.4).frame(width: 200) }
            Row(title: "Corner radius") {
                Slider(value: bind(\.cornerRadius), in: 0...24, step: 1).frame(width: 200)
                Text("\(Int(theme.cornerRadius)) pt").monospacedDigit().foregroundStyle(.secondary)
            }
            Row(title: "Accent") { ColorPicker("", selection: color(\.accent), supportsOpacity: false).labelsHidden() }
            Row(title: "Font") {
                Picker("", selection: bind(\.fontDesign)) {
                    ForEach(HomeFontDesign.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().frame(width: 140)
                Slider(value: bind(\.fontScale), in: 0.85...1.25) { Text("Size") }.frame(width: 200)
            }
            Divider()
            Row(title: "Island glow") { Slider(value: bind(\.glowIntensity), in: 0...1).frame(width: 200) }
            Row(title: "Ambient light") {
                Slider(value: bind(\.ambientIntensity), in: 0...1).frame(width: 200)
                Text(theme.ambientIntensity == 0 ? "Off" : "Slow drifting light; uses a little CPU while open")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a background image for the home screen"
        guard panel.runModal() == .OK, let url = panel.url,
              let name = LayoutPersistenceManager.importWallpaper(from: url) else { return }
        layouts.editingLayout.theme.wallpaper = name
    }
}
