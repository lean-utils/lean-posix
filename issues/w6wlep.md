lean-posix: the spawn result pipe's read end stays above 2, and pipe setup failures are checked

Found in the audit of 2026-11-28 (round 20261128-162911-2f59: fable, sol; checked by reading). `lean_posix_spawn` (`c/spawn.c`) moves only the result pipe's write end above 2. When the caller has closed descriptor 0 while running, `pipe` returns the read end as 0, and a `ctty` or `record` spawn with `keep` finds 0 open and makes the child inherit the pipe as stdin, against "one given as inherit that the parent has closed stays closed". Item xk4ozb is the related case of a caller started with 0 closed. The `fcntl` calls that set close-on-exec here and in `lean_posix_pipe_raw` are unchecked. Theoretical (sol): a `setenv` in another thread (`termCtl .handOver`) during a spawn can invalidate the environment strings the spawn borrows.
Fix: `above2(p[0])`; check both `fcntl` calls and close on failure.
Check: `lake test`, a case that closes 0 and spawns with `record` and `keep := some #[]`.
