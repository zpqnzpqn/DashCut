import AppKit
import DashCutCore
import Foundation
import Observation
import SwiftUI
import WebKit

/// Errors thrown when executing scripts against the embedded portal `WKWebView`.
public enum PortalWebError: LocalizedError, Sendable {
    case webViewNotReady
    case unexpectedScriptResult(String)

    public var errorDescription: String? {
        switch self {
        case .webViewNotReady:
            return "網頁檢視器尚未準備完成。"
        case .unexpectedScriptResult(let detail):
            return "腳本回傳格式異常：\(detail)"
        }
    }
}

/// Manages an isolated, non-persistent `WKWebView` session for government traffic violation portals.
@Observable
@MainActor
public final class PortalWebController {
    public var currentURL: URL?
    public var pageTitle: String = ""
    public var isLoading: Bool = false
    public var estimatedProgress: Double = 0
    public var lastNavigationError: String?

    /// When enabled and queued exported files remain, `<input type="file">` requests are satisfied automatically.
    public var autoFeedEnabled: Bool = true
    public var caseFolderURL: URL?
    public private(set) var queuedFileURLs: [URL] = []
    public private(set) var allExportedFileURLs: [URL] = []
    public private(set) var fedFileCount: Int = 0

    @ObservationIgnored
    public var onJavaScriptAlert: ((String) -> Void)?

    @ObservationIgnored
    internal let webView: WKWebView

    @ObservationIgnored
    private let delegateProxy: PortalWebViewDelegateProxy

    @ObservationIgnored
    private var progressObservation: NSKeyValueObservation?

    public init() {
        let configuration = WKWebViewConfiguration()
        // Use a non-persistent data store so stale ASP.NET ViewState / Session never corrupts fresh reports.
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        self.webView = webView

        let proxy = PortalWebViewDelegateProxy()
        self.delegateProxy = proxy

        proxy.controller = self
        webView.uiDelegate = proxy
        webView.navigationDelegate = proxy

        self.progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, change in
            guard let progress = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.estimatedProgress = progress
            }
        }
    }

    deinit {
        progressObservation?.invalidate()
    }

    /// Loads the given URL in the embedded browser.
    public func load(url: URL) {
        lastNavigationError = nil
        currentURL = url
        webView.load(URLRequest(url: url))
    }

    /// Reloads the current page if one is loaded.
    public func reload() {
        lastNavigationError = nil
        if webView.url != nil {
            webView.reload()
        } else if let currentURL {
            webView.load(URLRequest(url: currentURL))
        }
    }

    /// Configures the auto-feed file queue from a case export result.
    public func configureExportFiles(from exportResult: ExportResult?) {
        caseFolderURL = exportResult?.caseFolderURL
        var files: [URL] = []
        if let videoURL = exportResult?.videoURL {
            files.append(videoURL)
        }
        if let imageURLs = exportResult?.imageURLs {
            files.append(contentsOf: imageURLs)
        }
        allExportedFileURLs = files
        queuedFileURLs = files
        fedFileCount = 0
    }

    /// Restores all exported files back into the auto-feed queue.
    public func resetFileQueue() {
        queuedFileURLs = allExportedFileURLs
        fedFileCount = 0
    }

    /// Executes an asynchronous JavaScript payload using structured arguments (zero JS string interpolation).
    public func executeAsyncScript(_ payload: PortalScriptPayload) async throws -> String {
        let rawResult = try await webView.callAsyncJavaScript(
            payload.script,
            arguments: payload.arguments,
            in: nil,
            contentWorld: .page
        )

        if let stringResult = rawResult as? String {
            return stringResult
        }

        guard let unwrapped = rawResult else {
            return "{}"
        }

        if JSONSerialization.isValidJSONObject(unwrapped),
           let data = try? JSONSerialization.data(withJSONObject: unwrapped, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            return json
        }

        return String(describing: unwrapped)
    }

    // MARK: - Internal Delegate Hooks

    internal func consumeAutoFeedFiles(allowsMultipleSelection: Bool) -> [URL]? {
        guard autoFeedEnabled, !queuedFileURLs.isEmpty else {
            return nil
        }

        if allowsMultipleSelection {
            let files = queuedFileURLs
            queuedFileURLs.removeAll()
            fedFileCount += files.count
            return files
        } else {
            let nextFile = queuedFileURLs.removeFirst()
            fedFileCount += 1
            return [nextFile]
        }
    }

    internal func handleJavaScriptAlert(_ message: String) {
        onJavaScriptAlert?(message)
    }
}

/// Bridges `WKUIDelegate` and `WKNavigationDelegate` callbacks into `PortalWebController` on `@MainActor`.
@MainActor
private final class PortalWebViewDelegateProxy: NSObject, WKUIDelegate, WKNavigationDelegate {
    weak var controller: PortalWebController?

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        if let autoFiles = controller?.consumeAutoFeedFiles(
            allowsMultipleSelection: parameters.allowsMultipleSelection
        ) {
            completionHandler(autoFiles)
            return
        }

        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.resolvesAliases = true

        if let folderURL = controller?.caseFolderURL {
            panel.directoryURL = folderURL
        }

        if let window = webView.window {
            panel.beginSheetModal(for: window) { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
        } else {
            panel.begin { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor () -> Void
    ) {
        controller?.handleJavaScriptAlert(message)

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "網站訊息"
        alert.informativeText = message
        alert.addButton(withTitle: "確定")

        if let window = webView.window {
            alert.beginSheetModal(for: window) { _ in
                completionHandler()
            }
        } else {
            _ = alert.runModal()
            completionHandler()
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "網站確認"
        alert.informativeText = message
        alert.addButton(withTitle: "確定")
        alert.addButton(withTitle: "取消")

        if let window = webView.window {
            alert.beginSheetModal(for: window) { response in
                completionHandler(response == .alertFirstButtonReturn)
            }
        } else {
            let response = alert.runModal()
            completionHandler(response == .alertFirstButtonReturn)
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        controller?.isLoading = true
        controller?.lastNavigationError = nil
        controller?.currentURL = webView.url
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        controller?.currentURL = webView.url
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        controller?.isLoading = false
        controller?.currentURL = webView.url
        controller?.pageTitle = webView.title ?? ""
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        controller?.isLoading = false
        handleNavigationError(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        controller?.isLoading = false
        handleNavigationError(error)
    }

    private func handleNavigationError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        controller?.lastNavigationError = error.localizedDescription
    }
}

/// SwiftUI wrapper around `PortalWebController`'s isolated `WKWebView`.
public struct PortalWebView: NSViewRepresentable {
    public let controller: PortalWebController

    public init(controller: PortalWebController) {
        self.controller = controller
    }

    public func makeNSView(context: Context) -> WKWebView {
        controller.webView
    }

    public func updateNSView(_ nsView: WKWebView, context: Context) {}
}
