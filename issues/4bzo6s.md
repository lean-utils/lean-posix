lean-posix: docs claim more than the code does (terminal restore on exit, a failed ctty spawn, the setsid stage, exec after defaultPipe)

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### A1. CONFIRMED, low (docs). Normal exit does not restore the terminal
- Where: `Posix/Term.lean:1-7`, `README.md:23`; `c/term.c` has no `atexit` or other exit hook.
- Scenario: a program calls `enter` and `installHandlers`, then returns from `main` or lets an `IO` error propagate without `leave`. No signal runs the handler, so the terminal stays raw in the full screen, although the module says it is put back "however the program ends: on its own, on an error".
- Fix: say in the module doc and README that the caller must `leave` on every non-signal exit (`try ... finally`) and check its errno. Docs only.
- Test: none needed for a doc change; if wanted, a pty job that throws inside `try/finally leave` and compares termios.
- Models: T-sol. Established by reading.

### B11 CONFIRMED, low (docs): "restored however the program ends" overclaims
- Where: `Posix/Term.lean:2-6`, `README.md:23`.
- Scenario: a program returns from `main` or throws without `termCtl .leave`; `c/term.c` has no `atexit` or destructor, so the terminal stays raw on the alternate screen, against "on its own, on an error".
- Fix: say normal ends and errors restore only through the program's own `.leave`.
- Test: none (docs).
- Models: hydrogen-R R3.

### A25. CONFIRMED (by reading), trivial (docs). `setsid` failure with `record` reports `ctty helper`
- Where: `Posix/Spawn.lean:123-124,170-172`, `c/spawn.c:451,466,283`.
- Scenario: `setsid`, no `ctty`, `record`: the flag is on the helper's `posix_spawn`, whose failure is STAGE_HELPER, not "exec" as documented. Such a failure is not known to occur.
- Fix: add "(`ctty helper` with `record`)".
- Models: S-hydrogen.

### A26. CONFIRMED (probed), low-medium (docs). A failed `ctty` spawn revokes the caller's terminal
- Where: `helper/ctty.c:173-195`; `Posix/Spawn.lean:203-204`.
- Scenario: `ctty` spawn of a missing program: the helper took the terminal as session leader and exits 127; the caller's slave then gives EIO on write, the master EOF, and a second TIOCSCTTY on it fails (probed with fork + TIOCSCTTY + exit). `trySpawn` says the caller's descriptors stay open and its own; a retry on the same pty fails.
- Fix: doc: after a `ctty` spawn that failed past TIOCSCTTY (and after the child ends), open a new pty.
- Test: failed `ctty` spawn, then write to the slave expects EIO.
- Models: S-fable.

### B8 CONFIRMED, low: a failed `exec` after `defaultPipe` leaves SIGPIPE at its default
- Where: `c/process.c:32-48`, `c/process.c:78-81`, `Posix/Process.lean:104`.
- Scenario: `defaultPipe; exec #["nosuchcmd"] what` returns, as documented; the next write to a closed pipe kills the process silently instead of EPIPE. Another thread's broken-pipe write between the calls does the same. Neither doc says it.
- Fix: state it in `defaultPipe`'s doc (smallest); an `exec` option that restores SIG_IGN on failure is a contract change.
- Test: after a failed exec, read SIGPIPE's action (needed only for the code fix).
- Models: fable F3.

Check: `lake test`.

Decided by the coordinator and the models 2026-11-29 (round 20261129-141600-d7cf, on the owner's order to decide everything with the models): correct TermMouse.buttons' doc comment to presses and releases, drags needing .anyMotion; the escape sequences stay (n4tare).

## Merged from item n4tare: lean-posix: TermMouse.buttons promises drags it does not report

Was asked: should the doc comment of `TermMouse.buttons` stop promising drags, or should `.buttons` start reporting them?
Offered: correct the doc comment: clicks and releases, drags need `.anyMotion` | write `?1002h` for `.buttons` and add `?1002l` to `mouse_off_seq` and `leave_seq`

Owner-gated element: a public contract (AGENTS.md, Human Responsibility). Either option changes it: the first narrows what the doc comment promises, the second changes the bytes every `.buttons` consumer gets. Split from item nqhcol (its finding A3), whose other part (`reenter` turning the mouse reports off) is done.

Finding, checked at 684e072: `Posix/Term.lean:71` says "SGR reports of the buttons: clicks, releases and drags."; `c/term.c:44` (`mouse_seq`) writes `?1000h ?1006h`. The xterm control sequences (https://invisible-island.net/xterm/ctlseqs/ctlseqs.txt, read 2026-11-29): "Normal tracking mode sends an escape sequence on both button press and release"; "Button-event tracking is essentially the same as normal tracking, but xterm also reports button-motion events ... enabled by specifying parameter 1002". No real terminal was driven.

Consumers seen: lean-tui (79d3c88, pinning lean-posix 3cfa092) enters with the buttons mode and its decoder drops motion reports (`Tui/Input.lean`, `mouseInput`: "a motion (32 added) is none"); rr2 (4055b4a) enters with `termEnter (motion := true)`, which is `.anyMotion`. Other consumers were not searched for a use of drags under `.buttons`.

The second option: an older successor's `leave_seq` lacks `?1002l`; xterm-like terminals are expected to clear tracking on `?1000l` too, unproven. Tests pin `?1000h` (`Tests/Main.lean`, `mouseOn`; `Tests/term_job.c`, `ENTER`, `MOUSE_OFF`, `LEAVE`), and `mouse_off_seq` is repeated inside `leave_seq`.

Consult round 20261129-090221-ab79 (advice, not approval): sol, hydrogen and fable each recommend the first option.

Check: `lake test`; for the second option also the new bytes and a manual drag in a real terminal.
