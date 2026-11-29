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

Decided by the coordinator and the models 2026-11-29 (round 20261129-141600-d7cf, on the owner's order to decide everything with the models): establish what the non-blocking opens give on a leased or dataless file, then state or dismiss it (kvpc6e, 77r67w); appendLine refuses more than INT_MAX bytes with EINVAL before opening anything (dokptu).

## Merged from item kvpc6e: lean-posix: a leased regular file may fail the non-blocking open of readAt and readFileAt

Was asked: how should the possible effect of a file lease on `readAt` and `readFileAt` be handled?
Offered: establish what the open gives with a process that may take a lease, then decide | open a regular file again without O_NONBLOCK after EAGAIN | state in the doc comments that a leased file may give EAGAIN

Item u3tzui added `O_NONBLOCK` to both opens (`c/fd.c` `open_to_read`), as its text asked. Diff review round 20261129-080607-315f (fable) raised that an open which has to break a file lease (`fcntl` `F_SETLEASE`) may return EWOULDBLOCK under `O_NONBLOCK` where it waited before; `readAt` would then give no bytes for a regular file, and `readFileAt` `.error 35`. This is NOT established.

Checked on macOS 27.2: the SDK's `sys/fcntl.h` defines `F_SETLEASE` (106); a C probe as an ordinary user got EPERM (errno 1) for a read and a write lease on its own file, opened read-only and read-write, so the conflict could not be produced. No text about leases was found in `man 2 fcntl` or `man 2 open`. In XNU's published sources (main), the parts of `vfs_vnops.c`'s `vn_open_auth` read verbatim show no lease break; the function that breaks a lease was not found in the parts read.

Check: the evidence for what such an open gives, then a test of the chosen behaviour where it can be produced; `lake test`.

## Merged from item 77r67w: lean-posix: a non-blocking open may fail openEvents and watch where it waited before

Was asked: how should a possible failure of the non-blocking open of `openEvents` and `watch` on a leased or dataless file be handled?
Offered: establish it together with item kvpc6e, then decide | state in the doc comments that such a file may give EAGAIN

Raised by diff review round 20261129-081531-101c (fable) of item yn3kcg, whose commit 4dd6f68 added `O_NONBLOCK` to `c/kqueue.c` `open_events`, as its text asked. NOT established: that an open which must break a file lease, or fetch a dataless (File Provider) file, returns EWOULDBLOCK under `O_NONBLOCK` where it waited before. Neither was produced or looked up in that item. Item kvpc6e records what was checked about leases for `readAt` and `readFileAt`.

Check: the evidence for what such an open gives, then a test of the chosen behaviour where it can be produced; `lake test`.

## Merged from item dokptu: lean-posix: appendLine of 2 GiB or more writes nothing

Was asked: should appendLine write such bytes in pieces of at most 2^31-1?
Offered: write in pieces and say that such an append is several writes | refuse it with a documented EINVAL before opening anything

Seen in item bohdj3 (not among its audit findings): `c/fd.c`, `lean_posix_append_line`, passes all that is left (`left`, the bytes and the newline put before a cut line) to one `write`. macOS refuses a write of more than INT_MAX bytes with EINVAL (bohdj3's probe on commit 649e4fb: `writeAll` of 2^31+1 bytes to a file gave 22 with nothing written; `appendLine` itself was not probed, its path is by reading). So `appendLine` gives `.error 22` for such bytes, after it may have made the file, against its doc comment in `Posix/Fd.lean` ("past any EINTR and short write"). The doc comment also says the bytes go "as one buffer"; pieces are several appends, which another writer without the caller's lock can come between, as after any short write.

Check: `lake test`.
