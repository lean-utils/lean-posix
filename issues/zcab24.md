lean-posix: the inline expressions left in the tests and Diag write declarations and constants by hand, unchecked

Question: should the remaining `@[extern c inline]` expressions in `Tests/Main.lean` and `Diag/SpawnStress.lean` move into C files that include the SDK's headers?
Options: move them into C files with the SDK's headers | leave them and keep the note in AGENTS.project.md

Found while doing 7jmon7, which deleted `c/abi.c` and moved only the four test externs that relied on its assertions (`noRestart`, `dispositionRaw`, `blocked`, `blockSignal`) into `Tests/support.c`. The others carry hand-written function declarations, and some write macOS constants and layouts that nothing checks against the SDK: in `Tests/Main.lean`, `highCopy` (F_DUPFD as 0), `setNonblock` (F_GETFL 3, F_SETFL 4, O_NONBLOCK 4) and `inFlock` (thread-state and thread-info flavors, buffer sizes, run state 3, system call 131); in `Diag/SpawnStress.lean`, `getpwuid_r` with a hand-sized `struct passwd` buffer. `AGENTS.project.md`, "Trust, effects and failure", says so. This is what the dropped item l7upxo left for the files outside `Posix/`; the library's consumers link none of it.

Check for the first option: `lake build`, `lake test` and `lake build spawnstress` green, and no `extern c inline` left in the repository.
