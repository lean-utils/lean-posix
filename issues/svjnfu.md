lean-posix: a process identity that a clock step cannot repeat (boot, pid, start abstime), and the leader check in killSession

Requires: item u7ijrz

The limits 1 and 4 of item d2vdz6's question, decided with it (round 20261128-180119-4669, option 1). Neither was reproduced: it takes a reused pid with a clock step back, or a recycled session id. fable: do both once u7ijrz's probe result is recorded, as one record version; sol: identity now, the session check only after Darwin's session id rules are read.
1. A new identity (boot session UUID, pid, `ri_proc_start_abstime`), compared for equality only, defined for a zombie; keep `processStart`. Probed on macOS 27.2 (d2vdz6's earlier audit): the abstime is unchanged across exec and for a zombie, ESRCH after the reap, EPERM for pid 1. The spawn helper's record and protocol version change once; records of the old format keep their old comparison under their version tag and are never silently upgraded. rr2's reader changes under the same pin.
4. `killSession` takes the leader's identity and refuses when another process holds pid = sid; a leader that is gone with members left is still cleaned. First read in XNU that a live session's id is not given to a new process; if it cannot be shown, state the limit and change nothing. A new session between rounds and the window after the check stay, stated.
Use what u7ijrz found: an audit token goes stale across exec and names one process, not a session. Do before 4cxhy4's choice.
Test, events only: identity across fork, exec and zombie, lookup after the reap, an old-format and a wrong-boot record refused for a kill; a wrong leader identity refused while a member answers on a pipe, the right one kills, a gone leader with members is cleaned.
