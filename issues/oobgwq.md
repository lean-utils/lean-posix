lean-posix: the handled signal sent again before the handler restores the mode still ends the process with the terminal raw

Question: should the terminal handler stay installed until the mode is put back (drop SA_RESETHAND), so that a second delivery restores instead of killing?
Options: drop SA_RESETHAND; the handler already sets SIG_DFL itself before it raises | keep SA_RESETHAND and the documented limit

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
