lean-posix: `leave` drops the terminal as found when restoring it fails

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): `leave` reports the failure and keeps the terminal as found, so a later `leave` or signal can restore it. Not chosen: retrying an EINTR; ignoring the failure.

`c/term.c` at 77f074d, `leave`: `if (restore) tcsetattr(STDIN_FILENO, TCSANOW, &saved);` ignores the result and then sets `on = 0`, and `lean_posix_term_ctl` gives 0 for `leave`. So after a failure the terminal stays raw, the next `enter` reads that raw mode as the terminal as found, and no handler restores it. One way to fail: `leave` called in the background stops by SIGTTOU, and the call fails with EINTR once continued (measured for `enter`'s `tcsetattr` in item ldk3yp; for `leave` seen by reading the code only, not reproduced). Any report changes the public contract (`TermOp`: "the other ops always give 0").
