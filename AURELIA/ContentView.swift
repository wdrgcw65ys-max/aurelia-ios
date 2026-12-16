import AuthenticationServices
import SwiftUI
import WebKit
import UIKit

/// AURELIA iOS shell.
///
/// The editor itself is the production web app; this shell gives it a native
/// home on iPhone: full-screen presentation, a persistent website data store
/// (so login and projects survive relaunch), native file picking for media
/// import, and a share sheet for exported videos. Site updates apply
/// automatically, exactly like the Android TWA build.
enum AureliaConfig {
    static let homeURL = URL(string: "https://aurelia-eight-tawny.vercel.app/?source=ios-app&appVersion=1.0.7")!
    static let homeHost = "aurelia-eight-tawny.vercel.app"
    static let appVersion = "1.0.7"
    /// Supabase Auth host. The web app starts OAuth by navigating to
    /// `https://<this host>/auth/v1/authorize?...`; the shell intercepts
    /// that navigation and runs it in ASWebAuthenticationSession instead,
    /// because Google blocks OAuth inside embedded web views.
    static let supabaseAuthHost = "fnxhacjryoefpdyeuyuk.supabase.co"
    /// Custom-scheme redirect the OAuth flow returns to. This exact URL
    /// must be listed in Supabase Dashboard → Authentication → URL
    /// Configuration → Redirect URLs, or Supabase falls back to the Site
    /// URL and the session never reaches the app.
    static let authCallbackURL = "aurelia://auth-callback"
    static let authCallbackScheme = "aurelia"
}

final class WebViewModel: ObservableObject {
    @Published var isLoading = true
    /// Native splash overlay. Shown only for the first load; the web
    /// splash keeps its logo hidden inside the app (splash2), so this
    /// overlay is the single logo the user sees. It is opaque, exactly
    /// centered at the launch screen's 140pt size, and fades out when
    /// the page reports its splash is done (`aureliaSplash` message),
    /// with timed fallbacks so it can never stick.
    @Published var splashVisible = true
    @Published var loadError: String?
    var reload: (() -> Void)?
    var handleAuthCallback: ((URL) -> Void)?

    func dismissSplash() {
        guard splashVisible else { return }
        withAnimation(.easeOut(duration: 0.28)) {
            splashVisible = false
        }
    }
}

struct ContentView: View {
    @StateObject private var model = WebViewModel()

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            AureliaWebView(model: model)
                .ignoresSafeArea(.container, edges: .bottom)

            if model.splashVisible && model.loadError == nil {
                // Apple-style splash: opaque black, one logo dead-center
                // at the launch screen's size, no spinner. Opaque so the
                // web layer underneath can never show a second logo;
                // centered on the full screen (not the safe area) so it
                // lines up with UILaunchScreen with no jump.
                GeometryReader { geo in
                    ZStack {
                        Color.black
                        Image("LaunchLogo")
                            .resizable()
                            .frame(width: 140, height: 140)
                            .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
                .allowsHitTesting(false)
            }

            if let message = model.loadError {
                VStack(spacing: 16) {
                    Image("LaunchLogo")
                        .resizable()
                        .frame(width: 88, height: 88)
                    Text(message)
                        .font(.footnote)
                        .foregroundColor(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("再読み込み") {
                        model.loadError = nil
                        model.isLoading = true
                        model.reload?()
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255))
                    .cornerRadius(999)
                }
                .padding(24)
                .background(Color.black)
            }
        }
        .preferredColorScheme(.dark)
        .onOpenURL { url in
            // Fallback path if an aurelia://auth-callback link reaches the
            // app outside ASWebAuthenticationSession.
            model.handleAuthCallback?(url)
        }
    }
}

struct AureliaWebView: UIViewRepresentable {
    let model: WebViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.applicationNameForUserAgent = "AURELIA/\(AureliaConfig.appVersion)"
        // Always lay out with the mobile viewport. The default
        // (.recommended) already does this on iPhone, but pinning it keeps
        // the layout from ever falling back to a desktop-width viewport.
        configuration.defaultWebpagePreferences.preferredContentMode = .mobile

        let userContent = WKUserContentController()
        userContent.add(context.coordinator, name: "aureliaDownload")
        userContent.add(context.coordinator, name: "aureliaSplash")
        userContent.addUserScript(
            WKUserScript(source: Self.blobDownloadScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        userContent.addUserScript(
            WKUserScript(source: Self.inputFontSizeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        configuration.userContentController = userContent

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.isOpaque = false
        webView.backgroundColor = UIColor.black
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // No page-level pinch zoom: it leaves the layout shifted with the
        // left edge cut off, and the editor implements its own pinch
        // gestures (timeline zoom, preview manipulation) in JS, which the
        // scroll view's pinch recognizer would otherwise steal.
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.scrollView.maximumZoomScale = 1.0
        webView.scrollView.bouncesZoom = false

        context.coordinator.webView = webView
        model.handleAuthCallback = { [weak coordinator = context.coordinator] url in
            coordinator?.handleAuthCallback(url)
        }
        model.reload = { [weak webView] in
            if webView?.url == nil {
                webView?.load(URLRequest(url: AureliaConfig.homeURL))
            } else {
                webView?.reload()
            }
        }
        webView.load(URLRequest(url: AureliaConfig.homeURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    /// WKWebView cannot save `blob:` downloads (the editor's export path), so
    /// intercept download-anchor clicks for blob URLs and stream the bytes to
    /// native code in chunks, where they are written to a file and shared.
    private static let blobDownloadScript = """
    (function () {
      if (window.__aureliaDownloadHook) return;
      window.__aureliaDownloadHook = true;
      function send(payload) {
        try { window.webkit.messageHandlers.aureliaDownload.postMessage(payload); } catch (e) {}
      }
      async function handle(anchor) {
        var href = anchor.href || '';
        if (!href.startsWith('blob:')) return false;
        var name = anchor.getAttribute('download') || 'aurelia-export.mp4';
        try {
          var blob = await (await fetch(href)).blob();
          var id = String(Date.now()) + '-' + Math.random().toString(36).slice(2);
          send({ kind: 'start', id: id, name: name, size: blob.size });
          var chunkSize = 1024 * 1024;
          for (var offset = 0; offset < blob.size; offset += chunkSize) {
            var buf = await blob.slice(offset, offset + chunkSize).arrayBuffer();
            var bytes = new Uint8Array(buf);
            var binary = '';
            for (var i = 0; i < bytes.length; i += 32768) {
              binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
            }
            send({ kind: 'chunk', id: id, data: btoa(binary) });
          }
          send({ kind: 'end', id: id });
        } catch (e) {
          send({ kind: 'error', message: String(e) });
        }
        return true;
      }
      document.addEventListener('click', function (event) {
        var anchor = event.target && event.target.closest ? event.target.closest('a[download]') : null;
        if (anchor && (anchor.href || '').startsWith('blob:')) {
          event.preventDefault();
          event.stopPropagation();
          handle(anchor);
        }
      }, true);
      var originalClick = HTMLAnchorElement.prototype.click;
      HTMLAnchorElement.prototype.click = function () {
        if (this.hasAttribute('download') && (this.href || '').startsWith('blob:')) {
          handle(this);
          return;
        }
        return originalClick.apply(this, arguments);
      };
    })();
    """

    /// iOS auto-zooms the page when a focused input's font-size is under
    /// 16px, and the zoom (with the left edge cut off) persists after the
    /// keyboard closes. The site's inputs are 14–15px, so force 16px
    /// inside the app shell. The site should also fix this in its CSS so
    /// Safari behaves the same; this keeps the app correct regardless.
    private static let inputFontSizeScript = """
    (function () {
      var style = document.createElement('style');
      style.textContent = 'input, textarea, select { font-size: 16px !important; }';
      (document.head || document.documentElement).appendChild(style);
    })();
    """
}

final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
    private let model: WebViewModel
    weak var webView: WKWebView?
    private var downloadFiles: [String: (url: URL, handle: FileHandle)] = [:]
    private var httpDownloadDestinations: [ObjectIdentifier: URL] = [:]
    private var authSession: ASWebAuthenticationSession?
    private var splashFallback: DispatchWorkItem?

    init(model: WebViewModel) {
        self.model = model
        // Absolute fallback: even if navigation never finishes, the
        // splash overlay must not cover the app forever.
        let fallback = DispatchWorkItem { [weak model] in
            model?.dismissSplash()
        }
        splashFallback = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: fallback)
    }

    // MARK: - Navigation

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        // OAuth (Google login) must not run inside WKWebView: Google
        // rejects embedded web views. Hand the Supabase authorize URL to
        // ASWebAuthenticationSession, which uses the system browser.
        if isSupabaseAuthorizeURL(url) {
            decisionHandler(.cancel)
            DispatchQueue.main.async { self.startOAuthSession(authorizeURL: url) }
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme != "http" && scheme != "https" && scheme != "about" && scheme != "blob" && scheme != "data" {
            if UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
            }
            decisionHandler(.cancel)
            return
        }
        // Links that would open a new window: keep the app and its auth flow
        // inside the shell, send everything else to Safari.
        if navigationAction.targetFrame == nil, let host = url.host, !isInternalHost(host) {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().contains("attachment") {
            decisionHandler(.download)
            return
        }
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView.url?.host == AureliaConfig.homeHost || webView.url == nil {
            DispatchQueue.main.async { self.model.isLoading = true }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.async {
            self.model.isLoading = false
            self.model.loadError = nil
            // The page normally dismisses the splash itself via the
            // aureliaSplash message when its own splash hides. If that
            // signal never comes (old cached page, JS failure), fade
            // the overlay out anyway so it cannot stick or block entry.
            self.splashFallback?.cancel()
            let fallback = DispatchWorkItem { [weak self] in
                self?.model.dismissSplash()
            }
            self.splashFallback = fallback
            DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: fallback)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportLoadFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reportLoadFailure(error)
    }

    private func reportLoadFailure(_ error: Error) {
        let nsError = error as NSError
        // Ignore cancellations (e.g. a navigation replaced by a download).
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        DispatchQueue.main.async {
            self.model.isLoading = false
            self.splashFallback?.cancel()
            self.model.dismissSplash()
            if self.webView?.url == nil {
                self.model.loadError = "接続できませんでした。通信環境を確認して、もう一度お試しください。"
            }
        }
    }

    private func isInternalHost(_ host: String) -> Bool {
        host == AureliaConfig.homeHost
            || host.hasSuffix(".supabase.co")
            || host == "accounts.google.com"
            || host.hasSuffix(".google.com")
    }

    // MARK: - OAuth via ASWebAuthenticationSession

    private func isSupabaseAuthorizeURL(_ url: URL) -> Bool {
        url.host == AureliaConfig.supabaseAuthHost && url.path == "/auth/v1/authorize"
    }

    /// Runs the Supabase OAuth flow in the system browser session.
    ///
    /// The web app asks Supabase to redirect back to the site URL, where it
    /// reads the session from the URL fragment. Inside the app that return
    /// trip has to land on our custom scheme instead, so `redirect_to` is
    /// rewritten to `aurelia://auth-callback` (which must be allow-listed
    /// in the Supabase dashboard). The fragment Supabase returns there is
    /// then handed to the web view unchanged, so the site's existing
    /// fragment-parsing login code works as-is — no site change needed.
    private func startOAuthSession(authorizeURL: URL) {
        guard authSession == nil else { return }
        var components = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)
        var queryItems = components?.queryItems ?? []
        queryItems.removeAll { $0.name == "redirect_to" }
        queryItems.append(URLQueryItem(name: "redirect_to", value: AureliaConfig.authCallbackURL))
        components?.queryItems = queryItems
        guard let url = components?.url else { return }

        let session = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: AureliaConfig.authCallbackScheme
        ) { [weak self] callbackURL, error in
            guard let self else { return }
            self.authSession = nil
            if let callbackURL {
                self.handleAuthCallback(callbackURL)
            }
            // On cancel/error the web view is still on the login screen,
            // so the user can retry or use email-code login. Nothing to do.
            _ = error
        }
        session.presentationContextProvider = self
        // Share Safari's session so an already-signed-in Google account
        // can be picked with one tap.
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        if !session.start() {
            authSession = nil
        }
    }

    /// Loads the site with the OAuth result fragment attached, exactly as
    /// if Supabase had redirected the browser there.
    func handleAuthCallback(_ url: URL) {
        guard url.scheme?.lowercased() == AureliaConfig.authCallbackScheme,
              let callback = URLComponents(url: url, resolvingAgainstBaseURL: false),
              var home = URLComponents(url: AureliaConfig.homeURL, resolvingAgainstBaseURL: false) else {
            return
        }
        // Success arrives in the fragment; errors may arrive as a query.
        // The site only parses the fragment, so normalize to that.
        guard let fragment = callback.percentEncodedFragment ?? callback.percentEncodedQuery,
              !fragment.isEmpty else {
            return
        }
        home.percentEncodedFragment = fragment
        // The web view is already showing the home URL (the login screen is
        // the same document), so loading a URL that differs only by the
        // fragment would be a same-document fragment navigation: the page
        // never reloads and its init-time fragment parsing never runs,
        // leaving the user on the login screen. A unique query item forces
        // a full navigation so the site reads the token on load. The site
        // ignores unknown query parameters.
        var queryItems = home.queryItems ?? []
        queryItems.removeAll { $0.name == "authcb" }
        queryItems.append(URLQueryItem(
            name: "authcb",
            value: String(Int(Date().timeIntervalSince1970))
        ))
        home.queryItems = queryItems
        guard let target = home.url else { return }
        DispatchQueue.main.async {
            self.webView?.load(URLRequest(url: target))
        }
    }

    // MARK: - Downloads (http attachments)

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(suggestedFilename.isEmpty ? "aurelia-export.mp4" : suggestedFilename)
        try? FileManager.default.removeItem(at: destination)
        httpDownloadDestinations[ObjectIdentifier(download)] = destination
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = httpDownloadDestinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        if FileManager.default.fileExists(atPath: file.path) {
            presentShareSheet(for: file)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        DispatchQueue.main.async {
            self.model.loadError = nil
        }
    }

    // MARK: - Downloads (blob exports from the editor)

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "aureliaSplash" {
            // Page splash finished (editor/login is up): fade the
            // native logo out over it. No second logo underneath,
            // because the web splash hides its logo inside the app.
            DispatchQueue.main.async {
                self.splashFallback?.cancel()
                self.model.dismissSplash()
            }
            return
        }
        guard message.name == "aureliaDownload",
              let body = message.body as? [String: Any],
              let kind = body["kind"] as? String else {
            return
        }
        switch kind {
        case "start":
            guard let id = body["id"] as? String else { return }
            let rawName = (body["name"] as? String) ?? "aurelia-export.mp4"
            let safeName = rawName.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(safeName)
            try? FileManager.default.removeItem(at: url)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            if let handle = try? FileHandle(forWritingTo: url) {
                downloadFiles[id] = (url, handle)
            }
        case "chunk":
            guard let id = body["id"] as? String,
                  let base64 = body["data"] as? String,
                  let data = Data(base64Encoded: base64),
                  let entry = downloadFiles[id] else {
                return
            }
            entry.handle.write(data)
        case "end":
            guard let id = body["id"] as? String, let entry = downloadFiles.removeValue(forKey: id) else { return }
            try? entry.handle.close()
            presentShareSheet(for: entry.url)
        default:
            break
        }
    }

    private func presentShareSheet(for file: URL) {
        DispatchQueue.main.async {
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
                return
            }
            var presenter = root
            while let presented = presenter.presentedViewController {
                presenter = presented
            }
            let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            if let popover = sheet.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(
                    x: presenter.view.bounds.midX,
                    y: presenter.view.bounds.midY,
                    width: 0,
                    height: 0
                )
            }
            presenter.present(sheet, animated: true)
        }
    }

    // MARK: - Web UI (alerts, new windows, camera/mic)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if isSupabaseAuthorizeURL(url) {
                DispatchQueue.main.async { self.startOAuthSession(authorizeURL: url) }
            } else if let host = url.host, !isInternalHost(host) {
                UIApplication.shared.open(url)
            } else {
                webView.load(navigationAction.request)
            }
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        presentAlert(title: nil, message: message, actions: [UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler()
        }])
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        presentAlert(title: nil, message: message, actions: [
            UIAlertAction(title: "キャンセル", style: .cancel) { _ in completionHandler(false) },
            UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) }
        ])
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        present(alert)
    }

    @available(iOS 15.0, *)
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        decisionHandler(origin.host == AureliaConfig.homeHost ? .grant : .deny)
    }

    private func presentAlert(title: String?, message: String, actions: [UIAlertAction]) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        actions.forEach { alert.addAction($0) }
        present(alert)
    }

    private func present(_ viewController: UIViewController) {
        DispatchQueue.main.async {
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
                return
            }
            var presenter = root
            while let presented = presenter.presentedViewController {
                presenter = presented
            }
            presenter.present(viewController, animated: true)
        }
    }
}

extension Coordinator: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        return scene?.windows.first(where: { $0.isKeyWindow }) ?? UIWindow()
    }
}
