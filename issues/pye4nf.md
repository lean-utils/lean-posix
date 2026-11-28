lean-posix: push main and the pin/<sha12> tag of wd54aa to origin after its integration

Question: is this proposal still true and open after the queue commits on main listed below, which it predates?
Options: keep | merge into an existing item | drop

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

Item wd54aa carries the owner's decision of 2026-11-28: after it is integrated,
`main` (fast-forward only) and its `pin/<sha12>` tag are pushed to origin once
the checks pass on that head and the outgoing diff is reviewed for secrets,
which publishes the local commits origin does not have yet. No force-push.

The run of wd54aa did not do this: rr2 forbids a run to push, and the head
that is pushed exists only after integration.

Do: on the integrated `main`, run `lake build` and `lake test`, review
`git diff origin/main..main` for secrets, tag the head `pin/<sha12>`, push
`main` as a fast-forward and the tag.
