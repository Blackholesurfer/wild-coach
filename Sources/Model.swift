import Foundation

// MARK: - Card table (generated, offline)

struct CardInfo { var type: String; var cost: Int; var atk: Int; var hp: Int; var races: String; var vanilla: Bool; var name: String; var fx: String }

let cardTable: [String: CardInfo] = {
    var t: [String: CardInfo] = [:]
    t.reserveCapacity(22000)
    for line in cardTableText.split(separator: "\n") {
        let f = line.split(separator: "|", omittingEmptySubsequences: false)
        if f.count < 9 || f[0].hasPrefix("//") { continue }
        t[String(f[0])] = CardInfo(type: String(f[1]), cost: Int(f[2]) ?? 0, atk: Int(f[3]) ?? 0,
                                   hp: Int(f[4]) ?? 0, races: String(f[5]), vanilla: f[6] == "1", name: String(f[7]), fx: String(f[8]))
    }
    return t
}()

// MARK: - Log model

struct Ent {
    var id: Int
    var cardId = ""
    var tags: [String: String] = [:]
    func i(_ k: String) -> Int { Int(tags[k] ?? "") ?? 0 }
    func on(_ k: String) -> Bool { i(k) != 0 }
    var zone: String { tags["ZONE"] ?? "" }
    var ctrl: Int { i("CONTROLLER") }
    var type: String { tags["CARDTYPE"] ?? "" }
    var pos: Int { i("ZONE_POSITION") }
    var race: String { tags["CARDRACE"] ?? "" }
}

struct OptTarget { var id: Int; var error: String }
struct Opt { var type: String; var id: Int?; var error: String; var targets: [OptTarget] = [] }

/// Rebuilds the visible game state from Hearthstone's Power.log. Only `GameState.*` lines are used; the
/// `PowerTaskList` duplicates trail the real state by animation time and would make advice stale.
final class GameModel {
    var ents: [Int: Ent] = [:]
    var playerEnt: [Int: Int] = [:]
    var names: [String: Int] = [:]
    var rawNames: [Int: String] = [:]
    var me: Int?
    var meFromOptions = false
    var cur: Int?
    var gameStarted = false
    var options: [Opt] = []
    var optionsPending = false
    var optionsFresh = false
    var gamesSeen = 0
    var mulliganIDs: [Int] = []          // my starting-hand cards offered for replacement
    private var collectingMulligan = false
    var logFull = false              // Hearthstone printed its "reached the size limit" banner and stopped logging
    var logSizeBytes: UInt64 = 0     // current size of the followed Power.log
    var logFileEmpty = false         // the followed Power.log exists but has 0 bytes
    var logEmptied = false           // the app emptied Power.log after the last match
    var writerKeepsPosition = false  // after emptying, Hearthstone kept writing at its old offset (NUL padding seen)
    var logLimitKB = 10_000          // Hearthstone's per-session cap (Log.FileSizeLimit.Int in client.config; default 10000)
    var revision = 0     // bumps whenever the visible state may have changed
    /// Fired the moment an options block is complete, before any later log line can make it stale.
    var onOptionsReady: (() -> Void)?

    func reset() {
        ents = [:]; playerEnt = [:]; names = [:]; rawNames = [:]
        me = nil; meFromOptions = false; cur = nil
        mulliganIDs = []; collectingMulligan = false; logEmptied = false
        options = []; optionsPending = false; optionsFresh = false
    }

    // MARK: parsing

    private static let pPower = "GameState.DebugPrintPower() - "
    private static let pOpts = "GameState.DebugPrintOptions() - "
    private static let pGame = "GameState.DebugPrintGame() - "

    func feed(_ rawLine: String) {
        // After an external truncate the game may keep writing at its old file position, leaving NUL padding.
        let raw = rawLine.contains("\u{0}") ? rawLine.replacingOccurrences(of: "\u{0}", with: "") : rawLine
        if raw.hasPrefix("Truncating log") || raw.contains("has reached the size limit") {
            logFull = true; revision += 1
            if let m = raw.match(#"size limit of (\d+)\s*KB"#), let kb = Int(m[1]) { logLimitKB = kb }     // the real cap, from Hearthstone itself
            return
        }
        if let r = raw.range(of: Self.pOpts) {
            feedOption(String(raw[r.upperBound...]))
            return
        }
        guard raw.contains("GameState.Debug") else { return }
        revision += 1
        if let r = raw.range(of: "GameState.DebugPrintEntityChoices() - ") {
            feedChoice(String(raw[r.upperBound...]).trimmingCharacters(in: .whitespaces))
            return
        }
        finalizeOptions()
        if let r = raw.range(of: Self.pGame) { feedGame(String(raw[r.upperBound...]).trimmingCharacters(in: .whitespaces)); return }
        guard let r = raw.range(of: Self.pPower) else { return }
        feedPower(String(raw[r.upperBound...]).trimmingCharacters(in: .whitespaces))
    }

    /// Call when the log goes quiet or ends so a trailing options block counts as complete.
    func finalizeOptions() {
        guard optionsPending else { return }
        revision += 1
        optionsPending = false
        optionsFresh = !options.isEmpty
        if let first = options.first(where: { $0.id != nil && $0.type == "POWER" }), let id = first.id, let e = ents[id],
           e.ctrl == 1 || e.ctrl == 2 {
            me = e.ctrl; meFromOptions = true
        }
        onOptionsReady?()
    }

    /// Entity-choice blocks: only the local player's MULLIGAN block matters (the cards offered for replacement).
    private func feedChoice(_ s: String) {
        if let m = s.match(#"^id=\d+ Player=(.+?) TaskList=\d+ ChoiceType=(\S+)"#) {
            let mine = names[m[1]].map { pid in me == nil ? { me = pid; return true }() : pid == me } ?? false
            collectingMulligan = mine && m[2] == "MULLIGAN"
            if collectingMulligan { mulliganIDs = [] }
            return
        }
        if collectingMulligan, s.hasPrefix("Entities["), let eq = s.firstIndex(of: "="), let id = ref(String(s[s.index(after: eq)...])) {
            mulliganIDs.append(id)
        }
    }

    private func feedGame(_ s: String) {
        if let m = s.match(#"^PlayerID=(\d+), PlayerName=(.*)$"#) {
            let pid = Int(m[1])!, name = m[2]
            rawNames[pid] = name
            if name != "UNKNOWN HUMAN PLAYER" { names[name] = pid }
            if !meFromOptions {
                let known = rawNames.filter { $0.value != "UNKNOWN HUMAN PLAYER" }
                if rawNames.count == 2, known.count == 1 { me = known.first!.key }
            }
        }
    }

    private func feedOption(_ s: String) {
        if s.hasPrefix("id=") {
            options = []; optionsPending = true; optionsFresh = false
            return
        }
        let t = s.trimmingCharacters(in: .whitespaces)
        if !optionsPending && !options.isEmpty {
            // The log went quiet mid-block and the rest of it has now arrived: re-open it so advice is recomputed.
            optionsPending = true; optionsFresh = false; revision += 1
        }
        if let m = t.match(#"^option (\d+) type=(\S+) mainEntity=(.*) error=(\S+) errorParam=.*$"#) {
            options.append(Opt(type: m[2], id: ref(m[3]), error: m[4]))
        } else if let m = t.match(#"^target (\d+) entity=(.*) error=(\S+) errorParam=.*$"#), !options.isEmpty, let id = ref(m[2]) {
            options[options.count - 1].targets.append(OptTarget(id: id, error: m[3]))
        }
    }

    private func set(_ id: Int, _ k: String, _ v: String) {
        ents[id, default: Ent(id: id)].tags[k] = v
        if k == "PLAYER_ID", let p = Int(v) { playerEnt[p] = id }
    }

    private func touch(_ id: Int, card: String?) {
        var e = ents[id] ?? Ent(id: id)
        if let c = card, !c.isEmpty { e.cardId = c }
        ents[id] = e
    }

    private func markStale() { optionsFresh = false }

    private func feedPower(_ s: String) {
        if s == "CREATE_GAME" {
            reset(); gameStarted = true; gamesSeen += 1; markStale(); return
        }
        if s.hasPrefix("tag=") {
            if let c = cur, let m = s.match(#"^tag=(\S+) value=(.*)$"#) { set(c, m[1], m[2].trimmingCharacters(in: .whitespaces)) }
            return
        }
        if let m = s.match(#"^GameEntity EntityID=(\d+)"#) { cur = Int(m[1]); touch(cur!, card: nil); set(cur!, "CARDTYPE", "GAME"); return }
        if let m = s.match(#"^Player EntityID=(\d+) PlayerID=(\d+)"#) {
            cur = Int(m[1]); touch(cur!, card: nil); set(cur!, "PLAYER_ID", m[2]); return
        }
        if let m = s.match(#"^FULL_ENTITY - Creating ID=(\d+) CardID=(\S*)"#) {
            cur = Int(m[1]); touch(cur!, card: m[2]); markStale(); return
        }
        if let m = s.match(#"^FULL_ENTITY - Updating (.+) CardID=(\S*)$"#) {
            cur = ref(m[1]); if let c = cur { touch(c, card: m[2]) }; markStale(); return
        }
        if let m = s.match(#"^(?:SHOW_ENTITY|CHANGE_ENTITY) - Updating Entity=(.+) CardID=(\S*)$"#) {
            cur = ref(m[1]); if let c = cur { touch(c, card: m[2]) }; markStale(); return
        }
        if let m = s.match(#"^HIDE_ENTITY - Entity=(.+) tag=(\S+) value=(.*)$"#) {
            if let id = ref(m[1]) { set(id, m[2], m[3].trimmingCharacters(in: .whitespaces)) }
            cur = nil; markStale(); return
        }
        if let m = s.match(#"^TAG_CHANGE Entity=(.+) tag=(\S+) value=(.*)$"#) {
            cur = nil; markStale()
            if let id = ref(m[1]) { set(id, m[2], m[3].trimmingCharacters(in: .whitespaces)) }
            return
        }
        if s.hasPrefix("BLOCK_START") { cur = nil; markStale(); return }
        cur = nil
    }

    func ref(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if t.hasPrefix("[") {
            if let m = t.match(#"^\[entityName=(.*) id=(\d+) zone=\S* zonePos=\d+ cardId=(\S*) player=\d+\]"#), !m[3].isEmpty, !m[1].hasPrefix("UNKNOWN") {
                Names.learned[m[3]] = m[1]
            }
            return t.match(#" id=(\d+) zone="#).flatMap { Int($0[1]) }
        }
        if let n = Int(t) { return n }
        if t == "GameEntity" { return ents.first(where: { $0.value.type == "GAME" })?.key ?? 1 }
        if let p = names[t] { return playerEnt[p] }
        // A name we haven't seen: the opponent's real name replaces "UNKNOWN HUMAN PLAYER".
        for pid in [1, 2] where !names.values.contains(pid) {
            names[t] = pid
            return playerEnt[pid]
        }
        return nil
    }

    // MARK: derived state

    var gameEnt: Ent? { ents.values.first(where: { $0.type == "GAME" }) }
    var myPlayer: Ent? { me.flatMap { playerEnt[$0] }.flatMap { ents[$0] } }
    var oppPlayer: Ent? { me.flatMap { playerEnt[3 - $0] }.flatMap { ents[$0] } }

    var gameOver: Bool {
        if gameEnt?.tags["STATE"] == "COMPLETE" { return true }
        for p in [myPlayer, oppPlayer] { if let s = p?.tags["PLAYSTATE"], ["WON", "LOST", "TIED", "CONCEDED"].contains(s) { return true } }
        return false
    }
    var isMyTurn: Bool { myPlayer?.tags["CURRENT_PLAYER"] == "1" }
    var step: String { gameEnt?.tags["STEP"] ?? "" }
    var turn: Int { gameEnt?.i("TURN") ?? 0 }

    var mana: Int? {
        guard let p = myPlayer, p.tags["RESOURCES"] != nil else { return nil }
        return max(0, p.i("RESOURCES") + p.i("TEMP_RESOURCES") - p.i("RESOURCES_USED"))
    }

    func zone(_ z: String, of player: Int, type: String? = nil) -> [Ent] {
        ents.values.filter { $0.zone == z && $0.ctrl == player && (type == nil || $0.type == type) }
            .sorted { $0.pos != $1.pos ? $0.pos < $1.pos : $0.id < $1.id }
    }
    func hero(of p: Int) -> Ent? { playerEnt[p].flatMap { ents[$0] }.flatMap { Int($0.tags["HERO_ENTITY"] ?? "") }.flatMap { ents[$0] } }
    func heroPower(of p: Int) -> Ent? { zone("PLAY", of: p, type: "HERO_POWER").first }
    func weapon(of p: Int) -> Ent? { zone("PLAY", of: p, type: "WEAPON").first }
    var myHand: [Ent] { me.map { zone("HAND", of: $0) } ?? [] }
    var myBoard: [Ent] { me.map { zone("PLAY", of: $0, type: "MINION") } ?? [] }
    var oppBoard: [Ent] { me.map { zone("PLAY", of: 3 - $0, type: "MINION") } ?? [] }

    func name(_ e: Ent) -> String { Names.display(e.cardId) }
}

enum Names {
    /// Display names are learned from the log's own `entityName=` text so no card-name table is bundled.
    static var learned: [String: String] = [:]
    static func display(_ cardId: String) -> String { learned[cardId] ?? cardTable[cardId]?.name ?? cardId }
}

extension String {
    /// Returns [whole, group1, group2, ...] for the first match, or nil.
    func match(_ pattern: String) -> [String]? {
        guard let re = RegexCache.get(pattern) else { return nil }
        let ns = self as NSString
        guard let m = re.firstMatch(in: self, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }
}

enum RegexCache {
    private static var cache: [String: NSRegularExpression] = [:]
    static func get(_ p: String) -> NSRegularExpression? {
        if let r = cache[p] { return r }
        let r = try? NSRegularExpression(pattern: p)
        if let r = r { cache[p] = r }
        return r
    }
}
