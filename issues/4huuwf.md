lean-posix: a signal set to ignored on another thread during installHandlers can get the handler

Question: should lean-posix serialize its own changes of signal actions with `installHandlers`?
Options: keep the documented rule that no other thread changes those actions during the call | one lock in the library's C around every change of an action

Found in item hkwdnc (consult round 20261128-195040-7e30, sol and fable; read in `c/term.c`, `set_handlers`). It reads a signal's action with `sigaction` and then installs the handler in a second call. An ignore set by another thread between the two is overwritten, and a default put back between them (`defaultPipe`) leaves the signal with no handler. `TermOp`'s doc comment in `Posix/Term.lean` says no other thread may change those actions during the call. A lock in the library would not cover changes made by other C code.
