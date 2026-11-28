lean-posix: takeHanded while the full screen is entered rewrites the saved terminal with the handlers able to read it

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): while this process has entered the full screen itself, `takeHanded` refuses the hand-over and keeps the terminal as saved; the already-taken case stays a no-op. Not chosen: copying with the ending signals blocked; stating it only.

Found by fable in consult round 20261128-182457-29dd (item d2vdz6); the same before that item.
`c/term.c`, `take_handed` returns early only when `on && handed`; with `on` and not `handed`, `take` copies the wire over `saved` while `installHandlers`'s handler may run and read it, so a signal there can put back a torn `struct termios`; a hand-over other than this process's own also replaces the terminal as found. Checked by reading the code, not run.
Check: `lake test`, events only.
