import Foundation

// Replay harness + checks. Usage: selftest <Power.log> [--verbose]
let args = CommandLine.arguments
guard args.count >= 2, let text = try? String(contentsOfFile: args[1], encoding: .utf8) else {
    print("usage: selftest <Power.log> [--verbose]"); exit(2)
}
let verbose = args.contains("--verbose")
var failures: [String] = []
var checks = 0
func check(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures.append(what); print("  FAIL: \(what)") } else if verbose { print("  ok:   \(what)") } }

let m = GameModel()
var decisions: [(turn: Int, mana: Int, hand: [String], advice: Advice, game: Int)] = []
var outcomes: [Int: String] = [:]
var unsupportedSeen: [String: String] = [:]
var mulliganAdvices: [String] = []
var mulliganWrongLabel = 0
var handSnapshots: [Set<Int>] = []
var maxHandSeen = 0
var sawHandGrow = false, sawHandShrink = false
var prevHand: Set<Int> = []
var staleChecks = 0, staleBad = 0, idleOppTurn = 0, idleOppBad = 0
var turnEndSeen = false

m.onOptionsReady = {
    let adv = m.advise()
    for e in m.myHand where !Cards.supported(Cards.canonical(e.cardId), type: e.type) { unsupportedSeen[e.cardId] = m.name(e) + " [" + e.type + "]" }
    if args.contains("--dump"), case .rec(let r) = adv, r.concede, let me = m.me {
        func d(_ e: Ent) -> String { "\(m.name(e)) \(e.i("ATK"))/\(e.i("HEALTH") - e.i("DAMAGE"))\(e.on("TAUNT") ? " TAUNT" : "")\(e.on("STEALTH") ? " STEALTH" : "")\(e.on("FROZEN") ? " FROZEN" : "")\(e.on("CANT_ATTACK") ? " CANT_ATTACK" : "")" }
        let h = m.hero(of: me)!, f = m.hero(of: 3 - me)!
        print("   DUMP T\(m.turn): me \(h.i("HEALTH") - h.i("DAMAGE")) +armor \(h.i("ARMOR")) atk \(h.i("ATK"))  | foe \(f.i("HEALTH") - f.i("DAMAGE")) atk \(f.i("ATK")) mana \(m.mana ?? -1)")
        print("   mine:  \(m.myBoard.map(d))\n   theirs: \(m.oppBoard.map(d))\n   hand: \(m.myHand.map { "\(m.name($0)) cost \($0.i("COST"))" })")
    }
    let hand = m.myHand.map { "\($0.i("COST"))\u{00A2}\(m.name($0))" }
    decisions.append((m.turn, m.mana ?? -1, hand, adv, m.gamesSeen))
}

for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
    m.feed(String(line))
    if m.step == "BEGIN_MULLIGAN", m.me != nil {
        let a = m.advise()
        if case .idle(let w) = a, w == "Opponent's turn" { mulliganWrongLabel += 1 }
        if case .rec(let r) = a, r.headline != "Mulligan", mulliganAdvices.last != r.headline { mulliganAdvices.append(r.headline) }
    }
    if m.gameOver, let r = m.myPlayer?.tags["PLAYSTATE"] { outcomes[m.gamesSeen] = r }
    // hand tracking: cards entering/leaving
    if m.me != nil {
        let h = Set(m.myHand.map { $0.id })
        if h != prevHand {
            if !h.subtracting(prevHand).isEmpty { sawHandGrow = true }
            if !prevHand.subtracting(h).isEmpty { sawHandShrink = true }
            prevHand = h
            maxHandSeen = max(maxHandSeen, h.count)
        }
    }
    // after any stale-making line, advice must not be a recommendation
    if !m.optionsFresh, m.step != "BEGIN_MULLIGAN", case .rec = m.advise() { staleBad += 1 }
    if !m.optionsFresh { staleChecks += 1 }
    if m.gameStarted, !m.isMyTurn, m.me != nil, m.step != "BEGIN_MULLIGAN" { idleOppTurn += 1; if case .rec = m.advise() { idleOppBad += 1 } }
}
m.finalizeOptions()

print("Replay: \(decisions.count) decision points, me=player \(m.me ?? 0), turns=\(m.turn)")
var recs = 0, withheld = 0, idle = 0
for d in decisions {
    switch d.advice {
    case .rec(let r):
        recs += 1
        print(String(format: "T%-2d mana %-2d  » %@   [%@]", d.turn, d.mana, r.headline, r.detail))
        if verbose { print("      hand: \(d.hand.joined(separator: ", "))") }
    case .withheld(let why): withheld += 1; print(String(format: "T%-2d mana %-2d  – withheld: %@", d.turn, d.mana, why)); if verbose { print("      hand: \(d.hand.joined(separator: ", "))") }
    case .idle(let why): idle += 1; if verbose { print("T\(d.turn) idle: \(why)") }
    }
}
if args.contains("--unsupported") { for (k, v) in unsupportedSeen.sorted(by: { $0.key < $1.key }) { print("UNSUPPORTED \(k) \(v)") } }
if args.contains("--verbose") { for a in mulliganAdvices { print("MULLIGAN: \(a)") } }
print("\n--- checks ---")
check(m.me != nil, "local player identified")
check(m.hero(of: m.me ?? 1) != nil, "local hero identified (\(m.hero(of: m.me ?? 1)?.cardId ?? "none"))")
if m.gameOver { check(true, "match end detected from PLAYSTATE/STATE"); if case .idle = m.advise() { check(true, "advice cleared after match end") } else { check(false, "advice cleared after match end") } }
else { print("  (last game in this log is still in progress: end-of-match checks skipped)") }
check(!decisions.isEmpty, "decision points found")
check(mulliganWrongLabel == 0, "the mulligan is never labelled \"Opponent's turn\"")
check(!mulliganAdvices.isEmpty && mulliganAdvices.allSatisfy { $0.hasPrefix("Mulligan") && !$0.contains("CORE_") && !$0.contains("JAIL_") }, "mulligan advice is given in card names (\(mulliganAdvices.count) hands)")
check(recs > 0, "at least one recommendation produced (\(recs))")
check(sawHandGrow && sawHandShrink, "cards entered and left my hand (max hand \(maxHandSeen))")
check(staleBad == 0, "no recommendation survives an action/state change (\(staleChecks) stale lines checked)")
check(idleOppBad == 0, "no recommendation shown on opponent's turn (\(idleOppTurn) lines checked)")
let myTurnDecisions = decisions.filter { if case .idle = $0.advice { return false }; return true }
check(myTurnDecisions.count == decisions.count, "every options block is on my turn and produces rec/withheld")
let prepareNoted = decisions.filter { if case .rec(let r) = $0.advice { return r.detail.contains("Prepare on") }; return false }.count
let prepareWithheld = decisions.filter { if case .withheld(let w) = $0.advice { return w.contains("Prepare") }; return false }.count
check(prepareWithheld == 0 && (prepareNoted >= 2 || !text.contains("tag=PREPARE")), "Prepare-only moments still get a recommendation, with a note that Prepare wasn't evaluated (\(prepareNoted))")
let leaked = decisions.contains { d in if case .rec(let r) = d.advice { return r.headline.contains("CORE_") || r.headline.contains("JAIL_") }; return false }
check(!leaked, "recommendations use card names, never raw card IDs")

// ---- Tras'tath combo, tested directly on the planner (the replay never has Tras'tath + Demons castable together)
func hc(_ id: Int, _ card: String, _ name: String, _ type: String, _ cost: Int, _ atk: Int, _ hp: Int, demon: Bool = false, rush: Bool = false) -> HC {
    HC(id: id, card: card, name: name, type: type, cost: cost, atk: atk, hp: hp, demon: demon, rush: rush)
}
func firstPlay(_ s: Sim) -> String? {
    let plan = bestPlan(s, legalFirst: { _ in true }, legalAttack: { _, _ in true })
    guard let st = plan.steps.first, case .play(let id, _) = st.act else { return nil }
    return s.hand.first { $0.id == id }?.name
}
let tras = hc(1, "JAIL_721", "Tras'tath", "MINION", 6, 3, 3, rush: true)
var a = Sim(); a.mana = 10; a.hand = [hc(2, "CORE_TTN_843", "Eredar Deceptor", "MINION", 4, 3, 5, demon: true), tras]
check(firstPlay(a) == "Tras'tath", "mana 10, Deceptor + Tras'tath in hand: Tras'tath is played first (got \(firstPlay(a) ?? "nil"))")
var b = Sim(); b.mana = 7; b.hand = [hc(2, "CORE_BT_351", "Battlefiend", "MINION", 1, 1, 2, demon: true), tras]
check(firstPlay(b) == "Tras'tath", "mana 7, Battlefiend + Tras'tath in hand: Tras'tath first (got \(firstPlay(b) ?? "nil"))")
var c = Sim(); c.mana = 8
c.mine = [Unit(id: 50, card: "CORE_TTN_843", name: "Eredar Deceptor", atk: 3, hp: 5, demon: true)]
c.hand = [hc(3, "CORE_BT_035", "Chaos Strike", "SPELL", 2, 0, 0), tras]
check(firstPlay(c) == "Tras'tath", "Deceptor on board: Tras'tath before Chaos Strike's draw summons a Demon (got \(firstPlay(c) ?? "nil"))")
var d = Sim(); d.mana = 8; d.hand = [hc(2, "CORE_BT_351", "Battlefiend", "MINION", 1, 1, 2, demon: true)]
d.mine = [Unit(id: 60, card: "JAIL_721", name: "Tras'tath", atk: 3, hp: 3, ready: true)]
var dd = d; _ = dd.play(2, target: nil)
check(dd.mine.first { $0.card == "JAIL_721" }.map { $0.atk == 4 && $0.hp == 5 } == true, "Tras'tath on board gains a summoned Demon's stats (3/3 -> 4/5)")
var e = Sim(); e.mana = 6; e.hand = [hc(2, "CORE_TTN_843", "Eredar Deceptor", "MINION", 4, 3, 5, demon: true), tras]
check(firstPlay(e) != nil, "mana 6 yields a play")

// ---- a minion summoned this turn is named when it attacks later in the plan (regression: it used to read "with minion")
var g = Sim(); g.mana = 8; g.hand = [hc(5, "CS3_020", "Illidari Inquisitor", "MINION", 8, 8, 8, demon: true, rush: true)]
g.theirs = [Unit(id: 71, card: "X", name: "Lingering Spirit", atk: 3, hp: 3)]
let gp = bestPlan(g, legalFirst: { _ in true }, legalAttack: { _, _ in true })
check(gp.steps.contains { if case .attack(5, _) = $0.act { return true }; return false }, "freshly played Rush minion attacks later in the same plan")

// ---- Concede: only when the opponent's visible board is lethal next turn through my best defence
func enemyBoard(_ atks: [Int], hp: Int = 5, inert: Bool = false) -> [Unit] { atks.enumerated().map { Unit(id: 900 + $0.offset, card: "X", name: "Foe\($0.offset)", atk: $0.element, hp: hp, inert: inert) } }
func verdict(_ s: Sim) -> Survival { search(s, legalFirst: { _ in true }, legalAttack: { _, _ in true }).1 }
var k = Sim(); k.myHP = 10; k.enemyHP = 30; k.theirs = enemyBoard([5, 5, 5])
check(verdict(k).dead, "three 5-attack enemies vs 10 health, empty hand: concede (threat \(verdict(k).threat) vs hp \(verdict(k).hp))")
var k2 = k; k2.myHP = 16
check(!verdict(k2).dead, "same board vs 16 health: not dead, no concede")
var k3 = k; k3.myHP = 11; k3.mine = [Unit(id: 800, card: "X", name: "Wall", atk: 1, hp: 5, taunt: true)]
check(!verdict(k3).dead, "a Taunt soaks their strongest attacker (15 -> 10 damage vs 11 health): no concede")
var k3b = k; k3b.mine = k3.mine
check(verdict(k3b).dead, "same Taunt but only 10 health: the remaining 10 damage is still lethal")
var k4 = k; k4.theirs = enemyBoard([5, 5, 5], inert: true)
check(!verdict(k4).dead, "frozen/dormant enemy minions deal no damage: no concede")
var k5 = k; k5.theirs = enemyBoard([5, 5, 5], hp: 3); k5.mana = 3; k5.hand = [hc(9, "CORE_BT_801", "Eye Beam", "SPELL", 3, 0, 0)]; k5.myHP = 11
check(!verdict(k5).dead, "Eye Beam kills a 3-health attacker and lifesteals 3 (10 damage vs 14 health): no concede")
var k6 = k; k6.enemyHP = 3; k6.mine = [Unit(id: 801, card: "X", name: "Biter", atk: 4, hp: 4, ready: true)]
check(!verdict(k6).dead && verdict(k6).canWin, "I have lethal this turn: never concede")
var k7 = Sim(); k7.myHP = 10; k7.enemyHP = 30; k7.enemyHeroAtk = 4; k7.theirs = enemyBoard([3, 3])
check(verdict(k7).dead, "enemy weapon attack counts toward lethal (3+3+4 vs 10)")
for d in decisions { if case .rec(let r) = d.advice, r.concede, let m = r.detail.match(#"hits for (\d+) and you'd have (-?\d+) health"#) {
    check(Int(m[1])! - Int(m[2])! >= 5, "concede only with a margin of at least 5 (their \(m[1]) vs your \(m[2]) health, turn \(d.turn))") } }
check(!decisions.contains { d in if case .rec(let r) = d.advice, r.concede { return outcomes[d.game] == "WON" }; return false }, "no concede advice in any game you went on to win (outcomes: \(outcomes.sorted { $0.key < $1.key }.map { $0.value }))")

// ---- The Coin, Beaming Sidekick, lenient mode
var coin = Sim(); coin.mana = 2
coin.hand = [hc(20, "GAME_005", "The Coin", "SPELL", 0, 0, 0), hc(21, "X", "Three-drop", "MINION", 3, 3, 3)]
let cp = bestPlan(coin, legalFirst: { _ in true }, legalAttack: { _, _ in true })
check(cp.steps.count >= 2 && { if case .play(20, _) = cp.steps[0].act { return true }; return false }(), "Coin is played first when it lets you afford a 3-drop with 2 mana")
var coin2 = Sim(); coin2.mana = 3
coin2.hand = [hc(20, "GAME_005", "The Coin", "SPELL", 0, 0, 0), hc(21, "X", "Three-drop", "MINION", 3, 3, 3)]
let cp2 = bestPlan(coin2, legalFirst: { _ in true }, legalAttack: { _, _ in true })
check(!cp2.steps.contains { if case .play(20, _) = $0.act { return true }; return false }, "Coin is saved when it would not enable anything extra")
check(Cards.canonical("BE_COIN3") == "GAME_005" && Cards.canonical("GAME_005") == "GAME_005" && Cards.supported("GAME_005", type: "SPELL"), "every Coin art variant is recognised as The Coin")
var sk = Sim(); sk.mana = 1; sk.hand = [hc(30, "CORE_ULD_191", "Beaming Sidekick", "MINION", 1, 1, 2)]
sk.mine = [Unit(id: 40, card: "X", name: "Wall", atk: 2, hp: 2)]
let skp = bestPlan(sk, legalFirst: { _ in true }, legalAttack: { _, _ in true })
check({ if case .play(30, let t)? = skp.steps.first?.act { return t == 40 }; return false }(), "Beaming Sidekick names the friendly minion to buff")

// ---- Effect rules generated from card text (any class)
func plan(_ s: Sim) -> Sim { bestPlan(s, legalFirst: { _ in true }, legalAttack: { _, _ in true }) }
func foe(_ id: Int, _ atk: Int, _ hp: Int, taunt: Bool = false) -> Unit { Unit(id: id, card: "X", name: "Foe\(id)", atk: atk, hp: hp, taunt: taunt) }
var fb = Sim(); fb.mana = 4; fb.enemyHP = 6; fb.hand = [hc(50, "CORE_CS2_029", "Fireball", "SPELL", 4, 0, 0)]
let fbp = plan(fb)
check(fbp.enemyHP <= 0 && { if case .play(50, let t)? = fbp.steps.first?.act { return t == enemyHeroSentinel }; return false }(), "Fireball (6 damage) to the face is found as lethal at 6 health")
var fs = Sim(); fs.mana = 7; fs.theirs = [foe(60, 3, 3), foe(61, 2, 4), foe(62, 4, 5)]; fs.hand = [hc(51, "CORE_CS2_032", "Flamestrike", "SPELL", 7, 0, 0)]
check(plan(fs).theirs.count == 0, "Flamestrike (5 to all enemy minions) clears the board")
var fbl = Sim(); fbl.mana = 2; fbl.powerReady = true; fbl.powerCost = 2; fbl.powerFx = Cards.fx("HERO_08bp"); fbl.theirs = [foe(70, 4, 1)]
let fblp = plan(fbl)
check({ if case .power(let t)? = fblp.steps.first?.act { return t == 70 }; return false }() && fblp.theirs.isEmpty, "Mage Fireblast is aimed at the 1-health minion")
var ss = Sim(); ss.mana = 2; ss.enemyHP = 20; ss.powerReady = true; ss.powerCost = 2; ss.powerFx = Cards.fx("HERO_05bp")
check({ if case .power(let t)? = plan(ss).steps.first?.act { return t == nil }; return false }() && plan(ss).enemyHP == 18, "Hunter Steady Shot hits the enemy hero for 2 with no target to choose")
var lt = Sim(); lt.mana = 2; lt.myHP = 20; lt.powerReady = true; lt.powerCost = 2; lt.powerFx = Cards.fx("HERO_07bp")
check(plan(lt).myHP == 18, "Warlock Life Tap costs 2 life and draws (health 20 -> 18)")
var au = Sim(); au.mana = 2; au.myHP = 10; au.powerReady = true; au.powerCost = 2; au.powerFx = Cards.fx("HERO_01bp")
check(plan(au).myHP == 12, "Warrior Armor Up gains 2 armor")
var wf = Sim(); wf.enemyHP = 6; wf.mine = [Unit(id: 80, card: "X", name: "Windy", atk: 3, hp: 3, ready: true, attacksLeft: 2)]
check(plan(wf).enemyHP <= 0, "Windfury minion attacks twice for lethal (3 + 3 vs 6 health)")
var fr = Sim(); fr.mana = 2; fr.myHP = 5; fr.theirs = [foe(90, 5, 5)]; fr.hand = [hc(52, "CORE_CS2_024", "Frostbolt", "SPELL", 2, 0, 0)]
check(verdict(fr).dead == false && plan(fr).theirs.first?.inert == true, "Frostbolt freezes the minion so it deals no damage next turn")
var ov = Sim(); ov.mana = 1; ov.enemyHP = 30; ov.theirs = [foe(95, 0, 3)]; ov.hand = [hc(53, "CORE_EX1_238", "Lightning Bolt", "SPELL", 1, 0, 0)]
check(plan(ov).overload == 1 && plan(ov).theirs.isEmpty, "Lightning Bolt kills a 3-health minion and records Overload 1")
check(Cards.supported("CORE_CS2_029", type: "SPELL") && Cards.supported("HERO_08bp", type: "HERO_POWER"), "rules generated from card text count as supported")

// ---- Eye Beam targets an enemy minion by name
var f = Sim(); f.mana = 3; f.hand = [hc(9, "CORE_BT_801", "Eye Beam", "SPELL", 3, 0, 0)]
f.theirs = [Unit(id: 70, card: "X", name: "Boar", atk: 2, hp: 3)]
let fp = bestPlan(f, legalFirst: { _ in true }, legalAttack: { _, _ in true })
check({ if case .play(9, let t)? = fp.steps.first?.act { return t == 70 }; return false }(), "Eye Beam is aimed at the 3-health enemy minion")

// ---- Withholding: unsupported card, incomplete state
func advices(_ log: String) -> [Advice] {
    let mm = GameModel(); var out: [Advice] = []
    mm.onOptionsReady = { out.append(mm.advise()) }
    for l in log.split(separator: "\n") { mm.feed(String(l)) }
    mm.finalizeOptions()
    return out
}
let noRulesSpell = cardTable.filter { $0.value.type == "S" && $0.value.fx.isEmpty && $0.key.hasPrefix("CORE_") && !Cards.handled.contains(Cards.key($0.key)) }.keys.sorted().first ?? "CORE_XXX"
Cards.strict = true
let unsupported = advices(text.replacingOccurrences(of: "CORE_BT_035", with: noRulesSpell))   // Chaos Strike -> a spell with no rules
Cards.strict = false
let wUnsup = unsupported.filter { if case .withheld(let w) = $0 { return w.contains("No rules for") }; return false }.count
check(wUnsup > 0, "strict mode: a playable card with no handler withholds the recommendation (\(wUnsup) decision points)")
let lenient = advices(text.replacingOccurrences(of: "CORE_BT_035", with: noRulesSpell))
check(!lenient.contains { if case .withheld(let w) = $0 { return w.contains("No rules") }; return false }, "default mode: an unknown card never blanks the overlay")
check(lenient.contains { if case .rec(let r) = $0 { return r.detail.contains("Not evaluated") }; return false }, "default mode: an unknown spell is flagged as not evaluated, never recommended")
let noReveal = advices(text.split(separator: "\n").map { l -> String in
    guard l.contains("GameState.DebugPrintPower() -"), l.contains("SHOW_ENTITY") else { return String(l) }
    return String(l.split(separator: " ").dropLast().joined(separator: " ")) + " CardID="      // hide the card identity
}.joined(separator: "\n"))
check(!noReveal.contains { if case .rec = $0 { return true }; return false }, "hand cards never revealed: no recommendation is made")
let cut = text.split(separator: "\n").prefix(900).joined(separator: "\n")
check(!advices(cut).contains { if case .rec = $0 { return true }; return false }, "log joined before the first decision: no recommendation")
let notDH = advices(text.replacingOccurrences(of: "HERO_10", with: "HERO_01").replacingOccurrences(of: "tag=CLASS value=DEMONHUNTER", with: "tag=CLASS value=WARRIOR"))
check(notDH.contains { if case .rec = $0 { return true }; return false }, "any hero works: a Warrior-labelled hero still gets recommendations")

// ---- Live follower: chunked writes, session switching, truncation-free tail
let fm = FileManager.default
func mkF(_ r: String) -> LogFollower { let f = LogFollower(root: r); f.playerLogPath = "/nonexistent/Player.log"; f.allowPlayerLog = true; f.clientConfigPaths = []; return f }   // tests never read this machine's real Player.log
let root = NSTemporaryDirectory() + "wc-test-\(getpid())"
try? fm.removeItem(atPath: root); try? fm.createDirectory(atPath: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: root) }
func mk(_ n: String) -> String { let d = root + "/" + n; try? fm.createDirectory(atPath: d, withIntermediateDirectories: true); return d + "/Power.log" }
let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
let old = mk("Hearthstone_2026_11_20_10_00_00")
try? "D 10:00:00 GameState.DebugPrintPower() - CREATE_GAME\n".write(toFile: old, atomically: true, encoding: .utf8)
let live = mk("Hearthstone_2026_11_22_14_05_39")
fm.createFile(atPath: live, contents: nil)
check(LogFollower.currentPowerLog(root: root) == live, "follower picks the newest session's Power.log")
let fol = mkF(root)
var got: [Advice] = []
fol.deliverSynchronously = true
fol.onAdvice = { got.append($0) }
let h = FileHandle(forWritingAtPath: live)!
var written = 0, sawRecLive = false, sawClearAfterRec = false, partialOK = true
// write in odd-sized chunks that split lines mid-way; poll after each chunk like the 100 ms timer would
let blob = Array((lines.joined(separator: "\n") + "\n").utf8)
var pos = 0
while pos < blob.count {
    let n = min(blob.count - pos, 400)
    h.write(Data(blob[pos..<(pos + n)])); pos += n; written += 1
    fol.tick(); fol.tick()          // a human-paced game: the log goes quiet between bursts
    if case .rec? = got.last { sawRecLive = true } else if sawRecLive { sawClearAfterRec = true }
}
for _ in 0..<3 { fol.tick() }
check(sawRecLive, "follower produced a recommendation while tailing the live file")
check(sawClearAfterRec, "follower cleared the recommendation after the action/turn moved on")
if m.gameOver { if case .idle(let why)? = got.last { check(why.hasPrefix("Match over"), "after the match the overlay says: \(why)") } else { check(false, "after the match the overlay is idle (got \(String(describing: got.last)))") } }
let directRecs = Set(decisions.compactMap { d -> String? in if case .rec(let r) = d.advice { return r.headline }; return nil })
let followerRecs = got.compactMap { a -> String? in if case .rec(let r) = a { return r.headline }; return nil }
let covered = directRecs.intersection(Set(followerRecs)).count
check(covered >= directRecs.count - 2, "chunk-split lines reassemble: follower reproduced \(covered)/\(directRecs.count) distinct replay recommendations (\(followerRecs.count) published)")
// a brand-new session folder (new game launch) takes over
let newer = mk("Hearthstone_2026_11_22_16_00_00")
try? "D 16:00:00 GameState.DebugPrintPower() - CREATE_GAME\n".write(toFile: newer, atomically: true, encoding: .utf8)
fol.tick()
check(fol.model.hero(of: 1) == nil && fol.model.ents.count < 5, "follower switches to a newer session folder and drops the old match state")
if case .rec? = got.last { check(false, "no stale recommendation after switching session") } else { check(true, "no stale recommendation after switching session") }

// ---- Hearthstone's 10 MB log cap: the banner is the last line and nothing follows
let root3 = root + "-full"; try? fm.createDirectory(atPath: root3 + "/Hearthstone_2026_11_22_18_00_00", withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: root3) }
let cutMid = lines.prefix(3500).joined(separator: "\n") + "\n=================================\nTruncating log, which has reached the size limit of 10000KB\n=================================\n"
try? cutMid.write(toFile: root3 + "/Hearthstone_2026_11_22_18_00_00/Power.log", atomically: true, encoding: .utf8)
let fol3 = mkF(root3); fol3.deliverSynchronously = true
var got3: [Advice] = []; fol3.onAdvice = { got3.append($0) }
fol3.tick(); fol3.tick()
check({ if case .withheld(let w)? = got3.last { return w.contains("MB cap") && w.lowercased().contains("restart hearthstone") }; return false }(), "a full Hearthstone log is reported, not shown as 'Waiting for the game' [got \(String(describing: got3.last).prefix(150))]")
let nearly = GameModel(); nearly.logSizeBytes = 9_500_000
check(nearly.advise() == .idle("Waiting for a match · log nearly full, restart Hearthstone before your next game"), "warns between games when the log is nearly full")
let bm = GameModel(); bm.feed("Truncating log, which has reached the size limit of 10000KB")
check(bm.logFull && bm.logLimitKB == 10_000 && { if case .withheld(let w) = bm.advise() { return w.contains("10 MB") && !w.contains("500") && w.lowercased().contains("restart hearthstone") }; return false }(), "the full-log message states the real 10 MB cap from Hearthstone's own banner")
let bm2 = GameModel(); bm2.feed("Truncating log, which has reached the size limit of 20000KB")
check(bm2.logLimitKB == 20_000, "a different cap announced by Hearthstone is used as-is")

// ---- Reset log to 0: file emptied, state kept, and a game that keeps writing at its OLD offset is still parsed
let root5 = root + "-reset"; try? fm.createDirectory(atPath: root5 + "/Hearthstone_2026_11_22_20_00_00", withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: root5) }
let lp = root5 + "/Hearthstone_2026_11_22_20_00_00/Power.log"
let firstPart = lines.prefix(4000).joined(separator: "\n") + "\n"
fm.createFile(atPath: lp, contents: Data(firstPart.utf8))
let fol5 = mkF(root5); fol5.deliverSynchronously = true; fol5.tick(); fol5.tick()
let sizeBefore = (try? fm.attributesOfItem(atPath: lp)[.size] as? Int) ?? 0
check(fol5.model.gamesSeen == 1 && sizeBefore > 100_000, "reset test: log loaded (\(sizeBefore) bytes)")
check(fol5.resetLog() == nil && ((try? fm.attributesOfItem(atPath: lp)[.size] as? Int) ?? -1) == 0, "Reset Log empties Power.log to 0 bytes")
check(fol5.model.gamesSeen == 1 && fol5.model.ents.count > 10, "match state survives a reset")
// the game's writer still has its old position: new lines land after a NUL gap
let hw = FileHandle(forWritingAtPath: lp)!; try? hw.seek(toOffset: UInt64(sizeBefore))
hw.write(Data((lines[4000..<4300].joined(separator: "\n") + "\n").utf8)); try? hw.close()
fol5.tick(); fol5.tick()
check(fol5.model.revision > 0 && fol5.model.ents.count > 10, "lines written after the reset (past a NUL gap) are still read")
check(fol5.resetLog() == nil, "reset can be repeated")
let fol6 = mkF(root5 + "-missing"); check(fol6.resetLog() != nil, "reset with no log reports a reason instead of crashing")

// ---- Auto-empty: Power.log goes to 0 bytes after a match, never mid-match, and the next match is still read
let root6 = root + "-auto"; try? fm.createDirectory(atPath: root6 + "/Hearthstone_2026_11_22_21_00_00", withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: root6) }
let ap = root6 + "/Hearthstone_2026_11_22_21_00_00/Power.log"
func fsize(_ p: String) -> Int { (try? fm.attributesOfItem(atPath: p)[.size] as? Int) ?? -1 }
if m.gameOver {
    let midGame = lines.prefix(3000).joined(separator: "\n") + "\n"
    fm.createFile(atPath: ap, contents: Data(midGame.utf8))
    let fa = mkF(root6); fa.deliverSynchronously = true; fa.emptyDelay = 0
    for _ in 0..<5 { fa.tick() }
    check(fsize(ap) > 100_000, "auto-empty never touches the log while a match is in progress")
    try? fm.removeItem(atPath: ap); fm.createFile(atPath: ap, contents: Data((lines.joined(separator: "\n") + "\n").utf8))
    let fb2 = mkF(root6); fb2.deliverSynchronously = true; fb2.emptyDelay = 0
    var gb: [Advice] = []; fb2.onAdvice = { gb.append($0) }
    for _ in 0..<6 { fb2.tick() }
    check(fsize(ap) == 0, "log is emptied to 0 bytes once the match is over")
    check({ if case .idle(let w)? = gb.last { return w.hasPrefix("Match over") && w.contains("log emptied") }; return false }(), "overlay says the log was emptied")
    // Hearthstone appending from the start of the now-empty file
    let hh = FileHandle(forWritingAtPath: ap)!; hh.write(Data((lines.prefix(2000).joined(separator: "\n") + "\n").utf8)); try? hh.close()
    for _ in 0..<3 { fb2.tick() }
    check(fb2.model.gamesSeen >= 1 && !fb2.model.writerKeepsPosition, "a writer that appends from 0 is read normally (no old-offset warning)")
    // a writer that keeps its old offset (NUL gap) is detected and still read
    try? fm.removeItem(atPath: ap); fm.createFile(atPath: ap, contents: Data((lines.joined(separator: "\n") + "\n").utf8))
    let oldSize = fsize(ap)
    let fc = mkF(root6); fc.deliverSynchronously = true; fc.emptyDelay = 0
    for _ in 0..<6 { fc.tick() }
    let h2 = FileHandle(forWritingAtPath: ap)!; try? h2.seek(toOffset: UInt64(oldSize)); h2.write(Data((lines.prefix(2000).joined(separator: "\n") + "\n").utf8)); try? h2.close()
    for _ in 0..<3 { fc.tick() }
    check(fc.model.writerKeepsPosition && fc.model.gamesSeen >= 1, "a writer that keeps its old offset is detected and its new lines are still read")
    // the toggle
    try? fm.removeItem(atPath: ap); fm.createFile(atPath: ap, contents: Data((lines.joined(separator: "\n") + "\n").utf8))
    let fd = mkF(root6); fd.deliverSynchronously = true; fd.emptyDelay = 0; fd.autoEmptyAfterMatch = false
    for _ in 0..<6 { fd.tick() }
    check(fsize(ap) > 100_000, "with 'Empty Power.log after each game' off the log is left alone")
    let st = fd.logStatus
    check(fd.model.gameOver ? st.safe : !st.safe, "log status says 'safe to empty' exactly when the match is over")
    check(st.text.contains("MB"), "log status shows the log size")
}

// ---- A frozen run is remembered even after its log is emptied (regression: it fell back to 'Waiting for a match')
let root7 = root + "-frozen"; try? fm.createDirectory(atPath: root7 + "/Hearthstone_2026_11_22_22_00_00", withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: root7) }
let zp = root7 + "/Hearthstone_2026_11_22_22_00_00/Power.log"
try? (lines.prefix(3000).joined(separator: "\n") + "\nTruncating log, which has reached the size limit of 10000KB\n").write(toFile: zp, atomically: true, encoding: .utf8)
let fz = mkF(root7); fz.deliverSynchronously = true
var seenFrozen: Set<String> = []; fz.onFrozenChange = { seenFrozen = $0 }
var gz: [Advice] = []; fz.onAdvice = { gz.append($0) }
for _ in 0..<3 { fz.tick() }
check(seenFrozen == ["Hearthstone_2026_11_22_22_00_00"], "a log that hit the cap marks its session as frozen")
check(fz.resetLog() != nil && fsize(zp) > 0, "a frozen log is not emptied (it can't help, and it would erase the evidence)")
check(fz.logStatus.warn && fz.logStatus.text.contains("restart"), "a full log says to restart Hearthstone")
try? Data().write(to: URL(fileURLWithPath: zp))          // someone empties it anyway
let fz2 = mkF(root7); fz2.deliverSynchronously = true; fz2.frozenSessions = seenFrozen
var gz2: [Advice] = []; fz2.onAdvice = { gz2.append($0) }
for _ in 0..<3 { fz2.tick() }
check({ if case .withheld(let w)? = gz2.last { return w.lowercased().contains("restart hearthstone") }; return false }(), "after a relaunch, an emptied frozen log still says to restart Hearthstone [got \(String(describing: gz2.last).prefix(150))]")
let fz3 = mkF(root7); fz3.deliverSynchronously = true
var gz3: [Advice] = []; fz3.onAdvice = { gz3.append($0) }
for _ in 0..<3 { fz3.tick() }
check({ if case .idle(let w)? = gz3.last { return w.contains("Power.log is empty") }; return false }(), "an empty log with no known cause hints that Hearthstone may not be writing")

// ---- Player.log fallback: Power.log frozen at the cap, Hearthstone also prints Power lines to Unity's Player.log
let root8 = root + "-player"; try? fm.createDirectory(atPath: root8 + "/Hearthstone_2026_11_22_23_00_00", withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: root8) }
let frozenPower = root8 + "/Hearthstone_2026_11_22_23_00_00/Power.log"
try? (lines.prefix(1500).joined(separator: "\n") + "\nTruncating log, which has reached the size limit of 10000KB\n").write(toFile: frozenPower, atomically: true, encoding: .utf8)
let playerPath = root8 + "/Player.log"
var noisy = ["Mono path[0] = '/x'", "Initialize engine version: 6000"]
var cutEnd = 4600           // end the file right after a complete options block, as at a real decision point
if let st = lines.indices.first(where: { $0 > 2000 && lines[$0].contains("DebugPrintOptions() - id=") }) { var j = st; while j + 1 < lines.count && lines[j + 1].contains("DebugPrintOptions") { j += 1 }; cutEnd = j + 1 }
for l in lines.prefix(cutEnd) { noisy.append(l); if l.contains("BLOCK_START") { noisy.append("UnityEngine.Debug:Log (object)"); noisy.append("") } }
try? (noisy.joined(separator: "\n") + "\n").write(toFile: playerPath, atomically: true, encoding: .utf8)
let playerBefore = fsize(playerPath)
let fpl = mkF(root8); fpl.deliverSynchronously = true; fpl.playerLogPath = playerPath
var gpl: [Advice] = []; fpl.onAdvice = { gpl.append($0) }
for _ in 0..<40 { fpl.tick() }
check(fpl.usingPlayerLog && gpl.contains { if case .rec = $0 { return true }; return false }, "frozen Power.log: advice continues from Unity's Player.log (through Unity noise lines) [using=\(fpl.usingPlayerLog) last=\(String(describing: gpl.last).prefix(120))]")
check(fsize(playerPath) == playerBefore && fpl.resetLog() != nil, "the app never empties or edits Player.log")
let fpl2 = mkF(root8); fpl2.deliverSynchronously = true; fpl2.playerLogPath = root8 + "/missing.log"
for _ in 0..<5 { fpl2.tick() }
check(!fpl2.usingPlayerLog, "no Player.log with Power lines: stays on Power.log and reports the freeze")

// ---- A restart must take over from the previous (frozen) run immediately
let root9 = root + "-restart"; try? fm.createDirectory(atPath: root9 + "/Hearthstone_2026_11_22_10_00_00", withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: root9) }
let oldLog = root9 + "/Hearthstone_2026_11_22_10_00_00/Power.log"
try? (lines.prefix(200).joined(separator: "\n") + "\nTruncating log, which has reached the size limit of 10000KB\n").write(toFile: oldLog, atomically: true, encoding: .utf8)
try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: oldLog)
try? fm.createDirectory(atPath: root9 + "/Hearthstone_2026_11_22_11_00_00", withIntermediateDirectories: true)   // restarted: no Power.log yet
check(LogFollower.currentPowerLog(root: root9) == nil, "after a Hearthstone restart the old run's log is not followed")
let fr9 = mkF(root9); fr9.deliverSynchronously = true; var g9: [Advice] = []; fr9.onAdvice = { g9.append($0) }
fr9.frozenSessions = ["Hearthstone_2026_11_22_10_00_00"]
for _ in 0..<3 { fr9.tick() }
check({ if case .idle(let w)? = g9.last { return w.contains("New Hearthstone session") }; return false }(), "a new session says it is waiting for its first match, not 'log stopped'")
try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: oldLog)
check(LogFollower.currentPowerLog(root: root9) == oldLog, "a stray newer folder does not hide a log that is still being written")
let fr10 = mkF(root9); fr10.deliverSynchronously = true; fr10.isGameRunning = { false }; var g10: [Advice] = []; fr10.onAdvice = { g10.append($0) }
fr10.tick()
check({ if case .idle(let w)? = g10.last { return w.contains("isn't running") }; return false }(), "overlay says so when Hearthstone isn't running")

// ---- a long session: 6 games in the file, joined fresh; only the last game is parsed, quickly
let root4 = root + "-long"; try? fm.createDirectory(atPath: root4 + "/Hearthstone_2026_11_22_19_00_00", withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: root4) }
try? (Array(repeating: lines.joined(separator: "\n"), count: 6).joined(separator: "\n") + "\n").write(toFile: root4 + "/Hearthstone_2026_11_22_19_00_00/Power.log", atomically: true, encoding: .utf8)
let t0 = Date(); let fol4 = mkF(root4); fol4.deliverSynchronously = true; fol4.tick(); fol4.tick()
check(fol4.model.gamesSeen == 1, "joining a 6-game log parses only the latest game (\(fol4.model.gamesSeen)) in \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")

// ---- joining mid-session: older game + current game in one file; only the current game is replayed
let root2 = root + "-join"; try? fm.createDirectory(atPath: root2 + "/Hearthstone_2026_11_22_17_00_00", withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: root2) }
let twoGames = (lines + lines).joined(separator: "\n") + "\n"
try? twoGames.write(toFile: root2 + "/Hearthstone_2026_11_22_17_00_00/Power.log", atomically: true, encoding: .utf8)
let fol2 = mkF(root2); fol2.deliverSynchronously = true
var got2: [Advice] = []; fol2.onAdvice = { got2.append($0) }
fol2.tick(); fol2.tick()
check(fol2.model.gamesSeen == 1, "joining late replays only the most recent game (games parsed: \(fol2.model.gamesSeen))")
if m.gameOver { check({ if case .idle(let w)? = got2.last { return w.hasPrefix("Match over") }; return false }(), "late join into a finished match shows no advice") }

// ---- Sanity: no pointless plays (user report: "heal while at full health", "destroy all minions with no enemy minions")
let heal = hc(10, "AT_055", "Flash Heal", "SPELL", 1, 0, 0)
var h1 = Sim(); h1.mana = 5; h1.hand = [heal]; h1.myHP = 30; h1.myMaxHP = 30
check(firstPlay(h1) == nil, "a heal is not recommended at full health")
var h2 = Sim(); h2.mana = 5; h2.hand = [heal]; h2.myHP = 15; h2.myMaxHP = 30
check(firstPlay(h2) == "Flash Heal", "a heal is recommended when the hero is hurt")
let wipe = hc(11, "EX1_312", "Twisting Nether", "SPELL", 8, 0, 0)
var w1 = Sim(); w1.mana = 10; w1.hand = [wipe]; w1.mine = [Unit(id: 50, card: "X", name: "Mine", atk: 3, hp: 3, ready: true)]
check(firstPlay(w1) == nil, "destroy-all is not recommended when the enemy has no minions")
var w2 = Sim(); w2.mana = 10; w2.hand = [wipe]
w2.theirs = [Unit(id: 60, card: "Y", name: "Big", atk: 6, hp: 6), Unit(id: 61, card: "Y", name: "Big2", atk: 5, hp: 5), Unit(id: 62, card: "Y", name: "Big3", atk: 4, hp: 4)]
check(firstPlay(w2) == "Twisting Nether", "destroy-all is recommended against a big enemy board and an empty own board")
var w3 = Sim(); w3.mana = 10; w3.hand = [wipe]
w3.mine = [Unit(id: 50, card: "X", name: "Mine", atk: 6, hp: 6, ready: true), Unit(id: 51, card: "X", name: "Mine2", atk: 5, hp: 5, ready: true)]
w3.theirs = [Unit(id: 60, card: "Y", name: "Small", atk: 1, hp: 1)]
check(firstPlay(w3) == nil, "destroy-all is not recommended when it kills far more of my own board")
let mystery = hc(12, "NOT_A_REAL_CARD", "Mystery Spell", "SPELL", 3, 0, 0)
var u1 = Sim(); u1.mana = 5; u1.hand = [mystery]; u1.theirs = [Unit(id: 60, card: "Y", name: "Big", atk: 6, hp: 6)]
var mys = mystery; mys.generic = true; u1.hand = [mys]
check(firstPlay(u1) == nil, "a spell with unknown effects is never recommended")

// ---- Game results (Win / Loss / Draw) saved per game
ResultStore.path = NSTemporaryDirectory() + "wc-results-\(getpid())/games.jsonl"
defer { try? fm.removeItem(atPath: (ResultStore.path as NSString).deletingLastPathComponent) }
let gi1 = GameInfo(key: "S#1", over: true, logged: "Win", hero: "Illidan", opponent: "Rexxar", turns: 9)
check(ResultStore.result(forKey: "S#1") == nil, "an unscored game has no saved result")
check(ResultStore.save(gi1, field: "result", value: "Win", version: "t"), "a result can be saved")
check(ResultStore.result(forKey: "S#1") == "Win", "the saved result is read back")
ResultStore.save(gi1, field: "followed", value: "Most", version: "t")
ResultStore.save(gi1, field: "helped", value: "Yes", version: "t")
let sv = ResultStore.fields(forKey: "S#1")
check(sv["result"] == "Win" && sv["followed"] == "Most" && sv["helped"] == "Yes", "result, 'followed the app' and 'app helped' are all kept for one game")
ResultStore.save(gi1, field: "result", value: "Loss", version: "t")
check(ResultStore.result(forKey: "S#1") == "Loss" && ResultStore.fields(forKey: "S#1")["followed"] == "Most" && ResultStore.tally().all["Loss"] == 1 && ResultStore.tally().all["Win"] == nil, "changing a result replaces it (never counted twice) and keeps the other ratings")
ResultStore.save(GameInfo(key: "S#2", over: true, oppCards: ["EX1_506"]), field: "result", value: "Draw", version: "t")
ResultStore.save(GameInfo(key: "S#3", over: true, oppCards: ["EX1_506", "EX1_506", "GAME_005"]), field: "result", value: "Win", version: "t")
let tl = ResultStore.tally()
check(ResultStore.text(tl.today) == "1W 1L 1D" && ResultStore.text(tl.all) == "1W 1L 1D", "today and all-time tallies add up (\(ResultStore.text(tl.all)))")
ResultStore.save(GameInfo(key: "S#3", over: true, hero: "Thrall"), field: "followed", value: "None", version: "t")
ResultStore.save(GameInfo(key: "S#2", over: true), field: "followed", value: "All", version: "t")
let st = ResultStore.stats()
check(st.n == 3 && st.w == 1 && st.l == 1 && st.d == 1, "stats count wins, losses and draws")
check(st.fN == 3 && st.fGood == 2 && st.nF == 2 && st.wF == 0 && st.nN == 1 && st.wN == 1, "stats split results by whether I followed the app (\(st.wF)/\(st.nF) vs \(st.wN)/\(st.nN))")
check(ResultStore.summary(st).contains("Win rate 33%") && ResultStore.summary(st).contains("not 100%"), "the overlay summary shows percentages and the followed-vs-not comparison")
let oc = ResultStore.oppCardStats()
check(oc.first?.card == "EX1_506" && oc.first?.seen == 2 && oc.first?.myWins == 1 && oc.count == 2, "opponent cards are counted once per game with my win count (\(oc))")
check(ResultStore.summary(ResultStore.Stats()) == "", "no games means no summary line")
let fg = mkF(root); fg.deliverSynchronously = true
check(fg.gameInfo.key.isEmpty && !fg.gameInfo.over, "no game in progress offers no scoring")

// ---- X posting: signing, key loading and the post text (nothing is sent)
let ex = XCredentials(consumerKey: "xvz1evFS4wEEPTGEFPHBog", consumerSecret: "kAcSOqF21Fu85e7zjz7ZN2U4ZRhfV3WpwPAoE3Z7kBw",
                      accessToken: "370773112-GmHxMAgYyLbNEtIKZeRNFsMKPR9EyMZeS9weJAEb", accessTokenSecret: "LswwdoUaIvS8ltyTt5jkRh4J50vUPVVHtR2YPi5kE")
let exSig = XPoster.signature(method: "POST", baseURL: "https://api.twitter.com/1.1/statuses/update.json", params: [
    ("status", "Hello Ladies + Gentlemen, a signed OAuth request!"), ("include_entities", "true"),
    ("oauth_consumer_key", ex.consumerKey), ("oauth_nonce", "kYjzVBB8Y0ZFabxSWbWovY3uYSQ2pTgmZeNu2VS4cg"),
    ("oauth_signature_method", "HMAC-SHA1"), ("oauth_timestamp", "1318622958"), ("oauth_token", ex.accessToken), ("oauth_version", "1.0")], cred: ex)
check(exSig == "hCtSmYh+iHYCEqBWrE7C7hYmtUk=", "OAuth 1.0a signing matches X's published example (\(exSig))")
let envp = NSTemporaryDirectory() + "wc-env-\(getpid())"
try? "# keys\nexport X_CONSUMER_KEY=ck1\nexport X_CONSUMER_SECRET=\"cs 2\"\nX_ACCESS_TOKEN='at3'\nexport X_ACCESS_TOKEN_SECRET=ats4 # note\nOTHER=zzz\n".write(toFile: envp, atomically: true, encoding: .utf8)
defer { try? fm.removeItem(atPath: envp) }
let lc = XPoster.loadCredentials(path: envp)
check(lc?.consumerKey == "ck1" && lc?.consumerSecret == "cs 2" && lc?.accessToken == "at3" && lc?.accessTokenSecret == "ats4", "X keys are read from an env file (export, quotes, comments)")
try? "export X_CONSUMER_KEY=ck1\n".write(toFile: envp, atomically: true, encoding: .utf8)
check(XPoster.loadCredentials(path: envp) == nil && XPoster.loadCredentials(path: "/nonexistent/.env") == nil, "missing X keys are reported, not guessed")
let postText = XPoster.compose(info: GameInfo(key: "k", over: true, hero: "Thrall", opponent: "Rexxar", turns: 9), saved: ["result": "Win", "followed": "Most", "helped": "Yes"], stats: ResultStore.stats())
check(postText.contains("Win as Thrall vs Rexxar") && postText.contains("I followed the app: Most") && postText.contains("App helped: Yes") && postText.count <= 280, "the post text carries the result and the survey answers (\(postText.count) chars)")
check(postText.hasSuffix(XPoster.repoURL), "a win post ends with the GitHub link")
let lossText = XPoster.compose(info: GameInfo(), saved: ["result": "Loss"], stats: ResultStore.Stats())
let longWin = XPoster.compose(info: GameInfo(key: "k", over: true, hero: String(repeating: "H", count: 300)), saved: ["result": "Win"], stats: ResultStore.Stats())
check(!lossText.contains("github") && !XPoster.compose(info: GameInfo(), saved: ["result": "Draw"], stats: ResultStore.Stats()).contains("github"), "losses and draws carry no GitHub link")
check(longWin.hasSuffix(XPoster.repoURL) && longWin.count - XPoster.repoURL.count + 23 <= 280, "a long win post is trimmed so the link survives and the post fits X's limit")
check(XPoster.compose(info: GameInfo(), saved: ["result": "Loss"], stats: ResultStore.Stats()).contains("not rated"), "unrated survey answers are shown as 'not rated'")

// ---- Rating works even when the log is full / frozen (it must not depend on the log)
let rootRate = root + "-rate"; try? fm.createDirectory(atPath: rootRate + "/Hearthstone_2026_11_25_23_00_00", withIntermediateDirectories: true)
defer { try? fm.removeItem(atPath: rootRate) }
let rp = rootRate + "/Hearthstone_2026_11_25_23_00_00/Power.log"
try? (lines.prefix(3000).joined(separator: "\n") + "\nTruncating log, which has reached the size limit of 10000KB\n").write(toFile: rp, atomically: true, encoding: .utf8)
let fr1 = mkF(rootRate); fr1.deliverSynchronously = true
for _ in 0..<3 { fr1.tick() }
check(fr1.gameInfo.frozen && !fr1.gameInfo.key.isEmpty, "a full log still gives a game to rate (key \(fr1.gameInfo.key))")
try? Data().write(to: URL(fileURLWithPath: rp))                    // the app is relaunched after the log froze: nothing readable
let fr2 = mkF(rootRate); fr2.deliverSynchronously = true; fr2.frozenSessions = ["Hearthstone_2026_11_25_23_00_00"]
for _ in 0..<3 { fr2.tick() }
check(fr2.gameInfo.frozen && fr2.gameInfo.key.hasSuffix("#?"), "after a restart in a frozen run a game can still be rated")
let fr3 = mkF(rootRate + "-none"); fr3.deliverSynchronously = true; fr3.tick()
check(fr3.gameInfo.key.isEmpty, "with no session at all there is nothing to rate")
print("\n\(checks - failures.count)/\(checks) checks passed; recs=\(recs) withheld=\(withheld) idle=\(idle)")
exit(failures.isEmpty ? 0 : 1)
