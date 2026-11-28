lean-posix: takeHanded while the full screen is entered rewrites the saved terminal with the handlers able to read it

Question: how should takeHanded treat a hand-over held while this process has entered the full screen itself?
Options: copy it with the ending signals blocked | refuse it and keep the terminal as saved | leave it and state it

Found by fable in consult round 20261128-182457-29dd (item d2vdz6); the same before that item.
`c/term.c`, `take_handed` returns early only when `on && handed`; with `on` and not `handed`, `take` copies the wire over `saved` while `installHandlers`'s handler may run and read it, so a signal there can put back a torn `struct termios`; a hand-over other than this process's own also replaces the terminal as found. Checked by reading the code, not run.
Check: `lake test`, events only.
