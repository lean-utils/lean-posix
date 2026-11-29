lean-posix: no test sends the handled signal to a second thread while the handler restores the mode

Question: what becomes of this proposal?
Options: drop it here, merged into giityd | keep it as a proposal

`signal-in-restore` (`Tests/term_job.c`, `Tests/exec_signal.c`, item oobgwq) raises the signal on the handler's own thread. No test has another thread take the resend while the first run is inside its `tcsetattr`; the doc comment of `TermOp` (`Posix/Term.lean`) says a signal delivered again before the default is set runs the handler again, which for another thread is established by reading `c/term.c` only. Raised by fable in consult round 20261129-121734-cab0.
Wanted: a job that forces this interleaving with the hooks (hold the first restore, deliver the signal to another thread, wait for the job's death), or a recorded reason why it is not worth one.
Check: `lake test`.
