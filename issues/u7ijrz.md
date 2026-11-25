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
