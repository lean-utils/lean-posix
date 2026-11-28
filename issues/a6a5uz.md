lean-posix: the ending-signal handler blocks for ever in its write when the terminal takes no output

Question: should the handler give up writing the leave sequence when the terminal does not take it, and end the process?
Options: write through a non-blocking open of its own and end the process whatever was taken | keep the blocking write | stale: drop or merge it, settled by a listed commit

Written by a run based on 6ed0783c7b74, before queue commits on main (item linfms): its claims may already be false, so rely on none of them until this is decided, and name the commit that settled it when the decision is to merge or drop it, after the queue commits listed here:
- d4d32ba90be7 issues: add cdpga6 lean-posix: killNow, kill and the waits refuse a pid number that means a group or every process by accident
- c07aefd9e50e issues: add nmze72 lean-posix: dupPrivate and dup2 report failure, and dupPrivate's copy is close-on-exec from the start
- d9ff59b33001 issues: add w6wlep lean-posix: the spawn result pipe's read end stays above 2, and pipe setup failures are checked
- c7bc65876459 issues: add fqhwlg lean-posix: watchSession, ExitWatch and processStart report their real failures
- e36a4861134a issues: add hnqfnr lean-posix: state or fix what the pid, session and spawn contracts do not keep
- 4005f4e3be3f issues: add ldk3yp lean-posix: entering the full screen twice keeps the terminal as first found
- 57597be0bf6e issues: decide s5yrc7 lean-posix: move catchSignals' handler into c/ as a true void handler(int) (dropped)
- 3dd79f612bcc issues: decide 4krth7 lean-posix: drop c/abi.c's struct sigaction, sigset_t and SA_RESTART assertions, which no inline expression uses (dropped)
- 22cbb218ef2e issues: decide l7upxo lean-posix: assert the inline expressions' hand-written function declarations against the SDK in c/abi.c (dropped)
- cc6cdc3517a1 issues: decide 2kfkur lean-posix: note for 53zc6j: trySpawn's fork kills children before exec in a multithreaded Lean process (tuvst2 result) (dropped)
- e29b7ec9df83 issues: decide tzxwsb lean-posix: watchSession's dir as an Option (dropped)
- 08ebc78835f3 issues: add xie55v lean-posix: tests that can hang, fail falsely or pass without proving their claim
- d19d73853163 issues: add hkwdnc lean-posix: installHandlers keeps a signal that is ignored ignored, so writeAll to a gone reader says EPIPE
- 52974a46c188 issues: add ushjt5 lean-posix: openPty starts the slave's termios from the pty's own attributes
- 498ec73b34a8 issues: add rrorao lean-posix: lakefile rebuilds the C when the deployment target changes, and say where a dependency's ctty helper lands
- c32fadf162f5 issues: add qf3j2y lean-posix: refuse strings and offsets that libc would read as something else
- db1ce70e36ff issues: add d2vdz6 lean-posix: the theoretical limits the audit found: state them, fix them or leave them

Found by review (round 20261128-164134-81c2), from reading `c/term.c`, not
reproduced; the write predates wd54aa. `leave` writes to descriptor 1 before
`raise`: with output stopped (flow control) or a pty whose reader stopped
draining and a full queue, the write does not return and SIGTERM does not end
the process (the handler has reset itself, so a second SIGTERM does). A fix
starts with a harness case that reproduces it.
