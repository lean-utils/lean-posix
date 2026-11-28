lean-posix: a background enter gives 1 after `fg` instead of entering

Question: should `enter` retry its change of mode when it fails with EINTR after a stop by SIGTTOU?
Options: retry only while SIGTTOU is at its default and unblocked, ending the process first for a recorded ending signal | keep reporting 1 and leave the retry to the caller | share `reenter`'s mode-setting code, so SIGTTOU is forced to its default and a background `enter` always stops

Found in item ldk3yp (commit 77f074d on branch rr2/ldk3yp). `enter` in a background process group stops in `tcsetattr`; once continued the call fails with EINTR, so `enter` gives 1 although the process may be in the foreground by then (`c/term.c`, `enter_screen`; `Posix/Term.lean`, `TermOp.enter`). The scenario `enter-background` (`Tests/term_job.c`) asserts this: `lake test` at 77f074d prints `ok   enter in the background stops by SIGTTOU, having written nothing, gives 1 once continued, and goes through when called again in the foreground`. Before the fix (tests added to 263be28) the same call gave 0 with the terminal canonical: `lake test` printed `ICANON is clear after enter`. A program started with `&` and then brought forward therefore now sees `enter` fail.

Design round 20261128-193922-0323 split: sol chose to report 1 (a retry has no acknowledgement that the interruption cleared, and spins with a caught SIGTTOU); fable chose the first option (the EINTR with SIGTTOU at its default means a stop ended by SIGCONT; retry only then, so a caught SIGTTOU cannot spin).

A retry also has to settle: `saved` was read in the background before the stop, so it can hold the shell's own modes (read it again before the retry, or not); a retry without `end_if_sent` can stop the process again before another thread ran an ending signal's handler. The scenario `enter-background` then changes with this decision.
