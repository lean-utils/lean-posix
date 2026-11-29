lean-posix: a `leave` whose restore fails has left the screen, which still counts as entered

Question: should a `leave` whose restore of the mode fails still have written what leaves the screen?
Options: write nothing then, settled with the restore-first order of item 7rg2bc | keep the write and the documented state

Found by fable (round 20261129-010950-9687) in item jkzky7; read from the source, the successor case not run.
`c/term.c`, `leave`: `leave_seq` is written before `tcsetattr(..., &saved)`; a failed restore keeps `on` set (docs/decisions/0011), so the terminal is on the main screen with the mouse off while the full screen counts as entered. `termCtl .handOver` then gives 0, and a successor that takes it draws on the main screen unless it enters again (`takeHanded` writes nothing). The next successful `leave` or handler writes `leave_seq` a second time. Stated in `TermOp.leave`'s doc comment.
Item 7rg2bc moves the restore before the write; it has to decide what is written when the restore fails (a handler or a background `leave(0)` still has to leave the screen).
Check: `lake test`, the `leave-refused` jobs of `Tests/term_job.c`.
