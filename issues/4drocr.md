lean-posix: watchExit again on a reaped pid whose exit is unread returns 0, not ESRCH

Audit of 2026-11-29 at commit d5a7c1f (consult round 20261129-065337-71f9, sol). Confirmed by a C probe on macOS 27.2: register `EVFILT_PROC` with `EV_ADD | EV_ONESHOT` for a child, let it exit, reap it without reading the event, register the same pid again: the second `kevent` succeeds, and exactly one event is pending.

Where: `c/kqueue.c`, `lean_posix_watch_exit`; the doc of `watchExit` promises ESRCH when no live process has the pid. Inferred, not probed: if a new process took the pid, the call would report it watched while the kqueue still holds the old process's watch. Check what `watchExits`, `watchSession` and `ExitWatch` do in the same case.

Fix: choose between deleting an existing registration before the add (which drops the unread exit) and stating the behaviour; measure the reused-pid case first if it can be produced.

Check: a test of the sequence above; `lake test`.
