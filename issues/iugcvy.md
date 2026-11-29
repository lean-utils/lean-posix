lean-posix: take sets `on` after copying `saved` with no ordering the handler on another thread can rely on

Decided by user 2026-11-29 (round 20261129-013607-b62b): do it: publish the saved terminal to the handlers with an ordering they can rely on (a C11 release store and acquire load), with no contract change.

Found while doing item zszqle; read from the source, neither run nor checked in the generated code.
`c/term.c`, `take`: `memcpy` into the non-volatile `saved`, then the plain store `on = 1` to a `volatile sig_atomic_t`. Neither the C compiler nor arm64 is bound to keep that order, so a handler running on another thread during `takeHanded` (handlers installed first, as rr2-view's `--resume` does when its constructor could not take the terminal) could see `on` set and read a `saved` not yet written. `enter_screen` has calls to `tcsetattr` between the two writes; `take` has nothing.
Check: `lake test`.
