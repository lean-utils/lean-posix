lean-posix: processAuditToken could say EPERM of a live child of the same user that execs

Question: what should `processAuditToken` say when both lookups of a live process are refused, given that an exec can be met as a refusal?
Options: keep EPERM and the stated limit (a caller fails closed: no signal is sent) | say EAGAIN when `proc_pidinfo` shows the caller's own effective and real user (a sandbox's lasting denial would then invite retries for ever)

From lean-posix item u7ijrz. `lean_posix_process_audit_token` (`c/process.c`) says EPERM only when `task_name_for_pid` refused both attempts. A probe of 15.8 million lookups of a child that did nothing but exec (macOS 27.2) saw single refusals (369 in one run) and never two in a row; the source read does not rule two out. A caller following the retake loop in the `AuditToken` doc comment would then end with EPERM and leave the child unsignalled, with an error to report.
