# 0012: leaving the full screen puts the mode back before it writes

Date: 2026-11-29 (item 7rg2bc)

## Context

`leave` (`c/term.c`) wrote what leaves the screen before its `tcsetattr`. The
handler has SA_RESETHAND and SA_NODEFER, so the signal being handled, sent again
during that write, took the default action and ended the process with the
terminal raw. With stdout a broken pipe and SIGPIPE given the handler, the write
raised SIGPIPE, whose handler's write raised it again, with the same result. Both
were reproduced before the change (`signal-in-leave` and `broken-pipe` in
`Tests/term_job.c`).

## Decision

The mode is put back first, then the sequence is written, for the handler and
every other caller of `leave`. The SIGPIPE disposition is not changed. Decided
by the coordinator and the models (round 20261129-000501-655d).

## Alternatives

Ignoring SIGPIPE around the write, a process-wide change the new order makes
unnecessary; keeping the order (round 20261129-000501-655d).

## Consequences

`termCtl .leave` in the background, with SIGTTOU at its default and unblocked in
a group that is not orphaned, stops with nothing written, and tries the write
once it is continued (no longer: `0023-failed-leave-writes-nothing.md`). A signal that ends the process during the write may leave
the full screen not left. While the write blocks, the terminal echoes input on
that screen. The same signal sent again before `tcsetattr` has put the mode back
still ends the process with the terminal raw. (No longer so for the handler:
`0022-handler-resets-after-restore.md`.)

## Undo

Revert the commit that adds this file.
