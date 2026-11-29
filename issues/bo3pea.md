lean-posix: restart the rr2 queue, stopped at the usage limit after n77rdd

Question: should the queue be started again once the usage limit has reset?
Options: start it after the reset | keep it stopped

`rr2 queue --agent claude2` ran n77rdd (integrated at 5f1328747ed8) and ended with exit 6: "usage: all profiles at or above 90 percent until 1795935600 (Unix seconds); start rr2 queue again then" (2026-11-29, job started 07:22). No run was BLOCKED. A restart before that time ends the same way. The coordinator did not restart it: the cause is the usage limit shared by every session, and waiting for a time would need a timer.
