lean-posix: the handled signal sent again before the handler restores the mode still ends the process with the terminal raw

Decided by user 2026-11-29 (round 20261129-021553-b066): drop `SA_RESETHAND` and move the handler's `signal(sig, SIG_DFL)` to between the restore and the write, so a resend before the restore restores again and a resend or SIGPIPE during the write ends the process with the mode back; test with an interposed `tcsetattr` that raises the signal on its first call, and keep the broken-pipe job ending by SIGPIPE. Not chosen: dropping the flag alone (recurses on a broken pipe); keeping the limit.

Left by item 7rg2bc (docs/decisions/0012-restore-before-write.md), which put the
restore before the write. Read from `c/term.c`, not reproduced: `set_handlers`
installs `handler` with SA_RESETHAND | SA_NODEFER, so between the signal's
delivery and the return of `tcsetattr` in `leave` the same signal sent again
takes the default action and ends the process with the terminal raw. `TermOp`'s
doc comment (`Posix/Term.lean`, installHandlers) states this as not covered.

Without SA_RESETHAND a second delivery, to the same or another thread, runs
`handler` again, which restores and then ends the process. The cost: a fault
inside the handler itself would run it again (recursion on the alternate stack)
instead of ending the process at once. SIGILL and SIGTRAP are not reset by
SA_RESETHAND on macOS already. Blocking the signal in the handler instead would
cover only its own thread, and a Lean program has several.

Checks: a regression test in `Tests/term_job.c` that sends the signal again
before the restore (an interposed `tcsetattr` in `Tests/exec_signal.c`), failing
before the change; the `TermOp` and `termCtl` doc comments, which name
SA_RESETHAND, updated.
