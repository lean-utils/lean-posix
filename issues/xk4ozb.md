lean-posix: `keep` fails with EBADF when the caller was started with its 0 closed

Requires: none

Seen while working on item 2w2jrq (2026-11-15). A Lean program started with its descriptor 0 closed has a kqueue at 0, opened by Lean's runtime as it starts (`lsof -p` of `lean --run` started with `0<&-`: `0u KQUEUE`). `trySpawn ... (keep := some #[])` with `stdin := inherit` then sees 0 open (`c/spawn.c`, the loop over `fds[i] == -1 && fcntl(i, F_GETFD) >= 0`), adds `posix_spawn_file_actions_addinherit_np(&fa, 0)` for the kqueue, and `posix_spawn` fails with EBADF, said as `exec` ("cannot execute PROGRAM: Bad file descriptor"): reproduced with the tests binary in the mode `cwd-closed-stdin` changed to close nothing itself and started as `sh -c 'exec "$0" cwd-closed-stdin DIR 0<&-' tests`, with and without `cwd`.
The contract of `keep` ("one given as `inherit` that the parent has closed stays closed") does not say what happens when the number was reused by something the caller does not know about. A program rr2 starts detached may be started so.

Decided by the coordinator and the models, 2026-11-28 (round 20261128-165203-476c: sol, fable): (a): with `keep`, an inherited 0, 1 or 2 that is close-on-exec is not the child's stream and is not passed on; explicit streams are unchanged. First check that Lean's kqueue at 0 is close-on-exec; if it is not, report BLOCKED. Land after w6wlep, whose test must be seen failing first. Not chosen: leaving it and documenting the failure.
