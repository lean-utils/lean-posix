lean-posix: a `leave` on another thread waits while a `termCtl` call is blocked in a write

Question: what becomes of this proposal?
Options: drop it and keep the documented behaviour | keep it as a proposal

Was asked: should a `leave` on another thread keep waiting behind a `termCtl` call that is blocked in a write to the terminal?
Offered: keep it waiting and state the limit in the contract, as it stands | design a way for `leave` to restore the terminal while another call is blocked in a write

Item xw3g5g (decided by the user, round 20261129-021553-b066) put one mutex around the whole dispatch of `lean_posix_term_ctl` (`c/term.c:642`, held at `c/term.c:649-665`). `write_screen` (`c/term.c:228-237`) writes while it is held, for as long as the terminal does not accept the bytes, and, until item svv533 is done, repeats the write in the background under TOSTOP with SIGTTOU caught. Before the mutex a `leave` on a second thread could restore the mode and clear the "entered" flag meanwhile, which ends that loop; now it waits for the first call to return. The doc comment of `termCtl` states this (`Posix/Term.lean:278-283`). Ending signals are not affected: no signal path takes the mutex.

Found by reading the code and by the consult reviews of the change; no test runs a `leave` against a blocked write. The two-threads scenario of `Tests/term_job.c` shows only that a second call waits while the first is held in `tcsetattr`. svv533 removes the background-TOSTOP loop, not the blocked write.

The second option changes the settled design (the mutex over the whole dispatch), so it needs the user.
