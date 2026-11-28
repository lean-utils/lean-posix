lean-posix: test that the spawn's /dev/null and result pipe write end stay above 2

Found in item xk4ozb (consult round 20261128-200820-f310, sol and fable), by reading `c/spawn.c` (`lean_posix_spawn`); no removal of an `above2` call was run.

Since xk4ozb, `keep` leaves out a close-on-exec 0, 1 or 2, so two cases of `lake test` no longer fail without the move above 2 they were written for: `record-closed-stdin` (the result pipe's read end, item w6wlep) and the `keep` spawn of `cwd-closed-stdin` (the cwd descriptor, whose fchdir action also runs before the streams' dup2s). Their checks still describe required behavior.

Two moves above 2 still decide behavior, and neither has a case in `Tests/Main.lean` that was seen to fail without it:

- `/dev/null`: caller's 0 closed, `stdin := some fd`, `stdout := devNull`. Without the move, /dev/null opens at 0, the stdin dup2 overwrites it, and the child's stdout becomes a copy of `fd`. A case checks that the child's stdout is /dev/null.
- The result pipe's write end: caller's 0 and 1 closed, a `record` or `ctty` spawn with an explicit stdout. Without the move, the write end lands at 1 and the stdout dup2 overwrites it. A case checks that the spawn succeeds and the record is written.

Each new case is to be seen failing with its `above2` call removed.
