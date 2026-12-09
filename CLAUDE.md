# Haro

The repository is public (`github.com/metascriptlang/haro`). Tracked text, commit messages
included, names no terminal or project Haro took a design from, and no path on a developer's
machine, because a reader of a public repository takes a named source as copied code: describe
the behaviour itself, and keep design sources and their `file:line` anchors in the arc card under
`~/metascript/.wt/`. Named as usual: vendored code and test data with their licences
(libghostty-vt, the conformance fixtures), the protocols Haro speaks (xterm and DEC sequences,
OSC numbers, the kitty keyboard protocol, win32-input-mode), the OS parts it runs on (ConPTY,
conhost) and Haro's own stack (Neon, Void, Ion, msc).

## C or MetaScript

Write Haro's code in `.ms`, calls into C libraries and OS APIs included: declare them with
`extern` and `@include` their header, as `src/vt/vt.ms` does for libghostty-vt, because `.ms` is
checked by msc, tested by `msc test` and built for every target Haro has, the web build included,
while a C file is compiled for one.

Write C only for the part MetaScript cannot run safely or cannot express yet, and keep the rest
of that feature in `.ms`:

- A native thread's body, and the code between `fork` and `exec`: DRC counts are not atomic, and
  the runtime must not run in a forked child (`src/pty/conpty.c`, `src/pty/posixPty.c`).
- A construct msc cannot import or emit yet. Name its compiler card in a comment beside the C,
  and move the code into `.ms` when the card lands, because a shim with no card outlives its
  reason.

## Landing and the full suite

Choose the check by what the change reaches, then land with `wt.sh land <name> --no-gate`,
because Haro has no land gate:

- A change to how the window looks (sizes, spacing, colours, icons, chrome layout) lands after
  the app builds, and the person judges it in a preview build, because a test that pins a pixel
  value fails exactly when the look changes on purpose and never says whether it looks right.
  When such a change breaks a test that pins a literal, replace the literal with the relation it
  stood for (centred, smaller than, does not overlap) instead of writing the new number in.
- A change to behaviour no one sees (server, protocol, pty, git, config parsing, vt, input
  encoding, what a click runs) lands after the tests of the files it changed pass, because those
  contracts break silently and a test is the only thing that observes them.
- Run `msc build gate`, the full suite, before the land only when those tests cannot observe what
  the change reaches: a module most tests import, a libghostty-vt update or a toolchain sync.

Run a test file through `msc build gate -Dtests=<file>` rather than a bare `msc test`, because the
gate node builds libghostty-vt first: `tools/build/zigLibrary.ms` is a build-store command keyed by
the content of `vendor/ghostty` and the patches, so any copy of the tree on any host builds it
once and every later worktree reuses it, while a bare `msc test` links whatever `out/ghostty`
happens to hold.

`msc build gate` runs `msc test --tests-in-dir` on each file under `src` and `bench` that holds a
test, one node per file that the build store reuses while the file's build inputs are unchanged
(`tools/build/testSuite.ms`; `-Dtests=<path>` picks files). It finds those files itself, because a
hand-kept list left out `src/conform` and let a crash in libghostty-vt reach `main`. `--tests-in-dir` keeps the count to Haro's own tests: `src/config`
embeds the compiler, whose own tests fail when run inside Haro's test binary and leave its state
broken for the tests after them.
