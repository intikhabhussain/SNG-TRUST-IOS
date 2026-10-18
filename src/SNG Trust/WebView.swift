import UIKit
import WebKit
import AuthenticationServices
import SafariServices

func createWebView(container: UIView, WKSMH: WKScriptMessageHandler, WKND: WKNavigationDelegate, NSO: NSObject, VC: ViewController) -> WKWebView {
    let config = WKWebViewConfiguration()
    let userContentController = WKUserContentController()
    for name in ["print", "push-subscribe", "push-permission-request", "push-permission-state", "push-token"] {
        userContentController.add(WKSMH, name: name)
    }
    config.userContentController = userContentController
    config.limitsNavigationsToAppBoundDomains = true
    config.allowsInlineMediaPlayback = true
    config.preferences.javaScriptCanOpenWindowsAutomatically = true
    config.preferences.setValue(true, forKey: "standalone")

    let result = WKWebView(frame: calcWebviewFrame(webviewView: container, toolbarView: nil), configuration: config)
    setCustomCookie(webView: result)
    result.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    result.isHidden = true
    result.navigationDelegate = WKND
    result.scrollView.bounces = false
    result.scrollView.contentInsetAdjustmentBehavior = .never
    result.allowsBackForwardNavigationGestures = true
    if #available(iOS 16.4, macOS 13.3, *) { result.isInspectable = true }
    let deviceModel = UIDevice.current.model
    let osVersion = UIDevice.current.systemVersion
    result.configuration.applicationNameForUserAgent = "Safari/604.1"
    result.customUserAgent = "Mozilla/5.0 (\(deviceModel); CPU \(deviceModel) OS \(osVersion.replacingOccurrences(of: ".", with: "_")) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(osVersion) Mobile/15E148 Safari/604.1 PWAShell"
    result.addObserver(NSO, forKeyPath: #keyPath(WKWebView.estimatedProgress), options: .new, context: nil)
    return result
}

func setAppStoreAsReferrer(contentController: WKUserContentController) {
    let script = WKUserScript(source: "document.referrer = `app-info://platform/ios-store`;", injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    contentController.addUserScript(script)
}

func setCustomCookie(webView: WKWebView) {
    guard let host = rootUrl.host, let cookie = HTTPCookie(properties: [
        .domain: host, .path: "/", .name: platformCookie.name,
        .value: platformCookie.value, .secure: "FALSE",
        .expires: NSDate(timeIntervalSinceNow: 31556926)
    ]) else { return }
    webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
}

func calcWebviewFrame(webviewView: UIView, toolbarView: UIToolbar?) -> CGRect {
    if let toolbarView = toolbarView {
        return CGRect(x: 0, y: toolbarView.frame.height, width: webviewView.frame.width, height: webviewView.frame.height - toolbarView.frame.height)
    }
    let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var statusBarHeight = windowScene?.statusBarManager?.statusBarFrame.height ?? 0
    switch displayMode {
    case "fullscreen":
        #if targetEnvironment(macCatalyst)
        if let titlebar = windowScene?.titlebar {
            titlebar.titleVisibility = .hidden
            titlebar.toolbar = nil
        }
        #endif
        return CGRect(x: 0, y: 0, width: webviewView.frame.width, height: webviewView.frame.height)
    default:
        #if targetEnvironment(macCatalyst)
        statusBarHeight = 29
        #endif
        return CGRect(x: 0, y: statusBarHeight, width: webviewView.frame.width, height: webviewView.frame.height - statusBarHeight)
    }
}

extension ViewController: WKUIDelegate, WKDownloadDelegate {
    private func isExactOrSubdomain(_ host: String, of domain: String) -> Bool {
        let normalized = domain.lowercased()
        let actual = host.lowercased()
        return actual == normalized || actual.hasSuffix("." + normalized)
    }

    private func isPaymentHost(_ host: String) -> Bool {
        return ["stripe.com", "paypal.com", "paypalobjects.com"].contains { isExactOrSubdomain(host, of: $0) }
    }

    private func openExternalPage(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme) else { return }
        // The system browser is used for payment authentication and third-party checkout.
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil, let url = navigationAction.request.url else { return nil }
        if let host = url.host, isPaymentHost(host) {
            openExternalPage(url)
        } else if let host = url.host, allowedOrigins.contains(where: { isExactOrSubdomain(host, of: $0) }) {
            webView.load(navigationAction.request)
        } else if let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme) {
            openExternalPage(url)
        } else if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" { decisionHandler(.allow); return }
        if navigationAction.shouldPerformDownload || scheme == "blob" { decisionHandler(.download); return }

        let externalSchemes = ["tel", "telprompt", "mailto", "facetime", "facetime-audio", "fb", "fb-messenger", "sms", "itms-services", "itms-apps", "itms", "maps"]
        if externalSchemes.contains(scheme) {
            decisionHandler(.cancel)
            if UIApplication.shared.canOpenURL(url) { UIApplication.shared.open(url) }
            return
        }
        guard ["https", "http"].contains(scheme), let host = url.host else {
            decisionHandler(.cancel)
            if UIApplication.shared.canOpenURL(url) { UIApplication.shared.open(url) }
            return
        }

        if isPaymentHost(host) {
            decisionHandler(.cancel)
            openExternalPage(url)
            return
        }
        if authOrigins.contains(where: { isExactOrSubdomain(host, of: $0) }) {
            decisionHandler(.allow)
            if toolbarView.isHidden {
                toolbarView.isHidden = false
                webView.frame = calcWebviewFrame(webviewView: webviewView, toolbarView: toolbarView)
            }
            return
        }
        if allowedOrigins.contains(where: { isExactOrSubdomain(host, of: $0) }) {
            decisionHandler(.allow)
            if !toolbarView.isHidden {
                toolbarView.isHidden = true
                webView.frame = calcWebviewFrame(webviewView: webviewView, toolbarView: nil)
            }
            return
        }
        // Unknown external domains are not navigated in the app-bound WebView.
        decisionHandler(.cancel)
        openExternalPage(url)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(alert.textFields?.first?.text) })
        present(alert, animated: true)
    }

    func downloadAndOpenFile(url: URL) {
        let session = URLSession(configuration: .default)
        session.downloadTask(with: url) { [weak self] temporaryURL, response, error in
            guard let temporaryURL = temporaryURL, error == nil else { return }
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent(response?.suggestedFilename ?? "download")
            do {
                if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
                try FileManager.default.copyItem(at: temporaryURL, to: destination)
                DispatchQueue.main.async { self?.openFile(url: destination) }
            } catch { print("Download file error: \(error)") }
        }.resume()
    }

    func openFile(url: URL) {
        documentController = UIDocumentInteractionController(url: url)
        documentController?.delegate = self
        documentController?.presentPreview(animated: true)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
     }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let fileURL = documentsPath.appendingPathComponent(suggestedFilename)
        if FileManager.default.fileExists(atPath: fileURL.path) { try? FileManager.default.removeItem(at: fileURL) }
        completionHandler(fileURL)
    }

    func downloadDidFinish(_ download: WKDownload) {
        // The downloaded file can be accessed through the Files app.
    }
}
