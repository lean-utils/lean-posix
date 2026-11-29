lean-posix: termCtl called from two threads at once is unguarded, so the saved terminal can be rewritten under the handlers

Decided by user 2026-11-29 (round 20261129-021553-b066): serialise: a static mutex in `c/term.c` taken only around the dispatch in `lean_posix_term_ctl`; no signal path takes it, no interface or return value changes; it also covers `posted` and `caught[]`. Test with two threads under `-fsanitize=thread` where that works, and keep the stopped-`reenter`-then-SIGTERM job ending by the signal. Not chosen: a busy flag; a documented rule only.

Raised by fable in consult round 20261129-005607-2565 (item zszqle); the same before that item. Checked by reading the code, not run.
`c/term.c`: `enter_screen`, `reenter_screen`, `leave`, `take_handed` and `hand_over` read and write `saved`, `on`, `handed` and `mouse_wire` with no lock (`handover_lock` covers only the held hand-over). `take_handed` on one thread can pass `if (on)` while `enter_screen` on another then writes `saved` and sets `on`, after which `take` copies the wire over `saved` with the handler able to read it. The doc comment of `termCtl` (`Posix/Term.lean`) says the state is process-global and nothing about threads.
A lock must not be held where `reenter` stops the process group in a way that blocks another thread's ending path.
Check: `lake test`.
