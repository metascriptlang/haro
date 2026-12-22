# Haro — vision

A terminal emulator written in MetaScript, named after the robot that rides beside the pilot in
Gundam 00. It gets its VT from **libghostty-vt**, draws its pixels with **void2d**, and runs in an
**Ion** window, on Windows, macOS and Linux with the same pixels everywhere.

It is a **Neon app whose only child is one `<Void>` filling the window**, the shape Neon's
`docs/VISION.md` gives a game: Ion → Neon → Void. The chrome (tabs, splits, settings, command
palette) is Neon `Text`/`View` inside that Void area, so it is void2d too. The grid is Neon JSX as
well: a `ForList` (`src/app/components/features/terminal/terminalPane.ms`) over a `createList` of
row slots (`src/app/frame.ms`), each row one `CellText` on the cell grid.
There is no webview.

## Why it exists

Three goals; the second is as important as the first.

1. **A real terminal**, the kind someone uses all day: correct VT, fast output, good text,
   IME, selection, scrollback, links.
2. **The first production client of void2d.** void2d aims to render application UI at the level of
   a modern code editor: a 13 px code font at 1× and 1.5× DPI that is crisp and scrolls smoothly.
   A terminal presses hard on exactly what that takes: glyph atlas pressure, font fallback (CJK,
   emoji, box drawing), thousands of coloured cells per frame, dirty-only redraw, scroll, and a
   truly idle frame.
3. **Neon's reactive model at its hardest load.** A terminal grid is usually drawn by hand. Haro
   keeps the grid in JSX and aims to be faster than hand-drawn, because Neon's model hands it the
   optimisations a hand-drawn grid has to write and maintain itself (see "How a frame is drawn").
   It is measured against other terminals on the same workloads, not against an internal
   hand-drawn variant.

Decided by the person, 2026-10-15. Rejected: a self-managed grid component that writes void2d
nodes directly with no reconcile. It is the lower bound for the same work, but it proves nothing
about Neon, and every optimisation it needs (scroll as a move, skipping unchanged rows, coalescing
PTY bursts into one write per frame) would be terminal-only code instead of Neon's.

## Principle: fix upstream, never work around

When Haro hits a defect in void2d, Ion or the MetaScript compiler, the fix goes into that
project, and Haro waits for it. It never works around the defect in its own code. A workaround
here would hide exactly what this project exists to exercise. Haro imports void2d, Neon and Ion
from sibling checkouts by relative path, so the upstream fix reaches it when the checkout moves.

## The stack

| project | role |
|---|---|
| **MetaScript** (`msc`) | the language and compiler Haro is written in |
| **Void / void2d** | the renderer: a retained 2D node tree over sokol_gfx, one GLSL source for Metal, D3D11, GL/GLES3, WebGPU and WebGL2 |
| **Ion** | the desktop runtime: window, event loop, a native render surface, input |
| **libghostty-vt** | the VT emulation library extracted from Ghostty |
| **Neon** | the app: components, fine-grained reactive state, the chrome; the grid sits inside its `<Void>` |

Ion hands out a surface and input events and never draws. The glue between them is not
Haro's. Void drives a surface that its host hands it, and Neon binds an Ion window to a
`<Void>` root. Haro is their first consumer on the desktop.

## libghostty-vt — only the parts we need

libghostty-vt exposes a C API (`include/ghostty/vt.h`); how it is pinned and built is in
`docs/CORE.md` "libghostty-vt".

Take:
- `terminal.h`, `screen.h`: VT state, scrollback, reflow on resize.
- `render.h`: an incrementally updated render state with dirty-row iteration
  (`ghostty_render_state_row_iterator_next_dirty`). This is the seam to void2d's retained tree: a
  dirty row updates that row's node and nothing else.
- `key.h`, `mouse.h`, `focus.h`, `paste.h`: input encoding, the Kitty keyboard protocol included.
- `osc.h`, `sgr.h`, `selection.h`, `search.h`, `modes.h`, `color.h`.

Do not take: Ghostty's renderer, font stack and app runtime. Those are void2d's and Ion's jobs.
Kitty graphics is a later decision.

**libghostty-vt has no PTY.** Haro owns ConPTY on Windows and `forkpty` on POSIX.

## How a frame is drawn

- One row component per visible row slot, fed by its own signal. A row whose line did not change
  writes no node, and PTY output that arrives several times between two frames writes each row
  once.
- When output scrolls the screen by N lines, the list moves its top N slots to the bottom
  (`List.move`, a command on Neon's list handle, `neon/docs/RENDER-MODEL.md` "After mount: the
  wire graph"), so the kept rows keep their shaped glyphs and only move. The render state marks
  every row dirty on a scroll, so N comes from the scrollbar offset and a tracked grid ref on the
  top row; an alternate-screen switch or a ref pruned from scrollback repaints every row
  (`docs/CORE.md` "How far output scrolled").
- Glyphs sit on an **integer cell grid**: monospace cells with whole-pixel origins. The font is
  JetBrains Mono NL (`assets/`, SIL OFL 1.1, picked by the person 2026-10-15): the NL cut has no
  ligatures, which a terminal must never apply across cells.
  `fontFamily` lets the person choose another family; the grid keeps a ligature from spanning
  cells either way (`isUnligatedPair`, the run split at the cursor in `src/grid/lines.ms`).
- Chrome icons are glyphs of the `Haro Icons` family (`assets/LucideIcons.ttf`, codepoints in
  `src/app/components/ui/marks.ms`), drawn as text so they tint and align like labels: a subset
  of Lucide 1.76.0 (ISC, `assets/Lucide-ISC.txt`) and the Claude Code, Codex and Pi marks of
  LobeHub's `@lobehub/icons-static-svg` 1.104.0 (MIT, `assets/LobeHub-MIT.txt`; the brands are
  their owners' marks). `msc build iconFont -DlucideFont=<lucide.ttf> -DlobehubIcons=<icons dir>` builds the file from those two
  packages (`tools/iconFont.ms`): it keeps the Lucide glyphs' bytes, draws the marks from their SVG paths
  with arcs split into cubics and each cubic fitted with quadratics within one unit, and turns the marks'
  even-odd fill into alternating contour directions, since a TrueType glyph fills non-zero. Its outlines
  matched the earlier fontTools 4.63 build point for point on all 35 glyphs (2026-11-25); it writes the
  new glyphs' left side bearing as their xMin, where that build wrote 0. Void's own SVG icons were not
  used: Neon's `Icon` mounts only inside a `Scene2D`, a layer of its own per mount, and needs `-d:voidSvg`,
  while the void UI host draws `<svg>` as an empty group.
- Cell backgrounds, underline (straight and wavy) and strikethrough are instances of void2d's UI
  pipeline. A selected cell and the cell under a resting block cursor are drawn in their own
  colours, so the character stays readable: a selection change rebuilds only the rows whose
  selected span changed, and a blink rebuilds only the cursor's row. The other cursor shapes and
  a block in motion are their own instances.
- Box drawing, blocks, braille and powerline glyphs are drawn procedurally rather than taken from
  the font.
- When nothing changed, a frame draws nothing.

## A programmable terminal

Decided by the person on 2026-10-20. Haro goes deep (blocks, an input editor, a
palette, panels), but Haro keeps a small core and exposes it, and those
features are written against that surface as user code and plugins rather than built into Haro.
Since 2026-11-12 that holds for Haro's own interface as well: see "Haro's own interface is
replaceable views" below.

The surface is the `haro` package (`assets/haro/index.ms`), and `~/.config/haro/config.ms` is
written against it. `config`, its `onKey`, `onPrompt` and `onCommandDone` hooks, and the host
routines `send`, `notify`, `decorate`, `undecorate`, `annotate` and `unannotate` exist today, with
the `markFailed` helper; the other hooks, routines and plugins below are planned:

- `export const config: HaroConfig`: the settings, checked by msc against the type before Haro
  reads them: a config table, but typed.
- Hooks (`onKey`, `onPrompt`, `onCommandDone`, `onOutput`, …) are fields of `config`, so
  `HaroConfig` checks them and a wrong one is an error on its line in `config.ms`. They receive
  events. `onKey` gets each key pressed (`KeyPress`) and answers whether it handled it and
  what text to send; it runs before keybinds. `onPrompt` runs when the shell starts a primary
  prompt (OSC 133;A), and `onCommandDone` when a command finishes (OSC 133;D), with its exit
  code, its command line and its duration from 133;C when the shell reported them; both return
  nothing yet. A hook that throws becomes a notice and the terminal carries on.
- A config with a hook keeps its interpreter for the life of the window, so it is evaluated at
  every start (about 0.5 s) and is not cached; a config without one starts from the cache.
- Host routines (`send`, `notify`, `decorate`, `openFloat`, …) act on the terminal. A hook
  calls them on the pane it runs for: `send` writes text to that pane's shell, `notify` shows a
  desktop notification. A call outside a hook, at the top level of `config.ms`, refuses the config.
- Plugins draw in **cells**: floating windows, decorations over a range of
  cells, and virtual text. Row decorations exist: OSC 133 marks give `onPrompt` and
  `onCommandDone` anchors (`at`; `prompt`, `output`, `end`), places in the text that follow it
  through scroll, resize and scrollback and die when it is pruned, and `decorate({ from, to,
  background?, foreground? })` tints the whole rows from one anchor up to the next, on the
  primary screen only; a colour that is not `#rrggbb` is the hook's error. Virtual text exists:
  `annotate({ at, text, foreground?, background? })` draws text right-aligned on the anchor's row,
  in the row's foreground drawn faint unless given colours, hidden where it would overlap the row's
  own text, and never selected or copied, because it is not in the terminal's text. Haro's own
  blocks are written as the first plugin, so the surface is proven by a real consumer: the
  package's `markFailed(e)`, called from `onCommandDone`, tints a failed block and notes
  `exit 2 · 1.3s` on its prompt row; it is off until a config calls it.

### It needs Raiser embedded in Haro

A hook needs an interpreter that lives in Haro and keeps state between calls. A subprocess
cannot give it that. So Haro links the compiler's embed API (`recompiler/src/embed/index.ms`:
`createInterpreter`, `evalModule`, `callRoutine`, `implementRoutine`).

This reverses the decision of 2026-10-19, which read config as data and did not embed. The
numbers behind that decision still stand; the hooks are what now outweigh them. Measured by the
recompiler session raiser-embed on 2026-10-19, a host and a 1000-ball loop, not Haro:

| | embedded Raiser | `msc run` subprocess | Lua 5.4 |
|---|---|---|---|
| host binary | 15,753,832 B | Haro alone 6.3 MB | — |
| cold config eval | 0.42 s, 110 MB peak RSS | 0.31 s, 104 MB | — |
| host → script call | 99–101 ns | — | 15 ns |
| `update` per frame | 0.58–0.61 ms | — | 0.068 ms |

The call cost is fine for a hook per key or per event. It is not fine for a hook per cell or
per output line during a flood.

Haro has evaluated `config.ms` in-process since 2026-10-20 (`src/config/evaluate.ms` `evaluate`).
Measured that day on macOS, msc `8205756f8`: the release binary went from 6.3 MB to 21.2 MB, and
an evaluation takes about 0.4 s. An evaluation leaves about 66 MB live after Haro drops the
interpreter, which is a compiler card: `evalModule` keeps its heap after the host drops it.
A bundled Haro.app evaluates the config against the std it carries in
`Contents/Resources/metascript` (the `app` node of `build.ms` copies it there), so it runs without
MetaScript installed; an unbundled build reads the std from `~/.metascript`.

### Haro's own interface is replaceable views

Decided by the person on 2026-11-12, reversing the 2026-10-20 choice that kept plugins to cells
and left Neon components out. The window's views (the sidebar, a pane's frame, the dialogs and
notices, later bars and overlays) are Neon components written against one public surface, and
a user or their agent replaces one from `config.ms`. The cell surface above stays: it is what
a hook draws inside a terminal, and a view may use it too.

- **One surface, two kinds of member.** A command changes something and takes typed
  arguments; a query is live read-only state (hosts, tabs, panes, focus, layout, theme, cell
  metrics, and what only a terminal has: a pane's directory, title, selection and OSC 133
  blocks). Keys, clicks, a replacement view and a command line all run the same commands. The
  shipped views import only that surface and Neon, which is the test that it is whole.
- **Commands are typed functions, not names with a bag of values**, so msc reports a wrong
  call on its line in the user's file. A name is the spelling for a keybind and a command line.
- **A replacement is code, not a file name.** A view is a value in a typed field of `config`,
  as a hook is; the file is only where the code lives. So msc checks the slot and the
  component, a replacement can wrap the shipped view or choose by a condition, and Haro scans
  no directory. The cost: a view that fails to compile fails the whole `config.ms`, which
  falls back to the last good config. Rejected: a folder per view found by its name, which
  needs no edit to `config.ms` to install but has no type for the slot and no way to compose.
- **The shipped views are compiled; only a replacement runs on Raiser**, from the same kind
  of source. Rejected for now: every view on Raiser, which would be one path instead of two
  but pays the evaluation below at every start.
- **The window, layout and keys stay typed `.ms`.** What Haro writes back by itself (a dragged
  size) goes to a separate state file, so it never rewrites the person's source.
- **A view is given the surface as one value**, not as functions it imports. The shipped
  views already take their data and callbacks that way, and one source then compiles for both:
  the window fills the value for a compiled view, the script runner for one on Raiser.
- **A slot is a region of the compiled tree, not a second root.** Disposing a Neon root stops
  its effects and leaves its nodes (Neon pins that in its render tests), so a root mounted by
  hand into a slot would have to be cleared by hand; a region removes its own nodes.
- **A command does not cross as JSON yet.** `JSON.parse` reads back a tagged struct only when
  every variant holds plain scalars; a variant with a struct or a nullable field fails (C does
  not compile, Raiser answers a wrong error; measured with msc `d7cb5337a11f`, a compiler card
  holds it). The command type keeps its struct fields and the command line waits.
- **A replacement is built from the shipped pieces, not from a slot per detail.** Decided by
  the person on 2026-12-10: overriding stays at the level of a whole region (brand, tabs,
  sessions, agents, status, a pane's header, the terminal menu), and every shipped region is
  exported together with the pieces it is made of, as components that take props, the way a
  React component library is used. A person who wants one detail different imports the
  pieces and composes the region again; the shipped window is assembled from the same
  components, so what a views.ms imports is what ships. The modules are the files under
  `assets/haro`; `src/app/shippedPiecesTest.ms` rebuilds each region from them on Raiser.
  Rejected: a slot for every small part of a row (`agentAge: …`), and size or colour tokens in
  `config.ms`. Both add an API surface that grows with every detail, where composition already
  covers each one; the timer two sizes smaller went from an 82-line views.ms that copied the Agents section
  to a 23-line one.
- **The bridge between Raiser and the native tree is Neon's**, not Haro's: a Neon `Host`
  whose operations cross as host routines, with event handlers kept in the interpreter and
  called back by number.

Measured with `probe/raiserUi` (tree `a2cd6966aaff`, msc `e21c6e7c3666`, macOS arm64, `msc build
probe/raiserUi/host.ms --release`, run from the repository root): `panel.ms`, one source with a
`View`, a `Pressable` and a `Text`, is mounted compiled in one slot of a void tree and,
evaluated by the embedded Raiser, in another; a press on the Raiser panel updates its text; and
after both are disposed and the slots cleared, the Raiser panel mounts in the slot the compiled
one held.

| | compiled | on Raiser |
|---|---|---|
| mount | 0.4–0.5 ms | 0.6–0.8 ms, 15 host calls |
| press and update | 12–42 µs | 504 ms (see below) |
| evaluating the module (Neon, 168 modules) | — | 1.7–2.5 s |
| peak resident memory | 13 MB | 478 MB |

How much of the evaluation time and memory is compiling rather than running was not measured.
What the probe had to go around, each of which the real path needs closed:

- The embed API does not apply a project's `build.ms` `globalImports`, which Neon's `element`
  macro output needs; the probe calls the compiler's `applyProjectConfig` itself.
- A `Style` does not cross as a whole (`JSON.stringify` refuses it and a host value lists no
  fields), so the probe reads eight named fields.
- The void host takes a `Text` only through its paragraph capability; the probe flattens the
  spans in the script and feeds a native signal, dropping span styles and span presses.
- The event has to cross whole. While the probe rebuilt it in the script from its type and
  position, `onTouchStart` failed with `attempt to access a nil address` (a compiler card holds
  it) and each press counted twice: the void host marks the press it derives from a pointer
  with `pointerOrigin`, and `Pressability.click` returns on it because the touch path already
  pressed. With `timeStamp`, `button`, `pressed` and `pointerOrigin` carried (tree `2519c5fc8299`, msc
  `d7cb5337a11f`), 22 presses ran with no failure and each counted once.
- A host call does not return while a timer armed inside it is pending. Once the touch reaches
  `Pressability`, its 500 ms long-press timer holds every press for 504 ms of wall time (20
  presses, same tree), so a click on a view running on Raiser would freeze the window half a
  second; before the touch reached it the press took 0.19 ms. A view on Raiser also keeps no
  timer between calls, since each call clears them. Both wait on the compiler's embed.
- Neon's `render` dispose leaves the mounted nodes, so a swap clears the slot.

### Rejected, and why

- **Hooks as exported functions** (`export function onKey`). Haro's runner module would have
  to re-export whichever hooks `config.ms` exports without knowing which, and the embed API does
  not find a re-exported function. A hook as a field of `config` needs no re-export and is
  checked by `HaroConfig`.
- **`haro.on("key", fn)` closures** for now. No closure crosses the embed boundary yet; a hook
  field is called inside the interpreter by the runner's own `onKey`.
- **Reading the config as a struct.** The embed API carries structs since msc `218af1db41`,
  but the config cache has to store the config as text, because an evaluation costs about 0.5 s
  of every start (measured 2026-10-28: 495–630 ms cold, 0 ms from the cache). So the runner
  module's `configJson()` returns the config without its hooks as JSON, and `src/config/parse.ms` `parse`
  reads both that and the cache; reading the struct as well would be a second reader of the same
  fields.

### What the embed path waits on

Nothing in the compiler: structs and arrays cross `callRoutine` both ways since msc `218af1db41`,
so the hooks and host routines above are Haro's work.

## Platforms

- **Windows first**, then **Linux** and **macOS**.
- Every platform draws the same pixels, since void2d has no OS text system and no per-platform
  text path.
- A platform that has not been run is reported as not tested, never as passing.

## Open

- **A web build.** void2d already builds for WebGPU and WebGL2, and `probe/web` runs Haro's `Vt`
  under node on libghostty-vt built for wasm (`docs/CORE.md` "libghostty-vt"). The Haro window as
  a web app is not a goal yet.
