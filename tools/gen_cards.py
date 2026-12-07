#!/usr/bin/env python3
# Dev-time only: builds Sources/CardData.swift from HearthstoneJSON. The app never touches the network.
import json, re, sys
src = sys.argv[1]; out = sys.argv[2]
db = json.load(open(src))
KW = {"taunt","rush","charge","divine shield","lifesteal","stealth","poisonous","windfury","elusive"}
T = {"MINION":"M","SPELL":"S","WEAPON":"W","LOCATION":"L","HERO_POWER":"P"}
def vanilla(c):
    if c.get("type") != "MINION": return 0
    if any(m in c.get("mechanics", []) for m in ("BATTLECRY","DEATHRATTLE","TRIGGER_VISUAL","AURA","INSPIRE","DISCOVER","REBORN","OUTCAST","COMBO","SPELLBURST","START_OF_GAME","CHOOSE_ONE","OVERLOAD","SECRET","ENRAGED","FRENZY","MAGNETIC","TRADEABLE","INFUSE","COLOSSAL","KINDRED","TWINSPELL","IMBUE","QUEST","SIDE_QUEST")): return 0
    txt = re.sub(r"<[^>]+>", "", c.get("text", "")).replace("\xa0", " ").replace("[x]", "")
    toks = [t.strip().lower() for t in re.split(r"[,\n]", txt) if t.strip()]
    return 1 if all(t in KW for t in toks) else 0
import re as _re
N = r"[\$#]?[ad]?(\d+)"
TG = {"a minion":"m","an enemy minion":"em","a character":"c","an enemy character":"e","an enemy":"e","the enemy hero":"eh",
      "all enemy minions":"ah","all minions":"am","all enemies":"ae","all characters":"ac","a friendly minion":"fm","your hero":"mh",
      "all friendly minions":"af","your minions":"af","all friendly characters":"afc","a damaged minion":"m","a friendly character":"fc"}
def norm(c):
    t = _re.sub(r"<[^>]+>", "", c.get("text", "") or "").replace("\xa0", " ").replace("[x]", "")
    return _re.sub(r"\s+", " ", t).strip()
KWSENT = {"taunt","rush","charge","divine shield","lifesteal","stealth","poisonous","windfury","elusive","reborn","secret","hero power","spell damage +1"}
def sentence_fx(sn):
    """Returns fx tokens for one sentence, [] for a pure keyword sentence, or None if not understood."""
    sn = sn.strip().rstrip(".").strip()
    if not sn or sn.lower() in KWSENT: return []
    sn = _re.sub(r"^Hero Power ", "", sn)
    mk = _re.match(r"^(Lifesteal|Rush|Taunt|Charge|Stealth|Poisonous|Windfury) (.+)$", sn)       # keyword glued to an effect
    if mk and mk.group(2)[0].isupper(): return sentence_fx(mk.group(2))
    if _re.match(r"^Destroy all minions( and locations)?$", sn): return ["Ka"]
    if _re.match(r"^Destroy all enemy minions( and locations)?$", sn): return ["Kah"]
    m = _re.match(r"^Destroy (a minion|an enemy minion)$", sn)
    if m: return ["K" + TG[m.group(1)]]
    m = _re.match(r"^Give your hero \+(\d+) Attack this turn$", sn)
    if m: return ["H" + m.group(1)]
    m = _re.match(r"^Draw (a|\d+) (?:minions?|spells?)$", sn)
    if m: return ["C" + ("1" if m.group(1) == "a" else m.group(1))]
    m = _re.match(r"^Deal \$?(\d+) damage to all other minions$", sn)
    if m: return ["D" + m.group(1) + "am"]
    m = _re.match(r"^Overload: \((\d+)\)$", sn)
    if m: return ["O" + m.group(1)]
    m = _re.match(r"^Deal (\$?)(?:[ad])?(\d+) damage(?: to (.+?))?( and Freeze it)?$", sn)
    if m:
        tgt = TG.get(m.group(3)) if m.group(3) else "c"
        if tgt is None: return None
        return [("D" if m.group(1) else "d") + m.group(2) + tgt] + (["F"] if m.group(4) else [])
    m = _re.match(r"^Restore [#\$]?(\d+) Health(?: to (.+))?$", sn)
    if m:
        tgt = TG.get(m.group(2)) if m.group(2) else "c"
        return None if tgt is None else ["R" + m.group(1) + tgt]
    m = _re.match(r"^Draw (a card|(\d+) cards?)(?: and take [\$#]?(\d+) damage)?$", sn)
    if m: return ["C" + (m.group(2) or "1")] + (["X" + m.group(3)] if m.group(3) else [])
    m = _re.match(r"^(?:Gain |\+)[\$#]?[ad]?(\d+) Armor$", sn)
    if m: return ["A" + m.group(1)]
    m = _re.match(r"^\+[\$#]?a?(\d+) Attack this turn(?:\. \+[\$#]?d?(\d+) Armor)?$", sn)
    if m: return ["H" + m.group(1)] + (["A" + m.group(2)] if m.group(2) else [])
    m = _re.match(r"^Equip a (\d+)/(\d+) ", sn)
    if m: return ["W%s/%s" % (m.group(1), m.group(2))]
    m = _re.match(r"^Summon (a|an|two|\d+) (?:\{0\}|(\d+)/(\d+))[^.]*$", sn)
    if m and "random" not in sn and "dies" not in sn:
        cnt = {"a": 1, "an": 1, "two": 2}.get(m.group(1)) or int(m.group(1))
        a, h = (m.group(2), m.group(3)) if m.group(2) else ("1", "1")
        return ["S%d:%s/%s%s" % (cnt, a, h, "t" if "Taunt" in sn else "")]
    if _re.match(r"^Summon (a|an) (random )?(basic )?Totem", sn): return ["S1:0/2"]       # approximation: average basic totem
    m = _re.match(r"^Give (?:a|an) (friendly )?minion \+(\d+)/\+(\d+)$", sn)
    if m: return ["B%s/%s%s" % (m.group(2), m.group(3), "fm" if m.group(1) else "m")]
    m = _re.match(r"^Give (?:a|an) (friendly )?minion \+(\d+) (Attack|Health)$", sn)
    if m:
        a, h = (m.group(2), "0") if m.group(3) == "Attack" else ("0", m.group(2))
        return ["B%s/%s%s" % (a, h, "fm" if m.group(1) else "m")]
    m = _re.match(r"^Give your minions \+(\d+)/\+(\d+)$", sn)
    if m: return ["B%s/%saf" % (m.group(1), m.group(2))]
    m = _re.match(r"^Freeze (an enemy minion|an enemy|a minion|a character)$", sn)
    if m: return ["Z" + TG[m.group(1)]]
    if _re.match(r"^Gain a Mana Crystal this turn only$", sn): return ["M1"]
    if _re.match(r"^Discover (a|an) [^.]*$", sn) and "cost" not in sn: return ["V"]
    return None
def fx_for(c):
    """Effect rules a card's text fully describes, or '' when any sentence is not understood."""
    t = norm(c); ty = c.get("type")
    if not t or ty not in ("SPELL", "MINION", "WEAPON", "HERO_POWER"): return ""
    sents = [x for x in _re.split(r"(?<=[\.\)])\s+", t) if x.strip()]
    out = []
    for sn in sents:
        if ty == "MINION":
            m = _re.match(r"^Battlecry:\s*(.*)$", sn)
            if not m:
                mo = _re.search(r"Overload: \((\d+)\)", sn)
                if mo: out.append("O" + mo.group(1)); continue
                if _re.match(r"^(Deathrattle|Whenever|After|At the|Your|Has|Taunt|Rush|Charge|Lifesteal|Stealth|Divine|Windfury|Poisonous|Spell)", sn): continue
                return ""
            sn = m.group(1)
        f = sentence_fx(sn)
        if f is None: return ""
        out += f
    return ";".join(out)
rows = []
for c in db:
    t = T.get(c.get("type"))
    if not t: continue
    races = c.get("races") or ([c["race"]] if c.get("race") else [])
    rows.append("|".join([c["id"], t, str(c.get("cost", 0)), str(c.get("attack", 0)),
        str(c.get("health", c.get("durability", 0))), "+".join(races), str(vanilla(c)), c.get("name","").replace("|"," "), fx_for(c)]))
rows.sort()
with open(out, "w") as f:
    f.write("// Generated by tools/gen_cards.py from HearthstoneJSON. id|type|cost|atk|hp|races|vanilla|name|fx\n")
    f.write('let cardTableText = """\n' + "\n".join(rows) + '\n"""\n')
print(len(rows), "rows")
