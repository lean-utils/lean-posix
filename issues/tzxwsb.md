lean-posix: watchSession's dir as an Option

Question: Drop this item, merged into fqhwlg, so consumers move their pins once?
Options: drop it | keep it

Found while doing x3fn73 (commit df0d368). `openEvents` now returns `Except UInt32 UInt32`, but `watchSession (pid fd dir : UInt32)` still takes "no directory" as a number with the high bit set (0xffffffff), a raw encoding a caller must know (Posix/Kqueue.lean, `watchSession`'s doc comment; Tests/Main.lean passes 0xffffffff twice). Taking `dir : Option UInt32` would make the caller write `(← openEvents p).toOption` instead of mapping an error to a sentinel. Public signature change: each consumer (rr2, rr, lean-tui) moves its pin in its own queue. Check: lake test.
