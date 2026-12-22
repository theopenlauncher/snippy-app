// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import WebKit

/// Searches a capture with Google Lens, in a Snippy window.
///
/// Google ties a Lens results page to the browser session that uploaded the image: a results
/// link opened anywhere else shows "image expired". And it refuses uploads posted from any page
/// that isn't Google's own. So the search runs in one web view, start to finish: it opens
/// google.com, posts the image from there to Lens's upload form (as the page's own upload
/// button does) and shows the results. Links in the results open in the default browser.
///
/// Nothing is sent until the user asks for it; the image goes only to Google.
enum LensSearchService {

    enum LensError: LocalizedError {
        case encodingFailed

        var errorDescription: String? {
            switch self {
            case .encodingFailed: "The screenshot couldn't be prepared for upload."
            }
        }
    }

    /// Longest side, in pixels, of the image sent to Lens. Larger images upload slowly and Lens
    /// scales them down anyway.
    nonisolated private static let maxPixelSize: CGFloat = 2000

    /// Opens a Google Lens window searching for `capture`.
    static func search(_ capture: CapturedImage, activationPolicy: ActivationPolicyController) async throws {
        let image = capture.image
        let jpeg = try await Task.detached(priority: .userInitiated) { () throws -> Data in
            let longest = CGFloat(max(image.width, image.height))
            let factor = min(1, maxPixelSize / max(longest, 1))
            guard let scaled = ImageScaler.scaled(image, by: factor),
                  let data = try? ImageEncoder.encode(scaled, as: .jpeg, quality: 0.9) else {
                throw LensError.encodingFailed
            }
            return data
        }.value
        LensWindowController.open(searching: jpeg, activationPolicy: activationPolicy)
    }
}

/// A window that uploads an image to Google Lens and shows the results.
final class LensWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {

    /// Open Lens windows, kept alive until they close.
    private static var openWindows: [LensWindowController] = []

    private static let startURL = URL(string: "https://www.google.com/")!
    private static let uploadURL = "https://lens.google.com/v3/upload?ep=ccm&st="
    /// Lens serves its full results page only to desktop browsers.
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private let webView: WKWebView
    /// The image to upload; cleared once it has been sent.
    private var pendingImage: Data?

    static func open(searching jpeg: Data, activationPolicy: ActivationPolicyController) {
        let controller = LensWindowController(jpeg: jpeg)
        openWindows.append(controller)
        if let window = controller.window {
            window.center()
            activationPolicy.present(window)
        }
    }

    private init(jpeg: Data) {
        pendingImage = jpeg
        // Its own session, kept in memory only: nothing is stored once the window closes.
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = Self.userAgent

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: true)
        window.title = "Google Lens"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 360)
        window.tabbingMode = .disallowed
        window.contentView = webView
        super.init(window: window)
        window.delegate = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.load(URLRequest(url: Self.startURL))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func windowWillClose(_ notification: Notification) {
        webView.stopLoading()
        Self.openWindows.removeAll { $0 === self }
    }

    // MARK: - WKNavigationDelegate

    /// Once a Google page has loaded, posts the image from it.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let jpeg = pendingImage, let host = webView.url?.host,
              host == "google.com" || host.hasSuffix(".google.com") else { return }
        pendingImage = nil
        let script = """
        const bytes = Uint8Array.from(atob(image), c => c.charCodeAt(0));
        const form = document.createElement("form");
        form.method = "POST";
        form.enctype = "multipart/form-data";
        form.action = uploadURL + Date.now();
        const input = document.createElement("input");
        input.type = "file";
        input.name = "encoded_image";
        const transfer = new DataTransfer();
        transfer.items.add(new File([bytes], "screenshot.jpg", { type: "image/jpeg" }));
        input.files = transfer.files;
        form.appendChild(input);
        document.body.appendChild(form);
        form.submit();
        """
        webView.callAsyncJavaScript(script, arguments: ["image": jpeg.base64EncodedString(), "uploadURL": Self.uploadURL],
                                    in: nil, in: .page) { [weak self] result in
            if case .failure(let error) = result { self?.showError(error) }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showError(error)
    }

    // MARK: - WKUIDelegate

    /// Links that open a new window (most results) open in the default browser instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, ["http", "https"].contains(url.scheme) {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    private func showError(_ error: Error) {
        // A navigation cancelled by the next one (e.g. a redirect) is not a failure.
        if (error as NSError).code == NSURLErrorCancelled { return }
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't search with Google Lens"
        alert.informativeText = error.localizedDescription
        alert.beginSheetModal(for: window)
    }
}
