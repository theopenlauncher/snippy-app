// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// `UserDefaults` keys. Declared once so SwiftUI `@AppStorage` bindings and services agree.
public enum PreferenceKey {
    // General
    public static let showInDock = "general.showInDock"
    public static let showToasts = "general.showConfirmationToasts"
    public static let hasCompletedOnboarding = "general.hasCompletedOnboarding"

    // Capture
    public static let afterCaptureShow = "capture.after.show"
    public static let afterCaptureCopy = "capture.after.copy"
    public static let afterCaptureSave = "capture.after.save"
    /// Legacy M1 boolean; migrated to `pointerMode`.
    public static let includePointer = "capture.includePointer"
    public static let pointerMode = "capture.pointerMode"
    static let migratedPointerMode = "capture.pointerMode.migrated"
    public static let combineAllDisplays = "capture.fullscreen.combineAllDisplays"
    public static let windowBackground = "capture.window.background"
    public static let windowBackgroundColor = "capture.window.backgroundColor"
    public static let captureDelay = "capture.delay.seconds"
    public static let lastAreaRect = "capture.area.lastRect"
    public static let areaShowsThumbnail = "capture.area.showThumbnail"
    public static let thumbnailAutoHide = "capture.thumbnail.autoHideSeconds"
    public static let scrollCaptureAutomatic = "capture.scrolling.automatic"
    public static let scrollCaptureMaxHeight = "capture.scrolling.maxPixels"

    // Overlay
    public static let overlayShowsLens = "overlay.showLens"
    public static let overlayShowsHints = "overlay.showHints"
    public static let overlaySnapsToWindows = "overlay.snapToWindows"

    // Output
    public static let saveFolderPath = "output.folderPath"
    public static let saveFormat = "output.format"
    public static let jpegQuality = "output.jpegQuality"
    public static let downscaleRetina = "output.downscaleRetina"
    public static let filenameTemplate = "output.filenameTemplate"

    /// Stored hotkey for an action, e.g. `hotkey.captureFullscreen`.
    public static func hotkey(_ actionID: String) -> String { "hotkey.\(actionID)" }
}

/// Factory defaults, registered at launch with `UserDefaults.register(defaults:)`.
public enum PreferenceDefaults {
    public static var defaultSaveFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures", isDirectory: true)
            .appendingPathComponent("Snippy", isDirectory: true)
    }

    /// Soft neutral grey that suits light and dark windows.
    public static let defaultWindowBackgroundColor = SRGBColor(hex: "#E3E6EB")!

    public static var all: [String: Any] {
        [
            PreferenceKey.showInDock: false,
            PreferenceKey.showToasts: true,
            PreferenceKey.hasCompletedOnboarding: false,
            PreferenceKey.afterCaptureShow: true,
            PreferenceKey.afterCaptureCopy: false,
            PreferenceKey.afterCaptureSave: false,
            PreferenceKey.includePointer: false,
            PreferenceKey.pointerMode: PointerMode.never.rawValue,
            PreferenceKey.combineAllDisplays: false,
            PreferenceKey.windowBackground: WindowBackground.wallpaper.rawValue,
            PreferenceKey.windowBackgroundColor: defaultWindowBackgroundColor.hex,
            PreferenceKey.captureDelay: CaptureDelay.defaultSeconds,
            PreferenceKey.areaShowsThumbnail: false,
            PreferenceKey.thumbnailAutoHide: ThumbnailAutoHide.defaultSeconds,
            PreferenceKey.scrollCaptureAutomatic: true,
            PreferenceKey.scrollCaptureMaxHeight: ScrollCaptureLimit.defaultPixels,
            PreferenceKey.overlayShowsLens: true,
            PreferenceKey.overlayShowsHints: true,
            PreferenceKey.overlaySnapsToWindows: true,
            PreferenceKey.saveFolderPath: defaultSaveFolder.path,
            PreferenceKey.saveFormat: ImageFormat.png.rawValue,
            PreferenceKey.jpegQuality: 0.9,
            PreferenceKey.downscaleRetina: false,
            PreferenceKey.filenameTemplate: FilenameTemplate.defaultPattern,
        ]
    }
}

/// What happens automatically after a capture. Several can be combined.
public struct AfterCaptureActions: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let show = AfterCaptureActions(rawValue: 1 << 0)
    public static let copy = AfterCaptureActions(rawValue: 1 << 1)
    public static let save = AfterCaptureActions(rawValue: 1 << 2)
}

/// Export settings resolved from preferences.
public struct ExportOptions: Sendable, Equatable {
    public var format: ImageFormat
    public var jpegQuality: Double
    public var downscaleRetina: Bool

    public init(format: ImageFormat = .png, jpegQuality: Double = 0.9, downscaleRetina: Bool = false) {
        self.format = format
        self.jpegQuality = jpegQuality
        self.downscaleRetina = downscaleRetina
    }
}

/// Typed, read-only view of the preferences for services. Writes go through `@AppStorage` in
/// Settings or through the explicit setters below.
public struct Preferences: @unchecked Sendable {
    // UserDefaults is thread-safe; it just isn't annotated Sendable.
    public let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func registerDefaults() {
        defaults.register(defaults: PreferenceDefaults.all)
        migrateLegacyValues()
    }

    /// M1 stored "include pointer" as a boolean. Carry an explicit "on" over to `.always`, once.
    /// (A flag is used because registered defaults make "never set" indistinguishable from
    /// "set to the default".)
    func migrateLegacyValues() {
        guard !defaults.bool(forKey: PreferenceKey.migratedPointerMode) else { return }
        if defaults.bool(forKey: PreferenceKey.includePointer) {
            defaults.set(PointerMode.always.rawValue, forKey: PreferenceKey.pointerMode)
        }
        defaults.set(true, forKey: PreferenceKey.migratedPointerMode)
    }

    public var afterCaptureActions: AfterCaptureActions {
        var actions: AfterCaptureActions = []
        if defaults.bool(forKey: PreferenceKey.afterCaptureShow) { actions.insert(.show) }
        if defaults.bool(forKey: PreferenceKey.afterCaptureCopy) { actions.insert(.copy) }
        if defaults.bool(forKey: PreferenceKey.afterCaptureSave) { actions.insert(.save) }
        return actions
    }

    public var pointerMode: PointerMode {
        PointerMode(rawValue: defaults.string(forKey: PreferenceKey.pointerMode) ?? "") ?? .never
    }

    public var combineAllDisplays: Bool { defaults.bool(forKey: PreferenceKey.combineAllDisplays) }

    public var windowBackground: WindowBackground {
        WindowBackground(rawValue: defaults.string(forKey: PreferenceKey.windowBackground) ?? "") ?? .wallpaper
    }

    public var windowBackgroundColor: SRGBColor {
        SRGBColor(hex: defaults.string(forKey: PreferenceKey.windowBackgroundColor) ?? "")
            ?? PreferenceDefaults.defaultWindowBackgroundColor
    }

    public var captureDelaySeconds: Int {
        CaptureDelay.sanitized(defaults.integer(forKey: PreferenceKey.captureDelay))
    }

    public var areaShowsThumbnail: Bool { defaults.bool(forKey: PreferenceKey.areaShowsThumbnail) }

    public var thumbnailAutoHideSeconds: Int {
        ThumbnailAutoHide.sanitized(defaults.integer(forKey: PreferenceKey.thumbnailAutoHide))
    }

    /// Scrolling capture scrolls by itself when Accessibility is allowed (otherwise the user scrolls).
    public var scrollCaptureAutomatic: Bool { defaults.bool(forKey: PreferenceKey.scrollCaptureAutomatic) }

    public var scrollCaptureMaxPixels: Int {
        ScrollCaptureLimit.sanitized(defaults.integer(forKey: PreferenceKey.scrollCaptureMaxHeight))
    }

    public var overlayShowsLens: Bool {
        get { defaults.bool(forKey: PreferenceKey.overlayShowsLens) }
        nonmutating set { defaults.set(newValue, forKey: PreferenceKey.overlayShowsLens) }
    }

    public var overlayShowsHints: Bool { defaults.bool(forKey: PreferenceKey.overlayShowsHints) }
    public var overlaySnapsToWindows: Bool { defaults.bool(forKey: PreferenceKey.overlaySnapsToWindows) }

    /// The last area captured (Cocoa global points), for *Repeat last area*.
    public var lastAreaRect: CGRect? {
        get { RectCodec.decode(defaults.string(forKey: PreferenceKey.lastAreaRect)) }
        nonmutating set { defaults.set(newValue.map(RectCodec.encode), forKey: PreferenceKey.lastAreaRect) }
    }
    public var showInDock: Bool { defaults.bool(forKey: PreferenceKey.showInDock) }
    public var showToasts: Bool { defaults.bool(forKey: PreferenceKey.showToasts) }

    public var hasCompletedOnboarding: Bool {
        get { defaults.bool(forKey: PreferenceKey.hasCompletedOnboarding) }
        nonmutating set { defaults.set(newValue, forKey: PreferenceKey.hasCompletedOnboarding) }
    }

    public var saveFolder: URL {
        let path = defaults.string(forKey: PreferenceKey.saveFolderPath) ?? ""
        if path.isEmpty { return PreferenceDefaults.defaultSaveFolder }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    public var filenameTemplate: FilenameTemplate {
        let pattern = defaults.string(forKey: PreferenceKey.filenameTemplate) ?? ""
        return FilenameTemplate(pattern.isEmpty ? FilenameTemplate.defaultPattern : pattern)
    }

    public var exportOptions: ExportOptions {
        let format = ImageFormat(rawValue: defaults.string(forKey: PreferenceKey.saveFormat) ?? "") ?? .png
        let quality = defaults.object(forKey: PreferenceKey.jpegQuality) as? Double ?? 0.9
        return ExportOptions(format: format,
                             jpegQuality: min(max(quality, 0.1), 1),
                             downscaleRetina: defaults.bool(forKey: PreferenceKey.downscaleRetina))
    }

    public func hotkey(for actionID: String) -> KeyCombo? {
        defaults.string(forKey: PreferenceKey.hotkey(actionID)).flatMap(KeyCombo.init(rawValue:))
    }

    /// Stores a hotkey. `nil` stores an explicit "none" so a cleared default stays cleared.
    public func setHotkey(_ combo: KeyCombo?, for actionID: String) {
        defaults.set(combo?.rawValue ?? "", forKey: PreferenceKey.hotkey(actionID))
    }

    /// Whether the user has ever stored a value (including "none") for this hotkey.
    public func hasStoredHotkey(for actionID: String) -> Bool {
        defaults.object(forKey: PreferenceKey.hotkey(actionID)) != nil
    }
}
