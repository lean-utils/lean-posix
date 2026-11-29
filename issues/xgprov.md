consumers: rr2-view and lean-tui ignore a failed `termCtl .leave`, which now leaves the terminal in the full screen

Question: what becomes of this proposal?
Options: drop it here, merged into ho3nw5 | keep it as a proposal

Was asked: what should consumers do about a `leave` that fails as they end, once they pin lean-posix with item hvhja4?
Offered: each consumer queues an item in its own repository to call `leave` again on the failure and report the errno, taken with its pin update | lean-posix retries an EINTR inside `leave` (reopens docs/decisions/0011) | change nothing

Seen in item hvhja4 (round 20261129-123036-7bbe, fable). Since docs/decisions/0023 an explicit `leave` whose restore of the mode fails writes nothing, so a caller that ignores the errno and returns ends with the terminal on the alternate screen, its mode not put back (before: main screen, mode not put back). A background `leave` stopped by SIGTTOU fails with EINTR once continued, so no fault of the terminal is needed.

Checked 2026-11-29:
- rr2 checkout at 17b6a70, `git -C rr2 grep -n -E "termCtl|termEnter" -- '*.lean'`: `Rr2/Viewer/Driver.lean:709:    finally discard <| Posix.termCtl .leave`.
- lean-tui checkout at 79d3c88, same command: `Tui/Term.lean:37:def restore : IO Unit := discard <| Posix.termCtl 1000` (an older pin's numeric API).
- The current pins of the consumers were not checked for the change; it reaches them only with a pin update.
