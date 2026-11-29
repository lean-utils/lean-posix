lean-posix: EINTR retries that still no test interrupts

Found while closing ymb4dn (B15), which covered the loops of `read`, a blocking
`lockFile`, `waitOutcome`, a `record` spawn's exec watch and exec wait, `kqWait`
and `kqWaitFor`. No hook of `Tests/exec_signal.c` fails these calls with EINTR,
so removing their retry is not shown to fail `lake test` (found by reading the
hooks and the loops; no mutation was run on them):

- `c/fd.c`: `lean_posix_drain_now`'s `read`; `lean_posix_append_line`'s `pread`
  and `write`.
- `c/kqueue.c`: `lean_posix_await_exits`'s `kevent`.
- `c/process.c`, `kill_round`: the registration `kevent` and the wait for the
  exits.
- `c/spawn.c`: `wait_unreaped`'s registration `kevent`; `lean_posix_write_all`'s
  `write`; `read_upto`'s `read`; `kill_and_reap`'s `waitpid`; `await_exec`'s
  `write` to the go pipe.
- `c/term.c`: `lean_posix_term_read`'s `read`.

Fix/test: per call, an injected EINTR in the interposed library, as `tests
wait-eintr` does, with the probe line on stderr as the positive evidence that
the call was interrupted, and a mutation run showing the test fails without the
retry. Check: `lake test`.
