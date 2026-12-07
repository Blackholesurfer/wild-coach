import Cocoa

// Wild Coach: read-only Hearthstone overlay. Reads Power.log only; never touches the game, the screen, or the network.

let defaultLogRoot = "/Applications/Hearthstone/Logs"

final class ClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }     // works even while Hearthstone has focus
}

private extension CGFloat {
    func rounded(toPlaces n: Int) -> CGFloat { let m = pow(10, CGFloat(n)); return (self * m).rounded() / m }
}

final class Overlay {
    var onReload: (() -> Void)?
    var onQuit: (() -> Void)?
    var onUpdate: (() -> Void)?
    var onResetLog: (() -> Void)?
    private let versionLabel = NSTextField(labelWithString: "")
    private let logLabel = NSTextField(labelWithString: "")
    private let logoView = NSImageView()
    private static let logoW: CGFloat = 112, logoH: CGFloat = 37
    private let statsLabel = NSTextField(wrappingLabelWithString: "")
    private var statsTop: NSLayoutConstraint?
    /// Running pattern summary shown under the advice (empty hides it).
    func setStats(_ t: String) { statsLabel.stringValue = t; statsLabel.isHidden = t.isEmpty; layout() }
    var onScore: ((String, String) -> Void)?                 // (field, value)
    var onSubmit: (() -> Void)?
    var onRate: (() -> Void)?
    @objc private func rateTapped() { onRate?() }
    private let submitBtn = ClickButton(title: "Submit", target: nil, action: nil)
    @objc private func submitTapped() { onSubmit?() }
    private var scoreButtons: [ClickButton] = []
    private let scoreLabel = NSTextField(labelWithString: "")
    private var scoreTitles: [NSTextField] = []
    private var scoreVisible = false
    private static let rowH: CGFloat = 28
    private static var scoreBlockH: CGFloat { 30 + rowH * CGFloat(ResultStore.rows.count) + 4 }
    private static func scoreColor(_ row: Int, _ i: Int) -> NSColor {
        if row == 0 { return [NSColor(calibratedRed: 0.16, green: 0.52, blue: 0.29, alpha: 1), NSColor(calibratedRed: 0.70, green: 0.20, blue: 0.20, alpha: 1),
                              NSColor(calibratedRed: 0.36, green: 0.40, blue: 0.56, alpha: 1)][i] }
        return NSColor(calibratedRed: 0.28, green: 0.34, blue: 0.48, alpha: 1)
    }
    @objc private func scoreTapped(_ b: NSButton) {
        let r = ResultStore.rows[b.tag / 10]
        onScore?(r.field, r.options[b.tag % 10])
    }
    /// Shows the post-game rating rows (result, how closely you followed the app, whether it helped).
    /// `saved` holds what is already recorded for this game.
    func setScoring(show: Bool, saved: [String: String], logged: String, frozen: Bool, tally: String) {
        let have = saved["result"] != nil
        submitBtn.attributedTitle = NSAttributedString(string: have ? "Submit" : "Skip", attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .bold), .foregroundColor: NSColor.white])
        submitBtn.layer?.backgroundColor = (have ? NSColor(calibratedRed: 0.13, green: 0.45, blue: 0.80, alpha: 1) : NSColor(calibratedWhite: 0.32, alpha: 1)).cgColor
        submitBtn.toolTip = have ? "Save these ratings and close this panel" : "Close this panel without recording the game"
        scoreLabel.stringValue = (frozen && saved["result"] == nil ? "Log full: rate when done · " : saved["result"] == nil && !logged.isEmpty ? "Log says \(logged) · " : "") + tally
        for b in scoreButtons {
            let r = ResultStore.rows[b.tag / 10], v = r.options[b.tag % 10], chosen = saved[r.field]
            let on = chosen == v
            b.layer?.backgroundColor = Overlay.scoreColor(b.tag / 10, b.tag % 10).withAlphaComponent(chosen == nil || on ? 1 : 0.35).cgColor
            b.layer?.borderWidth = on ? 2 : 0
            b.attributedTitle = NSAttributedString(string: v, attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .bold), .foregroundColor: NSColor.white])
        }
        if show != scoreVisible {
            scoreVisible = show
            submitBtn.isHidden = !show; scoreButtons.forEach { $0.isHidden = !show }; scoreTitles.forEach { $0.isHidden = !show }; scoreLabel.isHidden = !show
            layout()
        }
    }
    func setLogStatus(_ s: (text: String, safe: Bool, warn: Bool)) {
        logLabel.stringValue = s.text
        logLabel.textColor = s.safe ? NSColor.systemGreen : (s.warn ? NSColor.systemOrange : NSColor(calibratedWhite: 1, alpha: 0.6))
    }
    private func glyph(_ t: String, _ tip: String, _ action: Selector) -> ClickButton {
        let b = ClickButton(title: "", target: self, action: action)
        b.isBordered = false
        b.attributedTitle = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.55)])
        b.toolTip = tip
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }
    @objc private func reloadTapped() { onReload?() }
    @objc private func quitTapped() { onQuit?() }
    @objc private func updateTapped() { onUpdate?() }
    @objc private func resetTapped() { onResetLog?() }

    let panel: NSPanel
    private let dot = NSView()
    private let headline = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let box = NSView()
    private var topLeft = NSPoint.zero
    static var scale: CGFloat = {
        let v = UserDefaults.standard.double(forKey: "textScale"); return v >= 0.8 && v <= 2.4 ? CGFloat(v) : 1 }()
    static var width: CGFloat { 340 * scale }
    var onScale: (() -> Void)?
    /// Bigger / smaller text: the panel widens with the font so lines keep their shape.
    func bump(_ step: CGFloat) {
        Overlay.scale = min(2.4, max(0.8, (Overlay.scale + step).rounded(toPlaces: 2)))
        UserDefaults.standard.set(Double(Overlay.scale), forKey: "textScale")
        applyScale(); layout()
    }
    private func applyScale() {
        let k = Overlay.scale
        headline.font = .systemFont(ofSize: 17 * k, weight: .semibold)
        detail.font = .systemFont(ofSize: 11.5 * k)
        statsLabel.font = .systemFont(ofSize: 10.5 * k, weight: .medium)
        logLabel.font = .systemFont(ofSize: 9.5 * k); versionLabel.font = .systemFont(ofSize: 9.5 * k)
        statsLabel.preferredMaxLayoutWidth = Overlay.width - 14 - (Overlay.logoW + 18)
        headline.preferredMaxLayoutWidth = Overlay.width - 14 - 9 - 10 - 127
        detail.preferredMaxLayoutWidth = Overlay.width - 14 - 9 - 10 - 14
    }

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Overlay.width, height: 70),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true

        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.11, alpha: 1).cgColor     // solid: readable over any board
        box.layer?.cornerRadius = 12
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.28).cgColor
        panel.contentView = box

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4.5
        headline.font = .systemFont(ofSize: 17, weight: .semibold)
        headline.textColor = .white
        headline.maximumNumberOfLines = 4
        detail.font = .systemFont(ofSize: 11.5)
        detail.textColor = NSColor(calibratedWhite: 1, alpha: 0.85)
        detail.maximumNumberOfLines = 6
        let reloadBtn = glyph("↻", "Reload Wild Coach", #selector(reloadTapped))
        let quitBtn = glyph("✕", "Quit Wild Coach", #selector(quitTapped))
        let updateBtn = glyph("⬆", "Update from a newer WildCoach zip…", #selector(updateTapped))
        let rateBtn = glyph("★", "Rate this game (works even if the log is full)", #selector(rateTapped))
        let resetBtn = glyph("⌫", "Empty Hearthstone's Power.log now", #selector(resetTapped))
        let info = Bundle.main.infoDictionary
        versionLabel.stringValue = "v\(info?["CFBundleShortVersionString"] as? String ?? "dev") · build \(info?["CFBundleVersion"] as? String ?? "–")"
        versionLabel.font = .systemFont(ofSize: 9.5); versionLabel.textColor = NSColor(calibratedWhite: 1, alpha: 0.6)
        versionLabel.translatesAutoresizingMaskIntoConstraints = false
        logLabel.font = .systemFont(ofSize: 9.5); logLabel.textColor = NSColor(calibratedWhite: 1, alpha: 0.6)
        logLabel.lineBreakMode = .byTruncatingTail
        logLabel.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(logLabel)
        if let path = Bundle.main.path(forResource: "bhs_logo", ofType: "jpg"), let img = NSImage(contentsOfFile: path) {
            logoView.image = img; logoView.imageScaling = .scaleAxesIndependently
            logoView.wantsLayer = true
            let mask = CAShapeLayer(); mask.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: Overlay.logoW, height: Overlay.logoH), transform: nil)
            logoView.layer?.mask = mask
            logoView.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(logoView)
            NSLayoutConstraint.activate([
                logoView.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
                logoView.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -19),
                logoView.widthAnchor.constraint(equalToConstant: Overlay.logoW), logoView.heightAnchor.constraint(equalToConstant: Overlay.logoH)])
        }
        statsLabel.font = .systemFont(ofSize: 10.5, weight: .medium); statsLabel.textColor = NSColor(calibratedRed: 0.62, green: 0.82, blue: 1, alpha: 1)
        statsLabel.maximumNumberOfLines = 3; statsLabel.isHidden = true
        statsLabel.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(statsLabel)
        for (ri, row) in ResultStore.rows.enumerated() {
            let t = NSTextField(labelWithString: row.title)
            t.font = .systemFont(ofSize: 10.5, weight: .medium); t.textColor = NSColor(calibratedWhite: 1, alpha: 0.85)
            t.isHidden = true; t.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(t); scoreTitles.append(t)
            for (i, o) in row.options.enumerated() {
                let b = ClickButton(title: o, target: self, action: #selector(scoreTapped(_:)))
                b.tag = ri * 10 + i; b.isBordered = false; b.wantsLayer = true
                b.layer?.cornerRadius = 6; b.layer?.borderColor = NSColor.white.cgColor
                b.toolTip = "\(row.title): \(o)"
                b.isHidden = true; b.translatesAutoresizingMaskIntoConstraints = false
                box.addSubview(b); scoreButtons.append(b)
            }
        }
        scoreLabel.font = .systemFont(ofSize: 10.5, weight: .medium); scoreLabel.textColor = NSColor(calibratedWhite: 1, alpha: 0.8)
        scoreLabel.isHidden = true; scoreLabel.lineBreakMode = .byTruncatingTail
        scoreLabel.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(scoreLabel)
        submitBtn.target = self; submitBtn.action = #selector(submitTapped)
        submitBtn.isBordered = false; submitBtn.wantsLayer = true; submitBtn.layer?.cornerRadius = 6
        submitBtn.isHidden = true; submitBtn.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(submitBtn)
        for v in [dot, headline, detail] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(v) }
        box.addSubview(reloadBtn); box.addSubview(quitBtn); box.addSubview(updateBtn); box.addSubview(resetBtn); box.addSubview(rateBtn); box.addSubview(versionLabel)
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            dot.topAnchor.constraint(equalTo: box.topAnchor, constant: 19),
            dot.widthAnchor.constraint(equalToConstant: 9), dot.heightAnchor.constraint(equalToConstant: 9),
            headline.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 10),
            quitBtn.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
            quitBtn.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            quitBtn.widthAnchor.constraint(equalToConstant: 22),
            reloadBtn.trailingAnchor.constraint(equalTo: quitBtn.leadingAnchor, constant: -1),
            reloadBtn.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            reloadBtn.widthAnchor.constraint(equalToConstant: 22),
            resetBtn.trailingAnchor.constraint(equalTo: reloadBtn.leadingAnchor, constant: -1),
            resetBtn.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            resetBtn.widthAnchor.constraint(equalToConstant: 22),
            updateBtn.trailingAnchor.constraint(equalTo: resetBtn.leadingAnchor, constant: -1),
            updateBtn.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            updateBtn.widthAnchor.constraint(equalToConstant: 22),
            rateBtn.trailingAnchor.constraint(equalTo: updateBtn.leadingAnchor, constant: -1),
            rateBtn.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            rateBtn.widthAnchor.constraint(equalToConstant: 22),
            versionLabel.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            versionLabel.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -5),
            logLabel.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            logLabel.trailingAnchor.constraint(lessThanOrEqualTo: versionLabel.leadingAnchor, constant: -8),
            logLabel.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -5),
            headline.trailingAnchor.constraint(equalTo: rateBtn.leadingAnchor, constant: -4),
            headline.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
            detail.leadingAnchor.constraint(equalTo: headline.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            detail.topAnchor.constraint(equalTo: headline.bottomAnchor, constant: 3),
        ])
        let nRows = ResultStore.rows.count
        statsLabel.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14).isActive = true
        statsLabel.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -(Overlay.logoW + 18)).isActive = true
        statsTop = statsLabel.topAnchor.constraint(equalTo: box.topAnchor, constant: 40); statsTop?.isActive = true
        statsLabel.preferredMaxLayoutWidth = Overlay.width - 14 - (Overlay.logoW + 18)
        scoreLabel.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14).isActive = true
        submitBtn.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12).isActive = true
        submitBtn.widthAnchor.constraint(equalToConstant: 74).isActive = true
        submitBtn.heightAnchor.constraint(equalToConstant: 24).isActive = true
        submitBtn.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -(22 + Overlay.rowH * CGFloat(nRows) + 3)).isActive = true
        scoreLabel.trailingAnchor.constraint(equalTo: submitBtn.leadingAnchor, constant: -8).isActive = true
        scoreLabel.centerYAnchor.constraint(equalTo: submitBtn.centerYAnchor).isActive = true
        for (ri, t) in scoreTitles.enumerated() {
            t.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14).isActive = true
            t.widthAnchor.constraint(equalToConstant: 104).isActive = true
            t.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -(26 + Overlay.rowH * CGFloat(nRows - 1 - ri))).isActive = true
        }
        var prev: ClickButton?
        for b in scoreButtons {
            let ri = b.tag / 10
            b.widthAnchor.constraint(equalToConstant: 46).isActive = true
            b.heightAnchor.constraint(equalToConstant: 24).isActive = true
            b.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -(22 + Overlay.rowH * CGFloat(nRows - 1 - ri))).isActive = true
            if b.tag % 10 == 0 { b.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 122).isActive = true }
            else if let p = prev { b.leadingAnchor.constraint(equalTo: p.trailingAnchor, constant: 5).isActive = true }
            prev = b
        }
        headline.preferredMaxLayoutWidth = Overlay.width - 14 - 9 - 10 - 127
        detail.preferredMaxLayoutWidth = Overlay.width - 14 - 9 - 10 - 14

        if let s = UserDefaults.standard.string(forKey: "overlayTopLeft"), let p = Optional(NSPointFromString(s)), p != .zero,
           NSScreen.screens.contains(where: { $0.frame.contains(p) }) { topLeft = p }
        else if let f = NSScreen.main?.visibleFrame { topLeft = NSPoint(x: f.midX - Overlay.width / 2, y: f.maxY - 12) }
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.topLeft = NSPoint(x: self.panel.frame.minX, y: self.panel.frame.maxY)
            UserDefaults.standard.set(NSStringFromPoint(self.topLeft), forKey: "overlayTopLeft")
        }
        applyScale()
        apply(.idle("Waiting for Hearthstone"))
        panel.orderFrontRegardless()
    }

    func setContextMenu(_ m: NSMenu) { box.menu = m }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: "overlayTopLeft")
        if let f = NSScreen.main?.visibleFrame { topLeft = NSPoint(x: f.midX - Overlay.width / 2, y: f.maxY - 12) }
        layout()
    }

    func apply(_ a: Advice) {
        switch a {
        case .rec(let r):
            headline.stringValue = r.headline; detail.stringValue = r.detail
            dot.layer?.backgroundColor = (r.concede ? NSColor.systemRed : (r.risk ? NSColor.systemYellow : NSColor.systemGreen)).cgColor; box.alphaValue = 1
        case .withheld(let why):
            headline.stringValue = "No recommendation"; detail.stringValue = why
            dot.layer?.backgroundColor = NSColor.systemOrange.cgColor; box.alphaValue = 1
        case .idle(let why):
            headline.stringValue = why; detail.stringValue = ""
            dot.layer?.backgroundColor = NSColor.systemGray.cgColor; box.alphaValue = 1
        }
        headline.textColor = { if case .idle = a { return NSColor(calibratedWhite: 1, alpha: 0.85) }; return .white }()
        detail.isHidden = detail.stringValue.isEmpty
        layout()
    }

    private func layout() {
        box.layoutSubtreeIfNeeded()
        let hl = max(20, headline.fittingSize.height)
        let dl = detail.isHidden ? 0 : detail.fittingSize.height + 3
        statsTop?.constant = 12 + hl + dl + 4
        let sl: CGFloat = max(statsLabel.isHidden ? 0 : statsLabel.fittingSize.height + 6, logoView.image == nil ? 0 : Overlay.logoH + 8)
        logoView.isHidden = scoreVisible                      // the rating rows use that corner
        let total = 12 + hl + dl + sl + 12 + 12 + (scoreVisible ? Overlay.scoreBlockH : 0)      // last strip holds the version label; the score row sits above it
        panel.setFrame(NSRect(x: topLeft.x, y: topLeft.y - total, width: Overlay.width, height: total), display: true)
    }

    var visible: Bool { panel.isVisible }
    func toggle() { panel.isVisible ? panel.orderOut(nil) : panel.orderFrontRegardless() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var overlay: Overlay!
    var follower: LogFollower?
    var item: NSStatusItem!
    var printAdvice = false
    var replayPath: String?
    var logRoot = ProcessInfo.processInfo.environment["WILDCOACH_LOGS"] ?? defaultLogRoot
    var replayTimer: Timer?

    var submitted = Set<String>()                          // games whose rating panel was closed with Submit / Skip
    var scored: [String: [String: String]] = [:]          // game key -> saved fields (cache of the results file)
    private var appVersion: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev" }
    func tallyText() -> String { "Today " + ResultStore.text(ResultStore.tally().today) }
    // MARK: posting the game report to X (on Submit)

    var xEnabled: Bool { UserDefaults.standard.object(forKey: "xPostOnSubmit") as? Bool ?? true }
    var xStatus: (text: String, ok: Bool, until: Date)?
    var xItems: [NSMenuItem] = []
    func setXStatus(_ t: String, _ ok: Bool) { xStatus = (t, ok, Date().addingTimeInterval(20)) }
    @objc func toggleX(_ sender: NSMenuItem) {
        let on = !xEnabled
        UserDefaults.standard.set(on, forKey: "xPostOnSubmit")
        xItems.forEach { $0.state = on ? .on : .off }
    }

    func renderReport(info: GameInfo, saved: [String: String], stats: ResultStore.Stats) -> Data? {
        let size = NSSize(width: 1200, height: 675)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.09, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
        if let path = Bundle.main.path(forResource: "bhs_logo", ofType: "jpg"), let logo = NSImage(contentsOfFile: path) {
            let h: CGFloat = 110, w = h * logo.size.width / max(1, logo.size.height)
            logo.draw(in: NSRect(x: 48, y: size.height - 48 - h, width: w, height: h))
        }
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ pt: CGFloat, _ color: NSColor, bold: Bool = false) {
            s.draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: pt, weight: bold ? .heavy : .regular), .foregroundColor: color])
        }
        let r = saved["result"] ?? "Game over"
        let rc = r == "Win" ? NSColor(calibratedRed: 0.30, green: 0.80, blue: 0.45, alpha: 1) : r == "Loss" ? NSColor(calibratedRed: 0.95, green: 0.35, blue: 0.35, alpha: 1) : NSColor(calibratedRed: 0.65, green: 0.70, blue: 0.90, alpha: 1)
        text("HEARTHSTONE GAME REPORT", 48, 470, 26, NSColor(calibratedWhite: 1, alpha: 0.6), bold: true)
        text(r.uppercased(), 48, 350, 120, rc, bold: true)
        var match = info.hero.isEmpty ? "" : info.hero + (info.opponent.isEmpty ? "" : " vs \(info.opponent)")
        if info.turns > 0 { match += (match.isEmpty ? "" : "  ·  ") + "\(info.turns) turns" }
        text(match, 48, 295, 38, .white)
        text("I followed the app:  \(saved["followed"] ?? "not rated")", 48, 225, 34, NSColor(calibratedWhite: 1, alpha: 0.9))
        text("The app helped:  \(saved["helped"] ?? "not rated")", 48, 180, 34, NSColor(calibratedWhite: 1, alpha: 0.9))
        var y: CGFloat = 112
        for line in ResultStore.summary(stats).split(separator: "\n") {
            text(String(line), 48, y, 27, NSColor(calibratedRed: 0.62, green: 0.82, blue: 1, alpha: 1)); y -= 38
        }
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .short
        text(df.string(from: Date()), size.width - 300, 36, 22, NSColor(calibratedWhite: 1, alpha: 0.5))
        img.unlockFocus()
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    func postToX(info: GameInfo, saved: [String: String]) {
        guard xEnabled, saved["xpost"] == nil else { return }          // already posted this game, or posting is off
        guard let cred = XPoster.loadCredentials() else { setXStatus("X keys not found in \(XPoster.envPath)", false); return }
        let stats = ResultStore.stats()
        let text = XPoster.compose(info: info, saved: saved, stats: stats)
        if !UserDefaults.standard.bool(forKey: "xConfirmed") {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "Post this game to X?"
            a.informativeText = text + "\n\nA report image with the BlackHoleSurfer logo is attached. This is the first post; if you say yes, later games post automatically when you press Submit (switch it off any time in the menu)."
            a.addButton(withTitle: "Post, and auto-post after Submit"); a.addButton(withTitle: "Don't post")
            if a.runModal() == .alertFirstButtonReturn { UserDefaults.standard.set(true, forKey: "xConfirmed") }
            else { UserDefaults.standard.set(false, forKey: "xPostOnSubmit"); xItems.forEach { $0.state = .off }; return }
        }
        setXStatus("Posting to X…", true)
        let png = renderReport(info: info, saved: saved, stats: stats)
        DispatchQueue.global().async { [weak self] in
            let res = XPoster.post(text: text, image: png, cred: cred)
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch res {
                case .success(let ok):
                    ResultStore.save(info, field: "xpost", value: ok.id, version: self.appVersion)
                    self.scored[info.key] = ResultStore.fields(forKey: info.key)
                    self.setXStatus(ok.note.isEmpty ? "Posted to X ✓" : "Posted to X (text only)", ok.note.isEmpty)
                    if !ok.note.isEmpty { NSApp.activate(ignoringOtherApps: true); let e = NSAlert(); e.messageText = "Posted, without the image"; e.informativeText = ok.note; e.runModal() }
                case .failure(let err):
                    self.setXStatus("X post failed", false)
                    NSApp.activate(ignoringOtherApps: true)
                    let e = NSAlert(); e.messageText = "Couldn't post to X"; e.informativeText = err.localizedDescription; e.runModal()
                }
            }
        }
    }

    var seq: [String: Int] = [:]                       // extra games rated within one (frozen) log
    var forceRate = Set<String>()                      // rating panels opened with ★
    /// A game's results key. Within a log that can't show where games begin and end, each ★ starts a new record.
    func effKey(_ i: GameInfo) -> String { i.key.isEmpty ? "" : i.key + (seq[i.key].map { "~\($0)" } ?? "") }
    func currentInfo() -> GameInfo { var i = follower?.gameInfo ?? GameInfo(); i.key = effKey(i); return i }

    func refreshScoring(_ raw: GameInfo) {
        let k = effKey(raw)
        // Scoring never depends on the log being readable: a full log can't show the game ending, so it is offered right away.
        let auto = raw.over || (raw.frozen && seq[raw.key] == nil)
        let show = !k.isEmpty && (auto || forceRate.contains(k)) && !submitted.contains(k)
        if show && scored[k] == nil { scored[k] = ResultStore.fields(forKey: k) }
        overlay.setScoring(show: show, saved: scored[k] ?? [:], logged: raw.logged, frozen: raw.frozen, tally: tallyText())
    }
    /// ★ on the overlay (or the menu): rate a game right now, whatever the log says.
    @objc func rateNow() {
        guard let f = follower else { return }
        let raw = f.gameInfo
        guard !raw.key.isEmpty else { setXStatus("No game to rate yet", false); return }
        if submitted.contains(effKey(raw)) { seq[raw.key, default: 0] += 1 }       // the last one was already sent: start a new record
        forceRate.insert(effKey(raw))
        refreshScoring(raw)
    }
    func saveScore(_ field: String, _ value: String) {
        guard follower != nil else { return }
        let i = currentInfo()
        guard !i.key.isEmpty else { return }
        if ResultStore.save(i, field: field, value: value, version: appVersion) { scored[i.key] = ResultStore.fields(forKey: i.key); refreshScoring(follower!.gameInfo); refreshStats() }
        else { NSApp.activate(ignoringOtherApps: true); let e = NSAlert(); e.messageText = "Couldn't save"; e.informativeText = "Writing \(ResultStore.path) failed."; e.runModal() }
    }
    func refreshStats() { overlay.setStats(ResultStore.summary(ResultStore.stats())) }
    func submitScore() {
        guard let f = follower else { return }
        let i = currentInfo()
        if !i.key.isEmpty { submitted.insert(i.key) }
        refreshScoring(f.gameInfo); refreshStats()
        let saved = scored[i.key] ?? ResultStore.fields(forKey: i.key)
        if saved["result"] != nil { postToX(info: i, saved: saved) }
    }
    @objc func showResults() {
        let t = ResultStore.tally()
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Your game results"
        let all = ResultStore.stats()
        let heroes = ResultStore.byHero().prefix(8).map { "  \($0.hero): \(ResultStore.pct($0.s.w, $0.s.n)) of \($0.s.n) (\($0.s.w)W \($0.s.l)L \($0.s.d)D)" }.joined(separator: "\n")
        a.informativeText = "Today: \(ResultStore.text(t.today))\nAll time: \(ResultStore.text(t.all))\n\n" + ResultStore.summary(all)
            + (heroes.isEmpty ? "" : "\n\nBy hero:\n" + heroes) + "\n\nSmall samples mean nothing yet; look for a pattern after 20+ games.\nSaved in \(ResultStore.path)"
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Show File in Finder")
        if a.runModal() == .alertSecondButtonReturn {
            if FileManager.default.fileExists(atPath: ResultStore.path) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: ResultStore.path)]) }
            else { NSWorkspace.shared.open(URL(fileURLWithPath: (ResultStore.path as NSString).deletingLastPathComponent)) }
        }
    }

    @objc func showOppCards() {
        let rows = ResultStore.oppCardStats()
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert(); a.messageText = "Opponent cards seen"
        let body = rows.prefix(25).map { r in "  \(Names.display(r.card)): in \(r.seen) game\(r.seen == 1 ? "" : "s"), I won \(r.myWins)" }.joined(separator: "\n")
        a.informativeText = body.isEmpty ? "Nothing yet. Opponent cards are saved when you rate a game." : body + "\n\nNeeds ~50 rated games before it says anything real."
        a.addButton(withTitle: "OK"); a.runModal()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let a = CommandLine.arguments
        if a.contains("--post-last") {                                              // post the latest rated, unposted game to X, then exit
            let dry = a.contains("--dry")
            guard let g = ResultStore.latestUnposted() else { print("nothing to post: no rated game without an X post"); exit(2) }
            guard let cred = XPoster.loadCredentials() else { print("X keys not found in \(XPoster.envPath)"); exit(3) }
            let text = XPoster.compose(info: g.info, saved: g.saved, stats: ResultStore.stats())
            print("game \(g.info.key)\n--- post text ---\n\(text)\n-----------------")
            if dry { print("dry run: nothing sent"); exit(0) }
            switch XPoster.post(text: text, image: renderReport(info: g.info, saved: g.saved, stats: ResultStore.stats()), cred: cred) {
            case .success(let ok):
                ResultStore.save(g.info, field: "xpost", value: ok.id, version: appVersion)
                UserDefaults.standard.set(true, forKey: "xConfirmed")
                print("POSTED id=\(ok.id) \(ok.note)"); exit(0)
            case .failure(let e): print("FAILED: \(e.localizedDescription)"); exit(1)
            }
        }
        if let i = a.firstIndex(of: "--overlay-preview"), i + 1 < a.count {       // QA: draw the overlay to a PNG; touches nothing else
            let path = a[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in
                overlay.apply(.idle("New Hearthstone session: waiting for your first match to be logged"))
                overlay.setStats("Win rate 67% (2W 1L 0D)\nFollowed app 100% · App helped 33%")
                overlay.setLogStatus((text: "Log 0.0 / 488 MB", safe: false, warn: false))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    let v = overlay.panel.contentView!
                    if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    }
                    exit(0)
                }
            }
        }
        if let i = a.firstIndex(of: "--report-preview"), i + 1 < a.count {       // QA: draw a sample report image to a file; sends nothing
            var st = ResultStore.Stats(); st.n = 10; st.w = 6; st.l = 3; st.d = 1; st.fN = 8; st.fGood = 6; st.hN = 8; st.hYes = 4; st.nF = 6; st.wF = 4; st.nN = 2; st.wN = 1
            let png = renderReport(info: GameInfo(key: "x", over: true, hero: "Thrall", opponent: "Rexxar", turns: 9), saved: ["result": "Win", "followed": "Most", "helped": "Yes"], stats: st)
            try? png?.write(to: URL(fileURLWithPath: a[i + 1])); exit(png == nil ? 1 : 0)
        }
        if let i = a.firstIndex(of: "--replay"), i + 1 < a.count { replayPath = a[i + 1] }
        if let i = a.firstIndex(of: "--logs"), i + 1 < a.count { logRoot = a[i + 1] }
        printAdvice = a.contains("--print")

        overlay = Overlay()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, let f = self.follower else { return }
            var ls = f.logStatus
            if let x = self.xStatus, x.until > Date() { ls = (x.text + "  ·  " + ls.text, x.ok, !x.ok) }
            self.overlay.setLogStatus(ls)
            self.refreshScoring(f.gameInfo)
        }
        refreshStats()
        overlay.onScore = { [weak self] in self?.saveScore($0, $1) }
        overlay.onSubmit = { [weak self] in self?.submitScore() }
        overlay.onRate = { [weak self] in self?.rateNow() }
        overlay.onReload = { [weak self] in self?.restart() }
        overlay.onQuit = { NSApp.terminate(nil) }
        overlay.onUpdate = { [weak self] in self?.updateFromZip() }
        overlay.onResetLog = { [weak self] in self?.resetButton() }
        Cards.strict = UserDefaults.standard.object(forKey: "strictWithhold2") as? Bool ?? false
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "WC"
        item.menu = makeMenu()
        overlay.setContextMenu(makeMenu())            // right-click the overlay for the same menu

        // Scripted control (used by the test plan): SIGUSR1 = reload app, SIGUSR2 = re-read log.
        for (sig, act) in [(SIGUSR1, { [weak self] in self?.restart() }), (SIGUSR2, { [weak self] in self?.reloadLog() })] as [(Int32, () -> Void)] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler(handler: act); src.resume(); signalSources.append(src)
        }
        if let p = replayPath { startReplay(p) } else {
            let f = LogFollower(root: logRoot)
            f.autoEmptyAfterMatch = UserDefaults.standard.object(forKey: "autoEmptyLog2") as? Bool ?? false
            f.isGameRunning = { NSWorkspace.shared.runningApplications.contains { $0.executableURL?.lastPathComponent == "Hearthstone" } }
            f.frozenSessions = Set(UserDefaults.standard.stringArray(forKey: "frozenSessions") ?? [])
            f.onFrozenChange = { UserDefaults.standard.set(Array($0), forKey: "frozenSessions") }
            f.onAdvice = { [weak self] in self?.show($0) }
            f.start()
            follower = f
        }
    }

    var strictItems: [NSMenuItem] = []
    var autoItems: [NSMenuItem] = []
    var signalSources: [DispatchSourceSignal] = []
    var versionText: String {
        let i = Bundle.main.infoDictionary
        guard let v = i?["CFBundleShortVersionString"] as? String else { return "Wild Coach (dev build)" }
        return "Wild Coach \(v) (build \(i?["CFBundleVersion"] as? String ?? "?"))"
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ sel: Selector?, _ key: String = "", enabled: Bool = true) -> NSMenuItem {
            let m = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            m.target = self; m.isEnabled = enabled
            menu.addItem(m); return m
        }
        _ = add(versionText, nil, enabled: false)
        _ = add(replayPath != nil ? "Replaying \((replayPath! as NSString).lastPathComponent)" : "Following \(logRoot)", nil, enabled: false)
        menu.addItem(.separator())
        _ = add("Show / Hide Overlay", #selector(toggle), "h")
        _ = add("Reload Wild Coach", #selector(restart), "r")
        _ = add("Re-read Game Log", #selector(reloadLog))
        _ = add("Update from ZIP…", #selector(updateFromZip))
        menu.addItem(.separator())
        let strict = add("Withhold if a card isn't supported", #selector(toggleStrict(_:)))
        strict.state = Cards.strict ? .on : .off
        strictItems.append(strict)
        _ = add("Reset Overlay Position", #selector(resetPos))
        _ = add("Bigger Text", #selector(biggerText), "=")
        _ = add("Smaller Text", #selector(smallerText), "-")
        let auto = add("Empty Power.log after each game", #selector(toggleAutoEmpty(_:)))
        auto.state = UserDefaults.standard.object(forKey: "autoEmptyLog2") as? Bool ?? false ? .on : .off
        autoItems.append(auto)
        _ = add("Reset Hearthstone Log (empty Power.log)…", #selector(resetHearthstoneLog))
        _ = add("Flag This Advice as Bad", #selector(flagAdvice), "b")
        _ = add("Rate This Game…", #selector(rateNow))
        _ = add("Game Results…", #selector(showResults))
        _ = add("Opponent Cards Seen…", #selector(showOppCards))
        let xi = add("Post results to X on Submit", #selector(toggleX(_:)))
        xi.state = xEnabled ? .on : .off
        xItems.append(xi)
        _ = add("Open Log Folder", #selector(openLogs))
        menu.addItem(.separator())
        _ = add("Quit Wild Coach", #selector(quit), "q")
        return menu
    }

    /// Quit and relaunch this app with the same arguments.
    @objc func restart() {
        let args = Array(CommandLine.arguments.dropFirst())
        let bundle = Bundle.main.bundlePath
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        if bundle.hasSuffix(".app") {
            p.arguments = ["-c", "sleep 0.7; /usr/bin/open -n \"$0\" --args \"$@\"", bundle] + args
        } else {
            p.arguments = ["-c", "sleep 0.7; \"$0\" \"$@\" &", CommandLine.arguments[0]] + args
        }
        try? p.run()
        NSApp.terminate(nil)
    }

    /// Empties the current session's Power.log after confirming. Between games this frees the 10 MB cap.
    @objc func resetHearthstoneLog() {
        guard let f = follower else { return }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "A match is in progress"
        a.informativeText = "Emptying the log now can erase the start of this match, and the overlay won't be able to follow it. Wait until the overlay says \"safe to empty now\" (after the match ends, before you queue the next one)."
        a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Empty anyway")
        guard a.runModal() == .alertSecondButtonReturn else { return }
        if let err = f.resetLog() {
            let e = NSAlert(); e.messageText = "Log not reset"; e.informativeText = err; e.runModal()
        } else { show(.idle("Log reset to 0 MB")) }
    }

    /// The overlay's ⌫ button: empties Power.log immediately (asks first only if a match is under way).
    func resetButton() {
        guard let f = follower else { return }
        if f.matchInProgress { resetHearthstoneLog(); return }
        if let err = f.resetLog() {
            NSApp.activate(ignoringOtherApps: true)
            let e = NSAlert(); e.messageText = "Log not reset"; e.informativeText = err; e.runModal()
        } else { show(.idle("Log emptied")) }
    }

    @objc func reloadLog() { follower?.reload(); if let p = replayPath { replayTimer?.invalidate(); startReplay(p) } }

    /// Replace this app with the one inside a newer WildCoach zip, then relaunch.
    @objc func updateFromZip() {
        func say(_ title: String, _ text: String, buttons: [String] = ["OK"]) -> Bool {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert(); a.messageText = title; a.informativeText = text
            buttons.forEach { a.addButton(withTitle: $0) }
            return a.runModal() == .alertFirstButtonReturn
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]; panel.message = "Choose a newer WildCoach-Mac zip"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let zip = panel.url else { return }
        let tmp = NSTemporaryDirectory() + "wc-update-\(getpid())"
        try? FileManager.default.removeItem(atPath: tmp)
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        let un = Process(); un.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); un.arguments = ["-x", "-k", zip.path, tmp]
        try? un.run(); un.waitUntilExit()
        guard let found = FileManager.default.enumerator(atPath: tmp)?.compactMap({ $0 as? String }).first(where: { $0.hasSuffix("Wild Coach.app") }) else {
            _ = say("No app found", "That zip doesn't contain Wild Coach.app."); return
        }
        let newApp = tmp + "/" + found
        let plist = NSDictionary(contentsOfFile: newApp + "/Contents/Info.plist")
        let newBuild = Int(plist?["CFBundleVersion"] as? String ?? "") ?? 0
        let newVer = plist?["CFBundleShortVersionString"] as? String ?? "?"
        let curBuild = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
        let dest = Bundle.main.bundlePath
        guard dest.hasSuffix(".app") else { _ = say("Can't update", "This copy isn't running from an app bundle."); return }
        guard FileManager.default.isWritableFile(atPath: (dest as NSString).deletingLastPathComponent) else {
            _ = say("Can't update here", "Wild Coach can't write to its own folder. Move it to your Applications or Downloads folder and try again."); return
        }
        if newBuild <= curBuild && !say("Already up to date", "The zip has version \(newVer) (build \(newBuild)); you're on build \(curBuild). Install it anyway?", buttons: ["Install anyway", "Cancel"]) { return }
        if newBuild > curBuild && !say("Update to \(newVer)?", "Wild Coach will restart. Your overlay position and settings are kept.", buttons: ["Update", "Cancel"]) { return }
        let sh = Process(); sh.executableURL = URL(fileURLWithPath: "/bin/sh")
        sh.arguments = ["-c", Self.swapScript, "sh", String(getpid()), dest, newApp]
        try? sh.run()
        NSApp.terminate(nil)
    }

    /// $1 = pid to wait for, $2 = installed app, $3 = new app. Keeps the old copy until the new one is in place.
    static let swapScript = """
    while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
    if mv "$2" "$2.old" && /usr/bin/ditto "$3" "$2"; then /usr/bin/xattr -cr "$2"; rm -rf "$2.old"
    else rm -rf "$2"; mv "$2.old" "$2"; fi
    /usr/bin/open -n "$2"
    """

    var lastAdvice: Advice = .idle("")
    @objc func flagAdvice() {
        AdviceLog.flag(lastAdvice, game: currentInfo().key)
        setXStatus("Flagged as bad advice (saved)", true)
    }

    func show(_ a: Advice) {
        lastAdvice = a
        AdviceLog.record(a, game: currentInfo().key)
        overlay.apply(a)
        if printAdvice { print("advice:", a); fflush(stdout) }
    }

    /// Demo/QA mode: feeds a saved Power.log into the same engine, pausing at each decision point.
    func startReplay(_ path: String) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { show(.idle("Can't read \(path)")); return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let model = GameModel()
        var i = 0, pause = 0
        model.onOptionsReady = { [weak self] in self?.show(model.advise()); pause = 12 }
        replayTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            if pause > 0 { pause -= 1; return }
            var n = 0
            while i < lines.count && n < 400 && pause == 0 { model.feed(lines[i]); i += 1; n += 1 }
            if i < lines.count, model.optionsFresh == false { self?.show(model.advise()) }
            if i >= lines.count { model.finalizeOptions(); self?.show(model.advise()); t.invalidate() }
        }
    }

    @objc func toggleAutoEmpty(_ sender: NSMenuItem) {
        let on = !(follower?.autoEmptyAfterMatch ?? false)
        follower?.autoEmptyAfterMatch = on
        UserDefaults.standard.set(on, forKey: "autoEmptyLog2")
        autoItems.forEach { $0.state = on ? .on : .off }
    }

    @objc func toggleStrict(_ sender: NSMenuItem) {
        Cards.strict.toggle()
        UserDefaults.standard.set(Cards.strict, forKey: "strictWithhold2")
        strictItems.forEach { $0.state = Cards.strict ? .on : .off }
        follower?.refresh()
    }
    @objc func toggle() { overlay.toggle() }
    @objc func biggerText() { overlay.bump(0.15) }
    @objc func smallerText() { overlay.bump(-0.15) }
    @objc func resetPos() { overlay.resetPosition() }
    @objc func openLogs() { NSWorkspace.shared.open(URL(fileURLWithPath: logRoot)) }
    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
