rr2: move the lean-posix pin to the process identity: read the lpr3 record and call killSession with the leader's identity

Question: how should rr2 end the children of a record in the old format (PID SID START) that the previous rr2 left behind?
Options: compare processStart as before, then end the members listed by sessionMembers by pid, under rr2's own check | report the record and leave its processes to a person

Item svjnfu changed lean-posix's contract (docs/decisions/0006-process-identity.md there). This work is rr2's, in rr2's repository.

- The spawn helper's protocol is version 3; a record line is now `lpr3 PID SID BOOT ABSTIME`. `Posix.SpawnRecord.parse` reads both formats; rr2's own `parseRecord` (`Rr2/Children.lean:155`, three fields) reads only the old one and should be replaced by it. The helper and the library must come from the same pin.
- `Posix.killSession` takes a `ProcessIdentity` and returns `Except SessionKillError SessionKill`. Callers seen on 2026-11-28: `Rr2/Children.lean` (`endRecord`, lines 292 to 316, and line 460), `Rr2/Run.lean:603`, `Rr2/Agent.lean:1091`. A caller takes the identity while it holds the pid stable (its own unreaped child), or from the record (`SpawnRecord.sessionLeader?`).
- A `startTime` record gives no identity, on purpose: lean-posix has no kill by session id alone any more, and no identity is to be made up from the process that holds the pid now. Records of that format keep their old comparison (`processStart`).
- `SpawnRecord.parse` assumes the record's file held nothing where the helper wrote; check rr2 gives each spawn a fresh file.
- A session whose leader another user owns now returns `leaderUnreadable 1` and nothing is signalled, where members of rr2's own user were ended before.
