import Foundation

/// What the overlay needs to offer scoring for the current game.
struct GameInfo: Equatable {
    var key = ""              // session folder + game number: one scored result per game
    var over = false
    var logged = ""           // result the game log itself reports for me: Win / Loss / Draw, or ""
    var hero = "", opponent = "", turns = 0
    var frozen = false        // Hearthstone stopped logging this run, so the game's end can't be seen: rating is offered anyway
    var oppCards: [String] = []   // card ids the opponent played or had die this game (for learning which cards win)
}

/// Results you score at the end of each game, kept as one JSON line per game in a plain file on this Mac.
/// Every recommendation shown (and any you flag as bad), so wrong advice can be studied and fixed from real cases.
enum AdviceLog {
    static var dir = NSHomeDirectory() + "/Library/Application Support/WildCoach"
    private static var lastKey = ""
    static func append(_ file: String, _ row: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: row), var line = String(data: d, encoding: .utf8) else { return }
        line += "\n"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/" + file
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
    }
    /// Logs a recommendation once per distinct text; returns false for repeats.
    @discardableResult static func record(_ a: Advice, game: String) -> Bool {
        guard case .rec(let r) = a else { return false }
        let key = game + "|" + r.headline + "|" + r.detail
        if key == lastKey { return false }
        lastKey = key
        append("recs.jsonl", ["t": ISO8601DateFormatter().string(from: Date()), "game": game, "headline": r.headline, "detail": r.detail])
        return true
    }
    static func flag(_ a: Advice, game: String, note: String = "") {
        var row: [String: Any] = ["t": ISO8601DateFormatter().string(from: Date()), "game": game, "note": note]
        if case .rec(let r) = a { row["headline"] = r.headline; row["detail"] = r.detail }
        else if case .withheld(let w) = a { row["withheld"] = w }
        append("flagged.jsonl", row)
    }
}

enum ResultStore {
    static var path = NSHomeDirectory() + "/Library/Application Support/WildCoach/games.jsonl"
    /// What you record after each game: the result, how closely you followed the app, and whether it helped.
    static let rows: [(title: String, field: String, options: [String])] = [
        ("Result", "result", ["Win", "Loss", "Draw"]),
        ("I followed the app", "followed", ["All", "Most", "Some", "None"]),
        ("The app helped", "helped", ["Yes", "Some", "No"]),
    ]

    private static func lines() -> [[String: Any]] {
        guard let txt = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return txt.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    /// The fields saved so far for a game (result / followed / helped).
    static func fields(forKey k: String) -> [String: String] {
        var out: [String: String] = [:]
        for f in rows.map({ $0.field }) + ["xpost"] { if let v = lines().last(where: { $0["key"] as? String == k })?[f] as? String { out[f] = v } }
        return out
    }
    static func result(forKey k: String) -> String? { fields(forKey: k)["result"] }

    /// Saves one field of a game's record (replacing it if you change your mind; the other fields are kept).
    /// Returns false if the file can't be written.
    @discardableResult static func save(_ info: GameInfo, field: String, value: String, version: String) -> Bool {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        var rec: [String: Any] = lines().last(where: { $0["key"] as? String == info.key }) ?? [
            "time": ISO8601DateFormatter().string(from: Date()), "day": df.string(from: Date()), "key": info.key,
            "logged": info.logged, "hero": info.hero, "opponent": info.opponent, "turns": info.turns, "version": version]
        rec[field] = value
        if !info.oppCards.isEmpty { rec["oppCards"] = info.oppCards }
        var all = lines().filter { $0["key"] as? String != info.key }
        all.append(rec)
        let out = all.compactMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
            .map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n") + "\n"
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        do { try out.write(toFile: path, atomically: true, encoding: .utf8); return true } catch { return false }
    }

    /// Win/Loss/Draw counts for today and for all time.
    static func tally() -> (today: [String: Int], all: [String: Int]) {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; let day = df.string(from: Date())
        var t: [String: Int] = [:], a: [String: Int] = [:]
        for l in lines() {
            guard let r = l["result"] as? String else { continue }
            a[r, default: 0] += 1
            if l["day"] as? String == day { t[r, default: 0] += 1 }
        }
        return (t, a)
    }
    /// The most recent rated game that has not been posted to X yet.
    static func latestUnposted() -> (info: GameInfo, saved: [String: String])? {
        guard let l = lines().last(where: { $0["result"] is String && $0["xpost"] == nil }), let k = l["key"] as? String else { return nil }
        var saved: [String: String] = [:]
        for f in rows.map({ $0.field }) { if let v = l[f] as? String { saved[f] = v } }
        return (GameInfo(key: k, over: true, logged: l["logged"] as? String ?? "", hero: l["hero"] as? String ?? "",
                         opponent: l["opponent"] as? String ?? "", turns: l["turns"] as? Int ?? 0), saved)
    }

    /// Everything scored so far, for spotting patterns.
    struct Stats {
        var n = 0, w = 0, l = 0, d = 0                  // games with a result
        var fN = 0, fGood = 0                           // games rated "I followed the app" / of those All or Most
        var hN = 0, hYes = 0                            // games rated "The app helped" / of those Yes
        var wF = 0, nF = 0, wN = 0, nN = 0              // wins / games when I followed (All, Most) vs didn't (Some, None)
    }
    static func stats(by hero: String? = nil) -> Stats {
        var s = Stats()
        for l in lines() {
            if let h = hero, l["hero"] as? String != h { continue }
            guard let r = l["result"] as? String else { continue }
            s.n += 1; if r == "Win" { s.w += 1 } else if r == "Loss" { s.l += 1 } else { s.d += 1 }
            if let f = l["followed"] as? String {
                s.fN += 1
                let good = f == "All" || f == "Most"
                if good { s.fGood += 1; s.nF += 1; if r == "Win" { s.wF += 1 } } else { s.nN += 1; if r == "Win" { s.wN += 1 } }
            }
            if let h = l["helped"] as? String { s.hN += 1; if h == "Yes" { s.hYes += 1 } }
        }
        return s
    }
    static func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "–" : "\(Int((Double(a) / Double(b) * 100).rounded()))%" }
    /// Up to three short lines for the overlay.
    static func summary(_ s: Stats) -> String {
        guard s.n > 0 else { return "" }
        var out = ["Win rate \(pct(s.w, s.n)) (\(s.w)W \(s.l)L \(s.d)D)"]
        if s.fN > 0 || s.hN > 0 { out.append("Followed app \(pct(s.fGood, s.fN)) · App helped \(pct(s.hYes, s.hN))") }
        if s.nF > 0 && s.nN > 0 { out.append("Won followed \(pct(s.wF, s.nF)) of \(s.nF) · not \(pct(s.wN, s.nN)) of \(s.nN)") }
        return out.joined(separator: "\n")
    }
    /// Win/Loss/Draw per hero, most-played first (for the Game Results window).
    static func byHero() -> [(hero: String, s: Stats)] {
        let heroes = Set(lines().compactMap { $0["result"] != nil ? $0["hero"] as? String : nil }).filter { !$0.isEmpty }
        return heroes.map { ($0, stats(by: $0)) }.sorted { $0.s.n > $1.s.n }
    }

    /// How often each opponent card showed up in rated games, and how often I lost to it (cards the opponent was seen playing).
    static func oppCardStats() -> [(card: String, seen: Int, myWins: Int)] {
        var m: [String: (Int, Int)] = [:]
        for l in lines() {
            guard let r = l["result"] as? String, let cs = l["oppCards"] as? [String] else { continue }
            for c in Set(cs) { var v = m[c] ?? (0, 0); v.0 += 1; if r == "Win" { v.1 += 1 }; m[c] = v }
        }
        return m.map { ($0.key, $0.value.0, $0.value.1) }.sorted { ($0.seen, $1.card) > ($1.seen, $0.card) }
    }

    static func text(_ c: [String: Int]) -> String { "\(c["Win"] ?? 0)W \(c["Loss"] ?? 0)L \(c["Draw"] ?? 0)D" }
}

/// Follows the current Hearthstone session's Power.log (read-only) and publishes advice after every game action.
final class LogFollower {
    let root: String
    let model = GameModel()
    var onAdvice: ((Advice) -> Void)?
    /// Empty Power.log shortly after each match ends so it never reaches Hearthstone's size cap.
    var autoEmptyAfterMatch = false
    var emptyDelay: TimeInterval = 5
    /// Session folders whose log hit Hearthstone's cap. Remembered across launches (and across the file being emptied)
    /// because Hearthstone never writes again in such a run.
    var frozenSessions: Set<String> = []
    var onFrozenChange: ((Set<String>) -> Void)?
    private var sessionName: String { ((powerPath ?? "") as NSString).deletingLastPathComponent.components(separatedBy: "/").last ?? "" }
    /// Is Hearthstone running? The app supplies the real check; the default keeps tests independent of the machine.
    var isGameRunning: () -> Bool = { true }
    /// Player.log stops carrying GameState lines once Hearthstone's cap hits, so it is not a real fallback (tests only).
    var allowPlayerLog = false
    var deliverSynchronously = false      // tests only; the app delivers on the main queue

    private var path: String?
    private var powerPath: String?
    /// Unity's own player log has no size cap. With ConsolePrinting=true in log.config, Hearthstone also prints Power lines there.
    var playerLogPath = NSHomeDirectory() + "/Library/Logs/Blizzard Entertainment/Hearthstone/Player.log"
    private(set) var usingPlayerLog = false
    private var playerLogOK = false
    private var offset: UInt64 = 0
    private var carry = Data()
    private var last: Advice?
    private var quietTicks = 0
    private var lastRevision = -1
    private var ticks = 0
    private var overSince: Date?
    private var emptiedThisMatch = false
    private var justEmptied = false
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "wildcoach.follower")

    init(root: String) { self.root = root }

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(100))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }
    /// Recompute advice from the current state (e.g. after a setting changed).
    func refresh() { queue.async { self.lastRevision = -1; self.last = nil } }
    /// A match is under way (so emptying the log should be confirmed first).
    var matchInProgress: Bool { model.gameStarted && !model.gameOver }

    /// Config files where Hearthstone reads Log.FileSizeLimit.Int (confirmed: a 100 KB test limit was obeyed).
    var clientConfigPaths = [NSHomeDirectory() + "/Library/Preferences/Blizzard/Hearthstone/client.config", "/Applications/Hearthstone/client.config"]
    /// The cap in force for this run. Hearthstone reads its settings only at launch, so the config value counts only if this
    /// session started after the file was last changed; otherwise the game's own banner value (or the 10000 KB default) applies.
    func effectiveLimitKB() -> Int {
        if model.logFull { return model.logLimitKB }
        let fm = FileManager.default
        // The newest session folder counts even before its Power.log exists (right after a launch, before the first match).
        let newest = (try? fm.contentsOfDirectory(atPath: root))?.filter { $0.hasPrefix("Hearthstone_") }.sorted(by: >).first
        guard let ses = newest.flatMap({ (try? fm.attributesOfItem(atPath: (root as NSString).appendingPathComponent($0)))?[.creationDate] as? Date }) else { return model.logLimitKB }
        for path in clientConfigPaths {
            guard let txt = try? String(contentsOfFile: path, encoding: .utf8), let m = txt.match(#"FileSizeLimit\.Int\s*=\s*(\d+)"#), let kb = Int(m[1]),
                  let cfg = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date, ses > cfg else { continue }
            return kb
        }
        return model.logLimitKB
    }

    /// The current game, for scoring. Safe to call from any thread.
    var gameInfo: GameInfo {
        queue.sync {
            let frozen = model.logFull || frozenSessions.contains(sessionName)
            guard model.gameStarted, let me = model.me else {
                // Nothing readable (e.g. the app was restarted after the log froze): a game can still be rated.
                return frozen && !sessionName.isEmpty ? GameInfo(key: "\(sessionName)#?", frozen: true) : GameInfo()
            }
            let st = model.myPlayer?.tags["PLAYSTATE"] ?? ""
            let logged = st == "WON" ? "Win" : (st == "LOST" || st == "CONCEDED") ? "Loss" : (st == "TIED" ? "Draw" : "")
            return GameInfo(key: "\(sessionName)#\(model.gamesSeen)", over: model.gameOver, logged: logged,
                            hero: model.hero(of: me).map { model.name($0) } ?? "", opponent: model.hero(of: 3 - me).map { model.name($0) } ?? "",
                            turns: model.turn, frozen: frozen, oppCards: oppCardsSeen(me))
        }
    }

    /// Cards the opponent has put into play or lost this game (hidden hand and deck cards have no id yet). Call inside `queue`.
    private func oppCardsSeen(_ me: Int) -> [String] {
        model.ents.values.filter { e in
            e.ctrl == 3 - me && !e.cardId.isEmpty && ["MINION", "SPELL", "WEAPON", "LOCATION"].contains(e.type)
                && ["PLAY", "GRAVEYARD", "SECRET"].contains(e.zone) && cardTable[e.cardId] != nil
        }.map { $0.cardId }.sorted()
    }

    /// One line about the log for the overlay: how full it is, and whether emptying it is safe right now.
    /// Safe = the last match has ended and no new one has begun in this log.
    var logStatus: (text: String, safe: Bool, warn: Bool) {
        queue.sync {
            let cap = Double(effectiveLimitKB()) * 1024
            let mb = { (b: Double) in String(format: "%.1f", b / 1_048_576) }
            if model.logFull { return ("Log full: restart Hearthstone", false, true) }
            let size = Double(model.logSizeBytes)
            let base = "Log \(mb(size)) / \(mb(cap)) MB"
            if size >= cap * 0.8 { return (base + " · nearly full, restart between games", false, true) }
            if matchInProgress { return (base + " · match in progress, don't empty", false, false) }
            if model.gameOver && !usingPlayerLog && !model.logFileEmpty { return (base + " · safe to empty now", true, false) }
            return (base, false, false)
        }
    }

    /// Empties the followed Power.log. The in-memory game state is kept, so a match in progress is not lost.
    /// Returns nil on success or a short reason on failure. Safe to call from any thread.
    func resetLog() -> String? { queue.sync { resetLogNow() } }
    func resetLogNow() -> String? {
        if usingPlayerLog { return "This is Unity's Player.log; the app never edits it." }
        if model.logFull { return "Hearthstone has stopped logging this run (it hit its size cap). Emptying the file can't revive it: restart Hearthstone." }
        guard let p = path ?? Self.currentPowerLog(root: root) else { return "No Power.log found yet." }
        guard let fh = FileHandle(forWritingAtPath: p) else { return "Can't open Power.log for writing." }
        defer { try? fh.close() }
        do { try fh.truncate(atOffset: 0) } catch { return "Couldn't empty Power.log: \(error.localizedDescription)" }
        path = p; offset = 0; carry = Data()
        model.logSizeBytes = 0; model.logFileEmpty = true; model.revision += 1; justEmptied = true
        last = nil; lastRevision = -1
        return nil
    }

    /// Forget everything and re-read the current session's log from the start.
    func reload() { queue.async { self.path = nil; self.offset = 0; self.carry = Data(); self.model.reset(); self.model.gameStarted = false; self.lastRevision = -1; self.last = nil } }
    func stop() { timer?.cancel(); timer = nil }

    /// The newest session folder decides. A restart creates a new folder that has no Power.log until its first match
    /// is logged; until then we must not keep following the previous (possibly frozen) run. The one exception is a
    /// stray newer folder (e.g. a launcher) while the older run's log is still being written.
    static func currentPowerLog(root: String) -> String? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: root) else { return nil }
        for (i, d) in items.filter({ $0.hasPrefix("Hearthstone_") }).sorted(by: >).enumerated() {
            let p = (root as NSString).appendingPathComponent(d + "/Power.log")
            guard fm.fileExists(atPath: p) else { continue }
            if i == 0 { return p }
            let age = Date().timeIntervalSince((try? fm.attributesOfItem(atPath: p)[.modificationDate] as? Date) ?? .distantPast)
            return age < 120 ? p : nil
        }
        return nil
    }

    /// True if Hearthstone.log next to this Power.log ends with the "Truncating log" banner (the run's logging is frozen).
    static func siblingLogTruncated(_ powerLog: String) -> Bool {
        let p = ((powerLog as NSString).deletingLastPathComponent as NSString).appendingPathComponent("Hearthstone.log")
        guard let fh = FileHandle(forReadingAtPath: p) else { return false }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 4000 ? size - 4000 : 0)
        return fh.readDataToEndOfFile().range(of: Data("Truncating log".utf8)) != nil
    }

    /// True if the tail of the file holds Power-log lines (checks the last ~300 KB only).
    static func fileHasPowerLines(_ path: String) -> Bool {
        guard let fh = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 300_000 ? size - 300_000 : 0)
        return fh.readDataToEndOfFile().range(of: Data("GameState.DebugPrint".utf8)) != nil
    }

    /// One poll. Public so tests can drive it deterministically.
    func tick() {
        guard FileManager.default.fileExists(atPath: root) else { publish(.idle("Hearthstone logs not found at \(root)")); return }
        if !isGameRunning() { publish(.idle("Hearthstone isn't running. Start it and I'll follow along.")); return }
        guard let pp = Self.currentPowerLog(root: root) else { publish(.idle("New Hearthstone session: waiting for your first match to be logged")); return }
        powerPath = pp
        // Power.log froze at Hearthstone's cap? Fall back to Player.log if Hearthstone is printing Power lines there.
        if ticks % 20 == 0 {
            playerLogOK = allowPlayerLog && Self.fileHasPowerLines(playerLogPath)
            // Hearthstone's shared 10 MB cap can hit its combined Hearthstone.log first; then Power.log silently stops
            // without a banner of its own. Treat that run as frozen too.
            if !frozenSessions.contains(sessionName) && Self.siblingLogTruncated(pp) {
                frozenSessions.insert(sessionName); onFrozenChange?(frozenSessions)
                model.logFull = true; model.revision += 1
            }
        }
        let frozen = frozenSessions.contains(sessionName) || model.logFull
        usingPlayerLog = frozen && playerLogOK
        let p = usingPlayerLog ? playerLogPath : pp
        var fresh = false
        if p != path { path = p; offset = 0; carry = Data(); model.reset(); model.gameStarted = false; model.logFull = !usingPlayerLog && frozenSessions.contains(sessionName); fresh = true; lastRevision = -1 }
        guard let fh = FileHandle(forReadingAtPath: p) else { return }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        if size < offset { offset = 0; carry = Data(); model.reset(); model.gameStarted = false; model.logFull = !usingPlayerLog && frozenSessions.contains(sessionName); fresh = true }
        model.logFileEmpty = size == 0
        ticks += 1
        if UInt64(size) != model.logSizeBytes { model.logSizeBytes = UInt64(size); model.revision += 1 }
        var gotData = false
        if size > offset {
            var data: Data
            if fresh {
                // Joining mid-session: only the most recent game matters, so read backwards in growing windows
                // until a CREATE_GAME is found (a long session's log can be hundreds of MB).
                let marker = Data("GameState.DebugPrintPower() - CREATE_GAME".utf8)
                var window: UInt64 = 4_000_000
                while true {
                    let start = size > window ? size - window : 0
                    try? fh.seek(toOffset: start)
                    data = fh.readDataToEndOfFile()
                    if let r = data.range(of: marker, options: .backwards) {
                        let lineStart = data[..<r.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
                        data = data.subdata(in: lineStart..<data.endIndex)
                        break
                    }
                    if start == 0 { break }
                    window *= 2
                }
            } else {
                try? fh.seek(toOffset: offset)
                data = fh.readDataToEndOfFile()
            }
            offset = size
            if justEmptied { if data.first == 0 { model.writerKeepsPosition = true }; justEmptied = false }
            carry.append(data)
            gotData = true
            consume()
        }
        if gotData { quietTicks = 0 } else {
            quietTicks += 1
            if quietTicks == 1 { model.finalizeOptions() }       // log went quiet: the options block is complete
        }
        if model.logFull && !usingPlayerLog && !frozenSessions.contains(sessionName) { frozenSessions.insert(sessionName); onFrozenChange?(frozenSessions) }
        autoEmptyIfDone(quiet: !gotData)
        if model.revision != lastRevision { lastRevision = model.revision; publish(model.advise()) }
    }

    /// After a match has been over for `emptyDelay` seconds with the log idle, set Power.log to 0 bytes (once per match).
    private func autoEmptyIfDone(quiet: Bool) {
        guard model.gameOver else { overSince = nil; emptiedThisMatch = false; return }
        guard autoEmptyAfterMatch, !emptiedThisMatch, !usingPlayerLog else { return }       // never touch Unity's Player.log
        if overSince == nil { overSince = Date() }
        guard quiet, Date().timeIntervalSince(overSince!) >= emptyDelay else { return }
        emptiedThisMatch = true
        if resetLogNow() == nil { model.logEmptied = true; justEmptied = true; model.revision += 1; lastRevision = -1 }
    }

    private func consume() {
        guard let nl = carry.lastIndex(of: 0x0A) else { return }
        let complete = carry.subdata(in: carry.startIndex..<nl)
        carry = carry.subdata(in: (nl + 1)..<carry.endIndex)
        let text = String(decoding: complete, as: UTF8.self)
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) { model.feed(String(line)) }
    }

    private func publish(_ a: Advice) {
        guard a != last else { return }
        last = a
        if deliverSynchronously { onAdvice?(a); return }
        let cb = onAdvice
        DispatchQueue.main.async { cb?(a) }
    }
}
