lean-posix: killSession spends rounds without waiting on a member that gives no token or whose token is dead, and can report it left

Question: should a round wait for an event of such a member before the next listing?
Options: probe NOTE_EXEC and NOTE_EXIT and wait for one of them after a signal's ESRCH | leave it stated | stale: drop or merge it, settled by a listed commit

Written by a run based on dac7e22e7da9, before queue commits on main (item linfms): its claims may already be false, so rely on none of them until this is decided, and name the commit that settled it when the decision is to merge or drop it, after the queue commits listed here:
- f81fedecd081 issues: decide nmmuhi lean-posix: killSession can end a later session that took the number, in windows its leader check does not cover (dropped)
- 04125a7433b9 issues: decide adu5o3 lean-posix: killSession cannot end a session whose leader belongs to another user, this user's members included (dropped)
- 564730aea844 issues: decide prrsic rr2: move the lean-posix pin to the process identity: read the lpr3 record and call killSession with the leader's identity (dropped)
- 00880febda96 issues: decide 3llfb4 lean-posix: push main and the pin/<sha12> tag of svjnfu to origin after its integration (dropped)

From item 4cxhy4's review (round 20261128-193012-7ac1, fable). A round that sends no signal returns at once (`c/process.c` `kill_round`), so a member whose exec or exit lasts longer than `rounds` listings is returned in `left`, alive; the kill by pid before the change waited for its exit instead. The wait would be on `NOTE_EXEC | NOTE_EXIT` of the member on the round's kqueue; a probe must first show that one of them always follows a signal's ESRCH. A lookup's EAGAIN has no known event. Not reproduced.
