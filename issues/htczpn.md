lean-posix: killSession's exit watch can hold another process than the one signalled when a pid passes between the watch and the token

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): take the token first, then watch, check `getsid` and signal. Not chosen: keeping the order and the stated limit.

From item 4cxhy4's review (round 20261128-193012-7ac1, sol and fable). `c/process.c` `kill_round`: the watch attaches to A, A exits, B in the same session takes the pid before the token is taken; B is signalled, but A's queued exit ends the wait, so the round goes on before B has exited, `killed` may count B twice, and a child B was forking could be missed by a last listing. It needs the pid space to go round between two calls; the kill by pid had the same wait. With the token taken first, a signal by it that succeeds means its process held the pid when the watch was made.
