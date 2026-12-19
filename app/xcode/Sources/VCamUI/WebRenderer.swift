import Foundation
import CoreImage
import WebKit
import SwiftUI
import VCamEntity

@MainActor
public final class WebRenderer {
    public let resource: Resource
    public var size: CGSize
    public var fps: Int
    public let cropRect = CGRect.unit
    public var filter: ImageFilter? {
        didSet { renderWebViewTexture() }
    }

    public var outputPixelWidth: CGFloat? {
        didSet {
            guard outputPixelWidth != oldValue else { return }
            renderWebViewTexture()
        }
    }

    private let webView: WKWebView
    private let changeWatch = WebPageChangeWatch()
    private var captureSchedule = WebCaptureSchedule()
    private var timer: Timer?
    private var render: ((CIImage) -> Void)?

    // Prevent overlapping snapshots when rasterization is slower than the timer interval
    private var isSnapshotInFlight = false

    private var isObjectHidden = false
    private var isOutputWatched = true
    private var isPaused = false
    /// A page that is still loading stays visible, since its scripts may wait for that to lay it out
    private var hasLoaded = false

    private var lastFrame = CIImage.empty()

    private var delegator: WebViewDelegator?

    private let viewHolder = WebRenderer.makeViewHolder()

    // A unique key so that each web object can open its own interact window
    private let interactWindowId = "WebRendererInteract-\(UUID().uuidString)"

    public var css: String? {
        didSet {
            applyCurrentCSS()
        }
    }

    public var javaScript: String? {
        didSet {
            applyCurrentJavaScript()
        }
    }

    public let onFetchMetadata: ((VCamTagMetadata) -> Void)?

    public enum Resource: Equatable {
        case url(URL)
        case path(bookmark: Data)

        public var value: (url: URL?, bookmark: Data?) {
            switch self {
            case .url(let url):
                return (url, nil)
            case .path(let bookmark):
                return (nil, bookmark)
            }
        }

        public var url: URL? {
            switch self {
            case .url(let url):
                return url
            case .path(let bookmark):
                var isStale = false
                return try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale)
            }
        }
    }

    isolated deinit {
        stopRendering()
    }

    public init(resource: Resource, size: CGSize, fps: Int, css: String?, js: String?, onFetchMetadata: ((VCamTagMetadata) -> Void)? = nil) {
        self.resource = resource
        self.size = size
        self.fps = fps
        self.css = css
        self.javaScript = js
        self.onFetchMetadata = onFetchMetadata

        let webView = Self.makeWebView(url: resource.url, size: size, window: viewHolder, changeWatch: changeWatch)
        self.webView = webView

        updateCapturing()
        changeWatch.onChange = { [weak self] frame, isMoving in
            self?.captureSchedule.noteChange(inFrame: frame, isMoving: isMoving, at: ProcessInfo.processInfo.systemUptime)
        }

        delegator = WebViewDelegator { [weak self] in
            guard let self = self else { return }
            self.applyCurrentCSS()
            self.applyCurrentJavaScript()
            self.webView.readMetadata(renderer: self)
            self.renderWebViewTexture()
            self.hasLoaded = true
            self.updateCapturing()
        }
        webView.navigationDelegate = delegator
        webView.uiDelegate = delegator
    }

    fileprivate func update(by metadata: VCamTagMetadata) {
        if metadata.width != nil || metadata.height != nil {
            size = .init(width: metadata.width ?? Int(size.width), height: metadata.height ?? Int(size.height))
            webView.frame.size = size
            viewHolder.contentView?.frame.size = size
        }

        if let fps = metadata.fps, self.fps != fps {
            self.fps = fps
            updateCapturing()
        }

        onFetchMetadata?(metadata)
    }


    private static func makeWebView(url: URL?, size: CGSize, window: NSWindow, changeWatch: WebPageChangeWatch) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        changeWatch.install(in: configuration.userContentController)
        let webView = WKWebView(frame: .init(origin: .zero, size: size), configuration: configuration)
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/102.0.5005.61 Safari/537.36"
        webView.wantsLayer = true
        webView.layer?.backgroundColor = .clear
        webView.setValue(false, forKey: "drawsBackground") // https://developer.apple.com/forums/thread/121139
        if let url = url {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            webView.load(request)
        }

        let containerView = NSView()
        containerView.addSubview(webView)
        containerView.frame.size = size
        window.contentView = containerView // It seems that the YouTube Live chat's JS won't work unless it belongs to a window and is not hidden.
        return webView
    }

    /// A window the page stays visible in, since WebKit treats an occluded window's page as hidden,
    /// which stops CSS animations and requestAnimationFrame and throttles timers.
    /// It is kept above every other window on all spaces and through hiding the app, and stays transparent and click-through.
    private static func makeViewHolder() -> NSWindow {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false) // An empty window never counts as visible
        window.isReleasedWhenClosed = false
        window.level = .init(Int(CGWindowLevelForKey(.maximumWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.canHide = false
        window.isExcludedFromWindowsMenu = true
        window.ignoresMouseEvents = true
        window.alphaValue = 0
        return window
    }

    private func makeTimer() -> Timer? {
        guard !isObjectHidden, !isPaused, fps > 0 else { return nil }
        let fps = isOutputWatched ? fps : min(fps, RenderTextureManager.unwatchedFPS)
        return Timer.scheduledTimerOnMain(withTimeInterval: 1.0 / TimeInterval(fps), repeats: true) { [weak self] _ in
            guard let self, self.captureSchedule.isDue(at: ProcessInfo.processInfo.systemUptime) else { return }
            self.renderWebViewTexture()
        }
    }

    /// Captures the page only while something shows it. A page that animates costs its own drawing and the window
    /// server's even without captures, so its window leaves the screen too, which makes WebKit suspend the animation
    private func updateCapturing() {
        // The old timer stays scheduled on the RunLoop unless invalidated
        timer?.invalidate()
        timer = makeTimer()
        if isObjectHidden, hasLoaded {
            viewHolder.orderOut(nil)
        } else if !viewHolder.isVisible {
            viewHolder.orderFrontRegardless()
        }
    }

    private func renderWebViewTexture() {
        // Skip the expensive web-view rasterization while no consumer is registered
        guard render != nil, !isSnapshotInFlight else { return }
        isSnapshotInFlight = true
        // A change reported from here on may not be in this capture, so it makes the next one due
        captureSchedule.noteCapture(at: ProcessInfo.processInfo.systemUptime)
        webView.takeWebViewSnapshot(with: snapshotConfiguration) { [weak self] image in
            guard let self else { return }
            self.isSnapshotInFlight = false
            guard let image else { return }
            self.lastFrame = image
            self.render?(self.filtered(image))
        }
    }

    private var snapshotConfiguration: WKSnapshotConfiguration? {
        // A blur's radius is in image pixels, so a smaller capture would make it look stronger
        guard filter == nil, let outputPixelWidth else { return nil }
        // snapshotWidth is in points, and the capture comes back that many times the backing scale
        let width = outputPixelWidth / (webView.window ?? viewHolder).backingScaleFactor
        guard width < size.width else { return nil }
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(value: width)
        return configuration
    }

    private func applyCurrentCSS() {
        guard let css = css, !css.isEmpty else {
            return
        }
        webView.applyCSS(css)
    }

    private func applyCurrentJavaScript() {
        guard let javaScript = javaScript, !javaScript.isEmpty else {
            return
        }
        webView.evaluateJavaScript(javaScript, completionHandler: nil)
    }

    public func showWindow() {
        let webView = self.webView
        let containerView = webView.superview
        webView.removeFromSuperview()

        let windowId = interactWindowId
        MacWindowManager.shared.open(
            WebRendererInteractView(webView: webView, size: size) {
                MacWindowManager.shared.close(id: windowId)
            },
            id: windowId
        ) { [weak self] in
            self?.renderWebViewTexture()
            containerView?.addSubview(webView)
        }
    }

    final class WebViewDelegator: NSObject, WKNavigationDelegate, WKUIDelegate {
        init(didFinish: @escaping () -> Void) {
            self.didFinish = didFinish
            super.init()
        }

        let didFinish: () -> Void

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            didFinish()
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            // Only for a mouse click, so that a page opening windows by script can't replace itself in the scene
            if navigationAction.buttonNumber != 0 {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }

    public struct VCamTagMetadata {
        var width: Int?
        var height: Int?
        var fps: Int?
        var hasChange: Bool {
            width != nil || height != nil || fps != nil
        }
    }
}

private extension WKWebView {
    // The completion is always called so that the caller can track in-flight snapshots
    func takeWebViewSnapshot(with configuration: WKSnapshotConfiguration?, completion: @escaping @MainActor (CIImage?) -> Void) {
        takeSnapshot(with: configuration) { image, _ in
            guard let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                completion(nil)
                return
            }
            Task.detached(priority: .userInitiated) {
                let ciImage = cgImage.bitmapCIImage()
                await completion(ciImage)
            }
        }
    }
}

private extension CGImage {
    /// Core Image would otherwise read a `CGImage` while rendering, which blocks the main thread
    func bitmapCIImage() -> CIImage {
        guard alphaInfo == .premultipliedFirst, byteOrderInfo == .order32Little, bitsPerPixel == 32,
              let data = dataProvider?.data else {
            return CIImage(cgImage: self)
        }
        return CIImage(bitmapData: data as Data, bytesPerRow: bytesPerRow, size: .init(width: width, height: height), format: .BGRA8, colorSpace: colorSpace)
    }
}

private struct WebRendererInteractView: MacWindow {
    let webView: WKWebView
    let size: CGSize
    let close: () -> Void

    var windowTitle: String { String(localized: .interact) }

    var body: some View {
        ModalSheet(doneTitle: String(localized: .done), done: close) {
            WebViewContainer(webView: webView)
            .frame(width: size.width, height: size.height)
        }
    }
}

private struct WebViewContainer: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView {
        webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
    }
}

@MainActor
extension WebRenderer: OutputFittedRenderer {
    public func setRenderTexture(updator: @escaping (CIImage) -> Void) {
        render = updator
        renderWebViewTexture()
    }

    public func snapshot() async -> CIImage {
        if !lastFrame.extent.isEmpty {
            return lastFrame
        }
        // Take a single frame on demand while no consumer has rendered one yet
        return await withCheckedContinuation { continuation in
            webView.takeWebViewSnapshot(with: snapshotConfiguration) { image in
                continuation.resume(returning: image ?? .empty())
            }
        }
    }

    public func disableRenderTexture() {
        render = nil
    }

    public func setObjectHidden(_ isHidden: Bool) {
        guard isHidden != isObjectHidden else { return }
        isObjectHidden = isHidden
        updateCapturing()
        if !isHidden {
            renderWebViewTexture()
        }
    }

    public func setOutputWatched(_ isWatched: Bool) {
        guard isWatched != isOutputWatched else { return }
        isOutputWatched = isWatched
        updateCapturing()
    }

    public func pauseRendering() {
        isPaused = true
        updateCapturing()
    }

    public func resumeRendering() {
        isPaused = false
        updateCapturing()
    }

    public func stopRendering() {
        MacWindowManager.shared.close(id: interactWindowId)
        render = nil
        timer?.invalidate()
        timer = nil
        // A load that finishes later must not bring the window back
        webView.navigationDelegate = nil
        changeWatch.remove(from: webView.configuration.userContentController)
        viewHolder.contentView = nil
        viewHolder.close()
    }
}

private extension WKWebView {
    func applyCSS(_ css: String) {
        let jsString = """
(function () {
  let prevElement_My9jGxsf = document.getElementById('vcamcss_My9jGxsf');
  if (prevElement_My9jGxsf) {
    document.head.removeChild(prevElement_My9jGxsf);
  }

  var style_My9jGxsf = document.createElement('style');
  style_My9jGxsf.setAttribute('id', 'vcamcss_My9jGxsf');
  style_My9jGxsf.innerHTML = `
  \(css)
  `;
  document.head.appendChild(style_My9jGxsf);
}());
"""
        evaluateJavaScript(jsString, completionHandler: nil)
    }

    func readMetadata(renderer: WebRenderer) {
        let jsString = """
(function () {
  const vcamMetas = document.getElementsByTagName('vcam-meta');
  if (vcamMetas.length == 0) { return null; }
  const vcamMeta = vcamMetas[0];
  return {
    'width': vcamMeta.getAttribute('width'),
    'height': vcamMeta.getAttribute('height'),
    'fps': vcamMeta.getAttribute('fps')
  };
}());
"""
        evaluateJavaScript(jsString) { response, error in
            guard let result = response as? [String: String?] else {
                return
            }

            let meta = WebRenderer.VCamTagMetadata(
                width: result["width"]?.flatMap(Int.init),
                height: result["height"]?.flatMap(Int.init),
                fps: result["fps"]?.flatMap(Int.init)
            )

            guard meta.hasChange else { return }

            DispatchQueue.main.async {
                renderer.update(by: meta)
            }
        }
    }
}
