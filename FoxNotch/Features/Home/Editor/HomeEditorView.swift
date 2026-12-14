import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The editor: widget library on the left, a live preview of the home
/// screen at its real size in the middle, and an inspector for the
/// selected widget, the grid and the look.
struct HomeEditorView: View {
    let feature: HomeFeature
    let close: () -> Void
    let cancel: () -> Void

    @State private var selected: UUID?
    @State private var inspector: InspectorTab = .widget
    @State private var notice: String?

    enum InspectorTab: String, CaseIterable, Identifiable {
        case widget = "Widget", layout = "Layout", appearance = "Appearance"
        var id: String { rawValue }
    }

    private var layouts: HomeLayoutManager { feature.layouts }

    var body: some View {
        VStack(spacing: 0) {
            EditorToolbar(layouts: layouts, close: close, cancel: cancel, deselect: { selected = nil })
            Divider()
            HStack(spacing: 0) {
                WidgetGalleryView(feature: feature, add: add)
                    .frame(width: 290)
                Divider()
                VStack(spacing: 0) {
                    PreviewPane(feature: feature, selected: $selected, notice: $notice)
                    Divider()
                    InspectorView(layouts: layouts, selected: $selected, tab: $inspector)
                }
            }
        }
        .frame(minWidth: 980, minHeight: 640)
        .onAppear { feature.data.demand("editor", needs: layouts.editingLayout.dataNeeds, interval: 2) }
        .onChange(of: layouts.editingLayout.dataNeeds) { _, needs in feature.data.demand("editor", needs: needs, interval: 2) }
        .onChange(of: selected) { _, id in if id != nil { inspector = .widget } }
        .onDisappear { feature.data.release("editor") }
    }

    private func add(_ kind: WidgetKind) {
        if let id = layouts.add(kind) {
            selected = id
            inspector = .widget
        } else {
            notice = PreviewPane.noRoomText(WidgetRegistry.definition(kind)?.title ?? "This widget")
        }
    }
}

// MARK: - Toolbar

private struct EditorToolbar: View {
    let layouts: HomeLayoutManager
    let close: () -> Void
    let cancel: () -> Void
    let deselect: () -> Void

    @State private var renaming = false
    @State private var name = ""
    @State private var confirmDelete = false
    @State private var confirmReset = false

    var body: some View {
        HStack(spacing: 10) {
            Picker("Home screen", selection: Binding(
                get: { layouts.editing.activeID },
                set: { deselect(); layouts.selectLayout($0) }
            )) {
                ForEach(layouts.editing.layouts) { Text($0.name).tag($0.id) }
            }
            .frame(width: 250)

            Menu {
                Button("Rename…") {
                    name = layouts.editingLayout.name
                    renaming = true
                }
                Button("Duplicate") {
                    deselect()
                    layouts.duplicateLayout()
                }
                Menu("New From Starter") {
                    ForEach(HomePresets.starters) { starter in
                        Button(starter.name) {
                            deselect()
                            layouts.addLayout(from: starter)
                        }
                    }
                }
                Divider()
                Button("Delete…") { confirmDelete = true }
                    .disabled(!layouts.canDeleteLayout)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Rename, duplicate, create or delete home screens")

            Button("Reset Layout…") { confirmReset = true }

            Divider().frame(height: 18)

            Button { layouts.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!layouts.canUndo)
                .help("Undo")
            Button { layouts.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!layouts.canRedo)
                .help("Redo")

            Spacer()

            if layouts.hasUnsavedChanges {
                Text("Unsaved changes")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Cancel", action: cancel)
                .help("Close without saving")
            Button("Save") { layouts.save() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!layouts.hasUnsavedChanges)
            Button("Done", action: close)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .alert("Rename Home Screen", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Rename") { layouts.renameLayout(name) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(layouts.editingLayout.name)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                deselect()
                layouts.deleteLayout()
            }
        } message: {
            Text("It is removed when you save. Undo or Cancel brings it back.")
        }
        .confirmationDialog("Reset “\(layouts.editingLayout.name)” to the FOXNOTCH default?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                deselect()
                layouts.resetLayoutToDefault()
            }
        } message: {
            Text("Replaces this home screen's widgets, positions and look with the defaults. Undo brings yours back; nothing changes until you save.")
        }
    }
}

// MARK: - Library

/// The widget gallery, like the one on iPhone and in macOS's Edit Widgets:
/// live previews of every widget, grouped by category. Click a widget to
/// add it, or drag it onto the home screen where you want it.
private struct WidgetGalleryView: View {
    let feature: HomeFeature
    let add: (WidgetKind) -> Void
    @State private var search = ""

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Widgets")
                    .font(.headline)
                TextField("Search widgets", text: $search)
                    .textFieldStyle(.roundedBorder)
            }
            .padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16, pinnedViews: []) {
                    ForEach(WidgetCategory.allCases.filter { $0 != .apple }) { category in
                        let widgets = matching(WidgetLibrary.widgets(in: category))
                        if !widgets.isEmpty {
                            Text(category.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(widgets) { definition in
                                    GalleryTile(definition: definition, feature: feature, add: add)
                                }
                            }
                        }
                    }
                    if search.isEmpty {
                        Text(WidgetCategory.apple.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        AppleWidgetsNote()
                    }
                }
                .padding(12)
            }
        }
        .background(.background)
        .onAppear { feature.data.demand("gallery", needs: Self.allNeeds, interval: 3) }
        .onDisappear { feature.data.release("gallery") }
    }

    private func matching(_ widgets: [WidgetDefinition]) -> [WidgetDefinition] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return widgets }
        return widgets.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.summary.localizedCaseInsensitiveContains(query) }
    }

    /// The previews show real readings, so the gallery asks for every
    /// reading a widget uses (only while the editor is open).
    private static var allNeeds: Set<HomeDataNeed> {
        WidgetCategory.allCases.reduce(into: []) { needs, category in
            for definition in WidgetLibrary.widgets(in: category) where definition.availability.isAvailable {
                needs.formUnion(definition.needs)
            }
        }
    }
}

/// One widget in the gallery: a live preview on the island's black, its
/// name, and a + badge on hover. Click adds it; dragging places it.
private struct GalleryTile: View {
    let definition: WidgetDefinition
    let feature: HomeFeature
    let add: (WidgetKind) -> Void
    @State private var hovering = false

    private static let tileHeight: CGFloat = 78

    var body: some View {
        let available = definition.availability.isAvailable
        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.surface)
                preview
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if available, hovering {
                    Image(systemName: "plus.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.green)
                        .font(.system(size: 18))
                        .shadow(radius: 2)
                        .offset(x: 5, y: -5)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(height: Self.tileHeight)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(hovering && available ? Color.accentColor : Color.secondary.opacity(0.25),
                                  lineWidth: hovering && available ? 1.5 : 0.5)
            }
            Text(definition.title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            if !available {
                Text("Unavailable")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(available ? 1 : 0.55)
        .contentShape(Rectangle())
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
        .onTapGesture { if available { add(definition.kind) } }
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(definition.title)
        .accessibilityHint(available ? "Adds the widget to the home screen" : helpText)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if available { add(definition.kind) } }
        .modifier(LibraryDrag(definition: definition))
    }

    private var helpText: String {
        switch definition.availability {
        case .available: "\(definition.summary)\nClick to add, or drag onto the home screen."
        case .unavailable(let reason): "Unavailable: \(reason)"
        }
    }

    @ViewBuilder
    private var preview: some View {
        if definition.availability.isAvailable {
            let size = HomeCanvas.points(for: definition.defaultSize)
            GeometryReader { proxy in
                let scale = min(proxy.size.width / size.width, proxy.size.height / size.height, 1)
                WidgetCell(
                    instance: WidgetInstance(kind: definition.kind, size: definition.defaultSize),
                    definition: definition,
                    layout: feature.layouts.editingLayout,
                    data: feature.data,
                    size: size
                )
                .frame(width: size.width, height: size.height)
                .scaleEffect(scale)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .allowsHitTesting(false)
            }
        } else {
            Image(systemName: definition.symbol)
                .font(.system(size: 24))
                .foregroundStyle(Theme.primaryText.opacity(0.5))
        }
    }
}

private struct LibraryDrag: ViewModifier {
    let definition: WidgetDefinition

    func body(content: Content) -> some View {
        if definition.availability.isAvailable {
            content.draggable("add:\(definition.kind.rawValue)") {
                Label(definition.title, systemImage: definition.symbol)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.regularMaterial))
            }
        } else {
            content
        }
    }
}

private struct AppleWidgetsNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Not available in FOXNOTCH", systemImage: "info.circle")
                .fontWeight(.medium)
            Text(WidgetLibrary.appleWidgetsExplanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Edit Desktop Widgets…") {
                // The supported way to use Apple's widgets: the desktop
                // widget gallery, opened by the user from Finder › Edit
                // Widgets. Settings is the closest place we can link to.
                if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
            .help("Opens System Settings › Desktop & Dock, where macOS manages desktop widgets")
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Preview

struct PreviewPane: View {
    let feature: HomeFeature
    @Binding var selected: UUID?
    @Binding var notice: String?

    static func noRoomText(_ title: String) -> String {
        "No free space for \(title). Make room, make the canvas taller, or allow overlap (Layout)."
    }

    var body: some View {
        let layout = feature.layouts.editingLayout
        ScrollView([.horizontal, .vertical]) {
            VStack(spacing: 10) {
                EditingHeader(notice: notice)
                EditableHomeCanvas(layouts: feature.layouts, data: feature.data, selected: $selected) { title in
                    notice = Self.noRoomText(title)
                }
                .padding(20)
                .background(
                    // The island's own surface (Settings › Appearance), with
                    // its bottom corners.
                    UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28, style: .continuous)
                        .fill(Theme.surface)
                )
                CollapsedPreview(layout: layout, data: feature.data)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
        .onChange(of: feature.layouts.editingLayout.widgets.count) { notice = nil }
        .task(id: notice) {
            guard notice != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            notice = nil
        }
    }
}

/// "Editing" badge, the how-to tips (hidden once dismissed), or a notice.
private struct EditingHeader: View {
    let notice: String?
    @AppStorage("homeEditorTipsHidden") private var tipsHidden = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Label("Editing", systemImage: "pencil")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    .foregroundStyle(Color.accentColor)
                Text("Changes show here live. Save or Done applies them to the island.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if tipsHidden {
                    Button("Show Tips") { tipsHidden = false }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            if let notice {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(StatsPalette.warm)
            } else if !tipsHidden {
                HStack(alignment: .top, spacing: 18) {
                    tip("plus.circle.fill", "Add", "Click a widget in the gallery, or drag it here.")
                    tip("hand.draw.fill", "Move", "Drag a widget anywhere. Hold ⌥ to skip snapping.")
                    tip("arrow.up.left.and.arrow.down.right", "Resize", "Drag the right or bottom edge, or the corner.")
                    tip("minus.circle.fill", "Remove", "Click ⊖ or press ⌫. Right-click for layers.")
                    Button {
                        tipsHidden = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Hide tips")
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.background))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.2)))
            }
        }
        .frame(maxWidth: 760)
    }

    private func tip(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the collapsed island shows with the chosen items.
private struct CollapsedPreview: View {
    let layout: HomeLayout
    let data: HomeDataHub

    var body: some View {
        let accent = layout.theme.accent.color
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                CompactItemView(item: layout.collapsedLeading, data: data, accent: accent, side: .leading, demandPrefix: "preview")
                    .frame(width: max(58, CompactItemView.width(for: layout.collapsedLeading)))
                Spacer(minLength: 180)
                CompactItemView(item: layout.collapsedTrailing, data: data, accent: accent, side: .trailing, demandPrefix: "preview")
                    .frame(width: max(58, CompactItemView.width(for: layout.collapsedTrailing)))
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12).fill(Theme.surface))
            .fixedSize()
            Text(layout.collapsedLeading == .none && layout.collapsedTrailing == .none
                 ? "Collapsed island: nothing beside the notch (Layout › Collapsed island)"
                 : "Collapsed island, when nothing else is going on")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
