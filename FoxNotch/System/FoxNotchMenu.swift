import AppKit
import SwiftUI

/// FOXNOTCH's menu, shown when the fox (or the island) is right-clicked or
/// Control-clicked. FOXNOTCH has no menu bar icon: this is where its app
/// commands live.
///
/// A standard `NSMenu`: native rounded corners, animation, hover and
/// keyboard navigation, VoiceOver, and placement kept on screen by AppKit.
/// It follows FOXNOTCH's Light/Dark/System setting; the symbols are
/// FOXNOTCH purple. (The highlight colour of a native menu is the system
/// accent colour, which apps can't change.)
@MainActor
final class FoxNotchMenu: NSObject {
    private let commands: AppCommandHandling

    init(commands: AppCommandHandling) {
        self.commands = commands
    }

    /// Built fresh for each click, so checkmarks and availability are
    /// current.
    func make() -> NSMenu {
        let state = commands.commandState
        let menu = NSMenu(title: AppIdentity.displayName)
        menu.autoenablesItems = false
        // Follows Settings › Appearance (System follows macOS).
        menu.appearance = NSApplication.shared.appearance ?? NSApplication.shared.effectiveAppearance

        menu.addItem(header(version: state.version))
        menu.addItem(.separator())

        let on = state.isEnabled
        menu.addItem(item("Open FOXNOTCH", "rectangle.topthird.inset.filled", .openIsland, enabled: on))
        menu.addItem(item("Home", "house.fill", .home, enabled: on && state.isHomeAvailable))
        menu.addItem(item("Apps", "circle.grid.3x3.fill", .apps, enabled: on))
        menu.addItem(item("System Stats", "gauge.with.dots.needle.67percent", .systemStats, enabled: on && state.isSystemStatsAvailable))
        menu.addItem(item("Edit Home Screen…", "square.and.pencil", .editHomeScreen, enabled: state.isHomeEditorAvailable))
        menu.addItem(item("Settings…", "gearshape.fill", .settings, key: ","))

        menu.addItem(.separator())
        menu.addItem(item("Enable FOXNOTCH", "power", .toggleEnabled, checked: state.isEnabled))
        menu.addItem(item("Show FOX Companion", "pawprint.fill", .toggleFox, enabled: on, checked: state.isFoxShown))
        menu.addItem(item(state.isFoxPaused ? "Resume FOX Animations" : "Pause FOX Animations",
                          state.isFoxPaused ? "play.fill" : "pause.fill", .toggleFoxPaused,
                          enabled: on && state.isFoxShown))

        menu.addItem(.separator())
        menu.addItem(item("Check for Updates…", "arrow.triangle.2.circlepath", .checkForUpdates))
        menu.addItem(item("About FOXNOTCH", "info.circle", .about))
        menu.addItem(.separator())
        menu.addItem(item("Quit FOXNOTCH", "xmark.circle", .quit, key: "q"))
        return menu
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let command = AppCommand(rawValue: raw) else { return }
        commands.perform(command)
    }

    // MARK: - Items

    /// The logo glyph (tinted with the menu's text colour) and the version.
    private func header(version: String) -> NSMenuItem {
        let item = NSMenuItem(title: AppIdentity.displayName, action: nil, keyEquivalent: "")
        let title = NSMutableAttributedString(string: AppIdentity.displayName,
                                              attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold)])
        title.append(NSAttributedString(string: "  \(version)", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        if let badge = AppIdentity.channelBadge {
            title.append(NSAttributedString(string: "  \(badge)", attributes: [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .bold),
                .foregroundColor: Self.purple,
            ]))
        }
        item.attributedTitle = title
        item.image = Self.logoGlyph()
        item.isEnabled = false
        return item
    }

    private func item(_ title: String, _ symbol: String, _ command: AppCommand,
                      key: String = "", enabled: Bool = true, checked: Bool? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: key)
        item.target = self
        item.representedObject = command.rawValue
        item.isEnabled = enabled
        item.image = Self.symbol(symbol)
        if let checked { item.state = checked ? .on : .off }
        return item
    }

    static let purple = NSColor(Theme.purple)

    /// An SF Symbol in FOXNOTCH purple, sized for a menu row.
    static func symbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(.init(paletteColors: [purple]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = false
        return image
    }

    /// The FOXNOTCH logo as a line drawing (a template image: the menu tints
    /// it to match its text).
    static func logoGlyph() -> NSImage? {
        guard let source = NSImage(named: "LogoGlyph"), let copy = source.copy() as? NSImage else { return nil }
        // Asset is 28 × 19 pt; a menu row fits about 16 pt.
        copy.size = NSSize(width: 16 * 28 / 19, height: 16)
        copy.isTemplate = true
        copy.accessibilityDescription = AppIdentity.displayName
        return copy
    }
}
