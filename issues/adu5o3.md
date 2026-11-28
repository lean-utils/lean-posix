lean-posix: killSession cannot end a session whose leader belongs to another user, this user's members included

Question: should killSession get a second way to identify a leader it may not read, so that such a session can still be cleaned?
Options: keep refusing and leave the limit stated | probe proc_pidinfo PROC_PIDUNIQIDENTIFIERINFO on macOS as a second identity for this case

`killSession` returns `leaderUnreadable 1` when the process holding pid = sid is another effective user's (`Posix/Process.lean`, `killSession`; the EPERM comes from `proc_pid_rusage`'s same-user check, read in XNU, measured for launchd only). A leader that executed a setuid program such as `sudo` is the realistic case: members of the caller's user in that session, which the former `killSession sid` ended, now stay. An unreadable original leader cannot be told from an unreadable later one, so item svjnfu fails closed (round 20261128-183358-be05, sol and fable).

The second option rests on an unverified claim of fable's (that the call is not limited to the same user, works for a zombie and is stable across exec); it needs the probe first, and a new record field and format version.
