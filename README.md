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
- **Undo** up to 100 moves. A rejected move never enters the undo stack.
- **Hints** — auto mode speaks up when nothing moves; button mode waits for `H`.
  Press `H` again to walk through every candidate.
- **Seeds** — every deal has a 10-digit seed. Copy it from the Esc, Resign or win
  panel, paste it on the seed screen, and the same 104 cards come back.
- **Stats** — Microsoft scoring (500 to start, −1 per move, +100 per run), with
  best score and win rate kept separately per difficulty.
- **Autosave** — the deal in progress is written to disk after every move, so a
  crash or a closed window costs nothing: the menu offers *Continue* next time.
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
is in progress, *Continue* sits on top; *Start* always deals a fresh one.

**Settings** — `1` `2` `4` pick a difficulty, `H` toggles the hint mode, `Esc` goes back.

**In game**

| Key | |
| --- | --- |
| Click / drag | move a run |
| Click *Resign* (top right) | open the resign panel: restart this deal / new deal / keep playing |
| `Z`, `Ctrl+Z`, `U` | undo |
| `H` | hint; press again for the next candidate |
| `Esc` | deselect; with nothing selected, asks before leaving the table |
| `R` | redeal — a fresh seed, not the same deal |
| `D` | print the board to the terminal |
| `F1` | debug overlay |

**Seed screen** — `0`–`9` type, `V` paste (`Cmd+V` / `Ctrl+V` work too),
`Backspace` delete a digit, `Delete` clear, `Enter` deal, `Esc` back.

**Panels** — `C` copies the seed on the Esc, Resign and win panels. The Esc panel
offers keep playing / restart this deal / new deal / main menu; only *new deal*
scores a loss, the other three leave the stats alone. `1` `2` `3` on the Resign
panel: restart this deal / new deal / keep playing. `Enter` or `R` plays again
from the win screen, `Esc` or `M` returns to the menu.

## Seeds

A deal is identified by `(seed, difficulty)` — one seed with another difficulty
is not the same board, which is why both are shown. Seeds run from `0` to
`9999999999`, always displayed with leading zeros, and are passed straight to
`love.math.newRandomGenerator(seed)`: same number, same deal, on any machine.

## Settings and saved data

Two plain-text `key=value` files live in the same directory:

- `settings.txt` — difficulty, hint mode, best score and win/loss counts.
- `save.txt` — **the deal you are in the middle of.** It is rewritten after every
  move: a card move, a deal from the stock, a completed run, an undo, a redeal.
  Close the window, crash, reboot — the menu comes back with **Continue** on top,
  showing that deal's difficulty and move count. The undo history is the one
  thing it does not keep: you can play on exactly where you stopped, but not undo
  back across the restart.

`save.txt` disappears when the deal has a result: a win clears it, and starting
a new deal overwrites it. Stepping back to the menu on purpose keeps it, so
"pause now, continue later" works too.

Paths:

- macOS: `~/Library/Application Support/LOVE/spider/`
- Windows: `%APPDATA%\LOVE\spider\`
- Linux: `~/.local/share/love/spider/`

Delete either file to start fresh. Neither can keep the game from starting: an
unreadable `settings.txt` falls back to defaults, and an unreadable `save.txt` is
treated as "no saved deal". Before a save is accepted, every card in it is
checked against a full 104-card deck, so a hand-edited file cannot produce a
board with duplicated or missing cards.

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
  game.lua          tableau, stock, foundations, undo snapshots
  layout.lua        virtual coordinates and hit testing
  hint.lua          candidate scan and ranking
  seed.lua          seed range, formatting, paste parsing
  persist.lua       settings encoding and decoding
  savegame.lua      the autosave of the current deal
  anim.lua          animation queue
  render.lua        all drawing
  ui.lua            buttons and panels
  text.lua          every user-facing string
  seedbox.lua       the seed chip and its copy button
  dev.lua           fake results behind the debug keys
  statemachine.lua  string states with a dispatch table
  states/           menu, settings, seed, playing, leave, resign, won
tests/              terminal test scripts
assets/fonts/       DejaVu Sans (under its own licence)
```

## Tests

Eleven scripts, 1014 assertions, no framework:

```sh
for f in tests/*_smoke.lua; do lua "$f"; done
```

Each one prints `RESULT: N passed, 0 failed`. They cover dealing, legality, set
completion, stock rules, undo, animation invariants, hint ranking, persistence,
the autosave format, seed handling and the state machine.

## Development keys

Starting with `SPIDER_DEV=1` enables two shortcuts: `W` fakes a finished deal and
`J` jumps straight to the win screen. Off by default — an environment variable
cannot end up inside a packaged build.

## License

MIT, see [LICENSE](LICENSE). The bundled DejaVu Sans font is distributed under
its own licence, see [assets/fonts/DejaVuSans-LICENSE.txt](assets/fonts/DejaVuSans-LICENSE.txt).
