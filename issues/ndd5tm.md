lean-posix: a helper that dies before greeting can keep a spawn waiting for a foreign holder of the result pipe

Question: should trySpawn watch the helper's exit while it reads the greeting?
Options: watch the exit during the greeting read | keep it as a stated limit

Present before item hnqfnr and left open by it. `spawn_ctty` in `c/spawn.c` reads the 8-byte greeting with a blocking `read_upto` that ends only with the greeting or the result pipe's end. A helper that dies before greeting, while a process another thread started holds the write end (a spawn outside the library's lock, or a fork, between `pipe` and `FD_CLOEXEC`), keeps the spawn waiting for that process. Stated in `docs/decisions/0008-exec-acknowledged.md` (Consequences) and in `Posix/Spawn.lean`. No test forces it. The item "Needs a decision" that hnqfnr mentions for stated limits may already ask this; merge if so.
