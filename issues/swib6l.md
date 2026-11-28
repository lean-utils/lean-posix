lean-posix: installHandlers leaves the terminal unrestored when abort or a fault meets an ignored signal

Question: should `installHandlers` install its handler for SIGABRT and the fault signals (SIGILL, SIGTRAP, SIGFPE, SIGBUS, SIGSEGV) even when it finds them ignored?
Options: install for those and keep every other ignored signal ignored | keep every ignored signal ignored, as documented now

Found in item hkwdnc (consult round 20261128-195040-7e30, fable). Since that item, `set_handlers` in `c/term.c` skips every signal of `ending[]` whose action is SIG_IGN, as the item asked; before it, each got the handler. A probe on macOS 27 (a C program, the signal set to SIG_IGN in a forked child): `abort()` with SIGABRT ignored ended the child by signal 6; a write through a null pointer with SIGSEGV ignored had not ended the child after 60 s, when it was stopped. So a program started with such a signal ignored now keeps the terminal raw when `abort` ends it, or hangs in the fault as it would without `installHandlers`. `TermOp`'s doc comment in `Posix/Term.lean` states this limit. How often a parent ignores these signals was not checked.

Check for the first option: a `lake test` job that starts with SIGABRT ignored, installs, enters the full screen and aborts ends with the screen left.
