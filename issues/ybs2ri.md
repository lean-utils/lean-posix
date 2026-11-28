lean-posix: killSession leaves running a member whose audit token macOS refuses, such as a setuid program a kill by pid ended

Question: should killSession keep reporting such a member as refused, or signal it by pid after all?
Options: keep it refused (no signal by pid) | signal by pid a member whose token lookup says EPERM, reopening the pid-reuse window for those members only | stale: drop or merge it, settled by a listed commit

Written by a run based on dac7e22e7da9, before queue commits on main (item linfms): its claims may already be false, so rely on none of them until this is decided, and name the commit that settled it when the decision is to merge or drop it, after the queue commits listed here:
- f81fedecd081 issues: decide nmmuhi lean-posix: killSession can end a later session that took the number, in windows its leader check does not cover (dropped)
- 04125a7433b9 issues: decide adu5o3 lean-posix: killSession cannot end a session whose leader belongs to another user, this user's members included (dropped)
- 564730aea844 issues: decide prrsic rr2: move the lean-posix pin to the process identity: read the lpr3 record and call killSession with the leader's identity (dropped)
- 00880febda96 issues: decide 3llfb4 lean-posix: push main and the pin/<sha12> tag of svjnfu to origin after its integration (dropped)

Found in item 4cxhy4 (commit "process: killSession signals each member by its audit token"). Measured on macOS 27.2 arm64: for `/usr/bin/top` (setuid root) started by this user, `task_name_for_pid` is refused while `kill(pid, SIGKILL)` succeeds. `killSession` now returns it in `refused` with EPERM and it runs on (`Tests/Main.lean` `setuidMember`); before the change it was killed. Other setuid programs (`ps`, `sudo`) were not measured. The item's decision ("no fallback to a signal by pid", round 20261128-165203-476c) implies this; the consumer loses control of such a process unless it acts on `refused`. `docs/decisions/0007-kill-session-by-token.md`.
