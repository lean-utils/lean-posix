lean-posix: SessionKill says empty arrays mean the session ended, which a member that forks and exits during a listing breaks

Audit of 2026-11-29 at commit d5a7c1f (consult round 20261129-065337-71f9, sol). Read from the source, not reproduced.

Where: `c/process.c`, `members`: the pid list is a snapshot and `getsid` is read per pid afterwards. A last member that forks and exits between the two is dropped with ESRCH and its child is not in the snapshot, so the round finds no member and both arrays are empty with a member alive. The doc of `SessionKill` says "It ended the session when both arrays are empty"; `killSession`'s doc says only that ending the session is not atomic.

Fix: either state the window where `SessionKill` is documented, or require a further listing to find no member (which narrows the window and does not close it).

Check: `lake test`.
