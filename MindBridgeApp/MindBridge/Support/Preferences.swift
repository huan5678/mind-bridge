import AppKit
import SwiftUI
import MindBridgeCore

/// The preferences, one place for keys and defaults. Views bind to them
/// with `@AppStorage(Pref.x.key)`; everything else reads `Pref.x.value`.
struct Pref<Value> {
    let key: String
    let defaultValue: Value

    init(_ name: String, _ defaultValue: Value) {
        key = "mindbridge.pref." + name
        self.defaultValue = defaultValue
    }

    var value: Value { UserDefaults.standard.object(forKey: key) as? Value ?? defaultValue }
}

enum Prefs {
    static let launchBehavior = Pref("launchBehavior", "home")
    static let autosaveInterval = Pref("autosaveInterval", 15)
    static let recentDocumentLimit = Pref("recentDocumentLimit", 20)
    static let editAfterCreate = Pref("editAfterCreate", true)
    static let smartGuidesEnabled = Pref("smartGuidesEnabled", true)
    static let snapDistance = Pref("snapDistance", 8.0)
    static let confirmBeforeDelete = Pref("confirmBeforeDelete", false)
    static let dragToReparentEnabled = Pref("dragToReparentEnabled", true)
    static let wheelZooms = Pref("wheelZooms", true)
    static let appearance = Pref("appearance", "system")
    static let canvasBackground = Pref("canvasBackground", "dots")
    static let defaultTheme = Pref("defaultTheme", "classic")
    static let defaultSkeleton = Pref("defaultSkeleton", "round")
    static let showMinimap = Pref("showMinimap", true)
    static let showsTaskCard = Pref("showsTaskCard", true)
    static let showsQuickBar = Pref("showsQuickBar", true)
    static let accentColorHex = Pref("accentColorHex", "")

    static let allKeys = [
        launchBehavior.key, autosaveInterval.key, recentDocumentLimit.key, editAfterCreate.key,
        smartGuidesEnabled.key, snapDistance.key, confirmBeforeDelete.key,
        dragToReparentEnabled.key, wheelZooms.key, appearance.key, canvasBackground.key,
        defaultTheme.key, defaultSkeleton.key, showMinimap.key, showsTaskCard.key, showsQuickBar.key, accentColorHex.key,
    ]

    // MARK: Colour themes of the user

    static let customThemesKey = "mindbridge.customThemes"

    static var customThemes: [MapTheme] {
        get {
            UserDefaults.standard.data(forKey: customThemesKey)
                .flatMap { try? JSONDecoder().decode([MapTheme].self, from: $0) } ?? []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: customThemesKey) }
    }

    static let customStylesKey = "mindbridge.customStyles"

    /// Kept as an .xtheme file.
    static var customStyles: [MapStyle] {
        get { UserDefaults.standard.data(forKey: customStylesKey).flatMap { try? MapStyle.read($0) } ?? [] }
        set {
            UserDefaults.standard.set(newValue.isEmpty ? nil : try? MapStyle.file(newValue), forKey: customStylesKey)
            if defaultSkeleton.value.hasPrefix("CUSTOM-"), !newValue.contains(where: { $0.id == defaultSkeleton.value }) {
                UserDefaults.standard.removeObject(forKey: defaultSkeleton.key)
            }
        }
    }

    static var allThemes: [MapTheme] { customThemes + Themes.all }

    static var appAccent: Color {
        Color(hex: accentColorHex.value.isEmpty ? nil : accentColorHex.value) ?? .accentColor
    }

    /// Settings that act on the app rather than on a view.
    @MainActor static func applyToApp() {
        switch appearance.value {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
        NSDocumentController.shared.autosavingDelay = TimeInterval(autosaveInterval.value)
    }

    /// New sheets start with the preferred look.
    static func styled(_ sheet: Sheet) -> Sheet {
        if let own = customStyles.first(where: { $0.id == defaultSkeleton.value }) { return own.applied(to: sheet) }
        let theme = allThemes.first { $0.id == defaultTheme.value } ?? Themes.classic
        let skeleton = MapSkeleton.all.first { $0.id == defaultSkeleton.value }
        let themed = theme.applied(to: sheet)
        return skeleton?.applied(to: themed) ?? themed
    }
}
