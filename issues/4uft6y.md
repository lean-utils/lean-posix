lean-posix: nextEvent reports a failed wait as the process's exit

Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): give `Except` with the errno. Not chosen: a distinct value for a failed wait; keeping the doc comment only.

Seen at 06eb35d: `lean_posix_next_event` (`c/kqueue.c`) gives 2, "the process exited", when `kevent` does not return one event; `nextEvent`'s doc comment says "or the kqueue failed". A caller then treats a live process as exited, the class of report item fqhwlg removed from `watchSession`. Out of that item's text. Either change alters a public contract that consumers pin.

Check: `lake test`, with `nextEvent` of a closed kqueue.
