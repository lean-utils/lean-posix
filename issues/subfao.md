lean-posix: `saved` can be written again while an ending handler on another thread still reads it

Question: what becomes of this proposal?
Options: drop it here, merged into alityj | keep it as a proposal

Was asked: what should be done about a handler reading `saved` while a later `enter` or `take` writes it?
Offered: record it as part of the accepted limit eqihuw and state it in the doc comment | write each new terminal into a slot no handler can be reading, then publish the slot | drop it

Raised by sol, hydrogen and fable in consult round 20261129-103858-49f1 (item iugcvy). Checked by reading `c/term.c`, not run.
A handler on thread B passes `entered()` in `leave` and has not returned from `tcsetattr(..., &saved)`. Thread A then calls `leave` (clearing `on`) and `enter` (`tcgetattr(..., &saved)`), or `takeHanded` (`memcpy` into `saved`). B reads `saved` while A writes it, a data race that release and acquire on `on` do not prevent; B's later `set_entered(0)` can also clear what A just set (it matters only if B's `raise` returns). The bytes are normally the same, since A's `leave` has just restored `saved`; they can differ after a hand-over or when the terminal was changed from outside.
The accepted limit eqihuw (an ending signal handled on another thread during a terminal change can leave the terminal raw) covers the order of the mode changes, not this rewrite of `saved`. Item xw3g5g serialises the calls of `lean_posix_term_ctl` only: no signal path takes its mutex. Item alityj states the accepted limits.
Check: `lake test`.
