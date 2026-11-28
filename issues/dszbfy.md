lean-posix: `enter` and `reenter` report success when writing the screen fails

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): finish short and interrupted (EINTR) writes only; the public results of `enter` and `reenter` do not change. Not chosen: reporting a failed write, which changes `termCtl`'s contract (still open).

Item ldk3yp's finding named failed `write`s beside the failed `tcsetattr`; its fix text asked only for the latter, so this part is open. `c/term.c` at 77f074d: `write_enter` casts every `write` to `(void)`, as do `enter_screen`'s `mouse_off_seq` and `reenter_screen`'s `cancel_seq` writes, and both functions then return 0. `Posix/Term.lean`, `TermOp.enter`, says: "A failed write of the screen is not reported". Seen by reading the code; not reproduced by a run. Either reporting option changes the public contract of `termCtl`.
