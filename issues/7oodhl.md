lean-posix: kqSetup's errno does not say which watch failed, nor whether SIGWINCH is watched

Question: should `kqSetup` give a result per watch (stdin, SIGWINCH, SIGCONT) instead of the first errno?
Options: keep the first errno, as item fqhwlg asked | give one result per watch

Seen at 06eb35d (`Posix/Kqueue.lean`, `kqSetup`'s doc comment): EBADF (9) comes both for stdin closed, with the signals then watched, and for a kqueue that is not open, with nothing watched. A full-screen program cannot tell from it whether resizes will arrive. Raised by both models in round 20261128-205600-62e1. lean-tui's `Tui/Term.lean:59` (at 5d4fdd54f57a) is `def watch (kq : UInt32) : IO Unit := Posix.kqSetup kq`, so it has to choose what to do with an error when it moves its pin; settling this before publication spares it a second change.

Check: `lake test`.
