lean-posix: Posix.exec with an empty argv passes NULL to execvp

Requires: none

Found in consult round 20261114-182759-0d48 (argon) on vq7btc; it was the same before that change. `lean_posix_exec` in `c/process.c` calls `execvp(v[0], v)` with `v[0] == NULL` when `argv` is empty, which POSIX leaves undefined (EFAULT or a crash). The doc comment does not say what an empty `argv` does. Fix: refuse it without calling execvp (perror-style message after `what`, then return, as on other failures). Check: a test that `exec #[] "x"` returns and prints the message.
Added from round 20261128-164615-371e (sol): the same function writes through an unchecked `malloc`; report ENOMEM under `what` in the same change.

Decided by the coordinator and the models, 2026-11-28 (round 20261128-165203-476c: sol, fable): refuse an empty `argv` with the message and return, as on other failures. Not chosen: documenting it as a precondition.
