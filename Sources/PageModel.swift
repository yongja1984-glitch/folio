import Combine
import SwiftUI
import UIKit
import WebKit

/// HTML 한 개를 띄우는 웹뷰와 그 상태
@MainActor
final class PageModel: NSObject, ObservableObject {
    @Published private(set) var isLoading = true
    @Published private(set) var canGoBack = false
    @Published private(set) var scrollProgress: Double?
    @Published private(set) var isReady = false
    /// 화면 전체를 대신하는 오류
    @Published var failure: String?
    /// 보던 화면은 그대로 두고 알리기만 하는 오류
    @Published var notice: String?
    @Published var shareItem: ShareItem?

    let webView: WKWebView

    /// 첫 화면이 다 그려졌을 때 (제목, 표지 이미지)
    var onReady: ((String?, UIImage?) -> Void)?

    private var watchers: Set<AnyCancellable> = []
    private var resumeAt: Double?
    private var crashCount = 0
    private var loaded: FilePreparer.Prepared?
    private var downloads: [ObjectIdentifier: URL] = [:]

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.ignoresViewportScaleLimits = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isFindInteractionEnabled = true

        webView.publisher(for: \.canGoBack)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.canGoBack = value }
            .store(in: &watchers)
        webView.scrollView.publisher(for: \.contentOffset)
            .throttle(for: .milliseconds(200), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.measureScroll() }
            .store(in: &watchers)
    }

    // MARK: - 열기

    func open(_ prepared: FilePreparer.Prepared, fit: FitMode, resumeAt: Double?) {
        loaded = prepared
        self.resumeAt = resumeAt
        apply(fit)
        webView.loadFileURL(prepared.url, allowingReadAccessTo: prepared.readAccess)
    }

    func changeFit(_ fit: FitMode) {
        guard let loaded else { return }
        apply(fit)
        isLoading = true
        webView.loadFileURL(loaded.url, allowingReadAccessTo: loaded.readAccess)
    }

    func reload() {
        guard let loaded else { return }
        failure = nil
        isLoading = true
        webView.loadFileURL(loaded.url, allowingReadAccessTo: loaded.readAccess)
    }

    private func apply(_ fit: FitMode) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        guard fit != .original,
            let url = Bundle.main.url(forResource: "fit", withExtension: "js"),
            let source = try? String(contentsOf: url, encoding: .utf8)
        else { return }
        controller.addUserScript(
            WKUserScript(
                source: source.replacingOccurrences(of: "__MODE__", with: fit.rawValue),
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true))
    }

    // MARK: - 읽은 위치

    private var scrollRange: CGFloat {
        let scroll = webView.scrollView
        let inset = scroll.adjustedContentInset
        return scroll.contentSize.height + inset.top + inset.bottom - scroll.bounds.height
    }

    private func measureScroll() {
        guard isReady else { return }
        let scroll = webView.scrollView
        guard scrollRange > 60 else {
            scrollProgress = nil
            return
        }
        let offset = scroll.contentOffset.y + scroll.adjustedContentInset.top
        scrollProgress = Double(min(max(offset / scrollRange, 0), 1))
    }

    private func finishFirstPage() {
        guard !isReady else { return }
        // 스크립트로 그리는 화면이 자리 잡을 시간을 준 뒤 표지를 찍고 읽던 곳으로 이동합니다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            self?.captureCoverThenResume()
        }
    }

    private func captureCoverThenResume() {
        guard !isReady else { return }
        let title = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let scroll = webView.scrollView
        let isAtTop = scroll.contentOffset.y + scroll.adjustedContentInset.top < 40

        guard isAtTop, webView.bounds.width > 0 else {
            // 이미 스크롤을 시작했다면 위치를 건드리지 않습니다.
            isReady = true
            onReady?(title, nil)
            measureScroll()
            return
        }
        webView.takeSnapshot(with: nil) { [weak self] image, _ in
            guard let self else { return }
            self.isReady = true
            self.onReady?(title, image)
            if let resume = self.resumeAt, resume > 0.01, resume < 0.995, self.scrollRange > 60 {
                let top = scroll.adjustedContentInset.top
                let y = CGFloat(resume) * self.scrollRange - top
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
            }
            self.measureScroll()
        }
    }

    // MARK: - 도구

    func find() {
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func exportPDF(name: String) {
        webView.createPDF { [weak self] result in
            guard let self else { return }
            do {
                let data = try result.get()
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".pdf")
                try data.write(to: url, options: .atomic)
                self.shareItem = ShareItem(url: url)
            } catch {
                self.notice = "PDF를 만들지 못했습니다. \(error.localizedDescription)"
            }
        }
    }

    private var presenter: UIViewController? {
        var controller = webView.window?.rootViewController
        while let next = controller?.presentedViewController { controller = next }
        return controller
    }
}

// MARK: - 이동

extension PageModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.shouldPerformDownload { return .download }
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .allow }
        switch scheme {
        case "file", "about", "data", "blob", "javascript":
            return .allow
        case "http", "https":
            let isMain = action.targetFrame?.isMainFrame ?? true
            if isMain && action.navigationType == .linkActivated {
                _ = await UIApplication.shared.open(url)
                return .cancel
            }
            return .allow
        default:
            // 전화·메일처럼 사용자가 직접 누른 링크만 다른 앱으로 넘깁니다.
            if action.navigationType == .linkActivated {
                _ = await UIApplication.shared.open(url)
            }
            return .cancel
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        finishFirstPage()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        show(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        show(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // 메모리가 모자라 화면이 꺼지면 한 번은 되살리고, 반복되면 멈춥니다.
        crashCount += 1
        if crashCount <= 2 {
            reload()
        } else {
            isLoading = false
            failure = "파일이 너무 커서 화면을 유지할 수 없습니다."
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    private func show(_ error: Error) {
        isLoading = false
        let code = (error as NSError).code
        // 취소(-999)와 다운로드 전환(102)은 오류가 아닙니다.
        if code == NSURLErrorCancelled || code == 102 { return }
        failure = error.localizedDescription
    }
}

// MARK: - HTML 안의 알림창과 새 창

extension PageModel: WKUIDelegate {
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        if url.isFileURL {
            webView.load(navigationAction.request)
        } else if url.scheme == "http" || url.scheme == "https" {
            UIApplication.shared.open(url)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        guard let presenter else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in done.resume() })
            presenter.present(alert, animated: true)
        }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        guard let presenter else { return false }
        return await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in done.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in done.resume(returning: true) })
            presenter.present(alert, animated: true)
        }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?, initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        guard let presenter else { return nil }
        return await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in done.resume(returning: nil) })
            alert.addAction(
                UIAlertAction(title: "확인", style: .default) { [weak alert] _ in
                    done.resume(returning: alert?.textFields?.first?.text ?? "")
                })
            presenter.present(alert, animated: true)
        }
    }
}

// MARK: - HTML에서 내려받기

extension PageModel: WKDownloadDelegate {
    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(suggestedFilename)
        downloads[ObjectIdentifier(download)] = target
        return target
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let url = downloads.removeValue(forKey: ObjectIdentifier(download)) {
            shareItem = ShareItem(url: url)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads[ObjectIdentifier(download)] = nil
        notice = "내려받지 못했습니다. \(error.localizedDescription)"
    }
}

struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
