# Spider Solitaire

Classic Spider Solitaire for the desktop: 104 cards, eight runs, no third-party
libraries and no image assets. Written from scratch in Lua for
[LÖVE](https://love2d.org) 11.5 — every card is drawn with `love.graphics`
primitives, so the whole game is code plus one font.

[中文说明](README.zh.md)

![Board](docs/screenshots/play.png)

| Menu | Win |
| --- | --- |
| ![Menu](docs/screenshots/menu.png) | ![Win](docs/screenshots/won.png) |

## Features

- **1, 2 or 4 suits** — the classic difficulty ladder.
- **Click or drag** — select a run and click a column, or drag it and drop it.
- **Undo and redo** — take back up to 100 moves and put them back again; a
  rejected move never enters the stack. Hold `Z` (`U`) or `Y` down to repeat:
  the longer you hold, the faster it goes, up to a cap.
- **Replay** — press `V` while playing, or *Review* on the win screen, to step
  through the whole deal from the opening move by move. Hold an arrow key down to
  keep stepping; the longer you hold, the faster it goes.
- **Saved deals** — when a deal ends (a win, or a *New deal*), the game offers to
  keep a replay. Saved deals live on the main menu and open in the same review
  screen. The newest 20 are kept, and each row ends with that deal's seed.
- **Hints** — auto mode speaks up only when it has something certain to say:
  no move exists, a deal from the stock is available, or the deal is provably
  unwinnable. Button mode waits for `H`; press it again to walk through every
  candidate. Quiet moves (ones that don't turn or complete a card right away)
  are still offered, because they can set up a run.

  When the stock is empty, a background search (an exhaustive DFS over the
  closed endgame) tries to prove the deal unwinnable. The bottom bar says
  `this deal cannot be won` only after that proof; running out of budget, or
  finding a winning line instead, shows no verdict. Large endgames can need
  hundreds of thousands of states; the search runs in slices across frames so
  the window never freezes, and a stuck position shows a neutral `checking...`
  line while it is still being checked.
- **Seeds** — every deal has a 10-digit seed. Copy it from the Esc, Resign or win
  panel, paste it on the seed screen, and the same 104 cards come back.
- **Stats** — Microsoft scoring (500 to start, −1 per move, +100 per run), with
  best score and win rate kept separately per difficulty.
- **Autosave** — the deal in progress is written to disk after every move, so a
  crash or a closed window costs nothing: the menu offers *Continue* next time.
  The move log rides along, so replay still works after a restart.
- **Resizable window** — one 1280×720 canvas, letterboxed to whatever size you drag.

The rules, dealing, undo and hint search live in modules that never touch
`love.*`. That is why the whole game logic can be tested from a terminal, without
opening a window.

All in-game text is English; only the window title is bilingual. The bundled
DejaVu Sans has no CJK glyphs, so a Chinese build needs two things and nothing
else: a font that covers them, and `src/text.lua` — every user-facing string in
the game lives in that one file.

## Requirements

[LÖVE 11.5](https://love2d.org). That is all. Keep `lua` (5.1 or newer) around
only if you want to run the tests.

## Run

```sh
# macOS
/Applications/love.app/Contents/MacOS/love /path/to/spider-solitaire

# Linux
love /path/to/spider-solitaire

# Windows
"C:\Program Files\LOVE\love.exe" C:\path\to\spider-solitaire
```

On Windows you can also drop the project folder onto `love.exe`.

## How to play

Standard Spider, with the rules people usually forget:

| Rule | |
| --- | --- |
| Build down | A card goes onto any card one rank higher, **regardless of suit**. |
| Move in suit | Only a same-suit descending run moves as a group. Mixed suits can be stacked, but then they move one card at a time. |
| Empty columns | Anything may go there — not just kings. |
| Dealing | Click the stock to add one card to every column. **All ten columns must be non-empty**, which is what ends most deals. |
| Winning | A same-suit K→A run is collected automatically. Eight collected runs wins. |

## Controls

**Menu** — `↑` `↓` or `W` `S` to move, `Enter` / `Space` to confirm. When a deal
is in progress, *Continue* sits on top; *Start* always deals a fresh one. Once
you have kept a finished deal, *Saved deals* appears as well.

**Settings** — `1` `2` `4` pick a difficulty, `H` toggles the hint mode, `Esc` goes back.

**In game**

| Key | |
| --- | --- |
| Click / drag | move a run |
| Click *Resign* (top right) | open the resign panel: restart this deal / new deal / keep playing |
| `Z`, `Ctrl+Z`, `U` | undo (hold to repeat, accelerating) |
| `Y`, `Ctrl+Y` | redo (put the undone move back; hold to repeat) |
| `V` | review this deal, move by move |
| `H` | hint; press again for the next candidate |
| `Esc` | deselect; with nothing selected, asks before leaving the table |
| `R` | redeal — a fresh seed, not the same deal |
| `D` | print the board to the terminal |
| `F1` | debug overlay |

Holding `Z` / `U` or `Y` repeats undo and redo: after a short delay it
accelerates and caps at about 22 steps per second; releasing stops. Both use
the same hold-to-repeat curve as review stepping.

**Seed screen** — `0`–`9` type, `V` paste (`Cmd+V` / `Ctrl+V` work too),
`Backspace` delete a digit, `Delete` clear, `Enter` deal, `Esc` back.

**Panels** — `C` copies the seed on the Esc, Resign and win panels. The Esc panel
offers keep playing / restart this deal / new deal / main menu; only *new deal*
scores a loss, the other three leave the stats alone. `1` `2` `3` on the Resign
panel: restart this deal / new deal / keep playing. `Enter` or `R` plays again
from the win screen, `Esc` or `M` returns to the menu, `V` opens the review.

**Review screen** — `←` `→` step, `Home` / `End` jump to the ends, `Esc` or `V`
goes back to where you came from. Hold an arrow key down and it keeps stepping:
the repeat starts after a short pause and then speeds up, topping out at about
22 steps a second. Let go and it stops on that step.

**Saved deals** — `↑` `↓` select, `Enter` opens the review, `Esc` back to the menu.
Each row ends with the seed of that deal, so one you liked can be typed into
*Play a seed* and dealt again from the same 104 cards.

**Save prompt** — after a win or a *New deal*, `←` `→` choose, `Enter` confirms,
`Esc` skips and carries on.

## Seeds

A deal is identified by `(seed, difficulty)` — one seed with another difficulty
is not the same board, which is why both are shown. Seeds run from `0` to
`9999999999`, always displayed with leading zeros, and are passed straight to
`love.math.newRandomGenerator(seed)`: same number, same deal, on any machine.

## Settings and saved data

Three plain-text `key=value` files live in the same directory:

- `settings.txt` — difficulty, hint mode, best score and win/loss counts.
- `archive.txt` — up to 20 **finished deals**, each just a seed, a difficulty,
  a result and the move log. It is what *Saved deals* reads. A malformed entry is
  skipped on its own; the rest of the file still loads.
- `save.txt` — **the deal you are in the middle of.** It is rewritten after every
  move: a card move, a deal from the stock, a completed run, an undo, a redeal.
  Close the window, crash, reboot — the menu comes back with **Continue** on top,
  showing that deal's difficulty and move count. The undo history is the one
  thing it does not keep: you can play on exactly where you stopped, but not undo
  back across the restart. The **move log** is kept, so *Review* still works.

`save.txt` disappears when the deal has a result: a win clears it, and starting
a new deal overwrites it. Stepping back to the menu on purpose keeps it, so
"pause now, continue later" works too.

Paths:

- macOS: `~/Library/Application Support/LOVE/spider/`
- Windows: `%APPDATA%\LOVE\spider\`
- Linux: `~/.local/share/love/spider/`

Delete any of them to start fresh. None can keep the game from starting: an
unreadable `settings.txt` falls back to defaults, an unreadable `save.txt` is
treated as "no saved deal", and `archive.txt` drops only the entries it cannot
parse. Before a save is accepted, every card in it is checked against a full
104-card deck, so a hand-edited file cannot produce a board with duplicated or
missing cards.

## Build a `.love`

A `.love` is a zip with the game at its root:

```sh
cd spider-solitaire
zip -9 -r Spider.love main.lua conf.lua const.lua src assets
```

Then check it: `unzip -l Spider.love` should list `main.lua` at the top level,
not inside a folder, and `love Spider.love` should run it.

To ship a standalone Windows build, append the archive to the official runtime:
`cat love.exe Spider.love > Spider.exe`, then keep the seven DLLs that came with
`love-11.5-win64` next to it.

## Project layout

```
main.lua            window, scaling, event forwarding
conf.lua            window size, title, save identity
const.lua           every geometry number and colour
src/
  card.lua          card construction, rank <-> label
  deck.lua          deck building, Fisher-Yates, dealing
  rules.lua         canPickUp / canDrop / complete-set detection
  game.lua          tableau, stock, foundations, undo/redo, move log
  layout.lua        virtual coordinates and hit testing
  hint.lua          candidate scan and ranking
  holdrepeat.lua    hold-to-repeat curve (review stepping and undo/redo)
  deadend.lua       exhaustive dead-end proof for closed endgames (DFS + hashing)
  seed.lua          seed range, formatting, paste parsing
  persist.lua       settings encoding and decoding
  savegame.lua      the autosave of the current deal
  archive.lua       saved deals: encoding, validation, replay
  anim.lua          animation queue
  render.lua        all drawing
  ui.lua            buttons and panels
  text.lua          every user-facing string
  seedbox.lua       the seed chip and its copy button
  dev.lua           fake results behind the debug keys
  statemachine.lua  string states with a dispatch table
  states/           menu, settings, seed, playing, leave, resign, won, review, saveask, saved
tests/              terminal test scripts
assets/fonts/       DejaVu Sans (under its own licence)
```

## Tests

Thirteen scripts, 1334 assertions, no framework:

```sh
for f in tests/*_smoke.lua; do lua "$f"; done
```

Each one prints `RESULT: N passed, 0 failed`. They cover dealing, legality, set
completion, stock rules, undo and redo, replay, the saved-deal archive, animation
invariants, hint ranking, the dead-end search, persistence, the autosave format,
seed handling and the state machine.

## Development keys

Starting with `SPIDER_DEV=1` enables two shortcuts: `W` fakes a finished deal and
`J` jumps straight to the win screen. Off by default — an environment variable
cannot end up inside a packaged build.

## License

MIT, see [LICENSE](LICENSE). The bundled DejaVu Sans font is distributed under
its own licence, see [assets/fonts/DejaVuSans-LICENSE.txt](assets/fonts/DejaVuSans-LICENSE.txt).
