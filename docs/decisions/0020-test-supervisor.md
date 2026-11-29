# `lake test` runs the suite under a supervisor

## Context
The run's watchdog is a thread of the `tests` process. It ended that process
only: a hung child of the suite that had inherited stdout or stderr kept a pipe
reader of `lake test` waiting for the end of the output. It could not end a run
that was stopped, as a stop freezes its thread too. The owner decided
(2026-11-29, round 20261129-013607-b62b): one supervisor outside the suite that
relays its output and learns of a stop from `waitpid`; no signal to a list of
pids and none to Lake's process group.

## Decision
The process `lake test` starts spawns itself as the suite (`tests child suite`)
with stdin as it was, two pipes as stdout and stderr and no other descriptor of
the caller's, copies the pipes to its own streams and waits in `waitpid` with
`WUNTRACED`. A stopped suite is sent SIGKILL, being the one unreaped child, and
the run fails with a line naming the signal; so does a suite ended by a signal.
After the suite's end the supervisor copies what each pipe holds when its relay
learns of that end, without waiting for the pipe's end, and gives up once a whole
second passes in which the caller accepts no byte (the caller is the external
producer). A caller whose writable stdout has its stderr's device and inode (`2>&1`
on a file, pipe or terminal) gets one pipe for both; macOS gives internet sockets
inode 0, so they keep two. The suite ends itself when the
supervisor is gone: it holds the read end of a pipe whose only write end is the
supervisor's.

The suite stays in the supervisor's process group, so signals sent to the group
reach every process they reached before.

## Alternatives
- A process group of the suite's own, which also detects a stop of the group
  (a signal to the whole group, a terminal access from a background group). The
  design round (20261129-104502-966b: sol, hydrogen and fable each recommended
  it) found that it changes which processes a caller's group signal reaches, so
  it is the owner's choice and is left to a queue item.
- Signals to the run's children: excluded by the owner's decision.

## Consequences
- A hung child of the run still lives. It holds none of the caller's output
  descriptors; its stdin is the caller's, so a caller whose stdin is also its
  output pipe's write end (`0>&1`) still gets no end of the output from it.
- A caller that stops reading for that second after the suite's end loses the
  rest of the output, not the exit status.
- A signal that ends the supervisor loses what it had not yet copied.
- A stop of the whole process group stops the supervisor too: no verdict comes
  while it lasts. A stop the supervisor sees ends the run, a Ctrl-Z that reaches
  the suite before the supervisor is continued included.
- The suite's stdout and stderr are always pipes. With the caller's two apart,
  each is copied in order and the order between them is not kept.
- A SIGSTOP sent to the supervisor alone no longer pauses the suite, which goes
  on until its output pipes are full.
