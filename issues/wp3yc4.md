lean-posix: no test reaches the kqueue that reenter makes when installHandlers could not

Seen in item gcygzj (consult round 20261129-012534-088c, fable): `reenter_screen` in `c/term.c` calls `watch_posted` when `posted` is still -1, which registers the signals the last `installHandlers` gave the handler. Every job of `Tests/term_job.c` that calls `reenter` calls `installHandlers` first, and none makes `kqueue()` fail there, so that path runs in no test.

Check: a `lake test` job whose `kqueue()` fails once inside `installHandlers` (inserted as `Tests/exec_signal.c` refuses other calls), in which a later `reenter` records a signal that has the handler.
