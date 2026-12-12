import Foundation
import WebKit

/// Decides which ticks of a web object's timer capture the page. Rasterizing the page is most of what a
/// web object costs, so a page that has not changed is not captured again, apart from a slow refresh
/// that catches what the page can't report (such as an animated image in a CSS background).
struct WebCaptureSchedule {
    static let refreshInterval: TimeInterval = 1
    /// A frame reports that it is still moving every 0.5 seconds, or every second once WebKit throttles
    /// the timers of a hidden page, so a frame that stops reporting (a removed frame that didn't say so)
    /// is taken to have stopped
    static let movingReportLifetime: TimeInterval = 3

    private var hasChange = true
    private var lastCaptureTime: TimeInterval?
    /// The last time each moving frame reported
    private var movingFrames: [String: TimeInterval] = [:]

    mutating func noteChange(inFrame frame: String, isMoving: Bool, at time: TimeInterval) {
        hasChange = true
        movingFrames[frame] = isMoving ? time : nil
    }

    func isDue(at time: TimeInterval) -> Bool {
        if hasChange || movingFrames.values.contains(where: { time - $0 < Self.movingReportLifetime }) { return true }
        guard let lastCaptureTime, time >= lastCaptureTime else { return true }
        return time - lastCaptureTime >= Self.refreshInterval
    }

    mutating func noteCapture(at time: TimeInterval) {
        hasChange = false
        lastCaptureTime = time
        movingFrames = movingFrames.filter { time - $0.value < Self.movingReportLifetime }
    }
}

/// Lets a page report when what it shows may have changed. It runs in every frame, so cross-origin
/// frames report too. Content that changes without the DOM changing (videos, canvases, animated
/// images, CSS and SVG animations, drawing on animation frames) makes its frame report that it is
/// moving while it is on the page. Reports don't wait for animation frames, which WebKit stops while
/// the page counts as hidden.
@MainActor
final class WebPageChangeWatch: NSObject, WKScriptMessageHandler {
    private static let messageName = "vcamPageChange"

    var onChange: ((_ frame: String, _ isMoving: Bool) -> Void)?

    /// The content controller keeps its handlers until they are removed, so `remove(from:)` must be called
    func install(in controller: WKUserContentController) {
        controller.add(self, name: Self.messageName)
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    func remove(from controller: WKUserContentController) {
        controller.removeScriptMessageHandler(forName: Self.messageName)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let frame = body["frame"] as? String,
              let isMoving = body["moving"] as? Bool else { return }
        onChange?(frame, isMoving)
    }

    private static let script = """
(() => {
  const handler = window.webkit?.messageHandlers?.\(messageName);
  if (!handler || window.__vcamPageChangeWatch) { return; }
  window.__vcamPageChangeWatch = true;

  const frame = Math.random().toString(36).slice(2);
  const requestFrame = window.requestAnimationFrame.bind(window);
  let lastFrameRequest = -Infinity;
  window.requestAnimationFrame = function (callback) {
    lastFrameRequest = performance.now();
    return requestFrame(callback);
  };

  const animatedImage = /\\.(gif|webp|apng|avif)([?#]|$)|^data:image\\/(gif|webp|apng|avif)/i;
  const isMoving = () =>
    performance.now() - lastFrameRequest < 1000 ||
    document.querySelector('video, canvas, embed, object, animate, animateMotion, animateTransform, set') !== null ||
    Array.from(document.images).some((image) => animatedImage.test(image.currentSrc || image.src)) ||
    document.getAnimations().some((animation) => animation.playState === 'running');

  let moving = false;
  const report = () => {
    moving = isMoving();
    handler.postMessage({ frame, moving });
  };

  new MutationObserver(report).observe(document, { subtree: true, childList: true, attributes: true, characterData: true });
  for (const type of ['load', 'error', 'scroll', 'resize', 'animationstart', 'transitionrun', 'play', 'input', 'pointermove', 'pointerdown', 'pointerup', 'keydown', 'focusin', 'focusout']) {
    window.addEventListener(type, report, { capture: true, passive: true });
  }
  document.fonts?.addEventListener('loadingdone', report);
  // Something may have started or stopped moving without a change to the DOM, and a moving frame keeps saying so
  setInterval(() => {
    if (moving || isMoving()) { report(); }
  }, 500);
  window.addEventListener('pagehide', () => handler.postMessage({ frame, moving: false }));
})();
"""
}
