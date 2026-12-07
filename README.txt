WILD COACH 0.29  (play-call overlay for every class, macOS)

LAUNCH
  1. Unzip. Double-click "Wild Coach.app".
     (If macOS blocks it: right-click the app > Open > Open. Or run:  xattr -dr com.apple.quarantine "Wild Coach.app")
  2. A small overlay appears at the top-centre of the screen and a "WC" item appears in the menu bar.
     Drag the overlay to move it. On the overlay: ⬆ update from ZIP, ⌫ empty Power.log now, ↻ reload, ✕ quit; the version is shown bottom-right.
     Right-click the overlay (or use the WC menu, which a notch can hide) for: version, show/hide, Reload,
     Re-read Game Log, Update from ZIP, withhold toggle, reset position, open log folder, Quit.
  3b. UPDATING: when you get a newer WildCoach-Mac zip, right-click the overlay > Update from ZIP... and pick it.
     The app replaces itself (the old copy is kept until the new one is in place) and restarts.
  4. Start Hearthstone and play. Nothing else to do: the app finds the newest
     /Applications/Hearthstone/Logs/Hearthstone_*/Power.log by itself.

WHAT YOU SEE
  Green dot   one play, e.g. "Play Eye Beam on Hench-Clan Thug (2nd from left)", with the next steps underneath.
  Red dot     "Concede: dead next turn" (see below), with the play to make if you stay in.
  Yellow dot  a play, plus "Lethal risk": their visible board still kills you even after your best defence, but
              the position isn't clearly gone, so it keeps advising a play instead of telling you to quit.
  Orange dot  "No recommendation" + why (state not fully known, log full).
  Mulligan    at the Starting Hand screen it says which cards to replace ("replace Frostshatter (2nd card from left)").
              A simple cost-curve rule: keep cheap cards, one 4-drop with The Coin or two cheap plays, replace 5+.
              It does not know your deck or the matchup, so treat it as a default, not a verdict.
  Grey/dim    not your turn, between actions, or match over. Advice clears the moment you act, your turn
              ends, or the match ends, and refreshes when the game offers your next action.

HOW IT DECIDES
  Reads Power.log only. Tracks your hand, mana, turn, both boards and the game's own list of legal actions
  (so it never suggests something the game says is illegal). It searches the plays you can make this turn,
  simulates them (including Tras'tath gaining stats from every Demon summoned after it, so it is played
  BEFORE Demons), then simulates attacks, and shows the first step of the best line.
  Local only: no API key, no network, no screen capture, no hovering, no deck tracker. Read-only.

WHEN IT SAYS CONCEDE
  Headline "Concede" only when the margin is at least 5 (their damage minus your health after the best
  defence). Closer calls stay as a play with a Lethal-risk warning. Concede appears when, after the best defence the app can find this turn (kills, lifesteal, Taunts soaking attackers), the
  opponent's VISIBLE board and weapon still deal at least your health next turn, and you have no lethal.
  It counts only what is on the board, so it is a lower bound: you may be dead sooner, never later. It does not
  know your deck, so a lucky draw could still save you; it also does not call a game lost on board/life
  disadvantage alone. That call is yours.

CARDS AND CLASSES
  Works for every hero. The app reads your hero power and cards from the game and from a bundled card table:
   - Exact hand-written rules for the Core Demon Hunter set (incl. Tras'tath ordering), The Coin and a few others.
   - Rules generated from card text for ~2,000 more cards and every class's hero power: "deal N damage" (single,
     all enemy minions, face), restore, draw, gain armor, +N attack, summon N/N, equip a weapon, give +N/+N,
     destroy a minion, freeze, Overload. Targeted ones pick their target (e.g. Fireball to the face for lethal,
     Fireblast on a 1-health minion). Windfury and Spell Damage are counted.
   - Everything else is valued by its stats and keywords and the overlay says so ("Valued by stats only");
     unknown targeted spells and locations are skipped with a note. The menu item "Withhold if a card isn't
     supported" switches to strict mode (no advice when a castable card is unknown).
  Not modelled: secrets, quests, Hunter/Paladin/Priest/Death Knight-specific synergies, random effects, deathrattle
  and trigger text (small flat credit only). Rules are tested on Demon Hunter and Shaman games and on unit cases
  for Mage, Hunter, Warlock and Warrior hero powers; other classes follow the same engine but are less proven.
  Add exact rules in Sources/Advisor.swift (Cards.handled + Sim.battlecry/spell); tools/gen_cards.py holds the text
  patterns; the self-test's --unsupported flag lists cards in a log that still lack rules.

KNOWN LIMITS
  - Card plays are planned before attacks; random effects and drawn cards are valued, not predicted.
  - Tras'tath's "Prepare" action isn't evaluated: when you can't afford its normal 6-mana play, the overlay still
    recommends your best other play and adds a note that Prepare is also available. The normal play is supported.
  - "Withhold if a card isn't supported" (menu, on by default): turn it off to get advice anyway; unsupported
    cards are then left out of the plan and the overlay warns which ones.
  - The evaluation is a heuristic, not a solver. Treat it as a strong suggestion.

IF THE OVERLAY STOPS UPDATING
  Hearthstone caps each session's Power.log at 10 MB (about six games) and then silently stops writing. The overlay
  says so ("Hearthstone's log hit its 10 MB limit...") and warns when it is nearly full between games.
  Fix: quit and restart Hearthstone; it starts a fresh log and the app follows it automatically.

IF Power.log FREEZES: Player.log FALLBACK
  log.config now also has ConsolePrinting=true, so Hearthstone prints its Power lines into Unity's Player.log
  (~/Library/Logs/Blizzard Entertainment/Hearthstone/Player.log), which has no size cap. If Power.log freezes at
  the cap, the app switches to Player.log by itself. This needs one Hearthstone restart to take effect (log.config is
  read at launch). Confirmed on the author's Mac: after the restart Player.log filled with "[Power] GameState..." lines.

THE 10 MB LOG CAP
  Hearthstone limits each run's Power.log to about 10 MB (roughly six games) and then stops writing for the rest of
  that run. Emptying a log that is already frozen does NOT revive it (tested); only restarting Hearthstone does.
  To stay under the cap, the app empties Power.log 5 seconds after every match ends (menu: "Empty Power.log after
  each game", on by default; the overlay then says "log emptied"). Whether this fully prevents the cap depends on
  whether Hearthstone appends from the start of the emptied file; the app detects the other case (Hearthstone
  keeps its old write position) and says so on the overlay. A run that hit the cap is remembered (even if its
  file is later emptied) and the overlay keeps saying to restart Hearthstone; the app will not empty a frozen log. There is no working setting to raise the cap
  (a client.config "FileSizeLimit" guess was tried and did not take effect).

TESTING / DEMO
  ./run-tests.sh path/to/Power.log        replays a log through the engine and runs ~70 checks
  "Wild Coach.app/Contents/MacOS/WildCoach" --replay path/to/Power.log    watch the overlay play a saved game
  ./Build.command                         rebuild the app from source (needs Xcode Command Line Tools)
