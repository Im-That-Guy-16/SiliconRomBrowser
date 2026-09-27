import AppKit
import AVFoundation
import SwiftUI

/// Plays a game's video snap: muted by default, looping, starting shortly after the selection settles.
/// Pauses while Game Browser isn't the active app (for example while a game is running).
struct VideoSnapView: NSViewRepresentable {
    let url: URL?
    var isMuted = true
    var startDelay: Duration = .milliseconds(700)
    /// Called with true once frames are showing, so the screenshot underneath can hide.
    var onPlaying: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> VideoSnapPlayerView {
        let view = VideoSnapPlayerView()
        view.onPlaying = onPlaying
        return view
    }

    func updateNSView(_ view: VideoSnapPlayerView, context: Context) {
        view.onPlaying = onPlaying
        view.isMuted = isMuted
        view.load(url: url, startDelay: startDelay)
    }

    static func dismantleNSView(_ view: VideoSnapPlayerView, coordinator: ()) {
        view.stop()
    }
}

final class VideoSnapPlayerView: NSView {
    private let playerLayer = AVPlayerLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var currentURL: URL?
    private var pendingStart: DispatchWorkItem?
    private var readyObservation: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []
    var onPlaying: (Bool) -> Void = { _ in }

    var isMuted = true {
        didSet { player?.isMuted = isMuted }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspect
        playerLayer.opacity = 0
        layer?.addSublayer(playerLayer)

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.player?.pause()
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.looper != nil {
                self?.player?.play()
            }
        })
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    func load(url: URL?, startDelay: Duration) {
        guard url != currentURL else { return }
        stop()
        currentURL = url
        // Only local files: remote snaps would need the ScreenScraper account on every request.
        guard let url, url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return }

        let work = DispatchWorkItem { [weak self] in
            self?.start(url)
        }
        pendingStart = work
        let seconds = Double(startDelay.components.seconds) + Double(startDelay.components.attoseconds) / 1e18
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func start(_ url: URL) {
        let item = AVPlayerItem(url: url)
        let queue = AVQueuePlayer()
        queue.isMuted = isMuted
        queue.actionAtItemEnd = .advance
        looper = AVPlayerLooper(player: queue, templateItem: item)
        player = queue
        playerLayer.player = queue

        readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.35)
                self.playerLayer.opacity = 1
                CATransaction.commit()
                self.onPlaying(true)
            }
        }

        if NSApp.isActive {
            queue.play()
        }
    }

    func stop() {
        pendingStart?.cancel()
        pendingStart = nil
        readyObservation = nil
        player?.pause()
        looper?.disableLooping()
        looper = nil
        player = nil
        playerLayer.player = nil
        playerLayer.opacity = 0
        currentURL = nil
        // Deferred: this can run during a SwiftUI update, which mustn't change view state directly.
        let callback = onPlaying
        DispatchQueue.main.async { callback(false) }
    }
}
