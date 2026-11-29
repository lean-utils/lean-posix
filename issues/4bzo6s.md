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
