lean-posix: killSession's exit watch can hold another process than the one signalled when a pid passes between the watch and the token

Question: should kill_round take the audit token before it watches the exit, in place of the decided order watch, token, getsid, signal?
Options: take the token first, then watch, check getsid and signal | keep the order and the stated limit | stale: drop or merge it, settled by a listed commit

Written by a run based on dac7e22e7da9, before queue commits on main (item linfms): its claims may already be false, so rely on none of them until this is decided, and name the commit that settled it when the decision is to merge or drop it, after the queue commits listed here:
- f81fedecd081 issues: decide nmmuhi lean-posix: killSession can end a later session that took the number, in windows its leader check does not cover (dropped)
- 04125a7433b9 issues: decide adu5o3 lean-posix: killSession cannot end a session whose leader belongs to another user, this user's members included (dropped)
- 564730aea844 issues: decide prrsic rr2: move the lean-posix pin to the process identity: read the lpr3 record and call killSession with the leader's identity (dropped)
- 00880febda96 issues: decide 3llfb4 lean-posix: push main and the pin/<sha12> tag of svjnfu to origin after its integration (dropped)

From item 4cxhy4's review (round 20261128-193012-7ac1, sol and fable). `c/process.c` `kill_round`: the watch attaches to A, A exits, B in the same session takes the pid before the token is taken; B is signalled, but A's queued exit ends the wait, so the round goes on before B has exited, `killed` may count B twice, and a child B was forking could be missed by a last listing. It needs the pid space to go round between two calls; the kill by pid had the same wait. With the token taken first, a signal by it that succeeds means its process held the pid when the watch was made.
