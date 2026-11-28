lean-posix: signalAuditToken can say EPERM for a signal that meets an exec, which its doc and AuditToken's retry recipe do not allow for

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): only correct the doc comments of `signalAuditToken` and `AuditToken`. Not chosen: sending once more inside `signalAuditToken`.

Found by a probe in item 4cxhy4 on macOS 27.2 arm64: `proc_signal_with_audittoken` said EPERM for about 1 in 10 000 sends to a child of the caller that executed itself again and again; the next token lookup succeeded, and in 10 of 10 cases the same token sent again at once said ESRCH. `Posix/Process.lean` `signalAuditToken` says EPERM means the process is not the caller's to signal, and `AuditToken`'s recipe for an unreaped child ends its loop at any errno of the signal but ESRCH, so a caller following it can give up on a child it may kill. `docs/decisions/0007-kill-session-by-token.md`. The cause was not read in any kernel source.
