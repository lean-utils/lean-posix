# 0024: a screen write that SIGTTOU would interrupt for ever is dropped

Date: 2026-11-29 (item svv533)

## Context

`enter` and `reenter` (`c/term.c`) make a write interrupted by a signal (EINTR)
again. With stdout's terminal in TOSTOP, the process group in its background and
SIGTTOU caught and not blocked, each try sends the group SIGTTOU and fails with
EINTR: the call did not return while that lasted. On macOS 27.2 arm64 a C probe
saw one EINTR after one run of the handler both without SA_RESTART and with it,
so the flag does not matter. With SIGTTOU at its default, the same probe saw the
write stop the process and fail with EINTR once it was continued, in the
background too: there the next try stops it again.

## Decision

After an EINTR, the rest of that sequence is dropped, unreported, when the group
is not in the foreground of stdout's terminal. Decided by the coordinator (round
20261129-023408-5a2c), on the question of a write that SIGTTOU interrupts while
the program catches it in the background. So the drop is limited to that case:
the terminal has TOSTOP, and SIGTTOU is caught and not blocked by the calling
thread (`ttou_refuses`). In every other case an interrupted write is made again,
as before: at its default the signal stops the group until the screen can be
written, and ignored or blocked it lets the write through.

## Alternatives

Setting SIGTTOU to its default around the writes, a process-wide change, and
keeping the repeated write (round 20261129-023408-5a2c). Rejected by this item,
reading the decision by its question: dropping on any EINTR in the background,
whatever SIGTTOU's action, as with it at its default a job continued in the
background would run on with the screen unwritten (round 20261129-142219-34ff:
sol, hydrogen and fable found no deviation from the decision in the narrower
condition).

## Consequences

The call returns, `enter` and `reenter` giving 0 with nothing, or only a part,
of the screen written, and the program has to take the screen again once in the
foreground. Each sequence is still tried, so the writes of one call that all find
that state send the group SIGTTOU at most four times. The checks follow the failed
write and are not atomic with what comes after: a sequence is dropped although the
group gets the foreground, or the mode or the action changes, just after they
found the state, and one made again meets a change made after them only in that
write.

## Undo

Revert the commit that adds this file.
