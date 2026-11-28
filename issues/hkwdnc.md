lean-posix: installHandlers keeps a signal that is ignored ignored, so writeAll to a gone reader says EPIPE

Requires: none

Found in the audit of 2026-11-28 (round 20261128-164615-371e, fable; checked by reading `c/term.c` at 4005f4e; check it against the result of item wd54aa first). `install` replaces the disposition of every signal in `ending[]` without reading the old one. SIGPIPE is in the list: after `termCtl .installHandlers`, `writeAll` to a pipe whose reader is gone ends the process by SIGPIPE, against its doc ("EPIPE when the reader is gone, as Lean ignores SIGPIPE"), and a child spawned afterwards has SIGPIPE at its default, against `Posix/Spawn.lean`'s module doc. SIGINT, SIGQUIT and SIGHUP that a shell set to ignored (`&`, `nohup`) are overridden the same way.
Fix: `install` skips a signal whose handler is SIG_IGN, and `TermOp`'s doc says so.
Check: `lake test`: with SIGPIPE ignored, install, write to a closed pipe, get EPIPE.
