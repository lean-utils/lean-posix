lean-posix: a spawn given a closed descriptor number can hand its child another spawn's temporary descriptor

Question: what becomes of this proposal?
Options: drop it and keep the documented behaviour | keep it as a proposal

Was asked: should `trySpawn` refuse a caller's descriptor number that another spawn in this process holds as its own while it waits?
Offered: keep it as the documented caller's error | track the descriptors of spawns in flight and refuse their numbers with EBADF

Found while doing item xsglrt, which releases the spawn lock before the wait for the helper, as that item asked. `trySpawn` checks that each descriptor its caller gives (stdin, stdout, stderr, `keep`, `record`) is open with `fcntl(F_GETFD)` before it takes the lock (`c/spawn.c`, `lean_posix_spawn`). Spawns now run beside each other, so a number the caller wrongly gives as open (one it has closed) may at that moment be another spawn's result pipe, go pipe, kqueue, `cwd` or `/dev/null`: the check passes, the child gets that descriptor, and the other spawn can be disturbed (a child writing to its pipes). Under the old process-wide lock no spawn's temporaries existed during another's check; a file opened by any other thread could always take such a number. A caller that gives only open descriptors is not affected. Stated in `trySpawn`'s doc comment and `docs/decisions/0019-spawn-lock-scope.md`. A registry would cover `cwd` and `/dev/null` only if they were registered as they are opened, which is outside the lock.
