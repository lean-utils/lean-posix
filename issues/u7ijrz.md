lean-posix: signal a process by its audit token, so a kill cannot reach a process that took a reused pid (probe first)

For rr2's item 7vebdh (investigation done by rr2's coordinating session on 2026-11-15, consult round 20261115-162029-b68b, sol; argon failed on its quota).
Found on this machine (macOS 27.2, Command Line Tools SDK): usr/include/libproc.h declares `proc_signal_with_audittoken(audit_token_t *, int sig)`, `proc_terminate_with_audittoken` and `proc_signal_delegate`, without availability macros. mach/task_info.h has TASK_AUDIT_TOKEN, and mach/mach_traps.h declares task_name_for_pid. An audit token carries the pid and a pid version, so a signal sent by token could be refused for a process that took a reused pid. None of this is verified yet.
First a probe, with disposable children and pipe acknowledgements, bounded by process count (no time-based waits):
1. A live token's signal succeeds.
2. A token with only the pid version altered is refused with ESRCH.
3. Check whether the token taken before exec still names the process after exec.
4. A stale token after the reap is refused.
5. When the pid is observed reused, the stale token is refused and the new process survives. If the bounded count runs out first, the result is inconclusive, not a pass.
6. Find out which ways of acquiring a token work for an unsigned same-user binary: task_name_for_pid plus task_info(TASK_AUDIT_TOKEN), and proc_pidinfo(PROC_PIDUNIQIDENTIFIERINFO).
Only if the probe passes, add the opaque API `selfAuditToken`, `processAuditToken` and `signalAuditToken : AuditToken → Signal → IO (Except Errno Unit)`, with no silent fallback to a signal by pid.
Limits to state next to the API: a token is an identity, not an authority; persisted tokens need the boot identity beside them, as a pid version does not survive a reboot. It does not make ending a whole session atomic: members can fork or leave between enumeration and signal, and a recycled session id can name the wrong session (rr2's igevf2, merged into 7vebdh).

Approved 2026-11-26 for Next by rr2's coordinator and the models (rr2 rounds 20261126-002708-02bb: sol, hydrogen A and B; 20261126-002708-aaea: fable; all four), as the owner delegated rr2's open questions the same day (rr2 item 7vebdh) and said all these repositories are the owner's to change. Probe first and stop unless all three unknowns verify: the kernel resolves the token to one process atomically, token access works for an unsigned binary, and behaviour across exec; test with a stale token of an exited child expecting ESRCH, not by racing.

Audit of 2026-11-28 (round 20261128-162911-2f59: sol, fable; facts for the run, no change of scope).
A scratch C probe on macOS 27.2, an ad hoc signed same-user binary, disposable children and pipe acknowledgements, observed:
- `task_name_for_pid` plus `task_info(TASK_AUDIT_TOKEN)` gave a live child's token; it failed (kr 5) for pid 1 and for a zombie child.
- `proc_signal_with_audittoken` returned the errno value itself (errno held the same value), 0 on success.
- Signal 0 was refused with EINVAL (22) even for a live token, so a refusal test must send a real signal (SIGWINCH, ignored by default, was used), and the API cannot offer an existence check by signal 0.
- An altered pid version: ESRCH. An altered euid field: success, so a token is compared by less than all its fields.
- exec raised the pid version by one: the pre-exec token got ESRCH, a token taken again worked.
- A zombie got ESRCH (`kill(pid, 0)` gave 0 for it); a reaped child's token got ESRCH.
- `proc_pidinfo` flavor 17 returned 56 bytes with the same pid version at offset 32; the public SDK headers declare no such flavor.
- `kern.bootsessionuuid` was readable.
Not checked: that the kernel resolves the token and delivers to one process object (needs the XNU source, a probe cannot show it), a signal refused with EPERM, step 5 (observed pid reuse), an exit watch across exec.
What the design must cover:
- Looking a token up by pid is itself by pid: take the token, then check the identity (start time, session), then signal by token. An unreaped own child needs no check.
- A token taken before an exec is stale: the spawn record is written by the helper before its `execve` and cannot carry a usable token; say who takes and stores the token after exec, also after `execResume`.
- A token names one process: it covers no process group (`kill` and `killNow` with a negative pid, which is what rr2's 7vebdh signals) and no session.
- A persisted token needs the boot identity beside it.
