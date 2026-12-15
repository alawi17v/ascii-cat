// The window, its panel workarounds and the Knob control are adapted from ascii-reef's Stage.swift
// (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
import AppKit
import os

private let stageLog = Logger(subsystem: "com.alawi17v.AsciiCat", category: "options")

/// The scene as the saver draws it, with the options as they are at the moment.
final class StageView: NSView {
    private let canvas: SurfaceCanvas?
    private(set) var scene: CatScene?
    private var last: CFTimeInterval = 0
    private var timer: Timer?
    private var rate = 30
    /// Told the width in pixels of a character at the default size, once it is known and when it changes.
    var onBaseCell: ((Int) -> Void)?
    private var baseCell = 0

    override init(frame: NSRect) {
        canvas = SurfaceCanvas(size: frame.size)
        super.init(frame: frame)
        if let canvas = canvas {
            canvas.autoresizingMask = [.width, .height]
            addSubview(canvas)
        }
    }

    required init?(coder: NSCoder) { nil }

    func restart() { scene = nil }

    func run() {
        guard timer == nil else { return }
        last = 0
        rate = Settings.current.fps
        let t = Timer(timeInterval: 1 / Double(rate), repeats: true) { [weak self] _ in self?.frame() }
        // a slider being dragged must not stop the picture
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func frame() {
        let prefs = Settings.current
        if prefs.fps != rate {
            stop()
            run()
        }
        guard let canvas = canvas, let resized = canvas.layout(charSize: prefs.charSize) else { return }
        let renderer = canvas.renderer
        if renderer.baseW != baseCell {
            baseCell = renderer.baseW
            onBaseCell?(baseCell)
        }
        if resized || scene == nil || scene?.cols != renderer.cols || scene?.rows != renderer.rows {
            scene = CatScene(cols: renderer.cols, rows: renderer.rows, cellAspect: renderer.cellAspect,
                             seed: UInt64.random(in: 1...UInt64.max >> 1), density: renderer.density)
        }
        guard let scene = scene else { return }
        let now = CACurrentMediaTime()
        let dt = last == 0 ? 1.0 / 30 : now - last
        last = now
        scene.showHUD = prefs.hud
        scene.fps = canvas.fps
        prefs.apply(to: scene)
        scene.advance(Float(dt))
        scene.render()
        _ = canvas.show(scene)
    }
}

/// A panel behind a group of controls. A box of the system's lays its content out by frames, and
/// what is in this one is held by constraints all the way in.
final class Card: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.cornerRadius = 9
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
    }
}

/// Its top is where it begins: what scrolls in it starts at its first line.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A slider, what it is set to, and arrows to set it a step at a time.
final class Knob: NSObject {
    let row: NSStackView
    private let slider: NSSlider
    private let stepper = NSStepper()
    private let shown = NSTextField(labelWithString: "")
    private var step: Double
    private let format: (Float) -> String
    var onChange: (() -> Void)?

    /// `under`: it belongs to the knob above it, and is set in a little behind a turned arrow.
    init(_ title: String, _ range: ClosedRange<Double>, step: Double, under: Bool = false, format: @escaping (Float) -> String) {
        self.step = step
        self.format = format
        slider = NSSlider(value: 0, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        let label = NSTextField(labelWithString: title)
        var lead: NSView = label
        if under {
            let arrow = NSImageView()
            arrow.image = NSImage(systemSymbolName: "arrow.turn.down.right", accessibilityDescription: nil)
            arrow.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
            arrow.contentTintColor = .secondaryLabelColor
            label.textColor = .secondaryLabelColor
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            let both = NSStackView(views: [arrow, label])
            both.orientation = .horizontal
            both.spacing = 4
            both.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 0)
            lead = both
            slider.controlSize = .small
            stepper.controlSize = .small
        }
        lead.widthAnchor.constraint(equalToConstant: StageControls.labelWidth).isActive = true
        shown.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        shown.alignment = .right
        shown.widthAnchor.constraint(equalToConstant: 62).isActive = true
        row = NSStackView(views: [lead, slider, shown, stepper])
        row.orientation = .horizontal
        row.spacing = 8
        super.init()
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(slid)
        stepper.minValue = range.lowerBound
        stepper.maxValue = range.upperBound
        stepper.increment = step
        stepper.valueWraps = false
        stepper.autorepeat = true
        stepper.target = self
        stepper.action = #selector(stepped)
    }

    var value: Float {
        get { Float((slider.doubleValue / step).rounded() * step) }
        set {
            slider.doubleValue = Double(newValue)
            stepper.doubleValue = Double(newValue)
            shown.stringValue = format(value)
        }
    }

    /// Another range and another step for the slider and the arrows; what it is set to stays.
    func set(range: ClosedRange<Double>, step: Double) {
        let now = slider.doubleValue
        self.step = step
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        stepper.minValue = range.lowerBound
        stepper.maxValue = range.upperBound
        stepper.increment = step
        slider.doubleValue = now
        stepper.doubleValue = now
    }

    var isEnabled: Bool {
        get { slider.isEnabled }
        set { slider.isEnabled = newValue; stepper.isEnabled = newValue }
    }

    @objc private func slid() { value = value; onChange?() }
    @objc private func stepped() { value = Float(stepper.doubleValue); value = value; onChange?() }
}


/// The options in a column. Every change is saved as it is made and shows in the scene on the next frame.
final class StageControls: NSObject {
    static let labelWidth: CGFloat = 100
    static let width: CGFloat = 340

    let view = NSView(frame: NSRect(x: 0, y: 0, width: StageControls.width, height: 100))
    private(set) var fullHeight: CGFloat = 0
    private let stage: StageView
    var onChange: (() -> Void)?
    var onDone: (() -> Void)?
    var onZoom: (() -> Void)?

    private let coatMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let catSize = Knob("Cat size", Double(Preferences.catSizes.lowerBound)...Double(Preferences.catSizes.upperBound),
                               step: 0.05) { String(format: "%+.0f%%", $0 * 100) }
    private let yarnMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let energy = Knob("Energy", 0...1, step: 0.05) { $0 < 0.34 ? "Lazy" : $0 < 0.67 ? "Easy" : "Playful" }
    private let visitsMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let visitNow = NSButton(title: "Now", target: nil, action: nil)
    private let rugBox = NSButton(checkboxWithTitle: "Rug on the floor", target: nil, action: nil)
    private let hudBox = NSButton(checkboxWithTitle: "Show the status line", target: nil, action: nil)
    private let charSize = Knob("Character size", Double(Preferences.charSizes.lowerBound)...Double(Preferences.charSizes.upperBound),
                                step: 0.05) { String(format: "%.0f%%", $0 * 100) }
    private let rateMenu = NSPopUpButton(frame: .zero, pullsDown: false)

    init(stage: StageView) {
        self.stage = stage
        super.init()
        coatMenu.addItems(withTitles: Coat.allCases.map(\.title) + ["Random"])
        coatMenu.toolTip = "The cat's coat. Random picks one each time the screen saver starts."
        yarnMenu.addItems(withTitles: YarnColor.allCases.map(\.title))
        yarnMenu.toolTip = "The colour of the ball of yarn."
        visitsMenu.addItems(withTitles: Visits.allCases.map { v in
            switch v {
            case .never: return "Never"
            case .rarely: return "Rarely (about 6 min)"
            case .sometimes: return "Sometimes (about 3 min)"
            case .often: return "Often (about 1 min)"
            }
        })
        visitsMenu.toolTip = "How often the cat comes right up to the screen and looks at you for a few seconds."
        visitNow.bezelStyle = .rounded
        visitNow.controlSize = .small
        visitNow.toolTip = "The cat comes to look at you now."
        visitNow.target = self
        visitNow.action = #selector(comeHere)
        energy.row.toolTip = "How much the cat plays: a lazy one rests and grooms more, a playful one stalks, pounces and chases more."
        catSize.row.toolTip = "Larger or smaller than a house cat."
        rateMenu.addItems(withTitles: Preferences.rates.map { "\($0) fps" })
        rateMenu.toolTip = "How many times a second the picture is drawn. At 60 everything moves more smoothly, for twice the work."
        charSize.row.toolTip = "The size of the characters. Smaller characters draw the scene on a finer grid, "
            + "with more columns and rows, and take more work. Each step is one pixel of a character's width."
        for c in [coatMenu, yarnMenu, visitsMenu, rugBox, hudBox, rateMenu] as [NSControl] {
            c.target = self
            c.action = #selector(changed)
        }
        for k in [catSize, energy] { k.onChange = { [weak self] in self?.changed(nil) } }
        charSize.onChange = { [weak self] in
            guard let self = self else { return }
            Settings.change { $0.charSize = self.charSize.value }
            self.onChange?()
        }
        // characters are a whole number of pixels wide: the slider stops at each width there is
        stage.onBaseCell = { [weak self] px in
            let all = Preferences.charSizes
            self?.charSize.set(range: max(2 / Double(px), Double(all.lowerBound))...Double(all.upperBound), step: 1 / Double(px))
        }

        func row(_ title: String, _ control: NSView, _ extra: NSView? = nil) -> NSStackView {
            let l = NSTextField(labelWithString: title)
            l.widthAnchor.constraint(equalToConstant: StageControls.labelWidth).isActive = true
            let r = NSStackView(views: [l, control] + (extra.map { [$0] } ?? []))
            r.orientation = .horizontal
            r.spacing = 8
            return r
        }
        func line() -> NSView {
            let b = NSBox()
            b.boxType = .separator
            return b
        }
        func button(_ title: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.bezelStyle = .rounded
            return b
        }
        let heading = NSTextField(labelWithString: "ASCII Cat")
        heading.font = .boldSystemFont(ofSize: 14)
        let catHead = NSTextField(labelWithString: "The cat")
        catHead.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        catHead.textColor = .secondaryLabelColor
        let saverHead = NSTextField(labelWithString: "The picture")
        saverHead.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        saverHead.textColor = .secondaryLabelColor

        let catCard = Card()
        let catColumn = NSStackView(views: [catHead, row("Coat", coatMenu), catSize.row, energy.row,
                                            row("Visits to you", visitsMenu, visitNow), row("Yarn", yarnMenu), rugBox])
        let picCard = Card()
        let picColumn = NSStackView(views: [saverHead, charSize.row, row("Frame rate", rateMenu), hudBox])
        for (card, col) in [(catCard, catColumn), (picCard, picColumn)] {
            col.orientation = .vertical
            col.alignment = .leading
            col.spacing = 9
            col.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
            col.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(col)
            NSLayoutConstraint.activate([
                col.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                col.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                col.topAnchor.constraint(equalTo: card.topAnchor),
                col.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            ])
            for r in col.arrangedSubviews where r is NSStackView {
                r.widthAnchor.constraint(equalTo: col.widthAnchor, constant: -20).isActive = true
            }
        }

        let done = button("Done", #selector(finish))
        done.keyEquivalent = "\r"
        let zoom = button("Zoom", #selector(zoom))
        zoom.toolTip = "Fills the screen with this window, or puts it back as it was."
        let restart = button("Start over", #selector(restart))
        restart.toolTip = "A new scene: the cat and the yarn start somewhere else."
        let defaults = button("Defaults", #selector(resetAll))
        defaults.toolTip = "Every option back to how it came."
        let buttons = NSStackView(views: [restart, defaults, zoom, NSView(), done])
        buttons.orientation = .horizontal

        let stack = NSStackView(views: [heading, catCard, picCard, NSView(), buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        for r in stack.arrangedSubviews where r is NSStackView || r is Card {
            r.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        fullHeight = stack.fittingSize.height
    }

    /// What the controls show, from what is saved.
    func load() {
        let p = Settings.current
        coatMenu.selectItem(at: Coat(rawValue: p.coat).flatMap { Coat.allCases.firstIndex(of: $0) } ?? Coat.allCases.count)
        catSize.value = p.catSize
        yarnMenu.selectItem(at: YarnColor.allCases.firstIndex(of: p.yarn) ?? 0)
        energy.value = p.energy
        visitsMenu.selectItem(at: Visits.allCases.firstIndex(of: p.visits) ?? 2)
        rugBox.state = p.rug ? .on : .off
        hudBox.state = p.hud ? .on : .off
        charSize.value = p.charSize
        rateMenu.selectItem(at: Preferences.rates.firstIndex(of: p.fps) ?? 0)
        visitNow.isEnabled = p.visits != .never
    }

    @objc private func changed(_ sender: NSControl?) {
        Settings.change { p in
            let c = coatMenu.indexOfSelectedItem
            p.coat = c >= 0 && c < Coat.allCases.count ? Coat.allCases[c].rawValue : "random"
            p.catSize = catSize.value
            p.yarn = YarnColor.allCases[max(yarnMenu.indexOfSelectedItem, 0)]
            p.energy = energy.value
            p.visits = Visits.allCases[max(visitsMenu.indexOfSelectedItem, 0)]
            p.rug = rugBox.state == .on
            p.hud = hudBox.state == .on
            p.fps = Preferences.rates[max(rateMenu.indexOfSelectedItem, 0)]
        }
        visitNow.isEnabled = Settings.current.visits != .never
        onChange?()
    }

    @objc private func comeHere() { stage.scene?.brain.visitNow() }

    @objc private func resetAll() {
        Settings.save(Preferences())
        load()
        onChange?()
    }

    @objc private func restart() { stage.restart() }

    @objc private func finish() { onDone?() }

    @objc private func zoom() { onZoom?() }
}


/// What "Options…" opens: a window with a scene running in it and the options
/// beside it. It can be resized and zoomed, and what is changed shows at once.
final class Stage: NSObject, NSWindowDelegate {
    /// What the host gets to begin as a sheet. It is never seen: the options
    /// are too large for a sheet, and on macOS 26, once the Screen Saver
    /// sheet of System Settings has been opened a second time, a sheet the
    /// host begins never reaches the screen and blocks "Options…" for as long
    /// as it is not ended.
    private let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.titled],
                                 backing: .buffered, defer: true)
    private let panel: NSPanel
    private let view: StageView
    private let controls: StageControls
    private var watch: Timer?
    private var asked = 0
    private var unzoomed: NSRect?
    /// The windows of System Settings as they were when "Options…" was
    /// pressed: later the list has windows of ours in it as well.
    private var under: [(id: Int, frame: NSRect)] = []
    var onChange: (() -> Void)? {
        get { controls.onChange }
        set { controls.onChange = newValue }
    }

    override init() {
        let side = StageControls.width
        view = StageView(frame: NSRect(x: 0, y: 0, width: 1060, height: 700))
        view.autoresizingMask = [.width, .height]
        controls = StageControls(stage: view)
        let rect = NSRect(x: 0, y: 0, width: 1060 + side, height: max(700, controls.fullHeight))
        view.frame = NSRect(x: 0, y: 0, width: rect.width - side, height: rect.height)
        controls.view.frame = NSRect(x: rect.width - side, y: 0, width: side, height: rect.height)
        controls.view.autoresizingMask = [.minXMargin, .height]
        let content = NSView(frame: rect)
        content.addSubview(view)
        content.addSubview(controls.view)

        // the host process is not the active application, and must not become it
        panel = NSPanel(contentRect: rect, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.title = "ASCII Cat"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentMinSize = NSSize(width: side + 420, height: max(controls.fullHeight, 480))
        panel.contentView = content
        super.init()
        panel.delegate = self
        controls.onDone = { [weak self] in self?.close() }
        controls.onZoom = { [weak self] in self?.zoom() }

        sheet.isReleasedWhenClosed = false
        sheet.alphaValue = 0
        sheet.hasShadow = false
        sheet.ignoresMouseEvents = true
    }

    /// Returns the window to hand to the host and opens the options once
    /// the host is done with it.
    func prepare() -> NSWindow {
        asked += 1
        if !panel.isVisible { under = Stage.settingsWindows() }
        endSheet(tries: 12, asked: asked)
        return sheet
    }

    /// The panel is shown through System Settings: to the system it is one
    /// of that application's windows, at no level of ours, and it cannot be
    /// brought forward once it is on screen. So it waits until the host has
    /// begun the sheet and the sheet has been ended, or until it is plain
    /// that no sheet is coming: shown earlier, it ends up under the windows
    /// of System Settings.
    private func endSheet(tries: Int, asked: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self = self, asked == self.asked else { return }
            if let parent = self.sheet.sheetParent {
                parent.endSheet(self.sheet)
                self.sheet.orderOut(nil)
            } else if tries > 0 {
                return self.endSheet(tries: tries - 1, asked: asked)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self = self, asked == self.asked else { return }
                self.open()
            }
        }
    }

    private func open() {
        controls.load()
        if !panel.isVisible {
            let screen = NSScreen.screens.first { s in under.first.map { s.frame.contains(NSPoint(x: $0.frame.midX, y: $0.frame.midY)) } ?? false }
                ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            if let area = screen?.visibleFrame {
                var frame = panel.frame
                frame.size.width = min(frame.width, area.width - 40)
                frame.size.height = min(frame.height, area.height - 40)
                frame.origin = NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2)
                panel.setFrame(frame, display: true)
            }
            // nothing tells the saver that the Screen Saver sheet of System
            // Settings, or its main window, has been closed
            let ids = under.map(\.id)
            watch?.invalidate()
            watch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                let now = Set(Stage.settingsWindows().map(\.id))
                if !ids.allSatisfy(now.contains) { self?.close() }
            }
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        view.run()
        stageLog.info("options shown")
    }

    func close() {
        panel.close()
    }

    /// The zoom button of the title bar is switched off in a host that is
    /// not an application of its own, which is what System Settings uses.
    private func zoom() {
        guard let area = panel.screen?.visibleFrame else { return }
        if let frame = unzoomed {
            unzoomed = nil
            panel.setFrame(frame, display: true, animate: true)
        } else {
            unzoomed = panel.frame
            panel.setFrame(area, display: true, animate: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        watch?.invalidate()
        watch = nil
        view.stop()
    }

    /// The windows of System Settings on screen, front to back, in Cocoa coordinates.
    private static func settingsWindows() -> [(id: Int, frame: NSRect)] {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let pids = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
            .map { Int($0.processIdentifier) }
        return all.compactMap { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? Int, pids.contains(pid),
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = w[kCGWindowNumber as String] as? Int,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (id, NSRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height))
        }
    }
}
