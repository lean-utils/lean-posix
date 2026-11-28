lean-posix: reenter can end the process for a signal sent while installHandlers left it ignored

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): record in the kqueue only the signals that got the handler, updated at each install. Not chosen: keeping the documented limit.

Found in item hkwdnc (consult round 20261128-195040-7e30, fable; read in `c/term.c`, not reproduced). `watch_posted` registers every signal of `ending[]` with EVFILT_SIGNAL, which macOS's kqueue(2) documents as recording a signal that is ignored too, and `ends` judges by the action at the time of the check. Since item hkwdnc, SIGPIPE stays ignored after `installHandlers` in a Lean program. So a write to a closed pipe, then `defaultPipe`, then `termCtl (.reenter mouse)` with no `installHandlers` between would end the process for the earlier SIGPIPE. `TermOp`'s doc comment states the general limit ("a signal the program ignored or caught elsewhere and later gave back its default or this handler ... ends the process at the next `reenter`").

Check: a `lake test` job that does those steps stays alive after `reenter`.
