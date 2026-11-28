lean-posix: killSession may report an execing member as refused and leave it running, after two EPERM in a row

Question: should killSession refuse a member only after EPERM in more than one round?
Options: leave it stated, as neither double refusal was seen | list it again and refuse it only when a later round gets EPERM too | stale: drop or merge it, settled by a listed commit

Written by a run based on dac7e22e7da9, before queue commits on main (item linfms): its claims may already be false, so rely on none of them until this is decided, and name the commit that settled it when the decision is to merge or drop it, after the queue commits listed here:
- f81fedecd081 issues: decide nmmuhi lean-posix: killSession can end a later session that took the number, in windows its leader check does not cover (dropped)
- 04125a7433b9 issues: decide adu5o3 lean-posix: killSession cannot end a session whose leader belongs to another user, this user's members included (dropped)
- 564730aea844 issues: decide prrsic rr2: move the lean-posix pin to the process identity: read the lpr3 record and call killSession with the leader's identity (dropped)
- 00880febda96 issues: decide 3llfb4 lean-posix: push main and the pin/<sha12> tag of svjnfu to origin after its integration (dropped)

From item 4cxhy4 and its review (round 20261128-193012-7ac1, fable). `c/process.c` `kill_round` sends a second signal by the same token after an EPERM and, if that says EPERM too, adds the pid to `refused`, which is skipped for the rest of the call; a token lookup refused twice in one exec does the same. A second send said ESRCH in 10 of 10 cases measured, which does not bound it. A later-round rule needs per-pid state across rounds, and with `rounds` 1 a real refusal would show in `left` instead of `refused`.
