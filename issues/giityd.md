lean-posix: a signal repeated without pause overflows the handler's alternate stack, ending the process by SIGILL

Decided by the coordinator and the models 2026-11-29 (round 20261129-141600-d7cf, on the owner's order to decide everything with the models): block the handled signal on its thread until the handler has set the default after the restore, settling the unblock point against signal-in-restore; the second-thread test (triw75) and the exact count of running handlers for execResume (qroq6m) are part of it. Not chosen: record the limit.

Found in item oobgwq, which dropped SA_RESETHAND as decided; the limit is stated in `Posix/Term.lean` (installHandlers) and `docs/decisions/0022-handler-resets-after-restore.md`. `handler` (`c/term.c`) has SA_NODEFER, so each delivery before the default is set nests another run on the same alternate stack; `ensure_altstack` allocates it with `malloc`, no guard page, so an overflow may also write over other memory (read from the code; Lean's own alternate stacks were not checked). A fault that recurs in the handler overflows it the same way.

Measured on macOS 27 arm64, 2026-11-29, by an uncommitted diagnostic loop in `Tests/term_job.c` (a job in the full screen, `kill(job, SIGTERM)` without pause until it ended, 100 runs of each): before oobgwq 12 ended by SIGTERM with the mode back and 88 by SIGTERM raw; after it 63 by SIGTERM with the mode back, 28 by SIGILL with the mode back, 9 by SIGILL raw.

Blocking (no SA_NODEFER, unblock after `signal(sig, SIG_DFL)`, both in `leave` and before `raise` in `handler`) is not tried. From consult round 20261129-121734-cab0 (sol, hydrogen, fable), to be checked by the work: it bounds same-signal nesting on a thread, not other threads or other signals; unblocking before the write lets a pending resend end the process before the screen is left, so `signal-in-restore` would fail as written, and unblocking after the write loses "a resend ends a blocked write" on that thread; a fault of the blocked signal inside the handler has unknown behaviour on macOS. It changes the mechanism the owner decided for oobgwq (round 20261129-021553-b066).

Check: `lake test`, and the diagnostic loop again.

## Merged from item triw75: lean-posix: no test sends the handled signal to a second thread while the handler restores the mode

`signal-in-restore` (`Tests/term_job.c`, `Tests/exec_signal.c`, item oobgwq) raises the signal on the handler's own thread. No test has another thread take the resend while the first run is inside its `tcsetattr`; the doc comment of `TermOp` (`Posix/Term.lean`) says a signal delivered again before the default is set runs the handler again, which for another thread is established by reading `c/term.c` only. Raised by fable in consult round 20261129-121734-cab0.
Wanted: a job that forces this interleaving with the hooks (hold the first restore, deliver the signal to another thread, wait for the job's death), or a recorded reason why it is not worth one.
Check: `lake test`.

## Merged from item qroq6m: lean-posix: `ending_by` can read 0 while a handler is still ending the process, so `execResume` may cut it short

Was asked: should `execResume`'s view of a running handler be made exact?
Offered: replace the scalar with a state that counts running handlers and survives a `raise` that returns | state it as a limit

Raised by sol and hydrogen in consult round 20261129-121734-cab0 (item oobgwq). Read from `c/term.c`, not reproduced; the window between the handler's last `signal` and its `raise` predates oobgwq.
`handler` sets `ending_by = sig` on entry and clears it after `raise` returns. `raise` returns when another thread has replaced the action meanwhile: `lean_posix_exec_resume` installs `forward` for the held signals, which sends the signal on to the exec thread. `ending_by` is one value for all handler runs, so the clear by one run (another signal's, or since oobgwq a nested run of the same one) also clears it for a run still restoring the terminal, and `execResume` then reads 0 and calls `execve`.
Check: `lake test`, with an interleaving forced by the hooks of `Tests/exec_signal.c`.
