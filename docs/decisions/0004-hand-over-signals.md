# 0004: signals over the hand-over to a new build

Date: 2026-11-28 (item 3pbobp)

## Context

The settled design (rr2's item eifwyv; consult rounds 20261128-155702-ebc2 and
20261128-161002-996d): the predecessor blocks the asynchronous ending signals
before `execv`, a constructor in `c/term.c` of the successor takes the terminal,
installs the handlers and unblocks, and the handlers run on an alternate stack.

Observed on macOS 27 with Lean nightly-2026-11-19:

- `main` runs on a thread Lean made (`lean_run_main`); the process's first thread
  waits for it with nothing blocked. A SIGTERM sent to the process while only
  the calling thread blocked it ran its handler on the first thread, and nothing
  was pending in the program `execv` started. Blocking alone loses the signal.
- With a handler that sends the signal on to the blocked thread
  (`pthread_kill`), it stays pending across `execv`.
- A kqueue does not survive `execv` (EBADF), close-on-exec set or not, so it
  cannot carry a record to the successor.
- SA_RESETHAND does not reset SIGILL or SIGTRAP: the handler's `raise` ran it
  again.
- Lean gives every thread it makes, and the first one, an alternate stack, and
  installs its stack-overflow handlers for SIGSEGV and SIGBUS only where the
  action is the default.

## Choices

Round 20261128-170609-8add (design).

1. Signals given to another thread during the `execv`.
   - Options: blocking in the calling thread only; blocking plus a forwarding
     handler; a kqueue record read by the successor; blocking in every thread.
   - Choice: forwarding. Votes: sol and fable, plain blocking is insufficient;
     fable, forwarding is the right shape; sol, forwarding still loses signals
     and only blocking in every thread is lossless. The kqueue (fable) does not
     survive `execv`; this library cannot block in threads it did not make. A
     signal a thread was given and had not yet sent on when the `execv` ended it
     stays lost, and is proposed as its own item.
2. What the constructor unblocks when it may not take the terminal.
   - Options: leave the signals blocked for a later call; unblock on every
     branch.
   - Choice: unblock on every branch for a hand-over of this pid, of no pid, or
     one that cannot be read, so no later thread or child inherits the block
     (sol and fable: do not depend on a later call). The block over the `execv`
     is the calling thread's, so `trySpawn` needs no change.
3. Whose hand-over the constructor acts on.
   - Options: any; the one naming this pid.
   - Choice: this pid, in the wire's bytes 120 to 123, or none (an older build),
     so that a child that inherited the variable takes nothing (fable).
4. The mouse mode.
   - Options: carried only; also a query and an operation that sets it.
   - Choice: carried only, in byte 127, as the item asks. sol preferred the query
     and the operation, fable the operation; either is a new public interface,
     proposed as its own item.
5. What `installHandlers` unblocks.
   - Choice: the whole set, as the item says. Both models objected (a program
     that blocks one of them on purpose has it unblocked); proposed as its own
     item. Superseded by choice 10.
6. SIGILL and SIGTRAP: the handler sets the default itself before it raises.

From the diff reviews (rounds 20261128-171844-10d4 and 20261128-172754-6dce):

7. A signal the calling thread had blocked before `execResume`.
   - Options: sent on like the others and sent to the process again when the
     `execv` fails (both models showed that a late handler strands it, and that
     the second delivery can end the process with the terminal raw); not sent on.
   - Choice: not sent on. It keeps its action, as without `execResume`; so when
     the `execv` succeeds while another thread runs its handler, it is lost as
     under choice 1's limit (round 20261128-173150-9be4, sol and fable). fable
     proposed one atomic state that the handler and `execResume` take in turn,
     the handler deferring the signal during the `execv`; it is part of the
     proposed item.
8. A handler already running on another thread when the `execv` comes (fable):
   `execResume` ends the process itself, as the handler was about to.

Item izq5r3 (2026-11-29):

9. `execResume` with `successorTakes` holding another process's hand-over, whose
   successor's constructor unblocks nothing (choice 3).
   - Options: treat it as no hand-over that takes (pass it on, block nothing);
     the next build's constructor unblocks for a foreign pid; doc comments only.
   - Choice: the first, by the coordinator and the models (round
     20261129-000501-655d). It also stays held when the exec fails, the NUL path
     included, as without `successorTakes`.

Item jr7cxd (2026-11-29):

10. What `installHandlers` unblocks (supersedes choice 5).
    - Options: nothing; only what the hand-over blocked; the whole held set.
    - Choice: nothing, as the constructor already unblocks after a hand-over, by
      the coordinator and the models (round 20261129-000501-655d). Undo: revert
      the commit that adds this choice.

## Limits

Stated in the doc comments of `Posix/Term.lean` and `Posix/Process.lean`.

## Undo

Revert the commit that adds this file.
