import AppKit

@MainActor
@Observable
public final class PasteboardObserver {
    public static let shared = PasteboardObserver()

    @ObservationIgnored nonisolated(unsafe) private var timer: Timer?
    @ObservationIgnored private var lastChangeCount: Int = 0

    private let pasteboard: NSPasteboard = .general

    public private(set) var hasImage = false

    private init() {
        observe()
    }

    deinit {
        timer?.invalidate()
        timer = nil
    }

    public func observe() {
        timer?.invalidate()
        timer = Timer.scheduledTimerOnMain(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.lastChangeCount != self.pasteboard.changeCount {
                self.lastChangeCount = self.pasteboard.changeCount
                self.hasImage = self.pasteboard.canReadObject(forClasses: [NSImage.self])
            }
        }
    }

    public func dispose() {
        timer?.invalidate()
        timer = nil
    }

    /// The image as a file. Encoding a large one takes hundreds of milliseconds, so it runs off the main actor,
    /// and only once the image is asked for
    func writeImage() async throws -> URL? {
        guard let image = pasteboard.readObjects(forClasses: [NSImage.self])?.first as? NSImage else { return nil }
        let url = URL.temporaryDirectory.appending(path: "vcam_clipboard.png")
        try await Self.write(image, to: url)
        return url
    }

    @concurrent
    private nonisolated static func write(_ image: sending NSImage, to url: URL) async throws {
        try image.writeAsPNG(to: url)
    }
}

extension Timer {
    @MainActor @discardableResult static func scheduledTimerOnMain(withTimeInterval: TimeInterval, repeats: Bool, block: @escaping @MainActor (Timer) -> Void) -> Timer {
        Timer.scheduledTimer(withTimeInterval: withTimeInterval, repeats: repeats) { timer in
            nonisolated(unsafe) let timer: Timer = timer
            MainActor.assumeIsolated {
                block(timer)
            }
        }
    }
}
