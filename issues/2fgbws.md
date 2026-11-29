lean-posix: catchSignals accepts fault signals, whose handler returns into the fault

Decided by the coordinator and the models 2026-11-29 (round 20261129-141600-d7cf, on the owner's order to decide everything with the models): catchSignals refuses the synchronous fault signals with EINVAL. Not chosen: keep accepting them with a doc comment.

Finding B7 of item nvd5tf (the audit of 2026-11-29, model sol S3), left out of that item's run because one of its two fixes changes what a public declaration returns (AGENTS.md, Human Responsibility). Neither fix was made.

Evidence, at commit 39cfb5d (item nvd5tf did not touch this code): `c/kqueue.c:169-187`, `lean_posix_catch_signals`, refuses only `s <= 0`, `s >= NSIG`, SIGKILL and SIGSTOP (`c/kqueue.c:179`), and installs `caught`, a handler that returns (`c/kqueue.c:167`). By reading and POSIX, not reproduced in this run: after `catchSignals kq #[10]` a synchronous SIGBUS runs the faulting instruction again and the thread loops, and the handler replaces the one installed before it, Lean's stack-overflow handler included. It reaches only a caller that asks for such a signal; `grep -rn catchSignals` over the `.lean` files of the checkouts of rr2, ffprogress and lean-tui (outside `.lake`) found no use on 2026-11-29; rr was not checked.

With EINVAL, a fault signal sent by another process can no longer be received through `nextSignal` and forwarded. As for SIGKILL, the signals before the refused one in the array stay watched and caught. The contract is the doc comment of `catchSignals` (`Posix/Kqueue.lean`), which changes with either option.

Checks: for EINVAL, `catchSignals kq #[10]` gives 22 and leaves SIGBUS's disposition, in a child of the tests' own, one check per refused signal; `lake test`.
