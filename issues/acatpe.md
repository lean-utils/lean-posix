lean-posix: the helper can wait for a foreign holder of the go pipe when its caller execs or a debugger takes it over

Question: should the helper's wait cover a caller that execs before the helper watches it, or a debugger that reparents the helper?
Options: keep it as a stated limit | pass the caller's pid to the helper and compare it after the watch is made

The helper (`helper/ctty.c`, `await_go`) waits for the go byte, the go pipe's end, or `NOTE_EXIT`/`NOTE_EXEC` of its parent. A caller that executes another program before the watch is registered is not seen, and a debugger that has reparented the helper is watched in the caller's place; while another process holds the go write end, the helper then waits for that process, holding the pty slave. Passing the caller's pid would cover the debugger and a dead caller, not an exec that keeps the pid. Stated in decision 0008 (rounds 20261128-212318-be8c and 20261128-213255-190a, sol and fable).
