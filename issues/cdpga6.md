lean-posix: killNow, kill and the waits refuse a pid number that means a group or every process by accident

Requires: none

Found in the audit of 2026-11-28 (round 20261128-162911-2f59: sol, fable). `killNow (pid : Int32)` passes any number to `kill(2)` and drops the errno (`c/process.c` `lean_posix_kill_now`): a `UInt32` sentinel 0xFFFFFFFF converted with `.toInt32` is -1 and sends SIGKILL to every process of the user; 0 kills the caller's own group. `waitpid` and `waitOutcome` cast `UInt32` to `pid_t` unchecked (`c/spawn.c`): 0xFFFFFFFF waits for any child and 0 for any child of the group, reaping a child another part of the program owns, whose pid is then free while its owner still signals it.
Check: `lake test`, with a case per refused number that signals nothing.

Decided by the coordinator and the models, 2026-11-28 (round 20261128-165203-476c: sol, fable): refuse in the existing functions: `kill` and `killNow` refuse 0, -1 and INT32_MIN, any other negative pid still means a group; the waits refuse anything that is not a positive `pid_t`; `killNow` returns the errno. The doc comments say so. Not chosen: separate process, group and broadcast operations.
