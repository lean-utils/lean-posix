lean-posix: `ending_by` can read 0 while a handler is still ending the process, so `execResume` may cut it short

Question: should `execResume`'s view of a running handler be made exact?
Options: replace the scalar with a state that counts running handlers and survives a `raise` that returns | state it as a limit

Raised by sol and hydrogen in consult round 20261129-121734-cab0 (item oobgwq). Read from `c/term.c`, not reproduced; the window between the handler's last `signal` and its `raise` predates oobgwq.
`handler` sets `ending_by = sig` on entry and clears it after `raise` returns. `raise` returns when another thread has replaced the action meanwhile: `lean_posix_exec_resume` installs `forward` for the held signals, which sends the signal on to the exec thread. `ending_by` is one value for all handler runs, so the clear by one run (another signal's, or since oobgwq a nested run of the same one) also clears it for a run still restoring the terminal, and `execResume` then reads 0 and calls `execve`.
Check: `lake test`, with an interleaving forced by the hooks of `Tests/exec_signal.c`.
