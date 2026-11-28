lean-posix: `enter` and `reenter` report success when writing the screen fails

Question: what should `enter` and `reenter` give when a `write` of the screen's escape sequences fails or is short?
Options: finish short and interrupted writes, give 1 (`enter`) or the errno (`reenter`) on a failure, the screen kept entered so `leave` restores it | on a failed write put the mode back and report the screen not entered | leave writes unreported, as documented

Item ldk3yp's finding named failed `write`s beside the failed `tcsetattr`; its fix text asked only for the latter, so this part is open. `c/term.c` at 77f074d: `write_enter` casts every `write` to `(void)`, as do `enter_screen`'s `mouse_off_seq` and `reenter_screen`'s `cancel_seq` writes, and both functions then return 0. `Posix/Term.lean`, `TermOp.enter`, says: "A failed write of the screen is not reported". Seen by reading the code; not reproduced by a run. Either reporting option changes the public contract of `termCtl`.
