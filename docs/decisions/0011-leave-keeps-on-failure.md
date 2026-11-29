# 0011: a `leave` whose restore fails keeps the terminal as found

Date: 2026-11-29 (item jkzky7)

## Context

`leave` (`c/term.c`) ignored the result of its `tcsetattr`, marked the screen
left and gave 0. After a failure (a `leave` in the background gives EINTR once
continued) the terminal stayed raw, the next `enter` read that raw mode as the
terminal as found, and no handler restored it.

## Decision

`termCtl .leave` gives the errno of a failed restore, and the full screen stays
entered, so a later `leave`, or a signal handled in the foreground, can put the
terminal back. Decided by the coordinator and the models (round
20261129-000501-655d).

The report is the errno, as `reenter`'s, not 1. A handed terminal stays marked
as handed, so `takeHanded` answers as before the call.

## Alternatives

Retrying an EINTR; ignoring the failure (round 20261129-000501-655d).

## Consequences

`leave` is no longer an op that always gives 0. A caller that ignores the result
and exits without a signal still leaves the terminal as it is; a signal handled
in the background leaves the mode and drops the screen, as before. The leave
sequence is written by every `leave` of an entered screen, a failed one
included, so after a failure the screen counts as entered although it has been
left. (No longer so for an explicit `leave`:
`0023-failed-leave-writes-nothing.md`.)

## Undo

Revert the commit that adds this file.
