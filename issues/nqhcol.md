lean-posix: the mouse modes: reenter leaves the old reports on, and .buttons reports no drags

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### A2. CONFIRMED, medium. `reenter` leaves the previous mouse mode on
- Where: `c/term.c:275-276` (writes `cancel_seq` and `write_enter` only), compare `enter_screen` at `c/term.c:238-240`.
- Scenario: `enter .anyMotion`, stop and continue, `reenter .off`. Nothing writes `?1003l`/`?1000l`, so the terminal keeps sending reports and selection does not work, while `mouse_wire` says off and a hand-over carries that. The doc says `reenter` ends with "what `enter mouse` writes", and a repeated `enter` turns the old modes off. For `.anyMotion` to `.buttons`, xterm-like terminals replace one tracking mode by the other, so only `.off` is certainly wrong (terminal behaviour not run).
- Fix: write `mouse_off_seq` after `cancel_seq` in `reenter_screen` (coordinate with dszbfy, which rewrites these writes). `Tests/term_job.c:258,300` await `CANCEL ENTER` and need the new bytes.
- Test: pty job `enter .anyMotion`, `reenter .off`; expect `?1003l` before `?1049h`.
- Models: T-sol, T-hydrogen, T-fable.

### B9 CONFIRMED, low: `reenter` does not turn earlier mouse reports off
- Where: `c/term.c:254-278` against `c/term.c:236-241`.
- Scenario: `enter .buttons` (or `.anyMotion`), SIGSTOP, `reenter .off`: only the cancel and enter sequences are written, so unless the shell reset them the terminal keeps reporting the mouse. `enter` on an entered screen writes `mouse_off_seq`; `reenter`'s doc says it writes what `enter mouse` writes.
- Fix: write `mouse_off_seq` before `write_enter` in `reenter_screen`; adjust the expected bytes in the job tests.
- Test: in `term_job`, `enter .buttons`, stop, `reenter .off`; the output after the cancel sequence holds `?1000l`.
- Models: hydrogen-R R9.

### A3. CONFIRMED, medium. `.buttons` does not report drags
- Where: `c/term.c:43` (`?1000h ?1006h`), `Posix/Term.lean:71`.
- Scenario: a consumer asks for `.buttons`, documented as "clicks, releases and drags". Mode 1000 is X11 normal tracking: press and release only; motion with a button held needs 1002. A drag selection or drag resize gets no intermediate events. Basis: the xterm control-sequence definition as recalled; no real terminal was driven.
- Fix: either correct the doc (smallest), or use `?1002h` and add `?1002l` to `mouse_off_seq` and `leave_seq`. The second changes behaviour (more events) and an older successor's `leave_seq` lacks `?1002l` (xterm-like terminals clear tracking on `?1000l` too; unproven elsewhere), so it is a choice for the owner. Tests pin `?1000h` (`Tests/Main.lean:2228`, `Tests/term_job.c:34-36`).
- Test: byte check of the new sequence; a manual drag in a real terminal for behaviour.
- Models: T-sol.

Check: `lake test`.
