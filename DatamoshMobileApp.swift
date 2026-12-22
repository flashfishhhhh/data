import SwiftUI
import WebKit
import Network
import Photos
import AVFoundation
import UniformTypeIdentifiers

@main
struct DatamoshMobileApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .ignoresSafeArea()
                .preferredColorScheme(.dark)
        }
    }
}

struct ContentView: View {
    @StateObject private var boot = BootState()
    var body: some View {
        ZStack {
            WebView(boot: boot)
                .ignoresSafeArea()
            if !boot.loaded {
                VStack(spacing: 16) {
                    Text("DATAMOSH")
                        .font(.system(size: 44, weight: .black))
                        .foregroundColor(.white)
                    Text(boot.status)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.gray)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    if boot.failed {
                        Button("Retry") { boot.retry?() }
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 28).padding(.vertical, 12)
                            .background(Color.green)
                            .cornerRadius(24)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .ignoresSafeArea()
            }
        }
        .background(Color.black)
    }
}

final class BootState: ObservableObject {
    @Published var loaded = false
    @Published var failed = false
    @Published var status = "Starting…"
    var retry: (() -> Void)?
    func set(_ status: String, failed: Bool = false) {
        DispatchQueue.main.async {
            self.status = status
            self.failed = failed
            NSLog("[DATAMOSH] %@", status)
        }
    }
    func markLoaded(_ detail: String) {
        DispatchQueue.main.async {
            self.loaded = true
            self.failed = false
            NSLog("[DATAMOSH] loaded %@", detail)
        }
    }
}

// Tiny localhost HTTP server so the page runs in a secure context
// (127.0.0.1 is trustworthy), which WebCodecs + getUserMedia require.
final class LocalServer {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "datamosh.localserver")
    private var attempts = 0
    private var finished = false
    var onReady: ((URL) -> Void)?
    var onStatus: ((String, Bool) -> Void)?
    var onGiveUp: (() -> Void)?

    func start() {
        attempts += 1
        guard let htmlURL = Bundle.main.url(forResource: "index", withExtension: "html"),
              let data = try? Data(contentsOf: htmlURL) else {
            onStatus?("index.html missing from app bundle", true)
            onGiveUp?()
            return
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: params) else {
            retryOrGiveUp("Could not create local server")
            return
        }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] conn in
            self?.handle(conn, data: data)
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                if let port = listener.port, !self.finished {
                    self.finished = true
                    let url = URL(string: "http://127.0.0.1:\(port.rawValue)/")!
                    DispatchQueue.main.async { self.onReady?(url) }
                }
            case .waiting(let error):
                self.onStatus?("Local server waiting: \(error.localizedDescription)", false)
                self.retryOrGiveUp("Local server waiting")
            case .failed(let error):
                self.retryOrGiveUp("Local server failed: \(error.localizedDescription)")
            case .cancelled:
                break
            default:
                break
            }
        }
        listener.start(queue: queue)
        // Watchdog: never sit on a silent black screen. If the listener
        // has not become ready quickly, retry, then fall back.
        queue.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, !self.finished else { return }
            self.retryOrGiveUp("Local server timed out")
        }
    }

    private func retryOrGiveUp(_ reason: String) {
        guard !finished else { return }
        listener?.cancel()
        listener = nil
        if attempts < 3 {
            onStatus?("\(reason) — retrying (\(attempts + 1)/3)…", false)
            queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.start()
            }
        } else {
            finished = true
            onStatus?("\(reason) — loading page directly…", false)
            DispatchQueue.main.async { [weak self] in self?.onGiveUp?() }
        }
    }

    private func handle(_ conn: NWConnection, data: Data) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
            let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(data.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            var response = Data(header.utf8)
            response.append(data)
            conn.send(content: response, completion: .contentProcessed { _ in
                conn.cancel()
            })
        }
    }
}

final class WebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    weak var webView: WKWebView?
    var boot: BootState?
    private var reloads = 0

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript(
            "String(window.isSecureContext)+' ready='+String(!!window.__dmReady)+' splash='+!!document.getElementById('splash')"
        ) { [weak self] result, _ in
            self?.boot?.markLoaded("\(result ?? "?") url=\(webView.url?.absoluteString ?? "?")")
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        boot?.set("Page failed to load: \(error.localizedDescription)", failed: true)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        boot?.set("Page failed to load: \(error.localizedDescription)", failed: true)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reloads += 1
        if reloads <= 2 {
            boot?.set("Page process stopped — reloading…")
            webView.reload()
        } else {
            boot?.set("Page process keeps stopping. Tap Retry.", failed: true)
        }
    }

    // Grant camera/mic capture to our own bundled page (iOS 15+).
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }

    // DOWNLOAD / SHARE bridge, two separate jobs, never mixed:
    // {action: "download"|"share", name, data(base64 data URL)}
    // download -> straight into the photo album, nothing else.
    // share -> UIActivityViewController system share sheet, nothing else.
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "datamoshSave",
              let body = message.body as? [String: Any]
        else { return }
        let action = (body["action"] as? String) ?? "download"
        if action == "torch" {
            let on = (body["on"] as? Bool)
                ?? (body["on"] as? NSNumber)?.boolValue ?? false
            setTorch(on)
            return
        }
        guard let name = body["name"] as? String,
              let dataURL = body["data"] as? String,
              let comma = dataURL.firstIndex(of: ","),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
        else { return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do { try data.write(to: tmp) } catch { return }
        if action == "share" {
            presentShare(tmp)
            return
        }
        let ext = (name as NSString).pathExtension.lowercased()
        guard ["mp4", "mov", "m4v"].contains(ext) else {
            presentAlert("存不了相簿", "這個格式相簿不收，請改用 SHARE 分享出去。")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    self.presentAlert("沒有相簿權限", "到 設定 → DATAMOSH → 照片，允許加入相簿後再按一次 SAVE TO ALBUM。")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tmp)
            }) { ok, _ in
                if !ok {
                    DispatchQueue.main.async {
                        self.presentAlert("存相簿失敗", "再按一次 SAVE TO ALBUM 試試，或用 SHARE 分享出去。")
                    }
                }
            }
        }
    }

    // Torch for the camera page. WKWebView owns the running capture
    // session, so never build our own session here: lock the back
    // camera device that session is using, set torchMode, unlock,
    // then ALWAYS answer the page via window.__dmTorchResult(ok, on)
    // — the page waits 1.5s for that ack and honestly reports
    // "Flashlight Did Not Respond" if it never arrives. The old
    // version used the default device, failed silently, and never
    // answered, so the button could never light up.
    private func setTorch(_ on: Bool) {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera],
            mediaType: .video, position: .back)
        guard let device = discovery.devices.first(where: { $0.hasTorch })
                ?? AVCaptureDevice.default(.builtInWideAngleCamera,
                                           for: .video, position: .back),
              device.hasTorch else {
            NSLog("[DATAMOSH] torch: no back camera with torch")
            answerTorch(ok: false, on: on)
            return
        }
        guard device.isTorchAvailable,
              device.isTorchModeSupported(on ? .on : .off) else {
            NSLog("[DATAMOSH] torch: unavailable or mode unsupported (on=%@)",
                  on ? "true" : "false")
            answerTorch(ok: false, on: on)
            return
        }
        do {
            try device.lockForConfiguration()
            device.torchMode = on ? .on : .off
            let applied = device.torchMode == (on ? .on : .off)
            device.unlockForConfiguration()
            NSLog("[DATAMOSH] torch %@ applied=%@",
                  on ? "on" : "off", applied ? "true" : "false")
            answerTorch(ok: applied, on: on)
        } catch {
            NSLog("[DATAMOSH] torch lock failed: %@",
                  error.localizedDescription)
            answerTorch(ok: false, on: on)
        }
    }

    private func answerTorch(ok: Bool, on: Bool) {
        let js = "window.__dmTorchResult && window.__dmTorchResult(\(ok), \(on))"
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    private func presentAlert(_ title: String, _ message: String) {
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.windows.first?.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        top.present(alert, animated: true)
    }

    private func presentShare(_ url: URL) {
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.windows.first?.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        top.present(sheet, animated: true)
    }
}

struct WebView: UIViewRepresentable {
    @ObservedObject var boot: BootState
    func makeCoordinator() -> WebViewCoordinator {
        let c = WebViewCoordinator()
        c.boot = boot
        return c
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let bridge = """
        (function(){
          var blobs = {};
          var origCreate = URL.createObjectURL.bind(URL);
          URL.createObjectURL = function(obj){
            var u = origCreate(obj);
            try { blobs[u] = obj; } catch(e){}
            return u;
          };
          function send(action, name, blob){
            var r = new FileReader();
            r.onload = function(){
              window.webkit.messageHandlers.datamoshSave.postMessage(
                {action:action, name:name, data:r.result});
            };
            r.readAsDataURL(blob);
          }
          document.addEventListener('click', function(ev){
            var a = ev.target.closest ? ev.target.closest('a[download]') : null;
            if (a && blobs[a.href]) {
              ev.preventDefault(); ev.stopPropagation();
              send('download', a.download || 'datamosh.mp4', blobs[a.href]);
            }
          }, true);
          if (navigator.share) {
            var origShare = navigator.share.bind(navigator);
            navigator.share = function(payload){
              if (payload && payload.files && payload.files[0]) {
                send('share', payload.files[0].name || 'datamosh.mp4', payload.files[0]);
                return Promise.resolve();
              }
              return origShare(payload);
            };
          }
        })();
        """
        config.userContentController.addUserScript(
            WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(context.coordinator, name: "datamoshSave")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.webView = webView

        let server = LocalServer()
        // Keep the server alive for the app's lifetime.
        objc_setAssociatedObject(webView, "datamoshServer", server, .OBJC_ASSOCIATION_RETAIN)
        boot.retry = { [weak webView] in
            guard let webView = webView else { return }
            if webView.url != nil {
                webView.reload()
            } else {
                server.start()
            }
        }
        server.onStatus = { [weak boot] status, failed in
            boot?.set(status, failed: failed)
        }
        server.onReady = { [weak boot] url in
            boot?.set("Loading page…")
            webView.load(URLRequest(url: url))
        }
        server.onGiveUp = { [weak boot] in
            // Last resort: render the bundled page directly so the app
            // is never a silent black screen. Camera/codec may be
            // limited without the localhost secure context, and the
            // boot overlay log line records isSecureContext.
            guard let htmlURL = Bundle.main.url(forResource: "index", withExtension: "html"),
                  let html = try? String(contentsOf: htmlURL, encoding: .utf8) else {
                boot?.set("index.html missing from app bundle", failed: true)
                return
            }
            webView.loadHTMLString(html, baseURL: URL(string: "http://127.0.0.1/"))
        }
        boot.set("Starting local server…")
        server.start()
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
