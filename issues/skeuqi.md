lean-posix: a signal another thread is handling when execResume's execv ends that thread is lost

Question: should the window in which a successful execv loses a signal another thread was given be narrowed further?
Options: one atomic state that the handler and execResume take in turn, the handler deferring the signal during the execv | keep the documented limit | block the signals in every thread before the execv

Found by consult rounds 20261128-170609-8add and 20261128-173150-9be4 (sol and
fable), from reading `c/term.c`; not reproduced. Item 3pbobp forwards a signal
another thread is given to the thread in `execv` (`lean_posix_exec_resume`).
Still lost: a signal a thread was given and had not sent on, or whose handler had
not made its first store, when the `execv` ends that thread; and, for a signal
the calling thread had blocked before the call (not forwarded), its handler on
another thread started after the `ending_by` read, which may leave the terminal
restored halfway while the successor takes it as raw. fable's design: `handler`
and `execResume` take one atomic state by compare-and-swap; a handler that loses
stores the signal and sends it to the exec thread without touching the terminal,
and a failed `execv` ends the process for it. It still leaves a handler cut
before its swap. Stated in `execResume`'s doc comment.
