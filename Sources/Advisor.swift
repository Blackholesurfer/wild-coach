import Foundation

// MARK: - Public result

struct Recommendation: Equatable { var headline: String; var detail: String; var concede = false; var risk = false }

enum Advice: Equatable {
    case idle(String)          // nothing to advise right now (opponent's turn, no match, waiting for the game)
    case withheld(String)      // my turn, but state incomplete or a card is unsupported
    case rec(Recommendation)
}

// MARK: - Simulation model

enum Act: Equatable { case play(Int, Int?), power(Int?), attack(Int, Int) }
let enemyHeroSentinel = -1, myHeroSentinel = -2

struct Unit {
    var id: Int, card: String, name: String
    var atk: Int, hp: Int
    var taunt = false, divine = false, lifesteal = false, poison = false, stealth = false
    var ready = false, rushOnly = false, demon = false, illusory = false
    var inert = false        // frozen / dormant / can't attack: contributes no damage next turn
    var spellPower = 0
    var attacksLeft = 1      // 2 for Windfury
    var key: String { Cards.key(card) }
}

struct HC {
    var id: Int, card: String, name: String, type: String
    var cost: Int, atk: Int, hp: Int
    var demon: Bool
    var taunt = false, charge = false, rush = false, divine = false, lifesteal = false, stealth = false, poison = false
    var label = ""          // where the card sits in the hand, e.g. "4th card from left"
    var windfury = false
    var generic = false      // no rules for this card: valued by its stats and keywords only
    var effectful = false    // its text has a battlecry / deathrattle / trigger that is not modelled
    var key: String { Cards.key(card) }
}

struct Step { var act: Act; var text: String }

struct Sim {
    var mana = 0
    var hand: [HC] = []
    var mine: [Unit] = [], theirs: [Unit] = []
    var myHP = 30, enemyHP = 30
    var heroAtk = 0, heroReady = false, heroLifesteal = false, weaponDur = 0
    var enemyHeroAtk = 0
    var powerReady = false, powerCost = 1
    var powerFx: [Fx] = []
    var myMaxHP = 30, weaponAtk = 0, overload = 0
    var demonDiscount = 0, demonFree = false
    var extra = 0.0
    var steps: [Step] = []
    var nextId = 1_000_000

    // MARK: costs & drawing

    var spellPower: Int { mine.reduce(0) { $0 + $1.spellPower } }

    func outcast(_ idx: Int) -> Bool { idx == 0 || idx == hand.count - 1 }

    func cost(of c: HC, idx: Int) -> Int {
        var base = c.cost
        if c.key == "BT_801" { base = outcast(idx) ? 1 : 3 }     // Eye Beam: Outcast: costs (1)
        if c.demon && c.type == "MINION" { base = demonFree ? 0 : max(0, base - demonDiscount) }
        return base
    }

    mutating func draw(_ n: Int) {
        for _ in 0..<n {
            extra += 2.0                                           // an unknown card is worth about two mana
            if mine.contains(where: { $0.key == "TTN_843" }) {     // Eredar Deceptor: summon a 1/1 Demon with Rush
                nextId += 1
                summon(Unit(id: nextId, card: "TTN_843t", name: "1/1 Demon", atk: 1, hp: 1, ready: true, rushOnly: true, demon: true))
            }
        }
    }

    mutating func summon(_ u: Unit) {
        guard mine.count < 7 else { return }
        mine.append(u)
        if u.demon {                                               // Tras'tath: after you summon a Demon, gain its stats
            for i in mine.indices where mine[i].key == "JAIL_721" && mine[i].id != u.id { mine[i].atk += u.atk; mine[i].hp += u.hp }
        }
    }

    /// Deals damage to a minion by id; returns true if damage actually landed (a divine shield absorbs it).
    mutating func damage(_ id: Int, _ amt: Int) -> Bool {
        if let i = theirs.firstIndex(where: { $0.id == id }) {
            if theirs[i].divine { theirs[i].divine = false; return false }
            theirs[i].hp -= amt
            if theirs[i].hp <= 0 { theirs.remove(at: i) }
            return true
        }
        if let i = mine.firstIndex(where: { $0.id == id }) {
            if mine[i].divine { mine[i].divine = false; return false }
            mine[i].hp -= amt
            if mine[i].hp <= 0 { mine.remove(at: i) }
            return true
        }
        return false
    }

    // MARK: playing a card

    mutating func play(_ hid: Int, target: Int?) -> Bool {
        guard let idx = hand.firstIndex(where: { $0.id == hid }) else { return false }
        let c = hand[idx]
        let cst = cost(of: c, idx: idx)
        guard cst <= mana else { return false }
        let oc = outcast(idx)
        hand.remove(at: idx)
        mana -= cst
        switch c.type {
        case "MINION":
            guard mine.count < 7 else { return false }
            if c.demon { demonDiscount = 0; demonFree = false }
            let u = Unit(id: c.id, card: c.card, name: c.name, atk: c.atk, hp: c.hp, taunt: c.taunt, divine: c.divine,
                         lifesteal: c.lifesteal, poison: c.poison, stealth: c.stealth,
                         ready: c.charge || c.rush, rushOnly: c.rush && !c.charge, demon: c.demon)
            var u2 = u; u2.attacksLeft = c.windfury ? 2 : 1
            summon(u2)
            battlecry(c, oc, target)
        case "SPELL": return spell(c, target, oc)
        case "WEAPON":
            heroAtk += c.atk - weaponAtk; weaponAtk = c.atk; weaponDur = c.hp; heroLifesteal = c.lifesteal   // replaces any current weapon
        default: return false
        }
        return true
    }

    private mutating func battlecry(_ c: HC, _ oc: Bool, _ target: Int?) {
        switch c.key {
        case "ULD_191":                                            // Beaming Sidekick: give a friendly minion +2 Health
            if let t = target, let i = mine.firstIndex(where: { $0.id == t }) { mine[i].hp += 2 }
        case "JAIL_007": extra += 2                                // Sewer Imp: Deathrattle: 2 damage to all enemies
        case "EDR_891": extra += 1.5                               // Ravenous Felhunter: Deathrattle: resurrect a small Deathrattle minion
        case "EX1_506":                                            // Murloc Tidehunter: summon a 1/1 Murloc Scout
            nextId += 1
            summon(Unit(id: nextId, card: "EX1_506t", name: "Murloc Scout", atk: 1, hp: 1))
        case "SW_068": extra += 1                                  // Mo'arg Forgefiend: Deathrattle: gain 8 Armor
        case "EX1_110": extra += 3                                 // Cairne Bloodhoof: Deathrattle: summon a 5/5 Baine
        case "BT_416": demonDiscount += 2                          // Raging Felscreamer
        case "CATA_001": demonFree = true                          // Tichondrius
        case "BT_321": extra += 2.2                                // Netherwalker: Discover a Demon
        case "BT_480": if oc { draw(1) }                           // Crimson Sigil Runner: Outcast: draw
        case "EDR_780":                                            // Bloodthistle Illusionist: summon a copy; one is an illusion
            nextId += 1
            var copy = Unit(id: nextId, card: c.card, name: c.name, atk: c.atk, hp: c.hp, demon: true)
            copy.illusory = true
            summon(copy)
        case "BT_493": extra += 3                                  // Priestess of Fury: 6 damage split at end of turn
        case "TTN_866": extra += 1                                 // Mythical Terror: forces enemy attacks into a lifesteal body
        default:
            let fx = Cards.fx(c.card)
            if !fx.isEmpty { applyFx(fx, target: target, lifesteal: false); if c.effectful { extra += 0.4 } }
            else if c.generic && c.effectful { extra += 0.8 }      // unmodelled battlecry/deathrattle: small credit
        }
    }

    private mutating func spell(_ c: HC, _ target: Int?, _ oc: Bool) -> Bool {
        switch c.key {
        case "BT_035":                                             // Chaos Strike
            heroAtk += 2; draw(1)
        case "BT_491": draw(oc ? 2 : 1)                            // Spectral Sight
        case "YOP_001": extra += 2.2                               // Illidari Studies: Discover an Outcast card
        case "GAME_005": mana += 1                                 // The Coin
        case "CATA_528": extra += 5                                // Sigil of the Seas: a 3/3 Taunt Naga next turn
        case "BT_801":                                             // Eye Beam: Lifesteal, 3 damage to a minion
            guard let t = target else { return false }
            if damage(t, 3) { myHP = min(40, myHP + 3) }
        default:
            let fx = Cards.fx(c.card)
            if !fx.isEmpty { applyFx(fx, target: target, lifesteal: c.lifesteal); return true }
            return false                                           // unknown spell: its effect isn't modelled, so it is never recommended (it is listed as "not evaluated")
        }
        return true
    }

    // MARK: effect rules generated from card text (see tools/gen_cards.py)

    /// Candidate targets for the first effect that needs a chosen target; nil when the effect needs none.
    func chosenTargets(_ fx: [Fx]) -> [Int]? {
        for f in fx {
            switch (f.kind, f.tgt) {
            case ("D", let t), ("d", let t):
                switch t {
                case "c", "e": return theirs.filter { !$0.stealth }.map { $0.id } + [enemyHeroSentinel]
                case "m", "em": return theirs.filter { !$0.stealth }.map { $0.id }
                default: continue
                }
            case ("R", let t):
                if t == "c" || t == "mh" || t == "fc" { return [myHeroSentinel] }
            case ("B", let t):
                if t == "fm" || t == "m" { return mine.map { $0.id } }
            case ("K", "a"), ("K", "ah"): continue                    // board wipes take no target
            case ("Z", _), ("K", _): return theirs.filter { !$0.stealth }.map { $0.id }
            default: continue
            }
        }
        return nil
    }

    private mutating func hurt(_ id: Int, _ dmg: Int, lifesteal: Bool) {
        var landed = false
        if id == enemyHeroSentinel { enemyHP -= dmg; landed = true }
        else if id == myHeroSentinel { myHP -= dmg }
        else { landed = damage(id, dmg) }
        if lifesteal && landed { myHP = min(myMaxHP, myHP + dmg) }
    }

    mutating func applyFx(_ fxs: [Fx], target: Int?, lifesteal: Bool) {
        var last: Int?
        for f in fxs {
            switch f.kind {
            case "D", "d":
                let dmg = f.n + (f.kind == "D" ? spellPower : 0)
                switch f.tgt {
                case "eh": hurt(enemyHeroSentinel, dmg, lifesteal: lifesteal)
                case "ah": for id in theirs.map({ $0.id }) { hurt(id, dmg, lifesteal: lifesteal) }
                case "am": for id in (theirs + mine).map({ $0.id }) { hurt(id, dmg, lifesteal: lifesteal) }
                case "ae": for id in theirs.map({ $0.id }) { hurt(id, dmg, lifesteal: lifesteal) }; hurt(enemyHeroSentinel, dmg, lifesteal: lifesteal)
                case "ac": for id in (theirs + mine).map({ $0.id }) { hurt(id, dmg, lifesteal: lifesteal) }; hurt(enemyHeroSentinel, dmg, lifesteal: lifesteal); hurt(myHeroSentinel, dmg, lifesteal: false)
                default: if let t = target { hurt(t, dmg, lifesteal: lifesteal); last = t }
                }
            case "F": if let t = last, let i = theirs.firstIndex(where: { $0.id == t }) { theirs[i].inert = true }
            case "Z": if let t = target, let i = theirs.firstIndex(where: { $0.id == t }) { theirs[i].inert = true }
            case "K":
                if f.tgt == "a" { theirs.removeAll(); mine.removeAll() }             // Destroy all minions: mine die too
                else if f.tgt == "ah" { theirs.removeAll() }
                else if let t = target, let i = theirs.firstIndex(where: { $0.id == t }) { theirs.remove(at: i) }   // Destroy ignores Divine Shield
            case "R": myHP = min(myMaxHP, myHP + f.n)
            case "C": draw(f.n)
            case "X": myHP -= f.n
            case "A": myHP += f.n; myMaxHP += f.n
            case "H": heroAtk += f.n
            case "M": mana += f.n
            case "O": overload += f.n
            case "V": extra += 2.2
            case "W":
                heroAtk += f.n - weaponAtk; weaponAtk = f.n; weaponDur = f.n2; heroLifesteal = false
            case "S":
                for _ in 0..<f.n where mine.count < 7 {
                    nextId += 1
                    var u = Unit(id: nextId, card: "TOKEN", name: "\(f.n2)/\(f.n3) token", atk: f.n2, hp: f.n3)
                    u.taunt = f.taunt
                    summon(u)
                }
            case "B":
                if f.tgt == "af" { for i in mine.indices { mine[i].atk += f.n; mine[i].hp += f.n2 } }
                else if let t = target, let i = mine.firstIndex(where: { $0.id == t }) { mine[i].atk += f.n; mine[i].hp += f.n2 }
            default: break
            }
        }
    }

    mutating func usePower(target: Int? = nil) -> Bool {
        guard powerReady, powerCost <= mana else { return false }
        mana -= powerCost; powerReady = false
        if powerFx.isEmpty { extra += Double(powerCost) * 0.6 }        // hero power with no rules: marginal credit
        else { applyFx(powerFx, target: target, lifesteal: false) }
        return true
    }

    // MARK: attacking

    var kayn: Bool { mine.contains { $0.key == "BT_187" } }

    func legalDefenders(rushOnly: Bool) -> [Int] {
        let visible = theirs.filter { !$0.stealth }
        let taunts = visible.filter { $0.taunt }
        if !taunts.isEmpty && !kayn { return taunts.map { $0.id } }
        return visible.map { $0.id } + (rushOnly ? [] : [enemyHeroSentinel])
    }

    mutating func attack(_ att: Int, _ def: Int) {
        let isHero = att == myHeroSentinel
        var aAtk = 0, aLife = false, aPoison = false
        if isHero { aAtk = heroAtk; aLife = heroLifesteal; heroReady = false; if weaponDur > 0 { weaponDur -= 1 } }
        else if let i = mine.firstIndex(where: { $0.id == att }) {
            aAtk = mine[i].atk; aLife = mine[i].lifesteal; aPoison = mine[i].poison
            mine[i].attacksLeft -= 1; mine[i].ready = mine[i].attacksLeft > 0
        } else { return }
        var dealt = 0
        var counter = 0
        if def == enemyHeroSentinel { enemyHP -= aAtk; dealt = aAtk }
        else if let j = theirs.firstIndex(where: { $0.id == def }) {
            counter = theirs[j].atk
            if theirs[j].divine { theirs[j].divine = false } else {
                dealt = aAtk; theirs[j].hp -= aPoison ? 99 : aAtk
            }
            if theirs[j].hp <= 0 { theirs.remove(at: j) }
        }
        if aLife && dealt > 0 { myHP = min(40, myHP + dealt) }
        if counter > 0 {
            if isHero { myHP -= counter }
            else if let i = mine.firstIndex(where: { $0.id == att }) {
                if mine[i].divine { mine[i].divine = false } else { mine[i].hp -= counter; if mine[i].hp <= 0 { mine.remove(at: i) } }
            }
        }
        if isHero {                                                // "After your hero attacks" triggers
            for i in mine.indices {
                switch mine[i].key {
                case "BT_351": mine[i].atk += 1                    // Battlefiend
                case "GIL_534": mine[i].atk += 1; mine[i].hp += 1  // Hench-Clan Thug
                default: break
                }
            }
            if let k = mine.firstIndex(where: { $0.key == "CS3_020" && $0.ready }) {   // Illidari Inquisitor attacks the same target
                let id = mine[k].id
                if def == enemyHeroSentinel || theirs.contains(where: { $0.id == def }) { attack(id, def) }
            }
        }
    }

    /// What a play visibly changed. Two states with equal effectSig differ only in mana/hand, i.e. the card did nothing.
    var effectSig: String {
        var h = "\(myHP)|\(enemyHP)|\(heroAtk)|\(weaponDur)|\(overload)|\(String(format: "%.2f", extra))|"
        h += mine.map { "\($0.id):\($0.atk)/\($0.hp)\($0.divine)\($0.taunt)" }.joined(separator: ",") + "|"
        h += theirs.map { "\($0.id):\($0.atk)/\($0.hp)\($0.divine)\($0.inert)" }.joined(separator: ",")
        return h
    }

    var signature: String {
        var h = "\(mana)|\(demonDiscount)\(demonFree)|\(heroAtk)\(heroReady)\(powerReady)|\(myHP)|\(enemyHP)|"
        h += hand.map { "\($0.id)" }.joined(separator: ",") + "|"
        h += mine.map { "\($0.card):\($0.atk)/\($0.hp)\($0.divine)\($0.ready)\($0.attacksLeft)\($0.inert)" }.joined(separator: ",") + "|"
        h += theirs.map { "\($0.inert)" }.joined() + "\(overload)|"
        h += theirs.map { "\($0.id):\($0.atk)/\($0.hp)" }.joined(separator: ",")
        return h
    }
}

/// One effect rule, e.g. "D6c" = 6 spell damage to a chosen character. Generated from card text by tools/gen_cards.py.
struct Fx {
    var kind: Character, n = 0, n2 = 0, n3 = 0, tgt = "", taunt = false
    static func parse(_ s: String) -> [Fx] {
        s.split(separator: ";").compactMap { tok in
            guard let k = tok.first else { return nil }
            let rest = Array(tok.dropFirst())
            var i = 0
            func int() -> Int { var v = 0, any = false; while i < rest.count, let d = rest[i].wholeNumberValue { v = v * 10 + d; i += 1; any = true }; return any ? v : 0 }
            func letters() -> String { var o = ""; while i < rest.count, rest[i].isLetter { o.append(rest[i]); i += 1 }; return o }
            var f = Fx(kind: k)
            switch k {
            case "D", "d", "R": f.n = int(); f.tgt = letters()
            case "C", "X", "A", "H", "M", "O": f.n = int()
            case "W": f.n = int(); i += 1; f.n2 = int()
            case "S": f.n = int(); i += 1; f.n2 = int(); i += 1; f.n3 = int(); f.taunt = letters().contains("t")
            case "B": f.n = int(); i += 1; f.n2 = int(); f.tgt = letters()
            case "Z", "K": f.tgt = letters()
            case "F", "V": break
            default: return nil
            }
            return f
        }
    }
}

// MARK: - Card knowledge

enum Cards {
    /// The original and CORE printings share handlers only where the generated table shows identical stats.
    static func key(_ id: String) -> String { id.hasPrefix("CORE_") ? String(id.dropFirst(5)) : id }

    /// Cards whose full effect is modelled in `Sim`.
    static let handled: Set<String> = [
        "BT_035", "BT_491", "BT_801", "YOP_001", "BT_921",          // Chaos Strike, Spectral Sight, Eye Beam, Illidari Studies, Aldrachi Warblades
        "BT_321", "BT_416", "CATA_001", "BT_480", "TTN_843",        // Netherwalker, Felscreamer, Tichondrius, Crimson Sigil Runner, Eredar Deceptor
        "BT_351", "BT_187", "WC_701", "BT_510", "BT_493", "TTN_866", "CS3_020",
        "JAIL_721", "GIL_534", "EDR_780",                           // Tras'tath, Hench-Clan Thug, Bloodthistle Illusionist
        "SW_068", "EDR_892", "ULD_191", "CATA_528", "EX1_110",
        "JAIL_007", "EX1_506", "EDR_891",                           // Sewer Imp, Murloc Tidehunter, Ravenous Felhunter                // Mo'arg Forgefiend, Ferocious Felbat, Beaming Sidekick, Sigil of the Seas
        "GAME_005",                                                 // The Coin (about 60 art variants share one effect)
    ]
    /// When true any playable card without rules makes the overlay withhold; when false (default) it is valued generically.
    static var strict = false
    static func canonical(_ id: String) -> String { cardTable[id]?.name == "The Coin" ? "GAME_005" : id }
    private static var fxCache: [String: [Fx]] = [:]
    static func fx(_ id: String) -> [Fx] {
        if let c = fxCache[id] { return c }
        let v = Fx.parse(cardTable[id]?.fx ?? "")
        fxCache[id] = v
        return v
    }

    static func supported(_ cardId: String, type: String) -> Bool {
        if handled.contains(key(cardId)) { return true }
        if type == "MINION", cardTable[cardId]?.vanilla == true { return true }
        if !fx(cardId).isEmpty { return true }          // effect rules generated from the card's text
        return false
    }
    static func isDemon(_ race: String, _ cardId: String) -> Bool {
        let r = race.isEmpty ? (cardTable[cardId]?.races ?? "") : race
        return r.contains("DEMON") || r == "ALL"
    }
}

// MARK: - Evaluation

func unitValue(_ u: Unit) -> Double {
    var v = Double(u.atk) + Double(u.hp) * 0.9
    if u.taunt { v += 1.2 }
    if u.divine { v += 1.0 + Double(u.atk) * 0.5 }
    if u.lifesteal { v += Double(u.atk) * 0.4 }
    if u.poison { v += 2 }
    if u.illusory { v *= 0.5 }
    return v
}

func value(_ s: Sim) -> Double {
    if s.enemyHP <= 0 { return 10_000 - Double(s.steps.count) }
    var v = 0.0
    for u in s.mine { v += unitValue(u) }
    for u in s.theirs { v -= unitValue(u) * 1.1 }
    for c in s.hand { v += Double(c.cost) + (c.key == "GAME_005" ? 1.2 : 0) }   // cards still in hand keep their mana value
    v += Double(s.myHP) * 0.25
    v -= Double(s.enemyHP) * (s.enemyHP <= 12 ? 0.7 : 0.35)
    v -= Double(s.mana) * 0.5                                       // mana left over is wasted tempo
    v -= Double(s.overload) * 0.9                                   // Overload: mana locked next turn
    v += s.extra
    return v
}

/// Damage the opponent can deal to my face next turn with what is already on their side, assuming my taunts soak up
/// their strongest attackers. Hidden cards, charge minions and burst only add to this, so it is a lower bound.
func threat(_ s: Sim) -> Int {
    var atks = s.theirs.filter { !$0.inert && $0.atk > 0 }.map { $0.atk }
    if s.enemyHeroAtk > 0 { atks.append(s.enemyHeroAtk) }
    atks.sort(by: >)
    let soaked = s.mine.filter { $0.taunt }.count
    return atks.dropFirst(soaked).reduce(0, +)
}

/// Greedy combat resolution after the card plays: hero first (so "after your hero attacks" triggers count),
/// then minions by attack. An attack is only taken if it improves the evaluation.
func attackPhase(_ s0: Sim, legal: ((Int, Int) -> Bool)?, survival: Bool = false) -> Sim {
    func score(_ t: Sim) -> Double { survival ? Double(t.myHP - threat(t)) + (t.enemyHP <= 0 ? 1000 : 0) : value(t) }
    var s = s0
    var attackers: [Int] = []
    if s.heroReady && s.heroAtk > 0 { attackers.append(myHeroSentinel) }
    attackers += s.mine.filter { $0.ready && $0.atk > 0 }.sorted { $0.atk > $1.atk }.flatMap { Array(repeating: $0.id, count: max(1, $0.attacksLeft)) }
    let constrain = s0.steps.isEmpty ? legal : nil
    var first = true
    for att in attackers {
        let rushOnly = att == myHeroSentinel ? false : (s.mine.first { $0.id == att }?.rushOnly ?? false)
        if att != myHeroSentinel && !s.mine.contains(where: { $0.id == att && $0.ready }) { continue }
        let base = score(s)
        var best: (Double, Sim, Int)?
        for d in s.legalDefenders(rushOnly: rushOnly) {
            if first, let ok = constrain, !ok(att, d) { continue }
            var t = s
            t.attack(att, d)
            let v = score(t)
            if best == nil || v > best!.0 { best = (v, t, d) }
        }
        if let b = best, b.0 > base + (survival ? 0.0 : 0.05) || b.1.enemyHP <= 0 {
            var t = b.1
            t.steps.append(Step(act: .attack(att, b.2), text: ""))
            s = t
            first = false
        }
    }
    return s
}

// MARK: - Search

struct Survival { var threat: Int; var hp: Int; var canWin: Bool; var dead: Bool { !canWin && threat >= hp } }

func bestPlan(_ root: Sim, legalFirst: (Act) -> Bool, legalAttack: @escaping (Int, Int) -> Bool) -> Sim {
    search(root, legalFirst: legalFirst, legalAttack: legalAttack).0
}

/// Returns the best-value plan and, separately, the best any plan can do to survive the opponent's next turn.
func search(_ root: Sim, legalFirst: (Act) -> Bool, legalAttack: @escaping (Int, Int) -> Bool) -> (Sim, Survival) {
    var best = attackPhase(root, legal: legalAttack)
    var bestV = value(best)
    func margin(_ f: Sim) -> Int { threat(f) - f.myHP }
    var surv = attackPhase(root, legal: nil, survival: true)
    var canWin = best.enemyHP <= 0 || surv.enemyHP <= 0
    var seen = Set<String>()
    var nodes = 0

    func actions(_ s: Sim) -> [Act] {
        var out: [Act] = []
        var seenCards = Set<String>()
        for (i, c) in s.hand.enumerated() where s.cost(of: c, idx: i) <= s.mana {
            let dupKey = "\(c.card)|\(s.cost(of: c, idx: i))"
            if !seenCards.insert(dupKey).inserted { continue }
            if c.key == "BT_801" {
                for t in s.theirs where !t.stealth { out.append(.play(c.id, t.id)) }
            } else if c.key == "ULD_191" && !s.mine.isEmpty {
                for t in s.mine { out.append(.play(c.id, t.id)) }
            } else if !Cards.handled.contains(c.key), let ts = s.chosenTargets(Cards.fx(c.card)) {
                if ts.isEmpty { if c.type == "MINION" { out.append(.play(c.id, nil)) } }       // a spell with no legal target can't be cast
                else { for t in ts { out.append(.play(c.id, t)) } }
            } else { out.append(.play(c.id, nil)) }
        }
        if s.powerReady && s.powerCost <= s.mana {
            if let ts = s.chosenTargets(s.powerFx) { for t in ts { out.append(.power(t)) } }
            else { out.append(.power(nil)) }
        }
        return out
    }

    func dfs(_ s: Sim, _ depth: Int) {
        guard depth < 7, nodes < 20_000 else { return }
        for a in actions(s) {
            if depth == 0 && !legalFirst(a) { continue }
            var t = s
            switch a {
            case .play(let id, let tg): if !t.play(id, target: tg) { continue }
            case .power(let tg): if !t.usePower(target: tg) { continue }
            default: continue
            }
            if t.effectSig == s.effectSig && t.mana <= s.mana { continue }       // a play that changes nothing (heal at full health, wipe an empty board…)
            t.steps.append(Step(act: a, text: ""))
            guard seen.insert(t.signature).inserted else { continue }
            nodes += 1
            let fin = attackPhase(t, legal: nil)
            let v = value(fin)
            if v > bestV + 1e-9 { best = fin; bestV = v }
            let sf = attackPhase(t, legal: nil, survival: true)
            if sf.enemyHP <= 0 || fin.enemyHP <= 0 { canWin = true }
            if margin(sf) < margin(surv) { surv = sf }
            dfs(t, depth + 1)
        }
    }
    dfs(root, 0)
    return (best, Survival(threat: threat(surv), hp: surv.myHP, canWin: canWin))
}

// MARK: - Building the sim from the log + producing advice

extension GameModel {
    private static let ord = ["1st", "2nd", "3rd", "4th", "5th", "6th", "7th", "8th", "9th", "10th"]
    /// Minions are always located by position when there is more than one, e.g. "Boar (2nd from left)".
    private func nameIn(_ list: [Ent], _ e: Ent) -> String {
        let n = name(e)
        guard list.count > 1, let i = list.firstIndex(where: { $0.id == e.id }) else { return n }
        return "\(n) (\(Self.ord[min(i, 9)]) from left)"
    }
    private func handLabel(_ hand: [Ent], _ e: Ent) -> String {
        guard let i = hand.firstIndex(where: { $0.id == e.id }) else { return "" }
        return "\(Self.ord[min(i, 9)]) card from left"
    }

    /// Simple, class-agnostic mulligan: keep a smooth low curve, replace expensive cards.
    /// A heuristic from card costs only; it does not know your deck or the matchup.
    func mulliganAdvice(_ me: Int) -> Recommendation {
        let offered = mulliganIDs.compactMap { ents[$0] }
        // The cards are revealed one log line at a time; wait until the whole offered hand is known.
        if offered.count < 3 || offered.contains(where: { $0.cardId.isEmpty }) { return Recommendation(headline: "Mulligan", detail: "Waiting for your cards to be revealed…") }
        let cards = offered
        let hasCoin = myHand.contains { Cards.canonical($0.cardId) == "GAME_005" } || cards.contains { Cards.canonical($0.cardId) == "GAME_005" }
        let real = cards.filter { Cards.canonical($0.cardId) != "GAME_005" }.sorted { $0.pos != $1.pos ? $0.pos < $1.pos : $0.id < $1.id }
        if real.isEmpty { return Recommendation(headline: "Mulligan", detail: "Waiting for your cards to be revealed…") }
        var keep = Set<Int>(), threes = 0, fours = 0, cheap = 0
        for e in real.sorted(by: { $0.i("COST") < $1.i("COST") }) {
            let c = e.i("COST")
            if c <= 2 { keep.insert(e.id); cheap += 1 }
            else if c == 3 && threes < 2 { keep.insert(e.id); threes += 1 }
            else if c == 4 && fours < 1 && (hasCoin || cheap >= 2) { keep.insert(e.id); fours += 1 }
        }
        func label(_ e: Ent) -> String { "\(name(e)) (\(Self.ord[min(max(0, (real.firstIndex { $0.id == e.id } ?? 0)), 9)]) card from left)" }
        let replace = real.filter { !keep.contains($0.id) }, kept = real.filter { keep.contains($0.id) }
        let why = hasCoin ? "You're second with The Coin, so one 4-drop is fine." : "You're going first, so a 4-drop is kept only with two cheap plays."
        let detail = (kept.isEmpty ? "Keep nothing. " : "Keep: " + kept.map { name($0) }.joined(separator: ", ") + ". ") + why + " Rule of thumb: cheap cards, replace 5+."
        if replace.isEmpty { return Recommendation(headline: "Mulligan: keep your whole hand", detail: detail) }
        return Recommendation(headline: "Mulligan: replace " + replace.map(label).joined(separator: ", "), detail: detail)
    }

    static let midMatchGap = "I can't see the start of this match: its part of the log was emptied (or the app started mid-match), so the board is unreadable. Advice resumes at your next match."
    func advise() -> Advice {
        // Hearthstone caps Power.log at 10 MB per session and then silently stops writing.
        if logFull { return .withheld("Hearthstone stopped writing its log (10 MB cap). Restart Hearthstone between matches to resume; restarting mid-match can forfeit it.".replacingOccurrences(of: "10 MB", with: "\(logLimitKB / 1000) MB")) }
        let nearlyFull = Double(logSizeBytes) > 0.9 * Double(logLimitKB) * 1024
        var hint = nearlyFull ? " · log nearly full, restart Hearthstone before your next game" : ""
        if logEmptied && !nearlyFull { hint = writerKeepsPosition ? " · log emptied (Hearthstone keeps its old write position, so the size cap can still return)" : " · log emptied" }
        if !gameStarted {
            if logFileEmpty && hint.isEmpty { hint = " · Power.log is empty: if you're in a match, Hearthstone isn't writing it (restart Hearthstone)" }
            return .idle("Waiting for a match" + hint)
        }
        if gameOver { return .idle("Match over" + hint) }
        guard let me = me, let myP = myPlayer else { return .idle("Waiting for the game to start") }
        if step == "BEGIN_MULLIGAN" {
            let st = myP.tags["MULLIGAN_STATE"] ?? ""
            if st == "INPUT" && !mulliganIDs.isEmpty { return .rec(mulliganAdvice(me)) }
            return .idle(st == "DEALING" || st == "WAITING" || st == "DONE" ? "Mulligan: waiting for your opponent…" : "Mulligan")
        }
        if !isMyTurn { return .idle("Opponent's turn") }
        if ["MAIN_END", "MAIN_CLEANUP", "MAIN_NEXT", "FINAL_WRAPUP", "FINAL_GAMEOVER"].contains(step) { return .idle("Turn ending") }
        guard optionsFresh, !options.isEmpty else { return .idle("Waiting for the game…") }

        // --- state completeness checks (withhold rather than guess)
        guard let myHero = self.hero(of: me), myHero.tags["HEALTH"] != nil else { return .withheld(Self.midMatchGap) }
        guard let foe = self.hero(of: 3 - me), foe.tags["HEALTH"] != nil else { return .withheld(Self.midMatchGap) }
        guard let mana = mana else { return .withheld("Mana not known yet") }
        let hand = myHand
        if hand.contains(where: { $0.cardId.isEmpty }) { return .withheld("Hand not fully revealed") }
        let board = myBoard, enemy = oppBoard
        if board.contains(where: { $0.cardId.isEmpty }) || enemy.contains(where: { $0.cardId.isEmpty }) { return .withheld("Board not fully revealed") }

        var group: [Int: [Opt]] = [:]
        for o in options where o.type == "POWER" { if let id = o.id { group[id, default: []].append(o) } }
        var normalPlayOK = Set<Int>()      // Prepare cards whose ordinary play is affordable
        var prepareIgnored: [String] = []
        var multiMode = Set<Int>()
        for (id, os) in group {
            guard let e = ents[id] else { return .withheld("Game state out of sync") }
            guard e.zone == "HAND" else { continue }
            if e.ctrl != me { return .withheld("Game state out of sync") }
            let c = e.i("COST")
            if os.count > 1 {
                // The log lists a Prepare card twice: its ordinary play and a Prepare action. The ordinary play is
                // modelled; the Prepare action is not, so while it is the only legal option there is nothing safe to say.
                if e.on("PREPARE") {
                    if c <= mana { if os.contains(where: { $0.error == "NONE" }) { normalPlayOK.insert(id) } }
                    else if os.contains(where: { $0.error == "NONE" }) { prepareIgnored.append(name(e)) }   // only the Prepare action is legal
                } else if c <= mana && os.contains(where: { $0.error == "NONE" }) {
                    normalPlayOK.insert(id); multiMode.insert(id)          // e.g. Choose One: playable, effect not modelled
                }
                continue
            }
            let o = os[0]
            if o.error == "NONE" && c > mana { return .withheld("Mana out of sync") }
            if o.error == "REQ_ENOUGH_MANA" && c <= mana { return .withheld("Mana out of sync") }
        }
        func clean(_ id: Int) -> [Opt]? {
            guard let os = group[id] else { return nil }
            if os.allSatisfy({ $0.error == "NONE" }) && os.count == 1 { return os }
            if normalPlayOK.contains(id) { return os.filter { $0.error == "NONE" } }
            return nil
        }

        var sim = Sim()
        sim.mana = mana
        sim.myHP = myHero.i("HEALTH") - myHero.i("DAMAGE") + myHero.i("ARMOR")
        sim.enemyHP = foe.i("HEALTH") - foe.i("DAMAGE") + foe.i("ARMOR")
        sim.heroAtk = myHero.i("ATK")
        sim.enemyHeroAtk = foe.on("FROZEN") ? 0 : foe.i("ATK")
        sim.heroReady = myHero.i("NUM_ATTACKS_THIS_TURN") == 0 && !myHero.on("FROZEN")
        sim.myMaxHP = myHero.i("HEALTH") + myHero.i("ARMOR")
        if let w = weapon(of: me) { sim.weaponDur = w.i("DURABILITY") - w.i("DAMAGE"); sim.heroLifesteal = w.on("LIFESTEAL"); sim.weaponAtk = w.i("ATK") }
        let foeId = foe.id, heroId = myHero.id

        var discount = 0
        for e in ents.values where e.ctrl == me && e.zone == "PLAY" {
            if e.cardId == "BT_416e" { discount += 2 }
            if e.cardId == "CORE_CATA_001e" { sim.demonFree = true }
        }
        sim.demonDiscount = discount

        // Hand
        var ignored: [String] = []
        var notEvaluated: [String] = []
        var valuedByStats: [String] = []
        var genericTargeted = Set<Int>()
        var withheld: String?
        for e in hand {
            let t = e.type
            let info = cardTable[e.cardId]
            let demon = Cards.isDemon(e.race, e.cardId)
            var cost = e.i("COST")
            if discount > 0 && demon && t == "MINION", let b = info?.cost { cost = b }
            let cid = Cards.canonical(e.cardId)
            let hc = HC(id: e.id, card: cid, name: name(e), type: t, cost: cost,
                        atk: e.i("ATK"), hp: t == "WEAPON" ? e.i("DURABILITY") : e.i("HEALTH"), demon: demon,
                        taunt: e.on("TAUNT"), charge: e.on("CHARGE"), rush: e.on("RUSH"), divine: e.on("DIVINE_SHIELD"),
                        lifesteal: e.on("LIFESTEAL"), stealth: e.on("STEALTH"), poison: e.on("POISONOUS"), label: handLabel(hand, e),
                        windfury: e.on("WINDFURY"))
            var hcg = hc
            if clean(e.id) != nil && (!Cards.supported(cid, type: t) || multiMode.contains(e.id)) {
                if Cards.strict { if withheld == nil { withheld = "No rules for \(name(e)) yet" }; continue }
                let hasTargets = clean(e.id)?.contains { !$0.targets.isEmpty } ?? false
                if t == "SPELL" && hasTargets || !["MINION", "SPELL", "WEAPON"].contains(t) {
                    ignored.append(name(e)); continue                     // can't pick a target / unknown card type
                }
                hcg.generic = true
                hcg.effectful = ["BATTLECRY", "DEATHRATTLE", "TRIGGER_VISUAL", "AURA", "COMBO", "OUTCAST", "INSPIRE"].contains { e.on($0) }
                if t == "SPELL" { notEvaluated.append(name(e)) } else { valuedByStats.append(name(e)) }
                if hasTargets { genericTargeted.insert(e.id) }
            }
            sim.hand.append(hcg)
        }
        if let w = withheld { return .withheld(w) }

        // Hero power
        if let hp = heroPower(of: me), clean(hp.id) != nil {
            sim.powerReady = true; sim.powerCost = hp.i("COST"); sim.powerFx = Cards.fx(hp.cardId)
            if sim.powerFx.isEmpty { valuedByStats.append("hero power \(name(hp))") }
        }
        // Any other legal action type we cannot model (locations, trinkets, ...)
        for (id, _) in group where clean(id) != nil {
            let e = ents[id]!
            if e.zone == "PLAY" && !["MINION", "HERO", "HERO_POWER"].contains(e.type) { return .withheld("Action not supported: \(name(e))") }
        }

        // Board
        func unit(_ e: Ent, mineSide: Bool, list: [Ent]) -> Unit {
            var u = Unit(id: e.id, card: e.cardId, name: nameIn(list, e), atk: e.i("ATK"), hp: e.i("HEALTH") - e.i("DAMAGE"),
                         taunt: e.on("TAUNT"), divine: e.on("DIVINE_SHIELD"), lifesteal: e.on("LIFESTEAL"),
                         poison: e.on("POISONOUS"), stealth: e.on("STEALTH"), demon: Cards.isDemon(e.race, e.cardId),
                         inert: e.on("FROZEN") || e.on("CANT_ATTACK") || e.on("DORMANT"))
            u.spellPower = e.i("SPELLPOWER")
            u.attacksLeft = max(1, (e.on("WINDFURY") ? 2 : 1) - e.i("NUM_ATTACKS_THIS_TURN"))
            if mineSide, let os = clean(e.id) {
                u.ready = true
                u.rushOnly = !(os.first?.targets.contains { $0.id == foeId && $0.error == "NONE" } ?? true)
            }
            return u
        }
        sim.mine = board.map { unit($0, mineSide: true, list: board) }
        sim.theirs = enemy.map { unit($0, mineSide: false, list: enemy) }

        // Option legality for the FIRST action only (deeper steps are the simulation's own projection)
        func targetsOK(_ id: Int, _ target: Int) -> Bool {
            guard let os = clean(id) else { return false }
            return os.contains { $0.targets.contains { $0.id == target && $0.error == "NONE" } }
        }
        func real(_ s: Int) -> Int { s == enemyHeroSentinel ? foeId : (s == myHeroSentinel ? heroId : s) }
        let legalFirst: (Act) -> Bool = { a in
            switch a {
            case .play(let id, let t):
                guard let os = clean(id) else { return false }
                if let t = t { return targetsOK(id, t) }
                return os.allSatisfy { $0.targets.isEmpty } || os.contains { $0.targets.isEmpty } || genericTargeted.contains(id)
            case .power(let t):
                guard let hp = self.heroPower(of: me), let os = clean(hp.id) else { return false }
                if let t = t { return targetsOK(hp.id, real(t)) }
                return os.allSatisfy { $0.targets.isEmpty } || os.contains { $0.targets.isEmpty }
            case .attack: return true
            }
        }
        let legalAttack: (Int, Int) -> Bool = { att, def in targetsOK(real(att), real(def)) }

        let (plan, survival) = search(sim, legalFirst: legalFirst, legalAttack: legalAttack)
        _ = myP
        var rec = describe(plan, startHand: sim.hand, startMine: sim.mine, startTheirs: sim.theirs)
        if survival.dead {
            let margin = survival.threat - survival.hp
            if margin >= 5 {
                rec = Recommendation(headline: "Concede: dead next turn",
                                     detail: "Their board hits for \(survival.threat) and you'd have \(survival.hp) health after your best defence, and you can't win this turn. If you stay in: \(rec.headline).",
                                     concede: true)
            } else {
                // Close call: keep the play as the advice and flag the danger instead of telling you to quit.
                rec.risk = true
                rec.detail = "⚠ Lethal risk: their board hits for \(survival.threat) vs your \(survival.hp) health even after your best defence. " + rec.detail
            }
        }
        if !rec.concede {
            if !valuedByStats.isEmpty { rec.detail += " ℹ Valued by stats only (no rules yet): " + valuedByStats.joined(separator: ", ") + "." }
            if !notEvaluated.isEmpty { rec.detail += " ⚠ Not evaluated (spell effect unknown to me, so I won't suggest it): " + notEvaluated.joined(separator: ", ") + "." }
            if !genericTargeted.isEmpty { rec.detail += " Choose the target in-game." }
            if !ignored.isEmpty { rec.detail += " ⚠ Not considered (needs rules): " + ignored.joined(separator: ", ") + "." }
            if !prepareIgnored.isEmpty { rec.detail += " Prepare on " + prepareIgnored.joined(separator: ", ") + " is also available (not evaluated)." }
        }
        return .rec(rec)
    }

    private func describe(_ plan: Sim, startHand: [HC], startMine: [Unit], startTheirs: [Unit]) -> Recommendation {
        // Units can come from the board, from a card played earlier in the plan (same id as the hand card), or be a token.
        func uname(_ id: Int) -> String {
            startMine.first { $0.id == id }?.name ?? startHand.first { $0.id == id }?.name
                ?? plan.mine.first { $0.id == id }?.name ?? "minion"
        }
        func tname(_ id: Int) -> String {
            if id == enemyHeroSentinel { return "the enemy hero" }
            if id == myHeroSentinel { return "your hero" }
            if let u = startTheirs.first(where: { $0.id == id }) { return "enemy " + u.name }
            if let u = startMine.first(where: { $0.id == id }) { return "your " + u.name }
            return "target"
        }
        func text(_ a: Act, located: Bool = false) -> String {
            switch a {
            case .play(let id, let t):
                let c = startHand.first { $0.id == id }
                let n = (c?.name ?? "card") + (located && !(c?.label.isEmpty ?? true) ? " (\(c!.label))" : "")
                return t.map { "Play \(n) on \(tname($0))" } ?? "Play \(n)"
            case .power(let t): return "Use your hero power" + (t.map { " on " + tname($0) } ?? "")
            case .attack(let att, let def):
                let an = att == myHeroSentinel ? "your hero" : uname(att)
                return "Attack \(tname(def)) with \(an)"
            }
        }
        guard let first = plan.steps.first else { return Recommendation(headline: "End turn", detail: "Nothing worth doing with your mana or attackers.") }
        var detail = ""
        if plan.enemyHP <= 0 { detail = "Lethal this turn." }
        else if case .play(let id, _) = first.act, startHand.first(where: { $0.id == id })?.key == "JAIL_721",
                plan.steps.dropFirst().contains(where: { if case .play(let o, _) = $0.act { return startHand.first { $0.id == o }?.demon ?? false }; return false }) {
            detail = "Before you summon Demons, so it gains their stats."
        }
        let rest = plan.steps.dropFirst().prefix(2).map { text($0.act).replacingOccurrences(of: "Play ", with: "") }
        if detail.isEmpty { detail = rest.isEmpty ? "Last action this turn, then end turn." : "Then: " + rest.joined(separator: ", ") }
        return Recommendation(headline: text(first.act, located: true), detail: detail)
    }
}
