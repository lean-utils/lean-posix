lean-posix: a spawn whose wait for the exec fails reports the same stage as one that ran nothing

Question: should a failed wait after the helper was let go on have a spawn failure stage of its own?
Options: a distinct stage meaning the program may have started | keep `the result pipe` and its documented meaning

In `await_exec` (`c/spawn.c`), when the waiting `kevent` fails after the go byte was written, the helper's process is killed and the result is `the result pipe` with the errno, as for a failed kqueue, watch or write, where no program ran. A caller cannot tell whether the program may have had effects, and processes the program made are not ended. Documented in `Posix/Spawn.lean` and decision 0008. A distinct stage is a public contract change of `SpawnFailure` (consumers pin this library).
