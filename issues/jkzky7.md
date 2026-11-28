lean-posix: `leave` drops the terminal as found when restoring it fails

Question: what should `leave` do when its `tcsetattr` that puts the terminal back fails?
Options: report it and keep the terminal as found, so a later `leave` or signal can restore it | retry an EINTR after a stop as `reenter` does and report other failures | keep ignoring it and document that the terminal can stay raw

`c/term.c` at 77f074d, `leave`: `if (restore) tcsetattr(STDIN_FILENO, TCSANOW, &saved);` ignores the result and then sets `on = 0`, and `lean_posix_term_ctl` gives 0 for `leave`. So after a failure the terminal stays raw, the next `enter` reads that raw mode as the terminal as found, and no handler restores it. One way to fail: `leave` called in the background stops by SIGTTOU, and the call fails with EINTR once continued (measured for `enter`'s `tcsetattr` in item ldk3yp; for `leave` seen by reading the code only, not reproduced). Any report changes the public contract (`TermOp`: "the other ops always give 0").
