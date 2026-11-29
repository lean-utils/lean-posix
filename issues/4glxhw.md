lean-posix: watchExit of a reused pid with the old exit unread says 0 and never reports the new process

Question: what should `watchExit` do when a new process has taken a pid whose old exit is still unread on the kqueue?
Options: delete the old watch and watch the new process, dropping the unread exit | refuse any second watch of a live pid with an errno until the old one is read or unwatched | keep today's behaviour and make it the contract

Found by item 4drocr, which fixed only the case with no live process (`watchExit` now says ESRCH there and drops nothing). A kqueue holds one watch per (pid, EVFILT_PROC), so the unread old exit and a watch of the new process cannot both be held.

Evidence: a C probe on macOS 27.2 at commit f013e29: register child A (`EV_ADD | EV_ONESHOT`, `NOTE_EXIT`), let it exit, reap it unread, fork until a child gets the same pid (`pid 31799 reused after 133625 forks`), register it again: `re-add for new process 0`, the one pending event is the old exit, and after the new process exits `pending after new process exit 0`. The current code (`exit_watch_again` in `c/kqueue.c`) finds the pid live on its own kqueue and ends with the same EV_ADD, so the doc comment of `watchExit` states this as a known defect. Not in `lake test`. `watchSession`, `watchExits` and `ExitWatch` make a new kqueue and watch each pid once, so they cannot meet it.

The options:
- Delete and watch anew: the documented "0 when it is watched" holds. A caller loses the old exit, so one that counts exits with `awaitExits` gets one fewer. The same live process watched twice loses nothing, except when it exits between the delete and the add (the call then says ESRCH and no event comes).
- Refuse: nothing is lost, but there is a new public result, and a second watch of the same live process, 0 today, fails too, since a held watch's process cannot be told from the new one without reading it (`kevent` has no peek).
- Keep: no code change; the caller takes the old exit for the new process's and never gets the new one.

Raised in consult round 20261129-092922-ed01 (sol, hydrogen, fable). Also named there and not offered above: lean-posix reading and stashing the old exit itself (changes who owns the read path of every kqueue).

Check: `lake test`; the probe's sequence, which needs a pid wrap (about 100000 forks).
