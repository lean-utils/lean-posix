lean-posix: signalAuditToken can say EPERM for a signal that meets an exec, which its doc and AuditToken's retry recipe do not allow for

Question: should signalAuditToken itself send once more by the same token after an EPERM, as killSession does?
Options: send once more inside signalAuditToken and say so in its doc | only correct the doc comments of signalAuditToken and AuditToken | stale: drop or merge it, settled by a listed commit

Written by a run based on dac7e22e7da9, before queue commits on main (item linfms): its claims may already be false, so rely on none of them until this is decided, and name the commit that settled it when the decision is to merge or drop it, after the queue commits listed here:
- f81fedecd081 issues: decide nmmuhi lean-posix: killSession can end a later session that took the number, in windows its leader check does not cover (dropped)
- 04125a7433b9 issues: decide adu5o3 lean-posix: killSession cannot end a session whose leader belongs to another user, this user's members included (dropped)
- 564730aea844 issues: decide prrsic rr2: move the lean-posix pin to the process identity: read the lpr3 record and call killSession with the leader's identity (dropped)
- 00880febda96 issues: decide 3llfb4 lean-posix: push main and the pin/<sha12> tag of svjnfu to origin after its integration (dropped)

Found by a probe in item 4cxhy4 on macOS 27.2 arm64: `proc_signal_with_audittoken` said EPERM for about 1 in 10 000 sends to a child of the caller that executed itself again and again; the next token lookup succeeded, and in 10 of 10 cases the same token sent again at once said ESRCH. `Posix/Process.lean` `signalAuditToken` says EPERM means the process is not the caller's to signal, and `AuditToken`'s recipe for an unreaped child ends its loop at any errno of the signal but ESRCH, so a caller following it can give up on a child it may kill. `docs/decisions/0007-kill-session-by-token.md`. The cause was not read in any kernel source.
