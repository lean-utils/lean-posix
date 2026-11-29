lean-posix: take sets `on` after copying `saved` with no ordering the handler on another thread can rely on

Question: should `take` in c/term.c order its write of `saved` before `on` with a release fence the handler pairs with?
Options: make the store of `on` a release and the handler's load an acquire | leave it and state it in the doc comment

Found while doing item zszqle; read from the source, neither run nor checked in the generated code.
`c/term.c`, `take`: `memcpy` into the non-volatile `saved`, then the plain store `on = 1` to a `volatile sig_atomic_t`. Neither the C compiler nor arm64 is bound to keep that order, so a handler running on another thread during `takeHanded` (handlers installed first, as rr2-view's `--resume` does when its constructor could not take the terminal) could see `on` set and read a `saved` not yet written. `enter_screen` has calls to `tcsetattr` between the two writes; `take` has nothing.
Check: `lake test`.
