lean-posix: decide the low or unproven audit findings: fix, state or dismiss

Decided by user 2026-11-29 (round 20261129-021553-b066): fix A4 only: a failed filter update in `c/term.c` (other than ENOENT on delete) closes and invalidates `posted`, documented beside the failed creation, with an injected failure in the tests. A5, A11, A14, A15 and B21 are dropped. Not chosen: documenting or fixing the others.

Full code audit of 2026-11-29 at commit 666245b (consult rounds 20261129-013607-b62b and its sibling area rounds; sol, hydrogen, fable, argon). Each finding below was checked against the code by a separate agent; check it again on the current head first. Probe programs named below were temporary and are not in the repository.

### A4. PLAUSIBLE, low. Failed kqueue updates are ignored
- Where: `c/term.c:157-163` (`record_caught` drops `kevent`'s result).
- Scenario: `EV_ADD` of SIGTERM fails; `posted >= 0` looks usable, and a SIGTERM sent to a stopped job is not seen by `reenter`, which stops it again. Or `EV_DELETE` of a newly ignored signal fails and a stale record later ends the process. Unproven: that either call can fail on a valid kqueue (only ENOMEM for the add is conceivable; a delete of an existing note has no known failure). The doc's "not covered" names only "a kqueue that could not be made".
- Fix: on an error other than ENOENT for a delete, close `posted` and set -1.
- Test: inserted `kevent` failure per change.
- Models: T-sol.

### A5. CONFIRMED, very low (nit). Alternate stack of a foreign thread is never freed
- Where: `c/term.c:433-443` ("Never freed").
- Scenario: a pthread not made by Lean calls `installHandlers` and exits; 128 KiB (SIGSTKSZ) leak per such thread. Needs foreign threads calling into Lean repeatedly; none known.
- Fix: one sentence in `installHandlers`' doc; a TSD destructor is not worth it.
- Test: none.
- Models: T-sol.

### A11. PLAUSIBLE, low. `posted` is stale in a forked child
- Where: `c/term.c:151,167,460`.
- Scenario: a child forked after `installHandlers` calls `installHandlers` or `reenter` without exec. The kqueue is not inherited (probed: EBADF), so `posted` names a closed or reused number; if reused by another kqueue, signal filters are added to it and its events drained. Unproven/unreached: the library says no fork and a forked Lean runtime is not supported.
- Fix: remember the making pid and remake when it differs, or leave it.
- Test: C-level fork job.
- Models: T-hydrogen.

### A14. PLAUSIBLE, negligible. `forward`'s fallback `raise` could loop
- Where: `c/term.c:508-512,570`.
- Scenario: `pthread_kill` fails while `forward` is installed; the raised signal pends under the full mask and reruns `forward`. The loop follows from the code; unproven that `pthread_kill` can fail there (the target holds `exec_lock` inside the call while `forward` is installed; only a child forked in that window has no such thread).
- Fix: delete the fallback, or leave.
- Test: none.
- Models: T-fable.

### A15. PLAUSIBLE, negligible (docs). `reenter`'s errno 1 collides with "not entered"
- Where: `c/term.c:274`.
- Scenario: `tcsetattr` fails EPERM (1) and reads as "not entered". No macOS path giving EPERM is known. The `leave` half is false: `leave` returns 0 when not entered, so 1 there is only an errno.
- Fix: one doc sentence or nothing.
- Models: T-fable.

### B21 PLAUSIBLE (practically unreachable), nit: `lockHanded` may fail with the lock taken
- Where: `c/lock.c:51-53`.
- Unproven: that `fcntl(fd, F_SETFD, FD_CLOEXEC)` can fail right after `fstat` and `flock` succeeded on the same descriptor; only another thread closing `fd` meanwhile would do it.
- Fix: a doc sentence at most. Test: none worth it.
- Models: sol S6, fable F8.

Check: `lake test`.
