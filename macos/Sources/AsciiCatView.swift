// Adapted from ascii-reef's AsciiReefView (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
import AppKit
import ScreenSaver
import os

private let log = Logger(subsystem: "com.alawi17v.AsciiCat", category: "saver")

@objc(AsciiCatView)
public final class AsciiCatView: ScreenSaverView {
    private var canvas: SurfaceCanvas?
    /// The displays draw their scenes one after another on a thread of their own, as long as that keeps up.
    /// When frames are left out there, each display draws on its own.
    private static let together = DispatchQueue(label: "com.alawi17v.AsciiCat.scenes", qos: .userInteractive)
    private let alone = DispatchQueue(label: "com.alawi17v.AsciiCat.scene", qos: .userInteractive)
    private static var apart = false
    private static var missed = (count: 0, since: 0.0)
    private var took: Double = 0
    /// a frame is being drawn: the scene and the canvas are the other thread's until it is back
    private var busy = false
    private var scene: CatScene?
    private var lastFrame: CFTimeInterval = 0
    private var stopped = false
    private var prefs = Settings.current
    private var stage: Stage?
    private static let live = NSHashTable<AsciiCatView>.weakObjects()
    private var startedAt: CFTimeInterval = 0
    private var dismissedAt: CFTimeInterval?
    private var lastWatch: CFTimeInterval = 0
    private var dormant = false
    /// frames that made it to the screen (the test host reads this)
    @objc public private(set) dynamic var framesDrawn = 0

    public override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        stage?.close()
    }

    private func setUp() {
        animationTimeInterval = 1 / Double(Settings.current.fps)
        wantsLayer = true
        AsciiCatView.live.add(self)
        log.info("view \(Int(self.bounds.width))x\(Int(self.bounds.height)) in \(ProcessInfo.processInfo.processName, privacy: .public)[\(getpid())]")
        guard let cv = SurfaceCanvas(size: bounds.size) else { return }
        cv.autoresizingMask = [.width, .height]
        addSubview(cv)
        canvas = cv
        // Since macOS 14 the host process is kept around after the saver is dismissed and stopAnimation is
        // not always called, so listen for the system-wide notice as well.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(saverWillStop),
            name: Notification.Name("com.apple.screensaver.willstop"), object: nil)
    }

    /// The little picture in System Settings. Judged by size: `isPreview` is not reliable on recent systems.
    private var isThumbnail: Bool { bounds.width < 520 || bounds.height < 340 }

    public override func startAnimation() {
        super.startAnimation()
        stopped = false
        lastFrame = 0
        startedAt = CACurrentMediaTime()
        dismissedAt = nil
        dormant = false
        log.info("start \(Int(self.bounds.width))x\(Int(self.bounds.height))")
        readOptions()
    }

    public override func stopAnimation() {
        super.stopAnimation()
        log.info("stop \(Int(self.bounds.width))x\(Int(self.bounds.height))")
        stage?.close()
    }

    private func readOptions() {
        prefs = Settings.current
        animationTimeInterval = 1 / Double(prefs.fps)
    }

    /// System Settings loads the saver into the same kind of host process as the real screen saver. What
    /// tells them apart is who is in front: the login window or ScreenSaverEngine for the real thing.
    private var isRealScreenSaver: Bool {
        guard ProcessInfo.processInfo.processName == "legacyScreenSaver" else { return true }
        if AsciiCatView.isRunning("com.apple.ScreenSaver.Engine") { return true }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.loginwindow"
    }

    @objc private func saverWillStop(_ note: Notification) {
        guard !isThumbnail else { return }
        log.info("willstop: leaving")
        stopped = true
        if #available(macOS 14.0, *) {
            // Nothing will ask us to go away; without this the process would live on behind the desktop.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { exit(0) }
        }
    }

    public override func draw(_ rect: NSRect) {
        NSColor.black.setFill()
        rect.fill()
    }

    public override func animateOneFrame() {
        guard !stopped else { return }
        watchForDismissal()
        guard !dormant else { return }
        drawFrame()
    }

    private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private static var screenIsLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private var mayBeSeen: Bool {
        isRealScreenSaver || AsciiCatView.screenIsLocked
            || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
    }

    /// The host can outlive the saver and keep asking for frames: a minute after the user is back, stop.
    private func watchForDismissal() {
        let now = CACurrentMediaTime()
        guard !isThumbnail, now - lastWatch >= 1 else { return }
        lastWatch = now
        if mayBeSeen {
            if dormant || dismissedAt != nil { log.info("may be seen again") }
            dormant = false
            dismissedAt = nil
            return
        }
        if dormant {
            leaveIfNothingToShow()
            return
        }
        let sinceStart = now - startedAt
        let sinceInput = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if dismissedAt == nil, sinceStart > 3, sinceInput < sinceStart - 2 {
            dismissedAt = now - sinceInput
            log.info("input \(Int(sinceInput)) s ago, \(Int(sinceStart)) s after the start: dismissed")
        }
        if let at = dismissedAt, now - at > 60 { goDormant() }
    }

    private func goDormant() {
        dormant = true
        scene = nil
        canvas?.clear()
        log.notice("dormant")
        leaveIfNothingToShow()
    }

    private func leaveIfNothingToShow() {
        guard ProcessInfo.processInfo.processName == "legacyScreenSaver",
              AsciiCatView.live.allObjects.allSatisfy({ $0.dormant }),
              !AsciiCatView.isRunning("com.apple.systempreferences") else { return }
        log.notice("nothing left to show: leaving")
        exit(0)
    }

    private func drawFrame() {
        guard let canvas = canvas else { return }
        if busy {
            AsciiCatView.missedOne()
            return
        }
        prefs = Settings.current
        if animationTimeInterval != 1 / Double(prefs.fps) { animationTimeInterval = 1 / Double(prefs.fps) }
        guard let resized = canvas.layout(charSize: prefs.charSize) else { return }
        let renderer = canvas.renderer
        // a new scene when the grid changes, and on a very long run before its clock loses precision
        if resized || scene == nil || scene?.cols != renderer.cols || scene?.rows != renderer.rows || (scene?.time ?? 0) > 6 * 3600 {
            scene = CatScene(cols: renderer.cols, rows: renderer.rows, cellAspect: renderer.cellAspect,
                             seed: UInt64.random(in: 1...UInt64.max >> 1), density: renderer.density)
        }
        guard let scene = scene else { return }
        let now = CACurrentMediaTime()
        let dt = lastFrame == 0 ? 1.0 / 30.0 : now - lastFrame
        lastFrame = now
        scene.showHUD = prefs.hud && !isThumbnail
        scene.fps = canvas.fps
        prefs.apply(to: scene)
        guard let frame = canvas.next() else { return }
        busy = true
        if AsciiCatView.apart {
            let all = AsciiCatView.live.allObjects.filter { !$0.dormant }.reduce(0) { $0 + $1.took }
            if all < 0.5 * animationTimeInterval { AsciiCatView.apart = false }
        }
        (AsciiCatView.apart ? alone : AsciiCatView.together).async { [weak self] in
            let began = CACurrentMediaTime()
            scene.advance(Float(dt))
            scene.render()
            let drawn = canvas.draw(scene, into: frame)
            let took = CACurrentMediaTime() - began
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                self.took = took
                if drawn, self.scene === scene, canvas.present(frame) { self.framesDrawn += 1 }
            }
        }
    }

    /// Together, a few frames left out within two seconds send the displays apart.
    private static func missedOne() {
        guard !apart else { return }
        let now = CACurrentMediaTime()
        if now - missed.since > 2 { missed = (0, now) }
        missed.count += 1
        if missed.count >= 6 {
            apart = true
            missed = (0, now)
            log.info("the displays draw apart")
        }
    }

    // MARK: options

    public override var hasConfigureSheet: Bool { true }

    public override var configureSheet: NSWindow? {
        let s = stage ?? Stage()
        stage = s
        log.info("options")
        s.onChange = { [weak self] in self?.readOptions() }
        return s.prepare()
    }
}
