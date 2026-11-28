// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import SnippyCore

final class PreferencesTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var prefs: Preferences!

    override func setUp() {
        suiteName = "snippy.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        prefs = Preferences(defaults: defaults)
        prefs.registerDefaults()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testFactoryDefaults() {
        XCTAssertEqual(prefs.afterCaptureActions, [.show])
        XCTAssertEqual(prefs.pointerMode, .never)
        XCTAssertFalse(prefs.combineAllDisplays)
        XCTAssertEqual(prefs.windowBackground, .wallpaper)
        XCTAssertEqual(prefs.windowBackgroundColor, PreferenceDefaults.defaultWindowBackgroundColor)
        XCTAssertEqual(prefs.captureDelaySeconds, 5)
        XCTAssertFalse(prefs.areaShowsThumbnail)
        XCTAssertEqual(prefs.thumbnailAutoHideSeconds, 10)
        XCTAssertTrue(prefs.overlayShowsLens)
        XCTAssertTrue(prefs.overlayShowsHints)
        XCTAssertTrue(prefs.overlaySnapsToWindows)
        XCTAssertNil(prefs.lastAreaRect)
        XCTAssertFalse(prefs.showInDock)
        XCTAssertTrue(prefs.showToasts)
        XCTAssertEqual(prefs.exportOptions, ExportOptions(format: .png, jpegQuality: 0.9, downscaleRetina: false))
        XCTAssertEqual(prefs.filenameTemplate.pattern, FilenameTemplate.defaultPattern)
        XCTAssertEqual(prefs.saveFolder.lastPathComponent, "Snippy")
        XCTAssertFalse(prefs.hasCompletedOnboarding)
    }

    func testAfterCaptureActionsCombine() {
        defaults.set(false, forKey: PreferenceKey.afterCaptureShow)
        defaults.set(true, forKey: PreferenceKey.afterCaptureCopy)
        defaults.set(true, forKey: PreferenceKey.afterCaptureSave)
        XCTAssertEqual(prefs.afterCaptureActions, [.copy, .save])
    }

    func testInvalidValuesFallBack() {
        defaults.set("bmp", forKey: PreferenceKey.saveFormat)
        defaults.set(7.5, forKey: PreferenceKey.jpegQuality)
        defaults.set("", forKey: PreferenceKey.filenameTemplate)
        defaults.set("", forKey: PreferenceKey.saveFolderPath)
        XCTAssertEqual(prefs.exportOptions.format, .png)
        XCTAssertEqual(prefs.exportOptions.jpegQuality, 1)
        XCTAssertEqual(prefs.filenameTemplate.pattern, FilenameTemplate.defaultPattern)
        XCTAssertEqual(prefs.saveFolder, PreferenceDefaults.defaultSaveFolder)
    }

    func testInvalidCaptureValuesFallBack() {
        defaults.set("sideways", forKey: PreferenceKey.pointerMode)
        defaults.set("plaid", forKey: PreferenceKey.windowBackground)
        defaults.set("#nope", forKey: PreferenceKey.windowBackgroundColor)
        defaults.set(7, forKey: PreferenceKey.captureDelay)
        defaults.set(42, forKey: PreferenceKey.thumbnailAutoHide)
        defaults.set("garbage", forKey: PreferenceKey.lastAreaRect)
        XCTAssertEqual(prefs.pointerMode, .never)
        XCTAssertEqual(prefs.windowBackground, .wallpaper)
        XCTAssertEqual(prefs.windowBackgroundColor, PreferenceDefaults.defaultWindowBackgroundColor)
        XCTAssertEqual(prefs.captureDelaySeconds, CaptureDelay.defaultSeconds)
        XCTAssertEqual(prefs.thumbnailAutoHideSeconds, ThumbnailAutoHide.defaultSeconds)
        XCTAssertNil(prefs.lastAreaRect)
    }

    func testLastAreaRectPersists() {
        let rect = CGRect(x: -200, y: 40, width: 640, height: 480)
        prefs.lastAreaRect = rect
        XCTAssertEqual(Preferences(defaults: defaults).lastAreaRect, rect)
        prefs.lastAreaRect = nil
        XCTAssertNil(prefs.lastAreaRect)
    }

    func testLegacyIncludePointerMigratesToAlways() {
        let suite = "snippy.tests.migration.\(UUID().uuidString)"
        let legacy = UserDefaults(suiteName: suite)!
        defer { legacy.removePersistentDomain(forName: suite) }
        legacy.set(true, forKey: PreferenceKey.includePointer)
        let migrated = Preferences(defaults: legacy)
        migrated.registerDefaults()
        XCTAssertEqual(migrated.pointerMode, .always)
    }

    func testExplicitPointerModeWinsOverLegacyValue() {
        defaults.set(true, forKey: PreferenceKey.includePointer)
        defaults.set(PointerMode.automatic.rawValue, forKey: PreferenceKey.pointerMode)
        prefs.registerDefaults()
        XCTAssertEqual(prefs.pointerMode, .automatic)
    }

    func testTildeFolderIsExpanded() {
        defaults.set("~/Desktop", forKey: PreferenceKey.saveFolderPath)
        XCTAssertFalse(prefs.saveFolder.path.contains("~"))
        XCTAssertTrue(prefs.saveFolder.path.hasSuffix("/Desktop"))
    }

    func testHotkeyStorage() {
        XCTAssertNil(prefs.hotkey(for: "captureFullscreen"))
        XCTAssertFalse(prefs.hasStoredHotkey(for: "captureFullscreen"))

        let combo = KeyCombo(keyCode: KeyCodes.one, modifiers: [.command, .shift])
        prefs.setHotkey(combo, for: "captureFullscreen")
        XCTAssertEqual(prefs.hotkey(for: "captureFullscreen"), combo)

        prefs.setHotkey(nil, for: "captureFullscreen")
        XCTAssertNil(prefs.hotkey(for: "captureFullscreen"))
        XCTAssertTrue(prefs.hasStoredHotkey(for: "captureFullscreen"), "A cleared hotkey must stay cleared")
    }

    func testOnboardingFlagPersists() {
        prefs.hasCompletedOnboarding = true
        XCTAssertTrue(Preferences(defaults: defaults).hasCompletedOnboarding)
    }
}
