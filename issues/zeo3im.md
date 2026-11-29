lean-posix: all_pids' buffer size can overflow an int on its last tries

Decided by the coordinator and the models 2026-11-29 (round 20261129-141600-d7cf, on the owner's order to decide everything with the models): stop growing, with EAGAIN, before the buffer size no longer fits an int.

Found by reading while testing the retry (ymb4dn, B14); not reproduced.
`c/process.c`, `all_pids`: `cap` starts at `2 * n + 64` and doubles for up to 16
tries, and the call passes `cap * (int)sizeof(pid_t)` as an `int`. By
arithmetic the product exceeds INT_MAX on a late try when the first count `n`
is above about 8160. A real listing reaches that only if it fills every buffer,
which was never seen; the injected "listing-full" fault of `tests kill-faults`
does reach it, so on a machine with that many processes the test would run into
the overflow (and ask `malloc` for gigabytes on the way).

Fix/test: stop growing, with EAGAIN, before the size no longer fits an `int`; an
interposed count above the bound shows it. Check: `lake test`.
