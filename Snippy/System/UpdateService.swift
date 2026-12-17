// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation
import Sparkle

/// In-app updates via Sparkle, fed by the appcast attached to the latest GitHub release
/// (ARCHITECTURE.md D12). The feed URL and public key live in `Config/Info.plist`.
///
/// Sparkle asks the user before its first automatic check, normally on the second launch. An
/// update found by an automatic check is announced by a toast and a menu item, so it never takes
/// focus in the middle of a capture.
@Observable
final class UpdateService: NSObject, SPUStandardUserDriverDelegate {

    /// Version found by an automatic check and not yet looked at by the user.
    private(set) var pendingVersion: String?
    private(set) var checksAutomatically = false
    private(set) var lastCheck: Date?

    /// Called when an automatic check finds an update that should be announced quietly.
    @ObservationIgnored var onUpdateFound: ((_ version: String) -> Void)?

    @ObservationIgnored private var controller: SPUStandardUpdaterController!
    private var updater: SPUUpdater { controller.updater }

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
        refresh()
    }

    /// Starts scheduled checks (if the user allowed them). Call once at launch.
    func start() {
        controller.startUpdater()
        refresh()
    }

    /// Re-reads state Sparkle may have changed, e.g. through its permission prompt.
    func refresh() {
        checksAutomatically = updater.automaticallyChecksForUpdates
        lastCheck = updater.lastUpdateCheckDate
    }

    /// `false` while Sparkle is busy with a check that has no window to bring forward.
    var canCheck: Bool { updater.canCheckForUpdates }

    /// Checks now and shows the result, or brings an update already found to the front.
    func checkForUpdates() {
        updater.checkForUpdates()
    }

    func setChecksAutomatically(_ enabled: Bool) {
        updater.automaticallyChecksForUpdates = enabled
        refresh()
    }

    // MARK: - SPUStandardUserDriverDelegate

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        pendingVersion = update.displayVersionString
        onUpdateFound?(update.displayVersionString)
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        pendingVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        pendingVersion = nil
        refresh()
    }
}
