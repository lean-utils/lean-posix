lean-posix: a `leave` whose restore fails has left the screen, which still counts as entered

Decided by user 2026-11-29 (round 20261129-021553-b066): when an explicit `.leave` fails to restore the mode, write nothing, return the errno and keep the saved state; the paths that end the process still write the leave sequence; update the doc comment and the `leave-refused` jobs, including a hand-over after a failed leave. Not chosen: keeping the write.

Found by fable (round 20261129-010950-9687) in item jkzky7; read from the source, the successor case not run.
`c/term.c`, `leave`: `leave_seq` is written before `tcsetattr(..., &saved)`; a failed restore keeps `on` set (docs/decisions/0011), so the terminal is on the main screen with the mouse off while the full screen counts as entered. `termCtl .handOver` then gives 0, and a successor that takes it draws on the main screen unless it enters again (`takeHanded` writes nothing). The next successful `leave` or handler writes `leave_seq` a second time. Stated in `TermOp.leave`'s doc comment.
Item 7rg2bc moves the restore before the write; it has to decide what is written when the restore fails (a handler or a background `leave(0)` still has to leave the screen).
Check: `lake test`, the `leave-refused` jobs of `Tests/term_job.c`.
