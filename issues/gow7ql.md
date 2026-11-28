lean-posix: an audit token kept for 2^32 forks and execs can match a later process

Question: is it enough to state that a token's 32-bit pid version goes round, or should a holder of an old token be made to check the process again?
Options: keep the stated limit | have `signalAuditToken` refuse a token whose process start differs from the one recorded when it was taken (a second lookup by pid, not atomic with the signal)

From lean-posix item u7ijrz. The kernel compares a token's pid and pid version only (`psignal_by_audit_token`, `proc_find_audit_token` in `bsd/kern/proc_info.c`, read in xnu-12377.121.6). The version is a 32-bit counter for the whole system, advanced by forks and execs, so after 2^32 of them in one boot a kept token whose pid is held again with the same version would signal that other process. Stated in the `AuditToken` doc comment (`Posix/Process.lean`); not provoked. Raised by sol and fable in round 20261128-175046-8bd8.
